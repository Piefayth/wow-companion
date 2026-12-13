//! The same field lists describe a tool and compile a call to argv. Only
//! literals here select a script, subcommand, separator or option.
use super::Tool;
use serde_json::{Map, Value, json};
use std::{io::{self, BufRead, Read, Write}, sync::mpsc, time::Duration};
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
enum Position { Positional, Option, AfterSeparator }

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
    let mut default = None;
    let description = match tool {
        Tool::Item => {
            default = Some("lookup");
            modes.push(mode("lookup", "items.py", vec!["--"], vec![arg("items", Names)]));
            modes.push(mode("compare", "items.py", vec!["compare"], vec![
                arg("current", Names), Field { position: Position::AfterSeparator, ..arg("proposed", Names) },
            ]));
            "Look up items by name or ID for stats and availability, or compare current and proposed gear sets."
        }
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
            modes.push(mode("board", "market.py", vec!["board","--stdout"], vec![opt("house", House)]));
            modes.push(mode("dips", "market.py", vec!["dips"], vec![opt("house", House)]));
            modes.push(mode("gaps", "market.py", vec!["gaps"], vec![opt("limit", Positive)]));
            modes.push(mode("history", "market.py", vec!["history"], vec![arg("item", OneOrMany), flag("house", House)]));
            modes.push(mode("gone", "auctions.py", vec!["gone"], vec![arg("item", OneOrMany), flag("house", House), flag("hours", Hours)]));
            "Auction board or dips by house, faction gaps (limit), item history over 30 scans or item departures (gone, hours). Departures alone do not prove sales."
        }
        Tool::Economy => {
            modes.push(mode("crafts", "crafts.py", vec!["--stdout"], vec![
                opt("house", House), flag("skill", Name), flag("rank", Rank), flag("min_demand", Demand),
                flag("known", Bool), flag("sort", Text),
            ]));
            modes.push(mode("farm", "farm.py", vec![], vec![
                opt("level", Positive), flag("zone", Text), flag("character", Text),
                flag("band", Count), flag("top", Positive), flag("sort", Text),
            ]));
            modes.push(mode("farm_mob", "farm.py", vec!["mob"], vec![arg("mob", Name), flag("character", Text)]));
            modes.push(mode("farm_sources", "farm.py", vec!["sources"], vec![opt("item", Name), flag("top", Positive), flag("days", Positive)]));
            modes.push(mode("leveling_plan", "plan.py", vec![], vec![arg("skill", Name), arg("target", Positive), opt("goals", Names)]));
            "Crafts by house, skill, rank (LO-HI), min_demand, known and sort column. Farm by level, zone, band, character, top and sort (per_kill or corpses), farm_mob by mob and character, farm_sources by item or top and days. Leveling_plan needs skill name or ID and target, optional recipe goals. Known and leveling read the live game."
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
            House => json!({"type":"string","enum":["Horde","Alliance","Neutral"]}),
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
        if value.is_string() && (text.is_empty() || text.starts_with('-') || text.contains('\0')) { return false }
        let positive = value.as_u64().is_some_and(|n| n > 0);
        match self {
            Text => value.is_string(),
            Name | Names | OneOrMany => positive || value.is_string(),
            Ids => positive || (text.bytes().all(|b| b.is_ascii_digit()) && text.parse::<u64>().is_ok_and(|id| id > 0)),
            Strings => value.is_string(),
            House => matches!(text, "Horde" | "Alliance" | "Neutral"),
            Rank => !text.contains('+') && text.split_once('-').is_some_and(|(a,b)|
                matches!((a.parse::<u32>(), b.parse::<u32>()), (Ok(lo),Ok(hi)) if lo <= hi)),
            Journal => value.is_string() && text.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b,b'_'|b'-')),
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
    (spec.description, json!({"type":"object","properties":props,"required":required,"additionalProperties":false}))
}

pub(super) fn argv(tool: Tool, mut args: Map<String, Value>) -> io::Result<(&'static str, Vec<String>)> {
    let spec = spec(tool);
    let mode = if let Some(key) = spec.selector {
        let selected = args.remove(key);
        let name = match &selected {
            Some(v) => v.as_str(),
            None => spec.default,
        };
        spec.modes.iter().find(|m| Some(m.name) == name).ok_or_else(|| io::Error::other(format!("Missing or invalid {key}")))?
    } else { &spec.modes[0] };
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
    for field in &mode.fields {
        let key = field.key;
        let Some(value) = args.remove(key) else {
            if field.required { return Err(io::Error::other(format!("{key} required"))) }
            continue
        };
        let invalid = || io::Error::other(format!("Invalid {key}"));
        let values = match (&value, field.kind) {
            (Value::Array(a), Names | Ids | Strings | OneOrMany) if !a.is_empty() => a.as_slice(),
            (_, Names | Ids | Strings) => return Err(invalid()),
            _ => std::slice::from_ref(&value),
        };
        if matches!(field.position, Position::AfterSeparator) { out.push("--".into()); }
        for v in values {
            if !field.kind.accepts(v) { return Err(invalid()) }
            if v.as_bool() == Some(false) { continue }
            if matches!(field.position, Position::Option) {
                out.push(format!("--{}", key.replace('_', "-")));
            }
            if !v.is_boolean() {
                out.push(v.as_str().map(|s| s.trim().to_owned()).unwrap_or_else(|| v.to_string()));
            }
        }
    }
    if let Some(key) = args.keys().next() { return Err(io::Error::other(format!("Unexpected field {key}"))) }
    Ok((mode.script, out))
}

pub(super) fn call(script: &str, args: Vec<String>) -> io::Result<String> {
    if script == "harvest.py" {
        return harvest(args);
    }
    let seconds = if matches!(script, "plan.py" | "crafts.py") { 60 } else { 30 };
    let mut command = settings::tool(script, &[]);
    command.args(args);
    run(&command, Duration::from_secs(seconds))
}

const LIMIT: usize = 64 * 1024;

// The stdio server processes one request at a time. Keep one journal reader
// for its lifetime. A timeout or broken pipe retires that reader and its cache.
struct Harvest {
    _job: platform::Contained,
    send: mpsc::Sender<Vec<String>>,
    replies: mpsc::Receiver<io::Result<(u32, String)>>,
}

impl Harvest {
    fn start() -> io::Result<Self> {
        let command = settings::tool("harvest.py", &["--serve"]);
        let (job, mut input, output) = platform::piped(&command, crate::runs::EACH_GB << 30, crate::runs::TOTAL_GB << 30)?;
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
        Ok(Self { _job: job, send, replies })
    }
}

fn harvest(args: Vec<String>) -> io::Result<String> {
    use std::cell::RefCell;
    thread_local! { static READER: RefCell<Option<Harvest>> = const { RefCell::new(None) }; }
    READER.with_borrow_mut(|slot| {
        let reader = match slot.take() { Some(reader) => reader, None => Harvest::start()? };
        reader.send.send(args).map_err(|_| io::Error::other("Harvest reader stopped"))?;
        let (code, text) = reader.replies.recv_timeout(Duration::from_secs(30)).map_err(|e| match e {
            mpsc::RecvTimeoutError::Timeout => io::Error::new(io::ErrorKind::TimedOut, "Harvest timed out after 30s"),
            mpsc::RecvTimeoutError::Disconnected => io::Error::other("Harvest reader stopped"),
        })??;
        *slot = Some(reader);
        result(code, text.as_bytes())
    })
}

fn run(command: &std::process::Command, timeout: Duration) -> io::Result<String> {
    let (code, bytes) = platform::capture(command, timeout, LIMIT as u64 + 1,
        crate::runs::EACH_GB << 30, crate::runs::TOTAL_GB << 30)?;
    result(code, &bytes)
}

fn result(code: u32, bytes: &[u8]) -> io::Result<String> {
    let mut text = String::from_utf8_lossy(bytes);
    if bytes.len() > LIMIT {
        const TAIL: &str = "\n[truncated]";
        let mut end = LIMIT - TAIL.len();
        while !text.is_char_boundary(end) { end -= 1; }
        text = format!("{}{TAIL}", &text[..end]).into();
    }
    let mut text = text.trim_end().to_owned();
    if code == 0 { return Ok(text) }
    if text.is_empty() { text = format!("Tool exited with code {code}"); }
    Err(io::Error::other(text))
}

#[cfg(test)]
mod tests {
    use super::{Tool, argv, run};
    use serde_json::{Value, json};
    use std::{io, time::Duration};

    #[test]
    fn only_the_selected_modes_options_reach_python() {
        let check = |tool, args: Value, script, expected: &[&str]| {
            let (name, actual) = argv(tool, args.as_object().unwrap().clone()).unwrap();
            assert_eq!(name, script);
            assert_eq!(actual, expected);
        };
        check(Tool::Item,json!({"items":["bake","pack"]}),"items.py",&["--","bake","pack"]);
        check(Tool::Item,json!({"mode":"compare","current":[1,2],"proposed":["New Gear",4]}),
            "items.py",&["compare","1","2","--","New Gear","4"]);
        check(Tool::Harvest,json!({"action":"quest","query":"A Quest","blizzard":true}),
            "harvest.py",&["quest","A Quest","--blizzard"]);
        check(Tool::Market,json!({"mode":"gone","item":123,"house":"Neutral","hours":2.5}),
            "auctions.py",&["gone","123","--house","Neutral","--hours","2.5"]);
        check(Tool::Market,json!({"mode":"history","item":[123,"Test Item"],"house":"Alliance"}),
            "market.py",&["history","123","Test Item","--house","Alliance"]);
        check(Tool::Economy,json!({"mode":"crafts","known":true,"min_demand":3,"sort":"margin_copper"}),
            "crafts.py",&["--stdout","--min-demand","3","--known","--sort","margin_copper"]);
        check(Tool::Economy,json!({"mode":"farm","level":50,"band":0,"sort":"per_kill"}),
            "farm.py",&["50","--band","0","--sort","per_kill"]);
        check(Tool::Economy,json!({"mode":"farm_mob","mob":123,"character":"Test Character"}),
            "farm.py",&["mob","123","--character","Test Character"]);
        check(Tool::Economy,json!({"mode":"farm_sources","item":"Test Item","days":3}),
            "farm.py",&["sources","Test Item","--days","3"]);
        check(Tool::Economy,json!({"mode":"leveling_plan","skill":"First Aid","target":100,"goals":["Test Craft",42]}),
            "plan.py",&["First Aid","100","Test Craft","42"]);
    }

    #[test]
    fn a_timeout_closes_the_job_even_when_a_grandchild_holds_the_pipe() {
        let mut command = std::process::Command::new("python");
        command.args(["-I","tools/guard.py","-m","timeit","-n","1","import time; time.sleep(30)"])
            .current_dir(wow_companion_settings::home());
        let start = std::time::Instant::now();
        let err = run(&command, Duration::from_secs(1)).unwrap_err();
        assert_eq!(err.kind(),io::ErrorKind::TimedOut);
        assert!(start.elapsed() < Duration::from_secs(5));
    }
}
