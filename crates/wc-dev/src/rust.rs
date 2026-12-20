use crate::{
    graph::{Graph, Set, cycles},
    source,
};
use anyhow::Result;
use rayon::prelude::*;
use std::{collections::BTreeMap, fs, path::Path};

fn is_ident(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

fn skip_literal(s: &str, i: usize) -> Option<usize> {
    let bytes = s.as_bytes();
    match bytes[i] {
        b'"' => {
            let mut j = i + 1;
            while j < bytes.len() {
                match bytes[j] {
                    b'\\' => j = (j + 2).min(bytes.len()),
                    b'"' => return Some(j + 1),
                    _ => j += 1,
                }
            }
            Some(bytes.len())
        }
        b'r' => {
            let prefix_ok = i == 0
                || !is_ident(bytes[i - 1])
                || (matches!(bytes[i - 1], b'b' | b'c') && (i == 1 || !is_ident(bytes[i - 2])));
            if !prefix_ok {
                return None;
            }
            let mut j = i + 1;
            while bytes.get(j) == Some(&b'#') {
                j += 1;
            }
            if bytes.get(j) != Some(&b'"') {
                return None;
            }
            let hashes = j - (i + 1);
            j += 1;
            while j < bytes.len() {
                if bytes[j] == b'"'
                    && bytes[j + 1..].len() >= hashes
                    && bytes[j + 1..j + 1 + hashes].iter().all(|&b| b == b'#')
                {
                    return Some(j + 1 + hashes);
                }
                j += 1;
            }
            Some(bytes.len())
        }
        b'\'' => {
            if bytes.get(i + 1) == Some(&b'\\') {
                let mut j = (i + 3).min(bytes.len());
                while j < bytes.len() && bytes[j] != b'\n' {
                    if bytes[j] == b'\'' {
                        return Some(j + 1);
                    }
                    j += 1;
                }
                None
            } else {
                let ch = s[i + 1..].chars().next()?;
                if ch == '\n' || ch == '\'' {
                    return None;
                }
                let end = i + 1 + ch.len_utf8();
                (bytes.get(end) == Some(&b'\'')).then_some(end + 1)
            }
        }
        _ => None,
    }
}

fn strip_comments(raw: &str) -> String {
    strip(raw, false)
}

pub fn test_code(raw: &str, integration: bool) -> String {
    let code = strip(raw, true);
    if integration { return code }
    let mut out = String::new();
    for m in re!(r"#\[(?:test|cfg\((?:test|all\([^)]*\btest\b[^)]*\))\))\][^{;]*\{").find_iter(&code) {
        out.push_str(&code[m.start()..block_end(&code, m.end())]);
    }
    out
}

fn strip(raw: &str, literals: bool) -> String {
    let bytes = raw.as_bytes();
    let mut out = String::with_capacity(raw.len());
    let mut i = 0;
    let mut seg = 0;
    while i < bytes.len() {
        if let Some(next) = skip_literal(raw, i) {
            if literals {
                out.push_str(&raw[seg..i]);
                out.push(' ');
                seg = next;
            }
            i = next;
        } else if bytes[i..].starts_with(b"//") {
            out.push_str(&raw[seg..i]);
            while i < bytes.len() && bytes[i] != b'\n' {
                i += 1;
            }
            seg = i;
        } else if bytes[i..].starts_with(b"/*") {
            out.push_str(&raw[seg..i]);
            i += 2;
            let mut depth = 1usize;
            while i < bytes.len() && depth > 0 {
                if bytes[i..].starts_with(b"/*") {
                    depth += 1;
                    i += 2;
                } else if bytes[i..].starts_with(b"*/") {
                    depth -= 1;
                    i += 2;
                } else {
                    i += 1;
                }
            }
            seg = i;
        } else {
            i += 1;
        }
    }
    out.push_str(&raw[seg..]);
    out
}

fn block_end(text: &str, mut end: usize) -> usize {
    let mut depth = 1;
    while depth > 0 && end < text.len() {
        if let Some(next) = skip_literal(text, end) {
            end = next;
            continue;
        }
        match text.as_bytes()[end] {
            b'{' => depth += 1,
            b'}' => depth -= 1,
            _ => {}
        }
        end += 1;
    }
    end
}

fn strip_cfg_test(raw: &str) -> String {
    let mut text = strip_comments(raw);
    while let Some(m) = re!(r"#\[cfg\((?:test|all\([^)]*\btest\b[^)]*\))\)\][^{;]*\{").find(&text) {
        let end = block_end(&text, m.end());
        text.replace_range(m.start()..end, "");
    }
    text
}

fn references(raw: &str) -> (Set, Set) {
    let text = strip_cfg_test(raw);
    let mut refs: Set = re!(r"\bcrate::([A-Za-z_][A-Za-z_0-9]*)")
        .captures_iter(&text)
        .map(|m| m[1].to_owned())
        .collect();
    for m in re!(r"\bcrate::\{").find_iter(&text) {
        let mut depth = 1;
        let mut outer = String::new();
        for c in text[m.end()..].chars() {
            match c {
                '{' => depth += 1,
                '}' => depth -= 1,
                _ if depth == 1 => outer.push(c),
                _ => {}
            }
            if depth == 0 {
                break;
            }
        }
        refs.extend(
            re!(r"(?:^|,)\s*([A-Za-z_][A-Za-z_0-9]*)")
                .captures_iter(&outer)
                .map(|m| m[1].to_owned()),
        );
    }
    let globs = re!(r"(?m)^use ([A-Za-z_][A-Za-z_0-9]*)::\*;")
        .captures_iter(&text)
        .map(|m| m[1].to_owned())
        .collect();
    (refs, globs)
}

fn modules(src: &Path, prefix: &str, files: &[(std::path::PathBuf, String)], all: &mut Graph, errors: &mut Set) {
    let files: Vec<_> = files.iter().filter(|(p, _)| p.starts_with(src)).collect();
    let names: Set = files
        .iter()
        .filter_map(|(p, _)| {
            let rel = p.strip_prefix(src).unwrap();
            let parent = rel.parent()?;
            if parent == Path::new("") {
                Some(rel.file_stem()?.to_string_lossy().into_owned())
            } else if rel.file_name()? == "mod.rs" && parent.components().count() == 1 {
                Some(source::slash(parent))
            } else {
                None
            }
        })
        .collect();
    let mut graph = Graph::new();
    let scanned: Vec<_> = names
        .par_iter()
        .map(|name| {
            let root = src.join(name);
            let file = root.with_extension("rs");
            let raw = files
                .iter()
                .filter(|(p, _)| *p == file || p.starts_with(&root))
                .map(|(_, s)| s.as_str())
                .collect::<Vec<_>>()
                .join("\n");
            (name, references(&raw))
        })
        .collect();
    for (name, (refs, globs)) in scanned {
        if prefix.is_empty() {
            for r in refs.difference(&names) {
                errors.insert(format!("root rust {name} -> crate::{r}"));
            }
        }
        if globs.contains("super") || globs.contains("crate") || name == "main" && !globs.is_disjoint(&names) {
            errors.insert(format!("glob rust {prefix}{name}"));
        }
        let edges: Set = refs
            .intersection(&names)
            .filter(|r| *r != name && !matches!(r.as_str(), "main" | "lib"))
            .cloned()
            .collect();
        all.insert(
            format!("{prefix}{name}"),
            edges.iter().map(|r| format!("{prefix}{r}")).collect(),
        );
        graph.insert(name.clone(), edges);
    }
    for c in cycles(&graph) {
        let label = prefix.replace('/', ": ");
        errors.insert(format!("cycle rust {label}{c}"));
    }
}

pub fn scan() -> Result<(Graph, Set)> {
    let mut paths = source::files("src", "rs")?;
    let mut crates = Vec::new();
    for item in fs::read_dir("crates")? {
        let folder = item?.path();
        let src = folder.join("src");
        paths.extend(source::files(&src, "rs")?);
        crates.push((src, format!("{}/", folder.file_name().unwrap().to_string_lossy())));
    }
    crate::memo::batch("rust", paths, |files| {
        let mut graph = Graph::new();
        let mut errors = Set::new();
        modules(Path::new("src"), "", files, &mut graph, &mut errors);
        for (src, prefix) in crates {
            modules(&src, &prefix, files, &mut graph, &mut errors);
        }
        Ok((graph, errors))
    })
}

fn normalize_rel(path: &Path) -> String {
    let mut prefix = String::new();
    let mut rooted = false;
    let mut parts = Vec::<String>::new();
    for comp in path.components() {
        match comp {
            std::path::Component::Prefix(p) => {
                prefix = p.as_os_str().to_string_lossy().replace('\\', "/");
            }
            std::path::Component::RootDir => rooted = true,
            std::path::Component::CurDir => {}
            std::path::Component::ParentDir => {
                parts.pop();
            }
            std::path::Component::Normal(s) => parts.push(s.to_string_lossy().into_owned()),
        }
    }
    let body = parts.join("/");
    if !prefix.is_empty() {
        if rooted {
            format!("{prefix}/{body}")
        } else {
            format!("{prefix}{body}")
        }
    } else if rooted {
        format!("/{body}")
    } else {
        body
    }
}

/// Resolve the transitive Cargo `path` dependency roots for `manifest` (e.g. `Cargo.toml`
/// returns the repo root plus `crates/pad`, `crates/voice`, and `crates/settings`). Skips `[dev-dependencies]`.
pub fn crate_roots(manifest: &Path) -> Result<Set> {
    crate_roots_with_dev(manifest, false)
}

/// Like `crate_roots`, optionally following `[dev-dependencies]` path deps (for test binaries).
pub fn crate_roots_with_dev(manifest: &Path, include_dev: bool) -> Result<Set> {
    let mut out = Set::new();
    let mut queue = vec![manifest.to_path_buf()];
    while let Some(toml) = queue.pop() {
        let dir = toml.parent().unwrap_or_else(|| Path::new(""));
        let rel = normalize_rel(dir);
        if !out.insert(rel) {
            continue;
        }
        let Ok(text) = source::read(&toml) else {
            continue;
        };
        let mut active = false;
        for raw in text.lines() {
            let line = raw.split('#').next().unwrap().trim();
            if line.is_empty() {
                continue;
            }
            if let Some(sec) = line.strip_prefix('[').and_then(|s| s.strip_suffix(']')) {
                let sec = sec.trim();
                active = sec == "dependencies"
                    || sec == "build-dependencies"
                    || sec.ends_with(".dependencies")
                    || sec.ends_with(".build-dependencies")
                    || (include_dev
                        && (sec == "dev-dependencies" || sec.ends_with(".dev-dependencies")));
                continue;
            }
            if !active {
                continue;
            }
            if let Some(m) = re!(r#"\bpath\s*=\s*"([^"]+)""#).captures(line) {
                let dep = dir.join(&m[1]).join("Cargo.toml");
                queue.push(dep);
            }
        }
    }
    Ok(out)
}

/// Follow out-of-line modules for ticket checks and targets with no recorded build yet.
pub fn visit_target(repo: &Path, root: &str, test: bool, mut visit: impl FnMut(&Path, &str)) -> Result<()> {
    let module = re!(r#"((?:#\[[^\]]*\]\s*)*)(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;"#);
    let path_attr = re!(r#"#\[path\s*=\s*"([^"]+)"\]"#);
    let mut seen = Set::new();
    let mut queue = vec![root.to_owned()];
    while let Some(file) = queue.pop() {
        let path = Path::new(&file);
        if !seen.insert(file.clone()) || !repo.join(path).is_file() {
            continue;
        }
        let text = source::read(repo.join(path))?;
        let text = if test { text } else { strip_cfg_test(&text) };
        visit(path, &text);
        let dir = path.parent().unwrap();
        let stem = path.file_stem().unwrap();
        let base = if file == root || stem == "mod" { dir.to_owned() } else { dir.join(stem) };
        for m in module.captures_iter(&text) {
            if !test && m[1].contains("#[cfg(test)]") {
                continue;
            }
            if let Some(p) = path_attr.captures(&m[1]) {
                queue.push(normalize_rel(&dir.join(&p[1])));
            } else {
                queue.push(source::slash(&base.join(format!("{}.rs", &m[2]))));
                queue.push(source::slash(&base.join(&m[2]).join("mod.rs")));
            }
        }
    }
    Ok(())
}

pub fn includes(path: &Path, text: &str) -> impl Iterator<Item = String> {
    re!(r#"\binclude(?:_str|_bytes)?!\s*\(\s*"([^"]+)"\s*,?\s*\)"#)
        .captures_iter(text)
        .map(move |cap| normalize_rel(&path.parent().unwrap().join(&cap[1])))
}

/// Map every `include_str!` / `include_bytes!` target referenced under `src` (including tests)
/// to the owning top-level Rust module(s) under `src` (e.g. `tools/panel_contract.txt` -> `agent`).
pub fn included_files(src: &Path) -> Result<BTreeMap<String, Set>> {
    let mut out = BTreeMap::<String, Set>::new();
    for path in source::files(src, "rs")? {
        let Ok(rel) = path.strip_prefix(src) else {
            continue;
        };
        let Some(first) = rel.components().next() else {
            continue;
        };
        let first = first.as_os_str().to_string_lossy();
        let module = first.strip_suffix(".rs").unwrap_or(&first).to_owned();
        let text = strip_comments(&source::read(&path)?);
        for target in includes(&path, &text) {
            if !target.is_empty() {
                out.entry(target).or_default().insert(module.clone());
            }
        }
    }
    Ok(out)
}

#[test]
fn cargo_crate_roots_match_workspace_manifests() -> Result<()> {
    let repo = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let prev = std::env::current_dir()?;
    // Parse directly from repo-relative manifests via a temporary path check.
    let companion = crate_roots(&repo.join("Cargo.toml"))?;
    let has = |roots: &Set, suffix: &str| {
        roots
            .iter()
            .any(|r| r == suffix || r.ends_with(&format!("/{suffix}")))
    };
    assert!(has(&companion, "crates/pad"));
    assert!(has(&companion, "crates/voice"));
    assert!(has(&companion, "crates/settings"));
    assert!(!has(&companion, "crates/setup"));
    let setup = crate_roots(&repo.join("crates/setup/Cargo.toml"))?;
    assert!(has(&setup, "crates/setup"));
    assert!(has(&setup, "crates/pad"));
    assert!(has(&setup, "crates/settings"));
    assert!(!has(&setup, "crates/voice"));

    let inc = included_files(&repo.join("src"))?;
    let has_inc = |suffix: &str, module: &str| {
        inc.iter()
            .any(|(k, mods)| (k == suffix || k.ends_with(&format!("/{suffix}"))) && mods.contains(module))
    };
    assert!(has_inc(".mcp.json", "mcp"));
    assert!(has_inc(".codex/config.toml", "mcp"));
    assert!(has_inc(".agents/plugins/wc/mcp_config.json", "mcp"));
    assert!(has_inc("tools/panel_contract.txt", "agent"));
    let _ = prev;
    Ok(())
}

#[test]
fn use_tree_and_test_block() {
    let (refs, globs) = references(concat!(
        "use crate::{x::{y,z},a}; // crate::b\n",
        "use super::*;\n",
        "#[cfg(test)] mod tests { fn f<'a>() { let _ = \" }\"; let _ = r#\"}\"#; let _ = '}'; let _ = '\\u{7fff}'; let _ = \"https://example.com\"; crate::c(); } }\n",
        "#[cfg(all(test, windows))] mod win_tests { fn g() { crate::d(); } }\n",
        "#[cfg(not(test))] fn prod() { crate::e(); }\n",
    ));
    assert_eq!(refs, Set::from(["x".into(), "a".into(), "e".into()]));
    assert!(globs.contains("super"));
}
