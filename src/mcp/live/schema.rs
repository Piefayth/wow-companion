//! Each action has a closed input shape. Discovery merges the fields for clients
//! that require a single object at the root. Execution checks the selected shape.
use super::{Tool, Value, io, json};
use serde_json::Map;

fn object(required: &[&str], properties: Value) -> Value {
    json!({"type":"object","additionalProperties":false,"required":required,"properties":properties})
}

fn fields(properties: Value) -> Value {
    let keys: Vec<_> = properties.as_object().unwrap().keys().map(String::as_str).collect();
    object(&keys, properties.clone())
}

fn list(items: &Value) -> Value {
    json!({"type":"array","minItems":1,"items":items})
}

fn choices(values: &[&str]) -> Value {
    json!({"type":"string","enum":values})
}

struct Spec {
    description: &'static str,
    key: &'static str,
    actions: Vec<(&'static str, Value)>,
}

static NUMBERS: std::sync::LazyLock<Value> = std::sync::LazyLock::new(|| json!({
    "id":{"type":"integer","minimum":1,"maximum":u32::MAX},
    "amount":{"type":"integer","minimum":1,"maximum":9007199254740991u64}
}));

fn spec(tool: Tool) -> Spec {
    let id = json!({"$ref":"#/$defs/id"});
    let amount = json!({"$ref":"#/$defs/amount"});
    let text = json!({"type":"string","minLength":1});
    let which = json!({"anyOf":[id,text]});
    let flag = json!({"type":"boolean"});
    let xy = json!({"type":"number","minimum":0,"maximum":100});
    let point = fields(json!({"map":id,"x":xy,"y":xy,"name":text}));
    let address = json!({"type":"string","pattern":"^(npc|object|quest):[1-9][0-9]{0,9}$"});
    let house = json!({"type":"string","description":crate::mcp::HOUSE});
    let dest = object(&["to"], json!({"to":address,"role":choices(&["starts","ends"])}));
    let mut key = "action";
    let (description, actions) = match tool {
        Tool::Game => {
            key = "mode";
            (
                "Read live character, bags (item ID or name), loot (NPC or item, including the item’s recorded sources and recipe witnesses), travel (optional map and target), market_evidence (house and item) or look (item links, tips and auction listings). For several quests and items use one lua array of {WC.QuestState(id)} and WC.LiveValue.Holdings(id) calls. Only listed getters are accepted.",
                vec![
                    ("look", fields(json!({"items":{"type":"array","minItems":1,"maxItems":12,"items":id}}))),
                    ("travel", object(&[], json!({"map":id,"target":address,"role":choices(&["starts","ends"])}))),
                    ("market_evidence", fields(json!({"house":house,"item":id}))),
                    ("bags", object(&[], json!({"item":which}))),
                    ("character", fields(json!({}))),
                    ("loot", object(&[], json!({"npc":id,"item":id}))),
                    ("lua", fields(json!({"code":{"type":"string","description":super::GETTERS}}))),
                ],
            )
        }
        Tool::Nav => (
            "Find nearby places by name, title, role or zone. Aim by npc/object/quest/errand ID or to address. Pin a spot by to (except errands). Both accept map/x/y/name (0-100). Clear releases the arrow and optionally the panel pin.",
            vec![
                (
                    "find",
                    object(
                        &[],
                        json!({"name":text,"title":text,"role":text,"zone":text,
                "kind":choices(&["npc","object","quest"]),"limit":{"type":"integer","minimum":1,"maximum":40}}),
                    ),
                ),
                (
                    "aim",
                    json!({"anyOf":[dest,fields(json!({"to":{"type":"string","pattern":"^errand:[1-9][0-9]{0,9}$"}})),
                fields(json!({"npc":id})),fields(json!({"object":id})),
                object(&["quest"],json!({"quest":id,"role":choices(&["starts","ends"])})),fields(json!({"errand":id})),point]}),
                ),
                ("pin", json!({"anyOf":[dest,point]})),
                ("clear", object(&[], json!({"pins":flag}))),
            ],
        ),
        Tool::Errand => {
            let place = json!({"anyOf":[fields(json!({"npc":id})),fields(json!({"object":id})),fields(json!({"sells":id})),
                object(&["nearest"],json!({"nearest":choices(&["innkeeper","repair","vendor","trainer","class","bank","mailbox","auction","flight","stable"]),"line":id})),
                object(&["map","x","y"],json!({"map":id,"x":xy,"y":xy,"name":text}))]});
            let due = fields(json!({"from":amount,"to":amount}));
            let mail = choices(&["items", "auction"]);
            let counts = |min: u8| {
                json!({"type":"object","additionalProperties":false,"minProperties":1,
                "patternProperties":{"^[1-9][0-9]{0,9}$":{"type":"integer","minimum":min,"maximum":4294967295u32}}})
            };
            let mut done = object(
                &[],
                json!({
                    "have":{"anyOf":[object(&["item"],json!({"item":id,"count":id,"mail":mail})),
                        object(&["items"],json!({"items":list(&id),"mail":mail}))]},
                    "visit":object(&["npc"],json!({"npc":id,"kind":choices(&["merchant","trainer","gossip","bank","any"])})),
                    "reach":{"anyOf":[fields(json!({"zone":id})),object(&["map","x","y"],json!({"map":id,"x":xy,"y":xy,"r":{"type":"number","exclusiveMinimum":0}}))]},
                    "quest":object(&["id"],json!({"id":id,"state":choices(&["accepted","complete","turnedin"])})),
                    "level":{"type":"integer","minimum":2,"maximum":80},
                    "currency":fields(json!({"id":id,"count":id})),
                    "skill":fields(json!({"name":text,"rank":id})),
                    "known":fields(json!({"spell":id})),
                    "scanned":object(&["house"],json!({"house":house,"after":{"type":"integer","minimum":0}})),
                    "bought":{"anyOf":[object(&["item","count"],json!({"item":id,"count":id,"limit":amount,"partial":flag})),
                        object(&["items"],json!({"items":list(&id),"limit":amount}))]},
                    "bid":fields(json!({"auction":amount,"item":id,"amount":amount})),
                    "posted":object(&["item","count","each","length"],json!({"item":id,"count":id,"each":amount,"bid":amount,"length":{"type":"integer","minimum":1,"maximum":3}})),
                    "cancelled":fields(json!({"item":id,"auctions":list(&amount)})),
                    "collected":fields(json!({"source":choices(&["auction"])})),
                    "sent":{"anyOf":[fields(json!({"to":text,"money":amount})),
                        object(&["to","items"],json!({"to":text,"items":counts(1),"keep":counts(0),"money":amount}))]}
                }),
            );
            done["minProperties"] = json!(1);
            (
                "List open errands (optional plan), get or aim by id, route by plan. Add text and done to get errand:<id> immediately. Edit/remove by id (number or matching text). Edit due:false or null clears it. Only the player presses to act.",
                vec![
                    ("list", object(&[], json!({"plan":text}))),
                    ("get", fields(json!({"id":id}))),
                    (
                        "add",
                        object(
                            &["text", "done"],
                            json!({"text":text,"note":{"type":"string"},"place":place,"done":done,
                    "plan":text,"step":id,"after":text,"needs":{"anyOf":[id,list(&id)]},"due":due,"everyone":flag}),
                        ),
                    ),
                    (
                        "edit",
                        object(
                            &["id"],
                            json!({"id":which,"text":text,"note":{"type":"string"},"place":place,
                    "due":{"anyOf":[due,{"type":"boolean","enum":[false]},{"type":"null"}]}}),
                        ),
                    ),
                    ("remove", fields(json!({"id":which}))),
                    ("aim", fields(json!({"id":id}))),
                    ("route", fields(json!({"plan":text}))),
                ],
            )
        }
        Tool::Cvar => {
            let name = json!({"type":"string","pattern":"^[A-Za-z0-9_]+$"});
            (
                "Get a CVar by name or names, search by query (30 results), or set a requested public, writable UI setting and verify it.",
                vec![
                    ("get", json!({"anyOf":[fields(json!({"name":name})),fields(json!({"names":list(&name)}))]})),
                    ("search", fields(json!({"query":text}))),
                    ("set", fields(json!({"name":name,"value":{"anyOf":[{"type":"string"},{"type":"number"},flag]}}))),
                ],
            )
        }
        Tool::Pickup => {
            key = "ticket";
            ("Pick up the queued player messages for this turn once, using the notified ticket.", vec![])
        }
        _ => unreachable!(),
    };
    Spec { description, key, actions }
}

fn ticket() -> Value {
    json!({"type":"string","pattern":"^[1-9][0-9]*$"})
}

pub(in crate::mcp) fn definition(tool: Tool) -> (&'static str, Value) {
    let Spec { description, key, actions } = spec(tool);
    let mut props = json!({});
    props[key] = if actions.is_empty() { ticket() } else { choices(&actions.iter().map(|x| x.0).collect::<Vec<_>>()) };
    for (_, shape) in &actions {
        for variant in shape["anyOf"].as_array().map(Vec::as_slice).unwrap_or(std::slice::from_ref(shape)) {
            for (k, v) in variant["properties"].as_object().unwrap() {
                match props.get(k) {
                    None => props[k] = v.clone(),
                    Some(old) if old == v || old["anyOf"].as_array().is_some_and(|a| a.contains(v)) => (),
                    Some(old) if v["anyOf"].as_array().is_some_and(|a| a.contains(old)) => props[k] = v.clone(),
                    Some(old) => props[k] = json!({"anyOf":[old,v]}),
                }
            }
        }
    }
    if matches!(tool, Tool::Nav) {
        props["to"]["description"] = "npc:123, object:123, quest:123 (role starts/ends), or errand:123 for aim".into();
    }
    let mut schema = object(&[key], props);
    if matches!(tool, Tool::Game | Tool::Nav | Tool::Errand) {
        schema["$defs"]["id"] = NUMBERS["id"].clone();
        if matches!(tool, Tool::Errand) { schema["$defs"]["amount"] = NUMBERS["amount"].clone() }
    }
    (description, schema)
}

fn keys(properties: &Value) -> String {
    properties.as_object().unwrap().keys().cloned().collect::<Vec<_>>().join(", ")
}

fn check(v: &Value, s: &Value, path: &str) -> io::Result<()> {
    let s = match s["$ref"].as_str() {
        Some(reference) => &NUMBERS[reference.strip_prefix("#/$defs/").unwrap()],
        None => s,
    };
    let invalid = || io::Error::other(match s["type"].as_str() {
        Some("object") => format!("{path}: expected object with keys {}", keys(&s["properties"])),
        _ => format!("{path}: expected {s}"),
    });
    if let Some(variants) = s["anyOf"].as_array() {
        let mut errors = Vec::new();
        for variant in variants {
            match check(v, variant, path) {
                Ok(()) => return Ok(()),
                Err(e) => errors.push(e.to_string()),
            }
        }
        return Err(io::Error::other(errors.join(" OR ")));
    }
    if s["enum"].as_array().is_some_and(|options| !options.contains(v)) {
        return Err(invalid());
    }
    let min = |key: &str| s[key].as_u64().unwrap_or_default() as usize;
    match s["type"].as_str().unwrap() {
        "object" => {
            let args = v.as_object().ok_or_else(invalid)?;
            if args.len() < min("minProperties") {
                return Err(invalid());
            }
            for k in s["required"].as_array().into_iter().flatten().filter_map(Value::as_str) {
                if !args.contains_key(k) {
                    return Err(io::Error::other(format!("{path}.{k} required")));
                }
            }
            for (k, val) in args {
                let field = if let Some(patterns) = s["patternProperties"].as_object() {
                    if !k.parse::<u32>().is_ok_and(|n| n > 0 && n.to_string() == *k) {
                        return Err(io::Error::other(format!("{path}.{k}: expected positive item ID")));
                    }
                    patterns.values().next().unwrap()
                } else {
                    s["properties"].get(k).ok_or_else(|| io::Error::other(format!("Unknown field {path}.{k}. Allowed: {}", keys(&s["properties"]))))?
                };
                check(val, field, &format!("{path}.{k}"))?;
            }
        }
        "array" => {
            let a = v.as_array().ok_or_else(invalid)?;
            if a.len() < min("minItems") || s["maxItems"].as_u64().is_some_and(|n| a.len() > n as usize) {
                return Err(invalid());
            }
            for (i, x) in a.iter().enumerate() {
                check(x, &s["items"], &format!("{path}[{i}]"))?
            }
        }
        "string" => {
            let t = v.as_str().ok_or_else(invalid)?;
            if t.trim().len() < min("minLength")
                || s["pattern"].as_str().is_some_and(|p| !regex::Regex::new(p).unwrap().is_match(t))
            {
                return Err(invalid());
            }
        }
        "number" | "integer" => {
            let n = v.as_f64().ok_or_else(invalid)?;
            if s["type"] == "integer" && !v.is_u64()
                || s["minimum"].as_f64().is_some_and(|m| n < m)
                || s["exclusiveMinimum"].as_f64().is_some_and(|m| n <= m)
                || s["maximum"].as_f64().is_some_and(|m| n > m)
            {
                return Err(invalid());
            }
        }
        "boolean" if v.is_boolean() => (),
        "null" if v.is_null() => (),
        _ => return Err(invalid()),
    }
    Ok(())
}

pub(super) fn validate(tool: Tool, mut args: Map<String, Value>) -> io::Result<(String, Value)> {
    let Spec { key, actions, .. } = spec(tool);
    let selector = args.remove(key).unwrap_or_default();
    let mut args = Value::Object(args);
    if actions.is_empty() {
        check(&selector, &ticket(), key)?;
        check(&args, &fields(json!({})), "pickup_followups")?;
    } else {
        let (_, shape) = actions
            .iter()
            .find(|(name, _)| selector == *name)
            .ok_or_else(|| io::Error::other(format!("Expected {key}: {}",
                actions.iter().map(|a| a.0).collect::<Vec<_>>().join(", "))))?;
        let house = match tool {
            Tool::Game if selector == "market_evidence" => args.get_mut("house"),
            Tool::Errand if selector == "add" => args.pointer_mut("/done/scanned/house"),
            _ => None,
        };
        if let Some(h) = house {
            *h = h.as_str().and_then(crate::mcp::house)
                .ok_or_else(|| io::Error::other(format!("house: expected {}", crate::mcp::HOUSE)))?.into();
        }
        check(&args, shape, selector.as_str().unwrap())?;
        if matches!(tool, Tool::Nav) && let Some(to) = args["to"].as_str() {
            let (kind, id) = to.split_once(':').unwrap();
            let id = id.parse::<u32>().map_err(|_| io::Error::other("to: ID exceeds 4294967295"))?;
            if args.get("role").is_some() && kind != "quest" {
                return Err(io::Error::other("role requires a quest address"));
            }
            if kind == "errand" { args["errand"] = id.into() }
        }
    }
    Ok((selector.as_str().unwrap().to_owned(), args))
}
