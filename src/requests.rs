//! Requests to the agent: asking, progress, auto-continue, cancels and stops,
//! typed requests.

use super::*;
use crate::message::{job_entry, Line, Msg};

// how often the window hears what the agent is doing, and how many times per
// request at most: every update spends one of the session's 512 bells, and the
// game's slot that reads it
pub(crate) const PROGRESS_EVERY: Duration = Duration::from_secs(15);
pub(crate) const PROGRESS_LIMIT: u32 = 16;
// how many times a request that ran out of steps carries on by itself
pub(crate) const CONTINUES: u32 = 3;
/// Request threads alive, from the words arriving (or typed) to the reply sent:
/// an exit waits for none (lifecycle::idle). A thread, not a job: a job ends
/// before its reply goes out, so the race with a cancel is decided once.
pub(crate) static IN_FLIGHT: AtomicUsize = AtomicUsize::new(0);
/// One request thread, counted in IN_FLIGHT from `start` until it is dropped,
/// however the thread ends.
pub(crate) struct InFlight;

impl InFlight {
    pub(crate) fn start() -> InFlight {
        IN_FLIGHT.fetch_add(1, Ordering::SeqCst);
        InFlight
    }
}

impl Drop for InFlight {
    fn drop(&mut self) {
        IN_FLIGHT.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Request threads following an agent's run (src/runs.rs), delivery included:
/// an exit need not wait for them, since the next companion follows the run.
pub(crate) static FOLLOWING: AtomicUsize = AtomicUsize::new(0);

struct Following;

impl Following {
    fn start() -> Following {
        FOLLOWING.fetch_add(1, Ordering::SeqCst);
        Following
    }
}

impl Drop for Following {
    fn drop(&mut self) {
        FOLLOWING.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Request threads waiting behind another request in their conversation, their
/// words on disk (runs::queue): an exit need not wait for them either.
pub(crate) static WAITING: AtomicUsize = AtomicUsize::new(0);

pub(crate) struct Waiting;

impl Waiting {
    pub(crate) fn start() -> Waiting {
        WAITING.fetch_add(1, Ordering::SeqCst);
        Waiting
    }
}

impl Drop for Waiting {
    fn drop(&mut self) {
        WAITING.fetch_sub(1, Ordering::SeqCst);
    }
}

/// This copy is leaving (a restart's hand-over, `stop`, the game closing):
/// followers leave their runs to the next companion, and no reply goes out from
/// here once it is set. `delivering` counts replies on their way out, which
/// finish first.
struct Handover {
    leaving: bool,
    delivering: usize,
}

static HANDOVER: Mutex<Handover> = Mutex::new(Handover { leaving: false, delivering: 0 });

fn handover() -> std::sync::MutexGuard<'static, Handover> {
    HANDOVER.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

pub(crate) fn leaving() -> bool {
    handover().leaving
}

/// A reply on its way out; None once this copy is leaving (the next one
/// delivers it).
struct Delivering;

impl Delivering {
    fn begin() -> Option<Delivering> {
        let mut state = handover();
        if state.leaving {
            return None;
        }
        state.delivering += 1;
        Some(Delivering)
    }
}

impl Drop for Delivering {
    fn drop(&mut self) {
        handover().delivering -= 1;
    }
}

/// Leave every run to the next companion: from now nothing is delivered from
/// here; returns once the replies on their way out have gone and every
/// follower has let go of its run.
pub(crate) fn hand_over() {
    handover().leaving = true;
    while handover().delivering > 0 || FOLLOWING.load(Ordering::SeqCst) > 0 {
        thread::sleep(Duration::from_millis(20));
    }
}

/// The main conversation's agent waiting to look: when it asked (the save's
/// time then), until a reload changes it. On disk, so a companion that takes
/// over goes on waiting.
fn look_file() -> Option<PathBuf> {
    companion_dir().ok().map(|dir| dir.join("looking.txt"))
}

fn looking() -> Option<Option<u128>> {
    let text = fs::read_to_string(look_file()?).ok()?;
    Some(text.trim().parse().ok())
}

/// The agent asked to look: its next turn comes after the reload.
pub(crate) fn look_after_reload(addons: &Path) {
    if let Some(file) = look_file() {
        let since = session_began(addons).map(|millis| millis.to_string()).unwrap_or_default();
        if let Err(err) = fs::write(&file, since) {
            eprintln!("  the look could not be remembered ({}): {err}", file.display());
        }
    }
}

/// A new request in the main conversation supersedes a look still waiting.
pub(crate) fn stop_looking() {
    if let Some(file) = look_file() {
        let _ = fs::remove_file(file);
    }
}

/// The other half of looking. The agent ran something and asked to see what it
/// did; the only way results reach disk is a reload, which the player was offered
/// as a button. When the save lands, hand the agent the refreshed context and let
/// it carry on, so one press is all the player does.
pub(crate) fn watch_for_looks(addons: &Path, session: &Mutex<agent::Session>) {
    loop {
        thread::sleep(Duration::from_secs(1));
        let Some(since) = looking() else { continue };
        if session_began(addons) == since {
            continue;
        }
        stop_looking();
        // sent at once: a message made before the new UI polls waits on its rung
        // bell for it (docs/proposals/reliable-channel.md)
        let note = "the game reloaded so you can look. Your steps' results are in <character>, \
                    under code runs and the slots; carry on with what the player asked.";
        let from = agent::Sender::Companion;
        let _in_flight = InFlight::start();
        let job = jobs::create("", from, note, jobs::State::Queued);
        match ask(addons, &mut session.lock().unwrap(), &from.said(note), Some(&from.shown(note)), job) {
            Ok(true) => look_after_reload(addons),
            Ok(false) => {}
            Err(err) => {
                eprintln!("  looking again failed: {err}");
                tell_failure(addons, "", &err);
            }
        }
    }
}

/// End agent processes (each with its whole tree: its shell commands too,
/// never the companion).
fn end_processes(pids: &[u32]) {
    for pid in pids {
        let mut kill = std::process::Command::new("taskkill");
        kill.args(["/T", "/F", "/PID", &pid.to_string()]);
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            kill.creation_flags(0x0800_0000);
        }
        let _ = kill.stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).status();
    }
}

/// Tell the game where these jobs stand now, after a cancel, whether or not it
/// changed anything: the game waits on this to resolve its "cancelling...".
fn tell_states(addons: &Path, slot: &str, ids: &[u64]) {
    let message = Msg::new("stopped").text("slot", slot).list("list", jobs::get(ids).iter().map(|job| job_entry(job.id, &job.slot, job.state)).collect());
    if let Err(err) = send(addons, &message) {
        eprintln!("  telling the game failed: {err}");
    }
}

/// One message's Cancel or Send now (the game names the job). Cancel ends it
/// wherever it is; on a running one, the run it shares. Send now on a queued
/// message ends the run in front of it, so the queue goes on at once. Both are
/// idempotent: the game may repeat them until it sees the job end.
pub(crate) fn cancel_request(addons: &Path, slot: &str, req: u64, send_now: bool) {
    let before = jobs::state(req);
    println!(
        "{} [{}] request {req} ({})",
        if send_now { "send now" } else { "cancel" },
        if slot.is_empty() { "main" } else { slot },
        before.map_or("unknown", jobs::State::name)
    );
    if send_now {
        if before != Some(jobs::State::Queued) {
            println!("  send now: request {req} is not waiting; nothing to do");
            tell_states(addons, slot, &[req]);
            return;
        }
        // the run in front is interrupted, not cancelled: its message joins the
        // queued ones in the next run (run_queued), which starts as it ends
        end_processes(&jobs::interrupt(slot));
        // the press was read: the game stops drawing it again now, not when the
        // next run starts seconds later (a redraw is only for a missed capture)
        let ack = Msg::new("ack").text("verb", "now").text("slot", slot).int("job", req);
        if let Err(err) = send(addons, &ack) {
            eprintln!("  telling the game failed: {err}");
        }
        return;
    }
    let done = jobs::cancel(&[req]);
    end_processes(&done.pids);
    if before.is_some_and(|state| state.ended()) {
        println!("  request {req} had already ended: too late");
    }
    // the list says each job's state; that is the whole answer
    let mut ids = vec![req];
    ids.extend(done.ended.iter().map(|job| job.id).filter(|id| *id != req));
    tell_states(addons, slot, &ids);
}

/// Every queued request of this conversation, taken as one run led by `lead`,
/// as the words to ask; None when another run took `lead`, or it was cancelled.
pub(crate) fn run_queued(addons: &Path, slot: &str, lead: u64) -> Option<String> {
    let taken = jobs::take_queued(slot, lead)?;
    // the others' lines leave the queue too: their request starts with this one
    for job in &taken {
        if job.id != lead && !job.interrupted {
            let _ = send(addons, &started(slot, job.id));
        }
    }
    if let [job] = taken.as_slice() {
        return Some(job.from.said(&job.text));
    }
    let mut out = agent::Sender::Companion.said(if taken.iter().any(|job| job.interrupted) {
        "the player pressed Send now while you were on the first of these: that run was interrupted, not cancelled. Answer them all together:"
    } else {
        "several messages came one after another while you were busy; answer them together:"
    });
    for (i, job) in taken.iter().enumerate() {
        out.push_str(&format!("\n{}. {}", i + 1, job.from.said(&job.text)));
    }
    Some(out)
}

/// The game's commands, read off the data strip in this process (src/strip.rs):
/// "WCCMD <nonce> cancel|now <slot> <job>", a message's Cancel or Send now,
/// "fresh <slot>" (the conversation menu's Start over), "compact <slot>",
/// "ask <slot> <words>" (the Chat tab's request box), and the settings page's
/// `bind` and `set` (src/settings_page.rs). `session` finds a conversation's
/// session; `begin` starts a request in one, as a heard clip's is (main.rs).
pub(crate) fn watch_commands(
    addons: &Path,
    session: impl Fn(&str) -> std::sync::Arc<Mutex<agent::Session>>,
    begin: impl Fn(&str, agent::Sender, String),
) {
    // the game shows one strip at a time and draws the next once this one is
    // read (Strip.lua), so every strip is answered at once
    let ack = |key: &str| {
        if let Err(err) = crate::send(addons, &crate::message::Msg::new("read").text("key", key)) {
            eprintln!("  strip {key}: the read was not delivered: {err}");
        }
    };
    crate::strip::serve(ack, |line| {
        crate::audit::note("cmd", "", &line);
        let words: Vec<&str> = line.split_whitespace().collect();
        let main = |slot: &str| if slot == "main" { String::new() } else { slot.to_string() };
        match words.as_slice() {
            ["WCCMD", _nonce, verb @ ("cancel" | "now"), slot, req, ..] => {
                if let Ok(req) = req.parse::<u64>() {
                    cancel_request(addons, &main(slot), req, *verb == "now");
                }
            }
            // forgotten once a request it is running ends: a session is held for
            // the whole request, so the wait is on a thread of its own
            ["WCCMD", _nonce, "fresh", slot] => {
                let (slot, held, addons) = (main(slot), session(&main(slot)), addons.to_path_buf());
                thread::spawn(move || {
                    held.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).forget();
                    started_over(&addons, &slot);
                    println!("  [{slot}] starts over (the conversation menu)");
                });
            }
            // a request like any other (agent::COMPACT), so it waits its turn
            ["WCCMD", _nonce, "compact", slot] => match conversation(slot) {
                Some(slot) => begin(slot, agent::Sender::Player, agent::COMPACT.to_string()),
                None => eprintln!("  compact: no conversation {slot:?}"),
            },
            // typed in the game: the words are the rest of the line as drawn
            ["WCCMD", _nonce, "ask", slot, _, ..] => match (conversation(slot), asked(&line)) {
                (Some(slot), Some(words)) => begin(slot, agent::Sender::Player, words.to_string()),
                _ => eprintln!("  ask: no conversation {slot:?}"),
            },
            // the game's video wheel (src/video.rs); with no video open, nothing to do
            #[cfg(windows)]
            ["WCCMD", _nonce, "video", words @ ..] => {
                let _ = crate::video::send(&words.join(" "));
            }
            ["WCCMD", _nonce, "bind", key, what] => crate::settings_page::bind(addons, key, what),
            // the value is the rest of the line as drawn (a mic's name has spaces)
            ["WCCMD", _nonce, "set", key, ..] => {
                let value = line.splitn(5, ' ').nth(4).unwrap_or_default();
                crate::settings_page::set(addons, key, value);
            }
            _ => {}
        }
    })
}

/// `{ kind = "progress", started = true, ... }`: a request has started; it
/// ends the queued mark on its line.
fn started(slot: &str, id: u64) -> Msg {
    Msg::new("progress").flag("started", true).text("text", "thinking").text("slot", slot).int("job", id).text("state", jobs::State::Running.name())
}

/// The run of job `run` failed: the conversation's running jobs end failed and
/// the game is told, unless a cancel ended them first (then the failure is only
/// the kill, and is dropped).
pub(crate) fn failed(addons: &Path, slot: &str, run: u64, err: io::Error) -> io::Result<bool> {
    crate::runs::finished(run);
    let ended = jobs::finish(slot, jobs::State::Failed);
    if ended.is_empty() {
        println!("  ended by a cancel");
        return Ok(false);
    }
    eprintln!("  not delivered: {err}");
    let line = Line::new(slot, "error", &format!("That request failed: {err}")).job(run, jobs::State::Failed).ended(ended);
    post(addons, line)?;
    Ok(false)
}

/// Hand what was said to the agent, show its line in the window, and deliver
/// what it chose, the reply and its steps in one message. Returns whether the
/// agent wants to look at the results before it is done. `said`: the request as
/// the agent is given it, framed by its senders (agent::Sender). `line`: its
/// line for the window, None when a queued line already shows it. `lead`: the
/// request's job, queued or already running (a run taken from the queue).
pub(crate) fn ask(addons: &Path, session: &mut agent::Session, said: &str, line: Option<&str>, lead: u64) -> io::Result<bool> {
    println!("asking: {said}");
    // a panic on this thread ends this job failed (src/crash.rs)
    let _working = crate::crash::working_on(lead);
    if let Err(state) = jobs::advance(lead, jobs::State::Running) {
        println!("  dropped: {} before it started", state.name());
        return Ok(false);
    }
    // start the agent before announcing ourselves: the announcement costs a bell
    // wait, the agent costs several seconds, and they may as well run together
    voice::mark(&format!("agent starting [{}]", session.slot));
    let context = agent_context_for(addons, &session.slot);
    // what you cancelled after the agent had it is in its conversation; it
    // must know those words were withdrawn (told at the next request, not a
    // compaction, whose message is the command alone)
    let withdrawn = if said == agent::COMPACT { Vec::new() } else { jobs::take_withdrawn(&session.slot) };
    let told;
    let said_with_withdrawn = if withdrawn.is_empty() {
        said
    } else {
        let list: Vec<String> = withdrawn.iter().map(|text| format!("- \"{}\"", text.replace('\n', " "))).collect();
        told = format!(
            "{}\n\n{said}",
            agent::Sender::Companion.said(&format!(
                "these earlier messages were cancelled while you were on them; they are withdrawn: do not answer or act on them, and do not count them as said:\n{}",
                list.join("\n")
            ))
        );
        &told
    };
    // a `Sender::Think` note's run begins with the conversation's thinking time; its own
    // turn follows in the same job (`follow`), with the request kept beside the run for a
    // takeover
    let begun = match jobs::take_thinking(&session.slot) {
        Some(note) => crate::runs::then(lead, said_with_withdrawn)
            .and_then(|()| session.start_thinking(lead, &agent::Sender::Companion.said(&note))),
        None => session.start(lead, 0, said_with_withdrawn, context),
    };
    let run = match begun {
        Ok(run) => run,
        Err(err) => return failed(addons, &session.slot, lead, err),
    };
    // cancelled before its process existed: end it now
    if !jobs::set_pid(&session.slot, run.pid) {
        end_processes(&[run.pid]);
        crate::runs::finished(lead);
        println!("  cancelled before it started");
        return Ok(false);
    }
    // a queued request already showed its words; now it only starts thinking.
    // The agent is already running: an announcement that can't go out (the game
    // closed) must not end the request, or the agent works on unheard and its
    // reply is lost
    let announced = match line {
        Some(line) => post(addons, Line::new(&session.slot, "you", line).pending("thinking").job(lead, jobs::State::Running)),
        // a `started` progress is never dropped on a busy channel: it is what
        // ends the queued mark on the request's line
        None => send(addons, &started(&session.slot, lead)),
    };
    if let Err(err) = announced {
        println!("  not announced ({err}); the request goes on");
    }
    follow(addons, session, lead, run)
}

/// Follow the run led by job `lead` to its answer and deliver it: a run this copy
/// started, or one a companion left going (src/runs.rs). Returns whether the
/// agent wants to look at the results before it is done.
pub(crate) fn follow(addons: &Path, session: &mut agent::Session, lead: u64, run: crate::runs::Run) -> io::Result<bool> {
    let _following = Following::start();
    let answer = {
        // Progress goes to the window, newest only, every PROGRESS_EVERY at most:
        // each update costs a slot. A line marked `now` (a thinking time's
        // hand-off) goes at once, so the next one cannot replace it unseen. Its own
        // thread, so the agent never waits on the game; it ends the moment the
        // request does, so a reply never waits on it.
        let (tell, heard) = std::sync::mpsc::channel::<(String, bool)>();
        let courier = {
            let addons = addons.to_path_buf();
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
                        if send(&addons, &progress).is_ok() {
                            sent += 1;
                        }
                    }
                }
            })
        };
        let slot = session.slot.clone();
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
                let _ = send(addons, &Msg::new("context").text("slot", &slot).flag("compacting", true));
            }
            agent::Progress::Compacted(tokens) => {
                println!("  ... compacted to {tokens} tokens");
                let mut msg = Msg::new("context").text("slot", &slot).int("tokens", tokens);
                if let Some(window) = window {
                    msg = msg.int("window", window);
                }
                let _ = send(addons, &msg);
            }
        };
        // A request that runs out of steps carries on by itself, a few times: the
        // work so far stands, and the turn just ended early. Without this, a long
        // job stops dead until someone says "continue". The step limit still
        // bounds each round.
        let mut run = run;
        let answer = loop {
            let finished = match session.finish(&run, &mut progress, leaving) {
                Ok(None) => {
                    println!("  left to the next companion: its agent goes on");
                    return Ok(false);
                }
                Ok(Some(answer)) => Ok(answer),
                Err(err) => Err(err),
            };
            // Send now interrupted this run: the next one takes its messages
            if jobs::interrupted(&slot) {
                println!("  interrupted: the next run takes it");
                crate::runs::finished(lead);
                return Ok(false);
            }
            if jobs::state(lead).is_some_and(jobs::State::ended) {
                break Err(io::Error::other("stopped"));
            }
            // the thinking time is over, however it ended: the conversation's own turn,
            // with the request kept for it and the character as it is now
            if run.thinking {
                let handoff = match &finished {
                    Ok(thought) => format!("thought: {}", thought.say),
                    Err(err) => format!("the thinking time failed ({err})"),
                };
                println!("  ... {handoff}");
                let _ = tell.send((handoff, true));
                let next = crate::runs::after_thinking(lead)
                    .map(|said| with_brief(&slot, said))
                    .and_then(|said| session.start(lead, run.round + 1, &said, agent_context_for(addons, &slot)));
                run = match next {
                    Ok(next) if jobs::set_pid(&slot, next.pid) => next,
                    Ok(next) => {
                        end_processes(&[next.pid]);
                        break Err(io::Error::other("stopped"));
                    }
                    Err(err) => break Err(err),
                };
                continue;
            }
            let answer = match finished {
                Ok(answer) => answer,
                Err(err) => break Err(err),
            };
            if !answer.out_of_steps {
                break Ok(answer);
            }
            let round = run.round + 1;
            if round > CONTINUES {
                break Err(io::Error::other(format!(
                    "ran out of steps {} times in a row; what it did so far stands. Say \"continue\" to carry on.",
                    CONTINUES + 1
                )));
            }
            println!("  out of steps: continuing ({round} of {CONTINUES})");
            progress(agent::Progress::Doing(&format!("continuing ({round} of {CONTINUES})")));
            run = match session.start(
                lead,
                round,
                &agent::Sender::Companion.said("the step limit ended your last turn before you answered. Carry on where you left off, then answer as usual."),
                None,
            ) {
                Ok(next) => {
                    if !jobs::set_pid(&slot, next.pid) {
                        end_processes(&[next.pid]);
                        break Err(io::Error::other("stopped"));
                    }
                    next
                }
                Err(err) => break Err(err),
            };
        };
        drop(tell);
        let _ = courier.join();
        // how full the conversation is, for its row in game
        if let Some((tokens, window)) = session.context {
            let _ = send(addons, &Msg::new("context").text("slot", &slot).int("tokens", tokens).int("window", window));
        }
        match answer {
            Ok(answer) => answer,
            Err(err) => return failed(addons, &slot, lead, err),
        }
    };
    // nothing goes out from a copy that is leaving: the next one follows the
    // finished run and delivers it
    let Some(_delivering) = Delivering::begin() else { return Ok(false) };
    voice::mark("agent answered");
    println!("claude: {}", answer.say);
    // modules go into the player's data before they go into the game (src/modules.rs)
    for (name, code) in &answer.modules {
        if let Err(err) = modules::save(addons, name, code.as_deref()) {
            eprintln!("  module {name} not saved to player/modules/: {err}");
        }
    }
    // the race with a cancel is decided here, once: whichever ended the jobs
    // first stands, and a reply that lost is dropped (the game shows cancelled)
    let ended = jobs::finish(&session.slot, jobs::State::Answered);
    if ended.is_empty() {
        crate::runs::finished(lead);
        println!("  cancelled while answering: reply dropped");
        return Ok(false);
    }
    // One message, not two: the reply and the action it describes arrive together,
    // so there is no second bell and no two-second gap between reading the answer
    // and being offered the button. This one carries no `pending`, which stops the
    // spinner.
    // asked to start over: the game empties the chat first, so this answer is
    // the new conversation's first line
    if answer.fresh {
        started_over(addons, &session.slot);
    }
    let reply = Line::new(&session.slot, "claude", &answer.say)
        .job(lead, jobs::State::Answered)
        .ended(ended)
        .steps(answer.inbox.clone());
    post(addons, reply)?;
    // the reply is in the ledger: the run is done with
    crate::runs::finished(lead);
    // asked to start over: the next request begins a new conversation
    if answer.fresh {
        println!("  this conversation starts over");
        session.forget();
        return Ok(false);
    }
    if answer.look {
        println!("  waiting for the reload to look at the results");
    }
    Ok(answer.look)
}

/// A conversation started over: the game empties its chat and shows its
/// context as empty.
fn started_over(addons: &Path, slot: &str) {
    if let Err(err) = send(addons, &Msg::new("context").text("slot", slot).flag("fresh", true)) {
        eprintln!("  [{slot}] start over not delivered: {err}");
    }
}

/// The agent's answer to `spoken`, sent nowhere. `keep`, a folder: the run's
/// stream and stderr are copied there with `answer.json` (say, the Lua it would
/// send, its context, seconds), for tools/eval.py.
pub(crate) fn think(addons: &Path, spoken: &str, keep: Option<&Path>) -> io::Result<()> {
    let mut session = agent::Session::scratch();
    session.setup = agent::setup(addons);
    let started = Instant::now();
    let context = agent_context_for(addons, &session.slot);
    // a run of its own, with no job: its folder goes when it is done
    let id = jobs::now_ms() as u64;
    let run = session.start(id, 0, &agent::Sender::Player.said(spoken), context)?;
    let answer = session.finish(
        &run,
        |event| match event {
            agent::Progress::Doing(doing) => println!("  ... {doing}"),
            agent::Progress::Compacting => println!("  ... compacting the conversation"),
            agent::Progress::Compacted(tokens) => println!("  ... compacted to {tokens} tokens"),
        },
        || false,
    );
    if let Some(keep) = keep {
        crate::runs::keep(id, keep)?;
    }
    crate::runs::finished(id);
    session.forget();
    let answer = answer?.ok_or_else(|| io::Error::other("the run was left"))?;
    let seconds = started.elapsed().as_secs_f32();
    let lua = answer.inbox.as_ref().map(Msg::lua);
    println!("({seconds:.1}s) say: {}", answer.say);
    println!("would send: {}", lua.as_deref().unwrap_or("nothing"));
    if let Some((tokens, window)) = session.context {
        println!("context: {tokens} of {window} tokens");
    }
    if let Some(keep) = keep {
        let (tokens, window) = session.context.unzip();
        let json = serde_json::json!({ "say": answer.say, "lua": lua, "look": answer.look, "fresh": answer.fresh,
            "tokens": tokens, "window": window, "seconds": seconds });
        fs::write(keep.join("answer.json"), serde_json::to_string_pretty(&json)?)?;
    }
    Ok(())
}

/// A request that failed says so in its conversation, and stops the spinner: a
/// console line nobody is watching is how a stuck-looking agent happens.
pub(crate) fn tell_failure(addons: &Path, slot: &str, err: &io::Error) {
    if let Err(also) = post(addons, Line::new(slot, "error", &format!("That request failed: {err}"))) {
        eprintln!("  and telling the game failed too: {also}");
    }
}

/// The turn after a thinking time: its request with the brief the thinking left in
/// the conversation's journal (tools/journal.py's `brief`), so the turn starts from it.
/// (Found only at the end of `market.py visit`'s long output, it was cut off: a turn
/// that read only the head of `visit` answered against its own brief.)
fn with_brief(slot: &str, said: String) -> String {
    let brief = fs::read_to_string(journal(slot)).ok().and_then(|text| serde_json::from_str::<serde_json::Value>(&text).ok());
    match brief.as_ref().and_then(|j| j.get("brief")).and_then(|b| b.get("text")).and_then(|t| t.as_str()) {
        Some(text) => format!("{said}\n\nThe brief your thinking time left:\n{text}"),
        None => said,
    }
}

/// A conversation's journal (tools/journal.py).
pub(crate) fn journal(slot: &str) -> PathBuf {
    crate::data::dir().join(format!("journal-{slot}.json"))
}

/// A typed request's file: its sender, its conversation, its words.
fn typed_file(from: agent::Sender, slot: &str, words: &str) -> String {
    format!("{}\n{slot}\n{words}\n", from.name())
}

/// A typed request's file read back: None for one with no words.
pub(crate) fn typed_request(file: &str) -> Option<(agent::Sender, String, String)> {
    let mut parts = file.splitn(3, '\n');
    let from = agent::Sender::named(parts.next()?.trim())?;
    let (slot, words) = (parts.next()?.trim(), parts.next()?.trim());
    Some((from, slot.to_string(), words.to_string())).filter(|_| !words.is_empty())
}

#[cfg(test)]
mod typed_tests {
    use super::*;

    #[test]
    fn a_typed_request_reads_back_as_written() {
        for from in [agent::Sender::Player, agent::Sender::Dev, agent::Sender::Companion] {
            for slot in ["", "l2"] {
                let back = typed_request(&typed_file(from, slot, "sell the ore\nthen mail it"));
                assert_eq!(back, Some((from, slot.to_string(), "sell the ore\nthen mail it".to_string())));
            }
        }
        assert_eq!(typed_request(&typed_file(agent::Sender::Dev, "l2", "  ")), None);
        assert_eq!(typed_request("l2\nhello\n"), None, "no sender");
    }
}

/// Where typed requests wait for the running companion.
pub(crate) fn typed_dir() -> Option<PathBuf> {
    let dir = PathBuf::from(env::var_os("LOCALAPPDATA")?).join("wow-companion").join("typed");
    fs::create_dir_all(&dir).ok()?;
    Some(dir)
}

/// A conversation by its name ("main" for the main one), as `voice::Slot` keys it.
fn conversation(named: &str) -> Option<&'static str> {
    let named = named.to_lowercase();
    voice::Slot::CONVERSATIONS.iter().map(|slot| slot.key()).find(|key| *key == named || (key.is_empty() && named == "main"))
}

/// An `ask` command's words: the line after "WCCMD <nonce> ask <slot> ", trimmed;
/// None when there are none.
fn asked(line: &str) -> Option<&str> {
    Some(line.splitn(5, ' ').nth(4)?.trim()).filter(|words| !words.is_empty())
}

#[cfg(test)]
mod command_tests {
    use super::*;

    #[test]
    fn a_typed_ask_names_its_conversation_and_keeps_its_words_whole() {
        assert_eq!(conversation("main"), Some(""));
        assert_eq!(conversation("L2"), Some("l2"));
        assert_eq!(conversation("quick"), Some("quick"));
        assert_eq!(conversation("say"), None, "dictation is no conversation");
        assert_eq!(asked("WCCMD 17943 ask l2 sell the ore  then mail it "), Some("sell the ore  then mail it"));
        assert_eq!(asked("WCCMD 17943 ask main   "), None);
        assert_eq!(asked("WCCMD 17943 ask main"), None);
    }
}

/// `tell <conversation> <words>` (Dev's) and an agent's `strip --then` (the
/// companion's): a typed request for the running companion, from another
/// process. The conversation is one of `voice::Slot`'s, by its name ("main" for
/// the main one).
pub(crate) fn tell(from: agent::Sender, slot: &str, words: &str) -> io::Result<()> {
    let slot = conversation(slot)
        .ok_or_else(|| io::Error::other(format!("no conversation {:?}: main, l1, l2, r1, r2 or quick", slot.to_lowercase())))?;
    let dir = typed_dir().ok_or_else(|| io::Error::other("LOCALAPPDATA is not set"))?;
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|at| at.as_millis()).unwrap_or_default();
    // written whole under another name, then renamed: never read half-written
    let part = dir.join(format!("{stamp}.part"));
    fs::write(&part, typed_file(from, slot, words))?;
    fs::rename(&part, dir.join(format!("{stamp}.txt")))?;
    println!("left for the companion: [{}] {words}", if slot.is_empty() { "main" } else { slot });
    Ok(())
}
