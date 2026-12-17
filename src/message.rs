//! Mail values and the metadata the Writer keeps locally. The catalog in
//! wire.rs builds a message once for both Lua and binary serialization.

pub(crate) fn clip(s: &str, limit: usize, tail: bool) -> (String, bool) {
    let mut out = String::with_capacity(limit.min(s.len()));
    let mut chars = s.chars();
    let mut clipped = false;
    while let Some(mut c) = if tail {
        chars.next_back()
    } else {
        chars.next()
    } {
        if tail && c == '\n' && chars.as_str().ends_with('\r') {
            chars.next_back();
        } else if !tail && c == '\r' && chars.as_str().starts_with('\n') {
            chars.next();
            c = '\n';
        } else if c.is_control() && c != '\n' {
            c = ' ';
        }
        if out.len() + c.len_utf8() > limit {
            clipped = true;
            break;
        }
        out.push(c);
    }
    (
        if tail {
            out.chars().rev().collect()
        } else {
            out
        },
        clipped,
    )
}

pub(crate) fn text(s: &str) -> String {
    clip(s, s.len(), false).0
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) enum Value {
    Text(String),
    Int(i128),
    Float(f64),
    Bool(bool),
    List(Vec<Value>),
    Map(Vec<(String, Value)>),
}

fn lua_keyword(key: &str) -> bool {
    matches!(
        key,
        "and" | "break" | "do" | "else" | "elseif" | "end" | "false" | "for" | "function"
            | "if" | "in" | "local" | "nil" | "not" | "or" | "repeat" | "return" | "then"
            | "true" | "until" | "while"
    )
}

impl Value {
    pub(crate) fn lua(&self) -> String {
        match self {
            Value::Text(text) => lua_string(text),
            Value::Int(n) => n.to_string(),
            Value::Float(n) => {
                let decimal = n.to_string();
                if decimal.len() <= u8::MAX as usize { decimal } else { format!("{n:e}") }
            }
            Value::Bool(b) => b.to_string(),
            Value::List(items) => {
                let inner: Vec<String> = items.iter().map(Value::lua).collect();
                if inner.is_empty() { "{ }".to_string() } else { format!("{{ {} }}", inner.join(", ")) }
            }
            Value::Map(entries) => map_lua(entries),
        }
    }
}

fn map_lua(entries: &[(String, Value)]) -> String {
    if entries.is_empty() { return "{ }".into() }
    let inner: Vec<_> = entries.iter().map(|(key, value)| {
        if lua_keyword(key) {
            format!("[{}] = {}", lua_string(key), value.lua())
        } else {
            format!("{key} = {}", value.lua())
        }
    }).collect();
    format!("{{ {} }}", inner.join(", "))
}

/// A table for the game: `kind` (when it has one) and its fields, in order.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Msg {
    fields: Vec<(String, Value)>,
}

impl Msg {
    /// A message the addon's dispatch takes by its `kind`.
    pub(crate) fn new(kind: &'static str) -> Msg {
        Msg::table().text("kind", kind)
    }

    /// A plain table (an entry of a list).
    pub(crate) fn table() -> Msg {
        Msg { fields: Vec::new() }
    }

    pub(crate) fn text(mut self, key: &'static str, value: &str) -> Msg {
        self.fields.push((key.into(), Value::Text(value.to_string())));
        self
    }

    pub(crate) fn launch(self, lead: u64, attempt: u32) -> Self {
        self.int("lead", lead).int("attempt", attempt)
    }

    pub(crate) fn int(mut self, key: &'static str, value: impl Into<i128>) -> Msg {
        self.fields.push((key.into(), Value::Int(value.into())));
        self
    }

    pub(crate) fn flag(mut self, key: &'static str, value: bool) -> Msg {
        self.fields.push((key.into(), Value::Bool(value)));
        self
    }

    pub(crate) fn list(mut self, key: &'static str, items: Vec<Msg>) -> Msg {
        self.fields.push((key.into(), Value::List(items.into_iter().map(|m| Value::Map(m.fields)).collect())));
        self
    }

    pub(crate) fn texts(mut self, key: &'static str, items: Vec<String>) -> Msg {
        self.fields.push((key.into(), Value::List(items.into_iter().map(Value::Text).collect())));
        self
    }

    pub(crate) fn msg(mut self, key: &'static str, value: Msg) -> Msg {
        self.fields.push((key.into(), Value::Map(value.fields)));
        self
    }

    fn string(&self, key: &str) -> Option<&str> {
        self.fields.iter().find_map(|(k, v)| match v {
            Value::Text(s) if k == key => Some(s.as_str()),
            _ => None,
        })
    }

    pub(crate) fn kind(&self) -> Option<&str> { self.string("kind") }
    pub(crate) fn slot(&self) -> Option<&str> { self.string("slot") }

    pub(crate) fn answer(&self) -> Option<&str> {
        (self.kind() == Some("ask")).then(|| self.string("key")).flatten()
    }

    pub(crate) fn launch_of(&self) -> Option<(&str, u64, u32)> {
        let Value::Map(fields) = &self.fields.iter().find(|(k, _)| k == "for")?.1 else { return None };
        let mut slot = None;
        let mut lead = None;
        let mut attempt = None;
        for (key, v) in fields {
            match (key.as_str(), v) {
                ("slot", Value::Text(s)) => slot = Some(s.as_str()),
                ("lead", Value::Int(n)) => lead = (*n).try_into().ok(),
                ("attempt", Value::Int(n)) => attempt = (*n).try_into().ok(),
                _ => {}
            }
        }
        Some((slot?, lead?, attempt?))
    }

    pub(crate) fn int_of(&self, key: &str) -> Option<i128> {
        self.fields.iter().find_map(|(k, value)| match value {
            Value::Int(n) if k == key => Some(*n),
            _ => None,
        })
    }

    pub(crate) fn action_receipt(&self) -> Option<(String, u64)> {
        if self.kind() != Some("act") { return None }
        Some((self.slot()?.into(), self.int_of("of")?.try_into().ok()?))
    }

    pub(crate) fn has(&self, key: &str) -> bool {
        self.fields.iter().any(|(k, value)| *k == key && *value != Value::Bool(false))
    }

    pub(crate) fn lua(&self) -> String { map_lua(&self.fields) }

    pub(crate) fn from_fields(fields: Vec<(String, Value)>) -> Self {
        Self { fields }
    }
}

/// A line of a conversation, as the Companion window shows it: what you said,
/// a reply, a failure, a notice.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(deny_unknown_fields)]
pub(crate) struct Line {
    /// Its conversation: "" is the main one, "l1".."r2" the trigger slots.
    pub(crate) slot: String,
    /// Its number in its conversation, 1, 2, 3... with no gaps (the ledger gives it).
    pub(crate) n: u64,
    pub(crate) who: String,
    pub(crate) text: String,
    pub(crate) job: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(crate) reset: Option<bool>,
}

impl Line {
    pub(crate) fn new(slot: &str, who: &str, text: &str) -> Line {
        Line {
            slot: slot.to_string(),
            n: 0,
            who: who.to_string(),
            text: text.to_string(),
            job: None,
            reset: None,
        }
    }

    pub(crate) fn job(mut self, id: u64) -> Line {
        self.job = Some(id);
        self
    }

}

pub(crate) struct Reply {
    pub line: Line,
    pub act: Option<Msg>,
}

/// A clip finishes on the courier, off the recognizer's event loop.
pub(crate) enum Out {
    Clip { job: u64, slot: &'static str, result: Result<Msg, String> },
    Line(Line),
    Now(Msg),
}

/// Lua decimal escapes take up to three digits. Always pad so a following digit stays literal.
pub(crate) fn lua_string(text: &str) -> String {
    let mut quoted = String::with_capacity(text.len() + 2);
    quoted.push('"');
    for character in text.chars() {
        match character {
            '"' => quoted.push_str("\\\""),
            '\\' => quoted.push_str("\\\\"),
            '\n' => quoted.push_str("\\n"),
            '\r' => quoted.push_str("\\r"),
            c if c.is_ascii_control() => {
                use std::fmt::Write;
                write!(quoted, "\\{:03}", c as u8).unwrap();
            }
            _ => quoted.push(character),
        }
    }
    quoted.push('"');
    quoted
}

pub(crate) fn progress_job(msg: &Msg) -> Option<i128> {
    (msg.kind() == Some("progress")).then(|| msg.int_of("job")).flatten()
}

/// What a newer message with the same key makes worthless to the game (the
/// inbox keeps only the newest, src/inbox.rs): a progress line, its request's
/// next one; a `dev_load`, the next `dev_load`, so at most one is ever in the
/// inbox (it also leaves at its answer or its due: src/inbox.rs).
pub(crate) fn outdated_by(msg: &Msg) -> Option<String> {
    match msg.kind() {
        Some("ask") if msg.has("dev_load") => Some("dev_load".into()),
        _ => progress_job(msg).map(|job| format!("progress {job}")),
    }
}

/// The companion has read the game's strip `key` (src/requests.rs): the game
/// draws its next. A strip that answers an ask is drawn only as the game runs
/// the ask, so it also says the game has applied every write up to the ask's.
pub(crate) fn read(key: &str) -> Msg {
    Msg::new("read").text("key", key)
}

/// The strip a `read` says was read.
pub(crate) fn read_of(msg: &Msg) -> Option<&str> {
    (msg.kind() == Some("read")).then(|| msg.string("key")).flatten()
}

#[cfg(test)]
pub(crate) fn dev_load(files: &[(String, String)], key: &str, due: u64) -> Msg {
    crate::wire::ask(crate::wire::Ask::Edit {
        action: crate::wire::Edit::Load("tree".into()), previous: "none".into(), build: "stamp".into(),
        files: files.iter().map(|(path, text)| (path.clone(), text.clone(), "original".into())).collect(),
    }, key, due, None).unwrap()
}

/// Expiry of a dev load or turn-owned strip, in Unix seconds.
pub(crate) fn due(msg: &Msg) -> Option<u64> {
    msg.int_of("due")?.try_into().ok()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub(crate) enum State {
    /// Clips released, words still on their way from Whisper.
    Hearing,
    Queued,
    Running,
    Answered,
    Cancelled,
    Failed,
}

impl State {
    pub(crate) fn rank(self) -> u8 {
        match self {
            State::Hearing => 0,
            State::Queued => 1,
            State::Running => 2,
            State::Answered | State::Cancelled | State::Failed => 3,
        }
    }

    pub(crate) fn ended(self) -> bool {
        self.rank() == 3
    }

    pub(crate) fn from_name(name: &str) -> Option<State> {
        [State::Hearing, State::Queued, State::Running, State::Answered, State::Cancelled, State::Failed]
            .into_iter()
            .find(|state| state.name() == name)
    }

    pub(crate) fn name(self) -> &'static str {
        match self {
            State::Hearing => "hearing",
            State::Queued => "queued",
            State::Running => "running",
            State::Answered => "answered",
            State::Cancelled => "cancelled",
            State::Failed => "failed",
        }
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lua_strings_survive_quotes_backslashes_and_newlines() {
        assert_eq!(lua_string(r#"say "hi""#), r#""say \"hi\"""#);
        assert_eq!(lua_string(r"C:\x"), r#""C:\\x""#);
        assert_eq!(lua_string("a\nb"), r#""a\nb""#);
    }

    #[test]
    fn a_message_is_written_as_lua_with_everything_escaped() {
        let msg = Msg::new("progress").text("text", "reading \"main.rs\"\nC:\\x\r\0").int("job", 1794363312223u64);
        assert_eq!(
            msg.lua(),
            r#"{ kind = "progress", text = "reading \"main.rs\"\nC:\\x\r\000", job = 1794363312223 }"#
        );
    }

    #[test]
    fn a_dev_load_carries_its_files_in_order_and_outdates_only_the_last_dev_load() {
        let files = vec![("WowCompanion/Style.lua".to_string(), "local S = {}\nS.A = \"x\"".to_string()), ("WowCompanion_Bags/AuctionCounter.lua".into(), "-- b".into())];
        let msg = dev_load(&files, "17", 1_800_000_000);
        assert_eq!(
            msg.lua(),
            r#"{ kind = "ask", key = "17", due = 1800000000, dev_load = { previous = "none", build = "stamp", holder = "tree", preview = "17", changes = { { path = "WowCompanion/Style.lua", text = "local S = {}\nS.A = \"x\"", installed = "original" }, { path = "WowCompanion_Bags/AuctionCounter.lua", text = "-- b", installed = "original" } } } }"#
        );
        assert_eq!(outdated_by(&msg).as_deref(), Some("dev_load"));
        assert_eq!(outdated_by(&Msg::new("progress").int("job", 3)).as_deref(), Some("progress 3"));
        assert_eq!(outdated_by(&Msg::new("ask").text("lua", "x")), None);
    }

    #[test]
    fn a_line_references_its_job() {
        let mut line = Line::new("l1", "claude", "Done").job(7);
        line.n = 12;
        assert_eq!(line.msg().lua(), r#"{ kind = "line", slot = "l1", n = 12, who = "claude", text = "Done", job = 7 }"#);
    }
}
