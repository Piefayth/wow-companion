//! One Python AST supplies imports and executable string literals.
use crate::{
    graph::{Graph, Set, cycles, join},
    source,
};
use anyhow::Result;
use rayon::prelude::*;
use rustpython_ast::{self as ast, Constant, Expr, Fold, Stmt, text_size::TextRange};
use rustpython_parser::Parse;
use std::{collections::BTreeMap, path::Path};

#[derive(Default)]
struct Scan {
    imports: Vec<(String, String)>,
    from: Vec<(usize, String, Vec<String>)>,
    strings: Vec<String>,
}

fn skip_doc(body: &mut Vec<Stmt>) {
    if let Some(Stmt::Expr(e)) = body.first() {
        if matches!(&*e.value,Expr::Constant(c) if matches!(c.value,Constant::Str(_))) {
            body.remove(0);
        }
    }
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
            Stmt::FunctionDef(f) => skip_doc(&mut f.body),
            Stmt::AsyncFunctionDef(f) => skip_doc(&mut f.body),
            Stmt::ClassDef(f) => skip_doc(&mut f.body),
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
                i.module.as_ref().map(ToString::to_string).unwrap_or_default(),
                i.names.iter().map(|a| a.name.to_string()).collect(),
            )),
            _ => {}
        }
        ast::fold::fold_stmt(self, node)
    }
    fn fold_expr_constant(&mut self, mut node: ast::ExprConstant) -> Result<ast::ExprConstant, Self::Error> {
        if let Constant::Str(s) = &mut node.value {
            self.strings.push(std::mem::take(s))
        }
        Ok(node)
    }
}

fn parse(src: &str, name: &str) -> Result<Scan> {
    let mut scan = Scan::default();
    let mut body = ast::Suite::parse(src.trim_start_matches('\u{feff}'), name)?;
    skip_doc(&mut body);
    for stmt in body {
        scan.fold_stmt(stmt).unwrap();
    }
    Ok(scan)
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
pub struct Tools {
    pub lua: Set,
    pub graph: Graph,
    pub tokens: Graph,
    pub mentions: Graph,
    pub violations: Set,
}

pub fn addon_paths() -> &'static regex::Regex {
    re!(r"addon[/\\]([A-Za-z0-9_]+)(?:[/\\]([A-Za-z0-9_.-]+\.(?:lua|toc)))?")
}

pub fn scan() -> Result<Tools> {
    scan_dir(Path::new("tools"))
}

pub fn scan_dir(dir: &Path) -> Result<Tools> {
    crate::memo::batch("python", source::files(dir, "py")?, |files| {
        let paths: BTreeMap<_, _> = files
            .iter()
            .map(|(p, text)| {
                (
                    source::slash(&p.strip_prefix(dir).unwrap().with_extension("")),
                    text,
                )
            })
            .collect();
        let results: Vec<_> = paths
            .par_iter()
            .map(|(name, src)| {
                let parsed = parse(src, name)?;
                let lua = parsed.imports.iter().any(|(s, _)| s == "lupa" || s.starts_with("lupa."))
                    || parsed.from.iter().any(|(_, s, _)| s == "lupa" || s.starts_with("lupa."));
                let resolve = |module: &str| {
                    let slash = module.replace('.', "/");
                    let local = Path::new(name).parent()?.join(&slash);
                    [slash.clone(), format!("{slash}/__init__"), source::slash(&local)]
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
                        base = format!("{}.{}", parts[..parts.len().saturating_sub(level)].join("."), base)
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
                            let attr = src[m.0 + m.1.len()..].split(|c| !crate::word(c)).next().unwrap();
                            if !attr.is_empty() {
                                attrs.insert(attr.to_owned());
                            }
                        }
                    }
                    if !attrs.is_empty()
                        && attrs
                            .iter()
                            .all(|s| s.chars().any(char::is_uppercase) && !s.chars().any(char::is_lowercase))
                    {
                        violations.insert(format!("constants {name} -> {target} ({})", join(&attrs, ", ")));
                    }
                }
                Ok((name.clone(), imported, parsed.strings, violations, lua))
            })
            .collect::<Result<_>>()?;
        let mut tools = Tools::default();
        for (name, imports, literals, violations, lua) in results {
            if lua {
                tools.lua.insert(name.clone());
            }
            tools.graph.insert(name.clone(), imports);
            if name != "wowsim/boot"
                && (name.rsplit('/').next().unwrap().starts_with("test_")
                    || name.starts_with("harness_")
                    || name.starts_with("wowsim/"))
            {
                for literal in literals {
                    for m in addon_paths().captures_iter(&literal) {
                        let mut key = m[1].to_owned();
                        if let Some(rel) = m.get(2).filter(|s| s.as_str().ends_with(".lua")) {
                            key.push('/');
                            key.push_str(rel.as_str());
                        }
                        tools.mentions.entry(key).or_default().insert(name.clone());
                    }
                    let tok = literal.replace('\\', "/");
                    if !tok.contains('/') || tok.ends_with(".lua") {
                        tools.tokens.entry(tok).or_default().insert(name.clone());
                    }
                }
            }
            tools.violations.extend(violations);
        }
        tools
            .violations
            .extend(cycles(&tools.graph).into_iter().map(|s| format!("cycle tools {s}")));
        Ok(tools)
    })
}

#[cfg(test)]
pub fn imports_suite(src: &str, name: &str) -> Result<bool> {
    let scan = parse(src, name)?;
    let suite = |name: &str| name.split('.').any(|part| part.starts_with("test_"));
    Ok(scan.imports.iter().any(|(module, _)| suite(module))
        || scan
            .from
            .iter()
            .any(|(_, module, names)| suite(module) || names.iter().any(|name| suite(name))))
}

#[test]
fn import_and_docstrings() {
    let src = "\"doc\"\nimport a.b as c\nclass X:\n 'class'\n async def f(x='default'):\n  'doc'\n  from ..w import (a, b)\n  return 'a' '.lua'\n";
    let s = parse(src, "test").unwrap();
    assert_eq!(s.imports, [("a.b".into(), "c".into())]);
    assert_eq!(s.from, [(2, "w".into(), vec!["a".into(), "b".into()])]);
    assert_eq!(s.strings, ["default", "a.lua"]);
}
