//! A Link observation couples the account, saved load, action receipts and
//! game process. The watcher publishes changes to subscribers. Inbox writes
//! recheck the destination before each replacement.

use std::{io, path::Path, sync::Mutex, thread};
use crate::{bells::SETS, context::{LINK, Account}, game};
use crate::savedvars::{self, Lua};

/// The account folder scopes PC state. Link keeps the first character GUID in
/// its account-wide save so even a first offline login can reject foreign mail.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Mailbox {
    pub account: Account,
    pub id: String,
}

#[derive(Clone, Default, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Key {
    pub(crate) account: Option<Mailbox>,
    pub(crate) number: u64,
    pub(crate) game: Option<u64>,
}

/// Screen observations carry scope and a read position, never execution rights.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Fact {
    Read { owner: String, session: u64, count: Option<u32> },
}

impl Fact {
    pub(crate) fn read_at(&self, key: &Key) -> Option<u32> {
        match self {
            Self::Read { owner, session, count } if *session == key.number && key.account.as_ref()?.id == *owner =>
                Some(count.unwrap_or(0)),
            _ => None,
        }
    }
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

pub(crate) fn count(n: f64) -> Option<u64> {
    (n >= 0.0 && n < (1u64 << 53) as f64 && n.fract() == 0.0).then_some(n as u64)
}

pub(crate) struct Link {
    pub id: String,
    pub loads: u64,
    pub actions: std::collections::BTreeSet<(String, u64)>,
}

pub(crate) fn link(db: &Lua) -> Option<Link> {
    let id = db.text_of("mailOwner");
    let guid = id.strip_prefix("Player-")?;
    if guid.is_empty() || !guid.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'-') { return None }
    let mut actions = std::collections::BTreeSet::new();
    if let Some(receipts) = db.get("actionReceipts") {
        let Lua::Table(slots) = receipts else { return None };
        for (slot, numbers) in slots {
            let (Some(Lua::Text(slot)), Lua::Table(numbers)) = (slot, numbers) else { return None };
            for (key, value) in numbers {
                let (Some(Lua::Text(n)), Lua::Bool(true)) = (key, value) else { return None };
                actions.insert((slot.clone(), n.parse().ok().filter(|&n| n > 0)?));
            }
        }
    }
    Some(Link { id, loads: count(db.get("loads")?.number()?)?, actions })
}

impl Session {
    pub(crate) fn read(addons: &Path) -> Option<Session> {
        let game = match game::identity(addons) {
            game::Identity::None => None,
            game::Identity::Single { created, .. } => Some(created),
            _ => return None,
        };
        Self::saved(addons, game)
    }

    pub(crate) fn saved(addons: &Path, game: Option<u64>) -> Option<Session> {
        let Some((account, at)) = Account::link(addons).ok()? else {
            return Some(Session { account: None, loads: 0, began: 0, game, actions: Default::default() });
        };
        let path = account.save(LINK).ok()??;
        let began = at.duration_since(std::time::UNIX_EPOCH).ok()?.as_millis();
        let db = savedvars::global(&savedvars::read(&path).ok()?, "WowCompanionLinkDB")?;
        if std::fs::metadata(path).ok()?.modified().ok()? != at { return None }
        let Link { id, loads, actions } = link(&db)?;
        if loads + 1 >= 1 << 53 { return None }
        Some(Session { account: Some(Mailbox { account, id }), loads, began, game, actions })
    }

    pub(crate) fn now(addons: &Path) -> io::Result<Session> {
        Self::read(addons).ok_or_else(|| io::Error::other("cannot verify a single game process, account and Link save"))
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

/// A live event keeps the exact observed destination, even across queue delays.
pub(crate) fn destination() -> Option<Key> {
    CURRENT.lock().unwrap_or_else(|p| p.into_inner()).as_ref().map(Session::key)
}

static CURRENT: Mutex<Option<Session>> = Mutex::new(None);

#[cfg(test)]
pub(crate) fn before_watch<T>(watched: Option<Session>, admit: impl FnOnce() -> T) -> T {
    static SERIAL: Mutex<()> = Mutex::new(());
    let _guard = SERIAL.lock().unwrap();
    *CURRENT.lock().unwrap() = watched;
    let batch = admit();
    *CURRENT.lock().unwrap() = None;
    batch
}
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

pub(crate) const RETRY: std::time::Duration = std::time::Duration::from_millis(250);

/// Start the watcher (once per process).
pub(crate) fn watch(addons: &Path, changed: fn()) -> io::Result<()> {
    let addons = addons.to_path_buf();
    thread::Builder::new().name("session".into()).spawn(move || {
        loop {
            let observed = Session::read(&addons);
            let different = {
                let mut subscribers = SUBSCRIBERS.lock().unwrap_or_else(|p| p.into_inner());
                let mut current = CURRENT.lock().unwrap_or_else(|p| p.into_inner());
                let different = *current != observed;
                if different {
                    *current = observed;
                    if let Some(session) = current.as_ref() {
                        subscribers.retain(|tell| tell.send(session.clone()).is_ok());
                    }
                }
                different
            };
            if different { changed(); }
            thread::sleep(RETRY);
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
            assert!(Session::saved(&addons, None).is_none());
        }
        save(&link, 7);
        let first = Session::saved(&addons, None).unwrap();
        assert_eq!((first.number(), first.set()), (8, 8 % SETS));
        // another addon's save landing first is no new session (2026-11-12: read
        // from Core's save, sends started over a set early)
        fs::File::options().write(true).open(&core).unwrap().set_modified(SystemTime::now() + Duration::from_secs(5)).unwrap();
        assert_eq!(Session::saved(&addons, None).unwrap().key(), first.key());
        // a /reload's save of Link: the next session, in the next set
        fs::write(&link, r#"WowCompanionLinkDB = {["mailOwner"]="Player-test",["loads"]=8,["actionReceipts"]={["main"]={["1"]=true}}}"#).unwrap();
        let next = Session::saved(&addons, None).unwrap();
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
        let link = b.join(format!("{LINK}.lua"));
        for modified in [2, 3, 5] {
            stamp(&link, modified);
            assert!(Session::saved(&addons, None).is_none(), "two accounts are ambiguous at any save time");
        }
        fs::remove_file(link).unwrap();
        let first = Session::saved(&addons, None).unwrap();
        let account = &first.account.as_ref().unwrap().account;
        for addon in [crate::context::AGENT, "Harvest", "WowCompanion_Market"] {
            assert_eq!(account.save(addon).unwrap(), Some(a.join(format!("{addon}.lua"))));
        }
        fs::remove_file(a.join("Harvest.lua")).unwrap();
        assert!(account.save("Harvest").unwrap().is_none());
        fs::remove_dir_all(root).unwrap();
    }
}
