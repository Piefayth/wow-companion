//! Explicit previews belong to one launch. Only the running companion publishes them.
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Map, Value, json};
use std::{env, fs, io::{self, Read}, path::{Path, PathBuf}};
use crate::stream::{PREVIEW, clip};
use super::panel;
pub(crate) use Kind::*;

#[derive(Clone, Copy)]
pub(crate) enum Kind { Chat, Panel }
pub(crate) const LAUNCH: &str = "WOW_COMPANION_LAUNCH";

pub(crate) fn launch(slot: &str, job: u64, attempt: u32) -> String {
    format!("{slot}:{job}:{attempt}")
}

#[derive(Default)]
struct Edit<'a> {
    file: Option<&'a str>,
    append: bool,
    clear: bool,
    headers: Map<String, Value>,
}

impl<'a> Edit<'a> {
    fn parse(kind: Kind, args: &'a [String]) -> Option<Self> {
        let mut edit = Self::default();
        if matches!(args, [op] if op == "--clear") {
            edit.clear = true;
            return Some(edit)
        }
        let mut args = args.iter();
        while let Some(arg) = args.next() {
            match (kind, arg.as_str()) {
                (_, "--file") if edit.file.is_none() => edit.file = Some(args.next()?),
                (Chat, "--append") | (Panel, "--add") if !edit.append => edit.append = true,
                (Panel, "--title" | "--lead" | "--to" | "--part") => {
                    if edit.headers.insert(arg[2..].into(), Value::String(args.next()?.clone())).is_some() { return None }
                }
                _ => return None,
            }
        }
        if !edit.headers.is_empty() && !edit.append && edit.file.is_some() { return None }
        Some(edit)
    }

    fn submit(self, kind: Kind, file: &Draft, stdin: &mut dyn Read) -> io::Result<()> {
        let mut source = self.file.map(fs::File::open).transpose()?;
        let input: &mut dyn Read = match &mut source { Some(f) => f, None => stdin };
        match kind {
            Chat => file.chat(if self.clear { None } else { Some(input) }, self.append),
            Panel if self.clear => file.replace_panel(None),
            Panel if !self.append && self.headers.is_empty() => file.replace_panel(Some(read_json(input)?)),
            Panel => {
                let mut fields = self.headers;
                if self.append {
                    let sections = match read_json(input)? {
                        Value::Array(items) if !items.is_empty() => items,
                        item @ Value::Object(_) => vec![item],
                        _ => return Err(io::Error::other("--add expects a section object or a nonempty array of sections")),
                    };
                    fields.insert("sections".into(), Value::Array(sections));
                }
                file.add_panel(fields)
            }
        }
    }
}

pub(crate) fn command(args: &[String], kind: Kind) -> Option<io::Result<()>> {
    let (name, args) = args.split_first()?;
    let edit = Edit::parse(kind, args)?;
    Some(kind.current(Some(name)).and_then(|file| edit.submit(kind, &file, &mut io::stdin().lock())))
}

impl Kind {
    // Only an explicit CLI target can address a leader without inherited ownership.
    pub(crate) fn current(self, target: Option<&str>) -> io::Result<Draft> {
        let owner = env::var_os(wow_companion_settings::AGENT_SLOT);
        let name = target.or_else(|| owner.as_deref()?.to_str()).ok_or_else(|| io::Error::other("missing agent slot"))?;
        let slot = crate::typed::conversation(name).ok_or_else(|| io::Error::other("unknown conversation"))?;
        let (job, attempt) = crate::ledger::on_disk()?.leader(slot)
            .ok_or_else(|| io::Error::other("no running leader for this conversation"))?;
        let bound = env::var_os(LAUNCH);
        if owner.as_ref().is_some_and(|s| s != slot)
            || (owner.is_some() || bound.is_some()) && bound.as_deref() != Some(launch(slot, job, attempt).as_ref()) {
            return Err(io::Error::other("draft must belong to this running launch"));
        }
        Ok(self.file(&crate::runs::folder(job)?, slot, job, attempt))
    }

    pub(super) fn file(self, dir: &Path, slot: &str, job: u64, attempt: u32) -> Draft {
        let name = match self { Chat => "chat", Panel => "panel" };
        Draft { file: dir.join(format!("{name}-{attempt}.json")), launch: launch(slot, job, attempt) }
    }
}

fn read_json(input: &mut dyn Read) -> io::Result<Value> {
    let mut bytes = Vec::new();
    input.take(panel::INPUT_LIMIT as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > panel::INPUT_LIMIT { return Err(io::Error::other("panel JSON exceeds 64 KiB")) }
    Ok(serde_json::from_slice(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes))?)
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

pub(crate) struct Draft {
    file: PathBuf,
    launch: String,
}

impl Draft {
    fn read<T: DeserializeOwned>(&self, path: &Path) -> io::Result<(u32, T)> {
        let file = fs::File::open(path)?;
        let (owner, serial, body): (String, u32, T) =
            serde_json::from_reader(io::BufReader::new(file.take((panel::INPUT_LIMIT + 128) as u64)))?;
        if owner != self.launch || serial == 0 {
            return Err(io::Error::other("invalid draft for this launch"));
        }
        Ok((serial, body))
    }

    fn latest<T: DeserializeOwned>(&self) -> io::Result<(u32, T)> {
        match self.read(&self.file) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => self.read(&self.file.with_extension("claimed")),
            other => other,
        }
    }

    // Only writers lock. The reader atomically claims a complete snapshot
    // and retains it as the base for the next edit, even across takeover.
    fn update<T: Default + DeserializeOwned + Serialize>(&self, merge: impl FnOnce(T) -> io::Result<T>) -> io::Result<()> {
        let lock = fs::File::options().create(true).write(true).truncate(false).open(self.file.with_extension("lock"))?;
        lock.lock()?;
        let (serial, body) = match self.latest() {
            Err(e) if e.kind() == io::ErrorKind::NotFound => (0, T::default()),
            other => other?,
        };
        let next = serial.checked_add(1).ok_or_else(|| io::Error::other("draft revisions exhausted"))?;
        let body = merge(body)?;
        let bytes = serde_json::to_vec(&(&self.launch, next, body))?;
        if bytes.len() > panel::INPUT_LIMIT + 128 { return Err(io::Error::other("draft snapshot exceeds 64 KiB")) }
        wow_companion_settings::replace_file(&self.file, bytes)
    }

    fn take<T: DeserializeOwned>(&self, restore: bool) -> Option<(u32, T)> {
        let claimed = self.file.with_extension("claimed");
        if !restore { fs::rename(&self.file, &claimed).ok()?; }
        self.read(&claimed).ok()
    }

    pub(crate) fn chat(&self, input: Option<&mut dyn Read>, append: bool) -> io::Result<()> {
        let update = input.map(text).transpose()?.unwrap_or_default();
        self.update(|mut body: String| {
            if !append { body.clear() }
            if body.len() + update.len() > PREVIEW { return Err(io::Error::other(TOO_LONG)) }
            body.push_str(&update);
            Ok(body)
        })
    }

    pub(super) fn take_chat(&self, restore: bool) -> Option<(u32, String)> {
        self.take::<String>(restore).filter(|(_, body)| body.len() <= PREVIEW && !body.chars().any(|c| c.is_control() && c != '\n'))
    }

    pub(crate) fn add_panel(&self, fields: Map<String, Value>) -> io::Result<()> {
        self.update(|mut page: Value| {
            if page.is_null() { page = json!({}); }
            if !page.is_object() { return Err(io::Error::other("expected a panel object")) }
            for (key, value) in fields {
                match (key.as_str(), value) {
                    ("sections" | "views", Value::Array(items)) => panel::items(&mut page, &key)?.extend(items),
                    (_, value) => page[key] = value,
                }
            }
            panel::draft(&page)?;
            Ok(page)
        })
    }

    pub(crate) fn replace_panel(&self, page: Option<Value>) -> io::Result<()> {
        if let Some(value) = &page { panel::draft(value)?; }
        self.update(|_| Ok(page.unwrap_or_default()))
    }

    // The last edit may still be waiting for its first poll when the engine exits.
    pub(super) fn final_panel(&self) -> Option<crate::message::Msg> {
        let (_, page) = self.latest::<Value>().ok()?;
        let msg = panel::inbox(&page, "panel");
        (!msg.has("issues")).then_some(msg)
    }

    pub(super) fn take_panel(&self, restore: bool) -> Option<(u32, Vec<u8>)> {
        let (serial, value) = self.take::<Value>(restore)?;
        Some((serial, if value.is_null() { Vec::new() } else { panel::draft(&value).ok()? }))
    }

    // Persist the mixed stdout/explicit order before publication. Replay folds
    // many stdout records into one flush and cannot reconstruct this number.
    pub(super) fn publish(&self, edit: Option<(u32, Vec<u8>)>) -> io::Result<Option<(u32, Vec<u8>)>> {
        let path = self.file.with_extension("published");
        let (revision, (seen, previous)) = match self.read::<(u32, Vec<u8>)>(&path) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => (0, (0, Vec::new())),
            result => result?,
        };
        let Some((serial, bytes)) = edit.filter(|(serial, _)| *serial == 0 || *serial > seen) else {
            return Ok((revision > 0).then_some((revision, previous)));
        };
        let revision = if revision > 0 && previous == bytes { revision }
            else { revision.checked_add(1).ok_or_else(|| io::Error::other("panel revisions exhausted"))?.max(serial) };
        wow_companion_settings::replace_file(path, serde_json::to_vec(&(&self.launch, revision, (serial.max(seen), &bytes)))?)?;
        Ok(Some((revision, bytes)))
    }
}

#[test]
fn panel_order_survives_coalesced_edits_replay_and_clear() {
    let dir = crate::stream::fixtures().join(format!("replay-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let file = Panel.file(&dir, "", 42, 1);
    for _ in 0..8 { file.replace_panel(Some(json!({"to":"item:1"}))).unwrap(); }
    assert_eq!(file.publish(file.take_panel(false)).unwrap().unwrap().0, 8);
    assert_eq!(file.publish(file.take_panel(true)).unwrap().unwrap().0, 8);
    file.replace_panel(None).unwrap();
    assert_eq!(file.publish(file.take_panel(false)).unwrap(), Some((9, vec![])));
    file.publish(Some((0, vec![1]))).unwrap();
    assert_eq!(file.publish(file.take_panel(true)).unwrap(), Some((10, vec![1])));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn panel_edits_share_the_claimed_base_and_fail_atomically() {
    let dir = crate::stream::fixtures().join(format!("panel-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let file = Panel.file(&dir, "l1", 42, 3);
    let put = |args: &[&str], input: &str| {
        let args: Vec<_> = args.iter().map(|s| s.to_string()).collect();
        Edit::parse(Panel, &args).unwrap().submit(Panel, &file, &mut input.as_bytes())
    };
    let check = |value: &Value| {
        assert_eq!(file.take_panel(false).map(|p| p.1), Some(panel::draft(value).unwrap()));
        assert_eq!(file.take_panel(false), None);
    };
    assert!(put(&["--title","Empty"], "").is_err());
    put(&["--title","First","--add"], r#"{"kind":"map","map":1}"#).unwrap();
    check(&json!({"title":"First","sections":[{"kind":"map","map":1}]}));
    put(&["--add"], r#"[{"kind":"map","map":2},{"kind":"page","to":"item:3"}]"#).unwrap();
    assert!(put(&["--to","item:1","--part","Vendors"], "").is_err());
    put(&["--lead","News","--title","Second"], "").unwrap();
    let mut page = json!({"title":"Second","lead":"News",
        "sections":[{"kind":"map","map":1},{"kind":"map","map":2},{"kind":"page","to":"item:3"}]});
    assert!(put(&["--add","--title","Lost"], r#"[{"kind":"map","map":0},{"kind":"bogus"}]"#)
        .unwrap_err().to_string().contains("bogus"));
    assert!(put(&["--add"], "[]").is_err());
    assert!(put(&[], "null").is_err());
    assert!(put(&[], &" ".repeat(panel::INPUT_LIMIT+1)).is_err());
    assert_eq!(put(&["--add"], &json!({"kind":"page","to":"x".repeat(crate::stream::PANEL)}).to_string())
        .unwrap_err().kind(), io::ErrorKind::FileTooLarge);
    check(&page);
    for other in [Panel.file(&dir, "l2", 42, 3), Panel.file(&dir, "l1", 43, 3), Panel.file(&dir, "l1", 42, 4)] {
        assert!(other.take_panel(true).is_none());
    }
    let path = dir.join("section.json");
    fs::write(&path, r#"{"kind":"map","map":4}"#).unwrap();
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| put(&["--add","--file",path.to_str().unwrap()], "").unwrap());
        }
    });
    for _ in 0..4 { page["sections"].as_array_mut().unwrap().push(json!({"kind":"map","map":4})); }
    check(&page);
    put(&[], r#"{"to":"item:5"}"#).unwrap();
    check(&json!({"to":"item:5"}));
    put(&["--clear"], "").unwrap();
    assert_eq!(file.take_panel(false).map(|p| p.1), Some(vec![]));
    put(&["--to","item:6"], "").unwrap();
    check(&json!({"to":"item:6"}));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn only_a_complete_final_page_or_close_supersedes_the_launch_draft() {
    let dir = crate::stream::fixtures().join(format!("finish-panel-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let file = Panel.file(&dir, "r2", 42, 1);
    let page = json!({"sections":[{"kind":"live","values":[{"kind":"quest","id":4742},{"kind":"bag_count","id":12336,"need":1}]}]});
    file.replace_panel(Some(page.clone())).unwrap();
    let finish = |answer: Value| super::spoken(&answer, file.final_panel()).unwrap().inbox;
    let expected = Some(panel::inbox(&page, "panel"));
    for broken in [
        Value::Null,
        json!({"sections":page["sections"],"views":[{"label":"Map","to":"item:1"}]}),
        json!({"views":[{"label":"Map","to":"item:1","sections":page["sections"]}]}),
        json!({"sections":[{"kind":"live","values":[{"kind":"quest","id":4742},{"kind":"countdown","target":0}]}]}),
        json!({"sections":[{"kind":"live","values":[{"kind":"bag_count","id":0}]}]}),
    ] {
        assert!(panel::draft(&broken).is_err());
        assert_eq!(finish(json!({"say":"ok","panel":broken,"steps":[]})), expected);
        file.take_panel(false);
        assert_eq!(finish(json!({"say":"ok","steps":[{"kind":"panel","panel":broken}]})), expected);
    }
    assert_eq!(finish(json!({"say":"ok"})), expected);
    assert!(finish(json!({"say":"ok","steps":[{"kind":"panel","close":true}]})).unwrap().has("close"));
    let replacement = json!({"to":"quest:4743"});
    assert_eq!(finish(json!({"say":"ok","panel":replacement})), Some(panel::inbox(&replacement, "panel")));
    file.replace_panel(None).unwrap();
    assert_eq!(finish(json!({"say":"ok","steps":[]})), None);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn atomic_appends_and_launch_boundaries() {
    let dir = crate::stream::fixtures().join(format!("chat-{}", std::process::id()));
    fs::create_dir_all(&dir).unwrap();
    let put = |mut bytes: &[u8], append| Chat.file(&dir, "l2", 42, 3).chat(Some(&mut bytes), append);
    let get = || Chat.file(&dir, "l2", 42, 3).take_chat(false);
    put("\u{feff}a\r\n🚀".as_bytes(), false).unwrap();
    put(b"\t\0b", true).unwrap();
    assert!(Chat.file(&dir, "l2", 42, 4).take_chat(false).is_none());
    assert_eq!(get(), Some((2, "a\n🚀  b".into())));
    assert_eq!(get(), None);
    assert!(Chat.file(&dir, "l1", 42, 3).take_chat(true).is_none());
    assert!(Chat.file(&dir, "l2", 43, 3).take_chat(true).is_none());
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
    Chat.file(&dir, "l2", 42, 3).chat(None, false).unwrap();
    assert_eq!(get(), Some((8, String::new())));
    put(b"fresh", true).unwrap();
    assert_eq!(get(), Some((9, "fresh".into())));
    fs::remove_dir_all(dir).unwrap();
}
