//! The game's UI session, read once (docs/reviews/2026-11-11.md, finding 3).
//!
//! The inbox's writes start again with each session (src/inbox.rs), and their
//! bells are its set's. Both come from one reading of Link's save (`Session`):
//! its load count and when it was written, with when the game started. Read
//! from different files they came apart in the middle of a save
//! (docs/history.md, 2026-11-12): sends began a session in one set and went on
//! in the next, and the game waited a whole session on a bell that never rang.
//!
//! One watcher reads it (`watch`), and `subscribe` hands each new session to its
//! subscribers on their own threads: the inbox made that session's (`inbox::settle`) and the
//! idle bell sets emptied (channel.rs
//! `tend_bells`), a look resumed as a request (requests.rs `watch_for_looks`), the
//! save that landed kept (ledger, backups, Harvest, Market: takeover.rs `keep_saves`),
//! the vocabulary the voice loop's prompts carry.

use std::{io, path::Path, sync::Mutex, thread};
use crate::{bells::SETS, context::{LINK, Account}, game};
use crate::savedvars::{self, Lua};

/// The account folder scopes PC state. Link keeps the first character GUID in
/// its account-wide save so even a first offline login can reject foreign mail.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Mailbox {
    pub account: Account,
    pub id: String,
}

#[derive(Clone, Default, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Key {
    pub(crate) account: Option<Mailbox>,
    pub(crate) number: u64,
    pub(crate) game: Option<u64>,
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Session {
    pub(crate) account: Option<Mailbox>,
    /// Link's count of its loads in the save: the session before this one (the
    /// addon adds its one at load, in memory)
    pub(crate) loads: u64,
    /// Actions the preceding UI session saved as dispatched, keyed by transcript identity.
    pub(crate) actions: std::collections::BTreeSet<(String, u64)>,
    /// when the save was written, which a reload does before it loads again: when
    /// this session began (0 before the game has ever saved)
    pub(crate) began: u128,
    /// when the running Wow.exe started; None while the game is closed
    pub(crate) game: Option<u64>,
}

impl Session {
    /// None while the save does not parse (the game is writing it): the caller
    /// asks again rather than guess. Before the game has ever saved, the first
    /// session.
    pub(crate) fn read(addons: &Path) -> Option<Session> {
        let game = game::started();
        let Some((account, at)) = Account::latest(addons).ok()? else {
            return Some(Session { account: None, loads: 0, began: 0, game, actions: Default::default() });
        };
        let path = account.save(LINK).ok()??;
        let began = at.duration_since(std::time::UNIX_EPOCH).ok()?.as_millis();
        let db = savedvars::global(&savedvars::read(&path).ok()?, "WowCompanionLinkDB")?;
        if std::fs::metadata(path).ok()?.modified().ok()? != at { return None }
        let loads = db.get("loads")?.number().filter(|n| *n >= 0.0 && *n < u64::MAX as f64 && n.fract() == 0.0)? as u64;
        let mut actions = std::collections::BTreeSet::new();
        if let Some(receipts) = db.get("actionReceipts") {
            let Lua::Table(slots) = receipts else { return None };
            for (slot, numbers) in slots {
                let (Some(Lua::Text(slot)), Lua::Table(numbers)) = (slot, numbers) else { return None };
                for (key, value) in numbers {
                    let (Some(Lua::Text(n)), Lua::Bool(true)) = (key, value) else { return None };
                    actions.insert((slot.clone(), n.parse().ok()?));
                }
            }
        }
        let id = db.text_of("mailOwner");
        if !id.starts_with("Player-") || id.len() <= 7 { return None }
        Some(Session { account: Some(Mailbox { account, id }), loads, began, game, actions })
    }

    /// The session now, read again until the save parses: the game writes it in
    /// a moment.
    pub(crate) fn now(addons: &Path) -> io::Result<Session> {
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(2);
        loop {
            if let Some(session) = Session::read(addons) {
                return Ok(session);
            }
            if std::time::Instant::now() >= deadline {
                return Err(io::Error::other(format!("no unambiguous {LINK}.lua with mailbox identity. Log in and /reload to save this account, then retry")));
            }
            std::thread::sleep(std::time::Duration::from_millis(25));
        }
    }

    pub(crate) fn owner(&self, addons: &Path) -> io::Result<(Account, u32, u64)> {
        let account = Account::sole(addons)?;
        if let game::Identity::Single { pid, created } = game::identity(addons) {
            if self.game == Some(created) && self.account.as_ref().map(|m| &m.account) == Some(&account) {
                return Ok((account, pid, created));
            }
        }
        Err(io::Error::other("no single game process for this Link session"))
    }

    /// This session's number: the game's own load count while it runs (the save
    /// holds the one before), which the inbox carries so the game can tell writes
    /// made for it from those of an earlier session.
    pub(crate) fn number(&self) -> u64 {
        self.loads + 1
    }

    /// This session's set of slot bells.
    pub(crate) fn set(&self) -> u64 {
        self.number() % SETS
    }

    /// What tells one session from the next: a reload changes the count, a
    /// relaunch (after a crash, the count unchanged) the game's start.
    pub(crate) fn key(&self) -> Key {
        Key { account: self.account.clone(), number: self.number(), game: self.game }
    }
}

// The one watcher of the session (the code review 2026-12-04, 1.5: three
// pollers re-read and re-parsed Link's save, and the heartbeat did a landed
// save's work inline, late beats and all). It looks at the save's time and the
// game four times a second, parses only when either changed, and hands each new
// session to every subscriber, each on a thread of its own.

static CURRENT: Mutex<Option<Session>> = Mutex::new(None);
static SUBSCRIBERS: Mutex<Vec<std::sync::mpsc::Sender<Session>>> = Mutex::new(Vec::new());

/// The session as the watcher last read it; None before its first read.
pub(crate) fn current() -> Option<Session> {
    CURRENT.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
}

/// Every new session from now on, the current one first (once read): a reload,
/// a logout, the game closing or starting.
pub(crate) fn subscribe() -> std::sync::mpsc::Receiver<Session> {
    let (tell, told) = std::sync::mpsc::channel();
    let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some(now) = current() {
        let _ = tell.send(now);
    }
    subscribers.push(tell);
    told
}

/// Start the watcher (once per process).
pub(crate) fn watch(addons: &Path) -> io::Result<()> {
    let addons = addons.to_path_buf();
    thread::Builder::new().name("session".into()).spawn(move || {
        let mut looked = None;
        loop {
            let stamp = (Account::latest(&addons).ok(), game::started());
            if looked.as_ref() != Some(&stamp) {
                // None: the game is writing the save; looked at again next time
                if let Some(session) = Session::read(&addons) {
                    looked = Some(stamp);
                    // the subscribers held first: one subscribing now gets this
                    // session exactly once, from `current` or from here
                    let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                    let mut current = CURRENT.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                    if current.as_ref() != Some(&session) {
                        *current = Some(session.clone());
                        subscribers.retain(|tell| tell.send(session.clone()).is_ok());
                    }
                }
            }
            thread::sleep(std::time::Duration::from_millis(250));
        }
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{env, fs};
    use crate::context::ADDON;
    use std::time::{Duration, SystemTime};

    fn save(link: &Path, loads: u64) {
        fs::write(link, format!("WowCompanionLinkDB = {{ [\"mailOwner\"] = \"Player-test\", [\"loads\"] = {loads}, }}")).unwrap();
    }

    #[test]
    fn a_session_starts_with_a_save_of_link_and_no_other() {
        let root = env::temp_dir().join(format!("wc-session-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let addons = root.join("Interface").join("AddOns");
        fs::create_dir_all(addons.join(LINK)).unwrap();
        let saved = root.join("WTF").join("Account").join("A").join("SavedVariables");
        fs::create_dir_all(&saved).unwrap();
        let core = saved.join(format!("{ADDON}.lua"));
        fs::write(&core, "WowCompanionDB = { }").unwrap();
        let link = saved.join(format!("{LINK}.lua"));
        for invalid in ["WowCompanionLinkDB = {}", r#"WowCompanionLinkDB = {["loads"]=7,["actionReceipts"]=false}"#] {
            fs::write(&link, invalid).unwrap();
            assert!(Session::read(&addons).is_none());
        }
        save(&link, 7);
        let first = Session::read(&addons).unwrap();
        assert_eq!((first.number(), first.set()), (8, 8 % SETS));
        // another addon's save landing first is no new session (2026-11-12: read
        // from Core's save, sends started over a set early)
        fs::File::options().write(true).open(&core).unwrap().set_modified(SystemTime::now() + Duration::from_secs(5)).unwrap();
        assert_eq!(Session::read(&addons).unwrap().key(), first.key());
        // a /reload's save of Link: the next session, in the next set
        fs::write(&link, r#"WowCompanionLinkDB = {["mailOwner"]="Player-test",["loads"]=8,["actionReceipts"]={["main"]={["1"]=true}}}"#).unwrap();
        let next = Session::read(&addons).unwrap();
        assert!(next.actions.contains(&("main".into(), 1)));
        assert_ne!(next.key(), first.key());
        assert_eq!((next.number(), next.set()), (9, 9 % SETS));
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn interleaved_sibling_saves_never_choose_another_account() {
        let root = env::temp_dir().join(format!("wc-accounts-{}", std::process::id()));
        let addons = root.join("Interface/AddOns");
        let a = root.join("WTF/Account/A/SavedVariables");
        let b = root.join("WTF/Account/B/SavedVariables");
        let at = SystemTime::UNIX_EPOCH + Duration::from_secs(1_700_000_000);
        let stamp = |path: &Path, seconds| fs::File::options().write(true).open(path).unwrap()
            .set_modified(at + Duration::from_secs(seconds)).unwrap();
        for (dir, link, sibling) in [(&a, 3, 1), (&b, 2, 4)] {
            fs::create_dir_all(dir).unwrap();
            let path = dir.join(format!("{LINK}.lua"));
            save(&path, 7);
            stamp(&path, link);
            for addon in [crate::context::AGENT, "Harvest", "WowCompanion_Market"] {
                let path = dir.join(format!("{addon}.lua"));
                fs::write(&path, "data").unwrap();
                stamp(&path, sibling);
            }
        }
        let first = Session::read(&addons).unwrap();
        let account = &first.account.as_ref().unwrap().account;
        for addon in [crate::context::AGENT, "Harvest", "WowCompanion_Market"] {
            assert_eq!(account.save(addon).unwrap(), Some(a.join(format!("{addon}.lua"))));
        }
        fs::remove_file(a.join("Harvest.lua")).unwrap();
        assert!(account.save("Harvest").unwrap().is_none());
        let link = b.join(format!("{LINK}.lua"));
        stamp(&link, 3);
        assert!(Session::read(&addons).is_none(), "a tie is ambiguous");
        stamp(&link, 5);
        assert_ne!(Session::read(&addons).unwrap().key(), first.key());
        assert_eq!(account.save(LINK).unwrap(), Some(a.join(format!("{LINK}.lua"))));
        fs::remove_dir_all(root).unwrap();
    }
}
