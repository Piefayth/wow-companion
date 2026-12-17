//! Exact change-impact analysis over recorded per-suite coverage, Rust crate graphs,
//! addon manifests, and Python import graphs.
//!
//! Soundness rule for test selection:
//! - A suite WITH a valid base-tree-verified recording is selected iff at least one of its
//!   observed inputs changed (executed/read Lua, read repo file, listed repo directory,
//!   transitive Python import, or `wow-companion.exe` crate dependency).
//! - A suite WITHOUT a valid recording (missing, version mismatch, corrupt, static-only,
//!   or stale against the base tree) has unknown inputs and is selected for EVERY non-empty
//!   change (safe over-selection). Its rejection reason is reported in JSON and plans.
use crate::{
    Index,
    addons::{self, Addon, Addons},
    coverage::{
        self, bytecode,
        diff::{self, FileMatch},
        store::{self, Digest, ObservedPath, SuiteCoverage},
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
    pub(crate) rejected_recordings: BTreeMap<String, String>,
    tests_direct: Set,
    tests_addon: Set,
    tests_tool: Set,
    tests_fallback: Set,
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

fn observed_path_hit(path: &str, state: ObservedPath, changed: &Set) -> bool {
    match state {
        ObservedPath::File(_) => changed.iter().any(|f| coverage::path_eq(f, path)),
        ObservedPath::Absent => changed
            .iter()
            .any(|f| coverage::path_eq(f, path) || coverage::path_under_dir(f, path)),
        ObservedPath::Dir => {
            changed.iter().any(|f| coverage::path_eq(f, path))
                || (!path.is_empty() && !Path::new(path).is_dir())
        }
    }
}

fn dir_hit(dir: &str, recorded: Digest, changed_dirs: &HashSet<String>, changed_files: &Set) -> bool {
    changed_dirs.contains(dir)
        || (recorded == store::missing_dir_digest()
            && changed_files
                .iter()
                .any(|f| coverage::path_eq(f, dir) || coverage::path_under_dir(f, dir)))
}

struct AnalysisContext<'a> {
    recorded: &'a BTreeMap<String, SuiteCoverage>,
    rejected: &'a BTreeMap<String, String>,
    addon_changes: &'a BTreeMap<String, AddonChange>,
    changed_dirs: &'a HashSet<String>,
    companion_crates: &'a Set,
    setup_crates: &'a Set,
}

impl Impact {
    fn tests(&mut self, index: &Index, ctx: &AnalysisContext<'_>) {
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

        for name in &suites_all {
            let suite_id = format!("{name}.py");
            if !ctx.recorded.contains_key(&suite_id) {
                let reason = ctx
                    .rejected
                    .get(&suite_id)
                    .cloned()
                    .unwrap_or_else(|| "missing".into());
                self.rejected_recordings.insert(format!("tools/{suite_id}"), reason);
            }
        }

        if self.files.is_empty() {
            return;
        }

        for name in suites_all {
            let suite_id = format!("{name}.py");
            let path = format!("tools/{suite_id}");

            let set = if let Some(cov) = ctx.recorded.get(&suite_id) {
                let deps = closure(&index.tools.graph, name);
                let mut direct_hit = false;
                for (file, change) in ctx.addon_changes {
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
                let mut addon_hit = cov.read_dirs.iter().any(|(d, h)| {
                    (d == "addon" || d.starts_with("addon/")) && dir_hit(d, *h, ctx.changed_dirs, &self.files)
                });
                let mut tool_hit = !self.tool_modules.is_disjoint(&deps)
                    || cov.read_dirs.iter().any(|(d, h)| {
                        d != "addon" && !d.starts_with("addon/") && dir_hit(d, *h, ctx.changed_dirs, &self.files)
                    })
                    || (self.companion_exe_affected && cov.uses_companion_exe);
                for (obs_path, &state) in &cov.read_files {
                    if !observed_path_hit(obs_path, state, &self.files) {
                        continue;
                    }
                    if obs_path.starts_with("addon/") && obs_path.ends_with(".lua") {
                        direct_hit = true;
                    } else if obs_path == "addon" || obs_path.starts_with("addon/") {
                        addon_hit = true;
                    } else {
                        tool_hit = true;
                    }
                }

                if direct_hit {
                    &mut self.tests_direct
                } else if addon_hit {
                    &mut self.tests_addon
                } else if tool_hit {
                    &mut self.tests_tool
                } else if self.fallback_all {
                    &mut self.tests_fallback
                } else {
                    continue;
                }
            } else {
                // Sound fallback: a suite without a valid recording has unknown inputs and
                // is selected for every non-empty change.
                &mut self.tests_fallback
            };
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
        println!(
            "  Coverage: {}/{} suites recorded",
            self.coverage_recorded, self.coverage_total
        );
        if !self.rejected_recordings.is_empty() {
            println!("  Rejected recordings ({}):", self.rejected_recordings.len());
            for (suite, reason) in &self.rejected_recordings {
                println!("    {suite}: {reason}");
            }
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
                } else if self.tests_tool.contains(t) {
                    "tool"
                } else {
                    "fallback"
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
    let validated = coverage::valid_recordings(&index.tools, &suite_ids, base_rev.as_deref(), &files);
    let addon_changes = if validated.valid.is_empty() {
        BTreeMap::new()
    } else {
        compute_addon_changes(&files, base_rev.as_deref())
    };
    let cur_dirs = current_dir_hashes(&validated.valid);
    let changed_dirs: HashSet<String> = validated
        .valid
        .values()
        .flat_map(|cov| cov.read_dirs.iter())
        .filter(|(d, rec_hash)| cur_dirs.get(*d).copied().flatten() != Some(**rec_hash))
        .map(|(d, _)| d.clone())
        .collect();
    let (companion_crates, setup_crates) = crate_graphs();
    let ctx = AnalysisContext {
        recorded: &validated.valid,
        rejected: &validated.rejected,
        addon_changes: &addon_changes,
        changed_dirs: &changed_dirs,
        companion_crates: &companion_crates,
        setup_crates: &setup_crates,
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
            [".gitignore"] | [".gitattributes"] => {
                recognized = true;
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
                    _ => {}
                }
            }
            ["CLAUDE.md"] => {
                recognized = true;
            }
            ["README.md"] | ["CONTRIBUTING.md"] | ["LICENSE"] => {
                recognized = true;
                result.shipping_index_affected = true;
            }
            ["docs", ..] => {
                recognized = true;
                match f.as_str() {
                    "docs/shipping.md" => {
                        result.shipping_index_affected = true;
                        result.workspace_affected = true;
                    }
                    "docs/api-1.60.1.txt" => {
                        result.wc_dev_affected = true;
                    }
                    "docs/api-1.60.1-signatures.txt" => {
                        result.tool_modules.insert("luagame".into());
                    }
                    "docs/game-code-rules.md"
                    | "docs/taint-model.md"
                    | "docs/third-party/ImprovedForever-notes.md" => {
                        result.shipping_index_affected = true;
                    }
                    _ => {}
                }
            }
            ["agent", ..] | ["packaging", ..] | ["THIRD-PARTY-LICENSES", ..] => {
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
    result.tests(index, ctx);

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
        tools.graph.insert("wowsim/native".into(), Set::new());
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

    #[test]
    fn unrecorded_and_rejected_suites_over_select_on_every_change_and_report_reasons() -> Result<()> {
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
                    read_files: BTreeMap::from([
                        ("docs/panel.md".into(), ObservedPath::File([1u8; 32])),
                        ("docs/zz_flag_stat.md".into(), ObservedPath::Absent),
                        ("docs/zz_flag_open.md".into(), ObservedPath::Absent),
                        ("addon/Compendium/Compendium.toc".into(), ObservedPath::File([3u8; 32])),
                    ]),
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
        let rejected = BTreeMap::from([
            ("test_unrecorded.py".into(), "executed_changed: addon/Core/Engine.lua".into()),
            (
                "test_repository_paths.py".into(),
                "static_only: uninstrumented_spawn:git.exe".into(),
            ),
            (
                "test_agent_ergonomics.py".into(),
                "static_only: uninstrumented_spawn:git.exe".into(),
            ),
        ]);
        let empty_chg = BTreeMap::new();
        let empty_dirs = HashSet::new();
        let comp_crates = Set::from([String::new(), "crates/settings".into()]);
        let setup_crates = Set::from(["crates/setup".into(), "crates/settings".into()]);

        // 1. Function-body edit selects test_compendium (direct) + all rejected/unrecorded suites (fallback),
        //    and excludes recorded test_panel (did not hit the edited function).
        let book_match = diff::analyze_diff(base_book, &edited_book)?;
        let changes = BTreeMap::from([(
            "addon/Compendium/Book.lua".into(),
            AddonChange::Diff {
                base_hash,
                file_match: book_match,
            },
        )]);
        let ctx = AnalysisContext {
            recorded: &recorded,
            rejected: &rejected,
            addon_changes: &changes,
            changed_dirs: &empty_dirs,
            companion_crates: &comp_crates,
            setup_crates: &setup_crates,
        };
        let res = analyze_with(&index, Set::from(["addon/Compendium/Book.lua".into()]), &ctx);
        assert_eq!(res.coverage_recorded, 2);
        assert_eq!(res.coverage_total, 5);
        assert!(res.tests_direct.contains("tools/test_compendium.py"));
        assert!(!res.tests.contains("tools/test_panel.py"));
        assert!(res.tests_fallback.contains("tools/test_unrecorded.py"));
        assert!(res.tests_fallback.contains("tools/test_repository_paths.py"));
        assert_eq!(
            res.rejected_recordings.get("tools/test_unrecorded.py").map(String::as_str),
            Some("executed_changed: addon/Core/Engine.lua")
        );
        assert_eq!(
            res.rejected_recordings
                .get("tools/test_repository_paths.py")
                .map(String::as_str),
            Some("static_only: uninstrumented_spawn:git.exe")
        );

        // 2. New src/planted_probe.rs or .gitignore edit selects test_repository_paths (and test_unrecorded)
        //    via fallback, plus recorded companion_exe suites for src/, while excluding test_compendium.
        let ctx_base = AnalysisContext {
            recorded: &recorded,
            rejected: &rejected,
            addon_changes: &empty_chg,
            changed_dirs: &empty_dirs,
            companion_crates: &comp_crates,
            setup_crates: &setup_crates,
        };
        let planted_src = analyze_with(&index, Set::from(["src/planted_probe.rs".into()]), &ctx_base);
        assert!(planted_src.tests_fallback.contains("tools/test_repository_paths.py"));
        assert!(planted_src.tests_tool.contains("tools/test_panel.py"));
        assert!(!planted_src.tests.contains("tools/test_compendium.py"));

        let gitignore = analyze_with(&index, Set::from([".gitignore".into()]), &ctx_base);
        assert!(!gitignore.fallback_all);
        assert!(gitignore.tests_fallback.contains("tools/test_repository_paths.py"));
        assert!(!gitignore.tests.contains("tools/test_panel.py"));
        assert!(!gitignore.tests.contains("tools/test_compendium.py"));

        // 3. Directory listing change selects recorded test_panel and excludes recorded test_compendium.
        let changed_dirs = HashSet::from(["tools/channel_traces".into()]);
        let ctx_dir = AnalysisContext {
            recorded: &recorded,
            rejected: &rejected,
            addon_changes: &empty_chg,
            changed_dirs: &changed_dirs,
            companion_crates: &comp_crates,
            setup_crates: &setup_crates,
        };
        let dir_res = analyze_with(&index, Set::from(["tools/channel_traces/seed-new.json".into()]), &ctx_dir);
        assert!(dir_res.tests_tool.contains("tools/test_panel.py"));
        assert!(!dir_res.tests.contains("tools/test_compendium.py"));

        // 4. Read .toc file selects recorded test_panel in tests_addon, excludes test_compendium.
        let toc_res = analyze_with(&index, Set::from(["addon/Compendium/Compendium.toc".into()]), &ctx_base);
        assert!(toc_res.tests_addon.contains("tools/test_panel.py"));
        assert!(!toc_res.tests.contains("tools/test_compendium.py"));

        // 5. Creating an absent stat'd or opened path selects recorded test_panel, excludes test_compendium.
        for created in ["docs/zz_flag_stat.md", "docs/zz_flag_open.md", "docs/zz_flag_stat.md/child.txt"] {
            let res = analyze_with(&index, Set::from([created.into()]), &ctx_base);
            assert!(res.tests_tool.contains("tools/test_panel.py"), "{created}");
            assert!(!res.tests.contains("tools/test_compendium.py"), "{created}");
        }
        Ok(())
    }
}
