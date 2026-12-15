//! Undefined names and guarded references from the Lua binding walk.
use std::collections::{HashMap, HashSet};

const BUILTINS: &str = "_G _VERSION assert collectgarbage error getfenv getmetatable ipairs load loadstring next pairs pcall print rawequal rawget rawset select setfenv setmetatable tonumber tostring type unpack xpcall coroutine math string table bit os debug newproxy gcinfo self arg UIParent WorldFrame Enum SlashCmdList Constants GlobalStrings ChatFrame1EditBox WowCompanion_DiskModules WowCompanionMarketDemand WowCompanion_Build";

#[derive(Default)]
pub struct Analysis<'a> {
    pub reads: Vec<(&'a str, usize, bool)>,
    pub assigned: HashSet<&'a str>,
    pub declared: HashMap<&'a str, usize>,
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

#[cfg(test)]
mod tests {
    #[test]
    fn names_and_scopes() {
        let a = crate::bindings::analyze(&crate::lexer::lex(
        "first()\nlocal function first(t) for a,b in rows do t:go(a,b) end end\nX={a=3,b=0xff}\nif Maybe then Maybe() end\nfunction X:bar(p) self.foo=p end",
    ).tokens).unwrap().globals;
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
}
