//! Lua literals, including the arbitrary level of long brackets.
use memchr::{memchr, memchr3};

#[derive(Default)]
pub struct Code {
    pub text: String,
    pub waivers: Vec<(usize, String)>,
}

fn long(s: &str) -> Option<Option<usize>> {
    let tail = s.strip_prefix('[')?;
    let level = tail.len() - tail.trim_start_matches('=').len();
    let body = tail[level..].strip_prefix('[')?;
    let close = format!("]{}]", "=".repeat(level));
    Some(body.find(&close).map(|n| n + 2 * close.len()))
}

fn quoted(s: &[u8], mode: Mode) -> Option<usize> {
    let mut pos = 1;
    while let Some(offset) = memchr3(s[0], b'\\', b'\n', s.get(pos..)?) {
        pos += offset;
        match s[pos] {
            b'\\' => pos += 2,
            b'\n' => return (mode == Mode::Code).then_some(pos),
            _ => return Some(pos + 1),
        }
    }
    (mode == Mode::Code).then_some(s.len())
}

#[derive(PartialEq, Clone, Copy)]
pub enum Mode {
    Code,
    Dependencies,
    Comments,
}

pub fn strip(raw: &str, mode: Mode) -> Code {
    let mut result = Code::default();
    let mut start = 0;
    let mut i = 0;
    let b = raw.as_bytes();
    while i < b.len() {
        let c = b[i];
        let comment = c == b'-' && b.get(i + 1) == Some(&b'-');
        let quote = matches!(c, b'\'' | b'"');
        if !comment && (mode == Mode::Comments || c != b'[' && !quote) {
            i += 1;
            continue;
        }
        let s = &raw[i..];
        let mut short = false;
        let len = if quote {
            match quoted(s.as_bytes(), mode) {
                Some(n) => n,
                None => {
                    i += 1;
                    continue;
                }
            }
        } else {
            let offset = if comment { 2 } else { 0 };
            match long(&s[offset..]) {
                Some(Some(n)) => n + offset,
                Some(None) if mode == Mode::Code => s.len(),
                _ if comment => {
                    short = true;
                    memchr(b'\n', s.as_bytes()).unwrap_or(s.len())
                }
                _ => {
                    i += 1;
                    continue;
                }
            }
        };
        result.text.push_str(&raw[start..i]);
        if mode == Mode::Code {
            if short {
                if let Some(m) = re!(r"^--\s*rules: ok(?:\(([a-z-]+)\))?(?:\s|$)").captures(&s[..len]) {
                    result.waivers.push((
                        memchr::memchr_iter(b'\n', &b[..i]).count(),
                        m.get(1).map_or("", |v| v.as_str()).to_owned(),
                    ));
                }
            } else if !quote {
                for _ in memchr::memchr_iter(b'\n', &b[i..i + len]) {
                    result.text.push('\n')
                }
            }
        } else if !comment {
            result.text.push_str("\"\"");
        }
        i += len;
        start = i;
    }
    result.text.push_str(&raw[start..]);
    result
}

#[test]
fn levels_escapes_and_waivers() {
    let s = "a[==[\n]=] -- rules: ok\n]==]b'\\''-- rules: ok(x)\n--[[-- rules: ok]]c";
    let code = strip(s, Mode::Code);
    assert_eq!(code.text, "a\n\nb\nc");
    assert_eq!(strip("a'\\\nb\nc", Mode::Code).text, "a\nc");
    assert_eq!(code.waivers, [(2, "x".into())]);
    assert_eq!(strip(s, Mode::Dependencies).text, "a\"\"b\"\"\nc");
}
