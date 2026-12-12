//! One grammar for an engine's panel object and the fields admitted to the addon.
use serde_json::{Value, json};
use std::{fs, io::{self, Read}, path::Path, sync::LazyLock};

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

pub(super) static DEFINITIONS: LazyLock<Value> = LazyLock::new(|| {
    let s = json!({"type":"string"});
    let i = json!({"type":"integer"});
    let n = json!({"type":"number"});
    let b = json!({"type":"boolean"});
    let strings = list(s.clone());
    let sections = list(reference("section"));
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
    let place = object(json!({"to":s,"map":i,"x":n,"y":n,"name":s}), &[]);
    section("page", json!({"to":s,"part":s}), &["to"]);
    section(
        "map",
        json!({"map":i,"route":b,"marks":list(reference("mark")),"areas":list(reference("area"))}),
        &["map"],
    );
    section("inventory", json!({"item":i}), &["item"]);
    section("chart", json!({"item":i,"span":s,"line":i,"house":s}), &["item"]);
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
        let mut props = json!({"label":s,"detail":s,"cost":b,"times":i,"open_tab":b});
        props[key] = if matches!(key, "guide" | "pin") { reference("place") } else { s.clone() };
        object(props, &["label", key])
    }).collect();
    json!({
        "page":object(json!({"to":s,"part":s,"title":s,"lead":s,"sections":sections,"views":list(reference("view"))}),&[]),
        "view":object(json!({"label":s,"to":s,"part":s,"sections":sections}), &["label"]),
        "section":{"anyOf":kinds},
        "place":place,
        "mark":object(json!({"to":s,"x":n,"y":n,"label":s,"note":s}),&[]),
        "area":object(json!({"x":n,"y":n,"radius":n,"x0":n,"y0":n,"x1":n,"y1":n,"tone":s}),&[]),
        "entry":object(json!({"to":s,"map":i,"x":n,"y":n,"label":s,"note":s,"detail":s,"macro":s,"cost":b,"page":reference("page")}),&[]),
        "stop":object(json!({"to":s,"need":i,"map":i,"x":n,"y":n,"label":s,"note":s,"macro":s,"cost":b}),&[]),
        "value":{"anyOf":[
            tagged(&["bag_count","bank_count","currency","spell_cd","item_cd","aura","quest","reputation","equipped","errand","price"],
                json!({"id":i,"need":i,"house":s}),&["id"]),
            tagged(&["skill"],json!({"id":{"anyOf":[i,s]}}),&["id"]),
            tagged(&["countdown"],json!({"target":i}),&["target"]),
            tagged(&["xp","zone","bag_free","gold","scan_age"],json!({"need":i,"id":i,"map":i,"x":n,"y":n,"house":s}),&[]),
            tagged(&["distance"],json!({"target":s,"map":i,"x":n,"y":n}),&[])
        ]},
        "button":{"anyOf":buttons},
        // a fact is a thing (its own door and icon) or a typed value the panel formats: never words; a
        // value's `of` names the thing it is of (an address), so its values join that thing's row; its
        // `metric` (a compare's: what the value means) lets the row state each meaning once
        "fact":{"anyOf":[
            object(json!({"kind":{"type":"string","enum":["thing"]},"to":s}),&["kind","to"]),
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
        let def = &DEFINITIONS[name];
        if let Some(branches) = def["anyOf"].as_array() {
            if name == "button" {
                let mut choices = branches.iter().filter(|b| !v[b["required"][1].as_str().unwrap()].is_null());
                let branch = choices.next().filter(|_| choices.next().is_none())
                    .ok_or_else(|| format!("{path}: expected exactly one of macro, guide, pin, to"))?;
                for key in ["label", "macro", "to"] {
                    if v[key].as_str().is_some_and(|s| s.trim().is_empty()) {
                        return Err(format!("{path}.{key}: blank"));
                    }
                }
                return read(v, branch, path, issues);
            }
            let kind = &v["kind"];
            let branch = branches
                .iter()
                .find(|s| s["properties"]["kind"]["enum"].as_array().unwrap().contains(kind))
                .ok_or_else(|| format!("{path}.kind: unknown or missing {name} kind {kind}"))?;
            if kind == "compare" {
                let items = v["items"].as_array();
                if !v["current"].is_null() && v["current"].as_array().map(Vec::len) != items.map(Vec::len) {
                    return Err(format!("{path}.current: expected one entry per item"));
                }
            }
            return read(v, branch, path, issues);
        }
        let msg = fields(Msg::table(), v, def, path, issues)?;
        if matches!(name, "page" | "view") && !content(&msg) {
            return Err(format!("{path}: no address or usable sections or views"));
        }
        return Ok(Lua::Msg(msg));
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

fn content(msg: &Msg) -> bool {
    msg.has("to") || msg.nonempty_list("sections") || msg.nonempty_list("views")
}

pub(super) fn inbox(step: &Value, index: usize) -> Msg {
    if step["close"] == true {
        return Msg::new("panel").flag("close", true);
    }
    let path = format!("steps[{index}].panel");
    let mut issues = Vec::new();
    let mut msg = match fields(Msg::new("panel"), &step["panel"], &DEFINITIONS["page"], &path, &mut issues) {
        Ok(msg) if content(&msg) => msg,
        result => {
            if issues.is_empty() {
                issues.push(result.err().unwrap_or_else(|| format!("{path}: no address or usable sections or views")));
            }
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
fn encode(v: &Lua, out: &mut Vec<u8>, depth: usize) -> Result<()> {
    fn number(out: &mut Vec<u8>, text: String) {
        out.push(3);
        out.extend((text.len() as u16).to_be_bytes());
        out.extend(text.as_bytes());
    }
    if depth > 32 { return Err("panel nesting exceeds 32".into()) }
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
    if out.len() > crate::stream::PANEL { return Err("panel draft exceeds six font slots".into()) }
    Ok(())
}

pub(crate) fn draft(value: &Value) -> Result<Vec<u8>> {
    let mut issues = Vec::new();
    let msg = fields(Msg::table(), value, &DEFINITIONS["page"], "panel", &mut issues)?;
    if !issues.is_empty() { return Err(issues.join(", ")) }
    if !content(&msg) { return Err("panel: no address or usable sections or views".into()) }
    let mut bytes = Vec::new();
    encode(&Lua::Msg(msg), &mut bytes, 0)?;
    Ok(bytes)
}

pub(super) const INPUT_LIMIT: usize = 64 * 1024;

fn parse(input: &mut dyn Read) -> io::Result<Value> {
    let mut bytes = Vec::new();
    input.take(INPUT_LIMIT as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > INPUT_LIMIT { return Err(io::Error::other("panel JSON exceeds 64 KiB")) }
    let value: Value = serde_json::from_slice(&bytes)?;
    draft(&value).map_err(io::Error::other)?;
    Ok(value)
}

pub(crate) fn submit(name: &str, input: Option<&mut dyn Read>) -> io::Result<()> {
    let slot = crate::typed::conversation(name).ok_or_else(|| io::Error::other("unknown conversation"))?;
    if std::env::var(wow_companion_settings::AGENT_SLOT).is_ok_and(|s| s != slot) {
        return Err(io::Error::other("panel must belong to this conversation"));
    }
    let (job, attempt) = crate::ledger::on_disk()?.leader(slot)
        .ok_or_else(|| io::Error::other("no running leader for this conversation"))?;
    write(&crate::runs::folder(job)?, slot, job, attempt, input)
}

fn write(dir: &Path, slot: &str, job: u64, attempt: u32, input: Option<&mut dyn Read>) -> io::Result<()> {
    let envelope = (slot, job, attempt, input.map(parse).transpose()?);
    wow_companion_settings::replace_file(dir.join(format!("panel-{attempt}.json")), &serde_json::to_vec(&envelope)?)
}

fn take(dir: &Path, slot: &str, job: u64, attempt: u32) -> Option<Vec<u8>> {
    let file = dir.join(format!("panel-{attempt}.json"));
    let claimed = file.with_extension("claimed");
    fs::rename(file, &claimed).ok()?;
    let data = fs::File::open(&claimed).and_then(|f| {
        serde_json::from_reader::<_, (String,u64,u32,Value)>(f.take(INPUT_LIMIT as u64 + 128)).map_err(io::Error::other)
    });
    let _ = fs::remove_file(claimed);
    let (s, j, a, value) = data.ok()?;
    if (s.as_str(),j,a) != (slot,job,attempt) { return None }
    if value.is_null() { Some(Vec::new()) } else { draft(&value).ok() }
}

pub(super) fn receive(run: &crate::runs::Run, dir: &Path) {
    let Some(attempt) = run.attempt() else { return };
    if let Some(bytes) = take(dir, &run.slot, run.job, attempt) {
        crate::stream::panel(&crate::stream::View {
            conv: crate::stream::conversation(&run.slot).unwrap(),
            lead_job: run.job, attempt, round: run.round, ..Default::default()
        }, bytes);
    }
}

#[test]
fn draft_handoff() {
    let dir = crate::stream::fixtures();
    fs::create_dir_all(&dir).unwrap();
    let put = |s: &str| write(&dir, "l1", 42, 3, Some(&mut s.as_bytes()));
    let valid = r#"{"to":"item:1"}"#;
    put(valid).unwrap();
    assert!(put(r#"{"sections":[{"kind":"bogus"}]}"#).unwrap_err().to_string().contains("bogus"));
    assert!(take(&dir,"l1",42,4).is_none());
    assert_eq!(take(&dir,"l1",42,3), Some(draft(&json!({"to":"item:1"})).unwrap()));
    assert!(take(&dir,"l1",42,3).is_none());
    put(valid).unwrap();
    assert!(take(&dir,"l1",43,3).is_none());
    assert!(put("null").is_err());
    write(&dir, "l1", 42, 3, None).unwrap();
    assert_eq!(take(&dir,"l1",42,3), Some(vec![]));
    assert!(draft(&json!({"to":"x".repeat(6000)})).is_err());
}

#[test]
fn panel_contract() {
    let answer = super::spoken::spoken(&json!({"say":"", "steps":[{"kind":"panel", "panel":{"sections":[
        {"kind":"compare","items":["npc:11735"],"metrics":["level"]},
        {"kind":"actions","buttons":[{"label":"Look","to":"item:8170"}]}
    ]}}]})).unwrap();
    assert_eq!(answer.inbox.unwrap().lua(), include_str!("../../tools/panel_contract.txt").trim());
}

#[test]
fn malformed_controls_never_reach_history() {
    let msg = inbox(&json!({"panel":{"sections":[
        {"kind":"actions","buttons":[{"label":"Nothing"},{"label":"Both","macro":"/x","to":"item:1"},
            {"label":"Blank","macro":" "},{"label":"Valid","macro":"/target Friend"}]},
        {"kind":"compare"}, {"kind":"compare","items":[]},
        {"kind":"compare","items":["a"],"current":["a","b"]},
        {"kind":"compare","items":["a",false],"current":["a","b"]},
        {"kind":"compare","items":["a"],"metrics":["level","invented"]}
    ]}}), 1).lua();
    assert!(msg.contains("Valid") && !msg.contains("kind = \"compare\"") && !msg.contains("Both"), "{msg}");
    for field in ["buttons[1]", "buttons[2]", "buttons[3]", "sections[2]", "sections[3]", "sections[4]", "sections[5]", "sections[6]"] {
        assert!(msg.contains(field), "{msg}");
    }
}
