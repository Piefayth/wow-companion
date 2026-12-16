//! Native recognition lives in a kill-on-close job. The polling thread owns
//! the job and never blocks on either pipe, even if a decoder stops responding.
use super::{mic, option, speech_of, stream, transcribe, vocabulary};
use std::{
    io::{self, BufRead, BufReader, Read, Write},
    sync::mpsc::{self, Receiver, Sender, SyncSender},
    time::Duration,
};
use wow_companion_settings::platform;

pub(super) const DEADLINE: Duration = Duration::from_secs(120);
pub(super) const MAX_PENDING: usize = 4;
const MAX_FRAME: usize = 16 * 1024 * 1024;
// WASAPI delivers about 10 ms capture packets; 2048 slots give roughly 20 s of
// burst headroom when a previous clip is finishing or the CPU is busy, without
// letting a wedged worker grow memory unboundedly.
const FEED_QUEUE: usize = 2048;

type Reply = Sender<io::Result<String>>;
enum Feed {
    Start(u32, String),
    Audio(Vec<f32>),
    Finish(Reply),
    Cancel,
}

pub(super) struct Engine {
    _process: platform::Contained,
    feed: SyncSender<Feed>,
    pub streaming: bool,
}

impl Engine {
    pub fn launch(options: &[String]) -> io::Result<Self> {
        let speech = speech_of(options);
        let key = match speech {
            "streaming" => "stream_model",
            "whisper" => "model",
            _ => return Err(io::Error::other("unknown speech engine")),
        };
        let path = option(options, key).ok_or_else(|| io::Error::other(format!("Missing {key}")))?;
        if speech == "streaming" {
            let missing = wow_companion_settings::stream_model::missing(std::path::Path::new(path));
            if !missing.is_empty() { return Err(io::Error::other(format!("Missing {}", missing.join(", ")))) }
        } else if !std::path::Path::new(path).is_file() {
            return Err(io::Error::other("Whisper model file missing"));
        }
        let mut command = std::process::Command::new(std::env::current_exe()?);
        command.args(["run", "speech-worker", speech, path]);
        let (process, input, output) = platform::piped(&command, platform::Priority::Interactive, 8 << 30, 8 << 30)?;
        let (feed, queue) = mpsc::sync_channel(FEED_QUEUE);
        let (loaded, ready) = mpsc::channel();
        // Drain merged stdout/stderr continuously on its own thread so native C++/GPU
        // logs >4 KiB never deadlock while `pump` writes audio into stdin.
        let (replies_tx, replies_rx) = mpsc::channel();
        std::thread::Builder::new().name("speech stdout".into()).spawn(move || {
            drain_replies(output, replies_tx);
        })?;
        std::thread::Builder::new().name("speech pipe".into()).spawn(move || {
            if let Err(err) = pump(input, replies_rx, loaded, queue) { eprintln!("speech worker: {err}"); }
        })?;
        let engine = Engine { _process: process, feed, streaming: speech == "streaming" };
        ready.recv_timeout(DEADLINE).map_err(|e| match e {
            mpsc::RecvTimeoutError::Timeout => io::Error::new(io::ErrorKind::TimedOut, "worker timed out"),
            mpsc::RecvTimeoutError::Disconnected => io::Error::other("worker exited"),
        })??;
        Ok(engine)
    }

    fn send(&self, item: Feed) -> bool { self.feed.try_send(item).is_ok() }

    pub fn start(&self, rate: u32) -> bool {
        !self.streaming || self.send(Feed::Start(rate, stream::hotwords(&vocabulary())))
    }

    pub fn feed(&self, mic: &mic::Microphone) -> bool {
        if !self.streaming { return true }
        let data = mic.take_new();
        data.is_empty() || self.send(Feed::Audio(data))
    }

    pub fn cancel(&self) -> bool { !self.streaming || self.send(Feed::Cancel) }

    pub fn finish(&self, clip: Vec<f32>, done: Reply) -> bool {
        if !self.streaming {
            if !self.send(Feed::Start(mic::WHISPER_RATE, transcribe::prompt(&vocabulary()))) {
                return false;
            }
            // Chunk below MAX_FRAME (16 MiB) so multi-minute Whisper clips never trip framing.
            for chunk in clip.chunks(1_000_000) {
                if !self.send(Feed::Audio(chunk.to_vec())) {
                    return false;
                }
            }
        }
        self.send(Feed::Finish(done))
    }
}

// Native diagnostics also use the output pipe (and may contain Windows ANSI
// non-UTF-8 bytes). Read raw lines lossily and forward only framed JSON replies.
fn drain_replies(output: impl Read, tx: Sender<io::Result<String>>) {
    let mut reader = BufReader::new(output);
    let mut buf = Vec::new();
    loop {
        buf.clear();
        match reader.read_until(b'\n', &mut buf) {
            Ok(0) => break,
            Ok(_) => {
                let line = String::from_utf8_lossy(&buf);
                let trimmed = line.trim_end_matches(['\r', '\n']);
                if let Some(json) = trimmed.strip_prefix("WC-SPEECH ") {
                    let parsed = serde_json::from_str::<Result<String, String>>(json)
                        .map_err(io::Error::other)
                        .and_then(|res| res.map_err(io::Error::other));
                    if tx.send(parsed).is_err() {
                        break;
                    }
                }
            }
            Err(err) => {
                let _ = tx.send(Err(err));
                break;
            }
        }
    }
}

fn next_reply(replies: &Receiver<io::Result<String>>) -> io::Result<String> {
    replies.recv().unwrap_or_else(|_| Err(io::Error::other("speech process exited")))
}

fn pump(mut input: impl Write, replies: Receiver<io::Result<String>>, loaded: Reply, queue: Receiver<Feed>) -> io::Result<()> {
    let ready = next_reply(&replies);
    let ok = ready.is_ok();
    if loaded.send(ready).is_err() || !ok { return Ok(()) }
    for item in queue {
        let (tag, data) = match item {
            Feed::Start(rate, prompt) => (b'S', serde_json::to_vec(&(rate, prompt))?),
            Feed::Audio(samples) => (b'A', samples.into_iter().flat_map(f32::to_le_bytes).collect()),
            Feed::Cancel => (b'C', vec![]),
            Feed::Finish(done) => {
                input.write_all(b"F")?;
                let answer = next_reply(&replies);
                let failed = answer.is_err();
                let _ = done.send(answer);
                if failed { break }
                continue;
            }
        };
        input.write_all(&[tag])?;
        input.write_all(&(data.len() as u32).to_le_bytes())?;
        input.write_all(&data)?;
    }
    Ok(())
}

fn respond(result: io::Result<String>) -> io::Result<()> {
    let json = serde_json::to_string(&result.map_err(|e| e.to_string()))?;
    writeln!(io::stdout().lock(), "\nWC-SPEECH {json}")
}

/// Entry point of the private child process. One model, one active clip.
pub fn worker(speech: &str, path: &str) -> io::Result<()> {
    use whisper_rs::{WhisperContext, WhisperContextParameters};
    let mut whisper = None;
    let mut online = None;
    let loaded = match speech {
        "whisper" => WhisperContext::new_with_params(path, WhisperContextParameters::default())
            .map(|model| whisper = Some(model)).map_err(io::Error::other),
        "streaming" => stream::load(path.as_ref(), stream::THREADS).map(|model| online = Some(model)),
        _ => return Err(io::Error::other("unknown speech engine")),
    };
    if let Err(e) = loaded { return respond(Err(e)) }
    respond(Ok(String::new()))?;
    let mut input = io::stdin().lock();
    let mut current = None;
    let mut rate = 0;
    let mut prompt = String::new();
    let mut clip = Vec::new();
    let mut tag = [0];
    while input.read_exact(&mut tag).is_ok() {
        if tag[0] == b'F' {
            let words = if let Some(model) = &whisper {
                transcribe::transcribe(model, &clip, &prompt)
            } else if let (Some(model), Some(session)) = (&online, current.take()) {
                Ok(stream::finish(model, &session, rate))
            } else { Err(io::Error::other("missing speech session")) };
            respond(words)?;
            clip.clear();
            continue;
        }
        let mut len = [0; 4];
        input.read_exact(&mut len)?;
        let size = u32::from_le_bytes(len) as usize;
        if size > MAX_FRAME { return Err(io::Error::other("oversized speech frame")) }
        let mut data = vec![0; size];
        input.read_exact(&mut data)?;
        match tag[0] {
            b'S' => {
                (rate, prompt) = serde_json::from_slice(&data)?;
                current = online.as_ref().map(|model| model.create_stream_with_hotwords(&prompt));
            }
            b'A' => {
                clip.extend(data.chunks_exact(4).map(|chunk| f32::from_le_bytes(chunk.try_into().unwrap())));
                if let (Some(model), Some(session)) = (&online, &current) {
                    session.accept_waveform(rate as i32, &clip);
                    stream::decode(model, session);
                    clip.clear();
                }
            }
            b'C' => { current = None; clip.clear(); }
            _ => return Err(io::Error::other("unknown speech frame")),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dead_child_releases_the_entire_bounded_queue() {
        let (loaded, ready) = mpsc::channel();
        let (send, queue) = mpsc::sync_channel(MAX_PENDING);
        let mut replies = Vec::new();
        for _ in 0..MAX_PENDING {
            let (answer, reply) = mpsc::channel();
            send.try_send(Feed::Finish(answer)).unwrap();
            replies.push(reply);
        }
        assert!(send.try_send(Feed::Cancel).is_err());
        let output = b"native log \xff\xfe non-utf8\nWC-SPEECH {\"Ok\":\"\"}\nWC-SPEECH {\"Ok\":\"one\"}\n";
        let (tx, rx) = mpsc::channel();
        drain_replies(output.as_slice(), tx);
        pump(io::sink(), rx, loaded, queue).unwrap();
        assert!(ready.try_recv().unwrap().is_ok());
        assert_eq!(replies[0].try_recv().unwrap().unwrap(), "one");
        assert!(replies[1].try_recv().unwrap().is_err());
        for rx in replies {
            assert!(matches!(rx.try_recv(), Err(mpsc::TryRecvError::Disconnected)));
        }
        assert!(send.try_send(Feed::Cancel).is_err());
    }
}
