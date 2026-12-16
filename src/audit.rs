//! One writer owns audit.log and timing.log. Timestamp at the source so a slow
//! write cannot stall the pad or move an event in the player's timeline.

use std::{fs::OpenOptions, io::{self, Write}, path::Path, sync::{OnceLock, mpsc}, thread};

enum Record {
    Line(&'static str, String),
    Stop(mpsc::Sender<()>),
}

static WRITER: OnceLock<mpsc::Sender<Record>> = OnceLock::new();

pub(crate) fn open() -> io::Result<()> {
    let dir = wow_companion_settings::made_dir()?;
    start(move |name, line| append(&dir.join(name), line))
}

fn start(mut write: impl FnMut(&str, &str) + Send + 'static) -> io::Result<()> {
    let (send, records) = mpsc::channel();
    thread::Builder::new().name("audit".into()).spawn(move || {
        for record in records {
            match record {
                Record::Line(name, line) => write(name, &line),
                Record::Stop(done) => { let _ = done.send(()); break }
            }
        }
    })?;
    WRITER.set(send).map_err(|_| io::Error::other("audit started twice"))
}

pub(crate) fn close() {
    if let Some(writer) = WRITER.get() {
        let (done, stopped) = mpsc::channel();
        if writer.send(Record::Stop(done)).is_ok() { let _ = stopped.recv(); }
    }
}

fn now_ms() -> u128 {
    std::time::UNIX_EPOCH.elapsed().unwrap_or_default().as_millis()
}

pub(crate) fn mark(what: &str) {
    if let Some(writer) = WRITER.get() {
        let _ = writer.send(Record::Line("timing.log", format!("{} {what}", now_ms())));
    }
}

pub(crate) fn note(what: &str, slot: &str, detail: &str) {
    let Some(writer) = WRITER.get() else { return };
    let ms = now_ms();
    let slot = wow_companion_voice::Slot::named(slot);
    let detail: String = detail.chars().take(240).collect::<String>().replace(['\n', '\r'], " ");
    let _ = writer.send(Record::Line("audit.log", format!("{ms} pc {slot} {what} {detail}")));
}

fn append(path: &Path, line: &str) {
    if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(path) {
        let _ = writeln!(file, "{line}");
        // A busy week of evenings fits in 8 MiB.
        if file.metadata().is_ok_and(|m| m.len() > 8 << 20) {
            drop(file);
            let _ = std::fs::rename(path, path.with_extension("old.log"));
        }
    }
}

#[test]
fn a_voice_release_never_waits_for_the_audit_writer() {
    use std::{fs, sync::mpsc, thread, time::{Duration, Instant}};
    use wow_companion_voice::{Event, Slot};
    let path = std::env::temp_dir().join(format!("wc-audit-{}.log", std::process::id()));
    let file = path.clone();
    let (entered, writing) = mpsc::channel();
    let (resume, blocked) = mpsc::channel();
    let (wrote, written) = mpsc::channel();
    start(move |_, line| {
        if line.contains(" pc c238 job stalled") {
            entered.send(thread::current().id()).unwrap();
            blocked.recv().unwrap();
        }
        if line.contains(" pc c238 ") {
            append(&file, line);
            wrote.send(thread::current().id()).unwrap();
        }
    }).unwrap();
    let limit = Duration::from_secs(2);
    let request = thread::spawn(|| note("job", "c238", "stalled"));
    let writer = writing.recv_timeout(limit).unwrap();
    let (send, received) = mpsc::channel();
    let companion = crate::companion::Companion::new(Path::new("."), crate::agent::Session::resumed());
    let publish = crate::voice_events::start(companion, true).unwrap();
    let pad = thread::spawn(move || {
        let slot = Slot::conversation("c238").unwrap();
        publish(Event::Release(slot, Instant::now(), Instant::now())).unwrap();
        publish(Event::Empty("empty".into())).unwrap();
        send.send(()).unwrap();
    });
    let release = received.recv_timeout(limit);
    resume.send(()).unwrap();
    pad.join().unwrap();
    request.join().unwrap();
    let owners = [written.recv_timeout(limit).unwrap(), written.recv_timeout(limit).unwrap()];
    close();
    let lines = fs::read_to_string(&path).unwrap();
    fs::remove_file(path).unwrap();
    release.expect("the voice loop waited for the audit writer");
    assert_eq!(owners, [writer, writer]);
    assert!(lines.contains(" pc c238 hear ") && lines.ends_with(" clip 1\n"));
}
