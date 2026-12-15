//! `agy` (the Antigravity CLI, Gemini models such as `gemini-4-neon-low`) as an engine
//! (engine.rs): `agent_cli_<conversation> = "agy"`. Measured on agy 1.5.25 (fixtures in
//! agy/, recorded from it; player/research/agy-measure/).
//!
//! How it runs: one process a round, `--input-format stream-json --output-format
//! stream-json` from the repository root, the round's whole text as one NDJSON line on
//! stdin, `--json-schema` the default's schema, `--conversation` its thread. agy reads an
//! agent's definition (`.agents/agents/<name>.md`: its tools) and its hooks
//! (`.agents/hooks.json`, keyed by the agent's name) from a folder given with `--add-dir`:
//! both live in the slot workspace (a temporary folder for thinking). A developer's
//! agy gets no such folder. The hooks name the workspace's copy of the companion's
//! exe (engine.rs) and take what they need as arguments (measured 2026-12-07: both read from
//! an `--add-dir` folder, on a fresh and a resumed conversation; `agy_for_real` runs them
//! through the built exe). A hook that fails or outlasts its 5 s is passed over: agy went
//! on with the turn (measured by an earlier build on 1.5.25). A PreToolUse hook must say
//! `allow`: an empty answer refused the call (measured).
//! - Tools: `TOOLS`, the default's set as agy names them (Task: invoke_subagent; Bash and
//!   PowerShell: run_command; Read, Edit, Write: read_file, edit_file, write_file; Glob:
//!   find_by_name; Grep: grep_search; WebFetch: read_url_content; WebSearch: search_web;
//!   SendMessage: send_message; ListAgents: manage_subagents), and `finish`, which carries
//!   the schema'd answer; agy adds manage_task beside run_command. The definition gives
//!   the model these alone (measured: the first call's input fell from 9,333 tokens to
//!   4,984, though `init` still lists agy's whole catalog), and PreToolUse refuses any
//!   other tool except registered tools on the agent's own MCP server. A change
//!   to the agent definition takes a fresh thread.
//! - Hooks: PreToolUse checks the tool and refuses a command started in the
//!   background (run_command's `IsDaemon`; hook.rs `background` is the default's);
//!   PreInvocation ends the turn at the step limit (its `invocationNum` counts from 0 in
//!   each turn, a resumed one too), read back as out of steps; Stop holds an answer once
//!   while the notes are over hook.rs's cap (`notes_over`), only when the turn ended by
//!   answering (`terminationReason` TERMINAL_STEP_TYPE; one the step limit ended reads
//!   TERMINAL_CUSTOM_HOOK, measured 2026-12-07).
//! - Errors: a result that is not SUCCESS is said in agy's words, its `error`, else the
//!   `AGY_ERROR` line agy writes to stderr (`short_error`, `status`); a quota refusal
//!   (status RESOURCE_EXHAUSTED, code 429: "Individual quota reached ... Resets in
//!   3h51m38s", measured on agy's stderr) is io::ErrorKind::QuotaExceeded, so the turn
//!   after a thinking time is not started into it (requests.rs).
//!
//! What it does differently from `claude -p` (`DIFFERENCES`, said in the log):
//! - Changed rules and profile blocks ride in the request message.
//! - No compaction (headless `/compact` reaches the model as words; `agy conversations
//!   compact` only tidies files on disk) and no size of the conversation reported: a long
//!   one is started over by hand.
//! - No silent-site probe before a page is read (hook.rs `fetch` is WebFetch's), no
//!   reasoning shown as it streams, no `--effort` (agy's models carry their tier in their
//!   name). The player's own agy settings, rules and configured MCP servers are not kept
//!   out of the process (no flag does it); its MCP tools are not the agent's (above).
//! - The model, unless `agent_model_<conversation>` (or `think_<conversation>` during
//!   thinking) names one, is agy's own default.

use std::{fs, io, io::Read as _, process::Command};

use serde_json::{json, Value};

use super::{Ended, Engine, Reader, Turn, say::Say};
use crate::{agent::{Progress, Tool, describe as d}, runs::Ending};

pub(super) struct Agy;

/// The agent's name in its definition and its hooks.
const AGENT: &str = "wow-companion";
/// What the step limit's hook ends a turn with, read back as out of steps.
const OUT_OF_STEPS: &str = "WOW_COMPANION_OUT_OF_STEPS";
/// The agent's tools; agy adds `IMPLIED` beside run_command.
const TOOLS: [&str; 13] = [
    "define_subagent",
    "invoke_subagent",
    "run_command",
    "read_file",
    "edit_file",
    "write_file",
    "find_by_name",
    "grep_search",
    "read_url_content",
    "search_web",
    "send_message",
    "manage_subagents",
    "finish",
];
const IMPLIED: &str = "manage_task";
const DIFFERENCES: &str = "changed rules, profile and notes ride in messages; no compaction or size reported; no silent-site probe, no streamed \
reasoning, no --effort; the player's own agy settings and MCP servers still load (src/agent/engine/agy.rs)";

const REFUSED: &str = "Refused: nothing runs in the background here. Your turn is one process that ends \
when you answer, so a command left running is killed with it and its work is lost. Run it in the \
foreground; work that must outlive your turn goes to a detached process (agent/rules.md).";

impl Engine for Agy {
    fn catalog(&self) -> super::Catalog {
        super::Catalog {
            cli: "agy", label: "Gemini", icon: "Model-Gemini-1",
            models: &[("", "Default")],
            variants: &[super::Variants {
                label: "Neon", preferred: "gemini-4-neon-high",
                choices: &[("gemini-4-neon-low", "Low", 1), ("gemini-4-neon-high", "High", 3)],
            }],
            efforts: &[], default_effort: None,
        }
    }

    fn differences(&self) -> &'static str {
        DIFFERENCES
    }

    fn compacts(&self) -> bool {
        false
    }

    fn start(&self, turn: &mut Turn) -> io::Result<(Command, String)> {
        let program = wow_companion_settings::platform::find_program("agy")
            .ok_or_else(|| io::Error::other("the agy command is not on PATH: install the Antigravity CLI and sign in"))?;
        let agents = turn.folder.join(".agents");
        fs::create_dir_all(agents.join("agents"))?;
        fs::write(agents.join("agents").join(format!("{AGENT}.md")), definition(turn.exe, turn.dev))?;
        fs::write(agents.join("hooks.json"), hooks(&turn.exe.display().to_string(), turn.slot, turn.turns).to_string())?;
        let schema = turn.folder.join("reply.json");
        fs::write(&schema, crate::agent::schema().to_string())?;
        let mut agy = Command::new(program);
        let home = wow_companion_settings::home();
        // The first --add-dir becomes the command working directory.
        agy.current_dir(&home)
            .args(["--input-format", "stream-json", "--output-format", "stream-json"])
            .arg("--add-dir")
            .arg(&home)
            .arg("--add-dir")
            .arg(turn.folder)
            .args(["--agent", AGENT])
            .arg("--dangerously-skip-permissions")
            .arg("--disable-slash-commands")
            .arg("--json-schema").arg(schema);
        if let Some(model) = turn.model {
            agy.args(["--model", model]);
        }
        if let Some(thread) = turn.state.thread.as_deref() {
            agy.args(["--conversation", thread]);
        }
        // The strip reader the rules start, and the round recorded in the journal.
        agy.env("WOW_COMPANION_EXE", turn.exe)
            .env(crate::agent::ROUND_ENV, turn.round(turn.model.unwrap_or("agy")));
        Ok((agy, stdin(turn)?))
    }

    fn stream(&self) -> Box<dyn Reader> {
        Box::new(Stream::default())
    }

    fn hook(&self, args: &[String]) -> io::Result<()> {
        let mut input = String::new();
        io::stdin().read_to_string(&mut input)?;
        let call: Value = serde_json::from_str(&input).unwrap_or_default();
        let answer = match args {
            [what] if what == "tool" => tool(&call),
            [what, turns] if what == "invocation" => invocation(&call, turns.parse().unwrap_or(u64::MAX)),
            [what, conversation] if what == "stop" => stop(&call, crate::hook::notes_over(conversation)),
            _ => return Err(io::Error::other(format!("no agy hook {args:?}"))),
        };
        println!("{answer}");
        Ok(())
    }
}

// 1.5.30 freezes even the server config on resume. Inherit the live process
// environment and declare only our servers, without inheritMcp.
fn definition(exe: &std::path::Path, dev: bool) -> String {
    let tools: String = TOOLS.iter().map(|tool| format!("  - {tool}\n")).collect();
    let mut servers = vec![json!({"name":crate::mcp::SERVER,"command":exe,"args":["mcp"]})];
    if dev {
        servers.push(json!({"name":crate::mcp::DEV_SERVER,"command":exe,"args":["mcp","--dev"]}));
    }
    let servers = Value::Array(servers);
    format!("---\nname: {AGENT}\ndescription: WoW Companion's agent\nmainAgent: true\nsubagent: true\nmcpServers: {servers}\ntools:\n{tools}---\n")
}

/// The hooks, each this exe's `engine-hook agy ...`.
fn hooks(exe: &str, slot: &str, turns: &str) -> Value {
    let hook = |args: &str| json!({ "type": "command", "command": format!("\"{exe}\" engine-hook agy {args}"), "timeout": 5 });
    json!({ AGENT: {
        "PreToolUse": [ { "matcher": "*", "hooks": [ hook("tool") ] } ],
        "PreInvocation": [ hook(&format!("invocation {turns}")) ],
        "Stop": [ hook(&format!("stop {}", wow_companion_voice::Slot::named(slot))) ]
    } })
}

/// FNV-1a 64-bit hash as hex: stable across runs, zero dependencies.
fn hash_hex(text: &str) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in text.as_bytes() {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{h:016x}")
}

/// Strip the volatile "; last rewritten ...; this is request ...)" suffix on the
/// `# Your notes (...)` heading so unchanged notes do not bust the hash every turn.
fn stable_appended(text: &str) -> String {
    text.lines()
        .map(|line| {
            if let Some(prefix) = line.strip_prefix("# Your notes (") {
                if let Some((path, _)) = prefix.split_once("; last rewritten ") {
                    return format!("# Your notes ({path})");
                }
            }
            line.to_string()
        })
        .collect::<Vec<_>>()
        .join("\n")
}

/// The round's text as agy's one stdin line. On a fresh conversation, sends the full
/// rules and appended context; on resumed turns, only resends whichever block actually
/// changed (tracked by hash per slot/thread, committed only after the round succeeds) so
/// the thread does not grow by about 12k tokens on every turn. Ephemeral thinking rounds never
/// read or touch the conversation's hash stamp.
fn stdin(turn: &mut Turn) -> io::Result<String> {
    let rules = format!("{}\n\nFor run_command use toolSummary if available. Otherwise, in CommandLine: {}",
        fs::read_to_string(turn.rules)?.trim_end(), d::PURPOSE);
    let appended = fs::read_to_string(turn.appended)?;
    let hashes = [hash_hex(rules.trim_end()), hash_hex(&stable_appended(appended.trim_end()))];
    let previous = turn.state.prompt_hashes.replace(hashes.clone());
    let send_rules = previous.as_ref().is_none_or(|old| old[0] != hashes[0]);
    let send_appended = previous.as_ref().is_none_or(|old| old[1] != hashes[1]);
    let mut sys = Vec::new();
    if send_rules {
        sys.push(rules.trim_end());
    }
    if send_appended {
        sys.push(appended.trim_end());
    }
    let text = if sys.is_empty() {
        turn.message.to_string()
    } else {
        format!("<system>\n{}\n</system>\n\n{}", sys.join("\n\n"), turn.message)
    };
    Ok(format!("{}\n", json!({ "event": "user", "message": { "content": text } })))
}

fn tool(call: &Value) -> Value {
    let name = call["toolCall"]["name"].as_str().unwrap_or_default();
    let args = &call["toolCall"]["args"];
    if name == "call_mcp_tool" {
        let field = |key: &str| args[key].as_str().unwrap_or_default();
        let (server, name) = (field("ServerName"), field("ToolName"));
        let arguments = args.get("Arguments").cloned().unwrap_or_else(|| json!({}));
        let check = if let Some(tool) = crate::mcp::tool(server, name) {
            tool.prepare(arguments)
        } else if let Some(tool) = crate::mcp::dev::tool(server, name) {
            tool.prepare(arguments)
        } else {
            return json!({"decision":"deny","reason":format!("Unregistered MCP tool: {server}/{name}")});
        };
        if let Err(e) = check {
            return json!({"decision":"deny","reason":e.to_string()});
        }
    } else if !TOOLS.contains(&name) && name != IMPLIED {
        return json!({ "decision": "deny", "reason": format!("Refused: {name:?} is not one of your tools here.") });
    }
    let background = name == "run_command" && args["IsDaemon"] == true;
    if background { json!({ "decision": "deny", "reason": REFUSED }) } else { json!({ "decision": "allow" }) }
}

/// Step limit first. A helper never takes its parent conversation's follow-ups.
fn invocation(call: &Value, turns: u64) -> Value {
    if call.get("invocationNum").and_then(Value::as_u64).is_some_and(|made| made >= turns) {
        json!({ "injectSteps": [ { "errorMessage": { "userMessage": OUT_OF_STEPS } } ], "terminationBehavior": "terminate" })
    } else if call["conversationId"].is_string() && call["conversationId"] == call["rootConversationId"] {
        match crate::agent::followups::notice() {
            Some((_, text)) => json!({ "injectSteps": [{ "userMessage": text }] }),
            None => json!({}),
        }
    } else {
        json!({})
    }
}

/// Stop: an answer is held once while the notes are over the cap (`over`: what to tell
/// it); a turn that ended any other way than by answering (the step limit, an error, a
/// cancel) is let stop.
fn stop(call: &Value, over: Option<String>) -> Value {
    let answered = call.get("terminationReason").and_then(Value::as_str) == Some("TERMINAL_STEP_TYPE");
    let again = call.get("continuationActive").and_then(Value::as_bool) == Some(true)
        || call.get("executionNum").and_then(Value::as_u64).is_some_and(|run| run > 0);
    match over.filter(|_| answered && !again) {
        Some(reason) => json!({ "decision": "continue", "reason": reason }),
        None => json!({ "decision": "allow" }),
    }
}

#[derive(Default)]
struct Stream {
    root: Option<String>,
    response_id: String,
    response: Response,
    result: Option<Value>,
    unread: Vec<String>,
}

#[derive(Default)]
enum Response {
    #[default]
    Pending,
    Answer(Say),
    Commentary(String),
    Invalid,
}

impl Response {
    fn feed(&mut self, text: &str, progress: &mut dyn FnMut(Progress)) {
        // Schema replies must start with an object. Never reclassify malformed JSON as prose.
        if matches!(self, Self::Pending) {
            let Some(first) = text.trim_start().chars().next() else { return };
            *self = if first == '{' { Self::Answer(Say::default()) } else { Self::Commentary(String::new()) };
        }
        match self {
            Self::Answer(say) => if say.feed(text.as_bytes(), progress).is_ok() { return },
            Self::Commentary(buf) if !text.contains(['{', '}', '[', ']', '"', '\u{60}']) => {
                super::append(buf, text);
                return progress(Progress::Commentary(buf));
            }
            Self::Invalid => return,
            _ => {}
        }
        *self = Self::Invalid;
        progress(Progress::Draft("", false));
    }
}

impl Reader for Stream {
    fn line(&mut self, line: &str, progress: &mut dyn FnMut(Progress)) {
        let Ok(mut event) = serde_json::from_str::<Value>(line) else {
            if !line.trim().is_empty() {
                if self.unread.len() == 5 {
                    self.unread.remove(0);
                }
                self.unread.push(line.to_string());
            }
            return;
        };
        let kind = event["event"].as_str();
        let conversation = match kind {
            Some("step_update") => &event["step_update"]["conversation_id"],
            Some("result") => &event["result"]["conversation_id"],
            _ => &event["conversation_id"],
        };
        if let (Some(root), Some(id)) = (&self.root, conversation.as_str()) && root != id { return }
        match kind {
            Some("init") => {
                self.root = conversation.as_str().map(str::to_owned);
                progress(Progress::Ready);
            }
            Some("step_update") => self.step(&event["step_update"], progress),
            Some("result") => {
                let result = event["result"].take();
                progress(if result["status"] == "SUCCESS" { Progress::Finishing(result["structured_output"]["say"].as_str()) }
                    else if result["error"] == OUT_OF_STEPS { Progress::Continuing }
                    else { Progress::Problem { quota: super::quota(&result) } });
                self.result = Some(result);
            }
            _ => {}
        }
    }

    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended> {
        let Some(result) = self.result else { return Err(super::failure(super::no_result("agy", ending, stderr, &self.unread), &Value::Null, stderr)) };
        let thread = result.get("conversation_id").and_then(Value::as_str).unwrap_or_default().to_string();
        let said = |what: &str| result.get(what).and_then(Value::as_str).unwrap_or_default();
        let succeeded = result.get("status").and_then(Value::as_str) == Some("SUCCESS");
        if !succeeded && said("error") != OUT_OF_STEPS {
            return Err(refused(&result, ending, stderr));
        }
        if !succeeded {
            return Ok(Ended::OutOfSteps { thread, context: None });
        }
        match result.get("structured_output") {
            Some(answer @ Value::Object(_)) => Ok(Ended::Answered { thread, answer: answer.clone(), context: None }),
            _ => Err(io::Error::other(format!("agy's answer was not the schema: {}", super::tail(said("response"))))),
        }
    }
}

/// A result that is not SUCCESS, in agy's words: its `error`, else the `AGY_ERROR` line
/// of its stderr; a quota refusal (RESOURCE_EXHAUSTED, 429) as QuotaExceeded.
fn refused(result: &Value, ending: Ending, stderr: &str) -> io::Error {
    let error = result["error"].as_str().unwrap_or_default();
    let status = result["status"].as_str().unwrap_or_default();
    let line = stderr.lines().rev().find_map(|line| line.trim().strip_prefix("AGY_ERROR:"));
    let detail: Value = line.and_then(|json| serde_json::from_str(json.trim()).ok()).unwrap_or_default();
    let field = |key: &str| detail.get(key).and_then(Value::as_str).unwrap_or_default();
    let words = [error.trim(), field("short_error"), stderr.trim()].into_iter().find(|words| !words.is_empty()).unwrap_or("nothing said");
    let status = [field("status"), status].into_iter().find(|status| !status.is_empty()).unwrap_or("no status");
    let limit = super::memory_limit(ending).map(|limit| format!("{limit}; ")).unwrap_or_default();
    let said = format!("{limit}agy reported an error: {} ({status})", super::tail(words));
    super::failure(said, result, stderr)
}

impl Stream {
    fn step(&mut self, step: &Value, progress: &mut dyn FnMut(Progress)) {
        let done = step["state"] == "DONE";
        if !done && step["state"] != "ACTIVE" { return }
        let (Some(thread), Some(index)) = (step["conversation_id"].as_str(), step["step_index"].as_u64()) else { return };
        let id = &format!("{thread}/{index}");
        match step["step_type"].as_str() {
            Some("agent_response") => {
                let text = step["text_delta"].as_str().unwrap_or("");
                if done {
                    self.response = Response::Pending;
                    if !text.is_empty() {
                        Say::snapshot(text, true, progress);
                    } else if let Some(n) = step["usage"]["thinking_tokens"].as_u64() {
                        progress(Progress::Thinking(&format!("{n} tokens")));
                    } else if *id == self.response_id {
                        progress(Progress::Draft("", false));
                    }
                    return;
                }
                if *id != self.response_id {
                    self.response_id.clone_from(id);
                    self.response = Response::Pending;
                }
                self.response.feed(text, progress);
            }
            Some("finish") if done => progress(Progress::Finishing(None)),
            Some("tool") if done => {
                let secs = step["duration_seconds"].as_f64().filter(|s| *s >= 0.0).map(|s| s as u16);
                progress(Progress::End { id, failed: step["is_error"] == true, secs });
            }
            Some("tool") => {
                let info = &step["tool_info"];
                let params = &info["parameters"];
                let field = |key: &str| params[key].as_str().unwrap_or("");
                let name = step["tool_name"].as_str().or_else(|| info["name"].as_str()).unwrap_or("");
                let (tool, label) = match name {
                    "read_file" => (Tool::Read, format!("Reading {}", d::file(field("Path")))),
                    "edit_file" | "write_file" => (Tool::Edit, d::edits(params["Path"].as_str().into_iter())),
                    "grep_search" => (Tool::Search, d::search(field("Query"), field("SearchPath"), false)),
                    "find_by_name" => (Tool::Search, d::search(field("Pattern"), field("SearchDirectory"), true)),
                    "search_web" => (Tool::Web, d::web(field("query"))),
                    "read_url_content" => (Tool::Web, d::fetch(field("Url"))),
                    "run_command" => {
                        let (purpose, script) = d::annotated(field("CommandLine"));
                        let summary = field("toolSummary");
                        return d::command(id, if summary.trim().is_empty() { purpose } else { summary }, script, progress)
                    }
                    "call_mcp_tool" => (Tool::Other, d::mcp(field("ServerName"), field("ToolName"))),
                    "invoke_subagent" => {
                        let role = params["Role"].as_str().filter(|s| !s.is_empty()).unwrap_or(field("TypeName"));
                        d::helper(id, role, progress);
                        return d::child_summary(id, field("toolSummary"), progress)
                    }
                    "manage_subagents" => (Tool::Other, "Managing helpers".into()),
                    "send_message" => (Tool::Other, "Sending a message".into()),
                    _ => (Tool::Other, d::other(name)),
                };
                progress(Progress::Start { id, tool, label: label.trim_end(), row: None });
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn command_summary_has_priority_and_the_script_header_works_without_it() {
        for summary in ["Check the changed files", ""] {
            let events = ["ACTIVE", "DONE"].map(|state| json!({"event":"step_update","step_update":{
                "conversation_id":"t","step_index":1,"state":state,"step_type":"tool","tool_name":"run_command",
                "tool_info":{"parameters":{"toolSummary":summary,"CommandLine":"# Companion: Review changes\ngit status"},
                    "output":"private"}}}).to_string());
            let v = crate::agent::progress::replay(Agy.stream(), &events.join("\n"));
            let expected = if summary.is_empty() { "Review changes" } else { summary };
            assert_eq!(v[0].caption, expected);
            assert_eq!(v[1].detail, expected);
            assert_eq!(v[1].steps[0].label, format!("git status: {expected}"));
            assert!(!format!("{v:?}").contains("private"));
        }
    }

    #[test]
    fn tool_parameters_and_incremental_schema_responses() {
        for (name, parameters, expected) in [
            ("call_mcp_tool", json!({"ServerName":"wow_companion","ToolName":"panel_draft"}), "Updating live panel"),
            ("run_command", json!({"toolSummary":"Git status check","CommandLine":"git diff"}), "Git status check"),
            ("invoke_subagent", json!({"Role":"Codebase Researcher","TypeName":"other"}), "Helper: Codebase Researcher"),
            ("invoke_subagent", json!({"TypeName":"explorer"}), "Helper: explorer"),
            ("grep_search", json!({"Query":"SetFont","SearchPath":"src/Link"}), "Searching \"SetFont\" in Link"),
            ("find_by_name", json!({"Pattern":"*.lua","SearchDirectory":"src/Link"}), "Finding *.lua in Link"),
            ("search_web", json!({"query":"font metrics"}), "Web search: font metrics"),
            ("read_url_content", json!({"Url":"https://example.com/?token=private"}), "Fetching example.com"),
        ] {
            let event = json!({"event":"step_update","step_update":{"conversation_id":"t","step_index":1,
                "state":"ACTIVE","step_type":"tool","tool_name":name,"tool_info":{"parameters":parameters}}});
            assert_eq!(crate::agent::progress::replay(Agy.stream(), &event.to_string())[0].caption, expected);
        }
        let events = [
            ("ACTIVE", r#"{"steps":[{"say":"private"}],"say":"Hi \uD83D"#),
            ("ACTIVE", r#"\uDE80"}"#),
            ("DONE", r#"{"say":"Final","steps":[]}"#),
        ].map(|(state, text)| json!({"event":"step_update","step_update":{"conversation_id":"t","step_index":3,
            "state":state,"step_type":"agent_response","text_delta":text}}).to_string());
        let v = crate::agent::progress::replay(Agy.stream(), &events.join("\n"));
        assert_eq!(v[0].preview, "Hi ");
        assert_eq!(v[1].preview, "Hi 🚀");
        assert_eq!(v[2].preview, "Final");
    }

    #[test]
    fn active_text_is_scoped_to_one_step_and_invalid_json_stays_hidden() {
        let events = [
            (1, "Checking "), (1, "files"), (2, r#"{"say":"Hi"#),
            (2, r#"\qprivate"#), (2, "private"), (3, r#"{"say":"New"#),
        ].map(|(index, text)| json!({"event":"step_update","step_update":{"conversation_id":"t","step_index":index,
            "state":"ACTIVE","step_type":"agent_response","text_delta":text}}).to_string());
        let v = crate::agent::progress::replay(Agy.stream(), &events.join("\n"));
        assert_eq!(v[1].detail, "Checking files");
        assert_eq!(v[2].preview, "Hi");
        assert!(v[3].preview.is_empty());
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!(v[5].preview, "New");
    }

    #[test]
    fn streams_sections_before_say_and_commits_the_same_page() {
        use super::super::tests::{PANEL_FIRST, PANEL_REST, assert_panel_streaming};
        let text = format!("{PANEL_FIRST}{PANEL_REST}");
        let answer: Value = serde_json::from_str(&text).unwrap();
        let step = |state, s: &str| json!({"event":"step_update","step_update":{"conversation_id":"t",
            "step_index":1,"step_type":"agent_response","state":state,"text_delta":s}});
        assert_panel_streaming(&Agy, vec![
            step("ACTIVE", PANEL_FIRST), step("ACTIVE", PANEL_REST), step("DONE", &text),
            json!({"event":"result","result":{"conversation_id":"t","status":"SUCCESS","structured_output":answer}}),
        ]);
    }

    #[test]
    fn parallel_subagents_use_invocation_duration_and_isolate_other_conversations() {
        let v = crate::agent::progress::replay(Agy.stream(), r#"{"event":"init","conversation_id":"p"}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":1,"state":"ACTIVE","step_type":"tool","tool_name":"invoke_subagent","tool_info":{"parameters":{"Role":"Research","Prompt":"private","toolSummary":"Checking routes"}}}}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"invoke_subagent","tool_info":{"parameters":{"TypeName":"Scout"}}}}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":3,"state":"ACTIVE","step_type":"tool","tool_name":"manage_subagents"}}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":4,"state":"ACTIVE","step_type":"tool","tool_name":"send_message","tool_info":{"parameters":{"Message":"private"}}}}
{"event":"step_update","step_update":{"conversation_id":"child","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"{\"say\":\"private\"}"}}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":1,"state":"DONE","step_type":"tool","is_error":true,"duration_seconds":12.25}}
{"event":"step_update","step_update":{"conversation_id":"p","step_index":2,"state":"DONE","step_type":"tool","duration_seconds":3.9}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!((v[5].active_helpers, v[5].active_tools), (2, 4));
        assert_eq!((v[5].steps[0].label.as_str(), v[5].steps[1].label.as_str()), ("Scout", "Research"));
        assert_eq!(v[5].steps[1].helper.as_ref().unwrap().child, "Checking routes");
        assert_eq!(v[6].active_helpers, 1);
        assert_eq!(v[7].active_helpers, 0);
        assert_eq!((v[7].steps[2].secs, v[7].steps[3].secs), (3, 12));
        assert_eq!(v[7].steps[3].status, crate::stream::Status::Failed);
    }

    #[test]
    fn agy_pairs_by_thread_and_step_and_reads_completed_responses() {
        let v = crate::agent::progress::replay(Agy.stream(), include_str!("agy/command_answer.jsonl"));
        assert_eq!(v[2].detail, "76 tokens");
        assert_eq!((v[3].active_tools, v[4].active_tools), (1, 0));
        assert_eq!(v[5].preview, "measured");
        assert_eq!(v.last().unwrap().phase, 7);
        let v = crate::agent::progress::replay(Agy.stream(), r#"{"event":"step_update","step_update":{"conversation_id":"a","step_index":3,"state":"ACTIVE","step_type":"tool","tool_name":"invoke_subagent"}}
{"event":"step_update","step_update":{"conversation_id":"b","step_index":3,"state":"DONE","step_type":"tool"}}
{"event":"step_update","step_update":{"conversation_id":"a","step_index":3,"state":"DONE","step_type":"tool"}}"#);
        assert_eq!((v[1].active_helpers, v[2].active_tools), (1, 0));
    }

    /// A recorded stream through the reader as a round's is: every line, then its end.
    fn replay(resumed: Option<&str>, stream: &str) -> (io::Result<Ended>, Vec<String>) {
        replay_with(resumed, stream, "its stderr")
    }

    fn replay_with(resumed: Option<&str>, stream: &str, stderr: &str) -> (io::Result<Ended>, Vec<String>) {
        let mut reader = Agy.reader(resumed);
        let mut said = Vec::new();
        for line in stream.lines() {
            reader.stream.line(line, &mut |progress| {
                if let Progress::Start { label: doing, .. } = progress {
                    said.push(doing.to_string());
                }
            });
        }
        (reader.end(Ending { exit: Some(0), refused: 0 }, stderr), said)
    }

    fn answered(ended: io::Result<Ended>) -> (String, Value) {
        match ended.unwrap() {
            Ended::Answered { thread, answer, .. } => (thread, answer),
            Ended::OutOfSteps { .. } => panic!("out of steps"),
        }
    }

    /// A schema'd answer, fresh and resumed, is its structured output in its conversation.
    #[test]
    fn an_answer_is_its_structured_output_in_its_conversation() {
        let (thread, answer) = answered(replay(None, include_str!("agy/schema.jsonl")).0);
        assert_eq!(thread, "98e88eaf-2773-43ef-9e2b-3a6ea53739e7");
        assert_eq!(answer, json!({ "say": "hello", "steps": [] }));
        let full = answered(replay(None, include_str!("agy/schema_full.jsonl")).0);
        assert_eq!(full.0, "1399a5df-6efc-428a-9628-690df3ae3270");
        let resumed = answered(replay(Some("1399a5df-6efc-428a-9628-690df3ae3270"), include_str!("agy/resumed_schema.jsonl")).0);
        assert_eq!(resumed.1["say"], "resumed");
        // the conversation it was asked to go on, or none of it
        let other = replay(Some("00000000-0000-0000-0000-000000000000"), include_str!("agy/resumed_schema.jsonl")).0;
        assert!(other.err().unwrap().to_string().contains("not the one it was asked to go on"));
    }

    /// Steps under way are said as they start; a stream with no result says why it gave none.
    #[test]
    fn steps_are_said_as_they_start_and_no_result_says_why() {
        let (ended, said) = replay(None, include_str!("agy/tools.jsonl"));
        assert_eq!(said, ["Running echo", "Reading CLAUDE.md", "Editing agy-probe.txt"]);
        assert_eq!(ended.err().unwrap().to_string(), "agy gave no result: it exited with 0; stderr: its stderr");
    }

    /// An answer outside the schema, and agy's own errors, are said in its words.
    #[test]
    fn errors_are_said_in_agys_words() {
        let plain = replay(None, include_str!("agy/resume.jsonl")).0.err().unwrap().to_string();
        assert_eq!(plain, "agy's answer was not the schema: ok\n");
        let unknown = replay(None, include_str!("agy/unknown.jsonl")).0.err().unwrap().to_string();
        assert_eq!(unknown, "agy reported an error: conversation \"00000000-0000-0000-0000-000000000000\" not found (ERROR)");
    }

    /// The step limit's hook ends the turn; the reader reads that as out of steps, its
    /// conversation kept to go on. Both streams are `agy_for_real`'s (2026-12-07): this
    /// module's hooks run by the built exe, a command allowed, the second round ended at
    /// its limit of one model call.
    #[test]
    fn the_step_limit_ends_a_turn_out_of_steps() {
        assert_eq!(invocation(&json!({ "invocationNum": 11 }), 12), json!({}));
        let ended = invocation(&json!({ "invocationNum": 12 }), 12);
        assert_eq!(ended["terminationBehavior"], "terminate");
        let (answer, said) = replay(None, include_str!("agy/command_answer.jsonl"));
        assert_eq!(said, ["Running echo"]);
        assert_eq!(answered(answer).1, json!({ "say": "measured", "steps": [] }));
        let (limited, said) = replay(None, include_str!("agy/out_of_steps.jsonl"));
        assert_eq!(said, ["Running echo"]);
        let thread = "e684b69d-1f52-4bea-b707-0cddee69cef5";
        assert!(matches!(limited.unwrap(), Ended::OutOfSteps { thread: id, .. } if id == thread));
        // out of steps in another conversation than the one it was asked to go on is no answer
        let other = replay(Some("00000000-0000-0000-0000-000000000000"), include_str!("agy/out_of_steps.jsonl")).0;
        assert!(other.err().unwrap().to_string().contains("not the one it was asked to go on"));
    }

    /// A quota refusal is said in agy's words, from its stderr when the result says
    /// nothing, and is QuotaExceeded (requests.rs starts no turn after a thinking time that
    /// met one). quota.err is agy's stderr at a refusal (2026-12-06, error_id as written);
    /// the result line is the shape agy gave the step limit's error (out_of_steps.jsonl).
    #[test]
    fn a_quota_refusal_is_said_and_known() {
        let result = r#"{"event":"result","result":{"conversation_id":"c1","status":"ERROR","response":"","error":""}}"#;
        let err = replay_with(None, result, include_str!("agy/quota.err")).0.err().unwrap();
        assert_eq!(err.kind(), io::ErrorKind::QuotaExceeded);
        let said = err.to_string();
        assert!(said.starts_with("agy reported an error: RESOURCE_EXHAUSTED (code 429): Individual quota reached."), "{said}");
        assert!(said.contains("Resets in 3h51m38s") && said.ends_with("(RESOURCE_EXHAUSTED)"), "{said}");
        let other = replay(None, include_str!("agy/unknown.jsonl")).0.err().unwrap();
        assert_eq!(other.kind(), io::ErrorKind::Other);
    }

    #[test]
    fn only_registered_calls_pass_the_mcp_dispatcher() {
        let decision = |args: Value| tool(&json!({"toolCall":{"name":"call_mcp_tool","args":args}}))["decision"].clone();
        for (name, args) in [
            ("panel_draft",json!({"clear":true})), ("chat_draft",json!({"text":"draft"})),
            ("compendium_lookup",json!({"kind":"item","id":1})), ("compendium_search",json!({"query":"A"})),
            ("item_info",json!({"items":[11815]})), ("harvest_query",json!({"action":"quests"})),
            ("recipe_lookup",json!({"mode":"uses","query":1})), ("creature_combat",json!({"query":1})),
            ("market_query",json!({"mode":"board"})), ("economy_plan",json!({"mode":"crafts"})),
            ("journal_query",json!({"action":"show","of":"money"})), ("game_read",json!({"mode":"character"})),
            ("take_screenshot",json!({"crop":"window","name":"UI-test_1"})),
            ("nav_tool",json!({"action":"aim","npc":1})), ("errand_tool",json!({"action":"route","plan":"town"})),
            ("cvar_tool",json!({"action":"get","name":"uiScale"})), ("pickup_followups",json!({"ticket":"42"})),
        ] {
            let call = |server, input| json!({"ServerName":server,"ToolName":name,"Arguments":input});
            assert_eq!(decision(call("wow_companion",args.clone())), "allow", "{name}");
            assert_eq!(decision(call("other",args)), "deny");
            assert_eq!(decision(call("wow_companion",json!({"oops":1}))), "deny");
        }
        let reason = |name| tool(&json!({"toolCall":{"name":"call_mcp_tool","args":{
            "ServerName":"wow_companion","ToolName":name,"Arguments":{"crop":"desktop"}
        }}}))["reason"].clone();
        assert_eq!(reason("take_screenshot"), "crop must be full or window");
        assert_eq!(reason("unknown"), "Unregistered MCP tool: wow_companion/unknown");
        for args in [json!(null), json!([]), json!({"ServerName":"wow_companion","ToolName":"nav_tool"}),
            json!({"ServerName":"wow_companion","ToolName":"game_read","Arguments":{"mode":"lua","code":"SetCVar('x',1)"}}),
            json!({"ServerName":"wow_companion","ToolName":"take_screenshot","Arguments":{"name":"../outside"}}),
            json!({"ServerName":"wow_companion","ToolName":7}),
            json!({"ServerName":"wow_companion","ToolName":"compendium_lookup","Arguments":{"id":-1}}),
            json!({"ServerName":"wow_companion","ToolName":"anything_else"}),
            json!({"ServerName":"wow_companion","ToolName":"item_info","Arguments":[]})] {
            assert_eq!(decision(args), "deny");
        }
    }

    #[test]
    fn the_hooks_refuse_the_background_and_hold_an_answer_once() {
        let call = |daemon: bool| json!({ "toolCall": { "name": "run_command", "args": { "CommandLine": "x", "IsDaemon": daemon } } });
        assert_eq!(tool(&call(true))["decision"], "deny");
        assert_eq!(tool(&call(false))["decision"], "allow");
        assert_eq!(tool(&json!({}))["decision"], "deny");
        for name in ["call_mcp_tool", "open_browser_url", "schedule"] {
            assert_eq!(tool(&json!({ "toolCall": { "name": name } }))["decision"], "deny", "{name}");
        }
        for name in ["finish", "manage_task", "read_file"] {
            assert_eq!(tool(&json!({ "toolCall": { "name": name } }))["decision"], "allow", "{name}");
        }
        let over = || Some("rewrite them".to_string());
        let ended = |how: &str, run: u64| json!({ "terminationReason": how, "executionNum": run, "continuationActive": false });
        assert_eq!(stop(&ended("TERMINAL_STEP_TYPE", 0), over())["decision"], "continue");
        assert_eq!(stop(&ended("TERMINAL_STEP_TYPE", 1), over())["decision"], "allow");
        assert_eq!(stop(&ended("TERMINAL_STEP_TYPE", 0), None)["decision"], "allow");
        // the step limit's end (measured), and any other, is let stop
        assert_eq!(stop(&ended("TERMINAL_CUSTOM_HOOK", 0), over())["decision"], "allow");
        assert_eq!(stop(&json!({ "executionNum": 0 }), over())["decision"], "allow");
    }

    /// What a round writes to run: the definition's tools and the hooks, each this exe's.
    #[test]
    fn a_round_is_given_its_tools_and_hooks() {
        let player_def = definition(std::path::Path::new(r"C:\A B\wow-companion.exe"), false);
        let servers = player_def.lines().find_map(|l| l.strip_prefix("mcpServers: ")).unwrap();
        assert_eq!(serde_json::from_str::<Value>(servers).unwrap(),
            json!([{"name":"wow_companion","command":r"C:\A B\wow-companion.exe","args":["mcp"]}]));
        assert!(!player_def.contains("inheritMcp"));
        assert!(player_def.contains("subagent: true") && player_def.contains("  - define_subagent\n"));
        assert!(player_def.starts_with("---\nname: wow-companion\n") && player_def.contains("  - finish\n"), "{player_def}");
        let dev_def = definition(std::path::Path::new(r"C:\A B\wow-companion.exe"), true);
        let dev_servers = dev_def.lines().find_map(|l| l.strip_prefix("mcpServers: ")).unwrap();
        assert_eq!(serde_json::from_str::<Value>(dev_servers).unwrap(), json!([
            {"name":"wow_companion","command":r"C:\A B\wow-companion.exe","args":["mcp"]},
            {"name":"wow_companion_dev","command":r"C:\A B\wow-companion.exe","args":["mcp","--dev"]}
        ]));
        let hooks = hooks(r"C:\A B\wow-companion.exe", "", "12");
        assert_eq!(hooks[AGENT]["PreInvocation"][0]["command"], r#""C:\A B\wow-companion.exe" engine-hook agy invocation 12"#);
        assert_eq!(hooks[AGENT]["Stop"][0]["command"], r#""C:\A B\wow-companion.exe" engine-hook agy stop main"#);
    }

    /// A stand-in agy: what it was started with kept in `seen.jsonl` beside it, and a
    /// schema'd answer in the conversation it was asked to go on, else a new one.
    const STAND_IN: &str = r#"
const fs = require('fs');
let stdin = '';
process.stdin.on('data', d => stdin += d).on('end', () => {
  const argv = process.argv.slice(2);
  const schema = JSON.parse(fs.readFileSync(argv[argv.indexOf('--json-schema') + 1], 'utf8'));
  require('node:assert/strict').equal(schema.properties.panel.$ref, '#/$defs/page');
  require('node:assert/strict').equal(process.env.WOW_COMPANION_SLOT, 'l2');
  const at = argv.indexOf('--conversation');
  const id = at < 0 ? 'c-new' : argv[at + 1];
  fs.appendFileSync(__dirname + '/seen.jsonl', JSON.stringify({ argv, stdin, cwd: process.cwd() }) + '\n');
  const result = { conversation_id: id, status: 'SUCCESS', structured_output: { say: 'hello', steps: [] } };
  process.stdout.write(JSON.stringify({ event: 'init', conversation_id: id }) + '\n' + JSON.stringify({ event: 'result', result }) + '\n');
});
"#;

    /// The child: L2 on agy, asked twice, a compaction, then started over.
    #[test]
    #[ignore = "run by a_conversation_on_agy_runs_and_keeps_its_own_thread, in a process of its own"]
    fn agy_conversation_driven() {
        if std::env::var_os(super::super::tests::OWN).is_none() {
            return;
        }
        let dir = wow_companion_settings::made_dir().unwrap();
        fs::write(dir.join("settings.toml"), "agent_cli_l2 = \"agy\"\nagent_model_l2 = \"m1\"\nthink_l2 = \"m-think\"\n").unwrap();
        use crate::conversation::Conversation;
        let claude = Conversation { thread: Some("claude-thread".into()), ..Default::default() };
        claude.save("claude", "l2").unwrap();
        let context = "-- WowCompanion context, 2026-12-01 10:00:00\n== character ==\nDruid 22".to_string();
        let mut l2 = crate::agent::Session::resumed_slot("l2");
        l2.setup = "SETUP".into();
        for (job, said) in [(21, "<player>hi</player>"), (22, "<player>again</player>")] {
            let run = l2.start(job, 0, said, Some(context.clone())).unwrap();
            // the hooks call the slot's own copy of the exe
            let round = dir.join("engines").join("slot-agy-l2");
            let hooks = fs::read_to_string(round.join(".agents").join("hooks.json")).unwrap();
            let own = round.join("bin").join(std::env::current_exe().unwrap().file_name().unwrap());
            assert!(own.is_file() && hooks.contains(&own.display().to_string().replace('\\', "\\\\")), "{hooks}");
            let spoken = l2.finish(&run, |_| {}, || false).unwrap().unwrap();
            assert_eq!(spoken.say, "hello");
            assert!(round.exists(), "the slot's folder stays alive across resumed turns");
            // a copy taking over before the answer was delivered reads the round as agy's
            let mut other = crate::agent::Session::resumed_slot("l2");
            assert_eq!(other.finish(&run, |_| {}, || false).unwrap().unwrap().say, "hello");
            crate::runs::finished(job);
        }
        // a thinking round with changed appended setup must not poison the conversation's stamp
        wow_companion_settings::Settings::update(|settings| {
            settings.set("dev_load_l2", "on");
            Ok(())
        }).unwrap();
        l2.setup = "SETUP-CHANGED".into();
        let think = l2.start_thinking(220, "<companion>ponder</companion>", "after thinking").unwrap();
        assert_eq!(l2.finish(&think, |_| {}, || false).unwrap().unwrap().say, "hello");
        crate::runs::finished(220);
        // the next resumed conversation turn MUST still receive the updated appended block
        let run = l2.start(221, 0, "<player>after-think</player>", Some(context.clone())).unwrap();
        assert_eq!(l2.finish(&run, |_| {}, || false).unwrap().unwrap().say, "hello");
        crate::runs::finished(221);
        let state = Conversation::load("agy", "l2").unwrap();
        assert!(state.rules_seen.is_some() && state.prompt_hashes.is_some());
        assert_eq!(state.thread.as_deref(), Some("c-new"));
        let compact = l2.start(23, 0, crate::jobs::COMPACT, None).err().unwrap().to_string();
        assert_eq!(compact, "agy cannot compact a conversation: start it over instead");
        l2.forget_on("agy").unwrap();
        assert_eq!(Conversation::load("agy", "l2").unwrap(), Conversation::default());
        assert!(!dir.join("engines").join("slot-agy-l2").exists());
        assert_eq!(Conversation::load("claude", "l2").unwrap(), claude);
        println!("<<<DRIVEN>>>");
    }

    /// A conversation set to agy runs on it from end to end through `Session`, as requests.rs
    /// drives one: its rules, profile and request on stdin, the model asked for, its own
    /// thread kept and resumed, the character told once, a compaction refused, and starting
    /// over forgets agy's thread and leaves `claude -p`'s. Needs node on PATH.
    #[cfg(windows)]
    #[test]
    fn a_conversation_on_agy_runs_and_keeps_its_own_thread() {
        let files = [("stand-in.js", STAND_IN), ("agy.cmd", "@node \"%~dp0stand-in.js\" %*\r\n")];
        let (out, own) = super::super::tests::in_own_companion("agent::engine::agy::tests::agy_conversation_driven", &files);
        let printed = String::from_utf8_lossy(&out.stdout);
        assert!(printed.contains("<<<DRIVEN>>>"), "{printed}\n{}", String::from_utf8_lossy(&out.stderr));
        let seen: Vec<Value> = fs::read_to_string(own.bin.join("seen.jsonl")).unwrap().lines().map(|line| serde_json::from_str(line).unwrap()).collect();
        assert_eq!(seen.len(), 4);
        let argv = |at: usize| -> Vec<String> { seen[at]["argv"].as_array().unwrap().iter().map(|arg| arg.as_str().unwrap().to_string()).collect() };
        let after = |at: usize, flag: &str| argv(at).iter().position(|arg| arg == flag).map(|i| argv(at)[i + 1].clone());
        assert_eq!(after(0, "--model").as_deref(), Some("m1"));
        assert_eq!(after(2, "--model").as_deref(), Some("m-think"));
        assert_eq!(after(3, "--model").as_deref(), Some("m1"));
        assert_eq!(after(0, "--agent").as_deref(), Some(AGENT));
        assert_eq!(after(0, "--conversation"), None);
        assert_eq!(after(1, "--conversation").as_deref(), Some("c-new"));
        let add_dirs: Vec<String> = argv(0)
            .windows(2)
            .filter_map(|w| (w[0] == "--add-dir").then(|| w[1].clone()))
            .collect();
        assert_eq!(add_dirs.len(), 2);
        assert_eq!(add_dirs[0].trim_end_matches('\\'), own.home.display().to_string());
        assert!(add_dirs[1].ends_with(r"engines\slot-agy-l2"));
        assert_eq!(seen[0]["cwd"].as_str().unwrap().trim_end_matches('\\'), own.home.display().to_string());
        let told = |at: usize| -> String {
            let line: Value = serde_json::from_str(seen[at]["stdin"].as_str().unwrap()).unwrap();
            line["message"]["content"].as_str().unwrap().to_string()
        };
        let rules = fs::read_to_string(own.home.join("agent").join("rules.md")).unwrap();
        assert!(told(0).starts_with(&format!("<system>\n{}", rules.trim_end())), "the rules go on the first request");
        assert!(told(0).contains(d::PURPOSE) && told(2).contains(d::PURPOSE));
        assert!(told(0).contains("# The player's profile") && told(0).contains("SETUP"));
        assert!(!told(1).contains("<system>"), "unchanged rules and profile are not resent on resumed turns");
        assert!(told(0).contains("<character>\n") && told(0).ends_with("<player>hi</player>"));
        assert!(!told(1).contains("<character>\n") && told(1).ends_with("<player>again</player>"), "the character told once");
        assert!(told(2).contains("SETUP-CHANGED"), "thinking round gets the updated appended context");
        assert!(!told(0).contains("tools/preview.py") && !told(1).contains("tools/preview.py"));
        assert!(told(2).contains("tools/preview.py") && told(3).contains("tools/preview.py"));
        assert!(told(3).contains("SETUP-CHANGED") && !told(3).contains(rules.trim_end()),
            "resumed turn after thinking resends changed appended context without resending unchanged rules");
        let _ = fs::remove_dir_all(&own.root);
    }

    /// Real `agy.exe --version` and `agy.exe usage --json` run cleanly on the
    /// hidden Win32 desktop (`WowCompanionHidden`) with stdout captured and zero
    /// visible windows on the user's desktop.
    #[cfg(windows)]
    #[test]
    fn agy_runs_on_hidden_desktop_without_windows() {
        let Some(agy) = wow_companion_settings::platform::find_program("agy") else {
            return;
        };
        const GB: u64 = 1 << 30;
        let dir = std::env::temp_dir().join(format!("wc-hidden-agy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let in_path = dir.join("in.txt");
        fs::write(&in_path, b"").unwrap();
        for (name, args, expect) in [
            ("version", vec!["--version"], "."),
            ("usage", vec!["usage", "--json"], "\"command\""),
        ] {
            let out_path = dir.join(format!("{name}.out"));
            let err_path = dir.join(format!("{name}.err"));
            let mut cmd = Command::new(&agy);
            cmd.args(&args);
            let stdin = fs::File::open(&in_path).unwrap();
            let stdout = fs::File::create(&out_path).unwrap();
            let stderr = fs::File::create(&err_path).unwrap();
            let (proc, _tree) = wow_companion_settings::platform::Contained::spawn_hidden(
                &cmd,
                &stdin,
                &stdout,
                &stderr,
                0x0800_0000 | 0x0000_0200,
                2 * GB,
                4 * GB,
                |_, _| Ok(()),
            )
            .expect("spawn_hidden agy");
            drop((stdin, stdout, stderr));
            for _ in 0..300 {
                if !proc.running() {
                    break;
                }
                std::thread::sleep(std::time::Duration::from_millis(50));
            }
            assert!(!proc.running(), "agy {name} timed out");
            assert_eq!(proc.exit_code(), Some(0), "agy {name} stderr: {}", fs::read_to_string(&err_path).unwrap_or_default());
            let out = fs::read_to_string(&out_path).unwrap();
            assert!(out.contains(expect), "agy {name} unexpected stdout: {out:?}");
        }
        let _ = fs::remove_dir_all(&dir);
    }

    /// Two real rounds of agy as the companion starts them, its hooks this checkout's built
    /// exe: one that answers after a command, and the same with a step limit of one, which
    /// ends out of steps. Costs agy quota, so run by hand: `WC_AGY_EXE=<target\debug\
    /// wow-companion.exe> python -I tools/guard.py tools/cargo.py test --no-default-features -p
    /// wow-companion agy_for_real -- --ignored --nocapture`; each stream is kept in the
    /// temp folder it prints.
    #[test]
    #[ignore = "runs agy for real (quota): WC_AGY_EXE names the built exe its hooks call"]
    fn agy_for_real() {
        let exe = std::path::PathBuf::from(std::env::var_os("WC_AGY_EXE").expect("WC_AGY_EXE: the built wow-companion.exe"));
        let dir = std::env::temp_dir().join(format!("wc-agy-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        println!("streams in {}", dir.display());
        fs::write(dir.join("rules.md"), "You are a test of the WoW Companion's agent. Answer in the schema; keep `say` short.").unwrap();
        fs::write(dir.join("appended.md"), "# This conversation\n\nSix (key `quick`)").unwrap();
        for turns in ["12", "1"] {
            let folder = dir.join(format!("round-{turns}"));
            fs::create_dir_all(&folder).unwrap();
            let mut turn = Turn {
                launch: None, number: 0,
                source: &exe,
                slot: "quick",
                model: Some("gemini-4-neon-low"),
                effort: None,
                state: &mut Default::default(),
                rules: &dir.join("rules.md"),
                appended: &dir.join("appended.md"),
                message: "Run the shell command `echo measured` with run_command, then answer with `say` set to what it printed and no steps.",
                thinking: false,
                turns,
                folder: &folder,
                exe: &exe,
                dev: false,
            };
            let (mut agy, stdin) = Agy.start(&mut turn).unwrap();
            let mut child = agy
                .stdin(std::process::Stdio::piped())
                .stdout(std::process::Stdio::piped())
                .stderr(std::process::Stdio::piped())
                .spawn()
                .unwrap();
            std::io::Write::write_all(&mut child.stdin.take().unwrap(), stdin.as_bytes()).unwrap();
            let out = child.wait_with_output().unwrap();
            let stream = String::from_utf8_lossy(&out.stdout).to_string();
            fs::write(dir.join(format!("turns-{turns}.jsonl")), &stream).unwrap();
            let (ended, said) = replay(None, &stream);
            println!("turns {turns}: said {said:?}; stderr {}", String::from_utf8_lossy(&out.stderr));
            match ended {
                Ok(Ended::Answered { thread, answer, .. }) if turns == "12" => println!("answered in {thread:?}: {answer}"),
                Ok(Ended::OutOfSteps { thread, .. }) if turns == "1" => println!("out of steps in {thread:?}"),
                Ok(Ended::Answered { answer, .. }) => panic!("turns {turns}: answered {answer}"),
                Ok(Ended::OutOfSteps { .. }) => panic!("turns {turns}: out of steps"),
                Err(err) => panic!("turns {turns}: {err}"),
            }
        }
    }
}
