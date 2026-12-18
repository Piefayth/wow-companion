//! One writer owns audit.log and timing.log. Timestamp at the source so a slow
//! write cannot stall the pad or move an event in the player's timeline.

use std::{fs::OpenOptions, io::{self, Write}, path::Path, sync::{OnceLock, mpsc}, thread, time::Duration};

enum Record {
    Line(&'static str, String),
    Stop(mpsc::Sender<()>),
}

#[derive(Clone)]
pub(crate) struct Writer(mpsc::Sender<Record>);

static WRITER: OnceLock<Writer> = OnceLock::new();

pub(crate) fn open() -> io::Result<()> {
    let dir = wow_companion_settings::made_dir()?;
    let writer = start(move |name, line| append(&dir.join(name), line))?;
    WRITER.set(writer).map_err(|_| io::Error::other("audit started twice"))
}

fn start(mut write: impl FnMut(&str, &str) + Send + 'static) -> io::Result<Writer> {
    let (send, records) = mpsc::channel();
    thread::Builder::new().name("audit".into()).spawn(move || {
        for record in records {
            match record {
                Record::Line(name, line) => write(name, &line),
                Record::Stop(done) => { let _ = done.send(()); break }
            }
        }
    })?;
    Ok(Writer(send))
}

pub(crate) fn close(limit: Duration) {
    if let Some(writer) = WRITER.get() { writer.close(limit); }
}

fn now_ms() -> u128 {
    std::time::UNIX_EPOCH.elapsed().unwrap_or_default().as_millis()
}

pub(crate) fn mark(what: &str) {
    if let Some(writer) = WRITER.get() {
        let _ = writer.0.send(Record::Line("timing.log", format!("{} {what}", now_ms())));
    }
}

pub(crate) fn note(what: &str, slot: &str, detail: &str) {
    if let Some(writer) = WRITER.get() { writer.note(what, slot, detail); }
}

impl Writer {
    pub(crate) fn note(&self, what: &str, slot: &str, detail: &str) {
        let ms = now_ms();
        let slot = wow_companion_voice::Slot::named(slot);
        let detail = detail.chars().take(240).collect::<String>().replace(['\n', '\r'], " ");
        let _ = self.0.send(Record::Line("audit.log", format!("{ms} pc {slot} {what} {detail}")));
    }

    fn close(&self, limit: Duration) -> bool {
        let (done, stopped) = mpsc::channel();
        self.0.send(Record::Stop(done)).is_ok() && stopped.recv_timeout(limit).is_ok()
    }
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

/// Merge the PC logs with the most recent audit saved by each account.
pub(crate) fn command(args: &[String]) -> io::Result<()> {
    let (mut minutes,mut slot,mut grep)=(30.0,None,String::new());
    for pair in args.chunks(2) {
        match pair {
            [k,v] if k=="--minutes"=>minutes=v.parse::<f64>().map_err(io::Error::other)?,
            [k,v] if k=="--slot"=>slot=Some(v.as_str()),
            [k,v] if k=="--grep"=>grep=v.to_lowercase(),
            _=>return Err(io::Error::other("expected --minutes N, --slot NAME or --grep TEXT")),
        }
    }
    let since=now_ms().saturating_sub((minutes*60000.) as u128);
    let mut rows=Vec::new();
    let mut collect=|line:&str| {
        let mut parts=line.splitn(5,' ');
        let Some(ms)=parts.next().and_then(|s|s.parse::<u128>().ok()) else {return};
        if ms<since {return}
        let (Some(side),Some(who),Some(what))=(parts.next(),parts.next(),parts.next()) else {return};
        if slot.is_some_and(|s|s!=who) || !line.to_lowercase().contains(&grep) {return}
        let detail=parts.next().unwrap_or_default();
        rows.push((ms,side!="pc",format!("{side:4} {who:5} {what:7} {detail}")));
    };
    let home=crate::items::gamedata::home_dir()?;
    for name in ["audit.old.log","audit.log"] {
        let path=home.join(name);
        if path.try_exists()? {
            for line in String::from_utf8_lossy(&std::fs::read(path)?).lines() {collect(line);}
        }
    }
    if let Some(accounts)=crate::items::gamedata::client_dir().map(|p|p.join("WTF/Account")).filter(|p|p.is_dir()) {
        for entry in std::fs::read_dir(accounts)? {
            let path=entry?.path().join("SavedVariables/WowCompanion_Link.lua");
            if path.is_file() && let Some(db)=crate::savedvars::global(&crate::savedvars::read(&path)?,"WowCompanionLinkDB")
                && let Some(audit)=db.get("audit") {
                for (_,value) in audit.entries() {collect(&value.text());}
            }
        }
    }
    rows.sort_by_key(|r|(r.0,r.1));
    if rows.is_empty() {eprintln!("nothing in that window");}
    for (ms,_,line) in rows {
        let t=time::OffsetDateTime::from_unix_timestamp((ms/1000) as i64).map_err(io::Error::other)?;
        println!("{:02}:{:02}:{:02}.{:03} UTC {line}",t.hour(),t.minute(),t.second(),ms%1000);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_stalled_writer_cannot_hold_shutdown() {
        let (entered, stalled) = mpsc::channel();
        let (release, wait) = mpsc::channel();
        let writer = start(move |_, _| {
            entered.send(()).unwrap();
            wait.recv().unwrap();
        }).unwrap();
        writer.note("job", "", "queued");
        let limit = Duration::from_secs(2);
        stalled.recv_timeout(limit).unwrap();
        let (done, closed) = mpsc::channel();
        let shutdown = thread::spawn(move || done.send(writer.close(Duration::ZERO)).unwrap());
        let result = closed.recv_timeout(limit);
        release.send(()).unwrap();
        shutdown.join().unwrap();
        assert!(!result.unwrap());
    }

    #[test]
    fn writers_have_independent_lifetimes() {
        for _ in 0..2 {
            let (send, written) = mpsc::channel();
            let writer = start(move |_, line| send.send(line.to_owned()).unwrap()).unwrap();
            writer.note("job", "", "queued");
            assert!(writer.close(Duration::from_secs(2)));
            assert!(written.try_recv().unwrap().ends_with(" pc main job queued"));
        }
    }

    #[test]
    fn audit_and_timing_rotate_to_old_log() {
        let root = std::env::temp_dir().join(format!("wc-rotation-{}", std::process::id()));
        std::fs::create_dir_all(&root).unwrap();
        for name in ["audit.log", "timing.log"] {
            let path = root.join(name);
            std::fs::File::create(&path).unwrap().set_len(8 << 20).unwrap();
            append(&path, "a");
            assert_eq!(path.with_extension("old.log").metadata().unwrap().len(), (8 << 20) + 2);
            append(&path, "b");
            assert_eq!(std::fs::read(path).unwrap(), b"b\n");
        }
        std::fs::remove_dir_all(root).unwrap();
    }
}

#[cfg(test)]
pub(crate) fn check_writer(release: impl FnOnce(Writer) + Send + 'static) {
    use std::fs;
    let path = std::env::temp_dir().join(format!("wc-audit-{}.log", std::process::id()));
    let file = path.clone();
    let (entered, writing) = mpsc::channel();
    let (resume, blocked) = mpsc::channel();
    let (wrote, written) = mpsc::channel();
    let mut first = true;
    let audit = start(move |_, line| {
        if std::mem::take(&mut first) {
            entered.send(thread::current().id()).unwrap();
            blocked.recv().unwrap();
        }
        append(&file, line);
        wrote.send(thread::current().id()).unwrap();
    }).unwrap();
    let limit = Duration::from_secs(2);
    let request = audit.clone();
    let request = thread::spawn(move || request.note("job", "c238", "stalled"));
    let writer = writing.recv_timeout(limit).unwrap();
    let (send, received) = mpsc::channel();
    let clips = audit.clone();
    let pad = thread::spawn(move || {
        release(clips);
        send.send(()).unwrap();
    });
    let release = received.recv_timeout(limit);
    resume.send(()).unwrap();
    pad.join().unwrap();
    request.join().unwrap();
    let owners = [written.recv_timeout(limit).unwrap(), written.recv_timeout(limit).unwrap()];
    assert!(audit.close(limit));
    let lines = fs::read_to_string(&path).unwrap();
    fs::remove_file(path).unwrap();
    release.expect("the voice loop waited for the audit writer");
    assert_eq!(owners, [writer, writer]);
    assert!(lines.contains(" pc c238 hear ") && lines.ends_with(" clip 1\n"));
}
