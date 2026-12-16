//! Both text views use only the captured compiler catalog and per-process evidence.
use super::bytecode::Catalog;
use crate::{
    contain::Stats,
    graph::{Set, join},
};
use anyhow::{Result, ensure};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{BufWriter, Write},
    path::Path,
};

type Cells = BTreeMap<(String, String, String), Set>;

pub(super) fn write(root: &Path) -> Result<bool> {
    let tests: Vec<String> = serde_json::from_slice(&fs::read(root.join("tests.json"))?)?;
    let catalog: Catalog = serde_json::from_slice(&fs::read(root.join("lines.json"))?)?;
    let mut reached = BTreeMap::<u32, Set>::new();
    let mut cells = Cells::new();
    let mut summary = String::new();
    let mut passed = true;
    for test in &tests {
        let dir = root.join("traces").join(test);
        let stats: Stats = serde_json::from_slice(&fs::read(dir.join("stats.json"))?)?;
        if stats.exit_code != Some(0) {
            passed = false;
            summary.push_str(&format!("FAILED {test} (partial evidence)\n"));
        }
        for file in fs::read_dir(dir)? {
            let path = file?.path();
            match path.extension().and_then(|x| x.to_str()) {
                Some("hits") => {
                    let data = fs::read(path)?;
                    ensure!(data.len() % 4 == 0, "truncated hits in {test}");
                    for word in data.chunks_exact(4) {
                        reached
                            .entry(u32::from_le_bytes(word.try_into()?))
                            .or_default()
                            .insert(test.clone());
                    }
                }
                Some("cells") => {
                    for row in fs::read_to_string(path)?.lines() {
                        let [kind, page, state, input]: [&str; 4] = row
                            .split('\t')
                            .collect::<Vec<_>>()
                            .try_into()
                            .map_err(|_| anyhow::anyhow!("invalid observation {row}"))?;
                        let driven = cells.entry((page.into(), state.into(), input.into())).or_default();
                        if kind == "hit" {
                            driven.insert(test.clone());
                        }
                    }
                }
                _ => (),
            }
        }
    }
    let mut totals = BTreeMap::<&str, [usize; 4]>::new();
    let mut details = BufWriter::new(fs::File::create(root.join("functions.txt"))?);
    let mut lines = BufWriter::new(fs::File::create(root.join("lines.tsv"))?);
    let mut files = String::new();
    writeln!(lines, "path\tline\ttests")?;
    for (path, functions) in &catalog {
        let mut by_line = BTreeMap::<u32, Set>::new();
        let mut called = 0;
        writeln!(details, "\n{path}")?;
        for (i, f) in functions.iter().enumerate() {
            let mut missed = BTreeSet::new();
            for (&line, id) in &f.lines {
                let tests = by_line.entry(line).or_default();
                if let Some(hits) = reached.get(id) {
                    tests.extend(hits.iter().cloned());
                } else {
                    missed.insert(line);
                }
            }
            let label = if i == 0 {
                "chunk".into()
            } else {
                called += usize::from(missed.len() < f.lines.len());
                format!("fn #{i} L{}-{}", f.start, f.end)
            };
            let status = if missed.len() == f.lines.len() { "never" } else { "hit" };
            writeln!(details, "  {status:5} {label}  missed {}", ranges(missed))?;
        }
        let hits = by_line.values().filter(|s| !s.is_empty()).count();
        let counts = [hits, by_line.len(), called, functions.len() - 1];
        for name in ["TOTAL", path.split('/').next().unwrap()] {
            for (n, add) in totals.entry(name).or_default().iter_mut().zip(counts) {
                *n += add;
            }
        }
        files.push_str(&row(path, counts));
        for (line, names) in by_line {
            writeln!(lines, "{path}\t{line}\t{}", join(&names, ", "))?;
        }
    }
    details.flush()?;
    lines.flush()?;
    summary.push_str("   lines       hit / executable     functions hit / total\n");
    for (name, counts) in totals {
        summary.push_str(&row(name, counts));
    }
    let hit = cells.values().filter(|names| !names.is_empty()).count();
    summary.push_str(&format!(
        "Behaviours {hit}/{} across {} tests\n",
        cells.len(),
        tests.len()
    ));
    print!("{summary}");
    fs::write(root.join("coverage.txt"), format!("{summary}\n{files}"))?;
    let mut map = BufWriter::new(fs::File::create(root.join("behaviour.tsv"))?);
    writeln!(map, "status\tscreen\tstate\tinput\ttests")?;
    let mut rows = cells.into_iter().collect::<Vec<_>>();
    rows.sort_by_key(|((_, _, input), tests)| (!tests.is_empty(), !input.contains(" / ")));
    for ((page, state, input), names) in rows {
        let status = if names.is_empty() { "miss" } else { "hit" };
        writeln!(map, "{status}\t{page}\t{state}\t{input}\t{}", join(&names, ", "))?;
    }
    map.flush()?;
    Ok(passed)
}

fn row(name: &str, [hit, lines, called, functions]: [usize; 4]) -> String {
    let pct = 100. * hit as f64 / lines.max(1) as f64;
    format!("{pct:7.2}% {hit:8} / {lines:<10} {called:7} / {functions:<7} {name}\n")
}

fn ranges(lines: BTreeSet<u32>) -> String {
    let mut it = lines.into_iter().peekable();
    let mut out = Vec::new();
    while let Some(start) = it.next() {
        let mut end = start;
        while it.next_if_eq(&(end + 1)).is_some() {
            end += 1;
        }
        out.push(if start == end {
            start.to_string()
        } else {
            format!("{start}-{end}")
        });
    }
    out.join(",")
}
