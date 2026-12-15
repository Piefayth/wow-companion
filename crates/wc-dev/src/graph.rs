//! Edges point from a reader to its dependencies.
use std::collections::{BTreeMap, BTreeSet};

pub type Set = BTreeSet<String>;
pub type Graph = BTreeMap<String, Set>;

pub fn join(set: &Set, sep: &str) -> String {
    set.iter().map(String::as_str).collect::<Vec<_>>().join(sep)
}

pub fn closure(graph: &Graph, root: &str) -> Set {
    let mut seen = Set::new();
    let mut todo = vec![root];
    while let Some(node) = todo.pop() {
        if seen.insert(node.to_owned()) {
            todo.extend(graph.get(node).into_iter().flatten().map(String::as_str));
        }
    }
    seen
}

pub fn dependents(graph: &Graph, changed: &Set) -> Set {
    graph
        .iter()
        .filter(|(k, v)| !changed.contains(*k) && !v.is_disjoint(changed))
        .map(|(k, _)| k.clone())
        .collect()
}

pub fn cycles(graph: &Graph) -> Set {
    fn visit<'a>(g: &'a Graph, k: &'a str, seen: &mut BTreeSet<&'a str>, order: &mut Vec<&'a str>) {
        if seen.insert(k) {
            for child in g.get(k).into_iter().flatten() {
                visit(g, child, seen, order)
            }
            order.push(k)
        }
    }
    let mut rev = Graph::new();
    let mut seen = BTreeSet::new();
    let mut order = Vec::new();
    for (k, vs) in graph {
        visit(graph, k, &mut seen, &mut order);
        for v in vs {
            rev.entry(v.clone()).or_default().insert(k.clone());
        }
    }
    let mut out = Set::new();
    let mut seen = BTreeSet::new();
    for k in order.into_iter().rev() {
        let mut group = Vec::new();
        visit(&rev, k, &mut seen, &mut group);
        if group.len() > 1 || graph.get(k).is_some_and(|s| s.contains(k)) {
            group.sort_unstable();
            out.insert(group.join(" -> "));
        }
    }
    out
}

#[test]
fn components() {
    let g = Graph::from([
        ("a".into(), Set::from(["b".into()])),
        ("b".into(), Set::from(["a".into(), "c".into()])),
        ("c".into(), Set::from(["c".into()])),
    ]);
    assert_eq!(cycles(&g), Set::from(["a -> b".into(), "c".into()]));
}
