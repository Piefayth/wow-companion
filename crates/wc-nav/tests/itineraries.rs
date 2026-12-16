//! Compare sliced and unsliced `Plan.lua` itineraries against independent Dijkstra.
use mlua::Function;
use std::cmp::Reverse;
use std::collections::{BinaryHeap, HashMap, HashSet};
use std::path::PathBuf;

use wc_nav::places;

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

struct SplitMix64(u64);
impl SplitMix64 {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 * (1.0 / ((1u64 << 53) as f64))
    }
    fn randint(&mut self, lo: i32, hi: i32) -> i32 {
        lo + (self.next_u64() % ((hi - lo + 1) as u64)) as i32
    }
}

fn oracle(ready: i32, fly: i32, ride_seconds: i32, walks: &HashMap<i32, HashMap<i32, i32>>) -> i32 {
    let mut heap: BinaryHeap<Reverse<(i32, i32, bool)>> = BinaryHeap::new();
    let mut visited: HashSet<(i32, bool)> = HashSet::new();
    heap.push(Reverse((0, 0, false)));
    while let Some(Reverse((t, u, foot))) = heap.pop() {
        if !visited.insert((u, foot)) {
            continue;
        }
        if u == 60 {
            return t;
        }
        if u == 0 && ready >= 0 {
            heap.push(Reverse((t + ready + 3, 58, false)));
        }
        if u == 4 || u == 52 {
            heap.push(Reverse((t + ride_seconds, 56 - u, false)));
        }
        if u == 10 || u == 44 {
            heap.push(Reverse((t + 5, 54 - u, false)));
        }
        if u == 50 || u == 55 {
            heap.push(Reverse((t + 5, 105 - u, false)));
        }
        if u == 6 {
            heap.push(Reverse((t + fly, 49, false)));
        }
        if !foot {
            if let Some(ws) = walks.get(&u) {
                for (&v, &sec) in ws {
                    if v != 58 {
                        heap.push(Reverse((t + sec, v, true)));
                    }
                }
            }
        }
    }
    -1
}

#[test]
fn itineraries_match_dijkstra() {
    let root = checkout();
    let lua = places::lua_runtime().unwrap();
    lua.load("WC={Travel={Data={entrances={}}}}").exec().unwrap();
    let plan_src = std::fs::read(root.join("addon/WowCompanion_Travel/Plan.lua")).unwrap();
    lua.load(&plan_src).set_name("Plan.lua").exec().unwrap();
    lua.load(
        r#"
        local T = WC.Travel
        local D = T.Data
        local function at(x) return {c = 1, x = x, y = 0, wait = 2} end
        D.nodes = {[8] = at(6), [9] = at(49)}
        D.transfers = {[1] = {kind = "lift", stops = {at(10), at(44)}, seconds = 5}}
        D.passages = {{stops = {at(50), at(55)}}}
        D.transports = {[2] = {side = 'Both', docks = {at(4), at(52)}, stops = {at(4), at(52)}}}
        T.TransportEstimate = function() return ride end
        T.FlightsFrom = function(i) return i == 8 and {[9] = {seconds = fly, hops = {9}}} or {} end
        T.Turn = function(step, ...) return step(...) end
        T.Worked = function() end
        T.Approach = function(ps) return function() return true, ps[2] end end
        T.Walk = function(a, b)
            local job = {}
            local tick = 0
            job.Step = function()
                tick = tick + 1
                if tick == 1 then return false end
                job.seconds = W[a.x][b.x]
                return true
            end
            return job
        end
        function run(ready, stride)
            local js
            if ready >= 0 then local j = at(58); j.ready = ready; j.cast = 3; js = {j} end
            local plan = T.Plan(at(0), at(60), function() return true end, {run = 1, swim = 1}, {}, 'Horde', js)
            local it = 0
            repeat
                local done = plan.Step(function() it = it + 1; return it % stride ~= 0 end)
                assert(it < 100000)
            until done
            local l = plan.legs
            if not l then return -1, -1, false end
            local sum = 0
            for _, leg in ipairs(l) do sum = sum + (leg.seconds or 0) end
            assert(sum == l.seconds, "legs' seconds not the way's")
            return l.seconds, l.rival or -1, l[1].kind == 'jump'
        end
        "#,
    )
    .exec()
    .unwrap();

    let run_fn: Function = lua.globals().get("run").unwrap();
    let mut rng = SplitMix64(731);
    let nodes: [i32; 11] = [0, 60, 6, 49, 10, 44, 50, 55, 4, 52, 58];
    let ready_choices = [-1, 0, 6, 55];

    for i in 0..1200 {
        let fly = rng.randint(6, 85);
        let ride = rng.randint(6, 60);
        let ready = ready_choices[(rng.next_u64() % 4) as usize];
        let mut walks: HashMap<i32, HashMap<i32, i32>> = HashMap::new();
        let w_tbl = lua.create_table().unwrap();
        for &a in &nodes {
            let row = lua.create_table().unwrap();
            let mut m = HashMap::new();
            for &b in &nodes {
                if b != a && rng.next_f64() < 0.55 {
                    let cost = (b - a).abs() + rng.randint(0, 26);
                    m.insert(b, cost);
                    row.set(b, cost).unwrap();
                }
            }
            walks.insert(a, m);
            w_tbl.set(a, row).unwrap();
        }
        lua.globals().set("fly", fly).unwrap();
        lua.globals().set("ride", ride).unwrap();
        lua.globals().set("W", w_tbl).unwrap();

        let sliced: (i32, i32, bool) = run_fn.call((ready, 2)).unwrap();
        let unsliced: (i32, i32, bool) = run_fn.call((ready, 1_000_000)).unwrap();
        assert_eq!(sliced, unsliced, "trial {i}: sliced != unsliced");
        let (t, rival, jump) = sliced;
        let opt = oracle(ready, fly, ride, &walks);
        assert_eq!(t, opt, "trial {i}: got {t}, oracle {opt}");
        if jump {
            assert_eq!(rival, oracle(-1, fly, ride, &walks), "trial {i}: rival mismatch");
        } else {
            assert_eq!(rival, -1, "trial {i}: unexpected rival {rival}");
        }
    }
}
