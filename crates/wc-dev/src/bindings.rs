//! Recursive descent over Lua 5.1 blocks. A constructor owns only its fields.
//! Local table and parameter identities survive until addon-wide linking.
use crate::{globals, lexer::Token};
use anyhow::{Result, ensure};
use std::{collections::BTreeMap, path::PathBuf};

pub type Analyses<'a> = BTreeMap<&'a PathBuf, File<'a>>;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Read,
    Write,
    Function,
    Mutate,
    Element,
    Namespace,
}

#[derive(Debug)]
pub struct Access {
    pub path: String,
    pub kind: Kind,
    pub line: usize,
    pub load: bool,
}

#[derive(Default)]
pub struct File<'a> {
    pub globals: globals::Analysis<'a>,
    pub accesses: Vec<Access>,
    pub links: BTreeMap<String, Vec<String>>,
    pub binders: Vec<(String, usize)>,
    pub calls: Vec<BindCall>,
    pub dynamic: usize,
}

pub struct BindCall {
    pub name: String,
    pub arguments: Vec<(usize, Option<String>)>,
}

#[derive(Clone, Default, Debug)]
enum Value<'a> {
    Path(String),
    Namespace(String),
    Function(usize),
    Literal(Token<'a>),
    Dynamic(String),
    Varargs,
    #[default]
    Unknown,
}

impl Value<'_> {
    fn path(&self) -> Option<&str> {
        if let Self::Path(p) | Self::Namespace(p) = self {
            Some(p)
        } else {
            None
        }
    }
    fn field(&self, k: &str) -> Self {
        match self {
            Self::Path(p) | Self::Namespace(p) if p == "_G" => Self::Path(k.into()),
            Self::Path(p) | Self::Namespace(p) => Self::Path(format!("{p}.{k}")),
            Self::Dynamic(p) => Self::Dynamic(p.clone()),
            _ => Self::Unknown,
        }
    }
}

// Keep literal keys unambiguous in dot paths and whitespace-delimited facts.
fn key(t: Token) -> String {
    let raw = t.literal().unwrap();
    let mut bytes = Vec::new();
    let mut input = raw.bytes().peekable();
    while let Some(mut b) = input.next() {
        if b == b'\\' && !t.s.starts_with('[') {
            b = match input.next() {
                Some(b'a') => 7,
                Some(b'b') => 8,
                Some(b'f') => 12,
                Some(b'n') => 10,
                Some(b'r') => 13,
                Some(b't') => 9,
                Some(b'v') => 11,
                Some(c @ b'0'..=b'9') => {
                    let mut n = c - b'0';
                    for _ in 0..2 {
                        let Some(d) = input.next_if(u8::is_ascii_digit) else {
                            break;
                        };
                        n = n.wrapping_mul(10).wrapping_add(d - b'0');
                    }
                    n
                }
                Some(c) => c,
                None => break,
            }
        }
        bytes.push(b);
    }
    if !bytes.is_empty()
        && bytes
            .iter()
            .all(|&b| b.is_ascii_alphanumeric() || b == b'_' || b == b'/')
    {
        return String::from_utf8(bytes).unwrap();
    }
    let mut out = String::from("[");
    for b in bytes {
        use std::fmt::Write;
        write!(out, "{b:02x}").unwrap();
    }
    out.push(']');
    out
}

struct Walker<'a, 't> {
    tokens: &'t [Token<'a>],
    i: usize,
    locals: Vec<(&'a str, Value<'a>)>,
    base: usize,
    depth: usize,
    file: File<'a>,
}

pub fn analyze<'a>(tokens: &[Token<'a>]) -> Result<File<'a>> {
    let mut w = Walker {
        tokens,
        i: 0,
        locals: vec![],
        base: 0,
        depth: 0,
        file: File::default(),
    };
    w.block()?;
    ensure!(
        w.i == tokens.len(),
        "unexpected {} at line {}",
        w.peek(),
        w.at(w.i).line
    );
    Ok(w.file)
}

type Target<'a> = (usize, Value<'a>);
impl<'a> Walker<'a, '_> {
    fn at(&self, n: usize) -> Token<'a> {
        self.tokens.get(n).copied().unwrap_or_default()
    }
    fn peek(&self) -> &'a str {
        self.at(self.i).s
    }
    fn take(&mut self, s: &str) -> bool {
        if self.peek() != s {
            return false;
        }
        self.i += 1;
        true
    }
    fn expect(&mut self, s: &str) -> Result<()> {
        ensure!(
            self.take(s),
            "line {}: expected {s}, found '{}'",
            self.at(self.i).line,
            self.peek()
        );
        Ok(())
    }
    fn next(&mut self) -> Result<Token<'a>> {
        let t = self.at(self.i);
        ensure!(!t.s.is_empty(), "unexpected end of Lua source");
        self.i += 1;
        Ok(t)
    }
    fn declare(&mut self, t: Token<'a>, v: Value<'a>) {
        self.file.globals.declared.entry(t.s).or_insert(t.line);
        self.locals.push((t.s, v))
    }
    fn local(&self, name: &str) -> Option<usize> {
        self.locals.iter().rposition(|(n, _)| *n == name)
    }
    fn access(&mut self, p: &str, kind: Kind, line: usize) {
        self.file.accesses.push(Access {
            path: p.into(),
            kind,
            line,
            load: self.depth == 0,
        });
    }
    fn link(&mut self, from: &str, to: &str) {
        if from != to {
            self.file.links.entry(from.into()).or_default().push(to.into());
        }
    }
    fn write(&mut self, p: &str, v: &Value, line: usize) {
        let kind = match v {
            Value::Function(id) => {
                if p.ends_with(".bind") {
                    self.file.binders.push((p.into(), *id));
                }
                Kind::Function
            }
            Value::Namespace(q) if p == q && !p.contains('.') => Kind::Namespace,
            Value::Path(q)
                if !q.contains('.') && (q.starts_with("$t") || q.starts_with("Kept:") || q == "@private") =>
            {
                self.link(q, p);
                Kind::Write
            }
            Value::Path(q) if q.starts_with("$p") => {
                self.link(p, q);
                Kind::Write
            }

            _ => Kind::Write,
        };
        self.access(p, kind, line)
    }
    fn read(&mut self, v: &Value, line: usize) {
        if let Some(p) = v.path() {
            self.access(p, Kind::Read, line)
        }
    }
    fn assign(&mut self, (i, lhs): Target<'a>, v: Value<'a>) {
        let token = self.at(i);
        let line = token.line;
        if !matches!(self.at(i + 1).s, "." | "[" | ":") && token.s != "(" {
            if let Some(slot) = self.local(token.s) {
                if slot >= self.base {
                    self.locals[slot].1 = v;
                } else {
                    // Other closures capture the local, not the field it
                    // originally came from. Keep both potential bindings.
                    if let Some(q) = v.path().filter(|p| p.starts_with("$p")) {
                        let cell = format!("$v{i}");
                        if let Some(p) = lhs.path() {
                            self.link(&cell, p);
                        }
                        self.link(&cell, q);
                        self.locals[slot].1 = Value::Path(cell);
                    }
                    self.locals.push((token.s, v));
                }
                return;
            }
            self.file.globals.assigned.insert(token.s);
        }
        match lhs {
            Value::Path(p) | Value::Namespace(p) => self.write(&p, &v, line),
            Value::Dynamic(p) if !matches!(v, Value::Function(_)) => self.access(&p, Kind::Element, line),
            _ => (),
        }
    }

    fn scoped(&mut self) -> Result<()> {
        let n = self.locals.len();
        self.block()?;
        self.locals.truncate(n);
        Ok(())
    }
    fn block(&mut self) -> Result<()> {
        loop {
            let n = self.locals.len();
            match self.peek() {
                "" | "end" | "until" | "elseif" | "else" => return Ok(()),
                ";" | "break" => self.i += 1,
                "if" => {
                    self.i += 1;
                    loop {
                        self.expr(0)?;
                        self.expect("then")?;
                        self.scoped()?;
                        if !self.take("elseif") {
                            break;
                        }
                    }
                    if self.take("else") {
                        self.scoped()?
                    }
                    self.expect("end")?;
                }
                "while" | "do" => {
                    if self.take("while") {
                        self.expr(0)?;
                    }
                    self.expect("do")?;
                    self.scoped()?;
                    self.expect("end")?;
                }
                "repeat" => {
                    self.i += 1;
                    self.block()?;
                    self.expect("until")?;
                    self.expr(0)?;
                    self.locals.truncate(n);
                }
                "for" => {
                    self.i += 1;
                    let names = self.names()?;
                    if !self.take("=") {
                        self.expect("in")?
                    }
                    self.list()?;
                    self.expect("do")?;
                    for t in names {
                        self.declare(t, Value::Unknown)
                    }
                    self.block()?;
                    self.locals.truncate(n);
                    self.expect("end")?;
                }
                "return" => {
                    self.i += 1;
                    if !matches!(self.peek(), "" | "end" | "until" | "else" | "elseif" | ";") {
                        self.list()?;
                    }
                }
                "local" => {
                    self.i += 1;
                    if self.take("function") {
                        let t = self.next()?;
                        self.declare(t, Value::Function(self.i));
                        self.function(None)?;
                    } else {
                        let names = self.names()?;
                        let values = if self.take("=") { self.list()? } else { vec![] };
                        let mut values = values.into_iter();
                        for (idx, t) in names.into_iter().enumerate() {
                            let v = values
                                .next()
                                .unwrap_or_else(|| Value::Path(format!("$v{}:{idx}", self.i)));
                            self.declare(t, v);
                        }
                    }
                }
                "function" => {
                    self.i += 1;
                    let i = self.i;
                    let mut lhs = self.name(true)?;
                    let mut receiver = None;
                    while matches!(self.peek(), "." | ":") {
                        self.read(&lhs, self.at(i).line);
                        if self.next()?.s == ":" {
                            receiver = Some(lhs.clone())
                        }
                        lhs = lhs.field(self.next()?.s);
                    }
                    let v = self.function(receiver)?;
                    self.assign((i, lhs), v);
                }
                _ => {
                    let mut vars = vec![];
                    loop {
                        let i = self.i;
                        let v = self.prefix(true)?;
                        vars.push((i, v));
                        if !self.take(",") {
                            break;
                        }
                    }
                    if self.take("=") {
                        let mut values = self.list()?.into_iter();
                        for lhs in vars {
                            self.assign(lhs, values.next().unwrap_or_default());
                        }
                    }
                }
            }
        }
    }
    fn names(&mut self) -> Result<Vec<Token<'a>>> {
        let mut out = vec![self.next()?];
        while self.take(",") {
            out.push(self.next()?);
        }
        Ok(out)
    }
    fn list(&mut self) -> Result<Vec<Value<'a>>> {
        let mut out = vec![self.expr(0)?];
        while self.take(",") {
            out.push(self.expr(0)?);
        }
        if matches!(out.last(), Some(Value::Varargs)) {
            out.push(Value::Path("@private".into()));
        }
        Ok(out)
    }
    fn function(&mut self, receiver: Option<Value<'a>>) -> Result<Value<'a>> {
        let id = self.i;
        self.expect("(")?;
        let base = self.base;
        self.base = self.locals.len();
        self.depth += 1;
        if let Some(v) = receiver {
            self.locals.push(("self", v));
        }
        if !self.take(")") {
            for (idx, t) in self.names()?.into_iter().enumerate() {
                if t.s != "..." {
                    self.declare(t, Value::Path(format!("$p{id}:{idx}")));
                }
            }
            self.expect(")")?;
        }
        self.block()?;
        self.expect("end")?;
        self.locals.truncate(self.base);
        self.base = base;
        self.depth -= 1;
        Ok(Value::Function(id))
    }
    fn table(&mut self) -> Result<Value<'a>> {
        let p = format!("$t{}", self.i);
        self.expect("{")?;
        while !self.take("}") {
            let t = self.at(self.i);
            let name = if self.take("[") {
                let k = self.expr(0)?;
                self.expect("]")?;
                self.expect("=")?;
                if let Value::Literal(k) = k { Some(key(k)) } else { None }
            } else if self.at(self.i + 1).s == "=" {
                self.i += 2;
                Some(t.s.to_owned())
            } else {
                None
            };
            let value = self.expr(0)?;
            if let Some(k) = name {
                self.write(&format!("{p}.{k}"), &value, t.line);
            }
            if !(self.take(",") || self.take(";")) {
                self.expect("}")?;
                break;
            }
        }
        Ok(Value::Path(p))
    }
    fn expr(&mut self, min: u8) -> Result<Value<'a>> {
        let t = self.at(self.i);
        let mut v = match t.s {
            "function" => {
                self.i += 1;
                self.function(None)?
            }
            "{" => self.table()?,
            "-" | "not" | "#" => {
                self.i += 1;
                self.expr(7)?;
                Value::Unknown
            }
            "..." if self.depth == 0 => {
                self.i += 1;
                Value::Varargs
            }
            _ if t.literal().is_some() => {
                self.i += 1;
                Value::Literal(t)
            }
            "nil" | "true" | "false" | "..." => {
                self.i += 1;
                Value::Unknown
            }
            s if s.starts_with(|c: char| c.is_ascii_digit() || c == '.') => {
                self.i += 1;
                Value::Unknown
            }
            _ => {
                let v = self.prefix(false)?;
                self.read(&v, t.line);
                v
            }
        };
        loop {
            let op = self.peek();
            let prec = match op {
                "or" => 1,
                "and" => 2,
                "==" | "~=" | "<" | ">" | "<=" | ">=" => 3,
                ".." => 4,
                "+" | "-" => 5,
                "*" | "/" | "%" => 6,
                "^" => 8,
                _ => break,
            };
            if prec <= min {
                break;
            }
            self.i += 1;
            let rhs = self.expr(if matches!(op, ".." | "^") { prec - 1 } else { prec })?;
            if let ("or", Some(p), Some(q)) = (op, v.path(), rhs.path()) {
                if q.starts_with("$t") {
                    self.link(q, p);
                    v = Value::Namespace(p.into());
                    continue;
                }
            }
            v = Value::Unknown;
        }
        Ok(v)
    }

    fn name(&mut self, statement: bool) -> Result<Value<'a>> {
        let i = self.i;
        let t = self.next()?;
        if let Some(slot) = self.local(t.s) {
            return Ok(self.locals[slot].1.clone());
        }
        let prev = self.at(i.wrapping_sub(1)).s;
        if !(statement && matches!(self.peek(), "=" | ",") || prev == "function" && self.peek() == "(") {
            let guard = matches!(self.peek(), "and" | "then" | "or") || matches!(prev, "not" | "if");
            self.file.globals.reads.push((t.s, t.line, guard));
        }
        if t.s.starts_with("SLASH_") {
            self.file.globals.assigned.insert(t.s);
        }
        Ok(Value::Path(t.s.into()))
    }
    fn prefix(&mut self, statement: bool) -> Result<Value<'a>> {
        let line = self.at(self.i).line;
        let mut v = if self.take("(") {
            let v = self.expr(0)?;
            self.expect(")")?;
            if matches!(v, Value::Varargs) { Value::Unknown } else { v }
        } else {
            self.name(statement)?
        };
        loop {
            if self.take(".") || self.take(":") {
                self.read(&v, line);
                v = v.field(self.next()?.s);
            } else if self.take("[") {
                self.read(&v, line);
                let k = self.expr(0)?;
                self.expect("]")?;
                v = if let Value::Literal(k) = k {
                    if v.path() == Some("_G") && matches!(self.peek(), "=" | ",") && statement {
                        self.file.globals.assigned.insert(k.literal().unwrap());
                    }
                    v.field(&key(k))
                } else {
                    self.file.dynamic += 1;
                    match v {
                        Value::Path(p) | Value::Namespace(p) => Value::Dynamic(p),
                        _ => v,
                    }
                };
            } else if matches!(self.peek(), "(" | "{") || self.at(self.i).literal().is_some() {
                self.read(&v, line);
                let args = if self.take("(") {
                    if self.take(")") {
                        vec![]
                    } else {
                        let a = self.list()?;
                        self.expect(")")?;
                        a
                    }
                } else if self.peek() == "{" {
                    vec![self.table()?]
                } else {
                    vec![Value::Literal(self.next()?)]
                };
                v = self.call(v, &args, line);
            } else {
                break;
            }
        }
        Ok(v)
    }
    fn call(&mut self, v: Value<'a>, args: &[Value<'a>], line: usize) -> Value<'a> {
        let Some(name) = v.path() else { return Value::Unknown };
        let first = args.first().and_then(Value::path);
        match (name, args) {
            ("WC.Kept", [Value::Literal(k), ..]) => return Value::Path(format!("Kept:{}", key(*k))),
            ("WC.Nav.New", _) => return Value::Path(format!("$t{}", self.i)),
            ("WC.Perf.Wrap", _) => return Value::Function(self.i),
            ("CreateFrame", [_, Value::Literal(k), ..]) => {
                self.file.globals.assigned.insert(k.literal().unwrap());
                let frame = key(*k);
                self.access(&frame, Kind::Write, line);
                return Value::Path(frame);
            }
            ("setmetatable", [table, ..]) => return table.clone(),
            ("rawget" | "rawset", [table, Value::Literal(k), ..]) => {
                let field = table.field(&key(*k));
                if name == "rawget" {
                    self.read(&field, line);
                    return field;
                }
                if let (Some(p), Some(v)) = (field.path(), args.get(2)) {
                    self.write(p, v, line);
                }
                return table.clone();
            }
            ("rawset" | "rawget", _) => {
                self.file.dynamic += 1;
                if let Some(p) = first.filter(|_| name == "rawset") {
                    self.access(p, Kind::Element, line);
                }
            }
            ("wipe" | "table.wipe" | "table.insert" | "table.remove" | "table.sort" | "table.setn", _) => {
                if let Some(p) = first {
                    self.access(p, Kind::Mutate, line)
                }
            }
            _ if name.ends_with(".bind") => {
                let arguments = args
                    .iter()
                    .enumerate()
                    .filter(|(_, v)| !matches!(v, Value::Function(_) | Value::Literal(_)))
                    .map(|(i, v)| (i, v.path().map(String::from)))
                    .collect();
                self.file.calls.push(BindCall {
                    name: name.into(),
                    arguments,
                });
            }
            _ => (),
        }
        Value::Unknown
    }
}
