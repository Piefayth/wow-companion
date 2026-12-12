//! Incremental JSON. Capture selected root strings and complete steps[].panel objects.
use std::collections::HashSet;
use super::Progress;
use crate::stream::PREVIEW;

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
    Object(HashSet<String>),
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
    steps: bool,
    panel_key: bool,
    panel: Option<Vec<u8>>,
    output: T,
}

pub(super) trait Strings {
    fn select(&mut self, key: &str) -> bool;
    fn push(&mut self, c: char);
    fn finish(&mut self) {}
    fn panel(&mut self, _bytes: &[u8]) {}
}

#[derive(Default)]
pub(super) struct Answer {
    text: String,
    panel: Option<Vec<u8>>,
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

    fn panel(&mut self, bytes: &[u8]) {
        if let Ok(value) = serde_json::from_slice(bytes) {
            if let Ok(panel) = crate::agent::panel::draft(&value) { self.panel = Some(panel); }
        }
    }
}

pub(super) type Say = Json<Answer>;

impl Say {
    pub(super) fn take_panel(&mut self) -> Option<Vec<u8>> { self.output.panel.take() }

    pub(super) fn feed(&mut self, bytes: &[u8]) -> Result<(&str, bool), ()> {
        self.parse(bytes)?;
        Ok((&self.output.text, self.output.omitted))
    }

    // Item updates and terminal responses are snapshots, even after a partial draft.
    pub(super) fn snapshot(text: &str, done: bool, progress: &mut dyn FnMut(Progress)) {
        let mut say = Say::default();
        if say.parse(text.as_bytes()).is_ok() && (!done || say.complete()) {
            progress(Progress::Draft(&say.output.text, say.output.omitted));
        } else {
            progress(Progress::Draft("", false));
        }
    }
}

impl<T: Strings> Json<T> {
    pub(super) fn parse(&mut self, bytes: &[u8]) -> Result<&mut T, ()> {
        for &b in bytes {
            if let Some(panel) = &mut self.panel {
                if panel.len() < crate::agent::panel::INPUT_LIMIT { panel.push(b) }
                else { self.panel = None }
            }
            if self.string {
                self.character(b)?;
            } else {
                self.token(b)?;
            }
        }
        Ok(&mut self.output)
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
                Some(Container::Object(_)) => Key,
                Some(Container::Array) => Value,
                None => return Err(()),
            },
            (FirstKey | Separator, b'}') | (FirstElement | Separator, b']') => {
                if !matches!((self.stack.pop(), b), (Some(Container::Object(_)), b'}') | (Some(Container::Array), b']')) {
                    return Err(());
                }
                if self.stack.len() == 2 { self.panel_key = false; }
                if self.stack.len() == 3 {
                    if let Some(bytes) = self.panel.take() { self.output.panel(&bytes); }
                }
                self.want = if self.stack.is_empty() { End } else { Separator };
            }
            (Root | Value | FirstElement, b'{') | (Value | FirstElement, b'[') => {
                if self.stack.len() == 32 || self.capture { return Err(()) }
                if self.stack.len() == 1 { self.steps &= b == b'['; }
                if self.stack.len() == 3 && std::mem::take(&mut self.panel_key) && b == b'{' {
                    self.panel = Some(vec![b]);
                }
                if b == b'{' {
                    self.stack.push(Container::Object(HashSet::new()));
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
                        if self.stack.len() == 1 { self.steps = self.key == "steps"; }
                        if self.stack.len() == 3 {
                            self.panel_key = self.steps && matches!(self.stack[2], Container::Object(_)) && self.key == "panel";
                        }
                        self.capture = self.stack.len() == 1 && self.output.select(&self.key);
                        let Some(Container::Object(keys)) = self.stack.last_mut() else { return Err(()) };
                        if !keys.insert(std::mem::take(&mut self.key)) { return Err(()) }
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

    #[test]
    fn every_split_and_one_byte_at_a_time() {
        let json = r#"{"x":[{"say":"hidden"},true,false,null,1.2e-3],"s\u0061y":"é\uD83D\uDE80\"\\\/\b\f\n\r\t","steps":[]}"#;
        let expected = "é🚀\"\\/\x08\x0c\n\r\t";
        for split in 0..=json.len() {
            let mut say = Say::default();
            assert!(expected.starts_with(say.feed(&json.as_bytes()[..split]).unwrap().0));
            assert_eq!(say.feed(&json.as_bytes()[split..]), Ok((expected, false)));
            assert!(say.complete());
        }
        let mut say = Say::default();
        for b in json.bytes() {
            assert!(expected.starts_with(say.feed(&[b]).unwrap().0));
        }
        assert_eq!(say.output.text, expected);

        let mut say = Say::default();
        let mixed = format!(r#"{{"say":"{}🚀"}}"#, "a".repeat(PREVIEW-1));
        let (tail, omitted) = say.feed(mixed.as_bytes()).unwrap();
        assert!(omitted && tail.ends_with('a'));
        assert_eq!(tail.len(), PREVIEW-1);
    }

    #[test]
    fn bad_input_never_recovers_a_draft() {
        for bad in [r#"{"say":"a\q"#, r#"{"say":"\uD800x"#, r#"{"say":"\uDEAD"#,
            r#"{"say":"\uD800\u0061"#, r#"{"say":"a","s\u0061y":"b"}"#,
            r#"{"say":"ok","x":{"a":0,"a":0}}"#, r#"{"x":01,"say":"x"}"#,
            r#"{"say":"a",}"#, r#"{"say":"\uu"#, r#"{"say":"x"}x"#] {
            assert!(Say::default().feed(bad.as_bytes()).is_err(), "{bad}");
        }
        assert!(Say::default().feed(b"{\"say\":\"\xf0X").is_err());
        for n in [31, 32] {
            let text = format!("{{\"x\":{}{} ,\"say\":\"{}\"}}", "[".repeat(n), "]".repeat(n), "🚀".repeat(5000));
            let mut say = Say::default();
            assert_eq!(say.feed(text.as_bytes()).is_ok(), n == 31);
            if n == 31 { assert_eq!(say.output.text.len(), PREVIEW); assert!(say.output.omitted); }
        }
    }
}
