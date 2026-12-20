//! Repository policy for wc-dev lint, evaluated against the current checkout.
use crate::{graph::Set, plant, source::{self, read}};
use anyhow::{Context, Result, ensure};
use std::{
    collections::BTreeMap,
    fs,
    io::Write,
    path::Path,
    process::{Command, Stdio},
};

pub fn check() -> Result<()> {
    places_journal_prefix().context("places journal prefix")?;
    spell_author_labels()?;
    guidance()?;
    repository_paths()?;
    plants()?;
    no_scratch_paths()?;
    let files: Set = source::git(&["ls-files", "--cached", "--others", "--exclude-standard", "-z"])?
        .split_terminator('\0').map(String::from).collect();
    parts(&files)?;
    for path in files.iter().filter(|p| (p.starts_with("crates/wowsim-core/tests/") || p.starts_with("crates/wowsim-core/src/")) && p.ends_with(".rs")) {
        fixture_reads(&crate::rust::test_code(&read(path)?, path.starts_with("crates/wowsim-core/tests/"))).with_context(|| path.clone())?;
    }
    ticket_gates(&files)
}

fn places_journal_prefix() -> Result<()> {
    let writer = read("tools/places_pack.py")?;
    let (_, body) = writer.split_once("guard = \"\"\"").context("missing journal guard in tools/places_pack.py")?;
    let (guard, _) = body.split_once("\"\"\" if journal").context("missing journal guard in tools/places_pack.py")?;
    let lua = mlua::Lua::new();
    let run = |code: &str| lua.load(code).exec().map_err(|e| anyhow::anyhow!("{e}"));
    for file in ["Sources", "Fused"] {
        run(&read(format!("addon/Harvest_Checklist/{file}.lua"))?)?;
    }
    run(r#"
        manifest={install="000123",generation="Gen",cut=2,roots={[2]=77}}
        Harvest={Chunks=function() return manifest.cut,nil,manifest.install,manifest end}
        CompendiumPlaces={mine={schema=4,step=4,maps={},entries={},
            prefix={install="000123",generation="Gen",seq=2,root=77,sha256=string.rep("a",64)}}}
    "#)?;
    run(guard)?;
    run(r#"
        local header = CompendiumPlaces.mine
        assert(header.journal["000123"] == 2)
        manifest.generation = "other"
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
        manifest.generation, manifest.cut = "Gen", 1
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
        manifest.cut, manifest.roots[2] = 2, 78
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
    "#)
}

fn spell_author_labels() -> Result<()> {
    use rustpython_ast::{Constant, Expr, Stmt};
    use rustpython_parser::Parse;
    let path = "tools/spells_pack.py";
    let code = rustpython_ast::Suite::parse(&read(path)?, path)?;
    let pattern = code.iter().find_map(|stmt| {
        let Stmt::Assign(assign) = stmt else { return None };
        let [Expr::Name(name)] = assign.targets.as_slice() else { return None };
        if name.id.as_str() != "AUTHOR_LABEL" {
            return None;
        }
        let Expr::Call(call) = assign.value.as_ref() else { return None };
        let [Expr::Constant(value), Expr::Attribute(flags)] = call.args.as_slice() else { return None };
        let Constant::Str(pattern) = &value.value else { return None };
        (flags.attr.as_str() == "I").then_some(pattern)
    }).context("missing case-insensitive AUTHOR_LABEL in tools/spells_pack.py")?;
    let pattern = regex::RegexBuilder::new(pattern).case_insensitive(true).build()?;
    for label in ["Test of Faith", "Contest", "Light (Rank 2)", "Trial (Test of Strength)", "Alpha (Phase)"] {
        ensure!(!pattern.is_match(label), "{path}: AUTHOR_LABEL misclassifies {label}");
    }
    for label in ["(DNT) Add Threat", "Spell Name (dnt)", "(NYI)", "Magic ( PH )", "Light (TEST)"] {
        ensure!(pattern.is_match(label), "{path}: AUTHOR_LABEL misclassifies {label}");
    }
    Ok(())
}

const RECORDS: [&str; 5] = [
    "docs/history.md",
    "docs/looks.md",
    "docs/proposals",
    "docs/releases",
    "docs/reviews",
];

fn paths(args: &[&str]) -> Result<Set> {
    let exclusions = RECORDS.map(|r| format!(":(exclude){r}"));
    let mut args = args.to_vec();
    args.extend(exclusions.iter().map(String::as_str));
    Ok(source::git(&args)?.split_terminator('\0').map(String::from).collect())
}

fn unguarded(code: &str) -> bool {
    re!(r"[\w.-]+").find_iter(code).any(|m| {
        if !re!(r"(?i)^cargo(?:\.exe|\.py)?$").is_match(m.as_str()) {
            return false;
        }
        m.as_str() != "cargo"
            || !re!(r"(?:^|[^\w.-])wc-dev(?:\.exe)?[ \t]+$").is_match(&code[..m.start()])
            || re!(r"^\s+(?:test|t)\b").is_match(&code[m.end()..])
    })
}

fn examples(mut text: &str) -> impl Iterator<Item = &str> {
    std::iter::from_fn(move || {
        while let Some(m) = re!(r"(?m)\x60+|~{3,}|^(?: {4}|\t)[^\n]+").find(text) {
            text = &text[m.end()..];
            let delimiter = m.as_str();
            if delimiter.starts_with([' ', '\t']) {
                return Some(delimiter);
            }
            if let Some((code, tail)) = text.split_once(delimiter) {
                text = tail;
                return Some(code);
            }
        }
        None
    })
}

const LIMITS: [(&str, usize); 3] = [("rules.md", 22115), ("think.md", 3462), ("dev-load.md", 1212)];
fn check_doc(name: &str, text: &str, registry: &Set) -> Result<(), String> {
    let path = Path::new(name);
    for (file, limit) in LIMITS {
        if path.ends_with(file) && text.len() > limit {
            return Err(format!(
                "{file} actual {}, limit {limit}, delta +{}",
                text.len(),
                text.len() - limit
            ));
        }
    }
    if path.parent().is_some_and(|p| p.ends_with("agent")) {
        if let Some(m) = re!(r"[~～][ \t]*[+-]?[.]?[0-9]").find(text) {
            return Err(format!("numeric estimate at {}", m.start()));
        }
        if path.ends_with("code.md") {
            let blocks = re!(r"(?ms)^\x60{3}game_read-getters\n(.*?)^\x60{3}$").captures_iter(text).collect::<Vec<_>>();
            if blocks.len() != 1 {
                return Err("expected one getter reference".into());
            }
            let names = blocks[0][1].split_whitespace();
            if names.clone().count() != registry.len() || names.map(String::from).collect::<Set>() != *registry {
                return Err("getter mismatch".into());
            }
        }
    }
    if let Some(code) = examples(text).find(|code| unguarded(code)) {
        return Err(format!("unguarded command {code:?}"));
    }
    Ok(())
}

fn guidance() -> Result<()> {
    let docs = paths(&["ls-files", "-z", "--", "*.md"])?;
    let source = read("src/mcp/live.rs")?;
    let re = re!(r#"const GETTERS: &str = "([^"]+)";"#);
    let found = re.captures_iter(&source).collect::<Vec<_>>();
    ensure!(found.len() == 1, "expected one GETTERS registry in src/mcp/live.rs");
    let words = found[0][1].replace("\\\n", "");
    let registry = words.split_whitespace().map(String::from).collect::<Set>();
    ensure!(words.split_whitespace().count() == registry.len() && registry.len() == 58, "expected 58 distinct getters");
    for name in &docs {
        check_doc(name, &read(name)?, &registry).map_err(|e| anyhow::anyhow!("{name}: {e}"))?;
    }
    for (file, _) in LIMITS {
        ensure!(docs.contains(&format!("agent/{file}")), "missing agent/{file}");
    }
    ensure!(docs.contains("agent/code.md") && registry.contains("GetMoney"), "missing agent/code.md or GetMoney");
    Ok(())
}

#[test]
fn guidance_examples() {
    let registry = Set::from(["GetMoney".into()]);
    let code = "\x60\x60\x60game_read-getters\nGetMoney\n\x60\x60\x60";
    check_doc("agent/code.md", code, &registry).unwrap();
    let reject = |file: &str, text: &str, want: &str| {
        let err = check_doc(&format!("agent/{file}"), text, &registry).unwrap_err();
        assert!(err.contains(want), "{err}");
    };
    for (file, limit) in LIMITS {
        reject(file, &"x".repeat(limit + 1), "delta +1");
    }
    for replacement in ["GetWrong", "GetMoney GetMoney"] {
        reject(
            "code.md",
            &code.replace("GetMoney", replacement),
            "getter mismatch",
        );
    }
    check_doc(
        "agent/example.md",
        "Use \x60wc-dev cargo build\x60 and \x60wc-dev verify --suite workspace\x60.",
        &registry,
    )
    .unwrap();
    for cmd in [
        "cargo build",
        "wc-dev cargo build && cargo check",
        "cargo.py check",
        "wc-dev CARGO build",
        "cd x && cargo test",
        r#"& ".\cargo.exe" test"#,
        "other-wc-dev cargo build",
        "wc-dev cargo test",
        "wc-dev.exe cargo t",
    ] {
        reject("example.md", &format!("\x60{cmd}\x60"), "unguarded");
    }
    for text in [
        "\x60\x60\x60sh\ncargo test\n\x60\x60\x60",
        "    Cargo.exe build",
        "~~~ps1\nCARGO TEST\n~~~",
    ] {
        reject("example.md", text, "unguarded")
    }
    for text in ["~13 s", "～ -.1"] {
        reject("example.md", text, "numeric estimate")
    }
}

fn expand(path: &str, out: &mut Set) {
    let brace = re!(r"\{([^{}]*)\}");
    if let Some(m) = brace.captures(path) {
        for part in m[1].split(',') {
            let mut p = path.to_owned();
            p.replace_range(m.get(0).unwrap().range(), part);
            expand(&p, out)
        }
    } else {
        out.insert(path.into());
    }
}

// Match fences on complete lines and inline runs within a paragraph.
fn spans(text: &str) -> impl Iterator<Item = &str> {
    let mut pos = 0;
    std::iter::from_fn(move || {
        while let Some(at) = text[pos..].find('`') {
            let start = pos + at;
            pos = start + text[start..].bytes().take_while(|&b| b == b'`').count();
            let ticks = &text[start..pos];
            if ticks.len() >= 3 && (start == 0 || text.as_bytes()[start - 1] == b'\n') {
                if let Some((_, body)) = text[pos..].split_once('\n') {
                    let mut end = 0;
                    for line in body.split_inclusive('\n') {
                        if line.trim_end_matches('\n') == ticks {
                            pos = text.len() - body.len() + end + line.len();
                            return Some(&body[..end]);
                        }
                        end += line.len();
                    }
                }
            }
            let Some((body, tail)) = text[pos..].split_once('`') else {
                break;
            };
            if body.starts_with('\n') || body.ends_with('\n') || body.contains("\n\n") {
                continue;
            }
            if tail.bytes().take_while(|&b| b == b'`').count() + 1 == ticks.len() {
                pos += body.len() + ticks.len();
                return Some(body);
            }
        }
        None
    })
}
fn references(text: &str, roots: &Set) -> Set {
    let option = re!(r"^--[\w-]+=");
    let suffix = re!(r":(?:\d[\d,-]*|:[\w:]+)$");
    let mut out = Set::new();
    for span in spans(text) {
        for token in span.split_whitespace() {
            let path = option.replace(token, "").trim_matches(['\'', '"']).replace('\\', "/");
            let path = path.strip_prefix("./").unwrap_or(&path);
            if !path.contains('<') && path.split_once('/').is_some_and(|(dir, _)| roots.contains(dir)) {
                expand(suffix.replace(path, "").trim_end_matches('/'), &mut out);
            }
        }
    }
    out
}

fn missing(paths: impl IntoIterator<Item = String>) -> Result<Set> {
    let mut absent = Set::new();
    for path in paths {
        if glob::glob(&path)?.next().transpose()?.is_none() {
            absent.insert(path);
        }
    }
    if !absent.is_empty() {
        let mut child = Command::new("git")
            .args(["check-ignore", "--no-index", "--stdin", "-z"])
            .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn()?;
        let mut input = child.stdin.take().unwrap();
        for path in &absent {
            write!(input, "{path}\0{path}/_\0")?;
        }
        drop(input);
        let out = child.wait_with_output()?;
        ensure!(matches!(out.status.code(), Some(0 | 1)), "git check-ignore failed");
        for name in String::from_utf8(out.stdout)?.split_terminator('\0') {
            absent.remove(name.trim_end_matches("/_"));
        }
    }
    Ok(absent)
}

fn has_rust_header(text: &str) -> bool {
    let mut found = false;
    for line in text.trim_start_matches('\u{feff}').lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with("#![") {
            continue;
        }
        if let Some(doc) = trimmed.strip_prefix("//!") {
            if !doc.trim().is_empty() {
                found = true;
            }
            continue;
        }
        break;
    }
    found
}

fn has_toc_notes(text: &str) -> bool {
    for line in text.trim_start_matches('\u{feff}').lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let Some(comment) = trimmed.strip_prefix('#') else {
            break;
        };
        if let Some((key, value)) = comment.strip_prefix('#').and_then(|rest| rest.split_once(':')) {
            if key.trim() == "Notes" && !value.trim().is_empty() {
                return true;
            }
        }
    }
    false
}

fn rust_header(path: &str) -> Result<()> {
    ensure!(has_rust_header(&read(path)?), "{path}: missing //! header");
    Ok(())
}

fn check_part(part: &str) -> Result<()> {
    if let Some(name) = part.strip_prefix("addon/") {
        let toc = format!("{part}/{name}.toc");
        ensure!(has_toc_notes(&read(&toc)?), "{toc}: missing ## Notes: header");
    } else if part.starts_with("crates/") {
        let mut found = false;
        for rel in ["src/lib.rs", "src/main.rs"] {
            let entry = format!("{part}/{rel}");
            if Path::new(&entry).is_file() {
                rust_header(&entry)?;
                found = true;
            }
        }
        ensure!(found, "{part}: missing entry file (src/lib.rs or src/main.rs)");
    } else {
        rust_header(part)?;
    }
    Ok(())
}

#[test]
fn entry_headers() {
    for valid in [
        "//! Summary.\nfn main() {}\n",
        "\u{feff}//! Summary.\n",
        "#![allow(dead_code)]\n//!\n//! Summary.\npub mod a;\n",
    ] {
        assert!(has_rust_header(valid), "expected rust header: {valid:?}");
    }
    for invalid in [
        "",
        "pub mod a;\n",
        "// Regular comment.\nfn main() {}\n",
        "//!\n//!\nfn main() {}\n",
        "use std::io;\n//! Too late.\n",
    ] {
        assert!(!has_rust_header(invalid), "unexpected rust header: {invalid:?}");
    }
    for valid in [
        "## Interface: 16001\n## Notes: Summary.\n\nMain.lua\n",
        "\u{feff}## Notes: Summary.\n",
    ] {
        assert!(has_toc_notes(valid), "expected toc notes: {valid:?}");
    }
    for invalid in [
        "",
        "## Interface: 16001\nMain.lua\n",
        "## Notes:   \nMain.lua\n",
        "Main.lua\n## Notes: After files.\n",
    ] {
        assert!(!has_toc_notes(invalid), "unexpected toc notes: {invalid:?}");
    }
}

fn parts(files: &Set) -> Result<()> {
    let mut found = Set::new();
    for file in files {
        let segs: Vec<&str> = file.split('/').collect();
        match segs.as_slice() {
            ["addon" | "crates", dir, _, ..] => {
                found.insert(format!("{}/{dir}", segs[0]));
            }
            ["src", name] | ["src", "agent", "engine", name] if name.ends_with(".rs") => {
                found.insert(file.clone());
            }
            _ => {}
        }
    }
    ensure!(!found.is_empty(), "no repository parts found");
    let missing: Vec<_> = found.iter().filter_map(|p| check_part(p).err()).collect();
    ensure!(missing.is_empty(), "parts missing entry-file headers:\n{}",
        missing.iter().map(ToString::to_string).collect::<Vec<_>>().join("\n"));
    Ok(())
}

fn repository_paths() -> Result<()> {
    for r in RECORDS {
        ensure!(Path::new(r).exists(), "missing record {r}");
    }
    let roots = source::git(&["ls-tree", "-d", "--name-only", "-z", "HEAD"])?
        .split_terminator('\0').map(String::from).collect();
    let spans = [
        "src/{main,run}.rs",
        "src/main.rs:12",
        "addon/WowCompanion_Walk*/",
        "docs/releases/v<version>.md",
        "docs/wow-ui-source",
        "crates/wc-dev/target/bin/wc-dev.exe",
        "tools/no_such_tool.py",
        "src/{main,no_such}.rs",
        "docs/no_such/",
        "python -I tools/guard.py tools/no_such_test.py",
        "wc-dev cargo build --manifest-path=crates/wrong/Cargo.toml",
        "worker/no_such.py",
        "assets/no_such.png",
        ".github/workflows/no_such.yml",
        "python tools/missing.py\n//! tools/also_missing.py --check",
    ];
    let example = format!(
        "A literal \x60 in source\n\ntools/outside.py\n\n\x60{}\x60\n\x60\x60\x60sh\npython tools/guard.py\n\npython tools/fenced.py\n\x60\x60\x60",
        spans.join("\x60 \x60")
    );
    let refs = references(&example, &roots);
    for want in ["tools/guard.py", "src/run.rs", "src/main.rs", "docs/wow-ui-source"] {
        ensure!(refs.contains(want), "missing reference {want}");
    }
    ensure!(
        missing(refs)? ==
        [
            "tools/no_such_tool.py",
            "src/no_such.rs",
            "docs/no_such",
            "tools/no_such_test.py",
            "worker/no_such.py",
            "assets/no_such.png",
            ".github/workflows/no_such.yml",
            "tools/missing.py",
            "tools/also_missing.py",
            "tools/fenced.py",
            "crates/wrong/Cargo.toml"
        ]
        .map(String::from)
        .into(), "repository path self-check failed"
    );
    let files = paths(&["grep", "-I", "-l", "-z", "-F", "\x60", "--", "."])?;
    ensure!(files.contains("CLAUDE.md"), "missing references in CLAUDE.md");
    let mut sources = BTreeMap::<String, Set>::new();
    for file in files {
        for path in references(&read(&file)?, &roots) {
            sources.entry(path).or_default().insert(file.clone());
        }
    }
    let gone = missing(sources.keys().cloned())?;
    ensure!(gone.is_empty(), "missing repository paths:\n{}", gone.iter()
        .map(|p| format!("{p} in {}", crate::graph::join(&sources[p], ", ")))
        .collect::<Vec<_>>().join("\n"));
    Ok(())
}

fn plants() -> Result<()> {
    let patches = glob::glob("tools/plants/**/*.patch")?.collect::<Result<Vec<_>, _>>()?;
    ensure!(!patches.is_empty(), "missing plant patches");
    let mut stale = Vec::new();
    for patch in patches {
        for path in plant::patched(&patch)? {
            if Path::new(&path).is_file() {
                fs::read(&path).with_context(|| path)?;
            }
        }
        let check = Command::new("git").args(["apply", "--check"]).arg(&patch).output()?;
        if !check.status.success() {
            stale.push(format!("{} {}", patch.display(), String::from_utf8_lossy(&check.stderr)));
        }
    }
    ensure!(stale.is_empty(), "{}", stale.join("\n"));
    Ok(())
}

fn no_scratch_paths() -> Result<()> {
    let needle = ["wc", "think"].join("-");
    let out = Command::new("git")
        .args(["grep", "-I", "-n", "-F", &needle, "--", "*.rs", "*.py", "*.ps1", "*.lua"])
        .output()?;
    ensure!(matches!(out.status.code(), Some(0 | 1)), "git grep failed: {}", String::from_utf8_lossy(&out.stderr));
    ensure!(!out.status.success(), "tracked code references scratch folder:\n{}", String::from_utf8_lossy(&out.stdout));
    Ok(())
}

fn fixture_reads(text: &str) -> Result<()> {
    let forbidden = re!(r"(?x)
        \bfs\s*(?:as\b|::\s*(?:\{|\*|read\w*|exists|metadata|symlink_metadata|canonicalize|copy|hard_link|File\s+as\b))
        |\bFile\s*::\s*(?:open|options)\b
        |\b(?:OpenOptions|from_path)\b
        |(?:\b(?:Path|PathBuf)\s*::|\.)\s*(?:try_exists|exists|is_file|is_dir|is_symlink|metadata|read_dir|canonicalize|symlink_metadata|read_link)\b");
    if let Some(found) = forbidden.find(text) {
        anyhow::bail!("route fixture reads through wowsim_core::record, found {}", found.as_str());
    }
    Ok(())
}

#[test]
fn fixture_reads_require_the_simulator_recorder() {
    for direct in ["std::fs::read(x)", "fs :: read_to_string(x)", "use std::fs::{read as file};",
        "use std::fs as disk;", "File::open(x)", "use std::fs::File as F;", "Path::exists(x)", "path.exists()", "dir.read_dir()"] {
        assert!(fixture_reads(direct).is_err(), "{direct}");
    }
    let unit = "#[test] fn checks() { fs::exists(path); }";
    assert!(fixture_reads(&crate::rust::test_code(unit, false)).is_err());
    let source = "record::read(path)?; fs::write(out, \"fs::read(fake)\")?;";
    fixture_reads(&crate::rust::test_code(source, true)).unwrap();
}

// The simulator's recording attribute wraps the ticket attribute.
fn ticket_gates(files: &Set) -> Result<()> {
    let root_shape = re!(r"^(src/(lib|main)\.rs|src/bin/[^/]+\.rs|tests/[^/]+\.rs|tests/[^/]+/main\.rs)$");
    let test_attr = re!(r"(?m)^\s*#\[test\]");
    let gate = re!(r"(?m)^\s*(#\[cfg\(test\)\]\s*)?#\[macro_use\]\s*extern crate wc_tickets(_macros)?;");
    let sim_gate = re!(r"(?m)^\s*#\[macro_use\]\s*extern crate wowsim_harness;");
    let mut wrong = Vec::new();
    let packages: Vec<_> = files.iter().filter_map(|f| f.strip_suffix("Cargo.toml")).collect();
    for &package in &packages {
        if !read(format!("{package}Cargo.toml"))?.lines().any(|l| l.trim() == "[package]") {
            continue;
        }
        let roots = files.iter().filter(|f| {
            f.strip_prefix(package).is_some_and(|rel| root_shape.is_match(rel)) && owned_by(package, f, &packages)
        });
        for root_file in roots {
            let mut tests = false;
            crate::rust::visit_target(Path::new(""), root_file, true, |_, text| tests |= test_attr.is_match(text))?;
            let gate = if package == "crates/wowsim-core/" { sim_gate } else { gate };
            if tests != gate.is_match(&read(root_file)?) {
                wrong.push(format!("{root_file}: {}", if tests { "tests without the gate" } else { "the gate without tests" }));
            }
        }
    }
    ensure!(wrong.is_empty(), "{}", wrong.join("\n"));
    Ok(())
}

/// Whether `file` belongs to `package` rather than to a package nested inside it.
fn owned_by(package: &str, file: &str, packages: &[&str]) -> bool {
    !packages.iter().any(|&dir| dir.len() > package.len() && dir.starts_with(package) && file.starts_with(dir))
}
