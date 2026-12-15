use crate::{
    graph::{Graph, Set, cycles},
    source,
};
use anyhow::Result;
use rayon::prelude::*;
use std::{fs, path::Path};

fn references(raw: &str) -> (Set, Set) {
    let stripped = re!(r"//[^\n]*").replace_all(raw, "");
    let mut text = stripped.into_owned();
    while let Some(m) = re!(r"#\[cfg\(test\)\][^{;]*\{").find(&text) {
        let mut depth = 1;
        let mut end = m.end();
        while depth > 0 && end < text.len() {
            match text.as_bytes()[end] {
                b'{' => depth += 1,
                b'}' => depth -= 1,
                _ => {}
            }
            end += 1;
        }
        text.replace_range(m.start()..end, "");
    }
    let mut refs: Set = re!(r"\bcrate::([A-Za-z_][A-Za-z_0-9]*)")
        .captures_iter(&text)
        .map(|m| m[1].to_owned())
        .collect();
    for m in re!(r"\bcrate::\{").find_iter(&text) {
        let mut depth = 1;
        let mut outer = String::new();
        for c in text[m.end()..].chars() {
            match c {
                '{' => depth += 1,
                '}' => depth -= 1,
                _ if depth == 1 => outer.push(c),
                _ => {}
            }
            if depth == 0 {
                break;
            }
        }
        refs.extend(
            re!(r"(?:^|,)\s*([A-Za-z_][A-Za-z_0-9]*)")
                .captures_iter(&outer)
                .map(|m| m[1].to_owned()),
        );
    }
    let globs = re!(r"(?m)^use ([A-Za-z_][A-Za-z_0-9]*)::\*;")
        .captures_iter(&text)
        .map(|m| m[1].to_owned())
        .collect();
    (refs, globs)
}

fn modules(src: &Path, prefix: &str, files: &[(std::path::PathBuf, String)], all: &mut Graph, errors: &mut Set) {
    let files: Vec<_> = files.iter().filter(|(p, _)| p.starts_with(src)).collect();
    let names: Set = files
        .iter()
        .filter_map(|(p, _)| {
            let rel = p.strip_prefix(src).unwrap();
            let parent = rel.parent()?;
            if parent == Path::new("") {
                Some(rel.file_stem()?.to_string_lossy().into_owned())
            } else if rel.file_name()? == "mod.rs" && parent.components().count() == 1 {
                Some(source::slash(parent))
            } else {
                None
            }
        })
        .collect();
    let mut graph = Graph::new();
    let scanned: Vec<_> = names
        .par_iter()
        .map(|name| {
            let root = src.join(name);
            let file = root.with_extension("rs");
            let raw = files
                .iter()
                .filter(|(p, _)| *p == file || p.starts_with(&root))
                .map(|(_, s)| s.as_str())
                .collect::<Vec<_>>()
                .join("\n");
            (name, references(&raw))
        })
        .collect();
    for (name, (refs, globs)) in scanned {
        if prefix.is_empty() {
            for r in refs.difference(&names) {
                errors.insert(format!("root rust {name} -> crate::{r}"));
            }
        }
        if globs.contains("super") || globs.contains("crate") || name == "main" && !globs.is_disjoint(&names) {
            errors.insert(format!("glob rust {prefix}{name}"));
        }
        let edges: Set = refs
            .intersection(&names)
            .filter(|r| *r != name && !matches!(r.as_str(), "main" | "lib"))
            .cloned()
            .collect();
        all.insert(
            format!("{prefix}{name}"),
            edges.iter().map(|r| format!("{prefix}{r}")).collect(),
        );
        graph.insert(name.clone(), edges);
    }
    for c in cycles(&graph) {
        let label = prefix.replace('/', ": ");
        errors.insert(format!("cycle rust {label}{c}"));
    }
}

pub fn scan() -> Result<(Graph, Set)> {
    let mut paths = source::files("src", "rs")?;
    let mut crates = Vec::new();
    for item in fs::read_dir("crates")? {
        let folder = item?.path();
        let src = folder.join("src");
        paths.extend(source::files(&src, "rs")?);
        crates.push((src, format!("{}/", folder.file_name().unwrap().to_string_lossy())));
    }
    crate::memo::batch("rust", paths, |files| {
        let mut graph = Graph::new();
        let mut errors = Set::new();
        modules(Path::new("src"), "", files, &mut graph, &mut errors);
        for (src, prefix) in crates {
            modules(&src, &prefix, files, &mut graph, &mut errors);
        }
        Ok((graph, errors))
    })
}

#[test]
fn use_tree_and_test_block() {
    let (refs, globs) =
        references("use crate::{x::{y,z},a}; // crate::b\nuse super::*;\n#[cfg(test)] mod tests {fn f(){crate::c()}}");
    assert_eq!(refs, Set::from(["x".into(), "a".into()]));
    assert!(globs.contains("super"));
}
