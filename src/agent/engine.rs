//! Agent CLIs selected per conversation by `agent_cli_<conversation>` in settings.toml.
//! Each run records its engine and the conversation snapshot offered to that process.
//! Finishing a turn publishes its thread and prompt stamps together. Thinking uses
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
use crate::{conversation::Conversation, runs::{Ending, Followed, Output, Phase, Run}};

mod say;
mod claude;
const DEFAULT: &dyn Engine = &claude::Claude;

fn append(buf: &mut String, text: &str) {
    use crate::stream::DETAIL;
    if text.len() >= DETAIL { buf.clear(); }
    buf.push_str(&text[text.ceil_char_boundary(text.len().saturating_sub(DETAIL))..]);
    buf.drain(..buf.ceil_char_boundary(buf.len().saturating_sub(DETAIL)));
}

// Optional engines can be removed with their module and registry entry.
mod agy;
mod codex;
const ENGINES: &[&dyn Engine] = &[&agy::Agy, &codex::Codex];

/// Empty model IDs inherit the engine's default. Efforts are ordered from low to high.
pub(crate) struct Catalog {
    pub cli: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    /// Model ID, compact name and tier marks for models with effort built in.
    pub models: &'static [(&'static str, &'static str, u8)],
    pub efforts: &'static [&'static str],
    pub default_effort: Option<&'static str>,
}

/// An agent CLI the companion can run a conversation on.
pub(super) trait Engine: Sync {
    fn catalog(&self) -> Catalog;
    fn name(&self) -> &'static str { self.catalog().cli }
    /// What it does differently from `claude -p`, in a line for the log.
    fn differences(&self) -> &'static str;
    /// Whether it compacts a conversation when asked (the message is then COMPACT).
    fn compacts(&self) -> bool;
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
}

impl Turn<'_> {
    fn round(&self, model: &str) -> String {
        format!("{} {model}", if self.thinking { "thinking" } else { "turn" })
    }

    fn servers(&self, round: &str) -> Value {
        let mut env = serde_json::json!({
            (wow_companion_settings::AGENT_SLOT):self.slot,
            (super::ROUND_ENV):round,
            (wow_companion_settings::SOURCE_EXE):self.source,
            "LOCALAPPDATA":std::env::var_os("LOCALAPPDATA").map(PathBuf::from)
        });
        if let Some(id) = self.launch { env[super::draft::LAUNCH] = id.into(); }
        serde_json::json!({(crate::mcp::SERVER):{"command":self.exe,"args":["mcp"],"env":env}})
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

struct Answer {
    pub(super) spoken: Spoken,
    pub(super) thread: String,
    pub(super) context: Option<(u64, u64)>,
}

fn read_stream(
    mut reader: Round,
    draft: Option<super::draft::Draft>,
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
            (super::spoken(&answer, draft.and_then(|file| file.final_panel()))?, thread, context)
        }
        Ended::OutOfSteps { thread, context } => (
            Spoken { say: String::new(), inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: true },
            thread, context,
        ),
    };
    Ok(Some(Answer { spoken, thread, context }))
}

/// Capture the entire choice once, including for continuations after a takeover.
struct Chosen {
    engine: &'static dyn Engine,
    model: Option<String>,
    effort: Option<String>,
}

fn chosen(session: &Session) -> io::Result<Chosen> {
    let chosen = chosen_in(&Settings::load(), &session.slot, &session.model)?;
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

/// Raw per-conversation overrides, including custom model IDs from the file.
pub(crate) struct Selection<'a> {
    pub cli: &'a str,
    pub model: Option<&'a str>,
    pub effort: Option<&'a str>,
}

pub(crate) fn selection<'a>(file: &'a Settings, wire: &str) -> Selection<'a> {
    Selection {
        cli: file.get(&format!("agent_cli_{wire}")).unwrap_or(DEFAULT.name()),
        model: file.get(&format!("agent_model_{wire}")),
        effort: file.get(&format!("agent_effort_{wire}")),
    }
}

impl<'a> Selection<'a> {
    pub fn model_or(&self, fallback: &'a str) -> Option<&'a str> {
        let default = if fallback.is_empty() { claude::DEFAULT_MODEL } else { fallback };
        self.model.or((self.cli == DEFAULT.name()).then_some(default))
    }
}

fn chosen_in(settings: &Settings, slot: &str, fallback: &str) -> io::Result<Chosen> {
    let saved = selection(settings, wow_companion_voice::Slot::named(slot));
    let engine = engine(saved.cli)?;
    let model = saved.model_or(fallback).map(str::to_owned);
    let effort = saved.effort.map(str::to_owned);
    Ok(Chosen { engine, model, effort })
}

pub(crate) fn catalogs() -> impl Iterator<Item = Catalog> {
    engines().map(Engine::catalog)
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
        self.start_round(job, round, None, said, context, chosen(self)?)
    }

    /// Start a fresh thinking thread before the conversation's turn.
    pub fn start_thinking(&mut self, job: u64, said: &str, then: &str) -> io::Result<Run> {
        self.start_round(job, 0, Some(then), said, None, chosen(self)?)
    }

    /// A thinking handoff and every continuation inherit the recorded choice,
    /// including when a different companion finishes the request.
    pub(crate) fn continue_round(&mut self, previous: &Run, said: &str, context: Option<String>) -> io::Result<Run> {
        let choice = Chosen { engine: engine(&previous.engine)?, model: previous.model.clone(), effort: previous.effort.clone() };
        self.start_round(previous.job, previous.round + 1, None, said, context, choice)
    }

    fn start_round(&mut self, job: u64, round: u32, then: Option<&str>, said: &str, context: Option<String>, chosen: Chosen) -> io::Result<Run> {
        let thinking = then.is_some();
        let name = chosen.engine.name();
        if !thinking && said == crate::jobs::COMPACT && !chosen.engine.compacts() {
            return Err(io::Error::other(format!("{name} cannot compact a conversation: start it over instead")));
        }
        let (mut state, rules, message) = if thinking {
            (Conversation::default(), "think.md", said.to_owned())
        } else {
            let mut state = Conversation::load(name, &self.slot)?;
            let message = self.message(said, context, name, &mut state)?;
            (state, "rules.md", message)
        };
        let appended = super::appended_prompt(&self.slot, &mut state.notes, &self.setup)?;
        let rules = wow_companion_settings::home().join("agent").join(rules);
        let runs = crate::runs::folder(job)?;
        let made_runs = !runs.exists();
        let workspace = workspace(name, &self.slot, job, round, thinking)?;
        let temporary = workspace.as_ref().filter(|_| thinking);
        let started = (|| {
            // the job's run folder first (runs::start makes it too), so no other round's
            // pruning below takes this round's folder for one whose job is over
            fs::create_dir_all(&runs)?;
            let folder = workspace.as_deref().unwrap_or(&runs);
            let exe = if workspace.is_some() {
                prune(job)?;
                if let Some(dir) = temporary {
                    let _ = fs::remove_dir_all(dir);
                }
                fs::create_dir_all(folder)?;
                own_exe(folder, job, round)?
            } else {
                std::env::current_exe()?
            };
            let owner = crate::ledger::with_owner(&self.slot, job, Ok)?;
            let launch = match owner {
                crate::ledger::RunOwner::Request(attempt) => Some(super::draft::launch(&self.slot, job, attempt)),
                crate::ledger::RunOwner::Command => None,
            };
            // MCP clients may filter the child environment. Linked executables
            // need the source path to locate this installation.
            let source = std::env::var_os(wow_companion_settings::SOURCE_EXE).map(PathBuf::from)
                .map_or_else(std::env::current_exe, Ok)?;
            let launch = launch.as_deref().filter(|_| !thinking);
            let (mut command, stdin) = chosen.engine.start(&mut Turn {
                slot: &self.slot,
                model: if thinking && name == DEFAULT.name() && !self.thinking.is_empty() {
                    Some(&self.thinking)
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
                folder,
                exe: &exe,
            })?;
            command.env(wow_companion_settings::AGENT_SLOT, &self.slot);
            command.env_remove(super::draft::LAUNCH);
            if let Some(launch) = launch { command.env(super::draft::LAUNCH, launch); }
            if workspace.is_some() { command.env(wow_companion_settings::SOURCE_EXE, source); }
            let phase = match then {
                Some(said) => Phase::Thinking { then: said.to_owned() },
                None => Phase::Turn(state),
            };
            crate::runs::start(owner, job, &self.slot, round, name, chosen.model, chosen.effort, phase, command, &stdin)
        })();
        if started.is_err() {
            if let Some(dir) = temporary {
                let _ = fs::remove_dir_all(dir);
            }
            if made_runs {
                let _ = fs::remove_dir_all(&runs);
            }
        }
        started
    }
}

/// Round folders left by a companion that ended, or by a start that failed, whose job
/// is over (its run folder gone).
fn prune(job: u64) -> io::Result<()> {
    for entry in fs::read_dir(wow_companion_settings::made_dir()?.join("engines")).into_iter().flatten().flatten() {
        let left = entry.file_name().to_str().and_then(|name| name.split('-').next()?.parse::<u64>().ok());
        if left.is_some_and(|left| left != job && crate::runs::folder(left).is_ok_and(|runs| !runs.exists())) {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
    Ok(())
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

fn round_folder(job: u64, round: u32) -> io::Result<PathBuf> {
    Ok(wow_companion_settings::made_dir()?.join("engines").join(format!("{job}-{round}")))
}

/// Persistent per-engine, per-conversation folder for non-thinking turns: an engine that
/// persists its workspace/CWD across resumed turns breaks `run_command` if the round
/// folder is deleted after round 0, and including the engine name prevents collisions
/// when a slot switches engines.
fn slot_folder(engine: &str, slot: &str) -> io::Result<PathBuf> {
    let key = wow_companion_voice::Slot::named(slot);
    Ok(wow_companion_settings::made_dir()?.join("engines").join(format!("slot-{engine}-{key}")))
}

/// A separately owned workspace, when the engine needs one beside the run's inputs.
fn workspace(name: &str, slot: &str, job: u64, round: u32, thinking: bool) -> io::Result<Option<PathBuf>> {
    namespace(name).map(|name| if thinking { round_folder(job, round) } else { slot_folder(name, slot) }).transpose()
}

impl Session {
    /// Follow the recorded engine even when settings have changed since the round began.
    /// Leaving hands the files and process to the next companion without committing a reply.
    pub fn finish(&mut self, run: &Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Spoken>> {
        let engine = engine(&run.engine)?;
        let name = engine.name();
        let resumed = match &run.phase {
            Phase::Thinking { .. } => None,
            Phase::Turn(state) => state.thread.as_deref(),
        };
        let draft = match (&run.phase, run.attempt()) {
            (Phase::Turn(_), Some(attempt)) => Some(super::draft::Panel.file(&crate::runs::folder(run.job)?, &run.slot, run.job, attempt)),
            _ => None,
        };
        let answer = read_stream(
            engine.reader(resumed), draft,
            |line| crate::runs::follow(run, leave, line),
            |reader, ending| {
                let result = reader.end(ending, &crate::runs::complaints(run));
                if matches!(run.phase, Phase::Thinking { .. }) && namespace(name).is_some() {
                    let _ = fs::remove_dir_all(round_folder(run.job, run.round)?);
                }
                result
            },
            progress,
        )?;
        let Some(answer) = answer else { return Ok(None) };
        if let Phase::Turn(state) = &run.phase {
            Conversation { thread: Some(answer.thread), ..state.clone() }.save(name, &run.slot)?;
            if let Some(context) = self.offered.take() {
                self.seen = Some(context);
            }
            if answer.context.is_some() {
                self.context = answer.context;
            }
            self.answered = Some(std::time::Instant::now());
        } else if let Ok(stream) = crate::runs::transcript(run) {
            super::append_thinking_log(&run.slot, run.job, namespace(name), &engine.thinking_log(stream));
        }
        Ok(Some(answer.spoken))
    }

    /// Start over on the engine selected by the conversation menu.
    pub fn forget(&mut self) -> io::Result<()> {
        self.forget_on(chosen(self)?.engine.name())
    }

    pub fn forget_on(&mut self, name: &str) -> io::Result<()> {
        match fs::remove_file(Conversation::path(name, &self.slot)?) {
            Err(err) if err.kind() != io::ErrorKind::NotFound => return Err(err),
            _ => {}
        }
        self.seen = None;
        self.offered = None;
        self.context = None;
        self.answered = None;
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
    use super::super::Session;

    pub(super) const PANEL_FIRST: &str = r#"{"panel":{"sections":[{"kind":"compare","items":["npc:11735"],"metrics":["level"]}"#;
    pub(super) const PANEL_REST: &str = r#",{"kind":"actions","buttons":[{"label":"Look","to":"item:8170"}]}]},"say":"Ready","steps":[]}"#;

    pub(super) fn assert_panel_streaming(engine: &dyn super::Engine, events: Vec<serde_json::Value>) {
        use super::{Followed, Output, Progress, read_stream};
        let text = format!("{PANEL_FIRST}{PANEL_REST}");
        let answer: serde_json::Value = serde_json::from_str(&text).unwrap();
        let mut prefix = answer["panel"].clone();
        prefix["sections"].as_array_mut().unwrap().pop();
        let one = crate::agent::panel::draft(&prefix).unwrap();
        let two = crate::agent::panel::draft(&answer["panel"]).unwrap();
        let mut panels = Vec::new();
        let mut chat = String::new();
        let reply = read_stream(engine.reader(Some("t")), None, |emit| {
            for event in events { emit(Output::Line(&event.to_string())); }
            Ok(Followed::Ended(Default::default()))
        }, |reader, ending| reader.end(ending, ""), |p| match p {
            Progress::Panel(bytes) => panels.push((bytes, chat.clone())),
            Progress::Draft(s, _) => chat = s.into(),
            _ => {}
        }).unwrap().unwrap().spoken;
        assert_eq!(panels[0], (one, String::new()));
        assert_eq!(panels[1].0, two);
        assert!(panels[2..].iter().all(|(bytes, _)| *bytes == two));
        assert_eq!(chat, "Ready");
        assert_eq!(reply.say, chat);
        assert_eq!(reply.inbox.unwrap().lua(), include_str!("../../tools/panel_contract.txt").trim());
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
        let others: String = super::ENGINES.iter().map(|engine| format!("agent_cli_l2 = \"{}\"\n", engine.name())).collect();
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
        for topic in std::fs::read_dir(wow_companion_settings::home().join("agent")).unwrap() {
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
        // its own user folder too: no developer's ~/.claude/CLAUDE.md in its prompts (agent.rs player_rules)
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

    #[cfg(windows)]
    #[test]
    fn simultaneous_pickups_join_the_live_leader_once() {
        let (out, own) = in_own_companion("agent::engine::tests::pickup_owner", &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success() && String::from_utf8_lossy(&out.stdout).contains("joined once"),
            "{}\n{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "private companion and ledger only"]
    fn pickup_owner() {
        if std::env::var_os(OWN).is_none() { return }
        use crate::{agent::{draft, followups}, jobs::Sender, ledger, message::{Line, State}};
        let session = crate::session::Session { account: None, loads: 0, began: 0, game: None, actions: Default::default() };
        let outlet = ledger::Outlet { retire: |_,_,_| {}, rewrite: |_,_| Ok(()), post: |_,_| {}, numbered: |_| {} };
        ledger::open(&session, true, &[], &Default::default(), outlet).unwrap();
        let submit = |words| ledger::submit(ledger::Submission::Automatic, "r1", Sender::Player, words).unwrap();
        let lead = submit("start");
        ledger::begin("r1").unwrap().unwrap();
        let first = submit("change one");
        let ticket = submit("change two");
        let dir = crate::runs::folder(lead).unwrap();
        std::fs::create_dir_all(&dir).unwrap();
        let tool = || std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "agent::engine::tests::pickup_tool", "--ignored", "--nocapture"])
            .env(wow_companion_settings::AGENT_SLOT, "r1").env(draft::LAUNCH, draft::launch("r1", lead, 1))
            .env(crate::agent::ROUND_ENV, "turn fixture").env("WC_TICKET", ticket.to_string())
            .stdout(std::process::Stdio::piped()).spawn().unwrap();
        let mut tools = [tool(), tool()];
        let start = std::time::Instant::now();
        while tools.iter_mut().any(|tool| tool.try_wait().unwrap().is_none()) {
            assert!(start.elapsed().as_secs() < 6);
            followups::poll(&dir, "r1", lead, 1);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        let outputs = tools.map(|tool| {
            let out = tool.wait_with_output().unwrap();
            assert!(out.status.success());
            String::from_utf8(out.stdout).unwrap()
        });
        assert_eq!(outputs.iter().filter(|text| text.lines().any(|line| line == "RECEIVED")).count(), 1, "{outputs:?}");
        assert_eq!(outputs.iter().filter(|text| text.contains("change one") && text.contains("change two")).count(), 1);
        let late = submit("too late");
        ledger::accept(Line::new("r1", "claude", "combined"), lead, &[], false, None).unwrap().unwrap();
        for id in [lead, first, ticket] { assert_eq!(ledger::state("r1", id)[0].2, State::Answered); }
        assert_eq!(ledger::state("r1", late)[0].2, State::Queued);
        println!("joined once");
    }

    #[test]
    #[ignore = "launched by pickup_owner"]
    fn pickup_tool() {
        if std::env::var_os(OWN).is_none() { return }
        crate::agent::followups::command(&std::env::var("WC_TICKET").unwrap()).unwrap();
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
        std::fs::write(&file, saved).unwrap();
        let refusal = crate::settings_page::set("feedback", "invalid").unwrap();
        assert!(refusal.has("set") && refusal.lua().contains("feedback cannot be"));
        assert_eq!(std::fs::read_to_string(file).unwrap(), saved);
    }

    #[test]
    fn only_an_enabled_conversation_receives_the_live_edit_topic() {
        let (out, own) = in_own_companion("agent::engine::tests::assemble_gated_requests", &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run by only_an_enabled_conversation_receives_the_live_edit_topic with isolated settings"]
    fn assemble_gated_requests() {
        use super::super::{DEV_LOAD_TOPIC, appended_prompt};
        use std::fs;
        if std::env::var_os(OWN).is_none() { return; }
        let home = wow_companion_settings::home();
        let topics = home.join("agent");
        let topic = fs::read_to_string(topics.join(DEV_LOAD_TOPIC)).unwrap();
        let hidden = |text: &str| {
            let lower = text.to_ascii_lowercase();
            for term in ["dev-load", "dev_load", "hot-load", "hot load", "hotload", "preview.py"] {
                assert!(!lower.contains(term), "unexpected {term} in {text}");
            }
        };
        // Every topic and reference document supplied to agents in the release.
        let source = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
        for line in include_str!("../../docs/shipping.md").lines() {
            if let Some(path) = line.strip_prefix("- ") {
                if ["agent/", "docs/", "integrations/"].iter().any(|dir| path.starts_with(dir)) && path != format!("agent/{DEV_LOAD_TOPIC}") {
                    hidden(&fs::read_to_string(source.join(path)).unwrap());
                }
            }
        }
        let mut session = Session::resumed_slot("");
        for (value, enabled) in [("", false), ("on", true), ("off", false)] {
            wow_companion_settings::Settings::update(|settings| {
                settings.set("dev_load_l1", "on");
                settings.set("dev_load_main", value);
                Ok(())
            }).unwrap();
            let mut state = super::Conversation { rules_seen: Some(std::time::UNIX_EPOCH), ..Default::default() };
            let request = session.message("hello", None, "claude", &mut state).unwrap();
            assert!(request.contains("agent/code.md"));
            hidden(&request);
            let appended = fs::read_to_string(appended_prompt("", &mut state.notes, "SETUP").unwrap()).unwrap();
            for rules in ["rules.md", "think.md"] {
                let prompt = format!("{}\n{appended}\n{request}", fs::read_to_string(topics.join(rules)).unwrap());
                if enabled {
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
                assert_eq!(on(slot).unwrap(), (super::DEFAULT.name(), Some(super::claude::DEFAULT_MODEL.to_owned())));
            }
            assert_eq!(on("quick").unwrap(), (name, Some("m".to_string())));
            assert!(on("r1").unwrap_err().to_string().contains("the names are claude, "));
        }
    }

    /// Removing an engine is deleting its module and its two lines here: no other file of
    /// the program, its tools or the agents' rules names it.
    #[test]
    fn nothing_outside_its_module_names_an_engine() {
        let home = wow_companion_settings::home();
        let listed = std::process::Command::new("git").args(["ls-files", "src", "crates", "agent", "tools", "packaging", "addon/WowCompanion_Agent", "CLAUDE.md", "Cargo.toml"]).current_dir(&home).output().unwrap();
        let files = String::from_utf8_lossy(&listed.stdout).to_string();
        assert!(files.contains("src/agent/engine.rs"), "git listed no files: {files}");
        for engine in super::ENGINES {
            let name = engine.name();
            let word = |text: &str| {
                text.match_indices(name).any(|(at, _)| {
                    let before = text[..at].chars().next_back().is_some_and(|c| c.is_alphanumeric() || c == '_');
                    let after = text[at + name.len()..].chars().next().is_some_and(|c| c.is_alphanumeric() || c == '_');
                    !before && !after
                })
            };
            for file in files.lines() {
                if file.starts_with(&format!("src/agent/engine/{name}"))
                    || matches!(file, "crates/setup/src/main.rs" | "src/usage.rs" | "tools/agent_usage.py" | "tools/test_agent_usage.py")
                {
                    continue;
                }
                let Ok(text) = std::fs::read_to_string(home.join(file)) else { continue };
                let naming: Vec<&str> = text.lines().filter(|line| word(&line.to_lowercase())).collect();
                let allowed: &[String] = if file == "src/agent/engine.rs" {
                    &[format!("mod {name};"), format!("&{name}::")]
                } else {
                    &[]
                };
                for line in naming {
                    assert!(allowed.iter().any(|allow| line.contains(allow.as_str())), "{file} names the engine {name}: {line}");
                }
            }
        }
    }
}
