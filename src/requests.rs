//! Request entry points and live delivery of committed replies.

use std::{fs, io, path::Path, time::Instant};
use crate::{agent, channel::post, context::agent_context, typed::conversation, jobs, agent::execution};
use crate::{message::Line, wire::{Command, Response, Setting}};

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

fn command(
    nonce: &str,
    cmd: Command,
    begin: impl Fn(&str) -> io::Result<()>,
    submit: impl Fn(&str, &str, &str) -> io::Result<()>,
) -> io::Result<Response> {
    let page = |field: &str, result: Result<Setting, String>| Ok(match result {
        Ok(setting) => Response::Changed(setting),
        Err(why) => Response::Refused { field: Some(field.into()), why },
    });
    let target = |slot: &str| conversation(slot).ok_or_else(|| io::Error::other(format!("no conversation {slot:?}")));
    let job_slot = |slot: &str| if slot == "say" { Ok("say") } else { target(slot) };
    match cmd {
        Command::Cancel { slot, job } => execution::cancel(job_slot(&slot)?, job)?,
        Command::Now { slot, job } => { execution::interrupt(job_slot(&slot)?, job)?; }
        Command::Fresh { slot } => {
            let slot = target(&slot)?;
            crate::ledger::reset(slot, agent::engine::selected(slot)?)?;
            if let Err(err) = begin(slot) {
                crate::logfile::failed(&format!("reset [{slot}] stays queued for recovery: {err}"));
            }
        }
        Command::Compact { slot } => submit(nonce, target(&slot)?, jobs::COMPACT)?,
        Command::AskCmd { slot, text } => {
            if text.trim().is_empty() { return Err(io::Error::other("empty request")); }
            submit(nonce, target(&slot)?, &text)?;
        }
        Command::Video { text } => {
            #[cfg(windows)]
            let _ = crate::video::send(&text);
        }
        Command::Bind { field, capture, value } => return page(&field, crate::settings_page::bind(&field, &capture, &value)),
        Command::Set { field, value } => return page(&field, crate::settings_page::set(&field, &value)),
    }
    Ok(Response::Read)
}

pub(crate) fn watch_commands(
    begin: impl Fn(&str) -> io::Result<()>,
    submit: impl Fn(&str, &str, &str) -> io::Result<()>,
) {
    crate::strip::serve(|nonce, cmd| command(nonce, cmd, &begin, &submit))
}

#[test]
fn command_submission_keeps_the_original_key_without_a_screen_reader() {
    let ask = |text: &str| Command::AskCmd { slot: "l2".into(), text: text.into() };
    let question = "sell the ore\n  then mail it ";
    command("17943", ask(question), |_| unreachable!(), |key, slot, text| {
        assert_eq!((key, slot, text), ("17943", "l2", question));
        Ok(())
    }).unwrap();
    for empty in ["", "  \n "] {
        assert!(command("17943", ask(empty), |_| unreachable!(), |_, _, _| unreachable!()).is_err());
    }
}

#[test]
fn refused_settings_name_the_row_and_the_strip_item() {
    for (cmd, field) in [
        (Command::Set { field: "feedback".into(), value: "invalid".into() }, "feedback"),
        (Command::Bind { field: "missing".into(), capture: "1".into(), value: "start".into() }, "missing"),
    ] {
        let response = command("17", cmd, |_| unreachable!(), |_, _, _| unreachable!()).unwrap();
        let receipt = response.receipt("17");
        assert_eq!(receipt.receipt_key(), Some("17"));
        assert!(receipt.has("refused") && !receipt.has("answer"));
        assert!(receipt.lua().contains(&format!("field = {field:?}")));
    }
}

/// Publish committed files before their live steps can run.
pub(crate) fn deliver(addons: &Path, mut reply: crate::message::Reply) {
    if let Err(err) = crate::ledger::apply_modules(addons) {
        let line = &reply.line;
        post(addons, Line::new(&line.slot, "error", &format!("Committed module files are pending: {err}")));
        if reply.act.take().is_some() {
            crate::ledger::withheld(&line.slot, line.n, "was withheld because committed module files are pending");
        }
    }
    crate::channel::reply(reply);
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
    let lua = answer.steps.preview()?;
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
