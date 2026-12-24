//! Push-to-talk voice capture. Hold a controller chord, speak, release: Whisper
//! gets the whole clip at release, or the streaming engine (stream.rs)
//! hears it while the button is held and has the text at release. Stays on this
//! machine, so a hot mic can't leak the room.
//!
//! Its own crate, so editing the companion never invalidates the CUDA build.
//! Both engines are kept, or none (`speech=whisper|streaming|none`, unset is none;
//! the player, 2026-11-11: Whisper is more accurate, streaming much faster): with
//! none no engine loads and no mic opens, requests are typed, the loop still reads
//! the keys and the talk button's hold does nothing. sherpa-onnx is linked as DLLs
//! (Cargo.toml says why), so they sit beside every exe: the bin copy and the
//! release copy them. Feedback is rumble with a pad, beeps without one.

#[cfg(test)]
#[macro_use]
extern crate wc_tickets;

use std::{
    io,
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        mpsc::TryRecvError,
        Mutex,
    },
    thread,
    time::{Duration, Instant},
};

mod worker;
pub use worker::worker;
use worker::{Engine, DEADLINE, MAX_PENDING};

use wow_companion_pad::{self as pad, Pad};

mod bluetooth;
mod mic;
mod transcribe;
mod stream;
mod cue;
use bluetooth::*;
use mic::*;
use transcribe::*;
use cue::*;
pub use bluetooth::reconnect;
pub use mic::{Input, formats, input_names, miccheck, microphones, speakers};
pub use transcribe::transcribe_file;
pub use stream::transcribe_stream_file;

const POLL: Duration = Duration::from_millis(16);
/// A press released this quickly was a tap, not speech, and is no clip: the
/// game answers the talk button's tap itself (it opens the Companion window).
const TAP: Duration = Duration::from_millis(350);
// A Bluetooth pad sleeps and a headset drops its hands-free link: a lost device is
// reopened on this cadence until it comes back.
const RETRY: Duration = Duration::from_secs(2);
// rumble strength for the listening pulses, of 255 (the test buzz was 192)
const PULSE: u8 = 160;
// the closing pulse: softer than the opening one, so the two are told apart
const PULSE_SOFT: u8 = 90;

/// True while a press is recorded: every clean exit waits for the release, so
/// no clip is cut off halfway.
pub static HOLDING: AtomicBool = AtomicBool::new(false);
/// The speech engine's mic is gone (unplugged, or a headset taken by a phone)
/// until it is back; never with speech off, which opens no mic. The game shows
/// it on its status mark.
pub static MIC_GONE: AtomicBool = AtomicBool::new(false);
/// Clips handed to the speech engine whose words (or why there are none) have not
/// been handed on yet: a restart waits for none.
pub static PENDING: AtomicUsize = AtomicUsize::new(0);

/// Set by `close`: the voice loop closes the mic properly and returns.
pub static SHUTDOWN: AtomicBool = AtomicBool::new(false);
/// What the voice loop logs once it has closed the mic for `close`.
pub const CLOSED: &str = "voice loop stopped, microphone closed";
/// The thread inside `listen`, while one is: it holds the mic.
static LISTENER: Mutex<Option<thread::ThreadId>> = Mutex::new(None);
/// How long `close` waits for the voice loop to close the mic.
const CLOSE_WAIT: Duration = Duration::from_secs(3);

/// Clears `LISTENER` as `listen` ends, by return or unwind, after its mic is dropped.
struct Listening;

impl Drop for Listening {
    fn drop(&mut self) {
        *LISTENER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = None;
    }
}

/// Close the mic before the process ends: the voice loop drops it and leaves
/// `listen`, waited for up to `CLOSE_WAIT`. Abandoning a live hands-free stream
/// (a killed process, an exit that skips the voice loop's destructors) is the
/// likeliest way to wedge the link, so every exit comes through here. On the
/// voice loop's own thread there is no wait: it drops its mic as it returns or
/// unwinds.
pub fn close() {
    SHUTDOWN.store(true, Ordering::SeqCst);
    let me = thread::current().id();
    let asked = Instant::now();
    while LISTENER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).is_some_and(|listener| listener != me)
        && asked.elapsed() < CLOSE_WAIT
    {
        thread::sleep(Duration::from_millis(20));
    }
}
/// Set by the companion when something could not reach the game (every slot
/// spent): the voice loop answers with three quick pulses, which need no slot.
pub static ALERT: AtomicBool = AtomicBool::new(false);
/// The companion has taken over and can read keys and serve typed requests.
/// The configured speech engine may still be loading.
pub static READY: AtomicBool = AtomicBool::new(false);
/// Set by a companion about to exit, or to hand over to a newer copy once that
/// copy is listening: this one takes no new press (`admit`), so a press is never
/// handled twice, while the one being held and its requests in flight finish.
pub static DEAF: AtomicBool = AtomicBool::new(false);
/// Paused by the player (the tray's "Pause listening"): the talk button does
/// nothing until resumed. Its own flag, so a resume can never undo a hand-over's
/// DEAF.
pub static PAUSED: AtomicBool = AtomicBool::new(false);

/// The spell and macro names each clip's prompt carries, set by the companion
/// when a save lands (it changes only at a reload): read here per clip, never
/// parsed on the loop (a 3.8 MB save was, at every press, 2026-12-04).
static VOCABULARY: std::sync::Mutex<Option<std::sync::Arc<Vec<String>>>> = std::sync::Mutex::new(None);

pub fn set_vocabulary(words: Vec<String>) {
    *VOCABULARY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(std::sync::Arc::new(words));
}

fn vocabulary() -> std::sync::Arc<Vec<String>> {
    VOCABULARY.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone().unwrap_or_default()
}

/// The game names each capture. A poll or command can only complete that attempt.
struct Binding {
    id: String,
    key: &'static str,
    since: Instant,
    pressed: Vec<pad::Button>,
}
static BINDING: Mutex<Option<Binding>> = Mutex::new(None);
const BIND_WAIT: Duration = Duration::from_secs(30);

fn capture() -> std::sync::MutexGuard<'static, Option<Binding>> {
    let mut binding = BINDING.lock().unwrap();
    if binding.as_ref().is_some_and(|b| b.since.elapsed() >= BIND_WAIT) {
        *binding = None;
    }
    binding
}

pub fn start_capture(key: &'static str, id: &str) {
    *capture() = Some(Binding { key, id: id.into(), since: Instant::now(), pressed: Vec::new() });
}

pub fn active_capture() -> Option<String> {
    capture().as_ref().map(|b| b.id.clone())
}

pub fn finish_capture(key: &str, id: &str) -> Option<Vec<pad::Button>> {
    capture().take_if(|b| b.key == key && b.id == id).map(|b| b.pressed)
}

/// Settings changed on the game's settings page (`pad::KEYS`, `feedback`,
/// `mic`, `speech`), for the loop to take between presses; no restart, so a
/// request in flight never holds one up.
static CHANGES: Mutex<Vec<(String, String)>> = Mutex::new(Vec::new());
/// The options the loop runs with now, as `key=value`; `APPLIED` counts each
/// time they change, for `status` to be sent again.
static RUNNING: Mutex<Vec<String>> = Mutex::new(Vec::new());
pub static APPLIED: AtomicUsize = AtomicUsize::new(0);

/// Hand the loop a setting to take: the talk and conversation buttons, feedback
/// and the mic at once (the mic switched between presses), a speech engine once
/// it has loaded beside the one in use.
pub fn change(key: &str, value: &str) {
    CHANGES.lock().unwrap().push((key.to_string(), value.to_string()));
}

/// The options the loop runs with now.
pub fn running() -> Vec<String> {
    RUNNING.lock().unwrap().clone()
}

fn publish(options: &[String]) {
    *RUNNING.lock().unwrap() = options.to_vec();
    APPLIED.fetch_add(1, Ordering::SeqCst);
}

/// Physical bindings. The picker resolves shortcuts to destinations on each press.
struct Keys {
    talk: Option<pad::Bound>,
    /// in `pad::KEYS` order, which is the order a tie goes to
    chords: Vec<(&'static str, pad::Bound)>,
}

impl Keys {
    /// `pad` is the controller's `vid:pid`, None without one.
    fn read(options: &[String], pad: Option<(u16, u16)>) -> io::Result<Keys> {
        let (vid, pid) = pad.unwrap_or((0, 0));
        let bound = |key: &str| pad::bound(key, option(options, key), vid, pid);
        let mut chords = Vec::new();
        for &key in &pad::KEYS[1..] {
            if let Some(each) = bound(key)? {
                chords.push((key, each));
            }
        }
        Ok(Keys { talk: bound("talk")?, chords })
    }

    /// Pick once per input sample. The longest newly completed chord wins,
    /// with ties in binding order, independent of HID report order (Pad.lua).
    fn pick(&self, held: impl Fn(&pad::Button) -> bool, pressed: Option<&[pad::Button]>) -> Option<&'static str> {
        let mut best: Option<&(&'static str, pad::Bound)> = None;
        for each in &self.chords {
            let (_, chord) = each;
            if chord.presses.iter().all(&held)
                && pressed.is_none_or(|new| new.iter().any(|press| chord.presses.contains(press)))
                && best.is_none_or(|(_, most)| chord.presses.len() > most.presses.len())
            {
                best = Some(each);
            }
        }
        best.map(|(key, _)| *key)
    }

    /// The keyboard keys and mouse buttons the keys hold: the ones read at every
    /// poll (all of them only while a key is being set).
    fn keyboard(&self) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        for bound in self.talk.iter().chain(self.chords.iter().map(|(_, chord)| chord)) {
            for button in &bound.presses {
                if let pad::Button::Key(vk) = button {
                    if !out.contains(vk) {
                        out.push(*vk);
                    }
                }
            }
        }
        out
    }
}

/// The feedback the options ask for: `rumble`, `beep` or `both`; unset, rumble
/// with a controller and beeps without one. Cues in a Bluetooth headset play over
/// its hands-free link (8 kHz), which hisses whenever anything plays; the pad's
/// rumble is instant, silent and in the player's hands.
pub fn feedback_of(options: &[String]) -> &str {
    option(options, "feedback").unwrap_or(if option(options, "pad").is_some() { "rumble" } else { "beep" })
}

/// (rumbles, beeps)
fn feedback(options: &[String]) -> (bool, bool) {
    let feedback = feedback_of(options);
    (feedback == "rumble" || feedback == "both", feedback == "beep" || feedback == "both")
}

/// The speech engine `speech=` names: Whisper on `model=`, the streaming engine
/// (stream.rs) on `stream_model=`, or none (`none` or unset: requests are typed).
pub fn speech_of(options: &[String]) -> &str {
    option(options, "speech").unwrap_or("none")
}

fn begin_press(chord: Option<&str>, at: Instant, heard: &mut impl FnMut(Event) -> io::Result<()>,
               record: impl FnOnce()) -> io::Result<Picker> {
    let picker = Picker::start(chord);
    heard(Event::Press(Some((picker.slot, at))))?;
    record();
    Ok(picker)
}

/// Take a new press, unless this companion is `DEAF`. The press is marked before
/// `DEAF` is read, and whoever sets `DEAF` reads `HOLDING` after it: one always
/// sees the other, so no press starts unseen by an exit.
fn admit() -> bool {
    HOLDING.store(true, Ordering::SeqCst);
    let admitted = !DEAF.load(Ordering::SeqCst);
    if !admitted { HOLDING.store(false, Ordering::SeqCst); }
    admitted
}

fn end_press(heard: &mut impl FnMut(Event) -> io::Result<()>) {
    if HOLDING.swap(false, Ordering::SeqCst) {
        let _ = heard(Event::Press(None));
    }
}

fn set_speech(options: &mut Vec<String>, speech: &str) {
    options.retain(|item| !item.starts_with("speech="));
    options.push(format!("speech={speech}"));
}

mod targets;
pub use targets::{Roster, Slot};
use targets::Picker;

/// Releases and results are delivered in the same FIFO order, including
/// empty results for every outstanding clip when a worker exits.
#[derive(Debug, PartialEq)]
pub enum Event {
    Log(String),
    Timing(String),
    Press(Option<(Slot, Instant)>),
    Release(Slot, Instant, Instant),
    Words(String),
    Empty(String),
    Unheard(Slot, String),
    Notice(String),
}

impl Event {
    pub fn for_slot(self, slot: Slot) -> Self {
        match self {
            Event::Press(Some((_, at))) => Event::Press(Some((slot, at))),
            Event::Release(_, start, end) => Event::Release(slot, start, end),
            Event::Unheard(_, why) => Event::Unheard(slot, why),
            _ => self,
        }
    }
}

// Each worker owns the sole sender for each of its clips, including queued
// ones. Worker exit drops them all. A late reply cannot satisfy another job.
struct Pending {
    slot: Slot,
    level: f32,
    seconds: f32,
    deadline: Instant,
    reply: std::sync::mpsc::Receiver<io::Result<String>>,
}

impl Pending {
    fn poll(&self) -> Option<io::Result<String>> {
        if Instant::now() >= self.deadline {
            return Some(Err(io::Error::new(io::ErrorKind::TimedOut, "speech engine timed out")));
        }
        Some(match self.reply.try_recv() {
            Ok(result) => result,
            Err(TryRecvError::Empty) => return None,
            Err(TryRecvError::Disconnected) => Err(io::Error::other("speech engine stopped")),
        })
    }
}

/// Automatic worker restarts allowed within RESTART_WINDOW before giving up
/// and asking the user to re-select the engine.
const MAX_AUTO_RESTARTS: usize = 3;
const RESTART_WINDOW: Duration = Duration::from_secs(60);

fn allow_auto_restart(history: &mut std::collections::VecDeque<Instant>, now: Instant) -> bool {
    while history.front().is_some_and(|at| now.saturating_duration_since(*at) > RESTART_WINDOW) {
        history.pop_front();
    }
    if history.len() >= MAX_AUTO_RESTARTS {
        return false;
    }
    history.push_back(now);
    true
}

fn startup(options: &[String]) -> Option<(String, bool)> {
    let choice = speech_of(options);
    (choice != "none").then(|| (choice.to_owned(), false))
}

struct Loading {
    choice: String,
    ready: std::sync::mpsc::Receiver<io::Result<Option<Engine>>>,
}

impl Loading {
    fn start(mut options: Vec<String>, choice: String, persist: bool) -> io::Result<Self> {
        set_speech(&mut options, &choice);
        let (send, ready) = std::sync::mpsc::channel();
        thread::Builder::new().name("load speech".into()).spawn(move || {
            let _ = send.send(load_speech(&options, persist));
        })?;
        Ok(Self { choice, ready })
    }
}

fn speech_change(choice: String, loading: Option<&Loading>, active: Option<&str>) -> Option<(String, bool)> {
    let target = loading.map(|load| load.choice.as_str()).or(active);
    (target != Some(&choice)).then_some((choice, true))
}

// Only the loader waits for a worker or writes settings.
fn load_speech(options: &[String], persist: bool) -> io::Result<Option<Engine>> {
    let choice = speech_of(options);
    let engine = if choice == "none" { None } else {
        Some(Engine::launch(options)?)
    };
    if persist {
        wow_companion_settings::Settings::update(|file| { file.set("speech", choice); Ok(()) })
            .map_err(|e| io::Error::new(e.kind(), format!("Cannot save speech selection: {e}")))?;
    }
    Ok(engine)
}

// Drain queued HID transitions immediately. Idle polls share one wait, including
// when a capture is interrupted or no speech worker is available.
fn poll_inputs(mut sleep: impl FnMut(Duration), mut sample: impl FnMut() -> io::Result<Option<bool>>) -> io::Result<()> {
    while let Some(changed) = sample()? {
        if !changed { sleep(POLL); }
    }
    Ok(())
}

/// A restart's new copy says it is ready inside `take_over` (src/lifecycle.rs
/// `hold`) and the old copy then closes its mic, so the new one's must already be
/// open or a hands-free headset drops its link between them and the first press
/// records silence (docs/history.md). `listen`'s `take_over` takes a `MicOpened`,
/// which only `open_then_take_over` makes, so the order is the type's. No mic
/// opens for speech none.
mod handover {
    use std::io;

    pub struct MicOpened(());

    pub(super) fn open_then_take_over<M>(speech: &str, open: impl FnOnce() -> Option<M>, take_over: impl FnOnce(MicOpened) -> io::Result<()>) -> io::Result<Option<M>> {
        let mic = if speech == "none" { None } else { open() };
        take_over(MicOpened(()))?;
        Ok(mic)
    }

    #[test]
    fn the_mic_opens_before_ownership_is_taken() {
        for (speech, expected) in [("whisper", vec!["mic", "ready"]), ("streaming", vec!["mic", "ready"]), ("none", vec!["ready"])] {
            let order = std::cell::RefCell::new(Vec::new());
            let mic = open_then_take_over(speech, || { order.borrow_mut().push("mic"); Some(()) }, |_| {
                order.borrow_mut().push("ready");
                Ok(())
            }).unwrap();
            assert_eq!(order.into_inner(), expected, "{speech}");
            assert_eq!(mic.is_some(), speech != "none");
        }
    }
}
pub use handover::MicOpened;
use handover::open_then_take_over;

/// Hold the talk button, speak, release; `heard` is told each clip's events.
/// With speech off (`speech_of`) no engine loads and no mic opens: the loop still
/// reads the keys (the settings page sets them by pressing, and a change of
/// `speech` turns hearing on), and the talk button's hold does nothing.
///
/// The talk button and the shortcut chords are the options `pad::KEYS`
/// names, set by pressing them on the game's settings page (`BINDING`): pad
/// buttons, keys or mouse buttons. On the two pad layouts we know they default
/// to minus (Guide on an Xbox pad), which WoW ignores, the shoulders, L2+R2
/// `quick` and L1+R1 dictation; with no controller (`pad=` unset) they wait to be
/// pressed there. We cannot consume the input, so anything the game binds on
/// those buttons fires too.
///
/// Each clip's prompt carries the vocabulary as `set_vocabulary` last set it.
pub fn listen(
    options: &[String],
    take_over: impl FnOnce(MicOpened) -> io::Result<()>,
    mut heard: impl FnMut(Event) -> io::Result<()>,
) -> io::Result<()> {
    // declared before the mic, so it is cleared after the mic is dropped
    *LISTENER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(thread::current().id());
    let _listening = Listening;
    let mut options = options.to_vec();
    // the pad: `pad=vid:pid` or `pad=xinput`, picked in the setup window; none
    // for a keyboard and mouse
    let chosen = option(&options, "pad").map(pad::split).transpose()?;
    let mut keys = Keys::read(&options, chosen)?;
    let mut wanted_mic = option(&options, "mic").map(str::to_string);
    let mut engine: Option<Engine> = None;
    let mut requested = startup(&options);
    let mut results = std::collections::VecDeque::<Pending>::new();
    let mut loading = None;
    let mut controller = match chosen.map(|(vid, pid)| Pad::open(vid, pid)) {
        Some(Ok(opened)) => Some(opened),
        Some(Err(err)) => {
            println!("controller not found ({err}); will pick it up when it connects");
            None
        }
        None => None,
    };
    let mut opening: Option<std::sync::mpsc::Receiver<io::Result<Microphone>>> = None;
    // A Bluetooth headset holding HFP for the mic has its A2DP render endpoint
    // switched off, so the cue has to name the hands-free one or it plays into a
    // dead device. Nothing is audible and nothing errors.
    let cue_device = option(&options, "cue").map(str::to_string);
    let cue_volume = option(&options, "volume")
        .and_then(|given| given.parse().ok())
        .unwrap_or(CUE_VOLUME);

    // The command service can ask for status as soon as it starts.
    publish(&options);
    // The mic opens on this thread before this copy takes its service: a mic
    // that hangs opening holds the handover until it opens (a restart's old
    // copy keeps serving and gives up at its deadline). The engine loads after.
    let wanted = requested.as_ref().map_or("none", |(choice, _)| choice.as_str()).to_owned();
    let mut microphone = open_then_take_over(&wanted, || {
        Microphone::open(wanted_mic.as_deref()).map_err(|err| eprintln!("microphone: {err}")).ok()
    }, take_over)?;
    if SHUTDOWN.load(Ordering::SeqCst) { return Ok(()) }
    READY.store(true, Ordering::SeqCst);
    let (mut rumbles, mut beeps) = feedback(&options);
    // its own handle and thread, so a pulse keeps time while this loop transcribes
    let rumbler = chosen.map(|(vid, pid)| pad::Rumbler::new(vid, pid));
    let rumble = |steps: &[(u64, u8, u8)]| {
        if let Some(rumbler) = &rumbler {
            rumbler.play(steps);
        }
    };
    let mut holding = false;
    // the buttons held at the last read, to see one going down
    let mut was_down: Vec<pad::Button> = Vec::new();
    let mut picker = Picker::start(None);
    let mut blocked = false;
    let mut pad_used = false;
    let mut failed = false;
    let mut pressed_at = Instant::now();
    // the opening pulse waits until a press has outlasted a tap: a tap (which
    // the game handles itself, opening the window) stays silent, and feeling
    // the pulse means "this is a hold, I'm listening"
    let mut pulsed = false;
    let mut retry_pad = Instant::now();
    let mut retry_mic = Instant::now();
    let mut healed_at: Option<Instant> = None;
    let mut worker_restarts = std::collections::VecDeque::<Instant>::new();
    poll_inputs(thread::sleep, || {
        // One admitted generation at a time. A timeout retires every queued
        // clip on that process, so later requests cannot pile up behind it.
        while !failed {
            let Some(result) = results.front().and_then(Pending::poll) else { break };
            let Pending { slot, level, seconds, .. } = results.pop_front().unwrap();
            match result {
                Ok(text) if text.is_empty() => {
                    let _ = heard(Event::Log(format!("heard nothing (level {level:.4})")));
                    let _ = heard(Event::Empty("I heard nothing in that clip, so nothing was sent.".into()));
                }
                Ok(text) => {
                    let _ = heard(Event::Timing("transcript reached the voice loop".into()));
                    let _ = heard(Event::Log(format!("heard ({seconds:.1}s, {slot:?}, level {level:.4})")));
                    heard(Event::Words(text))?;
                }
                Err(err) => {
                    failed = true;
                    let _ = heard(Event::Log(format!("transcribe failed: {err}")));
                    let _ = heard(Event::Empty(format!("I could not transcribe that clip ({err}), so nothing was sent.")));
                }
            }
            PENDING.store(results.len(), Ordering::SeqCst);
        }
        if failed {
            failed = false;
            let previous = speech_of(&options).to_owned();
            engine = None;
            set_speech(&mut options, "none");
            publish(&options);
            microphone = None;
            if holding { holding = false; blocked = true; end_press(&mut heard); }
            let restarting = previous != "none" && requested.is_none() && loading.is_none()
                && allow_auto_restart(&mut worker_restarts, Instant::now());
            let why = if restarting {
                "Speech engine interrupted; restarting automatically."
            } else {
                "Speech worker stopped. Re-select the engine to retry."
            };
            for _ in results.drain(..) {
                let _ = heard(Event::Empty(why.into()));
            }
            PENDING.store(0, Ordering::SeqCst);
            if restarting {
                let _ = heard(Event::Log(format!("speech worker restarting automatically ({previous})")));
                requested = Some((previous, false));
            } else {
                let _ = heard(Event::Notice("Speech stopped. Type requests or re-select the engine to restart.".into()));
            }
        }
        if SHUTDOWN.load(Ordering::SeqCst) {
            for _ in results.drain(..) {
                let _ = heard(Event::Empty("Speech stopped before recognition completed.".into()));
            }
            PENDING.store(0, Ordering::SeqCst);
            end_press(&mut heard);
            // close the mic properly: an abandoned stream can wedge the link
            drop(microphone.take());
            let _ = heard(Event::Log(CLOSED.into()));
            return Ok(None);
        }
        // settings changed on the game's page, taken between presses
        if !holding {
            let changes = std::mem::take(&mut *CHANGES.lock().unwrap());
            for (key, value) in changes {
                let mut next = options.clone();
                next.retain(|each| each.split_once('=').is_none_or(|(name, _)| name != key));
                next.push(format!("{key}={value}"));
                let _ = heard(Event::Log(format!("setting {key} = {value}")));
                match key.as_str() {
                    key if pad::KEYS.contains(&key) => match Keys::read(&next, chosen) {
                        Ok(read) => keys = read,
                        Err(err) => {
                            let _ = heard(Event::Log(format!("  not taken: {err}")));
                            continue;
                        }
                    },
                    "feedback" => (rumbles, beeps) = feedback(&next),
                    // the mic in use closed properly, the new one opened below
                    "mic" => {
                        wanted_mic = Some(value);
                        opening = None;
                        healed_at = None;
                        drop(microphone.take());
                        retry_mic = Instant::now();
                    }
                    "speech" => {
                        requested = speech_change(value, loading.as_ref(), engine.as_ref().map(|_| speech_of(&options)));
                        continue;
                    }
                    _ => {
                        let _ = heard(Event::Log(format!("  not a setting the loop takes: {key}")));
                        continue;
                    }
                }
                options = next;
                publish(&options);
            }
            if results.is_empty() {
                if loading.is_none() && let Some((choice, persist)) = requested.take() {
                    loading = Some(Loading::start(options.clone(), choice, persist)?);
                }
                if let Some(load) = loading.take() {
                    match load.ready.try_recv() {
                        Ok(Ok(loaded)) => {
                            engine = loaded;
                            if engine.is_none() {
                                microphone = None;
                                opening = None;
                            }
                            set_speech(&mut options, &load.choice);
                            publish(&options);
                            retry_mic = Instant::now();
                        }
                        Err(TryRecvError::Empty) => loading = Some(load),
                        failure => {
                            if engine.is_none() {
                                // the mic opened for this engine at the start goes with it
                                microphone = None;
                                set_speech(&mut options, "none");
                                publish(&options);
                            }
                            let why = match failure {
                                Ok(Err(e)) => format!("Cannot load {}: {e}", load.choice),
                                _ => "Speech engine loader stopped".to_owned(),
                            };
                            let _ = heard(Event::Notice(format!("{why}. Typing remains available.")));
                        }
                    }
                }
            }
        }
        // Broken streams end their clip. Only reconnect a stalled device between presses.
        let mut reconnect = None;
        let broken = microphone.as_ref().is_some_and(Microphone::broken);
        let heal_stall = !broken && !holding
            && microphone.as_mut().is_some_and(|mic| mic.reconnect_due(&mut healed_at));
        if broken || heal_stall {
            if holding {
                holding = false;
                blocked = true;
                end_press(&mut heard);
                failed = engine.as_ref().is_some_and(|e| !e.cancel());
                let _ = heard(Event::Unheard(picker.slot, "Microphone interrupted. Release and try again.".into()));
            }
            let mic = microphone.take().unwrap();
            if heal_stall {
                reconnect = mic.endpoint;
                let _ = heard(Event::Notice("Microphone stalled; reconnecting Bluetooth audio.".into()));
            }
            retry_mic = Instant::now();
        }
        if engine.is_some() && microphone.is_none() {
            if let Some(rx) = &opening {
                match rx.try_recv() {
                    Ok(result) => {
                        microphone = result.map_err(|err| heard(Event::Log(format!("microphone: {err}")))).ok();
                        opening = None;
                    }
                    Err(TryRecvError::Disconnected) => opening = None,
                    Err(TryRecvError::Empty) => {}
                }
            } else if Instant::now() >= retry_mic {
                retry_mic = Instant::now() + RETRY;
                let wanted = wanted_mic.clone();
                let (tx, rx) = std::sync::mpsc::channel();
                thread::spawn(move || {
                    if let Some(id) = reconnect {
                        if reconnect_bluetooth_audio(&id).is_ok() {
                            // Give Windows Bluetooth HFP time to tear down and re-enumerate
                            // before reopening the WASAPI endpoint.
                            thread::sleep(Duration::from_millis(1500));
                        }
                    }
                    let _ = tx.send(Microphone::open(wanted.as_deref()));
                });
                opening = Some(rx);
            }
        }
        MIC_GONE.store(engine.is_some() && microphone.is_none(), Ordering::Relaxed);
        if let Some((vid, pid)) = chosen.filter(|_| controller.is_none() && Instant::now() >= retry_pad) {
            retry_pad = Instant::now() + RETRY;
            if let Ok(opened) = Pad::open(vid, pid) {
                let _ = heard(Event::Log("controller back".into()));
                controller = Some(opened);
            }
        }
        let changed = match controller.as_mut().map(Pad::refresh) {
            Some(Err(err)) => {
                let _ = heard(Event::Log(format!("controller lost ({err})")));
                controller = None;
                retry_pad = Instant::now() + RETRY;
                if holding && pad_used {
                    if let Some(mic) = &microphone { mic.end(); }
                    failed = engine.as_ref().is_some_and(|e| !e.cancel());
                    holding = false;
                    end_press(&mut heard);
                    blocked = true;
                    let _ = heard(Event::Unheard(picker.slot, "Controller disconnected. Release and try again.".into()));
                }
                false
            }
            Some(Ok(changed)) => changed,
            None => false,
        };
        let binding = active_capture();
        // what is down: the pad's buttons, and the keys the companion's keys
        // hold, or every key while one is being set
        let mut down: Vec<pad::Button> = controller.iter().flat_map(Pad::down).map(pad::Button::Pad).collect();
        if binding.is_some() {
            down.extend(pad::keyboard::down().into_iter().map(pad::Button::Key));
        } else {
            down.extend(keys.keyboard().into_iter().filter(|vk| pad::keyboard::held(*vk)).map(pad::Button::Key));
        }
        let pressed: Vec<pad::Button> = down.iter().filter(|button| !was_down.contains(button)).copied().collect();
        was_down.clone_from(&down);
        if let Some(id) = &binding {
            if let Some(each) = capture().as_mut().filter(|b| b.id == *id) {
                for button in &pressed {
                    if !each.pressed.contains(button) {
                        each.pressed.push(*button);
                    }
                }
            }
        }
        let held = |button: &pad::Button| down.contains(button);
        if PAUSED.load(Ordering::SeqCst) {
            if std::mem::take(&mut holding) {
                if let Some(mic) = &microphone {
                    mic.end();
                }
                if let Some(engine) = &engine {
                    failed = !engine.cancel();
                }
            }
            end_press(&mut heard);
            blocked = true;
            return Ok(Some(false));
        }
        if ALERT.swap(false, Ordering::SeqCst) && rumbles {
            rumble(&[(0, PULSE, PULSE), (60, 0, 0), (120, PULSE, PULSE), (180, 0, 0), (240, PULSE, PULSE), (300, 0, 0)]);
        }
        let talking = keys.talk.as_ref().is_some_and(|talk| talk.presses.iter().all(held));
        if !talking { blocked = false; }
        if talking && (binding.is_some() || engine.is_none() || microphone.is_none()) { blocked = true; }
        let pick = if talking && (!holding || !pressed.is_empty()) {
            keys.pick(held, holding.then_some(pressed.as_slice()))
        } else { None };
        if !holding && talking && !blocked && results.len() >= MAX_PENDING {
            blocked = true;
            let _ = heard(Event::Notice("Speech queue full. Wait for a result and press again.".into()));
        }
        let held = talking && !blocked;
        let (Some(engine), Some(mic)) = (&engine, &microphone) else { return Ok(Some(changed)) };

        match (held, holding) {
            (true, false) => {
                if !admit() {
                    blocked = true;
                    return Ok(Some(changed));
                }
                pressed_at = Instant::now();
                picker = begin_press(pick, pressed_at, &mut heard, || {
                    mic.start();
                    failed = !engine.start(mic.rate);
                })?;
                pad_used = keys.talk.as_ref().is_some_and(|t| t.presses.iter().any(|b| matches!(b, pad::Button::Pad(_))));
                if beeps {
                    cue(cue_device.clone(), cue_volume, &CUE_OPEN);
                }
                pulsed = false;
                let _ = heard(Event::Log("listening".into()));
            }
            (false, true) => {
                let slot = picker.slot;
                let _ = heard(Event::Timing(format!("released {slot:?}")));
                // the recording ends first, so the streaming engine's last piece
                // is the last of the audio
                mic.end();
                if !engine.feed(mic) || mic.broken() {
                    failed = !mic.broken() || !engine.cancel();
                    holding = false;
                    end_press(&mut heard);
                    let _ = heard(Event::Unheard(slot, "Recording interrupted. Nothing was sent.".into()));
                    return Ok(Some(changed));
                }
                let (clip, seconds, level) = if engine.streaming {
                    let (seconds, level) = mic.finish_streaming();
                    (Vec::new(), seconds, level)
                } else {
                    let clip = mic.stop();
                    let seconds = clip.len() as f32 / WHISPER_RATE as f32;
                    let level = loudness(&clip);
                    (clip, seconds, level)
                };
                if beeps {
                    // falling fifth on release: rising means live, falling means it has it
                    cue(cue_device.clone(), cue_volume, &CUE_SHUT);
                }
                if rumbles && pulsed {
                    // one softer, shorter pulse, not two: got it;
                    // none after a tap, which never got the opening pulse either
                    rumble(&[(0, PULSE_SOFT, PULSE_SOFT), (80, 0, 0)]);
                }
                if mic.broken() || blocked {
                    failed = !engine.cancel();
                    let _ = heard(Event::Unheard(slot, "Recording cancelled. Nothing was sent.".into()));
                } else if pressed_at.elapsed() < TAP {
                    failed = !engine.cancel();
                    let _ = heard(Event::Log("tap".into()));
                } else if Duration::from_secs_f32(seconds) < MINIMUM_CLIP {
                    // held long enough to mean it, yet almost no audio arrived
                    failed = !engine.cancel();
                    let _ = heard(Event::Log(format!("too short, ignored ({seconds:.2}s of audio)")));
                    let _ = heard(Event::Unheard(slot, format!(
                        "I got only {seconds:.1}s of audio from that press, so nothing was sent. If you spoke, the mic may not be sending."
                    )));
                } else {
                    // Every clip goes to the engine; none is judged by volume: a
                    // floor on level would drop a real, quiet sentence without a
                    // word to the player.
                    heard(Event::Release(slot, pressed_at, Instant::now()))?;
                    let (done, reply) = std::sync::mpsc::channel();
                    results.push_back(Pending { slot, level, seconds, reply,
                        deadline: Instant::now() + DEADLINE });
                    PENDING.store(results.len(), Ordering::SeqCst);
                    failed = !engine.finish(clip, done);
                }
            }
            (true, true) => {
                if let Some(key) = pick && picker.press(key) {
                    heard(Event::Press(Some((picker.slot, pressed_at))))?;
                    if rumbles { rumble(&[(0, PULSE_SOFT, PULSE_SOFT), (32, 0, 0)]); }
                }
                failed = !engine.feed(mic);
                if rumbles && !pulsed && pressed_at.elapsed() >= TAP {
                    // one firm pulse: past a tap, so listening
                    pulsed = true;
                    rumble(&[(0, PULSE, PULSE), (120, 0, 0)]);
                }
            }
            _ => {}
        }
        holding = held;
        if held {
            if pick.is_some() && down.iter().any(|b| matches!(b, pad::Button::Pad(_))) { pad_used = true; }
        } else { end_press(&mut heard); }
        Ok(Some(changed))
    })
}

#[cfg(test)]
mod slot_tests {
    use super::{pad, Event, Keys, Slot};

    #[test]
    fn startup_keeps_the_configured_choice_visible() {
        // a mic no PC has: the handover's open fails without opening a device
        let options = vec!["speech=streaming".to_owned(), "mic=wc-test-no-such-mic".to_owned()];
        let mut observed = None;
        let result = super::listen(&options, |_| {
            observed = Some(super::running());
            Err(std::io::Error::other("stop before hardware polling"))
        }, |_| unreachable!());
        assert!(result.is_err());
        assert_eq!(observed.as_ref(), Some(&options));
        assert_eq!(super::startup(&options), Some(("streaming".into(), false)));
        assert!(super::startup(&[]).is_none());
    }

    #[test]
    fn selecting_the_loading_engine_does_not_launch_it_twice() {
        let options = vec!["speech=streaming".to_owned()];
        let (choice, _) = super::startup(&options).unwrap();
        let (_worker, ready) = std::sync::mpsc::channel();
        let load = super::Loading { choice, ready };
        let select = |value: &str| super::speech_change(value.into(), Some(&load), None);
        assert!(select("streaming").is_none());
        assert_eq!(select("none"), Some(("none".into(), true)));
        assert!(super::speech_change("streaming".into(), None, Some("streaming")).is_none());
        assert!(super::speech_change("streaming".into(), None, None).is_some());
    }

    #[test]
    fn a_deaf_companion_keeps_the_held_press_and_takes_no_new_one() {
        use super::{admit, end_press, Ordering, DEAF, HOLDING};
        assert!(admit());
        DEAF.store(true, Ordering::SeqCst);
        assert!(HOLDING.load(Ordering::SeqCst), "the held press goes on");
        end_press(&mut |_| Ok(()));
        assert!(!admit());
        assert!(!HOLDING.load(Ordering::SeqCst), "a refused press holds up no exit");
        DEAF.store(false, Ordering::SeqCst);
        assert!(admit(), "a hand-over that failed listens again");
        end_press(&mut |_| Ok(()));
    }

    #[test]
    fn a_press_precedes_microphone_start() {
        let at = super::Instant::now();
        let (send, events) = std::sync::mpsc::channel();
        let mut heard = |event| { send.send(event).unwrap(); Ok(()) };
        super::begin_press(None, at, &mut heard, || {
            assert_eq!(events.try_recv().unwrap(), Event::Press(Some((Slot::MAIN, at))));
        }).unwrap();
        assert!(events.try_recv().is_err());
    }

    #[test]
    fn every_input_path_observes_poll() {
        let mut samples = [true, false, false, true].into_iter();
        let mut waits = Vec::new();
        super::poll_inputs(|delay| waits.push(delay), || Ok(samples.next())).unwrap();
        assert_eq!(waits, [super::POLL, super::POLL]);
    }

    #[test]
    fn transient_worker_failures_auto_restart_up_to_budget() {
        let mut history = std::collections::VecDeque::new();
        let t0 = super::Instant::now();
        assert!(super::allow_auto_restart(&mut history, t0));
        assert!(super::allow_auto_restart(&mut history, t0 + super::Duration::from_secs(5)));
        assert!(super::allow_auto_restart(&mut history, t0 + super::Duration::from_secs(10)));
        assert!(!super::allow_auto_restart(&mut history, t0 + super::Duration::from_secs(15)));
        assert!(super::allow_auto_restart(&mut history, t0 + super::Duration::from_secs(65)));
    }

    #[test]
    fn worker_exit_fails_only_its_outstanding_clips() {
        for replacing in [false, true] {
            let pending = || {
                let (tx, reply) = std::sync::mpsc::channel();
                (tx, super::Pending { slot: Slot::MAIN, level: 0., seconds: 1., reply,
                    deadline: super::Instant::now() + super::Duration::from_secs(1) })
            };
            let (late, mut expired) = pending();
            expired.deadline = super::Instant::now();
            late.send(Ok("too late".into())).unwrap();
            assert_eq!(expired.poll().unwrap().unwrap_err().kind(), std::io::ErrorKind::TimedOut);
            let (old, clip) = pending();
            let replacement = replacing.then(|| pending());
            assert!(clip.poll().is_none());
            drop(old);
            assert!(clip.poll().unwrap().is_err());
            if let Some((tx, next)) = replacement {
                tx.send(Ok("second".into())).unwrap();
                assert_eq!(next.poll().unwrap().unwrap(), "second");
            }
        }
    }

    #[test]
    fn conversation_identity_is_bounded_and_excludes_dictation() {
        for i in 0..Slot::COUNT {
            let key = if i < 6 { ["main","l1","l2","r1","r2","quick"][i].to_owned() } else { format!("c{}", i-5) };
            let slot = Slot::conversation(&key).unwrap();
            assert_eq!(slot.index() as usize, i);
            assert_eq!(slot.wire(), key);
        }
        for bad in ["say", "c0", "c01", "c250", "../c1"] { assert_eq!(Slot::conversation(bad), None); }
        assert_eq!(Slot::MAIN.key(), "");
    }

    #[test]
    fn an_event_moves_to_another_slot_whole() {
        let at = super::Instant::now();
        assert_eq!(Event::Release(Slot::MAIN, at, at).for_slot(Slot::DICTATION), Event::Release(Slot::DICTATION, at, at));
        assert_eq!(Event::Notice("n".into()).for_slot(Slot::DICTATION), Event::Notice("n".into()));
    }

    #[test]
    fn the_biggest_chord_held_picks_and_a_tie_goes_to_the_first() {
        // a DualSense's defaults: the shoulders, L2+R2 `quick`, L1+R1 dictation
        let keys = Keys::read(&[], Some((0x054c, 0x0ce6))).unwrap();
        let button = |name: &str| keys.chords.iter().find(|(slot, _)| *slot == name).unwrap().1.presses[0];
        let (l1, l2, r1, r2) = (button("l1"), button("l2"), button("r1"), button("r2"));
        let pick = |held: &[pad::Button], pressed: Option<pad::Button>| keys.pick(|press| held.contains(press), pressed.as_ref().map(std::slice::from_ref));
        assert_eq!(pick(&[], None), None);
        assert_eq!(pick(&[r1], None), Some("r1"));
        assert_eq!(pick(&[l2, r2], None), Some("quick"));
        assert_eq!(pick(&[l1, r1], None), Some("say"));
        assert_eq!(pick(&[l1, r2], None), Some("l1"));
        assert_eq!(pick(&[l1, l2, r1, r2], None), Some("quick"));
        // during a hold: the chord the button just pressed completes
        assert_eq!(pick(&[l2, r2], Some(r2)), Some("quick"));
        assert_eq!(pick(&[l2, r2, l1], Some(l1)), Some("l1"));
        for new in [[l1, r2], [r2, l1]] {
            assert_eq!(keys.pick(|p| new.contains(p), Some(&new)), Some("l1"));
        }
        // a chord set on the page is read the same way
        let options = ["say=10:0x20 PADPADDLE2".to_string()];
        let keys = Keys::read(&options, Some((0x054c, 0x0df2))).unwrap();
        let paddle = pad::Button::Pad(pad::Press { byte: 10, mask: 0x20 });
        assert_eq!(keys.pick(|button| *button == paddle, None), Some("say"));
        // with no controller: keys and mouse buttons, read only where set
        let options = ["talk=vk:0x05 BUTTON4".to_string(), "l1=vk:0xa0 LSHIFT".to_string()];
        let keys = Keys::read(&options, None).unwrap();
        let shift = pad::Button::Key(0xa0);
        assert_eq!(keys.pick(|button| *button == shift, None), Some("l1"));
        assert_eq!(keys.keyboard(), [0x05, 0xa0]);
        assert_eq!(keys.chords.len(), 1);
    }
}

#[cfg(test)]
mod echo_tests {
    use super::without_echo;

    #[test]
    fn keeps_speech_after_an_echo() {
        assert_eq!(without_echo("Commands: and, uh, put Moonfire on R2"), "and, uh, put Moonfire on R2");
        assert_eq!(without_echo("Put Moonfire on R2."), "Put Moonfire on R2.");
    }

    #[test]
    fn an_echo_alone_is_nothing() {
        assert_eq!(without_echo("Commands:"), "");
        assert_eq!(without_echo("World of Warcraft. Spells and macros:"), "");
        assert_eq!(without_echo("Commands: macro, action bar, slot, bind, chat"), "");
    }
}

fn option<'a>(options: &'a [String], key: &str) -> Option<&'a str> {
    options
        .iter()
        .filter_map(|option| option.split_once('='))
        .find(|(name, _)| *name == key)
        .map(|(_, value)| value)
}
