//! Turning what you said into what the addon will do. The agent's rules are
//! `agent/rules.md`, its system prompt.
//!
//! Routed through headless `claude -p` rather than the API: no key to manage, it
//! draws on the signed-in subscription, and its file tools suit a channel that is
//! already files. The cost is process startup per utterance: seconds, not
//! milliseconds, so this is a deliberate trade, not an oversight.
//!
//! The answer is constrained by the reply schema to `say` plus steps, each one of
//! the shapes the addon's dispatch table accepts, and anything outside that is
//! rejected here. One of those shapes is Lua: the agent may write code, which
//! the addon runs in a sandboxed environment out of combat, with a taint check
//! after. The client's own security is the real fence there: insecure code
//! cannot cast, target or move.
//!
//! The agent is Claude Code with every tool and no permission prompts: walled off
//! from the shell, it could not install an addon or restart the game, and code of
//! ours would have to do it for it, which is the code Claude Code already is. It
//! runs from the repository root, so it reads the docs, this code and the addon,
//! and can change them. What it reads from the web or from chat can steer it; the
//! player accepted that trade.
//!
//! A conversation set to another agent CLI in settings.toml runs on it instead
//! (agent/engine.rs): `Session`'s start, thinking time, finish and forget hand over
//! there first, and everything below is `claude -p`'s.

use std::{io, process::Command};

use crate::jobs::{Sender, COMPACT};
use crate::{data::notes_file, hook::NOTES_CAP};

pub(crate) mod engine;
mod panel;
mod spoken;
mod stream;

pub use spoken::Spoken;
pub use stream::Progress;

use spoken::{schema, spoken};
use stream::{kept, memory_limit, tail, why_none};

// Opus by default: Sonnet is quicker and gets chords, bars and multi-step requests
// wrong too often. `run ... agent=sonnet` trades back.
pub const DEFAULT_MODEL: &str = "opus";

/// Where a conversation compacts by itself inside a request: this percent of the
/// model's window (CLAUDE_AUTOCOMPACT_PCT_OVERRIDE).
const AUTOCOMPACT_PCT: u64 = 20;
/// An idle conversation past half that point compacts in the background after
/// this long without an answer (takeover.rs), so the player never waits for it
/// inside a request: 70 compactions of about 50 s each did (2026-11-22).
pub const IDLE_COMPACT: std::time::Duration = std::time::Duration::from_secs(10 * 60);
/// `think`'s conversation: no conversation the player talks to.
const SCRATCH_SLOT: &str = "think";
/// Which round of a request a run is and its model ("thinking <model>", "turn <model>"):
/// tools/journal.py records it with each prediction, so each is scored by who made it.
const ROUND_ENV: &str = "WOW_COMPANION_ROUND";
/// Every tool that works in a turn that ends with its answer. Left out, each
/// definition costing every call: what waits or schedules past the turn
/// (Monitor, ScheduleWakeup, the Cron tools, RemoteTrigger, PushNotification;
/// background work is refused anyway, hook.rs, so TaskStop), worktrees,
/// notebooks, the review reporter, design sync, Workflow, Skill (the skills are
/// office documents, browsers and the like), LSP. Measured: 48.7k tokens before
/// the first word with all 29, 37.9k with these (2026-11-13). All of them are
/// loaded from the start (ENABLE_TOOL_SEARCH=false, below), so no ToolSearch: a
/// deferred WebSearch or WebFetch cost a round trip to load, 17 times.
const TOOLS: [&str; 12] =
    ["Task", "Bash", "PowerShell", "Read", "Edit", "Write", "Glob", "Grep", "WebFetch", "WebSearch", "SendMessage", "ListAgents"];

// Real work (researching and installing an addon, restarting the game, changing
// the addon) takes many tool calls; a short answer still takes one.
const TURNS: &str = "60";

/// Append a thinking round's stream to `think[-<slot>].log`.
pub(super) fn append_thinking_log(slot: &str, job: u64, engine: Option<&str>, body: &str) {
    if let Some(log) = slot_file(slot, "think", "log") {
        use std::io::Write as _;
        if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(log) {
            let head = match engine {
                Some(name) => format!("\n=== thinking time ({name}), job {job} ===\n"),
                None => format!("\n=== thinking time, job {job} ===\n"),
            };
            let _ = file.write_all(format!("{head}{body}").as_bytes());
        }
    }
}

/// One continuing conversation with the agent.
///
/// Without this every utterance starts cold, so "put it on the other bar instead"
/// has no idea what "it" was. The CLI hands back a `session_id`; replaying it with
/// `--resume` keeps the thread, and the rules are sent afresh with every request.
///
/// The character's state is a file the agent reads (`character_file`), never the
/// message: a copy in every request after a reload filled a conversation to
/// 940k tokens, most of it old exports. A message says only
/// that it changed and where each section is, when it differs from what this
/// thread last saw.
///
/// Every session is a conversation kept in its slot's files (`resumed_slot`,
/// `scratch`); there is no blank one: a default session was Main's, and `think`
/// made with it replaced Main's conversation with its own (2026-11-12).
pub struct Session {
    /// the `--model` to ask for; empty means DEFAULT_MODEL
    pub model: String,
    /// the thinking time's `--model`: settings.toml's `think_<conversation>` (`think_main` for
    /// Main), each conversation's own; empty means `model`
    pub thinking: String,
    thread: Option<String>,
    /// the context this thread has already been told of
    seen: Option<String>,
    /// the context in the request now in flight, adopted once it succeeds
    offered: Option<String>,
    /// how full the conversation is after its last answer: tokens, of the
    /// model's window
    pub context: Option<(u64, u64)>,
    /// when its last answer came
    answered: Option<std::time::Instant>,
    /// where the game, its saved variables and this project are (setup), in every request's prompt
    pub setup: String,
    /// which conversation this is: "" for the main one, else the trigger held
    /// with the talk button ("l1", "l2", "r1", "r2"), each kept in its own file
    pub slot: String,
}

/// `<name>.<ext>` for the main conversation, `<name>-<slot>.<ext>` for another,
/// in the companion's folder.
fn slot_file(slot: &str, name: &str, ext: &str) -> Option<std::path::PathBuf> {
    let dir = wow_companion_settings::made_dir().ok()?;
    Some(dir.join(if slot.is_empty() { format!("{name}.{ext}") } else { format!("{name}-{slot}.{ext}") }))
}

/// Where the conversation's ID is kept, so a restart of the companion resumes
/// the same conversation instead of starting a stranger.
fn thread_file(slot: &str) -> Option<std::path::PathBuf> {
    slot_file(slot, "thread", "txt")
}

/// The character as the conversation's agent reads it: the export, Lua errors
/// and integrations (context.rs), its own file so a conversation's line numbers
/// are the ones it was told.
fn character_file(slot: &str) -> io::Result<std::path::PathBuf> {
    slot_file(slot, "character", "txt").ok_or_else(|| io::Error::other("no LOCALAPPDATA for the character file"))
}

/// What the message says of a changed character: the export's stamp and where
/// each section starts and ends in the file, so the agent reads only what the
/// request needs.
fn character_note(context: &str) -> String {
    let mut sections: Vec<(String, usize, usize)> = Vec::new();
    let lines: Vec<&str> = context.lines().collect();
    for (at, line) in lines.iter().enumerate() {
        if let Some(name) = line.strip_prefix("== ").and_then(|rest| rest.strip_suffix(" ==")) {
            if let Some(last) = sections.last_mut() {
                last.2 = at;
            }
            sections.push((name.to_string(), at + 1, lines.len()));
        }
    }
    let index: Vec<String> = sections.iter().map(|(name, from, to)| format!("{name} {from}-{to}")).collect();
    format!(
        "Changed since your last message: {}\nSections by line: {}",
        lines.first().unwrap_or(&"").trim_start_matches("-- "),
        index.join(", ")
    )
}

const DEV_LOAD_TOPIC: &str = "dev-load.md";

/// The on-demand topics changed since this conversation's last request, as a line for its message;
/// the time of this request is kept in `rules-seen-<slot>.txt`. None on a conversation's
/// first request (nothing read yet) or when none changed. A file read earlier stays in the
/// conversation as it was then, so an agent works from the old text until told it changed.
fn rules_note(slot: &str, resumed: bool) -> Option<String> {
    let seen = slot_file(slot, "rules-seen", "txt")?;
    let now = std::time::SystemTime::now();
    let last = std::fs::read_to_string(&seen).ok().and_then(|text| text.trim().parse::<u64>().ok());
    let _ = std::fs::write(&seen, now.duration_since(std::time::UNIX_EPOCH).ok()?.as_secs().to_string());
    let since = std::time::UNIX_EPOCH + std::time::Duration::from_secs(last.filter(|_| resumed)?);
    let mut changed: Vec<String> = std::fs::read_dir(wow_companion_settings::home().join("agent"))
        .ok()?
        .flatten()
        .filter(|entry| entry.file_name() != "rules.md" && entry.file_name() != DEV_LOAD_TOPIC && entry.path().extension().is_some_and(|ext| ext == "md"))
        .filter(|entry| entry.metadata().and_then(|meta| meta.modified()).is_ok_and(|at| at > since))
        .map(|entry| format!("agent/{}", entry.file_name().to_string_lossy()))
        .collect();
    changed.sort();
    (!changed.is_empty()).then(|| {
        format!(
            "<rules>\nChanged since your last message: {}. A copy read earlier in this conversation is out of date: read it again before work it covers.\n</rules>",
            changed.join(", ")
        )
    })
}

/// Where things are, for the agent: the game, its AddOns, the saved variables
/// (each addon's data as of the last reload, readable with the game closed), this
/// project and the helper.
pub(crate) fn setup(addons: &std::path::Path) -> String {
    let game = addons.parent().and_then(std::path::Path::parent).unwrap_or(addons);
    let saved = crate::context::saved_variables(addons, "WowCompanion")
        .and_then(|file| file.parent().map(|dir| dir.display().to_string()))
        .unwrap_or_else(|| "(none yet)".to_string());
    format!(
        "game: {}\nAddOns: {}\nsaved variables: {saved}\nthis project: {}\nhelper: {}",
        game.display(),
        addons.display(),
        wow_companion_settings::home().display(),
        std::env::current_exe().map(|exe| exe.display().to_string()).unwrap_or_default()
    )
}

/// How the notes header dates them: when the file was last written and how many of
/// the conversation's requests have run since (this one counted), kept in
/// `notes-seen-<slot>.txt` as "<written ms> <requests>". Facts, for the agent to
/// judge what is stale.
fn notes_age(slot: &str, notes: &std::path::Path) -> Option<String> {
    let written = std::fs::metadata(notes).ok()?.modified().ok()?;
    let written_ms = written.duration_since(std::time::UNIX_EPOCH).ok()?.as_millis();
    let seen = slot_file(slot, "notes-seen", "txt")?;
    let before = std::fs::read_to_string(&seen).unwrap_or_default();
    let mut parts = before.split_whitespace();
    let requests = match (parts.next().and_then(|t| t.parse::<u128>().ok()), parts.next().and_then(|t| t.parse::<u64>().ok())) {
        (Some(at), Some(count)) if at == written_ms => count + 1,
        _ => 1,
    };
    let _ = std::fs::write(&seen, format!("{written_ms} {requests}"));
    let minutes = written.elapsed().map(|age| age.as_secs() / 60).unwrap_or(0);
    let age = match minutes {
        0..=59 => format!("{minutes} min"),
        60..=2879 => format!("{} h", minutes / 60),
        _ => format!("{} days", minutes / 1440),
    };
    Some(format!("last rewritten {age} ago; this is request {requests} of this conversation since"))
}

/// The system prompt's second half, written for each run: which conversation this
/// is (its name as the player gave it, and its key), the player's profile and findings, their standing
/// rules for work (`player_rules`), its enabled tool, its notes, and where their character is.
/// The CLI takes one file to append. `seen`: whose `notes-seen` file counts the requests
/// (the conversation's, or its thread's on another engine, engine.rs).
fn appended_prompt(slot: &str, seen: &str, setup: &str) -> io::Result<std::path::PathBuf> {
    let settings = wow_companion_settings::Settings::load();
    let mut text = String::new();
    text.push_str(&format!(
        "# This conversation\n\n{} (key `{}`)\n\n",
        crate::settings_page::named(&settings, slot),
        wow_companion_voice::Slot::named(&slot)
    ));
    text.push_str("# The player's profile (player/profile.md)\n\n");
    text.push_str(
        &std::fs::read_to_string(crate::context::profile())
            .unwrap_or_else(|_| "(none yet: player/profile.md does not exist)".to_string()),
    );
    // in the prompt itself, as the profile is: a file the rules only point at was not read (the
    // player's Hand of Justice finding, 2026-12-11: one agent of three opened it)
    text.push_str("\n\n# What this player's play taught (player/findings.md)\n\n");
    text.push_str(
        &std::fs::read_to_string(crate::data::dir().join("findings.md"))
            .unwrap_or_else(|_| "(none yet: player/findings.md does not exist)".to_string()),
    );
    if crate::settings_page::dev_load(&settings, slot) {
        text.push_str("\n\n");
        text.push_str(&std::fs::read_to_string(wow_companion_settings::home().join("agent").join(DEV_LOAD_TOPIC))?);
    }
    if let Some(rules) = player_rules(&settings, slot).and_then(|f| std::fs::read_to_string(f).ok()) {
        text.push_str("\n\n# The player's standing rules for work (their own Claude Code rules, ~/.claude/CLAUDE.md)\n\n");
        text.push_str(rules.trim_end());
    }
    let notes = notes_file(slot);
    text.push_str(&format!(
        "\n\n# Your notes ({}; {}; cap {} KB)\n\n",
        notes.display(),
        notes_age(seen, &notes).unwrap_or_else(|| "never written".to_string()),
        NOTES_CAP / 1024
    ));
    text.push_str(&std::fs::read_to_string(&notes).unwrap_or_else(|_| "(none yet: the file does not exist)".to_string()));
    text.push_str(&format!(
        "\n\n# Their character\n\nThe game's export as of the player's last UI reload, with the Lua errors \
         since the game launched and the integrations installed, is in {}. A message that opens with \
         <character> means it changed since your last one and says where each section is: read the \
         sections the request needs.\n",
        character_file(slot)?.display()
    ));
    text.push_str(&format!("\n# Where things are\n\n{setup}\n"));
    let file = slot_file(slot, "agent-prompt", "md").ok_or_else(|| io::Error::other("no LOCALAPPDATA for the agent's prompt"))?;
    std::fs::write(&file, text)?;
    Ok(file)
}

/// The player's own rules for how work is done, which their Claude Code sessions read
/// (`~/.claude/CLAUDE.md`, the user's memory file), for a conversation settings.toml's
/// `player_rules` names (a comma list of keys, `main, r1`; none unless set), on whatever engine
/// it runs (the player, 2026-12-09: "make sure all developer agents get my rules", and "trade
/// agent shouldn't get developer notes"). None for any other, or when the file does not exist.
fn player_rules(settings: &wow_companion_settings::Settings, slot: &str) -> Option<std::path::PathBuf> {
    let key = wow_companion_voice::Slot::named(slot);
    let named = settings.get("player_rules").is_some_and(|list| list.split(',').any(|k| k.trim() == key));
    if !named {
        return None;
    }
    let home = std::env::var_os("USERPROFILE").or_else(|| std::env::var_os("HOME"))?;
    Some(std::path::Path::new(&home).join(".claude").join("CLAUDE.md"))
}

fn save_thread(slot: &str, thread: &str) {
    if let Some(file) = thread_file(slot) {
        let _ = std::fs::write(file, thread);
    }
}

/// The CLI for a request or a thinking session: the hooks,
/// the companion's exe, no CLAUDE.md, every tool up front, no MCP, no
/// prompts, the repo as its folder, the message on stdin.
fn command(job: u64) -> io::Result<Command> {
    let dir = crate::runs::folder(job)?;
    std::fs::create_dir_all(&dir)?;
    command_of(&wow_companion_settings::platform::claude()?, &dir)
}

/// `command` on the program `claude` (claude.exe, or an npm install's claude.cmd).
fn command_of(claude: &std::path::Path, dir: &std::path::Path) -> io::Result<Command> {
    let mut claude = Command::new(claude);
    // the companion's own exe, for the strip reader the rules have the agent
    // start: this running copy, so a reader never locks the build itself
    let exe = std::env::current_exe()?;
    // Keep the run’s hooks together beside its input.
    let settings = dir.join("hooks.json");
    std::fs::write(&settings, crate::hook::settings(&exe))?;
    claude.arg("--settings").arg(settings);
    claude.env("WOW_COMPANION_EXE", exe);
    // a conversation compacts at a fifth of the window (about 200k tokens of
    // 1M) rather than near its end, where an agent works worse and every step
    // rereads it all (measured: honoured by --print on a resumed session)
    claude.env("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE", AUTOCOMPACT_PCT.to_string());
    // every tool's definition up front: a dozen tools need no deferring
    claude.env("ENABLE_TOOL_SEARCH", "false");
    // no CLAUDE.md loaded by the CLI: the repo's is the developers', and the agent's rules
    // are its system prompt (game code: docs/game-code-rules.md); the user's own file
    // reaches the conversations settings name, on every engine alike, through the appended
    // prompt (player_rules)
    claude.env("CLAUDE_CODE_DISABLE_CLAUDE_MDS", "1");
    // the message goes on stdin (a file, src/runs.rs)
    claude.arg("--print");
    // the repository root: docs, this code, the addon
    claude.current_dir(wow_companion_settings::home());
    claude
        // no prompts: nothing should ever block on a prompt nobody is at the
        // keyboard to answer
        .arg("--dangerously-skip-permissions")
        .args(["--tools", &TOOLS.join(",")])
        // no MCP servers, the claude.ai connectors (Drive, Gmail, Docs) above all:
        // they connected into agents' later turns as tools (an eval, 2026-11-29)
        .arg("--strict-mcp-config")
        // the reasoning's own words as it goes, not only its size: the API's summaries
        // of it, streamed as they are written (a think reasoned for hundreds of
        // seconds with nothing but a count to show, the player 2026-12-03); `read`
        // puts the latest sentence on the progress line
        .args(["--thinking-display", "summarized", "--include-partial-messages"]);
    Ok(claude)
}

/// Claude's stream initialization carries the schema on stdin, including through npm's
/// Windows batch launcher, whose expanded command line is limited to 8,191 characters.
fn claude_input(message: &str) -> String {
    let initialize = serde_json::json!({"type":"control_request","request_id":"init",
        "request":{"subtype":"initialize","jsonSchema":schema()}});
    let user = serde_json::json!({"type":"user","message":{"role":"user","content":message}});
    format!("{initialize}\n{user}\n")
}

/// `reflect <slot> <said> [thinking model] [turn model]`: a scan's request run by hand
/// (a replay among them), with no job in the game: the conversation's thinking time, then its
/// own turn, each on its model if given. What each does is printed and nothing is sent;
/// the thinking's stream is kept in `think-<slot>.log`, the turn goes on the slot's thread.
pub(crate) fn reflect(slot: &str, setup: &str, said: &str, thinking: Option<&str>, turn: Option<&str>) -> io::Result<()> {
    let mut session = Session::resumed_slot(slot);
    session.setup = setup.to_string();
    let said = Sender::Companion.said(said);
    let shown = |event: Progress| if let Progress::Doing(doing) = event { println!("  ... {doing}") };
    session.thinking = thinking.unwrap_or_default().to_string();
    session.model = turn.unwrap_or_default().to_string();
    for round in 0..2 {
        let id = crate::jobs::now_ms() as u64;
        let run = if round == 0 { session.start_thinking(id, &said)? } else { session.start(id, 1, &said, None)? };
        let answer = session.finish(&run, shown, || false);
        crate::runs::finished(id);
        let answer = answer?.ok_or_else(|| io::Error::other("the run was left"))?;
        println!("{}: {}", if round == 0 { "thought" } else { "said" }, answer.say);
        if let Some(inbox) = &answer.inbox {
            println!("would send: {}", inbox.lua());
        }
    }
    Ok(())
}

impl Session {
    /// The conversation the companion was last in, if any; delete thread.txt to
    /// start over.
    pub fn resumed() -> Self {
        Self::resumed_slot("")
    }

    /// The conversation kept for one trigger slot ("" is the main one).
    pub fn resumed_slot(slot: &str) -> Self {
        let thread = thread_file(slot)
            .and_then(|file| std::fs::read_to_string(file).ok())
            .map(|text| text.trim().to_string())
            .filter(|text| !text.is_empty());
        // each conversation's own thinking model: a model chosen for one (the player keeps Fable for
        // the trading conversation's thinking alone, 2026-12-08) is no other's
        let key = if slot.is_empty() { "main" } else { slot };
        let thinking = wow_companion_settings::Settings::load().get(&format!("think_{key}")).unwrap_or_default().to_string();
        Session { model: String::new(), thinking, thread, seen: None, offered: None, context: None, answered: None, setup: String::new(), slot: slot.to_string() }
    }

    /// Whether to compact it now, in the background: idle IDLE_COMPACT since its
    /// last answer and past half the point where it would compact in a request.
    pub fn idle_compaction_due(&self) -> bool {
        let (Some((tokens, window)), Some(answered)) = (self.context, self.answered) else { return false };
        answered.elapsed() >= IDLE_COMPACT && tokens * 100 * 2 >= window * AUTOCOMPACT_PCT
    }

    /// A conversation of its own for `think`, begun afresh; `forget` it when done.
    pub fn scratch() -> Self {
        let mut session = Self::resumed_slot(SCRATCH_SLOT);
        session.forget();
        session
    }

    /// Forget this conversation: the next request starts a fresh one.
    pub fn forget(&mut self) {
        if engine::forgot(self) {
            return;
        }
        self.thread = None;
        self.seen = None;
        self.offered = None;
        if let Some(file) = thread_file(&self.slot) {
            let _ = std::fs::remove_file(file);
        }
    }

    /// Start the agent without waiting for it, as round `round` of job `job`'s
    /// run (src/runs.rs: detached, its stream in a file any companion copy can
    /// follow). A request takes seconds, and the caller has its own seconds of
    /// work to do (announcing itself in game), so the two should overlap rather
    /// than queue.
    /// `said`: the request as the agent is given it, each part framed by its
    /// `Sender` (or COMPACT alone).
    pub fn start(&mut self, job: u64, round: u32, said: &str, context: Option<String>) -> io::Result<crate::runs::Run> {
        if let Some(chosen) = engine::chosen(&self.slot) {
            return engine::start(self, chosen?, job, round, said, context);
        }
        let message = self.message(said, context, self.thread.is_some(), &self.slot.clone())?;
        let mut claude = command(job)?;
        if let Some(thread) = &self.thread {
            claude.args(["--resume", thread]);
        }
        // The rules (agent/rules.md; the profile and where the character is
        // appended) go out on every request, read by the CLI from
        // the files, unrecorded: an edit applies at the next request, with no
        // build. With the default snapshot a resumed conversation keeps the rules
        // it began with and silently ignores new ones (measured).
        let rules = wow_companion_settings::home().join("agent");
        claude.arg("--system-prompt-file").arg(rules.join("rules.md")).args(["--system-prompt-snapshot", "off"]);
        claude.arg("--append-system-prompt-file").arg(appended_prompt(&self.slot, &self.slot, &self.setup)?);
        // measured on 22 past requests replayed at each (2026-11-22): high answered
        // no better than medium and took 86 s to its 48 (median); low was no faster
        // and answered worse. Named, not left to the CLI's default.
        claude.args(["--effort", "medium"]);
        let model = if self.model.is_empty() { DEFAULT_MODEL } else { &self.model };
        claude
            // streamed, so the player sees what it is doing; the last event is
            // the same result the plain json format would have printed
            .args(["--output-format", "stream-json", "--verbose"])
            .args(["--input-format", "stream-json"])
            .args(["--model", model])
            .args(["--max-turns", TURNS])
            // who writes a journal entry (tools/journal.py)
            .env(ROUND_ENV, format!("turn {model}"));
        crate::runs::start(job, &self.slot, round, false, claude, &claude_input(&message))
    }

    /// The request as its conversation is told it: the character when it changed since
    /// what this conversation was told (offered now, adopted once answered), and the topic
    /// files changed since its last request (`resumed`: it has a thread to have read them in;
    /// `seen`: whose `rules-seen` file dates that request, as `appended_prompt`'s).
    fn message(&mut self, said: &str, context: Option<String>, resumed: bool, seen: &str) -> io::Result<String> {
        // a compaction is the command alone: a changed character waits for the
        // next request
        let fresh = context.filter(|context| self.seen.as_ref() != Some(context) && said != COMPACT);
        let message = match &fresh {
            Some(context) => {
                std::fs::write(character_file(&self.slot)?, context)?;
                format!("<character>\n{}\n</character>\n\n{said}", character_note(context))
            }
            None => said.to_string(),
        };
        let message = match (said != COMPACT).then(|| rules_note(seen, resumed)).flatten() {
            Some(rules) => format!("{rules}\n\n{message}"),
            None => message,
        };
        self.offered = fresh;
        Ok(message)
    }

    /// The conversation's thinking time (agent/think.md) as round 0 of job `job`, before
    /// its own turn: at high effort, works on the conversation's questions with the
    /// archive and leaves its journal and a brief. A fresh session every time, never this
    /// conversation's thread: its state is the journal (player/research/reports/Agent
    /// curiosity and strategic depth.md).
    pub fn start_thinking(&mut self, job: u64, said: &str) -> io::Result<crate::runs::Run> {
        if let Some(chosen) = engine::chosen(&self.slot) {
            return engine::start_thinking(self, chosen?, job, said);
        }
        let rules = wow_companion_settings::home().join("agent");
        let model = [&self.thinking, &self.model].into_iter().find(|m| !m.is_empty()).map_or(DEFAULT_MODEL, |m| m.as_str());
        let mut claude = command(job)?;
        claude
            .arg("--system-prompt-file")
            .arg(rules.join("think.md"))
            .args(["--system-prompt-snapshot", "off"])
            .arg("--append-system-prompt-file")
            .arg(appended_prompt(&self.slot, &self.slot, &self.setup)?)
            .args(["--effort", "high", "--model", model, "--max-turns", TURNS])
            .args(["--output-format", "stream-json", "--verbose"])
            .args(["--input-format", "stream-json"])
            .env(ROUND_ENV, format!("thinking {model}"));
        crate::runs::start(job, &self.slot, 0, true, claude, &claude_input(said))
    }

    /// Follow the run to its answer, handing each thing the agent does to
    /// `progress` as it happens ("reading StanceBar.lua"), so a minute of work is
    /// not a minute of silence. None when `leave()` says this copy is handing
    /// over: the run goes on, and the next copy follows it. A thinking round leaves
    /// the conversation as it was; its stream is appended to `think-<slot>.log`.
    pub fn finish(&mut self, run: &crate::runs::Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Spoken>> {
        if let Some(engine) = engine::of_run(run) {
            return engine::finish(self, engine, run, progress, leave);
        }
        let Some(answer) = engine::read_stream(Box::new(stream::Stream::new()), |line| crate::runs::follow(run, leave, line), || crate::runs::complaints(run), progress)? else { return Ok(None) };
        if run.thinking {
            if let Ok(stream) = crate::runs::transcript(run) {
                append_thinking_log(&self.slot, run.job, None, &kept(&stream));
            }
            return Ok(Some(answer.spoken));
        }
        // remember the thread even on the first reply, so the next utterance resumes
        if let Some(thread) = answer.thread {
            save_thread(&self.slot, &thread);
            self.thread = Some(thread);
        }
        if let Some(context) = self.offered.take() {
            self.seen = Some(context);
        }
        if answer.context.is_some() {
            self.context = answer.context;
        }
        self.answered = Some(std::time::Instant::now());
        Ok(Some(answer.spoken))
    }
}


#[cfg(test)]
mod tests {
    use super::character_note;
    use super::{Session, IDLE_COMPACT};

    #[test]
    fn an_idle_conversation_past_half_its_compaction_point_is_due() {
        let mut session = Session::resumed_slot("t-idle");
        session.context = Some((120_000, 1_000_000));
        assert!(!session.idle_compaction_due(), "no answer heard this run");
        session.answered = Some(std::time::Instant::now() - IDLE_COMPACT);
        assert!(session.idle_compaction_due());
        session.context = Some((90_000, 1_000_000));
        assert!(!session.idle_compaction_due(), "under half of the 200k where it compacts by itself");
        session.context = Some((120_000, 1_000_000));
        session.answered = Some(std::time::Instant::now());
        assert!(!session.idle_compaction_due(), "answered just now");
    }

    #[test]
    fn a_changed_character_is_named_by_its_stamp_and_where_each_section_is() {
        let context = "-- WowCompanion context, 2026-11-12 23:26:41\n== character ==\nDruid 22\n== bags ==\na\nb\n== lua errors ==\nnone";
        let note = character_note(context);
        assert_eq!(
            note,
            "Changed since your last message: WowCompanion context, 2026-11-12 23:26:41\n\
             Sections by line: character 2-3, bags 4-6, lua errors 7-8"
        );
    }

    /// An npm install's claude.cmd (npm's own shim, running node) gets every argument
    /// the agents pass and the prompt on stdin exactly. Needs node on PATH, as an npm
    /// install does.
    #[cfg(windows)]
    #[test]
    fn an_npm_installs_claude_cmd_gets_the_agents_arguments_intact() {
        use std::io::Write;
        let dir = std::env::temp_dir().join(format!("wc-claude-cmd-{}", std::process::id()));
        let cli = dir.join("node_modules").join("fake");
        std::fs::create_dir_all(&cli).unwrap();
        std::fs::write(
            cli.join("cli.js"),
            "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>process.stdout.write(JSON.stringify({argv:process.argv.slice(2),stdin:s})));",
        )
        .unwrap();
        // npm's cmd shim, as it writes one for a package's bin
        let shim = "@ECHO off\r\nGOTO start\r\n:find_dp0\r\nSET dp0=%~dp0\r\nEXIT /b\r\n:start\r\nSETLOCAL\r\nCALL :find_dp0\r\n\r\n\
            IF EXIST \"%dp0%\\node.exe\" (\r\n  SET \"_prog=%dp0%\\node.exe\"\r\n) ELSE (\r\n  SET \"_prog=node\"\r\n  SET PATHEXT=%PATHEXT:;.JS;=;%\r\n)\r\n\r\n\
            endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & \"%_prog%\"  \"%dp0%\\node_modules\\fake\\cli.js\" %*\r\n";
        let program = dir.join("claude.cmd");
        std::fs::write(&program, shim).unwrap();
        let mut claude = super::command_of(&program, &dir).unwrap();
        // node's folder alone: cargo's test PATH outgrows the 8191 characters cmd.exe
        // expands, and cmd then finds nothing
        let node = wow_companion_settings::platform::find_program("node").expect("node on PATH");
        claude.env("PATH", node.parent().unwrap());
        claude
            .arg("--system-prompt-file")
            .arg(r"C:\Users\A Player\AppData\Local\wow-companion\agent-prompt 100% & ^x!.md")
            .args(["--input-format", "stream-json"])
            .args(["--model", "opus", "--tools", ""]);
        let sent: Vec<String> = claude.get_args().map(|arg| arg.to_string_lossy().into_owned()).collect();
        let prompt = "Put \"Moonfire\" on the right bar.\nThen 100% of it & more ^ | <done>\n";
        let prompt = super::claude_input(prompt);
        let mut child = claude
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::piped())
            .spawn()
            .expect("a .cmd is spawned, its arguments escaped for it");
        child.stdin.take().unwrap().write_all(prompt.as_bytes()).unwrap();
        let out = child.wait_with_output().unwrap();
        let got: serde_json::Value = serde_json::from_slice(&out.stdout)
            .unwrap_or_else(|_| panic!("node echoed its arguments (is node on PATH?): {}", String::from_utf8_lossy(&out.stderr)));
        assert_eq!(got["argv"], serde_json::json!(sent));
        assert_eq!(got["stdin"], prompt);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
