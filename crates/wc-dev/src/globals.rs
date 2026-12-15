//! Scope and guard rules operate on code after literals have been removed.
use std::collections::{HashMap, HashSet};

const BUILTINS: &str = "_G _VERSION assert collectgarbage error getfenv getmetatable ipairs load loadstring next pairs pcall print rawequal rawget rawset select setfenv setmetatable tonumber tostring type unpack xpcall coroutine math string table bit os debug newproxy gcinfo self arg UIParent WorldFrame Enum SlashCmdList Constants GlobalStrings ChatFrame1EditBox WowCompanion_DiskModules WowCompanionMarketDemand WowCompanion_Build";

fn keyword(s: &str) -> bool {
    matches!(
        s,
        "and"
            | "break"
            | "do"
            | "else"
            | "elseif"
            | "end"
            | "false"
            | "for"
            | "function"
            | "goto"
            | "if"
            | "in"
            | "local"
            | "nil"
            | "not"
            | "or"
            | "repeat"
            | "return"
            | "then"
            | "true"
            | "until"
            | "while"
    )
}

#[derive(Default, Clone, Copy)]
struct Token<'a> {
    s: &'a str,
    line: usize,
}
impl Token<'_> {
    fn name(self) -> bool {
        self.s
            .as_bytes()
            .first()
            .is_some_and(|c| c.is_ascii_alphabetic() || *c == b'_')
    }
}

fn tokens(code: &str) -> Vec<Token<'_>> {
    let mut out = Vec::new();
    let mut line = 1;
    let mut pos = 0;
    let tokens = re!(
        r"0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+|[A-Za-z_]\w*|\.\.\.|\.\.|==|~=|<=|>=|::|[-+*/%^#<>=(){}\[\];:,.]"
    );
    for m in tokens.find_iter(code) {
        line += memchr::memchr_iter(b'\n', &code.as_bytes()[pos..m.start()]).count();
        pos = m.end();
        out.push(Token { s: m.as_str(), line });
    }
    out
}

#[derive(Default)]
pub struct Analysis<'a> {
    reads: Vec<(&'a str, usize, bool)>,
    pub assigned: HashSet<&'a str>,
    declared: HashMap<&'a str, usize>,
}

pub fn analyze<'a>(code: &'a str, raw: &'a str) -> Analysis<'a> {
    let mut a = Analysis::default();
    let toks = tokens(code);
    let at = |i| toks.get(i).copied().unwrap_or_default();
    let mut scopes = vec![HashSet::new()];
    let (mut braces, mut skip_do, mut i) = (0, 0, 0);
    while i < toks.len() {
        let t = at(i);
        let next = at(i + 1);
        let prev = at(i.wrapping_sub(1)).s;
        let mut declare = |v: Token<'a>, scope: &mut HashSet<&'a str>| {
            scope.insert(v.s);
            a.declared.entry(v.s).or_insert(v.line);
        };
        match t.s {
            "{" => braces += 1,
            "}" => braces -= 1,
            "local" if next.s != "function" => {
                i += 1;
                while at(i).name() {
                    declare(at(i), scopes.last_mut().unwrap());
                    if at(i + 1).s != "," {
                        break;
                    }
                    i += 2;
                }
            }
            "local" | "function" => {
                let mut scope = HashSet::new();
                i += 1;
                if t.s == "local" {
                    declare(at(i + 1), scopes.last_mut().unwrap());
                    i += 2;
                } else if next.name() {
                    if !scopes.iter().any(|s| s.contains(next.s)) {
                        if at(i + 1).s == "(" {
                            a.assigned.insert(next.s);
                        } else {
                            a.reads.push((next.s, next.line, false));
                        }
                    }
                    while matches!(at(i + 1).s, "." | ":") {
                        if at(i + 1).s == ":" {
                            scope.insert("self");
                        }
                        i += 2;
                    }
                    i += 1;
                }
                i += 1;
                while i < toks.len() && at(i).s != ")" {
                    if at(i).name() {
                        declare(at(i), &mut scope);
                    }
                    i += 1;
                }
                scopes.push(scope);
            }
            "for" => {
                let mut scope = HashSet::new();
                skip_do += 1;
                i += 1;
                while at(i).s == "," || at(i).name() && !keyword(at(i).s) {
                    if at(i).name() {
                        declare(at(i), &mut scope);
                    }
                    i += 1;
                }
                scopes.push(scope);
                continue;
            }
            "do" if skip_do > 0 => skip_do -= 1,
            "do" | "then" | "repeat" => scopes.push(HashSet::new()),
            "else" => scopes.last_mut().unwrap().clear(),
            "elseif" | "end" | "until" => {
                if scopes.len() > 1 {
                    scopes.pop();
                }
            }
            s if t.name()
                && !keyword(s)
                && !matches!(prev, "." | ":")
                && !(braces != 0 && matches!(prev, "{" | "," | ";") && next.s == "=")
                && !scopes.iter().any(|scope| scope.contains(s)) =>
            {
                if next.s == "=" && braces == 0 {
                    a.assigned.insert(s);
                } else {
                    a.reads.push((
                        s,
                        t.line,
                        matches!(next.s, "and" | "then" | "or") || matches!(prev, "not" | "if"),
                    ));
                }
            }
            _ => {}
        }
        i += 1;
    }
    for pattern in [
        re!(r#"CreateFrame\(\s*["']\w+["']\s*,\s*["']([A-Za-z_]\w*)["']"#),
        re!(r#"_G\[\s*["']([A-Za-z_]\w*)["']\s*\]\s*="#),
        re!(r"\b(SLASH_\w+)"),
    ] {
        a.assigned
            .extend(pattern.captures_iter(raw).map(|m| m.get(1).unwrap().as_str()));
    }
    a
}

pub fn report(path: &str, a: &Analysis, known: &HashSet<&str>, notes: bool) -> usize {
    let mut guarded = HashMap::<_, HashSet<usize>>::new();
    for &(name, line, guard) in &a.reads {
        if guard {
            guarded.entry(name).or_default().extend(line..line + 8);
        }
    }
    let mut seen = HashSet::new();
    let mut dead = HashSet::new();
    for &(name, line, _) in &a.reads {
        if known.contains(name) || re!(r"^[A-Z][A-Z0-9_]*$").is_match(name) || seen.contains(&(name, line)) {
            continue;
        }
        if guarded.get(name).is_some_and(|s| s.contains(&line)) {
            if notes && dead.insert(name) {
                println!("{path}:{line}: note: {name} is checked for but defined nowhere (a dead branch?)");
            }
            continue;
        }
        seen.insert((name, line));
        let hint = a
            .declared
            .get(name)
            .map(|n| format!(" (a local of that name is declared at line {n}: used above it, or outside its block?)"))
            .unwrap_or_default();
        println!("{path}:{line}: global {name} is defined nowhere{hint}");
    }
    seen.len()
}

pub fn builtins() -> impl Iterator<Item = &'static str> {
    BUILTINS.split_whitespace()
}

#[test]
fn names_and_scopes() {
    let a = analyze(
        "first()\nlocal function first(t) for a,b in rows do t:go(a,b) end end\nX={a=3,b=0xff}\nif Maybe then Maybe() end\nfunction X:bar(p) self.foo=p end",
        "",
    );
    assert_eq!(
        a.reads,
        [
            ("first", 1, false),
            ("rows", 2, false),
            ("Maybe", 4, true),
            ("Maybe", 4, false),
            ("X", 5, false)
        ]
    );
    assert_eq!(a.declared["first"], 2);
    assert!(a.assigned.contains("X"));
}
