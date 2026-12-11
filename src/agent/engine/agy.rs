//! `agy` (the Antigravity CLI, Gemini models such as `gemini-4-neon-low`) as an engine
//! (engine.rs): `agent_cli_<conversation> = "agy"`. Measured on agy 1.5.25 (fixtures in
//! agy/, recorded from it; player/research/agy-measure/).
//!
//! How it runs: one process a round, `--input-format stream-json --output-format
//! stream-json` from the repository root, the round's whole text as one NDJSON line on
//! stdin, `--json-schema` the default's schema, `--conversation` its thread. agy reads an
//! agent's definition (`.agents/agents/<name>.md`: its tools) and its hooks
//! (`.agents/hooks.json`, keyed by the agent's name) from a folder given with `--add-dir`:
//! both are written into the round's own folder (engines\<job>-<round>\), so they act on
//! this round alone, never on a developer's agy or on an agy the agent starts (which is
//! given no such folder); the hooks' commands name the round's own copy of the companion's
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
//!   other tool too, so no browser, MCP or scheduling tool is called by the agent. An
//!   agent's tools and its body are fixed when its conversation begins (measured: a
//!   resumed one kept both); a change to TOOLS takes a fresh thread. Unmeasured: whether a
//!   helper started with invoke_subagent is held to these tools and these hooks.
//! - Hooks: PreToolUse refuses a tool outside TOOLS and a command started in the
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
//! - No system prompt that is read afresh: an agent's body is fixed when its thread begins
//!   (measured), so the rules, the profile and the notes ride in every request's message,
//!   and a conversation grows by them (about 12k tokens a request with Main's rules and
//!   this player's profile, 2026-12-07).
//! - No compaction (headless `/compact` reaches the model as words; `agy conversations
//!   compact` only tidies files on disk) and no size of the conversation reported: a long
//!   one is started over by hand.
//! - No silent-site probe before a page is read (hook.rs `fetch` is WebFetch's), no
//!   reasoning shown as it streams, no `--effort` (agy's models carry their tier in their
//!   name). The player's own agy settings, rules and configured MCP servers are not kept
//!   out of the process (no flag does it); its MCP tools are not the agent's (above).
//! - The model, unless `agent_model_<conversation>` names one, is agy's own default; a
//!   thinking time runs on the conversation's model.

use std::{fs, io, io::Read as _, path::{Path, PathBuf}, process::Command};

use serde_json::{json, Value};

use super::{Ended, Engine, Reader, Turn};
use crate::{agent::Progress, runs::Ending};

pub(super) struct Agy;

/// The agent's name in its definition and its hooks.
const AGENT: &str = "wow-companion";
/// What the step limit's hook ends a turn with, read back as out of steps.
const OUT_OF_STEPS: &str = "WOW_COMPANION_OUT_OF_STEPS";
/// The agent's tools; agy adds `IMPLIED` beside run_command.
const TOOLS: [&str; 12] = [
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
const DIFFERENCES: &str = "the rules, profile and notes ride in every message (no system prompt read afresh), \
so a conversation grows by them; no compaction and no size reported; no silent-site probe, no streamed \
reasoning, no --effort; the player's own agy settings and MCP servers still load (src/agent/engine/agy.rs)";

const REFUSED: &str = "Refused: nothing runs in the background here. Your turn is one process that ends \
when you answer, so a command left running is killed with it and its work is lost. Run it in the \
foreground; work that must outlive your turn goes to a detached process (agent/rules.md).";

impl Engine for Agy {
    fn name(&self) -> &'static str {
        "agy"
    }

    fn label(&self) -> &'static str {
        "Gemini"
    }

    fn differences(&self) -> &'static str {
        DIFFERENCES
    }

    fn compacts(&self) -> bool {
        false
    }

    fn start(&self, turn: &Turn) -> io::Result<(Command, String)> {
        let program = wow_companion_settings::platform::find_program("agy")
            .ok_or_else(|| io::Error::other("the agy command is not on PATH: install the Antigravity CLI and sign in"))?;
        let agents = turn.folder.join(".agents");
        fs::create_dir_all(agents.join("agents"))?;
        fs::write(agents.join("agents").join(format!("{AGENT}.md")), definition())?;
        fs::write(agents.join("hooks.json"), hooks(&turn.exe.display().to_string(), turn.slot, turn.turns).to_string())?;
        let schema = turn.folder.join("reply.json");
        fs::write(&schema, crate::agent::schema().to_string())?;
        let mut agy = Command::new(program);
        let home = wow_companion_settings::home();
        // home() as the first --add-dir so agy sets Command Working Directory to it, not to
        // turn.folder (which is deleted after the round and breaks run_command on resumed turns)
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
        if let Some(thread) = turn.thread {
            agy.args(["--conversation", thread]);
        }
        // The strip reader the rules start, and the round recorded in the journal.
        agy.env("WOW_COMPANION_EXE", turn.exe)
            .env(crate::agent::ROUND_ENV, format!("{} {}", if turn.thinking { "thinking" } else { "turn" }, turn.model.unwrap_or("agy")));
        Ok((agy, stdin(turn)?))
    }

    fn reader(&self, resumed: Option<&str>, _folder: &std::path::Path) -> Box<dyn Reader> {
        Box::new(Stream { resumed: resumed.map(str::to_string), result: None, unread: Vec::new() })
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

    fn committed(&self, slot: &str, folder: &Path, thread: Option<&str>) {
        let Some(thread) = thread else { return };
        let pending = folder.join("sent-pending.txt");
        let Ok(hashes) = fs::read_to_string(&pending) else { return };
        let _ = fs::remove_file(&pending);
        if let Some(path) = stamp_path(slot) {
            let _ = fs::write(path, format!("{thread}\n{hashes}"));
        }
    }

    fn forgot(&self, slot: &str) {
        if let Some(path) = stamp_path(slot) {
            let _ = fs::remove_file(path);
        }
    }
}

fn stamp_path(slot: &str) -> Option<PathBuf> {
    let slot = wow_companion_voice::Slot::named(slot);
    wow_companion_settings::made_dir().ok().map(|d| d.join(format!("agy-sent-{slot}.txt")))
}

/// The agent's definition: its tools, nothing else (its body would be fixed for the thread).
fn definition() -> String {
    let tools: String = TOOLS.iter().map(|tool| format!("  - {tool}\n")).collect();
    format!("---\nname: {AGENT}\ndescription: WoW Companion's agent\nmainAgent: true\nsubagent: false\ntools:\n{tools}---\n")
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
/// the thread does not grow by ~12k tokens on every turn. Ephemeral thinking rounds never
/// read or touch the conversation's hash stamp.
fn stdin(turn: &Turn) -> io::Result<String> {
    let rules = fs::read_to_string(turn.rules)?;
    let appended = fs::read_to_string(turn.appended)?;
    let mut send_rules = true;
    let mut send_appended = true;

    if !turn.thinking {
        let rules_h = hash_hex(rules.trim_end());
        let appended_h = hash_hex(&stable_appended(appended.trim_end()));
        if let (Some(thread), Some(path)) = (turn.thread, stamp_path(turn.slot)) {
            if let Ok(prev) = fs::read_to_string(path) {
                let mut lines = prev.lines();
                let prev_thread = lines.next().unwrap_or("");
                let prev_rules = lines.next().unwrap_or("");
                let prev_appended = lines.next().unwrap_or("");
                if prev_thread == thread {
                    send_rules = prev_rules != rules_h;
                    send_appended = prev_appended != appended_h;
                }
            }
        }
        let _ = fs::write(turn.folder.join("sent-pending.txt"), format!("{rules_h}\n{appended_h}\n"));
    }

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

/// PreToolUse: a tool not the agent's, and a command in the background, are refused.
fn tool(call: &Value) -> Value {
    let name = call.pointer("/toolCall/name").and_then(Value::as_str).unwrap_or_default();
    if !TOOLS.contains(&name) && name != IMPLIED {
        return json!({ "decision": "deny", "reason": format!("Refused: {name:?} is not one of your tools here.") });
    }
    let background = name == "run_command" && call.pointer("/toolCall/args/IsDaemon").and_then(Value::as_bool) == Some(true);
    if background { json!({ "decision": "deny", "reason": REFUSED }) } else { json!({ "decision": "allow" }) }
}

/// PreInvocation: the turn ends once it has made `turns` model calls.
fn invocation(call: &Value, turns: u64) -> Value {
    if call.get("invocationNum").and_then(Value::as_u64).is_some_and(|made| made >= turns) {
        json!({ "injectSteps": [ { "errorMessage": { "userMessage": OUT_OF_STEPS } } ], "terminationBehavior": "terminate" })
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

/// One round's stream: its result, and the newest lines that were not JSON.
struct Stream {
    resumed: Option<String>,
    result: Option<Value>,
    unread: Vec<String>,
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
        match event.get("event").and_then(Value::as_str) {
            Some("step_update") => {
                if let Some(doing) = doing(&event["step_update"]) {
                    progress(Progress::Doing(&doing));
                }
            }
            Some("result") => self.result = Some(event["result"].take()),
            _ => {}
        }
    }

    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended> {
        let Some(result) = self.result else { return Err(io::Error::other(super::no_result("agy", ending, stderr, &self.unread))) };
        let thread = result.get("conversation_id").and_then(Value::as_str).unwrap_or_default().to_string();
        let said = |what: &str| result.get(what).and_then(Value::as_str).unwrap_or_default();
        let succeeded = result.get("status").and_then(Value::as_str) == Some("SUCCESS");
        if !succeeded && said("error") != OUT_OF_STEPS {
            return Err(refused(said("error"), said("status"), ending, stderr));
        }
        if thread.is_empty() || self.resumed.as_deref().is_some_and(|resumed| resumed != thread) {
            return Err(io::Error::other(format!("agy answered in conversation {thread:?}, not the one it was asked to go on ({:?})", self.resumed)));
        }
        if !succeeded {
            return Ok(Ended::OutOfSteps { thread: Some(thread), context: None });
        }
        match result.get("structured_output") {
            Some(answer @ Value::Object(_)) => Ok(Ended::Answered { thread: Some(thread), answer: answer.clone(), context: None }),
            _ => Err(io::Error::other(format!("agy's answer was not the schema: {}", crate::agent::tail(said("response"))))),
        }
    }
}

/// A result that is not SUCCESS, in agy's words: its `error`, else the `AGY_ERROR` line
/// of its stderr; a quota refusal (RESOURCE_EXHAUSTED, 429) as QuotaExceeded.
fn refused(error: &str, status: &str, ending: Ending, stderr: &str) -> io::Error {
    let line = stderr.lines().rev().find_map(|line| line.trim().strip_prefix("AGY_ERROR:"));
    let detail: Value = line.and_then(|json| serde_json::from_str(json.trim()).ok()).unwrap_or_default();
    let field = |key: &str| detail.get(key).and_then(Value::as_str).unwrap_or_default();
    let words = [error.trim(), field("short_error"), stderr.trim()].into_iter().find(|words| !words.is_empty()).unwrap_or("nothing said");
    let status = [field("status"), status].into_iter().find(|status| !status.is_empty()).unwrap_or("no status");
    let quota = field("status") == "RESOURCE_EXHAUSTED" || detail.get("error_code").and_then(Value::as_u64) == Some(429);
    let limit = crate::agent::memory_limit(ending).map(|limit| format!("{limit}; ")).unwrap_or_default();
    let said = format!("{limit}agy reported an error: {} ({status})", crate::agent::tail(words));
    if quota { io::Error::new(io::ErrorKind::QuotaExceeded, said) } else { io::Error::other(said) }
}

/// A line for the player about a step under way: what, not how (agent.rs `describe`).
/// The parameters read are the ones the recorded streams show (read_file's `Path`,
/// run_command's `CommandLine`); a step whose parameter is not there is said plainly.
fn doing(step: &Value) -> Option<String> {
    if step.get("state").and_then(Value::as_str) != Some("ACTIVE") || step.get("step_type").and_then(Value::as_str) != Some("tool") {
        return None;
    }
    let get = |key: &str| step.pointer(&format!("/tool_info/parameters/{key}")).and_then(Value::as_str).unwrap_or("");
    let short = |text: &str| -> String {
        let text = text.lines().next().unwrap_or("").trim();
        if text.chars().count() > 70 { format!("{}...", text.chars().take(70).collect::<String>()) } else { text.to_string() }
    };
    let file = |path: &str| path.rsplit(['/', '\\']).next().unwrap_or(path).to_string();
    let with = |plain: &str, what: String| if what.is_empty() { plain.to_string() } else { format!("{plain} {what}") };
    Some(match step.get("tool_name").and_then(Value::as_str)? {
        "read_file" => with("reading", file(get("Path"))),
        "edit_file" | "write_file" => with("editing", file(get("Path"))),
        "grep_search" => with("searching for", short(get("Query"))),
        "find_by_name" => with("looking for", short(get("Pattern"))),
        "search_web" => with("searching the web:", short(get("query"))),
        "read_url_content" => with("reading", short(get("Url").trim_start_matches("https://"))),
        "run_command" => "running a command".to_string(),
        "invoke_subagent" => "asking a helper".to_string(),
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A recorded stream through the reader as a round's is: every line, then its end.
    fn replay(resumed: Option<&str>, stream: &str) -> (io::Result<Ended>, Vec<String>) {
        replay_with(resumed, stream, "its stderr")
    }

    fn replay_with(resumed: Option<&str>, stream: &str, stderr: &str) -> (io::Result<Ended>, Vec<String>) {
        let mut reader = Agy.reader(resumed, std::path::Path::new("."));
        let mut said = Vec::new();
        for line in stream.lines() {
            reader.line(line, &mut |progress| {
                if let Progress::Doing(doing) = progress {
                    said.push(doing.to_string());
                }
            });
        }
        (reader.end(Ending { exit: Some(0), refused: 0 }, stderr), said)
    }

    fn answered(ended: io::Result<Ended>) -> (String, Value) {
        match ended.unwrap() {
            Ended::Answered { thread, answer, .. } => (thread.unwrap(), answer),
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
        assert_eq!(said, ["running a command", "reading CLAUDE.md", "editing agy-probe.txt"]);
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
        assert_eq!(said, ["running a command"]);
        assert_eq!(answered(answer).1, json!({ "say": "measured", "steps": [] }));
        let (limited, said) = replay(None, include_str!("agy/out_of_steps.jsonl"));
        assert_eq!(said, ["running a command"]);
        let thread = "e684b69d-1f52-4bea-b707-0cddee69cef5";
        assert!(matches!(limited.unwrap(), Ended::OutOfSteps { thread: Some(id), .. } if id == thread));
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

    /// Only a command in the background is refused; an answer is held once while the
    /// notes are over the cap.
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
        let definition = definition();
        assert!(definition.starts_with("---\nname: wow-companion\n") && definition.contains("  - finish\n"), "{definition}");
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
        fs::write(dir.join("settings.toml"), "agent_cli_l2 = \"agy\"\nagent_model_l2 = \"m1\"\n").unwrap();
        fs::write(dir.join("thread-l2.txt"), "claude-thread").unwrap();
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
        let think = l2.start_thinking(220, "<companion>ponder</companion>").unwrap();
        assert_eq!(l2.finish(&think, |_| {}, || false).unwrap().unwrap().say, "hello");
        crate::runs::finished(220);
        // the next resumed conversation turn MUST still receive the updated appended block
        let run = l2.start(221, 0, "<player>after-think</player>", Some(context.clone())).unwrap();
        assert_eq!(l2.finish(&run, |_| {}, || false).unwrap().unwrap().say, "hello");
        crate::runs::finished(221);
        // what this thread was last told is dated apart from claude's
        assert!(dir.join("rules-seen-l2-agy.txt").exists() && !dir.join("rules-seen-l2.txt").exists());
        assert!(dir.join("agy-sent-l2.txt").exists());
        assert_eq!(fs::read_to_string(dir.join("thread-agy-l2.txt")).unwrap(), "c-new");
        let compact = l2.start(23, 0, crate::jobs::COMPACT, None).err().unwrap().to_string();
        assert_eq!(compact, "agy cannot compact a conversation: start it over instead");
        l2.forget();
        assert!(!dir.join("thread-agy-l2.txt").exists());
        assert!(!dir.join("agy-sent-l2.txt").exists(), "forgetting removes the prompt-dedup stamp");
        assert!(!dir.join("engines").join("slot-agy-l2").exists());
        assert_eq!(fs::read_to_string(dir.join("thread-l2.txt")).unwrap(), "claude-thread", "claude's thread is kept");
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
            let (pid, _tree) = wow_companion_settings::platform::Contained::spawn_hidden(
                &cmd,
                &stdin,
                &stdout,
                &stderr,
                0x0800_0000 | 0x0000_0200,
                2 * GB,
                4 * GB,
            )
            .expect("spawn_hidden agy");
            drop((stdin, stdout, stderr));
            let proc = wow_companion_settings::platform::Process::open(pid).expect("process handle");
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
            let turn = Turn {
                slot: "quick",
                model: Some("gemini-4-neon-low"),
                thread: None,
                rules: &dir.join("rules.md"),
                appended: &dir.join("appended.md"),
                message: "Run the shell command `echo measured` with run_command, then answer with `say` set to what it printed and no steps.",
                thinking: false,
                turns,
                folder: &folder,
                exe: &exe,
            };
            let (mut agy, stdin) = Agy.start(&turn).unwrap();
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
