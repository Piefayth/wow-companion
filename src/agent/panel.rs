//! One grammar for an engine's panel object and the fields admitted to the addon.
use serde_json::{Value, json};
use std::sync::LazyLock;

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

pub(super) static DEFINITIONS: LazyLock<Value> = LazyLock::new(|| {
    let s = json!({"type":"string"});
    let i = json!({"type":"integer"});
    let n = json!({"type":"number"});
    let b = json!({"type":"boolean"});
    let strings = list(s.clone());
    let sections = list(reference("section"));
    let mut kinds = Vec::new();
    let mut section = |kind: &str, mut props: Value, required: &[&str]| {
        props["kind"] = json!({"type":"string","enum":[kind]});
        props["label"] = s.clone();
        for key in required {
            if props[*key]["type"] == "array" {
                props[*key]["minItems"] = json!(1);
            }
        }
        let mut keys = vec!["kind"];
        keys.extend_from_slice(required);
        kinds.push(object(props, &keys));
    };
    let place = object(json!({"to":s,"map":i,"x":n,"y":n,"name":s}), &[]);
    section("page", json!({"to":s,"part":s}), &["to"]);
    section(
        "map",
        json!({"map":i,"route":b,"marks":list(reference("mark")),"areas":list(reference("area"))}),
        &["map"],
    );
    section("chart", json!({"item":i,"span":s,"line":i,"house":s}), &["item"]);
    section("list", json!({"entries":list(reference("entry"))}), &["entries"]);
    section("compare", json!({"items":strings,"metrics":strings}), &["items"]);
    section("plan", json!({"steps":list(reference("stop"))}), &["steps"]);
    section("live", json!({"values":list(reference("value"))}), &["values"]);
    section("actions", json!({"buttons":list(reference("button"))}), &["buttons"]);
    section("facts", json!({"rows":list(reference("row"))}), &["rows"]);
    json!({
        "page":object(json!({"to":s,"part":s,"title":s,"sections":sections,"views":list(reference("view"))}),&[]),
        "view":object(json!({"label":s,"to":s,"part":s,"sections":sections}), &["label"]),
        "section":{"anyOf":kinds},
        "place":place,
        "mark":object(json!({"to":s,"x":n,"y":n,"label":s,"note":s}),&[]),
        "area":object(json!({"x":n,"y":n,"radius":n,"x0":n,"y0":n,"x1":n,"y1":n,"tone":s}),&[]),
        "entry":object(json!({"to":s,"map":i,"x":n,"y":n,"label":s,"note":s,"detail":s,"macro":s,"cost":b,"page":reference("page")}),&[]),
        "stop":object(json!({"to":s,"need":i,"map":i,"x":n,"y":n,"label":s,"note":s,"macro":s,"cost":b}),&[]),
        "value":object(json!({"kind":{"type":"string","enum":["bag_count","bank_count","gold","currency","spell_cd","item_cd",
            "aura","quest","skill","xp","reputation","distance","zone","price","scan_age","countdown","bag_free","equipped","errand"]},
            "id":{"anyOf":[i,s]},"need":i,"target":i,"map":i,"x":n,"y":n,"house":s,"label":s}),&["kind"]),
        "button":object(json!({"label":s,"detail":s,"macro":s,"cost":b,"times":i,"guide":reference("place"),"pin":reference("place"),"to":s,"open_tab":b}),&["label"]),
        "row":object(json!({"key":s,"value":s,"tone":s}),&["key","value"])
    })
});

type Result<T> = std::result::Result<T, String>;

fn fields(mut msg: Msg, value: &Value, shape: &'static Value, path: &str, issues: &mut Vec<String>) -> Result<Msg> {
    let obj = value.as_object().ok_or_else(|| format!("{path}: expected an object"))?;
    for key in obj.keys().filter(|key| shape["properties"].get(key).is_none()) {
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
        if name == "section" {
            let kind = &v["kind"];
            let branch = def["anyOf"]
                .as_array()
                .unwrap()
                .iter()
                .find(|s| !kind.is_null() && s["properties"]["kind"]["enum"][0] == *kind)
                .ok_or_else(|| format!("{path}.kind: unknown or missing section kind {kind}"))?;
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
            let mut out = Vec::new();
            for (index, item) in arr.iter().enumerate() {
                match read(item, &shape["items"], &format!("{path}[{}]", index + 1), issues) {
                    Ok(item) => out.push(item),
                    Err(e) if matches!(shape["items"]["$ref"].as_str(), Some("#/$defs/section" | "#/$defs/view")) => {
                        issues.push(e)
                    }
                    Err(e) => return Err(e),
                }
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
