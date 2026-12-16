//! The same field lists describe a tool and compile its argv. Scripts run through
//! `settings::tool`. Live profession reads (`plan.py`, `crafts.py --known`) stay in the shell.
use super::{Call, LIMIT, Tool, result, run_tool};
use serde_json::{Map, Value, json};
use std::{io::{self, BufRead, Read, Write}, sync::mpsc, time::{Duration, Instant}};
use wow_companion_settings::{self as settings, platform};

#[derive(Clone, Copy)]
enum Kind {
    Text, Name, Names, OneOrMany, Ids, Strings, House, Rank, Journal, Bool,
    Positive, Count, Demand, Hours, Probability,
}
use Kind::*;

#[derive(Clone, Copy)]
struct Field {
    key: &'static str,
    kind: Kind,
    required: bool,
    position: Position,
}

#[derive(Clone, Copy)]
enum Position { Positional, Option, Filter }

fn arg(key: &'static str, kind: Kind) -> Field {
    Field { key, kind, required: true, position: Position::Positional }
}

fn opt(key: &'static str, kind: Kind) -> Field {
    Field { required: false, ..arg(key, kind) }
}

fn flag(key: &'static str, kind: Kind) -> Field {
    Field { position: Position::Option, ..opt(key, kind) }
}

fn required_flag(key: &'static str, kind: Kind) -> Field {
    Field { required: true, ..flag(key, kind) }
}

struct Mode {
    name: &'static str,
    script: &'static str,
    prefix: Vec<&'static str>,
    fields: Vec<Field>,
}

fn mode(name: &'static str, script: &'static str, prefix: Vec<&'static str>, fields: Vec<Field>) -> Mode {
    Mode { name, script, prefix, fields }
}

struct Spec {
    description: &'static str,
    selector: Option<&'static str>,
    default: Option<&'static str>,
    modes: Vec<Mode>,
}

fn spec(tool: Tool) -> Spec {
    let mut modes = Vec::new();
    let mut selector = Some("mode");
    let default = None;
    let description = match tool {
        Tool::Harvest => {
            selector = Some("action");
            modes.push(mode("quest", "harvest.py", vec!["quest"], vec![
                opt("query", Name), opt("ids", Ids), flag("blizzard", Bool),
            ]));
            for action in ["rates","vendors","stock","trainers","handins","vignettes","questgivers","offers","taxis","pois","respawns","edges"] {
                modes.push(mode(action, "harvest.py", vec![action], vec![opt("ids", Ids)]));
            }
            for action in ["recipes","quests","reps"] {
                modes.push(mode(action, "harvest.py", vec![action], vec![opt("character", Text)]));
            }
            for action in ["path","measure","compare"] {
                modes.push(mode(action, "harvest.py", vec![action], vec![]));
            }
            "Personal observations. Use compendium_lookup for quest instructions and objectives. For personal quest history supply query (title or ID) or ids. blizzard adds a network request for published requirements. questgivers takes map or quest IDs, offers takes NPC, object or quest IDs. Filter recipes/quests/reps by character."
        }
        Tool::Recipe => {
            for name in ["recipe","uses","makes","item"] {
                modes.push(mode(name, "recipes.py", vec![name], vec![arg("query", Name)]));
            }
            "Look up a recipe, crafts using or making an item, or item requirements and vendors by name or ID."
        }
        Tool::Combat => {
            selector = None;
            modes.push(mode("creature", "combatlog.py", vec!["creature"], vec![arg("query", Name)]));
            "Recorded health and spells for a creature ID or name."
        }
        Tool::Market => {
            modes.push(mode("board", "market.py", vec!["board","--stdout"], vec![
                opt("house", House),
                Field { position: Position::Filter, ..opt("top", Positive) },
                Field { position: Position::Filter, ..opt("items", Ids) },
            ]));
            modes.push(mode("dips", "market.py", vec!["dips"], vec![opt("house", House)]));
            modes.push(mode("gaps", "market.py", vec!["gaps"], vec![opt("limit", Positive)]));
            modes.push(mode("history", "market.py", vec!["history"], vec![arg("item", OneOrMany), flag("house", House)]));
            modes.push(mode("gone", "auctions.py", vec!["gone"], vec![arg("item", OneOrMany), flag("house", House), flag("hours", Hours)]));
            "Auction board (first top rows, default 50, optionally filtered by items IDs) or dips by house, faction gaps (limit), item history over 30 scans or item departures (gone, hours). Departures alone do not prove sales."
        }
        Tool::Economy => {
            modes.push(mode("crafts", "crafts.py", vec!["--stdout"], vec![
                opt("house", House), flag("skill", Name), flag("rank", Rank), flag("min_demand", Demand), flag("sort", Text),
            ]));
            modes.push(mode("farm", "farm.py", vec![], vec![
                opt("level", Positive), flag("zone", Text), flag("character", Text),
                flag("band", Count), flag("top", Positive), flag("sort", Text),
            ]));
            modes.push(mode("farm_mob", "farm.py", vec!["mob"], vec![arg("mob", Name), flag("character", Text)]));
            modes.push(mode("farm_sources", "farm.py", vec!["sources"], vec![opt("item", Name), flag("top", Positive), flag("days", Positive)]));
            "Crafts by house, skill, rank (LO-HI), min_demand and sort column. Farm by level, zone, band, character, top and sort (per_kill or corpses), farm_mob by mob and character, farm_sources by item or top and days."
        }
        Tool::Journal => {
            selector = Some("action");
            let subject = arg("subject", Text);
            let why = required_flag("why", Text);
            for (action, mut fields) in [
                ("show", vec![]), ("evidence", vec![subject]),
                ("belief", vec![subject, flag("alt", Strings), flag("evidence", Strings), flag("why", Text)]),
                ("retire", vec![subject, why]), ("question", vec![subject, flag("belief", Text)]),
                ("close", vec![subject, required_flag("answer", Text)]),
                ("defer", vec![subject, required_flag("reason", Text), flag("hours", Hours)]),
                ("predict", vec![subject, required_flag("claim", Text),
                    required_flag("p", Probability), required_flag("hours", Hours), flag("why", Text)]),
                ("withdraw", vec![subject, why]), ("resolve", vec![]), ("brief", vec![subject]),
            ] {
                fields.push(flag("of", Journal));
                modes.push(mode(action, "journal.py", vec![action], fields));
            }
            "Research journal (of defaults to this conversation, money is shared). Use show to preview scores or resolve to save them. Other actions need subject (text or entry ID). Evidence reads a belief. Belief takes alt ['explanation=probability', ...], evidence lines and why for changes. Predict needs belief ID as subject, claim, p and hours. Retire/withdraw need why, close needs answer, defer needs reason."
        }
        _ => unreachable!(),
    };
    Spec { description, selector, default, modes }
}

impl Kind {
    fn schema(self) -> Value {
        let list = |items: Value| json!({"type":"array","minItems":1,"items":items});
        match self {
            Text => json!({"type":"string","minLength":1}),
            Name => json!({"anyOf":[Text.schema(),Positive.schema()]}),
            Names => list(Name.schema()),
            OneOrMany => json!({"anyOf":[Name.schema(), Names.schema()]}),
            Ids => list(json!({"anyOf":[Positive.schema(),{"type":"string","pattern":"^[0-9]+$"}]})),
            Strings => list(Text.schema()),
            House => json!({"type":"string","description":super::HOUSE}),
            Rank => json!({"type":"string","pattern":"^[0-9]+-[0-9]+$"}),
            Journal => json!({"type":"string","pattern":"^[A-Za-z0-9_][A-Za-z0-9_-]*$"}),
            Bool => json!({"type":"boolean"}),
            Positive => json!({"type":"integer","minimum":1}),
            Count => json!({"type":"integer","minimum":0}),
            Demand => json!({"type":"number","minimum":0}),
            Hours => json!({"type":"number","exclusiveMinimum":0}),
            Probability => json!({"type":"number","minimum":0,"maximum":1}),
        }
    }

    fn accepts(self, value: &Value) -> bool {
        let text = value.as_str().unwrap_or_default().trim();
        if value.is_string() && (text.is_empty() || text.contains('\0')) { return false }
        let positive = value.as_u64().is_some_and(|n| n > 0);
        match self {
            Text => value.is_string(),
            Name | Names | OneOrMany => positive || value.is_string(),
            Ids => positive || (text.bytes().all(|b| b.is_ascii_digit()) && text.parse::<u64>().is_ok_and(|id| id > 0)),
            Strings => value.is_string(),
            House => super::house(text).is_some(),
            Rank => !text.contains('+') && text.split_once('-').is_some_and(|(a,b)|
                matches!((a.parse::<u32>(), b.parse::<u32>()), (Ok(lo),Ok(hi)) if lo <= hi)),
            Journal => value.is_string() && !text.starts_with('-') && text.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b,b'_'|b'-')),
            Bool => value.is_boolean(),
            Positive => positive,
            Count => value.is_u64(),
            Demand => value.as_f64().is_some_and(|n| n >= 0.0),
            Hours => value.as_f64().is_some_and(|n| n > 0.0),
            Probability => value.as_f64().is_some_and(|n| (0.0..=1.0).contains(&n)),
        }
    }
}

pub(super) fn definition(tool: Tool) -> (&'static str, Value) {
    let spec = spec(tool);
    let mut props = Map::new();
    let mut required = Vec::new();
    if let Some(key) = spec.selector {
        let names: Vec<_> = spec.modes.iter().map(|m| m.name).collect();
        let mut selector = json!({"type":"string","enum":names});
        if let Some(default) = spec.default { selector["default"] = default.into(); } else { required.push(key); }
        props.insert(key.into(), selector);
    }
    for mode in &spec.modes {
        for field in &mode.fields {
            props.entry(field.key).or_insert_with(|| field.kind.schema());
        }
    }
    for field in &spec.modes[0].fields {
        if spec.modes.iter().all(|m| m.fields.iter().any(|f| f.key == field.key && f.required)) {
            required.push(field.key);
        }
    }
    match tool {
        Tool::Market => props.get_mut("top").unwrap()["default"] = BOARD_ROWS.into(),
        Tool::Journal => props.get_mut("subject").unwrap()["description"] = "Brief, question or belief text, otherwise entry ID".into(),
        Tool::Economy => props.get_mut("rank").unwrap()["description"] = "Craft rank range LO-HI".into(),
        _ => {}
    }
    (spec.description, json!({"type":"object","properties":props,"required":required,"additionalProperties":false}))
}

const TIMEOUT: Duration = Duration::from_secs(30);
const BOARD_ROWS: u64 = 50;

struct Invocation {
    script: &'static str,
    args: Vec<String>,
    filters: Map<String, Value>,
}

fn argv(tool: Tool, mut args: Map<String, Value>) -> io::Result<Invocation> {
    let spec = spec(tool);
    let mode = if let Some(key) = spec.selector {
        let selected = args.remove(key);
        let name = match &selected {
            Some(v) => v.as_str(),
            None => spec.default,
        };
        spec.modes.iter().find(|m| Some(m.name) == name).ok_or_else(|| io::Error::other(format!("Expected {key}: {}",
            spec.modes.iter().map(|m| m.name).collect::<Vec<_>>().join(", "))))?
    } else { &spec.modes[0] };
    if let Some(key) = args.keys().find(|k| !mode.fields.iter().any(|f| f.key == *k)) {
        let keys = mode.fields.iter().map(|f| f.key).collect::<Vec<_>>().join(", ");
        return Err(io::Error::other(format!("Unknown field {key} for {}. Allowed fields: {keys}", mode.name)));
    }
    if mode.name == "quest" && args.contains_key("ids") == args.contains_key("query") {
        return Err(io::Error::other("Supply query or ids for quest"))
    }
    if mode.name == "farm" && args.get("sort").is_some_and(|v| v != "per_kill" && v != "corpses") {
        return Err(io::Error::other("Farm sort must be per_kill or corpses"))
    }
    if matches!(tool, Tool::Journal) && !args.contains_key("of") {
        let slot = std::env::var(settings::AGENT_SLOT).map_err(|_| io::Error::other("Specify of outside a conversation"))?;
        args.insert("of".into(), wow_companion_voice::Slot::named(&slot).into());
    }
    let mut out: Vec<_> = mode.prefix.iter().map(|s| s.to_string()).collect();
    let mut filters = Map::new();
    let mut options = Vec::new();
    for field in &mode.fields {
        let key = field.key;
        let Some(value) = args.remove(key) else {
            if field.required { return Err(io::Error::other(format!("{key} required"))) }
            continue
        };
        let invalid = || io::Error::other(format!("{}.{}: expected {}", mode.name, key, field.kind.schema()));
        let values = match (&value, field.kind) {
            (Value::Array(a), Names | Ids | Strings | OneOrMany) if !a.is_empty() => a.as_slice(),
            (_, Names | Ids | Strings) => return Err(invalid()),
            _ => std::slice::from_ref(&value),
        };
        if !values.iter().all(|v| field.kind.accepts(v)) { return Err(invalid()) }
        if matches!(field.position, Position::Filter) {
            filters.insert(key.into(), value);
            continue
        }
        for v in values {
            if v.as_bool() == Some(false) { continue }
            let mut text = match (field.kind, v.as_str()) {
                (Text | Strings, Some(s)) => s.to_owned(),
                (_, Some(s)) => s.trim().to_owned(),
                _ => v.to_string(),
            };
            if matches!(field.kind, House) { text = super::house(&text).unwrap().into(); }
            if matches!(field.position, Position::Option) {
                let flag = format!("--{}", key.replace('_', "-"));
                if matches!(tool, Tool::Journal) {
                    options.push(format!("{flag}={text}"));
                    continue
                }
                out.push(flag);
            } else {
                // These scripts parse their own delimiters and have no end-of-options syntax.
                let reserved = !matches!(tool, Tool::Journal) && mode.fields.iter().any(|f| match f.position {
                    Position::Option => text.strip_prefix("--") == Some(f.key),
                    _ => false,
                });
                if reserved { return Err(io::Error::other(format!("{key}: {text:?} is a script option. Use an ID."))) }
            }
            if !v.is_boolean() { out.push(text); }
        }
    }
    if matches!(tool, Tool::Journal) {
        options.push("--".into());
        options.extend(out);
        out = options;
    }
    Ok(Invocation {script:mode.script, args:out, filters})
}

pub(super) fn prepare(tool: Tool, args: Map<String, Value>) -> io::Result<Call> {
    let invocation = argv(tool, args)?;
    Ok(Box::new(move || call(invocation)))
}

fn claim_needs_item_name_lookup(claim: &str) -> bool {
    // Claim format (`tools/journal.py` CLAIM): `<kind> ("<name>"|<digits>) (<|<=|>|>=|==) <rhs>`
    let rest = claim.trim();
    let Some((_, after_kind)) = rest.split_once(char::is_whitespace) else { return false };
    let rest = after_kind.trim_start();
    if let Some(quoted) = rest.strip_prefix('"') {
        let inner = quoted.split_once('"').map(|(w, _)| w).unwrap_or(quoted);
        return !inner.is_empty() && !inner.bytes().all(|b| b.is_ascii_digit());
    }
    let digits_len = rest.bytes().take_while(|b| b.is_ascii_digit()).count();
    if digits_len > 0 {
        let after_digits = rest[digits_len..].trim_start();
        if after_digits.starts_with("<=")
            || after_digits.starts_with(">=")
            || after_digits.starts_with("==")
            || after_digits.starts_with('<')
            || after_digits.starts_with('>')
        {
            return false;
        }
    }
    let token = rest.split_whitespace().next().unwrap_or("");
    !token.is_empty() && !token.bytes().all(|b| b.is_ascii_digit())
}

fn journal_needs_items_at(args: &[String], journal_path: Option<&std::path::Path>) -> bool {
    let sep = args.iter().position(|a| a == "--");
    let after = match sep {
        Some(i) => &args[i + 1..],
        None => args,
    };
    let action = after.first().map(String::as_str).unwrap_or("");
    match action {
        "predict" => args
            .iter()
            .find_map(|a| a.strip_prefix("--claim="))
            .or_else(|| args.windows(2).find(|w| w[0] == "--claim").map(|w| w[1].as_str()))
            .is_some_and(claim_needs_item_name_lookup),
        "show" | "resolve" => {
            let owned;
            let path = match journal_path {
                Some(p) => p,
                None => {
                    let of = args
                        .iter()
                        .find_map(|a| a.strip_prefix("--of="))
                        .or_else(|| args.windows(2).find(|w| w[0] == "--of").map(|w| w[1].as_str()))
                        .unwrap_or("");
                    let slot = if of.is_empty() {
                        std::env::var(settings::AGENT_SLOT).unwrap_or_default()
                    } else {
                        of.to_owned()
                    };
                    owned = crate::data::journal(&slot);
                    owned.as_path()
                }
            };
            let Ok(text) = std::fs::read_to_string(path) else { return false };
            let Ok(doc) = serde_json::from_str::<Value>(&text) else { return false };
            // `tools/journal.py` stores predictions as a dict keyed by P1, P2, ...
            doc["predictions"]
                .as_object()
                .into_iter()
                .flat_map(|map| map.values())
                .filter(|p| {
                    p.get("outcome").is_none_or(Value::is_null)
                        && p.get("void").is_none_or(|v| v.is_null() || v == false)
                        && p.get("withdrawn").is_none_or(|v| v.is_null() || v == false)
                        && p.get("item").and_then(Value::as_u64).is_none()
                })
                .filter_map(|p| p["claim"].as_str())
                .any(claim_needs_item_name_lookup)
        }
        _ => false,
    }
}

fn journal_needs_items(args: &[String]) -> bool {
    journal_needs_items_at(args, None)
}

fn script_needs_items(script: &str, args: &[String]) -> bool {
    match script {
        "auctions.py" | "crafts.py" | "farm.py" | "market.py" | "recipes.py" => true,
        "journal.py" => journal_needs_items(args),
        _ => false,
    }
}

fn harvest_tables_for(action: &str) -> &'static [(&'static str, Option<&'static str>)] {
    match action {
        "" | "all" | "edges" | "measure" | "path" | "respawns" => &[("UiMapAssignment", None)],
        "recipes" => &[
            ("SpellCategories", None),
            ("SpellCooldowns", None),
            ("SpellCategory", None),
        ],
        _ => &[],
    }
}

fn required_tables(script: &str, args: &[String]) -> &'static [(&'static str, Option<&'static str>)] {
    const RECIPES: &[(&str, Option<&str>)] = &[
        ("SpellName", None),
        ("SpellReagents", None),
        ("SpellEffect", None),
        ("SpellCategories", None),
        ("SpellCooldowns", None),
        ("SpellCategory", None),
        ("SkillLineAbility", None),
    ];
    const FARM_RANK: &[(&str, Option<&str>)] = &[
        ("UiMap", None),
        ("CreatureType", None),
        ("SkillLine", None),
        ("SkillLine", Some("koKR")),
        ("SpellName", None),
    ];
    const FARM_MOB: &[(&str, Option<&str>)] = &[
        ("CreatureType", None),
        ("SkillLine", None),
        ("SkillLine", Some("koKR")),
        ("SpellName", None),
    ];
    const FARM_SOURCES: &[(&str, Option<&str>)] = &[
        ("UiMap", None),
        ("CreatureType", None),
        ("SkillLine", None),
        ("SkillLine", Some("koKR")),
        ("SpellName", None),
        ("SpellReagents", None),
        ("SpellEffect", None),
        ("SpellCategories", None),
        ("SpellCooldowns", None),
        ("SpellCategory", None),
        ("SkillLineAbility", None),
    ];
    match script {
        "crafts.py" => RECIPES,
        "recipes.py" => match args.first().map(String::as_str) {
            Some("item") => &[("SpellName", None)],
            _ => RECIPES,
        },
        "farm.py" => match args.first().map(String::as_str) {
            Some("sources") => FARM_SOURCES,
            Some("mob") => FARM_MOB,
            _ => FARM_RANK,
        },
        "harvest.py" => harvest_tables_for(args.first().map(String::as_str).unwrap_or("")),
        _ => &[],
    }
}

fn attach_items_with<F>(
    command: &mut std::process::Command,
    script: &str,
    args: &[String],
    prepare_snapshot: F,
) -> io::Result<Option<crate::items::SnapshotFile>>
where
    F: FnOnce() -> io::Result<(crate::items::SnapshotFile, std::sync::Arc<crate::items::Census>)>,
{
    if !script_needs_items(script, args) {
        return Ok(None);
    }
    // Load the census ONCE and bind both the JSON snapshot and any recipe ID resolution to it.
    let (snap, census) = prepare_snapshot()?;
    command.env("WC_ITEMS_SNAPSHOT", snap.path());
    if script == "recipes.py"
        && let Some(query) = args.get(1)
    {
        let resolved = census.resolve(query);
        let map = serde_json::json!({ query: resolved });
        command.env("WC_ITEMS_RESOLVED", serde_json::to_string(&map)?);
    }
    Ok(Some(snap))
}

fn attach_rust_data(
    command: &mut std::process::Command,
    script: &str,
    args: &[String],
    deadline: Instant,
) -> io::Result<Option<crate::items::SnapshotFile>> {
    crate::items::with_deadline(deadline, || {
        let snap_guard = attach_items_with(command, script, args, crate::items::prepare_python_snapshot)?;
        let tables = required_tables(script, args);
        if !tables.is_empty() {
            let (build, dir) = crate::items::ensure_gamedata_tables(tables)?;
            command.env("WC_GAMEDATA_BUILD", build);
            command.env("WC_GAMEDATA_DIR", dir);
            command.env("WC_GAMEDATA_ALLOWED", crate::items::allowed_non_item_tables_json()?);
        }
        Ok(snap_guard)
    })
}

fn call(Invocation {script, args, filters}: Invocation) -> io::Result<String> {
    if script == "harvest.py" { return harvest(args) }
    let deadline = Instant::now() + TIMEOUT;
    let mut command = settings::tool(script, &[]);
    let _snap = attach_rust_data(&mut command, script, &args, deadline)?;
    let remaining = deadline.saturating_duration_since(Instant::now());
    if remaining.is_zero() {
        return Err(io::Error::new(io::ErrorKind::TimedOut, "Tool deadline exceeded during data preparation"));
    }
    let is_board = script == "market.py" && args[0] == "board";
    command.args(args);
    if is_board {
        const MAX_BOARD: u64 = 16 * 1024 * 1024;
        let (code, bytes) = platform::capture(&command, remaining, MAX_BOARD + 1,
            crate::runs::EACH_GB << 30, crate::runs::TOTAL_GB << 30)?;
        if code != 0 { return result(code, &bytes) }
        if bytes.len() as u64 > MAX_BOARD { return Err(io::Error::other("Market board exceeds 16 MiB")) }
        return board(std::str::from_utf8(&bytes).map_err(io::Error::other)?, &filters)
    }
    run_tool(&command, remaining)
}

fn board(text: &str, filters: &Map<String, Value>) -> io::Result<String> {
    let top = filters.get("top").and_then(Value::as_u64).unwrap_or(BOARD_ROWS);
    let items: std::collections::HashSet<_> = filters.get("items").and_then(Value::as_array)
        .into_iter().flatten().filter_map(|v| v.as_u64().or_else(|| v.as_str()?.trim().parse().ok())).collect();
    let mut out = String::new();
    let mut rows = false;
    let (mut shown, mut matched) = (0, 0);
    for line in text.lines() {
        if rows {
            let id = line.split_once('\t').and_then(|(id, _)| id.parse::<u64>().ok())
                .ok_or_else(|| io::Error::other("Invalid market board row"))?;
            if !items.is_empty() && !items.contains(&id) { continue }
            matched += 1;
            if shown == top { continue }
            shown += 1;
        } else {
            rows = line.starts_with("item\tversion\t");
        }
        out.push_str(line);
        out.push('\n');
    }
    if rows && shown < matched {
        out.insert_str(0, &format!("Showing {shown} of {matched} matching rows\n"));
    }
    if out.len() > LIMIT {
        return Err(io::Error::other("Board result exceeds 64 KiB. Reduce top or filter by items."));
    }
    Ok(out.trim_end_matches('\n').into())
}

// The stdio server processes one request at a time. Keep one journal reader
// for its lifetime. A timeout, broken pipe, or build/directory change retires that reader.
struct Harvest {
    _job: platform::Contained,
    build: String,
    dir: std::path::PathBuf,
    send: mpsc::Sender<Vec<String>>,
    replies: mpsc::Receiver<io::Result<(u32, String)>>,
}

fn harvest_command_for(build: &str, dir: &std::path::Path) -> io::Result<std::process::Command> {
    let mut command = settings::tool("harvest.py", &["--serve"]);
    command.env("WC_GAMEDATA_BUILD", build);
    command.env("WC_GAMEDATA_DIR", dir);
    command.env("WC_GAMEDATA_ALLOWED", crate::items::allowed_non_item_tables_json()?);
    Ok(command)
}

fn harvest_command(
    deadline: Instant,
    resolve_build: impl FnOnce() -> io::Result<(String, std::path::PathBuf)>,
) -> io::Result<(String, std::path::PathBuf, std::process::Command)> {
    let (build, dir) = crate::items::with_deadline(deadline, resolve_build)?;
    let command = harvest_command_for(&build, &dir)?;
    Ok((build, dir, command))
}

impl Harvest {
    fn start_with(build: String, dir: std::path::PathBuf, command: std::process::Command) -> io::Result<Self> {
        let (job, mut input, output) = platform::piped(&command, platform::Priority::Background, crate::runs::EACH_GB << 30, crate::runs::TOTAL_GB << 30)?;
        let (send, requests) = mpsc::channel();
        let (answers, replies) = mpsc::channel();
        std::thread::Builder::new().spawn(move || {
            let mut output = io::BufReader::new(output);
            for args in requests {
                let reply = (|| -> io::Result<_> {
                    writeln!(input, "{}", serde_json::to_string(&args)?)?;
                    let mut line = String::new();
                    output.by_ref().take((6 * LIMIT + 64) as u64).read_line(&mut line)?;
                    if !line.ends_with('\n') { return Err(io::Error::other("Incomplete Harvest response")) }
                    serde_json::from_str(&line).map_err(|_| io::Error::other(line))
                })();
                if answers.send(reply).is_err() { break }
            }
        })?;
        Ok(Self { _job: job, build, dir, send, replies })
    }

    fn start_for(build: String, dir: std::path::PathBuf) -> io::Result<Self> {
        let command = harvest_command_for(&build, &dir)?;
        Self::start_with(build, dir, command)
    }

    fn start(deadline: Instant) -> io::Result<Self> {
        let (build, dir, command) = harvest_command(deadline, crate::items::gamedata_build_dir)?;
        Self::start_with(build, dir, command)
    }
}

fn harvest(args: Vec<String>) -> io::Result<String> {
    use std::cell::RefCell;
    thread_local! { static READER: RefCell<Option<Harvest>> = const { RefCell::new(None) }; }
    let deadline = Instant::now() + TIMEOUT;
    let tables = harvest_tables_for(args.first().map(String::as_str).unwrap_or(""));
    let prepared = if !tables.is_empty() {
        Some(crate::items::with_deadline(deadline, || crate::items::ensure_gamedata_tables(tables))?)
    } else {
        None
    };
    READER.with_borrow_mut(|slot| {
        let reader = match (slot.take(), prepared) {
            (Some(reader), Some((build, dir))) if reader.build == build && reader.dir == dir => reader,
            (_, Some((build, dir))) => Harvest::start_for(build, dir)?,
            (Some(reader), None) => reader,
            (None, None) => Harvest::start(deadline)?,
        };
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(io::Error::new(io::ErrorKind::TimedOut, "Harvest deadline exceeded during preparation"));
        }
        reader.send.send(args).map_err(|_| io::Error::other("Harvest reader stopped"))?;
        let (code, text) = reader.replies.recv_timeout(remaining).map_err(|e| match e {
            mpsc::RecvTimeoutError::Timeout => io::Error::new(io::ErrorKind::TimedOut, format!("Harvest timed out after {TIMEOUT:?}")),
            mpsc::RecvTimeoutError::Disconnected => io::Error::other("Harvest reader stopped"),
        })??;
        *slot = Some(reader);
        result(code, text.as_bytes())
    })
}

#[cfg(test)]
mod tests {
    use super::{Tool, argv, run_tool};
    use serde_json::{Value, json};
    use std::{io, time::Duration};

    #[test]
    fn only_the_selected_modes_options_reach_python() {
        let check = |tool, args: Value, script, expected: &[&str]| {
            let actual = argv(tool, args.as_object().unwrap().clone()).unwrap();
            assert_eq!(actual.script, script);
            assert_eq!(actual.args, expected);
        };
        check(Tool::Journal,json!({"action":"belief","of":"main","subject":"--of","evidence":["- one","--why"]}),
            "journal.py",&["--evidence=- one","--evidence=--why","--of=main","--","belief","--of"]);
        check(Tool::Harvest,json!({"action":"quest","query":"A Quest","blizzard":true}),
            "harvest.py",&["quest","A Quest","--blizzard"]);
        check(Tool::Market,json!({"mode":"gone","item":123,"house":"nEuTral","hours":2.5}),
            "auctions.py",&["gone","123","--house","Neutral","--hours","2.5"]);
        check(Tool::Market,json!({"mode":"history","item":[123,"Test Item"],"house":"Alliance"}),
            "market.py",&["history","123","Test Item","--house","Alliance"]);
        check(Tool::Economy,json!({"mode":"crafts","min_demand":3,"sort":"margin_copper"}),
            "crafts.py",&["--stdout","--min-demand","3","--sort","margin_copper"]);
        check(Tool::Economy,json!({"mode":"farm","level":50,"band":0,"sort":"per_kill"}),
            "farm.py",&["50","--band","0","--sort","per_kill"]);
        check(Tool::Economy,json!({"mode":"farm_mob","mob":123,"character":"Test Character"}),
            "farm.py",&["mob","123","--character","Test Character"]);
        check(Tool::Economy,json!({"mode":"farm_sources","item":"Test Item","days":3}),
            "farm.py",&["sources","Test Item","--days","3"]);
    }

    #[test]
    fn filters_the_entire_board_before_limiting_rows() {
        let rows = (1..=2000).map(|i| format!("{i}\t\t{}\n", "a".repeat(48))).collect::<String>();
        let text = format!("scan\nitem\tversion\tname\n{rows}");
        let page = super::board(&text, &Default::default()).unwrap();
        assert!(page.starts_with("Showing 50 of 2000 matching rows\nscan\nitem"));
        assert_eq!(page.lines().count(), 53);
        let page = super::board(&text, json!({"top":1,"items":[1999,"2000"]}).as_object().unwrap()).unwrap();
        assert!(page.contains("Showing 1 of 2") && page.contains("\n1999\t") && !page.contains("\n2000\t"));
    }

    #[test]
    fn prepares_items_and_tables_only_for_operations_that_need_them() {
        let s = |v: &[&str]| v.iter().map(|x| (*x).to_owned()).collect::<Vec<_>>();
        assert!(!super::script_needs_items("journal.py", &s(&["--", "belief", "Supply"])));
        assert!(!super::script_needs_items("journal.py", &s(&["--", "brief", "Summary"])));
        assert!(!super::script_needs_items("journal.py", &s(&["--claim=listed 42 >= 1", "--", "predict", "B1"])));
        // Compact numeric claim without space before operator MUST NOT request an item snapshot.
        assert!(!super::script_needs_items("journal.py", &s(&["--claim=listed 42>=1", "--", "predict", "B1"])));
        assert!(!super::script_needs_items("journal.py", &s(&["--claim=floor 13760<=2s50c", "--", "predict", "B1"])));
        assert!(super::script_needs_items("journal.py", &s(&["--claim=listed \"Runecloth\" >= 5", "--", "predict", "B1"])));
        assert!(super::script_needs_items("market.py", &s(&["board"])));
        assert!(!super::script_needs_items("combatlog.py", &s(&["creature", "101"])));
        assert!(!super::script_needs_items("harvest.py", &s(&["quest", "4742"])));

        // Persisted journal predictions are a JSON dict keyed by P1, etc.
        let jpath = std::env::temp_dir().join(format!("wc-py-journal-{}.json", std::process::id()));
        std::fs::write(
            &jpath,
            serde_json::json!({
                "predictions": {
                    "P1": { "claim": "listed \"Runecloth\" >= 5", "by": 100 }
                }
            })
            .to_string(),
        )
        .unwrap();
        assert!(super::journal_needs_items_at(&s(&["--", "show"]), Some(&jpath)));
        assert!(super::journal_needs_items_at(&s(&["--", "resolve"]), Some(&jpath)));
        // Once the prediction stores its resolved numeric item ID, show/resolve no longer need a snapshot.
        std::fs::write(
            &jpath,
            serde_json::json!({
                "predictions": {
                    "P1": { "claim": "listed \"Runecloth\" >= 5", "item": 14047, "by": 100 }
                }
            })
            .to_string(),
        )
        .unwrap();
        assert!(!super::journal_needs_items_at(&s(&["--", "show"]), Some(&jpath)));
        assert!(!super::journal_needs_items_at(&s(&["--", "resolve"]), Some(&jpath)));
        let _ = std::fs::remove_file(&jpath);

        // recipes.py item MUST NOT require SpellReagents or other craft-only CSVs.
        assert_eq!(super::required_tables("recipes.py", &s(&["item", "6948"])), &[("SpellName", None)]);
        assert!(super::required_tables("recipes.py", &s(&["uses", "6948"])).iter().any(|&(t, _)| t == "SpellReagents"));
        assert!(!super::required_tables("farm.py", &s(&["mob", "123"])).iter().any(|&(t, _)| t == "SpellReagents"));
        assert!(!super::required_tables("farm.py", &s(&["50"])).iter().any(|&(t, _)| t == "SpellReagents"));
        assert!(super::required_tables("farm.py", &s(&["sources", "6948"])).iter().any(|&(t, _)| t == "SpellReagents"));

        assert!(super::required_tables("harvest.py", &s(&["quest", "4742"])).is_empty());
        assert!(super::required_tables("harvest.py", &s(&["compare"])).is_empty());
        assert_eq!(super::required_tables("harvest.py", &s(&["edges"])), &[("UiMapAssignment", None)]);
        assert_eq!(super::required_tables("harvest.py", &s(&["respawns"])), &[("UiMapAssignment", None)]);
        assert_eq!(super::required_tables("harvest.py", &s(&["measure"])), &[("UiMapAssignment", None)]);
        assert_eq!(super::required_tables("harvest.py", &s(&["path"])), &[("UiMapAssignment", None)]);
        assert_eq!(super::required_tables("harvest.py", &s(&["recipes"])).len(), 3);

        // Harvest child setup failure MUST propagate rather than spawning a child without build dir.
        let err = super::harvest_command(
            std::time::Instant::now() + Duration::from_secs(5),
            || Err(io::Error::new(io::ErrorKind::TimedOut, "build lookup timed out")),
        )
        .unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::TimedOut);

        // recipes.py MUST resolve query IDs from the single census returned by prepare_snapshot,
        // never triggering a second census load.
        let mut cmd = std::process::Command::new("python");
        let mut prepare_calls = 0usize;
        let snap_guard = super::attach_items_with(
            &mut cmd,
            "recipes.py",
            &s(&["uses", "Synthetic Unique Reagent"]),
            || {
                prepare_calls += 1;
                Ok(crate::items::test_synthetic_snapshot(424242, "Synthetic Unique Reagent"))
            },
        )
        .unwrap();
        assert!(snap_guard.is_some());
        assert_eq!(prepare_calls, 1);
        let resolved_env = cmd
            .get_envs()
            .find(|(k, _)| *k == "WC_ITEMS_RESOLVED")
            .and_then(|(_, v)| v)
            .and_then(|v| v.to_str())
            .expect("WC_ITEMS_RESOLVED must be set for recipes.py");
        assert_eq!(
            serde_json::from_str::<Value>(resolved_env).unwrap(),
            json!({"Synthetic Unique Reagent": [424242]})
        );
    }

    #[test]
    fn a_timeout_closes_the_job_even_when_a_grandchild_holds_the_pipe() {
        struct Cleanup(std::path::PathBuf);
        impl Drop for Cleanup {
            fn drop(&mut self) {
                let _ = std::fs::remove_file(&self.0);
            }
        }
        let ready = Cleanup(std::env::temp_dir().join(format!(
            "wc_mcp_timeout_ready_{}",
            std::process::id()
        )));
        let _ = std::fs::remove_file(&ready.0);
        let mut command = std::process::Command::new("python");
        // Only closing the job can release the grandchild's end of the output pipe.
        // The grandchild writes its PID before blocking so slow startup cannot pass without testing the leak.
        command
            .env("WC_TEST_READY", &ready.0)
            .args([
                "-I",
                "tools/guard.py",
                "-m",
                "timeit",
                "-n",
                "1",
                "import os, pathlib, threading; pathlib.Path(os.environ['WC_TEST_READY']).write_text(str(os.getpid())); threading.Event().wait()",
            ])
            .current_dir(wow_companion_settings::home());
        let err = run_tool(&command, Duration::from_secs(2)).unwrap_err();
        assert_eq!(err.kind(), io::ErrorKind::TimedOut);
        let pid: u32 = std::fs::read_to_string(&ready.0)
            .expect("grandchild was not ready before timeout")
            .trim()
            .parse()
            .expect("grandchild ready marker must contain a PID");
        assert!(pid > 0 && pid != std::process::id());
    }
}
