use crate::{
    graph::{Graph, Set, closure, cycles, join},
    lexer::{Code, lex},
    source,
};
use anyhow::{Context, Result};
use rayon::prelude::*;
use std::{
    collections::BTreeMap,
    fs::File,
    io::Read,
    path::{Path, PathBuf},
};

#[derive(Default)]
pub struct Addon {
    pub deps: Set,
    optional: Set,
    saves: Set,
    pub files: Vec<(String, String)>,
    omitted_generated: bool,
    loads: Set,
    pub sends: Set,
    pub listens: Set,
    pub provides: Set,
    pub uses: Set,
    /// Globals named in strings: frames CreateFrame names and `_G["X"] =` (its code text has no strings).
    defines: Set,
    /// `_G["X"]` reads, as "file\tX".
    named_reads: Set,
}
#[derive(Default)]
pub struct Addons {
    pub parts: BTreeMap<String, Addon>,
    pub graph: Graph,
}

impl Addon {
    pub fn handwritten<'a>(&'a self, name: &'a str) -> impl Iterator<Item = (&'a str, PathBuf)> {
        self.files
            .iter()
            .filter(move |(rel, _)| !generated(name, rel))
            .map(move |(rel, _)| (rel.as_str(), Path::new("addon").join(name).join(rel)))
    }
}
pub fn generated_pack(name: &str) -> bool {
    name.starts_with("Compendium_")
        || name == "WowCompanion_Items"
        || name.starts_with("WowCompanion_Walk")
        || re!(r"^WowCompanion_S[0-9]+$").is_match(name)
}

pub fn generated(name: &str, rel: &str) -> bool {
    generated_pack(name)
        || matches!(
            (name, rel),
            ("Harvest_Checklist", "Encounters.lua")
                | ("WowCompanion_Compendium", "MapOverlays.lua")
                | ("WowCompanion_Agent", "Modules.lua")
                | ("WowCompanion_Travel", "TravelData.lua")
                | ("WowCompanion_Market", "Sales.lua")
                | ("WowCompanion_Mailbox", "Mail.lua")
                | ("WowCompanion_Link", "Build.lua")
        )
}

fn pack(name: &str, rel: &str) -> bool {
    name.starts_with("WowCompanion_Walk") && matches!(rel, "Map.lua" | "Tiles.lua")
        || name.starts_with("Compendium_") && (rel == "Data.lua" || rel.starts_with("Data_"))
        || name == "WowCompanion_Items" && matches!(rel, "Data.lua" | "Availability.lua")
}

// Dependency references in generated packs live in the first five 1024-character reads.
fn header(raw: &str) -> String {
    let mut s = raw;
    let mut head = String::new();
    for _ in 0..5 {
        if s.is_empty() {
            break;
        }
        let n = s
            .chars()
            .take(1024)
            .take_while(|&c| c != '\n')
            .map(char::len_utf8)
            .sum::<usize>();
        let len = n + usize::from(s.as_bytes().get(n) == Some(&b'\n') && s[..n].chars().count() < 1024);
        let line = &s[..len];
        s = &s[len..];
        if line.chars().count() >= 256 {
            if let Some(m) = re!(r#"=\s*(?:"|\[=+\[)"#).find(line) {
                head.push_str(&line[..m.start()]);
                head.push_str("= \"\"\n");
                continue;
            }
        }
        head.push_str(line);
    }
    head
}

fn boot_value(value: &str) -> Option<String> {
    if !value.contains('[') {
        return (!value.is_empty()).then(|| value.to_owned());
    }
    let value = value.replace("[Family]", "Mainline").replace("[Game]", "Camelot");
    let tags = re!(r"\[([A-Za-z]+)\s+([^\]]+)\]");
    for m in tags.captures_iter(&value) {
        let applies = m[2]
            .split([',', ' ', '\t'])
            .any(|s| matches!(s.to_ascii_lowercase().as_str(), "camelot" | "mainline"));
        match m[1].to_ascii_lowercase().as_str() {
            "allowloadgametype" if !applies => return None,
            "excludeloadgametype" if applies => return None,
            _ => {}
        }
    }
    let s = tags.replace_all(&value, "").trim().to_owned();
    (!s.is_empty()).then_some(s)
}

fn csv(s: &str) -> Set {
    s.split(',')
        .map(str::trim)
        .filter(|v| !v.is_empty())
        .map(String::from)
        .collect()
}

pub type Sources = BTreeMap<PathBuf, String>;

pub struct Inventory {
    pub tocs: Sources,
    pub lua: std::collections::BTreeSet<PathBuf>,
}

pub fn tracked() -> Result<Option<Set>> {
    let dir = source::git_dir()?;
    if !dir.is_dir() {
        return Ok(None);
    }
    let index = std::env::var_os("GIT_INDEX_FILE")
        .map(PathBuf::from)
        .unwrap_or_else(|| dir.join("index"));
    // ls-files --cached depends on the index, never the working file timestamps.
    let fingerprint = || Some(*blake3::keyed_hash(&crate::memo::binary()?, &std::fs::read(&index).ok()?).as_bytes());
    let key = fingerprint();
    if let Some(paths) = key.and_then(|k| crate::memo::load("tracked", &k)) {
        return Ok(Some(paths));
    }
    let files = source::git(&["ls-files", "--cached", "-z", "--", "addon"])?;
    let paths = files.split_terminator('\0').map(String::from).collect();
    if let Some(key) = key.filter(|k| Some(*k) == fingerprint()) {
        crate::memo::save("tracked", &key, &paths);
    }
    Ok(Some(paths))
}

pub fn inventory() -> Result<Inventory> {
    let paths = source::files("addon", "")?;
    let tocs = paths
        .par_iter()
        .filter(|p| p.extension().is_some_and(|e| e == "toc") && p.components().count() == 3)
        .map(|p| Ok((p.clone(), source::read(p)?)))
        .collect::<Result<_>>()?;
    let lua = paths
        .into_iter()
        .filter(|p| p.extension().is_some_and(|e| e == "lua"))
        .collect();
    Ok(Inventory { tocs, lua })
}

pub fn manifests(inventory: &Inventory, tracked: Option<&Set>, check: bool) -> Result<Addons> {
    let mut result = Addons::default();
    let mut required = Graph::new();
    let mut companion = Set::new();
    let mut by_name = BTreeMap::new();
    for (path, text) in &inventory.tocs {
        let name = path
            .parent()
            .unwrap()
            .file_name()
            .unwrap()
            .to_string_lossy()
            .into_owned();
        let stem = path.file_stem().unwrap().to_string_lossy();
        if let Some(rank) = ["", "_Vanilla", "_Classic", "_Mainline"]
            .iter()
            .position(|s| stem == format!("{name}{s}"))
        {
            let entry = by_name.entry(name).or_insert((rank, path, text));
            if rank < entry.0 {
                *entry = (rank, path, text);
            }
        }
    }
    for (name, (rank, path, text)) in by_name {
        let mut fields = BTreeMap::new();
        let mut listed = Vec::new();
        let mut group = String::new();
        let deps = required.entry(name.clone()).or_default();
        for line in text.trim_start_matches('\u{feff}').lines().map(str::trim) {
            if let Some(field) = line.strip_prefix("##") {
                let (key, value) = field.split_once(':').unwrap_or((field, ""));
                let (key, value) = (key.trim(), value.trim());
                if matches!(
                    key,
                    "Dependencies" | "RequiredDeps" | "SavedVariables" | "SavedVariablesPerCharacter" | "OptionalDeps"
                ) {
                    fields.insert(key, csv(value));
                }
                if !matches!(
                    key,
                    "Group" | "Dependencies" | "RequiredDeps" | "Deps" | "Dep"
                ) {
                    continue;
                }
                if let Some(v) = boot_value(value) {
                    match key {
                        "Group" => group = v,
                        "Dependencies" | "RequiredDeps" | "Deps" | "Dep" => deps.extend(csv(&v)),
                        _ => {}
                    }
                }
            } else if !line.starts_with('#') && line.ends_with(".lua") {
                listed.push(line.replace('\\', "/"));
            }
        }
        if group == "WowCompanion" {
            companion.insert(name.clone());
        }
        if rank != 0 || tracked.is_some_and(|t| !t.contains(&source::slash(path))) {
            continue;
        }
        let take = |key: &str| fields.get(key).cloned().unwrap_or_default();
        let mut a = Addon {
            deps: &take("Dependencies") | &take("RequiredDeps"),
            optional: take("OptionalDeps"),
            saves: &take("SavedVariables") | &take("SavedVariablesPerCharacter"),
            ..Default::default()
        };
        for rel in listed {
            let p = path.parent().unwrap().join(&rel);
            if tracked.is_some_and(|t| !t.contains(&source::slash(&p))) || !inventory.lua.contains(&p) {
                if generated(&name, &rel) {
                    a.omitted_generated = true;
                }
                continue;
            }
            a.files.push((rel, String::new()));
        }
        result.parts.insert(name, a);
    }
    for root in companion.clone() {
        companion.extend(closure(&required, &root));
    }
    for name in &companion {
        anyhow::ensure!(check || required.contains_key(name), "missing required addon {name}");
    }
    let names: Set = result.parts.keys().cloned().collect();
    result.graph = result
        .parts
        .iter()
        .map(|(name, a)| (name.clone(), &(&a.deps | &a.optional) & &names))
        .collect();
    Ok(result)
}

pub type Parsed<'a> = BTreeMap<&'a PathBuf, Code<'a>>;

pub fn scan(result: &mut Addons, raw: &Sources, parsed: &Parsed, check: bool) -> Result<()> {
    result.parts.par_iter_mut().try_for_each(|(name, a)| -> Result<_> {
        let calls: Vec<_> = a
            .files
            .par_iter_mut()
            .map(|(rel, code)| scan_file(name, rel, code, raw, parsed, check))
            .collect::<Result<_>>()?;
        for (method, value) in calls.into_iter().flatten() {
            let set = match method.as_str() {
                "WC.Send" | "g.send" => &mut a.sends,
                ":On" => &mut a.listens,
                "WC.Provide" => &mut a.provides,
                "WC.Use" | "WC.Has" => &mut a.uses,
                "frame" | "_G=" => &mut a.defines,
                "_G" => &mut a.named_reads,
                _ => &mut a.loads,
            };
            set.insert(value);
        }
        Ok(())
    })?;
    Ok(())
}

fn scan_file(
    name: &str,
    rel: &str,
    code: &mut String,
    raw: &Sources,
    parsed: &Parsed,
    check: bool,
) -> Result<Vec<(String, String)>> {
    let data = pack(name, rel);
    let mut found = Vec::new();
    if data && !check {
        return Ok(found);
    }
    let path = Path::new("addon").join(name).join(rel);
    let owned;
    let text = if let Some(s) = raw.get(&path) {
        s
    } else {
        owned = if data {
            let mut bytes = Vec::new();
            File::open(&path)
                .with_context(|| path.display().to_string())?
                .take(5 * 1024 * 4)
                .read_to_end(&mut bytes)?;
            source::normalize(String::from_utf8_lossy(&bytes).into_owned())
        } else {
            source::read(&path)?
        };
        &owned
    };
    if data {
        *code = lex(&header(text)).text;
        return Ok(found);
    }
    let local;
    let file = if let Some(c) = parsed.get(&path) {
        c
    } else {
        local = lex(text);
        &local
    };
    if check {
        code.clone_from(&file.text);
    }
    for (i, t) in file.tokens.iter().enumerate() {
        let Some(value) = t.literal() else { continue };
        let at = |n: usize| file.tokens.get(n).map_or("", |v| v.s);
        let global = re!(r"^[A-Za-z_]\w*$").is_match(value);
        if global && i >= 2 && at(i - 1) == "[" && at(i - 2) == "_G" && at(i + 1) == "]" {
            if at(i + 2) == "=" && at(i + 3) != "=" {
                found.push(("_G=".into(), value.to_owned()));
            } else {
                found.push(("_G".into(), format!("{rel}\t{value}")));
            }
            continue;
        }
        if global && i >= 4 && at(i - 1) == "," && at(i - 3) == "(" && at(i - 4) == "CreateFrame" {
            found.push(("frame".into(), value.to_owned()));
            continue;
        }
        if i < 2 || at(i - 1) != "(" {
            continue;
        }
        let method = match at(i - 2) {
            name @ ("IsAddOnLoaded" | "LoadAddOn") if at(i + 1) == ")" => name.to_owned(),
            "On" if i >= 3 && at(i - 3) == ":" => ":On".into(),
            name if i >= 4
                && at(i - 3) == "."
                && matches!(
                    (at(i - 4), name),
                    ("g", "send") | ("WC", "Send" | "Provide" | "Use" | "Has")
                ) =>
            {
                format!("{}.{name}", at(i - 4))
            }
            _ => continue,
        };
        found.push((method, value.to_owned()));
    }
    Ok(found)
}

fn locals(text: &str) -> Set {
    let mut set = Set::new();
    for pattern in [
        re!(r"\blocal\s+(?:function\s+([A-Za-z_]\w*)|([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*))"),
        re!(r"\bfunction\b[^(]*\(([^)]*)\)"),
        re!(r"\bfor\s+([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s+(?:in|=)"),
    ] {
        for m in pattern.captures_iter(text) {
            set.extend(csv(m.get(1).or_else(|| m.get(2)).unwrap().as_str()));
        }
    }
    set.remove("...");
    set
}

fn external(word: &str) -> Option<&str> {
    Some(match word {
        "DungeonNavFrame" | "DungeonNavLocator" | "DungeonNavUrlBox" => "DungeonNav",
        "GearQuest" => "GearQuestForever",
        "Polestar" | "DungeonNav" | "GearQuestForever" | "Questie" | "QuestieTrace" | "TomTom" | "Auctionator"
        | "LayerSwap" => word,
        _ => return None,
    })
}

impl Addons {
    pub fn violations(&self) -> Set {
        let mut names = Graph::new();
        let mut subs = Graph::new();
        let files: Vec<_> = self
            .parts
            .par_iter()
            .flat_map_iter(|(name, a)| {
                a.files
                    .iter()
                    .map(move |(rel, text)| (name, rel.as_str(), text.as_str(), locals(text)))
            })
            .collect();
        for (name, a) in &self.parts {
            for save in a.saves.iter().chain(&a.defines) {
                names.entry(save.clone()).or_default().insert(name.clone());
            }
        }
        for &(name, _, text, ref mine) in &files {
            for m in re!(r"(?m)^(?:function\s+([A-Za-z_]\w*)\s*\(|([A-Za-z_]\w*)\s*=)").captures_iter(text) {
                if m.get(2).is_some() && text[m.get(0).unwrap().end()..].starts_with('=') {
                    continue;
                }
                let word = m.get(1).or_else(|| m.get(2)).unwrap().as_str();
                if !mine.contains(word) {
                    names.entry(word.into()).or_default().insert(name.clone());
                }
            }
            // A global made through _G is a global as much as `X =`.
            for m in re!(r"\b_G\s*\.\s*([A-Za-z_]\w*)\s*=").captures_iter(text) {
                if !text[m.get(0).unwrap().end()..].starts_with('=') {
                    names.entry(m[1].into()).or_default().insert(name.clone());
                }
            }
            for m in re!(r"(?:\bfunction\s+WC\.([A-Za-z_]\w*)\s*\(|\bWC\.([A-Za-z_]\w*)\s*=)").captures_iter(text) {
                if m.get(2).is_some() && text[m.get(0).unwrap().end()..].starts_with('=') {
                    continue;
                }
                let word = m.get(1).or_else(|| m.get(2)).unwrap().as_str();
                subs.entry(word.into()).or_default().insert(name.clone());
            }
        }
        names.insert("WC".into(), Set::from(["WowCompanion".into()]));
        let mut out = Set::new();
        let mut used = Graph::new();
        let mut decl = Graph::new();
        for (name, a) in &self.parts {
            let mut declared = &a.deps | &a.optional;
            let uses = used.entry(name.clone()).or_default();
            if let Some(m) = re!(r"^(WowCompanion_Walk\d+)_\d+$").captures(name) {
                if a.deps.contains(&m[1]) && self.parts.contains_key(&m[1]) {
                    uses.insert(m[1].into());
                    declared.extend(self.parts[&m[1]].deps.clone());
                }
            }
            for target in &a.loads {
                if target == name {
                    continue;
                }
                if self.parts.contains_key(target) {
                    uses.insert(target.clone());
                } else if external(target) != Some(target) {
                    continue;
                }
                if !declared.contains(target) {
                    out.insert(format!("undeclared {name} -> {target} (IsAddOnLoaded/LoadAddOn)"));
                }
            }
            decl.insert(name.clone(), declared);
        }
        // `_G["X"]` reads, read as the bare word X in the file that names it
        let mut named = BTreeMap::<(&String, &str), String>::new();
        for (name, a) in &self.parts {
            for read in &a.named_reads {
                let (rel, word) = read.split_once('\t').unwrap();
                named.entry((name, rel)).or_default().push_str(&format!("{word}\n"));
            }
        }
        let files: Vec<_> = files
            .into_iter()
            .chain(named.iter().map(|((name, rel), text)| (*name, *rel, text.as_str(), Set::new())))
            .collect();
        let reads: Vec<_> = files
            .into_par_iter()
            .map(|(name, rel, text, mine)| {
                let mut errors = Set::new();
                let mut uses = Set::new();
                let mut seen = std::collections::HashSet::new();
                let declared = &decl[name];
                for m in re!(r"\b[A-Za-z_][A-Za-z0-9_]*\b").find_iter(text) {
                    let w = m.as_str();
                    let prefix = &text[..m.start()];
                    let after = |head: &str| {
                        prefix
                            .trim_end()
                            .strip_suffix('.')
                            .map(str::trim_end)
                            .and_then(|s| s.strip_suffix(head))
                            .is_some_and(|s| !s.chars().next_back().is_some_and(crate::word))
                    };
                    let sub = after("WC");
                    if !sub {
                        let rest = text[m.end()..].trim_start();
                        if !after("_G") && (prefix.trim_end().ends_with(['.', ':']) || mine.contains(w))
                            || rest.starts_with('=') && !rest.starts_with("==")
                            || matches!(
                                w,
                                "_G" | "self"
                                    | "true"
                                    | "false"
                                    | "nil"
                                    | "and"
                                    | "or"
                                    | "not"
                                    | "end"
                                    | "then"
                                    | "do"
                                    | "if"
                                    | "else"
                                    | "elseif"
                                    | "for"
                                    | "while"
                                    | "repeat"
                                    | "until"
                                    | "function"
                                    | "local"
                                    | "return"
                                    | "break"
                                    | "in"
                            )
                        {
                            continue;
                        }
                        if let Some(owner) = external(w) {
                            if !declared.contains(owner) {
                                errors.insert(format!("undeclared {name} -> {owner} ({w})"));
                            }
                            continue;
                        }
                    }
                    let Some(own) = (if sub { &subs } else { &names }).get(w) else {
                        continue;
                    };
                    if own.contains(name) || !seen.insert((sub, w)) {
                        continue;
                    }
                    uses.extend(own.iter().cloned());
                    if !sub
                        && own
                            .iter()
                            .any(|o| self.parts.get(o).is_some_and(|owner| owner.saves.contains(w)))
                    {
                        errors.insert(format!("save {name}/{rel} -> {} ({w})", join(own, "/")));
                    }
                    if own.is_disjoint(declared) {
                        errors.insert(format!(
                            "undeclared {name} -> {} ({}{w})",
                            join(own, "/"),
                            if sub { "WC." } else { "" }
                        ));
                    }
                }
                (name, uses, errors)
            })
            .collect();
        for (name, uses, errors) in reads {
            used.get_mut(name).unwrap().extend(uses);
            out.extend(errors);
        }
        for (name, deps) in &self.graph {
            let addon = &self.parts[name];
            if addon.files.is_empty() && addon.omitted_generated {
                continue;
            }
            for dep in deps.difference(&used[name]) {
                out.insert(format!("unused {name} -> {dep}"));
            }
        }
        out.extend(cycles(&self.graph).into_iter().map(|c| format!("cycle addons {c}")));
        out
    }
    pub fn bus(&self) {
        println!("== bus (cross-addon WC.Send -> :On)");
        let mut bus = Graph::new();
        let messages: Set = self.parts.values().flat_map(|a| a.sends.iter().cloned()).collect();
        for msg in messages {
            for (s, _) in self.parts.iter().filter(|(_, a)| a.sends.contains(&msg)) {
                for (l, _) in self.parts.iter().filter(|(l, a)| s != *l && a.listens.contains(&msg)) {
                    bus.entry(s.clone()).or_default().insert(l.clone());
                    let tag = if closure(&self.graph, s).contains(l) {
                        "  [REVERSE (sender depends on listener)]"
                    } else if !closure(&self.graph, l).contains(s) {
                        "  [UNDECLARED (neither depends on the other)]"
                    } else {
                        ""
                    };
                    println!("  {msg}: {s} -> {l}{tag}");
                }
            }
        }
        for c in cycles(&bus) {
            println!("  CYCLE: {c}");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_globals_ignore_local_bindings() {
        for expr in ["_G.WCTalkKey", "_G['WCTalkKey']"] {
            let mut addons = Addons::default();
            let mut raw = Sources::new();
            for (name, lua) in [
                ("A", "CreateFrame('Button', 'WCTalkKey')".to_owned()),
                ("B", format!("local WCTalkKey = {expr}")),
            ] {
                raw.insert(Path::new("addon").join(name).join("Main.lua"), lua);
                addons.parts.entry(name.into()).or_default().files.push(("Main.lua".into(), String::new()));
            }
            scan(&mut addons, &raw, &Parsed::new(), true).unwrap();
            assert_eq!(addons.violations(), Set::from(["undeclared B -> A (WCTalkKey)".into()]));
        }
    }

    #[test]
    fn reads_are_checked_against_owners_and_declared_edges() {
        let mut parts = Addons::default();
        parts.parts.insert("WowCompanion".into(), Addon::default());
        parts.parts.insert(
            "Owner".into(),
            Addon {
                saves: Set::from(["Secret".into()]),
                files: vec![("Defs.lua".into(), "Api = {}\nWC.Other = {}\n_G.OwnerGlobal = 1".into())],
                defines: Set::from(["OwnerFrame".into()]),
                ..Default::default()
            },
        );
        parts.parts.insert("Other".into(), Addon::default());
        parts.parts.insert(
            "Reader".into(),
            Addon {
                optional: Set::from(["Other".into()]),
                loads: Set::from(["LayerSwap".into()]),
                files: vec![(
                    "Read.lua".into(),
                    "local Api=1\nlocal x=Secret\nWC.Other.run()\nGearQuest.show()\nlocal f=_G.OwnerFrame".into(),
                )],
                named_reads: Set::from(["Read.lua\tOwnerGlobal".into()]),
                ..Default::default()
            },
        );
        parts.graph.insert("Reader".into(), Set::from(["Other".into()]));
        assert_eq!(
            parts.violations(),
            [
                "undeclared Owner -> WowCompanion (WC)",
                "undeclared Reader -> WowCompanion (WC)",
                "save Reader/Read.lua -> Owner (Secret)",
                "undeclared Reader -> Owner (Secret)",
                "undeclared Reader -> Owner (WC.Other)",
                "undeclared Reader -> Owner (OwnerFrame)",
                "undeclared Reader -> Owner (OwnerGlobal)",
                "undeclared Reader -> GearQuestForever (GearQuest)",
                "undeclared Reader -> LayerSwap (IsAddOnLoaded/LoadAddOn)",
                "unused Reader -> Other"
            ]
            .into_iter()
            .map(String::from)
            .collect()
        );
    }

    #[test]
    fn packs_and_game_types() {
        assert_eq!(
            header(&format!("d=\"{}\"\nb\nc\nd\ne\nf\n", "z".repeat(300))),
            "d= \"\"\nb\nc\nd\ne\n"
        );
        assert_eq!(boot_value("A [AllowLoadGameType Foo, Camelot]").as_deref(), Some("A"));
        assert_eq!(boot_value("A [ExcludeLoadGameType Mainline]"), None);
        assert!(pack("WowCompanion_Walk1_4", "Tiles.lua"));
        assert!(!pack("WowCompanion_Walk1_4", "Walk.lua"));
    }

    #[test]
    fn runtime_generated_only_addon_skips_unused_deps_without_weakening_mixed_addons() {
        let mut tocs = Sources::new();
        tocs.insert(
            PathBuf::from("addon/WowCompanion_Link/WowCompanion_Link.toc"),
            "Link.lua\n".into(),
        );
        tocs.insert(
            PathBuf::from("addon/WowCompanion_Mailbox/WowCompanion_Mailbox.toc"),
            "## Dependencies: WowCompanion_Link\nMail.lua\n".into(),
        );
        tocs.insert(
            PathBuf::from("addon/WowCompanion_Agent/WowCompanion_Agent.toc"),
            "## Dependencies: WowCompanion_Link\nCore.lua\nModules.lua\n".into(),
        );
        tocs.insert(
            PathBuf::from("addon/Empty/Empty.toc"),
            "## Dependencies: WowCompanion_Link\n".into(),
        );
        let tracked = Set::from([
            "addon/WowCompanion_Link/WowCompanion_Link.toc".into(),
            "addon/WowCompanion_Link/Link.lua".into(),
            "addon/WowCompanion_Mailbox/WowCompanion_Mailbox.toc".into(),
            "addon/WowCompanion_Agent/WowCompanion_Agent.toc".into(),
            "addon/WowCompanion_Agent/Core.lua".into(),
            "addon/Empty/Empty.toc".into(),
        ]);
        let lua = std::collections::BTreeSet::from([
            PathBuf::from("addon/WowCompanion_Link/Link.lua"),
            PathBuf::from("addon/WowCompanion_Agent/Core.lua"),
        ]);
        let mut addons = manifests(&Inventory { tocs, lua }, Some(&tracked), true).unwrap();
        let mut raw = Sources::new();
        raw.insert(PathBuf::from("addon/WowCompanion_Link/Link.lua"), "LinkApi = {}\n".into());
        raw.insert(PathBuf::from("addon/WowCompanion_Agent/Core.lua"), "local x = 1\n".into());
        scan(&mut addons, &raw, &Parsed::new(), true).unwrap();
        assert_eq!(
            addons.violations(),
            Set::from([
                "unused Empty -> WowCompanion_Link".into(),
                "unused WowCompanion_Agent -> WowCompanion_Link".into(),
            ])
        );
    }

    #[test]
    fn function_wc_exports_count_as_owned_submodules() {
        let mut parts = Addons::default();
        parts.parts.insert("WowCompanion".into(), Addon::default());
        parts.parts.insert(
            "Provider".into(),
            Addon {
                deps: Set::from(["WowCompanion".into()]),
                files: vec![("Tool.lua".into(), "function WC.Foo(x)\nreturn x\nend".into())],
                ..Default::default()
            },
        );
        parts.parts.insert(
            "Declared".into(),
            Addon {
                deps: Set::from(["WowCompanion".into(), "Provider".into()]),
                files: vec![("Use.lua".into(), "local y = WC.Foo(1)".into())],
                ..Default::default()
            },
        );
        parts.parts.insert(
            "Undeclared".into(),
            Addon {
                deps: Set::from(["WowCompanion".into()]),
                files: vec![("Miss.lua".into(), "local y = WC.Foo(2)".into())],
                ..Default::default()
            },
        );
        parts
            .graph
            .insert("Provider".into(), Set::from(["WowCompanion".into()]));
        parts.graph.insert(
            "Declared".into(),
            Set::from(["WowCompanion".into(), "Provider".into()]),
        );
        parts
            .graph
            .insert("Undeclared".into(), Set::from(["WowCompanion".into()]));
        assert_eq!(
            parts.violations(),
            Set::from(["undeclared Undeclared -> Provider (WC.Foo)".into()])
        );
    }
}
