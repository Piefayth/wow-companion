//! Agent CLIs selected per conversation by `agent_cli_<conversation>` in settings.toml.
//! A Session starts every round through Engine and finishes it through the reader named
//! by the round's on-disk engine marker. A missing marker belongs to the default engine.
//! A thinking round uses a fresh thread and leaves conversation state untouched.
//!
//! The default uses the slot's original files and runs from the job folder's inputs.
//! Additional engines have their own thread and prompt stamps, a persistent workspace
//! per slot and a temporary workspace for thinking. Their hooks use a linked copy of
//! the companion executable that remains available across restarts.

use std::{
    fs, io,
    path::{Path, PathBuf},
    process::Command,
    sync::Mutex,
};

use serde_json::Value;
use wow_companion_settings::Settings;

use super::{Progress, Session, Spoken};
use crate::runs::{Ending, Followed, Run};

mod claude;
const DEFAULT: &dyn Engine = &claude::Claude;

// Optional engines can be removed with their module and registry entry.
mod agy;
mod codex;
const ENGINES: &[&dyn Engine] = &[&agy::Agy, &codex::Codex];

/// An agent CLI the companion can run a conversation on.
pub(super) trait Engine: Sync {
    /// Its name in settings.toml and in its files.
    fn name(&self) -> &'static str;
    /// Its display label in the game UI.
    fn label(&self) -> &'static str;
    /// What it does differently from `claude -p`, in a line for the log.
    fn differences(&self) -> &'static str;
    /// Whether it compacts a conversation when asked (the message is then COMPACT).
    fn compacts(&self) -> bool;
    /// The process for one round, and what goes on its stdin.
    fn start(&self, turn: &Turn) -> io::Result<(Command, String)>;
    /// A reader of one round's stream: `resumed`, the thread it was asked to go on;
    /// `folder`, the round's own, as `start` left it.
    fn reader(&self, resumed: Option<&str>, folder: &Path) -> Box<dyn Reader>;
    /// `engine-hook <name> <args>`: what its runs call back into the companion for.
    fn hook(&self, args: &[String]) -> io::Result<()> {
        Err(io::Error::other(format!("no {} engine hook {args:?}", self.name())))
    }
    /// Keep the stream suitable for replay in the conversation's thinking log.
    fn thinking_log(&self, stream: String) -> String { stream }
    /// Called after a non-thinking round succeeds (Answered or OutOfSteps).
    fn committed(&self, _slot: &str, _folder: &Path, _thread: Option<&str>) {}
    /// Called when a conversation's thread on this engine is forgotten.
    fn forgot(&self, _slot: &str) {}
}

/// One round as an engine is asked to start it.
pub(super) struct Turn<'a> {
    pub(super) slot: &'a str,
    /// the model asked for; None for the engine's own default
    pub(super) model: Option<&'a str>,
    /// its thread to go on; None begins one
    pub(super) thread: Option<&'a str>,
    /// the rules: agent/rules.md, or agent/think.md for a thinking time
    pub(super) rules: &'a Path,
    /// the rest of the system prompt (agent.rs `appended_prompt`)
    pub(super) appended: &'a Path,
    /// the request as the conversation is told it (COMPACT alone for a compaction)
    pub(super) message: &'a str,
    /// a thinking time, not the conversation's own turn
    pub(super) thinking: bool,
    /// the model calls it may make before it ends out of steps
    pub(super) turns: &'a str,
    /// the round's own folder, for what the engine writes to run
    pub(super) folder: &'a Path,
    /// The executable for this round's hooks and strip reader.
    pub(super) exe: &'a Path,
}

/// Reads one round's stream, line by line as it is written.
pub(super) trait Reader {
    fn line(&mut self, line: &str, progress: &mut dyn FnMut(Progress));
    /// The round is over (its process gone, every line read): its answer, or why none.
    fn end(self: Box<Self>, ending: Ending, stderr: &str) -> io::Result<Ended>;
}

/// How a round that gave something ended. `thread`: the thread it is in, None for an
/// engine that keeps none; `context`: the conversation's size and its model's window,
/// when the engine reports them.
pub(super) enum Ended {
    /// the schema'd answer (`say`, `steps`...)
    Answered { thread: Option<String>, answer: Value, context: Option<(u64, u64)> },
    /// the step limit ended it first: the work so far stands, the conversation can go on
    OutOfSteps { thread: Option<String>, context: Option<(u64, u64)> },
}

struct Answer {
    pub(super) spoken: Spoken,
    pub(super) thread: Option<String>,
    pub(super) context: Option<(u64, u64)>,
}

fn read_stream(
    mut reader: Box<dyn Reader>,
    follow: impl FnOnce(&mut dyn FnMut(&str)) -> io::Result<Followed>,
    end: impl FnOnce(Box<dyn Reader>, Ending) -> io::Result<Ended>,
    mut progress: impl FnMut(Progress),
) -> io::Result<Option<Answer>> {
    let Followed::Ended(ending) = follow(&mut |line| reader.line(line, &mut progress))? else { return Ok(None) };
    let (spoken, thread, context) = match end(reader, ending)? {
        Ended::Answered { answer, thread, context } => (super::spoken(&answer)?, thread, context),
        Ended::OutOfSteps { thread, context } => (
            Spoken { say: String::new(), inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: true },
            thread, context,
        ),
    };
    Ok(Some(Answer { spoken, thread, context }))
}

/// A conversation's engine and the model asked of it.
struct Chosen {
    engine: &'static dyn Engine,
    model: Option<String>,
}

/// Resolve each round afresh so edits to settings take effect on the next request.
fn chosen(session: &Session, thinking: bool) -> io::Result<Chosen> {
    let settings = Settings::load();
    let Some(chosen) = chosen_in(&settings, &session.slot) else {
        let model = if thinking && !session.thinking.is_empty() { &session.thinking } else { &session.model };
        return Ok(Chosen { engine: DEFAULT, model: (!model.is_empty()).then(|| model.clone()) });
    };
    let chosen = chosen?;
    // Announce an optional engine's differences once per companion process.
    static SAID: Mutex<Vec<&str>> = Mutex::new(Vec::new());
    let mut said = SAID.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if !said.contains(&chosen.engine.name()) {
        said.push(chosen.engine.name());
        println!("agent CLI {}: {}", chosen.engine.name(), chosen.engine.differences());
    }
    Ok(chosen)
}

// An optional engine overrides the default CLI and its session model together.
fn chosen_in(settings: &Settings, slot: &str) -> Option<io::Result<Chosen>> {
    let conversation = wow_companion_voice::Slot::named(slot);
    let name = settings.get(&format!("agent_cli_{conversation}")).and_then(namespace)?;
    let model = settings.get(&format!("agent_model_{conversation}")).map(str::to_string);
    Some(engine(name).map(|engine| Chosen { engine, model }))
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

/// Display label for a configured engine name, if known.
pub(crate) fn label(name: &str) -> Option<&'static str> {
    engines().find(|engine| engine.name() == name).map(Engine::label)
}

/// `engine-hook <engine> <args>`.
pub(crate) fn hook(name: &str, args: &[String]) -> io::Result<()> {
    engine(name)?.hook(args)
}

/// Optional engines have their own files. The default owns the unqualified slot.
fn namespace(name: &str) -> Option<&str> {
    (name != DEFAULT.name()).then_some(name)
}

impl Session {
    /// Start a conversation turn, including an explicit compaction.
    pub fn start(&mut self, job: u64, round: u32, said: &str, context: Option<String>) -> io::Result<Run> {
        self.start_round(job, round, false, said, context)
    }

    /// Start a fresh thinking thread before the conversation's turn.
    pub fn start_thinking(&mut self, job: u64, said: &str) -> io::Result<Run> {
        self.start_round(job, 0, true, said, None)
    }

    fn start_round(&mut self, job: u64, round: u32, thinking: bool, said: &str, context: Option<String>) -> io::Result<Run> {
        let chosen = chosen(self, thinking)?;
        let name = chosen.engine.name();
        if !thinking && said == crate::jobs::COMPACT && !chosen.engine.compacts() {
            return Err(io::Error::other(format!("{name} cannot compact a conversation: start it over instead")));
        }
        let seen = match namespace(name) {
            Some(name) if self.slot.is_empty() => name.to_string(),
            Some(name) => format!("{}-{name}", self.slot),
            None => self.slot.clone(),
        };
        let (rules, thread, message) = if thinking {
            ("think.md", None, said.to_owned())
        } else {
            let thread = thread_file(name, &self.slot).and_then(|file| fs::read_to_string(file).ok())
                .map(|text| text.trim().to_owned()).filter(|text| !text.is_empty());
            let message = self.message(said, context, thread.is_some(), &seen)?;
            ("rules.md", thread, message)
        };
        let appended = super::appended_prompt(&self.slot, &seen, &self.setup)?;
        let rules = wow_companion_settings::home().join("agent").join(rules);
        let runs = crate::runs::folder(job)?;
        let made_runs = !runs.exists();
        let workspace = workspace(name, &self.slot, job, round, thinking)?;
        let temporary = workspace.as_ref().filter(|_| thinking);
        let started = (|| {
            // the job's run folder first (runs::start makes it too), so no other round's
            // pruning below takes this round's folder for one whose job is over
            fs::create_dir_all(&runs)?;
            fs::write(runs.join(format!("round-{round}.engine")), name)?;
            if let Some(thread) = &thread {
                fs::write(runs.join(format!("round-{round}.thread")), thread)?;
            }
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
            let (mut command, stdin) = chosen.engine.start(&Turn {
                slot: &self.slot,
                model: chosen.model.as_deref(),
                thread: thread.as_deref(),
                rules: &rules,
                appended: &appended,
                message: &message,
                thinking,
                turns: super::TURNS,
                folder,
                exe: &exe,
            })?;
            if workspace.is_some() && std::env::var_os(wow_companion_settings::SOURCE_EXE).is_none() {
                command.env(wow_companion_settings::SOURCE_EXE, std::env::current_exe()?);
            }
            crate::runs::start(job, &self.slot, round, thinking, command, &stdin)
        })();
        if started.is_err() {
            if let Some(dir) = temporary {
                let _ = fs::remove_dir_all(dir);
            }
            let _ = fs::remove_file(runs.join(format!("round-{round}.engine")));
            let _ = fs::remove_file(runs.join(format!("round-{round}.thread")));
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
    let key = if slot.is_empty() { "main" } else { slot };
    Ok(wow_companion_settings::made_dir()?.join("engines").join(format!("slot-{engine}-{key}")))
}

/// A separately owned workspace, when the engine needs one beside the run's inputs.
fn workspace(name: &str, slot: &str, job: u64, round: u32, thinking: bool) -> io::Result<Option<PathBuf>> {
    namespace(name).map(|name| if thinking { round_folder(job, round) } else { slot_folder(name, slot) }).transpose()
}

fn recorded_engine(runs: &Path, round: u32) -> io::Result<&'static dyn Engine> {
    match fs::read_to_string(runs.join(format!("round-{round}.engine"))) {
        Ok(name) => engine(name.trim()),
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(DEFAULT),
        Err(err) => Err(err),
    }
}

impl Session {
    /// Follow the recorded engine even when settings have changed since the round began.
    /// Leaving hands the files and process to the next companion without committing a reply.
    pub fn finish(&mut self, run: &Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Spoken>> {
        let runs = crate::runs::folder(run.job)?;
        let engine = recorded_engine(&runs, run.round)?;
        let name = engine.name();
        let workspace = workspace(name, &run.slot, run.job, run.round, run.thinking)?;
        let folder = workspace.as_deref().unwrap_or(&runs);
        let resumed = fs::read_to_string(runs.join(format!("round-{}.thread", run.round))).ok();
        let answer = read_stream(
            engine.reader(resumed.as_deref(), folder),
            |line| crate::runs::follow(run, leave, line),
            |reader, ending| {
                let result = reader.end(ending, &crate::runs::complaints(run));
                if let Some(dir) = workspace.as_ref().filter(|_| run.thinking) {
                    let _ = fs::remove_dir_all(dir);
                }
                result
            },
            progress,
        )?;
        let Some(answer) = answer else { return Ok(None) };
        if run.thinking {
            if let Ok(stream) = crate::runs::transcript(run) {
                super::append_thinking_log(&run.slot, run.job, namespace(name), &engine.thinking_log(stream));
            }
        } else {
            if let (Some(thread), Some(file)) = (answer.thread.as_ref(), thread_file(name, &run.slot)) {
                fs::write(file, thread)?;
            }
            engine.committed(&run.slot, folder, answer.thread.as_deref());
            if let Some(context) = self.offered.take() {
                self.seen = Some(context);
            }
            if answer.context.is_some() {
                self.context = answer.context;
            }
            self.answered = Some(std::time::Instant::now());
        }
        Ok(Some(answer.spoken))
    }

    /// Forget only the thread belonging to the currently selected engine.
    pub fn forget(&mut self) {
        self.seen = None;
        self.offered = None;
        let Ok(chosen) = chosen(self, false) else { return };
        let name = chosen.engine.name();
        if let Some(file) = thread_file(name, &self.slot) {
            let _ = fs::remove_file(file);
        }
        chosen.engine.forgot(&self.slot);
        if let Some(folder) = namespace(name).and_then(|name| slot_folder(name, &self.slot).ok()) {
            let _ = fs::remove_dir_all(folder);
        }
    }
}

/// Resume and forget use the same thread file that finish writes.
fn thread_file(engine: &str, slot: &str) -> Option<PathBuf> {
    match namespace(engine) {
        Some(name) => super::slot_file(slot, &format!("thread-{name}"), "txt"),
        None => super::thread_file(slot),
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
    #[ignore = "run by the_default_slot_runs_claude_exactly_as_before, in a process of its own"]
    fn default_runs_recorded() {
        if std::env::var_os(OWN).is_none() {
            return;
        }
        let dir = wow_companion_settings::made_dir().unwrap();
        // another conversation on another engine changes nothing of these
        let others: String = super::ENGINES.iter().map(|engine| format!("agent_cli_l2 = \"{}\"\n", engine.name())).collect();
        std::fs::write(dir.join("settings.toml"), others).unwrap();
        std::fs::write(dir.join("thread-quick.txt"), "T-quick").unwrap();
        std::fs::write(dir.join("rules-seen-quick.txt"), "4102444800").unwrap();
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
        record(thinking.start_thinking(13, "<companion>a scan</companion>").unwrap());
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

    #[test]
    fn only_an_enabled_conversation_receives_the_live_edit_topic() {
        let (out, own) = in_own_companion("agent::engine::tests::assemble_gated_requests", &[]);
        std::fs::remove_dir_all(own.root).unwrap();
        assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    }

    #[test]
    #[ignore = "run by only_an_enabled_conversation_receives_the_live_edit_topic with isolated settings"]
    fn assemble_gated_requests() {
        use super::super::{DEV_LOAD_TOPIC, appended_prompt, slot_file};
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
            fs::write(slot_file("", "rules-seen", "txt").unwrap(), "0").unwrap();
            let request = session.message("hello", None, true, "").unwrap();
            assert!(request.contains("agent/code.md"));
            hidden(&request);
            let appended = fs::read_to_string(appended_prompt("", "", "SETUP").unwrap()).unwrap();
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

    /// A conversation on no other engine is `claude -p` exactly as before engines were
    /// added: its arguments, environment, folder, stdin and appended system prompt, for a
    /// fresh Main, a resumed `quick` and a thinking time. `default_runs.json` was recorded
    /// from origin/main's agent.rs (a7d3d82c) by this test's child, before any engine
    /// code existed, and `quick`'s start again when that slot's mode went (it runs as any
    /// conversation now), and the player's findings when they joined the prompt (2026-12-11); it is never rewritten to make engine code pass. Needs node on PATH.
    #[cfg(windows)]
    #[test]
    fn the_default_slot_runs_claude_exactly_as_before() {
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
            let on = |slot: &str| super::chosen_in(&settings, slot).map(|chosen| chosen.map(|chosen| (chosen.engine.name(), chosen.model)));
            assert!(on("").is_none() && on("l1").is_none() && on("l2").is_none());
            assert_eq!(on("quick").unwrap().unwrap(), (name, Some("m".to_string())));
            assert!(on("r1").unwrap().unwrap_err().to_string().contains("the names are claude, "));
        }
    }

    /// A conversation's thread is its engine's own file, beside the default's.
    #[test]
    fn each_engine_keeps_its_own_thread() {
        for engine in super::ENGINES {
            let name = engine.name();
            let quick = super::thread_file(name, "quick").unwrap();
            assert_eq!(quick.file_name().unwrap().to_string_lossy(), format!("thread-{name}-quick.txt"));
            assert_eq!(super::thread_file(name, "").unwrap().file_name().unwrap().to_string_lossy(), format!("thread-{name}.txt"));
            assert_ne!(Some(quick), super::super::thread_file("quick"));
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
