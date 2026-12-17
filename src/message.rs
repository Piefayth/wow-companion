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

#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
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
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) struct Msg {
    fields: Vec<(String, Value)>,
    /// The read the game answers it under, for the PC alone (`answered_under`).
    answer: Option<String>,
}

impl Msg {
    /// A message the addon's dispatch takes by its `kind`.
    pub(crate) fn new(kind: &'static str) -> Msg {
        Msg::table().text("kind", kind)
    }

    /// A plain table (an entry of a list).
    pub(crate) fn table() -> Msg {
        Msg { fields: Vec::new(), answer: None }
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

    pub(crate) fn ints(mut self, key: &'static str, items: Vec<i128>) -> Msg {
        self.fields.push((key.into(), Value::List(items.into_iter().map(Value::Int).collect())));
        self
    }

    pub(crate) fn msg(mut self, key: &'static str, value: Msg) -> Msg {
        self.fields.push((key.into(), Value::Map(value.fields)));
        self
    }

    /// The game answers it on the strip under read `id`, drawn only as it runs
    /// the message, so only once it has applied the write it rode in.
    pub(crate) fn answered_under(mut self, id: &str) -> Msg {
        self.answer = Some(id.to_string());
        self
    }

    pub(crate) fn answer(&self) -> Option<&str> {
        self.answer.as_deref()
    }

    pub(crate) fn kind(&self) -> Option<&str> {
        self.fields.iter().find_map(|(key, v)| match v {
            Value::Text(s) if key == "kind" => Some(s.as_str()),
            _ => None,
        })
    }

    pub(crate) fn int_of(&self, key: &str) -> Option<i128> {
        self.fields.iter().find_map(|(k, value)| match value {
            Value::Int(n) if *k == key => Some(*n),
            _ => None,
        })
    }

    pub(crate) fn slot(&self) -> Option<&str> {
        self.fields.iter().find_map(|(key, value)| match value {
            Value::Text(slot) if *key == "slot" => Some(slot.as_str()),
            _ => None,
        })
    }

    /// Only a numbered live reply spends an action receipt.
    pub(crate) fn action_receipt(&self) -> Option<(String, u64)> {
        if !self.has("andThen") { return None }
        Some((self.slot()?.into(), self.int_of("n")?.try_into().ok()?))
    }

    pub(crate) fn has(&self, key: &str) -> bool {
        self.fields.iter().any(|(k, value)| *k == key && *value != Value::Bool(false))
    }

    pub(crate) fn lua(&self) -> String { map_lua(&self.fields) }

    pub(crate) fn from_fields(fields: Vec<(String, Value)>) -> Self {
        Self { fields, answer: None }
    }
}

/// `{ job = 7, slot = "l1", state = "answered" }`: one request and where it stands.
pub(crate) fn job_entry(id: u64, slot: &str, state: State) -> Msg {
    Msg::table().int("job", id).text("slot", slot).text("state", state.name())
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
    pub(crate) submission: Option<String>,
    pub(crate) who: String,
    pub(crate) text: String,
    /// The request this line is about, and the state it had reached.
    pub(crate) job: Option<(u64, State)>,
    /// Every request a reply or failure ended, each with its state.
    pub(crate) ended: Vec<(u64, String, State)>,
    /// Shown waiting behind the request running in its conversation.
    pub(crate) queued: bool,
    /// The changes a reply carries (macros, bars, code), run as it arrives.
    /// Live only: never kept, never in the mailbox.
    #[serde(skip)]
    pub(crate) steps: Option<Msg>,
}

impl Line {
    pub(crate) fn new(slot: &str, who: &str, text: &str) -> Line {
        Line {
            slot: slot.to_string(),
            n: 0,
            submission: None,
            who: who.to_string(),
            text: text.to_string(),
            job: None,
            ended: Vec::new(),
            queued: false,
            steps: None,
        }
    }

    pub(crate) fn job(mut self, id: u64, state: State) -> Line {
        self.job = Some((id, state));
        self
    }

    pub(crate) fn ended(mut self, jobs: Vec<(u64, String, State)>) -> Line {
        self.ended = jobs;
        self
    }

    pub(crate) fn queued(mut self) -> Line {
        self.queued = true;
        self
    }

    pub(crate) fn steps(mut self, steps: Option<Msg>) -> Line {
        self.steps = steps;
        self
    }

    /// The `log` message the game takes, from a slot or from the mailbox (which
    /// never carries steps).
    pub(crate) fn msg(&self, with_steps: bool) -> Msg {
        let mut msg = Msg::new("log").text("slot", &self.slot).int("n", self.n).text("who", &self.who).text("text", &self.text);
        if let Some(key) = &self.submission { msg = msg.text("submission", key); }
        if let Some((id, state)) = self.job {
            msg = msg.int("job", id).text("state", state.name());
        }
        if !self.ended.is_empty() {
            msg = msg.list("list", self.ended.iter().map(|(id, slot, state)| job_entry(*id, slot, *state)).collect());
        }
        if self.queued {
            msg = msg.flag("queued", true);
        }
        if let (true, Some(steps)) = (with_steps, &self.steps) {
            msg = msg.msg("andThen", steps.clone());
        }
        msg
    }
}

/// What the courier carries: a line (kept by the ledger) or a message about now.
pub(crate) enum Out {
    Dictation { job: u64, words: String },
    Line(Line),
    Now(Msg),
}

/// A line for the chat box the player opened (an agent's `chat` step).
pub(crate) fn chat_line(text: &str) -> Msg {
    Msg::new("chat").text("text", text)
}

/// L1+R1 dictation: the words as said, for the chat box on the channel picked
/// on the chat wheel (`wheel`: the addon puts that channel on the line).
pub(crate) fn dictated(words: &str) -> Msg {
    Msg::new("chat").text("text", words.trim()).flag("wheel", true)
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

/// The request a progress line says what is doing now: a newer one for the
/// same request makes it worthless. A `started` one is not: it ends the queued
/// mark on its request's line.
pub(crate) fn progress_job(msg: &Msg) -> Option<i128> {
    (msg.kind() == Some("progress") && !msg.has("started")).then(|| msg.int_of("job")).flatten()
}

/// What a newer message with the same key makes worthless to the game (the
/// inbox keeps only the newest, src/inbox.rs): a progress line, its request's
/// next one; a `dev_load`, the next `dev_load`, so at most one is ever in the
/// inbox (it also leaves at its answer or its due: src/inbox.rs).
pub(crate) fn outdated_by(msg: &Msg) -> Option<String> {
    match msg.kind() {
        Some("dev_load") => Some("dev_load".into()),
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
    if msg.kind() != Some("read") {
        return None;
    }
    msg.fields.iter().find_map(|(key, value)| match value {
        Value::Text(text) if *key == "key" => Some(text.as_str()),
        _ => None,
    })
}

#[cfg(test)]
pub(crate) fn dev_load(files: &[(String, String)], key: &str, due: u64) -> Msg {
    crate::strip::Ask::Edit {
        action: crate::strip::Edit::Load("tree".into()), previous: "none".into(), build: "stamp".into(),
        files: files.iter().map(|(path, text)| (path.clone(), text.clone(), "original".into())).collect(),
    }.message("", key, due)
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
        let msg = Msg::new("progress").text("text", "reading \"main.rs\"\nC:\\x\r\0").int("job", 1794363312223u64).flag("started", true);
        assert_eq!(
            msg.lua(),
            r#"{ kind = "progress", text = "reading \"main.rs\"\nC:\\x\r\000", job = 1794363312223, started = true }"#
        );
        assert!(msg.has("started"));
        assert!(!Msg::new("progress").flag("started", false).has("started"));
    }

    #[test]
    fn a_dev_load_carries_its_files_in_order_and_outdates_only_the_last_dev_load() {
        let files = vec![("WowCompanion/Style.lua".to_string(), "local S = {}\nS.A = \"x\"".to_string()), ("WowCompanion_Bags/AuctionCounter.lua".into(), "-- b".into())];
        let msg = dev_load(&files, "17", 1_800_000_000);
        assert_eq!(
            msg.lua(),
            r#"{ kind = "dev_load", previous = "none", build = "stamp", holder = "tree", preview = "17", changes = { { path = "WowCompanion/Style.lua", text = "local S = {}\nS.A = \"x\"", installed = "original" }, { path = "WowCompanion_Bags/AuctionCounter.lua", text = "-- b", installed = "original" } }, key = "17", due = 1800000000 }"#
        );
        assert_eq!(outdated_by(&msg).as_deref(), Some("dev_load"));
        assert_eq!(outdated_by(&Msg::new("progress").int("job", 3)).as_deref(), Some("progress 3"));
        assert_eq!(outdated_by(&Msg::new("progress").int("job", 3).flag("started", true)), None);
        assert_eq!(outdated_by(&Msg::new("lua").text("code", "x")), None);
    }

    #[test]
    fn a_line_carries_its_number_job_and_ended_list_and_steps_only_live() {
        let line = Line::new("l1", "claude", "Done")
            .job(7, State::Answered)
            .ended(vec![(7, "l1".into(), State::Answered), (6, "l1".into(), State::Cancelled)])
            .steps(Some(Msg::new("reload")));
        let mut numbered = line.clone();
        numbered.n = 12;
        assert_eq!(
            numbered.msg(true).lua(),
            r#"{ kind = "log", slot = "l1", n = 12, who = "claude", text = "Done", job = 7, state = "answered", list = { { job = 7, slot = "l1", state = "answered" }, { job = 6, slot = "l1", state = "cancelled" } }, andThen = { kind = "reload" } }"#
        );
        assert!(!numbered.msg(false).lua().contains("andThen"));
    }
}
