//! Borrow the journal's fields directly from its verified chunks.
include!(concat!(env!("OUT_DIR"), "/harvest.rs"));

pub(crate) fn stamp(at: Option<i64>) -> String {
    at.and_then(|n| time::OffsetDateTime::from_unix_timestamp(n).ok())
        .map(|t| format!("{} {:02}:{:02}:{:02} UTC", t.date(), t.hour(), t.minute(), t.second()))
        .unwrap_or_else(|| "?".into())
}

#[derive(Clone, Copy)]
pub(crate) struct Record<'a> {
    pub kind: &'a str,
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
        match s.as_bytes().first() {
            Some(b'n') => ("npc", &s[1..]),
            Some(b'i') => ("item", &s[1..]),
            Some(b'o') => ("object", &s[1..]),
            _ => ("unnamed", "-"),
        }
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
