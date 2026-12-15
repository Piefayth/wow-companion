//! Developer-only MCP surface (`wow_companion_dev`, served by `wow-companion mcp --dev`).
//! Kept strictly separate from the player-facing `wow_companion` server: normal player
//! conversations never see these schemas or tools, and every call enforces the same
//! `settings_page::dev_permission` boundary as `wow-companion dev-load`.

use super::{Call, LIMIT, flag, result, run_tool};
use serde_json::{Map, Value, json};
use std::{io, path::Path, process::Command, time::Duration};
use wow_companion_settings::{self as settings, Settings, platform};

pub(crate) const SERVER: &str = "wow_companion_dev";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum DevTool {
    Impact,
    Triage,
    Verify,
    Preview,
    DevLoad,
    TaintAudit,
    HarvestArchive,
    Sim,
}

const TOOLS: &[(&str, DevTool)] = &[
    ("dev_impact", DevTool::Impact),
    ("dev_triage", DevTool::Triage),
    ("dev_verify", DevTool::Verify),
    ("dev_preview", DevTool::Preview),
    ("dev_load", DevTool::DevLoad),
    ("dev_taint_audit", DevTool::TaintAudit),
    ("dev_harvest_archive", DevTool::HarvestArchive),
    ("dev_sim", DevTool::Sim),
];

const VERIFY_AREAS: &[&str] = &["common", "compendium", "agent", "nav", "market", "bags", "errands", "motion", "mcp", "all"];

pub(crate) fn tool(server: &str, name: &str) -> Option<DevTool> {
    if server != SERVER {
        return None;
    }
    TOOLS.iter().find(|(key, _)| *key == name).map(|&(_, tool)| tool)
}

fn definition(&(name, tool): &(&str, DevTool)) -> Value {
    let text = || json!({"type":"string","minLength":1});
    let (description, schema, title, read_only, destructive, idempotent, open_world) = match tool {
        DevTool::Impact => (
            "Map changed repo files across addon dependencies, WC.Provide/Use capabilities, Rust modules, shipping index, and minimal test suites. Defaults to uncommitted git changes when files is omitted.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "files":{"type":"array","minItems":1,"items":text()},
                "git":{"type":"boolean"},
                "json":{"type":"boolean"}
            }}),
            "Compute change impact",
            true, false, true, false,
        ),
        DevTool::Triage => (
            "Inspect Companion daemon/ledger/audit logs, run the Lua 5.1 SavedVariables constant-ceiling Doctor, and optionally query live WoW memory without a reload.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "mode":{"type":"string","enum":["full","sv","live"],"default":"full"},
                "sv_dir":text(),
                "json":{"type":"boolean"}
            }}),
            "Run Companion triage",
            true, false, true, true,
        ),
        DevTool::Verify => (
            "Plan or run repository verification suites with wc-dev. Supply areas or changed:true (not both). Use plan:true to preview eligible suites without running them.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "areas":{"type":"array","minItems":1,"items":{"type":"string","enum":VERIFY_AREAS}},
                "changed":{"type":"boolean"},
                "base":text(),
                "plan":{"type":"boolean"},
                "strict":{"type":"boolean"},
                "no_cache":{"type":"boolean"},
                "jobs":{"type":"integer","minimum":1}
            }}),
            "Run repository checks",
            true, false, true, false,
        ),
        DevTool::Preview => (
            "Temporarily hot-load worktree addon edits, open a Companion tab, capture a cropped PNG screenshot, and restore the installed code.",
            json!({"type":"object","additionalProperties":false,"required":["tab"],"properties":{
                "tab":text(),
                "setup":text(),
                "wait":{"type":"number","exclusiveMinimum":0},
                "out":text(),
                "name":text(),
                "hold":text()
            }}),
            "Capture live UI preview",
            false, false, false, true,
        ),
        DevTool::DevLoad => (
            "Hot-load changed addon Lua files from a worktree into the running game without /reload, restore installed files, or renew/release a preview lease.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "action":{"type":"string","enum":["load","restore","renew","release"],"default":"load"},
                "worktree":text(),
                "id":text()
            }}),
            "Hot-load addon edits",
            false, true, false, true,
        ),
        DevTool::TaintAudit => (
            "Run or read the live Blizzard global/frame taint audit through the strip. Set read:true to inspect the last audit without starting a new one.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "read":{"type":"boolean"},
                "grep":text(),
                "out":text()
            }}),
            "Run live taint audit",
            true, false, true, true,
        ),
        DevTool::HarvestArchive => (
            "Inspect (status), build (build), or compile-and-prune (prune) the offline Harvest_Archive LoD pack. prune refuses while WoW is running and verifies every archived chunk on disk first.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "mode":{"type":"string","enum":["status","build","prune"],"default":"status"},
                "sv_dir":text(),
                "addons_dir":text(),
                "archive_dir":text()
            }}),
            "Manage Harvest archive",
            false, true, false, true,
        ),
        DevTool::Sim => (
            "Run the offline simulated WoW client (tools/wowsim/): list or execute full-addon E2E scenarios, verify cold-boot + sim.reload() SavedVariables roundtrips, run combat/hardware-event/TaintAudit.lua checks, and optionally capture a 1:1 UI PNG screenshot.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "scenario":text(),
                "list":{"type":"boolean"},
                "reload":{"type":"boolean"},
                "taint":{"type":"boolean"},
                "screenshot":text(),
                "json":{"type":"boolean"}
            }}),
            "Run WoW client simulation",
            true, false, true, false,
        ),
    };
    json!({"name":name,"description":description,"inputSchema":schema,"annotations":{
        "title":title,"readOnlyHint":read_only,"destructiveHint":destructive,
        "idempotentHint":idempotent,"openWorldHint":open_world
    }})
}

pub(crate) fn tools() -> Value {
    json!({"tools":TOOLS.iter().map(definition).collect::<Vec<_>>()})
}

#[derive(Debug, PartialEq, Eq)]
enum Target {
    WcDev { timeout_s: u64 },
    Python { script: &'static str, timeout_s: u64, total_gb: u64 },
    SelfExe { timeout_s: u64 },
}

#[derive(Debug, PartialEq, Eq)]
struct Invocation {
    target: Target,
    args: Vec<String>,
}

fn non_empty_string(args: &mut Map<String, Value>, key: &str) -> io::Result<Option<String>> {
    match args.remove(key) {
        None => Ok(None),
        Some(Value::String(s)) if !s.trim().is_empty() && !s.contains('\0') => Ok(Some(s)),
        _ => Err(io::Error::other(format!("{key}: expected non-empty string"))),
    }
}

fn reject_unknown(args: &Map<String, Value>) -> io::Result<()> {
    if let Some(key) = args.keys().next() {
        return Err(io::Error::other(format!("Unknown field {key}")));
    }
    Ok(())
}

fn argv(tool: DevTool, mut args: Map<String, Value>) -> io::Result<Invocation> {
    match tool {
        DevTool::Impact => {
            let files = match args.remove("files") {
                None => Vec::new(),
                Some(Value::Array(items)) if !items.is_empty() => {
                    let mut out = Vec::with_capacity(items.len());
                    for item in items {
                        let Some(s) = item.as_str().filter(|s| !s.trim().is_empty() && !s.contains('\0')) else {
                            return Err(io::Error::other("files: expected non-empty strings"));
                        };
                        if s.starts_with('-') {
                            return Err(io::Error::other(format!("files: {s:?} cannot start with '-'")));
                        }
                        out.push(s.to_owned());
                    }
                    out
                }
                _ => return Err(io::Error::other("files: expected non-empty array of strings")),
            };
            let git = match args.remove("git") {
                None => files.is_empty(),
                Some(Value::Bool(b)) => b,
                _ => return Err(io::Error::other("git: expected boolean")),
            };
            let as_json = flag(&mut args, "json")?;
            reject_unknown(&args)?;
            let mut out = vec!["impact".into()];
            if git {
                out.push("--git".into());
            }
            if as_json {
                out.push("--json".into());
            }
            out.extend(files);
            Ok(Invocation {
                target: Target::WcDev { timeout_s: 30 },
                args: out,
            })
        }
        DevTool::Triage => {
            let mode = match args.remove("mode") {
                None => "full".to_owned(),
                Some(Value::String(m)) if matches!(m.as_str(), "full" | "sv" | "live") => m,
                _ => return Err(io::Error::other("mode: expected full, sv or live")),
            };
            let sv_dir = non_empty_string(&mut args, "sv_dir")?;
            let as_json = flag(&mut args, "json")?;
            reject_unknown(&args)?;
            let mut out = Vec::new();
            match mode.as_str() {
                "sv" => out.push("--sv-only".into()),
                "live" => out.push("--live".into()),
                _ => {}
            }
            if let Some(dir) = sv_dir {
                out.push("--sv-dir".into());
                out.push(dir);
            }
            if as_json {
                out.push("--json".into());
            }
            Ok(Invocation {
                target: Target::Python { script: "triage.py", timeout_s: 45, total_gb: crate::runs::TOTAL_GB },
                args: out,
            })
        }
        DevTool::Verify => {
            let mut out = vec!["verify".to_owned()];
            match args.remove("areas") {
                None => (),
                Some(Value::Array(items)) if !items.is_empty() => {
                    for item in items {
                        let Some(area) = item.as_str().filter(|a| VERIFY_AREAS.contains(a)) else {
                            return Err(io::Error::other(format!(
                                "areas: expected values from {}",
                                VERIFY_AREAS.join(", ")
                            )));
                        };
                        out.push(area.to_owned());
                    }
                }
                _ => return Err(io::Error::other("areas: expected non-empty array")),
            };
            let changed = flag(&mut args, "changed")?;
            let base = non_empty_string(&mut args, "base")?;
            let plan = flag(&mut args, "plan")?;
            if changed == (out.len() > 1) {
                return Err(io::Error::other("Supply areas or changed:true"));
            }
            if base.is_some() && !changed {
                return Err(io::Error::other("base requires changed:true"));
            }
            if changed {
                out.push("--changed".into());
            }
            if let Some(base) = base {
                out.push("--base".into());
                out.push(base);
            }
            if plan {
                out.push("--plan".into());
            }
            if flag(&mut args, "strict")? {
                out.push("--strict".into());
            }
            if flag(&mut args, "no_cache")? {
                out.push("--no-cache".into());
            }
            if let Some(n) = args.remove("jobs") {
                let jobs = n.as_u64().filter(|n| *n > 0).ok_or_else(|| io::Error::other("jobs: expected positive integer"))?;
                out.extend(["--jobs".into(), jobs.to_string()]);
            }
            reject_unknown(&args)?;
            Ok(Invocation {
                target: Target::WcDev { timeout_s: if plan { 30 } else { 600 } },
                args: out,
            })
        }
        DevTool::Preview => {
            let tab = non_empty_string(&mut args, "tab")?
                .ok_or_else(|| io::Error::other("tab required"))?;
            if tab.starts_with('-') {
                return Err(io::Error::other("tab cannot start with '-'"));
            }
            let setup = non_empty_string(&mut args, "setup")?;
            let wait = match args.remove("wait") {
                None => None,
                Some(v) => match v.as_f64() {
                    Some(n) if n > 0.0 && n.is_finite() => Some(n),
                    _ => return Err(io::Error::other("wait: expected positive number")),
                },
            };
            let out_path = non_empty_string(&mut args, "out")?;
            let name = non_empty_string(&mut args, "name")?;
            let hold = non_empty_string(&mut args, "hold")?;
            reject_unknown(&args)?;
            let mut out = vec![tab];
            if let Some(setup) = setup {
                out.push("--setup".into());
                out.push(setup);
            }
            if let Some(wait) = wait {
                out.push("--wait".into());
                out.push(wait.to_string());
            }
            if let Some(path) = out_path {
                out.push("--out".into());
                out.push(path);
            }
            if let Some(name) = name {
                out.push("--name".into());
                out.push(name);
            }
            if let Some(hold) = hold {
                out.push("--hold".into());
                out.push(hold);
            }
            Ok(Invocation {
                target: Target::Python { script: "preview.py", timeout_s: 90, total_gb: crate::runs::TOTAL_GB },
                args: out,
            })
        }
        DevTool::DevLoad => {
            let action = match args.remove("action") {
                None => "load".to_owned(),
                Some(Value::String(a)) if matches!(a.as_str(), "load" | "restore" | "renew" | "release") => a,
                _ => return Err(io::Error::other("action: expected load, restore, renew or release")),
            };
            let worktree = non_empty_string(&mut args, "worktree")?;
            let id = non_empty_string(&mut args, "id")?;
            reject_unknown(&args)?;
            let out = match action.as_str() {
                "load" | "restore" => {
                    if id.is_some() {
                        return Err(io::Error::other("id is only used with renew or release"));
                    }
                    let dir = worktree.unwrap_or_else(|| settings::home().display().to_string());
                    let mut v = vec!["dev-load".into(), dir];
                    if action == "restore" {
                        v.push("--restore".into());
                    }
                    v
                }
                "renew" | "release" => {
                    if worktree.is_some() {
                        return Err(io::Error::other("worktree is only used with load or restore"));
                    }
                    let id = id.ok_or_else(|| io::Error::other(format!("{action} requires id")))?;
                    vec!["dev-load".into(), format!("--{action}"), id]
                }
                _ => unreachable!(),
            };
            Ok(Invocation { target: Target::SelfExe { timeout_s: 45 }, args: out })
        }
        DevTool::TaintAudit => {
            let read = flag(&mut args, "read")?;
            let grep = non_empty_string(&mut args, "grep")?;
            let out_path = non_empty_string(&mut args, "out")?;
            reject_unknown(&args)?;
            let mut out = Vec::new();
            if read {
                out.push("--read".into());
            }
            if let Some(grep) = grep {
                out.push("--grep".into());
                out.push(grep);
            }
            if let Some(path) = out_path {
                out.push("--out".into());
                out.push(path);
            }
            Ok(Invocation {
                target: Target::Python { script: "taint_audit.py", timeout_s: 90, total_gb: crate::runs::TOTAL_GB },
                args: out,
            })
        }
        DevTool::HarvestArchive => {
            let mode = match args.remove("mode") {
                None => "status".to_owned(),
                Some(Value::String(m)) if matches!(m.as_str(), "status" | "build" | "prune") => m,
                _ => return Err(io::Error::other("mode: expected status, build or prune")),
            };
            let sv_dir = non_empty_string(&mut args, "sv_dir")?;
            let addons_dir = non_empty_string(&mut args, "addons_dir")?;
            let archive_dir = non_empty_string(&mut args, "archive_dir")?;
            reject_unknown(&args)?;
            let mut out = Vec::new();
            match mode.as_str() {
                "status" => out.push("--dry-run".into()),
                "prune" => out.push("--prune".into()),
                _ => {}
            }
            if let Some(dir) = sv_dir {
                out.push("--sv-dir".into());
                out.push(dir);
            }
            if let Some(dir) = addons_dir {
                out.push("--addons-dir".into());
                out.push(dir);
            }
            if let Some(dir) = archive_dir {
                out.push("--archive-dir".into());
                out.push(dir);
            }
            let timeout_s = if mode == "status" { 30 } else { 180 };
            Ok(Invocation {
                target: Target::Python { script: "harvest_archive.py", timeout_s, total_gb: crate::runs::TOTAL_GB },
                args: out,
            })
        }
        DevTool::Sim => {
            let scenario = non_empty_string(&mut args, "scenario")?;
            if let Some(ref s) = scenario {
                if s.starts_with('-') {
                    return Err(io::Error::other("scenario cannot start with '-'"));
                }
            }
            let list = flag(&mut args, "list")?;
            let reload = flag(&mut args, "reload")?;
            let taint = flag(&mut args, "taint")?;
            let screenshot = non_empty_string(&mut args, "screenshot")?;
            if let Some(ref p) = screenshot {
                if p.starts_with('-') {
                    return Err(io::Error::other("screenshot cannot start with '-'"));
                }
            }
            let as_json = flag(&mut args, "json")?;
            reject_unknown(&args)?;
            if list && (scenario.is_some() || reload || taint || screenshot.is_some()) {
                return Err(io::Error::other("list cannot be combined with scenario, reload, taint or screenshot"));
            }
            let mut out = Vec::new();
            if list {
                out.push("--list".into());
            }
            if let Some(s) = scenario {
                out.push("--scenario".into());
                out.push(s);
            }
            if reload {
                out.push("--reload".into());
            }
            if taint {
                out.push("--taint".into());
            }
            if let Some(p) = screenshot {
                out.push("--screenshot".into());
                out.push(p);
            }
            if as_json {
                out.push("--json".into());
            }
            Ok(Invocation {
                target: Target::Python { script: "wowsim/cli.py", timeout_s: 120, total_gb: 8 },
                args: out,
            })
        }
    }
}

impl DevTool {
    /// Enforce the developer permission boundary and validate arguments without running.
    pub(crate) fn prepare(self, arguments: Value) -> io::Result<Call> {
        crate::settings_page::dev_permission(&Settings::load())?;
        let Value::Object(args) = arguments else {
            return Err(io::Error::other("Expected tool arguments"));
        };
        let invocation = argv(self, args)?;
        Ok(Box::new(move || execute(invocation)))
    }
}

fn needs_build(dev: &Path, exe: &Path) -> io::Result<bool> {
    fn newer(dir: &Path, built: std::time::SystemTime) -> io::Result<bool> {
        for entry in std::fs::read_dir(dir)? {
            let entry = entry?;
            let meta = entry.metadata()?;
            if meta.modified()? > built || (meta.is_dir() && newer(&entry.path(), built)?) {
                return Ok(true);
            }
        }
        Ok(false)
    }
    if !exe.is_file() {
        return Ok(true);
    }
    let built = exe.metadata()?.modified()?;
    for path in ["Cargo.toml", "Cargo.lock", "../../tools/companion_boot.txt"] {
        if dev.join(path).metadata()?.modified()? > built {
            return Ok(true);
        }
    }
    newer(&dev.join("src"), built)
}

fn capture(command: &Command, timeout_s: u64, total_gb: u64) -> io::Result<String> {
    let (code, bytes) = platform::capture(command, Duration::from_secs(timeout_s), LIMIT as u64 + 1,
        crate::runs::EACH_GB << 30, total_gb << 30)?;
    result(code, &bytes)
}

fn execute(Invocation { target, args }: Invocation) -> io::Result<String> {
    match target {
        Target::WcDev { timeout_s } => {
            let root = settings::home();
            let dev = root.join("crates/wc-dev");
            let exe = dev.join("target/release/wc-dev.exe");
            if needs_build(&dev, &exe)? {
                let mut build = Command::new("cargo");
                build.current_dir(&root).env("CARGO_BUILD_JOBS", "2")
                    .args(["build", "--manifest-path", "crates/wc-dev/Cargo.toml", "--release", "--locked", "-j", "2",
                           "--target-dir", "crates/wc-dev/target"]);
                capture(&build, 300, 8)?;
            }
            let mut command = Command::new(exe);
            command.args(args).current_dir(root);
            capture(&command, timeout_s, 8)
        }
        Target::Python { script, timeout_s, total_gb } => {
            let path = settings::home().join("tools").join(script);
            if !path.is_file() {
                return Err(io::Error::other(format!(
                    "tools/{script} is only available in a source checkout"
                )));
            }
            let mut command = settings::tool(script, &[]);
            command.args(args);
            capture(&command, timeout_s, total_gb)
        }
        Target::SelfExe { timeout_s } => {
            let exe = std::env::var_os("WOW_COMPANION_EXE")
                .map(std::path::PathBuf::from)
                .filter(|p| Path::new(p).is_file())
                .map_or_else(std::env::current_exe, Ok)?;
            let mut command = Command::new(exe);
            command.args(args).current_dir(settings::home());
            platform::background(&mut command);
            run_tool(&command, Duration::from_secs(timeout_s))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wc_dev_refreshes_manifest_and_nested_sources() -> io::Result<()> {
        let root = std::env::temp_dir().join(format!("wc-dev-build-{}", std::process::id()));
        let dev = root.join("crates/wc-dev");
        let exe = dev.join("wc-dev.exe");
        std::fs::create_dir_all(dev.join("src/verify"))?;
        std::fs::create_dir_all(root.join("tools"))?;
        assert!(needs_build(&dev, &exe)?);
        let files = ["Cargo.toml", "Cargo.lock", "src/verify/tests.rs", "../../tools/companion_boot.txt"];
        for path in files { std::fs::write(dev.join(path), "")?; }
        std::fs::write(&exe, "")?;
        let built = exe.metadata()?.modified()?;
        assert!(!needs_build(&dev, &exe)?);
        for path in files {
            let file = std::fs::OpenOptions::new().write(true).open(dev.join(path))?;
            file.set_modified(built + Duration::from_secs(1))?;
            assert!(needs_build(&dev, &exe)?, "{path}");
            file.set_modified(built)?;
        }
        std::fs::remove_dir_all(root)
    }

    #[test]
    fn every_dev_tool_has_strict_schema_and_distinct_server() {
        let list = tools();
        let arr = list["tools"].as_array().unwrap();
        assert_eq!(arr.len(), TOOLS.len());
        for entry in arr {
            let name = entry["name"].as_str().unwrap();
            assert!(tool(SERVER, name).is_some(), "missing {name}");
            assert!(tool(super::super::SERVER, name).is_none(), "dev tool {name} leaked into player server");
            assert!(super::super::tool(SERVER, name).is_none(), "player lookup matched dev server");
            assert_eq!(entry["inputSchema"]["additionalProperties"], false);
        }
    }

    #[test]
    fn argv_compiles_each_dev_tool_and_rejects_bad_combinations() {
        let check = |t, input: Value, want_script: Option<&str>, want_args: &[&str]| {
            let inv = argv(t, input.as_object().unwrap().clone()).unwrap();
            match (inv.target, want_script) {
                (Target::Python { script, .. }, Some(s)) => assert_eq!(script, s),
                (Target::WcDev { .. }, Some("wc-dev")) => {}
                (Target::SelfExe { .. }, None) => {}
                other => panic!("unexpected target {other:?}"),
            }
            assert_eq!(inv.args, want_args);
        };

        check(DevTool::Impact, json!({}), Some("wc-dev"), &["impact", "--git"]);
        check(
            DevTool::Impact,
            json!({"files":["addon/WowCompanion/Row.lua"],"json":true}),
            Some("wc-dev"),
            &["impact", "--json", "addon/WowCompanion/Row.lua"],
        );
        check(DevTool::Triage, json!({}), Some("triage.py"), &[]);
        check(DevTool::Triage, json!({"mode":"sv","json":true}), Some("triage.py"), &["--sv-only", "--json"]);
        check(DevTool::Triage, json!({"mode":"live"}), Some("triage.py"), &["--live"]);
        check(
            DevTool::Verify,
            json!({"changed":true,"base":"main","plan":true}),
            Some("wc-dev"),
            &["verify", "--changed", "--base", "main", "--plan"],
        );
        check(
            DevTool::Verify,
            json!({"areas":["bags","errands"],"no_cache":true,"jobs":2}),
            Some("wc-dev"),
            &["verify", "bags", "errands", "--no-cache", "--jobs", "2"],
        );
        check(
            DevTool::Preview,
            json!({"tab":"Chat","wait":1.5,"out":"shot.png"}),
            Some("preview.py"),
            &["Chat", "--wait", "1.5", "--out", "shot.png"],
        );
        check(
            DevTool::DevLoad,
            json!({"action":"restore","worktree":"S:/wt"}),
            None,
            &["dev-load", "S:/wt", "--restore"],
        );
        check(
            DevTool::DevLoad,
            json!({"action":"release","id":"abc"}),
            None,
            &["dev-load", "--release", "abc"],
        );
        check(
            DevTool::TaintAudit,
            json!({"read":true,"grep":"WowCompanion"}),
            Some("taint_audit.py"),
            &["--read", "--grep", "WowCompanion"],
        );
        check(DevTool::HarvestArchive, json!({}), Some("harvest_archive.py"), &["--dry-run"]);
        check(DevTool::HarvestArchive, json!({"mode":"build"}), Some("harvest_archive.py"), &[]);
        check(DevTool::HarvestArchive, json!({"mode":"prune"}), Some("harvest_archive.py"), &["--prune"]);
        check(DevTool::Sim, json!({"list":true,"json":true}), Some("wowsim/cli.py"), &["--list", "--json"]);
        check(
            DevTool::Sim,
            json!({"scenario":"compendium_interactive","taint":true,"screenshot":"S:/shot.png","json":true}),
            Some("wowsim/cli.py"),
            &["--scenario", "compendium_interactive", "--taint", "--screenshot", "S:/shot.png", "--json"],
        );
        check(DevTool::Sim, json!({"reload":true}), Some("wowsim/cli.py"), &["--reload"]);

        assert!(argv(DevTool::Sim, json!({"list":true,"reload":true}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Sim, json!({"scenario":"--bad"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Sim, json!({"screenshot":"--bad"}).as_object().unwrap().clone()).is_err());

        assert!(argv(DevTool::Verify, json!({"areas":["nav"],"changed":true}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Verify, json!({"base":"main"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::DevLoad, json!({"action":"release"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::DevLoad, json!({"action":"load","id":"x"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Impact, json!({"files":["--bad"]}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Triage, json!({"unknown":true}).as_object().unwrap().clone()).is_err());
    }
}
