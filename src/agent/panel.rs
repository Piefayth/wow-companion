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
    props["label"] = json!({"type":"string"});
    let mut keys = vec!["kind"];
    keys.extend_from_slice(required);
    object(props, &keys)
}

pub(crate) static DEFINITIONS: LazyLock<Value> = LazyLock::new(|| {
    let s = json!({"type":"string"});
    let i = json!({"type":"integer"});
    let n = json!({"type":"number"});
    let b = json!({"type":"boolean"});
    let strings = list(s.clone());
    let sections = json!({"type":"array","minItems":1,"items":reference("section")});
    let views = json!({"type":"array","minItems":1,"items":reference("view")});
    let positive = json!({"type":"integer","minimum":1});
    let nonblank = json!({"type":"string","minLength":1});
    // what a value means, a compare's metric (PanelBuild's COMPARE_COL)
    let metric = json!({"type":"string","enum":["price","vendor","bags","ilvl","level","kills","windows","place","distance"]});
    let mut kinds = Vec::new();
    let mut section = |kind: &str, mut props: Value, required: &[&str]| {
        for key in required {
            if props[*key]["type"] == "array" {
                props[*key]["minItems"] = json!(1);
            }
        }
        kinds.push(tagged(&[kind], props, required));
    };
    section("page", json!({"to":nonblank,"part":s}), &["to"]);
    section(
        "map",
        json!({"map":i,"route":b,"marks":list(reference("mark")),"areas":list(reference("area"))}),
        &["map"],
    );
    section("inventory", json!({"item":positive}), &["item"]);
    section("chart", json!({"item":positive,"span":s,"line":i,"house":s}), &["item"]);
    // a section's rows' weight in the panel's hierarchy: `lead` (the answer's own things, heavier) or
    // `aside` (what it points to, lighter); none, the ordinary weight
    let weight = json!({"type":"string","enum":["lead","aside"]});
    section("list", json!({"entries":list(reference("entry")),"weight":weight}), &["entries"]);
    section("compare", json!({"items":strings,"current":strings,"metrics":list(metric.clone()),"weights":reference("weights"),"weight":weight}), &["items"]);
    section("plan", json!({"steps":list(reference("stop"))}), &["steps"]);
    section("live", json!({"values":list(reference("value"))}), &["values"]);
    section("actions", json!({"buttons":list(reference("button"))}), &["buttons"]);
    section("facts", json!({"rows":list(reference("fact")),"weight":weight}), &["rows"]);
    let buttons: Vec<_> = ["macro", "guide", "pin", "to"].into_iter().map(|key| {
        let mut props = json!({"label":nonblank,"detail":s,"cost":b,"times":i,"open_tab":b});
        props[key] = if matches!(key, "guide" | "pin") { reference("place") } else { nonblank.clone() };
        object(props, &[key, "label"])
    }).collect();
    json!({
        "page":{"anyOf":[
            object(json!({"sections":sections,"title":s,"lead":s}), &["sections"]),
            object(json!({"views":views,"title":s,"lead":s}), &["views"]),
            object(json!({"to":nonblank,"part":s,"title":s,"lead":s}), &["to"])
        ]},
        "view":{"anyOf":[
            object(json!({"label":nonblank,"sections":sections}), &["sections","label"]),
            object(json!({"label":nonblank,"to":nonblank,"part":s}), &["to","label"])
        ]},
        "section":{"anyOf":kinds},
        "place":{"anyOf":[
            object(json!({"to":nonblank,"name":s}), &["to"]),
            object(json!({"map":positive,"x":n,"y":n,"name":s}), &["map","x","y"])
        ]},
        "mark":object(json!({"to":s,"x":n,"y":n,"label":s,"note":s}),&[]),
        "area":object(json!({"x":n,"y":n,"radius":n,"x0":n,"y0":n,"x1":n,"y1":n,"tone":s}),&[]),
        "entry":{"anyOf":[
            object(json!({"to":nonblank,"label":s,"note":s,"detail":s}), &["to"]),
            object(json!({"page":reference("page"),"label":s,"note":s,"detail":s}), &["page"]),
            object(json!({"map":positive,"x":n,"y":n,"label":s,"note":s}), &["map","x","y"]),
            object(json!({"macro":nonblank,"label":nonblank,"cost":b,"note":s}), &["macro","label"])
        ]},
        "stop":object(json!({"to":s,"need":i,"map":i,"x":n,"y":n,"label":s,"note":s,"macro":s,"cost":b}),&[]),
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
        // a fact is a thing (its own door and icon) or a typed value the panel formats: never words; a
        // value's `of` names the thing it is of (an address), so its values join that thing's row; its
        // `metric` (a compare's: what the value means) lets the row state each meaning once
        "fact":{"anyOf":[
            object(json!({"kind":{"type":"string","enum":["thing"]},"to":nonblank}),&["kind","to"]),
            tagged(&["count","percent"],json!({"n":n,"of":s,"metric":metric}),&["label","n"]),
            tagged(&["money"],json!({"copper":i,"of":s,"metric":metric}),&["label","copper"]),
            tagged(&["date"],json!({"at":i,"of":s}),&["label","at"]),
            tagged(&["change"],json!({"before":n,"after":n,"money":b,"of":s}),&["label","before","after"]),
            tagged(&["none"],json!({"of":s,"metric":metric}),&["label"])
        ]},
        "weights":object(json!({"source":{"type":"string","enum":["addon","profile","reasoning"]},"addon":s,"stats":{"type":"array","minItems":1,"items":reference("weight")}}),&["source","stats"]),
        "weight":object(json!({"stat":s,"weight":n}),&["stat","weight"])
    })
});

type Result<T> = std::result::Result<T, String>;

// Panel edits can target any conversation and change just a header. The merged page must match one complete branch.
pub(crate) fn edit_schema() -> Value {
    let mut edit = object(json!({
        "conversation":{"type":"string","minLength":1},
        "replace":{"type":"boolean"},
        "clear":{"type":"boolean"}
    }), &[]);
    for branch in DEFINITIONS["page"]["anyOf"].as_array().unwrap() {
        edit["properties"].as_object_mut().unwrap().extend(branch["properties"].as_object().unwrap().clone());
    }
    edit["$defs"] = DEFINITIONS.clone();
    edit
}

// Tags select a family. Where it has multiple shapes, their required fields
// must select exactly one. Never let declaration order break a tie.
fn shape_for(v: &Value, name: &str, path: &str) -> Result<&'static Value> {
    let def = &DEFINITIONS[name];
    let Some(branches) = def["anyOf"].as_array() else { return Ok(def) };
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
        return Err(format!("{path}: expected an ID"));
    }
    let ty = shape["type"].as_str().unwrap();
    if shape["enum"].as_array().is_some_and(|values| !values.contains(v)) {
        return Err(format!("{path}: unsupported value {v}"));
    }
    if shape["minimum"].as_i64().is_some_and(|min| v.as_i64().is_some_and(|n| n < min)) {
        return Err(format!("{path}: below minimum {}", shape["minimum"]));
    }
    if shape["minLength"] == 1 && v.as_str().is_some_and(|s| s.trim().is_empty()) {
        return Err(format!("{path}: blank"));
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
            let mut out = Vec::new();
            for (index, item) in arr.iter().enumerate() {
                if shape["items"]["type"] == "string" && item.as_str().is_some_and(|s| s.trim().is_empty()) {
                    return Err(format!("{path}[{}]: blank", index + 1));
                }
                match read(item, &shape["items"], &format!("{path}[{}]", index + 1), issues) {
                    Ok(item) => out.push(item),
                    // A comparison is positional. Dropping one cell would compare the wrong pair.
                    Err(e) if shape["items"]["type"] == "string" => return Err(e),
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
