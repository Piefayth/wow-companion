use super::{Value, json, model};
use wowsim_core::record::Fixture;

pub(super) static SCHEMA: Fixture<Value> = Fixture::new(|| {
    model().eval(
        r#"
    local s=M.Schema
    local older={}
    for version,fields in pairs(s.BEFORE) do older[tostring(version)]=fields end
    return {version=s.version,FLAGS=s.FLAGS,BEFORE=older,FIELDS=s.FIELDS,ROWS=s.ROWS,SOURCES=s.SOURCES}"#,
    )
});

pub(super) fn list(key: &str) -> bool {
    matches!(
        key,
        "add"
            | "drop"
            | "objectives"
            | "creatures"
            | "area"
            | "bonus"
            | "shiftedBonus"
            | "quests"
            | "spells"
            | "hops"
    )
}

fn number(word: &str) -> Value {
    if let Ok(n) = word.parse::<i64>() {
        json!(n)
    } else if let Ok(n) = word.parse::<f64>() {
        json!(n)
    } else {
        json!(word)
    }
}

fn field(name: &str, word: &str, row: bool, version: u64) -> Value {
    if list(name) {
        return Value::Array(
            word.split([',', '+'])
                .filter(|&v| v != "-")
                .map(|v| json!(v.parse::<i64>().unwrap()))
                .collect(),
        );
    }
    let empty = word == "." || word == "-" && version < 12;
    if matches!(
        name,
        "items" | "currencies" | "rewards" | "choices" | "range" | "events"
    ) {
        if empty {
            return json!({});
        }
        if word == "-" {
            return Value::Null;
        }
        let (sep, pair) = if row { ('+', '*') } else { (',', ':') };
        return Value::Object(
            word.split(sep)
                .map(|p| {
                    let (id, n) = p.split_once(pair).unwrap();
                    (
                        id.parse::<u64>().unwrap().to_string(),
                        json!(n.parse::<i64>().unwrap()),
                    )
                })
                .collect(),
        );
    }
    if word == "-" {
        return Value::Null;
    }
    if SCHEMA["FLAGS"].get(name).is_some() {
        assert!(matches!(word, "0" | "1"), "{name}: {word}");
        return json!(word == "1");
    }
    if name.starts_with("nameplate")
        || matches!(
            name,
            "result"
                | "by"
                | "window"
                | "via"
                | "class"
                | "what"
                | "as"
                | "open"
                | "state"
                | "error"
                | "edge"
                | "guid"
                | "soft"
        )
    {
        return json!(word);
    }
    number(word)
}

fn columns(fields: &Value) -> impl Iterator<Item = &str> {
    fields
        .as_array()
        .into_iter()
        .flatten()
        .map(|k| k.as_str().unwrap())
}

fn decode(line: &str, version: u64) -> Value {
    let mut words = line.split(' ');
    let dt = number(words.next().unwrap());
    let kind = words.next().unwrap();
    let mut rec = json!({"kind":kind,"dt":dt});
    if matches!(kind, "session" | "count") {
        for word in words {
            let (k, v) = word.split_once('=').unwrap_or((word, ""));
            rec[k] = match (k, v) {
                ("events", _) => field(k, v, false, SCHEMA["version"].as_u64().unwrap()),
                (_, "-") => Value::Null,
                ("install", _) => json!(v),
                _ => v.parse::<i64>().map_or_else(|_| json!(v), Value::from),
            };
        }
        return rec;
    }
    assert!((1..=SCHEMA["version"].as_u64().unwrap()).contains(&version));
    let fields = SCHEMA["BEFORE"][version.to_string()]
        .get(kind)
        .unwrap_or(&SCHEMA["FIELDS"][kind]);
    for (name, word) in columns(fields).zip(words) {
        match name {
            "source" => {
                rec["src"] = SCHEMA["SOURCES"][&word[..1]].clone();
                rec["id"] = if word == "-" {
                    Value::Null
                } else {
                    number(&word[1..])
                };
            }
            "rows" => {
                rec[name] = match word {
                    "-" if version >= 12 => Value::Null,
                    "." | "-" => json!([]),
                    _ => Value::Array(
                        word.split(',')
                            .map(|r| {
                                Value::Object(
                                    columns(&SCHEMA["ROWS"][kind])
                                        .zip(r.split('/'))
                                        .map(|(key, v)| (key.into(), field(key, v, true, version)))
                                        .collect(),
                                )
                            })
                            .collect(),
                    ),
                }
            }
            _ => rec[name] = field(name, word, false, version),
        }
    }
    rec
}

pub(super) fn parse(line: &str) -> Value {
    decode(line, SCHEMA["version"].as_u64().unwrap())
}

pub(super) fn records(chunks: &[impl AsRef<str>]) -> Vec<Value> {
    let mut out = vec![];
    for chunk in chunks {
        let (mut version, mut start) = (1, None);
        for line in chunk.as_ref().lines().filter(|l| !l.is_empty()) {
            let mut rec = decode(line, version);
            if rec["kind"] == "session" {
                version = rec["schema"].as_u64().unwrap_or(1);
                start = rec["time"].as_i64();
            }
            rec["at"] = json!(start.map(|s| s + rec["dt"].as_i64().unwrap()));
            out.push(rec);
        }
    }
    out
}
