//! The game's SavedVariables, read as values: the one reader of the save file
//! (the session, the ledger's confirmations, the agent's export, the backups).

/// Lua 5.1 hard limit on distinct constants in a single compiled chunk (SavedVariables file).
pub(crate) const LUA51_CONST_LIMIT: usize = 262_143;

fn fnv1a_64(tag: u8, slice: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325 ^ (tag as u64);
    for &b in slice {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

/// Count distinct string and numeric constants in a SavedVariables byte stream,
/// matching Lua 5.1's per-chunk `Proto->k` deduplicated constant pool.
pub(crate) fn constant_count(bytes: &[u8]) -> usize {
    let mut seen = std::collections::HashSet::new();
    let mut i = 0;
    let n = bytes.len();
    while i < n {
        match bytes[i] {
            b'-' if i + 1 < n && bytes[i + 1] == b'-' => i = comment_end(bytes, i),
            b'"' => {
                let start = i;
                i += 1;
                while i < n {
                    if bytes[i] == b'\\' {
                        i = (i + 2).min(n);
                    } else if bytes[i] == b'"' {
                        i += 1;
                        break;
                    } else {
                        i += 1;
                    }
                }
                seen.insert(fnv1a_64(1, &bytes[start..i]));
            }
            b'0'..=b'9' => {
                let prev_ident = i > 0 && (bytes[i - 1].is_ascii_alphanumeric() || bytes[i - 1] == b'_');
                let start = if !prev_ident && i > 0 && bytes[i - 1] == b'-' { i - 1 } else { i };
                while i < n && (bytes[i].is_ascii_digit() || bytes[i] == b'.') { i += 1; }
                if i < n && (bytes[i] == b'e' || bytes[i] == b'E') {
                    i += 1;
                    if i < n && (bytes[i] == b'+' || bytes[i] == b'-') { i += 1; }
                    while i < n && bytes[i].is_ascii_digit() { i += 1; }
                }
                if !prev_ident {
                    seen.insert(fnv1a_64(2, &bytes[start..i]));
                }
            }
            _ => i += 1,
        }
    }
    seen.len()
}

/// A save can contain a Lua byte string cut inside a character. Represent
/// malformed bytes with Lua decimal escapes until the string is decoded.
pub(crate) fn source(bytes: &[u8]) -> std::borrow::Cow<'_, str> {
    use std::fmt::Write;
    if let Ok(text) = std::str::from_utf8(bytes) { return text.into() }
    let mut text = String::with_capacity(bytes.len());
    for chunk in bytes.utf8_chunks() {
        text.push_str(chunk.valid());
        for byte in chunk.invalid() { write!(text, "\\{byte:03}").unwrap(); }
    }
    text.into()
}

pub(crate) fn read(path: &std::path::Path) -> std::io::Result<String> {
    Ok(source(&std::fs::read(path)?).into_owned())
}

/// Every `Name = value` of a save file, in order; an error when any part does
/// not parse (a save the game is still writing, or a broken one).
pub(crate) fn globals(text: &str) -> Result<Vec<(String, Lua)>, String> {
    let mut found = Vec::new();
    assignments(text, |name, start| {
        let (value, after) = Lua::parse(start)?;
        found.push((name.to_string(), value));
        Ok(after)
    })?;
    Ok(found)
}

pub(crate) fn assignment(text: &str) -> Option<(&str, &str)> {
    let end = text.find(|c: char| !(c.is_ascii_alphanumeric() || c == '_')).unwrap_or(text.len());
    if end == 0 || text.as_bytes()[0].is_ascii_digit() { return None }
    Some((&text[..end], skip(&text[end..]).strip_prefix('=')?))
}

/// Consume every top-level assignment, including those following the one requested.
pub(crate) fn assignments<'a>(text: &'a str, mut visit: impl FnMut(&str, &'a str) -> Result<&'a str, String>) -> Result<(), String> {
    let mut rest = skip(text.trim_start_matches('\u{feff}'));
    while !rest.is_empty() {
        let (name, after) = assignment(rest)
            .ok_or_else(|| format!("not an assignment at {:?}", rest.chars().take(20).collect::<String>()))?;
        rest = skip(visit(name, skip(after)).map_err(|err| format!("{name}: {err}"))?);
    }
    Ok(())
}

/// The value assigned to `global` in a save file's text (`WowCompanionDB = {...}`);
/// None when it is not there or the file does not parse.
pub(crate) fn global(text: &str, global: &str) -> Option<Lua> {
    globals(text).ok()?.into_iter().find(|(name, _)| name == global).map(|(_, value)| value)
}

/// Saved tables contain bracketed keys and bare list entries.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Lua {
    Text(String),
    Bytes(Vec<u8>),
    Number(f64),
    Bool(bool),
    Nil,
    Table(Vec<(Option<Lua>, Lua)>),
}

/// Consume a table, passing each value's original source to its reader.
pub(crate) fn table<'a>(text: &'a str, visit: &mut dyn FnMut(Option<Lua>, &'a str) -> Result<&'a str, String>) -> Result<&'a str, String> {
    if !text.starts_with('{') { return Err("expected a table".into()) }
    let mut rest = skip(&text[1..]);
    while !rest.starts_with('}') {
        if rest.is_empty() {
            return Err("a table is not closed".into());
        }
        let (key, after_key) = if let Some(inner) = rest.strip_prefix('[') {
            if skip(inner).starts_with('{') { return Err("a table cannot be a literal key".into()) }
            let (key, after) = Lua::parse(inner)?;
            if !matches!(key, Lua::Number(_) | Lua::Text(_) | Lua::Bytes(_)) { return Err("expected a string or number key".into()) }
            let after = skip(after).strip_prefix(']').ok_or("a key is not closed")?;
            let after = skip(after).strip_prefix('=').ok_or("a key has no value")?;
            (Some(key), after)
        } else {
            (None, rest)
        };
        rest = skip(visit(key, skip(after_key))?);
        if let Some(after_comma) = rest.strip_prefix(',').or_else(|| rest.strip_prefix(';')) {
            rest = skip(after_comma);
        } else if !rest.is_empty() && !rest.starts_with('}') {
            return Err("missing table separator".into());
        }
    }
    Ok(&rest[1..])
}

/// Skip one balanced Lua value (table, string, or primitive) without allocating an AST.
pub(crate) fn skip_value(text: &str) -> Result<&str, String> {
    let text = skip(text);
    let bytes = text.as_bytes();
    let Some(&first) = bytes.first() else { return Err("unexpected EOF".into()) };
    match first {
        b'"' => {
            let mut i = 1;
            while i < bytes.len() {
                match bytes[i] {
                    b'"' => return Ok(&text[i + 1..]),
                    b'\\' => i = (i + 2).min(bytes.len()),
                    b'\n' | b'\r' => return Err("unclosed string".into()),
                    _ => i += 1,
                }
            }
            Err("unclosed string".into())
        }
        b'{' => {
            let mut i = 1;
            let mut depth = 1usize;
            while i < bytes.len() && depth > 0 {
                match bytes[i] {
                    b'"' => {
                        i += 1;
                        while i < bytes.len() {
                            match bytes[i] {
                                b'"' => { i += 1; break }
                                b'\\' => i = (i + 2).min(bytes.len()),
                                b'\n' | b'\r' => return Err("unclosed string".into()),
                                _ => i += 1,
                            }
                        }
                    }
                    b'-' if i + 1 < bytes.len() && bytes[i + 1] == b'-' => i = comment_end(bytes, i),
                    b'{' => { depth += 1; i += 1; }
                    b'}' => { depth -= 1; i += 1; }
                    _ => i += 1,
                }
            }
            if depth == 0 { Ok(&text[i..]) } else { Err("unclosed table".into()) }
        }
        _ => {
            let end = text.find(|c: char| c == ',' || c == ';' || c == '}' || c == ']' || c.is_whitespace()).unwrap_or(text.len());
            if end == 0 {
                return Err("expected value".into());
            }
            Ok(&text[end..])
        }
    }
}

impl Lua {
    /// One value from the start of `text`, and what follows it.
    pub(crate) fn parse(text: &str) -> Result<(Lua, &str), String> {
        let text = skip(text);
        let mut chars = text.chars();
        match chars.next() {
            Some('{') => {
                let mut entries = Vec::new();
                let after = table(text, &mut |key, start| {
                    let (value, after) = Lua::parse(start)?;
                    entries.push((key, value));
                    Ok(after)
                })?;
                Ok((Lua::Table(entries), after))
            }
            Some('"') => {
                // Lua 5.1's escapes: the letters, a backslash before a newline,
                // and \ddd, a byte in decimal (the game writes control bytes so)
                let mut out: Vec<u8> = Vec::new();
                let bytes = text.as_bytes();
                let mut at = 1;
                while at < bytes.len() {
                    match bytes[at] {
                        b'"' => {
                            let value = match String::from_utf8(out) {
                                Ok(text) => Lua::Text(text),
                                Err(err) => Lua::Bytes(err.into_bytes()),
                            };
                            return Ok((value, &text[at + 1..]));
                        }
                        // Lua refuses a raw line break in a quoted string, so the
                        // game cannot load a save that has one
                        b'\n' | b'\r' => break,
                        b'\\' => {
                            at += 1;
                            let Some(&escaped) = bytes.get(at) else { break };
                            match escaped {
                                b'n' => out.push(b'\n'),
                                b'\n' | b'\r' => {
                                    if bytes.get(at + 1).is_some_and(|b| matches!(b, b'\n' | b'\r') && *b != escaped) { at += 1; }
                                    out.push(b'\n');
                                }
                                b'r' => out.push(b'\r'),
                                b't' => out.push(b'\t'),
                                b'a' => out.push(7),
                                b'b' => out.push(8),
                                b'f' => out.push(12),
                                b'v' => out.push(11),
                                b'0'..=b'9' => {
                                    let digits = bytes[at..].iter().take(3).take_while(|b| b.is_ascii_digit()).count();
                                    let value: u32 = text[at..at + digits].parse().map_err(|_| "a bad \\ddd escape")?;
                                    out.push(u8::try_from(value).map_err(|_| "a \\ddd escape over 255")?);
                                    at += digits - 1;
                                }
                                other => out.push(other),
                            }
                        }
                        other => out.push(other),
                    }
                    at += 1;
                }
                Err("a string is not closed".into())
            }
            _ => {
                let end = text.find(|c: char| c == ',' || c == ';' || c == '}' || c == ']' || c.is_whitespace()).unwrap_or(text.len());
                let word = &text[..end];
                let value = match word {
                    "true" => Lua::Bool(true),
                    "false" => Lua::Bool(false),
                    "nil" => Lua::Nil,
                    number => Lua::Number(number.parse::<f64>().ok().filter(|n| n.is_finite())
                        .ok_or_else(|| format!("not a value: {number:?}"))?),
                };
                Ok((value, &text[end..]))
            }
        }
    }

    pub(crate) fn get(&self, key: &str) -> Option<&Lua> {
        match self {
            Lua::Table(entries) => entries.iter().find(|(k, _)| k.as_ref() == Some(&Lua::Text(key.into()))).map(|(_, v)| v),
            _ => None,
        }
    }

    /// Every `[key] = value` of a table (bare list entries have no key).
    pub(crate) fn entries(&self) -> &[(Option<Lua>, Lua)] {
        match self {
            Lua::Table(entries) => entries,
            _ => &[],
        }
    }

    pub(crate) fn number(&self) -> Option<f64> {
        if let Lua::Number(n) = self { Some(*n) } else { None }
    }

    pub(crate) fn text(&self) -> String {
        match self {
            Lua::Text(text) => text.clone(),
            Lua::Bytes(bytes) => source(bytes).into_owned(),
            Lua::Number(n) if n.fract() == 0.0 && n.abs() < 1e15 => format!("{}", *n as i64),
            Lua::Number(n) => format!("{n:.3}"),
            Lua::Bool(b) => b.to_string(),
            Lua::Nil => "nil".into(),
            Lua::Table(_) => "{...}".into(),
        }
    }

    pub(crate) fn text_of(&self, key: &str) -> String {
        self.get(key).map(Lua::text).unwrap_or_else(|| "?".into())
    }
}

/// Whitespace and `--` comments skipped.
pub(crate) fn skip(mut text: &str) -> &str {
    loop {
        text = text.trim_start();
        if !text.starts_with("--") {
            return text;
        }
        text = &text[comment_end(text.as_bytes(), 0)..];
    }
}

/// The index just past the comment starting at `bytes[at..]` (which begins with `--`):
/// a long comment `--[[ ... ]]` / `--[==[ ... ]==]` runs to its matching close, which
/// the game writes for a value it may not save (`nil --[[ secret value ]],`, 12.0's
/// secret values), and any other comment runs to the end of its line.
fn comment_end(bytes: &[u8], at: usize) -> usize {
    let open = at + 2;
    if bytes.get(open) == Some(&b'[') {
        let level = bytes[open + 1..].iter().take_while(|&&b| b == b'=').count();
        if bytes.get(open + 1 + level) == Some(&b'[') {
            let body = open + 2 + level;
            let mut close = vec![b']'];
            close.extend(std::iter::repeat_n(b'=', level));
            close.push(b']');
            return bytes[body..].windows(close.len()).position(|w| w == close.as_slice())
                .map_or(bytes.len(), |p| body + p + close.len());
        }
    }
    bytes[open..].iter().position(|&b| b == b'\n').map_or(bytes.len(), |p| open + p)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_secret_value_written_as_a_long_comment_parses() {
        // the line the game wrote at logout on 2026-12-16 (WowCompanion_Agent.lua:41115)
        let save = "\nWowCompanionAgentDB = {\n[\"log\"] = {\n\"22:05:10 before\",\nnil --[[ secret value ]],\n\"22:05:10 after\",\n},\n[\"n\"] = 1 --[==[ a ]] inside ]==],\n}\nWowCompanionModulesDB = {\n}\n";
        let db = global(save, "WowCompanionAgentDB").expect("the save parses");
        let log = db.get("log").expect("log").entries();
        assert_eq!(log.len(), 3);
        assert_eq!(log[1].1, Lua::Nil);
        assert_eq!(log[2].1, Lua::Text("22:05:10 after".into()));
        assert_eq!(db.get("n").and_then(Lua::number), Some(1.0));
        assert!(global(save, "WowCompanionModulesDB").is_some());
        assert_eq!(constant_count(b"x = {nil --[[ \"hidden\" ]], \"a\",}"), constant_count(b"x = {nil, \"a\",}"));
    }

    #[test]
    fn named_assignments_are_only_top_level_in_a_save() {
        assert!(globals("DB = { name = true }").is_err());
        assert!(globals("DB = { [1] = { name = true } }").is_err());
        assert!(globals(r#"DB = { ["name"] = true, false }"#).is_ok());
    }

    #[test]
    fn the_games_saved_table_is_read() {
        let saved = "{\n[\"log\"] = {\n{\n[\"seq\"] = 1,\n[\"ok\"] = true,\n[\"via\"] = \"LogMessage\",\n[\"result\"] = \"nil\",\n}, -- [1]\n},\n[\"font\"] = {\n{\n[\"n\"] = 2,\n[\"widths\"] = {\n12.5, -- [1]\n-3, -- [2]\n1e-05, -- [3]\n},\n[\"chars\"] = \"AB\\\"C\",\n},\n},\n[1794357313662] = {\n},\n}\n";
        let (value, rest) = Lua::parse(saved).unwrap();
        assert_eq!(rest.trim(), "");
        // bare list entries have no key
        let first = |table: &Lua| table.entries().iter().find(|(key, _)| key.is_none()).map(|(_, value)| value.clone()).unwrap();
        let log = first(value.get("log").unwrap());
        assert_eq!((log.text_of("seq"), log.text_of("ok"), log.text_of("via")), ("1".into(), "true".into(), "LogMessage".into()));
        let font = first(value.get("font").unwrap());
        assert_eq!(font.text_of("chars"), "AB\"C");
        let widths: Vec<f64> = font.get("widths").unwrap().entries().iter().filter_map(|(_, v)| v.number()).collect();
        assert_eq!(widths, vec![12.5, -3.0, 1e-05]);
    }

    #[test]
    fn a_global_is_found_in_the_file() {
        let save = "\nWowCompanionDB = {\n[\"lines\"] = {\n[\"\"] = 4,\n[\"l1\"] = 2,\n},\n}\nOtherDB = nil\n";
        let db = global(save, "WowCompanionDB").unwrap();
        let lines = db.get("lines").unwrap();
        assert_eq!(lines.get("").and_then(Lua::number), Some(4.0));
        assert_eq!(lines.get("l1").and_then(Lua::number), Some(2.0));
        assert!(global(save, "Missing").is_none());
        assert_eq!(global(save, "OtherDB"), Some(Lua::Nil));
    }

    #[test]
    fn every_escape_the_game_writes_is_undone() {
        let save = "DB = {\n[\"s\"] = \"a\\\"b\\\\c\\nd\\124e\\0f\\\ng\",\n}\n";
        assert_eq!(global(save, "DB").unwrap().text_of("s"), "a\"b\\c\nd|e\0f\ng");
    }

    #[test]
    fn a_save_cut_off_mid_write_does_not_parse() {
        let whole = "DB = {\n[\"loads\"] = 12,\n[\"x\"] = \"y\",\n}\nOther = 1\n";
        assert!(globals(whole).is_ok());
        for cut in 1..whole.len() - 1 {
            // every cut that ends inside the first table fails; a cut between
            // the two globals parses as just the first
            if cut < whole.find("}\n").unwrap() + 1 {
                assert!(globals(&whole[..cut]).is_err(), "cut at {cut}: {:?}", &whole[..cut]);
            }
        }
    }

    /// A string the game cut by bytes, inside a character, still reads.
    #[test]
    fn a_string_cut_inside_a_character_reads() {
        let path = std::env::temp_dir().join(format!("wc-cut-{}.lua", std::process::id()));
        let mut bytes = b"DB = {\n[\"log\"] = {\n\"Settings ".to_vec();
        bytes.extend_from_slice(&"\u{2192}".as_bytes()[..1]);
        bytes.extend_from_slice(b"\",\n},\n[\"loads\"] = 308,\n}\n");
        std::fs::write(&path, &bytes).unwrap();
        let db = global(&read(&path).unwrap(), "DB").unwrap();
        let _ = std::fs::remove_file(&path);
        assert_eq!(db.get("loads").and_then(Lua::number), Some(308.0));
        assert_eq!(db.get("log").unwrap().entries()[0].1, Lua::Bytes(b"Settings \xe2".to_vec()));
        assert_eq!(Lua::parse(r#""雪\195\169""#).unwrap().0, Lua::Text("雪é".into()));
    }

    #[test]
    fn constant_count_deduplicates_and_ignores_comments() {
        let lua = b"DB = {\n[\"a\"] = \"x\",\n[\"b\"] = \"x\", -- [999] \"comment\"\n[\"c\"] = 42,\n[\"d\"] = 42,\n[\"e\"] = -3.5,\n}\n";
        // Distinct constants: "a", "x", "b", "c", 42, "d", "e", -3.5 -> 8
        assert_eq!(constant_count(lua), 8);
    }
}
