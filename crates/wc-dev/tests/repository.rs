#[macro_use]
extern crate wc_tickets;

use fancy_regex::Regex as Pattern;
use regex::Regex;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::Write,
    path::Path,
    process::{Command, Stdio},
    sync::LazyLock,
};
type Set = BTreeSet<String>;

#[test]
fn places_journal_prefix() -> mlua::Result<()> {
    let writer = read("tools/places_pack.py");
    let (_, body) = writer.split_once("guard = \"\"\"").unwrap();
    let (guard, _) = body.split_once("\"\"\" if journal").unwrap();
    let lua = mlua::Lua::new();
    for file in ["Sources", "Fused"] {
        lua.load(read(&format!("addon/Harvest_Checklist/{file}.lua"))).exec()?;
    }
    lua.load(r#"
        manifest={install="000123",generation="Gen",cut=2,roots={[2]=77}}
        Harvest={Chunks=function() return manifest.cut,nil,manifest.install,manifest end}
        CompendiumPlaces={mine={schema=4,step=4,maps={},entries={},
            prefix={install="000123",generation="Gen",seq=2,root=77,sha256=string.rep("a",64)}}}
    "#).exec()?;
    lua.load(guard).exec()?;
    lua.load(r#"
        local header = CompendiumPlaces.mine
        assert(header.journal["000123"] == 2)
        manifest.generation = "other"
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
        manifest.generation, manifest.cut = "Gen", 1
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
        manifest.cut, manifest.roots[2] = 2, 78
        assert(not header.journal and not HarvestChecklist.Fused.Packs())
    "#).exec()
}

#[test]
fn spell_author_labels() {
    use rustpython_ast::{Constant, Expr, Stmt};
    use rustpython_parser::Parse;
    let path = "tools/spells_pack.py";
    let code = rustpython_ast::Suite::parse(&read(path), path).unwrap();
    let pattern = code.iter().find_map(|stmt| {
        let Stmt::Assign(assign) = stmt else { return None };
        let [Expr::Name(name)] = assign.targets.as_slice() else { return None };
        if name.id.as_str() != "AUTHOR_LABEL" {
            return None;
        }
        let Expr::Call(call) = assign.value.as_ref() else { return None };
        let [Expr::Constant(value), Expr::Attribute(flags)] = call.args.as_slice() else { return None };
        let Constant::Str(pattern) = &value.value else { return None };
        assert_eq!(flags.attr.as_str(), "I");
        Some(regex::RegexBuilder::new(pattern).case_insensitive(true).build().unwrap())
    }).expect("missing spell author label expression");
    for label in ["Test of Faith", "Contest", "Light (Rank 2)", "Trial (Test of Strength)", "Alpha (Phase)"] {
        assert!(!pattern.is_match(label), "{label}");
    }
    for label in ["(DNT) Add Threat", "Spell Name (dnt)", "(NYI)", "Magic ( PH )", "Light (TEST)"] {
        assert!(pattern.is_match(label), "{label}");
    }
}

const RECORDS: [&str; 5] = [
    "docs/history.md",
    "docs/looks.md",
    "docs/proposals",
    "docs/releases",
    "docs/reviews",
];

fn root() -> &'static Path {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
}
fn git() -> Command {
    let mut c = Command::new("git");
    c.current_dir(root());
    c
}
fn paths(args: &[&str], input: &str) -> Set {
    let mut cmd = git();
    cmd.args(args);
    if matches!(args[0], "grep" | "ls-files") {
        cmd.args(RECORDS.map(|r| format!(":(exclude){r}")));
    }
    let mut child = cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
    child.stdin.take().unwrap().write_all(input.as_bytes()).unwrap();
    let out = child.wait_with_output().unwrap();
    assert!(out.status.success() || matches!(args[0], "grep" | "check-ignore") && out.status.code() == Some(1));
    String::from_utf8(out.stdout)
        .unwrap()
        .split_terminator('\0')
        .map(String::from)
        .collect()
}
fn read(name: &str) -> String {
    fs::read_to_string(root().join(name))
        .unwrap_or_else(|e| panic!("{name} {e}"))
        .replace("\r\n", "\n")
}

const LIMITS: [(&str, usize); 3] = [("rules.md", 22115), ("think.md", 3462), ("dev-load.md", 1212)];
fn check(name: &str, text: &str, registry: &Set) -> Result<(), String> {
    static ESTIMATE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[~～][ \t]*[+-]?[.]?[0-9]").unwrap());
    static GETTERS: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"(?ms)^\x60{3}game_read-getters\n(.*?)^\x60{3}$").unwrap());
    static EXAMPLES: LazyLock<Pattern> =
        LazyLock::new(|| Pattern::new(r"(?ms)(\x60+|~{3,})(.+?)\1|^(?: {4}|\t)([^\n]+)").unwrap());
    static GUARDED: LazyLock<Pattern> =
        LazyLock::new(|| Pattern::new(r"(?<![\w.-])wc-dev(?:\.exe)?[ \t]+cargo\b(?!\s+(?:test|t)\b)").unwrap());
    static CARGO: LazyLock<Pattern> =
        LazyLock::new(|| Pattern::new(r"(?i)(?<![\w.-])cargo(?:\.exe|\.py)?(?![\w.-])").unwrap());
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
        if let Some(m) = ESTIMATE.find(text) {
            return Err(format!("numeric estimate at {}", m.start()));
        }
        if path.ends_with("code.md") {
            let blocks = GETTERS.captures_iter(text).collect::<Vec<_>>();
            if blocks.len() != 1 {
                return Err("expected one getter reference".into());
            }
            let names = blocks[0][1].split_whitespace();
            if names.clone().count() != 58 || names.map(String::from).collect::<Set>() != *registry {
                return Err("getter mismatch".into());
            }
        }
    }
    for m in EXAMPLES.captures_iter(text) {
        let m = m.unwrap();
        let code = m.get(2).or_else(|| m.get(3)).unwrap().as_str();
        if CARGO.is_match(&GUARDED.replace_all(code, "")).unwrap() {
            return Err(format!("unguarded command {code:?}"));
        }
    }
    Ok(())
}

#[test]
fn agent_ergonomics() {
    let docs = paths(&["ls-files", "-z", "--", "*.md"], "");
    let source = read("src/mcp/live.rs");
    let re = Regex::new(r#"const GETTERS: &str = "([^"]+)";"#).unwrap();
    let found = re.captures_iter(&source).collect::<Vec<_>>();
    assert_eq!(found.len(), 1);
    let words = found[0][1].replace("\\\n", "");
    let registry = words.split_whitespace().map(String::from).collect::<Set>();
    assert_eq!((words.split_whitespace().count(), registry.len()), (58, 58));
    for name in &docs {
        check(name, &read(name), &registry).unwrap_or_else(|e| panic!("{name} {e}"))
    }
    let reject = |file: &str, text: &str, want: &str| {
        let err = check(&format!("agent/{file}"), text, &registry).unwrap_err();
        assert!(err.contains(want), "{err}");
    };
    for (file, limit) in LIMITS {
        let path = format!("agent/{file}");
        assert!(docs.contains(&path));
        let mut text = read(&path);
        text.push_str(&"x".repeat(limit + 1 - text.len()));
        reject(file, &text, "delta +1");
    }
    assert!(docs.contains("agent/code.md"));
    for replacement in ["GetWrong", "GetMoney GetMoney"] {
        reject(
            "code.md",
            &read("agent/code.md").replace("GetMoney", replacement),
            "getter mismatch",
        );
    }
    check(
        "agent/example.md",
        "Use \x60wc-dev cargo build\x60 and \x60wc-dev verify --suite workspace\x60.",
        &registry,
    )
    .unwrap();
    for cmd in [
        "cargo build",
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
    static BRACE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\{([^{}]*)\}").unwrap());
    if let Some(m) = BRACE.captures(path) {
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
    static OPTION: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^--[\w-]+=").unwrap());
    static SUFFIX: LazyLock<Regex> = LazyLock::new(|| Regex::new(r":(?:\d[\d,-]*|:[\w:]+)$").unwrap());
    let mut out = Set::new();
    for span in spans(text) {
        for token in span.split_whitespace() {
            let path = OPTION.replace(token, "").trim_matches(['\'', '"']).replace('\\', "/");
            let path = path.strip_prefix("./").unwrap_or(&path);
            if !path.contains('<') && path.split_once('/').is_some_and(|(dir, _)| roots.contains(dir)) {
                expand(SUFFIX.replace(path, "").trim_end_matches('/'), &mut out);
            }
        }
    }
    out
}

fn missing(paths_to_check: impl IntoIterator<Item = String>) -> Set {
    let mut absent = Set::new();
    for path in paths_to_check {
        if glob::glob(root().join(&path).to_str().unwrap())
            .unwrap()
            .next()
            .is_none()
        {
            absent.insert(path);
        }
    }
    if !absent.is_empty() {
        let input = absent.iter().map(|p| format!("{p}\0{p}/_\0")).collect::<String>();
        for name in paths(&["check-ignore", "--no-index", "--stdin", "-z"], &input) {
            absent.remove(name.trim_end_matches("/_"));
        }
    }
    absent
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

fn check_part(part: &str) -> Vec<String> {
    if let Some(name) = part.strip_prefix("addon/") {
        let toc = format!("{part}/{name}.toc");
        let path = root().join(&toc);
        return if !path.is_file() {
            vec![format!("{part}: missing entry file {toc}")]
        } else if !has_toc_notes(&read(&toc)) {
            vec![format!("{toc}: missing ## Notes: header")]
        } else {
            Vec::new()
        };
    }
    if part.starts_with("crates/") {
        let entries: Vec<String> = ["src/lib.rs", "src/main.rs"]
            .into_iter()
            .map(|rel| format!("{part}/{rel}"))
            .filter(|rel| root().join(rel).is_file())
            .collect();
        if entries.is_empty() {
            return vec![format!("{part}: missing entry file (src/lib.rs or src/main.rs)")];
        }
        return entries
            .into_iter()
            .filter(|entry| !has_rust_header(&read(entry)))
            .map(|entry| format!("{entry}: missing //! header"))
            .collect();
    }
    if !has_rust_header(&read(part)) {
        vec![format!("{part}: missing //! header")]
    } else {
        Vec::new()
    }
}

#[test]
fn parts() {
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
    // Enumerate tracked and unignored files via git rather than raw filesystem globs so leftover
    // gitignored `target/` folders after a branch switch never masquerade as live crates.
    let mut found = Set::new();
    for file in paths(&["ls-files", "--cached", "--others", "--exclude-standard", "-z", "addon", "crates", "src"], "") {
        let segs: Vec<&str> = file.split('/').collect();
        match segs.as_slice() {
            ["addon" | "crates", dir, _, ..] => {
                found.insert(format!("{}/{dir}", segs[0]));
            }
            ["src", name] if name.ends_with(".rs") => {
                found.insert(file);
            }
            ["src", "agent", "engine", name] if name.ends_with(".rs") => {
                found.insert(file);
            }
            _ => {}
        }
    }
    assert!(!found.is_empty());
    let found: Vec<String> = found.into_iter().collect();
    let mut missing: Vec<String> = wc_tickets::par_map_init(&found, usize::MAX, || (), |_, _, part| check_part(part))
        .into_iter()
        .flatten()
        .collect();
    missing.sort();
    assert!(missing.is_empty(), "parts missing entry-file header:\n{}", missing.join("\n"));
}

#[test]
fn repository_paths() {
    for r in RECORDS {
        assert!(root().join(r).exists())
    }
    let roots = paths(&["ls-tree", "-d", "--name-only", "-z", "HEAD"], "");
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
        assert!(refs.contains(want), "{want}")
    }
    assert_eq!(
        missing(refs),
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
        .into()
    );
    let files = paths(&["grep", "-I", "-l", "-z", "-F", "\x60", "--", "."], "");
    assert!(files.contains("CLAUDE.md"));
    let mut sources = BTreeMap::<String, Set>::new();
    for file in files {
        for path in references(&read(&file), &roots) {
            sources.entry(path).or_default().insert(file.clone());
        }
    }
    let gone = missing(sources.keys().cloned());
    assert!(
        gone.is_empty(),
        "{:?}",
        gone.iter().map(|p| (p, &sources[p])).collect::<Vec<_>>()
    );
}
#[test]
fn plants() {
    let patches = glob::glob(root().join("tools/plants/**/*.patch").to_str().unwrap())
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap();
    assert!(!patches.is_empty());
    let stale: Vec<String> = wc_tickets::par_map_init(&patches, usize::MAX, || (), |_, _, patch| {
        let out = git().args(["apply", "--numstat", "-z"]).arg(patch).output().unwrap();
        assert!(out.status.success());
        let mut records = out.stdout.strip_suffix(&[0]).unwrap().split(|b| *b == 0);
        while let Some(record) = records.next() {
            let path = record.splitn(3, |b| *b == b'\t').nth(2).unwrap();
            let targets = if path.is_empty() {
                vec![records.next().unwrap(), records.next().unwrap()]
            } else {
                vec![path]
            };
            for target in targets {
                let p = root().join(std::str::from_utf8(target).unwrap());
                if p.is_file() {
                    fs::read(p).unwrap();
                }
            }
        }
        let check = git().args(["apply", "--check"]).arg(patch).output().unwrap();
        (!check.status.success()).then(|| format!("{} {}", patch.display(), String::from_utf8_lossy(&check.stderr)))
    })
    .into_iter()
    .flatten()
    .collect();
    assert!(stale.is_empty(), "{}", stale.join("\n"));
}

/// No tracked source file may hardcode the old scratch directory: deleting scratch must never
/// break builds or tests on base.
#[test]
fn no_scratch_paths() {
    let needle = ["wc", "think"].join("-");
    let out = git()
        .args(["grep", "-I", "-n", "-F", &needle, "--", "*.rs", "*.py", "*.ps1", "*.lua"])
        .output()
        .unwrap();
    let hits = String::from_utf8_lossy(&out.stdout);
    assert!(hits.trim().is_empty(), "tracked code references scratch folder:\n{hits}");
}

/// Every test holds a CPU ticket while it runs: a target whose modules declare a `#[test]` takes
/// `wc_tickets`' `#[test]` at its root (`#[macro_use] extern crate wc_tickets;`), and a target
/// without tests has no such line (the compiler would call it unused).
#[test]
fn every_test_holds_a_cpu_ticket() {
    let files = paths(&["ls-files", "--cached", "--others", "--exclude-standard", "-z", "--", "*.rs", "*Cargo.toml"], "");
    let packages: Vec<&str> = files
        .iter()
        .filter_map(|f| f.strip_suffix("Cargo.toml"))
        .filter(|dir| read(&format!("{dir}Cargo.toml")).lines().any(|l| l.trim() == "[package]"))
        .collect();
    let root_shape = Regex::new(r"^(src/(lib|main)\.rs|src/bin/[^/]+\.rs|tests/[^/]+\.rs|tests/[^/]+/main\.rs)$").unwrap();
    let module = Regex::new(r#"((?:#\[[^\]]*\]\s*)*)(?:pub(?:\([^)]*\))?\s+)?mod\s+(\w+)\s*;"#).unwrap();
    let path_attr = Regex::new(r#"#\[path\s*=\s*"([^"]+)"\]"#).unwrap();
    let test_attr = Regex::new(r"(?m)^\s*#\[test\]").unwrap();
    let gate = Regex::new(r"(?m)^\s*(#\[cfg\(test\)\]\s*)?#\[macro_use\]\s*extern crate wc_tickets(_macros)?;").unwrap();
    let mut wrong = Vec::new();
    for package in packages {
        let roots = files.iter().filter(|f| {
            f.strip_prefix(package).is_some_and(|rel| root_shape.is_match(rel)) && owned_by(package, f, &files)
        });
        for root_file in roots {
            // The target's modules: `mod name;` resolved as rustc does, `#[path]` included.
            let (mut seen, mut queue, mut tests) = (Set::new(), vec![root_file.clone()], false);
            while let Some(file) = queue.pop() {
                if !seen.insert(file.clone()) || !root().join(&file).is_file() {
                    continue;
                }
                let text = read(&file);
                tests |= test_attr.is_match(&text);
                let dir = file.rsplit_once('/').map_or("", |(d, _)| d);
                let stem = file.rsplit('/').next().unwrap().trim_end_matches(".rs");
                let owns_dir = file == *root_file || stem == "mod";
                let base = if owns_dir { dir.to_string() } else { join(dir, stem) };
                for m in module.captures_iter(&text) {
                    if let Some(p) = path_attr.captures(&m[1]) {
                        queue.push(join(dir, &p[1]));
                    } else {
                        queue.push(join(&base, &format!("{}.rs", &m[2])));
                        queue.push(join(&base, &format!("{}/mod.rs", &m[2])));
                    }
                }
            }
            if tests != gate.is_match(&read(root_file)) {
                wrong.push(format!("{root_file}: {}", if tests { "tests without the gate" } else { "the gate without tests" }));
            }
        }
    }
    assert!(wrong.is_empty(), "{}", wrong.join("\n"));
}

/// Whether `file` belongs to `package` rather than to a package nested inside it.
fn owned_by(package: &str, file: &str, files: &Set) -> bool {
    !files.iter().any(|f| {
        f.strip_suffix("Cargo.toml").is_some_and(|dir| dir.len() > package.len() && dir.starts_with(package) && file.starts_with(dir))
    })
}

fn join(dir: &str, rel: &str) -> String {
    if dir.is_empty() { rel.to_string() } else { format!("{dir}/{rel}") }
}
