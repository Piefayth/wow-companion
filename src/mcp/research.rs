//! Validate mode-specific fields before answering from the market's index or running a contained
//! companion command.
use super::{Call, LIMIT, SCRIPT_TIMEOUT, Tool, result, run_tool};
use crate::{auctions, market_report};
use serde_json::{Map, Value, json};
use std::io;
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
enum Position { Positional, Option }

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
    target: &'static str,
    prefix: Vec<&'static str>,
    fields: Vec<Field>,
}

fn mode(name: &'static str, target: &'static str, prefix: Vec<&'static str>, fields: Vec<Field>) -> Mode {
    Mode { name, target, prefix, fields }
}

struct Spec {
    description: &'static str,
    selector: Option<&'static str>,
    modes: Vec<Mode>,
}

fn spec(tool: Tool) -> Spec {
    let mut modes = Vec::new();
    let mut selector = Some("mode");
    let description = match tool {
        Tool::Harvest => {
            selector = Some("action");
            modes.push(mode("quest", "harvest", vec!["quest"], vec![
                opt("query", Name), opt("ids", Ids), flag("blizzard", Bool),
            ]));
            for action in ["rates","vendors","stock","trainers","handins","vignettes","questgivers","offers","taxis","pois","respawns","edges"] {
                modes.push(mode(action, "harvest", vec![action], vec![opt("ids", Ids)]));
            }
            for action in ["recipes","quests","reps"] {
                modes.push(mode(action, "harvest", vec![action], vec![opt("character", Text)]));
            }
            for action in ["path","measure","compare"] {
                modes.push(mode(action, "harvest", vec![action], vec![]));
            }
            "Personal observations. Use compendium_lookup for quest instructions and objectives. For personal quest history supply query (title or ID) or ids. blizzard adds a network request for published requirements. questgivers takes map or quest IDs, offers takes NPC, object or quest IDs. Filter recipes/quests/reps by character."
        }
        Tool::Recipe => {
            for name in ["recipe","uses","makes","item"] {
                modes.push(mode(name, "recipes", vec![name], vec![arg("query", Name)]));
            }
            "Look up a recipe, crafts using or making an item, or item requirements and vendors by name or ID."
        }
        Tool::Combat => {
            selector = None;
            modes.push(mode("creature", "combatlog", vec!["creature"], vec![arg("query", Name)]));
            "Recorded health and spells for a creature ID or name."
        }
        Tool::Market => {
            modes.push(mode("board", "market", vec!["board"], vec![
                opt("house", House), flag("top", Positive), flag("items", Ids),
            ]));
            modes.push(mode("dips", "market", vec!["dips"], vec![opt("house", House)]));
            modes.push(mode("gaps", "market", vec!["gaps"], vec![opt("limit", Positive)]));
            modes.push(mode("history", "market", vec!["history"], vec![arg("item", OneOrMany), flag("house", House)]));
            modes.push(mode("gone", "auctions", vec!["gone"], vec![arg("item", OneOrMany), flag("house", House), flag("hours", Hours)]));
            "Auction board (first top rows, default 50, optionally filtered by items IDs) or dips by house, faction gaps (limit), item history over 30 scans or item departures (gone, hours). Departures alone do not prove sales."
        }
        Tool::Economy => {
            modes.push(mode("crafts", "crafts", vec!["--stdout"], vec![
                opt("house", House), flag("skill", Name), flag("rank", Rank), flag("min_demand", Demand), flag("sort", Text),
            ]));
            modes.push(mode("farm", "farm", vec![], vec![
                opt("level", Positive), flag("zone", Text), flag("character", Text),
                flag("band", Count), flag("top", Positive), flag("sort", Text),
            ]));
            modes.push(mode("farm_mob", "farm", vec!["mob"], vec![arg("mob", Name), flag("character", Text)]));
            modes.push(mode("farm_sources", "farm", vec!["sources"], vec![opt("item", Name), flag("top", Positive), flag("days", Positive)]));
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
                modes.push(mode(action, "journal", vec![action], fields));
            }
            "Research journal (of defaults to this conversation, money is shared). Use show to preview scores or resolve to save them. Other actions need subject (text or entry ID). Evidence reads a belief. Belief takes alt ['explanation=probability', ...], evidence lines and why for changes. Predict needs belief ID as subject, claim, p and hours. Retire/withdraw need why, close needs answer, defer needs reason."
        }
        _ => unreachable!(),
    };
    Spec { description, selector, modes }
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
        required.push(key);
        props.insert(key.into(), json!({"type":"string","enum":names}));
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

const BOARD_ROWS: u64 = 50;

struct Invocation {
    target: &'static str,
    args: Vec<String>,
}

fn argv(tool: Tool, mut args: Map<String, Value>) -> io::Result<Invocation> {
    let spec = spec(tool);
    let mode = if let Some(key) = spec.selector {
        let selected = args.remove(key);
        let name = selected.as_ref().and_then(Value::as_str);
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
    if mode.name == "board" {
        args.entry("top").or_insert(BOARD_ROWS.into());
    }
    if matches!(tool, Tool::Journal) && !args.contains_key("of") {
        let slot = std::env::var(settings::AGENT_SLOT).map_err(|_| io::Error::other("Specify of outside a conversation"))?;
        args.insert("of".into(), wow_companion_voice::Slot::named(&slot).into());
    }
    let mut out: Vec<_> = mode.prefix.iter().map(|s| s.to_string()).collect();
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
                // Only Journal accepts a positional end-of-options marker.
                let reserved = !matches!(tool, Tool::Journal) && mode.fields.iter().any(|f| match f.position {
                    Position::Option => text.strip_prefix("--") == Some(f.key),
                    _ => false,
                });
                if reserved { return Err(io::Error::other(format!("{key}: {text:?} is an option. Use an ID."))) }
            }
            if !v.is_boolean() { out.push(text); }
        }
    }
    if matches!(tool, Tool::Journal) {
        options.push("--".into());
        options.extend(out);
        out = options;
    }
    Ok(Invocation {target:mode.target, args:out})
}

pub(super) fn prepare(tool: Tool, args: Map<String, Value>) -> io::Result<Call> {
    let invocation = argv(tool, args)?;
    Ok(Box::new(move || call(invocation)))
}

fn call(Invocation {target, args}: Invocation) -> io::Result<String> {
    // The market's index answers here in less than a process takes to start.
    if target == "market" || target == "auctions" {
        let base = settings::resolve_dir()?;
        let text = if target == "market" { market_report::run_cli_text(&base, &args) } else { auctions::run_gone_args(&base, &args) }?;
        if text.len() > LIMIT && args[0] == "board" {
            return Err(io::Error::other("Board result exceeds 64 KiB. Reduce top or filter by items."));
        }
        return result(0, text.as_bytes());
    }
    let mut child = std::process::Command::new(std::env::current_exe()?);
    platform::hide_window(child.arg(target).args(&args));
    run_tool(&child, SCRIPT_TIMEOUT)
}

#[cfg(test)]
mod tests {
    use super::{Tool, argv};
    use serde_json::{Value, json};

    #[test]
    fn only_the_selected_modes_options_reach_target() {
        let check = |tool, args: Value, target, expected: &[&str]| {
            let actual = argv(tool, args.as_object().unwrap().clone()).unwrap();
            assert_eq!(actual.target, target);
            assert_eq!(actual.args, expected);
        };
        check(Tool::Journal,json!({"action":"belief","of":"main","subject":"--of","evidence":["- one","--why"]}),
            "journal",&["--evidence=- one","--evidence=--why","--of=main","--","belief","--of"]);
        check(Tool::Recipe,json!({"mode":"item","query":6948}),"recipes",&["item","6948"]);
        check(Tool::Combat,json!({"query":"Wolf"}),"combatlog",&["creature","Wolf"]);
        check(Tool::Harvest,json!({"action":"quest","query":"A Quest","blizzard":true}),
            "harvest",&["quest","A Quest","--blizzard"]);
        check(Tool::Market,json!({"mode":"gone","item":123,"house":"nEuTral","hours":2.5}),
            "auctions",&["gone","123","--house","Neutral","--hours","2.5"]);
        check(Tool::Market,json!({"mode":"history","item":[123,"Test Item"],"house":"Alliance"}),
            "market",&["history","123","Test Item","--house","Alliance"]);
        check(Tool::Market,json!({"mode":"board","house":"Horde","items":[1999,"2000"]}),
            "market",&["board","Horde","--top","50","--items","1999","--items","2000"]);
        check(Tool::Economy,json!({"mode":"crafts","min_demand":3,"sort":"margin_copper"}),
            "crafts",&["--stdout","--min-demand","3","--sort","margin_copper"]);
        check(Tool::Economy,json!({"mode":"farm","level":50,"band":0,"sort":"per_kill"}),
            "farm",&["50","--band","0","--sort","per_kill"]);
        check(Tool::Economy,json!({"mode":"farm_mob","mob":123,"character":"Test Character"}),
            "farm",&["mob","123","--character","Test Character"]);
        check(Tool::Economy,json!({"mode":"farm_sources","item":"Test Item","days":3}),
            "farm",&["sources","Test Item","--days","3"]);
    }
}
