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

use whisper_rs::{WhisperContext, WhisperContextParameters};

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
pub use mic::{formats, input_names, miccheck, microphones, speakers};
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

/// One line in `%LOCALAPPDATA%\wow-companion\timing.log`: milliseconds since the
/// epoch and what happened, so the gap from release to words on screen can be
/// split into its parts. Past 8 MB it becomes timing.old.log, as audit.log does.
pub fn mark(what: &str) {
    use std::io::Write;
    let Some(base) = wow_companion_settings::dir() else { return };
    let ms = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or(0);
    let path = base.join("timing.log");
    if std::fs::metadata(&path).is_ok_and(|meta| meta.len() > 8 << 20) {
        let _ = std::fs::rename(&path, path.with_extension("old.log"));
    }
    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
        let _ = writeln!(file, "{ms} {what}");
    }
}

/// True while the talk button is held: a restart waits for the release, so no
/// clip is cut off halfway.
pub static HOLDING: AtomicBool = AtomicBool::new(false);
/// The speech engine's mic is gone (unplugged, or a headset taken by a phone)
/// until it is back; never with speech off, which opens no mic. The game shows
/// it on its status mark.
pub static MIC_GONE: AtomicBool = AtomicBool::new(false);
/// Clips handed to the speech engine whose words (or why there are none) have not
/// been handed on yet: a restart waits for none.
pub static PENDING: AtomicUsize = AtomicUsize::new(0);

/// Set when the companion winds down (an exit, or a restart once the next copy
/// listens): the voice loop closes the mic properly and returns. Abandoning a
/// live hands-free stream (a killed process, an exit that skips destructors) is
/// the likeliest way to wedge the link.
pub static SHUTDOWN: AtomicBool = AtomicBool::new(false);
/// Set once the mic is closed after SHUTDOWN.
pub static STOPPED: AtomicBool = AtomicBool::new(false);
/// Set by the companion when something could not reach the game (every slot
/// spent): the voice loop answers with three quick pulses, which need no slot.
pub static ALERT: AtomicBool = AtomicBool::new(false);
/// True once the loop is reading the keys, its speech engine loaded (or speech
/// off): the companion is up. The in-game "companion" mark beats only while this
/// holds.
pub static READY: AtomicBool = AtomicBool::new(false);
/// Set by a companion handing over to a newer copy once that copy is listening:
/// this one stops reading the keys, so a press is never handled twice, while its
/// requests in flight finish.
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

/// The talk button and each conversation's chord, as the options name them.
struct Keys {
    talk: Option<pad::Bound>,
    /// in `Slot::CHORDS` order, which is the order a tie goes to
    chords: Vec<(Slot, pad::Bound)>,
}

impl Keys {
    /// `pad` is the controller's `vid:pid`, None without one.
    fn read(options: &[String], pad: Option<(u16, u16)>) -> io::Result<Keys> {
        let (vid, pid) = pad.unwrap_or((0, 0));
        let bound = |key: &str| pad::bound(key, option(options, key), vid, pid);
        let mut chords = Vec::new();
        for slot in Slot::CHORDS {
            if let Some(each) = bound(slot.key())? {
                chords.push((slot, each));
            }
        }
        Ok(Keys { talk: bound("talk")?, chords })
    }

    /// The conversation the buttons held pick (the game's Pad.lua holds the same
    /// rule): of the chords fully held, and holding `pressed` when a button was
    /// just pressed, the one with the most buttons; a tie goes to the first.
    fn pick(&self, held: impl Fn(&pad::Button) -> bool, pressed: Option<&pad::Button>) -> Option<Slot> {
        let mut best: Option<&(Slot, pad::Bound)> = None;
        for each in &self.chords {
            let (_, chord) = each;
            if chord.presses.iter().all(&held)
                && pressed.is_none_or(|press| chord.presses.contains(press))
                && best.is_none_or(|(_, most)| chord.presses.len() > most.presses.len())
            {
                best = Some(each);
            }
        }
        best.map(|(slot, _)| *slot)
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
/// Loading is the slow part, so it is done once and kept resident; its results
/// come back on the receiver, in order.
fn load_engine(options: &[String]) -> io::Result<Option<(Engine, std::sync::mpsc::Receiver<Done>)>> {
    let (outbox, results) = std::sync::mpsc::channel::<Done>();
    let engine = match speech_of(options) {
        "none" => return Ok(None),
        "whisper" => {
            let path = option(options, "model")
                .ok_or_else(|| io::Error::other("speech=whisper needs model=<file>: download it in the setup window"))?;
            println!("loading {path}");
            let whisper = WhisperContext::new_with_params(path, WhisperContextParameters::default())
                .map_err(|err| io::Error::other(format!("{err:?}")))?;
            let (jobs, inbox) = std::sync::mpsc::channel::<Job>();
            std::thread::spawn(move || {
                for job in inbox {
                    mark(&format!("whisper start ({:.1}s of audio, prompt {} chars)", job.seconds, job.prompt.len()));
                    let result = transcribe(&whisper, &job.clip, &job.prompt);
                    mark("whisper done");
                    let done = Done { slot: job.slot, level: job.level, seconds: job.seconds, result };
                    if outbox.send(done).is_err() {
                        break;
                    }
                }
            });
            Engine::Whisper(jobs)
        }
        "streaming" => {
            let dir = option(options, "stream_model")
                .map(std::path::PathBuf::from)
                .ok_or_else(|| io::Error::other("speech=streaming needs stream_model=<folder>: download it in the setup window"))?;
            println!("loading the streaming model in {}", dir.display());
            let (feed, inbox) = std::sync::mpsc::channel::<stream::Feed>();
            let (loaded, outcome) = std::sync::mpsc::channel::<Result<(), String>>();
            // the recognizer lives on its own thread from the start: loaded there,
            // the load's outcome reported back before the engine is used
            std::thread::spawn(move || match stream::load(&dir, stream::THREADS) {
                Ok(recognizer) => {
                    let _ = loaded.send(Ok(()));
                    stream::run(recognizer, inbox, outbox);
                }
                Err(err) => {
                    let _ = loaded.send(Err(err.to_string()));
                }
            });
            outcome
                .recv()
                .map_err(|_| io::Error::other("the streaming engine's thread ended while loading"))?
                .map_err(io::Error::other)?;
            Engine::Streaming(feed)
        }
        other => return Err(io::Error::other(format!("speech={other}: it is whisper, streaming or none"))),
    };
    Ok(Some((engine, results)))
}

/// The speech engine the options name: `whisper`, `streaming`, or `none` (unset
/// too: nothing chosen hears nothing).
pub fn speech_of(options: &[String]) -> &str {
    option(options, "speech").unwrap_or("none")
}

/// The speech engine the loop feeds: Whisper takes a whole clip at release; the
/// streaming engine takes the audio while the button is held.
enum Engine {
    Whisper(std::sync::mpsc::Sender<Job>),
    Streaming(std::sync::mpsc::Sender<stream::Feed>),
}

impl Engine {
    /// A press that will not become a clip: the streaming engine forgets it.
    fn drop_clip(&self) {
        if let Engine::Streaming(feed) = self {
            let _ = feed.send(stream::Feed::Drop);
        }
    }

    /// The streaming engine gets what the mic captured since its last piece.
    fn feed(&self, mic: &Microphone) {
        if let Engine::Streaming(feed) = self {
            let samples = mic.take_new();
            if !samples.is_empty() {
                let _ = feed.send(stream::Feed::Audio(samples));
            }
        }
    }
}

/// Which conversation a clip is for: the chord held with the talk button.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot {
    /// no chord
    Main,
    L1,
    L2,
    R1,
    R2,
    /// L2+R2 by default
    Quick,
    /// the words go straight to the chat box, no agent (L1+R1 by default)
    Dictation,
}

impl Slot {
    /// The conversations a request can be typed into (`tell`): all but dictation.
    pub const CONVERSATIONS: [Slot; 6] = [Slot::Main, Slot::L1, Slot::L2, Slot::R1, Slot::R2, Slot::Quick];
    /// The ones picked by a chord, each set as the option its `key` names.
    const CHORDS: [Slot; 6] = [Slot::L1, Slot::L2, Slot::R1, Slot::R2, Slot::Quick, Slot::Dictation];

    /// The conversation's name everywhere else ("" is the main one).
    pub const fn key(self) -> &'static str {
        match self {
            Slot::Main => "",
            Slot::L1 => "l1",
            Slot::L2 => "l2",
            Slot::R1 => "r1",
            Slot::R2 => "r2",
            Slot::Quick => "quick",
            Slot::Dictation => "say",
        }
    }

    /// A conversation's key as logs and files spell it: "main" for the main one ("").
    pub fn named(key: &str) -> &str {
        if key.is_empty() { "main" } else { key }
    }
}

/// What the voice loop tells the companion, in the order it happens to a clip.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Event<'a> {
    /// A clip was let go and is at the speech engine; its words follow.
    Released(Slot),
    /// What was said in a released clip.
    Words(Slot, &'a str),
    /// A released clip came back with no words: why, for the player.
    Empty(Slot, &'a str),
    /// A press too short in audio to transcribe, never released: why.
    Unheard(Slot, &'a str),
    /// The loop's own news (a reconnected headset).
    Notice(&'a str),
}

impl Event<'_> {
    /// The same event for another conversation (the agents off: every clip is
    /// dictation's).
    pub fn for_slot(self, slot: Slot) -> Self {
        match self {
            Event::Released(_) => Event::Released(slot),
            Event::Words(_, text) => Event::Words(slot, text),
            Event::Empty(_, why) => Event::Empty(slot, why),
            Event::Unheard(_, why) => Event::Unheard(slot, why),
            Event::Notice(text) => Event::Notice(text),
        }
    }
}

/// Hold the talk button, speak, release; `heard` is told each clip's events.
/// With speech off (`speech_of`) no engine loads and no mic opens: the loop still
/// reads the keys (the settings page sets them by pressing, and a change of
/// `speech` turns hearing on), and the talk button's hold does nothing.
///
/// The talk button and the conversations' chords are the options `pad::KEYS`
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
    take_over: impl FnOnce(),
    mut heard: impl FnMut(Event) -> io::Result<()>,
) -> io::Result<()> {
    let mut options = options.to_vec();
    // the pad: `pad=vid:pid` or `pad=xinput`, picked in the setup window; none
    // for a keyboard and mouse
    let chosen = option(&options, "pad").map(pad::split).transpose()?;
    let mut keys = Keys::read(&options, chosen)?;
    let mut wanted_mic = option(&options, "mic").map(str::to_string);
    // One engine (`load_engine`), or none with speech off; a change of `speech`
    // loads the next beside it, and the replaced one's results are read until it
    // has finished its clips
    let (mut engine, mut results) = match load_engine(&options)? {
        Some((engine, results)) => (Some(engine), vec![results]),
        None => (None, Vec::new()),
    };
    // an engine loading for a change of `speech`, and that change: the options
    // say the new engine only once it runs
    type Loaded = io::Result<Option<(Engine, std::sync::mpsc::Receiver<Done>)>>;
    let mut loading: Option<(std::sync::mpsc::Receiver<Loaded>, Vec<String>)> = None;
    // Neither has to be there at startup: the engine loads either way, and each device
    // is picked up when it appears. A mistyped `mic=` looks exactly like an unplugged
    // headset from here, so the wait names the inputs it can see; a typo shows up
    // as a name missing from that list. The mic is opened only for an engine.
    let mut controller = match chosen.map(|(vid, pid)| Pad::open(vid, pid)) {
        Some(Ok(opened)) => Some(opened),
        Some(Err(err)) => {
            println!("controller not found ({err}); will pick it up when it connects");
            None
        }
        None => None,
    };
    let mut microphone = match engine.as_ref().map(|_| Microphone::open(wanted_mic.as_deref())) {
        Some(Ok(opened)) => Some(opened),
        Some(Err(err)) => {
            println!("{err}; will pick it up when it connects");
            println!("  inputs I can see now: {}", input_names().join(", "));
            None
        }
        None => None,
    };
    MIC_GONE.store(engine.is_some() && microphone.is_none(), Ordering::Relaxed);
    // A Bluetooth headset holding HFP for the mic has its A2DP render endpoint
    // switched off, so the cue has to name the hands-free one or it plays into a
    // dead device. Nothing is audible and nothing errors.
    let cue_device = option(&options, "cue").map(str::to_string);
    let cue_volume = option(&options, "volume")
        .and_then(|given| given.parse().ok())
        .unwrap_or(CUE_VOLUME);

    match (&engine, &keys.talk) {
        (None, _) => println!("ready, with speech off: requests are typed in the game"),
        (Some(_), Some(talk)) => println!("ready: hold {} to talk", talk.spec()),
        (Some(_), None) => println!("ready, with no talk button yet: set it on the game's settings page"),
    }
    // Started by a restart: any mic is already open (above), so the headset's
    // hands-free link never dropped between copies. Say so, then wait for the old
    // copy to close its mic and step away (it deletes the flag) before reading the
    // keys, so a press is never handled twice.
    if let Some(flag) = std::env::var_os("WOW_COMPANION_READY_FILE") {
        let flag = std::path::PathBuf::from(flag);
        let _ = std::fs::write(&flag, "");
        let since = Instant::now();
        while flag.exists() && since.elapsed() < Duration::from_secs(15) {
            thread::sleep(Duration::from_millis(20));
        }
    }
    // the companion's own start, now that it may read the keys (the ledger, the
    // runs left going, the game's commands)
    take_over();
    publish(&options);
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
    // the conversation the press is for (`Keys::pick`); None is the main one
    let mut slot: Option<Slot> = None;
    let mut pressed_at = Instant::now();
    // the opening pulse waits until a press has outlasted a tap: a tap (which
    // the game handles itself, opening the window) stays silent, and feeling
    // the pulse means "this is a hold, I'm listening"
    let mut pulsed = false;
    let mut retry_pad = Instant::now();
    let mut retry_mic = Instant::now();
    let mut healed_at: Option<Instant> = None;
    loop {
        // transcripts finished by the engine's thread, delivered in order (the
        // echo and silence checks below are for Whisper's habits; streaming text
        // passes them unless a near-silent clip reads as one of Whisper's phrases)
        while let Some(oldest) = results.first() {
            let done = match oldest.try_recv() {
                Ok(done) => done,
                Err(TryRecvError::Empty) => break,
                // an engine a change of `speech` replaced has finished its clips,
                // or the last engine's thread is gone: no clip it held will come back
                Err(TryRecvError::Disconnected) => {
                    results.remove(0);
                    if results.is_empty() {
                        PENDING.store(0, Ordering::SeqCst);
                    }
                    continue;
                }
            };
            let Done { slot, level, seconds, result } = done;
            match result {
                        Ok(text) if text.is_empty() => {
                            println!("heard nothing (level {level:.4})");
                            let _ = heard(Event::Empty(slot, "I heard nothing in that clip, so nothing was sent."));
                        }
                        // Whisper filling silence with its own prompt: nothing but the
                        // echo, or an echo in a clip under SILENCE (a dead mic measured
                        // 0.0011; quiet real speech has measured 0.0024, so the level
                        // alone never drops a clip: only with the echo)
                        Ok(text) if without_echo(&text).is_empty()
                            || (level < SILENCE && without_echo(&text) != text.trim()) => {
                            println!("heard only the prompt echoed (level {level:.4}); ignored {text:?}");
                            let _ = heard(Event::Empty(slot, "That clip held no words I could make out, so nothing was sent."));
                        }
                        Ok(text) if level < SILENCE && phantom(&text) => {
                            println!("heard only silence (level {level:.4}); ignored {text:?}");
                            let _ = heard(Event::Empty(slot, &format!(
                                "That clip sounded like silence (I made out only {text:?}), so nothing was sent."
                            )));
                        }
                        Ok(text) => {
                            mark("transcript reached the voice loop");
                            // Whisper sometimes glues its prompt onto real speech
                            // ("Commands: and, uh, ..."): keep the speech
                            let text = without_echo(&text);
                            println!("heard ({seconds:.1}s, {slot:?}, level {level:.4}): {text}");
                            // a failed delivery must not kill the loop: the game may
                            // be closed, or every slot spent until the next reload
                            if let Err(err) = heard(Event::Words(slot, &text)) {
                                eprintln!("  not delivered: {err}");
                            }
                        }
                        Err(err) => {
                            eprintln!("transcribe failed: {err}");
                            let _ = heard(Event::Empty(slot, &format!("I could not transcribe that clip ({err}), so nothing was sent.")));
                        }
            }
            PENDING.fetch_sub(1, Ordering::SeqCst);
        }
        if SHUTDOWN.load(Ordering::SeqCst) {
            // close the mic properly: an abandoned stream can wedge the link
            drop(microphone.take());
            STOPPED.store(true, Ordering::SeqCst);
            return Ok(());
        }
        // settings changed on the game's page, taken between presses
        if !holding {
            let changes = std::mem::take(&mut *CHANGES.lock().unwrap());
            for (key, value) in changes {
                let mut next = options.clone();
                next.retain(|each| each.split_once('=').is_none_or(|(name, _)| name != key));
                next.push(format!("{key}={value}"));
                println!("setting {key} = {value}");
                match key.as_str() {
                    key if pad::KEYS.contains(&key) => match Keys::read(&next, chosen) {
                        Ok(read) => keys = read,
                        Err(err) => {
                            eprintln!("  not taken: {err}");
                            continue;
                        }
                    },
                    "feedback" => (rumbles, beeps) = feedback(&next),
                    // the mic in use closed properly, the new one opened below
                    "mic" => {
                        wanted_mic = Some(value);
                        drop(microphone.take());
                        retry_mic = Instant::now();
                    }
                    // loaded beside the engine in use, swapped in below
                    "speech" => {
                        let wanted = next.clone();
                        let (done, outcome) = std::sync::mpsc::channel();
                        thread::spawn(move || {
                            let _ = done.send(load_engine(&wanted));
                        });
                        loading = Some((outcome, next));
                        continue;
                    }
                    _ => {
                        eprintln!("  not a setting the loop takes: {key}");
                        continue;
                    }
                }
                options = next;
                publish(&options);
            }
            if let Some((outcome, wanted)) = &loading {
                match outcome.try_recv() {
                    Ok(Ok(next)) => {
                        engine = next.map(|(next, its_results)| {
                            results.push(its_results);
                            next
                        });
                        // speech off closes the mic; turned on, it opens below
                        if engine.is_none() {
                            drop(microphone.take());
                        }
                        retry_mic = Instant::now();
                        let speech = speech_of(wanted).to_string();
                        options.retain(|each| each.split_once('=').is_none_or(|(name, _)| name != "speech"));
                        options.push(format!("speech={speech}"));
                        loading = None;
                        publish(&options);
                    }
                    Ok(Err(err)) => {
                        eprintln!("  the speech engine did not load: {err}");
                        loading = None;
                    }
                    Err(TryRecvError::Empty) => {}
                    Err(TryRecvError::Disconnected) => loading = None,
                }
            }
        }
        // The mic gone: its stream failed, or it is silent and Windows no longer
        // lists it (unplugged, or a headset taken by a phone). Wait for it quietly
        // and pick it up when it is back; never reconnect it. Between presses only.
        if !holding && microphone.as_ref().is_some_and(|mic| mic.broken() || (mic.stalled() && !mic.listed())) {
            eprintln!("microphone gone; waiting for it to come back");
            microphone = None;
            retry_mic = Instant::now();
        }
        // Still listed, the stream open, and no audio arriving: the headset's
        // voice link is wedged. Reconnect it the way Sound settings' Connect does,
        // then reopen the mic. The player hears about it in the window.
        if microphone.as_ref().is_some_and(|mic| mic.stalled() && mic.listed())
            && healed_at.is_none_or(|at| at.elapsed() > HEAL_EVERY)
        {
            healed_at = Some(Instant::now());
            eprintln!("mic stopped delivering audio; reconnecting the headset's voice link");
            let endpoint = microphone.take().and_then(|mic| mic.endpoint.clone());
            let reconnected = match endpoint.as_deref().map(reconnect_bluetooth_audio) {
                Some(Ok(())) => true,
                Some(Err(why)) => {
                    eprintln!("  reconnect refused: {why}");
                    false
                }
                None => {
                    eprintln!("  the mic's endpoint is unknown: nothing to reconnect");
                    false
                }
            };
            thread::sleep(Duration::from_millis(1500));
            microphone = Microphone::open_quietly(wanted_mic.as_deref(), true).ok();
            let _ = heard(Event::Notice(if reconnected {
                "The headset's mic stopped sending audio, so I reconnected its voice link. If I still cannot hear you, reconnect the headset."
            } else {
                "The mic stopped sending audio, so I opened it again. If I still cannot hear you, reconnect it."
            }));
        }
        if engine.is_some() && microphone.is_none() && Instant::now() >= retry_mic {
            retry_mic = Instant::now() + RETRY;
            // open prints the device it found, which doubles as "it's back"
            if let Ok(opened) = Microphone::open(wanted_mic.as_deref()) {
                microphone = Some(opened);
            }
        }
        MIC_GONE.store(engine.is_some() && microphone.is_none(), Ordering::Relaxed);
        if let Some((vid, pid)) = chosen.filter(|_| controller.is_none() && Instant::now() >= retry_pad) {
            retry_pad = Instant::now() + RETRY;
            if let Ok(opened) = Pad::open(vid, pid) {
                println!("controller back");
                controller = Some(opened);
            }
        }
        if let Some(Err(err)) = controller.as_mut().map(Pad::refresh) {
            eprintln!("controller lost ({err}); waiting for it to come back");
            controller = None;
            retry_pad = Instant::now() + RETRY;
            // a clip cut off by the pad vanishing is not a request
            if std::mem::take(&mut holding) {
                if let Some(mic) = &microphone {
                    mic.stop();
                }
                if let Some(engine) = &engine {
                    engine.drop_clip();
                }
                println!("  discarded the clip in progress");
            }
            continue;
        }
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
        if DEAF.load(Ordering::SeqCst) || PAUSED.load(Ordering::SeqCst) {
            if std::mem::take(&mut holding) {
                if let Some(mic) = &microphone {
                    mic.stop();
                }
                if let Some(engine) = &engine {
                    engine.drop_clip();
                }
            }
            HOLDING.store(false, Ordering::Relaxed);
            thread::sleep(POLL);
            continue;
        }
        if ALERT.swap(false, Ordering::SeqCst) && rumbles {
            rumble(&[(0, PULSE, PULSE), (60, 0, 0), (120, PULSE, PULSE), (180, 0, 0), (240, PULSE, PULSE), (300, 0, 0)]);
        }
        // only an engine hears: with speech off the hold is nothing of ours
        let talking = engine.is_some() && keys.talk.as_ref().is_some_and(|talk| talk.presses.iter().all(held)) && binding.is_none();
        // the pick at the press, and the one a button pressed since the last
        // read makes during the hold
        let picked = keys.pick(held, None);
        let pulled = pressed.iter().filter_map(|button| keys.pick(held, Some(button))).last();
        let held = talking;
        let (Some(engine), Some(mic)) = (&engine, &microphone) else {
            if held && !holding {
                println!("no microphone yet; still waiting for it");
            }
            holding = held;
            HOLDING.store(held, Ordering::Relaxed);
            thread::sleep(POLL);
            continue;
        };

        match (held, holding) {
            (true, false) => {
                pressed_at = Instant::now();
                slot = picked;
                mic.start();
                if let Engine::Streaming(feed) = engine {
                    let _ = feed.send(stream::Feed::Start { hotwords: stream::hotwords(&vocabulary()), rate: mic.rate });
                }
                if beeps {
                    cue(cue_device.clone(), cue_volume, &CUE_OPEN);
                }
                pulsed = false;
                println!("listening");
            }
            (false, true) => {
                let slot = slot.unwrap_or(Slot::Main);
                mark(&format!("released {slot:?}"));
                // the recording ends first, so the streaming engine's last piece
                // is the last of the audio
                mic.end();
                engine.feed(mic);
                let clip = mic.stop();
                if beeps {
                    // falling fifth on release: rising means live, falling means it has it
                    cue(cue_device.clone(), cue_volume, &CUE_SHUT);
                }
                if rumbles && pulsed {
                    // one softer, shorter pulse, not two: got it;
                    // none after a tap, which never got the opening pulse either
                    rumble(&[(0, PULSE_SOFT, PULSE_SOFT), (80, 0, 0)]);
                }
                let seconds = clip.len() as f32 / WHISPER_RATE as f32;
                if pressed_at.elapsed() < TAP {
                    engine.drop_clip();
                    println!("tap");
                } else if Duration::from_secs_f32(seconds) < MINIMUM_CLIP {
                    // held long enough to mean it, yet almost no audio arrived
                    engine.drop_clip();
                    println!("too short, ignored ({seconds:.2}s of audio)");
                    let _ = heard(Event::Unheard(slot, &format!(
                        "I got only {seconds:.1}s of audio from that press, so nothing was sent. If you spoke, the mic may not be sending."
                    )));
                } else {
                    // Every clip goes to the engine; none is judged by volume: a
                    // floor on level would drop a real, quiet sentence without a
                    // word to the player.
                    let level = loudness(&clip);
                    // said at once, before the engine has the text: the player sees
                    // the clip arrived instead of wondering whether it was dropped
                    let _ = heard(Event::Released(slot));
                    // The engine runs on its own thread, so the pad and mic stay
                    // live: slipping back onto the button while this clip is
                    // transcribed starts the next one at once. Results come back
                    // in order, above.
                    let sent = match engine {
                        Engine::Whisper(jobs) => {
                            let prompt = prompt(&vocabulary());
                            mark("prompt built");
                            jobs.send(Job { slot, clip, prompt, level, seconds }).is_ok()
                        }
                        Engine::Streaming(feed) => feed.send(stream::Feed::Finish { slot, level, seconds }).is_ok(),
                    };
                    if sent {
                        PENDING.fetch_add(1, Ordering::SeqCst);
                    } else {
                        eprintln!("  the speech engine's thread has ended");
                        // empty, not unheard: the clip was already released
                        let _ = heard(Event::Empty(slot, "The speech engine has stopped, so this was not transcribed: restart the companion."));
                    }
                }
            }
            (true, true) => {
                // a button pressed during the hold picks again, and letting it go
                // keeps the pick: a wrong pick is corrected by pressing another
                if pulled.is_some() {
                    slot = pulled;
                }
                engine.feed(mic);
                if rumbles && !pulsed && pressed_at.elapsed() >= TAP {
                    // one firm pulse: past a tap, so listening
                    pulsed = true;
                    rumble(&[(0, PULSE, PULSE), (120, 0, 0)]);
                }
            }
            _ => {}
        }
        holding = held;
        HOLDING.store(held, Ordering::Relaxed);
        thread::sleep(POLL);
    }
}

#[cfg(test)]
mod slot_tests {
    use super::{pad, Event, Keys, Slot};

    #[test]
    fn every_slot_has_its_own_name_and_dictation_is_no_conversation() {
        let all = [Slot::Main, Slot::L1, Slot::L2, Slot::R1, Slot::R2, Slot::Quick, Slot::Dictation];
        let mut keys: Vec<&str> = all.iter().map(|slot| slot.key()).collect();
        keys.sort();
        keys.dedup();
        assert_eq!(keys.len(), all.len());
        assert!(!Slot::CONVERSATIONS.contains(&Slot::Dictation));
        assert_eq!(Slot::Main.key(), "");
    }

    #[test]
    fn an_event_moves_to_another_slot_whole() {
        assert_eq!(Event::Words(Slot::L2, "hi").for_slot(Slot::Dictation), Event::Words(Slot::Dictation, "hi"));
        assert_eq!(Event::Notice("n").for_slot(Slot::Dictation), Event::Notice("n"));
    }

    #[test]
    fn the_biggest_chord_held_picks_and_a_tie_goes_to_the_first() {
        // a DualSense's defaults: the shoulders, L2+R2 `quick`, L1+R1 dictation
        let keys = Keys::read(&[], Some((0x054c, 0x0ce6))).unwrap();
        let button = |name: &str| keys.chords.iter().find(|(slot, _)| slot.key() == name).unwrap().1.presses[0];
        let (l1, l2, r1, r2) = (button("l1"), button("l2"), button("r1"), button("r2"));
        let pick = |held: &[pad::Button], pressed: Option<pad::Button>| keys.pick(|press| held.contains(press), pressed.as_ref());
        assert_eq!(pick(&[], None), None);
        assert_eq!(pick(&[r1], None), Some(Slot::R1));
        assert_eq!(pick(&[l2, r2], None), Some(Slot::Quick));
        assert_eq!(pick(&[l1, r1], None), Some(Slot::Dictation));
        assert_eq!(pick(&[l1, r2], None), Some(Slot::L1));
        assert_eq!(pick(&[l1, l2, r1, r2], None), Some(Slot::Quick));
        // during a hold: the chord the button just pressed completes
        assert_eq!(pick(&[l2, r2], Some(r2)), Some(Slot::Quick));
        assert_eq!(pick(&[l2, r2, l1], Some(l1)), Some(Slot::L1));
        // a chord set on the page is read the same way
        let options = ["say=10:0x20 PADPADDLE2".to_string()];
        let keys = Keys::read(&options, Some((0x054c, 0x0df2))).unwrap();
        let paddle = pad::Button::Pad(pad::Press { byte: 10, mask: 0x20 });
        assert_eq!(keys.pick(|button| *button == paddle, None), Some(Slot::Dictation));
        // with no controller: keys and mouse buttons, read only where set
        let options = ["talk=vk:0x05 BUTTON4".to_string(), "l1=vk:0xa0 LSHIFT".to_string()];
        let keys = Keys::read(&options, None).unwrap();
        let shift = pad::Button::Key(0xa0);
        assert_eq!(keys.pick(|button| *button == shift, None), Some(Slot::L1));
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
