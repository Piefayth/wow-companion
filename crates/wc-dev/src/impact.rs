use crate::{
    Index,
    addons::{self, Addon, Addons},
    coverage::{
        self, bytecode,
        diff::{self, FileMatch},
        store::{self, Digest, SuiteCoverage},
    },
    graph::{Graph, Set, closure, dependents, join},
    rust, source, suites,
};
use anyhow::Result;
use rayon::prelude::*;
use serde::Serialize;
use std::{
    collections::{BTreeMap, BTreeSet, HashMap, HashSet},
    path::Path,
};

pub fn paths(mut files: Vec<String>, git: bool, base: Option<&str>) -> Result<(Option<String>, Set)> {
    let resolved_base = if git || base.is_some() {
        let (rev, changed) = suites::changed_paths(Path::new("."), base)?;
        files.extend(changed);
        Some(rev)
    } else {
        None
    };
    let set = files
        .into_iter()
        .filter(|f| !f.trim().is_empty())
        .map(|f| Ok(source::slash(&source::relative(Path::new(&f))?)))
        .collect::<Result<Set>>()?;
    Ok((resolved_base, set))
}

#[derive(Default, Serialize)]
pub struct Impact {
    pub(crate) files: Set,
    addons: Set,
    addon_dependents: Set,
    bus_consumers: Graph,
    capability_consumers: Graph,
    rust_modules: Set,
    rust_dependents: Set,
    tool_modules: Set,
    tool_dependents: Set,
    pub(crate) shipping_index_affected: bool,
    pub(crate) linters: Vec<&'static str>,
    coverage_recorded: usize,
    coverage_total: usize,
    tests_direct: Set,
    tests_addon: Set,
    tests_tool: Set,
    pub(crate) tests: Set,
    cargo_filters: Vec<String>,
    #[serde(skip)]
    pub(crate) workspace_affected: bool,
    #[serde(skip)]
    pub(crate) setup_affected: bool,
    #[serde(skip)]
    pub(crate) nav_affected: bool,
    #[serde(skip)]
    pub(crate) wc_dev_affected: bool,
    #[serde(skip)]
    pub(crate) companion_exe_affected: bool,
    #[serde(skip)]
    pub(crate) fallback_all: bool,
}

enum AddonChange {
    /// Whole-file selection (generated data pack, compile error, deleted/new file, or clean-tree query).
    WholeFile,
    /// Exact Lua 5.1 diff against a base version whose normalized source hash is `base_hash`.
    Diff { base_hash: Digest, file_match: FileMatch },
}

fn resolve_base_rev(base: Option<&str>) -> Option<String> {
    match base {
        Some(rev) => suites::resolve_base(Path::new("."), Some(rev)).ok(),
        None => source::git(&["--no-optional-locks", "rev-parse", "--verify", "HEAD"])
            .ok()
            .map(|s| s.trim().to_owned())
            .filter(|s| !s.is_empty()),
    }
}

fn compute_addon_changes(files: &Set, base_rev: Option<&str>) -> BTreeMap<String, AddonChange> {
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
        let Some(rev) = base_rev else {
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

fn is_historical_record(f: &str) -> bool {
    matches!(f, "docs/history.md" | "docs/looks.md")
        || f.starts_with("docs/proposals/")
        || f.starts_with("docs/releases/")
        || f.starts_with("docs/reviews/")
}

fn in_crate_roots(path: &str, roots: &Set) -> bool {
    roots.iter().any(|root| {
        if root.is_empty() {
            path.starts_with("src/")
                || path.starts_with("tests/")
                || matches!(path, "Cargo.toml" | "Cargo.lock" | "build.rs")
        } else {
            path == root || path.starts_with(&format!("{root}/"))
        }
    })
}

fn crate_graphs() -> (Set, Set) {
    let companion = rust::crate_roots(Path::new("Cargo.toml"))
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            Set::from([
                String::new(),
                "crates/pad".into(),
                "crates/voice".into(),
                "crates/settings".into(),
            ])
        });
    let setup = rust::crate_roots(Path::new("crates/setup/Cargo.toml"))
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            Set::from([
                "crates/setup".into(),
                "crates/pad".into(),
                "crates/settings".into(),
            ])
        });
    (companion, setup)
}

fn current_dir_hashes(recorded: &BTreeMap<String, SuiteCoverage>) -> HashMap<String, Option<Digest>> {
    let dirs: BTreeSet<String> = recorded
        .values()
        .flat_map(|cov| cov.read_dirs.keys().cloned())
        .collect();
    dirs.into_par_iter()
        .map(|d| {
            let p = if d.is_empty() { Path::new(".") } else { Path::new(&d) };
            let h = store::hash_dir(p).ok();
            (d, h)
        })
        .collect()
}

struct AnalysisContext<'a> {
    recorded: &'a BTreeMap<String, SuiteCoverage>,
    addon_changes: &'a BTreeMap<String, AddonChange>,
    changed_dirs: &'a HashSet<String>,
    companion_crates: &'a Set,
    setup_crates: &'a Set,
    companion_fallback: &'a Set,
}

impl Impact {
    fn tests(&mut self, index: &Index, ctx: &AnalysisContext<'_>, doc_suites: &Set, data_tokens: &Set) {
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
            .filter(|name| ctx.recorded.contains_key(&format!("{name}.py")))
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
            let doc_hit = doc_suites.contains(name.as_str());

            let set = if let Some(cov) = ctx.recorded.get(&suite_id) {
                let mut direct_hit = false;
                for (file, change) in ctx.addon_changes {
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
                            exec.hash != *base_hash || file_match.matches_hits(&exec.hits)
                        }
                    };
                    if hit {
                        direct_hit = true;
                        break;
                    }
                }
                let toc_hit = !static_.toc_addon.is_disjoint(&deps);
                let data_hit = data_files.iter().any(|f| cov.read_files.contains_key(*f))
                    || cov.read_dirs.keys().any(|d| ctx.changed_dirs.contains(d));
                let companion_hit = self.companion_exe_affected && cov.uses_companion_exe;

                if direct_hit {
                    &mut self.tests_direct
                } else if toc_hit {
                    &mut self.tests_addon
                } else if tool_hit || data_hit || companion_hit || doc_hit {
                    &mut self.tests_tool
                } else {
                    continue;
                }
            } else {
                let companion_hit = self.companion_exe_affected && ctx.companion_fallback.contains(&suite_id);
                let data_token_hit = !data_tokens.is_disjoint(&deps);
                if !static_.direct.is_disjoint(&deps) {
                    &mut self.tests_direct
                } else if !static_.addon.is_disjoint(&deps) {
                    &mut self.tests_addon
                } else if tool_hit || companion_hit || doc_hit || data_token_hit {
                    &mut self.tests_tool
                } else {
                    continue;
                }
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
    let base_rev = resolve_base_rev(base);
    let suite_ids: Vec<String> = index
        .tools
        .graph
        .keys()
        .filter(|s| s.rsplit('/').next().unwrap().starts_with("test_"))
        .map(|s| format!("{s}.py"))
        .collect();
    let recorded = coverage::valid_recordings(&index.tools, &suite_ids, base_rev.as_deref(), &files);
    let addon_changes = if recorded.is_empty() {
        BTreeMap::new()
    } else {
        compute_addon_changes(&files, base_rev.as_deref())
    };
    let cur_dirs = current_dir_hashes(&recorded);
    let changed_dirs: HashSet<String> = recorded
        .values()
        .flat_map(|cov| cov.read_dirs.iter())
        .filter(|(d, rec_hash)| cur_dirs.get(*d).copied().flatten() != Some(**rec_hash))
        .map(|(d, _)| d.clone())
        .collect();
    let (companion_crates, setup_crates) = crate_graphs();
    let companion_fallback: Set = suites::COMPANION_BINARY.iter().map(|&s| s.to_owned()).collect();
    let ctx = AnalysisContext {
        recorded: &recorded,
        addon_changes: &addon_changes,
        changed_dirs: &changed_dirs,
        companion_crates: &companion_crates,
        setup_crates: &setup_crates,
        companion_fallback: &companion_fallback,
    };
    analyze_with(index, files, &ctx)
}

fn analyze_with(index: &Index, files: Set, ctx: &AnalysisContext<'_>) -> Impact {
    let mut result = Impact {
        files,
        ..Default::default()
    };
    let mut lua = false;
    let mut lint_deps = false;
    let mut doc_suites = Set::new();
    let mut data_tokens = Set::new();

    for f in &result.files {
        let mut recognized = false;

        if f.starts_with("crates/wowsim-core/") {
            recognized = true;
            result.tool_modules.insert("wowsim/native".into());
        }
        if matches!(
            f.as_str(),
            "crates/wowsim-core/src/cbor.lua" | "crates/wowsim-core/src/addons.lua" | "tools/luagame_ui.lua"
        ) {
            recognized = true;
            result.tool_modules.insert("luagame".into());
        }
        if matches!(f.as_str(), "tools/wowsim/snapshot.lua" | "tools/wowsim/probe.lua") {
            recognized = true;
            result.tool_modules.insert("wowsim/client".into());
        }
        if f.starts_with("crates/wc-dev/") {
            recognized = true;
            result.wc_dev_affected = true;
        }
        if f.starts_with("crates/wc-nav/") {
            recognized = true;
            result.nav_affected = true;
        }
        if in_crate_roots(f, ctx.companion_crates) {
            recognized = true;
            result.workspace_affected = true;
            result.companion_exe_affected = true;
        }
        if in_crate_roots(f, ctx.setup_crates) {
            recognized = true;
            result.setup_affected = true;
        }
        if f == "rust-toolchain.toml" {
            recognized = true;
            result.workspace_affected = true;
            result.setup_affected = true;
            result.nav_affected = true;
            result.wc_dev_affected = true;
            result.companion_exe_affected = true;
        }

        let parts: Vec<_> = f.split('/').collect();
        match parts.as_slice() {
            [".mcp.json"] | [".codex", "config.toml"] | [".agents", "plugins", "wc", "mcp_config.json"] => {
                recognized = true;
                result.rust_modules.insert("mcp".into());
                result.workspace_affected = true;
            }
            ["addon", name, ..] => {
                if index.addons.parts.contains_key(*name) {
                    recognized = true;
                    result.addons.insert(name.to_string());
                }
                if name.starts_with("WowCompanion_Walk")
                    || matches!(
                        *name,
                        "WowCompanion" | "WowCompanion_Travel" | "WowCompanion_Nav" | "Harvest" | "Harvest_Checklist"
                    )
                {
                    result.nav_affected = true;
                }
                lua |= f.ends_with(".lua");
                if f.ends_with(".toc") {
                    result.shipping_index_affected = true;
                    result.workspace_affected = true;
                }
            }
            ["src", name, ..] | ["crates", _, "src", name, ..] => {
                recognized = true;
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
                recognized = true;
                if f.starts_with("tools/data/") {
                    result.nav_affected = true;
                }
                let key = &f[6..f.len() - 3];
                if index.tools.graph.contains_key(key) {
                    result.tool_modules.insert(key.into());
                }
            }
            ["tools", ..] => {
                recognized = true;
                match f.as_str() {
                    "tools/companion_boot.txt" => {
                        result.wc_dev_affected = true;
                    }
                    "tools/deps_known.txt" | "tools/seams_known.txt" => {
                        lint_deps = true;
                    }
                    "tools/requirements.txt" => {
                        doc_suites.insert("test_requirements".into());
                    }
                    _ => {
                        if let Some(leaf) = parts.last() {
                            data_tokens.extend(index.tools.tokens.get(*leaf).into_iter().flatten().cloned());
                        }
                        if let Some(tail) = f.strip_prefix("tools/") {
                            data_tokens.extend(index.tools.tokens.get(tail).into_iter().flatten().cloned());
                        }
                    }
                }
            }
            ["CLAUDE.md"] => {
                recognized = true;
                doc_suites.insert("test_repository_paths".into());
                doc_suites.insert("test_agent_ergonomics".into());
            }
            ["README.md"] | ["CONTRIBUTING.md"] => {
                recognized = true;
                result.shipping_index_affected = true;
                doc_suites.insert("test_repository_paths".into());
                doc_suites.insert("test_agent_ergonomics".into());
            }
            ["LICENSE"] => {
                recognized = true;
                result.shipping_index_affected = true;
            }
            ["docs", ..] => {
                recognized = true;
                match f.as_str() {
                    "docs/shipping.md" => {
                        result.shipping_index_affected = true;
                        result.workspace_affected = true;
                        doc_suites.insert("test_repository_paths".into());
                        doc_suites.insert("test_agent_ergonomics".into());
                    }
                    "docs/api-1.60.1.txt" => {
                        result.wc_dev_affected = true;
                        doc_suites.insert("test_api_surface".into());
                    }
                    "docs/api-1.60.1-signatures.txt" => {
                        result.tool_modules.insert("luagame".into());
                        doc_suites.insert("test_api_surface".into());
                    }
                    "docs/api-surface.md" | "docs/api-surface.tsv" | "docs/api-useful.md" => {
                        doc_suites.insert("test_api_surface".into());
                        doc_suites.insert("test_repository_paths".into());
                        if f.ends_with(".md") {
                            doc_suites.insert("test_agent_ergonomics".into());
                        }
                    }
                    "docs/ui-style.md" => {
                        doc_suites.insert("test_agent_panel".into());
                        doc_suites.insert("test_repository_paths".into());
                        doc_suites.insert("test_agent_ergonomics".into());
                    }
                    "docs/ui-taste.json" => {
                        doc_suites.insert("test_ui_design".into());
                    }
                    _ if f.starts_with("docs/trials/") => {
                        doc_suites.insert("test_wowsim".into());
                        doc_suites.insert("test_repository_paths".into());
                    }
                    _ => {
                        if matches!(
                            f.as_str(),
                            "docs/game-code-rules.md"
                                | "docs/taint-model.md"
                                | "docs/third-party/ImprovedForever-notes.md"
                        ) {
                            result.shipping_index_affected = true;
                        }
                        if !is_historical_record(f) {
                            doc_suites.insert("test_repository_paths".into());
                            if f.ends_with(".md") {
                                doc_suites.insert("test_agent_ergonomics".into());
                            }
                        }
                    }
                }
            }
            ["agent", ..] => {
                recognized = true;
                result.shipping_index_affected = true;
                result.workspace_affected = true;
                doc_suites.insert("test_agent_ergonomics".into());
                doc_suites.insert("test_repository_paths".into());
            }
            ["packaging", ..] | ["THIRD-PARTY-LICENSES", ..] => {
                recognized = true;
                result.shipping_index_affected = true;
                result.workspace_affected = true;
            }
            ["assets", ..] => {
                recognized = true;
                result.shipping_index_affected = true;
            }
            [".github", ..] => {
                recognized = true;
                doc_suites.insert("test_repository_paths".into());
            }
            _ => {}
        }

        if !recognized {
            result.fallback_all = true;
        }
    }

    result.addon_dependents = dependents(&index.addons.graph, &result.addons);
    result.rust_dependents = dependents(&index.rust, &result.rust_modules);
    result.tool_dependents = dependents(&index.tools.graph, &result.tool_modules);
    result.bus_consumers = consumers(&index.addons, &result.addons, |a| &a.sends, |a| &a.listens);
    result.capability_consumers = consumers(&index.addons, &result.addons, |a| &a.provides, |a| &a.uses);
    result.tests(index, ctx, &doc_suites, &data_tokens);

    if lua || !result.addons.is_empty() {
        result
            .linters
            .extend(["wc-dev luarules", "wc-dev luaglobals", "wc-dev check-deps"]);
    } else if !result.rust_modules.is_empty() || !result.tool_modules.is_empty() || lint_deps {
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
        tools.graph.insert("test_repository_paths".into(), Set::new());
        tools.graph.insert("test_agent_ergonomics".into(), Set::new());
        tools.graph.insert("test_fullstack_sim".into(), Set::from(["wowsim/native".into()]));
        tools.graph.insert("wowsim/native".into(), Set::new());
        tools.tokens.insert(
            "Compendium".into(),
            Set::from(["test_panel".into(), "test_compendium".into(), "test_unrecorded".into()]),
        );
        let mut addons = Addons::default();
        addons.parts.insert("Compendium".into(), Addon::default());
        addons
            .parts
            .get_mut("Compendium")
            .unwrap()
            .files
            .push(("Book.lua".into(), String::new()));
        addons.parts.insert("Core".into(), Addon::default());
        addons
            .parts
            .get_mut("Core")
            .unwrap()
            .files
            .push(("Engine.lua".into(), String::new()));
        Index {
            tools,
            addons,
            rust: Graph::new(),
            errors: Set::new(),
        }
    }

    fn empty_ctx<'a>(
        recorded: &'a BTreeMap<String, SuiteCoverage>,
        addon_changes: &'a BTreeMap<String, AddonChange>,
        changed_dirs: &'a HashSet<String>,
        companion_crates: &'a Set,
        setup_crates: &'a Set,
        companion_fallback: &'a Set,
    ) -> AnalysisContext<'a> {
        AnalysisContext {
            recorded,
            addon_changes,
            changed_dirs,
            companion_crates,
            setup_crates,
            companion_fallback,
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
        let empty_dirs = HashSet::new();
        let comp = Set::from([String::new(), "crates/settings".into()]);
        let setup = Set::from(["crates/setup".into(), "crates/settings".into()]);
        let fb = Set::new();
        let ctx = empty_ctx(&empty_rec, &empty_chg, &empty_dirs, &comp, &setup, &fb);

        let unrelated = analyze_with(&index, Set::from(["addon/B/X.lua".into()]), &ctx);
        assert!(unrelated.tests.is_empty());
        let mut files = Set::from(["tools/helper.py".into()]);
        let tests = Set::from(["tools/test_a.py".into()]);
        assert_eq!(analyze_with(&index, files.clone(), &ctx).tests_tool, tests);
        files.insert("addon/A/A.toc".into());
        assert_eq!(analyze_with(&index, files.clone(), &ctx).tests_addon, tests);
        files.insert("addon/A/X.lua".into());
        let result = analyze_with(&index, files, &ctx);
        assert_eq!(result.tests_direct, tests);
        assert!(result.tests_addon.is_empty() && result.tests_tool.is_empty());
        assert!(result.shipping_index_affected);
    }

    #[test]
    fn coverage_selects_only_touching_suites_and_routes_dirs_binaries_and_docs() -> Result<()> {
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
                        (
                            "addon/Compendium/Book.lua".into(),
                            ExecutedFile {
                                hash: base_hash,
                                hits: vec![(0, 1), (0, 2)],
                            },
                        ),
                        (
                            "addon/Core/Engine.lua".into(),
                            ExecutedFile {
                                hash: core_hash,
                                hits: vec![(0, 1), (0, 2)],
                            },
                        ),
                    ]),
                    read_files: BTreeMap::from([("docs/panel.md".into(), [1u8; 32])]),
                    read_dirs: BTreeMap::from([("tools/channel_traces".into(), [2u8; 32])]),
                    external_files: BTreeMap::new(),
                    external_dirs: BTreeMap::new(),
                    input_hashes: BTreeMap::new(),
                    uses_companion_exe: true,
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
                            ExecutedFile {
                                hash: base_hash,
                                hits: vec![(0, 1), (0, 2), (1, 3), (1, 4)],
                            },
                        ),
                        (
                            "addon/Core/Engine.lua".into(),
                            ExecutedFile {
                                hash: core_hash,
                                hits: vec![(0, 1), (0, 2)],
                            },
                        ),
                    ]),
                    read_files: BTreeMap::new(),
                    read_dirs: BTreeMap::new(),
                    external_files: BTreeMap::new(),
                    external_dirs: BTreeMap::new(),
                    input_hashes: BTreeMap::new(),
                    uses_companion_exe: false,
                    wall_ms: 100.0,
                },
            ),
        ]);
        let empty_chg = BTreeMap::new();
        let empty_dirs = HashSet::new();
        let comp_crates = Set::from([String::new(), "crates/settings".into()]);
        let setup_crates = Set::from(["crates/setup".into(), "crates/settings".into()]);
        let comp_fb = Set::from(["test_fullstack_sim.py".into()]);

        // 1. Function-body same-line edit selects test_compendium + unrecorded fallback, NOT test_panel.
        let book_match = diff::analyze_diff(base_book, &edited_book)?;
        let changes = BTreeMap::from([(
            "addon/Compendium/Book.lua".into(),
            AddonChange::Diff {
                base_hash,
                file_match: book_match,
            },
        )]);
        let ctx = empty_ctx(&recorded, &changes, &empty_dirs, &comp_crates, &setup_crates, &comp_fb);
        let res = analyze_with(&index, Set::from(["addon/Compendium/Book.lua".into()]), &ctx);
        assert_eq!(res.coverage_recorded, 2);
        assert!(res.tests_direct.contains("tools/test_compendium.py"));
        assert!(!res.tests.contains("tools/test_panel.py"));
        assert!(res.tests_addon.contains("tools/test_unrecorded.py"));

        // 2. Directory listing change in walked folder selects test_panel (and NOT test_compendium).
        let changed_dirs = HashSet::from(["tools/channel_traces".into()]);
        let ctx_dir = empty_ctx(
            &recorded,
            &empty_chg,
            &changed_dirs,
            &comp_crates,
            &setup_crates,
            &comp_fb,
        );
        let dir_res = analyze_with(&index, Set::from(["tools/channel_traces/seed-new.json".into()]), &ctx_dir);
        assert!(dir_res.tests_tool.contains("tools/test_panel.py"));
        assert!(!dir_res.tests.contains("tools/test_compendium.py"));

        // 3. Rust crate graph routes crates/settings to workspace, setup, recorded companion_exe suites,
        //    AND unrecorded companion_fallback suites, without selecting test_compendium.
        let ctx_base = empty_ctx(&recorded, &empty_chg, &empty_dirs, &comp_crates, &setup_crates, &comp_fb);
        let rust_res = analyze_with(&index, Set::from(["crates/settings/src/lib.rs".into()]), &ctx_base);
        assert!(rust_res.workspace_affected);
        assert!(rust_res.setup_affected);
        assert!(rust_res.tests_tool.contains("tools/test_panel.py"));
        assert!(rust_res.tests_tool.contains("tools/test_fullstack_sim.py"));
        assert!(!rust_res.tests.contains("tools/test_compendium.py"));

        // 4. CLAUDE.md maps ONLY to doc checks (test_repository_paths + test_agent_ergonomics), never all.
        let claude_res = analyze_with(&index, Set::from(["CLAUDE.md".into()]), &ctx_base);
        assert!(!claude_res.fallback_all);
        assert!(!claude_res.workspace_affected);
        assert_eq!(
            claude_res.tests,
            Set::from([
                "tools/test_agent_ergonomics.py".into(),
                "tools/test_repository_paths.py".into(),
            ])
        );
        Ok(())
    }
}
