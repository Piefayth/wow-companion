//! The pad publishes owned events. This worker pairs recognizer results with
//! releases in FIFO order and handles gathering independently of admission.

use std::{collections::{BTreeMap, VecDeque}, io, sync::mpsc, thread, time::Instant};
use wow_companion_voice::{Event, Slot};

use crate::{
    channel::COURIER,
    companion::Companion,
    jobs::{self, Gather, Sender},
    lifecycle::Gathering,
    message::{Line, Msg, Out, State},
};

pub(crate) fn start(companion: Companion, agents: bool) -> io::Result<impl Fn(Event) -> io::Result<()>> {
    let (send, events) = mpsc::channel();
    thread::Builder::new().name("clips".into()).spawn(move || consume(events, companion))?;
    Ok(move |event| {
        if let Event::Timing(what) = event {
            crate::audit::mark(&what);
            return Ok(());
        }
        let event = if agents { event } else { event.for_slot(Slot::DICTATION) };
        send.send((event, Gathering::start())).map_err(|_| io::Error::other("clip worker stopped"))
    })
}

fn consume(events: mpsc::Receiver<(Event, Gathering)>, companion: Companion) {
    let mut pending = VecDeque::new();
    let mut gathering = BTreeMap::<u64, (Slot, Gathering)>::new();
    let mut press: Option<(Slot, Instant)> = None;
    loop {
        // Process queued press edges before deciding a job has gone quiet.
        let (event, active) = if let Ok(pair) = events.try_recv() {
            pair
        } else {
            let mut deadline = None;
            gathering.retain(|&job, (slot, _)| {
                let held = press.filter(|(s, _)| *s == *slot).map(|(_, at)| at);
                match jobs::gathered(job, jobs::JOIN, held) {
                    Gather::Pending => true,
                    Gather::Until(at) => {
                        deadline = Some(deadline.map_or(at, |d: Instant| d.min(at)));
                        true
                    }
                    Gather::Ready(text) => { submit(companion.clone(), job, slot.key(), text); false }
                    Gather::Cancelled => false,
                }
            });
            match deadline {
                Some(at) => match events.recv_timeout(at.saturating_duration_since(Instant::now())) {
                    Ok(pair) => pair,
                    Err(mpsc::RecvTimeoutError::Timeout) => continue,
                    Err(mpsc::RecvTimeoutError::Disconnected) => return,
                },
                None => match events.recv() { Ok(pair) => pair, Err(_) => return },
            }
        };
        let message = match event {
            Event::Press(now) => { press = now; continue }
            Event::Log(text) => { println!("{text}"); continue }
            Event::Release(slot, start, end) => {
                let (job, new) = jobs::released(slot, start, end);
                pending.push_back((job, slot));
                if !new { continue }
                Out::Now(Msg::new("heard").int("job", job).text("slot", slot.key()).text("state", State::Hearing.name()))
            }
            Event::Notice(text) => Out::Line(Line::new("", "error", &text)),
            Event::Unheard(slot, why) => {
                let conversation = if slot == Slot::DICTATION { "" } else { slot.key() };
                Out::Line(Line::new(conversation, "error", &why))
            }
            Event::Empty(why) => {
                let (job, slot) = pending.pop_front().expect("empty result without release");
                let ended = jobs::empty(job, slot.key());
                if slot == Slot::DICTATION {
                    let mut notice = Msg::new("notice").text("text", &why);
                    if let Some(job) = ended {
                        notice = notice.int("job", job).text("slot", slot.key()).text("state", State::Failed.name());
                    }
                    Out::Now(notice)
                } else {
                    let mut line = Line::new(slot.key(), "error", &why);
                    if let Some(job) = ended { line = line.job(job, State::Failed); }
                    Out::Line(line)
                }
            }
            Event::Words(text) => {
                let (job, slot) = pending.pop_front().expect("words without release");
                let Some((job, first)) = jobs::words(job, slot.key(), &text) else { continue };
                if slot != Slot::DICTATION {
                    if first { gathering.insert(job, (slot, active)); }
                    continue
                }
                Out::Dictation { job, words: text }
            }
            Event::Timing(_) => unreachable!(),
        };
        let _ = COURIER.deliver(message);
    }
}

fn submit(companion: Companion, job: u64, slot: &'static str, text: String) {
    let active = Gathering::start();
    thread::spawn(move || {
        let _active = active;
        crate::audit::mark("gathered");
        if let Err(err) = companion.submit(crate::ledger::Submission::Voice(job), slot, Sender::Player, &text) {
            let _ = COURIER.deliver(Out::Line(Line::new(slot, "error", &format!("Request not accepted: {err}")).job(job, State::Failed)));
        }
    });
}
