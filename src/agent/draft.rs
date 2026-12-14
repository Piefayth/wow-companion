//! Live chat previews belong to one running launch. Live panels belong to a
//! conversation slot (`panels/<slot>.json`) and may be updated anytime by any
//! conversation, subagent or external tool.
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

    fn submit_chat(self, file: &Draft, stdin: &mut dyn Read) -> io::Result<()> {
        let mut source = self.file.map(fs::File::open).transpose()?;
        let input: &mut dyn Read = match &mut source { Some(f) => f, None => stdin };
        file.chat(if self.clear { None } else { Some(input) }, self.append)
    }

    fn submit_panel(self, store: &PanelStore, stdin: &mut dyn Read) -> io::Result<()> {
        let mut source = self.file.map(fs::File::open).transpose()?;
        let input: &mut dyn Read = match &mut source { Some(f) => f, None => stdin };
        if self.clear {
            store.replace(None)?;
            return Ok(());
        }
        if !self.append && self.headers.is_empty() {
            store.replace(Some(read_json(input)?))?;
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
        store.add(fields)?;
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

    pub(super) fn file(self, dir: &Path, slot: &str, job: u64, attempt: u32) -> Draft {
        let name = match self { Chat => "chat", Panel => "panel" };
        Draft { file: dir.join(format!("{name}-{attempt}.json")), launch: launch(slot, job, attempt) }
    }
}

fn panels_dir() -> io::Result<PathBuf> {
    let dir = wow_companion_settings::made_dir()?.join("panels");
    fs::create_dir_all(&dir)?;
    Ok(dir)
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
    Ok(PanelStore::in_dir(&panels_dir()?, slot))
}

/// Slot-owned live panel state on disk (`panels/<slot>.json`).
pub(crate) struct PanelStore {
    file: PathBuf,
}

impl PanelStore {
    pub(crate) fn in_dir(dir: &Path, slot: &str) -> Self {
        let key = wow_companion_voice::Slot::named(slot);
        Self { file: dir.join(format!("{key}.json")) }
    }

    fn read_snapshot(path: &Path) -> io::Result<(u32, Value)> {
        let file = fs::File::open(path)?;
        let (rev, body): (u32, Value) =
            serde_json::from_reader(io::BufReader::new(file.take((panel::INPUT_LIMIT + 128) as u64)))?;
        if rev == 0 {
            return Err(io::Error::other("invalid panel revision"));
        }
        Ok((rev, body))
    }

    pub(crate) fn latest(&self) -> io::Result<(u32, Value)> {
        Self::read_snapshot(&self.file)
    }

    pub(crate) fn revision(&self) -> u32 {
        self.latest().map_or(0, |(rev, _)| rev)
    }

    fn update(&self, merge: impl FnOnce(Value) -> io::Result<Value>) -> io::Result<u32> {
        if let Some(parent) = self.file.parent() {
            fs::create_dir_all(parent)?;
        }
        let lock = fs::File::options().create(true).write(true).truncate(false).open(self.file.with_extension("lock"))?;
        lock.lock()?;
        let (rev, body) = match self.latest() {
            Err(e) if e.kind() == io::ErrorKind::NotFound => (0, Value::Null),
            other => other?,
        };
        let next = rev.checked_add(1).ok_or_else(|| io::Error::other("panel revisions exhausted"))?;
        let body = merge(body)?;
        let bytes = serde_json::to_vec(&(next, &body))?;
        if bytes.len() > panel::INPUT_LIMIT + 128 {
            return Err(io::Error::other("panel snapshot exceeds 64 KiB"));
        }
        wow_companion_settings::replace_file(&self.file, bytes)?;
        Ok(next)
    }

    pub(crate) fn add(&self, fields: Map<String, Value>) -> io::Result<u32> {
        self.update(|mut page| {
            if page.is_null() { page = json!({}); }
            if !page.is_object() { return Err(io::Error::other("expected a panel object")); }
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

    pub(crate) fn replace(&self, page: Option<Value>) -> io::Result<u32> {
        if let Some(value) = &page { panel::draft(value)?; }
        self.update(|_| Ok(page.unwrap_or(Value::Null)))
    }

    pub(crate) fn patch(&self, headers: Map<String, Value>, ops: Vec<Value>) -> io::Result<u32> {
        if ops.is_empty() {
            return Err(io::Error::other("patch: expected at least one operation"));
        }
        self.update(|mut page| {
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
            panel::draft(&page)?;
            Ok(page)
        })
    }

    /// If this slot's panel was updated since `since_rev`, return a Mail fallback
    /// message for turns ending while sound is off or combat holds the stream.
    pub(super) fn final_since(&self, since_rev: u32) -> Option<crate::message::Msg> {
        let (rev, page) = self.latest().ok()?;
        if rev <= since_rev || page.is_null() {
            return None;
        }
        let msg = panel::inbox(&page, "panel");
        (!msg.has("issues")).then_some(msg)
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

/// Read all slot panels on disk whose revision exceeds `seen[conv]`.
/// Used by the stream worker to pick up updates from any process (MCP, CLI, subagents).
pub(crate) fn poll_panels(seen: &mut [u32]) -> Vec<(u8, Vec<u8>)> {
    let Ok(dir) = panels_dir() else { return Vec::new() };
    poll_panels_in(&dir, seen)
}

pub(crate) fn poll_panels_in(dir: &Path, seen: &mut [u32]) -> Vec<(u8, Vec<u8>)> {
    let Ok(entries) = fs::read_dir(dir) else { return Vec::new() };
    let mut updates = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") { continue }
        let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else { continue };
        let Some(slot) = crate::typed::conversation(stem) else { continue };
        let Some(conv) = crate::stream::conversation(slot) else { continue };
        let Ok((rev, page)) = PanelStore::read_snapshot(&path) else { continue };
        if rev <= seen[conv as usize] { continue }
        let bytes = if page.is_null() {
            Vec::new()
        } else {
            let Ok(encoded) = panel::draft(&page) else { continue };
            encoded
        };
        seen[conv as usize] = rev;
        updates.push((conv, bytes));
    }
    updates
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
}

#[test]
fn panel_store_edits_are_atomic_slot_owned_and_polled() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "l1");
    let put = |args: &[&str], input: &str| {
        let args: Vec<_> = args.iter().map(|s| s.to_string()).collect();
        Edit::parse(Panel, &args).unwrap().submit_panel(&store, &mut input.as_bytes())
    };
    let mut seen = vec![0u32; crate::stream::CONVERSATIONS];
    let check = |value: &Value, seen: &mut [u32]| {
        let updates = poll_panels_in(dir, seen);
        assert_eq!(updates.len(), 1);
        assert_eq!(updates[0], (1, panel::draft(value).unwrap()));
        assert!(poll_panels_in(dir, seen).is_empty());
    };
    assert!(put(&["--title", "Empty"], "").is_err());
    put(&["--title", "First", "--add"], r#"{"kind":"map","map":1}"#).unwrap();
    check(&json!({"title":"First","sections":[{"kind":"map","map":1}]}), &mut seen);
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
    assert_eq!(put(&["--add"], &json!({"kind":"page","to":"x".repeat(crate::stream::PANEL)}).to_string())
        .unwrap_err().kind(), io::ErrorKind::FileTooLarge);
    check(&page, &mut seen);
    let path = dir.join("section.json");
    fs::write(&path, r#"{"kind":"map","map":4}"#).unwrap();
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| put(&["--add", "--file", path.to_str().unwrap()], "").unwrap());
        }
    });
    for _ in 0..4 { page["sections"].as_array_mut().unwrap().push(json!({"kind":"map","map":4})); }
    check(&page, &mut seen);
    put(&[], r#"{"to":"item:5"}"#).unwrap();
    check(&json!({"to":"item:5"}), &mut seen);
    put(&["--clear"], "").unwrap();
    let cleared = poll_panels_in(dir, &mut seen);
    assert_eq!(cleared, vec![(1, Vec::new())]);
    put(&["--to", "item:6"], "").unwrap();
    check(&json!({"to":"item:6"}), &mut seen);
}

#[test]
fn only_a_complete_final_page_or_close_supersedes_slot_panel_updates() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "r2");
    let start = store.revision();
    let page = json!({"sections":[{"kind":"live","values":[{"kind":"quest","id":4742},{"kind":"bag_count","id":12336,"need":1}]}]});
    store.replace(Some(page.clone())).unwrap();
    let finish = |answer: Value| super::spoken(&answer, store.final_since(start)).unwrap().inbox;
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
        assert_eq!(finish(json!({"say":"ok","steps":[{"kind":"panel","panel":broken}]})), expected);
    }
    assert_eq!(finish(json!({"say":"ok"})), expected);
    assert!(finish(json!({"say":"ok","steps":[{"kind":"panel","close":true}]})).unwrap().has("close"));
    let replacement = json!({"to":"quest:4743"});
    assert_eq!(finish(json!({"say":"ok","panel":replacement})), Some(panel::inbox(&replacement, "panel")));
    store.replace(None).unwrap();
    assert_eq!(finish(json!({"say":"ok","steps":[]})), None);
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
    let store = PanelStore::in_dir(dir, "r1");
    let hdr = |title: &str, lead: &str| {
        let mut m = Map::new();
        m.insert("title".into(), json!(title));
        m.insert("lead".into(), json!(lead));
        m
    };

    // Patching an empty/non-existent panel with a destructive op fails cleanly
    assert!(store.patch(Map::new(), vec![json!({"op":"remove_section","id":"missing"})]).is_err());
    assert!(store.patch(Map::new(), vec![]).is_err());

    // Seed initial panel via upsert_section + headers on an empty store
    store.patch(hdr("Run", "Starting"), vec![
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
    store.patch(hdr("Run", "Updated"), vec![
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

    let (_, page) = store.latest().unwrap();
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
    store.patch(Map::new(), vec![
        json!({"op":"widget_data","id":"w1","data":r#"{"only":42}"#}),
    ]).unwrap();
    let (_, page) = store.latest().unwrap();
    assert_eq!(
        page["sections"].as_array().unwrap().iter().find(|s| s["id"] == "w1").unwrap()["data"],
        json!(r#"{"only":42}"#)
    );
    // Wire round-trip check (widget.data decodes as a table on the wire)
    let encoded = panel::draft(&page).unwrap();
    let mut expected = page.clone();
    expected["sections"].as_array_mut().unwrap().iter_mut().find(|s| s["id"] == "w1").unwrap()["data"] = json!({"only":42});
    assert_eq!(panel::decode_wire(&encoded).unwrap(), expected);

    // Multi-view panel: upsert_view, remove_view, and view_id-targeted section/item/widget ops
    store.replace(Some(json!({
        "title": "Views",
        "views": [
            {"id":"v1","label":"One","sections":[{"kind":"widget","id":"vw","name":"ticker","data":r#"{"n":1}"#}]},
            {"id":"v2","label":"Two","to":"item:10620"}
        ]
    }))).unwrap();
    store.patch(Map::new(), vec![
        json!({"op":"upsert_section","view_id":"v1","section":{"kind":"text","id":"vt","body":"Inside v1"}}),
        json!({"op":"widget_data","view_id":"v1","id":"vw","merge":true,"data":r#"{"extra":"ok"}"#}),
        json!({"op":"upsert_view","view":{"id":"v3","label":"Three","lead":"Added","to":"item:12363"}}),
        json!({"op":"remove_view","id":"v2"}),
    ]).unwrap();
    let (_, vpage) = store.latest().unwrap();
    let views = vpage["views"].as_array().unwrap();
    assert_eq!(views.len(), 2);
    assert_eq!(views[0]["id"], "v1");
    let vw_data: Value = serde_json::from_str(views[0]["sections"][0]["data"].as_str().unwrap()).unwrap();
    assert_eq!(vw_data, json!({"n":1,"extra":"ok"}));
    assert_eq!(views[0]["sections"][1]["id"], "vt");
    assert_eq!(views[1]["id"], "v3");
    let mut vexpected = vpage.clone();
    vexpected["views"][0]["sections"][0]["data"] = json!({"n":1,"extra":"ok"});
    assert_eq!(panel::decode_wire(&panel::draft(&vpage).unwrap()).unwrap(), vexpected);

    // Error cases leave the stored snapshot unchanged
    let rev_before = store.revision();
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
        assert!(store.patch(Map::new(), bad).is_err());
    }
    assert_eq!(store.revision(), rev_before);

    // Cleared panel rejects patch that leaves an invalid page
    store.replace(None).unwrap();
    assert!(store.patch(Map::new(), vec![json!({"op":"remove_view","id":"v1"})]).is_err());
}

#[test]
fn panel_store_patch_supports_timeline_upsert_and_remove_item() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "r2");

    store.patch(Map::new(), vec![
        json!({"op":"upsert_section","section":{
            "kind":"timeline","id":"tl","label":"Raid","meta":"2 stops",
            "stops":[
                {"id":"s1","label":"Buffs","time":"19:00","state":"running"},
                {"id":"s2","label":"Pull","time":"19:20","state":"queued"}
            ]
        }})
    ]).unwrap();

    // Update s1 in place, append s3, remove s2
    store.patch(Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s1","label":"Buffs","time":"19:00","state":"done"}}),
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s3","label":"Boss","time":"19:30","state":"running"}}),
        json!({"op":"remove_item","section_id":"tl","id":"s2"}),
    ]).unwrap();

    let (_, page) = store.latest().unwrap();
    let stops = page["sections"][0]["stops"].as_array().unwrap();
    assert_eq!(stops.len(), 2);
    assert_eq!(stops[0]["state"], "done");
    assert_eq!(stops[1]["id"], "s3");
    assert_eq!(panel::decode_wire(&panel::draft(&page).unwrap()).unwrap(), page);

    // Invalid stop upsert or removing all stops fails cleanly and preserves revision
    let rev = store.revision();
    assert!(store.patch(Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tl","item":{"id":"s1","label":"   "}})
    ]).is_err());
    assert!(store.patch(Map::new(), vec![
        json!({"op":"remove_item","section_id":"tl","id":"s1"}),
        json!({"op":"remove_item","section_id":"tl","id":"s3"}),
    ]).is_err());
    assert_eq!(store.revision(), rev);
}

#[test]
fn panel_store_patch_preserves_and_updates_section_weights_and_rejects_text_style() {
    let dir = &crate::stream::fixtures().0;
    let store = PanelStore::in_dir(dir, "r3");

    // Adjacent leads share a stage, followed by open flow and aside.
    store.patch(Map::new(), vec![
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
    store.patch(Map::new(), vec![
        json!({"op":"upsert_item","section_id":"tests","item":{"id":"t1","label":"Tests","value":"49 / 49","tone":"good"}}),
        json!({"op":"widget_data","id":"spark","merge":true,"data":r#"{"n":2}"#}),
        json!({"op":"upsert_section","before":"tests","section":{"kind":"text","id":"divider","body":"Splits the lead run"}}),
        json!({"op":"upsert_section","section":{"kind":"text","id":"verdict","body":"Demoted to open flow"}}),
    ]).unwrap();

    let (_, page) = store.latest().unwrap();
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
    assert_eq!(panel::decode_wire(&panel::draft(&page).unwrap()).unwrap(), expected);

    // Invalid weight or removed text.style fails cleanly without advancing revision.
    let rev = store.revision();
    for bad in [
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad1","body":"Hi","style":"plaque"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad2","body":"Hi","style":"plain"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"text","id":"bad3","body":"Hi","weight":"normal"}})],
        vec![json!({"op":"upsert_section","section":{"kind":"actions","id":"bad4","weight":"loud","buttons":[{"label":"Go","to":"item:1"}]}})],
    ] {
        assert!(store.patch(Map::new(), bad).is_err());
    }
    assert_eq!(store.revision(), rev);
}
