//! The microphone: opening it, capturing a clip, healing a stalled stream, and the device-listing tools.

use std::{
    io,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex, mpsc,
    },
    thread,
    time::{Duration, Instant},
};

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};

use crate::cue::chime;

pub(crate) const WHISPER_RATE: u32 = 16_000;

// RMS of a clip with nobody talking; speech sits well above it. Printed with every
// clip, so it can be tuned from the log rather than guessed.
pub(crate) const SILENCE: f32 = 0.01;
// no buffers for this long and the mic stream is taken for dead
pub(crate) const STALL: Duration = Duration::from_millis(1500);
// One check per reconnect interval, including when a phone has taken the headset.
const HEAL_EVERY: Duration = Duration::from_secs(15);
pub(crate) fn loudness(clip: &[f32]) -> f32 {
    if clip.is_empty() {
        return 0.0;
    }
    (clip.iter().map(|sample| sample * sample).sum::<f32>() / clip.len() as f32).sqrt()
}

pub(crate) struct Capture {
    pub(crate) recording: bool,
    limit: usize,
    pub(crate) samples: Vec<f32>,
    // when start() was called, and when the first samples after it arrived: the
    // gap is how long the headset took to switch into hands-free and deliver
    pub(crate) started: Option<Instant>,
    pub(crate) first: Option<Instant>,
    // the last time the stream delivered anything, recording or not: a live
    // stream delivers every few milliseconds, so a gap means the link is dead
    pub(crate) last: Instant,
    // mono frames and squared-amplitude sum drained by a streaming engine
    frames: usize,
    energy: f64,
}

pub(crate) struct Microphone {
    // held because dropping it closes the stream
    pub(crate) _stream: cpal::Stream,
    pub(crate) capture: Arc<Mutex<Capture>>,
    pub(crate) rate: u32,
    pub(crate) channels: u16,
    // set from the stream's error callback when the device is gone, not merely late
    pub(crate) dead: Arc<AtomicBool>,
    /// its Windows endpoint ID, which the Bluetooth reconnect names
    pub(crate) endpoint: Option<String>,
    listing: Option<mpsc::Receiver<bool>>,
}

fn check_input(pending: &mut Option<mpsc::Receiver<bool>>, last: &mut Option<Instant>, now: Instant,
               stalled: impl FnOnce() -> bool, probe: impl FnOnce() -> mpsc::Receiver<bool>) -> bool {
    if let Some(result) = pending {
        let listed = match result.try_recv() {
            Ok(value) => value,
            Err(mpsc::TryRecvError::Empty) => return false,
            Err(mpsc::TryRecvError::Disconnected) => false,
        };
        *pending = None;
        *last = Some(now);
        return listed && stalled()
    }
    if last.is_none_or(|at| now.duration_since(at) >= HEAL_EVERY) && stalled() {
        *pending = Some(probe());
    }
    false
}

fn background(listed: impl FnOnce() -> bool + Send + 'static) -> mpsc::Receiver<bool> {
    let (send, result) = mpsc::channel();
    thread::spawn(move || { let _ = send.send(listed()); });
    result
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Input {
    id: Option<String>,
    name: String,
    pub label: String,
}

impl Input {
    fn new(id: Option<String>, name: String) -> Self {
        Self { id, label: name.clone(), name }
    }

    pub fn setting(&self) -> &str { self.id.as_deref().unwrap_or(&self.name) }

    fn describe(device: &cpal::Device) -> Self {
        let id = device.id().ok().map(|id| id.id().to_owned());
        let name = device.description().map(|d| d.name().to_owned()).unwrap_or_default();
        Self::new(id, name)
    }

    pub fn selected(inputs: &[Self], wanted: &str) -> io::Result<usize> {
        if let Some(input) = inputs.iter().position(|d| d.id.as_deref() == Some(wanted)) {
            return Ok(input);
        }
        let mut named = inputs.iter().enumerate().filter(|(_, d)| d.name == wanted);
        let (index, _) = named.next().ok_or_else(disconnected)?;
        if named.next().is_some() {
            return Err(io::Error::other("Multiple microphones have that name. Select a specific input in Settings."));
        }
        Ok(index)
    }
}

fn disconnected() -> io::Error { io::Error::other("Selected microphone is disconnected") }

pub(crate) fn find_input(wanted: Option<&str>) -> io::Result<cpal::Device> {
    let host = cpal::default_host();
    let Some(wanted) = wanted else { return host.default_input_device().ok_or_else(disconnected) };
    let mut devices: Vec<_> = host.input_devices().map_err(io::Error::other)?.collect();
    let inputs: Vec<_> = devices.iter().map(Input::describe).collect();
    Ok(devices.swap_remove(Input::selected(&inputs, wanted)?))
}

impl Capture {
    /// Drain complete interleaved frames into mono samples while updating
    /// running frame count and squared-amplitude energy.
    pub(crate) fn drain_mono(&mut self, channels: u16) -> Vec<f32> {
        let channels = channels.max(1) as usize;
        let whole = self.samples.len() - self.samples.len() % channels;
        if whole == 0 {
            return Vec::new();
        }
        let mut mono = Vec::with_capacity(whole / channels);
        let mut energy = 0.0f64;
        for frame in self.samples[..whole].chunks(channels) {
            let sample = frame.iter().sum::<f32>() / channels as f32;
            energy += (sample as f64) * (sample as f64);
            mono.push(sample);
        }
        self.samples.drain(..whole);
        self.frames += mono.len();
        self.energy += energy;
        mono
    }
}

impl Microphone {
    // One stream open for the whole session, gated by a flag. Opening a stream takes
    // long enough that doing it per press would clip the first word.
    pub(crate) fn open(wanted: Option<&str>) -> io::Result<Self> {
        Self::open_quietly(wanted, false)
    }

    pub(crate) fn open_quietly(wanted: Option<&str>, quiet: bool) -> io::Result<Self> {
        let device = find_input(wanted)?;
        let config = device
            .default_input_config()
            .map_err(|err| io::Error::other(err.to_string()))?;
        let rate = config.sample_rate();
        let channels = config.channels();
        let name = device
            .description()
            .map(|described| described.name().to_string())
            .unwrap_or_else(|_| "unknown".into());
        if !quiet {
            println!("microphone: {name} at {rate} Hz, {channels} channel(s)");
        }
        // Whisper is trained on 16 kHz. Below that there is nothing to resample from:
        // Bluetooth hands-free runs at 8 kHz and costs real accuracy.
        if rate < WHISPER_RATE && !quiet {
            println!("  warning: {rate} Hz is below Whisper's {WHISPER_RATE} Hz; expect misreadings");
        }

        let capture = Arc::new(Mutex::new(Capture {
            recording: false,
            // Safety cap on un-drained audio (10 min for batch Whisper). Streaming
            // drains every poll via `take_new()`, so long rambles stay tiny in RAM.
            limit: (rate as usize * channels as usize * 600).min(64 * 1024 * 1024),
            samples: Vec::new(),
            started: None,
            first: None,
            last: Instant::now(),
            frames: 0,
            energy: 0.0,
        }));
        let sink = Arc::clone(&capture);
        let dead = Arc::new(AtomicBool::new(false));
        let flag = Arc::clone(&dead);
        // An underrun/overrun is a hiccup and the stream carries on; anything else
        // means the device went away (a headset dropping hands-free reports
        // DeviceNotAvailable) and the stream will never deliver again.
        let fail = move |err: cpal::Error| {
            if !matches!(err.kind(), cpal::ErrorKind::Xrun | cpal::ErrorKind::DeviceChanged)
                && !flag.swap(true, Ordering::AcqRel)
            {
                eprintln!("microphone error: {err}");
            }
        };
        let stream = match config.sample_format() {
            cpal::SampleFormat::F32 => device.build_input_stream(
                config.config(),
                move |data: &[f32], _: &_| push(&sink, data.iter().copied()),
                fail,
                None,
            ),
            cpal::SampleFormat::I16 => device.build_input_stream(
                config.config(),
                move |data: &[i16], _: &_| {
                    push(&sink, data.iter().map(|s| *s as f32 / i16::MAX as f32))
                },
                fail,
                None,
            ),
            other => return Err(io::Error::other(format!("unsupported sample format {other:?}"))),
        }
        .map_err(|err| io::Error::other(err.to_string()))?;
        stream.play().map_err(|err| io::Error::other(err.to_string()))?;

        let endpoint = device.id().map(|id| id.id().to_string()).ok();
        Ok(Self { _stream: stream, capture, rate, channels, dead, endpoint, listing: None })
    }

    pub(crate) fn broken(&self) -> bool {
        self.dead.load(Ordering::Acquire)
    }

    /// The result belongs to this stream and expires if audio resumes.
    pub(crate) fn reconnect_due(&mut self, last: &mut Option<Instant>) -> bool {
        let Some(id) = &self.endpoint else { return false };
        let stalled = || self.capture.lock().unwrap().last.elapsed() > STALL;
        check_input(&mut self.listing, last, Instant::now(), stalled, || {
            let id = id.clone();
            background(move || cpal::default_host().input_devices()
                .is_ok_and(|mut devices| devices.any(|d| d.id().is_ok_and(|endpoint| endpoint.id() == id))))
        })
    }

    pub(crate) fn start(&self) {
        let mut capture = self.capture.lock().unwrap();
        capture.samples.clear();
        capture.frames = 0;
        capture.energy = 0.0;
        capture.recording = true;
        capture.started = Some(Instant::now());
        capture.first = None;
    }

    /// How long after start() the first audio arrived, if it has.
    pub(crate) fn lag(&self) -> Option<Duration> {
        let capture = self.capture.lock().unwrap();
        Some(capture.first?.saturating_duration_since(capture.started?))
    }

    /// Stop taking in audio, keeping the recording for `take_new` and `stop`.
    pub(crate) fn end(&self) {
        self.capture.lock().unwrap().recording = false;
    }

    /// For a streaming engine: drain what this recording captured since the last
    /// call, mixed to mono, whole frames only, at the device's own rate (`rate`;
    /// the engine resamples). Draining keeps memory flat regardless of duration.
    pub(crate) fn take_new(&self) -> Vec<f32> {
        self.capture.lock().unwrap().drain_mono(self.channels)
    }

    /// End a streaming recording after the final `take_new()`, returning
    /// `(seconds, rms_level)` without retaining or resampling the full clip.
    pub(crate) fn finish_streaming(&self) -> (f32, f32) {
        let mut capture = self.capture.lock().unwrap();
        capture.recording = false;
        capture.samples.clear();
        let seconds = capture.frames as f32 / self.rate.max(1) as f32;
        let level = if capture.frames == 0 {
            0.0
        } else {
            (capture.energy / capture.frames as f64).sqrt() as f32
        };
        (seconds, level)
    }

    pub(crate) fn stop(&self) -> Vec<f32> {
        let mut capture = self.capture.lock().unwrap();
        capture.recording = false;
        let raw = std::mem::take(&mut capture.samples);
        drop(capture);
        to_whisper(&raw, self.channels, self.rate)
    }
}

pub(crate) fn push(capture: &Arc<Mutex<Capture>>, samples: impl Iterator<Item = f32>) {
    let mut capture = capture.lock().unwrap();
    capture.last = Instant::now();
    if capture.recording {
        let before = capture.samples.len();
        let room = capture.limit.saturating_sub(before);
        capture.samples.extend(samples.take(room));
        if capture.samples.len() >= capture.limit {
            // Stop appending at the safety cap, keeping what was already recorded
            // and leaving the mic stream intact.
            capture.recording = false;
        }
        if capture.first.is_none() && capture.samples.len() > before {
            capture.first = Some(Instant::now());
        }
    }
}

/// The addon echoes the displayed string. A duplicate needs a stable,
/// distinguishing suffix even if the order of enumeration changes.
fn labels(mut inputs: Vec<Input>) -> Vec<Input> {
    for i in 0..inputs.len() {
        let name = &inputs[i].name;
        let peers = || inputs.iter().filter(|other| other.name == *name);
        if peers().count() == 1 { continue }
        let Some(id) = &inputs[i].id else { continue };
        let id = id.trim_end_matches('}');
        let suffix = id.char_indices().rev().skip(5).map(|(at, _)| &id[at..])
            .find(|suffix| peers().filter(|d| d.setting().trim_end_matches('}').ends_with(suffix)).count() == 1)
            .unwrap_or(id);
        inputs[i].label = format!("{name} [{suffix}]");
    }
    inputs
}

pub fn input_names() -> Vec<Input> {
    let Ok(devices) = cpal::default_host().input_devices() else { return Vec::new() };
    labels(devices.map(|d| Input::describe(&d)).filter(|d| !d.name.is_empty()).collect())
}

#[test]
fn an_unlisted_mic_waits_for_the_next_heal_before_enumerating_again() {
    let now = Instant::now();
    let mut last = None;
    let mut pending = None;
    let pad = thread::current().id();
    assert!(background(move || thread::current().id() != pad).recv_timeout(Duration::from_secs(2)).unwrap());
    let (send, result) = mpsc::channel();
    assert!(!check_input(&mut pending, &mut last, now, || true, || result));
    assert!(!check_input(&mut pending, &mut last, now, || unreachable!(), || unreachable!()));
    send.send(false).unwrap();
    assert!(!check_input(&mut pending, &mut last, now, || true, || unreachable!()));
    assert!(!check_input(&mut pending, &mut last, now + crate::POLL, || unreachable!(), || unreachable!()));
    assert!(pending.is_none());
    let (send, result) = mpsc::channel();
    assert!(!check_input(&mut pending, &mut last, now + HEAL_EVERY, || true, || result));
    send.send(true).unwrap();
    assert!(!check_input(&mut pending, &mut last, now + HEAL_EVERY, || false, || unreachable!()));
    assert!(pending.is_none());
}

#[test]
fn input_selection_is_exact_and_duplicate_labels_round_trip() {
    let device = |id: &str, name: &str| Input::new(Some(id.into()), name.into());
    let inputs = labels(vec![device("a123456}", "Headset"), device("b123456}", "Headset"),
        device("third", "a123456}"), device("fourth", "AirPods Max")]);
    assert_eq!(Input::selected(&inputs, "a123456}").unwrap(), 0);
    assert_eq!(inputs[Input::selected(&inputs, "AirPods Max").unwrap()].setting(), "fourth");
    assert!(Input::selected(&inputs, "Headset").unwrap_err().to_string().contains("Multiple"));
    assert!(Input::selected(&inputs, "AirPods").unwrap_err().to_string().contains("disconnected"));
    assert_eq!(inputs[3].label, "AirPods Max");
    assert_ne!(inputs[0].label, inputs[1].label);
    assert_eq!(inputs[0].label, "Headset [a123456]");
}

pub fn speakers() -> io::Result<()> {
    let host = cpal::default_host();
    let default = host
        .default_output_device()
        .and_then(|device| device.description().ok())
        .map(|described| described.name().to_string());
    for device in host
        .output_devices()
        .map_err(|err| io::Error::other(err.to_string()))?
    {
        let Ok(described) = device.description() else { continue };
        let name = described.name();
        let marker = if Some(name.to_string()) == default { "*" } else { " " };
        println!("{marker} {name}");
    }
    println!("\n* is the current default. A Bluetooth headset held in hands-free mode for");
    println!("  its mic cannot play through its stereo endpoint: name the hands-free one.");
    Ok(())
}

/// Record two seconds from the mic and say how much arrived and how loud it was:
/// "is the headset actually sending audio" without a press or a transcription.
pub fn miccheck(wanted: Option<&str>, wake: Option<&str>) -> io::Result<()> {
    let mic = Microphone::open(wanted)?;
    // optionally play silence on an output meanwhile, to see whether that is what
    // starts a hands-free link's audio
    if let Some(output) = wake {
        let wake = output;
        let output = output.to_string();
        thread::spawn(move || {
            if let Err(err) = chime(Some(&output), 0.000_01, &[440.0; 24]) {
                eprintln!("wake output failed: {err}");
            }
        });
        println!("playing near-silence on the {wake:?} output during the check");
    }
    mic.start();
    thread::sleep(Duration::from_secs(2));
    let lag = mic.lag();
    let clip = mic.stop();
    println!(
        "{} samples at 16 kHz in 2 s ({:.2} s of audio), level {:.4}, first audio after {}",
        clip.len(),
        clip.len() as f32 / WHISPER_RATE as f32,
        loudness(&clip),
        lag.map_or("never".to_string(), |lag| format!("{} ms", lag.as_millis()))
    );
    Ok(())
}

/// Every format each device matching `fragment` accepts: for a Bluetooth headset
/// this says whether its hands-free link can do 16 kHz (wideband speech, mSBC)
/// or only 8 kHz (CVSD, which hisses).
pub fn formats(fragment: &str) -> io::Result<()> {
    let host = cpal::default_host();
    let lowered = fragment.to_ascii_lowercase();
    let named = |device: &cpal::Device| {
        device.description().map(|d| d.name().to_string()).unwrap_or_default()
    };
    for device in host.input_devices().map_err(|err| io::Error::other(err.to_string()))? {
        let name = named(&device);
        if !name.to_ascii_lowercase().contains(&lowered) {
            continue;
        }
        println!("input  {name}");
        if let Ok(configs) = device.supported_input_configs() {
            for config in configs {
                println!("    {:?} {} ch, {}..{} Hz", config.sample_format(), config.channels(),
                    config.min_sample_rate(), config.max_sample_rate());
            }
        }
    }
    for device in host.output_devices().map_err(|err| io::Error::other(err.to_string()))? {
        let name = named(&device);
        if !name.to_ascii_lowercase().contains(&lowered) {
            continue;
        }
        println!("output {name}");
        if let Ok(configs) = device.supported_output_configs() {
            for config in configs {
                println!("    {:?} {} ch, {}..{} Hz", config.sample_format(), config.channels(),
                    config.min_sample_rate(), config.max_sample_rate());
            }
        }
    }
    Ok(())
}

pub fn microphones() -> io::Result<()> {
    let host = cpal::default_host();
    let default = host
        .default_input_device()
        .and_then(|device| device.description().ok())
        .map(|described| described.name().to_string());
    for device in host
        .input_devices()
        .map_err(|err| io::Error::other(err.to_string()))?
    {
        let Ok(described) = device.description() else { continue };
        let name = described.name();
        let rate = device.default_input_config().map(|config| config.sample_rate());
        let marker = if Some(name.to_string()) == default { "*" } else { " " };
        match rate {
            Ok(rate) => println!("{marker} {rate:>6} Hz  {name}"),
            Err(_) => println!("{marker}      ?  {name}"),
        }
    }
    println!("\n* is the current default; {WHISPER_RATE} Hz or better is what Whisper wants");
    Ok(())
}

/// The resampling filter's half width, in zero crossings of its sinc.
const ZEROS: f64 = 6.0;

/// Whisper wants 16 kHz mono f32. Resampled through a Hann-windowed sinc
/// low-pass at 99% of the lower Nyquist, six zero crossings wide: the filter
/// sherpa-onnx (Kaldi's resampler) applies to the streaming engine's input, so
/// both engines hear the same audio, with nothing mirrored or folded back into
/// the voice.
pub(crate) fn to_whisper(samples: &[f32], channels: u16, rate: u32) -> Vec<f32> {
    let channels = channels.max(1) as usize;
    let mono: Vec<f32> = samples
        .chunks(channels)
        .map(|frame| frame.iter().sum::<f32>() / frame.len() as f32)
        .collect();
    if rate == WHISPER_RATE || mono.is_empty() {
        return mono;
    }
    let (from, to) = (rate as usize, WHISPER_RATE as usize);
    let common = gcd(from, to);
    // every `phases` outputs advance `step` inputs, so one filter per phase serves all
    let (step, phases) = (from / common, to / common);
    // in cycles per input sample, and the filter's reach in input samples
    let cutoff = 0.99 * 0.5 * from.min(to) as f64 / from as f64;
    let reach = ZEROS / (2.0 * cutoff);
    let filters: Vec<(i64, Vec<f32>)> = (0..phases)
        .map(|phase| {
            let at = (phase * step) as f64 / phases as f64;
            let first = (at - reach).ceil() as i64;
            let weights = (first..=(at + reach).floor() as i64)
                .map(|input| {
                    let distance = at - input as f64;
                    let window = 0.5 * (1.0 + (std::f64::consts::PI * distance / reach).cos());
                    let x = std::f64::consts::PI * 2.0 * cutoff * distance;
                    let sinc = if x == 0.0 { 1.0 } else { x.sin() / x };
                    (2.0 * cutoff * sinc * window) as f32
                })
                .collect();
            (first, weights)
        })
        .collect();
    (0..mono.len() * to / from)
        .map(|output| {
            let (first, weights) = &filters[output % phases];
            let start = ((output / phases) * step) as i64 + first;
            weights
                .iter()
                .enumerate()
                .filter_map(|(tap, weight)| Some(mono.get(usize::try_from(start + tap as i64).ok()?)? * weight))
                .sum()
        })
        .collect()
}

fn gcd(a: usize, b: usize) -> usize {
    if b == 0 { a } else { gcd(b, a % b) }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// How much of `tone` (Hz) a 16 kHz clip holds, as an amplitude.
    fn amplitude(clip: &[f32], tone: f32) -> f32 {
        let (mut re, mut im) = (0.0f64, 0.0f64);
        for (n, sample) in clip.iter().enumerate() {
            let phase = std::f64::consts::TAU * tone as f64 * n as f64 / WHISPER_RATE as f64;
            re += *sample as f64 * phase.cos();
            im -= *sample as f64 * phase.sin();
        }
        (2.0 * (re * re + im * im).sqrt() / clip.len() as f64) as f32
    }

    #[test]
    fn an_8_khz_voice_is_not_mirrored_above_4_khz() {
        let tone: Vec<f32> = (0..8000).map(|n| (std::f32::consts::TAU * 1000.0 * n as f32 / 8000.0).sin()).collect();
        let clip = to_whisper(&tone, 1, 8000);
        assert!((clip.len() as i32 - 16000).abs() < 32, "{} samples", clip.len());
        assert!(amplitude(&clip, 1000.0) > 0.9);
        // doubling each sample left this mirror at about 0.2 (cos 7π/16)
        assert!(amplitude(&clip, 7000.0) < 0.01, "{}", amplitude(&clip, 7000.0));
    }

    #[test]
    fn what_a_48_khz_mic_hears_above_8_khz_does_not_fold_into_the_voice() {
        let tone: Vec<f32> = (0..48000).map(|n| (std::f32::consts::TAU * 10_000.0 * n as f32 / 48000.0).sin()).collect();
        let clip = to_whisper(&tone, 1, 48000);
        assert_eq!(clip.len(), 16000);
        // a 10 kHz tone folds to 6 kHz; three-sample averaging let about 0.5 through
        assert!(amplitude(&clip, 6000.0) < 0.01, "{}", amplitude(&clip, 6000.0));
        let voice: Vec<f32> = (0..48000).map(|n| (std::f32::consts::TAU * 1000.0 * n as f32 / 48000.0).sin()).collect();
        assert!(amplitude(&to_whisper(&voice, 1, 48000), 1000.0) > 0.9);
    }
}

#[cfg(test)]
mod capture_tests {
    use super::*;

    #[test]
    fn buffer_cap_keeps_recorded_audio_and_stops_growing() {
        let capture = Arc::new(Mutex::new(Capture {
            recording: true, limit: 2, samples: vec![],
            started: Some(Instant::now()), first: None, last: Instant::now(), frames: 0, energy: 0.0,
        }));
        push(&capture, [1., 2., 3., 4.].into_iter());
        let clip = capture.lock().unwrap();
        assert!(!clip.recording && clip.samples == vec![1., 2.]);
    }

    #[test]
    fn streaming_drain_keeps_buffer_bounded_beyond_limit() {
        let capture = Arc::new(Mutex::new(Capture {
            recording: true, limit: 8, samples: vec![],
            started: Some(Instant::now()), first: None, last: Instant::now(), frames: 0, energy: 0.0,
        }));
        // Simulate 10 chunks of 2 stereo frames (40 samples > limit 8), draining after each.
        let mut drained = Vec::new();
        for _ in 0..10 {
            push(&capture, [0.5, 0.5, -0.5, -0.5].into_iter());
            let mut c = capture.lock().unwrap();
            assert!(c.recording);
            drained.extend(c.drain_mono(2));
        }
        let c = capture.lock().unwrap();
        assert!(c.recording && c.samples.is_empty() && c.frames == 20 && drained.len() == 20);
        assert!(((c.energy / c.frames as f64).sqrt() - 0.5).abs() < 1e-6);
    }
}
