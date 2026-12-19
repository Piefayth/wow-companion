//! ItemProbe SavedVariables reader (`WTF/Account/*/SavedVariables/WowCompanion[_Agent].lua`).
//! Parses the actual Lua SavedVariables tables via `crate::savedvars` — never a byte scan.

use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
};

use crate::savedvars::{self, Lua};

/// All candidate ItemProbe SavedVariables files, sorted lexicographically by path.
#[cfg(test)]
pub(crate) fn probe_files() -> Vec<PathBuf> {
    wow_companion_settings::Settings::load()
        .get("addons")
        .and_then(|a| wow_companion_settings::client_dir(Path::new(a)))
        .map(probe_files_in)
        .unwrap_or_default()
}

pub(crate) fn probe_files_in(client: &Path) -> Vec<PathBuf> {
    let account_dir = client.join("WTF").join("Account");
    let Ok(accounts) = fs::read_dir(&account_dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in accounts.flatten() {
        let sv = entry.path().join("SavedVariables");
        for file in ["WowCompanion_Agent.lua", "WowCompanion.lua"] {
            let p = sv.join(file);
            if p.is_file() {
                out.push(p);
            }
        }
    }
    out.sort();
    out
}

fn parse_probe_pairs(s: &str) -> HashMap<u32, i32> {
    let mut out = HashMap::new();
    let bytes = s.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if !bytes[i].is_ascii_digit() {
            i += 1;
            continue;
        }
        let a_start = i;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        let a_end = i;
        if i < bytes.len() && bytes[i] == b'=' {
            i += 1;
            let b_start = i;
            if i < bytes.len() && bytes[i] == b'-' {
                i += 1;
            }
            let digits_start = i;
            while i < bytes.len() && bytes[i].is_ascii_digit() {
                i += 1;
            }
            if i > digits_start
                && let (Ok(id), Ok(val)) = (s[a_start..a_end].parse::<u32>(), s[b_start..i].parse::<i32>())
            {
                out.insert(id, val);
            }
        }
    }
    out
}

fn decode_probe_table(table: &Lua) -> (HashMap<u32, i32>, Option<String>) {
    let done = match table.get("done") {
        Some(Lua::Text(s)) if !s.is_empty() => Some(s.clone()),
        _ => None,
    };
    let pairs = match table.get("s") {
        Some(Lua::Text(s)) => parse_probe_pairs(s),
        _ => HashMap::new(),
    };
    (pairs, done)
}

/// Extract the `ItemProbe` table from a SavedVariables file's text using `crate::savedvars`.
/// Recognizes `ItemProbe = {...}`, `<DB>["ItemProbe"] = {...}`, and `<DB>["modules"]["ItemProbe"] = {...}`.
/// Returns `None` if the save file fails to parse or contains no `ItemProbe` table.
fn extract_probe_table(text: &str) -> Option<Lua> {
    let mut found: Option<Lua> = None;
    let res = savedvars::assignments(text, |name, start| {
        if name == "ItemProbe" && start.starts_with('{') {
            let (val, rest) = Lua::parse(start)?;
            if found.is_none() {
                found = Some(val);
            }
            return Ok(rest);
        }
        if !start.starts_with('{') {
            return savedvars::skip_value(start);
        }
        savedvars::table(start, &mut |key, val_src| {
            if key == Some(Lua::Text("ItemProbe".into())) && val_src.starts_with('{') {
                let (val, rest) = Lua::parse(val_src)?;
                if found.is_none() {
                    found = Some(val);
                }
                return Ok(rest);
            }
            if key == Some(Lua::Text("modules".into())) && val_src.starts_with('{') {
                return savedvars::table(val_src, &mut |mkey, mval| {
                    if mkey == Some(Lua::Text("ItemProbe".into())) && mval.starts_with('{') {
                        let (val, rest) = Lua::parse(mval)?;
                        if found.is_none() {
                            found = Some(val);
                        }
                        return Ok(rest);
                    }
                    savedvars::skip_value(mval)
                });
            }
            savedvars::skip_value(val_src)
        })
    });
    res.ok()?;
    found
}

/// Read `({item_id: quality, -1 refused, -2 silent}, done_timestamp, file_stamps)` from the
/// candidate SavedVariables files, reading each file once and deriving its `FileStamp` from the
/// exact bytes decoded.
pub(crate) fn read_probe_with_stamps(
    list: &[PathBuf],
) -> (HashMap<u32, i32>, Option<String>, Vec<super::FileStamp>) {
    let mut stamps = Vec::with_capacity(list.len());
    let mut best: Option<(i128, PathBuf, Lua)> = None;
    for path in list {
        let (bytes, stamp) = match super::read_and_stamp(path) {
            Ok(v) => v,
            Err(_) => {
                stamps.push(super::file_stamp_meta(Some(path)));
                continue;
            }
        };
        let mtime_ns = stamp.mtime_ns.unwrap_or(0);
        stamps.push(stamp);
        let text = savedvars::source(&bytes);
        let Some(table) = extract_probe_table(&text) else { continue };
        let replace = match &best {
            None => true,
            Some((prev_t, prev_p, _)) => (mtime_ns, path) > (*prev_t, prev_p),
        };
        if replace {
            best = Some((mtime_ns, path.clone(), table));
        }
    }
    let (pairs, done) = match best {
        Some((_, _, table)) => decode_probe_table(&table),
        None => (HashMap::new(), None),
    };
    (pairs, done, stamps)
}

#[cfg(test)]
pub(crate) fn read_probe(files: Option<&[PathBuf]>) -> (HashMap<u32, i32>, Option<String>) {
    let owned;
    let list = match files {
        Some(f) => f,
        None => {
            owned = probe_files();
            &owned
        }
    };
    let (pairs, done, _) = read_probe_with_stamps(list);
    (pairs, done)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn incomplete_probe_never_inherits_another_modules_s_or_done() {
        let lua = r#"
WowCompanionAgentDB = {
    ["ItemProbe"] = {
        ["cursor"] = 100,
    },
    ["OtherModule"] = {
        ["done"] = "2025-01-01 00:00",
        ["s"] = "1234=3;5678=-1",
    },
}
"#;
        let tbl = extract_probe_table(lua).expect("ItemProbe table present");
        let (pairs, done) = decode_probe_table(&tbl);
        assert!(pairs.is_empty(), "must not inherit OtherModule.s: {pairs:?}");
        assert_eq!(done, None, "must not inherit OtherModule.done");
    }

    #[test]
    fn parses_probe_past_four_megabytes_and_ignores_string_mentions() {
        let padding = "x".repeat(4_200_000);
        let lua = format!(
            r#"
WowCompanionAgentDB = {{
    ["log"] = {{ "saw [\"ItemProbe\"] earlier", "{padding}" }},
    ["modules"] = {{
        ["ItemProbe"] = {{
            ["done"] = "2025-03-04 05:06",
            ["s"] = "42=4;99=-2",
        }},
    }},
}}
"#
        );
        let tbl = extract_probe_table(&lua).expect("must find nested modules.ItemProbe past 4MB");
        let (pairs, done) = decode_probe_table(&tbl);
        assert_eq!(done.as_deref(), Some("2025-03-04 05:06"));
        assert_eq!(pairs.get(&42), Some(&4));
        assert_eq!(pairs.get(&99), Some(&-2));
    }

    #[test]
    fn rejects_truncated_savedvars_file() {
        let broken = r#"WowCompanionAgentDB = { ["ItemProbe"] = { ["done"] = "2025-01-01""#;
        assert!(extract_probe_table(broken).is_none());
    }
}
