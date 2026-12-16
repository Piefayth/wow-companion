//! Native Rust MCP handler for `item_info` (lookup and compare), backed directly by `crate::items`.

use std::io;

use serde_json::{Map, Value, json};

use super::{Call, LIMIT};
use crate::items;

pub(super) fn definition() -> (&'static str, Value) {
    let name = json!({"anyOf":[{"type":"string","minLength":1},{"type":"integer","minimum":1}]});
    let names = json!({"type":"array","minItems":1,"items":name});
    (
        "Look up items by name or ID for stats and availability, or compare current and proposed gear sets.",
        json!({
            "type": "object",
            "properties": {
                "mode": {"type": "string", "enum": ["lookup", "compare"], "default": "lookup"},
                "items": names,
                "current": names,
                "proposed": names
            },
            "required": [],
            "additionalProperties": false
        }),
    )
}

fn parse_names(args: &mut Map<String, Value>, mode: &str, key: &str, reject_dash_dash: bool) -> io::Result<Vec<String>> {
    let Some(value) = args.remove(key) else {
        return Err(io::Error::other(format!("{key} required")));
    };
    let Value::Array(arr) = value else {
        return Err(io::Error::other(format!("{mode}.{key}: expected non-empty array of item names or IDs")));
    };
    if arr.is_empty() {
        return Err(io::Error::other(format!("{mode}.{key}: expected non-empty array of item names or IDs")));
    }
    let mut out = Vec::with_capacity(arr.len());
    for v in arr {
        let text = match v {
            Value::String(s) => {
                let t = s.trim();
                if t.is_empty() || t.contains('\0') {
                    return Err(io::Error::other(format!("{mode}.{key}: invalid item name")));
                }
                t.to_owned()
            }
            Value::Number(n) if n.as_u64().is_some_and(|id| id > 0) => n.to_string(),
            _ => return Err(io::Error::other(format!("{mode}.{key}: expected positive integer or string"))),
        };
        if reject_dash_dash && text == "--" {
            return Err(io::Error::other(format!("{key}: \"--\" is reserved. Use an ID.")));
        }
        out.push(text);
    }
    Ok(out)
}

fn truncate_limit(text: String) -> String {
    if text.len() <= LIMIT {
        return text.trim_end().to_owned();
    }
    const TAIL: &str = "\n[truncated]";
    let mut end = LIMIT - TAIL.len();
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    format!("{}{TAIL}", &text[..end])
}

pub(super) fn prepare(mut args: Map<String, Value>) -> io::Result<Call> {
    let mode = match args.remove("mode") {
        None => "lookup".to_owned(),
        Some(Value::String(s)) if s == "lookup" || s == "compare" => s,
        _ => return Err(io::Error::other("Expected mode: lookup, compare")),
    };
    match mode.as_str() {
        "lookup" => {
            if let Some(key) = args.keys().find(|k| *k != "items") {
                return Err(io::Error::other(format!("Unknown field {key} for lookup. Allowed fields: items")));
            }
            let queries = parse_names(&mut args, "lookup", "items", false)?;
            Ok(Box::new(move || items::lookup_text(&queries).map(truncate_limit)))
        }
        "compare" => {
            if let Some(key) = args.keys().find(|k| *k != "current" && *k != "proposed") {
                return Err(io::Error::other(format!(
                    "Unknown field {key} for compare. Allowed fields: current, proposed"
                )));
            }
            let current = parse_names(&mut args, "compare", "current", false)?;
            let proposed = parse_names(&mut args, "compare", "proposed", true)?;
            Ok(Box::new(move || items::compare_text(&current, &proposed).map(truncate_limit)))
        }
        _ => unreachable!(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_lookup_and_compare_arguments() {
        assert!(prepare(json!({"items": [11815, "Hearthstone"]}).as_object().unwrap().clone()).is_ok());
        assert!(prepare(json!({"items": ["bake", "pack"]}).as_object().unwrap().clone()).is_ok());
        assert!(prepare(json!({"mode": "compare", "current": [1, 2], "proposed": ["New Gear", 4]}).as_object().unwrap().clone()).is_ok());
        assert!(prepare(json!({"items": []}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"items": ["bad\0input"]}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"mode": "compare", "current": [1], "proposed": ["--"]}).as_object().unwrap().clone()).is_err());
        assert!(prepare(json!({"mode": "pack", "items": [1]}).as_object().unwrap().clone()).is_err());
    }
}
