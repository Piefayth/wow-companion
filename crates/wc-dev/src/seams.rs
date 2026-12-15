//! Table identities are local until published. A bind slot retains its own
//! readers and writers. Only descendants follow the injected arguments.
use crate::{
    Command,
    addons::{self, Addons},
    bindings::{File, Kind},
    graph::{self, Graph, Set},
    lua::Analyses,
    ratchet,
};
use anyhow::Result;
use rayon::prelude::*;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

#[derive(Default, Serialize)]
struct Score {
    files: usize,
    xf_write: usize,
    xf_read: usize,
    fwd_ref: usize,
    scc: usize,
    layer: usize,
    dynamic_indices: usize,
    unresolved_bind_args: usize,
}

#[derive(Default, Serialize)]
struct Report {
    score: Score,
    facts: Set,
    layers: Set,
    edges: Graph,
    load_edges: Graph,
    locations: BTreeMap<String, Vec<String>>,
}

#[derive(Default)]
struct Symbol {
    writers: BTreeSet<usize>,
    readers: BTreeMap<usize, bool>,
    writes: usize,
    mutable: bool,
    data: bool,
    locations: Vec<(usize, usize)>,
}

fn qualify(id: usize, path: &str) -> String {
    if path.starts_with('$') {
        format!("$f{id}:{path}")
    } else {
        path.into()
    }
}

#[derive(Default)]
struct Links(Graph);
impl Links {
    fn add(&mut self, from: String, to: String) {
        if from != to {
            self.0.entry(from).or_default().insert(to);
        }
    }
    fn resolve(&self, p: &str) -> Set {
        fn visit(links: &Graph, p: &str, seen: &mut Set, out: &mut Set) {
            let mut prefix = p;
            loop {
                if let Some(targets) = links.get(prefix) {
                    if prefix.len() < p.len() || !prefix.contains('.') {
                        if seen.insert(prefix.into()) {
                            for q in targets {
                                visit(links, &format!("{q}{}", &p[prefix.len()..]), seen, out);
                            }
                            seen.remove(prefix);
                        }
                        return;
                    }
                }
                let Some((parent, _)) = prefix.rsplit_once('.') else {
                    break;
                };
                prefix = parent;
            }
            if !p.starts_with('$') {
                out.insert(p.into());
            }
        }
        let mut out = Set::new();
        visit(&self.0, p, &mut Set::new(), &mut out);
        out
    }
    fn collect(files: &[(&str, &File)], score: &mut Score) -> Self {
        let mut links = Self::default();
        for (i, (_, file)) in files.iter().enumerate() {
            for (from, targets) in &file.links {
                for to in targets {
                    if !to.starts_with("$p") {
                        links.add(qualify(i, from), qualify(i, to));
                    }
                }
            }
        }
        let mut defs: BTreeMap<String, Vec<(usize, usize)>> = BTreeMap::new();
        for (i, (_, file)) in files.iter().enumerate() {
            for (p, id) in &file.binders {
                for name in links.resolve(&qualify(i, p)) {
                    defs.entry(name).or_default().push((i, *id));
                }
            }
        }
        for (i, (_, file)) in files.iter().enumerate() {
            for call in &file.calls {
                for name in links.resolve(&qualify(i, &call.name)) {
                    for &(owner, id) in defs.get(&name).into_iter().flatten() {
                        if owner == i {
                            continue;
                        }
                        for (idx, arg) in &call.arguments {
                            let targets = arg.as_ref().map(|q| links.resolve(&qualify(i, q))).unwrap_or_default();
                            if targets.is_empty() {
                                score.unresolved_bind_args += 1;
                            }
                            for target in targets {
                                links.add(qualify(owner, &format!("$p{id}:{idx}")), target);
                            }
                        }
                    }
                }
            }
        }
        // A parameter assignment is a link only if an argument was resolved.
        // Otherwise a setter would erase every known child of its target.
        for (i, (_, file)) in files.iter().enumerate() {
            for (from, targets) in &file.links {
                for to in targets.iter().filter(|q| q.starts_with("$p")) {
                    let param = qualify(i, to);
                    if links.0.contains_key(&param) {
                        links.add(qualify(i, from), param);
                    }
                }
            }
        }
        links
    }
}

fn model(file: &str) -> bool {
    file.starts_with("Book") && file.ends_with("Model.lua")
        || matches!(
            file,
            "BookStore.lua"
                | "BookIndex.lua"
                | "Places.lua"
                | "Checklist.lua"
                | "Creatures.lua"
                | "Fused.lua"
                | "Book.lua"
                | "BookFormat.lua"
                | "BookPlaces.lua"
                | "BookMarket.lua"
        )
}
fn ui(file: &str) -> bool {
    matches!(
        file,
        "BookTab.lua" | "BookList.lua" | "BookMap.lua" | "BookPreview.lua" | "BookGuide.lua"
    )
}

fn analyze(name: &str, files: &[(&str, &File)], provided: &Set) -> Report {
    let mut r = Report::default();
    r.score.files = files.len();
    let links = Links::collect(files, &mut r.score);
    let mut symbols = BTreeMap::<String, Symbol>::new();
    for (i, (_, file)) in files.iter().enumerate() {
        r.score.dynamic_indices += file.dynamic;
        for a in &file.accesses {
            if a.kind == Kind::Read
                && !a.path.contains('.')
                && (a.path.starts_with(['$', '@']) || a.path.starts_with("Kept:"))
            {
                continue;
            }
            for path in links.resolve(&qualify(i, &a.path)) {
                // Resolve local tables before deciding if a computed key
                // mutates a named field or is an unknown global export.
                if a.kind == Kind::Element && !path.contains('.') && !path.starts_with("Kept:") && path != "@private" {
                    continue;
                }
                let sym = symbols.entry(path).or_default();
                sym.locations.push((i, a.line));
                if a.kind == Kind::Read {
                    *sym.readers.entry(i).or_default() |= a.load;
                } else {
                    // G = G or {} can establish a load prerequisite. Repeating
                    // that guard neither replaces the table nor mutates a field.
                    if a.kind == Kind::Namespace && (!a.load || sym.writes > 0 || provided.contains(&a.path)) {
                        continue;
                    }
                    sym.writers.insert(i);
                    sym.writes += 1;
                    sym.data |= a.kind != Kind::Function;
                    sym.mutable |= !a.load || matches!(a.kind, Kind::Mutate | Kind::Element);
                }
            }
        }
    }
    let mut graph = Graph::new();
    for (path, s) in symbols {
        if s.writers.is_empty() {
            continue;
        }
        if s.writers.len() > 1 || s.readers.keys().any(|i| !s.writers.contains(i)) {
            r.locations.insert(
                path.clone(),
                s.locations
                    .into_iter()
                    .map(|(i, l)| format!("{}:{l}", files[i].0))
                    .collect(),
            );
        }
        if s.writers.len() > 1 {
            for &i in &s.writers {
                r.facts.insert(format!("xf-write {name} {path} {}", files[i].0));
                r.score.xf_write += 1;
            }
        }
        for (i, load) in s.readers {
            let reader = files[i].0;
            for &j in &s.writers {
                if i == j {
                    continue;
                }
                let writer = files[j].0;
                let pair = format!("{reader} -> {writer}");
                graph.entry(reader.into()).or_default().insert(writer.into());
                r.edges.entry(pair.clone()).or_default().insert(path.clone());
                if load {
                    r.load_edges.entry(pair.clone()).or_default().insert(path.clone());
                }
                if s.data && (s.mutable || s.writes > 1) && r.facts.insert(format!("xf-read {name} {path} {reader}")) {
                    r.score.xf_read += 1;
                }
                if i < j && r.facts.insert(format!("fwd-ref {name} {pair}")) {
                    r.score.fwd_ref += 1;
                }
                if name == "Harvest_Checklist" && model(reader) && ui(writer) {
                    r.layers.insert(format!("layer {name} {pair} ({path})"));
                }
            }
        }
    }
    r.score.layer = r.layers.len();
    for c in graph::components(&graph).into_iter().filter(|c| c.len() > 1) {
        r.facts.insert(format!("scc {name} {}", c.join(",")));
        r.score.scc += 1;
    }
    r
}

pub fn run(cmd: &Command, addons: &Addons, parsed: &Analyses) -> Result<bool> {
    let files: BTreeMap<_, Vec<_>> = addons
        .parts
        .iter()
        .filter(|(name, _)| !addons::generated_pack(name))
        .map(|(name, a)| (name, a.handwritten(name).map(|(rel, p)| (rel, &parsed[&p])).collect()))
        .collect();
    let roots: Graph = files
        .iter()
        .map(|(&name, files)| {
            let roots = files
                .iter()
                .flat_map(|(_, f)| &f.accesses)
                .filter(|a| a.load && a.kind == Kind::Namespace)
                .map(|a| a.path.clone())
                .collect();
            (name.clone(), roots)
        })
        .collect();
    let reports: BTreeMap<_, _> = files
        .par_iter()
        .map(|(&name, files)| {
            let provided = addons.parts[name]
                .deps
                .iter()
                .filter_map(|d| roots.get(d))
                .flatten()
                .cloned()
                .collect();
            (name, analyze(name, files, &provided))
        })
        .collect();
    let valid = reports.values().all(|r| r.layers.is_empty());
    if let Command::Seams { summary, json } = cmd {
        if *json {
            if *summary {
                let scores: BTreeMap<_, _> = reports.iter().map(|(n, r)| (n, &r.score)).collect();
                println!("{}", serde_json::to_string_pretty(&scores)?);
            } else {
                println!("{}", serde_json::to_string_pretty(&reports)?);
            }
        } else {
            println!("{:<26} Files XF-Wr XF-Read Fwd SCC Layer DynIdx Bind?", "Addon");
            for (name, r) in &reports {
                let s = &r.score;
                println!(
                    "{name:<26} {:>5} {:>5} {:>7} {:>3} {:>3} {:>5} {:>6} {:>5}",
                    s.files,
                    s.xf_write,
                    s.xf_read,
                    s.fwd_ref,
                    s.scc,
                    s.layer,
                    s.dynamic_indices,
                    s.unresolved_bind_args
                );
                if !summary {
                    for fact in r.facts.iter().chain(&r.layers) {
                        println!("  {fact}");
                    }
                }
            }
        }
        return Ok(valid);
    }
    let mut found = Set::new();
    for r in reports.into_values() {
        found.extend(r.facts);
        for layer in r.layers {
            println!("  ERROR {layer}");
        }
    }
    Ok(ratchet("seams", &found, "")? && valid)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{bindings, lexer};

    fn fixture(sources: &[(&str, &str)]) -> Report {
        let parsed: Vec<_> = sources
            .iter()
            .map(|(_, s)| bindings::analyze(&lexer::lex(s).tokens).unwrap())
            .collect();
        analyze(
            "Harvest_Checklist",
            &sources
                .iter()
                .zip(&parsed)
                .map(|((name, _), f)| (*name, f))
                .collect::<Vec<_>>(),
            &Set::new(),
        )
    }

    #[test]
    fn private_namespaces_and_shadowing() {
        let r = fixture(&[
            (
                "Keys.lua",
                "-- Generated by anyone\nlocal _, SC = ...; SC.KEYS = {}; function SC.add(k) SC.KEYS[k]=true end",
            ),
            (
                "Editor.lua",
                "local _,NS=...; local keys = NS['KEYS']; do local keys = {} keys[1]=42 end; return keys[1]",
            ),
            (
                "Shadow.lua",
                "local _, NS = ...; local function f(NS, ...) local _, NS=...; NS.KEYS=1 end; for NS in iter() do NS.KEYS=2 end",
            ),
        ]);
        assert_eq!(
            r.facts,
            Set::from(["xf-read Harvest_Checklist @private.KEYS Editor.lua".into()])
        );
    }

    #[test]
    fn constructor_callbacks_are_blocks() {
        let f = bindings::analyze(
            &lexer::lex(
                r#"
            local T=WC.Travel
            T.Game = {
                load = function(name)
                    local got, _, reason = info(name)
                    local ok, b = pcall(decode, name)
                    local done, out = pcall(inflate, b)
                    WC.shared = 1
                    return done and out or nil
                end, ['nested']={a=3}
            }
        "#,
            )
            .tokens,
        )
        .unwrap();
        let access: Vec<_> = f
            .accesses
            .iter()
            .filter(|a| a.path == "WC.shared")
            .map(|a| (a.kind, a.load))
            .collect();
        assert_eq!(access, [(Kind::Write, false)]);
        let r = fixture(&[
            (
                "Walk.lua",
                "local T=WC.Travel; T.Game={load=function() local ok,b,out=pcall(f) WC.shared=1 end, nested={a=1}}",
            ),
            (
                "Read.lua",
                "local g=WC.Travel.Game; return g.load,g.b,g.out,g.nested.a,WC.shared",
            ),
        ]);
        let edge = &r.edges["Read.lua -> Walk.lua"];
        assert!(edge.contains("WC.Travel.Game.load") && edge.contains("WC.Travel.Game.nested.a"));
        assert!(!edge.contains("WC.Travel.Game.b") && !edge.contains("WC.Travel.Game.out"));
        assert_eq!(r.score.xf_read, 1);
    }

    #[test]
    fn all_injected_arguments_keep_their_own_writers() {
        let r = fixture(&[
            (
                "Widget.lua",
                r#"local M=WC.Kept("widget"); G.Widget=M
              local UI=M.view
              function M.bind(v) UI=v; M.view=UI end
              function M.paint() UI.x=1 end"#,
            ),
            (
                "A.lua",
                r#"local UI=WC.Kept("a"); G.A=UI; G.Widget.bind(UI); return UI.x"#,
            ),
            ("B.lua", "local t={}; G.B=t; G.Widget.bind(t); return t.x"),
            ("Slot.lua", "return G.Widget.view"),
        ]);
        for fact in ["G.A.x A.lua", "G.B.x B.lua", "G.Widget.view Slot.lua"] {
            assert!(
                r.facts.contains(&format!("xf-read Harvest_Checklist {fact}")),
                "{:?}",
                r.facts
            );
        }
        assert_eq!(r.score.xf_write, 0);
    }

    #[test]
    fn literal_keys_and_published_table_mutation() {
        let r = fixture(&[
            (
                "Owner.lua",
                r#"local data={}; G.data=data
                function G.update(k) data[k]=1; rawset(G,"\120",k) end"#,
            ),
            ("Client.lua", "return G.x, G.data, G[ [=[x]=] ]"),
        ]);
        assert_eq!(
            r.facts,
            Set::from([
                "xf-read Harvest_Checklist G.x Client.lua".into(),
                "xf-read Harvest_Checklist G.data Client.lua".into()
            ])
        );
    }

    #[test]
    fn capture_does_not_retarget_the_original_source() {
        let r = fixture(&[
            (
                "Child.lua",
                "local ui=G.old; function M.bind(v) ui=v end; function M.draw() ui.x=1 end; G.old.other=1",
            ),
            (
                "Parent.lua",
                "local u=WC.Kept('page'); G.page=u; M.bind(u); return u.x, u.other",
            ),
        ]);
        assert!(r.facts.contains("xf-read Harvest_Checklist G.page.x Parent.lua"));
        assert!(!r.edges["Parent.lua -> Child.lua"].contains("G.page.other"));
    }

    #[test]
    fn mutations_survive_rebinding_and_function_exports_are_not_data() {
        let r = fixture(&[
            (
                "Owner.lua",
                r#"local t={}; G.data=t; local a=t.items; a={}; a.private=2
                local function f() end
                function t:set(k)
                    local a=self.items
                    a[k]=42
                    self.call=f
                    self.wrap=WC.Perf.Wrap("f", f)
                    table.insert(self.rows,k)
                end"#,
            ),
            (
                "Other.lua",
                "local t=_G.G.data; return t.items,t.rows,t.call,t.wrap,t.items.private",
            ),
        ]);
        assert_eq!(r.score.xf_read, 2);
        let edge = &r.edges["Other.lua -> Owner.lua"];
        for name in ["G.data.items", "G.data.rows", "G.data.call", "G.data.wrap"] {
            assert!(edge.contains(name));
        }
        assert!(!edge.contains("G.data.items.private"));
    }

    #[test]
    fn namespace_order_and_cycles_are_distinct() {
        let r = fixture(&[
            ("Walk.lua", "local T=WC.Travel; function T.walk() T.plan() end"),
            (
                "Travel.lua",
                "WC.Travel=WC.Travel or {}; function WC.Travel.plan() WC.Travel.walk() end",
            ),
        ]);
        assert_eq!(r.load_edges["Walk.lua -> Travel.lua"], Set::from(["WC.Travel".into()]));
        assert_eq!(
            r.facts,
            Set::from([
                "scc Harvest_Checklist Travel.lua,Walk.lua".into(),
                "fwd-ref Harvest_Checklist Walk.lua -> Travel.lua".into()
            ])
        );
    }

    #[test]
    fn adding_a_writer_never_removes_a_reader() {
        let files = [
            ("A.lua", "function G.update() G.x=1 end"),
            ("B.lua", "return _G['G'].x"),
            ("C.lua", "G.x=2"),
        ];
        let before = fixture(&files[..2]);
        let after = fixture(&files);
        assert!(before.facts.contains("xf-read Harvest_Checklist G.x B.lua"));
        assert!(before.facts.is_subset(&after.facts));
        assert_eq!(after.score.xf_write, 2);
    }

    #[test]
    fn direction_survives_reordering() {
        let mut files = [
            ("BookMap.lua", "HarvestChecklist.BookMap={open=function() end}"),
            (
                "BookStore.lua",
                "local C=HarvestChecklist; local m=C.BookMap; function C.run() m.open() end",
            ),
        ];
        let first = fixture(&files);
        assert!(
            first
                .layers
                .contains("layer Harvest_Checklist BookStore.lua -> BookMap.lua (HarvestChecklist.BookMap.open)")
        );
        assert_eq!(first.score.fwd_ref, 0);
        files.reverse();
        let last = fixture(&files);
        assert_eq!(first.layers, last.layers);
        assert_eq!(last.score.fwd_ref, 1);
        assert!(last.load_edges["BookStore.lua -> BookMap.lua"].contains("HarvestChecklist.BookMap"));
        assert!(!last.load_edges["BookStore.lua -> BookMap.lua"].contains("HarvestChecklist.BookMap.open"));
    }
}
