//! One grammar for an engine's panel object and the fields admitted to the addon.
use serde_json::{Value, json};
use std::{io, sync::LazyLock};

use crate::message::{Msg, Value as Lua};

fn object(properties: Value, required: &[&str]) -> Value {
    json!({"type":"object","properties":properties,"required":required,"additionalProperties":false})
}

fn reference(name: &str) -> Value {
    json!({"$ref":format!("#/$defs/{name}")})
}
fn list(items: Value) -> Value {
    json!({"type":"array","items":items})
}

fn tagged(kinds: &[&str], mut props: Value, required: &[&str]) -> Value {
    props["kind"] = json!({"type":"string","enum":kinds});
    if props.get("label").is_none() {
        props["label"] = json!({"type":"string"});
    }
    if props.get("id").is_none() {
        props["id"] = reference("id");
    }
    let mut keys = vec!["kind"];
    keys.extend_from_slice(required);
    object(props, &keys)
}

pub(crate) static DEFINITIONS: LazyLock<Value> = LazyLock::new(|| {
    let s = json!({"type":"string"});
    let i = json!({"type":"integer"});
    let n = json!({"type":"number"});
    let b = json!({"type":"boolean"});
    let positive = json!({"type":"integer","minimum":1});
    let positive_num = json!({"type":"number","exclusiveMinimum":0});
    let nonblank = json!({"type":"string","minLength":1});
    let id = reference("id");
    let icon = reference("icon");
    let tone = reference("tone");
    let state = reference("state");
    let of = reference("of");
    let part = reference("part");
    let metric = reference("metric");
    let strings = list(nonblank.clone());
    let sections = json!({"type":"array","minItems":1,"items":reference("section")});
    let views = json!({"type":"array","minItems":1,"items":reference("view")});
    let ident = json!({"type":"string","minLength":1,"pattern":"^[a-z][a-z0-9_]*$"});
    let widget_data = reference("data");
    let mut kinds = Vec::new();
    let mut section = |kind: &str, mut props: Value, required: &[&str]| {
        for key in required {
            if props[*key]["type"] == "array" {
                props[*key]["minItems"] = json!(1);
            }
        }
        props["weight"] = reference("rank");
        kinds.push(tagged(&[kind], props, required));
    };
    section("page", json!({"to":nonblank,"part":part}), &["to"]);
    section(
        "map",
        json!({"map":i,"route":b,"marks":list(reference("mark")),"areas":list(reference("area"))}),
        &["map"],
    );
    section("inventory", json!({"item":positive}), &["item"]);
    section("chart", json!({"item":positive,"span":s,"line":i,"house":s}), &["item"]);
    section("list", json!({"entries":list(reference("entry"))}), &["entries"]);
    section("compare", json!({"items":strings,"current":strings,"metrics":list(metric.clone()),"weights":reference("weights")}), &["items"]);
    section("plan", json!({"style":{"type":"string","enum":["ledger","spine"]},"meta":s,"steps":list(reference("stop"))}), &["steps"]);
    section(
        "timeline",
        json!({
            "meta":s,
            "stops":list(object(json!({"id":id,"label":nonblank,"time":s,"state":state}), &["label"]))
        }),
        &["stops"],
    );
    section("live", json!({"values":list(reference("value"))}), &["values"]);
    section("actions", json!({"buttons":list(reference("button"))}), &["buttons"]);
    section("facts", json!({"rows":list(reference("fact"))}), &["rows"]);
    section("text", json!({"body":nonblank,"tone":tone,"meta":s}), &["body"]);
    section(
        "summary",
        json!({"items":list(object(json!({
            "id":id,"label":nonblank,"value":nonblank,"sub":s,
            "role":{"type":"string","enum":["lead","normal"]},
            "tone":tone,"sample":s
        }), &["label","value"]))}),
        &["items"],
    );
    section(
        "table",
        json!({
            "columns":list(object(json!({
                "title":nonblank,
                "align":{"type":"string","enum":["left","right"]},
                "dim":b
            }), &["title"])),
            "rows":list(object(json!({
                "id":id,"label":s,"cells":list(s.clone()),"tone":tone,"to":nonblank,"page":reference("page")
            }), &["cells"]))
        }),
        &["columns","rows"],
    );
    section("widget", json!({"name":ident,"data":widget_data,"fallback":s}), &["name"]);
    let buttons: Vec<_> = ["macro", "guide", "pin", "to"].into_iter().map(|key| {
        let mut props = json!({"id":id,"label":nonblank,"detail":s});
        props[key] = if matches!(key, "guide" | "pin") { reference("place") } else { nonblank.clone() };
        if key == "macro" { props["cost"] = b.clone(); }
        if key == "to" { props["open_tab"] = b.clone(); }
        object(props, &[key, "label"])
    }).collect();
    json!({
        "id":{"type":"string","minLength":1,"description":"Stable key for live patching"},
        "icon":{"anyOf":[positive,nonblank]},
        "tone":{"type":"string","enum":["normal","dim","gold","good","bad"]},
        "state":{"type":"string","enum":["queued","running","done","blocked","failed"]},
        "of":{"type":"string","description":"Row address, e.g. npc:9019"},
        "part":{"type":"string","description":"Page tab, e.g. Vendors"},
        "rank":{"type":"string","enum":["lead","aside"],"description":"Omit for open flow. Adjacent leads share a stage. Aside is quiet."},
        // what a value means, a compare's metric (PanelBuild's COMPARE_COL)
        "metric":{"type":"string","enum":["price","vendor","bags","ilvl","level","kills","windows","place","distance"]},
        "page":{"anyOf":[
            object(json!({"sections":sections,"title":s,"lead":s}), &["sections"]),
            object(json!({"views":views,"title":s,"lead":s}), &["views"]),
            object(json!({"to":nonblank,"part":part,"title":s,"lead":s}), &["to"])
        ]},
        "view":{"anyOf":[
            object(json!({"id":id,"label":nonblank,"lead":s,"sections":sections}), &["sections","label"]),
            object(json!({"id":id,"label":nonblank,"lead":s,"to":nonblank,"part":part}), &["to","label"])
        ]},
        "section":{"anyOf":kinds},
        "place":{"anyOf":[
            object(json!({"to":nonblank,"name":s}), &["to"]),
            object(json!({"map":positive,"x":n,"y":n,"name":s}), &["map","x","y"])
        ]},
        "mark":object(json!({"to":s,"x":n,"y":n,"label":s,"note":s}),&[]),
        "area":object(json!({"x":n,"y":n,"radius":n,"x0":n,"y0":n,"x1":n,"y1":n,"tone":s}),&[]),
        "entry":{"anyOf":[
            object(json!({"id":id,"to":nonblank,"label":s,"note":s,"detail":s,"right":s,"state":state,"tone":tone}), &["to"]),
            object(json!({"id":id,"page":reference("page"),"label":s,"note":s,"detail":s,"right":s,"state":state,"tone":tone}), &["page"]),
            object(json!({"id":id,"map":positive,"x":n,"y":n,"label":s,"note":s,"right":s,"state":state,"tone":tone}), &["map","x","y"]),
            object(json!({"id":id,"macro":nonblank,"label":nonblank,"cost":b,"note":s,"right":s,"state":state,"tone":tone}), &["macro","label"]),
            object(json!({"id":id,"text":nonblank,"detail":s,"note":s,"right":s,"state":state,"tone":tone}), &["text"])
        ]},
        "stop":object(json!({
            "id":id,"to":s,"need":i,"map":i,"x":n,"y":n,"label":s,"note":s,"body":s,
            "icon":icon,"time":s,"status":s,
            "macro":s,"cost":b,"state":state,
            "progress":object(json!({"n":n,"total":positive_num}), &["n","total"]),
            "page":reference("page")
        }),&[]),
        "value":{"anyOf":[
            tagged(&["quest","spell_cd","item_cd","aura","reputation","equipped","errand"],json!({"id":positive}),&["id"]),
            tagged(&["bag_count","bank_count","currency"],json!({"id":positive,"need":positive}),&["id"]),
            tagged(&["price"],json!({"id":positive,"house":s}),&["id"]),
            tagged(&["skill"],json!({"id":{"anyOf":[positive,nonblank]}}),&["id"]),
            tagged(&["xp","zone","bag_free"],json!({}),&[]),
            tagged(&["gold"],json!({"need":positive}),&[]),
            tagged(&["scan_age"],json!({"house":s}),&[]),
            tagged(&["distance"],json!({"target":nonblank}),&["target"]),
            tagged(&["distance"],json!({"map":positive,"x":n,"y":n}),&["map","x","y"]),
            tagged(&["countdown"],json!({"target":{"type":"integer","minimum":1,"description":"Absolute Unix time in seconds"}}),&["target"])
        ]},
        "button":{"anyOf":buttons},
        // a fact is a thing (its own door and icon) or a typed value the panel formats; a
        // value's `of` names the thing it is of (an address), so its values join that thing's row; its
        // `metric` (a compare's: what the value means) lets the row state each meaning once
        "fact":{"anyOf":[
            object(json!({"kind":{"type":"string","enum":["thing"]},"id":id,"to":nonblank}),&["kind","to"]),
            tagged(&["count","percent"],json!({"n":n,"of":of,"metric":metric}),&["label","n"]),
            tagged(&["money"],json!({"copper":i,"of":of,"metric":metric}),&["label","copper"]),
            tagged(&["date"],json!({"at":i,"of":of}),&["label","at"]),
            tagged(&["change"],json!({"before":n,"after":n,"money":b,"of":of}),&["label","before","after"]),
            tagged(&["none"],json!({"of":of,"metric":metric}),&["label"]),
            tagged(&["text"],json!({"label":nonblank,"value":s,"tone":tone,"of":of}),&["label","value"]),
            tagged(&["ratio"],json!({"label":nonblank,"n":n,"total":positive_num,"bar":b,"tone":tone,"note":s,"status":s,"icon":icon,"of":of}),&["label","n","total"])
        ]},
        "weights":object(json!({"source":{"type":"string","enum":["addon","profile","reasoning"]},"addon":s,"stats":{"type":"array","minItems":1,"items":reference("weight")}}),&["source","stats"]),
        "weight":object(json!({"stat":s,"weight":n}),&["stat","weight"]),
        "data":{"type":"string","description":"JSON object; keys ^[a-z][a-z0-9_]*$, no nulls, max depth 16"}
    })
});

type Result<T> = std::result::Result<T, String>;

fn patch_op_schema() -> Value {
    let id = reference("id");
    json!({"anyOf":[
        object(json!({
            "op":{"type":"string","enum":["upsert_section"]},
            "section":reference("section"),
            "view_id":id,
            "before":id,
            "after":id
        }), &["op","section"]),
        object(json!({
            "op":{"type":"string","enum":["remove_section"]},
            "id":id,
            "view_id":id
        }), &["op","id"]),
        object(json!({
            "op":{"type":"string","enum":["upsert_item"]},
            "section_id":id,
            "item":{"type":"object"},
            "view_id":id
        }), &["op","section_id","item"]),
        object(json!({
            "op":{"type":"string","enum":["remove_item"]},
            "section_id":id,
            "id":id,
            "view_id":id
        }), &["op","section_id","id"]),
        object(json!({
            "op":{"type":"string","enum":["upsert_view"]},
            "view":reference("view")
        }), &["op","view"]),
        object(json!({
            "op":{"type":"string","enum":["remove_view"]},
            "id":id
        }), &["op","id"]),
        object(json!({
            "op":{"type":"string","enum":["widget_data"]},
            "id":id,
            "data":reference("data"),
            "merge":{"type":"boolean"},
            "view_id":id
        }), &["op","id","data"])
    ]})
}

// Panel edits can target any conversation and change just a header or apply keyed patch ops.
// The merged page must match one complete branch.
pub(crate) fn edit_schema() -> Value {
    let mut edit = object(json!({
        "conversation":{"type":"string","minLength":1},
        "replace":{"type":"boolean"},
        "clear":{"type":"boolean"},
        "patch":{
            "type":"array",
            "minItems":1,
            "items":reference("patch_op"),
            "description":"Keyed live updates (upsert/remove sections, items, views, or widget_data)"
        }
    }), &[]);
    for branch in DEFINITIONS["page"]["anyOf"].as_array().unwrap() {
        edit["properties"].as_object_mut().unwrap().extend(branch["properties"].as_object().unwrap().clone());
    }
    let mut defs = DEFINITIONS.clone();
    defs["patch_op"] = patch_op_schema();
    edit["$defs"] = defs;
    edit
}

pub(crate) fn valid_key(s: &str) -> bool {
    let mut bytes = s.bytes();
    let Some(first) = bytes.next() else { return false };
    first.is_ascii_lowercase()
        && s.len() <= u8::MAX as usize
        && bytes.all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

pub(super) fn parse_widget_data(v: &Value, path: &str) -> Result<serde_json::Map<String, Value>> {
    let raw = v.as_str().ok_or_else(|| format!("{path}: expected JSON object string"))?;
    let parsed: Value = serde_json::from_str(raw)
        .map_err(|e| format!("{path}: invalid JSON: {e}"))?;
    match parsed {
        Value::Object(map) => Ok(map),
        _ => Err(format!("{path}: expected JSON object string")),
    }
}

fn read_data(v: &Value, path: &str, depth: usize) -> Result<Lua> {
    if depth > 16 {
        return Err(format!("{path}: widget data nesting exceeds 16"));
    }
    match v {
        Value::Null => Err(format!("{path}: null is not allowed in widget data")),
        Value::Bool(b) => Ok(Lua::Bool(*b)),
        Value::String(s) => Ok(Lua::Text(s.clone())),
        Value::Number(n) => {
            if let Some(i) = n.as_i64() {
                Ok(Lua::Int(i.into()))
            } else if let Some(u) = n.as_u64() {
                Ok(Lua::Int(u.into()))
            } else if let Some(f) = n.as_f64().filter(|f| f.is_finite()) {
                Ok(Lua::Float(f))
            } else {
                Err(format!("{path}: expected finite number"))
            }
        }
        Value::Array(arr) => {
            let mut out = Vec::with_capacity(arr.len());
            for (index, item) in arr.iter().enumerate() {
                out.push(read_data(item, &format!("{path}[{}]", index + 1), depth + 1)?);
            }
            Ok(Lua::List(out))
        }
        Value::Object(map) => {
            let mut entries = Vec::with_capacity(map.len());
            for (key, value) in map {
                if !valid_key(key) {
                    return Err(format!("{path}.{key}: key must match ^[a-z][a-z0-9_]*$"));
                }
                entries.push((key.clone(), read_data(value, &format!("{path}.{key}"), depth + 1)?));
            }
            Ok(Lua::Map(entries))
        }
    }
}

// Tags select a family. Where it has multiple shapes, their required fields
// must select exactly one. Never let declaration order break a tie.
fn shape_for(v: &Value, name: &str, path: &str) -> Result<&'static Value> {
    let def = &DEFINITIONS[name];
    let Some(branches) = def["anyOf"].as_array() else { return Ok(def) };
    if branches.iter().all(|b| b["type"] != "object") {
        return Ok(def);
    }
    let mut family = branches.iter().filter(|b| {
        b["properties"]["kind"]["enum"].as_array().is_none_or(|kinds| kinds.contains(&v["kind"]))
    }).peekable();
    let first = family.next().ok_or_else(|| format!("{path}.kind: unknown or missing {name} kind {}", v["kind"]))?;
    if family.peek().is_none() { return Ok(first) }
    let mut choices = std::iter::once(first).chain(family).filter(|b| {
        b["required"].as_array().unwrap().iter().all(|key| !v[key.as_str().unwrap()].is_null())
    });
    choices.next().filter(|_| choices.next().is_none())
        .ok_or_else(|| format!("{path}: expected exactly one {name} layout"))
}

fn fields(mut msg: Msg, value: &Value, shape: &'static Value, path: &str, issues: &mut Vec<String>) -> Result<Msg> {
    let obj = value.as_object().ok_or_else(|| format!("{path}: expected an object"))?;
    for key in obj.keys().filter(|key| !obj[*key].is_null() && shape["properties"].get(key).is_none()) {
        issues.push(format!("{path}.{key}: unrecognized field ignored"));
    }
    for key in shape["required"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        if value[key].is_null() {
            return Err(format!("{path}.{key}: required"));
        }
    }
    for (key, spec) in shape["properties"].as_object().unwrap() {
        if let Some(v) = obj.get(key).filter(|v| !v.is_null()) {
            msg = msg.field(key, read(v, spec, &format!("{path}.{key}"), issues)?);
        }
    }
    Ok(msg)
}

fn read(v: &Value, shape: &'static Value, path: &str, issues: &mut Vec<String>) -> Result<Lua> {
    if let Some(name) = shape["$ref"].as_str().and_then(|s| s.strip_prefix("#/$defs/")) {
        if name == "data" {
            let map = parse_widget_data(v, path)?;
            return read_data(&Value::Object(map), path, 0);
        }
        let def = shape_for(v, name, path)?;
        if name == "section" && v["kind"] == "compare" && !v["current"].is_null()
            && v["current"].as_array().map(Vec::len) != v["items"].as_array().map(Vec::len) {
            return Err(format!("{path}.current: expected one entry per item"));
        }
        return read(v, def, path, issues);
    }
    if let Some(options) = shape["anyOf"].as_array() {
        for opt in options {
            if let Ok(value) = read(v, opt, path, issues) {
                return Ok(value);
            }
        }
        return Err(format!("{path}: expected a positive integer or non-empty string"));
    }
    let ty = shape["type"].as_str().unwrap();
    if shape["enum"].as_array().is_some_and(|values| !values.contains(v)) {
        return Err(format!("{path}: unsupported value {v}"));
    }
    if shape["minimum"].as_i64().is_some_and(|min| v.as_i64().is_some_and(|n| n < min)) {
        return Err(format!("{path}: below minimum {}", shape["minimum"]));
    }
    if shape["exclusiveMinimum"].as_f64().is_some_and(|min| v.as_f64().is_some_and(|n| !(n > min))) {
        return Err(format!("{path}: must be greater than {}", shape["exclusiveMinimum"]));
    }
    if shape["minLength"] == 1 && v.as_str().is_some_and(|s| s.trim().is_empty()) {
        return Err(format!("{path}: blank"));
    }
    if shape["pattern"] == "^[a-z][a-z0-9_]*$" && v.as_str().is_some_and(|s| !valid_key(s)) {
        return Err(format!("{path}: must match ^[a-z][a-z0-9_]*$"));
    }
    let field = match ty {
        "string" => v.as_str().map(|s| Lua::Text(s.to_owned())),
        "boolean" => v.as_bool().map(Lua::Bool),
        "integer" => v.as_i64().map(|x| Lua::Int(x.into())),
        "number" => v.as_f64().map(Lua::Float),
        "object" => Some(Lua::Msg(fields(Msg::table(), v, shape, path, issues)?)),
        "array" => {
            let arr = v.as_array().ok_or_else(|| format!("{path}: expected a list"))?;
            if arr.is_empty() && shape["minItems"] == 1 {
                return Err(format!("{path}: expected at least one entry"));
            }
            // an entry that cannot be read is dropped with its indexed issue; its siblings stay
            let item_type = shape["items"]["type"].as_str().or_else(|| {
                shape["items"]["$ref"]
                    .as_str()
                    .and_then(|r| r.strip_prefix("#/$defs/"))
                    .and_then(|name| DEFINITIONS[name]["type"].as_str())
            });
            let mut out = Vec::new();
            for (index, item) in arr.iter().enumerate() {
                match read(item, &shape["items"], &format!("{path}[{}]", index + 1), issues) {
                    Ok(item) => out.push(item),
                    // Positional/enum string lists (compare items/current/metrics, table cells) cannot drop one entry.
                    Err(e) if item_type == Some("string") => return Err(e),
                    Err(e) => issues.push(e),
                }
            }
            if out.is_empty() && shape["minItems"] == 1 {
                return Err(format!("{path}: no entry could be read"));
            }
            Some(Lua::List(out))
        }
        _ => unreachable!(),
    };
    field.ok_or_else(|| format!("{path}: expected {ty}"))
}

pub(super) fn inbox(page: &Value, path: &str) -> Msg {
    let mut issues = Vec::new();
    let mut msg = match shape_for(page, "page", path)
        .and_then(|shape| fields(Msg::new("panel"), page, shape, path, &mut issues)) {
        Ok(msg) => msg,
        Err(error) => {
            if issues.is_empty() { issues.push(error); }
            Msg::new("panel")
        }
    };
    if !issues.is_empty() {
        msg = msg.texts("issues", issues);
    }
    msg
}

// Only validated fields enter the wire. Each scalar has a type tag, tables
// carry counts, and keys come exclusively from the shared schema.
fn encode(v: &Lua, out: &mut Vec<u8>, depth: usize) -> io::Result<()> {
    fn number(out: &mut Vec<u8>, text: String) {
        out.push(3);
        out.extend((text.len() as u16).to_be_bytes());
        out.extend(text.as_bytes());
    }
    if depth > 32 { return Err(io::Error::other("panel nesting exceeds 32")) }
    let length = |out: &mut Vec<u8>, n: usize| out.extend((n as u16).to_be_bytes());
    match v {
        Lua::Bool(b) => out.push(*b as u8),
        Lua::Text(s) => {
            out.push(2);
            let text = crate::stream::clip(s, s.len(), false).0;
            length(out, text.len());
            out.extend(text.as_bytes());
        }
        Lua::Int(n) => number(out, n.to_string()),
        Lua::Float(n) => number(out, n.to_string()),
        Lua::List(items) => {
            out.push(4);
            length(out, items.len());
            for item in items { encode(item, out, depth+1)? }
        }
        Lua::Map(entries) => {
            out.push(5);
            length(out, entries.len());
            for (key, value) in entries {
                out.push(key.len() as u8);
                out.extend(key.as_bytes());
                encode(value, out, depth+1)?;
            }
        }
        Lua::Msg(msg) => {
            out.push(5);
            length(out, msg.fields.len());
            for (key, value) in &msg.fields {
                out.push(key.len() as u8);
                out.extend(key.as_bytes());
                encode(value, out, depth+1)?;
            }
        }
    }
    if out.len() > crate::stream::PANEL {
        return Err(io::Error::new(io::ErrorKind::FileTooLarge,
            format!("panel draft exceeds {} wire bytes; shorten the preview", crate::stream::PANEL)));
    }
    Ok(())
}

pub(crate) fn draft(value: &Value) -> io::Result<Vec<u8>> {
    let mut issues = Vec::new();
    let msg = shape_for(value, "page", "panel")
        .and_then(|shape| fields(Msg::table(), value, shape, "panel", &mut issues));
    if !issues.is_empty() { return Err(io::Error::other(issues.join(", "))) }
    let msg = msg.map_err(io::Error::other)?;
    let mut bytes = Vec::new();
    encode(&Lua::Msg(msg), &mut bytes, 0)?;
    Ok(bytes)
}

pub(super) const INPUT_LIMIT: usize = 64 * 1024;

pub(super) fn items<'a>(page: &'a mut Value, key: &str) -> io::Result<&'a mut Vec<Value>> {
    let fields = page.as_object_mut().ok_or_else(|| io::Error::other("expected a panel object"))?;
    let list = fields.entry(key).or_insert(Value::Null);
    if list.is_null() { *list = json!([]); }
    list.as_array_mut().ok_or_else(|| io::Error::other(format!("panel.{key}: expected a list")))
}

#[test]
fn panel_contract() {
    let answer = super::spoken::spoken(&json!({"say":"", "steps":[{"kind":"panel", "panel":{"sections":[
        {"kind":"compare","items":["npc:11735"],"metrics":["level"]},
        {"kind":"actions","buttons":[{"label":"Look","to":"item:8170"}]}
    ]}}]}), None).unwrap();
    assert_eq!(answer.inbox.unwrap().lua(), include_str!("../../tools/panel_contract.txt").trim());
}

#[test]
fn incomplete_or_conflicting_targets_cannot_replace_a_draft() {
    for section in [
        json!({"kind":"list","entries":[{}]}),
        json!({"kind":"list","entries":[{"to":"item:1","page":{"to":"item:2"}}]}),
        json!({"kind":"page","to":" "}),
        json!({"kind":"actions","buttons":[{"label":"Guide","guide":{"map":1,"x":10}}]}),
        json!({"kind":"live","values":[{"kind":"distance","target":"npc:2","map":1,"x":10,"y":20}]}),
    ] {
        let page = json!({"sections":[section]});
        assert!(draft(&page).is_err(), "{page}");
        assert!(inbox(&page, "panel").has("issues"), "{page}");
    }
}

#[test]
fn malformed_controls_never_reach_history() {
    let msg = inbox(&json!({"sections":[
        {"kind":"actions","buttons":[{"label":"Nothing"},{"label":"Both","macro":"/x","to":"item:1"},
            {"label":"Blank","macro":" "},{"label":"Valid","macro":"/target Friend"}]},
        {"kind":"compare"}, {"kind":"compare","items":[]},
        {"kind":"compare","items":["a"],"current":["a","b"]},
        {"kind":"compare","items":["a",false],"current":["a","b"]},
        {"kind":"compare","items":["a"],"metrics":["level","invented"]}
    ]}), "panel").lua();
    assert!(msg.contains("Valid") && !msg.contains("kind = \"compare\"") && !msg.contains("Both"), "{msg}");
    for field in ["buttons[1]", "buttons[2]", "buttons[3]", "sections[2]", "sections[3]", "sections[4]", "sections[5]", "sections[6]"] {
        assert!(msg.contains(field), "{msg}");
    }
}

#[cfg(test)]
pub(crate) fn decode_wire(bytes: &[u8]) -> Result<Value> {
    fn take<'a>(bytes: &'a [u8], pos: &mut usize, n: usize) -> Result<&'a [u8]> {
        if *pos + n > bytes.len() { return Err("unexpected EOF".into()) }
        let slice = &bytes[*pos..*pos + n];
        *pos += n;
        Ok(slice)
    }
    fn u16_be(bytes: &[u8], pos: &mut usize) -> Result<usize> {
        let s = take(bytes, pos, 2)?;
        Ok(u16::from_be_bytes([s[0], s[1]]) as usize)
    }
    fn read_val(bytes: &[u8], pos: &mut usize, depth: usize) -> Result<Value> {
        if depth > 32 { return Err("depth > 32".into()) }
        let tag = take(bytes, pos, 1)?[0];
        if tag <= 1 { return Ok(Value::Bool(tag == 1)) }
        let n = u16_be(bytes, pos)?;
        match tag {
            2 => {
                let s = std::str::from_utf8(take(bytes, pos, n)?).map_err(|e| e.to_string())?;
                Ok(Value::String(s.to_owned()))
            }
            3 => {
                let s = std::str::from_utf8(take(bytes, pos, n)?).map_err(|e| e.to_string())?;
                let num: f64 = s.parse().map_err(|e: std::num::ParseFloatError| e.to_string())?;
                if !num.is_finite() { return Err("non-finite number".into()) }
                if let Ok(i) = s.parse::<i64>() {
                    Ok(json!(i))
                } else {
                    Ok(json!(num))
                }
            }
            4 => {
                let mut out = Vec::with_capacity(n);
                for _ in 0..n { out.push(read_val(bytes, pos, depth + 1)?); }
                Ok(Value::Array(out))
            }
            5 => {
                let mut map = serde_json::Map::new();
                for _ in 0..n {
                    let klen = take(bytes, pos, 1)?[0] as usize;
                    let key = std::str::from_utf8(take(bytes, pos, klen)?).map_err(|e| e.to_string())?.to_owned();
                    if !valid_key(&key) { return Err(format!("invalid wire key {key:?}")) }
                    if map.contains_key(&key) { return Err(format!("duplicate wire key {key:?}")) }
                    let val = read_val(bytes, pos, depth + 1)?;
                    map.insert(key, val);
                }
                Ok(Value::Object(map))
            }
            _ => Err(format!("unknown wire tag {tag}")),
        }
    }
    let mut pos = 0;
    let spec = read_val(bytes, &mut pos, 0)?;
    if pos != bytes.len() { return Err("trailing bytes".into()) }
    let obj = spec.as_object().ok_or("root must be table")?;
    if !obj.contains_key("to") && !obj.contains_key("sections") && !obj.contains_key("views") {
        return Err("root missing to/sections/views".into());
    }
    Ok(spec)
}

#[test]
fn v2_sections_facts_plan_list_and_views_round_trip_on_wire() {
    let page = json!({
        "title": "Market Desk",
        "lead": "Live snapshot",
        "views": [
            {
                "id": "overview",
                "label": "Overview",
                "lead": "Current scan summary",
                "sections": [
                    {"kind":"text","id":"intro","label":"Note","body":"Spread looks healthy.","tone":"good"},
                    {"kind":"summary","id":"kpi","label":"Totals","items":[
                        {"id":"gold","label":"Idle Gold","value":"1,420g","sub":"+85g today","role":"lead","tone":"gold","sample":"99,999g"},
                        {"id":"stock","label":"Posted","value":"42","role":"normal","tone":"dim"}
                    ]},
                    {"kind":"table","id":"lots","label":"Top Lots","columns":[
                        {"title":"Item","align":"left"},
                        {"title":"Price","align":"right","dim":false},
                        {"title":"Note","align":"left","dim":true}
                    ],"rows":[
                        {"id":"r1","label":"Ore","cells":["Thorium Ore","14g",""],"tone":"good","to":"item:10620"},
                        {"id":"r2","cells":["Arcane Crystal","48g","Thin"],"tone":"gold","page":{"to":"item:12363"}}
                    ]},
                    {"kind":"widget","id":"spark","label":"Ticker","name":"ah_ticker_2","data":json!({
                        "active": true,
                        "count": 12,
                        "ratio": 0.75,
                        "tags": ["ore", "bar"],
                        "nested": {"min_c": 100, "end": 200}
                    }).to_string(),"fallback":"Ticker unavailable"},
                    {"kind":"facts","id":"f1","rows":[
                        {"kind":"thing","id":"t1","to":"npc:9019"},
                        {"kind":"text","id":"ft1","label":"Status","value":"Ready","tone":"good"},
                        {"kind":"text","id":"ft2","label":"Empty","value":"","of":"npc:9019"},
                        {"kind":"ratio","id":"fr1","label":"Stock","n":12,"total":20,"bar":true,"tone":"gold","of":"npc:9019"}
                    ]},
                    {"kind":"plan","id":"p1","steps":[
                        {"id":"s1","label":"Buy ore","state":"running","progress":{"n":3,"total":10},"body":"Watch undercuts","page":{"to":"item:10620"}},
                        {"id":"s2","label":"Smelt","state":"queued","note":"At forge"}
                    ]},
                    {"kind":"list","id":"l1","entries":[
                        {"id":"e1","text":"Plain read-only line","detail":"Subtext","note":"Note","right":"45g","state":"done","tone":"good"},
                        {"id":"e2","to":"item:10620","right":"14g","state":"running","tone":"gold"},
                        {"id":"e3","page":{"to":"item:12363"},"right":"48g","state":"blocked","tone":"dim"},
                        {"id":"e4","map":1454,"x":50.5,"y":62.25,"right":"120 yd","state":"queued","tone":"normal"},
                        {"id":"e5","macro":"/cast Smelting","label":"Smelt","right":"Ready","state":"failed","tone":"bad"}
                    ]}
                ]
            },
            {"id":"ref","label":"Ref","lead":"Compendium page","to":"item:10620","part":"Vendors"}
        ]
    });
    let bytes = draft(&page).unwrap();
    let decoded = decode_wire(&bytes).unwrap();
    let mut expected = page.clone();
    expected["views"][0]["sections"][3]["data"] = json!({
        "active": true, "count": 12, "ratio": 0.75,
        "tags": ["ore", "bar"], "nested": {"min_c": 100, "end": 200}
    });
    assert_eq!(decoded, expected);

    // Mail.lua path must quote Lua keywords like `end` inside widget.data
    let lua = inbox(&page, "panel").lua();
    assert!(lua.contains(r#"["end"] = 200"#), "{lua}");
    assert!(!inbox(&page, "panel").has("issues"));
}

#[test]
fn v2_validation_rejects_invalid_widget_data_ratios_and_ambiguous_entries() {
    let bad_pages = [
        // widget name must match ^[a-z][a-z0-9_]*$
        json!({"sections":[{"kind":"widget","name":"BadName"}]}),
        json!({"sections":[{"kind":"widget","name":"1bad"}]}),
        json!({"sections":[{"kind":"widget","name":"a-b"}]}),
        json!({"sections":[{"kind":"widget","name":" "}]}),
        // widget data must be a JSON object string whose keys match ^[a-z][a-z0-9_]*$ and contain no nulls
        json!({"sections":[{"kind":"widget","name":"ok","data":{"a":1}}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":"not json"}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":"[1,2]"}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":r#"{"BadKey":1}"#}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":r#"{"a-b":1}"#}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":r#"{"nested":{"1x":true}}"#}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":r#"{"a":null}"#}]}),
        json!({"sections":[{"kind":"widget","name":"ok","data":r#"{"a":[1,null]}"#}]}),
        // text blank body or invalid tone
        json!({"sections":[{"kind":"text","body":"   "}]}),
        json!({"sections":[{"kind":"text","body":"Hi","tone":"loud"}]}),
        // summary empty items or blank label/value or bad role
        json!({"sections":[{"kind":"summary","items":[]}]}),
        json!({"sections":[{"kind":"summary","items":[{"label":" ","value":"1"}]}]}),
        json!({"sections":[{"kind":"summary","items":[{"label":"A","value":"1","role":"huge"}]}]}),
        // table empty columns/rows or non-string cell
        json!({"sections":[{"kind":"table","columns":[],"rows":[{"cells":["a"]}]}]}),
        json!({"sections":[{"kind":"table","columns":[{"title":"A"}],"rows":[]}]}),
        json!({"sections":[{"kind":"table","columns":[{"title":"A"}],"rows":[{"cells":[123]}]}]}),
        // fact ratio total must be > 0, label nonblank
        json!({"sections":[{"kind":"facts","rows":[{"kind":"ratio","label":"R","n":1,"total":0}]}]}),
        json!({"sections":[{"kind":"facts","rows":[{"kind":"ratio","label":"R","n":1,"total":-5}]}]}),
        json!({"sections":[{"kind":"facts","rows":[{"kind":"text","label":" ","value":"v"}]}]}),
        // plan stop progress total > 0 and valid state
        json!({"sections":[{"kind":"plan","steps":[{"label":"S","progress":{"n":0,"total":0}}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"S","state":"stuck"}]}]}),
        // list plain text entry conflicts with to/page/map/macro and rejects blank
        json!({"sections":[{"kind":"list","entries":[{"text":"   "}]}]}),
        json!({"sections":[{"kind":"list","entries":[{"text":"Row","to":"item:1"}]}]}),
        json!({"sections":[{"kind":"list","entries":[{"text":"Row","page":{"to":"item:1"}}]}]}),
    ];
    for page in bad_pages {
        assert!(draft(&page).is_err(), "expected error for {page}");
    }

    // Depth limit on widget.data: 16 nested levels ok, 17 rejected
    let mut ok_data = json!(1);
    for _ in 0..16 { ok_data = json!({"a": ok_data}); }
    assert!(draft(&json!({"sections":[{"kind":"widget","name":"ok","data":ok_data.to_string()}]})).is_ok());

    let mut deep_data = json!(1);
    for _ in 0..17 { deep_data = json!({"a": deep_data}); }
    let err = draft(&json!({"sections":[{"kind":"widget","name":"ok","data":deep_data.to_string()}]})).unwrap_err();
    assert!(err.to_string().contains("16"), "{err}");
}

#[test]
fn aesthetic_pass_plan_timeline_text_and_ratio_round_trip_and_validate() {
    let page = json!({
        "title": "Raid Prep",
        "lead": "Evening schedule",
        "sections": [
            {
                "kind": "timeline",
                "id": "tl1",
                "label": "Milestones",
                "meta": "3 stops",
                "stops": [
                    {"id": "m1", "label": "Buffs", "time": "19:00", "state": "done"},
                    {"id": "m2", "label": "Pull", "time": "19:20", "state": "running"},
                    {"label": "Loot"}
                ]
            },
            {
                "kind": "plan",
                "id": "p_spine",
                "label": "Run Order",
                "meta": "1 active, 2 steps",
                "style": "spine",
                "steps": [
                    {
                        "id": "s1",
                        "label": "Flask up",
                        "icon": 134400,
                        "time": "19:20",
                        "status": "Active",
                        "state": "running",
                        "progress": {"n": 1, "total": 2},
                        "body": "Pop Titan before pull"
                    },
                    {
                        "id": "s2",
                        "label": "Summon stragglers",
                        "icon": "Interface\\Icons\\Spell_Shadow_Twilight",
                        "time": "19:25",
                        "status": "Next",
                        "state": "queued",
                        "note": "Lock at entrance"
                    }
                ]
            },
            {
                "kind": "plan",
                "id": "p_ledger",
                "style": "ledger",
                "steps": [{"id": "l1", "label": "Repair"}]
            },
            {
                "kind": "text",
                "id": "t_lead",
                "label": "Callout",
                "meta": "Updated 19:20",
                "weight": "lead",
                "tone": "gold",
                "body": "Stack on skull for cleave."
            },
            {
                "kind": "text",
                "id": "t_aside",
                "meta": "Notes",
                "weight": "aside",
                "body": "Unboxed prose paragraph."
            },
            {
                "kind": "facts",
                "id": "f_meter",
                "rows": [
                    {
                        "kind": "ratio",
                        "id": "r1",
                        "label": "Fire Protection",
                        "n": 8,
                        "total": 10,
                        "bar": true,
                        "tone": "good",
                        "note": "2 left in bank",
                        "status": "Ready",
                        "icon": 134804
                    },
                    {
                        "kind": "ratio",
                        "id": "r2",
                        "label": "Mana Pots",
                        "n": 3,
                        "total": 10,
                        "bar": true,
                        "tone": "bad",
                        "note": "Restock before Rag",
                        "status": "Low",
                        "icon": "Interface\\Icons\\INV_Potion_76"
                    }
                ]
            }
        ]
    });
    let bytes = draft(&page).unwrap();
    assert_eq!(decode_wire(&bytes).unwrap(), page);
    assert!(!inbox(&page, "panel").has("issues"));

    for bad in [
        // plan.style enum + stop.icon union
        json!({"sections":[{"kind":"plan","style":"cards","steps":[{"label":"A"}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":0}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":-3}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":""}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":"   "}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":1.5}]}]}),
        json!({"sections":[{"kind":"plan","steps":[{"label":"A","icon":true}]}]}),
        // timeline requires nonempty stops with nonblank labels and valid states
        json!({"sections":[{"kind":"timeline"}]}),
        json!({"sections":[{"kind":"timeline","stops":[]}]}),
        json!({"sections":[{"kind":"timeline","stops":[{}]}]}),
        json!({"sections":[{"kind":"timeline","stops":[{"label":"   "}]}]}),
        json!({"sections":[{"kind":"timeline","stops":[{"label":"Pull","state":"paused"}]}]}),
        json!({"sections":[{"kind":"timeline","stops":[{"label":"Pull","extra":1}]}]}),
        // removed text.style is rejected cleanly (weight: "lead" supplies the stage)
        json!({"sections":[{"kind":"text","body":"Hi","style":"plaque"}]}),
        json!({"sections":[{"kind":"text","body":"Hi","style":"plain"}]}),
        json!({"sections":[{"kind":"text","body":"Hi","style":"boxed"}]}),
        // facts ratio icon union
        json!({"sections":[{"kind":"facts","rows":[{"kind":"ratio","label":"R","n":1,"total":2,"icon":0}]}]}),
        json!({"sections":[{"kind":"facts","rows":[{"kind":"ratio","label":"R","n":1,"total":2,"icon":" "}]}]}),
        json!({"sections":[{"kind":"facts","rows":[{"kind":"ratio","label":"R","n":1,"total":2,"icon":false}]}]}),
    ] {
        assert!(draft(&bad).is_err(), "expected error for {bad}");
    }
}

#[test]
fn astra_weight_on_all_15_section_kinds_and_button_schema_cleanup() {
    // Schema contract: rank replaces prominence, tightened of/part, all 15 section kinds carry weight.
    assert!(DEFINITIONS.get("prominence").is_none());
    assert_eq!(
        DEFINITIONS["rank"],
        json!({"type":"string","enum":["lead","aside"],"description":"Omit for open flow. Adjacent leads share a stage. Aside is quiet."})
    );
    assert_eq!(DEFINITIONS["of"]["description"], "Row address, e.g. npc:9019");
    assert_eq!(DEFINITIONS["part"]["description"], "Page tab, e.g. Vendors");
    let section_variants = DEFINITIONS["section"]["anyOf"].as_array().unwrap();
    assert_eq!(section_variants.len(), 15);
    for variant in section_variants {
        assert_eq!(variant["properties"]["weight"], json!({"$ref":"#/$defs/rank"}), "{variant}");
    }
    let text_variant = section_variants.iter().find(|v| v["properties"]["kind"]["enum"][0] == "text").unwrap();
    assert!(text_variant["properties"].get("style").is_none(), "{text_variant}");

    // Every one of the 15 section kinds admits weight: "lead", "aside", omitted, and null (Codex strict).
    let samples = [
        json!({"kind":"page","id":"s_page","to":"npc:9019","part":"Drops"}),
        json!({"kind":"map","id":"s_map","map":1451}),
        json!({"kind":"inventory","id":"s_inv","item":8170}),
        json!({"kind":"chart","id":"s_chart","item":8170}),
        json!({"kind":"list","id":"s_list","entries":[{"id":"e1","text":"Row"}]}),
        json!({"kind":"compare","id":"s_cmp","items":["item:8170"]}),
        json!({"kind":"plan","id":"s_plan","style":"ledger","steps":[{"id":"p1","label":"Go"}]}),
        json!({"kind":"timeline","id":"s_tl","stops":[{"id":"t1","label":"Pull"}]}),
        json!({"kind":"live","id":"s_live","values":[{"kind":"gold"}]}),
        json!({"kind":"actions","id":"s_act","buttons":[
            {"id":"b1","label":"Cast","macro":"/cast Smelting","cost":true,"detail":"Costs mats"},
            {"id":"b2","label":"Open","to":"counter:buy:8170","open_tab":true,"detail":"Review"},
            {"id":"b3","label":"Go","guide":{"to":"npc:9019"}},
            {"id":"b4","label":"Mark","pin":{"map":1451,"x":50.5,"y":40.25}}
        ]}),
        json!({"kind":"facts","id":"s_facts","rows":[{"kind":"ratio","label":"Pass","n":3,"total":4,"bar":true}]}),
        json!({"kind":"text","id":"s_text","body":"Open prose."}),
        json!({"kind":"summary","id":"s_sum","items":[{"label":"Tests","value":"48 / 48","tone":"good"}]}),
        json!({"kind":"table","id":"s_tbl","columns":[{"title":"Item"}],"rows":[{"cells":["Runecloth"]}]}),
        json!({"kind":"widget","id":"s_wid","name":"ticker_2","data":r#"{"ok":true}"#}),
    ];
    assert_eq!(samples.len(), 15);
    for w in ["lead", "aside"] {
        let weighted: Vec<Value> = samples.iter().map(|s| {
            let mut s = s.clone();
            s["weight"] = json!(w);
            s
        }).collect();
        let page = json!({"title":"Astra","sections":weighted});
        let bytes = draft(&page).unwrap();
        let mut expected = page.clone();
        expected["sections"][14]["data"] = json!({"ok":true});
        assert_eq!(decode_wire(&bytes).unwrap(), expected);
        let msg = inbox(&page, "panel");
        assert!(!msg.has("issues"), "{}", msg.lua());
        let lua = msg.lua();
        assert_eq!(lua.matches(&format!(r#"weight = "{w}""#)).count(), 15, "{lua}");
    }
    // Null weight (Codex strict output for omitted optional fields) is accepted and omitted on wire/Lua.
    let mut nulled = samples[11].clone();
    nulled["weight"] = Value::Null;
    let nulled_page = json!({"sections":[nulled]});
    let decoded = decode_wire(&draft(&nulled_page).unwrap()).unwrap();
    assert!(decoded["sections"][0].get("weight").is_none());
    let lua = inbox(&nulled_page, "panel").lua();
    assert!(!lua.contains("weight =") && !lua.contains("issues"), "{lua}");

    // Invalid weights, text.style, weight on non-section tagged items, and removed/misplaced button fields fail cleanly.
    for bad in [
        json!({"sections":[{"kind":"text","body":"Hi","weight":"normal"}]}),
        json!({"sections":[{"kind":"summary","weight":"plaque","items":[{"label":"A","value":"1"}]}]}),
        json!({"sections":[{"kind":"facts","weight":"","rows":[{"kind":"text","label":"A","value":"1"}]}]}),
        json!({"sections":[{"kind":"plan","weight":1,"steps":[{"label":"A"}]}]}),
        json!({"sections":[{"kind":"widget","weight":"hero","name":"ok"}]}),
        json!({"sections":[{"kind":"live","values":[{"kind":"gold","weight":"lead"}]}]}),
        json!({"sections":[{"kind":"facts","rows":[{"kind":"text","label":"A","value":"1","weight":"lead"}]}]}),
        json!({"sections":[{"kind":"text","body":"Hi","style":"plaque"}]}),
        json!({"sections":[{"kind":"text","body":"Hi","style":"plain"}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","macro":"/wave","times":2}]}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","macro":"/wave","open_tab":true}]}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","to":"item:8170","cost":true}]}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","to":"item:8170","times":1}]}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","guide":{"to":"npc:9019"},"cost":true}]}]}),
        json!({"sections":[{"kind":"actions","buttons":[{"label":"Go","pin":{"to":"npc:9019"},"open_tab":true}]}]}),
    ] {
        assert!(draft(&bad).is_err(), "expected error for {bad}");
        assert!(inbox(&bad, "panel").has("issues"), "expected issues for {bad}");
    }
    // Specifically verify inbox strips text.style and reports it as unrecognized.
    let style_msg = inbox(&json!({"sections":[{"kind":"text","body":"Hi","style":"plaque"}]}), "panel");
    let style_lua = style_msg.lua();
    assert!(style_lua.contains("sections[1].style: unrecognized field ignored") && !style_lua.contains("plaque"), "{style_lua}");

    let shared_bytes = serde_json::to_vec(&super::spoken::schema()).unwrap().len();
    let edit_bytes = serde_json::to_vec(&edit_schema()).unwrap().len();
    assert!(shared_bytes <= 17_820, "shared schema bytes: {shared_bytes}");
    assert!(edit_bytes <= 19_098, "panel_draft schema bytes: {edit_bytes}");
}
