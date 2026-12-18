//! One run of an agent CLI (`astra`: Codex, `claude`, `agy`: Antigravity with Gemini models such
//! as Neon), resumable by session id, with its stream turned into progress lines and usage.
use crate::{model::WORKERS, store::now};
use anyhow::{Context, Result};
use std::{
    collections::BTreeMap,
    fs::{self, File},
    io::{BufRead, BufReader, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::mpsc,
    time::{Duration, Instant},
};

pub struct Request<'a> {
    pub worker: &'a str,
    pub model: Option<&'a str>,
    pub dir: &'a Path,
    pub prompt: &'a str,
    pub resume: Option<&'a str>,
    pub timeout: Duration,
    /// Put first on the agent's PATH (the branch's own tools).
    pub path_first: Option<PathBuf>,
    /// Where Codex writes its last message.
    pub scratch: &'a Path,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Report {
    pub session: Option<String>,
    pub last_message: String,
    /// Why the run did not end cleanly.
    pub failure: Option<String>,
    pub turns: u32,
    pub tokens: u64,
}

#[derive(Debug, Clone, Default)]
pub struct Progress {
    pub line: Option<String>,
    pub turns: u32,
    pub tokens: u64,
    pub model: Option<String>,
}

/// Runs agents; tests substitute their own.
pub trait Agents: Sync {
    fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> Result<Report>;
}

pub struct Cli;

impl Agents for Cli {
    fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> Result<Report> {

        let last_path = req.scratch.join("last-message.txt");
        let _ = fs::remove_file(&last_path);
        let mut cmd = match req.worker {
            "astra" => {
                let mut c = Command::new("cmd");
                c.args(["/C", "codex", "exec"]);
                if req.resume.is_some() {
                    c.arg("resume");
                }
                c.args(["--json", "--dangerously-bypass-approvals-and-sandbox", "-o"]).arg(&last_path);
                if let Some(m) = req.model {
                    c.args(["-m", m]);
                }
                if let Some(id) = req.resume {
                    c.arg(id);
                }
                c.arg("-");
                c
            }
            "claude" => {
                let mut c = Command::new("claude");
                c.args([
                    "-p",
                    "--output-format",
                    "stream-json",
                    "--verbose",
                    "--strict-mcp-config",
                    "--dangerously-skip-permissions",
                    "--effort",
                    "medium",
                ]);
                if let Some(m) = req.model {
                    c.args(["--model", m]);
                }
                if let Some(id) = req.resume {
                    c.args(["--resume", id]);
                }
                c
            }
            "agy" => {
                // The first --add-dir is agy's working directory; it reads its prompt only as a
                // stream-json line (plain stdin gives no output; measured in src/agent/engine/agy.rs).
                let mut c = Command::new("agy");
                c.args(["--input-format", "stream-json", "--output-format", "stream-json", "--add-dir"])
                    .arg(req.dir)
                    .args(["--dangerously-skip-permissions", "--disable-slash-commands"]);
                if let Some(m) = req.model {
                    c.args(["--model", m]);
                }
                if let Some(id) = req.resume {
                    c.args(["--conversation", id]);
                }
                c
            }
            other => anyhow::bail!("unknown worker {other:?}; workers are {WORKERS:?}"),
        };
        cmd.current_dir(req.dir).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
        if let Some(first) = &req.path_first {
            let mut paths = vec![first.clone()];
            paths.extend(std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()));
            cmd.env("PATH", std::env::join_paths(paths)?);
        }
        let mut child = cmd.spawn().with_context(|| format!("starting the {} agent", req.worker))?;
        let pid = child.id();
        if let Some(mut stdin) = child.stdin.take() {
            let input = if req.worker == "agy" {
                format!("{}\n", serde_json::json!({ "event": "user", "message": { "content": req.prompt } }))
            } else {
                req.prompt.to_string()
            };
            stdin.write_all(input.as_bytes())?;
        }
        let (tx, rx) = mpsc::channel::<String>();
        let stdout = child.stdout.take().context("agent stdout")?;
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(std::result::Result::ok) {
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        // Kept only for saying why a run failed (agy's quota refusals arrive here).
        let stderr = child.stderr.take().context("agent stderr")?;
        let err_tail = std::thread::spawn(move || {
            let mut tail: Vec<String> = Vec::new();
            for line in BufReader::new(stderr).lines().map_while(std::result::Result::ok) {
                if !line.trim().is_empty() {
                    tail.push(line);
                    if tail.len() > 5 {
                        tail.remove(0);
                    }
                }
            }
            tail.join("\n")
        });

        let mut stream = match req.worker {
            // A new session counts from zero; a resumed one from what its file already holds.
            "astra" => Stream::Codex(Codex { before: req.resume.is_none().then_some(0), ..Codex::default() }),
            "agy" => Stream::Agy(Agy::default()),
            _ => Stream::Claude(Claude::default()),
        };
        let started = Instant::now();
        let mut failure = None;
        loop {
            let left = req.timeout.saturating_sub(started.elapsed());
            match rx.recv_timeout(left.min(Duration::from_secs(5))) {
                Ok(line) => {
                    let line = stream.parse(&line);
                    progress(&stream.progress(line));
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    if left.is_zero() {
                        kill_tree(pid);
                        failure = Some(format!("ran past {}s and was stopped", req.timeout.as_secs()));
                        break;
                    }
                    stream.poll();
                    progress(&stream.progress(None));
                }
            }
        }
        let status = child.wait()?;
        stream.poll();
        let (turns, tokens) = stream.usage();
        let said = err_tail.join().unwrap_or_default();
        let failure = failure.or_else(|| stream.failure()).or_else(|| {
            (!status.success()).then(|| match said.is_empty() {
                true => format!("the agent exited with {status}"),
                false => format!("the agent exited with {status}:\n{said}"),
            })
        });
        let last_message = fs::read_to_string(&last_path)
            .ok()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| stream.last_text().to_string());
        Ok(Report { session: stream.session(), last_message, failure, turns, tokens })
    }
}

pub fn kill_tree(pid: u32) {
    let _ = Command::new("taskkill")
        .args(["/T", "/F", "/PID", &pid.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

enum Stream {
    Codex(Codex),
    Claude(Claude),
    Agy(Agy),
}

impl Stream {
    fn parse(&mut self, line: &str) -> Option<String> {
        let v: serde_json::Value = serde_json::from_str(line).ok()?;
        match self {
            Self::Codex(c) => c.parse(v["type"].as_str()?, &v),
            Self::Claude(c) => c.parse(v["type"].as_str()?, &v),
            Self::Agy(a) => a.parse(&v),
        }
    }

    fn poll(&mut self) {
        if let Self::Codex(c) = self {
            c.poll();
        }
    }

    fn usage(&self) -> (u32, u64) {
        match self {
            Self::Codex(c) => (c.turns, c.tokens),
            Self::Claude(c) => (c.turns(), c.tokens()),
            Self::Agy(a) => (a.turns, a.tokens),
        }
    }

    fn progress(&self, line: Option<String>) -> Progress {
        let (turns, tokens) = self.usage();
        let model = match self {
            Self::Codex(c) => c.model.clone(),
            Self::Claude(c) => c.model.clone(),
            Self::Agy(a) => a.model.clone(),
        };
        Progress { line, turns, tokens, model }
    }

    fn session(&self) -> Option<String> {
        match self {
            Self::Codex(c) => c.thread.clone(),
            Self::Claude(c) => c.session.clone(),
            Self::Agy(a) => a.conversation.clone(),
        }
    }

    fn last_text(&self) -> &str {
        match self {
            Self::Codex(c) => &c.last_text,
            Self::Claude(c) => &c.last_text,
            Self::Agy(a) => &a.last_text,
        }
    }

    /// A failure the stream itself reported, though the process may have exited cleanly.
    fn failure(&self) -> Option<String> {
        match self {
            Self::Agy(a) => a.failure.clone(),
            Self::Codex(_) | Self::Claude(_) => None,
        }
    }
}

/// agy (Antigravity) streams `init`, `step_update` and `result` events; subagents' steps carry
/// their own conversation id. Their usage counts, but only the root's steps are shown.
#[derive(Default)]
struct Agy {
    conversation: Option<String>,
    model: Option<String>,
    last_text: String,
    failure: Option<String>,
    turns: u32,
    tokens: u64,
}

impl Agy {
    fn parse(&mut self, v: &serde_json::Value) -> Option<String> {
        match v["event"].as_str()? {
            "init" => {
                self.conversation = v["conversation_id"].as_str().map(String::from);
                self.model = v["init"]["model"].as_str().map(String::from);
                None
            }
            "step_update" => {
                let s = &v["step_update"];
                let root = s["conversation_id"].as_str() == self.conversation.as_deref();
                match (s["step_type"].as_str()?, s["state"].as_str()?) {
                    ("agent_response", "DONE") => {
                        let u = &s["usage"];
                        if u.is_object() {
                            self.turns += 1;
                            self.tokens += u["total_tokens"].as_u64().unwrap_or(0) + u["cache_read_tokens"].as_u64().unwrap_or(0);
                        }
                        None
                    }
                    ("tool", "ACTIVE") if root => {
                        let p = &s["tool_info"]["parameters"];
                        Some(match p["CommandLine"].as_str().or(p["toolSummary"].as_str()) {
                            Some(what) if s["tool_name"] == "run_command" => format!("$ {}", clip(what, 110)),
                            Some(what) => clip(what, 120),
                            None => format!("tool: {}", s["tool_name"].as_str().unwrap_or("tool")),
                        })
                    }
                    _ => None,
                }
            }
            "result" => {
                let r = &v["result"];
                if r["conversation_id"].as_str() != self.conversation.as_deref() {
                    return None;
                }
                self.last_text = r["response"].as_str().unwrap_or_default().to_string();
                if r["status"] != "SUCCESS" {
                    let why = r["error"].as_str().filter(|e| !e.is_empty()).unwrap_or("no error given");
                    self.failure = Some(format!("agy ended with {}: {why}", r["status"].as_str().unwrap_or("no status")));
                }
                Some(clip(first_line(&self.last_text), 120)).filter(|l| !l.is_empty())
            }
            _ => None,
        }
    }
}

#[derive(Default)]
struct Claude {
    session: Option<String>,
    model: Option<String>,
    last_text: String,
    /// Tokens per assistant message id; a message streams in several events.
    per_message: BTreeMap<String, u64>,
    final_turns: Option<u32>,
    final_tokens: Option<u64>,
}

fn claude_tokens(u: &serde_json::Value) -> u64 {
    ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"]
        .iter()
        .map(|k| u[*k].as_u64().unwrap_or(0))
        .sum()
}

impl Claude {
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<String> {
        if let Some(s) = v["session_id"].as_str() {
            self.session = Some(s.to_string());
        }
        let top = v["parent_tool_use_id"].is_null();
        match ty {
            "assistant" => {
                let m = &v["message"];
                if top && let Some(model) = m["model"].as_str() {
                    self.model = Some(model.into());
                }
                let id = m["id"].as_str().map_or_else(|| format!("anon-{}", self.per_message.len()), String::from);
                let e = self.per_message.entry(id).or_insert(0);
                *e = (*e).max(claude_tokens(&m["usage"]));
                let mut line = None;
                for block in m["content"].as_array().into_iter().flatten() {
                    match block["type"].as_str() {
                        Some("tool_use") => line = Some(format!("tool: {}", block["name"].as_str().unwrap_or("tool"))),
                        Some("text") => {
                            let t = block["text"].as_str().unwrap_or_default();
                            if top {
                                self.last_text = t.to_string();
                            }
                            line.get_or_insert_with(|| clip(first_line(t), 120));
                        }
                        _ => {}
                    }
                }
                line
            }
            "result" => {
                self.final_turns = v["num_turns"].as_u64().map(|n| n as u32).filter(|&n| n > 0);
                self.final_tokens = Some(claude_tokens(&v["usage"])).filter(|&n| n > 0);
                if let Some(r) = v["result"].as_str() {
                    self.last_text = r.to_string();
                }
                None
            }
            _ => None,
        }
    }

    fn turns(&self) -> u32 {
        self.final_turns.unwrap_or(self.per_message.len() as u32)
    }

    fn tokens(&self) -> u64 {
        let streamed: u64 = self.per_message.values().sum();
        self.final_tokens.map_or(streamed, |f| f.max(streamed))
    }
}

/// Codex streams items; its usage comes from the session's rollout file, read as it grows.
#[derive(Default)]
struct Codex {
    thread: Option<String>,
    model: Option<String>,
    last_text: String,
    rollout: Option<PathBuf>,
    offset: u64,
    turns: u32,
    tokens: u64,
    /// Tokens the session had used before this run.
    before: Option<u64>,
}

impl Codex {
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<String> {
        let item = &v["item"];
        match (ty, item["type"].as_str().unwrap_or_default()) {
            ("thread.started", _) => {
                self.thread = v["thread_id"].as_str().map(String::from);
                self.poll();
                None
            }
            ("item.started", "command_execution") => {
                Some(format!("$ {}", clip(strip_shell(item["command"].as_str().unwrap_or_default()), 110)))
            }
            ("item.completed", "file_change") => {
                Some(format!("Edited {} file(s)", item["changes"].as_array().map_or(1, Vec::len)))
            }
            ("item.completed", "agent_message") => {
                let text = item["text"].as_str().unwrap_or_default();
                self.last_text = text.to_string();
                Some(clip(first_line(text), 120))
            }
            ("turn.completed", _) => {
                self.poll();
                let u = &v["usage"];
                let floor = u["input_tokens"].as_u64().unwrap_or(0) + u["output_tokens"].as_u64().unwrap_or(0);
                self.tokens = self.tokens.max(floor);
                self.turns = self.turns.max(1);
                None
            }
            _ => None,
        }
    }

    fn poll(&mut self) {
        if self.rollout.is_none() {
            self.rollout = self.thread.as_deref().and_then(find_rollout);
        }
        let Some(path) = self.rollout.clone() else {
            return;
        };
        let Ok(mut f) = File::open(&path) else {
            return;
        };
        let mut buf = Vec::new();
        if f.seek(SeekFrom::Start(self.offset)).is_err() || f.read_to_end(&mut buf).is_err() {
            return;
        }
        let Some(end) = buf.iter().rposition(|&b| b == b'\n') else {
            return;
        };
        self.offset += end as u64 + 1;
        let mut last = None;
        for line in buf[..=end].split(|&b| b == b'\n') {
            let Ok(v) = serde_json::from_slice::<serde_json::Value>(line) else {
                continue;
            };
            let p = &v["payload"];
            match v["type"].as_str() {
                Some("turn_context") => self.model = p["model"].as_str().map(String::from),
                Some("event_msg") if p["type"] == "token_count" => {
                    let Some(t) = p["info"]["total_token_usage"]["total_tokens"].as_u64() else {
                        continue;
                    };
                    last = Some(t);
                    // A rising total marks a new model turn of this run.
                    if let Some(b) = self.before
                        && t > b + self.tokens
                    {
                        self.turns += 1;
                        self.tokens = t - b;
                    }
                }
                _ => {}
            }
        }
        // A resumed session's file starts with its earlier runs; they are not this run's usage.
        self.before.get_or_insert(last.unwrap_or(0));
    }
}

/// Codex keeps sessions under `sessions/YYYY/MM/DD/`; a resumed session may be weeks old.
fn find_rollout(thread: &str) -> Option<PathBuf> {
    let home = std::env::var_os("CODEX_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("USERPROFILE").map(|p| PathBuf::from(p).join(".codex")))?;
    let today = now() / 86_400 + 1;
    (0..60).find_map(|back| {
        let (y, m, d) = civil(today.saturating_sub(back));
        let dir = home.join("sessions").join(format!("{y:04}")).join(format!("{m:02}")).join(format!("{d:02}"));
        fs::read_dir(dir).ok()?.flatten().map(|e| e.path()).find(|p| {
            p.file_name().is_some_and(|n| n.to_string_lossy().contains(thread)) && p.extension().is_some_and(|e| e == "jsonl")
        })
    })
}

fn civil(days: u64) -> (i64, u64, u64) {
    let z = days as i64 + 719_468;
    let era = z.div_euclid(146_097);
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe as i64 + era * 400 + i64::from(m <= 2), m, d)
}

fn strip_shell(cmd: &str) -> &str {
    for prefix in ["\"C:\\WINDOWS\\System32\\WindowsPowerShell\\v1.0\\powershell.exe\" -Command ", "pwsh -Command ", "bash -lc "] {
        if let Some(rest) = cmd.strip_prefix(prefix) {
            return rest.trim_matches(['"', '\'']);
        }
    }
    cmd
}

pub fn first_line(s: &str) -> &str {
    s.lines().find(|l| !l.trim().is_empty()).unwrap_or_default().trim()
}

pub fn clip(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        return s.to_string();
    }
    let mut out: String = s.chars().take(max - 1).collect();
    out.push('…');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn claude_stream_gives_session_lines_and_final_usage() {
        let mut s = Stream::Claude(Claude::default());
        let lines = [
            r#"{"type":"system","subtype":"init","session_id":"S1","model":"claude-x"}"#,
            r#"{"type":"assistant","session_id":"S1","parent_tool_use_id":null,"message":{"id":"m1","model":"claude-x","usage":{"input_tokens":10,"output_tokens":5},"content":[{"type":"text","text":"Reading files\nmore"}]}}"#,
            r#"{"type":"assistant","parent_tool_use_id":null,"message":{"id":"m2","usage":{"input_tokens":20,"output_tokens":5},"content":[{"type":"tool_use","name":"Bash"}]}}"#,
            r#"{"type":"result","session_id":"S1","num_turns":2,"usage":{"input_tokens":40,"output_tokens":20},"result":"Done."}"#,
        ];
        let got: Vec<Option<String>> = lines.iter().map(|l| s.parse(l)).collect();
        assert_eq!(got[1].as_deref(), Some("Reading files"));
        assert_eq!(got[2].as_deref(), Some("tool: Bash"));
        assert_eq!(s.session().as_deref(), Some("S1"));
        assert_eq!(s.usage(), (2, 60));
        assert_eq!(s.last_text(), "Done.");
    }

    #[test]
    fn codex_stream_gives_thread_commands_and_messages() {
        let mut s = Stream::Codex(Codex::default());
        assert_eq!(s.parse(r#"{"type":"thread.started","thread_id":"T-none-such"}"#), None);
        assert_eq!(
            s.parse(r#"{"type":"item.started","item":{"type":"command_execution","command":"bash -lc 'git status'"}}"#).as_deref(),
            Some("$ git status")
        );
        assert_eq!(
            s.parse(r#"{"type":"item.completed","item":{"type":"agent_message","text":"All done\nbye"}}"#).as_deref(),
            Some("All done")
        );
        s.parse(r#"{"type":"turn.completed","usage":{"input_tokens":100,"output_tokens":7}}"#);
        assert_eq!(s.session().as_deref(), Some("T-none-such"));
        assert_eq!(s.usage(), (1, 107));
        assert_eq!(s.last_text(), "All done\nbye");
    }

    /// Shapes recorded from agy 1.5.x (src/agent/engine/agy/*.jsonl).
    #[test]
    fn agy_stream_gives_conversation_root_lines_all_usage_and_failures() {
        let mut s = Stream::Agy(Agy::default());
        let lines = [
            r#"{"event":"init","conversation_id":"T","init":{"model":"gemini-4-neon-high"}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"wc-dev lint"}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"SUB","step_index":1,"state":"ACTIVE","step_type":"tool","tool_name":"grep_search","tool_info":{"parameters":{"toolSummary":"private"}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":3,"state":"ACTIVE","step_type":"tool","tool_name":"edit_file","tool_info":{"parameters":{"toolSummary":"Editing worker.rs"}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":1,"state":"DONE","step_type":"agent_response","usage":{"input_tokens":4991,"output_tokens":115,"cache_read_tokens":0,"total_tokens":5106}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"SUB","step_index":2,"state":"DONE","step_type":"agent_response","usage":{"total_tokens":2252,"cache_read_tokens":2934}}}"#,
            r#"{"event":"result","result":{"conversation_id":"T","status":"SUCCESS","response":"Done: lint passes\nmore"}}"#,
        ];
        let got: Vec<Option<String>> = lines.iter().map(|l| s.parse(l)).collect();
        assert_eq!(got[1].as_deref(), Some("$ wc-dev lint"));
        assert_eq!(got[2], None, "a subagent's steps are not shown");
        assert_eq!(got[3].as_deref(), Some("Editing worker.rs"));
        assert_eq!(got[6].as_deref(), Some("Done: lint passes"));
        assert_eq!(s.session().as_deref(), Some("T"));
        assert_eq!(s.usage(), (2, 5106 + 2252 + 2934));
        assert_eq!(s.progress(None).model.as_deref(), Some("gemini-4-neon-high"));
        assert_eq!(s.failure(), None);

        let mut s = Stream::Agy(Agy::default());
        s.parse(r#"{"event":"init","conversation_id":"T"}"#);
        s.parse(r#"{"event":"result","result":{"conversation_id":"T","status":"RESOURCE_EXHAUSTED","error":"Individual quota reached"}}"#);
        assert_eq!(s.failure().as_deref(), Some("agy ended with RESOURCE_EXHAUSTED: Individual quota reached"));
    }

    /// Spends a little of the real CLI's quota: `cargo test -- --ignored real_agy`.
    #[test]
    #[ignore]
    fn real_agy_answers_and_resumes() {
        let dir = std::env::temp_dir().join(format!("wc-orch-agy-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let ask = |prompt: &str, resume: Option<&str>| {
            let req = Request {
                worker: "agy",
                model: None,
                dir: &dir,
                prompt,
                resume,
                timeout: Duration::from_secs(180),
                path_first: None,
                scratch: &dir,
            };
            Cli.run(&req, &mut |_| {}).unwrap()
        };
        let first = ask("Remember the word PLUM. Reply with only the word OK.", None);
        assert_eq!(first.failure, None, "{first:?}");
        assert!(first.last_message.contains("OK"), "{first:?}");
        let session = first.session.clone().expect("a conversation id");
        let second = ask("Which word did I ask you to remember? Reply with only that word.", Some(&session));
        assert_eq!(second.failure, None, "{second:?}");
        assert!(second.last_message.to_uppercase().contains("PLUM"), "{second:?}");
        assert!(first.tokens > 0 && second.turns > 0, "{first:?} {second:?}");
    }

    #[test]
    fn civil_dates_are_right() {
        assert_eq!(civil(0), (1970, 1, 1));
        assert_eq!(civil(20_805), (2026, 12, 18));
    }

    #[test]
    fn clipping_respects_characters() {
        assert_eq!(clip("ééééé", 3), "éé…");
        assert_eq!(clip("abc", 3), "abc");
    }
}
