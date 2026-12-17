//! Request entry points and live delivery of committed replies.

use std::{fs, io, path::Path, time::Instant};
use crate::{agent, channel::{post, send}, context::agent_context, typed::conversation, jobs, agent::execution};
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

fn command(
    nonce: &str,
    line: &str,
    begin: impl Fn(&str) -> io::Result<()>,
    submit: impl Fn(&str, &str, &str) -> io::Result<u64>,
) -> io::Result<Option<u64>> {
    // the settings page's answer (src/settings_page.rs), if a command has one,
    // after the status it depends on (a new tab listed before `created` names it)
    let page = |key: &str, answer: Option<Msg>| {
        if let Some(answer) = answer {
            let (status, rev) = crate::settings_page::current();
            crate::channel::answer(answer.text("submission", key), vec![("status", status, rev, crate::channel::Delivery::Wake)]);
        }
    };
    let words: Vec<&str> = line.split_whitespace().collect();
    let target = |slot: &str| conversation(slot).ok_or_else(|| io::Error::other(format!("no conversation {slot:?}")));
    let value = || line.splitn(3, ' ').nth(2).unwrap_or_default();
    match words.as_slice() {
        [verb @ ("cancel" | "now"), slot, req, ..] => {
            cancel_request(if *slot == "say" { "say" } else { target(slot)? },
                req.parse().map_err(io::Error::other)?, *verb == "now")?;
        }
        ["fresh", slot] => {
            let slot = target(slot)?;
            let engine = agent::engine::selected(slot)?;
            crate::ledger::reset(slot, engine)?;
            if let Err(err) = begin(slot) {
                crate::logfile::failed(&format!("reset [{slot}] stays queued for recovery: {err}"));
            }
        }
        ["compact", slot] => return submit(nonce, target(slot)?, jobs::COMPACT).map(Some),
        ["ask", slot, ..] => {
            let text = value().trim();
            if text.is_empty() { return Err(io::Error::other("empty request")); }
            return submit(nonce, target(slot)?, text).map(Some);
        }
        // the game's video wheel (src/video.rs); with no video open, nothing to do
        #[cfg(windows)]
        ["video", words @ ..] => {
            let _ = crate::video::send(&words.join(" "));
        }
        ["bind", key, id, what] => page(nonce, crate::settings_page::bind(key, id, what)),
        ["set", key, ..] => page(nonce, crate::settings_page::set(key, value())),
        _ => return Err(io::Error::other("invalid command")),
    }
    Ok(None)
}

pub(crate) fn watch_commands(
    begin: impl Fn(&str) -> io::Result<()>,
    submit: impl Fn(&str, &str, &str) -> io::Result<u64>,
) {
    crate::strip::serve(|nonce, line| command(nonce, line, &begin, &submit))
}

#[test]
fn command_submission_keeps_the_original_key_without_a_screen_reader() {
    let job = command("17943", "ask l2 sell the ore  then mail it ", |_| unreachable!(), |key, slot, text| {
        assert_eq!((key, slot, text), ("17943", "l2", "sell the ore  then mail it"));
        Ok(42)
    });
    assert_eq!(job.unwrap(), Some(42));
    for empty in ["ask main", "ask main   "] {
        assert!(command("17943", empty, |_| unreachable!(), |_, _, _| unreachable!()).is_err());
    }
}

/// The only copy of a committed reply with live steps goes to the sender.
pub(crate) fn deliver(addons: &Path, reply: Line) {
    if let Err(err) = crate::ledger::apply_modules(addons) {
        let why = format!("was withheld because committed module files are pending ({err})");
        if reply.steps.is_some() {
            crate::ledger::withheld(&reply.slot, reply.n, &why);
        } else {
            post(addons, Line::new(&reply.slot, "error", &format!("Committed module files are pending: {err}")));
        }
        crate::channel::numbered(reply.steps(None));
        return;
    }
    crate::channel::numbered(reply);
}

/// The agent's answer to `spoken`, sent nowhere. `keep`, a folder: the run's
/// stream and stderr are copied there with `answer.json` (say, the Lua it would
/// send, its context, seconds), for tools/eval.py.
pub(crate) fn think(addons: &Path, spoken: &str, keep: Option<&Path>) -> io::Result<()> {
    let mut session = agent::Session::command(agent::SCRATCH_SLOT)?;
    session.setup = agent::setup(addons);
    let started = Instant::now();
    let context = agent_context(addons);
    // a run of its own, with no job: its folder goes when it is done
    let id = session.command.as_ref().unwrap().id;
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
        crate::runs::keep(&run.dir, keep)?;
    }
    let answer = answer?.ok_or_else(|| io::Error::other("the run was left"))?;
    let seconds = started.elapsed().as_secs_f32();
    let lua = answer.inbox.as_ref().map(Msg::lua);
    println!("({seconds:.1}s) say: {}", answer.say);
    println!("would send: {}", lua.as_deref().unwrap_or("nothing"));
    if let Some((tokens, window)) = session.usage() {
        println!("context: {tokens} of {window} tokens");
    }
    if let Some(keep) = keep {
        let (tokens, window) = session.usage().unzip();
        let json = serde_json::json!({ "say": answer.say, "lua": lua, "look": answer.look, "fresh": answer.fresh,
            "tokens": tokens, "window": window, "seconds": seconds });
        fs::write(keep.join("answer.json"), serde_json::to_string_pretty(&json)?)?;
    }
    Ok(())
}
