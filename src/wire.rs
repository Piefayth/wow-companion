//! One catalog generates typed producers, the key dictionary and Link's validators.
mod decode;
pub(crate) use decode::decode;
pub(crate) mod panel;
pub(crate) mod preview;

use crate::{cells, message::{self, Msg, Value}};
use std::{collections::BTreeSet, io, sync::LazyLock};
use wow_companion_voice::Slot;

pub(crate) const UINT: u64 = (1 << f64::MANTISSA_DIGITS) - 1;
const COUNT: usize = u16::MAX as usize;
const DEPTH: usize = panel::DEPTH + 1; // the envelope around a page
const STRIP0: usize = cells::payload(cells::FACT_CELLS);
const STRIP1: usize = cells::payload(cells::COLS * cells::FULL_HEIGHT / cells::CELL - cells::FACT_CELLS);
// All carriers share the catalog's key dictionary.
pub(crate) const VERSION: u8 = 12;

// The largest stream edit fits a u16 even as one literal (opcode and length).
const USAGE: usize = COUNT - COUNTED;
// Approved panel limit, independent of record overhead.
pub(crate) const PANEL: usize = 5_940;
pub(crate) const PREVIEW: usize = 16 * 1024;
pub(crate) const DETAIL: usize = 160;
pub(crate) const CAPTION: usize = 112;
pub(crate) const THOUGHT: usize = 140;
pub(crate) const LABEL: usize = 64;
pub(crate) const STEPS: usize = 8;
pub(crate) const ACTIVE: u16 = 256;

type Fields = &'static [(&'static str, Shape)];
#[derive(Clone, Copy)]
enum Shape {
    Conversation,
    Line(usize),
    Text(usize),
    Source(usize),
    UInt(u64, u64),
    Bool,
    Optional(&'static Shape),
    List(usize, &'static Shape),
    Record(Fields),
    Exclusive(Fields),
    Choice(&'static [(&'static str, Fields)]),
    Page,
}

// Every declared field has a one-byte key. Where there is no smaller
// product or carrier limit the field bounds themselves define the cap.
const TAG: usize = size_of::<u8>();
const KEY: usize = size_of::<u8>();
const COUNTED: usize = TAG + size_of::<u16>();

const fn maximum(ty: Shape) -> usize {
    match ty {
        Shape::Bool => TAG,
        Shape::UInt(min, max) => {
            assert!(min <= max && max <= UINT);
            TAG + size_of::<u8>() + (u64::BITS - max.leading_zeros()).div_ceil(u8::BITS) as usize
        }
        Shape::Conversation => COUNTED + COUNT,
        Shape::Line(n) | Shape::Text(n) | Shape::Source(n) => COUNTED + n,
        Shape::Optional(t) => maximum(*t),
        Shape::List(n, t) => COUNTED + n * maximum(*t),
        Shape::Page => PANEL,
        Shape::Record(fields) | Shape::Exclusive(fields) => {
            let mut i = 0;
            let mut size = 0;
            while i < fields.len() {
                let shape = fields[i].1;
                let bytes = if matches!(shape, Shape::Exclusive(_)) { maximum(shape) } else { KEY + maximum(shape) };
                if matches!(ty, Shape::Record(_)) { size += bytes }
                else if bytes > size { size = bytes }
                i += 1;
            }
            if matches!(ty, Shape::Record(_)) { COUNTED + size } else { size }
        }
        Shape::Choice(options) => {
            let mut i = 0;
            let mut size = 0;
            while i < options.len() {
                let (name, fields) = options[i];
                let bytes = KEY + COUNTED + name.len() + maximum(Shape::Record(fields));
                if bytes > size { size = bytes }
                i += 1;
            }
            size
        }
    }
}

trait Field: Sized {
    const SHAPE: Shape;
    fn build(self) -> io::Result<Value>;
    fn append(self, key: &str, out: &mut Vec<(String, Value)>) -> io::Result<()> {
        out.push((key.into(), self.build()?));
        Ok(())
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self;
}

fn invalid(why: &str) -> io::Error { io::Error::new(io::ErrorKind::InvalidData, why) }

struct Chars<const MAX: usize, const SINGLE: bool>(String);
type Line<const MAX: usize = COUNT> = Chars<MAX, true>;
type Text<const MAX: usize = COUNT> = Chars<MAX, false>;
impl<const N: usize, const SINGLE: bool> Field for Chars<N, SINGLE> {
    const SHAPE: Shape = if SINGLE { Shape::Line(N) } else { Shape::Text(N) };
    fn build(self) -> io::Result<Value> {
        let mut s = message::text(&self.0);
        if SINGLE { s = s.replace('\n', " "); }
        if s.len() > N { return Err(invalid("text exceeds field bound")) }
        Ok(Value::Text(s))
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { Self(r.text(N)) }
}

// Mail carries executable source verbatim, including tabs inside strings.
struct Source<const N: usize = COUNT>(String);
impl<const N: usize> Field for Source<N> {
    const SHAPE: Shape = Shape::Source(N);
    fn build(self) -> io::Result<Value> {
        if self.0.len() > N { return Err(invalid("source exceeds field bound")) }
        Ok(Value::Text(self.0))
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { Self(r.text(N)) }
}

struct UInt<const MAX: u64 = UINT, const MIN: u64 = 0>(u64);
type Id = UInt<UINT, 1>;
type Serial = UInt<{u32::MAX as u64}, 1>;
type Word = UInt<{u32::MAX as u64}>;
type Percent = UInt<100>;
type ReadCount = Option<Word>;
impl<const MAX: u64, const MIN: u64> Field for UInt<MAX, MIN> {
    const SHAPE: Shape = Shape::UInt(MIN, MAX);
    fn build(self) -> io::Result<Value> {
        if !(MIN..=MAX).contains(&self.0) { return Err(invalid("integer outside field bounds")) }
        Ok(Value::Int(self.0.into()))
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { Self(MIN + r.next() % (MAX - MIN + 1)) }
}
impl Field for bool {
    const SHAPE: Shape = Shape::Bool;
    fn build(self) -> io::Result<Value> { Ok(Value::Bool(self)) }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { r.next() % 2 == 0 }
}
impl<T: Field> Field for Option<T> {
    const SHAPE: Shape = Shape::Optional(&T::SHAPE);
    fn append(self, key: &str, out: &mut Vec<(String, Value)>) -> io::Result<()> {
        if let Some(v) = self { v.append(key, out)? }
        Ok(())
    }
    fn build(self) -> io::Result<Value> { self.ok_or_else(|| invalid("missing value"))?.build() }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { bool::sample(r).then(|| T::sample(r)) }
}
struct List<T, const MAX: usize = COUNT>(Vec<T>);
impl<T: Field, const MAX: usize> Field for List<T, MAX> {
    const SHAPE: Shape = Shape::List(MAX, &T::SHAPE);
    fn build(self) -> io::Result<Value> {
        if self.0.len() > MAX { return Err(invalid("too many list entries")) }
        self.0.into_iter().map(Field::build).collect::<io::Result<_>>().map(Value::List)
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self {
        Self((0..r.next() as usize % (MAX.min(3)+1)).map(|_| T::sample(r)).collect())
    }
}

impl Field for Slot {
    const SHAPE: Shape = Shape::Conversation;
    fn build(self) -> io::Result<Value> {
        if self == Slot::DICTATION { return Err(invalid("expected a conversation")) }
        Ok(Value::Text(self.key().into()))
    }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self {
        Slot::conversations().nth(r.next() as usize % Slot::COUNT).unwrap()
    }
}

struct Page(Value);
impl Field for Page {
    const SHAPE: Shape = Shape::Page;
    fn build(self) -> io::Result<Value> { Ok(self.0) }
    #[cfg(test)]
    fn sample(r: &mut tests::Fuzz) -> Self { r.page() }
}

macro_rules! key {
    (r#for) => { "for" };
    (five_reset) => { "fiveReset" };
    (week_reset) => { "weekReset" };
    ($k:ident) => { stringify!($k) };
}

macro_rules! record {
    ($name:ident { $($k:ident : $ty:ty),* $(; $check:ident($low:ident $op:tt $high:ident))? }) => {
        $(pub(crate) fn $check($low: u64, $high: u64) -> bool { $low $op $high })?
        struct $name { $($k: $ty),* }
        impl $name {
            const FIELDS: Fields = &[$((key!($k), <$ty>::SHAPE)),*];
            fn fields(self, _out: &mut Vec<(String, Value)>) -> io::Result<()> {
                $(if !$check(self.$low.0, self.$high.0) {
                    return Err(invalid(stringify!($low $op $high)));
                })?
                $(self.$k.append(key!($k), _out)?;)*
                Ok(())
            }
        }
        impl Field for $name {
            const SHAPE: Shape = Shape::Record(Self::FIELDS);
            fn build(self) -> io::Result<Value> {
                let mut out = Vec::new();
                self.fields(&mut out)?;
                Ok(Value::Map(out))
            }
            #[cfg(test)]
            fn sample(_r: &mut tests::Fuzz) -> Self {
                let sample = Self { $($k: <$ty>::sample(_r)),* };
                $(let mut sample = sample;
                if !$check(sample.$low.0, sample.$high.0) {
                    std::mem::swap(&mut sample.$low, &mut sample.$high);
                })?
                sample
            }
        }
    };
}

record!(Model { short: Line, id: Line, efforts: List<Line> });
record!(Engine { cli: Line, label: Line, models: List<Model>, preferred: Line });
record!(Agent { slot: Line, cli: Line, model: Line, full: Line, label: Option<Line>, icon: Option<Line>,
    short: Option<Line>, rank: Option<Word>, effort: Option<Line>, efforts: Option<List<Line>>, name: Line, pin: Line, mode: Line });
record!(Archived { slot: Line, name: Line });
record!(Settings { talk: Option<Line>, l1: Option<Line>, l2: Option<Line>, r1: Option<Line>,
    r2: Option<Line>, quick: Option<Line>, say: Option<Line>, feedback: Line, speech: Line,
    mic: Option<Line>, engines: List<Line>, mics: List<Line>, next_slot: Option<Line>,
    catalog: List<Engine, {crate::conversation::CATALOGS.len()}>, agents: List<Agent, {Slot::COUNT}>, archived: List<Archived, {Slot::COUNT}> });
record!(Context { tokens: UInt, window: Id, estimated: bool });
record!(UsageRow { slot: Slot, engine: Line, context: Option<Context>, five: Option<Percent>,
    week: Option<Percent>, five_reset: Option<UInt>, week_reset: Option<UInt> });
record!(Helper { id: Serial, child: Line<LABEL> });
record!(Step { tool: UInt<7,1>, status: UInt<3,1>, secs: UInt<{u16::MAX as u64}>, label: Line<LABEL>, helper: Option<Helper> });
record!(Outcome { binding: Option<Line>, created: Option<Line>, restored: Option<Line> });
record!(Launch { slot: Line, lead: Id, attempt: Word });
// All changed and rollback sources share the Mail preview budget.
pub(crate) const EDIT_BYTES: usize = 2 << 20;
type FileSource = Source<EDIT_BYTES>;
record!(Change { path: Line, text: FileSource, installed: FileSource });
record!(DevLoad { owner: Option<Line>, release: Option<bool>, previous: Option<Line>, build: Option<Line>,
    holder: Option<Line>, preview: Option<Line>, lease: Option<Word>, restore: Option<bool>, changes: Option<List<Change>> });

// An exclusive field is stored under the chosen arm's name in the parent map.
macro_rules! exclusive {
    ($name:ident { $($variant:ident $key:ident: $ty:ty),+ }) => {
        #[cfg_attr(not(test), allow(dead_code))]
        enum $name { $($variant($ty)),+ }
        impl Field for $name {
            const SHAPE: Shape = Shape::Exclusive(&[$((stringify!($key), <$ty>::SHAPE)),+]);
            fn append(self, _: &str, out: &mut Vec<(String, Value)>) -> io::Result<()> {
                match self { $(Self::$variant(v) => v.append(stringify!($key), out)),+ }
            }
            fn build(self) -> io::Result<Value> {
                let mut out = Vec::new();
                self.append("", &mut out)?;
                Ok(Value::Map(out))
            }
            #[cfg(test)]
            fn sample(r: &mut tests::Fuzz) -> Self {
                let choices: &[fn(&mut tests::Fuzz) -> Self] = &[$(|r| Self::$variant(<$ty>::sample(r))),+];
                choices[r.next() as usize % choices.len()](r)
            }
        }
    };
}
exclusive!(Question { Lua lua: Source, Look look: List<Word>, DevLoad dev_load: DevLoad });
exclusive!(Update { Code code: Source, Remove remove: bool });
exclusive!(Config { Settings settings: Settings, Error error: Text });

macro_rules! tagged {
    ($enum:ident { $($name:ident $kind:ident $fields:tt)* }) => {
        $(record!($name $fields);)*
        #[cfg_attr(not(test), allow(dead_code))]
        enum $enum { $($name($name)),* }
        impl $enum {
            fn value(self) -> io::Result<Value> {
                match self { $(Self::$name(v) => {
                    let mut out = vec![("kind".into(), Value::Text(stringify!($kind).into()))];
                    v.fields(&mut out)?;
                    Ok(Value::Map(out))
                }),* }
            }
        }
        impl Field for $enum {
            const SHAPE: Shape = Shape::Choice(&[$((stringify!($kind), $name::FIELDS)),*]);
            fn build(self) -> io::Result<Value> { self.value() }
            #[cfg(test)]
            fn sample(r: &mut tests::Fuzz) -> Self {
                let choices: &[fn(&mut tests::Fuzz) -> Self] = &[$(|r| Self::$name($name::sample(r))),*];
                choices[r.next() as usize % choices.len()](r)
            }
        }
    };
}
tagged!(Action {
    Chat chat { text: Line<255> }
    Macro macro { name: Line, body: Text }
    Bar bar { slot: UInt<1024,1>, what: Line, name: Option<Line>, holds: Option<Line> }
    Lua lua { code: Source }
    Module module { name: Line, rev: Id, update: Update }
    Reload reload {}
    Issues issues { list: List<Text> }
});

struct Kind {
    name: &'static str,
    fields: Fields,
    #[cfg(test)]
    order: Option<(&'static str, &'static str, &'static str)>,
    cap: usize,
    owner: &'static str,
    delivery: &'static str,
    carriers: &'static [&'static str],
}

macro_rules! catalog {
    (messages { $($messages:tt)* }
     strip { $($item:ident $tag:ident $meta:tt { $($k:ident: $t:ident),* })* }
     commands { $($name:ident $kind:ident ($owner:literal) { $($field:ident: $ty:ident),* })* }) => {
        catalog! {
            $($messages)*
            $($item $tag $meta { $($k: $t),* })*
            $($name $kind (STRIP1, $owner, "Once", "Strip1") { key: Line, attempt: Serial $(, $field: $ty)* })*
        }
        #[derive(Debug, PartialEq)]
        pub(crate) enum Item {
            $($item { $($k: catalog!(@type $t)),* },)*
            Command { key: String, attempt: u64, command: Command },
        }
        #[derive(Debug, PartialEq)]
        pub(crate) enum Command {
            $($name { $($field: catalog!(@type $ty)),* }),*
        }
        impl Item {
            fn read(kind: &str, fields: &mut decode::Fields) -> Option<Self> {
                Some(match kind {
                    $(stringify!($tag) => Self::$item { $($k: fields.take::<$t>(stringify!($k))?),* },)*
                    $(stringify!($kind) => Self::Command {
                        key: fields.take::<Line>("key")?, attempt: fields.take::<Serial>("attempt")?,
                        command: Command::$name { $($field: fields.take::<$ty>(stringify!($field))?),* },
                    },)*
                    _ => return None,
                })
            }
        }
    };
    ($($name:ident $kind:ident ($($cap:ident,)? $owner:literal, $delivery:literal, $($carrier:literal),+) { $($k:ident : $ty:ty),* $(; $check:ident($low:ident $op:tt $high:ident))? })*) => {
        tagged!(Message { $($name $kind { $($k: $ty),* $(; $check($low $op $high))? })* });
        const CATALOG: &[Kind] = &[$(Kind { name: stringify!($kind), fields: $name::FIELDS,
            #[cfg(test)]
            order: catalog!(@order $($low $op $high)?),
            cap: catalog!(@cap $kind $name $($cap)?),
            owner: $owner, delivery: $delivery, carriers: &[$($carrier),+] }),*];
        const _: () = {
            let mut i = 0;
            while i < CATALOG.len() {
                let k = &CATALOG[i];
                assert!(!k.owner.is_empty() && !k.delivery.is_empty() && !k.carriers.is_empty());
                i += 1;
            }
        };
        #[cfg(test)]
        fn samples(r: &mut tests::Fuzz) -> Vec<Message> {
            vec![$(Message::$name($name::sample(r))),*]
        }
    };
    (@type UInt) => { u64 };
    (@type Serial) => { u64 };
    (@type ReadCount) => { Option<u64> };
    (@type bool) => { bool };
    (@type Id) => { u64 };
    (@type Line) => { String };
    (@type Text) => { String };
    (@order) => { None };
    (@order $low:ident $op:tt $high:ident) => { Some((key!($low), stringify!($op), key!($high))) };
    (@cap $kind:ident $name:ident $limit:ident) => { $limit };
    (@cap $kind:ident $name:ident) => { maximum(Shape::Choice(&[(stringify!($kind), $name::FIELDS)])) };
}

catalog! {
    messages {
        Transcript line ("ledger", "Once", "Mail.lines", "Mail.write") {
            slot: Line, n: Id, who: Line, text: Option<Text>, job: Option<Id>, through: Option<Id> }
        Act act ("agent/spoken", "AtMostOnce", "Mail.write") { slot: Line, of: Id, steps: List<Action> }
        Job job ("ledger (jobs while hearing)", "Held per job", "Mail.jobs", "Mail.write") {
            job: Id, slot: Line, state: Line, lead: Option<Id>, attempt: Option<Serial>, through: Option<Id>, claim: Option<Line> }
        Status status ("settings_page", "Held Wake", "Mail.state") {
            mic: bool, config: Config }
        Harvest harvest ("harvest", "Held Wake", "Mail.state") { install: Line, generation: Line, through: UInt, root: UInt }
        Usage usage (USAGE, "usage", "Held Ride", "Mail.state", "Stream") { at: UInt, rows: List<UsageRow, {Slot::COUNT}> }
        Panel panel (PANEL, "turn/draft", "Held Ride", "Mail.state", "Stream") {
            slot: Slot, rev: Id, page: Id, job: UInt, writer: UInt, body: Option<Page>; panel_revision(page <= rev) }
        Activity activity ("agent/progress", "Preview", "Stream") {
            slot: Slot, lead: Id, attempt: Serial, through: Option<Id>, round: Word, revision: Serial, phase: UInt<8>, tool: UInt<7>,
            event: UInt<3>, active: UInt<{ACTIVE as u64}>, helpers: UInt<{ACTIVE as u64}>, total: UInt<{u16::MAX as u64}>,
            detail: Line<DETAIL>, caption: Line<CAPTION>, thought: Line<THOUGHT>, steps: List<Step, STEPS> }
        Draft draft ("agent/progress", "Preview", "Stream") {
            slot: Slot, lead: Id, attempt: Serial, through: Option<Id>, round: Word, revision: Serial, text: Text<PREVIEW>, omitted: bool }
        Dictation dictation ("voice_events", "Event", "Mail.write") { text: Text, job: Id }
        Notice notice ("caller", "Event", "Mail.write") { text: Text }
        Receipt receipt ("strip", "Event", "Mail.write") {
            key: Line, refused: Option<Text>, field: Option<Line>, answer: Option<Outcome> }
        Rpc ask ("strip", "Rpc", "Mail.write") {
            key: Line, due: Option<UInt>, r#for: Option<Launch>, question: Question }
    }
    strip {
        Position position (STRIP0, "Link.lua", "Preview", "Strip0") { owner: Line, loads: UInt, read: ReadCount }
        Answer answer (STRIP1, "ask handler", "Rpc", "Strip1") { key: Line, ok: bool, text: Text }
        Stream stream (STRIP1, "Stream.lua", "Once", "Strip1") { key: Line, attempt: Serial }
    }
    commands {
        AskCmd ask_cmd ("ChatTab.lua") { slot: Line, text: Text }
        Compact compact ("ConvMenu.lua") { slot: Line }
        Cancel cancel ("JobsModel.lua") { slot: Line, job: Id }
        Now now ("JobsModel.lua") { slot: Line, job: Id }
        Fresh fresh ("ConvMenu.lua") { slot: Line }
        Bind bind ("CompanionSettings.lua") { field: Line, capture: Line, value: Line }
        Set set ("CompanionSettings.lua/Conversations.lua") { field: Line, value: Text }
        Video video ("game Lua") { text: Line }
    }
}

static KEYS: LazyLock<Vec<&str>> = LazyLock::new(|| {
    fn collect(keys: &mut BTreeSet<&'static str>, ty: Shape) {
        match ty {
            Shape::Optional(inner) | Shape::List(_, inner) => collect(keys, *inner),
            Shape::Record(fields) | Shape::Exclusive(fields) => for &(k, t) in fields {
                if !matches!(t, Shape::Exclusive(_)) { keys.insert(k); }
                collect(keys, t);
            },
            Shape::Choice(kinds) => for &(_, fields) in kinds { collect(keys, Shape::Record(fields)); },
            _ => {}
        }
    }
    fn page(keys: &mut BTreeSet<&'static str>, schema: &'static serde_json::Value) {
        match schema {
            serde_json::Value::Object(map) => {
                if let Some(props) = schema["properties"].as_object() {
                    keys.extend(props.keys().map(String::as_str));
                }
                for v in map.values() { page(keys, v) }
            }
            serde_json::Value::Array(items) => for v in items { page(keys, v) },
            _ => {}
        }
    }
    let mut keys = BTreeSet::from(["kind"]);
    for kind in CATALOG {
        collect(&mut keys, Shape::Record(kind.fields));
    }
    page(&mut keys, &panel::SHAPES);
    assert!(keys.len() <= u8::MAX as usize);
    keys.into_iter().collect()
});

impl Value {
    fn bin(&self) -> io::Result<Vec<u8>> {
        fn write(v: &Value, out: &mut Vec<u8>, depth: usize) -> io::Result<()> {
            if depth > DEPTH { return Err(invalid("wire nesting limit exceeded")) }
            let count = |out: &mut Vec<u8>, tag, n| -> io::Result<()> {
                out.push(tag);
                out.extend(u16::try_from(n).map_err(|_| invalid("wire length exceeds u16"))?.to_be_bytes());
                Ok(())
            };
            match v {
                Value::Bool(b) => out.push(*b as u8),
                Value::Text(s) => { count(out, 2, s.len())?; out.extend(s.as_bytes()); }
                Value::Int(n) if n.unsigned_abs() > UINT.into() => return Err(invalid("inexact integer")),
                Value::Int(n) if *n >= 0 => {
                    let n = *n as u64;
                    let bytes = n.to_be_bytes();
                    let start = (n.leading_zeros() as usize / u8::BITS as usize).min(bytes.len()-1);
                    out.extend([6, (bytes.len()-start) as u8]);
                    out.extend(&bytes[start..]);
                }
                Value::Float(n) if !n.is_finite() => return Err(invalid("non-finite number")),
                Value::Int(_) | Value::Float(_) => {
                    let s = v.lua();
                    out.extend([3, u8::try_from(s.len()).map_err(|_| invalid("decimal too long"))?]);
                    out.extend(s.as_bytes());
                }
                Value::List(items) => {
                    count(out, 4, items.len())?;
                    for item in items { write(item, out, depth+1)? }
                }
                Value::Map(entries) => {
                    count(out, 5, entries.len())?;
                    for (key, item) in entries {
                        match KEYS.binary_search(&key.as_str()) {
                            Ok(i) => out.push((i+1) as u8),
                            Err(_) if panel::valid_key(key) => {
                                out.extend([0, key.len() as u8]);
                                out.extend(key.as_bytes());
                            }
                            Err(_) => return Err(invalid("invalid map key")),
                        }
                        write(item, out, depth+1)?;
                    }
                }
            }
            Ok(())
        }
        let mut bytes = Vec::new();
        write(self, &mut bytes, 0)?;
        Ok(bytes)
    }
}

impl Message {
    fn mail(self) -> io::Result<Msg> {
        let Value::Map(fields) = self.value()? else { unreachable!() };
        Ok(Msg::from_fields(fields))
    }

    fn encode(self) -> io::Result<(Msg, Vec<u8>)> {
        let value = self.value()?;
        let bytes = value.bin()?;
        let Value::Map(fields) = value else { unreachable!() };
        let msg = Msg::from_fields(fields);
        let kind = CATALOG.iter().find(|k| Some(k.name) == msg.kind()).unwrap();
        if bytes.len() > kind.cap {
            return Err(io::Error::new(io::ErrorKind::FileTooLarge,
                format!("{} exceeds {} wire bytes", kind.name, kind.cap)));
        }
        Ok((msg, bytes))
    }
}

#[derive(Default)]
pub(crate) struct Steps(Vec<Action>);

impl Steps {
    pub(crate) fn push(&mut self, step: &serde_json::Value) -> io::Result<()> {
        let field = |name: &str| step[name].as_str().map(str::to_owned)
            .ok_or_else(|| invalid(&format!("no {name} in {step}")));
        self.0.push(match field("kind")?.as_str() {
            "chat" => Action::Chat(Chat { text: Chars(field("text")?) }),
            "macro" => Action::Macro(Macro { name: Chars(field("name")?), body: Chars(field("body")?) }),
            "reload" => Action::Reload(Reload {}),
            "lua" => Action::Lua(Lua { code: Source(field("code")?) }),
            "module" => {
                let name = field("name")?;
                if !crate::modules::valid_name(&name) { return Err(invalid(&format!("{name:?} is not a module name"))) }
                let update = if step["remove"] == true { Update::Remove(true) } else { Update::Code(Source(field("code")?)) };
                Action::Module(Module { name: Chars(name), rev: UInt(0), update })
            }
            "bar" => {
                let slot = step["slot"].as_u64().ok_or_else(|| invalid("missing bar slot"))?;
                let what = field("what")?;
                let name = (what != "empty").then(|| field("name").map(Chars)).transpose()?;
                let holds = step["holds"].as_str().map(|s| Chars(s.into()));
                Action::Bar(Bar { slot: UInt(slot), what: Chars(what), name, holds })
            }
            kind => return Err(invalid(&format!("unknown step {kind:?}"))),
        });
        Ok(())
    }

    pub(crate) fn issues(&mut self, list: Vec<String>) {
        if !list.is_empty() {
            self.0.insert(0, Action::Issues(Issues { list: List(list.into_iter().map(Chars).collect()) }));
        }
    }

    pub(crate) fn reload(&mut self) { self.0.push(Action::Reload(Reload {})) }

    pub(crate) fn live(&self) -> bool {
        self.0.iter().any(|step| !matches!(step, Action::Module(_)))
    }

    fn revised(mut self, mut edit: impl FnMut(&Module) -> u64) -> List<Action> {
        for step in &mut self.0 {
            if let Action::Module(m) = step {
                m.rev = UInt(edit(m));
            }
        }
        List(self.0)
    }

    /// The ledger assigns each edit its revision in the same transaction as the reply.
    pub(crate) fn act(self, line: &message::Line, mut edit: impl FnMut(String, Option<String>) -> u64)
        -> io::Result<Option<Msg>>
    {
        if self.0.is_empty() { return Ok(None) }
        let steps = self.revised(|m| {
            let code = match &m.update { Update::Code(code) => Some(code.0.clone()), Update::Remove(_) => None };
            edit(m.name.0.clone(), code)
        });
        Message::Act(Act { slot: Chars(line.slot.clone()), of: UInt(line.n), steps }).mail().map(Some)
    }

    pub(crate) fn preview(self) -> io::Result<Option<String>> {
        if self.0.is_empty() { return Ok(None) }
        let mut rev = 0;
        Ok(Some(self.revised(|_| { rev += 1; rev }).build()?.lua()))
    }
}

#[derive(Default, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Reading {
    pub slot: String,
    pub engine: String,
    pub tokens: Option<u64>,
    pub window: Option<u64>,
    #[serde(default)]
    pub estimated: bool,
    pub five: Option<u64>,
    pub week: Option<u64>,
    pub five_reset: Option<u64>,
    pub week_reset: Option<u64>,
}

impl Reading {
    pub(crate) fn empty(slot: &str, engine: &str) -> Self {
        Self { slot: slot.into(), engine: engine.into(), ..Self::default() }
    }
}

pub(crate) fn usage(at: u64, rows: &[Reading]) -> io::Result<(Msg, Vec<u8>)> {
    let rows = rows.iter().map(|r| Ok(UsageRow {
        slot: Slot::conversation(&r.slot).ok_or_else(|| invalid("invalid usage slot"))?,
        engine: Chars(r.engine.clone()),
        context: r.tokens.zip(r.window).map(|(tokens, window)| Context {
            tokens: UInt(tokens), window: UInt(window), estimated: r.estimated,
        }),
        five: r.five.map(UInt), week: r.week.map(UInt),
        five_reset: r.five_reset.map(UInt), week_reset: r.week_reset.map(UInt),
    })).collect::<io::Result<_>>()?;
    Message::Usage(Usage { at: UInt(at), rows: List(rows) }).encode()
}

impl message::Line {
    pub(crate) fn try_msg(&self) -> io::Result<Msg> {
        if self.through.is_some_and(|n| n >= self.n || self.job.is_none() || self.who == "you") {
            return Err(invalid("invalid reply position"));
        }
        if self.who == "reset" && (!self.text.is_empty() || self.job.is_some()) {
            return Err(invalid("a reset line has neither text nor job"));
        }
        Message::Transcript(Transcript {
            slot: Chars(self.slot.clone()), n: UInt(self.n), who: Chars(self.who.clone()),
            text: (self.who != "reset").then(|| Chars(self.text.clone())), job: self.job.map(UInt),
            through: self.through.map(UInt),
        }).mail()
    }

    pub(crate) fn msg(&self) -> Msg {
        self.try_msg().expect("ledger admitted a valid transcript line")
    }
}

#[derive(Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Ask {
    Lua(String),
    Look(Vec<u32>),
    Edit { previous: String, build: String, action: Edit, files: Vec<(String, String, String)> },
    Lease { owner: String, release: bool },
}

#[derive(Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub(crate) enum Edit {
    Preview { id: String, seconds: u32 },
    Load(String),
    Restore(String),
}

impl Default for DevLoad {
    fn default() -> Self {
        Self { owner: None, release: None, previous: None, build: None, holder: None,
            preview: None, lease: None, restore: None, changes: None }
    }
}

pub(crate) fn ask(what: Ask, key: &str, due: u64, owner: Option<(&str, u64, u32)>) -> io::Result<Msg> {
    let question = match what {
        Ask::Lua(code) => Question::Lua(Source(code)),
        Ask::Look(items) => Question::Look(List(items.into_iter().map(|id| UInt(id.into())).collect())),
        Ask::Lease { owner, release } => Question::DevLoad(DevLoad {
            owner: Some(Chars(owner)), release: Some(release), ..DevLoad::default()
        }),
        Ask::Edit { previous, build, files, action } => {
            let changes = files.into_iter().map(|(path, text, installed)| Change {
                path: Chars(path), text: Source(text), installed: Source(installed),
            }).collect();
            let mut edit = DevLoad { previous: Some(Chars(previous)), build: Some(Chars(build)),
                changes: Some(List(changes)), ..DevLoad::default() };
            match action {
                Edit::Preview { id, seconds } => {
                    edit.preview = Some(Chars(id));
                    edit.lease = Some(UInt(seconds.into()));
                }
                Edit::Load(holder) => {
                    edit.holder = Some(Chars(holder));
                    edit.preview = Some(Chars(key.into()));
                }
                Edit::Restore(holder) => {
                    edit.holder = Some(Chars(holder));
                    edit.restore = Some(true);
                }
            }
            Question::DevLoad(edit)
        }
    };
    Message::Rpc(Rpc {
        key: Chars(key.into()),
        due: (owner.is_some() || matches!(question, Question::DevLoad(_))).then_some(UInt(due)),
        r#for: owner.map(|(slot, lead, attempt)| Launch {
            slot: Chars(slot.into()), lead: UInt(lead), attempt: UInt(attempt.into()),
        }),
        question,
    }).mail()
}

pub(crate) enum Setting {
    Applied,
    Binding(String),
    Created(String),
    Restored(String),
}

pub(crate) enum Response {
    Read,
    Changed(Setting),
    Refused { field: Option<String>, why: String },
}

impl Response {
    pub(crate) fn receipt(self, key: &str) -> Msg {
        let mut receipt = Receipt { key: Chars(key.into()), refused: None, field: None, answer: None };
        match self {
            Self::Read => {}
            Self::Changed(setting) => {
                let mut answer = Outcome { binding: None, created: None, restored: None };
                match setting {
                    Setting::Applied => {}
                    Setting::Binding(id) => answer.binding = Some(Chars(id)),
                    Setting::Created(slot) => answer.created = Some(Chars(slot)),
                    Setting::Restored(slot) => answer.restored = Some(Chars(slot)),
                }
                receipt.answer = Some(answer);
            }
            Self::Refused { field, why } => {
                receipt.field = field.map(Chars);
                receipt.refused = Some(Chars(message::clip(&why, COUNT, false).0));
            }
        }
        Message::Receipt(receipt).mail().expect("strip fields fit within one frame")
    }
}

pub(crate) fn dictation(job: u64, words: &str) -> io::Result<Msg> {
    Message::Dictation(Dictation { job: UInt(job), text: Chars(words.trim().into()) }).mail()
}

pub(crate) fn harvest(install: String, generation: String, through: u64, root: u64) -> io::Result<Msg> {
    Message::Harvest(Harvest {
        install: Chars(install), generation: Chars(generation), through: UInt(through), root: UInt(root),
    }).mail()
}

pub(crate) fn job(id: u64, slot: &str, state: message::State, launch: Option<(u64, u32, Option<u64>)>, claim: Option<&str>) -> Msg {
    Message::Job(Job {
        job: UInt(id), slot: Chars(slot.into()), state: Chars(state.name().into()),
        lead: launch.map(|l| UInt(l.0)), attempt: launch.map(|l| UInt(l.1.into())),
        through: launch.and_then(|l| l.2).map(UInt),
        claim: claim.map(|key| Chars(key.into())),
    }).mail().expect("validated job")
}

/// Before numbering, reserve both counters. A streamed prefix also lacks
/// a destination, page owner and writer, so reserve their widest values.
pub(crate) fn panel_bound(address: Option<(&str, u64, u64)>, body: Option<&serde_json::Value>, path: &str)
    -> io::Result<(Msg, Vec<u8>)>
{
    static WIDEST: LazyLock<Slot> = LazyLock::new(|| Slot::conversations().max_by_key(|s| s.key().len()).unwrap());
    let (slot, job, writer) = address.unwrap_or_else(|| (WIDEST.key(), UINT, UINT));
    encode_panel(slot, UINT, UINT, job, writer, body.map(|v| panel::body(v, path)))
}

pub(crate) fn panel(slot: &str, rev: u64, page: u64, job: u64, writer: u64, body: &serde_json::Value)
    -> io::Result<(Msg, Vec<u8>)>
{
    let body = (!body.is_null()).then(|| panel::body(body, "panel"));
    encode_panel(slot, rev, page, job, writer, body)
}

fn encode_panel(slot: &str, rev: u64, page: u64, job: u64, writer: u64, body: Option<Result<Value, Vec<String>>>)
    -> io::Result<(Msg, Vec<u8>)>
{
    let body = body.transpose().map_err(|errors| invalid(&errors.join(", ")))?.map(Page);
    let slot = Slot::conversation(slot).ok_or_else(|| invalid("unknown conversation"))?;
    Message::Panel(Panel { slot, rev: UInt(rev), page: UInt(page),
        job: UInt(job), writer: UInt(writer), body }).encode()
}

/// Only a canonical catalog value belonging to this hold may reenter Mail.
/// Parse literal data without executing anything from the journal.
pub(crate) fn held_panel(slot: &str, rev: u64, lua: &str) -> bool {
    use crate::savedvars::{self, Lua};
    use serde_json::Value as Json;

    fn literal(text: &str, depth: usize) -> Result<(Json, &str), String> {
        if depth > DEPTH { return Err("wire nesting limit exceeded".into()) }
        if !text.starts_with('{') {
            let (v, rest) = Lua::parse(text)?;
            let value = match v {
                Lua::Bool(b) => Json::Bool(b),
                Lua::Text(s) => Json::String(s),
                Lua::Number(n) if n.fract() == 0.0 && n.abs() <= UINT as f64 && n.to_bits() != (-0.0_f64).to_bits() => Json::from(n as i64),
                Lua::Number(n) => Json::from(n),
                _ => return Err("expected a wire scalar".into()),
            };
            return Ok((value, rest))
        }
        let mut map = serde_json::Map::new();
        let mut list = Vec::new();
        let rest = savedvars::table(text, &mut |key, start| {
            // Mail also spells non-keyword map entries as name = value.
            let (key, start) = match key {
                None => savedvars::assignment(start).map_or((None, start), |(name, after)| {
                    (Some(Lua::Text(name.into())), savedvars::skip(after))
                }),
                key => (key, start),
            };
            let (value, rest) = literal(start, depth + 1)?;
            match key {
                Some(Lua::Text(k)) if list.is_empty() => { map.insert(k, value); }
                None if map.is_empty() => list.push(value),
                _ => return Err("expected a wire map or list".into()),
            }
            Ok(rest)
        })?;
        Ok((if list.is_empty() { Json::Object(map) } else { Json::Array(list) }, rest))
    }

    let Ok((value, "")) = literal(lua, 0) else { return false };
    let (Some(page), Some(job), Some(writer)) =
        (value["page"].as_u64(), value["job"].as_u64(), value["writer"].as_u64()) else { return false };
    let body = value.get("body").map(panel::held_body);
    encode_panel(slot, rev, page, job, writer, body).is_ok_and(|(msg, _)| msg.lua() == lua)
}

#[cfg(test)]
pub(crate) mod tests;
