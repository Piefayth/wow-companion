//! One writer owns audit.log and timing.log. Timestamp at the source so a slow
//! write cannot stall the pad or move an event in the player's timeline.

use std::{fs::OpenOptions, io::{self, Write}, path::Path, sync::{RwLock, mpsc}, thread, time::Duration};

enum Record {
    Line(&'static str, String),
    Stop(mpsc::Sender<()>),
}

struct Writer(mpsc::Sender<Record>);

impl Writer {
    fn start(mut write: impl FnMut(&str, &str) + Send + 'static) -> io::Result<Self> {
        let (send, records) = mpsc::channel();
        thread::Builder::new().name("audit".into()).spawn(move || {
            for record in records {
                match record {
                    Record::Line(name, line) => write(name, &line),
                    Record::Stop(done) => { let _ = done.send(()); break }
                }
            }
        })?;
        Ok(Self(send))
    }

    fn send(&self, name: &'static str, line: String) {
        let _ = self.0.send(Record::Line(name, line));
    }

    fn close(self, limit: Duration) -> bool {
        let (done, stopped) = mpsc::channel();
        self.0.send(Record::Stop(done)).is_ok() && stopped.recv_timeout(limit).is_ok()
    }
}

static WRITER: RwLock<Option<Writer>> = RwLock::new(None);

pub(crate) fn open() -> io::Result<()> {
    let dir = wow_companion_settings::made_dir()?;
    start(move |name, line| append(&dir.join(name), line))
}

fn start(write: impl FnMut(&str, &str) + Send + 'static) -> io::Result<()> {
    let mut slot = WRITER.write().unwrap_or_else(|p| p.into_inner());
    if slot.is_some() {
        return Err(io::Error::other("audit started twice"));
    }
    *slot = Some(Writer::start(write)?);
    Ok(())
}

/// Flush queued records up to `limit` (sourced from `logfile::DRAIN_TIMEOUT`)
/// so a stalled log file cannot hang shutdown or handover while COMPANION_LOCK is held.
pub(crate) fn close(limit: Duration) -> bool {
    let writer = WRITER.write().unwrap_or_else(|p| p.into_inner()).take();
    writer.is_none_or(|writer| writer.close(limit))
}

fn now_ms() -> u128 {
    std::time::UNIX_EPOCH.elapsed().unwrap_or_default().as_millis()
}

pub(crate) fn mark(what: &str) {
    if let Some(writer) = WRITER.read().unwrap_or_else(|p| p.into_inner()).as_ref() {
        writer.send("timing.log", format!("{} {what}", now_ms()));
    }
}

pub(crate) fn note(what: &str, slot: &str, detail: &str) {
    let guard = WRITER.read().unwrap_or_else(|p| p.into_inner());
    let Some(writer) = guard.as_ref() else { return };
    let ms = now_ms();
    let slot = wow_companion_voice::Slot::named(slot);
    let detail: String = detail.chars().take(240).collect::<String>().replace(['\n', '\r'], " ");
    writer.send("audit.log", format!("{ms} pc {slot} {what} {detail}"));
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

#[cfg(test)]
fn with_test_writer<T>(body: impl FnOnce() -> T) -> T {
    static SERIAL: std::sync::Mutex<()> = std::sync::Mutex::new(());
    struct Reset;
    impl Drop for Reset {
        fn drop(&mut self) {
            let _ = close(Duration::from_millis(50));
        }
    }
    let _guard = SERIAL.lock().unwrap_or_else(|p| p.into_inner());
    let _reset = Reset;
    body()
}

#[cfg(test)]
pub(crate) fn check_writer(release: impl FnOnce() + Send + 'static) {
    use std::{fs, sync::mpsc, thread, time::Duration};
    with_test_writer(|| {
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
        let pad = thread::spawn(move || {
            release();
            send.send(()).unwrap();
        });
        let release = received.recv_timeout(limit);
        resume.send(()).unwrap();
        pad.join().unwrap();
        request.join().unwrap();
        let owners = [written.recv_timeout(limit).unwrap(), written.recv_timeout(limit).unwrap()];
        assert!(close(limit));
        let lines = fs::read_to_string(&path).unwrap();
        fs::remove_file(path).unwrap();
        release.expect("the voice loop waited for the audit writer");
        assert_eq!(owners, [writer, writer]);
        assert!(lines.contains(" pc c238 hear ") && lines.ends_with(" clip 1\n"));
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn close_bounds_wait_on_a_stalled_writer_and_allows_restarting() {
        with_test_writer(|| {
            let (entered, stalled) = mpsc::channel();
            let (resume, blocked) = mpsc::channel();
            start(move |_, line| {
                if line.contains("stalled") {
                    let _ = entered.send(());
                    let _ = blocked.recv();
                }
            }).unwrap();
            note("job", "", "stalled");
            stalled.recv_timeout(Duration::from_secs(2)).unwrap();
            // A stalled writer must not hang shutdown/handover forever.
            assert!(!close(Duration::from_millis(50)));
            let _ = resume.send(());

            // Closing clears the global slot so subsequent tests can start a fresh writer.
            let (seen_tx, seen_rx) = mpsc::channel();
            start(move |name, line| { let _ = seen_tx.send((name.to_owned(), line.to_owned())); }).unwrap();
            note("job", "", "restarted");
            assert!(close(Duration::from_secs(2)));
            let (name, line) = seen_rx.recv_timeout(Duration::from_secs(2)).unwrap();
            assert_eq!(name, "audit.log");
            assert!(line.contains("restarted"), "{line}");
        });
    }
}
