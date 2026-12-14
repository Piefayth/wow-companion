//! What the voice loop tells the companion (`voice::Event`), turned into jobs and
//! messages. Called on the voice loop's own thread, so nothing here waits on anything a
//! request can hold: messages go to the courier (`channel::deliver`), requests to threads
//! of their own (`Companion`).

use std::{io, thread, time::Duration};

use wow_companion_voice::{self as voice, Event, Slot};

use crate::{
    channel::deliver,
    companion::Companion,
    jobs::{self, Sender},
    lifecycle::Gathering,
    message::{Line, Msg, Out, State},
};

pub(crate) fn edge(edge: voice::Edge, agents: bool) -> u64 {
    let voice::Edge::Release(slot, press, at) = edge else {
        let id = jobs::next_id();
        let _ = deliver(Out::Now(Msg::new("voice_press").int("press", id)));
        return id;
    };
    let slot = if agents { slot } else { Slot::DICTATION };
    let job = jobs::released(slot, press, at);
    let _ = deliver(Out::Now(Msg::new("heard").int("job", job).int("press", press)
        .text("slot", slot.key()).text("state", State::Hearing.name())));
    job
}

pub(crate) fn on(companion: &Companion, agents: bool, event: Event) -> io::Result<()> {
    let dictation = Slot::DICTATION.key();
    // dictation only: every clip is dictation's (its words to the chat box,
    // its notices as dictation's)
    let event = if agents { event } else { event.for_slot(Slot::DICTATION) };
    match event {
        // the voice loop's own news (a reconnected headset), for the window
        Event::Notice(text) => deliver(Out::Line(Line::new("", "error", text))),
        // dictation's clip came back empty: its job ends, said as dictation's
        // own notice (it is no conversation's), named so its wait ends
        Event::Empty(job, Slot::DICTATION, why) => {
            let mut notice = Msg::new("notice").text("text", why);
            if let Some(job) = jobs::empty(job, dictation) {
                notice = notice.int("job", job).text("slot", dictation).text("state", State::Failed.name());
            }
            deliver(Out::Now(notice))
        }
        // a clip that came back empty: its notice goes to the conversation it
        // was for, and ends the job its release made, so "hearing you" ends too
        Event::Empty(job, slot, why) => {
            let mut line = Line::new(slot.key(), "error", why);
            if let Some(job) = jobs::empty(job, slot.key()) {
                line = line.job(job, State::Failed);
            }
            deliver(Out::Line(line))
        }
        // never released, so no job; dictation's is said in the main conversation
        Event::Unheard(slot, why) => {
            let conversation = if slot == Slot::DICTATION { "" } else { slot.key() };
            deliver(Out::Line(Line::new(conversation, "error", why)))
        }
        // L1+R1: dictation, no agent. Sent at once (no gathering): the words
        // go into the chat box (or wait for it) as said, on the channel picked
        // on the chat wheel (the addon adds it)
        Event::Words(job, Slot::DICTATION, text) => {
            // its clip's job ends answered with the message that carries the words
            let Some((job, _)) = jobs::words(job, dictation, text) else {
                println!("  dropped: dictation cancelled while being heard");
                return Ok(());
            };
            deliver(Out::Dictation { job, words: text.to_owned() })
        }
        Event::Words(job, slot, text) => {
            let slot = slot.key();
            // Gathered, not sent at once: the player often lets go before they
            // are finished, and a second press begun within JOIN of the last release
            // adds to the same request instead of starting another. The job
            // collects the words (src/jobs.rs).
            let Some((job, first)) = jobs::words(job, slot, text) else {
                println!("  dropped: cancelled while being heard");
                return Ok(());
            };
            if !first {
                println!("  added to the request being gathered");
                return Ok(());
            }
            // counted from now, not from when the agent starts: gathering and
            // queueing are part of the request
            let (companion, in_flight) = (companion.clone(), Gathering::start());
            thread::spawn(move || {
                let _in_flight = in_flight;
                voice::mark("request thread up");
                let text = loop {
                    thread::sleep(Duration::from_millis(100));
                    match jobs::gathered(job, jobs::JOIN, voice::press().filter(|(s, _)| s.key() == slot).map(|(_, at)| at)) {
                        None => continue,
                        Some(Ok(words)) => break words,
                        Some(Err(State::Failed)) => {
                            jobs::release(job, slot);
                            let _ = deliver(Out::Line(Line::new(slot, "error", "Could not confirm the displayed destination. Nothing was sent.").job(job, State::Failed)));
                            return;
                        }
                        Some(Err(_)) => return,
                    }
                };
                voice::mark("gathered");
                if let Err(err) = companion.submit(crate::ledger::Submission::Voice(job), slot, Sender::Player, &text) {
                    let _ = deliver(Out::Line(Line::new(slot, "error", &format!("Request not accepted: {err}")).job(job, State::Failed)));
                }
            });
            Ok(())
        }
    }
}
