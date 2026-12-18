use super::*;
use rayon::prelude::*;

pub(super) fn rules() -> Game {
    let mut g = Game::new();
    g.exec("Harvest={} math.randomseed(71346)");
    g.files("Harvest", "Model");
    g.files("Harvest_Checklist", "Grid Sources Records Places");
    g.fixture("rules");
    g
}
#[test]
fn sources() {
    let mut g = rules();
    g.exec("issecretvalue=nil C_AddOns={GetAddOnInfo=function(name) return name,nil,nil,false,'MISSING' end}");
    g.files("Harvest_Checklist", "Game Sources");
    g.exec("local s=C.Sources assert(not s.HasGround(1) and s.Ground(1,0,0)==nil and s.Reach(1,{})==nil)");
    let comment = Regex::new(r"--(?:\[(=*)\[)?").unwrap();
    for f in fs::read_dir(Path::new(ROOT).join("addon/Harvest_Checklist")).unwrap() {
        let path = f.unwrap().path();
        if path.extension().is_none_or(|x| x != "lua") || path.ends_with("Sources.lua") {
            continue;
        }
        let source = fs::read_to_string(&path).unwrap();
        let mut code = String::new();
        let mut body = &source[..];
        while let Some(c) = comment.captures(body) {
            let m = c.get(0).unwrap();
            code.push_str(&body[..m.start()]);
            body = &body[m.end()..];
            let end = c
                .get(1)
                .map_or_else(|| "\n".into(), |s| format!("]{}]", s.as_str()));
            body = body.split_once(&end).map_or("", |(_, tail)| tail);
        }
        code.push_str(body);
        for name in [
            "WowCompanion_Walk",
            "CompendiumEGLink",
            "CompendiumDropTables",
            "CompendiumBaseline",
            "CompendiumPlaces",
            "CompendiumProfessions",
            "WowCompanionItems",
            "Polestar",
            "SimpleControllerKeyboard",
            "WC.Market",
            "WC.Trade",
            "WC.LootData",
            "WC.Companion",
            "Harvest.",
            "HarvestDB",
            "HarvestCharacterDB",
        ] {
            assert!(!code.contains(name), "{path:?} names {name}");
        }
    }
}
#[test]
fn ground() {
    let mut g = rules();
    g.fixture("grid");
    g.exec("paired_samples()");
    let side = g.eval("return G.CELL").as_f64().unwrap();
    let mut rng = Random::new(71346);
    let mut maps = Vec::new();
    for run in 0..300 {
        let w = 200. + rng.unit() * 10800.;
        let h = 150. + rng.unit() * 6850.;
        let cols = (w / side).ceil() as i32;
        let rows = (h / side).ceil() as i32;
        let qx = rng.unit() * (w + 100.) - 50.;
        let qy = rng.unit() * (h + 100.) - 50.;
        let n = rng.int(1, 15) as usize;
        let mut seen = std::collections::BTreeSet::new();
        let k = rng.below(61).min((rows * cols) as u32);
        while seen.len() < k as usize {
            seen.insert(rng.below((rows * cols) as u32) as i32);
        }
        if rng.unit() < 0.5 {
            let (x, y) = ((qx / side).floor() as i32, (qy / side).floor() as i32);
            for r in (y - 4).max(0)..=(y + 4).min(rows - 1) {
                for c in (x - 4).max(0)..=(x + 4).min(cols - 1) {
                    seen.insert(r * cols + c);
                }
            }
        }
        let mut nearest = vec![];
        let mut used = seen.iter().peekable();
        for cell in 0..rows * cols {
            if used.next_if_eq(&&cell).is_some() {
                continue;
            }
            let x = (f64::from(cell % cols) + 0.5) * side - qx;
            let y = (f64::from(cell / cols) + 0.5) * side - qy;
            let key = (x * x + y * y, cell);
            if nearest.len() < n || key < nearest[n - 1] {
                let pos = nearest.partition_point(|v| *v < key);
                nearest.insert(pos, key);
                nearest.truncate(n)
            }
        }
        let want = nearest.into_iter().map(|t| t.1).collect::<Vec<_>>();
        maps.push(json!({
            "w":w, "h":h, "x":rng.below(1001), "y":rng.below(1001), "run":run,
            "n":n, "qx":qx, "qy":qy, "seen":seen, "want":want
        }));
    }
    maps.par_chunks(maps.len().div_ceil(rayon::current_num_threads()))
        .for_each(|batch| {
            let mut g = rules();
            g.fixture("grid");
            for q in batch {
                g.0.call_chunk_json("grid(...)", "@ground", q)
                    .unwrap_or_else(|e| panic!("run {}: {e}", q["run"]));
            }
        })
}
#[test]
fn journal() {
    let mut g = rules();
    g.fixture("records");
    let mut rng = Random::new(71346);
    for _ in 0..300 {
        let records = (0..rng.below(61))
            .map(|_| {
                let map = rng.int(1, 3000);
                let npc = rng.int(1, 20);
                let obj = rng.int(100, 120);
                rng.record(map, npc, obj)
            })
            .collect();
        g.0.call_chunk_json("roundtrip(...)", "@journal", &Value::Array(records))
            .unwrap()
    }
}

fn fold(setup: &str, scenario: &str, cut: &str) -> Game {
    let mut g = Game::stage();
    g.fixture("canon");
    g.fixture("rules");
    g.exec(setup);
    g.fixture(scenario);
    g.exec(cut);
    g.exec("chunk(EVENTS,CUT)");
    g.files("WowCompanion", "Background");
    g.exec("if INTERLEAVE then WC.SLICE=.05 end");
    g.files(
        "Harvest_Checklist",
        "Game Grid Sources Records Checkpoint Checklist Places Creatures Book",
    );
    g.fixture("rules");
    g.fixture("fold");
    g
}
#[test]
fn plate_samples() {
    for (init, check) in [
        ("EVENTS={BURST[1],BURST[2]} CUT=2", "checkBurst(false)"),
        ("EVENTS={BURST[1],BURST[2]} CUT=2", "checkBurst(true)"),
        ("EVENTS=BURST CUT=0", "checkBurst()"),
        ("EVENTS=BURST CUT=2", "checkBurst()"),
        ("EVENTS=BURST CUT=#EVENTS", "checkBurst()"),
        ("EVENTS=SAMPLES CUT=0", "checkSamples()"),
        ("EVENTS=SAMPLES CUT=#EVENTS", "checkSamples()"),
        ("EVENTS=HOLDS CUT=#EVENTS", "checkHolds()"),
    ] {
        fold("", "samples", init).exec(check)
    }
}
#[test]
fn live_read() {
    let mut rng = Random::new(71346);
    let seeds: [u32; 6] = std::array::from_fn(|_| rng.below(1 << 30));
    seeds.into_par_iter().for_each(|seed| {
        let answers = |live| {
            fold(&format!("SEED={seed} INTERLEAVE={live}"), "sessions", "").eval("return answers()")
        };
        assert_eq!(answers(true), answers(false), "seed {seed}");
    })
}
#[test]
fn inside() {
    let mut g = Game::stage();
    g.load_checklist();
    g.exec(
        "C.Read() RUN()
 local function whole() local n=0 for _ in pairs(C.Whole(7) or {}) do n=n+1 end return n end
 local function walk(x) LIVE{kind='at',map=7,x=x,y=x} NOW=NOW+2 RUN() end
 local h=trusted(SCHEMA) h.time,h.instance=100,'party'
 LIVE(h) walk(300) assert(whole()==0)
 LIVE{kind='instance',type='none',id=0} walk(300) assert(whole()>0)
 LIVE{kind='instance',type='pvp',id=30} local n=whole() walk(700) assert(whole()==n)",
    );
}
