//! One pass over raw Lua. Rules use the line-preserving projection, while
//! scope, literal keys and addon calls use the original token slices.
use memchr::{memchr, memchr3};

#[derive(Clone, Copy, Default, Debug)]
pub struct Token<'a> {
    pub s: &'a str,
    pub line: usize,
}

impl<'a> Token<'a> {
    pub fn literal(self) -> Option<&'a str> {
        let s = self.s;
        if s.starts_with(['\'', '"']) {
            s.get(1..s.len() - 1)
        } else if s.starts_with('[') && s.len() > 1 {
            let n = s[1..].find('[')? + 2;
            let body = s.get(n..s.len().checked_sub(n)?)?;
            Some(body.strip_prefix('\n').unwrap_or(body))
        } else {
            None
        }
    }
}

#[derive(Default)]
pub struct Code<'a> {
    pub text: String,
    pub waivers: Vec<(usize, String)>,
    pub tokens: Vec<Token<'a>>,
}

fn long(s: &str) -> Option<usize> {
    let tail = s.strip_prefix('[')?;
    let level = tail.len() - tail.trim_start_matches('=').len();
    let body = tail[level..].strip_prefix('[')?;
    let close = format!("]{}]", "=".repeat(level));
    Some(body.find(&close).map_or(s.len(), |n| n + 2 * close.len()))
}

fn quoted(s: &[u8]) -> usize {
    let mut pos = 1;
    while pos < s.len() {
        let Some(offset) = memchr3(s[0], b'\\', b'\n', &s[pos..]) else {
            break;
        };
        pos += offset;
        match s[pos] {
            b'\\' => pos += 2,
            b'\n' => return pos,
            _ => return pos + 1,
        }
    }
    s.len()
}

fn token_len(s: &str) -> usize {
    let b = s.as_bytes();
    match b[0] {
        b'a'..=b'z' | b'A'..=b'Z' | b'_' => b
            .iter()
            .take_while(|&&c| c.is_ascii_alphanumeric() || c == b'_')
            .count(),
        b'0'..=b'9' | b'.' if b[0] != b'.' || b.get(1).is_some_and(u8::is_ascii_digit) => {
            if s.starts_with("0x") || s.starts_with("0X") {
                return 2 + b[2..].iter().take_while(|c| c.is_ascii_hexdigit()).count();
            }
            let mut i = b.iter().take_while(|c| c.is_ascii_digit()).count();
            if b.get(i) == Some(&b'.') {
                i += 1;
                i += b[i..].iter().take_while(|c| c.is_ascii_digit()).count();
            }
            if matches!(b.get(i), Some(b'e' | b'E')) {
                i += 1;
                if matches!(b.get(i), Some(b'+' | b'-')) {
                    i += 1;
                }
                i += b[i..].iter().take_while(|c| c.is_ascii_digit()).count();
            }
            i
        }
        b'.' if s.starts_with("...") => 3,
        b'.' if s.starts_with("..") => 2,
        b'=' | b'~' | b'<' | b'>' if b.get(1) == Some(&b'=') => 2,
        _ => s.chars().next().unwrap().len_utf8(),
    }
}

pub fn lex(raw: &str) -> Code<'_> {
    let raw = raw.trim_start_matches('\u{feff}');
    let mut code = Code::default();
    let (mut start, mut i, mut line) = (0, 0, 1);
    while i < raw.len() {
        let s = &raw[i..];
        let b = s.as_bytes();
        if b[0].is_ascii_whitespace() {
            line += usize::from(b[0] == b'\n');
            i += 1;
            continue;
        }
        let comment = s.starts_with("--");
        let literal = if comment {
            Some(long(&s[2..]).map_or_else(|| memchr(b'\n', b).unwrap_or(b.len()), |n| n + 2))
        } else if matches!(b[0], b'\'' | b'"') {
            Some(quoted(b))
        } else {
            long(s)
        };
        let n = literal.unwrap_or_else(|| token_len(s));
        let token = &s[..n];
        if !comment {
            code.tokens.push(Token { s: token, line });
        }
        if literal.is_some() {
            code.text.push_str(&raw[start..i]);
            if comment {
                if let Some(m) = re!(r"^--\s*rules: ok(?:\(([a-z-]+)\))?(?:\s|$)").captures(token) {
                    code.waivers
                        .push((line - 1, m.get(1).map_or("", |v| v.as_str()).to_owned()));
                }
            }
            let lines = memchr::memchr_iter(b'\n', token.as_bytes()).count();
            code.text.extend(std::iter::repeat_n('\n', lines));
            line += lines;
            start = i + n;
        }
        i += n;
    }
    code.text.push_str(&raw[start..]);
    code
}

#[test]
fn levels_escapes_and_waivers() {
    let s = "a[==[\n]=] -- rules: ok\n]==]b'\\''-- rules: ok(x)\n--[[-- rules: ok]]c";
    let code = lex(s);
    assert_eq!(code.text, "a\n\nb\nc");
    assert_eq!(lex("a'\\\nb\nc").text, "a\n\nc");
    assert_eq!(code.waivers, [(2, "x".into())]);
    assert_eq!(code.tokens[1].literal(), Some("]=] -- rules: ok\n"));
    assert_eq!(code.tokens[4].line, 4);
    assert_eq!(lex("... .. .2e-3 ~= 0xf --'").tokens.len(), 5);
}
