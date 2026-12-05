//! What the voice loop tells the companion (`voice::Event`), turned into jobs and
//! messages. Called on the voice loop's own thread, so nothing here waits on anything a
//! request can hold: messages go to the courier (`channel::deliver`), requests to threads
//! of their own (`Companion`).

use std::{io, sync::atomic::Ordering, thread, time::Duration};

use wow_companion_voice::{self as voice, Event, Slot};

use crate::{
    channel::deliver,
    companion::Companion,
    jobs::{self, Sender},
    lifecycle::InFlight,
    message::{self, Line, Msg, Out, State},
};

/// How long after the last clip a request waits for the player to add to it:
/// long enough to slip off the button and back on, short enough not to be felt.
const GATHER: Duration = Duration::from_millis(500);

pub(crate) fn on(companion: &Companion, agents: bool, event: Event) -> io::Result<()> {
    let dictation = Slot::Dictation.key();
    // dictation only: every clip is dictation's (its words to the chat box,
    // its notices as dictation's)
    let event = if agents { event } else { event.for_slot(Slot::Dictation) };
    match event {
        // the voice loop's own news (a reconnected headset), for the window
        Event::Notice(text) => deliver(Out::Line(Line::new("", "error", text))),
        // The clip is a job from the moment it is let go (src/jobs.rs): a cancel
        // pressed while it is heard ends that job, and its words are dropped when
        // they come back. A new clip's job is named to the game at once (its
        // hearing line carries the id). A clip let go while another of its
        // conversation is still being gathered joins it; dictation's never join,
        // each is sent as it comes back.
        Event::Released(slot) => match jobs::hear(slot.key(), slot != Slot::Dictation) {
            (id, true) => deliver(Out::Now(Msg::new("heard").int("job", id).text("slot", slot.key()).text("state", State::Hearing.name()))),
            (_, false) => Ok(()),
        },
        // dictation's clip came back empty: its job ends, said as dictation's
        // own notice (it is no conversation's), named so its wait ends
        Event::Empty(Slot::Dictation, why) => {
            let mut notice = Msg::new("notice").text("text", why);
            if let Some(job) = jobs::empty(dictation) {
                notice = notice.int("job", job).text("slot", dictation).text("state", State::Failed.name());
            }
            deliver(Out::Now(notice))
        }
        // a clip that came back empty: its notice goes to the conversation it
        // was for, and ends the job its release made, so "hearing you" ends too
        Event::Empty(slot, why) => {
            let mut line = Line::new(slot.key(), "error", why);
            if let Some(job) = jobs::empty(slot.key()) {
                line = line.job(job, State::Failed);
            }
            deliver(Out::Line(line))
        }
        // never released, so no job; dictation's is said in the main conversation
        Event::Unheard(slot, why) => {
            let conversation = if slot == Slot::Dictation { "" } else { slot.key() };
            deliver(Out::Line(Line::new(conversation, "error", why)))
        }
        // L1+R1: dictation, no agent. Sent at once (no gathering): the words
        // go into the chat box (or wait for it) as said, on the channel picked
        // on the chat wheel (the addon adds it)
        Event::Words(Slot::Dictation, text) => {
            // its clip's job ends answered with the message that carries the words
            let Some((job, _)) = jobs::words(dictation, text) else {
                println!("  dropped: dictation cancelled while being heard");
                return Ok(());
            };
            let _ = jobs::advance(job, State::Answered);
            let ended = |msg: Msg| msg.int("job", job).text("slot", dictation).text("state", State::Answered.name());
            println!("  dictated: {text}");
            // no line in a conversation (agents need not see every
            // dictation); the chat box itself shows it
            deliver(Out::Now(ended(message::dictated(text))))
        }
        Event::Words(slot, text) => {
            let slot = slot.key().to_string();
            // Gathered, not sent at once: the player often lets go before they
            // are finished, and a second press within GATHER of the last clip
            // adds to the same request instead of starting another. The job
            // collects the words (src/jobs.rs).
            let Some((job, first)) = jobs::words(&slot, text) else {
                println!("  dropped: cancelled while being heard");
                return Ok(());
            };
            if !first {
                println!("  added to the request being gathered");
                return Ok(());
            }
            // counted from now, not from when the agent starts: gathering and
            // queueing are part of the request
            let (companion, in_flight) = (companion.clone(), InFlight::start());
            thread::spawn(move || {
                let _in_flight = in_flight;
                voice::mark("request thread up");
                let text = loop {
                    thread::sleep(Duration::from_millis(100));
                    match jobs::gathered(job, GATHER, voice::HOLDING.load(Ordering::Relaxed)) {
                        None => continue,
                        Some(Ok(words)) => break words,
                        Some(Err(state)) => {
                            println!("  dropped: {} while being gathered", state.name());
                            // cancelled while heard: what was said stays in the
                            // conversation, marked cancelled (the window draws
                            // only what the PC numbers, so this is its line)
                            if state == State::Cancelled {
                                let said = jobs::get(&[job]).first().map(|j| j.text.trim().to_string()).unwrap_or_default();
                                let said = if said.is_empty() { "(cancelled while it was still being heard)".to_string() } else { said };
                                let _ = deliver(Out::Line(Line::new(&slot, "you", &said).job(job, State::Cancelled)));
                            }
                            return;
                        }
                    }
                };
                voice::mark("gathered");
                companion.request(&slot, Sender::Player, text, job, false);
            });
            Ok(())
        }
    }
}
