//! Claude stream-JSON progress, usage, compaction and structured results.

use std::io;

use serde_json::Value;

use crate::agent::{Progress, Tool, describe as d};
use crate::agent::engine::{Ended, Reader, append, failure, quota, memory_limit, no_result, say::{Json, Say, Strings}};

fn describe(id: &str, name: &str, input: &Value, progress: &mut dyn FnMut(Progress)) {
    if id.is_empty() { return }
    let field = |key: &str| input[key].as_str().unwrap_or("");
    let (tool, label) = match name {
        "StructuredOutput" => return,
        "Read" => (Tool::Read, format!("Reading {}", d::file(field("file_path")))),
        "Edit" | "Write" | "MultiEdit" => (Tool::Edit, d::edits(input["file_path"].as_str().into_iter())),
        "Grep" | "Glob" => (Tool::Search, d::search(field("pattern"), field("path"), name == "Glob")),
        "WebSearch" => (Tool::Web, d::web(field("query"))),
        "WebFetch" => (Tool::Web, d::fetch(field("url"))),
        "Bash" | "PowerShell" => {
            // The initial block has no arguments yet. Wait for a complete public field.
            if field("description").is_empty() && field("command").is_empty() { return }
            return d::command(id, field("description"), field("command"), progress)
        }
        "Agent" | "Task" => {
            let role = input["description"].as_str().filter(|s| !s.is_empty()).unwrap_or(field("subagent_type"));
            return d::helper(id, role, progress)
        }
        _ => (Tool::Other, match name.strip_prefix("mcp__").and_then(|s| s.split_once("__")) {
            Some((server, tool)) => d::mcp(server, tool),
            None => d::other(name),
        }),
    };
    progress(Progress::Start { id, tool, label: label.trim_end(), row: None });
}

// Wait for the closing quote before redaction. Never retain prompts or edit bodies.
#[derive(Default)]
struct Fields {
    key: String,
    value: String,
    input: Value,
    changed: bool,
}

impl Strings for Fields {
    fn select(&mut self, key: &str) -> bool {
        if !matches!(key, "file_path" | "description" | "command" | "pattern" | "path" | "query" | "url" | "subagent_type") {
            return false;
        }
        self.key = key.into();
        self.value.clear();
        true
    }
    fn push(&mut self, c: char) {
        if self.value.len() <= 4096 { self.value.push(c); }
    }
    fn finish(&mut self) {
        if self.value.len() <= 4096 {
            self.input[&self.key] = Value::String(std::mem::take(&mut self.value));
            self.changed = true;
        }
    }
}

/// A run's stream without its partial events (each token of text and reasoning as it
/// streamed): the whole messages hold the same, and the log stays readable.
pub(super) fn kept(stream: &str) -> String {
    stream.lines().filter(|line| !line.starts_with("{\"type\":\"stream_event\"")).map(|line| format!("{line}\n")).collect()
}

/// `939,512` as `940k`.
fn thousands(tokens: u64) -> String {
    format!("{}k", (tokens + 500) / 1000)
}

/// Whether a result carries the schema'd answer.
fn answers(result: &Value) -> bool {
    matches!(result.get("structured_output"), Some(Value::Object(_)))
}

pub(super) struct Stream {
    envelope: Option<Value>,
    size: Option<u64>,
    model: Option<String>,
    compacted: Option<(u64, u64, bool)>,
    block: Option<(u64, Block)>,
    unread: Vec<String>,
}

enum Block {
    Summary(String),
    Text(String),
    Answer(Say),
    Tool { id: String, name: String, json: Json<Fields> },
}

impl Stream {
    pub(super) fn new() -> Self {
        Self { envelope: None, size: None, model: None, compacted: None, block: None, unread: Vec::new() }
    }

    fn partial(&mut self, event: &Value, progress: &mut dyn FnMut(Progress)) {
        let Some(index) = event["index"].as_u64() else { return };
        let part = &event["content_block"];
        let delta = &event["delta"];
        match event["type"].as_str() {
            Some("content_block_start") => {
                self.block = match part["type"].as_str() {
                    Some("thinking") => {
                        progress(Progress::Thinking(""));
                        Some((index, Block::Summary(String::new())))
                    }
                    Some("text") => Some((index, Block::Text(String::new()))),
                    Some("tool_use") if part["name"] == "StructuredOutput" => {
                        progress(Progress::Draft("", false));
                        Some((index, Block::Answer(Say::default())))
                    }
                    Some("tool_use") => {
                        let (Some(id), Some(name)) = (part["id"].as_str(), part["name"].as_str()) else { return };
                        describe(id, name, &part["input"], progress);
                        Some((index, Block::Tool { id: id.into(), name: name.into(), json: Json::default() }))
                    }
                    _ => None,
                };
            }
            Some("content_block_stop") if self.block.as_ref().is_some_and(|(i, _)| *i == index) => {
                if let Some((_, Block::Answer(say))) = self.block.take() {
                    if !say.complete() { progress(Progress::Draft("", false)); }
                }
            }
            Some("content_block_delta") => {
                let Some((_, block)) = self.block.as_mut().filter(|(i, _)| *i == index) else { return };
                match (block, delta["type"].as_str()) {
                    (Block::Tool { id, name, json }, Some("input_json_delta")) => {
                        match delta["partial_json"].as_str().ok_or(()).and_then(|s| json.parse(s.as_bytes())) {
                            Ok(fields) => if std::mem::take(&mut fields.changed) {
                                describe(id, name, &fields.input, progress);
                            },
                            Err(()) => self.block = None,
                        }
                    }
                    (Block::Answer(say), Some("input_json_delta")) => {
                        if delta["partial_json"].as_str().is_none_or(|s| say.feed(s.as_bytes(), progress).is_err()) {
                            self.block = None;
                            progress(Progress::Draft("", false));
                        }
                    }
                    (Block::Summary(buf), Some("thinking_delta")) => {
                        append(buf, delta["thinking"].as_str().unwrap_or(""));
                        progress(Progress::Thinking(buf));
                    }
                    (Block::Text(buf), Some("text_delta")) => {
                        append(buf, delta["text"].as_str().unwrap_or(""));
                        progress(Progress::Commentary(buf));
                    }
                    _ => {}
                }
            }
            _ => {}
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
        // Child deltas, results and messages never touch the parent's parser.
        let parent = &event["parent_tool_use_id"];
        if !parent.is_null() && (event["type"] != "assistant" || !parent.is_string()) { return }
        match (event.get("type").and_then(Value::as_str), event.get("subtype").and_then(Value::as_str)) {
            (Some("system"), Some("init")) => {
                progress(Progress::Ready);
                self.model = event.get("model").and_then(Value::as_str).map(str::to_string);
            }
            (Some("system"), Some("status")) if event.get("status").and_then(Value::as_str) == Some("compacting") => {
                progress(Progress::Compacting);
            }
            (Some("system"), Some("thinking_tokens")) => {
                if !matches!(&self.block, Some((_, Block::Summary(text))) if !text.is_empty()) {
                    if let Some(n) = event["estimated_tokens"].as_u64() {
                        progress(Progress::Thinking(&format!("Estimated {n} tokens")));
                    }
                }
            }
            (Some("system"), Some("task_progress")) => {
                if let (Some(id), Some(summary)) = (event["tool_use_id"].as_str(), event["summary"].as_str()) {
                    d::child_summary(id, summary, progress);
                }
            }
            (Some("system"), Some("task_notification")) => {
                let Some(id) = event["tool_use_id"].as_str() else { return };
                let failed = match event["status"].as_str() {
                    Some("completed") => false,
                    Some("failed" | "stopped") => true,
                    _ => return,
                };
                let secs = event["usage"]["duration_ms"].as_u64().map(|ms| (ms / 1000).min(u16::MAX.into()) as u16);
                progress(Progress::End { id, failed, secs });
            }
            (Some("stream_event"), _) => self.partial(&event["event"], progress),
            (Some("user"), _) => {
                for part in event["message"]["content"].as_array().into_iter().flatten() {
                    if let Some(id) = part["tool_use_id"].as_str() {
                        progress(Progress::End { id, failed: part["is_error"] == true, secs: None });
                    }
                }
            }
            (Some("system"), Some("compact_boundary")) => {
                let count = |key: &str| event.pointer(&format!("/compact_metadata/{key}")).and_then(Value::as_u64).unwrap_or(0);
                let manual = event.pointer("/compact_metadata/trigger").and_then(Value::as_str) == Some("manual");
                self.compacted = Some((count("pre_tokens"), count("post_tokens"), manual));
                self.size = Some(count("post_tokens"));
                progress(Progress::Compacted(count("post_tokens")));
            }
            (Some("assistant"), _) => {
                if parent.is_null() && let Some(usage) = event.pointer("/message/usage") {
                    let count = |key: &str| usage.get(key).and_then(Value::as_u64).unwrap_or(0);
                    self.size = Some(count("input_tokens") + count("cache_read_input_tokens") + count("cache_creation_input_tokens"));
                }
                let content = event.pointer("/message/content").and_then(Value::as_array);
                for part in content.into_iter().flatten() {
                    match part.get("type").and_then(Value::as_str) {
                        Some("tool_use") => {
                            if let (Some(id), Some(name)) = (part["id"].as_str(), part["name"].as_str()) {
                                if let Some(parent) = parent.as_str() {
                                    describe(id, name, &part["input"], &mut |fact| {
                                        if let Progress::Start { label, .. } = fact { progress(Progress::Child { id: parent, label }); }
                                    });
                                } else {
                                    describe(id, name, &part["input"], progress);
                                }
                            }
                        }
                        Some("text") if parent.is_null() => {
                            if let Some(text) = part["text"].as_str() {
                                progress(Progress::Commentary(text));
                            }
                        }
                        _ => {}
                    }
                }
            }
            (Some("result"), _) if self.envelope.as_ref().is_none_or(|kept| !answers(kept)) => {
                progress(if event["subtype"] == "error_max_turns" { Progress::Continuing }
                    else if event["is_error"] == true { Progress::Problem { quota: quota(&event) } }
                    else { Progress::Finishing(event["structured_output"]["say"].as_str()) });
                self.envelope = Some(event);
            }
            _ => {}
        }
    }

    fn end(self: Box<Self>, ending: crate::runs::Ending, stderr: &str) -> io::Result<Ended> {
        let envelope = self.envelope.ok_or_else(|| failure(no_result("claude", ending, stderr, &self.unread), &Value::Null, stderr))?;
        let thread = envelope.get("session_id").and_then(Value::as_str).unwrap_or_default().to_owned();
        let window = self.model.and_then(|model| envelope.pointer(&format!("/modelUsage/{model}/contextWindow"))?.as_u64());
        let context = self.size.zip(window);
        if envelope.get("subtype").and_then(Value::as_str) == Some("error_max_turns") {
            return Ok(Ended::OutOfSteps { thread, context });
        }
        if envelope.get("is_error").and_then(Value::as_bool) == Some(true) {
            let said = envelope.get("result").and_then(Value::as_str).unwrap_or("").trim();
            let reason = envelope.get("terminal_reason").or(envelope.get("subtype")).and_then(Value::as_str).unwrap_or("");
            let status = envelope.get("api_error_status").and_then(Value::as_u64).map(|status| format!(", API status {status}")).unwrap_or_default();
            let limit = memory_limit(ending).map(|limit| format!("{limit}; ")).unwrap_or_default();
            return Err(failure(format!("{limit}claude reported an error: {said} ({reason}{status})"), &envelope, stderr));
        }
        if let (false, Some((before, after, true))) = (answers(&envelope), self.compacted) {
            let say = format!("Compacted: {} to {} tokens.", thousands(before), thousands(after));
            return Ok(Ended::Answered { thread, context, answer: serde_json::json!({ "say": say, "steps": [] }) });
        }
        let command: Value = match envelope.get("structured_output") {
            Some(Value::Object(fields)) => Value::Object(fields.clone()),
            _ => match envelope.get("result") {
                Some(Value::String(text)) => serde_json::from_str(text).map_err(|err| {
                    io::Error::other(format!("result wasn't the schema: {err}: {text}"))
                })?,
                _ => return Err(io::Error::other(format!("no usable output in {envelope}"))),
            },
        };

        Ok(Ended::Answered { thread, context, answer: command })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::agent::engine::{Answer, DEFAULT, read_stream};

    #[test]
    fn parallel_helpers_keep_nested_tools_out_of_the_answer() {
        let v = crate::agent::progress::replay(DEFAULT.stream(), r#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Agent","id":"a","input":{"subagent_type":"Scout","prompt":"private"}},{"type":"tool_use","name":"Task","id":"b","input":{"description":"Review"}}]}}
{"type":"assistant","parent_tool_use_id":"a","message":{"content":[{"type":"text","text":"private"},{"type":"tool_use","id":"c","name":"Read","input":{"file_path":"private/BookMap.lua"}}]}}
{"type":"assistant","parent_tool_use_id":"b","message":{"content":[{"type":"tool_use","id":"d","name":"Bash","input":{"command":"git status --token private","description":"Check changes"}}]}}
{"type":"system","subtype":"task_notification","tool_use_id":"b","status":"failed","usage":{"duration_ms":8901},"summary":"private"}
{"type":"user","message":{"content":[{"tool_use_id":"b"}]}}
{"type":"system","subtype":"task_progress","tool_use_id":"a","summary":"Checking routes"}
{"type":"system","subtype":"task_progress","tool_use_id":"a","summary":"Bearer private"}
{"type":"user","message":{"content":[{"tool_use_id":"a"}]}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!((v[2].total_steps, v[2].active_helpers), (2, 2));
        assert_eq!(v[2].steps[0].helper.as_ref().unwrap().child, "Check changes");
        let scout = &v[2].steps[1];
        assert_eq!(scout.label, "Scout");
        assert_eq!(scout.helper.as_ref().unwrap().child, "Reading BookMap.lua");
        assert_eq!(v[3].steps[0].helper, scout.helper);
        assert_eq!((v[4].active_helpers, v[4].steps[1].secs, v[4].steps[1].status), (1, 8, crate::stream::Status::Failed));
        assert_eq!((v[7].active_helpers, v[7].steps[0].status), (0, crate::stream::Status::Done));
        assert_eq!(v[7].steps[0].helper.as_ref().unwrap().child, "Checking routes");
    }

    #[test]
    fn native_panel_activity() {
        let line = r#"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"mcp__wow_companion__panel_draft"}}}"#;
        assert_eq!(crate::agent::progress::replay(DEFAULT.stream(), line)[0].caption, "Updating live panel");
    }

    #[test]
    fn panel_prefixes_before_step_or_answer_ends() {
        use serde_json::json;
        let mut stream = Stream::new();
        let mut panels = Vec::new();
        let mut text = String::new();
        let mut push = |event: Value| stream.line(&json!({"type":"stream_event","event":event}).to_string(), &mut |p| match p {
            Progress::Draft(s, _) => text = s.to_string(),
            Progress::Panel(bytes) => panels.push(bytes),
            _ => {}
        });
        push(json!({"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"StructuredOutput"}}));
        let input = r#"{"panel":{"sections":[{"kind":"map","map":1}]},"say":"hi","other":[{"panel":{"to":"hidden"}}],"steps":[{"panel":{}},{"kind":"panel","panel":{"to":"item:1","title":"a}b"}"#;
        for c in input.chars() {
            push(json!({"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":c.to_string()}}));
        }
        assert_eq!(text, "hi");
        assert_eq!(panels, [
            json!({"sections":[{"kind":"map","map":1}]}), json!({"to":"item:1"}), json!({"to":"item:1","title":"a}b"})
        ].map(|v| crate::agent::panel::draft(&v).unwrap()));
    }

    #[test]
    fn tool_fields_enrich_one_call_before_the_input_ends() {
        use serde_json::json;
        let lines = [
            json!({"type":"content_block_start","index":0,"content_block":{"type":"tool_use","name":"Bash","id":"a","input":{}}}),
            json!({"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":r#"{"nested":{"command":"git private"},"command":"cargo te"#}}),
            json!({"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":r#"st","#}}),
            json!({"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":r#""description":"Testing \uD83D"#}}),
            json!({"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":r#"\uDE80"}"#}}),
        ];
        let mut stream = lines.map(|event| json!({"type":"stream_event","event":event}).to_string()).join("\n");
        stream.push_str(r#"
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Bash","input":{"description":"Testing 🚀"}}]}}
{"type":"user","message":{"content":[{"tool_use_id":"a"}]}}
{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"b","name":"Read","input":{}}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"file_path\":\"src/Stream.lua\","}}}
"#);
        let v = crate::agent::progress::replay(DEFAULT.stream(), &stream);
        assert_eq!((v[0].total_steps, v[1].total_steps), (0, 0));
        assert_eq!(v[1].detail, v[0].detail);
        assert_eq!(v[2].detail, "Running cargo test");
        assert_eq!(v[3].detail, v[2].detail);
        assert_eq!(v[4].detail, "Testing 🚀");
        assert_eq!(v[5].active_tools, 1);
        assert_eq!((v[6].detail.as_str(), v[6].tool_event), ("Testing 🚀", 2));
        assert_eq!(v[8].detail, "Reading Stream.lua");
        assert_eq!(v[4].steps[0].label, "cargo test: Testing 🚀");
        assert_eq!(v[8].steps[1].label, v[4].steps[0].label);
    }

    #[test]
    fn split_credentials_are_withheld_until_the_whole_field_can_be_checked() {
        let v = crate::agent::progress::replay(DEFAULT.stream(), r#"{"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"x","name":"Grep","input":{}}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"pattern\":\"private"}}}
{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":" --token value\",\"path\":\"src/Link\"}"}}}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"x","name":"Grep","input":{"pattern":"SetFont","path":"src/Link"}}]}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!(v[2].detail, "Searching in Link");
        assert_eq!(v[3].detail, "Searching \"SetFont\" in Link");
        assert_eq!(v[3].active_tools, 1);
    }

    #[test]
    fn claude_public_blocks_and_multiple_calls_are_reduced_together() {
        use serde_json::json;
        let lines = [
            json!({"type":"system","subtype":"thinking_tokens","estimated_tokens":234}),
            json!({"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"thinking"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"public"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_start","index":1,"content_block":{"type":"text"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"comment"}}}),
            json!({"type":"assistant","message":{"content":[{"type":"text","text":"whole"},{"type":"thinking","thinking":"private"}]}}),
            json!({"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Bash","input":{"command":"private"}},{"type":"tool_use","id":"b","name":"Task","input":{"prompt":"private"}}]}}),
            json!({"type":"user","message":{"content":[{"tool_use_id":"b","is_error":true,"content":"private"}]}}),
            json!({"type":"user","message":{"content":[{"tool_use_id":"a"}]}}),
            json!({"type":"stream_event","event":{"type":"content_block_start","index":4,"content_block":{"type":"tool_use","name":"StructuredOutput"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"{\"say\":\"private"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_delta","index":4,"delta":{"type":"input_json_delta","partial_json":"{\"say\":\"hello"}}}),
            json!({"type":"stream_event","event":{"type":"content_block_delta","index":4,"delta":{"type":"input_json_delta","partial_json":"\",\"say\":\"private\"}"}}}),
            json!({"type":"system","subtype":"status","status":"compacting"}),
            json!({"type":"system","subtype":"compact_boundary","compact_metadata":{"post_tokens":5}}),
            json!({"type":"result","subtype":"error_max_turns"}),
        ];
        let v = crate::agent::progress::replay(Box::new(Stream::new()), &lines.map(|l| l.to_string()).join("\n"));
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!(v[0].detail, "Estimated 234 tokens");
        assert!(v[1].detail.is_empty());
        assert_eq!(v[2].detail, "public");
        assert_eq!(v[4].detail, "comment");
        assert_eq!(v[5].detail, "whole");
        assert_eq!((v[6].revision, v[6].active_tools, v[6].active_helpers), (7, 2, 1));
        assert_eq!((v[7].tool_event, v[7].active_tools, v[7].active_helpers), (3, 1, 0));
        assert_eq!((v[8].tool_event, v[8].active_tools), (2, 0));
        assert_eq!(v[11].preview, "hello");
        assert!(v[12].preview.is_empty());
        assert_eq!((v[13].phase, v[14].phase, v[15].phase), (5, 2, 6));
    }

    fn read_fixture(lines: &[&str], left: bool) -> (std::io::Result<Option<Answer>>, Vec<String>) {
        let mut said = Vec::new();
        let answer = read_stream(
            DEFAULT.reader(None), None,
            |line| {
                for text in lines {
                    line(crate::runs::Output::Line(text));
                }
                Ok(if left { crate::runs::Followed::Left } else { crate::runs::Followed::Ended(crate::runs::Ending { exit: Some(0xC000_012D), refused: 0 }) })
            },
            |reader, ending| reader.end(ending, "its stderr"),
            |progress| {
                if let Progress::Start { label: text, .. } = progress {
                    said.push(text.to_string());
                }
            },
        );
        (answer, said)
    }

    const INIT: &str = r#"{"type":"system","subtype":"init","model":"m"}"#;
    const READS: &str = r#"{"type":"assistant","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":90},"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"S:/x/StanceBar.lua"}}]}}"#;

    #[test]
    fn claude_must_confirm_the_resumed_session() {
        for id in ["", " ", "wrong", "expected"] {
            for subtype in ["success", "error_max_turns"] {
                let mut reader = DEFAULT.reader(Some("expected"));
                let result = serde_json::json!({"type":"result","subtype":subtype,"session_id":id,"structured_output":{"say":"hi","steps":[]}});
                reader.stream.line(&result.to_string(), &mut |_| {});
                assert_eq!(reader.end(Default::default(), "").is_ok(), id == "expected");
            }
        }
        assert!(read_fixture(&[r#"{"type":"result","structured_output":{"say":"hi","steps":[]}}"#], false).0.is_err());
    }

    #[test]
    fn the_answer_is_the_result_that_carries_one() {
        let empty = r#"{"type":"result","subtype":"success","result":"","session_id":"s0"}"#;
        let real = r#"{"type":"result","subtype":"success","session_id":"s1","structured_output":{"say":"Done.","steps":[{"kind":"chat","text":"hi"}]},"modelUsage":{"m":{"contextWindow":200000}}}"#;
        let (answer, said) = read_fixture(&[INIT, READS, empty, real], false);
        let answer = answer.unwrap().unwrap();
        assert_eq!(answer.spoken.say, "Done.");
        assert!(answer.spoken.inbox.is_some() && !answer.spoken.out_of_steps);
        assert_eq!(answer.thread, "s1");
        assert_eq!(answer.context, Some((100, 200000)));
        assert_eq!(said, ["Reading StanceBar.lua"]);
    }

    #[test]
    fn a_turn_out_of_steps_is_not_an_error() {
        let limit = r#"{"type":"result","subtype":"error_max_turns","is_error":true,"session_id":"s2"}"#;
        let answer = read_fixture(&[INIT, limit], false).0.unwrap().unwrap();
        assert!(answer.spoken.out_of_steps && answer.spoken.say.is_empty());
    }

    #[test]
    fn no_result_is_an_error_and_a_copy_that_left_answers_nothing() {
        let err = read_fixture(&[INIT, "Error: out of memory", READS], false).0.err().unwrap().to_string();
        for part in ["0xC000012D", "its stderr", "Error: out of memory"] {
            assert!(err.contains(part), "{part} in {err}");
        }
        assert!(read_fixture(&[INIT], true).0.unwrap().is_none());
    }

    #[test]
    fn a_silent_death_still_says_why() {
        let ended = |exit, refused| crate::runs::Ending { exit, refused };
        assert_eq!(no_result("claude", ended(Some(1), 0), "", &[]), "claude gave no result: it exited with 1; nothing on stderr");
        assert_eq!(no_result("claude", ended(None, 0), " \n", &[]), "claude gave no result: its exit code could not be read; nothing on stderr");
        let limited = no_result("claude", ended(Some(0xC000_0005), 3), "", &[]);
        assert!(limited.starts_with("claude gave no result: memory limit: 3 allocations refused"), "{limited}");
        assert!(limited.ends_with("it exited with 0xC0000005; nothing on stderr"), "{limited}");
    }

    #[test]
    fn a_reported_error_is_said_in_its_own_words() {
        let error = r#"{"type":"result","subtype":"success","is_error":true,"terminal_reason":"api_error","api_error_status":404,"result":"There's an issue with the selected model (m)."}"#;
        let err = read_fixture(&[INIT, error], false).0.err().unwrap().to_string();
        assert_eq!(err, "claude reported an error: There's an issue with the selected model (m). (api_error, API status 404)");
    }

    #[test]
    fn compaction_and_turn_limits_keep_the_last_context_size() {
        let boundary = r#"{"type":"system","subtype":"compact_boundary","compact_metadata":{"trigger":"manual","pre_tokens":200000,"post_tokens":50000}}"#;
        let compacted = r#"{"type":"result","session_id":"s","modelUsage":{"m":{"contextWindow":1000000}}}"#;
        let answer = read_fixture(&[INIT, boundary, compacted], false).0.unwrap().unwrap();
        assert_eq!(answer.spoken.say, "Compacted: 200k to 50k tokens.");
        assert_eq!(answer.context, Some((50000, 1000000)));
        assert_eq!(answer.thread, "s");

        let limit = r#"{"type":"result","subtype":"error_max_turns","session_id":"s","modelUsage":{"m":{"contextWindow":1000000}}}"#;
        let answer = read_fixture(&[INIT, READS, limit], false).0.unwrap().unwrap();
        assert!(answer.spoken.out_of_steps);
        assert_eq!(answer.context, Some((100, 1000000)));
        assert_eq!(answer.thread, "s");
    }

}
