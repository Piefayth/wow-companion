//! Request entry points and live delivery of committed replies.

use std::{fs, io, path::Path, sync::Mutex, thread, time::Instant};
use crate::{agent, channel::{post, send}, context::agent_context, typed::{asked, conversation}, jobs, agent::execution};
use crate::message::{job_entry, Line, Msg};

/// A reload turns a pending look into a durable queued request. Takeover can
/// dispatch it whether the previous copy left before or after this transaction.
pub(crate) fn watch_for_looks(begin: impl Fn(u64)) {
    const NOTE: &str = "the game reloaded so you can look. Your steps' results are in <character>, \
                        under steps run and the slots; carry on with what the player asked.";
    for _ in crate::session::subscribe() {
        match crate::ledger::resume_look(NOTE) {
            Ok(Some(job)) => begin(job),
            Ok(None) => {}
            Err(err) => crate::logfile::failed(&format!("cannot resume the look after reload: {err}")),
        }
    }
}

fn cancel_request(slot: &str, req: u64, now: bool) -> io::Result<()> {
    if now && execution::interrupt(slot, req)? {
        send(&Msg::new("ack").text("verb", "now").text("slot", slot).int("job", req));
    } else {
        let states = if now { crate::ledger::state(slot, req) } else { execution::cancel(slot, req)? };
        send(&Msg::new("stopped").text("slot", slot).list("list",
            states.iter().map(|(id, slot, state)| job_entry(*id, slot, *state)).collect()));
    }
    Ok(())
}

/// Dispatch one decoded command. No screen reader runs in the daemon.
/// "WCCMD <nonce> cancel|now <slot> <job>", a message's Cancel or Send now,
/// "fresh <slot>" (the conversation menu's Start over), "compact <slot>",
/// "ask <slot> <words>" (the Chat tab's request box), and the settings page's
/// `bind` and `set` (src/settings_page.rs). `session` finds a conversation's
/// session. `submit` returns the durable job for a submission key.
pub(crate) fn command(
    line: &str,
    addons: &Path,
    session: impl Fn(&str) -> std::sync::Arc<Mutex<agent::Session>>,
    submit: impl Fn(&str, &str, &str) -> io::Result<u64>,
) -> io::Result<Option<u64>> {
    // the settings page's answer (src/settings_page.rs), if a command has one
    let page = |key: &str, status: Option<Msg>| {
        if let Some(status) = status {
            send(&status.text("submission", key));
        }
    };
    crate::audit::note("cmd", "", line);
    let words: Vec<&str> = line.split_whitespace().collect();
    let target = |slot: &str| conversation(slot).ok_or_else(|| io::Error::other(format!("no conversation {slot:?}")));
    match words.as_slice() {
        ["WCCMD", _nonce, verb @ ("cancel" | "now"), slot, req, ..] => {
            cancel_request(if *slot == "say" { "say" } else { target(slot)? },
                req.parse().map_err(io::Error::other)?, *verb == "now")?;
        }
        // forgotten once a request it is running ends: a session is held for
        // the whole request, so the wait is on a thread of its own
        ["WCCMD", _nonce, "fresh", slot] => {
            let slot = target(slot)?;
            let (held, addons) = (session(slot), addons.to_path_buf());
            thread::spawn(move || {
                let mut held = held.lock().unwrap_or_else(|p| p.into_inner());
                let reset = if slot.is_empty() { crate::ledger::forget_look() } else { Ok(()) };
                match reset.and_then(|()| held.forget()) {
                    Ok(()) => started_over(slot),
                    Err(err) => post(&addons, Line::new(slot, "error", &format!("Could not start over: {err}"))),
                }
            });
        }
        ["WCCMD", key, "compact", slot] => return submit(key, target(slot)?, jobs::COMPACT).map(Some),
        ["WCCMD", key, "ask", slot, ..] => {
            let text = asked(line).ok_or_else(|| io::Error::other("empty request"))?;
            return submit(key, target(slot)?, text).map(Some);
        }
        // the game's video wheel (src/video.rs); with no video open, nothing to do
        #[cfg(windows)]
        ["WCCMD", _nonce, "video", words @ ..] => {
            let _ = crate::video::send(&words.join(" "));
        }
        ["WCCMD", nonce, "bind", key, id, what] => page(nonce, crate::settings_page::bind(key, id, what, crate::agent::engine::label)),
        // the value is the rest of the line as drawn (a mic's name has spaces)
        ["WCCMD", nonce, "set", key, ..] => {
            let value = line.splitn(5, ' ').nth(4).unwrap_or_default();
            page(nonce, crate::settings_page::set(key, value, crate::agent::engine::label));
        }
        _ => return Err(io::Error::other("invalid command")),
    }
    Ok(None)
}

/// Serve the game's existing command uplink via `strip::serve`.
pub(crate) fn watch_commands(
    addons: &Path,
    session: impl Fn(&str) -> std::sync::Arc<Mutex<agent::Session>>,
    submit: impl Fn(&str, &str, &str) -> io::Result<u64>,
) {
    crate::strip::serve(|line| command(&line, addons, &session, &submit))
}

#[test]
fn command_submission_keeps_the_original_key_without_a_screen_reader() {
    let job = command("WCCMD 17943 ask l2 hello", Path::new("."), |_| unreachable!(), |key, slot, text| {
        assert_eq!((key, slot, text), ("17943", "l2", "hello"));
        Ok(42)
    });
    assert_eq!(job.unwrap(), Some(42));
}

/// The only copy of a committed reply with live steps goes to the sender.
pub(crate) fn deliver(addons: &Path, reply: Line, fresh: bool) {
    if let Err(err) = crate::ledger::apply_modules(addons) {
        let why = format!("was withheld because committed module files are pending ({err})");
        if reply.steps.is_some() {
            crate::ledger::withheld(addons, &reply.slot, reply.n, &why);
        } else {
            post(addons, Line::new(&reply.slot, "error", &format!("Committed module files are pending: {err}")));
        }
        crate::channel::numbered(reply.steps(None));
        return;
    }
    if fresh { started_over(&reply.slot); }
    crate::channel::numbered(reply);
}

/// A conversation started over: the game empties its chat and shows its
/// context as empty.
fn started_over(slot: &str) {
    send(&Msg::new("context").text("slot", slot).flag("fresh", true));
}

/// The agent's answer to `spoken`, sent nowhere. `keep`, a folder: the run's
/// stream and stderr are copied there with `answer.json` (say, the Lua it would
/// send, its context, seconds), for tools/eval.py.
pub(crate) fn think(addons: &Path, spoken: &str, keep: Option<&Path>) -> io::Result<()> {
    let mut session = agent::Session::scratch()?;
    session.setup = agent::setup(addons);
    let started = Instant::now();
    let context = agent_context(addons);
    // a run of its own, with no job: its folder goes when it is done
    let id = jobs::now_ms() as u64;
    let run = session.start(id, 0, &crate::jobs::Sender::Player.said(spoken), context)?;
    let answer = session.finish(
        &run,
        |event| match event {
            agent::Progress::Start { label: doing, .. } => println!("  ... {doing}"),
            agent::Progress::Compacting => println!("  ... compacting the conversation"),
            agent::Progress::Compacted(tokens) => println!("  ... compacted to {tokens} tokens"),
            _ => {}
        },
        || false,
    );
    if let Some(keep) = keep {
        crate::runs::keep(id, keep)?;
    }
    crate::runs::finished(id);
    session.forget_on(&run.engine)?;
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
