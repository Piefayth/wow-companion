use crate::{
    Index,
    addons::{self, Addon, Addons},
    coverage::{
        self, bytecode,
        diff::{self, FileMatch},
        store::{Digest, SuiteCoverage},
    },
    graph::{Graph, Set, closure, dependents, join},
    source,
    verify::suites,
};
use anyhow::Result;
use serde::Serialize;
use std::{collections::BTreeMap, path::Path};

pub fn paths(mut files: Vec<String>, git: bool, base: Option<&str>) -> Result<Set> {
    if let Some(rev) = base {
        files.extend(suites::changed_paths(Path::new("."), Some(rev))?);
    } else if git {
        let status = source::git(&["--no-optional-locks", "status", "--porcelain", "-z"])?;
        let mut records = status.split_terminator('\0');
        while let Some(line) = records.next() {
            files.push(line[3..].to_owned());
            if line[..2].contains(['R', 'C']) {
                records.next();
            }
        }
    }
    files
        .into_iter()
        .filter(|f| !f.trim().is_empty())
        .map(|f| Ok(source::slash(&source::relative(Path::new(&f))?)))
        .collect()
}

#[derive(Default, Serialize)]
pub struct Impact {
    files: Set,
    addons: Set,
    addon_dependents: Set,
    bus_consumers: Graph,
    capability_consumers: Graph,
    rust_modules: Set,
    rust_dependents: Set,
    tool_modules: Set,
    tool_dependents: Set,
    shipping_index_affected: bool,
    linters: Vec<&'static str>,
    coverage_recorded: usize,
    coverage_total: usize,
    tests_direct: Set,
    tests_addon: Set,
    tests_tool: Set,
    tests: Set,
    cargo_filters: Vec<String>,
}

enum AddonChange {
    /// Whole-file selection (generated data pack, compile error, deleted/new file, or clean-tree query).
    WholeFile,
    /// Exact Lua 5.1 diff against a base version whose normalized source hash is `base_hash`.
    Diff { base_hash: Digest, file_match: FileMatch },
}

fn resolve_base_rev(base: Option<&str>) -> Option<String> {
    match base {
        Some(rev) => source::git(&["--no-optional-locks", "merge-base", "--", "HEAD", rev])
            .ok()
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty()),
        None => source::git(&["--no-optional-locks", "rev-parse", "--verify", "HEAD"])
            .ok()
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty()),
    }
}

fn compute_addon_changes(files: &Set, base: Option<&str>) -> BTreeMap<String, AddonChange> {
    let base_rev = resolve_base_rev(base);
    let mut changes = BTreeMap::new();
    for file in files {
        let Some(sub) = file.strip_prefix("addon/").filter(|p| p.ends_with(".lua")) else {
            continue;
        };
        let Some((name, rel)) = sub.split_once('/') else {
            continue;
        };
        if addons::generated(name, rel) {
            changes.insert(file.clone(), AddonChange::WholeFile);
            continue;
        }
        let Some(ref rev) = base_rev else {
            changes.insert(file.clone(), AddonChange::WholeFile);
            continue;
        };
        let base_src = source::git(&["--no-optional-locks", "show", &format!("{rev}:{file}")])
            .ok()
            .map(source::normalize);
        let work_src = source::read(Path::new(file)).ok();
        let change = match (base_src, work_src) {
            (Some(base_text), Some(work_text)) => {
                let base_hash = bytecode::source_hash(&base_text);
                let work_hash = bytecode::source_hash(&work_text);
                if base_hash == work_hash {
                    // Clean-tree explicit path query: select every suite exercising this file.
                    AddonChange::WholeFile
                } else {
                    let file_match = diff::analyze_diff(&base_text, &work_text).unwrap_or(FileMatch::WholeFile);
                    AddonChange::Diff { base_hash, file_match }
                }
            }
            _ => AddonChange::WholeFile,
        };
        changes.insert(file.clone(), change);
    }
    changes
}

fn consumers(parts: &Addons, changed: &Set, send: fn(&Addon) -> &Set, listen: fn(&Addon) -> &Set) -> Graph {
    let mut result = Graph::new();
    for name in changed {
        for msg in send(&parts.parts[name]) {
            let users: Set = parts
                .parts
                .iter()
                .filter(|(k, a)| *k != name && listen(a).contains(msg))
                .map(|(k, _)| k.clone())
                .collect();
            if !users.is_empty() {
                result.insert(format!("{name}:{msg}"), users);
            }
        }
    }
    result
}

/// Static addon/mention sets used as fallback for unrecorded suites and for `.toc` manifest edits.
struct StaticSets {
    direct: Set,
    addon: Set,
    toc_addon: Set,
}

fn static_sets(index: &Index, files: &Set, addons: &Set) -> StaticSets {
    let parts = &index.addons;
    let mut by_base = Graph::new();
    for (name, a) in &parts.parts {
        for (rel, _) in &a.files {
            by_base
                .entry(rel.clone())
                .or_default()
                .insert(format!("addon/{name}/{rel}"));
        }
    }
    let literal = |token: &str| {
        !crate::python::addon_paths()
            .captures_iter(token)
            .any(|m| parts.parts.contains_key(&m[1]) && m.get(2).is_some_and(|p| p.as_str().ends_with(".lua")))
    };
    let mut direct = Set::new();
    let mut toc_addons = Set::new();
    for file in files {
        let Some(sub) = file.strip_prefix("addon/") else {
            continue;
        };
        let Some((name, rel)) = sub.split_once('/') else {
            continue;
        };
        if !addons.contains(name) {
            continue;
        }
        if rel.ends_with(".toc") {
            toc_addons.insert(name.to_owned());
            continue;
        }
        if !rel.ends_with(".lua") {
            continue;
        }
        direct.extend(index.tools.mentions.get(sub).into_iter().flatten().cloned());
        if by_base.get(rel).is_some_and(|v| v.len() == 1 && v.contains(file)) && literal(rel) {
            direct.extend(index.tools.tokens.get(rel).into_iter().flatten().cloned());
        }
        for tok in [sub, file] {
            if !by_base.get(tok).is_some_and(|v| v.len() == 1) && literal(tok) {
                direct.extend(index.tools.tokens.get(tok).into_iter().flatten().cloned());
            }
        }
    }
    let addon_modules = |set: &Set| {
        let mut out = Set::new();
        for name in set {
            out.extend(index.tools.mentions.get(name).into_iter().flatten().cloned());
            out.extend(index.tools.tokens.get(name).into_iter().flatten().cloned());
        }
        if !set.is_disjoint(&parts.companion) {
            out.extend(
                include_str!("../../../tools/companion_boot.txt")
                    .lines()
                    .map(String::from),
            );
            out.insert("test_wowsim_fidelity".into());
        }
        if !set.is_disjoint(&parts.controllers) {
            out.insert("test_wowsim_fidelity".into());
        }
        if !set.is_disjoint(&parts.compatibility) {
            out.insert("test_wowsim_thirdparty".into());
        }
        out
    };
    let addon = addon_modules(addons);
    let toc_addon = addon_modules(&toc_addons);
    StaticSets {
        direct,
        addon,
        toc_addon,
    }
}

impl Impact {
    fn tests(
        &mut self,
        index: &Index,
        recorded: &BTreeMap<String, SuiteCoverage>,
        addon_changes: &BTreeMap<String, AddonChange>,
    ) {
        let static_ = static_sets(index, &self.files, &self.addons);
        let suites_all: Vec<&String> = index
            .tools
            .graph
            .keys()
            .filter(|s| s.rsplit('/').next().unwrap().starts_with("test_"))
            .collect();
        self.coverage_total = suites_all.len();
        self.coverage_recorded = suites_all
            .iter()
            .filter(|name| recorded.contains_key(&format!("{name}.py")))
            .count();

        let data_files: Vec<&String> = self
            .files
            .iter()
            .filter(|f| !(f.starts_with("addon/") && (f.ends_with(".lua") || f.ends_with(".toc"))))
            .collect();

        for name in suites_all {
            let suite_id = format!("{name}.py");
            let deps = closure(&index.tools.graph, name);
            let tool_hit = !self.tool_modules.is_disjoint(&deps);

            let set = if let Some(cov) = recorded.get(&suite_id) {
                let mut direct_hit = false;
                for (file, change) in addon_changes {
                    if cov.read_files.contains_key(file) {
                        direct_hit = true;
                        break;
                    }
                    let Some(exec) = cov.executed.get(file) else {
                        continue;
                    };
                    let hit = match change {
                        AddonChange::WholeFile => !exec.hits.is_empty(),
                        AddonChange::Diff { base_hash, file_match } => {
                            // Stale file hash (no recording for this version): conservatively select.
                            exec.hash != *base_hash || file_match.matches_hits(&exec.hits)
                        }
                    };
                    if hit {
                        direct_hit = true;
                        break;
                    }
                }
                let toc_hit = !static_.toc_addon.is_disjoint(&deps);
                let data_hit = data_files.iter().any(|f| cov.read_files.contains_key(*f));

                if direct_hit {
                    &mut self.tests_direct
                } else if toc_hit {
                    &mut self.tests_addon
                } else if tool_hit || data_hit {
                    &mut self.tests_tool
                } else {
                    continue;
                }
            } else if !static_.direct.is_disjoint(&deps) {
                &mut self.tests_direct
            } else if !static_.addon.is_disjoint(&deps) {
                &mut self.tests_addon
            } else if tool_hit {
                &mut self.tests_tool
            } else {
                continue;
            };
            let path = format!("tools/{name}.py");
            set.insert(path.clone());
            self.tests.insert(path);
        }
    }

    pub fn print(&self, json: bool) -> Result<()> {
        if json {
            println!("{}", serde_json::to_string_pretty(self)?);
            return Ok(());
        }
        println!("Impact for {} file(s): {}", self.files.len(), join(&self.files, ", "));
        let list = |label: &str, values: &Set| {
            if !values.is_empty() {
                println!("  {label}: {}", join(values, ", "))
            }
        };
        list("Addons", &self.addons);
        list("Reverse .toc dependents", &self.addon_dependents);
        for (label, g) in [
            ("Bus (WC.Send -> :On)", &self.bus_consumers),
            ("Capabilities (WC.Provide -> WC.Use/Has)", &self.capability_consumers),
        ] {
            if !g.is_empty() {
                println!("  {label}:");
            }
            for (k, v) in g {
                println!("    {k} -> {}", join(v, ", "));
            }
        }
        list("Rust modules", &self.rust_modules);
        list("Reverse Rust dependents", &self.rust_dependents);
        list("Tool modules", &self.tool_modules);
        list("Reverse tool dependents", &self.tool_dependents);
        if self.shipping_index_affected {
            println!("  Shipping index: AFFECTED (run packaging/index.ps1 + cargo test the_shipping_index_is_current)");
        }
        if !self.linters.is_empty() {
            println!("  Linters: {}", self.linters.join(" "));
        }
        if self.coverage_recorded > 0 {
            println!("  Coverage: {}/{} suites recorded", self.coverage_recorded, self.coverage_total);
        } else if !self.addons.is_empty() {
            println!(
                "  Coverage: 0/{} suites recorded (static fallback; run `wc-dev coverage record`)",
                self.coverage_total
            );
        }
        if self.tests.is_empty() {
            println!("  Tests: (none directly mapped)");
        } else {
            println!("  Tests ({}):", self.tests.len());
            for t in &self.tests {
                let tag = if self.tests_direct.contains(t) {
                    "direct"
                } else if self.tests_addon.contains(t) {
                    "addon"
                } else {
                    "tool"
                };
                println!("    [{tag}] {t}");
            }
        }
        if !self.cargo_filters.is_empty() {
            println!("  Cargo filters: {}", self.cargo_filters.join(", "));
        }
        Ok(())
    }
}

pub fn analyze(index: &Index, files: Set, base: Option<&str>) -> Impact {
    let suite_ids: Vec<String> = index
        .tools
        .graph
        .keys()
        .filter(|s| s.rsplit('/').next().unwrap().starts_with("test_"))
        .map(|s| format!("{s}.py"))
        .collect();
    let recorded = coverage::valid_recordings(&index.tools, &suite_ids, &files);
    let addon_changes = if recorded.is_empty() {
        BTreeMap::new()
    } else {
        compute_addon_changes(&files, base)
    };
    analyze_with(index, files, &recorded, &addon_changes)
}

fn analyze_with(
    index: &Index,
    files: Set,
    recorded: &BTreeMap<String, SuiteCoverage>,
    addon_changes: &BTreeMap<String, AddonChange>,
) -> Impact {
    let mut result = Impact {
        files,
        ..Default::default()
    };
    let mut lua = false;
    for f in &result.files {
        if f.starts_with("crates/wowsim-core/") {
            result.tool_modules.insert("wowsim/native".into());
        }
        if matches!(
            f.as_str(),
            "crates/wowsim-core/src/cbor.lua" | "crates/wowsim-core/src/addons.lua" | "tools/luagame_ui.lua"
        ) {
            result.tool_modules.insert("luagame".into());
        }
        if matches!(f.as_str(), "tools/wowsim/snapshot.lua" | "tools/wowsim/probe.lua") {
            result.tool_modules.insert("wowsim/client".into());
        }
        let parts: Vec<_> = f.split('/').collect();
        match parts.as_slice() {
            [".mcp.json"] | [".codex", "config.toml"] | [".agents", "plugins", "wc", "mcp_config.json"] => {
                result.rust_modules.insert("mcp".into());
            }
            ["addon", name, ..] => {
                if index.addons.parts.contains_key(*name) {
                    result.addons.insert(name.to_string());
                }
                lua |= f.ends_with(".lua");
                result.shipping_index_affected |= f.ends_with(".toc");
            }
            ["src", name, ..] | ["crates", _, "src", name, ..] => {
                let module = name.strip_suffix(".rs").unwrap_or(name);
                let key = if parts[0] == "src" {
                    module.to_string()
                } else {
                    format!("{}/{module}", parts[1])
                };
                if index.rust.contains_key(&key) {
                    result.rust_modules.insert(key);
                }
            }
            ["tools", ..] if f.ends_with(".py") => {
                let key = &f[6..f.len() - 3];
                if index.tools.graph.contains_key(key) {
                    result.tool_modules.insert(key.into());
                }
            }
            _ if matches!(f.as_str(), "packaging/index.ps1" | "docs/shipping.md") => {
                result.shipping_index_affected = true
            }
            _ => {}
        }
    }
    result.addon_dependents = dependents(&index.addons.graph, &result.addons);
    result.rust_dependents = dependents(&index.rust, &result.rust_modules);
    result.tool_dependents = dependents(&index.tools.graph, &result.tool_modules);
    result.bus_consumers = consumers(&index.addons, &result.addons, |a| &a.sends, |a| &a.listens);
    result.capability_consumers = consumers(&index.addons, &result.addons, |a| &a.provides, |a| &a.uses);
    result.tests(index, recorded, addon_changes);
    if lua || !result.addons.is_empty() {
        result
            .linters
            .extend(["wc-dev luarules", "wc-dev luaglobals", "wc-dev check-deps"]);
    } else if !result.rust_modules.is_empty() || !result.tool_modules.is_empty() {
        result.linters.push("wc-dev check-deps");
    }
    for m in &result.rust_modules {
        if !m.contains('/') && !matches!(m.as_str(), "main" | "lib") {
            result.cargo_filters.push(format!("{m}::"));
        }
    }
    if result.shipping_index_affected {
        result.cargo_filters.push("the_shipping_index_is_current".into());
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coverage::store::ExecutedFile;

    fn sample_index() -> Index {
        let mut tools = crate::python::Tools::default();
        tools.graph.insert("test_panel".into(), Set::from(["wowsim/native".into()]));
        tools.graph.insert("test_compendium".into(), Set::from(["wowsim/native".into()]));
        tools.graph.insert("test_unrecorded".into(), Set::from(["wowsim/native".into()]));
        tools.graph.insert("wowsim/native".into(), Set::new());
        tools.tokens.insert("Compendium".into(), Set::from(["test_panel".into(), "test_compendium".into(), "test_unrecorded".into()]));
        let mut addons = Addons::default();
        addons.parts.insert("Compendium".into(), Addon::default());
        addons.parts.get_mut("Compendium").unwrap().files.push(("Book.lua".into(), String::new()));
        addons.parts.insert("Core".into(), Addon::default());
        addons.parts.get_mut("Core").unwrap().files.push(("Engine.lua".into(), String::new()));
        Index {
            tools,
            addons,
            rust: Graph::new(),
            errors: Set::new(),
        }
    }

    #[test]
    fn test_categories_are_exclusive() {
        let mut tools = crate::python::Tools::default();
        tools.graph.insert("test_a".into(), Set::from(["helper".into()]));
        tools.graph.insert("helper".into(), Set::new());
        tools.tokens.insert("A".into(), Set::from(["helper".into()]));
        tools.mentions.insert("A/X.lua".into(), Set::from(["helper".into()]));
        let mut addons = Addons::default();
        addons.parts.insert("A".into(), Addon::default());
        addons
            .parts
            .get_mut("A")
            .unwrap()
            .files
            .push(("X.lua".into(), String::new()));
        addons.parts.insert("B".into(), Addon::default());
        tools.tokens.insert("X.lua".into(), Set::from(["helper".into()]));
        let index = Index {
            tools,
            addons,
            rust: Graph::new(),
            errors: Set::new(),
        };
        let empty_rec = BTreeMap::new();
        let empty_chg = BTreeMap::new();
        let unrelated = analyze_with(&index, Set::from(["addon/B/X.lua".into()]), &empty_rec, &empty_chg);
        assert!(unrelated.tests.is_empty());
        let mut files = Set::from(["tools/helper.py".into()]);
        let tests = Set::from(["tools/test_a.py".into()]);
        assert_eq!(analyze_with(&index, files.clone(), &empty_rec, &empty_chg).tests_tool, tests);
        files.insert("addon/A/A.toc".into());
        assert_eq!(analyze_with(&index, files.clone(), &empty_rec, &empty_chg).tests_addon, tests);
        files.insert("addon/A/X.lua".into());
        let result = analyze_with(&index, files, &empty_rec, &empty_chg);
        assert_eq!(result.tests_direct, tests);
        assert!(result.tests_addon.is_empty() && result.tests_tool.is_empty());
        assert!(result.shipping_index_affected);
    }

    #[test]
    fn coverage_selects_only_touching_suites_and_routes_non_addon_inputs() -> Result<()> {
        let index = sample_index();
        let base_book = "\
local boot = 1
local function only_compendium(x)
\tif x == 1 then
\t\treturn 10
\tend
\treturn 20
end
";
        let edited_book = base_book.replace("return 10", "return 99");
        let base_hash = bytecode::source_hash(base_book);
        let core_src = "WC = WC or {}\nWC.Version = 1\n";
        let core_hash = bytecode::source_hash(core_src);

        let recorded = BTreeMap::from([
            (
                "test_panel.py".into(),
                SuiteCoverage {
                    id: "test_panel.py".into(),
                    executed: BTreeMap::from([
                        ("addon/Compendium/Book.lua".into(), ExecutedFile { hash: base_hash, hits: vec![(0, 1), (0, 2)] }),
                        ("addon/Core/Engine.lua".into(), ExecutedFile { hash: core_hash, hits: vec![(0, 1), (0, 2)] }),
                    ]),
                    read_files: BTreeMap::from([("docs/panel.md".into(), [1u8; 32])]),
                    input_hashes: BTreeMap::new(),
                    wall_ms: 100.0,
                },
            ),
            (
                "test_compendium.py".into(),
                SuiteCoverage {
                    id: "test_compendium.py".into(),
                    executed: BTreeMap::from([
                        (
                            "addon/Compendium/Book.lua".into(),
                            ExecutedFile { hash: base_hash, hits: vec![(0, 1), (0, 2), (1, 3), (1, 4)] },
                        ),
                        ("addon/Core/Engine.lua".into(), ExecutedFile { hash: core_hash, hits: vec![(0, 1), (0, 2)] }),
                    ]),
                    read_files: BTreeMap::new(),
                    input_hashes: BTreeMap::new(),
                    wall_ms: 100.0,
                },
            ),
        ]);

        // 1. Change inside Compendium-only function: selects test_compendium (coverage) and test_unrecorded (fallback), NOT test_panel!
        let book_match = diff::analyze_diff(base_book, &edited_book)?;
        let changes = BTreeMap::from([(
            "addon/Compendium/Book.lua".into(),
            AddonChange::Diff { base_hash, file_match: book_match },
        )]);
        let res = analyze_with(&index, Set::from(["addon/Compendium/Book.lua".into()]), &recorded, &changes);
        assert_eq!(res.coverage_recorded, 2);
        assert_eq!(res.coverage_total, 3);
        assert!(res.tests_direct.contains("tools/test_compendium.py"));
        assert!(!res.tests.contains("tools/test_panel.py"));
        assert!(res.tests_addon.contains("tools/test_unrecorded.py"));

        // 2. Stale file hash (no recording for that version): selects EVERY suite that executed Book.lua.
        let stale_changes = BTreeMap::from([(
            "addon/Compendium/Book.lua".into(),
            AddonChange::Diff { base_hash: [0u8; 32], file_match: FileMatch::Unchanged },
        )]);
        let stale = analyze_with(&index, Set::from(["addon/Compendium/Book.lua".into()]), &recorded, &stale_changes);
        assert!(stale.tests_direct.contains("tools/test_panel.py"));
        assert!(stale.tests_direct.contains("tools/test_compendium.py"));

        // 3. Load-time change in Core: selects every suite that loads Core.
        let core_match = diff::analyze_diff(core_src, "WC = WC or {}\nWC.Version = 2\n")?;
        let core_changes = BTreeMap::from([(
            "addon/Core/Engine.lua".into(),
            AddonChange::Diff { base_hash: core_hash, file_match: core_match },
        )]);
        let core_res = analyze_with(&index, Set::from(["addon/Core/Engine.lua".into()]), &recorded, &core_changes);
        assert!(core_res.tests_direct.contains("tools/test_panel.py"));
        assert!(core_res.tests_direct.contains("tools/test_compendium.py"));

        // 4. Data file read by test_panel selects test_panel via [tool], not test_compendium.
        let data_res = analyze_with(&index, Set::from(["docs/panel.md".into()]), &recorded, &BTreeMap::new());
        assert_eq!(data_res.tests_tool, Set::from(["tools/test_panel.py".into()]));

        // 5. A .toc scanned during boot catalog discovery (in read_files) does not override
        //    the static .toc manifest graph (one owner for .toc routing).
        let mut rec_with_toc = recorded.clone();
        rec_with_toc
            .get_mut("test_panel.py")
            .unwrap()
            .read_files
            .insert("addon/Core/Core.toc".into(), [2u8; 32]);
        let toc_res = analyze_with(
            &index,
            Set::from(["addon/Core/Core.toc".into()]),
            &rec_with_toc,
            &BTreeMap::new(),
        );
        assert!(!toc_res.tests.contains("tools/test_panel.py"));

        // 6. crates/wowsim-core change selects EVERY simulator test.
        let sim_res = analyze_with(&index, Set::from(["crates/wowsim-core/src/vm.rs".into()]), &recorded, &BTreeMap::new());
        assert_eq!(
            sim_res.tests_tool,
            Set::from([
                "tools/test_panel.py".into(),
                "tools/test_compendium.py".into(),
                "tools/test_unrecorded.py".into(),
            ])
        );
        Ok(())
    }
}
