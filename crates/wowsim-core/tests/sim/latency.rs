use super::*;
use std::sync::LazyLock;

const PER_MS: i64 = 1 << 17;
const BUDGET: i64 = 1000 * PER_MS / 60;
const REFERENCE: usize = 60;
const TAB: &str = "tab.r1.compendium-counter";
const MOUSE: &str = "mouse.row.counter-front";
const METRICS: [&str; 16] = [
    "press",
    "press_c",
    "api",
    "press_alloc",
    "settle",
    "after",
    "after_c",
    "after_api",
    "alloc",
    "peak",
    "peak_c",
    "peak_api",
    "steady",
    "steady_c",
    "steady_api",
    "steady_alloc",
];

#[derive(serde::Deserialize)]
struct Case {
    mode: String,
    screen: String,
    setup: Vec<V>,
    ops: Vec<V>,
    fixture: Vec<String>,
    observe: usize,
    check: String,
}
#[derive(serde::Deserialize)]
struct Suite {
    helpers: String,
    fixtures: BTreeMap<String, String>,
    scenarios: BTreeMap<String, Case>,
}
static SUITE: LazyLock<Suite> = LazyLock::new(|| serde_json::from_str(include_str!("../../src/latency.json")).unwrap());

fn boot(s: &mut Session, count: bool) {
    s.do_op(json!({"op":"probe","per_ms":if count {json!(PER_MS)}else{json!(false)}}));
    s.do_op(json!({"op":"boot","rich":true,"saves":[]}));
    s.sim.exec_named(&SUITE.helpers, "@input_latency_helpers").unwrap();
}

fn input(s: &mut Session, op: &V) {
    match op["op"].as_str().unwrap() {
        "click" | "wheel" => {
            let xy = s.lua(&format!("return Centre({})", op["target"].as_str().unwrap()));
            let scale = s.lua("return UIParent:GetEffectiveScale()").as_f64().unwrap();
            s.do_op(
                json!({"op":"mouse","action":op["op"],"button":op["button"],"delta":op["delta"],
                "x":xy[0].as_f64().unwrap()*scale,"y":800.-xy[1].as_f64().unwrap()*scale}),
            );
        }
        _ => {
            s.run(op).unwrap();
        }
    }
}

impl Case {
    fn open(&self, s: &mut Session) -> usize {
        s.lua("_INPUT_LATENCY.Arm()");
        s.do_op(json!({"op":"size","size":"medium"}));
        s.do_op(json!({"op":"mode","mode":self.mode}));
        s.do_op(json!({"op":"goto","screen":self.screen}));
        let mut waits = 0;
        let mut settle = |s: &mut Session| {
            s.frames(120);
            waits += 1;
        };
        settle(s);
        for op in &self.setup {
            if let Some(code) = op.as_str() {
                s.lua(code);
            } else if op["op"] == "wait" {
                settle(s)
            } else {
                input(s, op)
            }
        }
        if !self.setup.is_empty() {
            settle(s)
        }
        s.lua("Diagnostics(true)");
        waits
    }
    fn measure(&self, s: &mut Session) -> V {
        s.sim
            .eval_json(
                "_INPUT_LATENCY.Press(...)",
                "@session",
                &json!({"observe":self.observe,"profile":false,"alloc":false}),
            )
            .unwrap();
        for op in &self.ops {
            input(s, op)
        }
        let n = s.lua("return _INPUT_LATENCY.Remaining()").as_u64().unwrap();
        s.frames(n + REFERENCE as u64);
        let out = s.lua("return _INPUT_LATENCY.Disarm()");
        s.lua("local d=Diagnostics(true) assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])");
        out
    }
    fn replay(&self, s: &mut Session) -> [V; 2] {
        if !self.fixture.is_empty() {
            let code = self
                .fixture
                .iter()
                .map(|k| SUITE.fixtures[k].as_str())
                .collect::<String>();
            s.lua(&code);
        }
        ["cold", "warm"].map(|_| {
            self.open(s);
            let out = self.measure(s);
            if !self.check.is_empty() {
                s.lua(&self.check);
            }
            out
        })
    }
}

#[derive(Debug, PartialEq, Clone)]
struct Summary {
    screen: V,
    observe: usize,
    values: BTreeMap<&'static str, i64>,
}
impl Summary {
    fn new(out: &V) -> Self {
        let observe = out["observe"].as_u64().unwrap() as usize;
        let mut values = BTreeMap::from([("settle", out["settle"].as_i64().unwrap())]);
        let mut frames = 0;
        for p in out["phases"].as_array().unwrap() {
            let frame = p["name"] == "frame";
            let keys = if !frame {
                ["press", "press_c", "api", "press_alloc"]
            } else if frames < observe {
                ["after", "after_c", "after_api", "alloc"]
            } else {
                ["steady", "steady_c", "steady_api", "steady_alloc"]
            };
            for (key, field) in keys.into_iter().zip(["ours", "blocks", "api", "bytes"]) {
                *values.entry(key).or_default() += p[field].as_i64().unwrap();
            }
            if frame {
                for (key, field) in [("peak", "ours"), ("peak_c", "blocks"), ("peak_api", "api")] {
                    let v = values.entry(key).or_default();
                    *v = (*v).max(p[field].as_i64().unwrap());
                }
                frames += 1;
            }
        }
        assert_eq!(frames, observe + REFERENCE);
        Self {
            screen: out["screen"].clone(),
            observe,
            values,
        }
    }
    fn unsettled(&self) -> bool {
        self.values["settle"] >= self.observe as i64
    }
    fn physics(&self) -> Vec<String> {
        let mut errors = vec![];
        if self.unsettled() {
            errors.push(format!("unsettled: {}/{}", self.values["settle"], self.observe));
        }
        for i in ["press", "peak"] {
            if self.values[i] > BUDGET {
                errors.push(format!("frame budget exceeded: {} {} > {BUDGET}", i, self.values[i]));
            }
        }
        errors
    }
    fn describe(&self) -> String {
        let mut text = format!("screen={}", self.screen);
        for m in METRICS {
            text += &format!(" {m}={}", self.values[m]);
        }
        text
    }
    fn compare(&self, b: &Self) -> Vec<String> {
        assert_eq!(self.observe, b.observe);
        if self.unsettled() || b.unsettled() {
            return vec![format!(
                "unsettled: {} -> {}",
                b.values["settle"], self.values["settle"]
            )];
        }
        let mut changes = vec![];
        if self.screen != b.screen {
            changes.push(format!(
                "behaviour change:\n  base {}\n  head {}",
                b.describe(),
                self.describe()
            ));
        }
        for m in METRICS {
            let (old, new) = (b.values[m], self.values[m]);
            if new > old {
                changes.push(format!("{m} {old} -> {new}"));
            }
        }
        changes
    }
}

fn fresh(pack: &pack::Pack, id: &str) -> [V; 2] {
    prepared(pack, |s| {
        boot(s, true);
        SUITE.scenarios[id].replay(s)
    })
}

#[test]
fn frame_budget_and_restore() {
    let cases = &SUITE.scenarios;
    assert_eq!(cases.len(), 47);
    assert_eq!(cases["house.sell"].fixture, ["keyboard", "house", "full_bag"]);
    assert_eq!(cases["home.search"].ops, [json!({"op":"key","key":"f"})]);
    let mut ids: Vec<_> = cases.keys().collect();
    ids.sort_by_key(|id| blake3::hash(id.as_bytes()).as_bytes().to_owned());
    // A worker holds a live VM, its snapshot and a second, independently booted VM.
    // Six workers fit alongside the other tests under wc-dev's 4 GiB process limit.
    let workers = std::thread::available_parallelism().unwrap().get().min(6);
    let pending = std::sync::Mutex::new(ids.into_iter());
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| {
                let pack = pack::Pack::load(&root(), &[]).unwrap();
                prepared(&pack, |s| {
                    boot(s, true);
                    let snap = s.sim.snapshot();
                    let gc = "return collectgarbage('count')";
                    let random = "return {math.random(1,100000),math.random(1,100000),math.random(1,100000)}";
                    let heap = s.lua(gc);
                    s.sim.restore(&snap);
                    let stream = s.lua(random);
                    s.sim
                        .exec_named(include_str!("leaks.lua"), "@PlantedLeaks.lua")
                        .unwrap();
                    loop {
                        let Some(id) = pending.lock().unwrap().next() else {
                            break;
                        };
                        s.sim.restore(&snap);
                        assert_eq!(s.lua(gc), heap, "GC before {id}");
                        s.sim.restore(&snap);
                        assert_eq!(s.lua(random), stream, "random before {id}");
                        s.sim.restore(&snap);
                        s.sim.exec_named(include_str!("clean.lua"), "@AssertClean.lua").unwrap();
                        s.sim.restore(&snap);
                        let restored = cases[id].replay(s);
                        s.sim
                            .exec_named(include_str!("leaks.lua"), "@PlantedLeaks.lua")
                            .unwrap();
                        for (phase, (a, b)) in ["cold", "warm"].into_iter().zip(restored.iter().zip(fresh(&pack, id))) {
                            let summary = Summary::new(a);
                            assert_eq!(summary, Summary::new(&b), "{id} {phase}");
                            assert_eq!(summary.physics(), Vec::<String>::new(), "{id} {phase}");
                            for (i, (p, q)) in a["phases"]
                                .as_array()
                                .unwrap()
                                .iter()
                                .zip(b["phases"].as_array().unwrap())
                                .enumerate()
                            {
                                assert_eq!(p, q, "{id} {phase} {i}");
                            }
                            assert_eq!(a, &b, "{id} {phase}");
                        }
                    }
                })
            });
        }
    });
}

#[test]
fn planted_work() {
    let plans = [
        ("clean", json!({})),
        ("unpainted", json!({"paint":false})),
        ("late", json!({"paint":10})),
        ("masked", json!({"frame":2,"iterations":1100})),
        ("press", json!({"press":true})),
        ("press_co", json!({"press":true,"resume":true})),
        ("frame2", json!({"frame":2})),
        ("frame2_co", json!({"frame":2,"resume":true})),
        ("frame4", json!({"frame":4})),
        ("frame4_co", json!({"frame":4,"resume":true})),
        ("small", json!({"frame":2,"entries":32})),
        ("large", json!({"frame":4,"entries":8192})),
        ("every", json!({"every":true,"iterations":2000})),
        ("third", json!({"third":true,"iterations":2000})),
        ("mouse", json!({"paint":false})),
        ("filled", json!({"paint":false,"frame":1,"entries":100000})),
        ("press_empty", json!({"press":true,"resume":true,"iterations":0})),
        ("press_full", json!({"press":true,"resume":true,"iterations":5000})),
        ("after_empty", json!({"frame":4,"resume":true,"iterations":0})),
        ("after_full", json!({"frame":4,"resume":true,"iterations":5000})),
    ];
    let rows: BTreeMap<_, _> = session(&root(), &[], |s| {
        boot(s, true);
        let snap = s.sim.snapshot();
        plans
            .into_iter()
            .map(|(name, mut plan)| {
                s.sim.restore(&snap);
                let mouse = matches!(name, "mouse" | "filled");
                let case = &SUITE.scenarios[if mouse { MOUSE } else { TAB }];
                case.open(s);
                if mouse {
                    case.measure(s);
                    case.open(s);
                }
                if plan["paint"].is_null() {
                    plan["paint"] = json!(3);
                }
                if plan["iterations"].is_null() {
                    plan["iterations"] = json!(3000);
                }
                s.sim
                    .call_chunk_json(include_str!("work.lua"), "@WowCompanion_Window/Planted.lua", &plan)
                    .unwrap();
                (name, Summary::new(&case.measure(s)))
            })
            .collect()
    });
    let check = |a: &str, b: &str, metrics: &[&str]| {
        let costs = rows[a].compare(&rows[b]);
        if metrics.is_empty() {
            assert!(costs.is_empty(), "{a} vs {b}: {costs:?}");
        }
        for metric in metrics {
            assert!(
                costs.iter().any(|v| v.starts_with(&format!("{metric} "))),
                "{a} vs {b}: {costs:?}"
            );
        }
    };
    assert_eq!((rows["clean"].values["settle"], rows["late"].values["settle"]), (3, 10));
    assert!(rows["clean"].compare(&rows["unpainted"])[0].starts_with("behaviour change:"));
    check("clean", "unpainted", &["settle"]);
    check("clean", "late", &[]);
    check("masked", "late", &["after"]);
    for name in ["small", "large"] {
        check(name, "clean", &["alloc"]);
    }
    check("late", "small", &["settle"]);
    for name in ["press", "press_co"] {
        check(name, "clean", &["press"]);
    }
    for name in ["frame2", "frame4"] {
        check(name, "clean", &["after"]);
        check(name, "press", &["after"]);
        check(&format!("{name}_co"), "clean", &["after"]);
    }
    for m in ["press", "after"] {
        let (full, empty) = (format!("{m}_full"), format!("{m}_empty"));
        assert_eq!(rows[full.as_str()].values[m] - rows[empty.as_str()].values[m], 2 * 5000);
        check(&full, &empty, &[m]);
    }
    for m in ["every", "third"] {
        check(m, "clean", &["steady"]);
        check("clean", m, &[]);
    }
    for m in ["mouse", "filled"] {
        assert_eq!(rows[m].values["settle"], 0);
    }
    check("filled", "mouse", &["after", "alloc", "peak"]);
}

#[test]
fn clocks_and_random() {
    session(&root(), &[], |s| {
        boot(s, true);
        let press = r#"
            local seen = GetTime()
            _INPUT_LATENCY.Press({observe=1})
            assert(GetTime() == seen)
            return {GetTime(), GetTimePreciseSec(), time(), debugprofilestop(), math.random()}
        "#;
        s.lua("_INPUT_LATENCY.Arm()");
        s.tick(1., 1).unwrap();
        let cold = s.lua(press);
        s.lua("math.random() C_Timer.After(3,function() fired=GetTime() end)");
        s.tick(1., 1).unwrap();
        s.lua("_INPUT_LATENCY.Disarm()");
        s.lua("_INPUT_LATENCY.Arm() math.random()");
        s.tick(1., 1).unwrap();
        assert_eq!(s.lua(press), cold);
        s.tick(1., 1).unwrap();
        s.lua("assert(fired==2) _INPUT_LATENCY.Disarm()");
    })
}

#[test]
fn first_update() {
    session(&root(), &[], |s| {
        boot(s, false);
        for id in [
            "menu.chat",
            "list.down.compendium-home",
            "open.errands-front",
            "panel.r2",
            "tab.mouse.chat-compendium",
            "scroll.wheel.compendium-zone",
        ] {
            let case = &SUITE.scenarios[id];
            case.open(s);
            s.lua(
                r#"
                local turns, firstTurn = {}
                WC.Background(function() return true end, turns, true)
                C_Timer.After(0, function() firstTurn = turns.input == 1 and not turns.ran end)
                function InputYielded() return firstTurn and turns.ran == 1 end
            "#,
            );
            for op in &case.ops {
                input(s, op);
            }
            assert_eq!(s.lua("return InputYielded()"), true, "{id}");
        }
    })
}

#[test]
fn slowdown_and_setup_boundaries() {
    let pack = pack::Pack::load(&root(), &[]).unwrap();
    let before = fresh(&pack, TAB);
    prepared(&pack, |s| {
        boot(s, true);
        let snap = s.sim.snapshot();
        let cases = &SUITE.scenarios;
        assert_eq!(cases["house.buy"].open(s), 2);
        assert_eq!(cases["house.cloth"].open(s), 3);
        s.sim.restore(&snap);
        assert_eq!(cases[TAB].replay(s), before);
        s.sim.restore(&snap);
        s.sim
            .exec_named(include_str!("leaks.lua"), "@PlantedLeaks.lua")
            .unwrap();
        s.sim
            .exec_named(
                "local select=WowCompanionLog.SelectTab WowCompanionLog.SelectTab=function(...) return select(...) end",
                "@WowCompanion_Window/Planted.lua",
            )
            .unwrap();
        cases[TAB].open(s);
        let slowed = Summary::new(&cases[TAB].measure(s));
        assert!(
            slowed
                .compare(&Summary::new(&before[0]))
                .iter()
                .any(|v| v.starts_with("press "))
        );
        s.sim.restore(&snap);
        s.sim.exec_named(include_str!("clean.lua"), "@AssertClean.lua").unwrap();
        s.sim.restore(&snap);
        assert_eq!(cases[TAB].replay(s), before);
    })
}

#[test]
fn saved_problems() {
    let tmp = Temp::new("saves");
    let save = tmp.0.join("WowCompanion.lua");
    fs::write(
        &save,
        r#"WowCompanionDB = { problems = { { at = 1, text = "a problem of an earlier session" } } }"#,
    )
    .unwrap();
    session(&root(), &[], |s| {
        s.do_op(json!({"op":"boot","saves":[save]}));
        s.clean();
        s.lua("WC.Problem('a problem of this session')");
        assert_eq!(
            s.lua("return Diagnostics().problems"),
            json!(["a problem of this session"])
        );
    })
}

#[test]
fn archive_build() {
    let tmp = Temp::new("archive");
    let archive = tmp.0.join("Harvest_Archive");
    assert!(!root().join("Harvest_Archive").exists());
    let run = |build: &str| {
        session(&root(), std::slice::from_ref(&archive), |s| {
            s.run(&json!({"op":"boot","rich":true,"build":build}))
                .map_err(|e| e.to_string())?;
            Ok::<_, String>(s.lua("local v,b=GetBuildInfo() return {v,b,HarvestArchiveDB.build}"))
        })
    };
    let build = "1.60.1.71427";
    assert!(
        pack::Pack::load(&root(), std::slice::from_ref(&archive))
            .err()
            .unwrap()
            .to_string()
            .contains("Harvest_Archive")
    );
    fs::create_dir(&archive).unwrap();
    fs::write(
        archive.join("Harvest_Archive.toc"),
        "## Interface: 16001\n## Group: WowCompanion\nArchive.lua\n",
    )
    .unwrap();
    let write = |format: u32| {
        fs::write(
            archive.join("Archive.lua"),
            format!("HarvestArchiveDB = {{ format = {format}, build = '71427' }}"),
        )
        .unwrap()
    };
    write(21);
    assert_eq!(run(build).unwrap(), json!(["1.60.1", "71427", "71427"]));
    let err = run("1.60.1.99999").unwrap_err();
    assert!(err.contains("71427") && err.contains("99999"), "{err}");
    write(20);
    let err = run(build).unwrap_err();
    assert!(err.contains("20") && err.contains("21"), "{err}");
}

#[test]
fn checkout_paths() {
    let measure = |root: &Path| {
        let pack = pack::Pack::load(root, &[]).unwrap();
        ["tab.r1.settings-chat", "list.down.counter-sell", MOUSE].map(|id| fresh(&pack, id))
    };
    if let Some(path) = env::var_os("WOWSIM_RELOCATED_TEST") {
        let path = PathBuf::from(path);
        fs::write(
            path.join("traces"),
            serde_json::to_vec(&measure(&path.join("addon"))).unwrap(),
        )
        .unwrap();
        return;
    }
    let tmp = Temp::new("another checkout");
    let exe = tmp.0.join("wowsim.exe");
    fs::copy(env::current_exe().unwrap(), &exe).unwrap();
    mirror(&root(), &tmp.0.join("addon"), |from, to| {
        fs::hard_link(from, to).unwrap()
    });
    let mut child = std::process::Command::new(exe)
        .args(["--exact", "tests::latency::checkout_paths"])
        .env("WOWSIM_RELOCATED_TEST", &tmp.0)
        .spawn()
        .unwrap();
    let expected = json!(measure(&root()));
    assert!(child.wait().unwrap().success());
    let moved: V = serde_json::from_slice(&fs::read(tmp.0.join("traces")).unwrap()).unwrap();
    assert_eq!(moved, expected);
}

#[test]
fn fixed_intervals() {
    let trace = |work: &[i64], settle: usize, press: i32, last: i32, idle: i32, end: i32, field: &str| {
        let mut phases = vec![json!({"name":"press","ours":0,"api":1,"blocks":0,"bytes":press})];
        for i in 0..work.len() + REFERENCE {
            let bytes = if i == work.len() - 1 {
                last
            } else if i >= work.len() {
                idle
            } else {
                0
            };
            let ours = if i == work.len() + REFERENCE - 1 {
                end as i64
            } else {
                work.get(i).copied().unwrap_or(0)
            };
            phases.push(json!({"name":"frame","ours":ours,"api":i64::from(field=="api"),"blocks":i64::from(field=="blocks"),"bytes":bytes}));
        }
        Summary::new(&json!({"screen":1,"observe":work.len(),"settle":settle,"phases":phases}))
    };
    let base = |work: &[i64]| trace(work, 2, 0, 0, 0, 0, "");
    let spread = base(&[110, 110, 10, 10, 10]);
    let mut spike = base(&[190, 30, 10, 10, 10]);
    assert_eq!(spike.compare(&spread), ["peak 110 -> 190"]);
    spike.screen = json!(2);
    for (head, before, costs) in [(&spike, &spread, vec!["peak 110 -> 190"]), (&spread, &spike, vec![])] {
        let changes = head.compare(before);
        assert_eq!(
            changes[0],
            format!(
                "behaviour change:\n  base {}\n  head {}",
                before.describe(),
                head.describe()
            )
        );
        assert_eq!(&changes[1..], costs);
    }
    let post = base(&[110, 110, 10, 60, 10]);
    assert_eq!(post.compare(&spread), ["after 250 -> 300"]);
    assert!(spread.compare(&post).is_empty());
    let work = &[1, 1, 1];
    let clean = base(work);
    for (field, suffix) in [("api", "api"), ("blocks", "c")] {
        assert_eq!(
            trace(work, 2, 0, 0, 0, 0, field).compare(&clean),
            [
                format!("after_{suffix} 0 -> 3"),
                format!("peak_{suffix} 0 -> 1"),
                format!("steady_{suffix} 0 -> {REFERENCE}")
            ]
        );
    }
    let press = trace(work, 2, 1, 0, 0, 0, "");
    let last = trace(work, 2, 0, 1, 0, 0, "");
    let idle = trace(work, 2, 0, 0, 1, 0, "");
    let busy = trace(work, 2, 0, 0, 0, 1, "");
    assert_eq!(last.compare(&press), ["alloc 0 -> 1"]);
    assert_eq!(press.compare(&last), ["press_alloc 0 -> 1"]);
    assert_eq!(idle.compare(&last), [format!("steady_alloc 0 -> {REFERENCE}")]);
    assert_eq!(busy.compare(&clean), ["steady 0 -> 1"]);
    assert!(clean.compare(&busy).is_empty() && clean.compare(&idle).is_empty());
    let limit = SUITE.scenarios["home.search"].observe;
    let unsettled = trace(&vec![0; limit], limit, 0, 0, 0, 0, "");
    let mut settled = base(&vec![1; limit]);
    for changes in [unsettled.compare(&settled), settled.compare(&unsettled)] {
        assert_eq!(changes.len(), 1);
        assert!(changes[0].starts_with("unsettled:"));
    }
    assert!(unsettled.physics()[0].starts_with("unsettled:"));
    assert!(settled.physics().is_empty());
    settled.values.insert("peak", BUDGET + 1);
    assert!(settled.physics()[0].starts_with("frame budget exceeded:"));
}
