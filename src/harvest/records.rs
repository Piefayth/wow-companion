//! Read journal fields in place and materialize typed values only for export.
use serde_json::{Map, Value};
use std::{collections::BTreeMap, io};

include!(concat!(env!("OUT_DIR"), "/harvest.rs"));

pub(crate) fn stamp(at: Option<i64>) -> String {
    at.and_then(|n| time::OffsetDateTime::from_unix_timestamp(n).ok())
        .map(|t| format!("{} {:02}:{:02}:{:02} UTC", t.date(), t.hour(), t.minute(), t.second()))
        .unwrap_or_else(|| "?".into())
}

#[derive(Clone, Copy)]
pub(crate) struct Record<'a> {
    pub kind: &'a str,
    dt: Option<i64>,
    pub at: Option<i64>,
    pub who: &'a str,
    pub schema: u32,
    pub chunk: usize,
    pub ordinal: usize,
    pub line: &'a str,
    names: &'static [&'static str],
    data: &'a str,
    sep: char,
}

impl<'a> Record<'a> {
    pub fn pairs(self) -> impl Iterator<Item = (&'static str, &'a str)> {
        self.names.iter().copied().zip(self.data.split(self.sep))
    }
    pub fn get(self, key: &str) -> &'a str {
        if matches!(self.kind, "session" | "count") {
            return self.header().find(|(k, _)| *k == key).map_or("-", |(_, v)| v);
        }
        self.pairs().find(|(k, _)| *k == key).map_or("-", |(_, v)| v)
    }
    pub fn header(self) -> impl Iterator<Item = (&'a str, &'a str)> {
        self.data.split(' ').filter_map(|w| w.split_once('='))
    }
    pub fn number(self, key: &str) -> Option<i64> {
        self.get(key).parse().ok()
    }
    pub fn float(self, key: &str) -> Option<f64> {
        self.get(key).parse().ok()
    }
    pub fn rows(self) -> impl Iterator<Item = Self> {
        self.get("rows")
            .split(',')
            .filter(|s| !matches!(*s, "-" | "." | ""))
            .map(move |row| Self {
                data: row,
                names: columns(self.kind),
                sep: '/',
                ..self
            })
    }
    pub fn source(self) -> (&'static str, &'a str) {
        let s = self.get("source");
        let mut chars = s.chars();
        match chars.next().and_then(source_kind) {
            Some(kind) => (kind, chars.as_str()),
            None => ("unnamed", "-"),
        }
    }

    fn amounts(self, word: &'a str) -> impl Iterator<Item = Option<(i64, i64)>> {
        let (sep, pair) = if self.sep == '/' { ('+', '*') } else { (',', ':') };
        word.split(sep).map(move |entry| {
            let (id, n) = entry.split_once(pair)?;
            Some((id.parse().ok()?, n.parse().ok()?))
        })
    }

    pub fn quantities(self, name: &str) -> BTreeMap<i64, i64> {
        self.amounts(self.get(name)).flatten().collect()
    }

    fn value(self, name: &str, word: &'a str) -> io::Result<Value> {
        let invalid = || io::Error::other(format!("invalid {name} on {} line {}", self.kind, self.ordinal));
        // Schema 12 distinguished unknown collections (-) from empty ones (.).
        let known = word != "-" || self.schema < 12;
        Ok(match name {
            "rows" if known => Value::Array(self.rows().map(Self::decoded_fields).collect::<io::Result<_>>()?),
            "items" | "currencies" | "rewards" | "choices" | "range" | "events" if known => {
                let mut table = Map::new();
                if !matches!(word, "-" | ".") {
                    for pair in self.amounts(word) {
                        let (id, n) = pair.ok_or_else(invalid)?;
                        table.insert(id.to_string(), n.into());
                    }
                }
                Value::Object(table)
            }
            "add" | "drop" | "objectives" | "creatures" | "area" | "bonus" | "shiftedBonus"
            | "quests" | "spells" | "hops" => {
                if word == "-" {
                    Value::Array(Vec::new())
                } else {
                    Value::Array(word.split([',', '+']).map(|s| s.parse::<i64>().map(Value::from))
                        .collect::<Result<_, _>>().map_err(|_| invalid())?)
                }
            }
            _ if word == "-" => Value::Null,
            _ if flag(name) => match word {
                "0" => false.into(),
                "1" => true.into(),
                _ => return Err(invalid()),
            },
            "result" | "by" | "window" | "via" | "class" | "what" | "as" | "open" | "state"
            | "error" | "edge" | "guid" | "soft" => word.into(),
            _ if name.starts_with("nameplate") => word.into(),
            _ => word.parse::<i64>().map(Value::from)
                .or_else(|_| word.parse::<f64>().map(Value::from)).unwrap_or_else(|_| word.into()),
        })
    }

    fn decoded_fields(self) -> io::Result<Value> {
        let mut rec = Value::Object(Map::new());
        for (name, word) in self.pairs() {
            if name == "source" {
                let (kind, id) = self.source();
                (rec["src"], rec["id"]) = if word == "-" {
                    (Value::Null, Value::Null)
                } else {
                    (kind.into(), id.parse::<i64>().map_err(io::Error::other)?.into())
                };
            } else {
                rec[name] = self.value(name, word)?;
            }
        }
        Ok(rec)
    }

    pub(super) fn decoded(self) -> io::Result<Value> {
        if !(1..=VERSION).contains(&self.schema) {
            return Err(io::Error::other(format!("unsupported journal schema {}", self.schema)));
        }
        let mut rec = self.decoded_fields()?;
        if matches!(self.kind, "session" | "count") {
            for (key, word) in self.header() {
                if rec.get(key).is_some() {
                    return Err(io::Error::other(format!("duplicate {} field {key}", self.kind)));
                }
                rec[key] = match (key, word) {
                    ("events", _) if self.kind == "session" => self.value(key, word)?,
                    (_, "-") => Value::Null,
                    ("install", _) => word.into(),
                    _ if key.starts_with("nameplate") => word.into(),
                    _ => word.parse::<i64>().map(Value::from).unwrap_or_else(|_| word.into()),
                };
            }
        }
        rec["kind"] = self.kind.into();
        rec["dt"] = self.dt.ok_or_else(|| io::Error::other("invalid journal time offset"))?.into();
        rec["at"] = self.at.into();
        Ok(rec)
    }
    pub fn summary(self) -> String {
        self.pairs()
            .filter(|(_, v)| *v != "-")
            .map(|(k, v)| format!("{k}={v}"))
            .collect::<Vec<_>>()
            .join(" ")
    }
}

pub(crate) fn records<'a>(chunks: &'a [&'a str]) -> impl Iterator<Item = Record<'a>> {
    let first = usize::from(!chunks.first().is_some_and(|s| {
        s.lines()
            .next()
            .is_some_and(|h| h.split(' ').any(|w| w == "start=carried"))
    }));
    chunks.iter().enumerate().flat_map(move |(i, text)| {
        let (mut schema, mut began, mut who) = (1, None, "-");
        text.lines().enumerate().filter_map(move |(j, line)| {
            let mut words = line.splitn(3, ' ');
            let dt = words.next()?.parse::<i64>().ok();
            let kind = words.next()?;
            let mut r = Record {
                kind,
                dt,
                at: None,
                who,
                schema,
                chunk: first + i,
                ordinal: j + 1,
                line,
                names: fields(schema, kind),
                data: words.next().unwrap_or(""),
                sep: ' ',
            };
            if kind == "session" {
                began = r.number("time");
                schema = r.get("schema").parse().unwrap_or(1);
                who = r.get("character");
                r.who = who;
                r.schema = schema;
            }
            r.at = began.zip(dt).and_then(|(t, d)| t.checked_add(d));
            Some(r)
        })
    })
}
