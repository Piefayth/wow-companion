use crate::{
    Index,
    addons::{Addon, Addons},
    graph::{Graph, Set, closure, dependents, join},
    source,
};
use anyhow::Result;
use serde::Serialize;
use std::path::Path;

pub fn paths(mut files: Vec<String>, git: bool) -> Result<Set> {
    if git {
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
    tests_direct: Set,
    tests_addon: Set,
    tests_tool: Set,
    tests: Set,
    cargo_filters: Vec<String>,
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

impl Impact {
    fn tests(&mut self, index: &Index) {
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
        let mut addon = Set::new();
        for name in &self.addons {
            addon.extend(index.tools.mentions.get(name).into_iter().flatten().cloned());
            addon.extend(index.tools.tokens.get(name).into_iter().flatten().cloned());
        }
        for file in &self.files {
            let Some(sub) = file.strip_prefix("addon/").filter(|p| p.ends_with(".lua")) else {
                continue;
            };
            let Some((name, rel)) = sub.split_once('/') else {
                continue;
            };
            if !self.addons.contains(name) {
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
        if !self.addons.is_disjoint(&parts.companion) {
            addon.extend(
                include_str!("../../../tools/companion_boot.txt")
                    .lines()
                    .map(String::from),
            );
            addon.insert("test_wowsim_fidelity".into());
        }
        if !self.addons.is_disjoint(&parts.controllers) {
            addon.insert("test_wowsim_fidelity".into());
        }
        if !self.addons.is_disjoint(&parts.compatibility) {
            addon.insert("test_wowsim_thirdparty".into());
        }
        for name in index
            .tools
            .graph
            .keys()
            .filter(|s| s.rsplit('/').next().unwrap().starts_with("test_"))
        {
            let deps = closure(&index.tools.graph, name);
            let set = if !direct.is_disjoint(&deps) {
                &mut self.tests_direct
            } else if !addon.is_disjoint(&deps) {
                &mut self.tests_addon
            } else if !self.tool_modules.is_disjoint(&deps) {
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

/// Map changed repository paths to affected Python tool modules (one owner shared
/// between `wc-dev impact` and `wc-dev verify`).
pub fn tool_modules(tools: &crate::python::Tools, files: &Set) -> Set {
    let mut modules = Set::new();
    for f in files {
        let f = f.replace('\\', "/");
        if f.starts_with("crates/wowsim-core/") {
            modules.insert("wowsim/native".into());
        }
        if matches!(f.as_str(), "crates/wowsim-core/src/cbor.lua" | "crates/wowsim-core/src/addons.lua") {
            modules.insert("luagame".into());
        }
        if f == "tools/wowsim/snapshot.lua" {
            modules.insert("wowsim/client".into());
        }
        if f == "tools/input_latency.lua" {
            modules.insert("input_latency".into());
        }
        if let Some(rest) = f.strip_prefix("tools/").and_then(|s| s.strip_suffix(".py")) {
            if tools.graph.contains_key(rest) {
                modules.insert(rest.into());
            }
        }
    }
    modules
}

/// True when any changed path reaches `test` (e.g. `"test_input_latency"`) through
/// the tool-module import graph.
pub fn tool_test_affected(tools: &crate::python::Tools, files: &Set, test: &str) -> bool {
    !tool_modules(tools, files).is_disjoint(&closure(&tools.graph, test))
}

pub fn analyze(index: &Index, files: Set) -> Impact {
    let mut result = Impact {
        files,
        ..Default::default()
    };
    result.tool_modules = tool_modules(&index.tools, &result.files);
    let mut lua = false;
    for f in &result.files {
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
    result.tests(index);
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
    let unrelated = analyze(&index, Set::from(["addon/B/X.lua".into()]));
    assert!(unrelated.tests.is_empty());
    let mut files = Set::from(["tools/helper.py".into()]);
    let tests = Set::from(["tools/test_a.py".into()]);
    assert_eq!(analyze(&index, files.clone()).tests_tool, tests);
    files.insert("addon/A/A.toc".into());
    assert_eq!(analyze(&index, files.clone()).tests_addon, tests);
    files.insert("addon/A/X.lua".into());
    let result = analyze(&index, files);
    assert_eq!(result.tests_direct, tests);
    assert!(result.tests_addon.is_empty() && result.tests_tool.is_empty());
    assert!(result.shipping_index_affected);
}
