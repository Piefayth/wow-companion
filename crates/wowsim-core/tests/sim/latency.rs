use super::*;
use crate::tests::{VMS, mirror, prepared, root, session, with_default_pack};

fn fresh(pack: &pack::Pack, id: &str) -> [V; 2] {
    prepared(pack, |s| {
        boot(s, true, &[], None).unwrap();
        SUITE.scenarios[id].replay(s, true, false, false).unwrap()
    })
}

#[test]
fn frame_budget() {
    let cases = &SUITE.scenarios;
    assert_eq!(cases.len(), 51);
    assert_eq!(SUITE.tabs.len(), 5);
    assert_eq!(
        cases["house.sell"].fixture,
        ["keyboard", "house", "full_bag"]
    );
    assert_eq!(
        cases["home.search"].action,
        Action::Steps(vec![json!({"op":"key","key":"f"})])
    );
    let mut ids: Vec<_> = cases.keys().collect();
    ids.sort_by_key(|id| blake3::hash(id.as_bytes()).as_bytes().to_owned());
    // One booted VM per batch, restored to its snapshot before each scenario.
    let batches: Vec<_> = ids.chunks(ids.len().div_ceil(VMS)).collect();
    wc_tickets::par_for_each(&batches, VMS, |batch| {
        with_default_pack(|pack| {
            prepared(pack, |s| {
                boot(s, true, &[], None).unwrap();
                let snap = s.sim.snapshot();
                for &id in batch.iter() {
                    s.sim.restore(&snap);
                    let trace = cases[id].replay(s, true, false, false).unwrap();
                    if id == "tab.r1.chat-compendium" {
                        s.lua(r#"
                            assert(HarvestChecklist.JournalRestored())
                            local merchants = 0
                            for e in pairs(WowCompanionCompendium.BookUI.model.services.entities) do
                                if e.npc and e.npc > 900000 and HarvestChecklist.Book.Holds(e, "vendor") then
                                    merchants = merchants + 1
                                end
                            end
                            assert(merchants == 214, merchants)
                        "#);
                    }
                    for (i, (phase, out)) in ["cold", "warm"].into_iter().zip(&trace).enumerate() {
                        let summary = Summary::new(out);
                        let errors = summary.physics(cases[id].action.limits(i));
                        assert!(errors.is_empty(), "{id} {phase}: {errors:?}");
                    }
                }
            })
        })
    });
}

#[test]
fn planted_work() {
    let last = SUITE.scenarios[TAB].observe + REFERENCE;
    let plans = [
        ("clean", json!({})),
        ("unpainted", json!({"paint":false})),
        ("late", json!({"paint":10})),
        ("idle", json!({"idle":140})),
        ("coincident", json!({"idle":140,"paint":140})),
        ("deferred_widget", json!({"widget":last})),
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
        (
            "press_empty",
            json!({"press":true,"resume":true,"iterations":0}),
        ),
        (
            "press_full",
            json!({"press":true,"resume":true,"iterations":5000}),
        ),
        (
            "after_empty",
            json!({"frame":4,"resume":true,"iterations":0}),
        ),
        (
            "after_full",
            json!({"frame":4,"resume":true,"iterations":5000}),
        ),
    ];
    let mouse = [
        ("mouse", json!({"paint":false})),
        ("filled", json!({"paint":false,"frame":1,"entries":100000})),
    ];
    let mut rows = BTreeMap::new();
    with_default_pack(|pack| {
        for (id, group) in [(TAB, &plans[..]), (MOUSE, &mouse[..])] {
            prepared(pack, |s| {
                boot(s, true, &[], None).unwrap();
                let case = &SUITE.scenarios[id];
                case.open(s).unwrap();
                if id == MOUSE {
                    case.measure(s, false, false).unwrap();
                    case.open(s).unwrap();
                }
                let ready = s.sim.snapshot();
                for &(name, ref plan) in group {
                    s.sim.restore(&ready);
                    s.sim
                        .call_chunk_json(
                            include_str!("work.lua"),
                            "@WowCompanion_Window/Planted.lua",
                            plan,
                        )
                        .unwrap();
                    rows.insert(name, Summary::new(&case.measure(s, false, false).unwrap()));
                }
            });
        }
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
    assert_eq!(
        (
            rows["clean"].values["settle"],
            rows["late"].values["settle"]
        ),
        (3, 10)
    );
    assert!(rows["clean"].compare(&rows["unpainted"])[0].starts_with("behaviour change:"));
    assert_eq!(rows["idle"].values["settle"], 3);
    assert_eq!(rows["coincident"].values["settle"], 140);
    assert!(rows["coincident"].unsettled());
    assert_eq!(rows["deferred_widget"].values["widgets"], rows["clean"].values["widgets"] + 1);
    check("deferred_widget", "clean", &["widgets"]);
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
        assert_eq!(
            rows[full.as_str()].values[m] - rows[empty.as_str()].values[m],
            2 * 5000
        );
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
        boot(s, true, &[], None).unwrap();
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
        boot(s, false, &[], None).unwrap();
        for id in [
            "menu.chat",
            "list.down.compendium-home",
            "open.errands-front",
            "panel.r2",
            "tab.mouse.chat-compendium",
            "scroll.wheel.compendium-zone",
        ] {
            let case = &SUITE.scenarios[id];
            case.open(s).unwrap();
            s.lua(
                r#"
                local turns, firstTurn = {}
                WC.Background(function() return true end, "input", true, nil, turns)
                C_Timer.After(0, function() firstTurn = turns.input == 1 and not turns.ran end)
                function InputYielded() return firstTurn and turns.ran == 1 end
            "#,
            );
            case.action.dispatch(s).unwrap();
            assert_eq!(s.lua("return InputYielded()"), true, "{id}");
        }
    })
}

#[test]
fn slowdown_and_setup_boundaries() {
    with_default_pack(|pack| {
        let before = fresh(pack, TAB);
        prepared(pack, |s| {
            boot(s, true, &[], None).unwrap();
            let snap = s.sim.snapshot();
            let cases = &SUITE.scenarios;
            assert_eq!(cases["house.buy"].open(s).unwrap(), 2);
            assert_eq!(cases["house.cloth"].open(s).unwrap(), 3);
            s.sim.restore(&snap);
            assert_eq!(cases[TAB].replay(s, true, false, false).unwrap(), before);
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
            cases[TAB].open(s).unwrap();
            let slowed = Summary::new(&cases[TAB].measure(s, false, false).unwrap());
            assert!(
                slowed
                    .compare(&Summary::new(&before[0]))
                    .iter()
                    .any(|v| v.starts_with("press "))
            );
            s.sim.restore(&snap);
            s.sim
                .exec_named(include_str!("clean.lua"), "@AssertClean.lua")
                .unwrap();
            s.sim.restore(&snap);
            assert_eq!(cases[TAB].replay(s, true, false, false).unwrap(), before);
        })
    })
}

#[test]
fn saved_problems() {
    session(&root(), &[], |s| {
        // Count from boot so moving the same sorts to registration cannot pass.
        s.lua(
            r#"
                local sort = table.sort
                settingsSorts = 0
                function table.sort(rows, less)
                    if WC and WC.SettingsPage and rows == WC.Kept("SettingsPage").rows then
                        settingsSorts = settingsSorts + 1
                    end
                    return sort(rows, less)
                end
            "#,
        );
        boot(s, true, &[], None).unwrap();
        s.clean();
        let case = &SUITE.scenarios["tab.r1.errands-settings"];
        case.open(s).unwrap();
        let cost = Summary::new(&case.measure(s, false, false).unwrap());
        let sorts = s.lua("return settingsSorts").as_u64().unwrap();
        println!("Settings sorts={sorts} {}", cost.describe());
        assert!(sorts <= 1, "{sorts} Settings sorts");
        assert_eq!(cost.physics(case.action.limits(0)), Vec::<String>::new());
        s.lua(
            r#"
                function checkProblems(count)
                    local rows, history = WC.Kept("SettingsPage").rows, WC.Problems()
                    assert(#history == count)
                    local i = 1
                    while rows[i].row.key ~= "Problems" do i = i + 1 end
                    assert(rows[i].row.value() == tostring(count))
                    for j, p in ipairs(history) do
                        local e = rows[i+j]
                        assert(e.row.key == "problem_" .. j and e.frame:IsVisible())
                        assert(e.frame.name:GetText() == date("%H:%M", p.at))
                        local _, value = e.frame:GetRegions()
                        assert(value:GetText() == WC.Style.BAD .. p.text .. "|r")
                    end
                end
                checkProblems(29)
            "#,
        );
        s.lua("WC.Problem('a problem of this session')");
        assert_eq!(
            s.lua("return Diagnostics().problems"),
            json!(["a problem of this session"])
        );
        s.tick(1., 1).unwrap();
        s.lua("checkProblems(30) WC.Problem('newest')");
        s.tick(1., 1).unwrap();
        s.lua(
            r#"
                checkProblems(30)
                WowCompanionLog.SelectTab("Errands")
                WC.SettingsPage.Toggle(true)
                checkProblems(30)
            "#,
        );
    })
}

#[test]
fn archive_format() {
    let tmp = Temp::new("archive");
    let archive = tmp.0.join("Harvest_Archive");
    assert!(!wowsim_core::record::exists(root().join("Harvest_Archive")));
    let run = |build: &str| {
        session(&root(), std::slice::from_ref(&archive), |s| {
            s.run(&json!({"op":"boot","fixtures":s.pack.fixtures(),"build":build}))
                .map_err(|e| e.to_string())?;
            Ok::<_, String>(s.lua("local v,b=GetBuildInfo() return {v,b,HarvestArchiveDB.format}"))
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
            format!("HarvestArchiveDB = {{ format = {format} }}"),
        )
        .unwrap()
    };
    write(23);
    assert_eq!(run(build).unwrap(), json!(["1.60.1", "71427", 23]));
    assert_eq!(run("1.60.1.99999").unwrap(), json!(["1.60.1", "99999", 23]));
    write(22);
    let err = run(build).unwrap_err();
    assert!(err.contains("22") && err.contains("23"), "{err}");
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
    wowsim_core::record::copy(env::current_exe().unwrap(), &exe).unwrap();
    mirror(&root(), &tmp.0.join("addon"), |from, to| {
        wowsim_core::record::hard_link(from, to).unwrap()
    });
    let fixtures = Path::new("crates/wowsim-core/src/fixtures.lua");
    fs::create_dir_all(tmp.0.join(fixtures.parent().unwrap())).unwrap();
    wowsim_core::record::copy(
        root().parent().unwrap().join(fixtures),
        tmp.0.join(fixtures),
    )
    .unwrap();
    let mut child = std::process::Command::new(exe)
        .args(["--exact", "latency::tests::checkout_paths"])
        .env("WOWSIM_RELOCATED_TEST", &tmp.0)
        .spawn()
        .unwrap();
    let expected = json!(measure(&root()));
    assert!(child.wait().unwrap().success());
    let moved: V = serde_json::from_slice(&wowsim_core::record::read(tmp.0.join("traces")).unwrap()).unwrap();
    assert_eq!(moved, expected);
}

#[test]
fn fixed_intervals() {
    let trace = |work: &[i64],
                 settle: usize,
                 press: i32,
                 last: i32,
                 idle: i32,
                 end: i32,
                 field: &str| {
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
    for (head, before, costs) in [
        (&spike, &spread, vec!["peak 110 -> 190"]),
        (&spread, &spike, vec![]),
    ] {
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
    assert_eq!(
        idle.compare(&last),
        [format!("steady_alloc 0 -> {REFERENCE}")]
    );
    assert_eq!(busy.compare(&clean), ["steady 0 -> 1"]);
    assert!(clean.compare(&busy).is_empty() && clean.compare(&idle).is_empty());
    let limit = SUITE.scenarios["home.search"].observe;
    let unsettled = trace(&vec![0; limit], limit, 0, 0, 0, 0, "");
    let mut settled = base(&vec![1; limit]);
    for changes in [unsettled.compare(&settled), settled.compare(&unsettled)] {
        assert_eq!(changes.len(), 1);
        assert!(changes[0].starts_with("unsettled:"));
    }
    assert!(unsettled.physics(None)[0].starts_with("unsettled:"));
    assert!(settled.physics(None).is_empty());
    settled.values.insert("peak", BUDGET + 1);
    assert!(settled.physics(None)[0].starts_with("frame budget exceeded:"));
    let action = &SUITE.scenarios[TAB].action;
    for visit in 0..2 {
        let limits = action.limits(visit).unwrap();
        let mut sample = settled.clone();
        sample.values.extend(limits.metrics());
        assert!(sample.physics(Some(limits)).is_empty());
        for metric in ["press", "api", "widgets", "peak", "peak_api", "settle"] {
            let mut over = sample.clone();
            *over.values.get_mut(metric).unwrap() += 1;
            assert!(over.physics(Some(limits))[0].contains(metric));
        }
    }
}
