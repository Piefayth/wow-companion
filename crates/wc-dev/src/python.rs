//! One Python AST supplies imports and intra-tools dependency violations.
use crate::{
    graph::{Graph, Set, cycles, join},
    source,
};
use anyhow::Result;
use rayon::prelude::*;
use rustpython_ast::{self as ast, Fold, Stmt, text_size::TextRange};
use rustpython_parser::Parse;
use std::{collections::BTreeMap, path::Path};

#[derive(Default)]
struct Scan {
    imports: Vec<(String, String)>,
    from: Vec<(usize, String, Vec<String>)>,
}

impl Fold<TextRange> for Scan {
    type TargetU = TextRange;
    type Error = std::convert::Infallible;
    type UserContext = ();
    fn will_map_user(&mut self, _: &TextRange) {}
    fn map_user(&mut self, r: TextRange, _: ()) -> Result<TextRange, Self::Error> {
        Ok(r)
    }

    fn fold_stmt(&mut self, mut node: Stmt) -> Result<Stmt, Self::Error> {
        match &mut node {
            Stmt::Import(i) => {
                for a in &i.names {
                    let bound = a
                        .asname
                        .as_ref()
                        .map_or_else(|| a.name.split('.').next().unwrap(), |s| s.as_str());
                    self.imports.push((a.name.to_string(), bound.to_owned()));
                }
            }
            Stmt::ImportFrom(i) => self.from.push((
                i.level.map_or(0, |n| n.to_usize()),
                i.module
                    .as_ref()
                    .map(ToString::to_string)
                    .unwrap_or_default(),
                i.names.iter().map(|a| a.name.to_string()).collect(),
            )),
            _ => {}
        }
        ast::fold::fold_stmt(self, node)
    }
}

fn parse(src: &str, name: &str) -> Result<Scan> {
    let mut scan = Scan::default();
    let body = ast::Suite::parse(src.trim_start_matches('\u{feff}'), name)?;
    for stmt in body {
        scan.fold_stmt(stmt).unwrap();
    }
    Ok(scan)
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
pub struct Tools {
    pub graph: Graph,
    pub violations: Set,
}

pub fn scan() -> Result<Tools> {
    crate::memo::batch("python", source::files("tools", "py")?, |files| {
        let paths: BTreeMap<_, _> = files
            .iter()
            .map(|(p, text)| {
                (
                    source::slash(&p.strip_prefix("tools").unwrap().with_extension("")),
                    text,
                )
            })
            .collect();
        let results: Vec<_> = paths
            .par_iter()
            .map(|(name, src)| {
                let parsed = parse(src, name)?;
                let resolve = |module: &str| {
                    let slash = module.replace('.', "/");
                    let local = Path::new(name).parent()?.join(&slash);
                    [
                        slash.clone(),
                        format!("{slash}/__init__"),
                        source::slash(&local),
                    ]
                    .into_iter()
                    .find(|p| paths.contains_key(p))
                    .filter(|p| p != name)
                };
                let mut imported = Set::new();
                let mut aliases = Graph::new();
                for (module, alias) in parsed.imports {
                    if let Some(target) = resolve(&module) {
                        aliases.entry(target).or_default().insert(alias);
                    }
                }
                for (level, module, names) in parsed.from {
                    let mut base = module;
                    if level > 0 {
                        let parts: Vec<_> = name.split('/').collect();
                        base = format!(
                            "{}.{}",
                            parts[..parts.len().saturating_sub(level)].join("."),
                            base
                        )
                        .trim_end_matches('.')
                        .into();
                    }
                    imported.extend(resolve(&base));
                    for sub in names {
                        if sub != "*" {
                            imported.extend(resolve(&format!("{base}.{sub}")));
                        }
                    }
                }
                let mut violations = Set::new();
                for (target, bound) in aliases {
                    if !imported.insert(target.clone()) || target == "game" {
                        continue;
                    }
                    let mut attrs = Set::new();
                    for alias in bound {
                        for m in src.match_indices(&format!("{alias}.")) {
                            if m.0 != 0 && src[..m.0].chars().next_back().is_some_and(crate::word) {
                                continue;
                            }
                            let attr = src[m.0 + m.1.len()..]
                                .split(|c| !crate::word(c))
                                .next()
                                .unwrap();
                            if !attr.is_empty() {
                                attrs.insert(attr.to_owned());
                            }
                        }
                    }
                    if !attrs.is_empty()
                        && attrs.iter().all(|s| {
                            s.chars().any(char::is_uppercase) && !s.chars().any(char::is_lowercase)
                        })
                    {
                        violations.insert(format!(
                            "constants {name} -> {target} ({})",
                            join(&attrs, ", ")
                        ));
                    }
                }
                Ok((name.clone(), imported, violations))
            })
            .collect::<Result<_>>()?;
        let mut tools = Tools::default();
        for (name, imports, violations) in results {
            tools.graph.insert(name.clone(), imports);
            tools.violations.extend(violations);
        }
        tools.violations.extend(
            cycles(&tools.graph)
                .into_iter()
                .map(|s| format!("cycle tools {s}")),
        );
        Ok(tools)
    })
}

#[test]
fn parses_imports_and_relative_from_imports() {
    let src = "\"doc\"\nimport a.b as c\nclass X:\n 'class'\n async def f(x='default'):\n  'doc'\n  from ..w import (a, b)\n  return 'a' '.lua'\n";
    let s = parse(src, "test").unwrap();
    assert_eq!(s.imports, [("a.b".into(), "c".into())]);
    assert_eq!(s.from, [(2, "w".into(), vec!["a".into(), "b".into()])]);
}
#[test]
fn shipped_imports_and_requirements() -> Result<()> {
    use std::fs;
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let manifest = fs::read_to_string(root.join("packaging/shipped.ps1"))?;
    let shipped: Set = regex::Regex::new(r#""tools/([\w/]+)\.py""#)?
        .captures_iter(&manifest)
        .map(|m| m[1].to_owned())
        .collect();
    assert!(!shipped.is_empty());
    // Explicit classification keeps this check independent of the installed interpreter.
    let stdlib = "argparse collections contextlib csv ctypes datetime errno fcntl importlib json math msvcrt multiprocessing os pathlib re resource runpy subprocess sys tempfile threading time uuid _winapi";
    let mut needed = Set::new();
    for tool in &shipped {
        let src = fs::read_to_string(root.join(format!("tools/{tool}.py")))?;
        let scan = parse(&src, tool)?;
        for module in
            scan.imports
                .into_iter()
                .map(|(name, _)| name)
                .chain(scan.from.into_iter().map(|(level, name, _)| {
                    assert_eq!(level, 0);
                    name
                }))
        {
            let name = module.split('.').next().unwrap();
            if shipped.contains(name) || stdlib.split_whitespace().any(|m| m == name) {
                continue;
            }
            match name {
                "PIL" => {
                    needed.insert("pillow".to_owned());
                }
                _ => panic!("{tool} imports missing or unclassified module {module}"),
            }
        }
    }
    let requirements = fs::read_to_string(root.join("tools/requirements.txt"))?;
    let listed: Set = requirements
        .lines()
        .map(str::trim)
        .filter(|s| !s.is_empty() && !s.starts_with('#'))
        .map(|s| {
            s.split(['<', '>', '=', '!', '~', ';', ' ', '['])
                .next()
                .unwrap()
                .to_lowercase()
        })
        .collect();
    assert_eq!(needed, listed);
    Ok(())
}
