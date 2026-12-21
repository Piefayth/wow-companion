//! Agent CLIs selected per conversation by `agent_cli_<conversation>` in settings.toml.
//! Each run records its engine and the conversation snapshot offered to that process.
//! A completed stream proposes a cursor for the turn owner to accept. Thinking uses
//! fresh state. Optional engines have a persistent workspace per slot, a temporary
//! one for thinking, and a linked executable for hooks across restarts.

use std::{
    fs, io,
    path::{Path, PathBuf},
    process::Command,
    sync::Mutex,
};

use serde_json::Value;
use wow_companion_settings::Settings;

use super::{Progress, Session, Spoken};
use crate::{
    conversation::{Catalog, Conversation, Mode, selection},
    runs::{Ending, Followed, Output, Phase, Run},
    turn::{ROUND_ENV, draft},
};

mod say;
mod claude;
const DEFAULT: &dyn Engine = &claude::Claude;

fn append(buf: &mut String, text: &str) {
    use crate::stream::DETAIL;
    if text.len() >= DETAIL { buf.clear(); }
    buf.push_str(&text[text.ceil_char_boundary(text.len().saturating_sub(DETAIL))..]);
    buf.drain(..buf.ceil_char_boundary(buf.len().saturating_sub(DETAIL)));
}

mod agy;
mod codex;
const ENGINES: &[&dyn Engine] = &[&agy::Agy, &codex::Codex];

/// An agent CLI the companion can run a conversation on.
pub(super) trait Engine: Sync {
    fn catalog(&self) -> &'static Catalog;
    fn name(&self) -> &'static str { self.catalog().cli }
    /// What it does differently from `claude -p`, in a line for the log.
    fn differences(&self) -> &'static str;
    /// Whether it compacts a conversation when asked (the message is then COMPACT).
    fn compacts(&self) -> bool;
    fn resume(&self, slot: &str, _mode: Mode) -> io::Result<Conversation> {
        Conversation::load(self.name(), slot)
    }
    /// The process for one round, and what goes on its stdin.
    fn start(&self, turn: &mut Turn) -> io::Result<(Command, String)>;
    /// Replay one round on the thread it was asked to resume.
    fn stream(&self) -> Box<dyn Reader>;
    fn reader(&self, resumed: Option<&str>) -> Round {
        Round { stream: self.stream(), engine: self.name(), resumed: resumed.map(str::to_owned) }
    }
    /// `engine-hook <name> <args>`: what its runs call back into the companion for.
    fn hook(&self, args: &[String]) -> io::Result<()> {
        Err(io::Error::other(format!("no {} engine hook {args:?}", self.name())))
    }
    /// Keep the stream suitable for replay in the conversation's thinking log.
    fn thinking_log(&self, stream: String) -> String { stream }
}

/// One round as an engine is asked to start it.
pub(super) struct Turn<'a> {
    pub(super) slot: &'a str,
    /// the model asked for; None for the engine's own default
    pub(super) model: Option<&'a str>,
    pub(super) effort: Option<&'a str>,
    /// Resume ID and prompt stamps proposed for this round.
    pub(super) state: &'a mut Conversation,
    /// the rules: agent/rules.md, or agent/think.md for a thinking time
    pub(super) rules: &'a Path,
    /// the rest of the system prompt (agent.rs `appended_prompt`)
    pub(super) appended: &'a Path,
    /// the request as the conversation is told it (COMPACT alone for a compaction)
    pub(super) message: &'a str,
    /// a thinking time, not the conversation's own turn
    pub(super) thinking: bool,
    /// Only live conversation turns can pick up follow-ups and publish drafts.
    pub(super) launch: Option<&'a str>,
    pub(super) source: &'a Path,
    /// the model calls it may make before it ends out of steps
    pub(super) turns: &'a str,
    /// the round's own folder, for what the engine writes to run
    pub(super) folder: &'a Path,
    /// The executable for this round's hooks and strip reader.
    pub(super) exe: &'a Path,
    pub(super) mode: Mode,
}

impl Turn<'_> {
    fn round(&self, model: &str) -> String {
        format!("{} {model}", if self.thinking { "thinking" } else { "turn" })
    }

    fn servers(&self, round: &str) -> Value {
        let mut env = serde_json::json!({
            (wow_companion_settings::AGENT_SLOT):self.slot,
            (ROUND_ENV):round,
            (wow_companion_settings::SOURCE_EXE):self.source,
            "LOCALAPPDATA":std::env::var_os("LOCALAPPDATA").map(PathBuf::from)
        });
        if let Some(id) = self.launch {
            env[draft::LAUNCH] = id.into();
        }
        let mut map = serde_json::Map::new();
        map.insert(
            crate::mcp::SERVER.into(),
            serde_json::json!({"command":self.exe,"args":["mcp"],"env":env}),
        );
        if self.mode >= Mode::Dev {
            map.insert(
                crate::mcp::DEV_SERVER.into(),
                serde_json::json!({"command":self.exe,"args":["mcp","--dev"],"env":env}),
            );
        }
        Value::Object(map)
    }
}

/// Only provider error fields carry quota evidence. Diagnostic prose may
/// contain arbitrary numbers, including job IDs and token counts.
fn quota(error: &Value) -> bool {
    ["api_error_status", "error_code", "code", "status", "statusCode", "httpStatusCode"]
        .iter().any(|&key| error[key] == 429 || matches!(error[key].as_str(), Some("429" | "RESOURCE_EXHAUSTED")))
        || error["codexErrorInfo"] == "usageLimitExceeded"
        || error["codexErrorInfo"]["httpConnectionFailed"]["httpStatusCode"] == 429
}

fn failure(message: String, error: &Value, stderr: &str) -> io::Error {
    let exceeded = quota(error) || stderr.lines().any(|line| {
        let line = line.trim();
        serde_json::from_str(line.strip_prefix("AGY_ERROR:").unwrap_or(line))
            .is_ok_and(|detail| quota(&detail))
    });
    io::Error::new(if exceeded { io::ErrorKind::QuotaExceeded } else { io::ErrorKind::Other }, message)
}

#[test]
fn structured_quota_stops_each_provider_even_without_stderr() {
    for (name, event) in [
        ("claude", r#"{"type":"result","is_error":true,"api_error_status":429}"#),
        ("agy", r#"{"event":"result","result":{"status":"RESOURCE_EXHAUSTED"}}"#),
        ("agy", r#"{"event":"result","result":{"status":"ERROR","error_code":429}}"#),
        ("codex", r#"{"type":"turn/completed","turn":{"status":"failed","error":{"code":429}}}"#),
    ] {
        let mut reader = engine(name).unwrap().reader(None);
        let mut warned = false;
        reader.stream.line(event, &mut |p| warned |= matches!(p, Progress::Problem { quota: true }));
        assert!(warned, "{name}");
        assert_eq!(reader.end(Ending::default(), "").err().unwrap().kind(), io::ErrorKind::QuotaExceeded, "{name}");
    }
}

/// Reads one round's stream, line by line as it is written.
pub(super) trait Reader {
    fn line(&mut self, line: &str, progress: &mut dyn FnMut(Progress));
    /// The round is over (its process gone, every line read): its answer, or why none.
    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended>;
}

/// Every terminal response must identify the conversation before a reply,
/// turn limit or compacted prompt can advance it.
pub(super) struct Round {
    stream: Box<dyn Reader>,
    engine: &'static str,
    resumed: Option<String>,
}

impl Round {
    fn end(self, ending: Ending, stderr: &str) -> io::Result<Ended> {
        let result = self.stream.end(ending, stderr)?;
        let (Ended::Answered { thread, .. } | Ended::OutOfSteps { thread, .. }) = &result;
        if thread.is_empty() || thread.trim() != thread {
            return Err(io::Error::other(format!("{} omitted a valid conversation id", self.engine)));
        }
        if self.resumed.as_ref().is_some_and(|expected| expected != thread) {
            return Err(io::Error::other(format!("{} answered in conversation {thread:?}, not the one it was asked to go on ({:?})", self.engine, self.resumed)));
        }
        Ok(result)
    }
}

pub(super) enum Ended {
    /// the schema'd answer (`say`, `steps`...)
    Answered { thread: String, answer: Value, context: Option<(u64, u64)> },
    /// the step limit ended it first: the work so far stands, the conversation can go on
    OutOfSteps { thread: String, context: Option<(u64, u64)> },
}

pub(super) struct Answer {
    pub(super) spoken: Spoken,
    pub(super) thread: String,
    pub(super) context: Option<(u64, u64)>,
}

fn read_stream(
    mut reader: Round,
    panel: Option<(draft::PanelStore, draft::Source)>,
    follow: impl FnOnce(&mut dyn FnMut(Output)) -> io::Result<Followed>,
    end: impl FnOnce(Round, Ending) -> io::Result<Ended>,
    mut progress: impl FnMut(Progress),
) -> io::Result<Option<Answer>> {
    let Followed::Ended(ending) = follow(&mut |event| match event {
        Output::Poll => progress(Progress::Poll),
        Output::Line(line) => {
            reader.stream.line(line, &mut progress);
            progress(Progress::Record);
        }
        Output::Flush => progress(Progress::Flush),
    })? else { return Ok(None) };
    let (spoken, thread, context) = match end(reader, ending)? {
        Ended::Answered { answer, thread, context } => {
            (super::spoken(&answer, panel)?, thread, context)
        }
        Ended::OutOfSteps { thread, context } => (
            Spoken { followups: None, say: String::new(), steps: Default::default(), look: false, fresh: false, out_of_steps: true },
            thread, context,
        ),
    };
    // the turn's last panel into the sender queue ahead of its reply, so the
    // reply's write carries it (draft::carry)
    draft::carry();
    Ok(Some(Answer { spoken, thread, context }))
}

/// Capture the entire choice once, including for continuations after a takeover.
struct Chosen {
    engine: &'static dyn Engine,
    model: Option<String>,
    effort: Option<String>,
}

pub(crate) fn selected(slot: &str) -> io::Result<&'static str> {
    Ok(chosen_in(&Settings::read()?, slot, "")?.engine.name())
}

pub(super) fn compacts(name: &str) -> bool {
    engine(name).is_ok_and(|e| e.compacts())
}

fn chosen(session: &Session, settings: &Settings) -> io::Result<Chosen> {
    let chosen = chosen_in(settings, &session.slot, &session.model)?;
    if chosen.engine.name() == DEFAULT.name() { return Ok(chosen); }
    // Announce an optional engine's differences once per companion process.
    static SAID: Mutex<Vec<&str>> = Mutex::new(Vec::new());
    let mut said = SAID.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if !said.contains(&chosen.engine.name()) {
        said.push(chosen.engine.name());
        println!("agent CLI {}: {}", chosen.engine.name(), chosen.engine.differences());
    }
    Ok(chosen)
}

fn chosen_in(settings: &Settings, slot: &str, fallback: &str) -> io::Result<Chosen> {
    let saved = selection(settings, wow_companion_voice::Slot::named(slot));
    let engine = engine(saved.cli)?;
    let model = saved.model_or(fallback).map(str::to_owned);
    let effort = saved.effort.map(str::to_owned);
    Ok(Chosen { engine, model, effort })
}

fn engines() -> impl Iterator<Item = &'static dyn Engine> {
    std::iter::once(DEFAULT).chain(ENGINES.iter().copied())
}

fn engine(name: &str) -> io::Result<&'static dyn Engine> {
    engines().find(|engine| engine.name() == name).ok_or_else(|| {
        let known: Vec<&str> = engines().map(Engine::name).collect();
        io::Error::other(format!("there is no agent CLI {name:?}: the names are {}", known.join(", ")))
    })
}

/// `engine-hook <engine> <args>`.
pub(crate) fn hook(name: &str, args: &[String]) -> io::Result<()> {
    engine(name)?.hook(args)
}

/// Optional engines use a separate workspace.
fn namespace(name: &str) -> Option<&str> {
    (name != DEFAULT.name()).then_some(name)
}

impl Session {
    /// Start a conversation turn, including an explicit compaction.
    pub fn start(&mut self, job: u64, round: u32, said: &str, context: Option<String>) -> io::Result<Run> {
        let file = Settings::read()?;
        self.start_round(job, round, None, said, context, chosen(self, &file)?, &file)
    }

    /// Start a fresh thinking thread before the conversation's turn.
    pub fn start_thinking(&mut self, job: u64, said: &str, then: &str) -> io::Result<Run> {
        let file = Settings::read()?;
        self.start_round(job, 0, Some(then), said, None, chosen(self, &file)?, &file)
    }

    /// A thinking handoff and every continuation inherit the recorded choice,
    /// including when a different companion finishes the request.
    pub(crate) fn continue_round(&mut self, previous: &Run, said: &str, context: Option<String>) -> io::Result<Run> {
        let choice = Chosen { engine: engine(&previous.engine)?, model: previous.model.clone(), effort: previous.effort.clone() };
        self.start_round(previous.job, previous.round + 1, None, said, context, choice, &Settings::read()?)
    }

    fn start_round(&mut self, job: u64, round: u32, then: Option<&str>, said: &str, context: Option<String>, chosen: Chosen, file: &Settings) -> io::Result<Run> {
        let thinking = then.is_some();
        let name = chosen.engine.name();
        if !thinking && said == crate::jobs::COMPACT && !chosen.engine.compacts() {
            return Err(io::Error::other(format!("{name} cannot compact a conversation: start it over instead")));
        }
        let mode = Mode::for_slot(file, &self.slot);
        let (mut state, rules, message) = if thinking {
            (Conversation::default(), "think.md", said.to_owned())
        } else {
            let mut state = if self.slot == super::SCRATCH_SLOT { Conversation::default() }
                else { chosen.engine.resume(&self.slot, mode)? };
            let message = self.message(said, context, name, mode, &mut state)?;
            (state, "rules.md", message)
        };
        let appended = super::appended_prompt(file, self, mode, &mut state.notes)?;
        let rules = wow_companion_settings::home().join("agent").join(rules);
        let runs = match &self.command { Some(work) => work.dir.clone(), None => crate::runs::folder(job)? };
        let made_runs = !runs.exists();
        let started = (|| {
            fs::create_dir_all(&runs)?;
            let folder = match namespace(name) {
                Some(_) if thinking || self.slot == super::SCRATCH_SLOT => runs.join(format!("workspace-{round}")),
                Some(engine) => slot_folder(engine, &self.slot)?,
                None => runs.clone(),
            };
            let exe = if namespace(name).is_some() {
                fs::create_dir_all(&folder)?;
                own_exe(&folder, job, round)?
            } else {
                std::env::current_exe()?
            };
            let owner = crate::ledger::with_owner(&self.slot, job, Ok)?;
            let launch = match owner {
                crate::ledger::RunOwner::Request(attempt) => Some(draft::launch(&self.slot, job, attempt)),
                crate::ledger::RunOwner::Command => None,
            };
            // MCP clients may filter the child environment. Linked executables
            // need the source path to locate this installation.
            let source = std::env::var_os(wow_companion_settings::SOURCE_EXE).map(PathBuf::from)
                .map_or_else(std::env::current_exe, Ok)?;
            let launch = launch.as_deref().filter(|_| !thinking);
            let (mut command, stdin) = chosen.engine.start(&mut Turn {
                slot: &self.slot,
                model: if thinking {
                    let wire = wow_companion_voice::Slot::named(&self.slot);
                    let model = if self.thinking.is_empty() { file.get(&format!("think_{wire}")) } else { Some(self.thinking.as_str()) };
                    model.or(chosen.model.as_deref())
                } else { chosen.model.as_deref() },
                effort: chosen.effort.as_deref(),
                state: &mut state,
                rules: &rules,
                appended: &appended,
                message: &message,
                thinking,
                launch,
                source: &source,
                turns: super::TURNS,
                folder: &folder,
                exe: &exe,
                mode,
            })?;
            command.env(wow_companion_settings::AGENT_SLOT, &self.slot);
            command.env_remove(draft::LAUNCH);
            if let Some(launch) = launch { command.env(draft::LAUNCH, launch); }
            if namespace(name).is_some() { command.env(wow_companion_settings::SOURCE_EXE, source); }
            let phase = match then {
                Some(said) => Phase::Thinking { then: said.to_owned() },
                None => Phase::Turn(state),
            };
            crate::runs::start(runs.clone(), owner, job, &self.slot, round, name, chosen.model, chosen.effort, phase, command, &stdin)
        })();
        if started.is_err() && made_runs { let _ = fs::remove_dir_all(&runs); }
        started
    }
}

/// Whether `a` and `b` already refer to the same binary build (same size and mtime).
fn same_binary(a: &Path, b: &Path) -> bool {
    let (Ok(ma), Ok(mb)) = (fs::metadata(a), fs::metadata(b)) else { return false };
    ma.len() == mb.len() && ma.modified().ok() == mb.modified().ok()
}

/// Link or copy `files` into `bin`, skipping entries that already match the current build.
fn sync_bin(bin: &Path, files: &[PathBuf]) -> io::Result<()> {
    fs::create_dir_all(bin)?;
    for file in files {
        let Some(name) = file.file_name() else { continue };
        let to = bin.join(name);
        if same_binary(file, &to) {
            continue;
        }
        let _ = fs::remove_file(&to);
        if fs::hard_link(file, &to).is_err() {
            fs::copy(file, &to)?;
        }
    }
    Ok(())
}

/// The companion's exe and the DLLs beside it, linked into `folder\bin\` (copied where
/// a link cannot be made, another volume): the round's own copy for its hooks. Skips
/// rewriting unchanged binaries, and falls back to a per-round `bin-<job>-<round>` if
/// a prior hook still holds an older binary open on Windows.
fn own_exe(folder: &Path, job: u64, round: u32) -> io::Result<PathBuf> {
    let exe = std::env::current_exe()?;
    let beside = exe.parent().map(|dir| fs::read_dir(dir).into_iter().flatten().flatten().map(|entry| entry.path()).collect::<Vec<_>>());
    let dlls = beside.unwrap_or_default().into_iter().filter(|path| path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("dll")));
    let files: Vec<PathBuf> = std::iter::once(exe.clone()).chain(dlls).collect();
    let bin = folder.join("bin");
    let chosen = if sync_bin(&bin, &files).is_ok() {
        bin
    } else {
        let alt = folder.join(format!("bin-{job}-{round}"));
        sync_bin(&alt, &files)?;
        alt
    };
    Ok(chosen.join(exe.file_name().unwrap_or_default()))
}

/// Persistent per-engine, per-conversation folder for non-thinking turns: an engine that
/// persists its workspace/CWD across resumed turns breaks `run_command` if the round
/// folder is deleted after round 0, and including the engine name prevents collisions
/// when a slot switches engines.
fn slot_folder(engine: &str, slot: &str) -> io::Result<PathBuf> {
    let key = wow_companion_voice::Slot::named(slot);
    Ok(wow_companion_settings::made_dir()?.join("engines").join(format!("slot-{engine}-{key}")))
}

/// Replay and validate without publishing the proposed thread or prompt stamps.
pub(super) fn complete(run: &Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Answer>> {
    let engine = engine(&run.engine)?;
    let resumed = match &run.phase {
        Phase::Thinking { .. } => None,
        Phase::Turn(state) => state.thread.as_deref(),
    };
    let panel = run.attempt().map(|attempt| {
        let source = draft::Source::Turn { job: run.job, attempt, at: Some((run.round, u32::MAX)) };
        draft::panel_store(&run.slot).map(|store| (store, source))
    }).transpose()?;
    let answer = read_stream(
        engine.reader(resumed), panel,
        |line| crate::runs::follow(run, leave, line),
        |reader, ending| reader.end(ending, &crate::runs::complaints(run)),
        progress,
    )?;
    if answer.is_some() && matches!(run.phase, Phase::Thinking { .. }) && let Ok(stream) = crate::runs::transcript(run) {
        super::append_thinking_log(&run.slot, run.job, namespace(engine.name()), &engine.thinking_log(stream));
    }
    Ok(answer)
}

impl Session {
    pub fn forget_on(&mut self, name: &str) -> io::Result<()> {
        match fs::remove_file(Conversation::path(name, &self.slot)?) {
            Err(err) if err.kind() != io::ErrorKind::NotFound => return Err(err),
            _ => {}
        }
        self.seen = None;
        self.offered = None;
        self.context = None;
        if let Some(engine) = namespace(name) {
            match fs::remove_dir_all(slot_folder(engine, &self.slot)?) {
                Err(err) if err.kind() != io::ErrorKind::NotFound => return Err(err),
                _ => {}
            }
        }
        Ok(())
    }
}

/// The run's memory limit, when its tree reached it (src/runs.rs, Contained):
/// first in any error, being the likeliest cause of the rest.
pub(super) fn memory_limit(ending: crate::runs::Ending) -> Option<String> {
    (ending.refused > 0).then(|| format!("memory limit: {} allocations refused (src/runs.rs: EACH_GB a process, TOTAL_GB the run)", ending.refused))
}

/// Why a round ended without a result, using the exit status, stderr and unread output.
pub(super) fn no_result(name: &str, ending: crate::runs::Ending, complaints: &str, unread: &[String]) -> String {
    let mut why: Vec<String> = memory_limit(ending).into_iter().collect();
    let said = why.len();
    why.push(match ending.exit {
        // an NTSTATUS (a crash, or killed) reads in hex, as Windows prints it
        Some(code) if code >= 0xC000_0000 => format!("it exited with 0x{code:08X}"),
        Some(code) => format!("it exited with {code}"),
        None => "its exit code could not be read".to_string(),
    });
    let complaints = complaints.trim();
    if !complaints.is_empty() {
        why.push(format!("stderr: {}", tail(complaints)));
    }
    if !unread.is_empty() {
        why.push(format!("output that was not JSON: {}", tail(&unread.join("\n"))));
    }
    if why.len() == said + 1 {
        why.push("nothing on stderr".to_string());
    }
    format!("{name} gave no result: {}", why.join("; "))
}

/// The last 600 characters of `text`, where its newest words are.
pub(super) fn tail(text: &str) -> String {
    let count = text.chars().count();
    if count <= 600 { text.to_string() } else { format!("...{}", text.chars().skip(count - 600).collect::<String>()) }
}

#[cfg(test)]
mod tests {
    use super::{Mode, Session};

    pub(super) const PANEL_FIRST: &str = r#"{"panel":{"sections":[{"kind":"compare","items":["npc:11735"],"metrics":["level"]}"#;
    pub(super) const PANEL_REST: &str = r#",{"kind":"actions","buttons":[{"label":"Look","to":"item:8170"}]}]},"say":"Ready","steps":[]}"#;

    pub(super) fn assert_panel_streaming(engine: &dyn super::Engine, events: Vec<serde_json::Value>) {
        use super::{Followed, Output, Progress, read_stream};
        let text = format!("{PANEL_FIRST}{PANEL_REST}");
        let answer: serde_json::Value = serde_json::from_str(&text).unwrap();
        let mut prefix = answer["panel"].clone();
        prefix["sections"].as_array_mut().unwrap().pop();
        let (one, two) = (prefix, answer["panel"].clone());
        let mut panels = Vec::new();
        let mut chat = String::new();
        let reply = read_stream(engine.reader(Some("t")), None, |emit| {
            for event in events { emit(Output::Line(&event.to_string())); }
            Ok(Followed::Ended(Default::default()))
        }, |reader, ending| reader.end(ending, ""), |p| match p {
            Progress::Panel(page) => panels.push((page, chat.clone())),
            Progress::Draft(s, _) => chat = s.into(),
            _ => {}
        }).unwrap().unwrap().spoken;
        assert_eq!(panels[0], (one, String::new()));
        assert_eq!(panels[1].0, two);
        assert!(panels[2..].iter().all(|(page, _)| *page == two));
        assert_eq!(chat, "Ready");
        assert_eq!(reply.say, chat);
        assert!(reply.steps.preview().unwrap().is_none(), "the panel is the slot's value, not a message");
    }

    #[test]
    fn default_engine_streams_sections_before_say_and_commits_the_same_page() {
        use serde_json::{Value, json};
        let answer: Value = serde_json::from_str(&format!("{PANEL_FIRST}{PANEL_REST}")).unwrap();
        let claude = |s| json!({"type":"stream_event","event":{"type":"content_block_delta","index":0,
            "delta":{"type":"input_json_delta","partial_json":s}}});
        assert_panel_streaming(super::DEFAULT, vec![
            json!({"type":"stream_event","event":{"type":"content_block_start","index":0,
                "content_block":{"type":"tool_use","name":"StructuredOutput"}}}),
            claude(PANEL_FIRST), claude(PANEL_REST),
            json!({"type":"result","session_id":"t","structured_output":answer}),
        ]);
    }

    #[test]
    fn refused_final_panel_preserves_the_reply_and_reaches_the_next_request() {
        use super::{Ended, Followed, read_stream};
        use crate::{message::Line, turn::draft::{PanelStore, Source}, wire};
        use serde_json::json;
        let dir = crate::stream::fixtures();
        let store = || PanelStore::in_dir(&dir.0, "l1").unwrap();
        let page = |n| json!({"to":"item:1","title":"x".repeat(n)});
        let job = 7;
        let room = wire::PANEL - wire::panel("l1", wire::UINT, wire::UINT, job, job, &page(0)).unwrap().1.len();
        let finish = |round, n| {
            let source = Source::Turn { job, attempt: 1, at: Some((round, u32::MAX)) };
            let answer = json!({"say":"Ready","steps":[{"kind":"chat","text":"Hello"}],"panel":page(n)});
            read_stream(super::DEFAULT.reader(Some("t")), Some((store(), source)),
                |_| Ok(Followed::Ended(Default::default())),
                |_, _| Ok(Ended::Answered { thread: "t".into(), answer, context: None }), |_| {}).unwrap().unwrap()
        };
        assert_eq!(finish(0, room).spoken.steps.preview().unwrap().unwrap(), r#"{ { kind = "chat", text = "Hello" } }"#);
        let before = store().latest().unwrap();
        assert_eq!(before.body, page(room));
        let answer = finish(1, room + 1);
        assert_eq!(answer.thread, "t");
        assert_eq!(before, store().latest().unwrap());
        let mut book = crate::ledger::Book::default();
        let line = book.number(Line::new("l1", "claude", &answer.spoken.say));
        let reply = book.reply(line, answer.spoken.steps).unwrap();

        let lua = mlua::Lua::new();
        lua.load(r#"
            local function noop() end
            function CreateFrame() return {RegisterEvent=noop, SetScript=noop} end
            time, date = os.time, os.date
            local events = {}
            WowCompanionAgentDB = {}
            C_AddOns = {GetNumAddOns=function() return 0 end}
            handlers = {}
            WC = {Style={PANEL_PAD=0}, Chords={}, Row={}, Saved=noop, Kept=function() return {} end,
                RowOwner=noop, RowCross=noop, ChildFrame=CreateFrame, Problem=error,
                Link={Handle=function(k,f) handlers[k]=f end, Question=noop, Current=function() return "l1" end},
                Module=function() return {On=function(_,k,f) events[k]=f end} end,
                Send=function(k,...) if events[k] then events[k](...) end end}
            WC.Chat = {Line=function(text) delivered=text end}
        "#).exec().unwrap();
        for file in [
            "WowCompanion_Panels/Panel", "WowCompanion_Agent/AgentStore", "WowCompanion_Agent/Sandbox",
            "WowCompanion_Agent/Steps", "WowCompanion_Agent/Export",
        ] {
            let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("addon/{file}.lua"));
            lua.load(path.as_path()).exec().unwrap();
        }
        lua.load(format!("reply = {}; act = {}", reply.line.msg().lua(), reply.act.unwrap().lua())).exec().unwrap();
        let export: String = lua.load(r#"
            assert(reply.text == "Ready")
            handlers.act(act)
            assert(delivered == "Hello")
            return WowCompanion_ExportText("steps run")
        "#).eval().unwrap();
        let mut session = Session::resumed_slot("l1");
        session.command = Some(crate::runs::Workspace { id: job, dir: dir.0.clone() });
        let prompt = session.message("next", Some(export), super::DEFAULT.name(), Mode::Player, &mut Default::default()).unwrap();
        assert!(prompt.contains("steps run"));
        let context = std::fs::read_to_string(session.file("character", "txt").unwrap()).unwrap();
        assert!(context.contains(&format!("panel: panel exceeds {} wire bytes", wire::PANEL)), "{context}");
    }

    #[test]
    fn a_turn_s_end_carries_its_last_panel_before_its_reply_is_queued() {
        // review F1: the reply is queued once `complete` returns, so the turn's last
        // panel is in the sender queue ahead of it only if it was carried by then
        use super::{Followed, Output, read_stream};
        use crate::turn::draft;
        use serde_json::{Value, json};
        static HELD: std::sync::Mutex<Vec<u64>> = std::sync::Mutex::new(Vec::new());
        let dir = crate::stream::fixtures();
        draft::carrier(dir.0.clone(), |_, _, rev, _| HELD.lock().unwrap().push(rev)).unwrap();
        let answer: Value = serde_json::from_str(&format!("{PANEL_FIRST}{PANEL_REST}")).unwrap();
        let source = draft::Source::Turn { job: 7, attempt: 1, at: Some((0, u32::MAX)) };
        read_stream(super::DEFAULT.reader(Some("t")), Some((draft::PanelStore::in_dir(&dir.0, "l1").unwrap(), source)), |emit| {
            emit(Output::Line(&json!({"type":"result","session_id":"t","structured_output":answer}).to_string()));
            Ok(Followed::Ended(Default::default()))
        }, |reader, ending| reader.end(ending, ""), |_| {}).unwrap().unwrap();
        let written = draft::PanelStore::in_dir(&dir.0, "l1").unwrap().latest().unwrap();
        assert_eq!(written.body, answer["panel"]);
        assert_eq!(*HELD.lock().unwrap(), [written.rev], "the answer's panel was not carried before the turn ended");
    }

    /// What `claude` was started with, as the stand-in below saw it: one JSON object a run.
    const STAND_IN: &str = r#"
const fs = require('fs');
let stdin = '';
process.stdin.on('data', d => stdin += d).on('end', () => {
  const argv = process.argv.slice(2);
  const after = flag => { const at = argv.indexOf(flag); return at < 0 ? null : argv[at + 1]; };
  const env = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (/^(WOW_COMPANION|CLAUDE|ENABLE_TOOL|ANTHROPIC)/i.test(k)) env[k] = v;
  }
  const appended = after('--append-system-prompt-file');
  process.stdout.write(JSON.stringify({ argv, settings: fs.readFileSync(after('--settings'), 'utf8'), cwd: process.cwd(), env, stdin,
    appended: appended && fs.readFileSync(appended, 'utf8') }) + '\n');
});
"#;

    /// The child: three runs of the default engine in a companion folder of its own, a
    /// stand-in `claude` on PATH; each run's record printed between markers.
    #[test]
    #[ignore = "run by the_default_slot_matches_its_pinned_launch, in a process of its own"]
    fn default_runs_recorded() {
        if std::env::var_os(OWN).is_none() {
            return;
        }
        let dir = wow_companion_settings::made_dir().unwrap();
        // another conversation on another engine changes nothing of these
        let others: String = super::ENGINES.iter().enumerate().map(|(i, engine)| format!("agent_cli_c{} = \"{}\"\n", i + 1, engine.name())).collect();
        std::fs::write(dir.join("settings.toml"), others).unwrap();
        super::Conversation {
            thread: Some("T-quick".into()),
            rules_seen: Some(std::time::SystemTime::now()),
            ..Default::default()
        }.save("claude", "quick").unwrap();
        let context = "-- WowCompanion context, 2026-12-01 10:00:00\n== character ==\nDruid 22\n== bags ==\na".to_string();
        let mut records = Vec::new();
        let mut record = |run: crate::runs::Run| {
            crate::runs::follow(&run, || false, |_| {}).unwrap();
            records.push(crate::runs::transcript(&run).unwrap());
            crate::runs::finished(run.job);
        };
        let mut main = Session::resumed_slot("");
        main.setup = "SETUP".into();
        record(main.start(11, 0, "<player>hello</player>", Some(context.clone())).unwrap());
        let mut quick = Session::resumed_slot("quick");
        quick.setup = "SETUP".into();
        record(quick.start(12, 1, "<companion>carry on</companion>", Some(context)).unwrap());
        let mut thinking = Session::resumed_slot("r1");
        thinking.setup = "SETUP".into();
        thinking.thinking = "sonnet".into();
        record(thinking.start_thinking(13, "<companion>a scan</companion>", "continue").unwrap());
        println!("<<<PIN\n{}PIN>>>", records.concat());
    }

    /// Every string in `value` with this run's own paths named, so the record is the same
    /// on any machine.
    fn named(value: &mut serde_json::Value, paths: &[(&str, &str)]) {
        match value {
            serde_json::Value::String(text) => {
                for (path, name) in paths {
                    *text = text.replace(path, name).replace(&path.replace('\\', "\\\\"), name);
                }
            }
            serde_json::Value::Array(items) => items.iter_mut().for_each(|item| named(item, paths)),
            serde_json::Value::Object(fields) => fields.values_mut().for_each(|item| named(item, paths)),
            _ => {}
        }
    }

    /// A companion of its own for a test: its folder, its home of the companion's files
    /// (no player's data, whichever checkout runs this), and `bin`, first on PATH with node.
    pub(super) struct Own {
        pub(super) root: std::path::PathBuf,
        pub(super) local: std::path::PathBuf,
        pub(super) home: std::path::PathBuf,
        pub(super) bin: std::path::PathBuf,
    }

    /// Runs the ignored test `test` of this binary as a child in a companion of its own,
    /// `files` written into its `bin` first (stand-ins for the CLIs); what it printed.
    pub(super) fn in_own_companion(test: &str, files: &[(&str, &str)]) -> (std::process::Output, Own) {
        let node = wow_companion_settings::platform::find_program("node").expect("node on PATH");
        let root = std::env::temp_dir().join(format!("wc-own-{}-{}", test.rsplit("::").next().unwrap(), std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let own = Own { local: root.join("local"), home: root.join("home"), bin: root.join("bin"), root };
        std::fs::create_dir_all(&own.bin).unwrap();
        // a stand-in's batch file runs node by its full path: on the release's machine the PATH is
        // too long for cmd.exe to find a bare `node` ("'node' is not recognized")
        for (name, text) in files {
            let text = text.strip_prefix("@node ").map_or_else(|| text.to_string(), |rest| format!("@\"{}\" {rest}", node.display()));
            std::fs::write(own.bin.join(name), text).unwrap();
        }
        std::fs::create_dir_all(&own.local).unwrap();
        std::fs::create_dir_all(own.home.join("addon").join("WowCompanion")).unwrap();
        std::fs::create_dir_all(own.home.join("agent")).unwrap();
        // the agent's rules of the checkout this test was built from, never of whatever
        // folder holds the test's exe (a target dir outside the checkout found an old copy)
        for topic in std::fs::read_dir(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("agent")).unwrap() {
            let topic = topic.unwrap();
            std::fs::copy(topic.path(), own.home.join("agent").join(topic.file_name())).unwrap();
        }
        // a CUDA test binary also needs the toolkit's DLLs
        let cuda = std::env::var_os("CUDA_PATH").map(|dir| std::path::PathBuf::from(dir).join("bin"));
        let exe = std::env::current_exe().unwrap();
        let target = exe.ancestors().nth(3).unwrap().to_path_buf(); // target\<profile>\deps\<exe>
        // The stand-ins first (each folder is searched in PATH's order, so they answer before any
        // real CLI), then the PATH this test was given, where its DLLs are found (on the release's
        // machine one lives outside the build: without the PATH, 0xc0000135), less the build folders
        // that hold no DLL (dozens of CMake folders made a PATH too long for cmd.exe to find node).
        // Compared as text, one separator, one case, no \\?\ prefix: cargo's entries mix / and \.
        let text = |path: &std::path::Path| path.to_string_lossy().replace('/', "\\").trim_start_matches(r"\\?\").to_lowercase();
        let inside = text(&target) + "\\";
        let dll = |dir: &std::path::Path| std::fs::read_dir(dir).map(|mut list| list.any(|e| e.map(|e| e.path().extension().is_some_and(|x| x.eq_ignore_ascii_case("dll"))).unwrap_or(false))).unwrap_or(false);
        let given: Vec<std::path::PathBuf> = std::env::var_os("PATH")
            .map(|p| std::env::split_paths(&p).filter(|dir| !text(dir).starts_with(&inside) || dll(dir)).collect())
            .unwrap_or_default();
        let path = std::env::join_paths([own.bin.clone(), node.parent().unwrap().to_path_buf()].into_iter().chain(cuda).chain(given)).unwrap();
        let mut child = std::process::Command::new(std::env::current_exe().unwrap());
        child.args(["--exact", test, "--ignored", "--nocapture", "--test-threads", "1"]);
        for (key, _) in std::env::vars_os() {
            let key = key.to_string_lossy().to_string();
            if ["WOW_COMPANION", "CLAUDE", "ENABLE_TOOL", "ANTHROPIC"].iter().any(|start| key.to_ascii_uppercase().starts_with(start)) {
                child.env_remove(&key);
            }
        }
        child.env(wow_companion_settings::SOURCE_EXE, own.home.join("wow-companion.exe"));
        child.env("USERPROFILE", &own.root).env("HOME", &own.root);
        let out = child.env(OWN, "1").env("LOCALAPPDATA", &own.local).env("PATH", &path).output().unwrap();
        // a child that never ran says nothing at all: its exit code is the only word (the release's
        // machine, 2026-12-09: three of these tests failed there with empty output)
        assert!(!out.stdout.is_empty() || !out.stderr.is_empty(), "the child {test} said nothing: {}; its PATH {:?}, the folders left out {:?}", out.status, path,
            std::env::var_os("PATH").map(|p| std::env::split_paths(&p).filter(|dir| !std::env::split_paths(&path).any(|kept| &kept == dir)).collect::<Vec<_>>()));
        (out, own)
    }

    /// Set on a child `in_own_companion` runs: the ignored test does its work only then.
    pub(super) const OWN: &str = "WC_OWN_COMPANION";

    #[test]
    fn concurrent_scratch_commands_own_separate_files() {
        let first = Session::command(super::super::SCRATCH_SLOT).unwrap();
        let second = Session::command(super::super::SCRATCH_SLOT).unwrap();
        let a = first.file("prompt", "txt").unwrap();
        let b = second.file("prompt", "txt").unwrap();
        assert_ne!(a, b);
        std::fs::write(&a, "a").unwrap();
        std::fs::write(&b, "b").unwrap();
        drop(first);
        assert!(!a.exists());
        assert_eq!(std::fs::read_to_string(b).unwrap(), "b");
    }

    #[test]
    fn live_and_reflect_cannot_use_the_same_saved_thread() {
        let open = || crate::conversation::Conversation::lock_file("test-slot-owner").unwrap();
        let live = open();
        live.try_lock().unwrap();
        let reflect = open();
        assert!(reflect.try_lock().is_err());
        drop(live);
        reflect.try_lock().unwrap();
    }

    fn check_pickup(test: &str, marker: &str) {
        let (out, own) = in_own_companion(test, &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success() && String::from_utf8_lossy(&out.stdout).contains(marker),
            "{}\n{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }

    #[cfg(windows)]
    #[test]
    fn simultaneous_pickups_join_the_live_leader_once() {
        check_pickup("agent::engine::tests::pickup_owner", "joined once");
    }

    #[test]
    #[ignore = "private companion and ledger only"]
    fn pickup_owner() {
        if std::env::var_os(OWN).is_none() { return }
        use crate::{jobs::Sender, ledger, message::{Line, State}, turn::{ROUND_ENV, draft}};
        open_pickups();
        let submit = |words| ledger::submit(ledger::Submission::Automatic, "r1", Sender::Player, words).unwrap();
        let lead = submit("start");
        ledger::begin("r1").unwrap().unwrap();
        let [renew, release] = [false, true].map(|release| crate::wire::ask(
            crate::wire::Ask::Lease { owner: "test".into(), release }, "test", 30, Some(("r1", lead, 1))).unwrap());
        let settings = wow_companion_settings::made_dir().unwrap().join("settings.toml");
        for mode in ["live", "dev", "player", "live"] {
            std::fs::write(&settings, format!("mode_r1 = \"{mode}\"\n")).unwrap();
            assert_eq!(crate::strip::authorized(&renew), mode == "live");
            assert!(crate::strip::authorized(&release));
        }
        let first = submit("change one");
        let ticket = submit("change two");
        let tool = || std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "agent::engine::tests::pickup_tool", "--ignored", "--nocapture"])
            .env(wow_companion_settings::AGENT_SLOT, "r1").env(draft::LAUNCH, draft::launch("r1", lead, 1))
            .env(ROUND_ENV, "turn fixture")
            .stdout(std::process::Stdio::piped()).spawn().unwrap();
        let tools = [tool(), tool()];
        let outputs = tools.map(|tool| {
            let out = tool.wait_with_output().unwrap();
            assert!(out.status.success());
            String::from_utf8(out.stdout).unwrap()
        });
        assert_eq!(outputs.iter().filter(|text| text.lines().any(|line| line == "RECEIVED")).count(), 1, "{outputs:?}");
        assert_eq!(outputs.iter().filter(|text| text.contains("change one") && text.contains("change two")).count(), 1);
        assert!(!String::from_utf8(tool().wait_with_output().unwrap().stdout).unwrap().contains("RECEIVED"));
        assert_eq!(ledger::running_mail().1[0].int_of("through"), Some(3));
        assert_eq!(ledger::position("r1", lead, 1), Some(3));
        assert_eq!(ledger::position("r1", lead, 2), None);
        assert_eq!(ledger::position("r2", lead, 1), None);
        let late = submit("too late");
        for id in [first, ticket] { assert_eq!(ledger::state("r1", id).unwrap(), State::Queued); }
        let receipt = outputs.iter().find_map(|text| text.split_once("set \"followups\" to \""))
            .and_then(|(_, rest)| rest.split('"').next()).unwrap();
        assert_eq!(receipt, format!("{lead}:1:{ticket}"));
        ledger::accept_fixture(Line::new("r1", "claude", "combined"), lead, Some(receipt)).unwrap().unwrap();
        for id in [lead, first, ticket] { assert_eq!(ledger::state("r1", id).unwrap(), State::Answered); }
        assert_eq!(ledger::state("r1", late).unwrap(), State::Queued);
        assert!(!crate::strip::authorized(&renew));
        assert!(!crate::strip::authorized(&release));
        assert!(matches!(ledger::begin("r1").unwrap(), Some(ledger::Work::Launch { lead, .. }) if lead == late));
        println!("joined once");
    }

    #[test]
    #[ignore = "pickup hook in the isolated companion"]
    fn pickup_tool() {
        if std::env::var_os(OWN).is_none() { return }
        if let Some((ticket, _)) = crate::turn::followups::notice() {
            let _ = crate::turn::followups::command(&ticket.to_string());
        }
    }

    #[test]
    fn mcp_picks_up_only_the_ticketed_prefix() {
        check_pickup("agent::engine::tests::mcp_pickup_owner", "prefix delivered");
    }

    #[test]
    #[ignore = "ledger owner for the stdio pickup client"]
    fn mcp_pickup_owner() {
        if std::env::var_os(OWN).is_none() { return }
        use crate::{jobs::Sender, ledger, message::{Line, State}, turn::{ROUND_ENV, draft}};
        use std::{io::Write, process::{Command, Stdio}};
        use serde_json::{Value, json};

        open_pickups();
        let submit = |words| ledger::submit(ledger::Submission::Automatic, "", Sender::Player, words).unwrap();
        let lead = submit("start");
        ledger::begin("").unwrap().unwrap();
        let ticket = submit("add \"this\"\nline");
        let later = submit("later");
        let mut child = Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "agent::engine::tests::pickup_stdio", "--ignored", "--quiet", "--nocapture"])
            .env(wow_companion_settings::AGENT_SLOT, "").env(draft::LAUNCH, draft::launch("", lead, 1))
            .env(ROUND_ENV, "turn test")
            .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap();
        for (id, key) in [999, ticket, ticket].into_iter().enumerate() {
            let request = json!({"jsonrpc":"2.0","id":id,"method":"tools/call",
                "params":{"name":"pickup_followups","arguments":{"ticket":key.to_string()}}});
            writeln!(child.stdin.as_mut().unwrap(), "{request}").unwrap();
        }
        let out = child.wait_with_output().unwrap();
        assert!(out.status.success());
        let stdout = String::from_utf8(out.stdout).unwrap();
        let replies: Vec<Value> = stdout.lines().filter(|line| line.starts_with('{'))
            .map(|line| serde_json::from_str(line).unwrap()).collect();
        assert_eq!(replies.len(), 3, "{stdout}");
        for (id, reply) in replies.iter().enumerate() {
            assert_eq!(reply["jsonrpc"], "2.0");
            assert_eq!(reply["id"], id);
            assert_eq!(reply["result"]["isError"], id != 1, "{reply}");
        }
        let text = replies[1]["result"]["content"][0]["text"].as_str().unwrap();
        assert!(text.contains("add \"this\"\nline") && !text.contains("later") && text.ends_with("RECEIVED\n"));
        let receipt = format!("{lead}:1:{ticket}");
        assert!(text.contains(&format!("\"{receipt}\"")));
        let saved = ledger::on_disk().unwrap();
        assert_eq!(saved.mail().1[0].int_of("through"), Some(2));
        for id in [ticket, later] { assert!(saved.jobs().contains(&(id, String::new(), State::Queued))); }
        let answer = ledger::accept_fixture(Line::new("", "claude", "combined"), lead, Some(&receipt)).unwrap().unwrap();
        assert_eq!(answer.line.through, Some(2));
        assert_eq!(ledger::state("", ticket), Some(State::Answered));
        assert_eq!(ledger::state("", later), Some(State::Queued));
        println!("prefix delivered");
    }

    #[test]
    #[ignore = "stdio client of the isolated ledger owner"]
    fn pickup_stdio() {
        if std::env::var_os(OWN).is_some() { crate::mcp::serve().unwrap(); }
    }

    #[cfg(windows)]
    #[test]
    fn pickup_survives_the_step_limit_with_and_without_restart() {
        // The stand-in carries the issued receipt in its thread ID so only
        // resuming the same conversation can return it.
        let cli = r#"
const resume = process.argv.indexOf('--resume');
if (resume < 0) {
    const output = require('child_process').execFileSync(process.env.WOW_COMPANION_EXE,
        ['--exact', 'agent::engine::tests::pickup_tool', '--ignored', '--nocapture'], {encoding:'utf8'});
    const pickup = output.match(/set "followups" to "([^"]+)"/);
    require('assert').ok(output.includes('also this'));
    console.log(JSON.stringify({type:'result', subtype:'error_max_turns', session_id:pickup[1]}));
} else {
    const receipt = process.argv[resume+1];
    console.log(JSON.stringify({type:'result', session_id:receipt,
        structured_output:{say:'combined', steps:[], followups:receipt}}));
}
"#;
        let files = [("cli.js", cli), ("claude.cmd", "@node \"%~dp0cli.js\" %*\r\n")];
        let (out, own) = in_own_companion("agent::engine::tests::pickup_continuation", &files);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}\n{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }

    fn open_pickups() {
        use crate::{ledger, runs};
        let ui = crate::session::Session { account: None, loads: 0, began: 0, game: None, actions: Default::default(), agent: None };
        let outlet = ledger::Outlet { retire: |_,_,_| {}, changed: || {}, post: |_,_| {}, numbered: |_, _| {} };
        let left: Vec<_> = runs::left().iter().filter_map(runs::Run::request).collect();
        let (errors, _) = ledger::open(&ui, true, &left, &Default::default(), outlet).unwrap();
        assert!(errors.is_empty());
        crate::turn::followups::serve().unwrap();
    }

    fn start_pickup(slot: &str, session: &mut Session) -> crate::runs::Run {
        use crate::{jobs::Sender, ledger};
        let submit = |words| ledger::submit(ledger::Submission::Automatic, slot, Sender::Player, words).unwrap();
        let lead = submit("start");
        ledger::begin(slot).unwrap().unwrap();
        submit("also this");
        session.start(lead, 0, "start", None).unwrap()
    }

    #[test]
    #[ignore = "exits between the pickup and the continuation"]
    fn pickup_before_restart() {
        if std::env::var_os(OWN).is_none() { return }
        open_pickups();
        let mut session = Session::resumed_slot("r2");
        let run = start_pickup("r2", &mut session);
        assert!(session.finish(&run, |_| {}, || false).unwrap().unwrap().out_of_steps);
    }

    #[test]
    #[ignore = "private companion and ledger only"]
    fn pickup_continuation() {
        if std::env::var_os(OWN).is_none() { return }
        use crate::{agent::execution, ledger, message::State};
        let before = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "agent::engine::tests::pickup_before_restart", "--ignored", "--nocapture"])
            .output().unwrap();
        assert!(before.status.success(), "{}", String::from_utf8_lossy(&before.stderr));
        open_pickups();
        for slot in ["r2", "r1"] {
            let mut session = Session::resumed_slot(slot);
            let _live = (slot == "r1").then(|| start_pickup(slot, &mut session));
            let jobs: Vec<_> = ledger::on_disk().unwrap().jobs().iter()
                .filter(|(_, key, _)| key == slot).map(|(id, _, state)| (*id, *state)).collect();
            let &[(lead, State::Running), (ticket, State::Queued)] = jobs.as_slice() else { panic!("{jobs:?}") };
            let delivered = std::cell::Cell::new(0);
            execution::begin(&wow_companion_settings::made_dir().unwrap(), &mut session, |reply| {
                assert_eq!(reply.line.text, "combined");
                assert_eq!(reply.line.job, Some(lead));
                assert_eq!(reply.line.through, Some(2));
                for id in [lead, ticket] { assert_eq!(ledger::state(slot, id), Some(State::Answered)); }
                delivered.set(delivered.get() + 1);
            }).unwrap();
            assert_eq!(delivered.get(), 1);
            assert!(ledger::begin(slot).unwrap().is_none());
        }
    }

    #[cfg(windows)]
    #[test]
    fn a_failed_settings_edit_reports_the_key_and_leaves_the_saved_value_intact() {
        let (out, own) = in_own_companion("agent::engine::tests::refused_setting", &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run with isolated settings by a_failed_settings_edit_reports_the_key_and_leaves_the_saved_value_intact"]
    fn refused_setting() {
        if std::env::var_os(OWN).is_none() { return; }
        let file = wow_companion_settings::made_dir().unwrap().join("settings.toml");
        let saved = "feedback = \"hands-free\"\n";
        let mut session = Session::resumed();
        std::fs::write(&file, "agent_cli_main = [").unwrap();
        assert_eq!(session.start(1, 0, "private", None).err().unwrap().kind(), std::io::ErrorKind::InvalidData);
        std::fs::remove_file(&file).unwrap();
        std::fs::create_dir(&file).unwrap();
        assert!(session.start(1, 0, "private", None).is_err());
        std::fs::remove_dir(&file).unwrap();
        assert_eq!(super::selected("").unwrap(), super::DEFAULT.name());
        std::fs::write(&file, saved).unwrap();
        let refusal = crate::settings_page::set("feedback", "invalid").err().unwrap();
        assert!(refusal.contains("feedback cannot be"));
        assert_eq!(std::fs::read_to_string(file).unwrap(), saved);
    }

    /// Every measurement is printed (shown with `--nocapture`, or on failure) and every
    /// broken cap is listed, so one run says all a change costs.
    #[test]
    fn first_turn_payloads() {
        let (out, own) = in_own_companion(
            "agent::engine::tests::measure_turns",
            &[("claude.cmd", ""), ("agy.cmd", "")],
        );
        std::fs::remove_dir_all(own.root).unwrap();
        print!("{}", String::from_utf8_lossy(&out.stdout));
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run in isolation by first_turn_payloads"]
    fn measure_turns() {
        use serde_json::Value;
        use std::fs;
        use wow_companion_settings::{Settings, home, made_dir};
        assert!(std::env::var_os(OWN).is_some());
        let player = crate::data::dir().unwrap();
        fs::create_dir_all(&player).unwrap();
        for file in ["profile.md", "findings.md", "notes-main.md"] {
            fs::write(player.join(file), "Fixture\n").unwrap();
        }
        let folder = made_dir().unwrap();
        let exe = home().join("wow-companion.exe");
        let tools = crate::mcp::tools();
        assert_eq!(tools["tools"].as_array().unwrap().len(), 18);
        let player_bytes = serde_json::to_vec(&tools["tools"]).unwrap().len();
        let mut broken = Vec::new();
        let settings = Settings::read().unwrap();
        println!("engine mode     part    actual    limit    delta");
        for (name, player, thinking_caps) in [
            ("claude", (22339, 81299), (4153, 63179)),
            ("codex", (22537, 89381), (4351, 71261)),
            ("agy", (22565, 81525), (4379, 63405)),
        ] {
            for (mode, thinking, prompt_extra, tools_extra) in [
                (Mode::Player, false, 0, 0),
                (Mode::Player, true, 0, 0),
                (Mode::Dev, false, 318, 1566),
                (Mode::Live, false, 1532, 2128),
            ] {
                let (prompt_cap, total_cap) = if thinking { thinking_caps } else { player };
                let mut state = super::Conversation::default();
                let mut session = Session::resumed();
                session.setup = "game: Game\nAddOns: AddOns\nsaved variables: Saves\nhelper: Helper".into();
                let message = if thinking {
                    "hello".into()
                } else {
                    session.message("hello", None, name, mode, &mut state).unwrap()
                };
                let rules =
                    home()
                        .join("agent")
                        .join(if thinking { "think.md" } else { "rules.md" });
                let appended =
                    super::super::appended_prompt(&settings, &session, mode, &mut state.notes).unwrap();
                // Normalize temporary paths and checkout line endings.
                for file in [&rules, &appended] {
                    let text = fs::read_to_string(file)
                        .unwrap()
                        .replace("\r\n", "\n")
                        .replace(&home().display().to_string(), "Project")
                        .replace(
                            &crate::data::notes_file("").unwrap().display().to_string(),
                            "player/notes-main.md",
                        )
                        .replace(
                            &session
                                .file("character", "txt")
                                .unwrap()
                                .display()
                                .to_string(),
                            "character.txt",
                        );
                    fs::write(file, text).unwrap();
                }
                let (cmd, stdin) = super::engine(name)
                    .unwrap()
                    .start(&mut super::Turn {
                        slot: "",
                        model: None,
                        effort: None,
                        state: &mut state,
                        rules: &rules,
                        appended: &appended,
                        message: &message,
                        thinking,
                        launch: None,
                        source: &exe,
                        turns: super::super::TURNS,
                        folder: &folder,
                        exe: &exe,
                        mode,
                    })
                    .unwrap();
                let frames: Vec<Value> = stdin
                    .lines()
                    .map(|line| serde_json::from_str(line).unwrap())
                    .collect();
                let first = &frames[0];
                let arg = |key: &str| cmd.get_args().skip_while(|a| *a != key).nth(1).unwrap();
                let (prompt_bytes, schema, has_dev_mcp) = match name {
                    "claude" => {
                        let mcp: Value = serde_json::from_slice(&fs::read(arg("--mcp-config")).unwrap()).unwrap();
                        (
                            fs::read(arg("--system-prompt-file")).unwrap().len()
                                + fs::read(arg("--append-system-prompt-file")).unwrap().len()
                                + frames[1]["message"]["content"].as_str().unwrap().len(),
                            first["request"]["jsonSchema"].clone(),
                            mcp["mcpServers"].get(crate::mcp::DEV_SERVER).is_some(),
                        )
                    }
                    "codex" => (
                        first["thread"]["baseInstructions"].as_str().unwrap().len()
                            + first["turn"]["input"][0]["text"].as_str().unwrap().len(),
                        first["turn"]["outputSchema"].clone(),
                        first["thread"]["config"]["mcp_servers"]
                            .get(crate::mcp::DEV_SERVER)
                            .is_some_and(|s| s.get("enabled") != Some(&Value::Bool(false))),
                    ),
                    "agy" => {
                        let agent_md = fs::read_to_string(folder.join(".agents/agents/wow-companion.md")).unwrap();
                        (
                            first["message"]["content"].as_str().unwrap().len(),
                            serde_json::from_slice(&fs::read(arg("--json-schema")).unwrap()).unwrap(),
                            agent_md.contains(crate::mcp::DEV_SERVER),
                        )
                    }
                    _ => unreachable!(),
                };
                let tools_bytes = player_bytes + if has_dev_mcp {
                    serde_json::to_vec(&crate::mcp::dev::tools(mode)["tools"]).unwrap().len()
                } else { 0 };
                let mode = if thinking { "thinking" } else { mode.name() };
                if has_dev_mcp != (tools_extra > 0) {
                    broken.push(format!("{name} {mode}: dev MCP attached {has_dev_mcp}"));
                }
                assert!(schema.is_object());
                let reply_bytes = serde_json::to_vec(&schema).unwrap().len();
                let total_bytes = prompt_bytes + reply_bytes + tools_bytes;
                for (part, actual, limit) in [
                    ("prompt", prompt_bytes, prompt_cap + prompt_extra),
                    (
                        "schema",
                        reply_bytes,
                        if name == "codex" { 25661 } else { 17777 },
                    ),
                    ("tools", tools_bytes, 41254 + tools_extra),
                    ("total", total_bytes, total_cap + prompt_extra + tools_extra),
                ] {
                    let line = format!(
                        "{name:6} {mode:8} {part:6} {actual:8} {limit:8} {:+8}",
                        actual as isize - limit as isize
                    );
                    println!("{line}");
                    if actual == 0 || actual > limit {
                        broken.push(line);
                    }
                }
            }
        }
        assert!(broken.is_empty(), "broken caps:\n{}", broken.join("\n"));
    }

    #[test]
    fn conversation_mode_gates_orchestration_and_live_edits() {
        let (out, own) = in_own_companion("agent::engine::tests::assemble_gated_requests", &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[cfg(windows)]
    #[test]
    #[ignore = "run by conversation_mode_gates_orchestration_and_live_edits with isolated settings"]
    fn assemble_gated_requests() {
        use super::super::{DEV_LOAD_TOPIC, appended_prompt};
        use std::fs;
        if std::env::var_os(OWN).is_none() { return; }
        let home = wow_companion_settings::home();
        let topics = home.join("agent");
        let topic = fs::read_to_string(topics.join(DEV_LOAD_TOPIC)).unwrap();
        let hidden = |text: &str| {
            let lower = text.to_ascii_lowercase();
            for term in ["dev-load", "dev_load", "hot-load", "hot load", "hotload", "preview.py", "wow_companion_dev"] {
                assert!(!lower.contains(term), "unexpected {term} in {text}");
            }
        };
        // Every topic and reference document supplied to agents in the release.
        let source = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
        for path in crate::install::shipped_files(source) {
            if ["agent/", "docs/", "integrations/"].iter().any(|dir| path.starts_with(dir)) && path != format!("agent/{DEV_LOAD_TOPIC}") {
                hidden(&fs::read_to_string(source.join(&path)).unwrap());
            }
        }
        let mut session = Session::resumed_slot("");
        session.setup = super::super::setup(&home.join("Game/Interface/AddOns"));
        let player = crate::data::dir().unwrap();
        fs::create_dir_all(&player).unwrap();
        fs::write(player.join("dev-profile.md"), "UI preferences").unwrap();
        let rules = std::path::PathBuf::from(std::env::var_os("USERPROFILE").unwrap()).join(".claude");
        fs::create_dir_all(&rules).unwrap();
        for (value, dev, live) in [("", false, false), ("dev", true, false), ("live", true, true), ("player", false, false)] {
            let settings = wow_companion_settings::Settings::update(|settings| {
                settings.set("mode_l1", "live");
                settings.set("mode_main", value);
                Ok(())
            }).unwrap();
            let mode = Mode::for_slot(&settings, "");
            let mut state = super::Conversation { rules_seen: Some(std::time::UNIX_EPOCH), ..Default::default() };
            let request = session.message("hello", None, "claude", mode, &mut state).unwrap();
            assert_eq!(request.contains("agent/code.md"), dev);
            hidden(&request);
            let mut prompt = || fs::read_to_string(appended_prompt(&settings, &session, mode, &mut state.notes).unwrap()).unwrap();
            if value == "dev" {
                assert!(prompt().contains("UI preferences"), "developer profile without home rules");
                fs::write(rules.join("CLAUDE.md"), "Standing instructions").unwrap();
            }
            let appended = prompt();
            for file in ["rules.md", "think.md"] {
                let prompt = format!("{}\n{appended}", fs::read_to_string(topics.join(file)).unwrap());
                for term in ["code.md", "docs/game-code-rules.md", "CONTRIBUTING.md", "this project:", "dev-profile.md", "UI preferences",
                             "wc-orch enqueue", "Never commit to or fast-forward base", "Never run `wc-orch up` or host the stack",
                             "# The player's standing rules for work", "Standing instructions"] {
                    assert_eq!(prompt.contains(term), dev, "{value}: {term}");
                }
                for term in ["player/profile.md", "player/findings.md", "# Your notes", "character.txt", "AddOns:", "saved variables:", "helper:"] {
                    assert!(prompt.contains(term), "{value}: {term}");
                }
                if live {
                    assert_eq!(prompt.matches(&topic).count(), 1);
                } else {
                    hidden(&prompt);
                }
            }
        }
    }

    /// The records the child printed, its paths named.
    fn recorded() -> Vec<serde_json::Value> {
        let files = [("stand-in.js", STAND_IN), ("claude.cmd", "@node \"%~dp0stand-in.js\" %*\r\n")];
        let (out, own) = in_own_companion("agent::engine::tests::default_runs_recorded", &files);
        let text = String::from_utf8_lossy(&out.stdout).to_string();
        let block = text.split("<<<PIN\n").nth(1).and_then(|rest| rest.split("PIN>>>").next()).unwrap_or_else(|| {
            panic!("the child recorded nothing: {text}\n{}", String::from_utf8_lossy(&out.stderr))
        });
        let names = [
            (std::env::current_exe().unwrap().display().to_string(), "<EXE>"),
            (own.local.join("wow-companion").display().to_string(), "<COMPANION>"),
            (own.home.display().to_string(), "<HOME>"),
        ];
        let names: Vec<(&str, &str)> = names.iter().map(|(path, name)| (path.as_str(), *name)).collect();
        let records = block
            .lines()
            .filter(|line| !line.trim().is_empty())
            .map(|line| {
                let mut value: serde_json::Value = serde_json::from_str(line).unwrap();
                let frames = value["stdin"].as_str().unwrap().lines()
                    .map(serde_json::from_str::<serde_json::Value>).collect::<Result<Vec<_>, _>>().unwrap();
                assert_eq!(frames.len(), 2);
                assert_eq!(frames[0], serde_json::json!({"type":"control_request","request_id":"init",
                    "request":{"subtype":"initialize","jsonSchema":crate::agent::schema()}}));
                let user = &frames[1]["message"]["content"];
                assert_eq!(frames[1], serde_json::json!({"type":"user","message":{"role":"user","content":user}}));
                value["stdin"] = user.clone();
                named(&mut value, &names);
                value
            })
            .collect();
        let _ = std::fs::remove_dir_all(&own.root);
        records
    }

    /// Pin the complete launch for Main, resumed Quick and thinking. All three
    /// receive an explicit MCP configuration, even without a draft launch.
    #[cfg(windows)]
    #[test]
    fn the_default_slot_matches_its_pinned_launch() {
        let pinned: serde_json::Value = serde_json::from_str(include_str!("engine/default_runs.json")).unwrap();
        assert_eq!(serde_json::Value::Array(recorded()), pinned);
    }

    /// A conversation is on an engine only when settings.toml names one for it; `claude`
    /// is the default's name, and a name that is no engine is an error, not the default.
    #[test]
    fn a_conversation_is_on_the_engine_its_settings_name() {
        for engine in super::ENGINES {
            let name = engine.name();
            let settings = wow_companion_settings::Settings::parse(&format!(
                "agent_cli_quick = \"{name}\"\nagent_model_quick = \"m\"\nagent_cli_l1 = \"claude\"\nagent_cli_r1 = \"nothing\"\n"
            )).unwrap();
            let on = |slot: &str| super::chosen_in(&settings, slot, "").map(|c| (c.engine.name(), c.model));
            for slot in ["", "l1", "l2"] {
                assert_eq!(on(slot).unwrap(), (super::DEFAULT.name(), Some(crate::conversation::DEFAULT_MODEL.to_owned())));
            }
            assert_eq!(on("quick").unwrap(), (name, Some("m".to_string())));
            assert!(on("r1").unwrap_err().to_string().contains("the names are claude, "));
        }
    }
}
