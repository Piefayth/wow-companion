//! Developer-only MCP surface (`wow_companion_dev`, served by `wow-companion mcp --dev`).
//! Kept strictly separate from the player-facing `wow_companion` server: normal player
//! conversations never see these schemas or tools, and every call enforces the same
//! `settings_page::dev_permission` boundary as `wow-companion dev-load`.
//! Only `impact` runs through wc-dev. Run `wc-dev verify` from the shell because
//! its Python tests launch the companion and wowsim. Scripts here use `settings::tool`.

use super::{Call, LIMIT, flag, result, run_tool};
use serde_json::{Map, Value, json};
use std::{io, path::Path, process::Command, time::Duration};
use wow_companion_settings::{self as settings, Settings, platform};

pub(crate) const SERVER: &str = "wow_companion_dev";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum DevTool {
    Impact,
    Triage,
    DevLoad,
    HarvestArchive,
}

const TOOLS: &[(&str, DevTool)] = &[
    ("dev_impact", DevTool::Impact),
    ("dev_triage", DevTool::Triage),
    ("dev_load", DevTool::DevLoad),
    ("dev_harvest_archive", DevTool::HarvestArchive),
];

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
            "Inspect Companion daemon/ledger/audit logs and run the Lua 5.1 SavedVariables constant-ceiling Doctor.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "mode":{"type":"string","enum":["full","sv"],"default":"full"},
                "sv_dir":text(),
                "json":{"type":"boolean"}
            }}),
            "Run Companion triage",
            true, false, true, false,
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
        DevTool::HarvestArchive => (
            "Inspect (status: the journal and how far the companion's copies of its chunks reach), build (build), or compile-and-prune (prune) the offline Harvest_Archive LoD pack, through the last chunk with a copy of every chunk up to it. prune refuses while WoW is running, and unless the pruned save reads back as the save less those chunks and, with the companion's copies, as the same journal.",
            json!({"type":"object","additionalProperties":false,"properties":{
                "mode":{"type":"string","enum":["status","build","prune"],"default":"status"}
            }}),
            "Manage Harvest archive",
            false, true, false, true,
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
    Impact,
    Python { script: &'static str, timeout_s: u64 },
    DevLoad,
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
            let mut out = Vec::new();
            if git {
                out.push("--git".into());
            }
            if as_json {
                out.push("--json".into());
            }
            out.extend(files);
            Ok(Invocation { target: Target::Impact, args: out })
        }
        DevTool::Triage => {
            let sv_only = match args.remove("mode") {
                None => false,
                Some(Value::String(m)) if matches!(m.as_str(), "full" | "sv") => m == "sv",
                _ => return Err(io::Error::other("mode: expected full or sv")),
            };
            let sv_dir = non_empty_string(&mut args, "sv_dir")?;
            let as_json = flag(&mut args, "json")?;
            reject_unknown(&args)?;
            let mut out = Vec::new();
            if sv_only {
                out.push("--sv-only".into());
            }
            if let Some(dir) = sv_dir {
                out.push("--sv-dir".into());
                out.push(dir);
            }
            if as_json {
                out.push("--json".into());
            }
            Ok(Invocation {
                target: Target::Python { script: "triage.py", timeout_s: 45 },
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
                    let mut v = vec![dir];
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
                    vec![format!("--{action}"), id]
                }
                _ => unreachable!(),
            };
            Ok(Invocation { target: Target::DevLoad, args: out })
        }
        DevTool::HarvestArchive => {
            let mode = match args.remove("mode") {
                None => "status".to_owned(),
                Some(Value::String(m)) if matches!(m.as_str(), "status" | "build" | "prune") => m,
                _ => return Err(io::Error::other("mode: expected status, build or prune")),
            };
            reject_unknown(&args)?;
            let mut out = Vec::new();
            match mode.as_str() {
                "status" => out.push("--dry-run".into()),
                "prune" => out.push("--prune".into()),
                _ => {}
            }
            let timeout_s = if mode == "status" { 30 } else { 180 };
            Ok(Invocation {
                target: Target::Python { script: "harvest_archive.py", timeout_s },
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

fn wc_dev(command: &Command, timeout_s: u64) -> io::Result<String> {
    // Match wc-dev's job budget for both Cargo and impact (crates/wc-dev/src/job.rs).
    let (code, bytes) = platform::capture(command, Duration::from_secs(timeout_s), LIMIT as u64 + 1,
        crate::runs::EACH_GB << 30, 8 << 30)?;
    result(code, &bytes)
}

fn execute(Invocation { target, args }: Invocation) -> io::Result<String> {
    match target {
        Target::Impact => {
            let root = settings::home();
            // Cargo checks all build inputs. Keep the cold build's five-minute
            // allowance separate from the existing 30-second impact deadline.
            let mut build = Command::new("cargo");
            build.current_dir(&root).args(["build", "--manifest-path", "crates/wc-dev/Cargo.toml",
                "--release", "--locked", "-j", "2", "--target-dir", "crates/wc-dev/target"]);
            wc_dev(&build, 300)?;
            let mut command = Command::new(root.join("crates/wc-dev/target/release/wc-dev.exe"));
            command.arg("impact").args(args).current_dir(root);
            wc_dev(&command, 30)
        }
        Target::Python { script, timeout_s } => {
            let path = settings::home().join("tools").join(script);
            if !path.is_file() {
                return Err(io::Error::other(format!(
                    "tools/{script} is only available in a source checkout"
                )));
            }
            let mut command = settings::tool(script, &[]);
            command.args(args);
            run_tool(&command, Duration::from_secs(timeout_s))
        }
        Target::DevLoad => {
            let exe = std::env::var_os("WOW_COMPANION_EXE")
                .map(std::path::PathBuf::from)
                .filter(|p| Path::new(p).is_file())
                .map_or_else(std::env::current_exe, Ok)?;
            let mut command = Command::new(exe);
            command.arg("dev-load").args(args).current_dir(settings::home());
            platform::background(&mut command);
            run_tool(&command, Duration::from_secs(45))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_client_starts_the_dev_server_contained() {
        let claude: Value = serde_json::from_str(include_str!("../../.mcp.json")).unwrap();
        let agy: Value = serde_json::from_str(include_str!("../../.agents/plugins/wc/mcp_config.json")).unwrap();
        let codex: Value = toml::from_str(include_str!("../../.codex/config.toml")).unwrap();
        for server in [
            &claude["mcpServers"][SERVER],
            &agy["mcpServers"]["dev"],
            &codex["mcp_servers"][SERVER],
        ] {
            assert_eq!(server["command"], "python");
            assert_eq!(server["args"], json!(["-I", "tools/guard.py", "tools/mcp_dev.py"]));
        }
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
        let check = |t, input: Value, target, want_args: &[&str]| {
            let inv = argv(t, input.as_object().unwrap().clone()).unwrap();
            assert_eq!(inv.target, target);
            assert_eq!(inv.args, want_args);
        };

        check(DevTool::Impact, json!({}), Target::Impact, &["--git"]);
        check(
            DevTool::Impact,
            json!({"files":["addon/WowCompanion/Row.lua"],"json":true}),
            Target::Impact,
            &["--json", "addon/WowCompanion/Row.lua"],
        );
        let triage = || Target::Python { script: "triage.py", timeout_s: 45 };
        check(DevTool::Triage, json!({}), triage(), &[]);
        check(DevTool::Triage, json!({"mode":"sv","json":true}), triage(), &["--sv-only", "--json"]);
        check(
            DevTool::DevLoad,
            json!({"action":"restore","worktree":"S:/wt"}),
            Target::DevLoad,
            &["S:/wt", "--restore"],
        );
        check(
            DevTool::DevLoad,
            json!({"action":"release","id":"abc"}),
            Target::DevLoad,
            &["--release", "abc"],
        );
        let archive = |timeout_s| Target::Python { script: "harvest_archive.py", timeout_s };
        check(DevTool::HarvestArchive, json!({}), archive(30), &["--dry-run"]);
        check(DevTool::HarvestArchive, json!({"mode":"build"}), archive(180), &[]);
        check(DevTool::HarvestArchive, json!({"mode":"prune"}), archive(180), &["--prune"]);

        assert!(tool(SERVER, "dev_verify").is_none());
        assert!(argv(DevTool::Triage, json!({"mode":"live"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::DevLoad, json!({"action":"release"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::DevLoad, json!({"action":"load","id":"x"}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Impact, json!({"files":["--bad"]}).as_object().unwrap().clone()).is_err());
        assert!(argv(DevTool::Triage, json!({"unknown":true}).as_object().unwrap().clone()).is_err());
    }
}
