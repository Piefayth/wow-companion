//! Strip.lua frames facts and queued messages identically. Their nonoverlapping
//! regions can be sampled independently in the same capture.

use std::{fs, io, path::{Path, PathBuf}, thread, time::{Duration, Instant, SystemTime, UNIX_EPOCH}};
use crate::{cells::{CELL, COLS, FACT_CELLS, FULL_HEIGHT, MAGIC_A, MAGIC_B, Shot}, channel, message::Msg, session::Fact};
use wow_companion_settings::platform;

fn number(cell: [u8; 3]) -> usize {
    (cell[0] as usize) << 16 | (cell[1] as usize) << 8 | cell[2] as usize
}

/// The payload a capture holds, or why there is none.
pub(crate) fn decode(shot: &Shot) -> Result<Vec<u8>, String> {
    frame(shot, FACT_CELLS, COLS * FULL_HEIGHT / CELL)
}

fn frame(shot: &Shot, start: usize, end: usize) -> Result<Vec<u8>, String> {
    let (a, b) = (shot.cell(start)?, shot.cell(start+1)?);
    if a != MAGIC_A || b != MAGIC_B {
        return Err(format!("no strip on screen (corner reads {a:?} {b:?})"));
    }
    let n = number(shot.cell(start+2)?);
    let want = (number(shot.cell(start+3)?), number(shot.cell(start+4)?));
    if n > crate::cells::payload(end - start) { return Err("frame exceeds its region".into()) }
    let mut out = Vec::with_capacity(n + 2);
    for k in 0..n.div_ceil(3) {
        out.extend_from_slice(&shot.cell(start + crate::cells::HEADER + k)?);
    }
    out.truncate(n);
    let (mut sum, mut sums) = (0usize, 0usize);
    for byte in &out {
        sum = (sum + *byte as usize) % 16_777_216;
        sums = (sums + sum) % 16_777_216;
    }
    if (sum, sums) != want {
        return Err(format!("checksum mismatch: {n} bytes read, sums ({sum}, {sums}) vs ({}, {})", want.0, want.1));
    }
    Ok(out)
}

/// The corner, `height` pixels tall and one strip (1024 px) wide, in real
/// pixels and the game's colours whatever the display's scaling and mode
/// (src/duplication.rs).
pub(crate) fn capture(height: usize) -> io::Result<Shot> {
    #[cfg(windows)]
    return crate::duplication::grab(height);
    #[cfg(not(windows))]
    Err(io::Error::other("the data strip is read on Windows only"))
}

/// Up to three looks a moment apart: a strip just drawn may not be painted yet.
pub(crate) fn read() -> Result<Vec<u8>, String> {
    let mut why = String::from("nothing seen");
    for _ in 0..3 {
        match capture(FULL_HEIGHT).map_err(|err| err.to_string()).and_then(|shot| decode(&shot)) {
            Ok(payload) => return Ok(payload),
            Err(err) => why = err,
        }
        thread::sleep(Duration::from_millis(400));
    }
    Err(why)
}

/// What a read's strip opens with: `WCREQ <id>`, a newline, then its text.
fn request_prefix(id: &str) -> String {
    format!("WCREQ {id}\n")
}

/// The id and text of a read's strip, if `payload` is one.
fn read_in(payload: &[u8]) -> Option<(&str, &[u8])> {
    let rest = payload.strip_prefix(b"WCREQ ")?;
    let end = rest.iter().position(|&byte| byte == b'\n')?;
    Some((std::str::from_utf8(&rest[..end]).ok()?, &rest[end + 1..]))
}

/// Every presentation changes the frame. Its receipt and ledger claim
/// keep the same nonce across retries.
fn command_in(payload: &str) -> Option<(&str, &str)> {
    let (nonce, rest) = payload.strip_prefix("WCCMD ")?.split_once(' ')?;
    let (attempt, body) = rest.split_once(' ')?;
    (fileable(nonce) && attempt.parse::<u64>().ok()? > 0).then_some((nonce, body))
}

/// Where the companion files each read's text as `<id>`, beside its waiter's
/// mark `<id>.wait`.
fn reads_dir() -> io::Result<PathBuf> {
    let dir = wow_companion_settings::made_dir()?.join("strip-reads");
    fs::create_dir_all(&dir)?;
    Ok(dir)
}

/// An id names a file: one word of letters, digits, `_`, `-` and `.`.
fn fileable(id: &str) -> bool {
    !id.is_empty() && !id.starts_with('.') && id.bytes().all(|byte| byte.is_ascii_alphanumeric() || b"_-.".contains(&byte))
}

/// This process as a waiter's mark names it: its id and when it started (a later
/// process given the same id is not it).
fn this_process() -> String {
    let pid = std::process::id();
    let started = platform::Process::open(pid).map(|process| process.started()).unwrap_or_default();
    format!("{pid} {started}")
}

/// Whether the process a mark names still runs.
fn alive(mark: &str) -> bool {
    let mut words = mark.split_whitespace().map(str::parse::<u64>);
    let (Some(Ok(pid)), Some(Ok(started))) = (words.next(), words.next()) else { return false };
    u32::try_from(pid)
        .ok()
        .and_then(platform::Process::open)
        .is_some_and(|process| process.started() == started && process.running())
}

/// The one waiter for read `id`, registered before the Lua that draws it is sent:
/// its mark `<id>.wait` names its process, and only a read whose waiter is
/// registered and alive is filed (`file_read`). Dropped, it takes its mark and
/// any text with it.
pub(crate) struct Waiter {
    dir: PathBuf,
    id: String,
}

impl Waiter {
    pub(crate) fn register(dir: &Path, id: &str) -> io::Result<Waiter> {
        if !fileable(id) {
            return Err(io::Error::other(format!("a read's id that cannot name a file: {id:?}")));
        }
        let mark = dir.join(format!("{id}.wait"));
        loop {
            match fs::OpenOptions::new().write(true).create_new(true).open(&mark) {
                Ok(mut file) => {
                    use std::io::Write;
                    file.write_all(this_process().as_bytes())?;
                    break;
                }
                Err(err) if err.kind() == io::ErrorKind::AlreadyExists => {
                    let owner = fs::read_to_string(&mark).unwrap_or_default();
                    if alive(&owner) {
                        return Err(io::Error::other(format!(
                            "read {id} already has a waiter (process {}): every read needs an id of its own",
                            owner.split_whitespace().next().unwrap_or("?")
                        )));
                    }
                    // a dead waiter's mark (or one still being written): one taker moves it aside
                    let aside = dir.join(format!("{id}.wait.{}", std::process::id()));
                    if fs::rename(&mark, &aside).is_ok() {
                        let _ = fs::remove_file(&aside);
                    }
                }
                Err(err) => return Err(err),
            }
        }
        // a text left for an earlier waiter of this id is not this one's
        let _ = fs::remove_file(dir.join(id));
        Ok(Waiter { dir: dir.to_path_buf(), id: id.to_string() })
    }

    /// Wait up to `seconds` for the read's text.
    pub(crate) fn wait(&self, seconds: f64) -> Result<Vec<u8>, String> {
        let file = self.dir.join(&self.id);
        let end = Instant::now() + Duration::from_secs_f64(seconds.max(0.0));
        loop {
            if let Ok(text) = fs::read(&file) {
                let _ = fs::remove_file(&file);
                return Ok(text);
            }
            if Instant::now() >= end {
                return Err("nothing arrived".into());
            }
            thread::sleep(Duration::from_millis(100));
        }
    }
}

impl Drop for Waiter {
    fn drop(&mut self) {
        let _ = fs::remove_file(self.dir.join(format!("{}.wait", self.id)));
        let _ = fs::remove_file(self.dir.join(&self.id));
    }
}

/// File read `id`'s text for its waiter (written beside and renamed, so a waiter
/// never sees half of it): true when filed. A read nobody waits for is not filed,
/// so a later waiter given the same id never gets it; one whose waiter left while
/// it was written is taken back.
fn file_read(dir: &Path, id: &str, text: &[u8]) -> io::Result<bool> {
    if !fileable(id) {
        return Err(io::Error::other(format!("a read's id that cannot name a file: {id:?}")));
    }
    let mark = dir.join(format!("{id}.wait"));
    if !fs::read_to_string(&mark).is_ok_and(|owner| alive(&owner)) {
        return Ok(false);
    }
    let (part, file) = (dir.join(format!("{id}.part")), dir.join(id));
    fs::write(&part, text)?;
    fs::rename(&part, &file)?;
    if !mark.exists() {
        let _ = fs::remove_file(&file);
        return Ok(false);
    }
    Ok(true)
}

/// `lua`, with `WowCompanion_Strip` bound to a stand-in whose Send opens every
/// text with read `id`'s prefix. The binding is a local, so it holds for code
/// the Lua leaves to run later (a timer, a callback) as much as for its first
/// run, and the global is never changed, so no one else's Send is tagged.
fn tagged(lua: &str, id: &str) -> String {
    let prefix = request_prefix(id).replace('\n', "\\n");
    format!(
        "local __wcreq_strip = WowCompanion_Strip\n\
         if not (__wcreq_strip and __wcreq_strip.Send) then error(\"the data strip is not loaded (WowCompanion_Link)\", 0) end\n\
         local WowCompanion_Strip = setmetatable({{ Send = function(text, seconds) return __wcreq_strip.Send(\"{prefix}\" .. tostring(text or \"\"), seconds) end }}, {{ __index = __wcreq_strip }})\n\
         return (function(...)\n{lua}\nend)(...)"
    )
}

/// Watch for read `id`, then write its text (or "STRIP FAILED: why") to `out`;
/// with `then` the named conversation is asked to carry
/// on once the result is in: the agent reminds itself.
pub(crate) fn watch_to_file(id: &str, seconds: f64, out: &Path, then: Option<&str>) -> io::Result<bool> {
    let result = if crate::lifecycle::running() {
        Waiter::register(&reads_dir()?, id)?.wait(seconds)
    } else {
        Err("the companion is not running, and it is what reads the strip".into())
    };
    match &result {
        Ok(payload) => fs::write(out, payload)?,
        Err(why) => fs::write(out, format!("STRIP FAILED: {why}"))?,
    }
    if let Some(slot) = then {
        follow_up(slot, out, result.is_ok())?;
    }
    Ok(result.is_ok())
}

/// A typed request into `slot`'s conversation (`tell`).
fn follow_up(slot: &str, out: &Path, arrived: bool) -> io::Result<()> {
    let text = format!(
        "the data strip you started has {}, in {}. Read it and finish what was asked.",
        if arrived { "arrived" } else { "failed" },
        out.display()
    );
    crate::typed::tell(crate::jobs::Sender::Companion, slot, &text)
}

/// The Lua that has the game draw its recent chat and the profession links it
/// caught (LinkCatcher's `WCChatText`), for 6 s, for an agent's `strip --chat`.
const CHAT_LUA: &str = "if not WCChatText then error(\"the chat reader is not loaded (WowCompanion_Agent)\", 0) end\n\
                        WowCompanion_Strip.Send(WCChatText(), 6)";
/// How long a chat read watches: its strip shows for 6 s.
const CHAT_SECONDS: f64 = 8.0;

pub(crate) fn send(code: String, owner: Option<(u64,u32)>) -> io::Result<Vec<u8>> {
    ask(Ask::Lua(code, owner), 10.0)
}

/// The game's auction reads go one at a
/// time, each answered or ended within its 5 s (more for a deep ladder's
/// batches), after waiting at most 10 s for the house to take any.
pub(crate) fn look(items: Vec<u32>) -> io::Result<Vec<u8>> {
    let seconds = 15.0 + 10.0 * items.len() as f64;
    ask(Ask::Look(items), seconds)
}

/// What an ask puts through the channel: Lua that draws a strip (`strip --send`,
/// `--chat`), items for Market's own reads of the auction house (`strip --look`:
/// its `look` message, so the house's query is sent by the addon's file, never by
/// agent code, whose queries the house left unanswered, holding its throttle until
/// the game was quit, 2026-12-05), or addon files run again as the addons' own
/// code (`dev-load`: each its path under AddOns and its text).
#[derive(Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Ask {
    Lua(String, Option<(u64, u32)>),
    Look(Vec<u32>),
    Edit { previous: String, build: String, action: Edit, files: Vec<(String, String, String)> },
    Lease { owner: String, release: bool },
}

#[derive(Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Edit {
    Preview { id: String, seconds: u32 },
    Load(String),
    Restore(String),
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Request {
    slot: String,
    launch: Option<(u64, u32)>,
    expires: SystemTime,
    seconds: f64,
    what: Ask,
}

impl Ask {
    pub(crate) fn message(&self, slot: &str, id: &str, due: u64) -> crate::message::Msg {
        let msg = match self {
            Ask::Lua(lua, owner) => {
                let mut msg = crate::message::Msg::new("lua");
                if !slot.is_empty() {
                    msg = msg.text("slot", slot);
                }
                if let Some((lead, attempt)) = owner {
                    msg = msg.launch(*lead, *attempt).int("due", due);
                }
                msg.text("code", &tagged(lua, id))
            }
            Ask::Look(items) => crate::message::Msg::new("look")
                .ints("items", items.iter().map(|&item| i128::from(item)).collect())
                .text("key", id),
            Ask::Lease { owner, release } => crate::message::Msg::new("dev_load").text("owner", owner)
                .flag("release", *release).text("key", id).int("due", due),
            Ask::Edit { previous, build, files, action } => {
                let msg = Msg::new("dev_load").text("previous", previous).text("build", build);
                let msg = match action {
                    Edit::Preview { id, seconds } => msg.text("preview", id).int("lease", *seconds),
                    Edit::Load(holder) => msg.text("holder", holder).text("preview", id),
                    Edit::Restore(holder) => msg.text("holder", holder).flag("restore", true),
                };
                let changes = files.iter().map(|(path, text, back)| crate::message::Msg::table()
                    .text("path", path).text("text", text).text("installed", back)).collect();
                msg.list("changes", changes).text("key", id).int("due", due)
            }
        };
        msg.answered_under(id)
    }
}

/// `strip --send <lua> [seconds]`, `strip --chat` and `strip --look`, from any
/// process: the running companion puts the ask through its own channel (a second
/// process sending would race it) and reads the strip it draws. Returns the strip's
/// text, or exactly why not. An agent's ask names its conversation (the
/// companion gives each agent `WOW_COMPANION_SLOT`), so what the game says about
/// the run lands in that conversation, not the one in view.
pub(crate) fn ask(what: Ask, seconds: f64) -> io::Result<Vec<u8>> {
    if !crate::lifecycle::serves_here() {
        return Err(io::Error::other(if crate::game::running() { "Companion is not running" } else { "Game is not running" }));
    }
    let slot = std::env::var(wow_companion_settings::AGENT_SLOT);
    let launch = match &what {
        Ask::Lua(_, launch) => *launch,
        Ask::Edit { .. } | Ask::Lease { .. } if slot.is_ok() || std::env::var_os(crate::turn::draft::LAUNCH).is_some() => {
            let (_, _, lead, attempt) = crate::turn::live_turn()?;
            Some((lead, attempt))
        }
        _ => None,
    };
    let timeout = Duration::try_from_secs_f64(seconds + 60.0).map_err(io::Error::other)?;
    let deadline = Instant::now().checked_add(timeout).ok_or_else(|| io::Error::other("invalid strip deadline"))?;
    let expires = SystemTime::now().checked_add(timeout).ok_or_else(|| io::Error::other("invalid strip deadline"))?;
    let request = Request { slot: slot.unwrap_or_default(), launch, expires, seconds, what };
    let dir = crate::typed::submit(&wow_companion_settings::made_dir()?.join("strip-asks"), &serde_json::to_string(&request)?)?;
    loop {
        let expired = Instant::now() >= deadline;
        // Cancellation and completion compete for the same file. If neither
        // ask nor taken remains, the worker has already published the result.
        if expired {
            for state in ["ask", "taken"] {
                match fs::remove_file(dir.join(state)) {
                    Ok(()) => {
                        fs::remove_dir(&dir)?;
                        return Err(io::Error::new(io::ErrorKind::TimedOut, "Timed out waiting for game"));
                    }
                    Err(err) if err.kind() == io::ErrorKind::NotFound => {}
                    Err(err) => return Err(err),
                }
            }
        }
        for state in ["out", "err"] {
            let path = dir.join(state);
            if path.try_exists()? {
                let bytes = fs::read(&path)?;
                fs::remove_file(path)?;
                fs::remove_dir(dir)?;
                if state == "out" { return Ok(bytes) }
                return Err(io::Error::other(String::from_utf8(bytes).map_err(io::Error::other)?));
            }
        }
        if expired { return Err(io::Error::other("strip request missing at deadline")); }
        thread::sleep(Duration::from_millis(100));
    }
}

/// Never reissue a claimed Lua action. Its predecessor may already have sent it.
fn answer(taken: &Path, claim: crate::typed::Claim, run: impl FnOnce(&str) -> Result<Vec<u8>, String>) -> io::Result<()> {
    use std::io::Write;
    let result = if claim == crate::typed::Claim::New {
        fs::read_to_string(taken).map_err(|err| err.to_string()).and_then(|text| run(&text))
    } else {
        Err("companion stopped during this strip request, outcome unknown".into())
    };
    let (state, bytes) = match result {
        Ok(bytes) => ("out", bytes),
        Err(why) => ("err", why.into_bytes()),
    };
    // Never create a new file here. A timeout may have withdrawn this one.
    let publish = || {
        fs::OpenOptions::new().write(true).truncate(true).open(taken)?.write_all(&bytes)?;
        fs::rename(taken, taken.with_file_name(state))
    };
    match publish() {
        Err(err) if err.kind() == io::ErrorKind::NotFound => Ok(()),
        result => result,
    }
}

pub(crate) fn serve_asks() -> io::Result<()> {
    let root = wow_companion_settings::made_dir()?.join("strip-asks");
    thread::Builder::new().name("strip asks".into()).spawn(move || loop {
        if let Err(err) = crate::typed::drain(&root, |taken, claim| {
            answer(taken, claim, |text| {
                serve_one(serde_json::from_str(text).map_err(|e| format!("invalid strip request: {e}"))?)
            })
        }) {
            eprintln!("strip ask: {err}");
        }
        thread::sleep(Duration::from_millis(200));
    })?;
    Ok(())
}

#[cfg(test)]
#[test]
fn takeover_never_replays_claimed_strip_actions_or_recreates_cancelled_answers() {
    let root = std::env::temp_dir().join(format!("wc-ask-{}", std::process::id()));
    let dir = crate::typed::submit(&root, "action").unwrap();
    let taken = dir.join("taken");
    fs::rename(dir.join("ask"), &taken).unwrap();
    crate::typed::drain(&root, |path, claim| answer(path, claim, |_| unreachable!())).unwrap();
    assert!(fs::read_to_string(dir.join("err")).unwrap().contains("outcome unknown"));
    fs::write(&taken, "action").unwrap();
    answer(&taken, crate::typed::Claim::New, |_| { fs::remove_file(&taken).unwrap(); Ok(vec![1]) }).unwrap();
    assert!(!dir.join("out").exists());
    fs::remove_dir_all(root).unwrap();
}

fn serve_one(Request { slot, launch, expires, seconds, what }: Request) -> Result<Vec<u8>, String> {
    if !crate::game::running() {
        return Err("Game is not running".into());
    }
    // a fresh id per read; the serving thread takes one ask at a time
    let id = SystemTime::now().duration_since(UNIX_EPOCH).map(|at| at.as_nanos()).unwrap_or_default().to_string();
    let waiter = reads_dir().and_then(|dir| Waiter::register(&dir, &id)).map_err(|err| err.to_string())?;
    if launch.is_some() && crate::ledger::leader(&slot) != launch {
        return Err("This launch is no longer running".into());
    }
    let now = SystemTime::now();
    let end = now.checked_add(Duration::try_from_secs_f64(seconds).map_err(|e| e.to_string())?)
        .ok_or("invalid strip timeout")?.min(expires);
    let seconds = end.duration_since(now).map_err(|_| "strip request expired")?.as_secs_f64();
    let due = end.duration_since(UNIX_EPOCH).map_err(|e| e.to_string())?.as_secs();
    let mut msg = what.message(&slot, &id, due);
    if let Some((lead, attempt)) = launch && msg.kind() == Some("dev_load") {
        msg = msg.text("slot", &slot).launch(lead, attempt);
    }
    channel::send(&msg);
    waiter.wait(seconds).map_err(|why| match msg.kind() {
        Some("dev_load") => format!("no answer in {seconds:.0} s ({why}): WowCompanion_Link answers it from a load that has it (a reload since its install); past that moment the game runs none of it"),
        _ => "Timed out waiting for game".into(),
    })
}

/// Check permission when admitting the message to the journal.
pub(crate) fn authorized(msg: &Msg) -> bool {
    if msg.kind() != Some("dev_load") { return true }
    let Some(slot) = msg.slot() else { return true }; // developer terminal
    let current = crate::ledger::leader(slot).is_some_and(|(lead, attempt)|
        msg.int_of("lead") == Some(lead.into()) && msg.int_of("attempt") == Some(attempt.into()));
    if current && wow_companion_settings::Settings::read().is_ok_and(|file| crate::settings_page::dev_load(&file, slot)) {
        return true;
    }
    if let Some(id) = msg.answer() && let Ok(dir) = reads_dir() {
        let _ = file_read(&dir, id, b"BUSY launch ended or live edits disabled");
    }
    false
}

/// A command is decoded first. A request gets a positive read only after the
/// ledger returns its job. On rejection the strip times out with the draft intact.
fn command_receipt(text: &str, command: &mut impl FnMut(&str, &str) -> io::Result<Option<u64>>) -> Option<Msg> {
    let (nonce, body) = command_in(text)?;
    crate::audit::note("cmd", "", text);
    // A fresh font snapshot is its own receipt. Never spend Mail on it.
    if body == "stream" {
        crate::stream::snapshot();
        return None;
    }
    Some(match command(nonce, &body.replace('\n', " ")) {
        Ok(Some(job)) => crate::message::read(nonce).flag("accepted", true).int("job", job),
        Ok(None) => crate::message::read(nonce),
        Err(err) => Msg::new("notice").text("rejected", nonce).text("text", &format!("Command not accepted: {err}. Try again.")),
    })
}

fn fact(bytes: &[u8]) -> Option<Fact> {
    let text = std::str::from_utf8(bytes).ok()?;
    let mut fields = text.split(' ');
    match (fields.next()?, fields.next()?, fields.next()?, fields.next()?, fields.next()) {
        ("read", owner, session, count, None) => Some(Fact {
            owner: owner.into(), session: session.parse().ok()?,
            count: if count == "?" { None } else { Some(count.parse().ok()?) },
        }),
        _ => None,
    }
}

/// Only validated frames replace observations. Occlusion cannot retire a
/// fact, acknowledge a receipt or change the delivery destination.
pub(crate) fn serve(mut command: impl FnMut(&str, &str) -> io::Result<Option<u64>>) -> ! {
    let mut seen = None;
    let mut current = None;
    loop {
        if let Ok(look) = capture(CELL) {
            // An unsaved relaunch can display identical proof bytes.
            if look.marked(0) && let Ok(bytes) = frame(&look, 0, FACT_CELLS) {
                let sample = (crate::game::started(), bytes);
                if current.as_ref() != Some(&sample) && let Some(value) = fact(&sample.1) {
                    channel::observe(value);
                    current = Some(sample);
                }
            }
            if look.magic_shows() && let Ok(shot) = capture(FULL_HEIGHT)
                && let Ok(payload) = decode(&shot) && seen.as_ref() != Some(&payload)
            {
                if let Some((id, text)) = read_in(&payload) {
                    match reads_dir().and_then(|dir| file_read(&dir, id, text)) {
                        Ok(true) => {}
                        Ok(false) => println!("strip read {id}: nobody waits for it"),
                        Err(err) => eprintln!("strip read {id}: {err}"),
                    }
                    channel::send(&crate::message::read(id));
                } else if let Ok(text) = std::str::from_utf8(&payload)
                    && let Some(receipt) = command_receipt(text, &mut command)
                {
                    channel::send(&receipt);
                }
                seen = Some(payload);
            }
        }
        thread::sleep(Duration::from_millis(100));
    }
}

fn print(payload: &[u8]) -> io::Result<()> {
    use std::io::Write;
    let mut stdout = io::stdout();
    stdout.write_all(payload)?;
    stdout.write_all(b"\n")
}

pub(crate) fn send_lua(lua: String, seconds: f64) -> io::Result<Vec<u8>> {
    if std::env::var_os("WC_MARKET_AS_OF").is_some() {
        return Err(io::Error::other("strip: a replay is an earlier moment, not the game now"));
    }
    ask(Ask::Lua(lua, None), seconds)
}

/// `wow-companion strip`: print what the strip shows now (or why not, exit 1).
/// `wow-companion strip --chat`: the game's recent chat and caught links, now.
/// `wow-companion strip --send <lua> [seconds]`: run Lua that draws a strip
/// (through the running companion's channel) and print what it drew.
/// `wow-companion strip --look <item ID> ...`: Market's own reads of the auction
/// house for those items, then what its reads hold of each (WC.Trade.LiveText).
/// `wow-companion strip --watch <seconds> <out file> <id> [--then <conversation>]`:
/// the agents' detached reader (src/agent.rs, "Reading the game live"), for the
/// strip the agent's own `lua` step draws opening with `WCREQ <id>` and a newline.
pub(crate) fn command(args: &[String]) -> io::Result<()> {
    // a replay (WC_MARKET_AS_OF: the scans as of an earlier moment) is not the game now
    if std::env::var_os("WC_MARKET_AS_OF").is_some() {
        return Err(io::Error::other("strip: a replay is an earlier moment, not the game now"));
    }
    match args {
        [] => match read() {
            Ok(payload) => print(&payload),
            Err(why) => Err(io::Error::other(format!("strip: {why}"))),
        },
        [flag] if flag == "--chat" => print(&ask(Ask::Lua(CHAT_LUA.into(), None), CHAT_SECONDS)?),
        [flag, lua] if flag == "--send" => print(&send(lua.clone(), None)?),
        [flag, lua, seconds] if flag == "--send" => {
            let seconds: f64 = seconds.parse().map_err(|_| io::Error::other("--send <lua> [seconds]"))?;
            print(&ask(Ask::Lua(lua.clone(), None), seconds)?)
        }
        [flag, items @ ..] if flag == "--look" && !items.is_empty() => {
            let items: Vec<u32> = items
                .iter()
                .map(|item| item.parse().map_err(|_| io::Error::other(format!("--look wants item IDs, not {item:?}"))))
                .collect::<io::Result<_>>()?;
            print(&look(items)?)
        }
        [flag, seconds, out, id, rest @ ..] if flag == "--watch" => {
            let seconds: f64 = seconds.parse().map_err(|_| io::Error::other("--watch wants seconds, then the out file, then the read's id"))?;
            if id.is_empty() || id.starts_with("--") || id.contains(char::is_whitespace) {
                return Err(io::Error::other("--watch wants the read's id after the out file: one word, the one the Lua's strip opens with"));
            }
            let then = match rest {
                [] => None,
                [flag, slot] if flag == "--then" => Some(slot.as_str()),
                _ => return Err(io::Error::other("after the read's id only --then <conversation>")),
            };
            if watch_to_file(id, seconds, Path::new(out), then)? {
                Ok(())
            } else {
                crate::logfile::exit(1)
            }
        }
        _ => Err(io::Error::other(
            "strip [--chat | --look <item ID> ... | --send <lua> [seconds] | --watch <seconds> <out file> <id> [--then <conversation>]]",
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The cells Strip.lua draws for `text`, in order: the magic, the length, the
    /// two sums, the bytes three to a cell, and the last row's unused cells black.
    fn cells_for(text: &[u8]) -> Vec<[u8; 3]> {
        let (mut a, mut b) = (0u32, 0u32);
        for byte in text {
            a = (a + *byte as u32) % 16_777_216;
            b = (b + a) % 16_777_216;
        }
        let triple = |v: u32| [(v >> 16) as u8, (v >> 8) as u8, v as u8];
        let mut cells = vec![[0; 3]; FACT_CELLS];
        cells.extend([MAGIC_A, MAGIC_B, triple(text.len() as u32), triple(a), triple(b)]);
        for chunk in text.chunks(3) {
            let mut cell = [0u8; 3];
            cell[..chunk.len()].copy_from_slice(chunk);
            cells.push(cell);
        }
        let rows = cells.len().div_ceil(COLS);
        cells.resize(rows * COLS, [0, 0, 0]);
        cells
    }

    /// A capture holding what Strip.lua draws for `text`: its cells as 4x4
    /// blocks from the bottom-left of a 1024-wide shot, unused cells of the last
    /// row black, the rest of the shot `background`.
    fn drawn(text: &[u8], height: usize, background: [u8; 3]) -> Shot {
        let width = CELL * COLS;
        let mut pixels = Vec::with_capacity(width * height * 4);
        for _ in 0..width * height {
            pixels.extend_from_slice(&[background[2], background[1], background[0], 255]);
        }
        let mut shot = Shot { width, height, pixels };
        for (i, cell) in cells_for(text).iter().enumerate() {
            let (col, row) = (i % COLS, i / COLS);
            for dy in 0..CELL {
                for dx in 0..CELL {
                    let x = col * CELL + dx;
                    let y = height - 1 - (row * CELL + dy);
                    let at = (y * width + x) * 4;
                    shot.pixels[at..at + 3].copy_from_slice(&[cell[2], cell[1], cell[0]]);
                }
            }
        }
        shot
    }

    #[test]
    fn command_and_fact_survive_damage_to_the_other_frame() {
        let command = b"WCCMD 17943 2 ask l2 hello";
        let cursor = b"read Player-1 9007199254740991 510";
        let mut shot = drawn(command, CELL, [0; 3]);
        let source = drawn(cursor, CELL, [0; 3]);
        let span = FACT_CELLS * CELL * 4;
        for (row, src) in shot.pixels.chunks_mut(COLS * CELL * 4).zip(source.pixels.chunks(COLS * CELL * 4)) {
            row[..span].copy_from_slice(&src[span..2*span]);
        }
        let read = |s: &Shot| fact(&frame(s, 0, FACT_CELLS).ok()?);
        let expected = Some(Fact { owner: "Player-1".into(), session: (1 << 53) - 1, count: Some(510) });
        assert_eq!(read(&shot), expected);
        assert_eq!(decode(&shot).unwrap(), command);
        let pixel = ((CELL - 1 - CELL/2) * COLS * CELL + 5 * CELL + CELL/2)*4;
        shot.pixels[pixel] ^= 1;
        assert_eq!(read(&shot), None);
        assert_eq!(decode(&shot).unwrap(), command);
        shot.pixels[pixel] ^= 1;
        shot.pixels[pixel + span] ^= 1;
        assert_eq!(read(&shot), expected);
        assert!(decode(&shot).is_err());
    }

    #[test]
    fn decoding_a_command_cannot_acknowledge_an_unaccepted_request() {
        let bytes = decode(&drawn(b"WCCMD 17943 1 ask l2 hello", FULL_HEIGHT, [0; 3])).unwrap();
        let text = std::str::from_utf8(&bytes).unwrap();
        assert_eq!(command_in(text), Some(("17943", "ask l2 hello")));
        let rejected = command_receipt(text, &mut |_, _| Err(io::Error::other("disk full"))).unwrap();
        assert!(crate::message::read_of(&rejected).is_none());
        assert!(rejected.lua().contains("disk full"));
        let accepted = command_receipt(text, &mut |_, _| Ok(Some(42))).unwrap();
        assert_eq!(crate::message::read_of(&accepted), Some("17943"));
        assert!(accepted.has("accepted"));
        assert_eq!(accepted.int_of("job"), Some(42));
        assert!(command_receipt("WCCMD 2 1 stream", &mut |_, _| unreachable!()).is_none());
        let transport = command_receipt("WCCMD 1 1 set speech none", &mut |_, _| Ok(None)).unwrap();
        assert!(!transport.has("accepted"));
    }

    #[test]
    fn a_short_payload_is_read_back() {
        let shot = drawn(b"hello, chat", FULL_HEIGHT, [20, 30, 40]);
        assert_eq!(decode(&shot).unwrap(), b"hello, chat");
        assert!(shot.magic_shows());
    }

    #[test]
    fn a_payload_over_several_rows_is_read_back() {
        // 7.8 KB, as measured in game: 2,600 cells, eleven rows
        let text: Vec<u8> = (0..7800u32).map(|i| (i * 7 + i / 255) as u8).collect();
        assert_eq!(decode(&drawn(&text, FULL_HEIGHT, [0, 0, 0])).unwrap(), text);
        // lengths that leave 1 and 2 bytes of padding in the last cell
        for len in [1usize, 2, 4, 5, 767, 768] {
            let text: Vec<u8> = (0..len).map(|i| (i % 251) as u8 + 1).collect();
            assert_eq!(decode(&drawn(&text, FULL_HEIGHT, [9, 9, 9])).unwrap(), text, "length {len}");
        }
    }

    #[test]
    fn a_damaged_strip_fails_its_checksum() {
        let mut shot = drawn(b"WCCMD 123 1 stop l1", FULL_HEIGHT, [0, 0, 0]);
        // one byte of cell 6 changed: the centre pixel is what is read
        let (x, y) = ((FACT_CELLS + 6) * CELL + CELL / 2, FULL_HEIGHT - 1 - CELL / 2);
        let at = (y * shot.width + x) * 4;
        shot.pixels[at] ^= 0x01;
        assert!(decode(&shot).unwrap_err().starts_with("checksum mismatch"));
    }

    #[test]
    fn no_strip_and_a_strip_taller_than_the_capture_say_why() {
        let empty = Shot { width: CELL * COLS, height: CELL, pixels: vec![0; CELL * COLS * CELL * 4] };
        assert!(decode(&empty).unwrap_err().starts_with("no strip on screen"));
        assert!(!empty.magic_shows());
        // a look at the bottom row sees the magic, but the bytes need a full read
        let text = vec![b'x'; 2000];
        let full = drawn(&text, FULL_HEIGHT, [0, 0, 0]);
        let bottom = Shot {
            width: full.width,
            height: CELL,
            pixels: full.pixels[(FULL_HEIGHT - CELL) * full.width * 4..].to_vec(),
        };
        assert!(bottom.magic_shows());
        assert_eq!(decode(&bottom).unwrap_err(), "strip taller than the capture");
    }

    #[test]
    fn a_strip_names_the_read_or_command_it_answers() {
        let drawn_for = |text: &[u8]| decode(&drawn(text, FULL_HEIGHT, [0, 0, 0])).unwrap();
        let read = drawn_for(b"WCREQ 1794383554457\n[General] hi\n[Trade] wts");
        assert_eq!(read_in(&read), Some(("1794383554457", &b"[General] hi\n[Trade] wts"[..])));
        // an agent's own id, and an empty answer, are reads too
        assert_eq!(read_in(b"WCREQ frostsabre1\n"), Some(("frostsabre1", &b""[..])));
        assert_eq!(read_in(b"WCREQ 9"), None);
        assert_eq!(read_in(b"[General] hi"), None);
        assert_eq!(command_in("WCCMD 17943 2 stop l1"), Some(("17943", "stop l1")));
        assert_eq!(command_in("WCCMDX"), None);
        assert_eq!(command_in("WCREQ 9\nx"), None);
        // the id names its file, and only a plain word can
        assert!(fileable("frostsabre1") && fileable("1794383554457") && fileable("buzz-spots_2.v1"));
        assert!(!fileable("") && !fileable("..") && !fileable("a/b") && !fileable("a\\b") && !fileable("a b"));
    }

    /// An ask crosses processes as a file and reaches the game as one message: a
    /// look is Market's `look` with its items and the read's key, never Lua (agent
    /// code's house queries held the house's throttle, 2026-12-05).
    #[test]
    fn an_ask_crosses_as_a_file_and_a_look_reaches_the_game_as_items() {
        for ask in [Ask::Lua("a\nb".into(), None), Ask::Look(vec![2672, 13760]), Ask::Look(vec![])] {
            assert_eq!(serde_json::from_slice::<Ask>(&serde_json::to_vec(&ask).unwrap()).unwrap(), ask);
        }
        assert!(serde_json::from_str::<Ask>(r#"{"Look":[2672,"bat"]}"#).is_err());
        let look = Ask::Look(vec![2672, 13760]).message("l2", "42", 10).lua();
        assert_eq!(look, "{ kind = \"look\", items = { 2672, 13760 }, key = \"42\" }");
        let lua = Ask::Lua("x()".into(), None).message("l2", "42", 10).lua();
        assert!(lua.contains("kind = \"lua\", slot = \"l2\", code = ") && lua.contains("WCREQ 42"), "{lua}");
        let owned = Ask::Lua("send(42)".into(), Some((42, 3)));
        let msg = owned.message("l1", "8", 10);
        assert_eq!((msg.int_of("lead"), msg.int_of("attempt")), (Some(42),Some(3)));
        assert!(crate::message::due(&msg).is_some());
        let edit = Ask::Edit { previous: "old".into(), build: "stamp".into(), action: Edit::Load("mine".into()),
            files: vec![("Core/Style.lua".into(), "changed".into(), "installed".into())] };
        let load = edit.message("", "42", 30);
        assert_eq!(load.kind(), Some("dev_load"));
        assert_eq!(load.int_of("due"), Some(30));
        assert!(load.has("holder") && load.has("changes") && load.has("previous"));
    }

    #[test]
    fn a_preview_keeps_its_lease_and_each_installed_copy_through_the_channel() {
        let ask = Ask::Edit { action: Edit::Preview { id: "next".into(), seconds: 120 }, previous: "old".into(), build: "stamp".into(),
            files: vec![("Core/Style.lua".into(), "changed".into(), "installed".into())] };
        let parsed: Ask = serde_json::from_slice(&serde_json::to_vec(&ask).unwrap()).unwrap();
        assert_eq!(parsed, ask);
        let msg = parsed.message("", "read", 30);
        assert_eq!(msg.kind(), Some("dev_load"));
        assert!(msg.has("changes") && !msg.has("files"), "an older Link must run nothing");
        assert!(msg.lua().contains(r#"previous = "old", build = "stamp", preview = "next", lease = 120, changes = { { path = "Core/Style.lua", text = "changed", installed = "installed" } }"#));
        for release in [false, true] {
            let lease = Ask::Lease { owner: "next".into(), release };
            let parsed: Ask = serde_json::from_slice(&serde_json::to_vec(&lease).unwrap()).unwrap();
            assert_eq!(parsed, lease);
            assert!(parsed.message("", "read", 30).lua().contains(&format!(r#"owner = "next", release = {release}"#)));
        }
    }

    #[test]
    fn a_reads_lua_sees_a_strip_that_tags_its_sends_and_the_global_is_untouched() {
        let lua = "C_Timer.After(1, function() WowCompanion_Strip.Send(\"later\", 8) end)";
        let wrapped = tagged(lua, "42");
        // the read's Lua runs unchanged inside, below a local of the global's name
        // whose Send opens with the id: closures it leaves behind keep that local
        let (before, after) = wrapped.split_once(&format!("\n{lua}\n")).expect("the Lua inside, on its own lines");
        let binding = before.lines().find(|line| line.starts_with("local WowCompanion_Strip = ")).expect("the stand-in");
        assert!(binding.contains("__wcreq_strip.Send(\"WCREQ 42\\n\" .. tostring(text or \"\"), seconds)"), "{binding}");
        assert!(binding.contains("__index = __wcreq_strip"), "the rest of the strip shows through");
        assert!(before.ends_with("return (function(...)") && after == "end)(...)", "its results come back");
        assert!(!wrapped.contains(".Send ="), "no Send is ever replaced");
        assert!(!wrapped.contains("WCREQ 42\n"), "the newline is a Lua escape, not a line break in a string");
    }

    /// A read's text reaches only the waiter registered for its id: never one that
    /// registers after it came, never a second waiter of a live one's id; a dead
    /// waiter's id is free again.
    #[test]
    fn a_read_is_filed_only_for_its_registered_waiter() {
        let dir = std::env::temp_dir().join(format!("wc-strip-reads-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        // nobody waits: dropped, and a waiter registering later does not get it
        assert!(!file_read(&dir, "a", b"early").unwrap());
        assert!(!dir.join("a").exists());
        {
            let waiter = Waiter::register(&dir, "a").unwrap();
            assert_eq!(waiter.wait(0.0), Err("nothing arrived".into()));
            // its own read is filed and taken
            assert!(file_read(&dir, "a", b"mine").unwrap());
            assert_eq!(waiter.wait(1.0).unwrap(), b"mine");
            // one waiter an id while it lives
            assert!(Waiter::register(&dir, "a").is_err());
            // a read for another id is not this one's
            assert!(!file_read(&dir, "b", b"theirs").unwrap());
            assert_eq!(waiter.wait(0.0), Err("nothing arrived".into()));
            // filed, then the waiter gave up: its text goes with it
            assert!(file_read(&dir, "a", b"late").unwrap());
        }
        assert!(!dir.join("a").exists() && !dir.join("a.wait").exists());
        assert!(!file_read(&dir, "a", b"after").unwrap());
        // a dead waiter's mark (and a text left for it) frees the id
        fs::write(dir.join("c.wait"), "4294967295 1").unwrap();
        fs::write(dir.join("c"), b"stale").unwrap();
        assert!(!file_read(&dir, "c", b"for the dead").unwrap());
        let waiter = Waiter::register(&dir, "c").unwrap();
        assert_eq!(waiter.wait(0.0), Err("nothing arrived".into()), "a text left for an earlier waiter is not this one's");
        drop(waiter);
        assert!(Waiter::register(&dir, "../x").is_err());
        let _ = fs::remove_dir_all(&dir);
    }
}
