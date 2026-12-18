//! Game folder discovery (matching `tools/game.py`'s rule), active Forever build resolution
//! (`.build.info`, `character.txt`, wago.tools), DB2 CSV cache + fetch, RFC 4180 CSV parser,
//! and `Availability.lua` reader.

use std::{
    cell::Cell,
    collections::{BTreeMap, HashMap},
    fs, io,
    path::{Path, PathBuf},
    process::Command,
    time::Instant,
};

use wow_companion_settings::{self as settings, Settings};

const USER_AGENT: &str = "wow-companion gamedata";

thread_local! {
    static FETCH_DEADLINE: Cell<Option<Instant>> = const { Cell::new(None) };
}

/// Run `f` with a shared network deadline bounding every HTTP fetch on this thread.
pub(crate) fn with_deadline<T>(deadline: Instant, f: impl FnOnce() -> io::Result<T>) -> io::Result<T> {
    struct Reset(Option<Instant>);
    impl Drop for Reset {
        fn drop(&mut self) {
            FETCH_DEADLINE.with(|d| d.set(self.0));
        }
    }
    let prev = FETCH_DEADLINE.with(|d| d.replace(Some(deadline)));
    let _reset = Reset(prev);
    f()
}

/// The companion's data folder (`%LOCALAPPDATA%\wow-companion`), if LOCALAPPDATA is set.
pub(crate) fn home_dir() -> io::Result<PathBuf> {
    settings::dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))
}

/// The AddOns folder chosen in `settings.toml` (`addons = "..."`).
pub(crate) fn addons_dir() -> Option<PathBuf> {
    Settings::load().get("addons").map(PathBuf::from)
}

/// The Forever client folder (`...\_forever_`), two parents above `Interface\AddOns`.
pub(crate) fn client_dir() -> Option<PathBuf> {
    let addons = addons_dir()?;
    let interface = addons.parent()?;
    let client = interface.parent()?;
    Some(client.to_path_buf())
}

/// `.build.info` beside the `_forever_` client folder.
pub(crate) fn build_info_path() -> Option<PathBuf> {
    let client = client_dir()?;
    build_info_from_client(&client)
}

pub(crate) fn build_info_from_client(client: &Path) -> Option<PathBuf> {
    Some(client.parent()?.join(".build.info"))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct InstalledBuild {
    pub(crate) version: String,
    pub(crate) build_key: String,
}

/// Active Forever (`Product == "wowf"`, `Active == "1"`) row in `.build.info`.
pub(crate) fn installed() -> io::Result<Option<InstalledBuild>> {
    let Some(path) = build_info_path() else {
        return Ok(None);
    };
    installed_from_path(&path)
}

pub(crate) fn installed_from_path(path: &Path) -> io::Result<Option<InstalledBuild>> {
    if !path.is_file() {
        return Ok(None);
    }
    let raw = fs::read_to_string(path)?;
    installed_from_text(&raw)
}

pub(crate) fn installed_from_text(raw: &str) -> io::Result<Option<InstalledBuild>> {
    let text = raw.strip_prefix('\u{feff}').unwrap_or(raw);
    let mut lines = text.lines();
    let Some(header_line) = lines.next() else {
        return Ok(None);
    };
    let keys: Vec<&str> = header_line
        .trim_end_matches('\r')
        .split('|')
        .map(|col| col.split('!').next().unwrap_or(col))
        .collect();
    let col_idx = |name: &str| keys.iter().position(|&k| k == name);
    let Some(i_prod) = col_idx("Product") else {
        return Ok(None);
    };
    let Some(i_active) = col_idx("Active") else {
        return Ok(None);
    };
    let i_ver = col_idx("Version");
    let i_bkey = col_idx("Build Key");

    let mut active = Vec::new();
    for line in lines {
        let line = line.trim_end_matches('\r');
        if line.is_empty() {
            continue;
        }
        let cols: Vec<&str> = line.split('|').collect();
        if cols.get(i_prod).copied() == Some("wowf") && cols.get(i_active).copied() == Some("1") {
            let version = i_ver.and_then(|i| cols.get(i)).copied().unwrap_or("").to_owned();
            let build_key = i_bkey.and_then(|i| cols.get(i)).copied().unwrap_or("").to_owned();
            active.push(InstalledBuild { version, build_key });
        }
    }
    if active.len() > 1 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "Multiple active Forever installs in .build.info",
        ));
    }
    Ok(active.into_iter().next())
}

/// Client version recorded in `%LOCALAPPDATA%\wow-companion\character.txt`, e.g. `1.60.1.71427`.
pub(crate) fn exported_build() -> Option<String> {
    let home = home_dir().ok()?;
    exported_build_from(&home)
}

pub(crate) fn exported_build_from(home: &Path) -> Option<String> {
    let bytes = fs::read(home.join("character.txt")).ok()?;
    let head = String::from_utf8_lossy(&bytes[..bytes.len().min(400)]);
    parse_exported_build(&head)
}

pub(crate) fn parse_exported_build(text: &str) -> Option<String> {
    let idx = text.find("client ")?;
    let rest = &text[idx + "client ".len()..];
    let (ver, after) = rest.split_once(" build ")?;
    let mut parts = ver.split('.');
    let (a, b, c) = (parts.next()?, parts.next()?, parts.next()?);
    if parts.next().is_some()
        || a.is_empty()
        || b.is_empty()
        || c.is_empty()
        || !a.bytes().all(|x| x.is_ascii_digit())
        || !b.bytes().all(|x| x.is_ascii_digit())
        || !c.bytes().all(|x| x.is_ascii_digit())
    {
        return None;
    }
    let build_digits: String = after.chars().take_while(|ch| ch.is_ascii_digit()).collect();
    if build_digits.is_empty() {
        return None;
    }
    Some(format!("{ver}.{build_digits}"))
}

pub(super) fn local_build() -> io::Result<Option<String>> {
    Ok(installed()?.map(|row| row.version).filter(|v| !v.is_empty()).or_else(exported_build))
}

pub(crate) fn game_build() -> io::Result<String> {
    if let Some(ver) = local_build()? {
        return Ok(ver);
    }
    let body = fetch_url("https://wago.tools/api/builds")?;
    let val: serde_json::Value = serde_json::from_slice(&body)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, format!("wago.tools builds JSON: {e}")))?;
    val["wowf"][0]["version"]
        .as_str()
        .map(str::to_owned)
        .ok_or_else(|| io::Error::other("wago.tools returned no wowf build"))
}

/// Publication build check: requires active Forever install matching the game export.
pub(crate) fn bake_build(home: &Path, client: Option<&Path>) -> io::Result<String> {
    let row = match client.and_then(build_info_from_client) {
        Some(p) => installed_from_path(&p)?,
        None => None,
    };
    let target = row.map(|r| r.version);
    let export = exported_build_from(home);
    match (&target, &export) {
        (Some(t), Some(e)) if !t.is_empty() && t == e => Ok(t.clone()),
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("Forever install and game export disagree: {target:?}, {export:?}"),
        )),
    }
}

/// Validate a WoW client build identifier (`A.B.C.D`, four non-empty ASCII digit segments).
pub(crate) fn validate_build(build: &str) -> io::Result<()> {
    let mut count = 0usize;
    for seg in build.split('.') {
        if seg.is_empty() || !seg.bytes().all(|b| b.is_ascii_digit()) {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                format!("invalid build identifier: {build:?}"),
            ));
        }
        count += 1;
    }
    if count != 4 {
        return Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            format!("invalid build identifier: {build:?}"),
        ));
    }
    Ok(())
}

/// Validate an optional WoW client locale identifier (`llCC`, e.g. `enUS`, `koKR`).
pub(crate) fn validate_locale(locale: Option<&str>) -> io::Result<Option<&str>> {
    let Some(loc) = locale else {
        return Ok(None);
    };
    let b = loc.as_bytes();
    if b.len() == 4
        && b[0].is_ascii_lowercase()
        && b[1].is_ascii_lowercase()
        && b[2].is_ascii_uppercase()
        && b[3].is_ascii_uppercase()
    {
        Ok(Some(loc))
    } else {
        Err(io::Error::new(
            io::ErrorKind::PermissionDenied,
            format!("invalid locale identifier: {loc:?}"),
        ))
    }
}

/// HTTP GET via system `curl` (present on Windows 10/11 and POSIX), bounded by any active thread deadline.
pub(crate) fn fetch_url(url: &str) -> io::Result<Vec<u8>> {
    let max_time = match FETCH_DEADLINE.with(Cell::get) {
        Some(deadline) => {
            let rem = deadline.saturating_duration_since(Instant::now());
            if rem.is_zero() {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    format!("preparation deadline exceeded before fetching {url}"),
                ));
            }
            format!("{:.3}", rem.as_secs_f64().min(60.0))
        }
        None => "60".to_owned(),
    };
    let out = Command::new("curl")
        .args(["-fsSL", "-A", USER_AGENT, "--max-time", &max_time, url])
        .output()
        .map_err(|e| io::Error::other(format!("curl {url}: {e}")))?;
    if !out.status.success() {
        let stderr = String::from_utf8_lossy(&out.stderr);
        return Err(io::Error::other(format!(
            "HTTP fetch failed ({}) for {url}: {}",
            out.status,
            stderr.trim()
        )));
    }
    Ok(out.stdout)
}

/// Serialize first-time creation of an immutable cached file across processes (`guard.produce` equivalent),
/// honoring any active thread deadline while waiting for the lock.
pub(crate) fn produce_file(path: &Path, make: impl FnOnce() -> io::Result<Vec<u8>>) -> io::Result<()> {
    if path.exists() {
        return Ok(());
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let mut lock_os = path.as_os_str().to_owned();
    lock_os.push(".lock");
    let _lock = settings::lock_file_until(&PathBuf::from(lock_os), FETCH_DEADLINE.with(Cell::get))?;
    if path.exists() {
        return Ok(());
    }
    let data = make()?;
    settings::replace_file(path, &data)
}

/// Ensure `%LOCALAPPDATA%\wow-companion\gamedata\<build>\<name>[.<locale>].csv` exists and return its path.
pub(crate) fn table_path(name: &str, locale: Option<&str>, build: &str) -> io::Result<PathBuf> {
    validate_build(build)?;
    let locale = validate_locale(locale)?;
    let folder = home_dir()?.join("gamedata").join(build);
    let filename = match locale {
        Some(loc) => format!("{name}.{loc}.csv"),
        None => format!("{name}.csv"),
    };
    let path = folder.join(filename);
    produce_file(&path, || {
        let loc_q = match locale {
            Some(loc) => format!("&locale={loc}"),
            None => String::new(),
        };
        let url = format!("https://wago.tools/db2/{name}/csv?product=wowf&build={build}{loc_q}");
        let data = fetch_url(&url)?;
        let prefix = &data[..data.len().min(200)];
        if !data.starts_with(b"ID") && !prefix.contains(&b',') {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("wago.tools has no {name} for build {build}"),
            ));
        }
        Ok(data)
    })?;
    Ok(path)
}

/// Parse an RFC 4180 CSV file into `(headers, rows)` matching Python's `csv.DictReader`.
pub(crate) fn parse_csv(bytes: &[u8]) -> (Vec<String>, Vec<Vec<String>>) {
    let text = String::from_utf8_lossy(bytes);
    let mut records: Vec<Vec<String>> = Vec::new();
    let mut row: Vec<String> = Vec::new();
    let mut field = String::new();
    let b = text.as_bytes();
    let len = b.len();
    let mut i = 0usize;
    let mut in_quotes = false;
    let mut at_field_start = true;

    while i < len {
        let ch = b[i];
        if in_quotes {
            if ch == b'"' {
                if i + 1 < len && b[i + 1] == b'"' {
                    field.push('"');
                    i += 2;
                } else {
                    in_quotes = false;
                    i += 1;
                }
            } else {
                // Copy UTF-8 chunk until next quote for speed.
                let start = i;
                i += 1;
                while i < len && b[i] != b'"' {
                    i += 1;
                }
                field.push_str(&text[start..i]);
            }
        } else if at_field_start && ch == b'"' {
            in_quotes = true;
            at_field_start = false;
            i += 1;
        } else if ch == b',' {
            row.push(std::mem::take(&mut field));
            at_field_start = true;
            i += 1;
        } else if ch == b'\r' || ch == b'\n' {
            if ch == b'\r' && i + 1 < len && b[i + 1] == b'\n' {
                i += 2;
            } else {
                i += 1;
            }
            if !row.is_empty() || !field.is_empty() {
                row.push(std::mem::take(&mut field));
                records.push(std::mem::take(&mut row));
            }
            at_field_start = true;
        } else {
            let start = i;
            i += 1;
            while i < len && !matches!(b[i], b',' | b'\r' | b'\n') {
                i += 1;
            }
            field.push_str(&text[start..i]);
            at_field_start = false;
        }
    }
    if !row.is_empty() || !field.is_empty() {
        row.push(field);
        records.push(row);
    }
    if records.is_empty() {
        return (Vec::new(), Vec::new());
    }
    let headers = records.remove(0);
    (headers, records)
}

pub(crate) fn parse_spell_names(bytes: &[u8]) -> HashMap<u32, String> {
    let (headers, rows) = parse_csv(bytes);
    let Some(i_id) = headers.iter().position(|h| h == "ID") else {
        return HashMap::new();
    };
    let Some(i_name) = headers.iter().position(|h| h == "Name_lang") else {
        return HashMap::new();
    };
    let mut out = HashMap::with_capacity(rows.len());
    for row in rows {
        if let (Some(id_s), Some(nm)) = (row.get(i_id), row.get(i_name))
            && let Ok(id) = id_s.parse::<u32>()
        {
            out.insert(id, nm.clone());
        }
    }
    out
}

/// Path to `addon/WowCompanion_Items/Availability.lua`.
pub(crate) fn availability_path() -> PathBuf {
    settings::home().join("addon").join("WowCompanion_Items").join("Availability.lua")
}

/// The publisher decodes its temporary pack here before replacing Availability.lua.
pub(crate) fn decode_availability(text: &str) -> io::Result<super::Availability> {
    let text = text.replace("\r\n", "\n");
    const SEP: &str = "\nWowCompanionItems.evidence = [==[\n\n";
    const TAIL: &str = "\n]==]\n";
    let Some((header, payload)) = text.split_once(SEP) else {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "Incomplete availability batch"));
    };
    let stamp = header
        .strip_prefix("WowCompanionItems.baked = \"")
        .and_then(|s| s.strip_suffix('"'))
        .filter(|s| !s.is_empty() && !s.contains('"') && !s.contains('\n'))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "Incomplete availability batch"))?;
    let Some(body) = payload.strip_suffix(TAIL) else {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "Incomplete availability batch"));
    };
    let mut rows = HashMap::new();
    for line in body.lines() {
        let mut parts = line.split('\t');
        let invalid = || io::Error::new(io::ErrorKind::InvalidData, "Invalid availability row");
        let id = parts.next().and_then(|s| s.parse::<u32>().ok()).ok_or_else(invalid)?;
        let summary = parts.next().ok_or_else(invalid)?;
        let mut fields = BTreeMap::new();
        for field in parts {
            let (key, value) = field.split_once('=').ok_or_else(invalid)?;
            if !matches!(key, "defined:recipe" | "defined:eglink-quest" |
                "observed:eglink-loot" | "observed:eglink-use" | "observed:eglink-vendor")
            {
                return Err(io::Error::new(io::ErrorKind::InvalidData, format!("Unapproved source for item {id}: {key}")));
            }
            if value.is_empty() || fields.insert(key.to_owned(), value.to_owned()).is_some() {
                return Err(invalid());
            }
        }
        let expected = if fields.keys().any(|key| key.starts_with("observed:")) {
            "Recorded by EG Link players"
        } else if fields.contains_key("defined:eglink-quest") {
            "EG Link quest data"
        } else {
            "Game data only"
        };
        if fields.is_empty() || summary != expected || rows.insert(id, fields).is_some() {
            return Err(invalid());
        }
    }
    Ok((rows, stamp.to_owned()))
}

pub(crate) fn read_availability_file(path: &Path) -> io::Result<super::Availability> {
    match fs::read_to_string(path) {
        Ok(text) => decode_availability(&text),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok((HashMap::new(), "not baked".to_owned())),
        Err(e) => Err(e),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shipped_item_evidence_is_public() {
        let pack = include_str!("../../addon/WowCompanion_Items/Availability.lua");
        assert!(!decode_availability(pack).unwrap().0.is_empty());
    }

    #[test]
    fn publishing_rejects_private_sources_even_alongside_public_evidence() {
        for key in ["observed:harvest-loot", "observed:ah", "observed:unknown"] {
            let pack = format!("WowCompanionItems.baked = \"test\"\nWowCompanionItems.evidence = [==[\n\n\
                10\tGame data only\tdefined:recipe=Recipe\t{key}=private\n]==]\n");
            assert!(decode_availability(&pack).unwrap_err().to_string().contains(key));
        }
    }
}
