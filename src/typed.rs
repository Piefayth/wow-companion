//! Typed requests: what another process (Dev's `tell`, an agent's `strip --then`, the
//! companion's own tools) leaves for the running companion. A typed request's
//! directory name is its submission key. Strip commands use their nonce.

use std::{fs, io::{self, Write}, path::{Path, PathBuf}, thread, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};

use wow_companion_voice as voice;

use crate::jobs::Sender;

/// A typed request's file: its sender, its conversation, its words.
fn typed_file(from: Sender, slot: &str, words: &str) -> String {
    format!("{}\n{slot}\n{words}\n", from.name())
}

/// A typed request's file read back: None for one with no words.
fn typed_request(file: &str) -> Option<(Sender, String, String)> {
    let mut parts = file.splitn(3, '\n');
    let from = Sender::named(parts.next()?.trim())?;
    let (slot, words) = (parts.next()?.trim(), parts.next()?.trim());
    Some((from, conversation(slot)?.to_string(), words.to_string())).filter(|_| !words.is_empty())
}

#[cfg(test)]
mod typed_tests {
    use super::*;

    #[test]
    fn simultaneous_requests_and_interrupted_claims_survive_takeover() {
        let root = std::env::temp_dir().join(format!("wc-typed-{}", std::process::id()));
        let first = reserve(&root, &typed_file(Sender::Dev, "", "one"), 42).unwrap();
        let second = reserve(&root, &typed_file(Sender::Dev, "", "two"), 42).unwrap();
        assert_ne!(first, second);
        assert!(receive(&root, |_, _, _, _| Err(io::Error::other("ledger unavailable"))).is_err());
        assert!(first.join("taken").exists() && second.join("ask").exists());
        let mut seen = Vec::new();
        receive(&root, |id, _, _, words| { seen.push((id.to_string(), words)); Ok(()) }).unwrap();
        assert_ne!(seen[0].0, seen[1].0);
        assert_eq!(seen.into_iter().map(|(_, s)| s).collect::<Vec<_>>(), ["one", "two"]);
        fs::remove_dir(root).unwrap();
    }

    #[test]
    fn a_typed_request_reads_back_as_written() {
        for from in [Sender::Player, Sender::Dev, Sender::Companion] {
            for slot in ["", "l2"] {
                let back = typed_request(&typed_file(from, slot, "sell the ore\nthen mail it"));
                assert_eq!(back, Some((from, slot.to_string(), "sell the ore\nthen mail it".to_string())));
            }
        }
        assert_eq!(typed_request(&typed_file(Sender::Dev, "l2", "  ")), None);
        assert_eq!(typed_request("l2\nhello\n"), None, "no sender");
        assert_eq!(typed_request(&typed_file(Sender::Dev, "say", "hello")), None);
    }
}

fn submit(root: &Path, text: &str) -> io::Result<PathBuf> {
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map_err(io::Error::other)?.as_nanos();
    reserve(root, text, stamp)
}

fn reserve(root: &Path, text: &str, stamp: u128) -> io::Result<PathBuf> {
    fs::create_dir_all(root)?;
    use std::sync::atomic::{AtomicU64, Ordering};
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let dir = loop {
        let sequence = NEXT.fetch_add(1, Ordering::Relaxed);
        let dir = root.join(format!("{stamp:039}-{}-{sequence:020}", std::process::id()));
        match fs::create_dir(&dir) {
            Ok(()) => break dir,
            Err(err) if err.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(err) => return Err(err),
        }
    };
    let part = dir.join("part");
    let mut file = fs::File::create_new(&part)?;
    file.write_all(text.as_bytes())?;
    file.sync_all()?;
    drop(file);
    fs::rename(part, dir.join("ask"))?;
    Ok(dir)
}

/// A recovered transport claim can resume a durable submission. Running
/// an arbitrary live action again would repeat any effects before the crash.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Claim {
    Recovered,
    New,
}

pub(crate) fn outstanding(local: &Path, id: &str) -> io::Result<bool> {
    local.join("typed").join(id).join("taken").try_exists()
}

/// A single consumer finishes any previous claim before taking another.
/// Failed acknowledgement leaves that same claim first on the next pass.
fn drain(root: &Path, mut serve: impl FnMut(&Path, Claim) -> io::Result<()>) -> io::Result<()> {
    fs::create_dir_all(root)?;
    let mut pending = Vec::new();
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() { continue }
        let dir = entry.path();
        let claimed = dir.join("taken").try_exists()?;
        if claimed || dir.join("ask").try_exists()? {
            pending.push((if claimed { Claim::Recovered } else { Claim::New }, dir));
        }
    }
    pending.sort();
    for (claim, dir) in pending {
        let taken = dir.join("taken");
        if claim == Claim::New {
            match fs::rename(dir.join("ask"), &taken) {
                Err(err) if err.kind() == io::ErrorKind::NotFound => continue,
                result => result?,
            }
        }
        serve(&taken, claim)?;
    }
    Ok(())
}

pub(crate) const QUEUE_WAIT: Duration = Duration::from_secs(60);

/// Each serial service owns its request directory. A pickup never waits
/// behind a game read, even while the game is reloading.
pub(crate) struct Service<T> {
    pub name: &'static str,
    pub run: fn(T) -> Result<String, String>,
}

impl<T: serde::Serialize + serde::de::DeserializeOwned + 'static> Service<T> {
    pub(crate) fn serve(self) -> io::Result<()> {
        let root = wow_companion_settings::made_dir()?.join(self.name);
        thread::Builder::new().name(self.name.into()).spawn(move || loop {
            if let Err(err) = drain(&root, |taken, claim| {
                answer(taken, claim, |text| (self.run)(serde_json::from_str(text).map_err(|e| e.to_string())?))
            }) {
                eprintln!("{}: {err}", self.name);
            }
            thread::sleep(Duration::from_millis(200));
        })?;
        Ok(())
    }

    pub(crate) fn ask(&self, request: &T, deadline: Instant) -> io::Result<String> {
        let dir = submit(&wow_companion_settings::made_dir()?.join(self.name), &serde_json::to_string(request)?)?;
        wait(dir, deadline)
    }
}

fn wait(dir: PathBuf, deadline: Instant) -> io::Result<String> {
    loop {
        let expired = Instant::now() >= deadline;
        // Cancellation and completion compete for the same file. If neither
        // ask nor taken remains, the worker has already published the result.
        if expired {
            for state in ["ask", "taken"] {
                match fs::remove_file(dir.join(state)) {
                    Ok(()) => {
                        fs::remove_dir(&dir)?;
                        return Err(io::Error::new(io::ErrorKind::TimedOut, "Timed out waiting for the companion"));
                    }
                    Err(err) if err.kind() == io::ErrorKind::NotFound => {}
                    Err(err) => return Err(err),
                }
            }
        }
        for state in ["out", "err"] {
            let path = dir.join(state);
            if path.try_exists()? {
                let text = fs::read_to_string(&path)?;
                fs::remove_file(path)?;
                fs::remove_dir(dir)?;
                return if state == "out" { Ok(text) } else { Err(io::Error::other(text)) };
            }
        }
        if expired { return Err(io::Error::other("request missing at deadline")); }
        thread::sleep(Duration::from_millis(100));
    }
}

/// Never repeat a claimed request. Its predecessor may already have sent it.
fn answer(taken: &Path, claim: Claim, run: impl FnOnce(&str) -> Result<String, String>) -> io::Result<()> {
    let result = if claim == Claim::New {
        fs::read_to_string(taken).map_err(|err| err.to_string()).and_then(|text| run(&text))
    } else {
        Err("companion stopped during this request, outcome unknown".into())
    };
    let (state, text) = match result {
        Ok(text) => ("out", text),
        Err(why) => ("err", why),
    };
    // Never create a new file here. A timeout may have withdrawn this one.
    let publish = || {
        fs::OpenOptions::new().write(true).truncate(true).open(taken)?.write_all(text.as_bytes())?;
        fs::rename(taken, taken.with_file_name(state))
    };
    match publish() {
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
        result => result,
    }
}

#[cfg(test)]
#[test]
fn takeover_never_replays_claimed_strip_actions_or_recreates_cancelled_answers() {
    let root = std::env::temp_dir().join(format!("wc-ask-{}", std::process::id()));
    let dir = submit(&root, "action").unwrap();
    let taken = dir.join("taken");
    fs::rename(dir.join("ask"), &taken).unwrap();
    drain(&root, |path, claim| answer(path, claim, |_| unreachable!())).unwrap();
    assert!(fs::read_to_string(dir.join("err")).unwrap().contains("outcome unknown"));
    fs::write(&taken, "action").unwrap();
    answer(&taken, Claim::New, |_| { fs::remove_file(&taken).unwrap(); Ok("done".into()) }).unwrap();
    assert!(!dir.join("out").exists());
    fs::remove_dir_all(root).unwrap();
}

pub(crate) fn receive(root: &Path, mut dispatch: impl FnMut(&str, &str, Sender, String) -> io::Result<()>) -> io::Result<()> {
    drain(root, |taken, _| {
        let dir = taken.parent().unwrap();
        let id = dir.file_name().and_then(|s| s.to_str()).ok_or_else(|| io::Error::other("invalid request id"))?;
        let Some((from, slot, words)) = typed_request(&fs::read_to_string(taken)?) else {
            fs::rename(taken, dir.join("invalid"))?;
            eprintln!("invalid typed request retained in {}", dir.display());
            return Ok(());
        };
        dispatch(id, &slot, from, words)?;
        fs::remove_file(taken)?;
        fs::remove_dir(dir)
    })
}

/// A new command can only target an open conversation.
fn conversation_in(roster: &voice::Roster, named: &str) -> Option<&'static str> {
    let slot = voice::Slot::conversation(named)?;
    roster.active.contains(&slot).then(|| slot.key())
}

pub(crate) fn conversation(named: &str) -> Option<&'static str> {
    let roster = voice::Roster::read(&wow_companion_settings::Settings::read().ok()?);
    conversation_in(&roster, named)
}

pub(crate) fn default_name(slot: &str) -> String {
    match slot {
        "" => "Main".into(), "l1" => "Two".into(), "l2" => "Three".into(),
        "r1" => "Four".into(), "r2" => "Five".into(), "quick" => "Six".into(),
        _ => slot.strip_prefix('c').map_or_else(|| slot.to_owned(), |n| format!("Chat {n}")),
    }
}

pub(crate) fn named(file: &wow_companion_settings::Settings, slot: &str) -> String {
    file.get(&format!("name_{}", voice::Slot::named(slot))).map_or_else(|| default_name(slot), str::to_owned)
}

#[cfg(test)]
mod command_tests {
    use super::*;

    #[test]
    fn a_typed_ask_names_its_conversation() {
        let roster = voice::Roster::read(&wow_companion_settings::Settings::parse("").unwrap());
        assert_eq!(conversation_in(&roster, "main"), Some(""));
        assert_eq!(conversation_in(&roster, "L2"), Some("l2"));
        assert_eq!(conversation_in(&roster, "quick"), Some("quick"));
        assert_eq!(conversation_in(&roster, "say"), None, "dictation is no conversation");
    }
}

/// `tell <conversation> <words>` (Dev's) and an agent's `strip --then` (the
/// companion's): a typed request for the running companion, from another
/// process.
pub(crate) fn tell(from: Sender, slot: &str, words: &str) -> io::Result<()> {
    let slot = conversation(slot)
        .ok_or_else(|| io::Error::other(format!("no conversation {:?}", slot.to_lowercase())))?;
    if words.trim().is_empty() { return Err(io::Error::other("empty typed request")); }
    submit(&wow_companion_settings::made_dir()?.join("typed"), &typed_file(from, slot, words))?;
    println!("left for the companion: [{}] {words}", wow_companion_voice::Slot::named(&slot));
    Ok(())
}
