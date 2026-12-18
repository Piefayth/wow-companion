//! Report dependency graphs and the same Cargo targets as changed verification.
use crate::{
    Index,
    addons::{Addon, Addons},
    graph::{Graph, Set, dependents, join},
    rust, source, suites,
};
use anyhow::Result;
use serde::Serialize;
use std::path::Path;

pub fn paths(mut files: Vec<String>, git: bool, base: Option<&str>) -> Result<Set> {
    if git || base.is_some() {
        files.extend(suites::changed_paths(Path::new("."), base, None)?.1)
    }
    files
        .into_iter()
        .filter(|f| !f.trim().is_empty())
        .map(|f| Ok(source::slash(&source::relative(Path::new(&f))?)))
        .collect()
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
    tests: Vec<&'static str>,
    cargo_filters: Vec<String>,
}
fn consumers(
    parts: &Addons,
    changed: &Set,
    send: fn(&Addon) -> &Set,
    listen: fn(&Addon) -> &Set,
) -> Graph {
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

fn affects_shipping_index(f: &str) -> bool {
    (f.starts_with("addon/") && f.ends_with(".toc"))
        || matches!(
            f,
            "README.md"
                | "CONTRIBUTING.md"
                | "LICENSE"
                | "docs/shipping.md"
                | "docs/game-code-rules.md"
                | "docs/taint-model.md"
                | "docs/third-party/ImprovedForever-notes.md"
        )
        || f.starts_with("agent/")
        || f.starts_with("integrations/")
        || f.starts_with("packaging/")
        || f.starts_with("THIRD-PARTY-LICENSES/")
        || f.starts_with("assets/")
}

impl Impact {
    pub fn print(&self, json: bool) -> Result<()> {
        if json {
            println!("{}", serde_json::to_string_pretty(self)?);
            return Ok(());
        }
        println!(
            "Impact for {} file(s): {}",
            self.files.len(),
            join(&self.files, ", ")
        );
        let list = |label: &str, values: &Set| {
            if !values.is_empty() {
                println!("  {label}: {}", join(values, ", "))
            }
        };
        list("Addons", &self.addons);
        list("Reverse .toc dependents", &self.addon_dependents);
        for (label, g) in [
            ("Bus (WC.Send -> :On)", &self.bus_consumers),
            (
                "Capabilities (WC.Provide -> WC.Use/Has)",
                &self.capability_consumers,
            ),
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
            println!(
                "  Shipping index: AFFECTED (run packaging/index.ps1 + wc-dev cargo test the_shipping_index_is_current)"
            );
        }
        if !self.linters.is_empty() {
            println!("  Linters: {}", self.linters.join(" "));
        }
        for test in &self.tests {
            println!("  {test}")
        }
        if !self.cargo_filters.is_empty() {
            println!("  Cargo filters: {}", self.cargo_filters.join(", "));
        }
        Ok(())
    }
}

pub fn analyze(index: &Index, files: Set) -> Impact {
    let rust_includes = rust::included_files(Path::new("src")).unwrap_or_default();
    let mut result = Impact {
        tests: suites::affected_cargo_suites(&files),
        files,
        ..Default::default()
    };
    let mut lua = false;
    let mut lint_deps = false;
    for f in &result.files {
        if let Some(mods) = rust_includes.get(f) {
            result.rust_modules.extend(mods.iter().cloned());
        }
        if affects_shipping_index(f) {
            result.shipping_index_affected = true;
        }
        if matches!(f.as_str(), "tools/deps_known.txt" | "tools/seams_known.txt") {
            lint_deps = true;
        }
        let parts: Vec<_> = f.split('/').collect();
        match parts.as_slice() {
            ["addon", name, ..] => {
                if index.addons.parts.contains_key(*name) {
                    result.addons.insert(name.to_string());
                }
                lua |= f.ends_with(".lua");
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
            _ => {}
        }
    }

    result.addon_dependents = dependents(&index.addons.graph, &result.addons);
    result.rust_dependents = dependents(&index.rust, &result.rust_modules);
    result.tool_dependents = dependents(&index.tools.graph, &result.tool_modules);
    result.bus_consumers = consumers(&index.addons, &result.addons, |a| &a.sends, |a| &a.listens);
    result.capability_consumers =
        consumers(&index.addons, &result.addons, |a| &a.provides, |a| &a.uses);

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
        result
            .cargo_filters
            .push("the_shipping_index_is_current".into());
    }
    result
}
