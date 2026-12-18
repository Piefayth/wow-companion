use super::*;
use std::collections::HashMap;
pub(super) fn edge<'py>(
    py: Python<'py>,
    t: f64,
    near: i32,
    kind: &str,
    prev: Option<&Obj>,
    xy: (f64, f64),
) -> PyResult<Obj<'py>> {
    let e = py.import("places_fusion")?.call_method0("Edge")?;
    for (k, v) in [
        ("scope", 1),
        ("life", 1),
        ("npc", 7),
        ("ui", 3),
        ("near", near),
        ("dead", 0),
        ("loading", 0),
        ("tap", 0),
        ("combat", 0),
        ("threat", -1),
        ("mine", 0),
        ("rungs", 1),
    ] {
        e.setattr(k, v)?
    }
    for (k, v) in [
        ("t", t),
        ("speed", 0.),
        ("runspeed", 8.),
        ("reach", 45.),
        ("blur", 0.),
        ("pos_sigma", 0.),
    ] {
        e.setattr(k, v)?
    }
    e.setattr("guid", "g")?;
    e.setattr("edge", kind)?;
    e.setattr("prev", prev)?;
    e.setattr("xy", xy)?;
    e.setattr("range", py.None())?;
    e.setattr("flips", PyList::empty(py))?;
    Ok(e)
}
pub(super) fn soft<'py>(
    py: Python<'py>,
    t: f64,
    facing: f64,
    xy: (f64, f64),
    arc: i32,
) -> PyResult<Obj<'py>> {
    let s = py.import("places_fusion")?.call_method0("Soft")?;
    for (k, v) in [
        ("scope", 1),
        ("life", 1),
        ("npc", 7),
        ("ui", 3),
        ("combat", 0),
        ("target", 0),
        ("threat", -1),
        ("arc", arc),
    ] {
        s.setattr(k, v)?
    }
    for (k, v) in [("t", t), ("facing", facing), ("reach", 45.), ("blur", 0.)] {
        s.setattr(k, v)?
    }
    s.setattr("guid", "g")?;
    s.setattr("xy", xy)?;
    s.setattr("soft", "enemy")?;
    s.setattr("near", py.None())?;
    Ok(s)
}
fn sensors(py: Python<'_>) -> PyResult<Obj<'_>> {
    let class = py.import("places_fusion")?.getattr("Sensors")?;
    let s = class.call_method1("__new__", (&class,))?;
    s.setattr("show", 46.6)?;
    s.setattr(
        "pooled",
        HashMap::from([
            ("A", (29.5, 0.6, 0.01, 10)),
            ("B", (9.8, 1., 0.04, 10)),
            ("rung_max", (2.4, 0.8, 0.05, 10)),
            ("rung_min", (-2.8, 0.9, 0.02, 10)),
        ]),
    )?;
    s.setattr("kinds", data(py, json!({"A":{},"B":{}}))?)?;
    let eps = PyDict::new(py);
    for r in ["A", "B"] {
        for flag in [true, false] {
            eps.set_item((r, flag), 0.001)?
        }
    }
    s.setattr("state_eps", eps)?;
    s.setattr("soft", PyDict::new(py))?;
    s.setattr("soft_arc", PyDict::new(py))?;
    Ok(s)
}
#[test]
fn rings() {
    offline(|py| {
        let pf = py.import("places_fusion")?;
        let blank = PyDict::new(py);
        let xy = (0., 0.);
        let a = edge(py, 0., 9, "in", None, xy)?;
        a.setattr("range", HashMap::from([(5, 1), (6, 1)]))?;
        let b = edge(py, 1., 0, "near", Some(&a), xy)?;
        b.setattr("range", HashMap::from([(5, 0), (6, 1)]))?;
        let rungs = HashMap::from([(1, HashMap::from([(5, (0, 30)), (6, (0, 40))]))]);
        assert_eq!(
            value(&pf.call_method1("flips", (&b, rungs))?)?,
            json!([["A", false], ["rung", 5, 0, 0, 30]])
        );
        let c = edge(py, 2., 15, "near", Some(&b), xy)?;
        assert_eq!(
            value(&pf.call_method1("flips", (c, &blank))?)?,
            json!([["A", true], ["B", true]])
        );
        assert_eq!(
            value(&pf.call_method1("flips", (edge(py, 3., 0, "in", None, xy)?, &blank))?)?,
            json!([])
        );
        let w = pf
            .call_method1(
                "inclusion",
                (
                    HashMap::from([
                        ((0, 0), 3),
                        ((1, 0), 1),
                        ((2, 0), 1),
                        ((3, 0), 1),
                        ((4, 0), 0),
                    ]),
                    2,
                ),
            )?
            .extract::<HashMap<(i32, i32), f64>>()?;
        assert_eq!(w[&(0, 0)], 1.);
        assert!(
            (w.values().sum::<f64>() - 2.).abs() < 5e-8
                && (w[&(1, 0)] - 1. / 3.).abs() < 5e-8
                && !w.contains_key(&(4, 0))
        );
        let k = pf.call_method1("radial_kernel", (vec![0, 0, 0, 8], 4))?;
        assert!((k.call_method0("sum")?.extract::<f64>()? - 1.).abs() < 5e-8);
        let i = k.getattr("shape")?.get_item(0)?.extract::<usize>()? / 2;
        assert!((k.get_item((i, i))?.extract::<f64>()? - 0.75).abs() < 5e-8);
        for (speed, end, want) in [(0., 4., 3.), (2.5, 2., 5.)] {
            let a = edge(py, 0., 0, "in", None, xy)?;
            a.setattr("speed", speed)?;
            let b = edge(py, end, 9, "near", None, xy)?;
            pf.call_method1("set_blur", (vec![&a, &b], end, 0.75))?;
            assert_eq!(a.getattr("blur")?.extract::<f64>()?, want);
            assert_eq!(b.getattr("blur")?.extract::<f64>()?, 0.);
        }
        let clock = pf.call_method0("Clock")?;
        let pt = pf.getattr("pt")?;
        let at = pt.getattr("BOOT")?.extract::<f64>()? + 100.;
        let origin = pt
            .getattr("CALIBRATION")?
            .get_item(1)?
            .get_item(0)?
            .extract::<f64>()?;
        for (time, offset) in [(at, 5.), (at + 10., 7.)] {
            clock.call_method1("anchor", (1, time, (time - origin + offset) * 1000.))?;
        }
        clock.call_method0("finish")?;
        assert!((clock.call1((1, at + 5., py.None()))?.extract::<f64>()? - at - 11.).abs() < 5e-7);
        assert!((clock.call1((1, at, 1000))?.extract::<f64>()? - origin - 1.).abs() < 5e-7);
        Ok(())
    })
}
#[test]
fn posterior() {
    offline(|py| {
        let pf = py.import("places_fusion")?;
        let np = py.import("numpy")?;
        let s = sensors(py)?;
        let d = PyDict::new(py);
        let a = edge(py, 0., 0, "in", None, (0., 0.))?;
        let b = edge(py, 0.2, 9, "near", Some(&a), (0., 0.))?;
        b.setattr("flips", pf.call_method1("flips", (&b, &d))?)?;
        let axis = np.call_method1("arange", (-40, 41, 1.))?;
        let kw = PyDict::new(py);
        kw.set_item("indexing", "ij")?;
        let mesh = np.call_method("meshgrid", (&axis, &axis), Some(&kw))?;
        let (x, y) = (mesh.get_item(0)?, mesh.get_item(1)?);
        let ll = pf.call_method1(
            "reading_loglik",
            (&b, &x, &y, &s, &d, b.getattr("flips")?, 1.),
        )?;
        let at = np.call_method1(
            "unravel_index",
            (np.call_method1("argmax", (&ll,))?, ll.getattr("shape")?),
        )?;
        let r = x
            .get_item(&at)?
            .extract::<f64>()?
            .hypot(y.get_item(&at)?.extract()?);
        assert!((r - 29.5).abs() <= 1.);
        let pair = vec![&a, &b];
        pf.call_method1("set_blur", (&pair, 0.2, 0.))?;
        let area = |out: &Obj, step: f64| {
            pf.call_method1("hpd_area", (out.get_item(2)?, step, 0.9))?
                .extract::<f64>()
        };
        let base = area(
            &pf.call_method1("visit_posterior", (&pair, &s, &d, 1.))?,
            1.,
        )?;
        let calibrated = sensors(py)?;
        calibrated
            .getattr("soft")?
            .set_item(("enemy", 1), (25., 0.08, 50))?;
        for arc in [1, 2] {
            let obs = soft(py, 0.2, 0., (0., 0.), arc)?;
            let out =
                pf.call_method1("visit_posterior", (&pair, &calibrated, &d, 1., vec![obs]))?;
            if arc == 2 {
                assert!((area(&out, 1.)? - base).abs() <= 1.)
            } else {
                assert!(area(&out, 1.)? < base * 0.5);
                let (x, y) = pf
                    .call_method1("map_point", out.downcast::<PyTuple>()?)?
                    .extract::<(f64, f64)>()?;
                assert!(x.abs() <= 3. && (y + 29.5).abs() <= 3.);
            }
        }
        let path = HashMap::from([(
            1,
            vec![
                (1., 3, 10., 0., true),
                (2., 3, 20., 0., true),
                (3., 3, 30., 0., false),
            ],
        )]);
        let b = edge(py, 4., 0, "out", Some(&a), (40., 0.))?;
        let pair = PyList::new(py, [&a, &b])?;
        let expanded = pf.call_method1("expand_visit_with_path", (&pair, &path, 4., 2.))?;
        let kinds = expanded
            .try_iter()?
            .map(|e| e?.getattr("edge")?.extract::<String>())
            .collect::<PyResult<Vec<_>>>()?;
        assert_eq!(kinds, ["in", "hold", "hold", "hold", "out"]);
        for (i, sigma) in [(1, 0.), (3, 2.)] {
            assert_eq!(
                expanded
                    .get_item(i)?
                    .getattr("pos_sigma")?
                    .extract::<f64>()?,
                sigma
            )
        }
        let measure = |v: &Obj| -> PyResult<f64> {
            pf.call_method1("set_blur", (v, 2., 0.))?;
            area(&pf.call_method1("visit_posterior", (v, &s, &d, 2.))?, 2.)
        };
        let base = measure(&pair)?;
        assert!(measure(&expanded)? < base);
        let flip = edge(py, 4., 9, "near", Some(&a), (40., 0.))?;
        assert_eq!(
            pf.call_method1("expand_visit_with_path", (vec![&a, &flip], path, 4.))?
                .len()?,
            2
        );
        let held = edge(py, 2., 0, "hold", Some(&a), (20., 0.))?;
        let stay = edge(py, 4., 0, "stay", Some(&held), (40., 0.))?;
        let v = PyList::new(py, [&a, &held, &stay])?;
        assert!(measure(&v)? < base);
        Ok(())
    })
}

#[test]
fn evidence() {
    offline(|py| {
        let pf = py.import("places_fusion")?;
        let d = PyDict::new(py);
        let stamp = "12/11/2026 08:00:00.000-6  ";
        let head = format!("{stamp}COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1");
        let a = "Creature-0-1-1-1-7-0001";
        let b = "Vehicle-0-1-1-1-8-0001";
        for (owner, flags, n) in [
            (a, "0x1101", 0),
            (a, "0xa48", 1),
            (b, "0xa48", 0),
            (a, "nil", 0),
        ] {
            let row = format!(
                "{stamp}SPELL_CAST_SUCCESS,{a},x,{flags},0,{b},x,0x1101,0,1,x,1,{owner}{}",
                ",0".repeat(16)
            );
            let lines = vec![
                PyBytes::new(py, head.as_bytes()),
                PyBytes::new(py, row.as_bytes()),
            ];
            assert_eq!(
                pf.call_method1("log_lines", (lines, &d, vec![0]))?
                    .try_iter()?
                    .collect::<PyResult<Vec<_>>>()?
                    .len(),
                n
            );
        }
        let one = py.import("numpy")?.call_method1("ones", ((1, 1),))?;
        let tracks = data(
            py,
            json!({
                "Creature-0-1-2-3-7-00001":[[0,3,1.,1.,false,1,"",""],[1,3,9.,9.,true,1,"",""]],
                "Creature-0-1-2-3-7-00002":[[0,3,13.,1.,true,1,"",""]],
                "Creature-0-1-2-3-7-00003":[[0,3,21.,1.,false,1,"",""]]
            }),
        )?;
        let visit = data(py, json!({"life":"h","npc":7,"ui":3}))?;
        visit.set_item("cells", HashMap::from([((9, 9), 1.)]))?;
        let pair = (7, 3);
        let out = pf.call_method1(
            "fused_evidence",
            (
                PySet::new(py, [pair])?,
                vec![visit],
                PyList::empty(py),
                tracks,
                HashMap::from([("h", "Creature-0-1-2-3-7-00003")]),
                4,
            ),
        )?;
        let fused = pf.call_method1(
            "fused_map",
            (
                out.get_item(0)?.get_item(pair)?,
                out.get_item(1)?.get_item(pair)?,
                &one,
                &one,
            ),
        )?;
        for i in 0..2 {
            assert_eq!(
                fused.get_item(i)?.extract::<HashMap<(i32, i32), f64>>()?,
                HashMap::from([((0, 0), 1.), ((3, 0), 1.), ((9, 9), 1.)])
            )
        }
        let visits=[(0,1,0.,1.),(5,1,3.,1.),(9,2,900.,1.),(12,1,50.,9.)].map(|(t,ui,x,r)|json!({"life":"h","ui":ui,"t_ref":t,"map_east":x,"map_south":0.,"r90":r}));
        assert_eq!(
            pf.call_method1("revisits", (data(py, json!(visits))?, 4))?
                .extract::<Vec<(i32, f64, f64)>>()?,
            [(5, 3., 1.)]
        );
        Ok(())
    })
}
#[test]
fn death_pairs() {
    offline(|py| {
        let pf = py.import("places_fusion")?;
        let tracks = PyDict::new(py);
        let deaths = PyDict::new(py);
        for (i, (t, x, death)) in [(95., 10., 100.2), (195., 20., 200.1), (195.5, 22., 200.3)]
            .into_iter()
            .enumerate()
        {
            let guid = format!("Creature-0-1-1-1-7-000{}", i + 1);
            tracks.set_item(&guid, vec![(t, 3, x, x, true, 1, "SWING_DAMAGE", "dst")])?;
            deaths.set_item(&guid, vec![death])?;
        }
        let a = edge(py, 98., 9, "in", None, (10., 10.))?;
        let b = edge(py, 100., 9, "out", Some(&a), (10., 10.))?;
        let c = edge(py, 198., 9, "in", None, (20., 20.))?;
        a.setattr("guid", "H-1")?;
        b.setattr("guid", "H-1")?;
        b.setattr("dead", 1)?;
        c.setattr("guid", "H-2")?;
        let lives = PyDict::new(py);
        lives.set_item("H-1", vec![a, b])?;
        lives.set_item("H-2", vec![c])?;
        let kills = vec![(1, 100., 7, 3, 10., 10.), (1, 200., 7, 3, 20., 20.)];
        let pairs = |t: &Obj, d: &Obj, l: &Obj, n: usize| -> PyResult<()> {
            let result = pf.call_method1(
                "death_pairs",
                (kills[..n].to_vec(), d, t, l, py.None(), py.None(), 2.),
            )?;
            assert_eq!(value(&result)?, json!({"H-1":"Creature-0-1-1-1-7-0001"}));
            Ok(())
        };
        pairs(&tracks, &deaths, &lives, 2)?;
        let early = edge(py, 10., 9, "near", None, (0., 0.))?;
        early.setattr("scope", 0)?;
        lives
            .get_item("H-1")?
            .unwrap()
            .call_method1("insert", (0, early))?;
        pairs(&tracks, &deaths, &lives, 2)?;
        let late = edge(py, 100.5, 9, "near", None, (0., 0.))?;
        late.setattr("guid", "future")?;
        late.setattr("dead", 1)?;
        lives.set_item("future", vec![late])?;
        let cut = pf.call_method1("cut_tracks", (&tracks, &deaths, 100.4))?;
        pairs(
            &cut.get_item(0)?,
            &cut.get_item(1)?,
            &pf.call_method1("cut_lives", (&lives, 100.4))?,
            1,
        )
    })
}
