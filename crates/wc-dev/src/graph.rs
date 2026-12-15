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

// Tarjan's low link is the earliest active ancestor reachable from a subtree.
pub fn components(graph: &Graph) -> Vec<Vec<&str>> {
    #[derive(Default)]
    struct Walk<'a> {
        index: BTreeMap<&'a str, usize>,
        stack: Vec<&'a str>,
        active: BTreeSet<&'a str>,
        groups: Vec<Vec<&'a str>>,
    }
    impl<'a> Walk<'a> {
        fn visit(&mut self, g: &'a Graph, k: &'a str) -> usize {
            let id = self.index.len();
            self.index.insert(k, id);
            self.stack.push(k);
            self.active.insert(k);
            let mut low = id;
            for v in g.get(k).into_iter().flatten() {
                if let Some(&idx) = self.index.get(v.as_str()) {
                    if self.active.contains(v.as_str()) {
                        low = low.min(idx);
                    }
                } else {
                    low = low.min(self.visit(g, v));
                }
            }
            if low == id {
                let mut group = Vec::new();
                loop {
                    let v = self.stack.pop().unwrap();
                    self.active.remove(v);
                    group.push(v);
                    if v == k {
                        break;
                    }
                }
                group.sort_unstable();
                self.groups.push(group);
            }
            low
        }
    }
    let mut walk = Walk::default();
    for k in graph.keys() {
        if !walk.index.contains_key(k.as_str()) {
            walk.visit(graph, k);
        }
    }
    walk.groups
}

pub fn cycles(graph: &Graph) -> Set {
    components(graph)
        .into_iter()
        .filter(|c| c.len() > 1 || graph.get(c[0]).is_some_and(|s| s.contains(c[0])))
        .map(|c| c.join(" -> "))
        .collect()
}

#[test]
fn cycles_and_self_loops() {
    let g = Graph::from([
        ("a".into(), Set::from(["b".into()])),
        ("b".into(), Set::from(["a".into(), "c".into()])),
        ("c".into(), Set::from(["c".into()])),
    ]);
    assert_eq!(cycles(&g), Set::from(["a -> b".into(), "c".into()]));
}
