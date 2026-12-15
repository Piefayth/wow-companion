//! Only selected public fields reach an activity label. Never echo a shell argument list.
use std::sync::LazyLock;
use regex::Regex;
use crate::stream::clip;
use super::{Progress, Tool, progress::LABEL};

fn sensitive(text: &str) -> bool {
    static UNSAFE: LazyLock<Regex> = LazyLock::new(|| Regex::new(concat!(
        r"(?i)bearer\b|\bsk-|gh[pousr]_|github_pat_|authorization|(?:api|access)[_-]?key|",
        r"password|passwd|token\b|secret\b|cookie\b|://|^[a-z0-9+/_-]{32,}={0,2}$|",
        r"[\r\n]|<<|(?:^|\s)-(?:c|e|command|encodedcommand)\s"
    )).unwrap());
    UNSAFE.is_match(text)
}

fn short(text: &str) -> String {
    // Check the whole display value before clipping, including blobs inside punctuation.
    static BLOB: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[A-Za-z0-9+/_-]{32}").unwrap());
    if sensitive(text) || BLOB.is_match(text) { return String::new() }
    clip(text.trim(), 64, false).0
}

pub(super) fn file(path: &str) -> String {
    if path.contains(['?', '#']) || sensitive(path) { return String::new() }
    let mut parts = path.trim_end_matches(['/', '\\']).rsplit(['/', '\\']);
    let name = parts.next().unwrap();
    if matches!(name.to_ascii_lowercase().as_str(),
        "mod.rs" | "lib.rs" | "init.lua" | "tiles.lua" | "map.lua" | "readme.md" | "cargo.toml")
    {
        if let Some(parent) = parts.next().filter(|s| !s.is_empty() && !s.ends_with(':')) {
            return short(&format!("{parent}/{name}"));
        }
    }
    short(name)
}

pub(super) fn edits<'a>(paths: impl Iterator<Item = &'a str>) -> String {
    let mut names = paths.map(file).filter(|s| !s.is_empty());
    let Some(first) = names.next() else { return "Editing files".into() };
    let Some(second) = names.next() else { return format!("Editing {first}") };
    let count = names.count() + 1;
    let space = LABEL - "Editing ".len();
    if count == 1 && first.len() + second.len() + 2 <= space {
        format!("Editing {first}, {second}")
    } else {
        let more = format!(" (+{count})");
        format!("Editing {}{more}", clip(&first, space - more.len(), false).0)
    }
}

pub(super) fn search(pattern: &str, path: &str, glob: bool) -> String {
    let pattern = clip(&short(pattern), LABEL - "Searching \"\"".len(), false).0;
    let mut label = match (glob, pattern.is_empty()) {
        (true, true) => "Finding files".into(),
        (true, false) => format!("Finding {pattern}"),
        (false, true) => "Searching".into(),
        (false, false) => format!("Searching \"{pattern}\""),
    };
    let target = file(path);
    if !target.is_empty() { label.push_str(&format!(" in {target}")); }
    label
}

pub(super) fn web(query: &str) -> String {
    let query = short(query);
    if query.is_empty() { "Web search".into() } else { format!("Web search: {query}") }
}

pub(super) fn fetch(url: &str) -> String {
    let host = url::Url::parse(url).ok().and_then(|u| u.host_str().map(short)).unwrap_or_default();
    format!("Fetching {host}")
}

pub(super) fn helper(id: &str, role: &str, progress: &mut dyn FnMut(Progress)) {
    let role = short(role);
    let row = (!role.is_empty()).then_some(role.as_str());
    let label = row.map_or_else(|| "Helper".into(), |role| format!("Helper: {role}"));
    progress(Progress::Start { id, tool: Tool::Helper, label: &label, row });
}

pub(super) fn child_summary(id: &str, summary: &str, progress: &mut dyn FnMut(Progress)) {
    let label = short(summary);
    if !label.is_empty() { progress(Progress::Child { id, label: &label }); }
}

pub(super) fn mcp(server: &str, tool: &str) -> String {
    use crate::mcp::Tool::*;
    use crate::mcp::dev::DevTool::*;
    if let Some(kind) = crate::mcp::tool(server, tool) {
        return match kind {
            Draft(crate::turn::draft::Panel) => "Updating live panel",
            Draft(crate::turn::draft::Chat) => "Updating live draft",
            Lookup => "Looking up Compendium",
            Search => "Searching Compendium",
            Item => "Checking item stats",
            Harvest => "Checking player records",
            Recipe => "Checking recipes",
            Combat => "Checking combat log",
            Market => "Checking market prices",
            Economy => "Calculating economy plan",
            Journal => "Checking research journal",
            Game => "Reading live game state",
            Nav => "Updating navigation",
            Errand => "Managing errands",
            Cvar => "Checking game settings",
            Screenshot => "Taking a screenshot",
            Pickup => "Reading follow-up",
        }.into();
    }
    if let Some(kind) = crate::mcp::dev::tool(server, tool) {
        return match kind {
            Impact => "Checking change impact",
            Triage => "Running Companion triage",
            Verify => "Running repository checks",
            Preview => "Capturing live UI preview",
            DevLoad => "Hot-loading addon edits",
            TaintAudit => "Running live taint audit",
            HarvestArchive => "Managing Harvest archive",
            Sim => "Running WoW client simulation",
        }.into();
    }
    other(&format!("{server} / {tool}"))
}

pub(super) fn other(name: &str) -> String {
    let name = name.replace("__", " / ");
    let name = short(&name).replace('_', " ");
    if name.is_empty() { "Using a tool".into() } else { format!("Using {name}") }
}

/// For a shell tool without a public description field.
pub(super) const PURPOSE: &str = "Start the script with the literal comment '# Companion: ' \
    followed by its short public purpose, then a newline before the command.";

// Never search for a header in arguments, script bodies or output.
pub(super) fn annotated(command: &str) -> (&str, &str) {
    let script = script(command);
    if let Some((purpose, body)) = script.strip_prefix("# Companion: ").and_then(|s| s.split_once('\n')) {
        (purpose.trim_end_matches('\r'), body)
    } else {
        ("", command)
    }
}

pub(super) fn command(id: &str, description: &str, command: &str, progress: &mut dyn FnMut(Progress)) {
    let (label, row) = run(description, command);
    progress(Progress::Start { id, tool: Tool::Command, label: &label, row: row.as_deref() });
}

fn run(description: &str, command: &str) -> (String, Option<String>) {
    let purpose = short(description);
    let summary = command_summary(command);
    match (purpose.is_empty(), summary.is_empty()) {
        (true, true) => ("Shell script (no public description)".into(), None),
        (true, false) => (clip(&format!("Running {summary}"), LABEL, false).0, None),
        (false, true) => (purpose, None),
        (false, false) => {
            let row = format!("{summary}: {purpose}");
            (purpose, Some(row))
        }
    }
}

// Consume one whole shell word, retaining Windows path separators. Stop on
// compound commands and redirects. Unbalanced quoting yields no argument.
fn word<'a>(line: &mut &'a str) -> Option<&'a str> {
    let s = line.trim_start();
    let mut quote = None;
    let mut end = s.len();
    for (i, c) in s.char_indices() {
        if let Some(q) = quote {
            if c == q { quote = None; }
        } else if matches!(c, '\'' | '"') {
            quote = Some(c);
        } else if c.is_whitespace() || ";&|<>".contains(c) {
            end = i;
            break;
        }
    }
    if end == 0 || quote.is_some() { return None }
    *line = s[end..].trim_start();
    let token = &s[..end];
    Some(if token.starts_with(['"', '\'']) && token.as_bytes().first() == token.as_bytes().last() {
        &token[1..end - 1]
    } else { token })
}

// Unwrap a shell invocation before taking the first line. The quoted script
// can span lines and contain its own quotes, unlike an ordinary argument.
fn script(command: &str) -> &str {
    let mut line = command.trim();
    let Some(program) = word(&mut line) else { return command };
    let name = file(program).to_ascii_lowercase();
    if !matches!(name.trim_end_matches(".exe"), "cmd" | "powershell" | "pwsh" | "sh" | "bash" | "zsh") {
        return command
    }
    while let Some(flag) = word(&mut line) {
        match flag.to_ascii_lowercase().as_str() {
            "-noprofile" | "-noninteractive" | "-nologo" | "/d" | "/s" => continue,
            "-command" | "-c" | "-lc" | "/c" => {
                if let Some(q @ ('"' | '\'')) = line.chars().next() {
                    return line[1..].strip_suffix(q).unwrap_or(command)
                }
                return line
            }
            _ => break,
        }
    }
    command
}

fn command_summary(command: &str) -> String {
    let mut line = script(command).lines().next().unwrap_or("");
    let program = loop {
        if let Some(rest) = line.trim_start().strip_prefix('&') {
            line = rest;
            if word(&mut line) == Some("$env:WOW_COMPANION_EXE") { break "wow-companion".into() }
            return String::new()
        }
        let Some(raw) = word(&mut line) else { return String::new() };
        if raw.contains('=') {
            line = line.strip_prefix(';').unwrap_or(line);
            continue;
        }
        let name = file(raw).to_ascii_lowercase();
        let name = name.trim_end_matches(".exe");
        match name {
            "env" => continue,
            "set-location" | "cd" => {
                while word(&mut line).is_some() {}
                let Some(rest) = line.strip_prefix(';').or_else(|| line.strip_prefix("&&")) else { return String::new() };
                line = rest;
            }
            _ => break name.to_owned(),
        }
    };
    let mut args = std::iter::from_fn(|| word(&mut line)).peekable();
    let mut out = program.clone();
    let mut add = |arg: &str| {
        if arg.is_empty() || arg.contains(['=', '@', '$', '\u{60}', '(', ')', '{', '}', '"', '\'']) {
            return;
        }
        let target = if matches!(program.as_str(), "rg" | "grep") { short(arg) } else { file(arg) };
        if target.is_empty() { return }
        out.push(' ');
        out.push_str(&target);
    };
    match program.as_str() {
        "git" | "cargo" | "wow-companion" | "npm" | "go" => {
            if args.peek() == Some(&"-C") { args.next(); args.next(); }
            if let Some(sub) = args.next().filter(|s| !s.starts_with('-')) {
                add(sub);
                match sub {
                    "test" | "diff" | "show" | "run" | "log" => {
                        for arg in args {
                            match arg {
                                "--" | "--cached" | "--staged" | "--stat" | "--lib" | "--quiet" | "-q" | "--release" | "--all" => continue,
                                "--test" | "--bin" | "-p" | "--package" | "--example" => continue,
                                _ if arg.starts_with('-') => break,
                                _ => { add(arg); break }
                            }
                        }
                    }
                    "strip" if args.next() == Some("--chat") => add("--chat"),
                    _ => {}
                }
            }
        }
        "python" | "python3" | "py" | "node" | "lua" | "pytest" |
        "rg" | "grep" | "cat" | "get-content" | "get-childitem" | "ls" => {
            for arg in args {
                if matches!(arg, "-I" | "-u" | "-B" | "-m" | "-n" | "-i" | "-r" | "-l" | "--" | "-F" | "--hidden" | "-LiteralPath" | "-Path" | "-Raw") { continue }
                if matches!(program.as_str(), "python" | "python3" | "py") && matches!(arg, "tools/guard.py" | r"tools\guard.py") { continue }
                if !arg.starts_with('-') { add(arg); }
                break;
            }
        }
        "cmd" | "powershell" | "pwsh" | "sh" | "bash" | "zsh" |
        "echo" | "curl" | "wget" | "make" | "rustc" | "dotnet" | "pwd" | "dir" => {}
        _ => return String::new(),
    }
    short(&out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_explicit_script_headers_are_public_and_both_labels_are_filtered() {
        for arg in ["echo '# Companion: private\nfoo'", "git status\n# Companion: private\nfoo",
            "pwsh -Command \"echo '# Companion: private\nfoo'\"", "# Companion: private"] {
            assert_eq!(annotated(arg).0, "");
        }
        let (why, body) = annotated("bash -lc '# Companion: Bearer private\ngit status'");
        assert_eq!(run(why, body), ("Running git status".into(), None));
        let (why, body) = annotated("# Companion: Check bag sorting\r\nrg 'Bearer private'");
        assert_eq!(run(why, body), ("Check bag sorting".into(), Some("rg: Check bag sorting".into())));
    }

    #[test]
    fn command_targets_survive_wrappers() {
        for (command, expected) in [
            (r#""C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Set-Location 'C:\my dir'; git status --short""#, "git status"),
            ("cmd /c git diff -- src/Stream.lua", "git diff Stream.lua"),
            ("git diff addon/WowCompanion_Agent/Transcript.lua", "git diff Transcript.lua"),
            ("bash -lc 'API_KEY=private cargo test stream::bank -j 2'", "cargo test stream::bank"),
            ("env FOO=bar python -I tools/test_stream_channel.py", "python test_stream_channel.py"),
            ("python -I tools/guard.py tools/test_stream_channel.py", "python test_stream_channel.py"),
            (r"target\debug\wow-companion.exe strip --chat anything", "wow-companion strip --chat"),
            ("& $env:WOW_COMPANION_EXE strip --send private", "wow-companion strip"),
            ("rg -n 'SetFont' addon | more", "rg SetFont"),
            ("git -C /tmp status && echo private", "git status"),
        ] {
            assert_eq!(command_summary(command), expected);
        }
        assert_eq!(run("Check tests", "cargo test").0, "Check tests");
        assert!(run("", &format!("rg {}", "界".repeat(60))).0.len() <= 64);
    }

    #[test]
    fn credentials_and_scripts_are_never_labels() {
        for secret in ["Bearer private", "sk-private", "ghp_private", "--token private",
            "--password=private", "API_KEY=private", "Authorization: Basic private",
            "0123456789abcdef0123456789abcdef", "aaAAbbcCDDeEFF1234567890ab+/cDeF",
            "header:aaAAbbcCDDeEFF12/34567890ab+cDeF!"] {
            assert_eq!(run(secret, "git status").0, "Running git status");
            assert_eq!(run("", &format!("rg '{secret}'")).0, "Running rg");
            assert_eq!(web(secret), "Web search");
        }
        for line in ["python -c 'print(private)'", "python <<'EOF'\nprivate\nEOF",
            "bash -lc 'python -c private'", "curl -H 'Authorization: Bearer private'",
            "git diff --password private", "node -e private", "echo private",
            "rg https://user:private@host/path", "powershell.exe -EncodedCommand private"] {
            for purpose in ["", "Check changes"] {
                assert!(!format!("{:?}", run(purpose, line)).contains("private"));
            }
        }
        assert_eq!(fetch("https://a:private@example.org:443/path?token=private#fragment"), "Fetching example.org");
    }

    #[test]
    fn generic_leaf_names_and_multiple_edits() {
        assert_eq!(file(r"C:\src\stream\mod.rs"), "stream/mod.rs");
        assert_eq!(file("addon/Link/Map.lua"), "Link/Map.lua");
        assert_eq!(edits(["a/Stream.lua", "b/Link.lua"].into_iter()), "Editing Stream.lua, Link.lua");
        assert_eq!(edits(["a/Stream.lua", "b/Link.lua", "c"].into_iter()), "Editing Stream.lua (+2)");
        assert_eq!(mcp("docs", "read_page"), "Using docs / read page");
    }

    #[test]
    fn tools_are_named_only_for_our_server() {
        assert_eq!(mcp("wow_companion", "compendium_lookup"), "Looking up Compendium");
        assert_eq!(mcp("wow_companion", "compendium_search"), "Searching Compendium");
        assert_eq!(mcp("wow_companion", "panel_draft"), "Updating live panel");
        assert_eq!(mcp("wow_companion", "chat_draft"), "Updating live draft");
        assert_eq!(mcp("wow_companion", "item_info"), "Checking item stats");
        assert_eq!(mcp("wow_companion", "harvest_query"), "Checking player records");
        assert_eq!(mcp("wow_companion", "recipe_lookup"), "Checking recipes");
        assert_eq!(mcp("wow_companion", "creature_combat"), "Checking combat log");
        assert_eq!(mcp("wow_companion", "market_query"), "Checking market prices");
        assert_eq!(mcp("wow_companion", "economy_plan"), "Calculating economy plan");
        assert_eq!(mcp("wow_companion", "journal_query"), "Checking research journal");
        assert_eq!(mcp("wow_companion", "take_screenshot"), "Taking a screenshot");
        assert_eq!(mcp("wow_companion", "game_read"), "Reading live game state");
        assert_eq!(mcp("wow_companion", "nav_tool"), "Updating navigation");
        assert_eq!(mcp("wow_companion", "errand_tool"), "Managing errands");
        assert_eq!(mcp("wow_companion", "cvar_tool"), "Checking game settings");
        assert_eq!(mcp("wow_companion", "pickup_followups"), "Reading follow-up");
        assert_eq!(mcp("wow_companion_dev", "dev_impact"), "Checking change impact");
        assert_eq!(mcp("wow_companion_dev", "dev_triage"), "Running Companion triage");
        assert_eq!(mcp("wow_companion_dev", "dev_verify"), "Running repository checks");
        assert_eq!(mcp("wow_companion_dev", "dev_preview"), "Capturing live UI preview");
        assert_eq!(mcp("wow_companion_dev", "dev_load"), "Hot-loading addon edits");
        assert_eq!(mcp("wow_companion_dev", "dev_taint_audit"), "Running live taint audit");
        assert_eq!(mcp("wow_companion_dev", "dev_harvest_archive"), "Managing Harvest archive");
        assert_eq!(mcp("wow_companion_dev", "dev_sim"), "Running WoW client simulation");
        assert_eq!(mcp("wow_companion", "dev_impact"), "Using wow companion / dev impact");
        assert_eq!(mcp("other", "chat_draft"), "Using other / chat draft");
    }
}
