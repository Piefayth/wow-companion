//! One run of an agent CLI (`codex`, `claude`, `agy`: Antigravity with Gemini models such
//! as Neon), resumable by session id, with its stream turned into progress lines and usage.
use crate::{
    model::agents,
    store::{civil, now, output_schema_path},
};
use anyhow::{Context, Result};
use std::{
    collections::BTreeMap,
    fs::{self, File},
    io::{BufRead, BufReader, Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::mpsc,
    time::Duration,
};

#[derive(serde::Serialize)]
pub struct Request<'a> {
    pub worker: &'a str,
    /// The chosen model and effort; the catalog's (`agent_catalog::Catalog::args`) default when unset.
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
    pub dir: &'a Path,
    pub prompt: &'a str,
    pub output_schema: Option<&'a str>,
    pub resume: Option<&'a str>,
    /// Image files attached to this turn.
    pub attachments: &'a [PathBuf],
    /// Per-job outputs directory exposed as `$WC_ORCH_OUTPUTS` (Work jobs only).
    pub outputs_dir: Option<&'a Path>,
    /// Put first on the agent's PATH (the branch's own tools).
    pub path_first: Option<PathBuf>,
    /// Per-job TEMP/TMP off `C:`.
    pub temp_dir: Option<&'a Path>,
    /// Where Codex writes its last message: the job's own file.
    pub last_message: &'a Path,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Report {
    pub session: Option<String>,
    pub last_message: String,
    /// Why the run did not end cleanly.
    pub failure: Option<String>,
    pub turns: u32,
    pub tokens: u64,
}

/// One typed progress line parsed from an agent CLI's JSON stream.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum Line {
    /// Words the agent said (full message; the UI decides display length).
    Said(String),
    /// A command or non-edit tool the agent ran (shell wrappers stripped).
    Ran(String),
    /// A file edit the agent made.
    Edited(String),
}

impl Line {
    pub fn kind(&self) -> &'static str {
        match self {
            Self::Said(_) => "said",
            Self::Ran(_) => "ran",
            Self::Edited(_) => "edited",
        }
    }

    pub fn text(&self) -> &str {
        match self {
            Self::Said(s) | Self::Ran(s) | Self::Edited(s) => s,
        }
    }

    /// Single-line summary for `SlotLive.last_line` (card's live strip and in-game panel).
    pub fn live(&self) -> String {
        match self {
            Self::Said(s) => clip(first_line(s), 120),
            Self::Ran(s) => format!("$ {}", clip(first_line(s), 110)),
            Self::Edited(s) => clip(first_line(s), 120),
        }
    }
}

#[derive(Debug, Clone, Default, serde::Serialize, serde::Deserialize)]
pub struct Progress {
    pub line: Option<Line>,
    pub turns: u32,
    pub tokens: u64,
    pub model: Option<String>,
}

/// Runs agents; tests substitute their own.
pub trait Agents: Sync {
    fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> Result<Report>;
}

pub struct Cli;

fn extra_dirs<'a>(attachments: &'a [PathBuf], outputs_dir: Option<&'a Path>) -> Vec<&'a Path> {
    let mut dirs: Vec<&'a Path> = Vec::new();
    for path in attachments {
        if let Some(dir) = path.parent().filter(|p| !p.as_os_str().is_empty())
            && !dirs.contains(&dir)
        {
            dirs.push(dir);
        }
    }
    if let Some(dir) = outputs_dir.filter(|p| !p.as_os_str().is_empty())
        && !dirs.contains(&dir)
    {
        dirs.push(dir);
    }
    dirs
}

fn build_command(req: &Request) -> Result<Command> {
    let catalog = agent_catalog::find(req.worker)
        .with_context(|| format!("unknown agent {:?}; agents are {:?}", req.worker, agents()))?;
    let (model, effort) = catalog.args(req.model, req.effort);
    let mut cmd = match req.worker {
        "codex" => {
            let mut c = Command::new("cmd");
            c.args(["/C", "codex", "exec"]);
            if req.resume.is_some() {
                c.arg("resume");
            }
            // Place --image before --json so clap never swallows the session id or `-` prompt marker.
            for img in req.attachments {
                c.arg("--image").arg(img);
            }
            c.args(["--json", "--dangerously-bypass-approvals-and-sandbox", "-o"]).arg(req.last_message);
            if let Some(schema) = req.output_schema {
                let path = output_schema_path(req.last_message);
                fs::write(&path, schema).with_context(|| format!("writing {}", path.display()))?;
                c.arg("--output-schema").arg(path);
            }
            if let Some(m) = &model {
                c.args(["-m", m]);
            }
            if let Some(e) = &effort {
                c.arg("-c").arg(format!("model_reasoning_effort={e}"));
            }
            if let Some(id) = req.resume {
                c.arg(id);
            }
            c.arg("-");
            c
        }
        "claude" => {
            let mut c = Command::new("claude");
            for dir in extra_dirs(req.attachments, req.outputs_dir) {
                c.arg("--add-dir").arg(dir);
            }
            c.args([
                "-p",
                "--output-format",
                "stream-json",
                "--verbose",
                "--strict-mcp-config",
                "--dangerously-skip-permissions",
            ]);
            if let Some(e) = &effort {
                c.args(["--effort", e]);
            }
            if let Some(m) = &model {
                c.args(["--model", m]);
            }
            if let Some(id) = req.resume {
                c.args(["--resume", id]);
            }
            if let Some(schema) = req.output_schema {
                c.args(["--json-schema", schema]);
            }
            c
        }
        "agy" => {
            // The first --add-dir is agy's working directory; it reads its prompt only as a
            // stream-json line (plain stdin gives no output; measured in src/agent/engine/agy.rs).
            let mut c = Command::new("agy");
            c.args(["--input-format", "stream-json", "--output-format", "stream-json", "--add-dir"])
                .arg(req.dir);
            for dir in extra_dirs(req.attachments, req.outputs_dir) {
                c.arg("--add-dir").arg(dir);
            }
            c.args(["--dangerously-skip-permissions", "--disable-slash-commands"]);
            if let Some(m) = &model {
                c.args(["--model", m]);
            }
            if let Some(id) = req.resume {
                c.args(["--conversation", id]);
            }
            if let Some(schema) = req.output_schema {
                c.args(["--json-schema", schema]);
            }
            c
        }
        other => unreachable!("{other:?} is in the catalog but has no command"),
    };
    cmd.current_dir(req.dir).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped());
    if let Some(outputs) = req.outputs_dir {
        cmd.env(crate::store::OUTPUTS_ENV, outputs);
    }
    Ok(cmd)
}

impl Agents for Cli {
    fn run(&self, req: &Request, progress: &mut dyn FnMut(&Progress)) -> Result<Report> {
        let last_path = req.last_message;
        let mut cmd = build_command(req)?;
        if let Some(first) = &req.path_first {
            let mut paths = vec![first.clone()];
            paths.extend(std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()));
            cmd.env("PATH", std::env::join_paths(paths)?);
        }
        if let Some(tmp) = req.temp_dir {
            let _ = fs::create_dir_all(tmp);
            cmd.env("TEMP", tmp).env("TMP", tmp);
        }
        let mut child = cmd.spawn().with_context(|| format!("starting the {} agent", req.worker))?;
        if let Some(mut stdin) = child.stdin.take() {
            let input = if req.worker == "agy" {
                format!("{}\n", serde_json::json!({ "event": "user", "message": { "content": req.prompt } }))
            } else {
                req.prompt.to_string()
            };
            // An agent that exits at once (a bad flag, auth or quota) closes its stdin: its exit
            // and stderr below say why.
            if let Err(e) = stdin.write_all(input.as_bytes())
                && e.kind() != std::io::ErrorKind::BrokenPipe
            {
                crate::os::terminate(&child)?;
                return Err(e).context("writing the agent's prompt");
            }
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
            "codex" => Stream::Codex(Codex { before: req.resume.is_none().then_some(0), ..Codex::default() }),
            "agy" => Stream::Agy(Agy::default()),
            _ => Stream::Claude(Claude::default()),
        };
        // No time limit: what an agent computes runs on tickets, each stopped past the hold
        // limit, and the rest of its time is the model's or waiting for tickets. The player
        // stops a stuck run from the board.
        loop {
            match rx.recv_timeout(Duration::from_secs(5)) {
                Ok(line) => {
                    let line = stream.parse(&line);
                    progress(&stream.progress(line));
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    stream.poll();
                    progress(&stream.progress(None));
                }
            }
        }
        let status = child.wait()?;
        stream.poll();
        let (turns, tokens) = stream.usage();
        let said = err_tail.join().unwrap_or_default();
        let failure = stream.failure().or_else(|| {
            (!status.success()).then(|| match said.is_empty() {
                true => format!("the agent exited with {status}"),
                false => format!("the agent exited with {status}:\n{said}"),
            })
        });
        let last_message = (req.worker == "codex")
            .then(|| fs::read_to_string(last_path).ok())
            .flatten()
            .filter(|s| !s.trim().is_empty())
            .unwrap_or_else(|| stream.last_text().to_string());
        Ok(Report { session: stream.session(), last_message, failure, turns, tokens })
    }
}

enum Stream {
    Codex(Codex),
    Claude(Claude),
    Agy(Agy),
}

impl Stream {
    fn parse(&mut self, line: &str) -> Option<Line> {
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

    fn progress(&self, line: Option<Line>) -> Progress {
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
    /// Current root `agent_response` step being streamed across `ACTIVE`/`DONE` `text_delta` chunks.
    step_index: Option<u64>,
    step_text: String,
    last_text: String,
    failure: Option<String>,
    turns: u32,
    tokens: u64,
}

impl Agy {
    fn push_step_delta(&mut self, s: &serde_json::Value) {
        let idx = s["step_index"].as_u64();
        if self.step_index != idx {
            self.step_index = idx;
            self.step_text.clear();
        }
        if let Some(delta) = s["text_delta"].as_str() {
            self.step_text.push_str(delta);
        }
    }

    fn parse(&mut self, v: &serde_json::Value) -> Option<Line> {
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
                    ("agent_response", "ACTIVE") if root => {
                        self.push_step_delta(s);
                        None
                    }
                    ("agent_response", "DONE") => {
                        let u = &s["usage"];
                        if u.is_object() {
                            self.turns += 1;
                            self.tokens += u["total_tokens"].as_u64().unwrap_or(0) + u["cache_read_tokens"].as_u64().unwrap_or(0);
                        }
                        // agy joins every mid-turn narration into result.response and streams
                        // longer replies in ACTIVE chunks with only "\n" on DONE; keep the final
                        // root agent_response step so summaries contain only the closing message.
                        if root {
                            self.push_step_delta(s);
                            if !self.step_text.trim().is_empty() {
                                self.last_text = std::mem::take(&mut self.step_text);
                            } else {
                                self.step_text.clear();
                            }
                            self.step_index = None;
                        }
                        None
                    }
                    ("tool", "ACTIVE") if root => {
                        let name = s["tool_name"].as_str().unwrap_or("tool");
                        let p = &s["tool_info"]["parameters"];
                        Some(match name {
                            n if agent_catalog::is_edit_tool("agy", n) => {
                                let what = p["toolSummary"]
                                    .as_str()
                                    .or(p["Path"].as_str())
                                    .map(str::trim)
                                    .filter(|s| !s.is_empty())
                                    .unwrap_or(name);
                                Line::Edited(what.to_string())
                            }
                            "run_command" => {
                                let what = p["CommandLine"]
                                    .as_str()
                                    .map(strip_shell)
                                    .or(p["toolSummary"].as_str())
                                    .map(str::trim)
                                    .filter(|s| !s.is_empty())
                                    .unwrap_or(name);
                                Line::Ran(what.to_string())
                            }
                            _ => {
                                let what = p["toolSummary"].as_str().map(str::trim).filter(|s| !s.is_empty()).unwrap_or(name);
                                Line::Ran(what.to_string())
                            }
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
                if r["structured_output"].is_object() {
                    self.last_text = r["structured_output"].to_string();
                } else if self.last_text.trim().is_empty() {
                    self.last_text = r["response"].as_str().unwrap_or_default().to_string();
                }
                if r["status"] != "SUCCESS" {
                    let why = r["error"].as_str().filter(|e| !e.is_empty()).unwrap_or("no error given");
                    self.failure = Some(format!("agy ended with {}: {why}", r["status"].as_str().unwrap_or("no status")));
                }
                let trimmed = self.last_text.trim();
                (!trimmed.is_empty()).then(|| Line::Said(trimmed.to_string()))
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
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<Line> {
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
                if !top {
                    return None;
                }
                let mut line = None;
                for block in m["content"].as_array().into_iter().flatten() {
                    match block["type"].as_str() {
                        Some("tool_use") => {
                            let name = block["name"].as_str().unwrap_or("tool");
                            let input = &block["input"];
                            let parsed = match name {
                                "StructuredOutput" => {
                                    self.last_text = input.to_string();
                                    Line::Said(self.last_text.clone())
                                }
                                n if agent_catalog::is_edit_tool("claude", n) => {
                                    let target = input["file_path"]
                                        .as_str()
                                        .map(str::trim)
                                        .filter(|s| !s.is_empty())
                                        .unwrap_or(name);
                                    Line::Edited(target.to_string())
                                }
                                "Bash" | "PowerShell" => {
                                    let cmd = input["command"]
                                        .as_str()
                                        .map(strip_shell)
                                        .map(str::trim)
                                        .filter(|s| !s.is_empty())
                                        .unwrap_or(name);
                                    Line::Ran(cmd.to_string())
                                }
                                _ => Line::Ran(name.to_string()),
                            };
                            line.get_or_insert(parsed);
                        }
                        Some("text") => {
                            let t = block["text"].as_str().unwrap_or_default();
                            self.last_text = t.to_string();
                            let trimmed = t.trim();
                            if !trimmed.is_empty() {
                                line = Some(Line::Said(trimmed.to_string()));
                            }
                        }
                        _ => {}
                    }
                }
                line
            }
            "result" => {
                self.final_turns = v["num_turns"].as_u64().map(|n| n as u32).filter(|&n| n > 0);
                self.final_tokens = Some(claude_tokens(&v["usage"])).filter(|&n| n > 0);
                if v["structured_output"].is_object() {
                    self.last_text = v["structured_output"].to_string();
                } else if let Some(r) = v["result"].as_str() {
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
    fn parse(&mut self, ty: &str, v: &serde_json::Value) -> Option<Line> {
        let item = &v["item"];
        match (ty, item["type"].as_str().unwrap_or_default()) {
            ("thread.started", _) => {
                self.thread = v["thread_id"].as_str().map(String::from);
                self.poll();
                None
            }
            ("item.started", "command_execution") => {
                let cmd = strip_shell(item["command"].as_str().unwrap_or_default()).trim();
                (!cmd.is_empty()).then(|| Line::Ran(cmd.to_string()))
            }
            ("item.completed", "file_change") => {
                let paths: Vec<&str> = item["changes"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|c| c["path"].as_str())
                    .filter(|p| !p.is_empty())
                    .collect();
                let label = if paths.is_empty() {
                    format!("Edited {} file(s)", item["changes"].as_array().map_or(1, Vec::len))
                } else {
                    paths.join(", ")
                };
                Some(Line::Edited(label))
            }
            ("item.completed", "agent_message") => {
                let text = item["text"].as_str().unwrap_or_default();
                self.last_text = text.to_string();
                let trimmed = text.trim();
                (!trimmed.is_empty()).then(|| Line::Said(trimmed.to_string()))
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

/// Strip a shell launcher (`powershell.exe -Command`, `pwsh -Command`, `cmd /C`, `bash -lc`, …)
/// so `Line::Ran` holds the inner command rather than the wrapper.
fn strip_shell(cmd: &str) -> &str {
    let mut rest = cmd.trim();
    let Some(program) = next_token(&mut rest) else {
        return cmd;
    };
    let name = program.rsplit(['\\', '/']).next().unwrap_or(program).to_ascii_lowercase();
    if !matches!(name.trim_end_matches(".exe"), "powershell" | "pwsh" | "cmd" | "bash" | "sh" | "zsh") {
        return cmd;
    }
    while let Some(flag) = next_token(&mut rest) {
        match flag.to_ascii_lowercase().as_str() {
            "-noprofile" | "-noninteractive" | "-nologo" | "/d" | "/s" | "/q" => continue,
            "-executionpolicy" | "-ep" => {
                if next_token(&mut rest).is_none() {
                    return cmd;
                }
            }
            "-command" | "-c" | "-lc" | "/c" => {
                let inner = rest.trim();
                if inner.len() >= 2 {
                    let b = inner.as_bytes();
                    if (b[0] == b'"' || b[0] == b'\'') && b[0] == b[inner.len() - 1] {
                        return &inner[1..inner.len() - 1];
                    }
                }
                return inner;
            }
            _ => break,
        }
    }
    cmd
}

fn next_token<'a>(s: &mut &'a str) -> Option<&'a str> {
    let input = s.trim_start();
    let first = input.chars().next()?;
    if first == '"' || first == '\'' {
        let rest = &input[1..];
        let end = rest.find(first)?;
        *s = &rest[end + 1..];
        Some(&rest[..end])
    } else {
        let end = input.find(char::is_whitespace).unwrap_or(input.len());
        *s = &input[end..];
        Some(&input[..end])
    }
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
    fn structured_results_replace_narration_only_for_the_root_agent() {
        let mut claude = Stream::Claude(Claude::default());
        claude.parse(r#"{"type":"assistant","message":{"content":[{"type":"text","text":"Checking"}]}}"#);
        let tool = r#"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"StructuredOutput","input":{"answer":1}}]}}"#;
        assert_eq!(claude.parse(tool), Some(Line::Said(r#"{"answer":1}"#.into())));
        assert_eq!(claude.last_text(), r#"{"answer":1}"#);
        claude.parse(r#"{"type":"assistant","parent_tool_use_id":"sub","message":{"content":[{"type":"tool_use","name":"StructuredOutput","input":{"answer":2}}]}}"#);
        assert_eq!(claude.last_text(), r#"{"answer":1}"#);
        claude.parse(r#"{"type":"result","result":"prose","structured_output":{"answer":3}}"#);
        assert_eq!(claude.last_text(), r#"{"answer":3}"#);

        let mut agy = Stream::Agy(Agy::default());
        agy.parse(r#"{"event":"init","conversation_id":"root"}"#);
        agy.parse(r#"{"event":"step_update","step_update":{"conversation_id":"root","step_type":"agent_response","state":"DONE","text_delta":"Checking"}}"#);
        agy.parse(r#"{"event":"result","result":{"conversation_id":"sub","status":"SUCCESS","structured_output":{"answer":2}}}"#);
        assert_eq!(agy.last_text(), "Checking");
        let result = r#"{"event":"result","result":{"conversation_id":"root","status":"SUCCESS","response":"prose","structured_output":{"answer":3}}}"#;
        assert_eq!(agy.parse(result), Some(Line::Said(r#"{"answer":3}"#.into())));
        assert_eq!(agy.last_text(), r#"{"answer":3}"#);
    }

    #[test]
    fn claude_stream_gives_typed_lines_session_and_final_usage() {
        let mut s = Stream::Claude(Claude::default());
        let long = "Checking the CASC index reader in crates/wowsim-core/src/casc.rs so we can map every file key cleanly.\nNext I will run the parser unit tests and inspect any remaining mismatches.";
        assert!(long.len() > 120);
        let text_event = serde_json::json!({
            "type": "assistant",
            "session_id": "S1",
            "parent_tool_use_id": null,
            "message": {
                "id": "m1",
                "model": "claude-x",
                "usage": {"input_tokens": 10, "output_tokens": 5},
                "content": [{"type": "text", "text": long}]
            }
        })
        .to_string();
        let lines = [
            r#"{"type":"system","subtype":"init","session_id":"S1","model":"claude-x"}"#,
            &text_event,
            r#"{"type":"assistant","parent_tool_use_id":null,"message":{"id":"m2","usage":{"input_tokens":20,"output_tokens":5},"content":[{"type":"tool_use","name":"Bash","input":{"command":"\"C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe\" -NoProfile -Command 'wc-dev verify --suite orch'"}}]}}"#,
            r#"{"type":"assistant","parent_tool_use_id":null,"message":{"id":"m3","usage":{"input_tokens":25,"output_tokens":5},"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"crates/wc-orch/src/agent.rs"}}]}}"#,
            r#"{"type":"assistant","parent_tool_use_id":null,"message":{"id":"m4","usage":{"input_tokens":30,"output_tokens":5},"content":[{"type":"tool_use","name":"Bash"}]}}"#,
            r#"{"type":"assistant","parent_tool_use_id":"toolu_parent","message":{"id":"m5","usage":{"input_tokens":10,"output_tokens":5},"content":[{"type":"text","text":"subagent words"},{"type":"tool_use","name":"Bash","input":{"command":"git status"}}]}}"#,
            r#"{"type":"result","session_id":"S1","num_turns":4,"usage":{"input_tokens":120,"output_tokens":20},"result":"Done."}"#,
        ];
        let got: Vec<Option<Line>> = lines.iter().map(|l| s.parse(l)).collect();
        assert_eq!(got[0], None);
        assert_eq!(got[1], Some(Line::Said(long.into())), "Said keeps the full multi-line message unclipped");
        assert_eq!(got[2], Some(Line::Ran("wc-dev verify --suite orch".into())));
        assert_eq!(got[3], Some(Line::Edited("crates/wc-orch/src/agent.rs".into())));
        assert_eq!(got[4], Some(Line::Ran("Bash".into())));
        assert_eq!(got[5], None, "subagent blocks are not shown under the parent job");
        assert_eq!(got[6], None);
        assert_eq!(s.session().as_deref(), Some("S1"));
        assert_eq!(s.usage(), (4, 140));
        assert_eq!(s.last_text(), "Done.");
    }

    #[test]
    fn codex_stream_gives_typed_commands_edits_and_messages() {
        let mut s = Stream::Codex(Codex::default());
        assert_eq!(s.parse(r#"{"type":"thread.started","thread_id":"T-none-such"}"#), None);
        assert_eq!(
            s.parse(r#"{"type":"item.started","item":{"type":"command_execution","command":"bash -lc 'git status'"}}"#),
            Some(Line::Ran("git status".into()))
        );
        assert_eq!(
            s.parse(r#"{"type":"item.started","item":{"type":"command_execution","command":"\"C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe\" -Command \"wc-dev lint\""}}"#),
            Some(Line::Ran("wc-dev lint".into()))
        );
        assert_eq!(
            s.parse(r#"{"type":"item.completed","item":{"type":"file_change","changes":[{"path":"src/a.rs"},{"path":"src/b.rs"}]}}"#),
            Some(Line::Edited("src/a.rs, src/b.rs".into()))
        );
        assert_eq!(
            s.parse(r#"{"type":"item.completed","item":{"type":"file_change","changes":[{},{"kind":"update"}]}}"#),
            Some(Line::Edited("Edited 2 file(s)".into()))
        );
        let msg = "All done\nFull explanation that runs well past one hundred and twenty characters so we prove the parser never clips Said lines prematurely.";
        let ev = serde_json::json!({"type": "item.completed", "item": {"type": "agent_message", "text": msg}}).to_string();
        assert_eq!(s.parse(&ev), Some(Line::Said(msg.into())));
        s.parse(r#"{"type":"turn.completed","usage":{"input_tokens":100,"output_tokens":7}}"#);
        assert_eq!(s.session().as_deref(), Some("T-none-such"));
        assert_eq!(s.usage(), (1, 107));
        assert_eq!(s.last_text(), msg);
    }

    /// Shapes recorded from agy 1.5.x (src/agent/engine/agy/*.jsonl).
    #[test]
    fn agy_stream_gives_typed_lines_root_filter_all_usage_and_failures() {
        let mut s = Stream::Agy(Agy::default());
        let lines = [
            r#"{"event":"init","conversation_id":"T","init":{"model":"gemini-4-neon-high"}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":0,"state":"DONE","step_type":"agent_response","text_delta":"Running lint...","usage":{"input_tokens":100,"output_tokens":10,"cache_read_tokens":0,"total_tokens":110}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":2,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"powershell.exe -NoProfile -Command \"wc-dev lint\""}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"SUB","step_index":1,"state":"ACTIVE","step_type":"tool","tool_name":"grep_search","tool_info":{"parameters":{"toolSummary":"private"}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":3,"state":"ACTIVE","step_type":"tool","tool_name":"edit_file","tool_info":{"parameters":{"toolSummary":"Editing worker.rs"}}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":4,"state":"ACTIVE","step_type":"agent_response","text_delta":"Done: lint "}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":4,"state":"ACTIVE","step_type":"agent_response","text_delta":"passes\nmore"}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"T","step_index":4,"state":"DONE","step_type":"agent_response","text_delta":"\n","usage":{"input_tokens":4991,"output_tokens":115,"cache_read_tokens":0,"total_tokens":5106}}}"#,
            r#"{"event":"step_update","step_update":{"conversation_id":"SUB","step_index":2,"state":"DONE","step_type":"agent_response","text_delta":"subagent private","usage":{"total_tokens":2252,"cache_read_tokens":2934}}}"#,
            r#"{"event":"result","result":{"conversation_id":"T","status":"SUCCESS","response":"Running lint...\nDone: lint passes\nmore\n"}}"#,
        ];
        let got: Vec<Option<Line>> = lines.iter().map(|l| s.parse(l)).collect();
        assert_eq!(got[2], Some(Line::Ran("wc-dev lint".into())));
        assert_eq!(got[3], None, "a subagent's steps are not shown");
        assert_eq!(got[4], Some(Line::Edited("Editing worker.rs".into())));
        assert_eq!(got[7], None, "result owns agy's Said so agent_response never duplicates it");
        assert_eq!(got[8], None, "subagent text is not shown, though its usage counts");
        assert_eq!(got[9], Some(Line::Said("Done: lint passes\nmore".into())));
        assert_eq!(s.last_text().trim(), "Done: lint passes\nmore", "streamed ACTIVE+DONE final step replaces earlier narration");
        assert_eq!(s.session().as_deref(), Some("T"));
        assert_eq!(s.usage(), (3, 110 + 5106 + 2252 + 2934));
        assert_eq!(s.progress(None).model.as_deref(), Some("gemini-4-neon-high"));
        assert_eq!(s.failure(), None);

        let mut s = Stream::Agy(Agy::default());
        s.parse(r#"{"event":"init","conversation_id":"T"}"#);
        s.parse(r#"{"event":"result","result":{"conversation_id":"T","status":"RESOURCE_EXHAUSTED","error":"Individual quota reached"}}"#);
        assert_eq!(s.failure().as_deref(), Some("agy ended with RESOURCE_EXHAUSTED: Individual quota reached"));
    }

    #[test]
    fn strip_shell_unwraps_windows_and_unix_shells() {
        assert_eq!(
            strip_shell(r#""C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -Command "git status --short""#),
            "git status --short"
        );
        assert_eq!(
            strip_shell(r#""C:\WINDOWS\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -Command 'cargo test'"#),
            "cargo test"
        );
        assert_eq!(strip_shell(r#"powershell.exe -Command git diff"#), "git diff");
        assert_eq!(strip_shell(r#""C:\Program Files\PowerShell\7\pwsh.exe" -Command "wc-dev lint""#), "wc-dev lint");
        assert_eq!(strip_shell("cmd /C dir"), "dir");
        assert_eq!(strip_shell("bash -lc 'rg foo'"), "rg foo");
        assert_eq!(strip_shell("wc-dev lint"), "wc-dev lint");
        assert_eq!(strip_shell("powershell.exe -File build.ps1"), "powershell.exe -File build.ps1");
    }

    /// Spends a little of the real CLI's quota: `wc-dev verify --suite orch -- real_agy --ignored`.
    #[test]
    #[ignore]
    fn real_agy_answers_and_resumes() {
        let dir = std::env::temp_dir().join(format!("wc-orch-agy-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let ask = |prompt: &str, resume: Option<&str>| {
            let req = Request {
                worker: "agy",
                model: None,
                effort: None,
                dir: &dir,
                prompt,
                output_schema: None,
                resume,
                attachments: &[],
                outputs_dir: None,
                path_first: None,
                temp_dir: None,
                last_message: &dir.join("last-message.txt"),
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

    #[test]
    fn commands_enforce_only_requested_schemas_on_fresh_and_resumed_turns() {
        let dir = tempfile::tempdir().unwrap();
        let schema = r#"{"type":"object"}"#;
        for worker in ["codex", "claude", "agy"] {
            for resume in [None, Some("session")] {
                let last_message = dir.path().join(format!("{worker}-{}.txt", resume.is_some()));
                let path = output_schema_path(&last_message);
                let req = Request {
                    worker, resume, dir: dir.path(), prompt: "hi", last_message: &last_message,
                    output_schema: None, model: None, effort: None, attachments: &[],
                    outputs_dir: None, path_first: None, temp_dir: None,
                };
                let plain = build_command(&req).unwrap();
                assert!(!plain.get_args().any(|a| a == "--output-schema" || a == "--json-schema"));
                assert!(!path.exists());

                let cmd = build_command(&Request { output_schema: Some(schema), ..req }).unwrap();
                let args = cmd.get_args().collect::<Vec<_>>();
                if worker == "codex" {
                    assert_eq!(args[3] == "resume", resume.is_some());
                    assert!(args.windows(2).any(|a| a[0] == "--output-schema" && a[1] == path));
                    assert_eq!(fs::read_to_string(path).unwrap(), schema);
                } else {
                    assert!(args.windows(2).any(|a| a[0] == "--json-schema" && a[1] == schema));
                    assert!(!path.exists());
                }
            }
        }
    }

    #[test]
    fn build_command_gives_each_agent_its_model_and_effort() {
        let dir = Path::new(r"S:\wc-pool\slot-1");
        let args = |worker: &str, model: Option<&str>, effort: Option<&str>| -> Vec<String> {
            let req = Request {
                worker,
                model,
                effort,
                dir,
                prompt: "hi",
                output_schema: None,
                resume: None,
                attachments: &[],
                outputs_dir: None,
                path_first: None,
                temp_dir: None,
                last_message: Path::new("last.txt"),
            };
            build_command(&req).unwrap().get_args().map(|a| a.to_string_lossy().into_owned()).collect()
        };
        let after = |args: &[String], flag: &str| args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone());

        let codex = args("codex", Some("gpt-6.3-astra"), Some("high"));
        assert_eq!(after(&codex, "-m").as_deref(), Some("gpt-6.3-astra"));
        assert_eq!(after(&codex, "-c").as_deref(), Some("model_reasoning_effort=high"));
        assert_eq!(after(&args("codex", None, None), "-c"), None);

        let claude = args("claude", Some("opus"), Some("low"));
        assert_eq!((after(&claude, "--model").as_deref(), after(&claude, "--effort").as_deref()), (Some("opus"), Some("low")));
        assert_eq!(after(&args("claude", None, None), "--effort").as_deref(), Some("medium"));

        let agy = args("agy", Some("gemini-4-neon"), Some("low"));
        assert_eq!(after(&agy, "--model").as_deref(), Some("gemini-4-neon-low"));
        assert!(!agy.iter().any(|a| a == "--effort"));
        assert_eq!(after(&args("agy", None, Some("low")), "--model").as_deref(), Some("gemini-4-neon-low"));
    }

    #[test]
    fn build_command_wires_attachments_for_each_agent() {
        let dir = Path::new(r"S:\wc-pool\slot-1");
        let last = Path::new(r"S:\wc-orch\jobs\j1.last-message.txt");
        let imgs = [
            PathBuf::from(r"S:\wc-orch\attachments\c1\01-a.png"),
            PathBuf::from(r"S:\wc-orch\attachments\c1\02-b.jpg"),
        ];
        let out_dir = Path::new(r"S:\wc-orch\outputs\c1\j1");
        let build = |worker: &str, resume: Option<&str>, attachments: &[PathBuf], outputs_dir: Option<&Path>| -> Command {
            let req = Request {
                worker,
                model: None,
                effort: None,
                dir,
                prompt: "hi",
                output_schema: None,
                resume,
                attachments,
                outputs_dir,
                path_first: None,
                temp_dir: None,
                last_message: last,
            };
            build_command(&req).unwrap()
        };
        let args = |worker: &str, resume: Option<&str>, attachments: &[PathBuf], outputs_dir: Option<&Path>| -> Vec<String> {
            build(worker, resume, attachments, outputs_dir).get_args().map(|a| a.to_string_lossy().into_owned()).collect()
        };

        // Codex gets --image for every file, before --json, on both fresh and resumed turns.
        let codex = args("codex", None, &imgs, Some(out_dir));
        let json_pos = codex.iter().position(|a| a == "--json").unwrap();
        assert_eq!(&codex[3..json_pos], ["--image", r"S:\wc-orch\attachments\c1\01-a.png", "--image", r"S:\wc-orch\attachments\c1\02-b.jpg"]);
        assert_eq!(codex.last().map(String::as_str), Some("-"));

        let codex_resume = args("codex", Some("sess-1"), &imgs[..1], Some(out_dir));
        let r_json = codex_resume.iter().position(|a| a == "--json").unwrap();
        assert_eq!(&codex_resume[3..r_json], ["resume", "--image", r"S:\wc-orch\attachments\c1\01-a.png"]);
        assert_eq!(&codex_resume[codex_resume.len() - 2..], ["sess-1", "-"]);

        // Claude gets deduplicated --add-dir for attachments and outputs.
        let claude = args("claude", None, &imgs, Some(out_dir));
        let claude_dirs: Vec<&str> = claude
            .windows(2)
            .filter_map(|w| (w[0] == "--add-dir").then_some(w[1].as_str()))
            .collect();
        assert_eq!(claude_dirs, vec![r"S:\wc-orch\attachments\c1", r"S:\wc-orch\outputs\c1\j1"]);
        assert!(!args("claude", None, &[], None).contains(&"--add-dir".to_string()));

        // Agy keeps req.dir as the first --add-dir and appends attachments and outputs dirs.
        let agy = args("agy", None, &imgs, Some(out_dir));
        let add_dirs: Vec<&str> = agy
            .windows(2)
            .filter_map(|w| (w[0] == "--add-dir").then_some(w[1].as_str()))
            .collect();
        assert_eq!(add_dirs, vec![r"S:\wc-pool\slot-1", r"S:\wc-orch\attachments\c1", r"S:\wc-orch\outputs\c1\j1"]);

        // Every agent receives WC_ORCH_OUTPUTS in its environment when outputs_dir is set.
        for worker in ["codex", "claude", "agy"] {
            let cmd = build(worker, None, &[], Some(out_dir));
            let env_val = cmd
                .get_envs()
                .find_map(|(k, v)| (k == crate::store::OUTPUTS_ENV).then(|| v.unwrap().to_string_lossy().into_owned()));
            assert_eq!(env_val.as_deref(), Some(r"S:\wc-orch\outputs\c1\j1"), "{worker}");
        }
    }
}
