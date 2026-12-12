//! Turning what you said into what the addon will do. The agent's rules are
//! `agent/rules.md`, its system prompt.
//!
//! Each conversation runs on the CLI selected in settings.toml. The engine module
//! starts and follows detached rounds. Every engine gets the same character updates,
//! player notes and response schema. The addon executes the resulting steps.

use std::{io, time::SystemTime};
use crate::conversation::{Conversation, Notes};

use crate::jobs::{Sender, COMPACT};
use crate::{data::notes_file, hook::NOTES_CAP};

pub(crate) mod engine;
mod panel;
mod spoken;

pub use spoken::Spoken;

use spoken::{schema, spoken};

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
// Real work (researching and installing an addon, restarting the game, changing
// the addon) takes many tool calls; a short answer still takes one.
const TURNS: &str = "60";

/// What a run tells the player while it works.
pub enum Progress<'a> {
    /// a progress line: what it is doing now
    Doing(&'a str),
    /// its conversation is being compacted (asked for, or at the threshold)
    Compacting,
    /// the compaction is done: the conversation's size now, in tokens
    Compacted(u64),
}

/// Append a thinking round's stream to `think[-<slot>].log`.
pub(super) fn append_thinking_log(slot: &str, job: u64, engine: Option<&str>, body: &str) {
    if let Ok(log) = slot_file(slot, "think", "log") {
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
/// has no idea what "it" was. Each engine resumes its saved thread, and the rules
/// are read afresh with every request.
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
    /// Model override for the default engine.
    pub model: String,
    /// the thinking time's `--model`: settings.toml's `think_<conversation>` (`think_main` for
    /// Main), each conversation's own; empty means `model`
    pub thinking: String,
    /// The engine name and the character context last delivered to it.
    seen: Option<(String, String)>,
    /// the context in the request now in flight, adopted once it succeeds
    offered: Option<(String, String)>,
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
fn slot_file(slot: &str, name: &str, ext: &str) -> io::Result<std::path::PathBuf> {
    let dir = wow_companion_settings::made_dir()?;
    Ok(dir.join(if slot.is_empty() { format!("{name}.{ext}") } else { format!("{name}-{slot}.{ext}") }))
}

/// The character as the conversation's agent reads it: the export, Lua errors
/// and integrations (context.rs), its own file so a conversation's line numbers
/// are the ones it was told.
fn character_file(slot: &str) -> io::Result<std::path::PathBuf> {
    slot_file(slot, "character", "txt")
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

/// Date the topics offered to this thread. The round commits the stamp on success.
fn rules_note(seen: &mut Option<SystemTime>) -> Option<String> {
    let since = seen.replace(SystemTime::now())?;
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

/// Count successful turns supplied with this revision of the conversation's notes.
fn notes_age(seen: &mut Option<Notes>, notes: &std::path::Path) -> Option<String> {
    let previous = seen.take();
    let written = std::fs::metadata(notes).ok()?.modified().ok()?;
    let requests = previous.filter(|last| last.written == written).map_or(1, |last| last.requests + 1);
    *seen = Some(Notes { written, requests });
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
/// The CLI takes one file to append.
fn appended_prompt(slot: &str, seen: &mut Option<Notes>, setup: &str) -> io::Result<std::path::PathBuf> {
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
    let file = slot_file(slot, "agent-prompt", "md")?;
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
        let run = if round == 0 { session.start_thinking(id, &said, &said)? } else { session.start(id, 1, &said, None)? };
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
    /// Resume Main on its selected engine.
    pub fn resumed() -> Self {
        Self::resumed_slot("")
    }

    /// The conversation kept for one trigger slot ("" is the main one).
    pub fn resumed_slot(slot: &str) -> Self {
        // each conversation's own thinking model: a model chosen for one (the player keeps Fable for
        // the trading conversation's thinking alone, 2026-12-08) is no other's
        let key = if slot.is_empty() { "main" } else { slot };
        let thinking = wow_companion_settings::Settings::load().get(&format!("think_{key}")).unwrap_or_default().to_string();
        Session { model: String::new(), thinking, seen: None, offered: None, context: None, answered: None, setup: String::new(), slot: slot.to_string() }
    }

    /// Whether to compact it now, in the background: idle IDLE_COMPACT since its
    /// last answer and past half the point where it would compact in a request.
    pub fn idle_compaction_due(&self) -> bool {
        let (Some((tokens, window)), Some(answered)) = (self.context, self.answered) else { return false };
        answered.elapsed() >= IDLE_COMPACT && tokens * 100 * 2 >= window * AUTOCOMPACT_PCT
    }

    /// A conversation of its own for `think`, begun afresh; `forget` it when done.
    pub fn scratch() -> io::Result<Self> {
        let mut session = Self::resumed_slot(SCRATCH_SLOT);
        session.forget()?;
        Ok(session)
    }

    /// The request as its conversation is told it: the character when it changed since
    /// what this conversation was told (offered now, adopted once answered), and the topic
    /// files changed since its last successful request.
    fn message(&mut self, said: &str, context: Option<String>, engine: &str, state: &mut Conversation) -> io::Result<String> {
        // a compaction is the command alone: a changed character waits for the
        // next request
        let fresh = context.filter(|context| said != COMPACT && !self.seen.as_ref().is_some_and(|(key, last)| state.thread.is_some() && key == engine && last == context));
        let message = match &fresh {
            Some(context) => {
                std::fs::write(character_file(&self.slot)?, context)?;
                format!("<character>\n{}\n</character>\n\n{said}", character_note(context))
            }
            None => said.to_string(),
        };
        let message = match (said != COMPACT).then(|| rules_note(&mut state.rules_seen)).flatten() {
            Some(rules) => format!("{rules}\n\n{message}"),
            None => message,
        };
        self.offered = fresh.map(|context| (engine.to_owned(), context));
        Ok(message)
    }
}

pub(crate) mod execution {
    //! One conversation owner drains its ledger queue, following an existing
    //! round first. Handover waits for owners to leave at durable boundaries.

    use std::{fs, io, path::Path, sync::{RwLock, atomic::{AtomicBool, Ordering}}, thread, time::{Duration, Instant}};
    use crate::{agent, channel::send, context::agent_context, crash, jobs, ledger::{self, Work}, message::Msg, runs::{self, Phase, Run}};
    use wow_companion_voice as voice;

    const PROGRESS_EVERY: Duration = Duration::from_secs(15);
    const PROGRESS_LIMIT: u32 = 16;
    const CONTINUES: u32 = 3;

    static LEAVING: AtomicBool = AtomicBool::new(false);
    static OWNERS: RwLock<()> = RwLock::new(());

    fn leaving() -> bool {
        LEAVING.load(Ordering::Acquire)
    }

    pub(crate) fn hand_over() {
        LEAVING.store(true, Ordering::Release);
        drop(OWNERS.write().unwrap_or_else(|p| p.into_inner()));
    }

    pub(crate) use crate::ledger::{cancel, interrupt};

    /// A committed stop is observed even when it precedes process publication.
    /// No cancellation thread needs a PID or a conversation lock.
    pub(crate) fn begin(addons: &Path, session: &mut agent::Session, deliver: impl Fn(crate::message::Line, bool)) -> io::Result<()> {
        let _owner = OWNERS.read().unwrap_or_else(|p| p.into_inner());
        let slot = session.slot.clone();
        if leaving() { return Ok(()) }
        if ledger::apply_reset(&slot, |engine| session.forget_on(engine))? {
            send(&Msg::new("context").text("slot", &slot).flag("fresh", true));
        }
        while !leaving() {
            let Some(work) = ledger::begin(&slot)? else { break };
            let lead = match &work { Work::Resume(id) => *id, Work::Launch { lead, .. } => *lead };
            let _working = crash::working_on(lead);
            let run = match work {
                Work::Resume(_) => Run::recover(lead, &slot)?,
                Work::Launch { jobs, said, think, .. } => {
                    voice::mark(&format!("agent starting [{slot}]"));
                    let started = match think {
                        Some(note) => session.start_thinking(lead, &note, &said),
                        None => session.start(lead, 0, &said, agent_context(addons)),
                    };
                    let run = match started {
                        Ok(run) => run,
                        Err(err) => { crash::failed(lead, &err.to_string())?; continue }
                    };
                    for id in jobs {
                        send(&Msg::new("progress").flag("started", true).text("text", "thinking")
                            .text("slot", &slot).int("job", id).text("state", "running"));
                    }
                    run
                }
            };
            let result = follow(addons, session, run);
            match result {
                Ok(None) if leaving() => break,
                Ok(None) => runs::finished(lead),
                Ok(Some(line)) => {
                    let reset = ledger::apply_reset(&slot, |engine| session.forget_on(engine));
                    deliver(line, matches!(reset, Ok(true)));
                    runs::finished(lead);
                    reset?;
                }
                Err(err) => crash::failed(lead, &err.to_string())?,
            }
        }
        Ok(())
    }

    fn follow(addons: &Path, session: &mut agent::Session, mut run: Run) -> io::Result<Option<crate::message::Line>> {
        let slot = session.slot.clone();
        let lead = run.job;
        let result = {
            // Progress goes to the window, newest only, every PROGRESS_EVERY at most:
            // each update costs a slot. A line marked `now` (a thinking time's
            // hand-off) goes at once, so the next one cannot replace it unseen. Its own
            // thread, so the agent never waits on the game; it ends the moment the
            // request does, so a reply never waits on it.
            let (tell, heard) = std::sync::mpsc::channel::<(String, bool)>();
            let courier = {
                let slot = session.slot.clone();
                thread::spawn(move || {
                    let mut sent = 0;
                    while let Ok((mut latest, mut now)) = heard.recv() {
                        let due = Instant::now() + PROGRESS_EVERY;
                        while !now {
                            match heard.recv_timeout(due.saturating_duration_since(Instant::now())) {
                                Ok(newer) => (latest, now) = newer,
                                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => break,
                                Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => return,
                            }
                        }
                        if sent < PROGRESS_LIMIT {
                            let progress = Msg::new("progress").text("text", &latest).text("slot", &slot).int("job", lead);
                            send(&progress);
                            sent += 1;
                        }
                    }
                })
            };
            // the window the conversation's size is of, as its last answer reported
            let window = session.context.map(|(_, window)| window);
            let mut progress = |event: agent::Progress| match event {
                agent::Progress::Doing(doing) => {
                    voice::mark(&format!("agent: {}", doing.chars().take(60).collect::<String>()));
                    println!("  ... {doing}");
                    let _ = tell.send((doing.to_string(), false));
                }
                // a compaction is the conversation's state, told at once on the
                // context message, not a progress line waiting its turn
                agent::Progress::Compacting => {
                    println!("  ... compacting the conversation");
                    send(&Msg::new("context").text("slot", &slot).flag("compacting", true));
                }
                agent::Progress::Compacted(tokens) => {
                    println!("  ... compacted to {tokens} tokens");
                    let mut msg = Msg::new("context").text("slot", &slot).int("tokens", tokens);
                    if let Some(window) = window {
                        msg = msg.int("window", window);
                    }
                    send(&msg);
                }
            };
            let result = rounds(addons, session, &mut run, &mut progress, |text| { let _ = tell.send((text, true)); });
            drop(tell);
            let _ = courier.join();
            result
        };
        if !ledger::active(&slot, lead) || result.is_err() {
            run.cancel()?;
        }
        let Some(answer) = result? else { return Ok(None) };
        if let Some((tokens, window)) = session.context {
            send(&Msg::new("context").text("slot", &slot).int("tokens", tokens).int("window", window));
        }
        let line = crate::message::Line::new(&slot, "claude", &answer.say).steps(answer.inbox);
        let look = answer.look && !answer.fresh && slot.is_empty();
        ledger::accept(line, lead, &answer.modules, look, answer.fresh.then_some(run.engine.as_str()))
    }

    fn rounds(addons: &Path, session: &mut agent::Session, run: &mut Run, mut progress: impl FnMut(agent::Progress),
              handoff: impl Fn(String)) -> io::Result<Option<agent::Spoken>> {
        loop {
            let stop = || leaving() || !ledger::active(&run.slot, run.job);
            let result = session.finish(run, &mut progress, stop);
            if stop() { return Ok(None) }
            let (said, context) = match &run.phase {
                Phase::Thinking { then } => {
                    match result {
                        Ok(Some(thought)) => handoff(format!("thought: {}", thought.say)),
                        Ok(None) => return Ok(None),
                        Err(err) if err.kind() == io::ErrorKind::QuotaExceeded => return Err(err),
                        Err(err) => {
                            runs::failed(run.job, &run.slot, &format!("its thinking time: {err}"));
                            handoff(format!("the thinking time failed ({err})"));
                        }
                    }
                    (with_brief(&run.slot, then), agent_context(addons))
                }
                Phase::Turn(_) => {
                    let Some(answer) = result? else { return Ok(None) };
                    if !answer.out_of_steps { return Ok(Some(answer)) }
                    let round = run.round + 1;
                    if round > CONTINUES {
                        return Err(io::Error::other(format!(
                            "ran out of steps {} times in a row; what it did so far stands. Say \"continue\" to carry on.", CONTINUES + 1)));
                    }
                    progress(agent::Progress::Doing(&format!("continuing ({round} of {CONTINUES})")));
                    (jobs::Sender::Companion.said("the step limit ended your last turn before you answered. Carry on where you left off, then answer as usual."), None)
                }
            };
            if stop() { return Ok(None) }
            *run = session.continue_round(run, &said, context)?;
        }
    }

    /// The turn after a thinking time: its request with the brief the thinking left in
    /// the conversation's journal (tools/journal.py's `brief`), so the turn starts from it.
    /// (Found only at the end of `market.py visit`'s long output, it was cut off: a turn
    /// that read only the head of `visit` answered against its own brief.)
    fn with_brief(slot: &str, said: &str) -> String {
        let brief = fs::read_to_string(crate::data::journal(slot)).ok().and_then(|text| serde_json::from_str::<serde_json::Value>(&text).ok());
        match brief.as_ref().and_then(|j| j.get("brief")).and_then(|b| b.get("text")).and_then(|t| t.as_str()) {
            Some(text) => format!("{said}\n\nThe brief your thinking time left:\n{text}"),
            None => said.into(),
        }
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
}
