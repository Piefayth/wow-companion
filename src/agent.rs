//! Turning what you said into what the addon will do. The agent's rules are
//! `agent/rules.md` (Quick's `agent/quick.md` on top of them), its system prompt.
//!
//! Routed through headless `claude -p` rather than the API: no key to manage, it
//! draws on the signed-in subscription, and its file tools suit a channel that is
//! already files. The cost is process startup per utterance: seconds, not
//! milliseconds, so this is a deliberate trade, not an oversight.
//!
//! The answer is constrained by `--json-schema` to `say` plus steps, each one of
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

use serde_json::Value;
use crate::message::Msg;
use crate::jobs::{Sender, COMPACT};
use crate::{data::notes_file, hook::NOTES_CAP};

pub(crate) mod engine;

// Opus by default: Sonnet is quicker and gets chords, bars and multi-step requests
// wrong too often. `run ... agent=sonnet` trades back.
pub const DEFAULT_MODEL: &str = "opus";

/// The quick conversation (L2+R2 with the talk button): chat, links, profession
/// links, a button to press. A faster model at low effort, few turns, a trimmed
/// export, and agent/quick.md on top of the rules.
pub const QUICK_SLOT: &str = wow_companion_voice::Slot::Quick.key();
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
const QUICK_MODEL: &str = "sonnet";
const QUICK_TURNS: &str = "12";

// Real work (researching and installing an addon, restarting the game, changing
// the addon) takes many tool calls; a quick answer still takes one.
const TURNS: &str = "60";

/// The answer's shape, as one line: an npm install's claude.cmd is a batch file, and
/// Rust refuses a batch file an argument holding a line break.
fn schema() -> String {
    serde_json::json!({
      "type": "object",
      "properties": {
        "say":   { "type": "string" },
        "look":  { "type": "boolean" },
        "fresh": { "type": "boolean" },
        "steps": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "kind":  { "type": "string", "enum": ["chat", "send", "macro", "press", "reload", "bar", "lua", "module"] },
              "text":  { "type": "string" },
              "name":  { "type": "string" },
              "body":  { "type": "string" },
              "label": { "type": "string" },
              "macro": { "type": "string" },
              "slot":  { "type": "integer" },
              "what":  { "type": "string", "enum": ["spell", "macro", "item", "empty"] },
              "holds": { "type": "string" },
              "code":  { "type": "string" },
              "remove": { "type": "boolean" },
              "times": { "type": "integer" }
            },
            "required": ["kind"],
            "additionalProperties": false
          }
        }
      },
      "required": ["say", "steps"],
      "additionalProperties": false
    })
    .to_string()
}


/// What the model decided, already checked against what the addon accepts.
pub struct Spoken {
    /// the line to show in the companion window
    pub say: String,
    /// the steps to deliver, or None when nothing should change in game
    pub inbox: Option<crate::message::Msg>,
    /// the agent wants to see its steps' results: call it again after the reload
    pub look: bool,
    /// the player asked to start this conversation over: after this answer it
    /// begins anew
    pub fresh: bool,
    /// `module` steps, stored in modules/ before sending: name, and code or None
    /// to remove (src/modules.rs)
    pub modules: Vec<(String, Option<String>)>,

    /// the request ran out of steps before answering: nothing to deliver, the
    /// conversation can be told to carry on
    pub out_of_steps: bool,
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
    /// the thinking time's `--model` (`think` in settings.toml); empty means `model`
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

/// The topic files in agent/ (all but the core, which the system prompt rereads at every
/// request) changed since this conversation's last request, as a line for its message;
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
        .filter(|entry| entry.file_name() != "rules.md" && entry.path().extension().is_some_and(|ext| ext == "md"))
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

/// The system prompt's second half, written for each run: Quick's own rules,
/// which conversation this is (its name as the player gave it, and its key),
/// the player's profile, the conversation's notes, and where their character is.
/// The CLI takes one file to append. `seen`: whose `notes-seen` file counts the requests
/// (the conversation's, or its thread's on another engine, engine.rs).
fn appended_prompt(slot: &str, seen: &str, quick: Option<&std::path::Path>, setup: &str) -> io::Result<std::path::PathBuf> {
    let mut text = String::new();
    if let Some(quick) = quick {
        text.push_str(&std::fs::read_to_string(quick)?);
        text.push_str("\n\n");
    }
    text.push_str(&format!(
        "# This conversation\n\n{} (key `{}`)\n\n",
        crate::settings_page::name(slot),
        wow_companion_voice::Slot::named(&slot)
    ));
    text.push_str("# The player's profile (player/profile.md)\n\n");
    text.push_str(
        &std::fs::read_to_string(crate::context::profile())
            .unwrap_or_else(|_| "(none yet: player/profile.md does not exist)".to_string()),
    );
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

fn save_thread(slot: &str, thread: &str) {
    if let Some(file) = thread_file(slot) {
        let _ = std::fs::write(file, thread);
    }
}

/// The CLI as every agent of ours runs it, a request or a thinking session: the hooks,
/// the companion's exe, the conversation, no CLAUDE.md, every tool up front, no MCP, no
/// prompts, the repo as its folder, the message on stdin.
fn command(slot: &str) -> io::Result<Command> {
    Ok(command_of(&wow_companion_settings::platform::claude()?, slot))
}

/// `command` on the program `claude` (claude.exe, or an npm install's claude.cmd).
fn command_of(claude: &std::path::Path, slot: &str) -> Command {
    let mut claude = Command::new(claude);
    // the companion's own exe, for the strip reader the rules have the agent
    // start: this running copy, so a reader never locks the build itself
    if let Ok(exe) = std::env::current_exe() {
        // hook.rs: nothing started in the background, no fetch of a silent site
        claude.arg("--settings").arg(crate::hook::settings(&exe));
        claude.env("WOW_COMPANION_EXE", exe);
    }
    // its conversation, for the strip asks it makes (src/strip.rs ask)
    claude.env(crate::hook::SLOT_ENV, slot);
    // a conversation compacts at a fifth of the window (about 200k tokens of
    // 1M) rather than near its end, where an agent works worse and every step
    // rereads it all (measured: honoured by --print on a resumed session)
    claude.env("CLAUDE_AUTOCOMPACT_PCT_OVERRIDE", AUTOCOMPACT_PCT.to_string());
    // every tool's definition up front: a dozen tools need no deferring
    claude.env("ENABLE_TOOL_SEARCH", "false");
    // no CLAUDE.md, the repo's or the user's: they are the developers', and the
    // agent's rules are its system prompt (game code: docs/game-code-rules.md)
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
    claude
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
        Session { model: String::new(), thinking: String::new(), thread, seen: None, offered: None, context: None, answered: None, setup: String::new(), slot: slot.to_string() }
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
        let mut claude = command(&self.slot)?;
        if let Some(thread) = &self.thread {
            claude.args(["--resume", thread]);
        }
        // The rules (agent/rules.md; Quick's agent/quick.md, the profile and where
        // the character is appended) go out on every request, read by the CLI from
        // the files, unrecorded: an edit applies at the next request, with no
        // build. With the default snapshot a resumed conversation keeps the rules
        // it began with and silently ignores new ones (measured).
        let rules = wow_companion_settings::home().join("agent");
        claude.arg("--system-prompt-file").arg(rules.join("rules.md")).args(["--system-prompt-snapshot", "off"]);
        let quick = self.slot == QUICK_SLOT;
        let quick_rules = rules.join("quick.md");
        claude.arg("--append-system-prompt-file").arg(appended_prompt(&self.slot, &self.slot, quick.then_some(quick_rules.as_path()), &self.setup)?);
        // measured on 22 past requests replayed at each (2026-11-22): high answered
        // no better than medium and took 86 s to its 48 (median); low was no faster
        // and answered worse. Named, not left to the CLI's default.
        claude.args(["--effort", if quick { "low" } else { "medium" }]);
        let model = if quick { QUICK_MODEL } else if self.model.is_empty() { DEFAULT_MODEL } else { &self.model };
        claude
            // streamed, so the player sees what it is doing; the last event is
            // the same result the plain json format would have printed
            .args(["--output-format", "stream-json", "--verbose"])
            .args(["--json-schema", &schema()])
            .args(["--model", model])
            .args(["--max-turns", if quick { QUICK_TURNS } else { TURNS }])
            // who writes a journal entry (tools/journal.py)
            .env(ROUND_ENV, format!("turn {model}"));
        crate::runs::start(job, &self.slot, round, false, claude, &message)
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
        let mut claude = command(&self.slot)?;
        claude
            .arg("--system-prompt-file")
            .arg(rules.join("think.md"))
            .args(["--system-prompt-snapshot", "off"])
            .arg("--append-system-prompt-file")
            .arg(appended_prompt(&self.slot, &self.slot, None, &self.setup)?)
            .args(["--effort", "high", "--model", model, "--max-turns", TURNS])
            .args(["--output-format", "stream-json", "--verbose"])
            .args(["--json-schema", &schema()])
            .env(ROUND_ENV, format!("thinking {model}"));
        crate::runs::start(job, &self.slot, 0, true, claude, said)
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
        let Some(answer) = read(run, progress, leave)? else { return Ok(None) };
        if run.thinking {
            if let (Some(log), Ok(stream)) = (slot_file(&self.slot, "think", "log"), crate::runs::transcript(run)) {
                use std::io::Write as _;
                if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(log) {
                    let _ = file.write_all(format!("\n=== thinking time, job {} ===\n{}", run.job, kept(&stream)).as_bytes());
                }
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

/// What a run tells the player while it works.
pub enum Progress<'a> {
    /// a progress line: what it is doing now
    Doing(&'a str),
    /// its conversation is being compacted (asked for, or at the threshold)
    Compacting,
    /// the compaction is done: the conversation's size now, in tokens
    Compacted(u64),
}

struct Answer {
    spoken: Spoken,
    thread: Option<String>,
    /// the conversation's size at the turn's last call, and the model's window
    context: Option<(u64, u64)>,
}

/// One line for the player about a tool call: what, not how. None for a call
/// with nothing to say to them: a command the agent gave no description (its
/// first line is `python - <<'EOF'` or `cd \`), a tool they would not know.
fn describe(tool: &str, input: &Value) -> Option<String> {
    let get = |key: &str| input.get(key).and_then(Value::as_str).unwrap_or("");
    let short = |text: &str| -> String {
        let text = text.lines().next().unwrap_or("").trim();
        if text.chars().count() > 70 { format!("{}...", text.chars().take(70).collect::<String>()) } else { text.to_string() }
    };
    let file = |path: &str| path.rsplit(['/', '\\']).next().unwrap_or(path).to_string();
    Some(match tool {
        "Read" => format!("reading {}", file(get("file_path"))),
        "Grep" => format!("searching for {}", short(get("pattern"))),
        "Glob" => format!("looking for {}", short(get("pattern"))),
        "WebSearch" => format!("searching the web: {}", short(get("query"))),
        "WebFetch" => format!("reading {}", short(get("url").trim_start_matches("https://"))),
        "Edit" | "Write" | "MultiEdit" => format!("editing {}", file(get("file_path"))),
        "Bash" | "PowerShell" if !get("description").is_empty() => format!("running: {}", short(get("description"))),
        "Agent" | "Task" => format!("asking a helper: {}", short(get("description"))),
        _ => return None,
    })
}

/// `12345` as `12,345`.
fn grouped(n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::new();
    for (i, c) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push(',');
        }
        out.push(c);
    }
    out
}

/// A run's stream without its partial events (each token of text and reasoning as it
/// streamed): the whole messages hold the same, and the log stays readable.
fn kept(stream: &str) -> String {
    stream.lines().filter(|line| !line.starts_with("{\"type\":\"stream_event\"")).map(|line| format!("{line}\n")).collect()
}

/// The last whole sentence of a reasoning summary still being written, at most
/// about 110 characters; None before the first one ends.
fn latest_sentence(text: &str) -> Option<String> {
    let mut end = None;
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    for (i, &(at, c)) in chars.iter().enumerate() {
        let next = chars.get(i + 1).map(|&(_, n)| n);
        if (matches!(c, '.' | '?' | '!' | ':') && next.map_or(false, char::is_whitespace)) || c == '\n' {
            end = Some(at + c.len_utf8());
        }
    }
    let upto = &text[..end?];
    let start = upto.trim_end().trim_end_matches(['.', '?', '!', ':', '\n']).rfind(['.', '?', '!', ':', '\n']).map_or(0, |at| at + 1);
    let sentence = upto[start..].trim().trim_matches(['*', '#', '-', ' ']).trim();
    if sentence.len() < 12 {
        return None;
    }
    Some(if sentence.chars().count() > 110 { format!("{}…", sentence.chars().take(109).collect::<String>().trim_end()) } else { sentence.to_string() })
}

/// `939,512` as `940k`.
fn thousands(tokens: u64) -> String {
    format!("{}k", (tokens + 500) / 1000)
}

/// Whether a result carries the schema'd answer.
fn answers(result: &Value) -> bool {
    matches!(result.get("structured_output"), Some(Value::Object(_)))
}

fn read(run: &crate::runs::Run, progress: impl FnMut(Progress), leave: impl Fn() -> bool) -> io::Result<Option<Answer>> {
    read_stream(|line| crate::runs::follow(run, leave, line), || crate::runs::complaints(run), progress)
}

/// The run's memory limit, when its tree reached it (src/runs.rs, Contained):
/// first in any error, being the likeliest cause of the rest.
fn memory_limit(ending: crate::runs::Ending) -> Option<String> {
    (ending.refused > 0).then(|| format!("memory limit: {} allocations refused (src/runs.rs: EACH_GB a process, TOTAL_GB the run)", ending.refused))
}

/// Why a round ended with no result, from all it left: its memory limit if it
/// reached it, how its process exited, what it wrote to stderr, and the last lines
/// of its output that were not the stream's JSON. A process the system ended (out
/// of memory, 2026-12-05) leaves only its exit code.
fn no_result(ending: crate::runs::Ending, complaints: &str, unread: &[String]) -> String {
    format!("claude gave no result: {}", why_none(ending, complaints, unread))
}

/// `no_result`'s reasons, joined.
fn why_none(ending: crate::runs::Ending, complaints: &str, unread: &[String]) -> String {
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
    why.join("; ")
}

/// The last 600 characters of `text`, where its newest words are.
fn tail(text: &str) -> String {
    let count = text.chars().count();
    if count <= 600 { text.to_string() } else { format!("...{}", text.chars().skip(count - 600).collect::<String>()) }
}

/// A run's answer from its stream, each line handed in by `follow` (the run's
/// file as it is written; a fixture in the tests), `complaints` its stderr.
fn read_stream(
    follow: impl FnOnce(&mut dyn FnMut(&str)) -> io::Result<crate::runs::Followed>,
    complaints: impl FnOnce() -> String,
    mut progress: impl FnMut(Progress),
) -> io::Result<Option<Answer>> {
    let mut envelope: Option<Value> = None;
    // the conversation's size at each call, and the model the turn runs on
    let (mut size, mut model): (Option<u64>, Option<String>) = (None, None);
    // a compaction in the turn, asked for or automatic: its size before and after
    let mut compacted: Option<(u64, u64, bool)> = None;
    // Signs of life between steps (the player, 2026-12-03: a line unchanged for 20
    // minutes looked hung): the reasoning's size as it grows (the stream carries its
    // token count, never its words) on the last step's line (no timer of a step's
    // own: the window's clock for the whole run is the one timer, the player 2026-12-03), at most one every LIVE so the strip is not flooded.
    const LIVE: std::time::Duration = std::time::Duration::from_secs(10);
    let mut last_line = String::new();
    let mut live_at = std::time::Instant::now();
    // the steps under way (tool call id, its line): several run at once (a helper's
    // searches and pages), and one line alone hid the rest (the player, 2026-12-03)
    let mut running: Vec<(String, String)> = Vec::new();
    // the reasoning's summary as it streams, and when it last grew: while it grows
    // its latest sentence is the line, and the word count only stands in without it
    let mut thought = String::new();
    let mut thought_at: Option<std::time::Instant> = None;
    let summary = |running: &Vec<(String, String)>| -> Option<String> {
        let (_, newest) = running.last()?;
        Some(if running.len() == 1 { newest.clone() } else { format!("{} steps at once · newest: {newest}", running.len()) })
    };
    // the newest lines that were not the stream's JSON: a CLI's own words before it exits
    let mut unread: Vec<String> = Vec::new();
    let followed = follow(&mut |line: &str| {
        let Ok(event) = serde_json::from_str::<Value>(line) else {
            if !line.trim().is_empty() {
                if unread.len() == 5 {
                    unread.remove(0);
                }
                unread.push(line.to_string());
            }
            return;
        };
        match (event.get("type").and_then(Value::as_str), event.get("subtype").and_then(Value::as_str)) {
            (Some("system"), Some("init")) => {
                model = event.get("model").and_then(Value::as_str).map(str::to_string);
            }
            (Some("system"), Some("status")) if event.get("status").and_then(Value::as_str) == Some("compacting") => {
                progress(Progress::Compacting);
            }
            (Some("system"), Some("thinking_tokens")) => {
                let tokens = event.get("estimated_tokens").and_then(Value::as_u64).unwrap_or(0);
                let quiet = thought_at.map_or(true, |at| at.elapsed() >= LIVE * 3);
                if quiet && live_at.elapsed() >= LIVE && tokens >= 200 {
                    live_at = std::time::Instant::now();
                    let words = format!("reasoning, ~{} words", grouped(tokens * 3 / 4 / 50 * 50));
                    let shown = if last_line.is_empty() { words } else { format!("{last_line} · then {words}") };
                    progress(Progress::Doing(&shown));
                }
            }
            (Some("stream_event"), _) => {
                let kind = |key: &str| event.pointer(&format!("/event/{key}/type")).and_then(Value::as_str);
                if kind("content_block") == Some("thinking") {
                    thought.clear();
                }
                if kind("delta") == Some("thinking_delta") {
                    thought.push_str(event.pointer("/event/delta/thinking").and_then(Value::as_str).unwrap_or(""));
                    thought_at = Some(std::time::Instant::now());
                    if live_at.elapsed() >= LIVE {
                        if let Some(sentence) = latest_sentence(&thought) {
                            live_at = std::time::Instant::now();
                            progress(Progress::Doing(&format!("thinking: {sentence}")));
                        }
                    }
                }
            }
            (Some("user"), _) => {
                let content = event.pointer("/message/content").and_then(Value::as_array);
                let before = running.len();
                for part in content.into_iter().flatten() {
                    if let Some(id) = part.get("tool_use_id").and_then(Value::as_str) {
                        running.retain(|(r, _)| r != id);
                    }
                }
                // a step finished while others still run: say how many are left
                if running.len() < before && running.len() > 1 {
                    if let Some(shown) = summary(&running) {
                        progress(Progress::Doing(&shown));
                        last_line = shown;
                    }
                }
            }
            (Some("system"), Some("compact_boundary")) => {
                let count = |key: &str| event.pointer(&format!("/compact_metadata/{key}")).and_then(Value::as_u64).unwrap_or(0);
                let manual = event.pointer("/compact_metadata/trigger").and_then(Value::as_str) == Some("manual");
                compacted = Some((count("pre_tokens"), count("post_tokens"), manual));
                size = Some(count("post_tokens"));
                progress(Progress::Compacted(count("post_tokens")));
            }
            (Some("assistant"), _) => {
                if let Some(usage) = event.pointer("/message/usage") {
                    let count = |key: &str| usage.get(key).and_then(Value::as_u64).unwrap_or(0);
                    size = Some(count("input_tokens") + count("cache_read_input_tokens") + count("cache_creation_input_tokens"));
                }
                let content = event.pointer("/message/content").and_then(Value::as_array);
                for part in content.into_iter().flatten() {
                    match part.get("type").and_then(Value::as_str) {
                        Some("tool_use") => {
                            let name = part.get("name").and_then(Value::as_str).unwrap_or("");
                            // the answer itself arrives as this tool; it is not progress
                            if name != "StructuredOutput" {
                                if let Some(line) = describe(name, part.get("input").unwrap_or(&Value::Null)) {
                                    let id = part.get("id").and_then(Value::as_str).unwrap_or("").to_string();
                                    running.push((id, line));
                                    let shown = summary(&running).unwrap_or_default();
                                    progress(Progress::Doing(&shown));
                                    last_line = shown;
                                    live_at = std::time::Instant::now();
                                }
                            }
                        }
                        Some("text") => {
                            let text = part.get("text").and_then(Value::as_str).unwrap_or("").trim();
                            if !text.is_empty() {
                                let first = text.lines().next().unwrap_or(text);
                                progress(Progress::Doing(first));
                                last_line = first.chars().take(70).collect();
                                live_at = std::time::Instant::now();
                            }
                        }
                        _ => {}
                    }
                }
            }
            // The answer is the result that carries one (the schema'd reply). A
            // turn can hold others: a stale notice in a resumed session woke it
            // first and gave an empty result, and the real answer came second
            // (R1, 2026-11-12). Until one carries an answer the latest stands, so
            // a run that ends in an error still reports it; the rest are logged.
            (Some("result"), _) if envelope.as_ref().map_or(true, |kept| !answers(kept)) => envelope = Some(event),
            (Some("result"), _) => {
                let later = event.get("result").and_then(Value::as_str).unwrap_or("");
                println!("  a later result from the same turn, not delivered: {}", later.chars().take(160).collect::<String>());
            }
            _ => {}
        }
    })?;
    let ending = match followed {
        crate::runs::Followed::Left => return Ok(None),
        crate::runs::Followed::Ended(ending) => ending,
    };
    let envelope = envelope.ok_or_else(|| io::Error::other(no_result(ending, &complaints(), &unread)))?;
    let thread = envelope.get("session_id").and_then(Value::as_str).map(str::to_string);
    // the window is the turn's own model's (its helpers' models are listed too)
    let window = model.and_then(|model| envelope.pointer(&format!("/modelUsage/{model}/contextWindow"))?.as_u64());
    let context = size.zip(window);
    // the step limit is not a fault: the work so far stands and the conversation
    // can carry on (the companion does, a few times). The result names it.
    if envelope.get("subtype").and_then(Value::as_str) == Some("error_max_turns") {
        let spoken = Spoken { say: String::new(), inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: true };
        return Ok(Some(Answer { spoken, thread, context }));
    }
    if envelope.get("is_error").and_then(Value::as_bool) == Some(true) {
        // its own words and the API's status; the whole envelope is in the failed run's files
        let said = envelope.get("result").and_then(Value::as_str).unwrap_or("").trim();
        let reason = envelope.get("terminal_reason").or(envelope.get("subtype")).and_then(Value::as_str).unwrap_or("");
        let status = envelope.get("api_error_status").and_then(Value::as_u64).map(|status| format!(", API status {status}")).unwrap_or_default();
        let limit = memory_limit(ending).map(|limit| format!("{limit}; ")).unwrap_or_default();
        return Err(io::Error::other(format!("{limit}claude reported an error: {said} ({reason}{status})")));
    }
    // a compaction asked for (COMPACT) answers with what it did
    if let (false, Some((before, after, true))) = (answers(&envelope), compacted) {
        let say = format!("Compacted: {} to {} tokens.", thousands(before), thousands(after));
        let spoken = Spoken { say, inbox: None, look: false, fresh: false, modules: Vec::new(), out_of_steps: false };
        return Ok(Some(Answer { spoken, thread, context }));
    }
    // `structured_output` is the schema'd answer already parsed; `result` carries
    // the same thing as a JSON string. Prefer the former, fall back to the latter.
    let command: Value = match envelope.get("structured_output") {
        Some(Value::Object(fields)) => Value::Object(fields.clone()),
        _ => match envelope.get("result") {
            Some(Value::String(text)) => serde_json::from_str(text).map_err(|err| {
                io::Error::other(format!("result wasn't the schema: {err}: {text}"))
            })?,
            _ => return Err(io::Error::other(format!("no usable output in {envelope}"))),
        },
    };

    Ok(Some(Answer { spoken: spoken(&command)?, thread, context }))
}

/// The answer's fields (`say`, `steps`, `look`, `fresh`) as what the game is sent, each
/// step checked against what the addon's dispatch accepts.
fn spoken(command: &Value) -> io::Result<Spoken> {
    let say = field(command, "say")?.to_string();
    let steps = match command.get("steps") {
        Some(Value::Array(steps)) => steps.as_slice(),
        None => &[],
        Some(other) => return Err(io::Error::other(format!("steps isn't a list: {other}"))),
    };
    let buttons = steps
        .iter()
        .filter(|step| matches!(step.get("kind").and_then(Value::as_str), Some("press" | "reload")))
        .count();
    if buttons > 1 {
        return Err(io::Error::other("more than one button in one answer; only one can be offered"));
    }
    let mut built = steps.iter().map(step_inbox).collect::<io::Result<Vec<Msg>>>()?;
    let modules = steps
        .iter()
        .filter(|step| step.get("kind").and_then(Value::as_str) == Some("module"))
        .filter_map(|step| {
            let name = step.get("name").and_then(Value::as_str)?.to_string();
            let removed = step.get("remove").and_then(Value::as_bool) == Some(true);
            let code = if removed { None } else { step.get("code").and_then(Value::as_str).map(str::to_string) };
            Some((name, code))
        })
        .collect();
    let look = command.get("look").and_then(Value::as_bool) == Some(true);
    let fresh = command.get("fresh").and_then(Value::as_bool) == Some(true);
    // an answer's button replaces its conversation's last; one without a button takes
    // the last away (a Reload left standing was pressed after the answer asked for no
    // reload, 2026-11-28). Looking needs a reload, and a reload needs the player's press.
    if buttons == 0 {
        built.push(Msg::new(if look { "reload" } else { "unoffer" }));
    }
    // several steps still ride in one message: one bell, applied in order
    let inbox = match built.len() {
        0 => None,
        1 => built.pop(),
        _ => Some(Msg::new("batch").list("steps", built)),
    };
    Ok(Spoken { say, inbox, look, fresh, modules, out_of_steps: false })
}

/// One step as the message the addon's dispatch accepts.
fn step_inbox(command: &Value) -> io::Result<Msg> {
    Ok(match field(command, "kind")? {
        "chat" => crate::message::chat_line(field(command, "text")?),
        "send" => {
            let send = Msg::new("send").text("text", field(command, "text")?);
            match command.get("label").and_then(Value::as_str) {
                Some(label) => send.text("label", label),
                None => send,
            }
        }
        "macro" => Msg::new("macro").text("name", field(command, "name")?).text("body", field(command, "body")?),
        "press" => {
            let press = Msg::new("press").text("label", field(command, "label")?).text("macro", field(command, "macro")?);
            // how many presses the button lasts; 0 keeps it until the next answer
            match command.get("times").and_then(Value::as_i64) {
                Some(times) => press.int("times", times.max(0)),
                None => press,
            }
        }
        "reload" => Msg::new("reload"),
        "lua" => Msg::new("lua").text("code", field(command, "code")?),
        "module" => {
            let module = Msg::new("module").text("name", field(command, "name")?);
            if command.get("remove").and_then(Value::as_bool) == Some(true) {
                module.flag("remove", true)
            } else {
                module.text("code", field(command, "code")?)
            }
        }
        "bar" => {
            let slot = command
                .get("slot")
                .and_then(Value::as_u64)
                .filter(|slot| (1..=1024).contains(slot))
                .ok_or_else(|| io::Error::other(format!("no usable slot in {command}")))?;
            let what = field(command, "what")?;
            let name = if what == "empty" { "" } else { field(command, "name")? };
            // what the agent believes the slot holds; the addon refuses a slot holding
            // anything else (Steps.lua), and one without it
            let bar = Msg::new("bar").int("slot", slot).text("what", what).text("name", name);
            match command.get("holds").and_then(Value::as_str) {
                Some(holds) => bar.text("holds", holds),
                None => bar,
            }
        }
        other => return Err(io::Error::other(format!("unknown kind {other:?}"))),
    })
}

fn field<'a>(command: &'a Value, name: &str) -> io::Result<&'a str> {
    command
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| io::Error::other(format!("no {name} in {command}")))
}

#[cfg(test)]
mod tests {
    use super::character_note;
    use super::{Session, IDLE_COMPACT};

    /// A run's stream as `read_stream` takes it: each fixture line in order,
    /// then how the follow ended.
    fn read_fixture(lines: &[&str], left: bool) -> (std::io::Result<Option<super::Answer>>, Vec<String>) {
        let mut said = Vec::new();
        let answer = super::read_stream(
            |line| {
                for text in lines {
                    line(text);
                }
                Ok(if left { crate::runs::Followed::Left } else { crate::runs::Followed::Ended(crate::runs::Ending { exit: Some(0xC000_012D), refused: 0 }) })
            },
            || "its stderr".to_string(),
            |progress| {
                if let super::Progress::Doing(text) = progress {
                    said.push(text.to_string());
                }
            },
        );
        (answer, said)
    }

    /// A bar step carries what the agent believes the slot holds to the addon, which
    /// refuses a slot holding anything else (Steps.lua; tools/test_bar_step.py).
    #[test]
    fn a_bar_step_carries_what_the_slot_holds() {
        let step = serde_json::json!({ "kind": "bar", "slot": 25, "what": "spell", "name": "Wrath", "holds": "macro Forms" });
        let lua = super::step_inbox(&step).unwrap().lua();
        assert!(lua.contains("macro Forms") && lua.contains("Wrath"), "{lua}");
        let bare = serde_json::json!({ "kind": "bar", "slot": 25, "what": "empty" });
        assert!(!super::step_inbox(&bare).unwrap().has("holds"));
    }

    const INIT: &str = r#"{"type":"system","subtype":"init","model":"m"}"#;
    const READS: &str = r#"{"type":"assistant","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":90},"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"S:/x/StanceBar.lua"}}]}}"#;

    /// A turn woken first by a stale notice gives an empty result, then the
    /// real one: the answer is the one that carries the schema'd reply, its
    /// steps built, the conversation's size and window kept, and what it did
    /// said as it went.
    #[test]
    fn the_answer_is_the_result_that_carries_one() {
        let empty = r#"{"type":"result","subtype":"success","result":"","session_id":"s0"}"#;
        let real = r#"{"type":"result","subtype":"success","session_id":"s1","structured_output":{"say":"Done.","steps":[{"kind":"chat","text":"hi"}]},"modelUsage":{"m":{"contextWindow":200000}}}"#;
        let (answer, said) = read_fixture(&[INIT, READS, empty, real], false);
        let answer = answer.unwrap().unwrap();
        assert_eq!(answer.spoken.say, "Done.");
        assert!(answer.spoken.inbox.is_some() && !answer.spoken.out_of_steps);
        assert_eq!(answer.thread.as_deref(), Some("s1"));
        assert_eq!(answer.context, Some((100, 200000)));
        assert_eq!(said, ["reading StanceBar.lua"]);
    }

    /// The step limit is no fault: the work stands, marked out of steps.
    #[test]
    fn a_turn_out_of_steps_is_not_an_error() {
        let limit = r#"{"type":"result","subtype":"error_max_turns","is_error":true,"session_id":"s2"}"#;
        let answer = read_fixture(&[INIT, limit], false).0.unwrap().unwrap();
        assert!(answer.spoken.out_of_steps && answer.spoken.say.is_empty());
    }

    /// No result at all is an error naming how the process exited, what it wrote
    /// to stderr and its output that was not JSON; a copy that handed over has no
    /// answer to give.
    #[test]
    fn no_result_is_an_error_and_a_copy_that_left_answers_nothing() {
        let err = read_fixture(&[INIT, "Error: out of memory", READS], false).0.err().unwrap().to_string();
        for part in ["0xC000012D", "its stderr", "Error: out of memory"] {
            assert!(err.contains(part), "{part} in {err}");
        }
        assert!(read_fixture(&[INIT], true).0.unwrap().is_none());
    }

    /// A process that died with nothing to say still says how it exited, and
    /// that stderr was empty: never an empty reason (2026-12-05).
    #[test]
    fn a_silent_death_still_says_why() {
        let ended = |exit, refused| crate::runs::Ending { exit, refused };
        assert_eq!(super::no_result(ended(Some(1), 0), "", &[]), "claude gave no result: it exited with 1; nothing on stderr");
        assert_eq!(super::no_result(ended(None, 0), " \n", &[]), "claude gave no result: its exit code could not be read; nothing on stderr");
        // a run that reached its memory limit says so first
        let limited = super::no_result(ended(Some(0xC000_0005), 3), "", &[]);
        assert!(limited.starts_with("claude gave no result: memory limit: 3 allocations refused"), "{limited}");
        assert!(limited.ends_with("it exited with 0xC0000005; nothing on stderr"), "{limited}");
    }

    /// An error the CLI reports is said by its own words and status, not the
    /// whole envelope (an unknown model, measured 2026-12-05).
    #[test]
    fn a_reported_error_is_said_in_its_own_words() {
        let error = r#"{"type":"result","subtype":"success","is_error":true,"terminal_reason":"api_error","api_error_status":404,"result":"There's an issue with the selected model (m)."}"#;
        let err = read_fixture(&[INIT, error], false).0.err().unwrap().to_string();
        assert_eq!(err, "claude reported an error: There's an issue with the selected model (m). (api_error, API status 404)");
    }

    /// Two buttons in one answer are refused: only one can be offered.
    #[test]
    fn two_buttons_in_one_answer_are_refused() {
        let two = r#"{"type":"result","subtype":"success","structured_output":{"say":"x","steps":[{"kind":"reload"},{"kind":"reload"}]}}"#;
        assert!(read_fixture(&[INIT, two], false).0.is_err());
    }

    #[test]
    fn latest_sentence_is_the_last_whole_one() {
        use super::latest_sentence;
        assert_eq!(latest_sentence("Checking the salmon by auction"), None);
        let text = "Two things turned up: someone bought raw salmon overnight. I'm checking both by auction ID now. Then the Bat";
        assert_eq!(latest_sentence(text).as_deref(), Some("I'm checking both by auction ID now."));
        assert_eq!(latest_sentence("**Weighing the post**\n\nThe floor is 3s 85c").as_deref(), Some("Weighing the post"));
    }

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
        let mut claude = super::command_of(&program, "main");
        // node's folder alone: cargo's test PATH outgrows the 8191 characters cmd.exe
        // expands, and cmd then finds nothing
        let node = wow_companion_settings::platform::find_program("node").expect("node on PATH");
        claude.env("PATH", node.parent().unwrap());
        claude
            .arg("--system-prompt-file")
            .arg(r"C:\Users\A Player\AppData\Local\wow-companion\agent-prompt 100% & ^x!.md")
            .args(["--json-schema", &super::schema()])
            .args(["--model", "opus", "--tools", ""]);
        let sent: Vec<String> = claude.get_args().map(|arg| arg.to_string_lossy().into_owned()).collect();
        let prompt = "Put \"Moonfire\" on the right bar.\nThen 100% of it & more ^ | <done>\n";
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
