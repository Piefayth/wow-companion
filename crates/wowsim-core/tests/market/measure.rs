use super::*;
use std::fmt::Write;

#[test]
fn plates() {
    let mut r = Random::new(1);
    let mut g = Game::new();
    let mode = read("addon/Harvest/Mode.lua");
    let normal = [
        "nameplateShowFriendlyNpcs",
        "nameplateShowEnemies",
        "nameplateShowEnemyMinus",
        "nameplateShowAll",
    ];
    let dim = [
        "nameplateMinAlpha",
        "nameplateMaxAlpha",
        "nameplateSelectedAlpha",
        "nameplateOccludedAlphaMult",
    ];
    let distance = "nameplateMaxDistance";
    for _ in 0..200 {
        let mut truth = BTreeMap::new();
        for key in normal {
            truth.insert(key, r.pick(&["0", "1"]));
        }
        for key in dim {
            truth.insert(key, r.pick(&["0.6", "1", "0.4"]));
        }
        truth.insert(distance, r.pick(&["20", "45", "60"]));
        let check = |now: &Value, truth: &BTreeMap<&str, &str>| {
            for (&key, &v) in truth {
                assert_eq!(now[key], v, "{key}");
            }
        };
        let names = truth.keys().copied().collect::<Vec<_>>();
        g.run(include_str!("plate.lua"));
        g.call("CV=...", &json!(truth));
        g.run(&mode);
        g.run("Fire('PLAYER_LOGIN')");
        let (mut on, mut hidden) = (false, false);
        let mut touched = BTreeSet::new();
        for _ in 0..r.int(1, 12) {
            match r.below(4) {
                0 => {
                    on = !on;
                    if on {
                        touched.clear();
                    }
                    g.run(&format!("HarvestDB.mode={on} Harvest.ModeApply()"));
                }
                1 => {
                    hidden = !hidden;
                    g.run(&format!(
                        "HarvestDB.modeHidden={hidden} Harvest.ModeApply()"
                    ));
                }
                2 => {
                    let name = r.pick(&names);
                    let v = r.pick(&["0", "1", "0.5", "30", "45"]);
                    truth.insert(name, v);
                    touched.insert(name);
                    g.run(&format!("C_CVar.SetCVar('{name}','{v}')"));
                }
                _ => {
                    check(&g.eval("Fire('PLAYER_LOGOUT') return CV"), &truth);
                    g.run("Fire('PLAYER_LOGIN')");
                }
            }
            let now = g.eval("return CV");
            if !on {
                check(&now, &truth);
                continue;
            }
            for key in normal {
                if !touched.contains(key) {
                    assert_eq!(now[key], "1");
                }
            }
            for key in dim {
                if !hidden {
                    assert_eq!(now[key], truth[key]);
                } else if !touched.contains(key) {
                    assert_eq!(now[key], "0");
                }
            }
            if !touched.contains(distance) {
                assert!(now[distance].as_str().unwrap().parse::<f64>().unwrap() >= 45.);
            }
        }
    }
}

#[test]
fn height() {
    let mut g = model();
    g.run(&read("addon/Harvest/Anchors.lua"));
    let mut r = Random::new(1);
    let mut spare = None;
    let mut normal = |r: &mut Random| {
        if let Some(n) = spare.take() {
            return n;
        }
        let theta = r.unit() * std::f64::consts::TAU;
        let radius = (-2. * (1. - r.unit()).ln()).sqrt();
        spare = Some(theta.sin() * radius);
        theta.cos() * radius
    };
    let solve = "local z,err=M.Height(...) if z then return {z,err} end";
    for inst in [0, 1] {
        let flat: Vec<f64> =
            serde_json::from_value(g.eval(&format!("return Harvest.Anchors[{inst}]"))).unwrap();
        let anchors = flat.chunks_exact(4).collect::<Vec<_>>();
        if inst == 1 {
            let live = [
                (23, 115.1218),
                (35, 414.6816),
                (64, 1188.8497),
                (44, 1997.4556),
                (61, 2002.5582),
                (80, 2642.0308),
                (25, 2789.9434),
            ];
            for n in [4, 7] {
                let readings = live[..n]
                    .iter()
                    .map(|&(id, d)| {
                        let a = anchors.iter().find(|a| a[0] == f64::from(id)).unwrap();
                        json!({"x":1666.6,"y":-4421.5,"ax":a[1],"ay":a[2],"az":a[3],"d":d})
                    })
                    .collect::<Vec<_>>();
                let [z, err]: [f64; 2] =
                    serde_json::from_value(g.call(solve, &json!(readings))).unwrap();
                assert!((z - 17.13).abs() <= 0.05 && err <= 0.05);
            }
        }
        for _ in 0..300 {
            let a = r.pick(&anchors);
            let x = a[1] + (-400. + 800. * r.unit());
            let y = a[2] + (-400. + 800. * r.unit());
            let z = a[3] + (-120. + 240. * r.unit());
            let noise = r.pick(&[0., 0.01, 0.02]);
            let mut nearest = anchors.clone();
            let distance = |a: &[f64]| (a[1] - x).powi(2) + (a[2] - y).powi(2);
            nearest.sort_by(|a, b| distance(a).total_cmp(&distance(b)));
            let readings = nearest[..4]
                .iter()
                .map(|a| {
                    let px = x + 0.01 * normal(&mut r);
                    let py = y + 0.01 * normal(&mut r);
                    let d = (distance(a) + (a[3] - z).powi(2)).sqrt() + noise * normal(&mut r);
                    json!({"x":px,"y":py,"ax":a[1],"ay":a[2],"az":a[3],"d":d})
                })
                .collect::<Vec<_>>();
            let [got, err]: [f64; 2] =
                serde_json::from_value(g.call(solve, &json!(readings))).unwrap();
            assert!(
                (got - z).abs() <= 1_f64.max(6. * err),
                "{got} vs {z}, error {err}"
            );
        }
    }
    g.run("assert(M.Height({{x=0,y=0,ax=30,ay=40,az=10,d=51}})==nil)
 for i=0,1 do assert(M.Height({{x=0,y=0,ax=30,ay=40,az=5,d=50+i},{x=0,y=0,ax=-60,ay=80,az=5,d=100+i}})==nil) end");
}

#[test]
fn travel() {
    let mut g = model();
    g.fixture("travel");
    let mut seeds = Random::new(1);
    for _ in 0..60 {
        let seed = seeds.below(1 << 30);
        let mut r = Random::new(seed);
        let mut code = format!("begin({})\nsample(0,false)\n", r.pick(&["limit", "7"]));
        for _ in 0..r.int(6, 14) {
            match r.below(10) {
                0 => {
                    for _ in 0..r.int(1, 40) {
                        writeln!(code, "walk({})", -3.5 + 7. * r.unit()).unwrap();
                    }
                }
                9 => {
                    for _ in 0..r.int(1, 10) {
                        writeln!(code, "unread({})", -3. + 6. * r.unit()).unwrap();
                    }
                }
                k @ 1..=3 => {
                    let node = r.int(1, 400);
                    let n = r.int(4, 400);
                    let hide = if k == 2 { r.below(n) as i32 } else { -1 };
                    writeln!(code, "fly({node},{n},{hide},{})", k == 3).unwrap();
                }
                4 => {
                    let spell = r.pick(&[8690, 556, 18960]);
                    let x = r.pick(&[1., -1.]) * (30. + 8970. * r.unit());
                    writeln!(code, "hearth({spell},{x})").unwrap();
                }
                5 => {
                    let spell = r.pick(&[8690, 556, 18960, 3567]);
                    let swap = r.unit() < 0.5;
                    let x = r.pick(&[1., -1.]) * (1. + 8999. * r.unit());
                    writeln!(code, "loading({spell},{swap},{x},{})", r.int(0, 3)).unwrap();
                }
                6 => writeln!(code, "dungeon({})", r.int(1, 10)).unwrap(),
                7 => writeln!(code, "ride(3,{},1)", r.int(1, 3)).unwrap(),
                _ => {
                    for _ in 0..r.int(1, 3) {
                        writeln!(code, "ride(2.5,{},{})", r.int(8, 120), r.int(1, 20)).unwrap();
                    }
                    if r.unit() < 0.3 {
                        writeln!(code, "ride(2.5,{},0)", r.int(8, 40)).unwrap();
                    }
                }
            }
        }
        writeln!(code, "finish({seed})").unwrap();
        g.run(&code)
    }
}
