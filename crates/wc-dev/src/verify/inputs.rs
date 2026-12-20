//! Repository inputs for selection and pass records. Resolve targets without invoking Cargo.
//! Only a successful build can supply compiler dependencies for a reusable pass.
use super::{FileHasher, Scratch, hash_suite_inputs, needs_binary};
use crate::{fresh, graph::Set, rust, source, suites::{
    self, ADDONS, AGENT, AGENT_PERM, BINARY, CHECKLIST, CLI, CLIENT, COMPENDIUM_INT, DEV_UNIT,
    LINT, MARKET, MARKET_TOOLS, NAV_CORE, NAV_TRAVEL, NAVIGATION, ORCH, ORCH_STACK,
    ORCH_STACK_BUILD, SHIPPING, WORKSPACE, WORKSPACE_AGENT, WORKSPACE_HARVEST,
    WORKSPACE_ITEMS, WORKSPACE_LINK, WORKSPACE_MARKET, WOWSIM_ALL, WOWSIM_UI, WOWSIM_UNIT,
}};
use anyhow::{Context, Result, ensure};
use std::{collections::HashMap, fs, path::{Path, PathBuf}};

#[path = "../../../wowsim-core/tests/market/ownership.rs"]
mod ownership;

#[derive(Clone, Default)]
struct Build {
    compiled: Set,
    config: Set,
    record: Option<PathBuf>,
}

impl Build {
    fn files(&self) -> impl Iterator<Item = &String> {
        self.compiled.iter().chain(&self.config)
    }

    fn recorded(&self) -> Option<Set> {
        let bytes = fs::read(self.record.as_ref()?).ok()?;
        serde_json::from_slice::<Set>(&bytes).ok().filter(|files| !files.is_empty())
    }

    fn save(&mut self, files: Set) -> Result<()> {
        if let Some(record) = &self.record {
            Scratch::new(record.parent().unwrap())?.publish(record, &serde_json::to_vec(&files)?)?;
        }
        self.compiled = files;
        Ok(())
    }
}

#[derive(Clone, Default)]
pub(super) struct Inputs {
    target: Build,
    runtime: Set,
    subset: Option<(&'static str, Set)>,
    companion: Option<Build>,
}

impl Inputs {
    pub fn recorded(&self) -> bool {
        std::iter::once(&self.target).chain(&self.companion)
            .all(|b| b.recorded().is_some_and(|files| files == b.compiled))
    }

    pub fn files(&self) -> Set {
        self.target.files().chain(&self.runtime)
            .chain(self.subset.iter().flat_map(|(_, files)| files))
            .chain(self.companion.iter().flat_map(Build::files)).cloned().collect()
    }

    pub fn addon_files(&self, repo: &Repo) -> Vec<PathBuf> {
        self.target.files().chain(&repo.tocs)
            .filter(|p| !p.starts_with("addon/") || p.ends_with(".toc"))
            .map(PathBuf::from).collect()
    }

    pub fn addon_key(&self, name: &str, repo: &Repo) -> Option<[u8; 32]> {
        hash_suite_inputs(name, self.addon_files(repo), &[0; 32], None, repo.hasher())
    }

    pub fn compiled(&self) -> Set {
        self.target.files().cloned().collect()
    }

    pub fn companion(&self) -> Set {
        self.companion.iter().flat_map(Build::files).cloned().collect()
    }

    pub fn subset(&self) -> Option<&'static str> {
        self.subset.as_ref().map(|(part, _)| *part)
    }

    // A declared subset already routes its own reads (including the repository ownership scan).
    pub fn loaded(&self, tests: &[super::evidence::Test]) -> Set {
        use super::evidence::Input;
        tests.iter().flat_map(|test| {
            let subset = self.subset.as_ref().filter(|(cmd, _)| super::matches_filter(cmd, &test.name));
            test.evidence.files.iter().filter_map(move |(path, input)| {
                (path.starts_with("addon/") && matches!(input, Input::Data(_) | Input::Lua(..))
                    && !subset.is_some_and(|(_, files)| files.contains(path))).then(|| path.clone())
            })
        }).collect()
    }

    pub fn addons(&mut self, loaded: Set) {
        for file in loaded {
            if let Some((name, _)) = file.strip_prefix("addon/").and_then(|p| p.split_once('/'))
            {
                self.runtime.insert(format!("addon/{name}/{name}.toc"));
            }
            self.runtime.insert(file);
        }
    }
}

pub(super) struct Repo {
    root: PathBuf,
    files: Set,
    tocs: Set,
    cache: PathBuf,
    targets: HashMap<(String, bool), Set>,
    builds: HashMap<String, Build>,
    suites: HashMap<String, Inputs>,
    hasher: FileHasher,
}

fn build(name: &str) -> &str {
    if name == ORCH_STACK { ORCH_STACK_BUILD } else { name.split_once(" -- ").map_or(name, |(cmd, _)| cmd) }
}

fn workspace(cmd: &str) -> &Path {
    let mut args = cmd.split_whitespace();
    let manifest = args.find(|&a| a == "--manifest-path").and_then(|_| args.next()).unwrap_or("Cargo.toml");
    Path::new(manifest).parent().unwrap()
}

impl Repo {
    pub fn hasher(&self) -> &FileHasher { &self.hasher }

    pub fn new(root: &Path, cache: PathBuf, changed: &Set) -> Result<Self> {
        let mut files: Set = source::git_at(root, &["ls-files", "-z", "--cached", "--others", "--exclude-standard"])?
            .split_terminator('\0').map(String::from).collect();
        files.extend(changed.iter().cloned());
        let tocs = files.iter().filter(|p| p.starts_with("addon/") && p.ends_with(".toc")).cloned().collect();
        Ok(Self { root: std::path::absolute(root)?, files, tocs, cache, targets: HashMap::new(), suites: HashMap::new(), hasher: FileHasher::default(), builds: HashMap::new() })
    }

    fn paths<'a>(&'a self, prefix: &'a str) -> impl Iterator<Item = &'a String> {
        self.files.range(prefix.to_owned()..).take_while(move |p| p.starts_with(prefix))
    }

    fn target(&mut self, root: &str, test: bool) -> Result<&Set> {
        let key = (root.to_owned(), test);
        if let std::collections::hash_map::Entry::Vacant(e) = self.targets.entry(key.clone()) {
            let mut files = Set::from([root.to_owned()]);
            rust::visit_target(&self.root, root, test, |path, text| {
                files.insert(source::slash(path));
                files.extend(rust::includes(path, text));
            })?;
            e.insert(files);
        }
        Ok(&self.targets[&key])
    }

    // Discover Cargo entry points even before their first build and after additions/removals.
    fn roots(&self, cmd: &str, dirs: &Set) -> Result<Vec<(String, bool)>> {
        let base = workspace(cmd);
        let args: Vec<_> = cmd.split_whitespace().collect();
        let all = !args.iter().any(|a| matches!(*a, "--bin" | "--lib" | "--test" | "--example"));
        let selected = |kind, name: &str| all || args.windows(2).any(|w| w == [kind, name]);
        let mut roots = Vec::new();
        let tests = args.contains(&"test");
        let mut members = Set::from([source::slash(base)]);
        if args.contains(&"--workspace") {
            let manifest: toml::Table = source::read(self.root.join(base).join("Cargo.toml"))?.parse()?;
            for member in manifest["workspace"]["members"].as_array().context("missing members")? {
                members.insert(source::slash(&base.join(member.as_str().context("invalid member")?)));
            }
        }
        for dir in dirs {
            let member = members.contains(dir);
            let dir = Path::new(dir);
            let add = |roots: &mut Vec<_>, path: &str, test| {
                let file = source::slash(&dir.join(path));
                if self.files.contains(&file) || self.root.join(&file).is_file() { roots.push((file, test)); }
            };
            add(&mut roots, "src/lib.rs", member && tests && (all || args.contains(&"--lib")));
            if !member { continue }
            add(&mut roots, "src/main.rs", tests && (all || args.contains(&"--bin")));
            let prefix = source::slash(&dir.join("tests"));
            for file in self.paths(&prefix) {
                if let Some(path) = file.strip_prefix(&prefix).and_then(|s| s.strip_prefix('/'))
                    && let Some(name) = path.strip_suffix("/main.rs").or_else(|| path.strip_suffix(".rs"))
                    && !name.contains('/') && tests && selected("--test", name)
                {
                    roots.push((file.clone(), true));
                }
            }
            for sub in ["src/bin", "examples"] {
                let path = dir.join(sub);
                for file in self.paths(&source::slash(&path)).map(Path::new).filter(|p| p.parent() == Some(&path) && p.extension().is_some_and(|e| e == "rs")) {
                    let name = file.file_stem().unwrap().to_str().unwrap();
                    if sub == "src/bin" {
                        if selected("--bin", name) || args.contains(&"--test") {
                            roots.push((source::slash(file), tests && selected("--bin", name)));
                        }
                    } else if selected("--example", name) {
                        roots.push((source::slash(file), false));
                    }
                }
            }
        }
        Ok(roots)
    }

    fn compiled(&mut self, name: &str) -> Result<Build> {
        let cmd = build(name);
        if let Some(files) = self.builds.get(cmd) { return Ok(files.clone()) }
        let base = workspace(cmd);
        let mut files = Set::from([source::slash(&base.join("Cargo.lock"))]);
        if self.files.contains("rust-toolchain.toml") { files.insert("rust-toolchain.toml".into()); }
        let dirs = rust::crate_roots_with_dev(&self.root.join(base).join("Cargo.toml"), cmd.starts_with("cargo test"))?
            .into_iter().map(|p| Path::new(&p).strip_prefix(&self.root).map(source::slash).unwrap_or(p)).collect::<Set>();
        for dir in &dirs {
            let dir = Path::new(&dir);
            files.insert(source::slash(&dir.join("Cargo.toml")));
            let script = source::slash(&dir.join("build.rs"));
            if self.files.contains(&script) || self.root.join(&script).is_file() {
                files.extend(self.target(&script, false)?.iter().cloned());
            }
        }
        match base.to_str().unwrap() {
            "" => { files.insert("addon/Harvest/Model.lua".into()); }
            "crates/wc-nav" => self.expand(&mut files, &["crates/wc-nav/cpp/rcbake_lib.cpp",
                "crates/wc-nav/recast/Source/*.cpp", "crates/wc-nav/recast/Include/*"]),
            "crates/wowsim-core" => self.expand(&mut files, &["crates/wowsim-core/lua/src/*.h"]),
            _ => {}
        }
        let mut inputs = Build { config: files, ..Default::default() };
        for (root, test) in self.roots(cmd, &dirs)? {
            inputs.compiled.extend(self.target(&root, test)?.iter().cloned());
        }
        let sources = inputs.compiled.iter().filter(|p| p.ends_with(".rs"))
            .chain(&inputs.config).map(PathBuf::from).collect();
        inputs.record = hash_suite_inputs(cmd, sources, &[0; 32], None, &self.hasher)
            .map(|key| self.cache.join(format!("rust-{}.json", blake3::Hash::from(key).to_hex())));
        if let Some(deps) = inputs.recorded() {
            inputs.compiled = deps;
        }
        self.builds.insert(cmd.into(), inputs.clone());
        Ok(inputs)
    }

    fn expand(&self, out: &mut Set, patterns: &[&str]) {
        for pattern in patterns {
            if !pattern.contains('*') {
                out.insert((*pattern).into());
                continue;
            }
            let glob = glob::Pattern::new(pattern).unwrap();
            let prefix = pattern.split_once('*').unwrap().0;
            out.extend(self.paths(prefix).filter(|p| glob.matches(p)).cloned());
        }
    }
}

const WORKSPACE_PARTS: &[&str] = &[
    WORKSPACE_LINK, WORKSPACE_AGENT, WORKSPACE_MARKET, WORKSPACE_HARVEST, WORKSPACE_ITEMS,
    COMPENDIUM_INT,
];

impl Repo {
    fn runtime(&self, name: &str, files: &mut Set) -> Result<()> {
        let mut add = |patterns: &[&str]| self.expand(files, patterns);
        match name {
            DEV_UNIT => {
                add(&["docs/api-1.60.1.txt", "docs/api-1.60.1-signatures.txt", "docs/api-surface.tsv",
                    "docs/api-surface.md", "docs/api-wiki-tags.tsv", "docs/api-useful.md"]);
                for dir in crate::lua::HANDLERS { add(&[&format!("{dir}/*.lua")]); }
                files.extend(crate::coverage::PROBE_SOURCES.iter().map(|file| format!("addon/{file}")));
                files.extend(suites::shipped_tools().filter(|p| p.ends_with(".py") || p.ends_with("requirements.txt")).map(String::from));
            }
            CLI => add(&["addon/*.lua", "addon/*.toc", "src/*.rs", "crates/*/src/*.rs", "tools/*.py"]),
            ORCH => add(&["crates/wc-orch/tests/fixtures/running-work.json"]),
            SHIPPING => {
                add(&["packaging/shipped.ps1", "packaging/addons.ps1", "addon/*.toc"]);
                let mut hash = blake3::Hasher::new();
                hash.update(source::git_at(&self.root, &["ls-files", "-z"])?.as_bytes());
                for file in files.iter().map(String::as_str).chain(["crates/wc-dev/src/shipping.rs"]) {
                    super::hash_optional_file(&mut hash, file, &self.root.join(file), self.hasher())
                        .with_context(|| format!("cannot hash {file}"))?;
                }
                let key = hash.finalize();
                let paths: Vec<String> = match crate::memo::load("shipping", key.as_bytes()) {
                    Some(paths) => paths,
                    None => {
                        let paths = crate::shipping::files(&self.root)?;
                        crate::memo::save("shipping", key.as_bytes(), &paths);
                        paths
                    }
                };
                files.extend(paths);
            }
            WORKSPACE => {
                add(&["packaging/*.ps1", "THIRD-PARTY-LICENSES/*", "README.md",
                    "addon/*.toc", "crates/setup/Cargo.toml", "crates/setup/src/*.rs", "crates/wc-dev/Cargo.lock",
                    "crates/wowsim-core/src/bin/storyboard/draft.json"]);
            }
            WORKSPACE_LINK => add(&["src/stream/channel/*.lua", "addon/WowCompanion/Startup.lua",
                "addon/WowCompanion/Perf.lua", "addon/WowCompanion_Link/Catalog.lua", "addon/WowCompanion_Link/Wire.lua",
                "addon/WowCompanion_Link/Inflate.lua", "addon/WowCompanion_Link/StreamDecode.lua", "addon/WowCompanion_Link/Stream.lua",
                "addon/WowCompanion_Link/Link.lua", "addon/WowCompanion_Link/Strip.lua", "addon/WowCompanion_Link/CompanionSettings.lua",
                "addon/WowCompanion_Link/Conversations.lua", "addon/WowCompanion_Agent/JobsModel.lua", "addon/WowCompanion_Agent/TaintAudit.lua"]),
            WORKSPACE_AGENT => {
                add(&["tools/channel_traces/*.json", "agent/*", "integrations/*", "packaging/shipped.ps1", "packaging/addons.ps1",
                    "addon/WowCompanion_Agent/AgentStore.lua", "addon/WowCompanion_Agent/JobsModel.lua", "addon/WowCompanion_Agent/Agent.lua",
                    "addon/WowCompanion_Agent/Sandbox.lua", "addon/WowCompanion_Agent/Steps.lua", "addon/WowCompanion_Agent/Export.lua",
                    "addon/WowCompanion_Panels/Panel.lua"]);
                files.extend(suites::shipped_docs().map(String::from));
            }
            WORKSPACE_MARKET => add(&["addon/WowCompanion_Market/Coins.lua", "addon/WowCompanion_Market/Stats.lua",
                "addon/WowCompanion_Market/Market.lua", "addon/WowCompanion_Counter/AuctionBuy.lua"]),
            WORKSPACE_HARVEST => add(&["addon/Harvest/Model.lua"]),
            WORKSPACE_ITEMS | COMPENDIUM_INT => {
                add(&["addon/Compendium_Professions/Data.lua", "addon/Harvest_Checklist/Claims.lua", "addon/WowCompanion_Items/Availability.lua"]);
                let dirs: &[&str] = if name == WORKSPACE_ITEMS {
                    &["Compendium_EGLink"]
                } else {
                    add(&["tests/compendium_rust_golden.json", "addon/Harvest_Checklist/Sources.lua", "addon/Harvest_Checklist/Find.lua",
                        "addon/WowCompanion_Items/Items.lua"]);
                    &["Compendium_EGLink", "Compendium_DropTables", "WowCompanion_Items"]
                };
                for dir in dirs {
                    let toc = format!("addon/{dir}/{dir}.toc");
                    let path = self.root.join(&toc);
                    files.insert(toc);
                    if !path.try_exists()? { continue; }
                    for line in source::read(path)?.lines() {
                        if line.ends_with(".lua") && (name == COMPENDIUM_INT || line.starts_with("Data_Init_") || line.starts_with("Data_trainer_")) {
                            files.insert(format!("addon/{dir}/{line}"));
                        }
                    }
                }
            }
            NAVIGATION => add(&["addon/WowCompanion/Startup.lua", "addon/WowCompanion/Nav.lua",
                "addon/WowCompanion_Pins/Pins.lua", "addon/WowCompanion_Pins/Route.lua",
                "addon/Harvest_Checklist/Grid.lua", "addon/Harvest_Checklist/Places.lua",
                "addon/WowCompanion_Travel/Travel.lua", "addon/WowCompanion_Travel/TravelData.lua",
                "addon/WowCompanion_Travel/Plan.lua"]),
            NAV_CORE => add(&["addon/WowCompanion/Background.lua", "addon/WowCompanion_Nav/Arrow.lua",
                "addon/WowCompanion_Travel/Walk.lua", "addon/WowCompanion/Providers/Nav.lua",
                "addon/Harvest/Model.lua", "addon/Harvest_Checklist/Sources.lua",
                "addon/Harvest_Checklist/BookStore.lua", "addon/Harvest_Checklist/Records.lua",
                "addon/WowCompanion_Walk*/Map.lua", "addon/WowCompanion_Walk*/Tiles.lua"]),
            NAV_TRAVEL => add(&["addon/WowCompanion_Travel/Travel.lua", "addon/WowCompanion_Travel/TravelData.lua"]),
            WOWSIM_UNIT => add(&["crates/wowsim-core/host_apis.txt", "addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"]),
            ADDONS => add(&["tools/channel_traces/*.json"]),
            AGENT => add(&["agent/*.md", "tools/preview.py", "tools/panel_contract.txt", "docs/ui-style.md",
                "docs/proposals/agent-panel.md", "crates/wowsim-core/tests/agent/*.lua"]),
            MARKET => add(&["agent/*.md", "docs/proposals/ah-trading.md", "crates/wowsim-core/tests/market/*.lua"]),
            MARKET_TOOLS => {
                files.extend(ownership::files(&self.root, fs::read_dir, |p| p.is_dir())?.iter().map(|path| source::slash(path)));
            }
            CHECKLIST => add(&["tools/data_coverage_allow.txt", "src/mcp/live/place.lua",
                "crates/wowsim-core/tests/checklist/*.lua"]),
            CLIENT | WOWSIM_UI => add(&["docs/trials/market-search-trial.lua", "docs/trials/market-search.md", "docs/ui-taste.json"]),
            _ => {}
        }
        Ok(())
    }

    pub fn inputs(&mut self, name: &str) -> Result<Inputs> {
        if let Some(inputs) = self.suites.get(name) { return Ok(inputs.clone()); }
        let mut inputs = Inputs::default();
        if name != LINT && self.root.join(workspace(build(name))).join("Cargo.toml").is_file() {
            inputs.target = self.compiled(name)?;
            if needs_binary(name) { inputs.companion = Some(self.compiled(BINARY)?); }
            self.runtime(name, &mut inputs.runtime)?;
            if name == WORKSPACE {
                for part in WORKSPACE_PARTS {
                    inputs.runtime.extend(self.inputs(part)?.runtime);
                }
            }
            // A filtered check covers its own reads only. A file can also be read by other
            // tests in the same binary, for example a Lua source loaded by a market scenario.
            let subset = match name {
                MARKET => Some(MARKET_TOOLS),
                NAV_CORE => Some(NAVIGATION),
                AGENT => Some(AGENT_PERM),
                _ => None,
            };
            if let Some(part) = subset {
                inputs.subset = Some((part, self.inputs(part)?.runtime));
            }
            self.suites.insert(name.into(), inputs.clone());
        }
        Ok(inputs)
    }

    pub fn affected(&mut self, changed: &Set, loaded: impl Fn(&str, &Inputs, &Repo) -> Option<Set>) -> Result<Vec<&'static str>> {
        if changed.is_empty() { return Ok(vec![]); }
        let mut checks = vec![LINT];
        let workspace = self.inputs(WORKSPACE)?.files();
        let mut remaining: Set = changed.intersection(&workspace).cloned().collect();
        if !remaining.is_empty() {
            let mut parts = vec![];
            for &part in WORKSPACE_PARTS {
                let paths = self.inputs(part)?.runtime;
                if !paths.is_disjoint(changed) {
                    remaining.retain(|p| !paths.contains(p));
                    parts.push(part);
                }
            }
            if remaining.is_empty() { checks.extend(parts); } else { checks.push(WORKSPACE); }
        }
        for name in [DEV_UNIT, SHIPPING, CLI, suites::TICKETS, ORCH, ORCH_STACK, NAV_CORE, NAV_TRAVEL, suites::SETUP]
            .into_iter().chain(WOWSIM_ALL)
        {
            let mut inputs = self.inputs(name)?;
            if suites::WOWSIM_ADDON_SUITES.contains(&name) && changed.iter().any(|p| p.starts_with("addon/")) {
                let files = loaded(name, &inputs, self).unwrap_or_else(|| self.addon_candidates());
                inputs.addons(files);
            }
            if inputs.target.files().any(|p| changed.contains(p)) || !inputs.runtime.is_disjoint(changed) {
                checks.push(name);
                continue;
            }
            let companion = inputs.companion.iter().flat_map(Build::files).any(|p| changed.contains(p));
            match inputs.subset {
                Some((part, paths)) if companion || !paths.is_disjoint(changed) => checks.push(part),
                None if companion => checks.push(name),
                _ => {}
            }
        }
        Ok(checks)
    }

    fn addon_candidates(&self) -> Set {
        self.files.iter().filter(|p| p.starts_with("addon/") && p[6..].contains('/')).cloned().collect()
    }
}

// Cargo reports the actual artifacts of this invocation, including fresh dependencies.
// Never scan deps/ for a matching filename. Old profiles and unrelated targets coexist there.
fn dep_info(base: &Path, info: &Path, files: &mut Set) -> Result<()> {
    let text = fs::read_to_string(info).with_context(|| info.display().to_string())?;
    for file in fresh::inputs(base, &text)? {
        let file = source::relative(&file)?;
        if !file.components().any(|c| c.as_os_str() == "target") {
            files.insert(source::slash(&file));
        }
    }
    Ok(())
}

impl Inputs {
    pub fn record(&mut self, name: &str, log: &Path) -> Result<()> {
        if self.target.record.is_none() { return Ok(()) }
        let base = workspace(build(name));
        let mut files = Set::new();
        if name == ORCH_STACK {
            for exe in super::STACK_EXES {
                dep_info(base, &Path::new(exe).with_extension("d"), &mut files)?;
            }
        } else {
            for line in fs::read(log)?.split(|&b| b == b'\n') {
                let Ok(msg) = serde_json::from_slice::<serde_json::Value>(line) else { continue };
                if msg["reason"] != "compiler-artifact" { continue; }
                if !msg["package_id"].as_str().context("missing package ID")?.starts_with("path+") { continue; }
                let kind = msg["target"]["kind"][0].as_str().context("missing target kind")?;
                if kind == "custom-build" { continue; }
                let artifact = Path::new(msg["filenames"][0].as_str().context("missing artifact")?);
                let info = if kind == "bin" && msg["profile"]["test"] == false {
                    let name = msg["target"]["name"].as_str().context("missing target name")?.replace('-', "_");
                    artifact.parent().unwrap().join("deps").join(name).with_extension("d")
                } else if kind == "lib" && msg["profile"]["test"] == false {
                    let stem = artifact.file_stem().and_then(|s| s.to_str()).context("missing library name")?;
                    artifact.with_file_name(stem.strip_prefix("lib").unwrap_or(stem)).with_extension("d")
                } else {
                    artifact.with_extension("d")
                };
                dep_info(base, &info, &mut files)?;
            }
        }
        ensure!(!files.is_empty(), "no local Cargo dep-info for {name}");
        self.target.save(files)?;
        if let Some(companion) = &mut self.companion && super::prepare_fresh(BINARY) {
            let mut binary = Set::new();
            let exe = Path::new(suites::COMPANION_PATH);
            dep_info(Path::new(""), &exe.with_extension("d"), &mut binary)?;
            companion.save(binary)?;
        }
        Ok(())
    }
}
