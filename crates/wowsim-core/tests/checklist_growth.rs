//! Isolated so that other tests' simultaneous VM allocations cannot affect process growth.
#![cfg(feature = "lua")]
#[path = "checklist/journal.rs"]
mod journal;
#[path = "checklist/support.rs"]
mod support;
use journal::Random;
use serde_json::{Value, json};
use std::collections::BTreeSet;
use support::Game;

#[cfg(windows)]
fn committed() -> usize {
    #[repr(C)]
    struct Counters {
        size: u32,
        faults: u32,
        usage: [usize; 8],
    }
    #[link(name = "psapi")]
    unsafe extern "system" {
        fn GetProcessMemoryInfo(process: isize, counters: *mut Counters, size: u32) -> i32;
    }
    let size = std::mem::size_of::<Counters>() as u32;
    let mut c = Counters {
        size,
        faults: 0,
        usage: [0; 8],
    };
    // The current process pseudo-handle, PROCESS_MEMORY_COUNTERS.PagefileUsage.
    assert_ne!(unsafe { GetProcessMemoryInfo(-1, &mut c, size) }, 0);
    c.usage[6]
}
#[cfg(not(windows))]
fn committed() -> usize {
    let s = std::fs::read_to_string("/proc/self/status").unwrap();
    s.lines()
        .find_map(|s| s.strip_prefix("VmRSS:"))
        .unwrap()
        .split_whitespace()
        .next()
        .unwrap()
        .parse::<usize>()
        .unwrap()
        * 1024
}
fn heap(g: &mut Game) -> f64 {
    g.eval("collectgarbage() collectgarbage() return collectgarbage('count')")
        .as_f64()
        .unwrap()
}
#[test]
fn facts_and_floors() {
    let mut rng = Random::new(71346);
    let mut g = Game::new();
    g.exec("Harvest={}");
    g.files("Harvest", "Model");
    g.files("Harvest_Checklist", "Grid Sources Records Places");
    g.fixture("rules");
    g.fixture("records");
    let mut first = 0;
    let mut lua = 0.;
    for i in 0..300 {
        if i == 10 {
            first = committed();
            lua = heap(&mut g)
        }
        let mut r = Random::new(rng.below(1 << 30));
        let reach = r.pick(&[0, 30, 45, 60]);
        let mut sessions = vec![];
        for _ in 0..r.int(1, 3) {
            let mut records = vec![];
            for _ in 0..r.below(31) {
                let map = r.pick(&[7, 7, 7, 8]);
                let npc = r.int(1, 8);
                let obj = r.int(101, 104);
                records.push(r.record(map, npc, obj))
            }
            sessions.push(records)
        }
        g.set("sessions", &json!(sessions));
        g.exec(&format!("facts(sessions,{reach})"));
    }
    assert!(committed() <= first + (64 << 20));
    assert!(heap(&mut g) <= lua + 8192.);
    drop(g);
    let mut states = BTreeSet::new();
    for run in 0..30 {
        if run == 5 {
            first = committed()
        }
        let mut g = Game::stage();
        g.fixture("rules");
        g.set("RUN_INDEX", &Value::from(run));
        g.set("SEED", &Value::from(rng.below(1 << 30)));
        g.fixture("stacked");
        g.load_checklist();
        states.extend(
            g.eval("return stacked()")
                .as_object()
                .unwrap()
                .keys()
                .cloned(),
        );
    }
    assert!(committed() <= first + (64 << 20));
    assert_eq!(
        states,
        BTreeSet::from(["open".into(), "answered".into(), "unknown".into()])
    );
}
