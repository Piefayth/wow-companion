//! Both text views use only the captured compiler catalog and per-process evidence.
use super::bytecode::Catalog;
use crate::contain::Stats;
use anyhow::{Result, ensure};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    io::{BufWriter, Write},
    path::Path,
};

#[derive(Default)]
struct Cell<'a> {
    driven: BTreeSet<&'a str>,
    seen: BTreeSet<&'a str>,
}

fn merge<'a>(reached: &mut [Vec<&'a str>], test: &'a str, data: &[u8]) -> Result<()> {
    ensure!(data.len() % 4 == 0, "truncated hits in {test}");
    for word in data.chunks_exact(4) {
        let id = u32::from_le_bytes(word.try_into()?) as usize;
        ensure!(id > 0 && id < reached.len(), "unknown line ID {id} in {test}");
        // All children of a test are read together.
        if reached[id].last() != Some(&test) {
            reached[id].push(test);
        }
    }
    Ok(())
}

fn priority(input: &str) -> u8 {
    match input.split_once(" / ") {
        Some((_, "guide" | "stop guiding")) => 1,
        Some(_) => 0,
        None => 2,
    }
}

fn names(tests: BTreeSet<&str>) -> String {
    tests.into_iter().collect::<Vec<_>>().join(", ")
}

pub(super) fn write(root: &Path) -> Result<bool> {
    let tests: Vec<String> = serde_json::from_slice(&fs::read(root.join("tests.json"))?)?;
    let catalog: Catalog = serde_json::from_slice(&fs::read(root.join("lines.json"))?)?;
    let count = catalog.values().flatten().map(|f| f.lines.len()).sum::<usize>();
    let mut reached = vec![Vec::new(); count + 1];
    let mut cells = BTreeMap::<(String, String, String), Cell>::new();
    let mut elapsed = 0.;
    let mut summary = String::new();
    let mut passed = true;
    for test in &tests {
        let dir = root.join("traces").join(test);
        let stats: Stats = serde_json::from_slice(&fs::read(dir.join("stats.json"))?)?;
        elapsed += stats.wall_ms;
        if stats.exit_code != Some(0) {
            passed = false;
            summary.push_str(&format!("FAILED {test} (partial evidence)\n"));
        }
        for file in fs::read_dir(dir)? {
            let path = file?.path();
            match path.extension().and_then(|x| x.to_str()) {
                Some("hits") => merge(&mut reached, test, &fs::read(path)?)?,
                Some("cells") => {
                    for row in fs::read_to_string(path)?.lines() {
                        let [kind, page, state, input]: [&str; 4] = row
                            .split('\t')
                            .collect::<Vec<_>>()
                            .try_into()
                            .map_err(|_| anyhow::anyhow!("invalid observation {row}"))?;
                        let cell = cells.entry((page.into(), state.into(), input.into())).or_default();
                        cell.seen.insert(test);
                        if kind == "hit" {
                            cell.driven.insert(test);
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
        let mut by_line = BTreeMap::<u32, BTreeSet<&str>>::new();
        let mut called = 0;
        writeln!(details, "\n{path}")?;
        for (i, f) in functions.iter().enumerate() {
            let mut missed = BTreeSet::new();
            for (&line, id) in &f.lines {
                let hits = &reached[*id as usize];
                by_line.entry(line).or_default().extend(hits.iter().copied());
                if hits.is_empty() {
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
        for (line, tests) in by_line {
            writeln!(lines, "{path}\t{line}\t{}", names(tests))?;
        }
    }
    details.flush()?;
    lines.flush()?;
    summary.push_str("   lines       hit / executable     functions hit / total\n");
    for (name, counts) in totals {
        summary.push_str(&row(name, counts));
    }
    let hit = cells.values().filter(|c| !c.driven.is_empty()).count();
    summary.push_str(&format!(
        "Behaviours {hit}/{} across {} tests ({:.2}s of test time)\n",
        cells.len(),
        tests.len(),
        elapsed / 1000.
    ));
    print!("{summary}");
    fs::write(root.join("coverage.txt"), format!("{summary}\n{files}"))?;
    let mut map = BufWriter::new(fs::File::create(root.join("behaviour.tsv"))?);
    writeln!(map, "status\tscreen\tstate\tinput\ttests\tobserved in")?;
    let mut rows = cells.into_iter().collect::<Vec<_>>();
    rows.sort_by_key(|((_, _, input), cell)| (!cell.driven.is_empty(), priority(input)));
    for ((page, state, input), cell) in rows {
        let status = if cell.driven.is_empty() { "miss" } else { "hit" };
        writeln!(
            map,
            "{status}\t{page}\t{state}\t{input}\t{}\t{}",
            names(cell.driven),
            names(cell.seen)
        )?;
    }
    map.flush()?;
    Ok(passed)
}

#[test]
fn workers_are_unioned_by_test_and_invalid_ids_fail() -> Result<()> {
    let mut hits = vec![Vec::new(); 3];
    for test in ["one", "one", "two"] {
        merge(&mut hits, test, &2u32.to_le_bytes())?;
    }
    assert_eq!(hits[2], ["one", "two"]);
    assert!(hits[1].is_empty());
    assert!(merge(&mut hits, "bad", &[1]).is_err());
    assert!(merge(&mut hits, "bad", &3u32.to_le_bytes()).is_err());
    Ok(())
}

#[test]
fn consequential_inputs_first() {
    assert!(priority("Click verb / send") < priority("Square / guide"));
    assert!(priority("Square / guide") < priority("Up"));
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
