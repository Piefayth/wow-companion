//! One stdio Codex app-server per round. The driver owns input until the turn ends.
//! Only the requested thread can answer. Its children can supply public tool labels.

use std::{collections::HashSet, fs, io::{self, Write}, process::Command};

use serde_json::{Value, json};

use super::{Ended, Engine, Reader, Turn, say::Say};
use crate::{agent::{Progress, Tool, describe as d}, runs::Ending};

pub(super) struct Codex;

impl Engine for Codex {
    fn catalog(&self) -> super::Catalog {
        super::Catalog {
            cli: "codex", label: "Codex", icon: "Model-OpenAI-1",
            models: &[("", "Default"), ("gpt-6.3-astra", "Astra 6.3"), ("gpt-6.2-astra", "Astra 6.2")],
            variants: &[],
            efforts: &["low", "medium", "high"], default_effort: None,
        }
    }

    fn differences(&self) -> &'static str {
        "uses Codex app-server and the player's tools; live steering, automatic compaction, a per-round tool limit and notes warnings"
    }

    fn compacts(&self) -> bool {
        false
    }

    fn start(&self, turn: &mut Turn) -> io::Result<(Command, String)> {
        let mut base = format!("{}\n\nFor each shell tool call, put the purpose in the command itself. {}\n\n{}",
            fs::read_to_string(turn.rules)?.trim_end(), d::PURPOSE, fs::read_to_string(turn.appended)?);
        if let Some(warning) = crate::hook::notes_over(turn.slot) {
            base.push_str("\n\n");
            base.push_str(&warning);
        }
        let round = turn.round(turn.model.unwrap_or("codex"));
        let mut servers = turn.servers(&round);
        if !turn.dev {
            servers[crate::mcp::DEV_SERVER] = json!({"enabled": false});
        }
        let mut thread = json!({
            "approvalPolicy":"never", "sandbox":"danger-full-access",
            "baseInstructions":base, "config":{"project_doc_max_bytes":0,"mcp_servers":servers},
            "cwd":wow_companion_settings::home(), "model":turn.model
        });
        if let Some(id) = &turn.state.thread {
            thread["threadId"] = json!(id);
            thread["excludeTurns"] = json!(true);
        } else {
            thread["ephemeral"] = json!(turn.thinking);
        }
        let mut request = json!({"input":input(turn.message), "outputSchema":reply_schema()});
        if let Some(effort) = turn.effort {
            request["effort"] = json!(effort);
        }
        // This process and its app-server share the run's containment. Both
        // survive a companion handover; only the driver owns the live stdin.
        let mut cmd = Command::new(turn.exe);
        #[cfg(not(test))]
        cmd.args(["engine-hook", "codex", "serve"]);
        #[cfg(test)]
        cmd.args(["--exact", "agent::engine::codex::tests::driver", "--ignored", "--nocapture"]);
        cmd.current_dir(wow_companion_settings::home()).env("WOW_COMPANION_EXE", turn.exe)
            .env(crate::agent::ROUND_ENV, round);
        let limit = turn.turns.parse::<u64>().map_err(io::Error::other)?;
        Ok((cmd, json!({"thread":thread,"turn":request,"limit":limit}).to_string()))
    }

    fn stream(&self) -> Box<dyn Reader> {
        Box::new(Stream::default())
    }

    fn hook(&self, args: &[String]) -> io::Result<()> {
        if !matches!(args, [op] if op == "serve") { return Err(io::Error::other("expected codex serve")) }
        serve()
    }
}

fn input(text: &str) -> Value { json!([{"type":"text","text":text}]) }

fn serve() -> io::Result<()> {
    use std::io::BufRead;
    use std::process::Stdio;
    let config = serde_json::from_reader(io::stdin().lock())?;
    let program = wow_companion_settings::platform::find_program("codex")
        .ok_or_else(|| io::Error::other("install the Codex CLI on PATH and sign in with codex login"))?;
    let mut child = Command::new(program).arg("app-server")
        .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn()?;
    let reader = io::BufReader::new(child.stdout.take().unwrap());
    let (tx, rx) = std::sync::mpsc::sync_channel(32);
    std::thread::spawn(move || {
        for line in reader.lines() {
            if tx.send(line).is_err() { break }
        }
    });
    let result = drive(config, child.stdin.take().unwrap(), rx, crate::agent::followups::notice);
    if result.is_err() { let _ = child.kill(); }
    let status = child.wait()?;
    println!("{}", result?);
    if status.success() { Ok(()) } else { Err(io::Error::other(format!("codex app-server: {status}"))) }
}

fn drive(mut config: Value, mut writer: impl Write, rx: std::sync::mpsc::Receiver<io::Result<String>>,
         mut notice: impl FnMut() -> Option<(u64, String)>) -> io::Result<Value> {
    use std::time::{Duration, Instant};
    use std::sync::mpsc::RecvTimeoutError;
    let mut send = |msg: Value| -> io::Result<()> { writeln!(writer, "{msg}")?; writer.flush() };
    send(json!({"id":1,"method":"initialize","params":{"clientInfo":{"name":"wow_companion","version":env!("CARGO_PKG_VERSION")}}}))?;
    let mut thread = String::new();
    let mut turn = String::new();
    let mut children = HashSet::<String>::new();
    let limit = config["limit"].as_u64().ok_or_else(|| io::Error::other("Missing step limit"))?;
    let mut steps = HashSet::new();
    let mut interrupt_sent = false;
    let mut usage = Value::Null;
    let mut offered = None;
    let tick = Duration::from_millis(250);
    let mut next = Instant::now();
    loop {
        if !interrupt_sent && !turn.is_empty() && Instant::now() >= next {
            if let Some((id, text)) = notice() {
                if offered != Some(id) {
                    // Even a positive RPC result is not a pickup. The tool
                    // receipt is required, exactly as on the other engines.
                    send(json!({"id":id.to_string(),"method":"turn/steer","params":{
                        "threadId":thread,"expectedTurnId":turn,"input":input(&text)}}))?;
                    offered = Some(id);
                }
            }
            next = Instant::now() + tick;
        }
        let line = match rx.recv_timeout(tick) {
            Ok(line) => line?,
            Err(RecvTimeoutError::Timeout) => continue,
            Err(_) => return Err(io::Error::other("Codex closed before completing the turn")),
        };
        let event: Value = serde_json::from_str(&line)?;
        if let Some(method) = event["method"].as_str() {
            if !event["id"].is_null() {
                send(json!({"id":event["id"],"error":{"code":-32601,"message":"No interactive requests in Companion"}}))?;
                continue
            }
            let p = &event["params"];
            if turn.is_empty() { continue }
            if method == "thread/started" && p["thread"]["parentThreadId"] == thread {
                let child = &p["thread"];
                if let Some(id) = child["id"].as_str() {
                    children.insert(id.into());
                    println!("{}", json!({"type":method,"threadId":id,"role":child["agentRole"]}));
                }
            }
            if p["threadId"] != thread {
                if let Some(id) = p["threadId"].as_str().filter(|id| children.contains(*id)) {
                    match method {
                        "item/started" | "item/completed" => {
                            Stream::tool(&p["item"], method == "item/completed", &mut |fact| {
                                if let Progress::Start { label, .. } = fact {
                                    println!("{}", json!({"type":"child/tool","threadId":id,"label":label}));
                                }
                            });
                        }
                        "turn/completed" => println!("{}", json!({"type":"child/end","threadId":id,"status":p["turn"]["status"]})),
                        _ => {}
                    }
                }
                continue
            }
            if method == "turn/completed" {
                if p["turn"]["id"] != turn { continue }
                let status = &p["turn"]["status"];
                let status = if interrupt_sent && status == "interrupted" { "outOfSteps" } else { status.as_str().unwrap_or("") };
                return Ok(json!({"type":"turn/completed","usage":usage,"turn":{"status":status,"error":p["turn"]["error"]}}));
            }
            if p["turnId"] != turn { continue }
            match method {
                "thread/tokenUsage/updated" => {
                    let u = &p["tokenUsage"];
                    usage = json!([u["last"]["totalTokens"],u["modelContextWindow"]]);
                }
                "item/started" | "item/completed" => {
                    let item = &p["item"];
                    // Count finished parent calls once, including completion-only edits.
                    if !interrupt_sent && method == "item/completed" && matches!(item["type"].as_str(),
                        Some("commandExecution" | "fileChange" | "webSearch" | "mcpToolCall" | "dynamicToolCall"
                            | "collabAgentToolCall" | "imageView" | "imageGeneration" | "sleep"))
                        && item["id"].as_str().is_some_and(|id| steps.insert(id.to_owned()))
                        && steps.len() as u64 >= limit
                    {
                        send(json!({"id":4,"method":"turn/interrupt","params":{"threadId":thread,"turnId":turn}}))?;
                        interrupt_sent = true;
                    }
                    // Never persist delegation prompts or agents' messages.
                    if let Some(fields) = item.as_object().filter(|_| item["type"] != "userMessage") {
                        let mut kept = serde_json::Map::new();
                        for key in ["type","id","phase","summary","command","query","status","exitCode","tool","server",
                                    "kind","agentThreadId","agentPath","receiverThreadIds"] {
                            if let Some(value) = fields.get(key) { kept.insert(key.to_owned(), value.clone()); }
                        }
                        if let Some(states) = item["agentsStates"].as_object() {
                            kept.insert("agentsStates".into(), states.iter()
                                .map(|(id, state)| (id.clone(), json!({"status":state["status"]}))).collect());
                        }
                        if matches!(item["type"].as_str(), Some("collabAgentToolCall" | "subAgentActivity")) {
                            children.extend(receivers(item).map(str::to_owned));
                        }
                        if item["type"] == "agentMessage" { kept.insert("text".into(), item["text"].clone()); }
                        if let Some(files) = item["changes"].as_array() {
                            kept.insert("changes".into(), files.iter().map(|f| json!({"path":f["path"]})).collect());
                        }
                        if let Some(url) = item["action"]["url"].as_str() {
                            kept.insert("action".into(), json!({"url":url}));
                        }
                        println!("{}",json!({"type":method,"item":kept}));
                    }
                }
                "item/agentMessage/delta" => println!("{}",json!({"type":method,"delta":p["delta"],"id":p["itemId"]})),
                "turn/plan/updated" => println!("{}",json!({"type":method,"plan":p["plan"]})),
                _ => {}
            }
            continue
        }
        let Some(id) = event["id"].as_u64() else { continue }; // steering responses use string IDs
        if !event["error"].is_null() {
            return Ok(json!({"type":"turn/completed","turn":{"status":"failed","error":event["error"]}}));
        }
        match id {
            1 => {
                send(json!({"method":"initialized","params":{}}))?;
                let method = if config["thread"]["threadId"].is_string() { "thread/resume" } else { "thread/start" };
                send(json!({"id":2,"method":method,"params":config["thread"]}))?;
            }
            2 => {
                thread = event["result"]["thread"]["id"].as_str().ok_or_else(|| io::Error::other("missing Codex thread"))?.into();
                if config["thread"]["threadId"].as_str().is_some_and(|id| id != thread) {
                    return Err(io::Error::other("Codex resumed another thread"))
                }
                println!("{}",json!({"type":"thread/ready","threadId":thread}));
                config["turn"]["threadId"] = json!(thread);
                send(json!({"id":3,"method":"turn/start","params":config["turn"].take()}))?;
            }
            3 => turn = event["result"]["turn"]["id"].as_str().ok_or_else(|| io::Error::other("missing Codex turn"))?.into(),
            _ => {}
        }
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

enum Outcome { Answered, OutOfSteps }

#[derive(Default)]
struct Stream {
    thread: Option<String>,
    message: Option<String>,
    draft: Option<(String, Say)>,
    error: Value,
    unread: Vec<String>,
    outcome: Option<Outcome>,
    context: Option<(u64, u64)>,
    finished_helpers: HashSet<String>,
    starts: HashSet<String>,
}

fn receivers(item: &Value) -> impl Iterator<Item = &str> {
    item["receiverThreadIds"].as_array().into_iter().flatten().filter_map(Value::as_str)
        .chain(item["agentThreadId"].as_str())
}

impl Stream {
    fn end_helper(&mut self, id: &str, failed: bool, progress: &mut dyn FnMut(Progress)) {
        if self.finished_helpers.insert(id.to_owned()) {
            progress(Progress::End { id, failed, secs: None });
        }
    }

    fn collaboration(&mut self, item: &Value, done: bool, progress: &mut dyn FnMut(Progress)) {
        if item["type"] == "subAgentActivity" {
            let Some(id) = item["agentThreadId"].as_str() else { return };
            match item["kind"].as_str() {
                Some("started") => {
                    // Only a distinct activity can reopen a finished receiver.
                    if item["id"].as_str().is_some_and(|key| self.starts.insert(key.to_owned())) {
                        self.finished_helpers.remove(id);
                    }
                    if !self.finished_helpers.contains(id) {
                        d::helper(id, &d::file(item["agentPath"].as_str().unwrap_or("")), progress);
                    }
                }
                Some("completed" | "interrupted") => self.end_helper(id, item["kind"] == "interrupted", progress),
                _ => {}
            }
            return
        }
        if item["tool"] == "spawnAgent" {
            let failed = matches!(item["status"].as_str(), Some("failed" | "interrupted"));
            let missing = receivers(item).next().is_none();
            if missing && !done { progress(Progress::Commentary("Starting a helper")); }
            let rejected = item["id"].as_str().filter(|_| failed && missing);
            for id in receivers(item).chain(rejected) {
                if self.finished_helpers.contains(id) { continue }
                d::helper(id, "", progress);
                if failed { self.end_helper(id, true, progress); }
            }
            if failed { return }
        }
        if let Some(states) = item["agentsStates"].as_object() {
            for (id, state) in states {
                if self.finished_helpers.contains(id) { continue }
                match state["status"].as_str() {
                    Some("pendingInit" | "running") => d::helper(id, "", progress),
                    Some("completed" | "interrupted" | "errored" | "shutdown" | "notFound") =>
                        self.end_helper(id, state["status"] != "completed", progress),
                    _ => {}
                }
            }
        }
    }

    fn item(&mut self, item: &Value, done: bool, progress: &mut dyn FnMut(Progress)) {
        let field = |key: &str| item[key].as_str().unwrap_or("");
        let kind = field("type");
        let text = field("text");
        match kind {
            "agentMessage" => {
                if !done && text.is_empty() {
                    self.draft = (field("phase") != "commentary").then(|| (field("id").to_string(), Say::default()));
                    return
                }
                self.draft = None;
                if field("phase") == "commentary" {
                    progress(Progress::Commentary(text));
                } else {
                    if done { self.message = item["text"].as_str().map(str::to_owned); }
                    Say::snapshot(text, done, progress);
                }
            }
            "reasoning" => {
                if let Some(text) = item["summary"].as_array().and_then(|a| a.last()).and_then(Value::as_str) {
                    progress(Progress::Thinking(text));
                }
            }
            "collabAgentToolCall" | "subAgentActivity" => self.collaboration(item, done, progress),
            _ => Self::tool(item, done, progress),
        }
    }

    fn tool(item: &Value, done: bool, progress: &mut dyn FnMut(Progress)) {
        let field = |key: &str| item[key].as_str().unwrap_or("");
        let Some(id) = item["id"].as_str() else { return };
        let action = match field("type") {
            "commandExecution" => {
                let (purpose, script) = d::annotated(field("command"));
                if !done || !field("command").is_empty() {
                    d::command(id, purpose, script, progress);
                }
                None
            }
            "fileChange" => {
                let mut paths = item["changes"].as_array().into_iter().flatten().filter_map(|v| v["path"].as_str()).peekable();
                (!done || paths.peek().is_some()).then(|| (Tool::Edit, d::edits(paths)))
            }
            "webSearch" => {
                let query = field("query");
                let url = item["action"]["url"].as_str();
                (!done || url.is_some() || !query.is_empty()).then(||
                    (Tool::Web, url.map(d::fetch).unwrap_or_else(|| d::web(query))))
            }
            "mcpToolCall" => Some((Tool::Other, d::mcp(field("server"), field("tool")))),
            _ => None,
        };
        if let Some((tool, label)) = action {
            progress(Progress::Start { id, tool, label: &label, row: None });
        }
        if done {
            let failed = matches!(field("status"), "failed" | "declined") || item["exitCode"].as_i64().is_some_and(|n| n != 0);
            progress(Progress::End { id, failed, secs: None });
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
            Some("thread/ready") => {
                self.thread = event["threadId"].as_str().map(str::to_owned);
                progress(Progress::Ready);
            }
            Some("thread/started" | "child/tool" | "child/end") => {
                let Some(id) = event["threadId"].as_str() else { return };
                match event["type"].as_str() {
                    Some("thread/started") if self.finished_helpers.contains(id) => (),
                    Some("thread/started") => d::helper(id, event["role"].as_str().unwrap_or(""), progress),
                    Some("child/tool") => if let Some(label) = event["label"].as_str() { progress(Progress::Child { id, label }); },
                    _ => self.end_helper(id, event["status"] != "completed", progress),
                }
            }
            Some("item/started") => self.item(item, false, progress),
            Some("item/completed") => self.item(item, true, progress),
            Some("item/agentMessage/delta") => {
                if let Some((id, say)) = &mut self.draft {
                    if event["id"] == *id && say.feed(event["delta"].as_str().unwrap_or_default().as_bytes(), progress).is_err() {
                        self.draft = None;
                        progress(Progress::Draft("", false));
                    }
                }
            }
            Some("turn/plan/updated") => {
                if let Some(items) = event["plan"].as_array() {
                    let count = items.iter().filter(|v| v["status"] == "completed").count();
                    progress(Progress::Commentary(&format!("Plan: {count}/{} complete", items.len())));
                }
            }
            Some("turn/completed") => {
                self.context = serde_json::from_value::<(u64,u64)>(event["usage"].clone()).ok().filter(|&(_, w)| w > 0);
                self.outcome = match event["turn"]["status"].as_str() {
                    Some("outOfSteps") => {
                        progress(Progress::Continuing);
                        Some(Outcome::OutOfSteps)
                    }
                    Some("completed") => {
                        progress(Progress::Finishing(None));
                        Some(Outcome::Answered)
                    }
                    _ => {
                        self.error = event["turn"]["error"].clone();
                        progress(Progress::Problem { quota: super::quota(&self.error) });
                        None
                    }
                };
            }
            _ => {}
        }
    }

    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended> {
        if self.outcome.is_none() || ending.exit.is_some_and(|code| code != 0) {
            let why = super::no_result("codex", ending, stderr, &self.unread);
            let msg = match self.error["message"].as_str() {
                Some(error) => format!("{why}: {error}"),
                None => why,
            };
            return Err(super::failure(msg, &self.error, stderr));
        }
        let thread = self.thread.unwrap_or_default();
        if matches!(self.outcome, Some(Outcome::OutOfSteps)) {
            return Ok(Ended::OutOfSteps { thread, context: self.context });
        }
        let text = self.message.ok_or_else(|| io::Error::other("codex completed without an answer"))?;
        let answer = serde_json::from_str(&text).map_err(|err| io::Error::other(format!("invalid codex reply: {err}")))?;
        Ok(Ended::Answered { thread, answer, context: self.context })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parallel_threads_survive_spawn_completion_and_coordination() {
        let v = crate::agent::progress::replay(Codex.stream(), r#"{"type":"item/started","item":{"type":"collabAgentToolCall","tool":"spawnAgent","id":"r1","receiverThreadIds":[],"prompt":"private"}}
{"type":"thread/started","threadId":"a","role":"Scout"}
{"type":"item/completed","item":{"type":"collabAgentToolCall","tool":"spawnAgent","id":"r1","status":"completed","receiverThreadIds":["a"],"agentsStates":{"a":{"status":"running"}}}}
{"type":"item/completed","item":{"type":"subAgentActivity","kind":"started","agentPath":"/root/review","agentThreadId":"b"}}
{"type":"child/tool","threadId":"b","label":"Reading Map.lua"}
{"type":"item/started","item":{"type":"collabAgentToolCall","tool":"wait","id":"r2","receiverThreadIds":["a","b"],"agentsStates":{"b":{"status":"running"}}}}
{"type":"item/completed","item":{"type":"collabAgentToolCall","tool":"wait","id":"r2","status":"completed","agentsStates":{"a":{"status":"errored","message":"private"},"b":{"status":"running"}}}}
{"type":"child/end","threadId":"b","status":"completed"}
{"type":"item/completed","item":{"type":"subAgentActivity","kind":"completed","agentThreadId":"b"}}
{"type":"item/completed","item":{"type":"collabAgentToolCall","tool":"spawnAgent","id":"r3","status":"failed","receiverThreadIds":[]}}"#);
        assert!(!format!("{v:?}").contains("private"));
        assert_eq!(v[2].steps[0].label, "Scout");
        assert_eq!((v[5].total_steps, v[5].active_helpers), (2, 2));
        assert_eq!(v[5].steps[0].label, "review");
        assert_eq!(v[6].steps[0].helper.as_ref().unwrap().child, "Reading Map.lua");
        assert_eq!(v[6].active_helpers, 1);
        assert_eq!(v[6].steps[1].status, crate::stream::Status::Failed);
        assert_eq!((v[8].total_steps, v[8].active_helpers), (2, 0));
        assert_eq!(v[9].steps[0].status, crate::stream::Status::Failed);
    }

    #[test]
    fn spawn_snapshots_cannot_reopen_a_finished_child() {
        let start = r#"{"type":"item/completed","item":{"id":"one","type":"subAgentActivity","kind":"started","agentThreadId":"a"}}"#;
        let end = r#"{"type":"item/completed","item":{"type":"subAgentActivity","kind":"completed","agentThreadId":"a"}}"#;
        for states in [json!({}), json!({"a":{"status":"completed"}}), json!({"a":{"status":"running"}})] {
            let ack = json!({"type":"item/completed","item":{"type":"collabAgentToolCall","tool":"spawnAgent",
                "receiverThreadIds":["a"],"status":"completed","agentsStates":states}});
            for order in [format!("{start}\n{ack}\n{end}"),format!("{start}\n{end}\n{ack}")] {
                let next = start.replace("one", "two");
                let v = crate::agent::progress::replay(Codex.stream(), &format!("{order}\n{end}\n{start}\n{next}"));
                for view in &v[2..5] { assert_eq!((view.total_steps, view.active_helpers), (1, 0)); }
                assert_eq!((v[5].total_steps, v[5].active_helpers), (2, 1));
            }
        }
    }

    #[test]
    fn only_parent_calls_consume_steps_and_only_the_latest_parent_usage_counts() {
        for status in ["interrupted", "completed"] {
            let (tx, rx) = std::sync::mpsc::channel();
            let emit = |event: Value| tx.send(Ok(event.to_string())).unwrap();
            emit(json!({"id":1,"result":{}}));
            emit(json!({"id":2,"result":{"thread":{"id":"p"}}}));
            emit(json!({"id":3,"result":{"turn":{"id":"t"}}}));
            let limit = crate::agent::TURNS.parse::<usize>().unwrap();
            for i in 0..limit {
                for (thread, method) in [("p","item/started"),("child","item/completed"),("p","item/completed")] {
                    emit(json!({"method":method,"params":{"threadId":thread,"turnId":"t",
                        "item":{"type":"mcpToolCall","id":i.to_string()}}}));
                }
            }
            for (thread, turn, tokens) in [("p","t",12),("p","t",42),("p","old",72),("child","t",99)] {
                emit(json!({"method":"thread/tokenUsage/updated","params":{"threadId":thread,"turnId":turn,
                    "tokenUsage":{"last":{"totalTokens":tokens},"total":{"totalTokens":500},"modelContextWindow":1000}}}));
            }
            emit(json!({"method":"turn/completed","params":{"threadId":"p","turn":{"id":"t","status":status}}}));
            drop(tx);
            let mut requests = Vec::new();
            let terminal = drive(json!({"thread":{},"turn":{},"limit":limit}), &mut requests, rx, || None).unwrap();
            let calls: Vec<Value> = String::from_utf8(requests).unwrap().lines().map(|s| serde_json::from_str(s).unwrap()).collect();
            assert_eq!(calls.len(), 5);
            assert_eq!(calls[4], json!({"method":"turn/interrupt","id":4,"params":{"threadId":"p","turnId":"t"}}));
            let mut reader = Codex.reader(None);
            reader.stream.line(r#"{"type":"thread/ready","threadId":"p"}"#, &mut |_| {});
            reader.stream.line(r#"{"type":"item/completed","item":{"type":"agentMessage","text":"{}"}}"#, &mut |_| {});
            reader.stream.line(&terminal.to_string(), &mut |_| {});
            match reader.end(Ending::default(), "").unwrap() {
                Ended::OutOfSteps { context: Some((42,1000)), .. } => assert_eq!(status,"interrupted"),
                Ended::Answered { context: Some((42,1000)), .. } => assert_eq!(status,"completed"),
                _ => panic!("wrong outcome for {terminal}"),
            }
        }
    }

    #[test]
    fn native_chat_activity() {
        let line = r#"{"type":"item/started","item":{"type":"mcpToolCall","id":"t","server":"wow_companion","tool":"chat_draft"}}"#;
        assert_eq!(crate::agent::progress::replay(Codex.stream(), line)[0].caption, "Updating live draft");
    }

    #[test]
    fn panel_is_nullable_in_the_strict_schema() {
        let schema = reply_schema();
        assert_eq!(schema["required"], json!(["followups","fresh","look","panel","say","steps"]));
        assert_eq!(schema["properties"]["panel"], json!({"anyOf":[{"$ref":"#/$defs/page"},{"type":"null"}]}));
        for (name, layouts) in [("page", 3), ("view", 2)] {
            let branches = schema["$defs"][name]["anyOf"].as_array().unwrap();
            assert_eq!(branches.len(), layouts);
            for branch in branches {
                let props = branch["properties"].as_object().unwrap();
                assert_eq!(branch["required"].as_array().unwrap().len(), props.len());
                let keys: Vec<_> = ["to","sections","views"].into_iter().filter(|k| props.contains_key(*k)).collect();
                assert_eq!(keys.len(), 1);
                assert!(props[keys[0]].get("anyOf").is_none());
            }
        }
        let values = schema["$defs"]["value"]["anyOf"].as_array().unwrap();
        for kind in ["quest", "bag_count", "countdown"] {
            let props = &values.iter().find(|v| v["properties"]["kind"]["enum"].as_array().unwrap().contains(&json!(kind))).unwrap()["properties"];
            let key = if kind == "countdown" { "target" } else { "id" };
            assert_eq!(props[key]["minimum"], 1);
        }
        let sections = schema["$defs"]["section"]["anyOf"].as_array().unwrap();
        assert_eq!(sections.len(), 15);
        for sec in sections {
            assert_eq!(sec["properties"]["weight"], json!({"anyOf":[{"$ref":"#/$defs/rank"},{"type":"null"}]}));
            assert!(sec["required"].as_array().unwrap().contains(&json!("weight")));
        }
        let strict_bytes = serde_json::to_vec(&schema).unwrap().len();
        assert!(strict_bytes <= 25_692, "codex strict schema bytes: {strict_bytes}");

        // Every object node in OpenAI's strict schema must close additionalProperties and require every property.
        fn assert_openai_strict(node: &Value, path: &str) {
            let Some(obj) = node.as_object() else { return };
            if obj.contains_key("$ref") {
                assert_eq!(obj.len(), 1, "{path}: $ref must have no sibling keywords: {node}");
                return;
            }
            if obj.get("type").and_then(Value::as_str) == Some("object") {
                assert_eq!(
                    obj.get("additionalProperties"),
                    Some(&json!(false)),
                    "{path}: additionalProperties must be false for a strict schema"
                );
                let props = obj.get("properties").and_then(Value::as_object)
                    .unwrap_or_else(|| panic!("{path}: strict object must declare properties"));
                let req: HashSet<&str> = obj.get("required").and_then(Value::as_array)
                    .unwrap_or_else(|| panic!("{path}: strict object must declare required"))
                    .iter().map(|v| v.as_str().expect("required key string")).collect();
                let keys: HashSet<&str> = props.keys().map(String::as_str).collect();
                assert_eq!(req, keys, "{path}: required keys must match properties");
                for (k, v) in props {
                    assert_openai_strict(v, &format!("{path}.properties.{k}"));
                }
            }
            if let Some(items) = obj.get("items") {
                assert_openai_strict(items, &format!("{path}.items"));
            }
            if let Some(branches) = obj.get("anyOf").and_then(Value::as_array) {
                for (i, b) in branches.iter().enumerate() {
                    assert_openai_strict(b, &format!("{path}.anyOf[{i}]"));
                }
            }
            if let Some(defs) = obj.get("$defs").and_then(Value::as_object) {
                for (k, v) in defs {
                    assert_openai_strict(v, &format!("{path}.$defs.{k}"));
                }
            }
        }
        assert_openai_strict(&schema, "$");
    }

    #[test]
    fn steering_targets_the_live_turn_and_a_late_refusal_does_not_fail_the_answer() {
        let (tx, rx) = std::sync::mpsc::channel();
        for event in [
            json!({"id":1,"result":{}}),
            json!({"id":2,"result":{"thread":{"id":"thread"}}}),
            json!({"id":3,"result":{"turn":{"id":"turn"}}}),
            json!({"method":"turn/completed","params":{"threadId":"other","turn":{"id":"turn","status":"failed"}}}),
            json!({"method":"turn/completed","params":{"threadId":"thread","turn":{"id":"old","status":"failed"}}}),
            json!({"id":"42","error":{"message":"turn already ended"}}),
            json!({"method":"turn/completed","params":{"threadId":"thread","turn":{"id":"turn","status":"completed"}}}),
        ] { tx.send(Ok(event.to_string())).unwrap(); }
        drop(tx);
        let mut requests = Vec::new();
        drive(json!({"thread":{},"turn":{},"limit":60}), &mut requests, rx, || Some((42, "notice".into()))).unwrap();
        let calls: Vec<Value> = String::from_utf8(requests).unwrap().lines()
            .map(|s| serde_json::from_str(s).unwrap()).collect();
        assert_eq!(calls.len(), 5);
        assert_eq!(calls[4], json!({"method":"turn/steer","id":"42","params":{
            "threadId":"thread","expectedTurnId":"turn","input":input("notice")}}));
    }

    #[test]
    fn wrapped_commands_keep_their_own_purpose_through_parallel_completion() {
        let events = [
            json!({"type":"item/started","item":{"type":"commandExecution","id":"a",
                "command":"\"C:\\\\Windows\\\\System32\\\\WindowsPowerShell\\\\v1.0\\\\powershell.exe\" -Command '# Companion: Check the chat layout\npython -I tools/guard.py tools/test_chat.py --token private'"}}),
            json!({"type":"item/started","item":{"type":"commandExecution","id":"b",
                "command":"pwsh -NoProfile -Command \"# Companion: Check the changes\r\ngit diff src/agent.rs\""}}),
            json!({"type":"item/completed","item":{"type":"commandExecution","id":"a","exitCode":1}}),
            json!({"type":"item/completed","item":{"type":"commandExecution","id":"b","exitCode":0}}),
        ];
        let v = crate::agent::progress::replay(Codex.stream(), &events.map(|e| e.to_string()).join("\n"));
        assert_eq!(v[0].detail, "Check the chat layout");
        assert_eq!(v[2].detail, v[0].detail);
        assert_eq!(v[2].caption, "Check the changes");
        assert_eq!(v[2].tool_event, 3);
        assert_eq!(v[3].steps[0].label, "git diff agent.rs: Check the changes");
        assert_eq!(v[3].steps[1].label, "python test_chat.py: Check the chat layout");
        assert!(!format!("{v:?}").contains("private"));
    }

    #[test]
    fn rich_items_include_completion_only_edits_and_public_reasoning() {
        let v = crate::agent::progress::replay(Codex.stream(), r#"{"type":"item/started","item":{"id":"1","type":"commandExecution","command":"powershell.exe -Command git status"}}
{"type":"item/completed","item":{"id":"1","type":"commandExecution","exitCode":0,"aggregatedOutput":"private"}}
{"type":"item/started","item":{"id":"2","type":"fileChange","changes":[]}}
{"type":"item/completed","item":{"id":"2","type":"fileChange","changes":[{"path":"addon/Stream.lua"},{"path":"addon/Link.lua"}]}}
{"type":"item/completed","item":{"id":"3","type":"fileChange","changes":[{"path":"src/agent/mod.rs"}]}}
{"type":"item/started","item":{"id":"4","type":"webSearch","query":"font metrics"}}
{"type":"item/completed","item":{"id":"4","type":"webSearch","results":["private"]}}
{"type":"item/completed","item":{"id":"5","type":"reasoning","summary":["Checking the font."]}}
{"type":"item/started","item":{"id":"6","type":"mcpToolCall","server":"docs","tool":"find_page","arguments":"private"}}
{"type":"turn/plan/updated","plan":[{"status":"completed"},{"status":"pending"}]}
{"type":"item/started","item":{"id":"8","type":"agentMessage","phase":"final_answer"}}
{"type":"item/agentMessage/delta","id":"8","delta":"{\"say\":\"Hi"}
{"type":"item/agentMessage/delta","id":"8","delta":" there"}
{"type":"item/completed","item":{"id":"8","type":"agentMessage","text":"{\"say\":\"Final\",\"steps\":[]}"}}
{"type":"turn/completed","turn":{"status":"completed"}}"#);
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
        assert!(v[10].preview.is_empty(), "item start carries no text");
        assert_eq!(v[11].preview, "Hi");
        assert_eq!(v[12].preview, "Hi there");
        assert_eq!(v[13].preview, "Final");
        assert_eq!(v[14].preview, "Final");
    }

    #[test]
    fn codex_items_are_paired_and_a_draft_can_still_fail() {
        let v = crate::agent::progress::replay(Codex.stream(), r#"{"type":"thread/ready","threadId":"t"}
{"type":"item/started","item":{"id":"1","type":"commandExecution","command":"private"}}
{"type":"item/started","item":{"id":"2","type":"webSearch","query":"Bearer private"}}
{"type":"item/completed","item":{"id":"1","exitCode":5,"aggregatedOutput":"private"}}
{"type":"item/completed","item":{"id":"2"}}
{"type":"item/completed","item":{"type":"agentMessage","text":"{\"say\":\"hello\",\"steps\":[]}"}}
{"type":"turn/completed","turn":{"status":"failed","error":{"code":429,"message":"quota private"}}}"#);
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
                r#"{"type":"thread/ready","threadId":"t1"}"#,
                r#"{"type":"item/completed","item":{"type":"agentMessage","text":"{\"say\":\"ok\",\"steps\":[]}"}}"#,
                terminal,
            ] {
                reader.stream.line(line, &mut |_| {});
            }
            reader.end(Ending::default(), "")
        };
        let complete = r#"{"type":"turn/completed","turn":{"status":"completed"}}"#;
        assert!(matches!(read("t1", complete), Ok(Ended::Answered { .. })));
        assert!(read("t2", complete).is_err());
        assert!(read("t1", "").is_err());
        let failed = r#"{"type":"turn/completed","turn":{"status":"failed","error":{"codexErrorInfo":"usageLimitExceeded","message":"account limit"}}}"#;
        let err = read("t1", failed).err().unwrap();
        assert_eq!(err.kind(), io::ErrorKind::QuotaExceeded);
        assert!(err.to_string().contains("account limit"));
        // non-JSON stdout banners are captured on failure
        let mut reader = Codex.reader(None);
        reader.stream.line("codex: auth token expired", &mut |_| {});
        let banner = reader.end(Ending { exit: Some(1), refused: 0 }, "").err().unwrap();
        assert_eq!(banner.kind(), io::ErrorKind::Other);
        assert!(banner.to_string().contains("auth token expired"), "{banner}");
        let benign = r#"{"type":"turn/completed","turn":{"status":"failed","error":{"message":"quota report: 429 tokens"}}}"#;
        assert_eq!(read("t1", benign).err().unwrap().kind(), io::ErrorKind::Other);
        assert_eq!(Codex.reader(None).end(Ending::default(), "status=429").err().unwrap().kind(), io::ErrorKind::Other);
    }

    #[test]
    #[ignore = "driver entry point for the contained test executable"]
    fn driver() {
        if std::env::var_os(super::super::tests::OWN).is_none() { return }
        println!();
        serve().unwrap();
    }

    #[cfg(windows)]
    #[test]
    fn a_slot_runs_then_resumes_with_current_instructions_and_schema() {
        let stand_in = r#"
const check = require('node:assert/strict');
check.equal(process.argv[2], 'app-server');
check.equal(process.env.WOW_COMPANION_SLOT, 'r1');
let round;
const reply = obj => console.log(JSON.stringify(obj));
require('readline').createInterface({input:process.stdin}).on('line', line => {
 const {id, method, params} = JSON.parse(line);
 if (method === 'initialize') return reply({id,result:{}});
 if (method === 'initialized') return;
 if (method.startsWith('thread/')) {
  round = method === 'thread/resume' ? 2 : 1;
  if (round === 2) check.equal(params.threadId, 'thread-1');
  check.ok(params.baseInstructions.includes('setup ' + round));
  check.equal(params.baseInstructions.includes('over the 4 KB cap'), round === 2);
  check.ok(params.baseInstructions.includes('# Companion: '));
  check.equal(params.baseInstructions.includes('tools/preview.py'), round === 1);
  check.equal(params.model, 'gpt-6.2-astra');
  const {command,args,env} = params.config.mcp_servers.wow_companion;
  check.equal(command, process.env.WOW_COMPANION_EXE);
  check.deepEqual(args, ['mcp']);
  check.equal(env.WOW_COMPANION_SLOT, 'r1');
  check.equal(env.WOW_COMPANION_ROUND, process.env.WOW_COMPANION_ROUND);
  check.equal(env.WOW_COMPANION_LAUNCH, process.env.WOW_COMPANION_LAUNCH);
  check.equal(env.WOW_COMPANION_SOURCE_EXE, process.env.WOW_COMPANION_SOURCE_EXE);
  return reply({id,result:{thread:{id:'thread-1'}}});
 }
 check.equal(method,'turn/start');
 check.equal(params.effort,'medium');
 check.ok(params.input[0].text.endsWith(round === 1 ? 'first request' : 'second request'));
 const schema=params.outputSchema;
 for (const obj of [schema, schema.properties.steps.items])
   check.deepEqual(obj.required.sort(), Object.keys(obj.properties).sort());
 reply({id,result:{turn:{id:'t'}}});
 const item = (threadId, item) => reply({method:'item/started',params:{threadId,turnId:'t',item}});
 item('thread-1',{id:'call',type:'collabAgentToolCall',tool:'spawnAgent',receiverThreadIds:['child'],prompt:'private'});
 item('other',{id:'unrelated',type:'commandExecution',command:'git status'});
 item('child',{id:'edit',type:'fileChange',changes:[{path:'private/Atlas/Map.lua',diff:'private'}]});
 item('child',{id:'text',type:'agentMessage',text:'private',phase:'commentary'});
 reply({method:'turn/completed',params:{threadId:'child',turn:{id:'t',status:'failed'}}});
 reply({method:'item/completed',params:{threadId:'thread-1',turnId:'t',item:{type:'agentMessage',text:JSON.stringify({say:'hello',steps:[]})}}});
 reply({method:'turn/completed',params:{threadId:'thread-1',turn:{id:'t',status:'completed'}}});
});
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
    fn streams_sections_before_say_and_commits_the_same_page() {
        use super::super::tests::{PANEL_FIRST, PANEL_REST, assert_panel_streaming};
        let text = format!("{PANEL_FIRST}{PANEL_REST}");
        assert_panel_streaming(&Codex, vec![
            json!({"type":"thread/ready","threadId":"t"}),
            json!({"type":"item/started","item":{"type":"agentMessage","id":"a"}}),
            json!({"type":"item/agentMessage/delta","id":"a","delta":PANEL_FIRST}),
            json!({"type":"item/agentMessage/delta","id":"a","delta":PANEL_REST}),
            json!({"type":"item/completed","item":{"type":"agentMessage","id":"a","text":text}}),
            json!({"type":"turn/completed","turn":{"status":"completed"}}),
        ]);
    }

    #[test]
    #[ignore = "driven in a private companion folder"]
    fn drive_slot() {
        if std::env::var_os(super::super::tests::OWN).is_none() {
            return;
        }
        let dir = wow_companion_settings::made_dir().unwrap();
        fs::write(dir.join("settings.toml"), "agent_cli_r1 = \"codex\"\nagent_model_r1 = \"gpt-6.2-astra\"\nagent_effort_r1 = \"medium\"").unwrap();
        use crate::{ledger, jobs::Sender, conversation::Conversation};
        let session = crate::session::Session { account: None, loads: 0, began: 0, game: None, actions: Default::default() };
        let outlet = ledger::Outlet { retire: |_,_,_| {}, rewrite: |_,_| Ok(()), post: |_,_| {}, numbered: |_| {} };
        ledger::open(&session, true, &[], &Default::default(), outlet).unwrap();
        for (round, request) in [(1, "first request"), (2, "second request")] {
            if round == 2 {
                let notes = crate::data::notes_file("r1");
                fs::create_dir_all(notes.parent().unwrap()).unwrap();
                fs::write(notes, vec![b'x'; crate::hook::NOTES_CAP as usize + 1]).unwrap();
            }
            let job = ledger::submit(ledger::Submission::Automatic, "r1", Sender::Player, request).unwrap();
            ledger::begin("r1").unwrap().unwrap();
            wow_companion_settings::Settings::update(|settings| {
                settings.set("dev_load_r1", if round == 1 { "on" } else { "" });
                Ok(())
            }).unwrap();
            let mut slot = crate::agent::Session::resumed_slot("r1");
            slot.setup = format!("setup {round}");
            let run = slot.start(job, 0, request, None).unwrap();
            let mut labels = Vec::new();
            let before = Conversation::load("codex", "r1").unwrap();
            let answer = super::super::complete(&run, |fact| match fact {
                Progress::Child { label, .. } | Progress::Commentary(label) => labels.push(label.to_owned()),
                Progress::End { id: "child", failed: true, .. } => labels.push("failed".into()),
                _ => {}
            }, || false).unwrap().unwrap();
            assert_eq!(labels, ["Editing Atlas/Map.lua", "failed"]);
            assert_eq!(answer.spoken.say, "hello");
            assert_eq!(Conversation::load("codex", "r1").unwrap(), before);
            if round == 2 {
                ledger::cancel("r1", job).unwrap();
                assert!(crate::agent::execution::accept(&mut slot, &run, answer).unwrap().is_none());
                assert_eq!(Conversation::load("codex", "r1").unwrap(), before);
            } else {
                crate::agent::execution::accept(&mut slot, &run, answer).unwrap().unwrap();
                assert!(ledger::begin("r1").unwrap().is_none());
                assert_eq!(Conversation::load("codex", "r1").unwrap().thread.as_deref(), Some("thread-1"));
            }
            crate::runs::finished(job);
        }
        println!("slot completed");
    }
}
