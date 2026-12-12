//! `agent_cli_<conversation> = "codex"` runs one `codex exec --json` per round.
//! `agent_effort_<conversation>` overrides the player's Codex reasoning effort for that slot.
//! Each invocation gets the current companion instructions and reply schema in its
//! round folder. The conversation message goes on stdin. Resume names the exact
//! thread, and all information needed to recover an answer is in the run's stdout.

use std::{fs, io, path::Path, process::Command};

use serde_json::{Value, json};

use super::{Ended, Engine, Reader, Turn, say::Say};
use crate::{agent::{Progress, Tool, describe as d}, runs::Ending};

pub(super) struct Codex;

impl Engine for Codex {
    fn name(&self) -> &'static str {
        "codex"
    }

    fn label(&self) -> &'static str {
        "Codex"
    }

    fn differences(&self) -> &'static str {
        "uses the player's Codex configuration and full-access tools; automatic compaction only, no model-call limit or companion tool/notes hooks"
    }

    fn compacts(&self) -> bool {
        false
    }

    fn start(&self, turn: &mut Turn) -> io::Result<(Command, String)> {
        let program = wow_companion_settings::platform::find_program("codex")
            .ok_or_else(|| io::Error::other("install the Codex CLI on PATH and sign in with codex login"))?;
        let instructions = turn.folder.join("instructions.md");
        let schema = turn.folder.join("reply.json");
        fs::write(&instructions, format!("{}\n\n{}", fs::read_to_string(turn.rules)?.trim_end(), fs::read_to_string(turn.appended)?))?;
        fs::write(&schema, reply_schema().to_string())?;

        let mut cmd = Command::new(program);
        cmd.current_dir(wow_companion_settings::home())
            .args(["exec", "--skip-git-repo-check", "--sandbox", "danger-full-access", "--add-dir"])
            .arg(wow_companion_settings::made_dir()?)
            .args(["-c", "approval_policy=never", "-c", "project_doc_max_bytes=0", "-c"])
            .arg(format!("model_instructions_file={}", instructions.display()));
        let settings = wow_companion_settings::Settings::load();
        let slot = wow_companion_voice::Slot::named(turn.slot);
        if let Some(effort) = settings.get(&format!("agent_effort_{slot}")) {
            cmd.arg("-c").arg(format!("model_reasoning_effort={effort}"));
        }
        if let Some(addons) = settings.get("addons").map(Path::new).filter(|p| p.is_dir()) {
            cmd.arg("--add-dir").arg(addons);
        }
        if turn.thinking {
            cmd.arg("--ephemeral");
        }
        if let Some(thread) = turn.state.thread.as_deref() {
            cmd.args(["resume", thread]);
        }
        if let Some(model) = turn.model {
            cmd.args(["--model", model]);
        }
        cmd.args(["--json", "--output-schema"])
            .arg(schema)
            .arg("-")
            .env("WOW_COMPANION_EXE", turn.exe)
            .env(crate::agent::ROUND_ENV, format!("{} {}", if turn.thinking { "thinking" } else { "turn" }, turn.model.unwrap_or("codex")));
        Ok((cmd, turn.message.to_owned()))
    }

    fn stream(&self) -> Box<dyn Reader> {
        Box::new(Stream::default())
    }

    fn hook(&self, _: &[String]) -> io::Result<()> {
        Err(io::Error::other("the Codex engine has no companion hooks"))
    }
}

/// Strict structured output requires every property of every object. Null represents an omitted
/// optional value, which the companion's typed step readers already accept.
fn reply_schema() -> Value {
    fn stricten(node: &mut Value) {
        if let Some(obj) = node.as_object_mut() {
            if obj.get("type").and_then(Value::as_str) == Some("object") && obj.contains_key("properties") {
                let required: Vec<String> = obj
                    .get("required")
                    .and_then(Value::as_array)
                    .map(|arr| arr.iter().filter_map(|v| v.as_str().map(str::to_string)).collect())
                    .unwrap_or_default();
                let keys: Vec<String> = obj["properties"]
                    .as_object_mut()
                    .map(|props| {
                        for (name, field) in props.iter_mut() {
                            stricten(field);
                            if !required.iter().any(|k| k == name) {
                                *field = json!({ "anyOf": [field.take(), {"type": "null"}] });
                            }
                        }
                        props.keys().cloned().collect()
                    })
                    .unwrap_or_default();
                obj.insert("required".to_string(), json!(keys));
            }
            if let Some(defs) = obj.get_mut("$defs").and_then(Value::as_object_mut) {
                for def in defs.values_mut() { stricten(def); }
            }
            if let Some(items) = obj.get_mut("items") {
                stricten(items);
            }
            if let Some(any_of) = obj.get_mut("anyOf").and_then(Value::as_array_mut) {
                for branch in any_of {
                    stricten(branch);
                }
            }
        }
    }
    let mut schema = crate::agent::schema();
    stricten(&mut schema);
    schema
}

#[derive(Default)]
struct Stream {
    thread: Option<String>,
    message: Option<String>,
    error: Option<String>,
    unread: Vec<String>,
    complete: bool,
}

fn has_http_429(text: &str) -> bool {
    let bytes = text.as_bytes();
    for (at, _) in text.match_indices("429") {
        let left_digit = at > 0 && bytes[at - 1].is_ascii_digit();
        let right_digit = at + 3 < bytes.len() && bytes[at + 3].is_ascii_digit();
        if !left_digit && !right_digit {
            return true;
        }
    }
    false
}

fn is_quota_error(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    ["rate limit", "rate_limit", "quota", "usage limit", "too many requests", "account limit"]
        .iter()
        .any(|needle| lower.contains(needle))
        || has_http_429(&lower)
}

impl Stream {
    fn item(&mut self, item: &Value, done: bool, progress: &mut dyn FnMut(Progress)) {
        let field = |key: &str| item[key].as_str().unwrap_or("");
        let kind = field("type");
        let text = field("text");
        match kind {
            "agent_message" => {
                if field("phase") == "commentary" {
                    progress(Progress::Commentary(text));
                } else {
                    if done { self.message = item["text"].as_str().map(str::to_owned); }
                    Say::snapshot(text, done, progress);
                }
                return;
            }
            "reasoning" => {
                if !text.is_empty() { progress(Progress::Thinking(text)); }
                return;
            }
            // The plan spans the turn. Its final bookkeeping can follow the answer.
            "todo_list" => {
                if let Some(items) = item["items"].as_array().filter(|_| !done) {
                    let count = items.iter().filter(|v| v["completed"] == true).count();
                    progress(Progress::Commentary(&format!("Plan: {count}/{} complete", items.len())));
                }
                return;
            }
            _ => {}
        }

        let Some(id) = item["id"].as_str() else { return };
        let action = match kind {
            "command_execution" if !done || !field("command").is_empty() =>
                Some((Tool::Command, d::run("", field("command")))),
            "file_change" => {
                let mut paths = item["changes"].as_array().into_iter().flatten().filter_map(|v| v["path"].as_str()).peekable();
                (!done || paths.peek().is_some()).then(|| (Tool::Edit, d::edits(paths)))
            }
            "web_search" => {
                let query = field("query");
                let url = item["action"]["url"].as_str();
                (!done || url.is_some() || !query.is_empty()).then(||
                    (Tool::Web, url.map(d::fetch).unwrap_or_else(|| d::web(query))))
            }
            "mcp_tool_call" => Some((Tool::Other, d::other(&format!("{}__{}", field("server"), field("tool"))))),
            "collab_tool_call" => Some((Tool::Helper, d::helper(&field("tool").replace('_', " ")))),
            _ => None,
        };
        if let Some((tool, label)) = action {
            progress(Progress::Start { id, tool, label: &label });
        }
        if done {
            let failed = matches!(field("status"), "failed" | "declined") || item["exit_code"].as_i64().is_some_and(|n| n != 0);
            progress(Progress::End { id, failed });
        }
    }
}

impl Reader for Stream {
    fn line(&mut self, line: &str, progress: &mut dyn FnMut(Progress)) {
        let Ok(event) = serde_json::from_str::<Value>(line) else {
            if !line.trim().is_empty() {
                if self.unread.len() == 5 {
                    self.unread.remove(0);
                }
                self.unread.push(line.to_string());
            }
            return;
        };
        let item = &event["item"];
        match event["type"].as_str() {
            Some("thread.started") => {
                self.thread = event["thread_id"].as_str().map(str::to_owned);
                progress(Progress::Ready);
            }
            Some("item.started" | "item.updated") => self.item(item, false, progress),
            Some("item.completed") => self.item(item, true, progress),
            Some("error") => {
                self.error = event["message"].as_str().map(str::to_owned);
                progress(Progress::Problem { quota: self.error.as_deref().is_some_and(is_quota_error) });
            }
            Some("turn.failed") => {
                self.complete = false;
                if let Some(message) = event["error"]["message"].as_str() {
                    self.error = Some(message.to_owned());
                }
                progress(Progress::Problem { quota: self.error.as_deref().is_some_and(is_quota_error) });
            }
            Some("turn.completed") => {
                self.complete = true;
                progress(Progress::Finishing(None));
            }
            _ => {}
        }
    }

    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended> {
        if !self.complete || ending.exit.is_some_and(|code| code != 0) {
            let why = super::no_result("codex", ending, stderr, &self.unread);
            let quota = self.error.as_deref().is_some_and(is_quota_error) || is_quota_error(stderr);
            let msg = match self.error {
                Some(error) => format!("{why}: {error}"),
                None => why,
            };
            return Err(if quota { io::Error::new(io::ErrorKind::QuotaExceeded, msg) } else { io::Error::other(msg) });
        }
        let thread = self.thread.unwrap_or_default();
        let text = self.message.ok_or_else(|| io::Error::other("codex completed without an answer"))?;
        let answer = serde_json::from_str(&text).map_err(|err| io::Error::other(format!("invalid codex reply: {err}")))?;
        Ok(Ended::Answered { thread, answer, context: None })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rich_items_include_completion_only_edits_and_public_reasoning() {
        let v = crate::agent::progress::replay(Codex.stream(), r#"{"type":"item.started","item":{"id":"1","type":"command_execution","command":"powershell.exe -Command git status"}}
{"type":"item.completed","item":{"id":"1","type":"command_execution","exit_code":0,"aggregated_output":"private"}}
{"type":"item.started","item":{"id":"2","type":"file_change","changes":[]}}
{"type":"item.completed","item":{"id":"2","type":"file_change","changes":[{"path":"addon/Stream.lua"},{"path":"addon/Link.lua"}]}}
{"type":"item.completed","item":{"id":"3","type":"file_change","changes":[{"path":"src/agent/mod.rs"}]}}
{"type":"item.started","item":{"id":"4","type":"web_search","query":"font metrics"}}
{"type":"item.completed","item":{"id":"4","type":"web_search","results":["private"]}}
{"type":"item.completed","item":{"id":"5","type":"reasoning","text":"Checking the font."}}
{"type":"item.started","item":{"id":"6","type":"mcp_tool_call","server":"docs","tool":"find_page","arguments":"private"}}
{"type":"item.updated","item":{"id":"7","type":"todo_list","items":[{"completed":true},{"completed":false}]}}
{"type":"item.updated","item":{"id":"8","type":"agent_message","text":"{\"say\":\"Hi"}}
{"type":"item.updated","item":{"id":"8","type":"agent_message","text":"{\"say\":\"Hi there"}}
{"type":"item.completed","item":{"id":"8","type":"agent_message","text":"{\"say\":\"Final\",\"steps\":[]}"}}
{"type":"item.completed","item":{"id":"7","type":"todo_list","items":[]}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!(v[0].caption, "Running git status");
        assert_eq!((v[3].detail.as_str(), v[3].tool_event), ("Editing Stream.lua, Link.lua", 2));
        assert_eq!(v[3].steps[1].label, "Running git status");
        assert_eq!(v[4].caption, "Done: Editing agent/mod.rs");
        assert_eq!(v[5].caption, "Web search: font metrics");
        assert_eq!(v[6].caption, "Done: Web search: font metrics");
        assert_eq!((v[7].phase, v[7].detail.as_str()), (1, "Checking the font."));
        assert_eq!(v[8].caption, "Using docs / find page");
        assert_eq!(v[9].detail, "Plan: 1/2 complete");
        assert_eq!(v[10].preview, "Hi");
        assert_eq!(v[11].preview, "Hi there");
        assert_eq!(v[13].preview, "Final");
    }

    #[test]
    fn codex_items_are_paired_and_a_draft_can_still_fail() {
        let v = crate::agent::progress::replay(Codex.stream(), r#"{"type":"thread.started","thread_id":"t"}
{"type":"item.started","item":{"id":"1","type":"command_execution","command":"private"}}
{"type":"item.started","item":{"id":"2","type":"web_search","query":"Bearer private"}}
{"type":"item.completed","item":{"id":"1","exit_code":5,"aggregated_output":"private"}}
{"type":"item.completed","item":{"id":"2"}}
{"type":"item.completed","item":{"type":"agent_message","text":"{\"say\":\"hello\",\"steps\":[]}"}}
{"type":"turn.failed","error":{"message":"quota private"}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!((v[2].active_tools, v[3].tool_event, v[4].active_tools), (2, 3, 0));
        assert_eq!(v[5].preview, "hello");
        assert_eq!(v[6].caption, "Quota reached");
        assert!(v[6].preview.is_empty());
    }

    #[test]
    fn only_a_completed_answer_from_the_requested_thread_can_reach_the_game() {
        let read = |expected, terminal: &str| {
            let mut reader = Codex.reader(Some(expected));
            for line in [
                r#"{"type":"thread.started","thread_id":"t1"}"#,
                r#"{"type":"item.completed","item":{"type":"agent_message","text":"{\"say\":\"ok\",\"steps\":[]}"}}"#,
                terminal,
            ] {
                reader.stream.line(line, &mut |_| {});
            }
            reader.end(Ending::default(), "")
        };
        let complete = r#"{"type":"turn.completed"}"#;
        assert!(matches!(read("t1", complete), Ok(Ended::Answered { .. })));
        assert!(read("t2", complete).is_err());
        assert!(read("t1", "").is_err());
        let failed = r#"{"type":"turn.failed","error":{"message":"account limit"}}"#;
        let err = read("t1", failed).err().unwrap();
        assert_eq!(err.kind(), io::ErrorKind::QuotaExceeded);
        assert!(err.to_string().contains("account limit"));
        // non-JSON stdout banners are captured on failure
        let mut reader = Codex.reader(None);
        reader.stream.line("codex: auth token expired", &mut |_| {});
        let banner = reader.end(Ending { exit: Some(1), refused: 0 }, "").err().unwrap();
        assert_eq!(banner.kind(), io::ErrorKind::Other);
        assert!(banner.to_string().contains("auth token expired"), "{banner}");
        // numbers containing "429" inside another integer (e.g. token counts or IDs) are not HTTP 429
        assert!(!is_quota_error("processed 14290 tokens before exiting"));
        assert!(is_quota_error("HTTP 429 Too Many Requests"));
        assert!(is_quota_error("status=429"));
    }

    #[cfg(windows)]
    #[test]
    fn a_slot_runs_then_resumes_with_current_instructions_and_schema() {
        let stand_in = r#"
const fs = require('fs'), args = process.argv.slice(2);
const after = key => args[args.indexOf(key) + 1];
const instructions = args.find(a => a.startsWith('model_instructions_file=')).split('=').slice(1).join('=');
const schema = JSON.parse(fs.readFileSync(after('--output-schema')));
const prompt = fs.readFileSync(0, 'utf8');
const round = prompt.endsWith('second request') ? 2 : 1;
const check = require('node:assert/strict');
check.ok(prompt.endsWith(round === 1 ? 'first request' : 'second request'));
check.ok(fs.readFileSync(instructions, 'utf8').includes('setup ' + round));
check.equal(fs.readFileSync(instructions, 'utf8').includes('tools/preview.py'), round === 1);
check.equal(process.env.WOW_COMPANION_SLOT, 'r1');
check.equal(after('--model'), 'gpt-6.2-astra');
check.ok(args.includes('model_reasoning_effort=medium'));
check.equal(args.includes('resume'), round === 2);
if (round === 2) check.equal(after('resume'), 'thread-1');
for (const obj of [schema, schema.properties.steps.items])
  check.deepEqual(obj.required.sort(), Object.keys(obj.properties).sort());
for (const event of [
  {type:'thread.started',thread_id:'thread-1'},
  {type:'item.completed',item:{type:'agent_message',text:JSON.stringify({say:'hello',steps:[]})}},
  {type:'turn.completed'}]) console.log(JSON.stringify(event));
"#;
        let files = [("stand-in.js", stand_in), ("codex.cmd", "@node \"%~dp0stand-in.js\" %*\r\n")];
        let (out, own) = super::super::tests::in_own_companion("agent::engine::codex::tests::drive_slot", &files);
        let _ = fs::remove_dir_all(&own.root);
        assert!(
            out.status.success() && String::from_utf8_lossy(&out.stdout).contains("slot completed"),
            "{}\n{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        );
    }

    #[test]
    #[ignore = "driven in a private companion folder"]
    fn drive_slot() {
        if std::env::var_os(super::super::tests::OWN).is_none() {
            return;
        }
        let dir = wow_companion_settings::made_dir().unwrap();
        fs::write(dir.join("settings.toml"), "agent_cli_r1 = \"codex\"\nagent_model_r1 = \"gpt-6.2-astra\"\nagent_effort_r1 = \"medium\"").unwrap();
        for (job, request) in [(1, "first request"), (2, "second request")] {
            wow_companion_settings::Settings::update(|settings| {
                settings.set("dev_load_r1", if job == 1 { "on" } else { "" });
                Ok(())
            }).unwrap();
            let mut slot = crate::agent::Session::resumed_slot("r1");
            slot.setup = format!("setup {job}");
            let run = slot.start(job, 0, request, None).unwrap();
            let answer = slot.finish(&run, |_| {}, || false).unwrap().unwrap();
            assert_eq!(answer.say, "hello");
            crate::runs::finished(job);
        }
        println!("slot completed");
    }
}
