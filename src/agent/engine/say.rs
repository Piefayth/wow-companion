//! Incremental JSON for public tool fields, answer text and validated panel prefixes.
use super::Progress;
use crate::{stream::PREVIEW, wire::panel};
use serde_json::{Value, json};
use std::{collections::HashSet, io};

#[derive(Clone, Copy, Default, PartialEq)]
enum Want {
    #[default]
    Root,
    FirstKey,
    Key,
    Colon,
    FirstElement,
    Value,
    Separator,
    End,
}

#[derive(Clone, Copy)]
enum Atom {
    Literal(&'static [u8]),
    Minus, Zero, Integer, Dot, Fraction, Exponent, Sign, Power,
}

enum Container {
    Object(HashSet<String>, String),
    Array,
}

#[derive(Default)]
enum Escape {
    #[default]
    Plain,
    Slash,
    Hex(u16, u8),
    LowSlash,
    LowU,
}

#[derive(Default)]
pub(super) struct Json<T> {
    stack: Vec<Container>,
    want: Want,
    key: String,
    keys: usize,
    primitive: Option<Atom>,
    string: bool,
    escape: Escape,
    high: Option<u16>,
    utf8: Vec<u8>,
    capture: bool,
    output: T,
}

pub(super) trait Strings {
    fn select(&mut self, key: &str) -> bool;
    fn push(&mut self, c: char);
    fn finish(&mut self) {}
}

#[derive(Default)]
pub(super) struct Answer {
    text: String,
    page: Option<Page>,
    omitted: bool,
}

impl Strings for Answer {
    fn select(&mut self, key: &str) -> bool { key == "say" }
    fn push(&mut self, c: char) {
        if !self.omitted && self.text.len() + c.len_utf8() <= PREVIEW {
            self.text.push(c);
        } else {
            self.omitted = true;
        }
    }
}

// A page owns only its accepted values and the current string or array item.
// A rejected item cannot poison later siblings, even in the same delta.
struct Page {
    depth: usize,
    size: usize,
    raw: Vec<u8>,
    value: Value,
}

impl Page {
    // The page so far, when it is one the game can show.
    fn finish(&mut self, key: &str) -> io::Result<Value> {
        let item = serde_json::from_slice(&self.raw)?;
        if !matches!(key, "sections" | "views") {
            self.value[key] = item;
            return crate::wire::panel_bound(None, Some(&self.value), "panel").map(|_| self.value.clone())
        }
        panel::items(&mut self.value, key)?.push(item);
        let result = crate::wire::panel_bound(None, Some(&self.value), "panel");
        if result.is_err() {
            let list = panel::items(&mut self.value, key)?;
            list.pop();
            if list.is_empty() { self.value[key] = Value::Null; }
        }
        result.map(|_| self.value.clone())
    }
}

pub(super) type Say = Json<Answer>;

impl Say {
    fn parse_answer(&mut self, bytes: &[u8], mut emit: impl FnMut(Value)) -> Result<(), ()> {
        use Container::*;
        for &b in bytes {
            let opening = !self.string && matches!(self.want, Want::Value | Want::FirstElement);
            self.byte(b)?;
            if opening && b == b'{' && match self.stack.as_slice() {
                [Object(_, key), Object(..)] => key == "panel",
                [Object(_, root), Array, Object(_, key), Object(..)] => root == "steps" && key == "panel",
                _ => false,
            } {
                self.output.page = Some(Page { depth: self.stack.len(), size: 1, raw: Vec::new(), value: json!({}) });
                continue
            }
            let Some(page) = &mut self.output.page else { continue };
            page.size += 1;
            if page.size > panel::INPUT_LIMIT || self.stack.len() < page.depth {
                self.output.page = None;
                continue
            }
            let path = &self.stack[page.depth-1..];
            if opening && matches!((b, path), (b'"', [Object(..)]) | (b'{', [Object(..), Array, Object(..)])) {
                page.raw.clear();
            }
            page.raw.push(b);
            if self.string || self.want != Want::Separator { continue }
            let key = match (b, path) {
                (b'"', [Object(_, k)]) if matches!(k.as_str(), "to" | "part" | "title" | "lead") => k,
                (b'}', [Object(_, k), Array]) if matches!(k.as_str(), "sections" | "views") => k,
                _ => continue,
            };
            match page.finish(key) {
                Ok(page) => emit(page),
                Err(e) if e.kind() == io::ErrorKind::FileTooLarge => self.output.page = None,
                Err(_) => {}
            }
        }
        Ok(())
    }

    pub(super) fn feed(&mut self, bytes: &[u8], progress: &mut dyn FnMut(Progress)) -> Result<(), ()> {
        self.parse_answer(bytes, |page| progress(Progress::Panel(page)))?;
        progress(Progress::Draft(&self.output.text, self.output.omitted));
        Ok(())
    }

    // A replacement snapshot must never replay smaller prefixes over a live draft.
    pub(super) fn snapshot(text: &str, done: bool, progress: &mut dyn FnMut(Progress)) {
        let mut say = Say::default();
        let mut latest = None;
        if say.parse_answer(text.as_bytes(), |page| latest = Some(page)).is_ok() && (!done || say.complete()) {
            if let Some(page) = latest { progress(Progress::Panel(page)); }
            progress(Progress::Draft(&say.output.text, say.output.omitted));
        } else {
            progress(Progress::Draft("", false));
        }
    }
}

impl<T: Strings> Json<T> {
    pub(super) fn parse(&mut self, bytes: &[u8]) -> Result<&mut T, ()> {
        for &b in bytes { self.byte(b)?; }
        Ok(&mut self.output)
    }

    fn byte(&mut self, b: u8) -> Result<(), ()> {
        if self.string { self.character(b) } else { self.token(b) }
    }

    pub(super) fn complete(&self) -> bool {
        self.want == Want::End && !self.string
    }

    fn token(&mut self, b: u8) -> Result<(), ()> {
        use Want::*;
        if let Some(atom) = self.primitive {
            if matches!(b, b',' | b'}' | b']' | b' ' | b'\t' | b'\r' | b'\n') {
                use Atom::*;
                if !matches!(atom, Literal([]) | Zero | Integer | Fraction | Power) { return Err(()) }
                self.primitive = None;
                self.want = Separator;
            } else {
                return self.atom(b);
            }
        }
        if matches!(b, b' ' | b'\t' | b'\r' | b'\n') { return Ok(()) }
        match (self.want, b) {
            (FirstKey | Key, b'"') => {
                self.want = Key;
                self.string = true;
            }
            (Colon, b':') => self.want = Value,
            (Separator, b',') => self.want = match self.stack.last() {
                Some(Container::Object(..)) => Key,
                Some(Container::Array) => Value,
                None => return Err(()),
            },
            (FirstKey | Separator, b'}') | (FirstElement | Separator, b']') => {
                if !matches!((self.stack.pop(), b), (Some(Container::Object(..)), b'}') | (Some(Container::Array), b']')) {
                    return Err(());
                }
                self.want = if self.stack.is_empty() { End } else { Separator };
            }
            (Root | Value | FirstElement, b'{') | (Value | FirstElement, b'[') => {
                if self.stack.len() == 32 || self.capture { return Err(()) }
                if b == b'{' {
                    self.stack.push(Container::Object(HashSet::new(), String::new()));
                    self.want = FirstKey;
                } else {
                    self.stack.push(Container::Array);
                    self.want = FirstElement;
                }
            }
            (Value | FirstElement, b'"') => self.string = true,
            (Value | FirstElement, b'-' | b'0'..=b'9' | b't' | b'f' | b'n') if !self.capture => self.atom(b)?,
            _ => return Err(()),
        }
        Ok(())
    }

    fn atom(&mut self, b: u8) -> Result<(), ()> {
        use Atom::*;
        self.primitive = Some(match (self.primitive, b) {
            (None, b't') => Literal(b"rue"),
            (None, b'f') => Literal(b"alse"),
            (None, b'n') => Literal(b"ull"),
            (Some(Literal([first, rest @ ..])), c) if *first == c => Literal(rest),
            (None, b'-') => Minus,
            (None | Some(Minus), b'0') => Zero,
            (None | Some(Minus), b'1'..=b'9') | (Some(Integer), b'0'..=b'9') => Integer,
            (Some(Zero | Integer), b'.') => Dot,
            (Some(Dot | Fraction), b'0'..=b'9') => Fraction,
            (Some(Zero | Integer | Fraction), b'e' | b'E') => Exponent,
            (Some(Exponent), b'+' | b'-') => Sign,
            (Some(Exponent | Sign | Power), b'0'..=b'9') => Power,
            _ => return Err(()),
        });
        Ok(())
    }

    fn character(&mut self, b: u8) -> Result<(), ()> {
        use Escape::*;
        let c = match std::mem::take(&mut self.escape) {
            Plain if b >= 128 || !self.utf8.is_empty() => {
                self.utf8.push(b);
                match std::str::from_utf8(&self.utf8) {
                    Ok(s) => {
                        let c = s.chars().next().ok_or(())?;
                        self.utf8.clear();
                        c
                    }
                    Err(e) if e.error_len().is_none() => return Ok(()),
                    Err(_) => return Err(()),
                }
            }
            Plain => match b {
                b'"' => {
                    self.string = false;
                    if self.want == Want::Key {
                        self.capture = self.stack.len() == 1 && self.output.select(&self.key);
                        let Some(Container::Object(keys, key)) = self.stack.last_mut() else { return Err(()) };
                        *key = std::mem::take(&mut self.key);
                        if !keys.insert(key.clone()) { return Err(()) }
                        self.keys += 1;
                        self.want = Want::Colon;
                    } else {
                        if self.capture { self.output.finish(); }
                        self.capture = false;
                        self.want = Want::Separator;
                    }
                    return Ok(());
                }
                b'\\' => { self.escape = Slash; return Ok(()) }
                0..=31 => return Err(()),
                _ => b as char,
            },
            Slash => match b {
                b'"' | b'\\' | b'/' => b as char,
                b'b' => '\x08', b'f' => '\x0c', b'n' => '\n', b'r' => '\r', b't' => '\t',
                b'u' => { self.escape = Hex(0, 0); return Ok(()) }
                _ => return Err(()),
            },
            LowSlash if b == b'\\' => { self.escape = LowU; return Ok(()) }
            LowU if b == b'u' => { self.escape = Hex(0, 0); return Ok(()) }
            LowSlash | LowU => return Err(()),
            Hex(n, digits) => {
                let n = n * 16 + (b as char).to_digit(16).ok_or(())? as u16;
                if digits < 3 { self.escape = Hex(n, digits + 1); return Ok(()) }
                if let Some(high) = self.high.take() {
                    if !(0xdc00..=0xdfff).contains(&n) { return Err(()) }
                    char::decode_utf16([high, n]).next().ok_or(())?.map_err(|_| ())?
                } else if (0xd800..=0xdbff).contains(&n) {
                    self.high = Some(n);
                    self.escape = LowSlash;
                    return Ok(());
                } else {
                    char::from_u32(n as u32).ok_or(())?
                }
            }
        };
        if self.want == Want::Key {
            self.keys += c.len_utf8();
            if self.keys > 32768 { return Err(()) }
            self.key.push(c);
        } else if self.capture {
            self.output.push(c);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    impl Say {
        fn chat(&mut self, bytes: &[u8]) -> Result<(&str, bool), ()> {
            self.feed(bytes, &mut |_| {})?;
            Ok((&self.output.text, self.output.omitted))
        }
    }

    #[test]
    fn every_panel_prefix_in_deltas_and_snapshots() {
        for (parts, tail) in [
            (vec![
                (r#"{"lead":"Start","to":"item:1""#, json!({"to":"item:1"})),
                (r#","part":"Vendors""#, json!({"part":"Vendors"})),
                (r#","title":"A \"title\" 🚀""#, json!({"title":"A \"title\" 🚀"})),
            ], "}"),
            (vec![
                (r#"{"lead":"Start","sections":[{"kind":"map","map":1}"#, json!({"sections":[{"kind":"map","map":1}]})),
                (r#",{"kind":"bogus"},{"kind":"list","entries":[{"page":{"to":"item:2"}}]}"#,
                    json!({"sections":[{"kind":"map","map":1},{"kind":"list","entries":[{"page":{"to":"item:2"}}]}]})),
            ], "]}"),
            (vec![
                (r#"{"lead":"Start","views":[{"label":"One","to":"item:3"}"#, json!({"views":[{"label":"One","to":"item:3"}]})),
                (r#",{"label":"Bad"},{"label":"Two","sections":[{"kind":"map","map":2}]}"#,
                    json!({"views":[{"label":"One","to":"item:3"},{"label":"Two","sections":[{"kind":"map","map":2}]}]})),
            ], "]}"),
        ] {
            let mut page = json!({"lead":"Start"});
            let mut expected = Vec::new();
            for (_, fields) in &parts {
                page.as_object_mut().unwrap().extend(fields.as_object().unwrap().clone());
                expected.push(page.clone());
            }
            for (start, end) in [
                (r#"{"panel":"#, r#","say":"ready","steps":[]}"#),
                (r#"{"say":"ready","steps":[{"kind":"panel","p\u0061nel":"#, r#"}]}"#),
            ] {
                let mut input = start.to_string();
                for ((part, _), want) in parts.iter().zip(&expected) {
                    input.push_str(part);
                    let mut snapshots = Vec::new();
                    Say::snapshot(&input, false, &mut |p| if let Progress::Panel(v) = p { snapshots.push(v) });
                    assert_eq!(snapshots, std::slice::from_ref(want));
                }
                input.push_str(tail);
                input.push_str(end);
                for size in [1, 7, input.len()] {
                    let mut say = Say::default();
                    let mut panels = Vec::new();
                    for chunk in input.as_bytes().chunks(size) {
                        say.feed(chunk, &mut |p| if let Progress::Panel(v) = p { panels.push(v) }).unwrap();
                    }
                    assert!(say.complete());
                    assert_eq!(say.output.text, "ready");
                    assert_eq!(panels, expected);
                }
            }
        }
    }

    #[test]
    fn prefixes_reserve_the_largest_envelope() {
        use crate::wire::{PANEL, UINT, panel};
        let slot = wow_companion_voice::Slot::conversations().max_by_key(|s| s.key().len()).unwrap();
        let page = |n| json!({"to":"item:1","title":"x".repeat(n)});
        let room = PANEL - panel(slot.key(), UINT, UINT, UINT, UINT, &page(0)).unwrap().1.len();
        for n in [room, room + 1] {
            let input = json!({"panel":page(n),"say":"ok"}).to_string();
            let mut panels = Vec::new();
            Say::default().parse_answer(input.as_bytes(), |p| panels.push(p)).unwrap();
            assert_eq!(panels.contains(&page(n)), n == room);
        }
    }

    #[test]
    fn bad_tail_and_limits_keep_the_last_good_prefix() {
        let first = r#"{"panel":{"title":"Here","sections":[{"kind":"map","map":1}"#;
        let want = json!({"title":"Here","sections":[{"kind":"map","map":1}]});
        for extra in [" ".repeat(panel::INPUT_LIMIT), format!(r#",{{"kind":"page","to":"{}"}}"#, "x".repeat(crate::wire::PANEL))] {
            let input = format!(r#"{first}{extra},{{"kind":"map","map":2}}]}},"say":"ok"}}"#);
            let mut panels = Vec::new();
            let mut say = Say::default();
            say.parse_answer(input.as_bytes(), |v| panels.push(v)).unwrap();
            assert_eq!(panels, std::slice::from_ref(&want));
            assert_eq!(say.output.text, "ok");
        }
        let mut panels = Vec::new();
        assert!(Say::default().parse_answer(format!("{first},?").as_bytes(), |v| panels.push(v)).is_err());
        assert_eq!(panels, [want]);
    }

    #[test]
    fn every_split_and_one_byte_at_a_time() {
        let json = r#"{"x":[{"say":"hidden"},true,false,null,1.2e-3],"s\u0061y":"é\uD83D\uDE80\"\\\/\b\f\n\r\t","steps":[]}"#;
        let expected = "é🚀\"\\/\x08\x0c\n\r\t";
        for split in 0..=json.len() {
            let mut say = Say::default();
            assert!(expected.starts_with(say.chat(&json.as_bytes()[..split]).unwrap().0));
            assert_eq!(say.chat(&json.as_bytes()[split..]), Ok((expected, false)));
            assert!(say.complete());
        }
        let mut say = Say::default();
        for b in json.bytes() {
            assert!(expected.starts_with(say.chat(&[b]).unwrap().0));
        }
        assert_eq!(say.output.text, expected);

        let mut say = Say::default();
        let mixed = format!(r#"{{"say":"{}🚀"}}"#, "a".repeat(PREVIEW-1));
        let (tail, omitted) = say.chat(mixed.as_bytes()).unwrap();
        assert!(omitted && tail.ends_with('a'));
        assert_eq!(tail.len(), PREVIEW-1);
    }

    #[test]
    fn bad_input_never_recovers_a_draft() {
        for bad in [r#"{"say":"a\q"#, r#"{"say":"\uD800x"#, r#"{"say":"\uDEAD"#,
            r#"{"say":"\uD800\u0061"#, r#"{"say":"a","s\u0061y":"b"}"#,
            r#"{"say":"ok","x":{"a":0,"a":0}}"#, r#"{"x":01,"say":"x"}"#,
            r#"{"say":"a",}"#, r#"{"say":"\uu"#, r#"{"say":"x"}x"#] {
            assert!(Say::default().chat(bad.as_bytes()).is_err(), "{bad}");
        }
        assert!(Say::default().chat(b"{\"say\":\"\xf0X").is_err());
        for n in [31, 32] {
            let text = format!("{{\"x\":{}{} ,\"say\":\"{}\"}}", "[".repeat(n), "]".repeat(n), "🚀".repeat(5000));
            let mut say = Say::default();
            assert_eq!(say.chat(text.as_bytes()).is_ok(), n == 31);
            if n == 31 { assert_eq!(say.output.text.len(), PREVIEW); assert!(say.output.omitted); }
        }
    }
}
