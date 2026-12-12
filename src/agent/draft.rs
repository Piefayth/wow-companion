//! Explicit previews go to the owning run, never directly to the font bank.
//! A Chat append operates on the last submitted snapshot, even between polls.
use std::{env, fs, io::{self, Read}, path::Path};
use crate::stream::{PREVIEW, clip};
pub(crate) use Kind::*;

pub(crate) enum Kind { Chat, Panel }
pub(crate) const LAUNCH: &str = "WOW_COMPANION_LAUNCH";

pub(crate) fn launch(slot: &str, job: u64, attempt: u32) -> String {
    format!("{slot}:{job}:{attempt}")
}

pub(crate) fn command(args: &[String], kind: Kind) -> Option<io::Result<()>> {
    let (name, args) = args.split_first()?;
    let mut file = None;
    let mut append = false;
    let clear = matches!(args, [op] if op == "--clear");
    if !clear {
        let mut args = args.iter();
        while let Some(arg) = args.next() {
            match arg.as_str() {
                "--file" if file.is_none() => file = Some(args.next()?),
                "--append" if matches!(kind, Chat) && !append => append = true,
                _ => return None,
            }
        }
    }
    Some((|| {
        let slot = crate::typed::conversation(name).ok_or_else(|| io::Error::other("unknown conversation"))?;
        let (job, attempt) = crate::ledger::on_disk()?.leader(slot)
            .ok_or_else(|| io::Error::other("no running leader for this conversation"))?;
        // Standalone callers address the current leader. A child belongs to
        // one launch, even if Send now has since reused both slot and job.
        let owner = env::var_os(wow_companion_settings::AGENT_SLOT);
        let bound = env::var_os(LAUNCH);
        if owner.as_ref().is_some_and(|s| s != slot)
            || (owner.is_some() || bound.is_some()) && bound.as_deref() != Some(launch(slot, job, attempt).as_ref()) {
            return Err(io::Error::other("draft must belong to this running launch"));
        }
        let dir = crate::runs::folder(job)?;
        let submit = |input: Option<&mut dyn Read>| match kind {
            Chat => write(&dir, slot, job, attempt, input, append),
            Panel => super::panel::write(&dir, slot, job, attempt, input),
        };
        if clear { submit(None) }
        else if let Some(path) = file { submit(Some(&mut fs::File::open(path)?)) }
        else { submit(Some(&mut io::stdin().lock())) }
    })())
}

const TOO_LONG: &str = "Chat draft exceeds 16 KiB";

fn text(input: &mut dyn Read) -> io::Result<String> {
    // At most two input bytes per normalized byte (CRLF), plus a UTF-8 BOM.
    let mut raw = String::new();
    input.take((2 * PREVIEW + 4) as u64).read_to_string(&mut raw)?;
    let (body, omitted) = clip(raw.strip_prefix('\u{feff}').unwrap_or(&raw), PREVIEW, false);
    if omitted { return Err(io::Error::other(TOO_LONG)) }
    Ok(body)
}

fn read(path: &Path, slot: &str, job: u64, attempt: u32) -> io::Result<(u32, String)> {
    let file = fs::File::open(path)?;
    // Normalized text can at most double when JSON-escaped.
    let (s, j, a, serial, body): (String, u64, u32, u32, String) =
        serde_json::from_reader(io::BufReader::new(file.take((2 * PREVIEW + 128) as u64)))?;
    if (s.as_str(), j, a) != (slot, job, attempt) || serial == 0
        || body.len() > PREVIEW || body.chars().any(|c| c.is_control() && c != '\n') {
        return Err(io::Error::other("invalid Chat draft for this launch"));
    }
    Ok((serial, body))
}

pub(super) fn write(dir: &Path, slot: &str, job: u64, attempt: u32, input: Option<&mut dyn Read>, append: bool) -> io::Result<()> {
    let update = input.map(text).transpose()?.unwrap_or_default();
    let file = dir.join(format!("chat-{attempt}.json"));
    // Serialize read-modify-replace across CLI processes. No lock while
    // reading stdin; the companion only renames a complete snapshot.
    let lock = fs::File::options().create(true).write(true).truncate(false).open(file.with_extension("lock"))?;
    lock.lock()?;
    let previous = match read(&file, slot, job, attempt) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => read(&file.with_extension("claimed"), slot, job, attempt),
        other => other,
    };
    let (serial, mut body) = match previous {
        Err(e) if e.kind() == io::ErrorKind::NotFound => (0, String::new()),
        other => other?,
    };
    if !append { body.clear() }
    if body.len() + update.len() > PREVIEW { return Err(io::Error::other(TOO_LONG)) }
    body.push_str(&update);
    let next = serial.checked_add(1).ok_or_else(|| io::Error::other("Chat revisions exhausted"))?;
    wow_companion_settings::replace_file(file, serde_json::to_vec(&(slot, job, attempt, next, body))?)
}

pub(super) fn take(dir: &Path, slot: &str, job: u64, attempt: u32, restore: bool) -> Option<(u32, String)> {
    let file = dir.join(format!("chat-{attempt}.json"));
    let claimed = file.with_extension("claimed");
    // Keep the latest snapshot for appends, continuation and takeover.
    if !restore { fs::rename(file, &claimed).ok()?; }
    read(&claimed, slot, job, attempt).ok()
}

#[test]
fn atomic_appends_and_launch_boundaries() {
    let dir = crate::stream::fixtures().join(format!("chat-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let put = |mut bytes: &[u8], append| write(&dir, "l2", 42, 3, Some(&mut bytes), append);
    let get = || take(&dir, "l2", 42, 3, false);
    put("\u{feff}a\r\n🚀".as_bytes(), false).unwrap();
    put(b"\t\0b", true).unwrap();
    assert!(take(&dir, "l2", 42, 4, false).is_none());
    assert_eq!(get(), Some((2, "a\n🚀  b".into())));
    assert_eq!(get(), None);
    assert!(take(&dir, "l1", 42, 3, true).is_none());
    assert!(take(&dir, "l2", 43, 3, true).is_none());
    std::thread::scope(|s| {
        for _ in 0..4 { s.spawn(|| put(b"!", true).unwrap()); }
    });
    assert_eq!(get(), Some((6, "a\n🚀  b!!!!".into())));
    let full = "🚀".repeat(PREVIEW / 4);
    put(full.as_bytes(), false).unwrap();
    assert!(put(b"x", true).is_err());
    assert!(put(&[0xff], false).is_err());
    assert!(put(&vec![b'x'; PREVIEW + 1], false).is_err());
    assert_eq!(get(), Some((7, full)));
    write(&dir, "l2", 42, 3, None, false).unwrap();
    assert_eq!(get(), Some((8, String::new())));
    put(b"fresh", true).unwrap();
    assert_eq!(get(), Some((9, "fresh".into())));
    fs::remove_dir_all(dir).unwrap();
}
