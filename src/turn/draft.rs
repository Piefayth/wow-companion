//! Live chat previews belong to one running launch. A conversation's panel is
//! one value owned by its file (`panels/<slot>.json`): every write, from any
//! conversation, subagent, tool or the answer itself, is numbered there under
//! its lock, and the daemon's one carrier (`carry`, from its watcher and from a
//! turn's end) carries each revision unchanged to the inbox's held state and,
//! once inbox.json keeps it, the stream.
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Map, Value, json};
use std::{env, fs, io::{self, Read}, path::{Path, PathBuf}};
use crate::{message::clip, stream::PREVIEW, wire::panel};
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
    update: bool,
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
                (Panel, "--update") if !edit.update => edit.update = true,
                (Panel, "--title" | "--lead" | "--to" | "--part") => {
                    if edit.headers.insert(arg[2..].into(), Value::String(args.next()?.clone())).is_some() { return None }
                }
                _ => return None,
            }
        }
        if edit.update && (edit.append || !edit.headers.is_empty()) { return None }
        if !edit.headers.is_empty() && !edit.append && edit.file.is_some() { return None }
        Some(edit)
    }

    fn submit_chat(self, file: &Draft, stdin: &mut dyn Read) -> io::Result<()> {
        let mut source = self.file.map(fs::File::open).transpose()?;
        let input: &mut dyn Read = match &mut source { Some(f) => f, None => stdin };
        file.chat(if self.clear { None } else { Some(input) }, self.append)
    }

    fn submit_panel(self, store: &PanelStore, stdin: &mut dyn Read) -> io::Result<()> {
        let mut source = self.file.map(fs::File::open).transpose()?;
        let input: &mut dyn Read = match &mut source { Some(f) => f, None => stdin };
        let from = store.explicit();
        if self.clear {
            store.replace(from, None)?;
            return Ok(());
        }
        if self.update {
            store.update_in_place(from, read_json(input)?)?;
            return Ok(());
        }
        if !self.append && self.headers.is_empty() {
            store.replace(from, Some(read_json(input)?))?;
            return Ok(());
        }
        let mut fields = self.headers;
        if self.append {
            let sections = match read_json(input)? {
                Value::Array(items) if !items.is_empty() => items,
                item @ Value::Object(_) => vec![item],
                _ => return Err(io::Error::other("--add expects a section object or a nonempty array of sections")),
            };
            fields.insert("sections".into(), Value::Array(sections));
        }
        store.add(from, fields)?;
        Ok(())
    }
}

pub(crate) fn command(args: &[String], kind: Kind) -> Option<io::Result<()>> {
    let (name, args) = args.split_first()?;
    let edit = Edit::parse(kind, args)?;
    Some(match kind {
        Chat => Chat.current(Some(name)).and_then(|file| edit.submit_chat(&file, &mut io::stdin().lock())),
        Panel => panel_target(Some(name)).and_then(|store| edit.submit_panel(&store, &mut io::stdin().lock())),
    })
}

impl Kind {
    // Chat previews belong to one running launch.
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

    pub(crate) fn file(self, dir: &Path, slot: &str, job: u64, attempt: u32) -> Draft {
        let name = match self { Chat => "chat", Panel => "panel" };
        Draft { file: dir.join(format!("{name}-{attempt}.json")), launch: launch(slot, job, attempt) }
    }
}


/// Resolve a panel target (an explicit conversation name/key, else the caller's
/// `WOW_COMPANION_SLOT`). Works whether that conversation is running or idle.
pub(crate) fn panel_target(target: Option<&str>) -> io::Result<PanelStore> {
    let owner = env::var_os(wow_companion_settings::AGENT_SLOT);
    let name = target.or_else(|| owner.as_deref()?.to_str())
        .ok_or_else(|| io::Error::other("specify conversation outside an agent turn"))?;
    let slot = crate::typed::conversation(name).ok_or_else(|| io::Error::other("unknown conversation"))?;
    panel_store(slot)
}

pub(crate) fn panel_store(slot: &str) -> io::Result<PanelStore> {
    PanelStore::in_dir(&wow_companion_settings::made_dir()?, slot)
}

/// The key a slot's panel is held under in the inbox (src/inbox.rs).
pub(crate) fn held_key(slot: &str) -> String {
    format!("{}{slot}", crate::inbox::PANEL_PREFIX)
}

/// The addon whose save keeps the revision the game last applied for each
/// conversation (`WowCompanionPanelsDB.panels[slot].rev`, Panel.lua `apply`).
const PANELS: &str = "WowCompanion_Panels";

/// The revision the game saved for `slot`'s panel at its last reload or
/// logout, 0 with none: no AddOns folder in the settings in `local`, no
/// account, no save yet.
fn shown(local: &Path, slot: &str) -> io::Result<u64> {
    let Some(addons) = wow_companion_settings::Settings::read_in(local, "settings.toml")?.get("addons").map(PathBuf::from) else { return Ok(0) };
    let Some((account, _)) = crate::context::Account::link(&addons)? else { return Ok(0) };
    let Some(save) = account.save(PANELS)? else { return Ok(0) };
    let db = crate::savedvars::global(&crate::savedvars::read(&save)?, "WowCompanionPanelsDB").ok_or_else(|| io::Error::new(
        io::ErrorKind::InvalidData, format!("{} does not parse (the game may be writing it)", save.display())))?;
    Ok(db.get("panels").and_then(|panels| panels.get(slot)).and_then(|panel| panel.get("rev"))
        .and_then(crate::savedvars::Lua::number).map_or(0, |rev| rev as u64))
}

/// Who writes a slot's panel: the file says from it which page a write is on,
/// and never takes the same write twice.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Source {
    /// A tool or a person outside the conversation's live turn.
    Idle,
    /// The live turn `(job, attempt)`: its explicit drafts (`at` None) and its
    /// answer's panel at `(round, n)`, the nth panel of that round's output
    /// (`u32::MAX`: the answer's end). A write at or before the last one taken
    /// is no write, so a round replayed after a restart changes nothing.
    Turn { job: u64, attempt: u32, at: Option<(u32, u32)> },
}

/// A slot's panel as its one owner, the file, holds it. Both carriers (the
/// inbox's held state and the stream) carry `rev`, `page`, the page's job and
/// the revision's writer unchanged, and the game shows a value only when its
/// `rev` is newer than the one it saved.
#[derive(Clone, Debug, Default, PartialEq, Serialize, serde::Deserialize)]
pub(crate) struct Snapshot {
    /// Past every earlier revision. 0 while unnumbered: a file written anew
    /// (lost, or never written) is numbered by the carrier, past every
    /// revision the inbox holds or the game saved (`carry_new`).
    pub(crate) rev: u64,
    /// The revision its page began at: the game keeps one history entry a page.
    pub(crate) page: u64,
    /// Whose page it is: a turn's `(job, attempt)`, none after an idle replace.
    owner: Option<(u64, u32)>,
    /// Who wrote this revision: a turn's `(job, attempt)`, none for an idle
    /// write, which leaves the page its owner's (review N6). A cancel freezes
    /// its job's writes, never its page (Panel.lua `P.Freeze`).
    writer: Option<(u64, u32)>,
    /// The last answer write taken, `(job, attempt, round, n)`.
    last: Option<(u64, u32, u32, u32)>,
    pub(crate) body: Value,
}

impl Snapshot {
    pub(crate) fn encode(&self, slot: &str) -> io::Result<(crate::message::Msg, Vec<u8>)> {
        if self.rev == 0 {
            return crate::wire::panel_bound(Some((slot, self.job(), self.writer())), (!self.body.is_null()).then_some(&self.body), "panel")
        }
        crate::wire::panel(slot, self.rev, self.page, self.job(), self.writer(), &self.body)
    }

    /// An unnumbered, older or conflicting file needs a new revision.
    pub(crate) fn needs_number(&self, msg: &crate::message::Msg, carried: &(u64, Option<String>)) -> bool {
        self.rev == 0 || self.rev < carried.0
            || self.rev == carried.0 && carried.1.as_ref().is_some_and(|was| *was != msg.lua())
    }

    /// The job whose page it is: the game asks its own jobs whether it still
    /// runs (live) and whether it is newer than a cancelled one (Panel.lua).
    pub(crate) fn job(&self) -> u64 {
        self.owner.map_or(0, |(job, _)| job)
    }

    /// The job that wrote this revision, 0 for an idle write.
    pub(crate) fn writer(&self) -> u64 {
        self.writer.map_or(0, |(job, _)| job)
    }
}

/// Slot-owned live panel state on disk (`panels/<slot>.json` in the
/// companion's folder).
pub(crate) struct PanelStore {
    file: PathBuf,
    slot: &'static str,
}

impl PanelStore {
    pub(crate) fn in_dir(local: &Path, slot: &str) -> io::Result<Self> {
        let slot = wow_companion_voice::Slot::conversation(slot).ok_or_else(|| io::Error::other("unknown conversation"))?;
        Ok(Self { file: local.join("panels").join(format!("{}.json", slot.wire())), slot: slot.key() })
    }

    fn read_bytes(path: &Path) -> io::Result<Vec<u8>> {
        let mut bytes = Vec::new();
        fs::File::open(path)?.take((panel::INPUT_LIMIT + 256) as u64).read_to_end(&mut bytes)?;
        Ok(bytes)
    }

    // A file that is not a snapshot (an older companion's) holds no panel.
    fn parse_snapshot(bytes: &[u8]) -> io::Result<Snapshot> {
        let snapshot: Snapshot = serde_json::from_slice(bytes)
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
        if !crate::wire::panel_revision(snapshot.page, snapshot.rev) || (snapshot.page == 0) != (snapshot.rev == 0) {
            return Err(io::Error::new(io::ErrorKind::InvalidData, "invalid panel revision"));
        }
        Ok(snapshot)
    }

    fn read_snapshot(path: &Path) -> io::Result<Snapshot> {
        Self::parse_snapshot(&Self::read_bytes(path)?)
    }

    pub(crate) fn latest(&self) -> io::Result<Snapshot> {
        Self::read_snapshot(&self.file)
    }

    /// The file's lock, held while it is read and written.
    fn lock(&self) -> io::Result<fs::File> {
        if let Some(parent) = self.file.parent() {
            fs::create_dir_all(parent)?;
        }
        let lock = fs::File::options().create(true).write(true).truncate(false).open(self.file.with_extension("lock"))?;
        lock.lock()?;
        Ok(lock)
    }

    fn write(&self, snapshot: &Snapshot) -> io::Result<()> {
        snapshot.encode(self.slot)?;
        let bytes = serde_json::to_vec(snapshot)?;
        if bytes.len() > panel::INPUT_LIMIT + 256 {
            return Err(io::Error::other("panel snapshot exceeds 64 KiB"));
        }
        wow_companion_settings::replace_file(&self.file, bytes)?;
        changed();
        Ok(())
    }

    /// The file's value numbered past `carried`, as a page of its own, when the
    /// file still stands at or below it: unnumbered, or numbered a revision the
    /// carriers hold with another value. The file as it stands.
    fn renumber(&self, carried: u64) -> io::Result<Snapshot> {
        let _lock = self.lock()?;
        let mut snapshot = self.latest()?;
        if snapshot.rev <= carried {
            snapshot.rev = carried + 1;
            snapshot.page = snapshot.rev;
            self.write(&snapshot)?;
        }
        Ok(snapshot)
    }

    /// Where an explicit draft (panel_draft, `panel-draft`) to this slot comes
    /// from: the slot's leading launch when the caller runs in it, whatever its
    /// round (a thinking round's page is its job's: review N7), else idle.
    pub(crate) fn explicit(&self) -> Source {
        match crate::turn::leading_launch() {
            Ok((_, slot, job, attempt)) if slot == self.slot => Source::Turn { job, attempt, at: None },
            _ => Source::Idle,
        }
    }

    fn apply_locked(&self, prev: Snapshot, source: Source, replace: bool, merge: impl FnOnce(Value) -> io::Result<Value>) -> io::Result<Option<u64>> {
        let mut next = prev.clone();
        let (writer, fresh) = match source {
            Source::Idle => (None, replace),
            Source::Turn { job, attempt, at } => {
                if let Some((round, n)) = at {
                    if prev.last.is_some_and(|last| (job, attempt, round, n) <= last) { return Ok(None) }
                    next.last = Some((job, attempt, round, n));
                }
                (Some((job, attempt)), prev.owner != Some((job, attempt)))
            }
        };
        // a closed panel's next write is a page of its own, a new file's first too
        let closed = prev.body.is_null();
        next.body = merge(prev.body)?;
        next.rev = if prev.rev == 0 { 0 } else { prev.rev + 1 };
        next.writer = writer;
        if fresh || closed {
            next.page = next.rev;
            next.owner = writer;
        }
        self.write(&next)?;
        Ok(Some(next.rev))
    }

    /// The write, numbered under the file's lock; `None` when `source` names a
    /// write already taken. `replace` starts an idle source's new page.
    fn update(&self, source: Source, replace: bool, merge: impl FnOnce(Value) -> io::Result<Value>) -> io::Result<Option<u64>> {
        let _lock = self.lock()?;
        let prev = match self.latest() {
            Err(e) if matches!(e.kind(), io::ErrorKind::NotFound | io::ErrorKind::InvalidData) => Snapshot::default(),
            other => other?,
        };
        self.apply_locked(prev, source, replace, merge)
    }

    /// Replace an idle panel's body in place on its existing page (skipping
    /// identical writes). Starts a new page only when the panel is closed,
    /// empty, or owned by a turn.
    pub(crate) fn update_in_place(&self, source: Source, page: Value) -> io::Result<Option<u64>> {
        if !page.is_object() {
            return Err(io::Error::other("expected a panel object"));
        }
        let _lock = self.lock()?;
        let prev = match self.latest() {
            Err(e) if matches!(e.kind(), io::ErrorKind::NotFound | io::ErrorKind::InvalidData) => Snapshot::default(),
            other => other?,
        };
        let replace = matches!(source, Source::Idle) && prev.owner.is_some();
        if !replace && !prev.body.is_null() && prev.body == page {
            return Ok(None);
        }
        self.apply_locked(prev, source, replace, |_| Ok(page))
    }

    pub(crate) fn add(&self, source: Source, fields: Map<String, Value>) -> io::Result<Option<u64>> {
        self.update(source, false, |mut page| {
            if page.is_null() { page = json!({}); }
            if !page.is_object() { return Err(io::Error::other("expected a panel object")); }
            for (key, value) in fields {
                match (key.as_str(), value) {
                    ("sections" | "views", Value::Array(items)) => panel::items(&mut page, &key)?.extend(items),
                    (_, value) => page[key] = value,
                }
            }
            Ok(page)
        })
    }

    /// A replacement belongs to its writer, even before the file has a revision.
    pub(crate) fn replacement_address(&self, source: Source) -> (&str, u64, u64) {
        let job = match source { Source::Turn { job, .. } => job, Source::Idle => 0 };
        (self.slot, job, job)
    }

    /// A whole page, or none (the panel closed).
    pub(crate) fn replace(&self, source: Source, page: Option<Value>) -> io::Result<Option<u64>> {
        if page.as_ref().is_some_and(|v| !v.is_object()) {
            return Err(io::Error::other("expected a panel object"));
        }
        self.update(source, true, |_| Ok(page.unwrap_or(Value::Null)))
    }

    pub(crate) fn patch(&self, source: Source, headers: Map<String, Value>, ops: Vec<Value>) -> io::Result<Option<u64>> {
        if ops.is_empty() {
            return Err(io::Error::other("patch: expected at least one operation"));
        }
        self.update(source, false, |mut page| {
            if page.is_null() { page = json!({}); }
            if !page.is_object() { return Err(io::Error::other("expected a panel object")); }
            for (key, value) in headers {
                match key.as_str() {
                    "title" | "lead" if value.is_string() => { page[key] = value; }
                    _ => return Err(io::Error::other(format!("patch: invalid header field {key}"))),
                }
            }
            for (index, op) in ops.into_iter().enumerate() {
                apply_patch_op(&mut page, op, &format!("patch[{}]", index + 1))?;
            }
            Ok(page)
        })
    }
}

fn check_keys(obj: &Map<String, Value>, allowed: &[&str], ctx: &str) -> io::Result<()> {
    for (key, value) in obj {
        if !value.is_null() && !allowed.contains(&key.as_str()) {
            return Err(io::Error::other(format!("{ctx}: unrecognized field {key}")));
        }
    }
    Ok(())
}

fn req_id<'a>(obj: &'a Map<String, Value>, key: &str, ctx: &str) -> io::Result<&'a str> {
    match obj.get(key).and_then(Value::as_str) {
        Some(s) if !s.trim().is_empty() => Ok(s),
        _ => Err(io::Error::other(format!("{ctx}: missing or blank {key}"))),
    }
}

fn opt_id<'a>(obj: &'a Map<String, Value>, key: &str, ctx: &str) -> io::Result<Option<&'a str>> {
    match obj.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if !s.trim().is_empty() => Ok(Some(s.as_str())),
        _ => Err(io::Error::other(format!("{ctx}: {key} must be a non-empty string"))),
    }
}

fn find_by_id(items: &[Value], id: &str) -> Option<usize> {
    items.iter().position(|item| item.get("id").and_then(Value::as_str) == Some(id))
}

fn item_array_key(kind: &str) -> Option<&'static str> {
    match kind {
        "plan" => Some("steps"),
        "timeline" => Some("stops"),
        "list" => Some("entries"),
        "facts" => Some("rows"),
        "summary" => Some("items"),
        "table" => Some("rows"),
        "actions" => Some("buttons"),
        _ => None,
    }
}

fn target_sections<'a>(page: &'a mut Value, view_id: Option<&str>, create: bool, ctx: &str) -> io::Result<&'a mut Vec<Value>> {
    if let Some(vid) = view_id {
        let views = page.get_mut("views").and_then(Value::as_array_mut)
            .ok_or_else(|| io::Error::other(format!("{ctx}: panel has no views (view_id {vid:?})")))?;
        let pos = find_by_id(views, vid)
            .ok_or_else(|| io::Error::other(format!("{ctx}: view {vid:?} not found")))?;
        views[pos].get_mut("sections").and_then(Value::as_array_mut)
            .ok_or_else(|| io::Error::other(format!("{ctx}: view {vid:?} has no sections")))
    } else if page.get("views").is_some_and(|v| !v.is_null()) && page.get("sections").is_none() {
        Err(io::Error::other(format!("{ctx}: panel uses views; specify view_id")))
    } else if create {
        panel::items(page, "sections")
    } else {
        page.get_mut("sections").and_then(Value::as_array_mut)
            .ok_or_else(|| io::Error::other(format!("{ctx}: panel has no sections")))
    }
}

fn apply_patch_op(page: &mut Value, mut op_val: Value, ctx: &str) -> io::Result<()> {
    let Some(obj) = op_val.as_object_mut() else {
        return Err(io::Error::other(format!("{ctx}: expected a patch operation object")));
    };
    let op = obj.get("op").and_then(Value::as_str)
        .ok_or_else(|| io::Error::other(format!("{ctx}: missing op")))?
        .to_owned();
    match op.as_str() {
        "upsert_section" => {
            check_keys(obj, &["op", "section", "view_id", "before", "after"], ctx)?;
            let view_id = opt_id(obj, "view_id", ctx)?.map(str::to_owned);
            let before = opt_id(obj, "before", ctx)?.map(str::to_owned);
            let after = opt_id(obj, "after", ctx)?.map(str::to_owned);
            if before.is_some() && after.is_some() {
                return Err(io::Error::other(format!("{ctx}: specify at most one of before or after")));
            }
            let section = obj.remove("section")
                .filter(Value::is_object)
                .ok_or_else(|| io::Error::other(format!("{ctx}: missing section object")))?;
            let sec_id = req_id(section.as_object().unwrap(), "id", &format!("{ctx}.section"))?.to_owned();
            let sections = target_sections(page, view_id.as_deref(), true, ctx)?;
            let existing = find_by_id(sections, &sec_id);
            if let (Some(pos), None, None) = (existing, &before, &after) {
                sections[pos] = section;
            } else {
                if let Some(pos) = existing {
                    sections.remove(pos);
                }
                if let Some(anchor) = before.as_deref() {
                    if let Some(idx) = find_by_id(sections, anchor) {
                        sections.insert(idx, section);
                    } else {
                        sections.push(section);
                    }
                } else if let Some(anchor) = after.as_deref() {
                    if let Some(idx) = find_by_id(sections, anchor) {
                        sections.insert(idx + 1, section);
                    } else {
                        sections.push(section);
                    }
                } else {
                    sections.push(section);
                }
            }
        }
        "remove_section" => {
            check_keys(obj, &["op", "id", "view_id"], ctx)?;
            let id = req_id(obj, "id", ctx)?.to_owned();
            let view_id = opt_id(obj, "view_id", ctx)?.map(str::to_owned);
            let sections = target_sections(page, view_id.as_deref(), false, ctx)?;
            sections.retain(|s| s.get("id").and_then(Value::as_str) != Some(id.as_str()));
        }
        "upsert_item" => {
            check_keys(obj, &["op", "section_id", "item", "view_id"], ctx)?;
            let section_id = req_id(obj, "section_id", ctx)?.to_owned();
            let view_id = opt_id(obj, "view_id", ctx)?.map(str::to_owned);
            let item = obj.remove("item")
                .filter(Value::is_object)
                .ok_or_else(|| io::Error::other(format!("{ctx}: missing item object")))?;
            let item_id = req_id(item.as_object().unwrap(), "id", &format!("{ctx}.item"))?.to_owned();
            let sections = target_sections(page, view_id.as_deref(), false, ctx)?;
            let pos = find_by_id(sections, &section_id)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} not found")))?;
            let kind = sections[pos].get("kind").and_then(Value::as_str).unwrap_or("");
            let array_key = item_array_key(kind)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} (kind {kind:?}) does not hold keyed items")))?;
            let items = sections[pos].get_mut(array_key).and_then(Value::as_array_mut)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} missing {array_key}")))?;
            if let Some(idx) = find_by_id(items, &item_id) {
                items[idx] = item;
            } else {
                items.push(item);
            }
        }
        "remove_item" => {
            check_keys(obj, &["op", "section_id", "id", "view_id"], ctx)?;
            let section_id = req_id(obj, "section_id", ctx)?.to_owned();
            let id = req_id(obj, "id", ctx)?.to_owned();
            let view_id = opt_id(obj, "view_id", ctx)?.map(str::to_owned);
            let sections = target_sections(page, view_id.as_deref(), false, ctx)?;
            let pos = find_by_id(sections, &section_id)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} not found")))?;
            let kind = sections[pos].get("kind").and_then(Value::as_str).unwrap_or("");
            let array_key = item_array_key(kind)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} (kind {kind:?}) does not hold keyed items")))?;
            let items = sections[pos].get_mut(array_key).and_then(Value::as_array_mut)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {section_id:?} missing {array_key}")))?;
            items.retain(|it| it.get("id").and_then(Value::as_str) != Some(id.as_str()));
        }
        "upsert_view" => {
            check_keys(obj, &["op", "view"], ctx)?;
            let view = obj.remove("view")
                .filter(Value::is_object)
                .ok_or_else(|| io::Error::other(format!("{ctx}: missing view object")))?;
            let view_id = req_id(view.as_object().unwrap(), "id", &format!("{ctx}.view"))?.to_owned();
            if page.get("sections").is_some_and(|v| !v.is_null()) && page.get("views").is_none() {
                return Err(io::Error::other(format!("{ctx}: panel uses sections, not views")));
            }
            let views = panel::items(page, "views")?;
            if let Some(pos) = find_by_id(views, &view_id) {
                views[pos] = view;
            } else {
                views.push(view);
            }
        }
        "remove_view" => {
            check_keys(obj, &["op", "id"], ctx)?;
            let id = req_id(obj, "id", ctx)?.to_owned();
            let views = page.get_mut("views").and_then(Value::as_array_mut)
                .ok_or_else(|| io::Error::other(format!("{ctx}: panel has no views")))?;
            views.retain(|v| v.get("id").and_then(Value::as_str) != Some(id.as_str()));
        }
        "widget_data" => {
            check_keys(obj, &["op", "id", "data", "merge", "view_id"], ctx)?;
            let id = req_id(obj, "id", ctx)?.to_owned();
            let view_id = opt_id(obj, "view_id", ctx)?.map(str::to_owned);
            let merge = match obj.get("merge") {
                None | Some(Value::Null) => false,
                Some(Value::Bool(b)) => *b,
                Some(_) => return Err(io::Error::other(format!("{ctx}: merge must be boolean"))),
            };
            let new_data = panel::parse_widget_data(&obj.remove("data").unwrap_or(Value::Null), ctx)
                .map_err(io::Error::other)?;
            let sections = target_sections(page, view_id.as_deref(), false, ctx)?;
            let pos = find_by_id(sections, &id)
                .ok_or_else(|| io::Error::other(format!("{ctx}: section {id:?} not found")))?;
            if sections[pos].get("kind").and_then(Value::as_str) != Some("widget") {
                return Err(io::Error::other(format!("{ctx}: section {id:?} is not a widget")));
            }
            let merged = if merge {
                let mut existing = match sections[pos].get("data").filter(|v| !v.is_null()) {
                    Some(v) => panel::parse_widget_data(v, ctx).map_err(io::Error::other)?,
                    None => Map::new(),
                };
                for (k, v) in new_data {
                    existing.insert(k, v);
                }
                existing
            } else {
                new_data
            };
            sections[pos]["data"] = Value::String(
                serde_json::to_string(&Value::Object(merged)).map_err(io::Error::other)?,
            );
        }
        other => return Err(io::Error::other(format!("{ctx}: unknown op {other:?}"))),
    }
    Ok(())
}

const POLL: std::time::Duration = std::time::Duration::from_millis(250);
static WAKE: (std::sync::Mutex<bool>, std::sync::Condvar) = (std::sync::Mutex::new(false), std::sync::Condvar::new());

/// A panel file changed in this process: the watcher reads it now, not at its
/// next poll. Other processes' writes are found by the poll.
fn changed() {
    *WAKE.0.lock().unwrap_or_else(|p| p.into_inner()) = true;
    WAKE.1.notify_one();
}

/// One revision carried: the key it is held under, its value, its revision, and
/// its stream. The stream goes only after
/// the hold is kept (`channel::hold_then`).
pub(crate) type Carry<'a> = &'a mut dyn FnMut(String, crate::message::Msg, u64, (u8, crate::stream::Panel));

/// The daemon's one carrier: where the panel files are, what it carried behind
/// one lock, and where it carries to. Set once (`carrier`); a process without
/// it (MCP, the CLI) carries nothing.
struct Carrier {
    local: PathBuf,
    seen: std::sync::Mutex<Seen>,
    carry: fn(String, crate::message::Msg, u64, (u8, crate::stream::Panel)),
}

static CARRIER: std::sync::OnceLock<Carrier> = std::sync::OnceLock::new();

/// This process's carrier, over the panel files in `local`.
pub(crate) fn carrier(local: PathBuf, carry: fn(String, crate::message::Msg, u64, (u8, crate::stream::Panel))) -> io::Result<()> {
    CARRIER.set(Carrier { local, seen: Default::default(), carry })
        .map_err(|_| io::Error::other("the panels carrier is already running"))
}

/// The daemon's carrier: `carry` from a thread, woken by this process's writes
/// and polled for other processes'. A revision is streamed only once the
/// sender has kept its hold in inbox.json, so every revision the game can hold
/// is one a restarted carrier finds there and numbers past, even with the
/// panel file lost.
pub(crate) fn watch() -> io::Result<()> {
    carrier(wow_companion_settings::made_dir()?, to_channel)?;
    std::thread::Builder::new().name("panels".into()).spawn(|| loop {
        carry();
        let woken = WAKE.0.lock().unwrap_or_else(|p| p.into_inner());
        let (mut woken, _) = WAKE.1.wait_timeout_while(woken, POLL, |w| !*w).unwrap_or_else(|p| p.into_inner());
        *woken = false;
    })?;
    Ok(())
}

/// The daemon's carry: the hold into the sender queue, its stream the hold's
/// step (`channel::hold_then`).
pub(crate) fn to_channel(key: String, msg: crate::message::Msg, rev: u64, streamed: (u8, crate::stream::Panel)) {
    crate::channel::hold_then(&key, msg, rev, DELIVERY, stream_after(streamed, crate::stream::panel))
}

/// A carried revision's step: its stream, through `stream` (the daemon's is
/// `stream::panel`).
pub(crate) fn stream_after(streamed: (u8, crate::stream::Panel), stream: impl FnOnce(u8, crate::stream::Panel) + Send + 'static)
    -> impl FnOnce() + Send + 'static
{
    move || stream(streamed.0, streamed.1)
}

/// The carrier's pass (`carry_new`) into the one sender queue. The watcher
/// runs it, and a turn's end on its request thread, after the answer's panel
/// is written and before its reply is queued: the queue then holds the turn's
/// last panel (the answer's, or the last draft any process made) ahead of the
/// reply, so the reply's write carries it.
pub(crate) fn carry() {
    let Some(Carrier { local, seen, carry }) = CARRIER.get() else { return };
    let mut seen = seen.lock().unwrap_or_else(|p| p.into_inner());
    carry_new(local, &mut seen, &mut { *carry });
}

/// The panels' word on their delivery (src/inbox.rs `Delivery`): a revision
/// rides the next write or load, spending no bell or slot of its own, so a
/// stream of drafts costs the mailbox nothing (the player's terms).
pub(crate) const DELIVERY: crate::channel::Delivery = crate::channel::Delivery::Ride;

/// What the carrier knows of each conversation's slot.
struct Slot {
    /// The revision carried last and its value as the game reads it
    /// (`Msg::lua`); at first `start`'s, so a starting companion carries again
    /// only what is newer (a value held once is never held again at its
    /// revision: src/inbox.rs `reduce`).
    carried: Option<(u64, Option<String>)>,
    /// What keeps the slot from being carried, as last said: a refusal that
    /// persists is said once, not at every pass.
    refused: Option<String>,
    /// Raw file `(len, crc32)` last inspected cleanly, so unchanged panel files
    /// skip JSON parsing and wire encoding on every 250 ms poll.
    fingerprint: Option<(usize, u32)>,
}

pub(crate) struct Seen([Slot; crate::stream::CONVERSATIONS]);

impl Default for Seen {
    fn default() -> Self { Self([const { Slot { carried: None, refused: None, fingerprint: None } }; crate::stream::CONVERSATIONS]) }
}

fn report(refused: &mut Option<String>, slot: &str, now: Option<String>) {
    if *refused != now && let Some(why) = &now { eprintln!("panel {slot} {why}") }
    *refused = now;
}

/// Where a starting carrier begins a slot, from the inbox's held revision and
/// value and the revision the game saved: the newer, the game's with no value
/// (a file standing at it is the one the game saved).
pub(crate) fn start(held: (u64, Option<String>), shown: u64) -> (u64, Option<String>) {
    if shown > held.0 { (shown, None) } else { held }
}

/// Each slot's revision on disk newer than the last carried, from any process
/// (the companion, MCP, the CLI, subagents), to `carry` unchanged: held in the
/// inbox as `held_key(slot)` at the panels' `DELIVERY`, so a reload restores
/// it, and streamed, the live carrier. A slot's first pass `start`s from the
/// inbox and the game's save; until both read (the game may be writing its
/// save), the slot waits for a later pass. The simulator's stream
/// takes the same pass (`sim_carry`).
pub(crate) fn carry_new(local: &Path, seen: &mut Seen, carry: Carry<'_>) {
    let Ok(entries) = fs::read_dir(local.join("panels")) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") { continue }
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else { continue };
        let Some(slot) = crate::typed::conversation(stem) else { continue };
        let Some(conv) = crate::stream::conversation(slot) else { continue };
        let Ok(bytes) = PanelStore::read_bytes(&path) else { continue };
        let fp = (bytes.len(), crc32fast::hash(&bytes));
        let Slot { carried, refused, fingerprint } = &mut seen.0[conv as usize];
        if carried.is_some() && refused.is_none() && *fingerprint == Some(fp) { continue }
        let Ok(mut snapshot) = PanelStore::parse_snapshot(&bytes) else { continue };
        let carried = match carried {
            Some(carried) => carried,
            last @ None => match crate::inbox::held_of(local, &held_key(slot)).and_then(|held| Ok(start(held, shown(local, slot)?))) {
                Ok(start) => last.insert(start),
                Err(err) => {
                    *fingerprint = None;
                    report(refused, slot, Some(format!("waits for the inbox and the game's save: {err}")));
                    continue;
                }
            },
        };
        let mut renumbered = false;
        let result = snapshot.encode(slot).and_then(|encoded| {
            if !snapshot.needs_number(&encoded.0, carried) { return Ok(encoded) }
            renumbered = true;
            snapshot = PanelStore::in_dir(local, slot)?.renumber(carried.0)?;
            snapshot.encode(slot)
        });
        let (msg, bytes) = match result {
            Ok(value) => value,
            Err(err) => {
                *fingerprint = None;
                report(refused, slot, Some(format!("not carried: {err}")));
                continue;
            }
        };
        report(refused, slot, None);
        *fingerprint = (!renumbered).then_some(fp);
        if snapshot.rev <= carried.0 { continue }
        *carried = (snapshot.rev, Some(msg.lua()));
        carry(held_key(slot), msg, snapshot.rev, (conv, crate::stream::Panel { rev: snapshot.rev, bytes }));
    }
}

/// The simulator's stream (`stream::sim_stream`) takes the daemon's pass; it
/// has no inbox, so only the stream carries.
pub(crate) fn sim_carry(seen: &mut Seen, stream: &mut dyn FnMut(u8, crate::stream::Panel)) {
    if let Ok(local) = wow_companion_settings::made_dir() {
        carry_new(&local, seen, &mut |_, _, _, (conv, panel)| stream(conv, panel));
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

    pub(crate) fn take_chat(&self, restore: bool) -> Option<(u32, String)> {
        self.take::<String>(restore).filter(|(_, body)| body.len() <= PREVIEW && !body.chars().any(|c| c.is_control() && c != '\n'))
    }
}

#[test]
fn panel_store_edits_are_atomic_slot_owned_and_polled() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l1").unwrap();
    let put = |args: &[&str], input: &str| {
        let args: Vec<_> = args.iter().map(|s| s.to_string()).collect();
        Edit::parse(Panel, &args).unwrap().submit_panel(&store, &mut input.as_bytes())
    };
    let mut seen = Seen::default();
    let poll = |seen: &mut Seen| {
        let (mut holds, mut streamed) = (Vec::new(), Vec::new());
        carry_new(dir, seen, &mut |key, msg, rev, stream| { holds.push((key, msg, rev)); streamed.push(stream) });
        (holds, streamed)
    };
    let check = |value: &Value, seen: &mut Seen| {
        let (holds, streamed) = poll(seen);
        assert_eq!((holds.len(), streamed.len()), (1, 1));
        let snapshot = store.latest().unwrap();
        assert_eq!(&snapshot.body, value);
        assert_eq!(holds[0], ("panel.l1".to_string(), snapshot.encode("l1").unwrap().0, snapshot.rev));
        assert_eq!(streamed[0], (1, crate::stream::Panel { rev: snapshot.rev, bytes: snapshot.encode("l1").unwrap().1 }));
        assert_eq!(poll(seen), (Vec::new(), Vec::new()), "a revision is carried once");
        snapshot
    };
    assert!(put(&["--title", "Empty"], "").is_err());
    put(&["--title", "First", "--add"], r#"{"kind":"map","map":1}"#).unwrap();
    let first = check(&json!({"title":"First","sections":[{"kind":"map","map":1}]}), &mut seen);
    put(&["--add"], r#"[{"kind":"map","map":2},{"kind":"page","to":"item:3"}]"#).unwrap();
    assert!(put(&["--to", "item:1", "--part", "Vendors"], "").is_err());
    put(&["--lead", "News", "--title", "Second"], "").unwrap();
    let mut page = json!({"title":"Second","lead":"News",
        "sections":[{"kind":"map","map":1},{"kind":"map","map":2},{"kind":"page","to":"item:3"}]});
    assert!(put(&["--add", "--title", "Lost"], r#"[{"kind":"map","map":0},{"kind":"bogus"}]"#)
        .unwrap_err().to_string().contains("bogus"));
    assert!(put(&["--add"], "[]").is_err());
    assert!(put(&[], "null").is_err());
    assert!(put(&[], &" ".repeat(panel::INPUT_LIMIT + 1)).is_err());
    assert_eq!(put(&["--add"], &json!({"kind":"page","to":"x".repeat(crate::wire::PANEL)}).to_string())
        .unwrap_err().kind(), io::ErrorKind::FileTooLarge);
    assert_eq!(check(&page, &mut seen).page, first.page, "edits keep the page");
    let path = dir.join("section.json");
    fs::write(&path, r#"{"kind":"map","map":4}"#).unwrap();
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| put(&["--add", "--file", path.to_str().unwrap()], "").unwrap());
        }
    });
    for _ in 0..4 { page["sections"].as_array_mut().unwrap().push(json!({"kind":"map","map":4})); }
    let edited = check(&page, &mut seen);
    put(&[], r#"{"to":"item:5"}"#).unwrap();
    let replaced = check(&json!({"to":"item:5"}), &mut seen);
    assert!(replaced.page > edited.rev, "a replace starts a page");
    put(&["--clear"], "").unwrap();
    let cleared = check(&Value::Null, &mut seen);
    assert!(!cleared.encode("l1").unwrap().0.has("body"));
    put(&["--to", "item:6"], "").unwrap();
    assert!(check(&json!({"to":"item:6"}), &mut seen).page > cleared.page, "a closed panel's next write starts a page");
    // a turn's write: both carriers name its job as the writer (a cancel freezes by it)
    store.replace(Source::Turn { job: 7, attempt: 1, at: None }, Some(json!({"to":"item:7"}))).unwrap().unwrap();
    let turned = check(&json!({"to":"item:7"}), &mut seen);
    assert_eq!((turned.job(), turned.writer()), (7, 7));
}

#[test]
fn a_starting_reader_carries_only_what_the_inbox_does_not_hold() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l1").unwrap();
    store.replace(Source::Idle, Some(json!({"to":"item:1"}))).unwrap();
    number(dir);
    let first = store.latest().unwrap();
    let rev = first.rev;
    crate::inbox::hold_in(dir, &held_key("l1"), first.encode("l1").unwrap().0, rev);
    let pass = || {
        let mut holds = Vec::new();
        carry_new(dir, &mut Seen::default(), &mut |_, _, rev, _| holds.push(rev));
        holds
    };
    assert_eq!(pass(), Vec::<u64>::new(), "the inbox holds that revision: a second hold of it would be a second value at one revision");
    // the file lost: its next write numbers past the inbox's (review N2), and is carried
    fs::remove_file(&store.file).unwrap();
    assert_eq!(store.replace(Source::Idle, Some(json!({"to":"item:2"}))).unwrap(), Some(0), "unnumbered");
    assert_eq!(pass(), [rev + 1]);
}

#[test]
fn a_lost_file_and_inbox_number_past_what_the_game_saved() {
    // review F6: with panels/<slot>.json and inbox.json both lost, the carrier numbers
    // past the game's saved revision; numbering past nothing would have every revision refused
    let dir = &crate::stream::fixtures().0;
    let addons = dir.join("Game").join("Interface").join("AddOns");
    let saved = dir.join("Game").join("WTF").join("Account").join("ACCOUNT").join("SavedVariables");
    fs::create_dir_all(&addons).unwrap();
    fs::create_dir_all(&saved).unwrap();
    fs::write(dir.join("settings.toml"), format!("addons = '{}'\n", addons.display())).unwrap();
    fs::write(saved.join(format!("{}.lua", crate::context::LINK)), "WowCompanionLinkDB = {\n}\n").unwrap();
    fs::write(saved.join(format!("{PANELS}.lua")),
        "WowCompanionPanelsDB = {\n[\"panels\"] = {\n[\"l1\"] = {\n[\"rev\"] = 40,\n},\n},\n}\n").unwrap();
    let panels = saved.join(format!("{PANELS}.lua"));
    let shown = fs::read(&panels).unwrap();
    // the game writing its save as the slot's first write is made: the write is kept, its carry waits
    fs::write(&panels, "WowCompanionPanelsDB = {
[\"panels\"] = {
").unwrap();
    let store = PanelStore::in_dir(dir, "l1").unwrap();
    assert_eq!(store.replace(Source::Idle, Some(json!({"to":"item:1"}))).unwrap(), Some(0), "written, unnumbered");
    let mut seen = Seen::default();
    let mut pass = || {
        let mut holds = Vec::new();
        carry_new(dir, &mut seen, &mut |key, _, rev, _| holds.push((key, rev)));
        holds
    };
    assert_eq!(pass(), [], "the carrier waits for the save");
    fs::write(&panels, shown).unwrap();
    assert_eq!(pass(), [("panel.l1".to_string(), 41)]);
    assert_eq!((store.latest().unwrap().rev, &store.latest().unwrap().body), (41, &json!({"to":"item:1"})));
    PanelStore::in_dir(dir, "l2").unwrap().replace(Source::Idle, None).unwrap();
    assert_eq!(pass(), [("panel.l2".to_string(), 1)], "a slot the game saved none for");
    // a starting carrier, the inbox lost, the game having saved the file's revision: nothing to carry
    fs::write(&panels, "WowCompanionPanelsDB = {
[\"panels\"] = {
[\"l1\"] = {
[\"rev\"] = 41,
},
[\"l2\"] = {
[\"rev\"] = 1,
},
},
}
").unwrap();
    let mut holds = Vec::new();
    carry_new(dir, &mut Seen::default(), &mut |_, _, rev, _| holds.push(rev));
    assert_eq!(holds, Vec::<u64>::new(), "a revision the game saved is carried again");
}

/// A carrier's pass with nowhere to carry: numbers the new files in `dir`.
#[cfg(test)]
fn number(dir: &Path) {
    carry_new(dir, &mut Seen::default(), &mut |_, _, _, _| {});
}

#[test]
fn a_revision_carried_with_another_value_is_renumbered_past_it() {
    // the file standing again at a revision the carrier took, with another value
    // (a copy of it put back, then written): carried as it stands, the game would
    // hold two values at one revision
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l1").unwrap();
    let mut seen = Seen::default();
    let mut pass = || {
        let mut holds = Vec::new();
        carry_new(dir, &mut seen, &mut |_, msg, rev, _| holds.push((rev, msg)));
        holds
    };
    store.replace(Source::Idle, Some(json!({"to":"item:1"}))).unwrap();
    assert_eq!(pass().len(), 1);
    let carried = store.latest().unwrap();
    assert_eq!(pass(), [], "an unchanged file is carried once");
    store.write(&Snapshot { body: json!({"to":"item:2"}), ..carried.clone() }).unwrap();
    let holds = pass();
    let now = store.latest().unwrap();
    assert_eq!((now.rev, now.page, &now.body), (carried.rev + 1, carried.rev + 1, &json!({"to":"item:2"})), "renumbered past the carried revision, a page of its own");
    assert_eq!(holds, [(carried.rev + 1, now.encode("l1").unwrap().0)]);
    store.write(&now).unwrap();
    assert_eq!(pass(), [], "the same value at the carried revision is the one carried");
}

#[test]
fn a_turn_s_writes_name_their_place_and_its_page_is_one() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l2").unwrap();
    let page = |n: u32| json!({"to": format!("item:{n}")});
    let at = |job, round, n| Source::Turn { job, attempt: 1, at: Some((round, n)) };
    let write = |source, n| store.replace(source, Some(page(n))).unwrap();
    write(at(7, 0, 1), 1).unwrap();
    number(dir);
    let first = store.latest().unwrap().rev;
    assert_eq!(write(at(7, 0, 1), 2), None, "a replayed write is no write");
    let turn = store.latest().unwrap();
    assert_eq!((turn.body.clone(), turn.page), (page(1), first));
    write(Source::Turn { job: 7, attempt: 1, at: None }, 3).unwrap();
    write(at(7, 0, 2), 4).unwrap();
    store.add(Source::Idle, Map::from_iter([("title".to_string(), json!("Idle"))])).unwrap();
    let edited = store.latest().unwrap();
    assert_eq!((edited.page, edited.body["to"].clone()), (first, json!("item:4")), "one page for the turn and its idle edits");
    assert_eq!(edited.job(), 7, "an idle edit leaves the page its turn's, live while it runs (review N6)");
    write(Source::Idle, 5).unwrap();
    let idle = store.latest().unwrap();
    assert!(idle.page > edited.page, "an idle replace starts a page");
    assert_eq!(write(at(7, 0, 2), 6), None);
    let back = write(at(7, 1, 0), 7).unwrap();
    assert_eq!(store.latest().unwrap().page, back, "the turn writing again after an idle page: a page of its own");
    // a turn that closes its panel and writes again: a page of its own (review B3)
    store.replace(at(7, 1, 1), None).unwrap();
    let reopened = write(at(7, 1, 2), 10).unwrap();
    assert_eq!(store.latest().unwrap().page, reopened, "a closed panel's next write starts a page");
    assert_eq!(store.latest().unwrap().job(), 7);
    let next = write(at(8, 0, 1), 8).unwrap();
    assert_eq!(store.latest().unwrap().page, next, "a new turn starts a page");
    assert_eq!(write(at(7, 9, 9), 9), None, "an older turn's write after a newer one's is no write");
    assert!(store.latest().unwrap().rev >= next);
}

#[test]
fn a_revision_names_its_writer_beside_its_page_s_owner() {
    // a cancel freezes what the cancelled job wrote, never its page (the player's
    // rule, 2026-12-16): an idle patch to that page is no write of its
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l2").unwrap();
    let turn = |round| Source::Turn { job: 7, attempt: 1, at: Some((round, 1)) };
    let first = store.replace(turn(0), Some(json!({"title":"T","sections":[{"id":"a","kind":"text","body":"x"}]}))).unwrap().unwrap();
    let written = |page, job, writer| {
        let now = store.latest().unwrap();
        assert_eq!((now.page, now.job(), now.writer()), (page, job, writer));
        let msg = now.encode("l2").unwrap().0.lua();
        assert!(msg.contains(&format!("job = {job},")) && msg.contains(&format!("writer = {writer}")), "the inbox carries both: {msg}");
    };
    written(first, 7, 7);
    store.patch(Source::Idle, Map::from_iter([("title".to_string(), json!("Idle"))]), vec![json!({"op":"upsert_section","section":{"id":"a","kind":"text","body":"y"}})]).unwrap();
    written(first, 7, 0);
    store.add(turn(1), Map::new()).unwrap();
    written(first, 7, 7);
}

#[test]
fn atomic_appends_and_launch_boundaries() {
    let dir = &crate::stream::fixtures().0;
    let put = |mut bytes: &[u8], append| Chat.file(dir, "l2", 42, 3).chat(Some(&mut bytes), append);
    let get = || Chat.file(dir, "l2", 42, 3).take_chat(false);
    put("\u{feff}a\r\n🚀".as_bytes(), false).unwrap();
    put(b"\t\0b", true).unwrap();
    assert!(Chat.file(dir, "l2", 42, 4).take_chat(false).is_none());
    assert_eq!(get(), Some((2, "a\n🚀  b".into())));
    assert_eq!(get(), None);
    assert!(Chat.file(dir, "l1", 42, 3).take_chat(true).is_none());
    assert!(Chat.file(dir, "l2", 43, 3).take_chat(true).is_none());
    std::thread::scope(|s| {
        for _ in 0..4 { s.spawn(|| put(b"!", true).unwrap()); }
    });
    assert_eq!(get(), Some((6, "a\n🚀  b!!!!".into())));
    let full = "🚀".repeat(PREVIEW / 4);
    put(full.as_bytes(), false).unwrap();
    assert!(put(b"x", true).is_err());
    assert!(put(&vec![b'x'; PREVIEW + 1], false).is_err());
    assert_eq!(get(), Some((7, full)));
    Chat.file(dir, "l2", 42, 3).chat(None, false).unwrap();
    assert_eq!(get(), Some((8, String::new())));
    put(b"fresh", true).unwrap();
    assert_eq!(get(), Some((9, "fresh".into())));
}

#[test]
fn panel_store_patch_supports_all_keyed_ops_and_rejects_invalid_mutations() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "r1").unwrap();
    let hdr = |title: &str, lead: &str| {
        let mut m = Map::new();
        m.insert("title".into(), json!(title));
        m.insert("lead".into(), json!(lead));
        m
    };

    // Patching an empty/non-existent panel with a destructive op fails cleanly
    assert!(store.patch(Source::Idle, Map::new(), vec![json!({"op":"remove_section","id":"missing"})]).is_err());
    assert!(store.patch(Source::Idle, Map::new(), vec![]).is_err());

    // Seed initial panel via upsert_section + headers on an empty store
    store.patch(Source::Idle, hdr("Run", "Starting"), vec![
        json!({"op":"upsert_section","section":{"kind":"text","id":"intro","body":"Step 0"}}),
        json!({"op":"upsert_section","section":{"kind":"plan","id":"plan","steps":[
            {"id":"s1","label":"Gather","state":"running","progress":{"n":1,"total":4}},
            {"id":"s2","label":"Craft","state":"queued"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"list","id":"items","entries":[
            {"id":"e1","text":"Ore","right":"10g"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"facts","id":"facts","rows":[
            {"kind":"text","id":"f1","label":"Zone","value":"Tanaris"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"summary","id":"sum","items":[
            {"id":"k1","label":"Gold","value":"500g"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"table","id":"tbl","columns":[{"title":"Name"}],"rows":[
            {"id":"r1","cells":["Alpha"]}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"actions","id":"act","buttons":[
            {"id":"b1","label":"Go","to":"item:10620"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"widget","id":"w1","name":"ah_ticker","data":r#"{"count":1,"stale":false}"#}}),
    ]).unwrap();

    // upsert_section before/after + in-place update + all 6 section kinds for upsert_item / remove_item + widget_data merge/replace
    store.patch(Source::Idle, hdr("Run", "Updated"), vec![
        // Insert banner before "intro"
        json!({"op":"upsert_section","before":"intro","section":{"kind":"text","id":"banner","body":"Live","tone":"gold"}}),
        // Insert footer after "intro"
        json!({"op":"upsert_section","after":"intro","section":{"kind":"text","id":"after_intro","body":"Mid"}}),
        // Update "intro" in place
        json!({"op":"upsert_section","section":{"kind":"text","id":"intro","body":"Step 1","tone":"good"}}),
        // Remove "after_intro"
        json!({"op":"remove_section","id":"after_intro"}),
        // upsert_item across all 6 item-bearing kinds
        json!({"op":"upsert_item","section_id":"plan","item":{"id":"s1","label":"Gather","state":"done","progress":{"n":4,"total":4}}}),
        json!({"op":"remove_item","section_id":"plan","id":"s2"}),
        json!({"op":"upsert_item","section_id":"items","item":{"id":"e2","text":"Bars","right":"25g"}}),
        json!({"op":"upsert_item","section_id":"facts","item":{"id":"f2","kind":"ratio","label":"Done","n":4,"total":4,"bar":true}}),
        json!({"op":"upsert_item","section_id":"sum","item":{"id":"k1","label":"Gold","value":"620g","tone":"good"}}),
        json!({"op":"upsert_item","section_id":"tbl","item":{"id":"r2","cells":["Beta"]}}),
        json!({"op":"upsert_item","section_id":"act","item":{"id":"b2","label":"Ping","macro":"/wave"}}),
        // widget_data shallow merge preserves `stale` and updates `count`
        json!({"op":"widget_data","id":"w1","merge":true,"data":r#"{"count":5,"rate":1.5}"#}),
    ]).unwrap();

    let page = store.latest().unwrap().body;
    let sections = page["sections"].as_array().unwrap();
    assert_eq!(page["title"], "Run");
    assert_eq!(page["lead"], "Updated");
    assert_eq!(sections[0]["id"], "banner");
    assert_eq!(sections[1]["id"], "intro");
    assert_eq!(sections[1]["body"], "Step 1");
    assert!(!sections.iter().any(|s| s["id"] == "after_intro"));
    assert_eq!(sections.iter().find(|s| s["id"] == "plan").unwrap()["steps"].as_array().unwrap().len(), 1);
    assert_eq!(sections.iter().find(|s| s["id"] == "items").unwrap()["entries"].as_array().unwrap().len(), 2);
    assert_eq!(sections.iter().find(|s| s["id"] == "facts").unwrap()["rows"].as_array().unwrap().len(), 2);
    assert_eq!(sections.iter().find(|s| s["id"] == "sum").unwrap()["items"][0]["value"], "620g");
    assert_eq!(sections.iter().find(|s| s["id"] == "tbl").unwrap()["rows"].as_array().unwrap().len(), 2);
    assert_eq!(sections.iter().find(|s| s["id"] == "act").unwrap()["buttons"].as_array().unwrap().len(), 2);
    let w1_data: Value = serde_json::from_str(
        sections.iter().find(|s| s["id"] == "w1").unwrap()["data"].as_str().unwrap()
    ).unwrap();
    assert_eq!(w1_data, json!({"count":5,"stale":false,"rate":1.5}));

    // widget_data replace drops old keys
    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"widget_data","id":"w1","data":r#"{"only":42}"#}),
    ]).unwrap();
    let page = store.latest().unwrap().body;
    assert_eq!(
        page["sections"].as_array().unwrap().iter().find(|s| s["id"] == "w1").unwrap()["data"],
        json!(r#"{"only":42}"#)
    );
    // Wire round-trip check (widget.data decodes as a table on the wire)
    let mut expected = page.clone();
    expected["sections"].as_array_mut().unwrap().iter_mut().find(|s| s["id"] == "w1").unwrap()["data"] = json!({"only":42});
    assert_eq!(crate::wire::tests::round_trip_page(&page), expected);

    // Multi-view panel: upsert_view, remove_view, and view_id-targeted section/item/widget ops
    store.replace(Source::Idle, Some(json!({
        "title": "Views",
        "views": [
            {"id":"v1","label":"One","sections":[{"kind":"widget","id":"vw","name":"ticker","data":r#"{"n":1}"#}]},
            {"id":"v2","label":"Two","to":"item:10620"}
        ]
    }))).unwrap();
    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_section","view_id":"v1","section":{"kind":"text","id":"vt","body":"Inside v1"}}),
        json!({"op":"widget_data","view_id":"v1","id":"vw","merge":true,"data":r#"{"extra":"ok"}"#}),
        json!({"op":"upsert_view","view":{"id":"v3","label":"Three","lead":"Added","to":"item:12363"}}),
        json!({"op":"remove_view","id":"v2"}),
    ]).unwrap();
    let vpage = store.latest().unwrap().body;
    let views = vpage["views"].as_array().unwrap();
    assert_eq!(views.len(), 2);
    assert_eq!(views[0]["id"], "v1");
    let vw_data: Value = serde_json::from_str(views[0]["sections"][0]["data"].as_str().unwrap()).unwrap();
    assert_eq!(vw_data, json!({"n":1,"extra":"ok"}));
    assert_eq!(views[0]["sections"][1]["id"], "vt");
    assert_eq!(views[1]["id"], "v3");
    let mut vexpected = vpage.clone();
    vexpected["views"][0]["sections"][0]["data"] = json!({"n":1,"extra":"ok"});
    assert_eq!(crate::wire::tests::round_trip_page(&vpage), vexpected);

    // Error cases leave the stored snapshot unchanged
    let rev_before = store.latest().unwrap().rev;
    for bad in [
        vec![json!({"op":"bogus"})],
        vec![json!({"op":"upsert_section","view_id":"v1","section":{"kind":"text","body":"No id"}})],
        vec![json!({"op":"remove_section","view_id":"v1"})],
        vec![json!({"op":"upsert_item","view_id":"v1","section_id":"vt","item":{"id":"x"}})],
        vec![json!({"op":"widget_data","view_id":"v1","id":"vt","data":r#"{"a":1}"#})],
        vec![json!({"op":"widget_data","view_id":"v1","id":"vw","data":r#"{"BadKey":1}"#})],
        vec![json!({"op":"upsert_view","view":{"label":"No id","to":"item:1"}})],
        vec![json!({"op":"remove_view","id":"v1"}), json!({"op":"remove_view","id":"v3"})],
    ] {
        assert!(store.patch(Source::Idle, Map::new(), bad).is_err());
    }
    assert_eq!(store.latest().unwrap().rev, rev_before);

    // Cleared panel rejects patch that leaves an invalid page
    store.replace(Source::Idle, None).unwrap();
    assert!(store.patch(Source::Idle, Map::new(), vec![json!({"op":"remove_view","id":"v1"})]).is_err());
}

#[test]
fn panel_store_patch_supports_timeline_upsert_and_remove_item() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "r2").unwrap();

    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_section","section":{
            "kind":"timeline","id":"tl","label":"Raid","meta":"2 stops",
            "stops":[
                {"id":"s1","label":"Buffs","time":"19:00","state":"running"},
                {"id":"s2","label":"Pull","time":"19:20","state":"queued"}
            ]
        }})
    ]).unwrap();

    // Update s1 in place, append s3, remove s2
    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s1","label":"Buffs","time":"19:00","state":"done"}}),
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s3","label":"Boss","time":"19:30","state":"running"}}),
        json!({"op":"remove_item","section_id":"tl","id":"s2"}),
    ]).unwrap();

    let page = store.latest().unwrap().body;
    let stops = page["sections"][0]["stops"].as_array().unwrap();
    assert_eq!(stops.len(), 2);
    assert_eq!(stops[0]["state"], "done");
    assert_eq!(stops[1]["id"], "s3");
    assert_eq!(crate::wire::tests::round_trip_page(&page), page);

    // Invalid stop upsert or removing all stops fails cleanly and preserves revision
    let rev = store.latest().unwrap().rev;
    assert!(store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s1","label":"   "}})
    ]).is_err());
    assert!(store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"remove_item","section_id":"tl","id":"s1"}),
        json!({"op":"remove_item","section_id":"tl","id":"s3"}),
    ]).is_err());
    assert_eq!(store.latest().unwrap().rev, rev);
}

#[test]
fn panel_store_requires_a_conversation_before_opening_its_file() {
    let dir = &crate::stream::fixtures().0;
    for invalid in ["r3", "say"] {
        assert!(PanelStore::in_dir(dir, invalid).is_err());
    }
    assert!(!dir.join("panels").exists());
}

#[test]
fn panel_store_patch_preserves_and_updates_section_weights_and_rejects_text_style() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "").unwrap();

    // Adjacent leads share a stage, followed by open flow and aside.
    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_section","section":{"kind":"facts","id":"build","weight":"lead","rows":[
            {"kind":"ratio","id":"pass","label":"Controller pass","n":3,"total":4,"bar":true}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"summary","id":"tests","weight":"lead","items":[
            {"id":"t1","label":"Tests","value":"48 / 48","tone":"good"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"plan","id":"steps","style":"ledger","steps":[
            {"id":"p1","label":"Verify"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"timeline","id":"log","weight":"aside","stops":[
            {"id":"m1","label":"Started","time":"19:00","state":"done"}
        ]}}),
        json!({"op":"upsert_section","section":{"kind":"text","id":"verdict","weight":"lead","body":"Ready to ship."}}),
        json!({"op":"upsert_section","section":{"kind":"widget","id":"spark","weight":"aside","name":"ah_ticker","data":r#"{"n":1}"#}}),
    ]).unwrap();

    // Patching an item or widget_data keeps the owning section's weight; upserting a section updates weight and order.
    store.patch(Source::Idle, Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tests","item":{"id":"t1","label":"Tests","value":"49 / 49","tone":"good"}}),
        json!({"op":"widget_data","id":"spark","merge":true,"data":r#"{"n":2}"#}),
        json!({"op":"upsert_section","before":"tests","section":{"kind":"text","id":"divider","body":"Splits the lead run"}}),
        json!({"op":"upsert_section","section":{"kind":"text","id":"verdict","body":"Demoted to open flow"}}),
    ]).unwrap();

    let page = store.latest().unwrap().body;
    let sections = page["sections"].as_array().unwrap();
    assert_eq!(sections[0]["id"], "build");
    assert_eq!(sections[0]["weight"], "lead");
    assert_eq!(sections[1]["id"], "divider");
    assert!(sections[1].get("weight").is_none());
    assert_eq!(sections[2]["id"], "tests");
    assert_eq!(sections[2]["weight"], "lead");
    assert_eq!(sections[2]["items"][0]["value"], "49 / 49");
    assert_eq!(sections[4]["id"], "log");
    assert_eq!(sections[4]["weight"], "aside");
    assert_eq!(sections[5]["id"], "verdict");
    assert!(sections[5].get("weight").is_none());
    assert_eq!(sections[6]["id"], "spark");
    assert_eq!(sections[6]["weight"], "aside");
    let mut expected = page.clone();
    expected["sections"][6]["data"] = json!({"n": 2});
    assert_eq!(crate::wire::tests::round_trip_page(&page), expected);

    // Invalid weight or removed text.style fails cleanly without advancing revision.
    let rev = store.latest().unwrap().rev;
    for bad in [
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad1","body":"Hi","style":"plaque"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad2","body":"Hi","style":"plain"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad3","body":"Hi","weight":"normal"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"actions","id":"bad4","weight":"loud","buttons":[{"label":"Go","to":"item:1"}]}})],
    ] {
        assert!(store.patch(Source::Idle, Map::new(), bad).is_err());
    }
    assert_eq!(store.latest().unwrap().rev, rev);
}

#[test]
fn panel_draft_update_keeps_idle_page_and_skips_identical_writes() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "c2").unwrap();
    let put = |args: &[&str], input: &str| {
        let args: Vec<_> = args.iter().map(|s| s.to_string()).collect();
        Edit::parse(Panel, &args).unwrap().submit_panel(&store, &mut input.as_bytes())
    };
    assert!(Edit::parse(Panel, &["--update".into(), "--add".into()]).is_none());
    assert!(Edit::parse(Panel, &["--update".into(), "--title".into(), "X".into()]).is_none());

    let mut seen = Seen::default();
    let mut pass = || {
        let mut carried = Vec::new();
        carry_new(dir, &mut seen, &mut |_, _, rev, _| carried.push(rev));
        carried
    };

    put(&["--update"], r#"{"title":"WC Orch","sections":[{"id":"s","kind":"text","body":"v1"}]}"#).unwrap();
    assert_eq!(pass(), [1]);
    let first = store.latest().unwrap();
    assert_eq!((first.rev, first.page), (1, 1));

    // Identical body is a no-op: no rev bump, nothing new to carry.
    put(&["--update"], r#"{"title":"WC Orch","sections":[{"id":"s","kind":"text","body":"v1"}]}"#).unwrap();
    assert_eq!(store.latest().unwrap().rev, 1);
    assert_eq!(pass(), Vec::<u64>::new());

    // Changed body updates the same idle page in place.
    put(&["--update"], r#"{"title":"WC Orch","sections":[{"id":"s","kind":"text","body":"v2"}]}"#).unwrap();
    assert_eq!(pass(), [2]);
    let second = store.latest().unwrap();
    assert_eq!((second.rev, second.page), (2, 1), "--update keeps the existing idle page");
    assert_eq!(pass(), Vec::<u64>::new(), "unchanged fingerprint skips carrying");

    // After a clear, --update starts a fresh page.
    put(&["--clear"], "").unwrap();
    assert_eq!(pass(), [3]);
    put(&["--update"], r#"{"title":"WC Orch","sections":[{"id":"s","kind":"text","body":"v3"}]}"#).unwrap();
    assert_eq!(pass(), [4]);
    let reopened = store.latest().unwrap();
    assert_eq!((reopened.rev, reopened.page), (4, 4));

    // Over a turn-owned panel, an idle --update starts its own idle page rather than mutating the turn's.
    store.replace(Source::Turn { job: 9, attempt: 1, at: None }, Some(json!({"to":"item:9"}))).unwrap();
    assert_eq!(pass(), [5]);
    put(&["--update"], r#"{"title":"WC Orch","sections":[{"id":"s","kind":"text","body":"v4"}]}"#).unwrap();
    assert_eq!(pass(), [6]);
    let after_turn = store.latest().unwrap();
    assert_eq!((after_turn.rev, after_turn.page, after_turn.job()), (6, 6, 0));
}
