//! A Link observation couples the account, saved load, action receipts and
//! game process. The watcher publishes changes to subscribers. Inbox writes
//! recheck the destination before each replacement.

use std::{io, path::Path, sync::{Arc, Mutex}, thread};
use crate::{context::{LINK, Account}, game};
use wow_companion_settings::platform::{transient, wait_for_file};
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

/// The active Link identifies its contract even when it needs no proof writes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Fact {
    pub game: u64,
    pub owner: String,
    pub session: u64,
    pub version: u8,
    pub cursor: Cursor,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Cursor {
    Ready,
    Proof(Option<u32>),
}

impl Fact {
    pub(crate) fn parse(game: u64, bytes: &[u8]) -> Option<Self> {
        let mut fields = std::str::from_utf8(bytes).ok()?.split(' ');
        if fields.next()? != "link" { return None }
        let owner = fields.next()?.into();
        let session = fields.next()?.parse().ok()?;
        let version = fields.next()?.parse().ok()?;
        let cursor = match fields.next() {
            None => Cursor::Ready,
            Some("?") => Cursor::Proof(None),
            Some(count) => Cursor::Proof(Some(count.parse().ok()?)),
        };
        fields.next().is_none().then_some(Self { game, owner, session, version, cursor })
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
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

type Save = Option<(Account, std::time::SystemTime)>;

fn verified(identity: game::Identity) -> io::Result<Option<u64>> {
    match identity {
        game::Identity::None => Ok(None),
        game::Identity::Single { created, .. } => Ok(Some(created)),
        game::Identity::Multiple => Err(io::Error::other("multiple game processes share the mailbox")),
        game::Identity::Unknown => Err(io::Error::other("cannot verify the game process")),
    }
}

// A cached observation only wakes a reader. Publication always checks the
// sole process after the save is available and rechecks the file stamp.
#[derive(Debug)]
pub(crate) struct Stamp {
    game: game::Identity,
    save: Result<Save, io::ErrorKind>,
}

impl Stamp {
    pub(crate) fn observe(addons: &Path, identity: fn(&Path) -> game::Identity) -> (Self, io::Result<Session>) {
        Self::read(addons, identity, savedvars::read)
    }

    pub(crate) fn changed(&self, addons: &Path, latest: Option<game::Identity>) -> bool {
        latest.is_some_and(|now| now != self.game)
            || self.save != Account::link(addons).map_err(|e| e.kind())
    }

    fn read(addons: &Path, mut identity: impl FnMut(&Path) -> game::Identity, mut read: impl FnMut(&Path) -> io::Result<String>)
        -> (Self, io::Result<Session>)
    {
        let start = std::time::Instant::now();
        loop {
            let save = Account::link(addons);
            let data = match save.as_ref() {
                Ok(Some((account, at))) => Self::load(account, *at, &mut read),
                _ => Ok(Session::default()),
            };
            if save.as_ref().err().or(data.as_ref().err()).is_some_and(|e| wait_for_file(e, start)) { continue }
            let stamp = Self { game: identity(addons), save: save.as_ref().cloned().map_err(io::Error::kind) };
            if stamp.changed(addons, None) { continue }
            let result = verified(stamp.game).and_then(|game| save.and(data).map(|s| Session { game, ..s }));
            return (stamp, result)
        }
    }

    fn load(account: &Account, at: std::time::SystemTime, mut read: impl FnMut(&Path) -> io::Result<String>) -> io::Result<Session> {
        let path = account.save(LINK)?.ok_or_else(|| io::Error::from(io::ErrorKind::NotFound))?;
        let text = read(&path)?;
        let began = at.duration_since(std::time::UNIX_EPOCH).map_err(io::Error::other)?.as_millis();
        let Link { id, loads, actions } = savedvars::global(&text, "WowCompanionLinkDB")
            .as_ref().and_then(link).filter(|s| s.loads + 1 < 1 << 53)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "invalid Link save"))?;
        Ok(Session { account: Some(Mailbox { account: account.clone(), id }), loads, began, game: None, actions })
    }
}

impl Session {
    pub(crate) fn saved(addons: &Path) -> io::Result<Session> {
        Stamp::observe(addons, |_| game::Identity::None).1
    }

    pub(crate) fn now(addons: &Path) -> io::Result<Session> {
        Stamp::observe(addons, game::identity).1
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

    /// What tells one session from the next: a reload changes the count, a
    /// relaunch (after a crash, the count unchanged) the game's start.
    pub(crate) fn key(&self) -> Key {
        Key { account: self.account.clone(), number: self.number(), game: self.game }
    }
}

// The watcher keeps a snapshot for new subscribers only. Every admission
// takes the same live observation as a Writer check, even before the first tick.
#[derive(Default)]
struct Feed {
    read: Option<Arc<dyn Fn() -> Option<Session> + Send + Sync>>,
    last: Option<Session>,
    subscribers: Vec<std::sync::mpsc::Sender<Session>>,
}

static FEED: Mutex<Feed> = Mutex::new(Feed { read: None, last: None, subscribers: Vec::new() });

fn feed() -> std::sync::MutexGuard<'static, Feed> {
    FEED.lock().unwrap_or_else(|p| p.into_inner())
}

pub(crate) fn current() -> Option<Session> {
    let read = feed().read.clone()?;
    read()
}

pub(crate) fn destination() -> Option<Key> {
    current().as_ref().map(Session::key)
}

#[cfg(test)]
pub(crate) fn before_watch<T>(last: Option<Session>, read: impl Fn() -> Option<Session> + Send + Sync + 'static, admit: impl FnOnce() -> T) -> T {
    static SERIAL: Mutex<()> = Mutex::new(());
    let _guard = SERIAL.lock().unwrap();
    *feed() = Feed { last, read: Some(Arc::new(read)), ..Feed::default() };
    let batch = admit();
    *feed() = Feed::default();
    batch
}

pub(crate) fn subscribe() -> std::sync::mpsc::Receiver<Session> {
    let (tell, told) = std::sync::mpsc::channel();
    let mut feed = feed();
    if let Some(now) = &feed.last { let _ = tell.send(now.clone()); }
    feed.subscribers.push(tell);
    told
}

pub(crate) const RETRY: std::time::Duration = std::time::Duration::from_millis(250);

fn poll(last: &mut Option<Stamp>, addons: &Path, latest: Option<game::Identity>,
        identity: impl FnMut(&Path) -> game::Identity, read: impl FnMut(&Path) -> io::Result<String>) -> Option<io::Result<Session>> {
    if last.as_ref().is_some_and(|s| !s.changed(addons, latest)) { return None }
    let (stamp, result) = Stamp::read(addons, identity, read);
    if result.as_ref().is_err_and(transient) { return None }
    *last = Some(stamp);
    Some(result)
}

pub(crate) fn watch(addons: &Path, changed: fn()) -> io::Result<()> {
    let live = addons.to_path_buf();
    feed().read = Some(Arc::new(move || Session::now(&live).ok()));
    let addons = addons.to_path_buf();
    thread::Builder::new().name("session".into()).spawn(move || {
        let mut last = None;
        loop {
            if let Some(result) = poll(&mut last, &addons, game::latest(), game::identity, savedvars::read) {
                let mut feed = feed();
                let observed = result.ok();
                if observed != feed.last {
                    if let Some(session) = &observed {
                        feed.subscribers.retain(|tell| tell.send(session.clone()).is_ok());
                    }
                    feed.last = observed;
                }
                drop(feed);
                changed();
            }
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
    fn changed_save_reads_with_live_identity_despite_stale_cached_client() {
        let root = env::temp_dir().join(format!("wc-stale-cache-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let addons = root.join("Interface/AddOns");
        let saves = root.join("WTF/Account/Test/SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let path = saves.join(format!("{LINK}.lua"));
        let single = game::Identity::Single { pid: 1, created: 42 };
        let t0 = SystemTime::UNIX_EPOCH + Duration::from_secs(1_700_000_000);
        for (i, stale) in [game::Identity::Multiple, game::Identity::Unknown].into_iter().enumerate() {
            let mut last = None;
            let mut walks = 0;
            save(&path, 7);
            fs::File::options().write(true).open(&path).unwrap()
                .set_modified(t0 + Duration::from_secs(i as u64 * 10)).unwrap();
            assert!(poll(&mut last, &addons, None, |_| { walks += 1; stale }, savedvars::read).unwrap().is_err());
            assert!(poll(&mut last, &addons, Some(stale), |_| { walks += 1; single }, savedvars::read).is_none());
            assert_eq!(walks, 1);

            // Second client closed and player reloaded, while cached `latest` is still stale.
            save(&path, 8);
            fs::File::options().write(true).open(&path).unwrap()
                .set_modified(t0 + Duration::from_secs(i as u64 * 10 + 1)).unwrap();
            let observed = poll(&mut last, &addons, Some(stale), |_| { walks += 1; single }, savedvars::read)
                .expect("changed save must wake reader")
                .expect("changed save must verify live identity instead of refusing from stale cache");
            assert_eq!((observed.number(), observed.game, walks), (9, Some(42), 2));
        }
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn stable_unknown_clients_do_not_trigger_discovery() {
        let addons = env::temp_dir().join(format!("wc-stable-{}/Interface/AddOns", std::process::id()));
        for identity in [game::Identity::None, game::Identity::Multiple, game::Identity::Unknown] {
            let mut last = None;
            let mut walks = 0;
            let mut tick = |latest| poll(&mut last, &addons, latest, |_| { walks += 1; identity }, savedvars::read);
            assert!(tick(None).is_some());
            assert!(tick(Some(identity)).is_none());
            assert_eq!(walks, 1);
        }
    }

    #[test]
    fn watcher_reads_once_per_change_including_a_stable_refusal() {
        let root = env::temp_dir().join(format!("wc-watch-{}", std::process::id()));
        let addons = root.join("Interface/AddOns");
        let saves = root.join("WTF/Account/Test/SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let path = saves.join(format!("{LINK}.lua"));
        let mut last = None;
        let mut reads = 0;
        let mut tick = |identity| poll(&mut last, &addons, Some(identity), |_| identity, |p| {
            reads += 1;
            savedvars::read(p)
        });
        let closed = game::Identity::None;
        save(&path, 7);
        assert_eq!(tick(closed).unwrap().unwrap().number(), 8);
        assert!(tick(closed).is_none());
        fs::write(&path, "WowCompanionLinkDB = {").unwrap();
        fs::File::options().write(true).open(&path).unwrap().set_modified(SystemTime::UNIX_EPOCH).unwrap();
        assert_eq!(tick(closed).unwrap().unwrap_err().kind(), io::ErrorKind::InvalidData);
        assert!(tick(closed).is_none());
        save(&path, 8);
        assert_eq!(tick(closed).unwrap().unwrap().number(), 9);
        assert!(tick(game::Identity::Multiple).unwrap().is_err());
        assert!(tick(game::Identity::Multiple).is_none());
        assert_eq!(tick(closed).unwrap().unwrap().number(), 9);
        assert_eq!(reads, 5);
        fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn admission_releases_the_feed_before_reading() {
        let unlocked = before_watch(None, || FEED.try_lock().ok().map(|_| Session {
            account: None, loads: 0, began: 0, game: None, actions: Default::default(),
        }), destination);
        assert!(unlocked.is_some());
    }

    #[test]
    #[cfg(windows)]
    fn a_held_link_save_retries_even_when_the_stamp_is_unchanged() {
        use std::os::windows::fs::OpenOptionsExt;
        let root = env::temp_dir().join(format!("wc-held-link-{}", std::process::id()));
        let addons = root.join("Interface/AddOns");
        let saves = root.join("WTF/Account/Test/SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let path = saves.join(format!("{LINK}.lua"));
        save(&path, 7);
        let mut held = Some(fs::File::options().write(true).share_mode(0).open(&path).unwrap());
        let mut walks = 0;
        let (_, result) = Stamp::read(&addons, |_| {
            walks += 1;
            game::Identity::None
        }, |p| {
            let text = savedvars::read(p);
            if held.take().is_some() { assert_eq!(text.as_ref().unwrap_err().raw_os_error(), Some(32)); }
            text
        });
        fs::remove_dir_all(root).unwrap();
        assert_eq!(result.unwrap().number(), 8);
        assert_eq!(walks, 1);
    }

    #[test]
    fn a_changed_save_restarts_a_read_but_stable_malformed_data_fails_once() {
        let root = env::temp_dir().join(format!("wc-mid-save-{}", std::process::id()));
        let addons = root.join("Interface/AddOns");
        let saves = root.join("WTF/Account/Test/SavedVariables");
        fs::create_dir_all(&saves).unwrap();
        let path = saves.join(format!("{LINK}.lua"));
        fs::write(&path, "WowCompanionLinkDB = {").unwrap();
        let mut reads = 0;
        let (_, result) = Stamp::read(&addons, |_| game::Identity::None, |p| {
            reads += 1;
            let partial = savedvars::read(p)?;
            if reads == 1 {
                save(p, 7);
                fs::File::options().write(true).open(p)?.set_modified(SystemTime::UNIX_EPOCH)?;
            }
            Ok(partial)
        });
        assert_eq!((result.unwrap().number(), reads), (8, 2));
        let (_, result) = Stamp::read(&addons, |_| game::Identity::None, |_| {
            reads += 1;
            Ok("WowCompanionLinkDB = {".into())
        });
        assert_eq!((result.unwrap_err().kind(), reads), (io::ErrorKind::InvalidData, 3));
        fs::remove_dir_all(root).unwrap();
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
            assert!(Session::saved(&addons).is_err());
        }
        save(&link, 7);
        let first = Session::saved(&addons).unwrap();
        assert_eq!(first.number(), 8);
        // another addon's save landing first is no new session (2026-11-12: read
        // from Core's save, sends started over a set early)
        fs::File::options().write(true).open(&core).unwrap().set_modified(SystemTime::now() + Duration::from_secs(5)).unwrap();
        assert_eq!(Session::saved(&addons).unwrap().key(), first.key());
        fs::write(&link, r#"WowCompanionLinkDB = {["mailOwner"]="Player-test",["loads"]=8,["actionReceipts"]={["main"]={["1"]=true}}}"#).unwrap();
        let next = Session::saved(&addons).unwrap();
        assert!(next.actions.contains(&("main".into(), 1)));
        assert_ne!(next.key(), first.key());
        assert_eq!(next.number(), 9);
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
            assert!(Session::saved(&addons).is_err(), "two accounts are ambiguous at any save time");
        }
        fs::remove_file(link).unwrap();
        let first = Session::saved(&addons).unwrap();
        let account = &first.account.as_ref().unwrap().account;
        for addon in [crate::context::AGENT, "Harvest", "WowCompanion_Market"] {
            assert_eq!(account.save(addon).unwrap(), Some(a.join(format!("{addon}.lua"))));
        }
        fs::remove_file(a.join("Harvest.lua")).unwrap();
        assert!(account.save("Harvest").unwrap().is_none());
        fs::remove_dir_all(root).unwrap();
    }
}
