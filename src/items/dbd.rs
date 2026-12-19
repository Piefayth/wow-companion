//! WoWDBDefs `.dbd` layout parser and `DBCache.bin` (`XFTH`) binary hotfix reader.

use std::{
    collections::HashMap,
    fs, io,
    path::{Path, PathBuf},
};

use super::gamedata;

/// Pinned wowdev/WoWDBDefs commit (includes 1.60.1.71542).
pub(crate) const DBD_COMMIT: &str = "353aa96a50992a077ad027dca9bdb74fc17a9c94";

pub(crate) const SERVED: u8 = 1;
pub(crate) const REMOVED: u8 = 2;
pub(crate) const REFUSED: u8 = 3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum FieldKind {
    Int,
    Float,
    String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct LayoutField {
    pub(crate) name: String,
    pub(crate) kind: FieldKind,
    pub(crate) size: usize,
    pub(crate) signed: bool,
    pub(crate) count: usize,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) enum FieldValue {
    Int(i64),
    Float(f64),
    String(String),
}

impl FieldValue {
    pub(crate) fn as_i64(&self) -> Option<i64> {
        match *self {
            Self::Int(v) => Some(v),
            _ => None,
        }
    }

    pub(crate) fn as_f64(&self) -> Option<f64> {
        match *self {
            Self::Float(v) => Some(v),
            Self::Int(v) => Some(v as f64),
            Self::String(_) => None,
        }
    }

    pub(crate) fn as_str(&self) -> Option<&str> {
        match self {
            Self::String(s) => Some(s.as_str()),
            _ => None,
        }
    }
}

pub(crate) fn parse_version(text: &str) -> Option<Vec<u64>> {
    let mut out = Vec::new();
    for part in text.trim().split('.') {
        out.push(part.trim().parse::<u64>().ok()?);
    }
    (!out.is_empty()).then_some(out)
}

/// Split text on blank lines (`\n[ \t]*\n+`), matching Python's `re.split(r"\n\s*\n", text.replace("\r", ""))`.
fn split_blocks(text: &str) -> Vec<String> {
    let normalized = text.replace('\r', "");
    let mut blocks = Vec::new();
    let mut current = Vec::new();
    for line in normalized.split('\n') {
        if line.trim().is_empty() {
            if !current.is_empty() {
                blocks.push(current.join("\n"));
                current.clear();
            }
        } else {
            current.push(line);
        }
    }
    if !current.is_empty() {
        blocks.push(current.join("\n"));
    }
    blocks
}

fn is_ident_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

fn parse_column_decl(line: &str) -> Option<(&str, &str)> {
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() && is_ident_byte(bytes[i]) {
        i += 1;
    }
    if i == 0 {
        return None;
    }
    let ty = &line[..i];
    if i < bytes.len() && bytes[i] == b'<' {
        let close = line[i..].find('>')?;
        i += close + 1;
    }
    let ws_start = i;
    while i < bytes.len() && bytes[i].is_ascii_whitespace() {
        i += 1;
    }
    if i == ws_start {
        return None;
    }
    let name_start = i;
    while i < bytes.len() && is_ident_byte(bytes[i]) {
        i += 1;
    }
    if i == name_start {
        return None;
    }
    Some((ty, &line[name_start..i]))
}

/// Parse a layout field line: `(?:\$([^$]*)\$)?(\w+)(?:<(u?)(\d+)>)?(?:\[(\d+)\])?$`
fn parse_field_line(line: &str) -> Option<(Option<&str>, &str, bool, Option<usize>, usize)> {
    let mut rest = line;
    let mut flags = None;
    if let Some(after) = rest.strip_prefix('$') {
        let end = after.find('$')?;
        flags = Some(&after[..end]);
        rest = &after[end + 1..];
    }
    let bytes = rest.as_bytes();
    let mut i = 0;
    while i < bytes.len() && is_ident_byte(bytes[i]) {
        i += 1;
    }
    if i == 0 {
        return None;
    }
    let name = &rest[..i];
    rest = &rest[i..];

    let mut unsigned = false;
    let mut bits = None;
    if let Some(after) = rest.strip_prefix('<') {
        let end = after.find('>')?;
        let inner = &after[..end];
        let digits = if let Some(d) = inner.strip_prefix('u') {
            unsigned = true;
            d
        } else {
            inner
        };
        if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        bits = Some(digits.parse::<usize>().ok()?);
        rest = &after[end + 1..];
    }

    let mut count = 1usize;
    if let Some(after) = rest.strip_prefix('[') {
        let end = after.find(']')?;
        let digits = &after[..end];
        if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        count = digits.parse::<usize>().ok()?;
        rest = &after[end + 1..];
    }

    if !rest.is_empty() {
        return None;
    }
    Some((flags, name, !unsigned, bits, count))
}

/// Parse the `.dbd` layout matching `build` (full dotted version, e.g. `1.60.1.71427`),
/// omitting `$noninline$` columns. Returns `None` when no layout names `build`.
pub(crate) fn parse_layout(text: &str, build: &str) -> Option<Vec<LayoutField>> {
    let want = parse_version(build)?;
    let blocks = split_blocks(text);
    let first = blocks.first()?;
    let mut types: HashMap<&str, FieldKind> = HashMap::new();
    for line in first.lines().skip(1) {
        if let Some((ty, name)) = parse_column_decl(line) {
            let kind = match ty {
                "string" | "locstring" => FieldKind::String,
                "float" => FieldKind::Float,
                _ => FieldKind::Int,
            };
            types.insert(name, kind);
        }
    }
    for block in &blocks[1..] {
        let lines: Vec<&str> = block
            .lines()
            .map(|l| l.split("//").next().unwrap_or(l).trim())
            .collect();
        let mut named = false;
        for &line in &lines {
            if let Some(rest) = line.strip_prefix("BUILD ") {
                for part in rest.split(',') {
                    let mut ends = Vec::new();
                    for tok in part.split('-') {
                        if let Some(v) = parse_version(tok) {
                            ends.push(v);
                        }
                    }
                    if let (Some(lo), Some(hi)) = (ends.first(), ends.last())
                        && lo.len() == want.len()
                        && lo <= &want
                        && &want <= hi
                    {
                        named = true;
                    }
                }
            }
        }
        if !named {
            continue;
        }
        let mut fields = Vec::new();
        for &line in &lines {
            if line.starts_with("BUILD") || line.starts_with("LAYOUT") || line.starts_with("COMMENT") {
                continue;
            }
            let Some((flags, name, signed, bits, count)) = parse_field_line(line) else {
                continue;
            };
            if flags.is_some_and(|f| f.contains("noninline")) {
                continue;
            }
            let &kind = types.get(name)?;
            let size = match bits {
                Some(b) => b / 8,
                None if kind == FieldKind::Float => 4,
                None => 0,
            };
            fields.push(LayoutField {
                name: name.to_owned(),
                kind,
                size,
                signed,
                count,
            });
        }
        return Some(fields);
    }
    None
}

/// Ensure a table's `.dbd` file is cached (fetching from GitHub WoWDBDefs at `DBD_COMMIT` if absent)
/// and return its path.
pub(crate) fn dbd_path(name: &str) -> io::Result<PathBuf> {
    let path = wow_companion_settings::resolve_dir()?
        .join("gamedata")
        .join("dbd")
        .join(DBD_COMMIT)
        .join(format!("{name}.dbd"));
    gamedata::produce_file(&path, || {
        let url = format!("https://raw.githubusercontent.com/wowdev/WoWDBDefs/{DBD_COMMIT}/definitions/{name}.dbd");
        gamedata::fetch_url(&url)
    })?;
    Ok(path)
}

fn layout_from_text(text: &str, name: &str, build: &str) -> io::Result<Vec<LayoutField>> {
    parse_layout(text, build).ok_or_else(|| {
        io::Error::new(
            io::ErrorKind::InvalidData,
            format!(
                "WoWDBDefs at {} has no {name} layout for {build}: move DBD_COMMIT (src/items/dbd.rs) to a commit that has",
                &DBD_COMMIT[..10]
            ),
        )
    })
}

/// Decode one binary hotfix record by its layout. Fails unless every byte is consumed.
pub(crate) fn decode_record(fields: &[LayoutField], data: &[u8]) -> io::Result<HashMap<String, FieldValue>> {
    let mut row = HashMap::with_capacity(fields.len());
    let mut off = 0usize;
    for f in fields {
        for k in 0..f.count {
            let val = match f.kind {
                FieldKind::String => {
                    let rel = data[off..]
                        .iter()
                        .position(|&b| b == 0)
                        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "unterminated string in hotfix record"))?;
                    let s = String::from_utf8_lossy(&data[off..off + rel]).into_owned();
                    off += rel + 1;
                    FieldValue::String(s)
                }
                FieldKind::Float => {
                    if off + 4 > data.len() {
                        return Err(io::Error::new(io::ErrorKind::InvalidData, "truncated float in hotfix record"));
                    }
                    let v = f32::from_le_bytes(data[off..off + 4].try_into().unwrap()) as f64;
                    off += 4;
                    FieldValue::Float(v)
                }
                FieldKind::Int => {
                    if off + f.size > data.len() {
                        return Err(io::Error::new(io::ErrorKind::InvalidData, "truncated int in hotfix record"));
                    }
                    let slice = &data[off..off + f.size];
                    off += f.size;
                    let v = match (f.size, f.signed) {
                        (1, true) => slice[0] as i8 as i64,
                        (1, false) => slice[0] as i64,
                        (2, true) => i16::from_le_bytes(slice.try_into().unwrap()) as i64,
                        (2, false) => u16::from_le_bytes(slice.try_into().unwrap()) as i64,
                        (4, true) => i32::from_le_bytes(slice.try_into().unwrap()) as i64,
                        (4, false) => u32::from_le_bytes(slice.try_into().unwrap()) as i64,
                        (8, true) => i64::from_le_bytes(slice.try_into().unwrap()),
                        (8, false) => u64::from_le_bytes(slice.try_into().unwrap()) as i64,
                        _ => {
                            return Err(io::Error::new(
                                io::ErrorKind::InvalidData,
                                format!("unsupported integer width {}", f.size),
                            ));
                        }
                    };
                    FieldValue::Int(v)
                }
            };
            let key = if f.count == 1 {
                f.name.clone()
            } else {
                format!("{}_{k}", f.name)
            };
            row.insert(key, val);
        }
    }
    if off != data.len() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("a record of {} bytes read as {off}", data.len()),
        ));
    }
    Ok(row)
}

/// Find the client's `DBCache.bin`, `enUS` then `enGB` then any other locale folder.
pub(crate) fn cache_path() -> Option<PathBuf> {
    let settings = wow_companion_settings::Settings::load();
    let client = settings.get("addons").and_then(|a| wow_companion_settings::client_dir(Path::new(a)))?;
    cache_path_in(client)
}

pub(crate) fn cache_path_in(client: &Path) -> Option<PathBuf> {
    let root = client.join("Cache").join("ADB");
    for loc in ["enUS", "enGB"] {
        let p = root.join(loc).join("DBCache.bin");
        if p.exists() {
            return Some(p);
        }
    }
    if let Ok(entries) = fs::read_dir(&root) {
        let mut names: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
        names.sort();
        for dir in names {
            let p = dir.join("DBCache.bin");
            if p.exists() {
                return Some(p);
            }
        }
    }
    None
}

/// Validated `DBCache.bin` (`XFTH`) file parsed once for all hotfix tables.
#[derive(Clone, Debug, Default)]
pub(crate) struct HotfixFile {
    pub(crate) build: u32,
    pub(crate) by_table: HashMap<u32, HashMap<u32, (u8, Vec<u8>)>>,
}

/// Validate and parse every record of a `DBCache.bin` byte buffer.
/// Any truncated header, bad record magic, or truncated record payload returns `Err` so
/// incomplete hotfix files are never silently treated as empty or cached.
pub(crate) fn parse_hotfix_file(b: &[u8]) -> Result<HotfixFile, String> {
    if b.len() < 44 || &b[0..4] != b"XFTH" {
        return Err("DBCache.bin header is invalid or truncated".into());
    }
    let build = u32::from_le_bytes(b[8..12].try_into().unwrap());
    let mut by_table: HashMap<u32, HashMap<u32, (u8, Vec<u8>)>> = HashMap::new();
    let mut off = 44usize;
    while off < b.len() {
        if off + 32 > b.len() {
            return Err(format!("DBCache.bin truncated record header at offset {off}"));
        }
        if &b[off..off + 4] != b"XFTH" {
            return Err(format!("DBCache.bin invalid record magic at offset {off}"));
        }
        let th = u32::from_le_bytes(b[off + 16..off + 20].try_into().unwrap());
        let rid = u32::from_le_bytes(b[off + 20..off + 24].try_into().unwrap());
        let size = u32::from_le_bytes(b[off + 24..off + 28].try_into().unwrap()) as usize;
        let status = b[off + 28];
        let Some(end) = off.checked_add(32).and_then(|v| v.checked_add(size)) else {
            return Err(format!("DBCache.bin record size overflow at offset {off}"));
        };
        if end > b.len() {
            return Err(format!(
                "DBCache.bin truncated record payload at offset {off} (need {size} bytes, have {})",
                b.len() - (off + 32)
            ));
        }
        by_table
            .entry(th)
            .or_default()
            .insert(rid, (status, b[off + 32..end].to_vec()));
        off = end;
    }
    Ok(HotfixFile { build, by_table })
}

/// Decoded hotfix rows for `table_hash` (`name`) from an already-read `DBCache.bin` buffer,
/// validating both file integrity and that the cache's build matches `client`.
#[cfg(test)]
pub(crate) fn served_from_bytes(
    bytes: Option<&[u8]>,
    table_hash: u32,
    name: &str,
    client: &str,
) -> io::Result<(HashMap<u32, (u8, Option<HashMap<String, FieldValue>>)>, Option<u32>, Option<String>)> {
    let Some(b) = bytes else {
        return Ok((HashMap::new(), None, None));
    };
    let parsed = match parse_hotfix_file(b) {
        Ok(f) => f,
        Err(reason) => return Ok((HashMap::new(), None, Some(reason))),
    };
    served_from_file(&parsed, table_hash, name, client, None)
}

/// Decoded hotfix rows for `table_hash` (`name`) from an already-validated `HotfixFile`,
/// using the already-read `.dbd` layout text when provided.
pub(crate) fn served_from_file(
    file: &HotfixFile,
    table_hash: u32,
    name: &str,
    client: &str,
    dbd_text: Option<&str>,
) -> io::Result<(HashMap<u32, (u8, Option<HashMap<String, FieldValue>>)>, Option<u32>, Option<String>)> {
    let client_build = parse_version(client).and_then(|v| v.last().copied());
    if let Some(cb) = client_build
        && u64::from(file.build) != cb
    {
        return Ok((
            HashMap::new(),
            Some(file.build),
            Some(format!(
                "the cache is of build {}, the client {client}: not read until the game writes it again",
                file.build
            )),
        ));
    }
    let Some(rows) = file.by_table.get(&table_hash) else {
        return Ok((HashMap::new(), Some(file.build), None));
    };
    let has_served = rows.values().any(|(s, _)| *s == SERVED);
    let fields = if has_served {
        let owned;
        let text = match dbd_text {
            Some(t) => t,
            None => {
                owned = fs::read_to_string(dbd_path(name)?)?;
                &owned
            }
        };
        Some(layout_from_text(text, name, client)?)
    } else {
        None
    };
    let mut out = HashMap::with_capacity(rows.len());
    for (&rid, (status, data)) in rows {
        let decoded = if *status == SERVED {
            Some(decode_record(fields.as_ref().unwrap(), data)?)
        } else {
            None
        };
        out.insert(rid, (*status, decoded));
    }
    Ok((out, Some(file.build), None))
}

/// Decoded hotfix rows for `table_hash` (`name`), validating the cache's build matches `client`.
#[cfg(test)]
pub(crate) fn served(
    table_hash: u32,
    name: &str,
    client: &str,
    cache: Option<&Path>,
) -> io::Result<(HashMap<u32, (u8, Option<HashMap<String, FieldValue>>)>, Option<u32>, Option<String>)> {
    let owned;
    let path = match cache {
        Some(p) => Some(p),
        None => {
            owned = cache_path();
            owned.as_deref()
        }
    };
    let bytes = match path {
        Some(p) => Some(fs::read(p)?),
        None => None,
    };
    served_from_bytes(bytes.as_deref(), table_hash, name, client)
}
