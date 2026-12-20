use crate::{
    bindings::{Analyses, Kind},
    graph::{Graph, Set, closure, cycles, join},
    lexer::{Code, lex},
    source,
};
use anyhow::Result;
use rayon::prelude::*;
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};

#[derive(Default)]
pub struct Addon {
    pub deps: Set,
    optional: Set,
    saves: Set,
    files: Vec<String>,
    omitted_generated: bool,
    loads: Set,
    pub sends: Set,
    pub listens: Set,
    pub provides: Set,
    pub uses: Set,
}
#[derive(Default)]
pub struct Addons {
    pub parts: BTreeMap<String, Addon>,
    pub graph: Graph,
}

impl Addon {
    pub fn paths<'a>(&'a self, name: &'a str) -> impl Iterator<Item = (&'a str, PathBuf)> {
        self.files
            .iter()
            .map(move |rel| (rel.as_str(), Path::new("addon").join(name).join(rel)))
    }

    pub fn handwritten<'a>(&'a self, name: &'a str) -> impl Iterator<Item = (&'a str, PathBuf)> {
        self.paths(name).filter(move |(rel, _)| !generated(name, rel))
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
    let fingerprint =
        || Some(*blake3::keyed_hash(&crate::memo::binary()?, &std::fs::read(&index).ok()?).as_bytes());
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
                    "Dependencies"
                        | "RequiredDeps"
                        | "SavedVariables"
                        | "SavedVariablesPerCharacter"
                        | "OptionalDeps"
                ) {
                    fields.insert(key, csv(value));
                }
                if !matches!(key, "Group" | "Dependencies" | "RequiredDeps" | "Deps" | "Dep") {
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
            a.files.push(rel);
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

pub fn scan(result: &mut Addons, parsed: &Parsed) -> Result<()> {
    result.parts.par_iter_mut().try_for_each(|(name, a)| -> Result<_> {
        let calls: Vec<_> = a
            .files
            .par_iter()
            .filter(|rel| !pack(name, rel))
            .map(|rel| scan_file(&Path::new("addon").join(name).join(rel), parsed))
            .collect::<Result<_>>()?;
        for (method, value) in calls.into_iter().flatten() {
            let set = match method.as_str() {
                "WC.Send" | "g.send" => &mut a.sends,
                ":On" => &mut a.listens,
                "WC.Provide" => &mut a.provides,
                "WC.Use" | "WC.Has" => &mut a.uses,
                _ => &mut a.loads,
            };
            set.insert(value);
        }
        Ok(())
    })?;
    Ok(())
}

fn scan_file(path: &PathBuf, parsed: &Parsed) -> Result<Vec<(String, String)>> {
    let mut found = Vec::new();
    let (text, local);
    let file = if let Some(c) = parsed.get(path) {
        c
    } else {
        text = source::read(path)?;
        local = lex(&text);
        &local
    };
    for (i, t) in file.tokens.iter().enumerate() {
        let Some(value) = t.literal() else { continue };
        let at = |n: usize| file.tokens.get(n).map_or("", |v| v.s);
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
    /// Generate the sandbox's private names from the same manifests as the dependency check.
    pub fn check_sandbox(&self, sources: &Sources) -> Result<()> {
        let path = Path::new("addon/WowCompanion_Agent/Sandbox.lua");
        let names: Set = self.parts.values().flat_map(|a| a.saves.iter().cloned()).collect();
        let mut block = String::from("local SAVED = {\n");
        for name in names {
            block.push_str(&format!("\t{name} = true,\n"));
        }
        block.push('}');
        anyhow::ensure!(
            sources.get(path).is_some_and(|s| s.replace("\r\n", "\n").contains(&block)),
            "Update {} with the block generated from the addon manifests:\n{block}",
            path.display()
        );
        Ok(())
    }

    pub fn violations(&self, parsed: &Analyses) -> Set {
        // Only globals and direct WC members cross addon boundaries.
        let mut names = Graph::new();
        let files: Vec<_> = self
            .parts
            .iter()
            .flat_map(|(name, addon)| {
                addon
                    .paths(name)
                    .map(move |(rel, path)| (name, rel, &parsed[&path].accesses))
            })
            .collect();
        for (name, a) in &self.parts {
            for save in &a.saves {
                names.entry(save.clone()).or_default().insert(name.clone());
            }
        }
        for &(name, _, accesses) in &files {
            for access in accesses {
                let path = &access.path;
                if matches!(access.kind, Kind::Write | Kind::Function | Kind::Namespace)
                    && !path.starts_with(['$', '@'])
                    && !path.strip_prefix("WC.").unwrap_or(path).contains('.')
                {
                    names.entry(path.clone()).or_default().insert(name.clone());
                }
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
        let reads: Vec<_> = files
            .into_par_iter()
            .map(|(name, rel, accesses)| {
                let mut errors = Set::new();
                let mut uses = Set::new();
                let mut seen = std::collections::HashSet::new();
                let declared = &decl[name];
                for access in accesses {
                    if access.kind != Kind::Read {
                        continue;
                    }
                    let w = access.path.as_str();
                    if let Some(owner) = external(w) {
                        if !declared.contains(owner) {
                            errors.insert(format!("undeclared {name} -> {owner} ({w})"));
                        }
                        continue;
                    }
                    let Some(own) = names.get(w) else { continue };
                    if own.contains(name) || !seen.insert(w) {
                        continue;
                    }
                    uses.extend(own.iter().cloned());
                    if own
                        .iter()
                        .any(|o| self.parts.get(o).is_some_and(|owner| owner.saves.contains(w)))
                    {
                        errors.insert(format!("save {name}/{rel} -> {} ({w})", join(own, "/")));
                    }
                    if own.is_disjoint(declared) {
                        errors.insert(format!("undeclared {name} -> {} ({w})", join(own, "/")));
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

    fn check(addons: &mut Addons, raw: &Sources) -> Set {
        let code = raw.iter().map(|(p, s)| (p, lex(s))).collect();
        scan(addons, &code).unwrap();
        addons.violations(&crate::lua::analyze(&code).unwrap())
    }

    #[test]
    fn explicit_globals_ignore_local_bindings() {
        for definition in [
            "CreateFrame(kind(), 'WCTalkKey')",
            "_G['WCTalkKey'] = 1",
            "_G.WCTalkKey = 1",
        ] {
            for expr in ["_G.WCTalkKey", "_G['WCTalkKey']"] {
                let mut addons = Addons::default();
                let mut raw = Sources::new();
                for (name, lua) in [("A", definition.to_owned()), ("B", format!("local WCTalkKey = {expr}"))] {
                    raw.insert(Path::new("addon").join(name).join("Main.lua"), lua);
                    addons
                        .parts
                        .entry(name.into())
                        .or_default()
                        .files
                        .push("Main.lua".into());
                }
                assert_eq!(
                    check(&mut addons, &raw),
                    Set::from(["undeclared B -> A (WCTalkKey)".into()])
                );
            }
        }
    }

    #[test]
    fn local_tables_and_dynamic_frame_names_do_not_publish_globals() {
        let mut addons = Addons::default();
        for name in ["Owner", "Reader"] {
            addons.parts.entry(name.into()).or_default().files.push("Main.lua".into());
        }
        let raw = Sources::from([
            ("addon/Owner/Main.lua".into(), "local _G = {}\n_G.X = 1\nCreateFrame('Frame', 'Prefix' .. suffix)".into()),
            ("addon/Reader/Main.lua".into(), "print(X, Prefix)".into()),
        ]);
        assert!(check(&mut addons, &raw).is_empty());
    }

    #[test]
    fn reads_are_checked_against_owners_and_declared_edges() {
        let mut parts = Addons::default();
        parts.parts.insert("WowCompanion".into(), Addon::default());
        parts.parts.insert(
            "Owner".into(),
            Addon {
                saves: Set::from(["Secret".into()]),
                files: vec!["Defs.lua".into()],
                ..Default::default()
            },
        );
        parts.parts.insert("Other".into(), Addon::default());
        parts.parts.insert(
            "Reader".into(),
            Addon {
                optional: Set::from(["Other".into()]),
                loads: Set::from(["LayerSwap".into()]),
                files: vec!["Read.lua".into()],
                ..Default::default()
            },
        );
        parts.graph.insert("Reader".into(), Set::from(["Other".into()]));
        let raw = Sources::from([
            ("addon/Owner/Defs.lua".into(), "Api = {}\nWC.Other = {}\n_G.OwnerGlobal = 1\nCreateFrame('Button', 'OwnerFrame')".into()),
            ("addon/Reader/Read.lua".into(), "local Api=1\nlocal x=Secret\nWC.Other.run()\nGearQuest.show()\nlocal f=_G.OwnerFrame\nlocal g=_G['OwnerGlobal']".into()),
        ]);
        assert_eq!(
            check(&mut parts, &raw),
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
        raw.insert(
            PathBuf::from("addon/WowCompanion_Link/Link.lua"),
            "LinkApi = {}\n".into(),
        );
        raw.insert(
            PathBuf::from("addon/WowCompanion_Agent/Core.lua"),
            "local x = 1\n".into(),
        );
        assert_eq!(
            check(&mut addons, &raw),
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
                files: vec!["Tool.lua".into()],
                ..Default::default()
            },
        );
        parts.parts.insert(
            "Declared".into(),
            Addon {
                deps: Set::from(["WowCompanion".into(), "Provider".into()]),
                files: vec!["Use.lua".into()],
                ..Default::default()
            },
        );
        parts.parts.insert(
            "Undeclared".into(),
            Addon {
                deps: Set::from(["WowCompanion".into()]),
                files: vec!["Miss.lua".into()],
                ..Default::default()
            },
        );
        parts
            .graph
            .insert("Provider".into(), Set::from(["WowCompanion".into()]));
        parts
            .graph
            .insert("Declared".into(), Set::from(["WowCompanion".into(), "Provider".into()]));
        parts
            .graph
            .insert("Undeclared".into(), Set::from(["WowCompanion".into()]));
        let raw = Sources::from([
            (
                "addon/Provider/Tool.lua".into(),
                "function WC.Foo(x)\nreturn x\nend".into(),
            ),
            ("addon/Declared/Use.lua".into(), "local y = WC.Foo(1)".into()),
            ("addon/Undeclared/Miss.lua".into(), "local y = WC.Foo(2)".into()),
        ]);
        assert_eq!(
            check(&mut parts, &raw),
            Set::from(["undeclared Undeclared -> Provider (WC.Foo)".into()])
        );
    }
}
