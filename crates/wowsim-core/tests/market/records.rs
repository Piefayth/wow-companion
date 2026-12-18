use super::*;

#[test]
fn schema_and_round_trips() {
    let mut g = model();
    with_tools(|py| {
        let h = py.import("harvest")?;
        let schema=g.eval("local s=M.Schema local versions={} for k,v in pairs(s.BEFORE) do versions[tostring(k)]=v end return {version=s.version,FLAGS=s.FLAGS,BEFORE=versions,SOURCES=s.SOURCES,FIELDS=s.FIELDS,ROWS=s.ROWS}");
        assert_eq!(schema["version"], 33);
        for key in ["FIELDS", "ROWS", "BEFORE", "SOURCES"] {
            assert_eq!(schema[key], value(&h.getattr(key)?)?, "{key}");
        }
        assert!(h.getattr("SCHEMA")?.eq(33)?);
        assert_eq!(
            schema["FLAGS"]
                .as_object()
                .unwrap()
                .keys()
                .cloned()
                .collect::<BTreeSet<_>>(),
            h.getattr("FLAGS")?.extract::<BTreeSet<String>>()?
        );
        let rows: Vec<Value> = serde_json::from_str(include_str!("records.json")).unwrap();
        for rec in rows {
            fn joined(row: &mut Value, sep: &str) {
                for (k, v) in row.as_object_mut().unwrap() {
                    if k == "rows" {
                        for r in v.as_array_mut().unwrap() {
                            joined(r, "+");
                        }
                    } else if let Some(a) = v.as_array() {
                        *v = if a.is_empty() {
                            Value::Null
                        } else {
                            json!(a.iter().map(Value::to_string).collect::<Vec<_>>().join(sep))
                        };
                    }
                }
            }
            let mut given = rec.clone();
            joined(&mut given, ",");
            let line = g.call(
                r#"
 local function ids(row)
     for k,v in pairs(row) do
         if k=="rows" then
             for _,r in ipairs(v) do ids(r) end
         elseif type(v)=="table" then
             local numeric={}
             for id,n in pairs(v) do numeric[tonumber(id)]=n end
             row[k]=numeric
         end
     end
 end
 local rec=...
 ids(rec)
 return M.Line(rec,7)"#,
                &given,
            );
            let mut back = parse(&h, line.as_str().unwrap())?;
            assert_eq!(back.as_object_mut().unwrap().remove("dt"), Some(json!(7)));
            assert_eq!(back, rec, "{line}");
        }
        let unit = json!({"via":"plate","npc":3242,"level":12,"class":"normal","reaction":2,"map":1413,"x":501,"y":499});
        let mut whole = unit.clone();
        for k in schema["FIELDS"]["unit"].as_array().unwrap() {
            whole
                .as_object_mut()
                .unwrap()
                .entry(k.as_str().unwrap())
                .or_insert(Value::Null);
        }
        whole["dead"] = json!(false);
        whole["attack"] = json!(true);
        whole["quests"] = json!([]);
        let now = g.call(
            "local r=... r.kind='unit' r.quests=nil return M.Line(r,3)",
            &whole,
        );
        let mut fourth = unit.clone();
        fourth["dead"] = json!(false);
        fourth["cx"] = json!(503);
        fourth["cy"] = json!(497);
        fourth["cd"] = json!(12);
        let mut old = unit.clone();
        old["health"] = Value::Null;
        for (chunk, want) in [
            (
                &*format!("0 session schema=33 time=100\n{}", now.as_str().unwrap()),
                whole,
            ),
            (
                "0 session schema=4 time=100\n3 unit plate 3242 12 normal 2 1413 501 499 0 503 497 12",
                fourth,
            ),
            (
                "0 session schema=3 time=100\n3 unit plate 3242 12 normal 2 1413 501 499",
                unit,
            ),
            (
                "0 session schema=1 time=100\n3 unit plate 3242 12 normal 2 - 1413 501 499\n4 can 1 4 1 1",
                old.clone(),
            ),
            (
                "0 session start=carried time=100\n3 unit plate 3242 12 normal 2 - 1413 501 499",
                old,
            ),
        ] {
            let mut back = value(&records(&h, &[chunk])?)?;
            assert_eq!(back[1]["at"], 103);
            back[1]
                .as_object_mut()
                .unwrap()
                .retain(|k, _| !matches!(k.as_str(), "dt" | "kind" | "at"));
            assert_eq!(back[1], want);
            assert!(
                back.as_array().unwrap().len() == 2
                    || back.as_array().unwrap()[2..] == [json!({"dt":4,"kind":"can","at":104})]
            );
        }
        for (word, want) in [
            ("141:235469,409:0", json!({"141":235469,"409":0})),
            (".", json!({})),
            ("-", Value::Null),
        ] {
            let r = value(&records(
                &h,
                &[&format!("0 session schema=18 time=100 events={word}")],
            )?)?;
            assert_eq!(r[0].get("events"), Some(&want));
        }
        let line = g.eval("return M.Line({kind='session',schema=18,events={[141]=235469}},0)");
        assert_eq!(
            parse(&h, line.as_str().unwrap())?["events"],
            json!({"141":235469})
        );
        let line=g.eval("return M.Line({kind='session',install='00ab',schema=1,build='1.60.1.71139',prof={[393]=150,[182]=75}},0)");
        let r = parse(&h, line.as_str().unwrap())?;
        assert_eq!(
            json!([r["install"], r["schema"], r["build"], r["prof"]]),
            json!(["00ab", 1, "1.60.1.71139", "182:75,393:150"])
        );
        let read = |chunk: &str| value(&records(&h, &[chunk])?);
        let r =
            read("0 session schema=9 time=100\n3 loot fish o35591 - 0 1454 500 420 0 6291:1 - -")?;
        assert!(r[1].get("facing").is_none());
        assert_eq!(r[1]["items"], json!({"6291":1}));
        let r = read("0 session schema=7 time=100\n3 at 1454 500 420 -")?;
        assert_eq!(
            r[1],
            json!({"dt":3,"kind":"at","map":1454,"x":500,"y":420,"as":null,"at":103})
        );
        let r = read(
            "0 session schema=27 time=100\n3 at 1454 500 420 - 17.1 0.01 1519,5148 1453\n4 kill 1 3242 0 1413 500 499 0",
        )?;
        assert_eq!(
            r[1],
            json!({"dt":3,"kind":"at","map":1454,"x":500,"y":420,"as":null,"z":17.1,"ze":0.01,"area":[1519,5148],"art":1453,"at":103})
        );
        assert_eq!(
            r[2],
            json!({"dt":4,"kind":"kill","k":1,"npc":3242,"group":0,"map":1413,"x":500,"y":499,"late":false,"at":104})
        );
        let r = read("0 session schema=6 time=100 quest=844.2\n3 quest 844.2,845.1")?;
        assert_eq!(
            r[1],
            json!({"dt":3,"kind":"quest","open":"844.2,845.1","at":103})
        );
        assert_eq!(r[0]["quest"], "844.2");
        let r = read("0 session schema=28 time=100\n3 at 1413 500 510 - - - 17 42 789")?;
        assert!(r[1]["ms"] == 789 && r[1].get("sample").is_none() && r[1].get("rows").is_none());
        Ok(())
    })
}

#[test]
fn history() {
    with_tools(|py| {
        let h = py.import("harvest")?;
        let query =
            |name: &str, chunks: &[&str]| value(&h.call_method1(name, (records(&h, chunks)?,))?);
        assert_eq!(
            query(
                "path_tracking",
                &[
                    "0 session start=login schema=8 time=1000 character=c1
900 count path.free=3 path.tracked.Quest=1 height=2 place.map=4",
                    "0 session start=chunk schema=8 time=1900 character=c1
50 count path.fight=2 path.free=1 height=1",
                    "0 session start=reload schema=8 time=3000 character=c1
9 count place.map=1",
                    "0 session start=login schema=8 time=4000 character=c2
9 count path.unplaced=5"
                ]
            )?,
            json!([[1000,"c1",{"free":4,"tracked.Quest":1,"fight":2,"height":3}],[4000,"c2",{"unplaced":5}]])
        );
        let chunks = [
            "0 session start=login schema=7 time=1000 character=c1
1 done 1 27,31 -
2 log 27/held/1+3
5 level 12
9 done 0 28 31",
            "0 session start=login schema=7 time=2000 character=c2
1 done 0 5 -",
            "0 session start=reload schema=7 time=3000 character=c1
1 log -
2 done 1 40 -
3 done 0 41 -",
        ];
        assert_eq!(
            query("quests", &chunks[..1])?["c1"],
            json!({"done":{"27":1001,"28":1009},"base":1001,"dropped":[[1009,31]],"log":{"27":{"quest":27,"state":"held","objectives":[1,3]}},"log_at":1002,"levels":[[1005,12]]})
        );
        let q = query("quests", &chunks)?;
        assert_eq!(q["c1"]["done"], json!({"40":3002,"41":3003}));
        assert_eq!(q["c1"]["log"], json!({}));
        assert_eq!(q["c2"]["done"], json!({"5":2001}));
        assert_eq!(q["c2"].get("base"), Some(&Value::Null));
        for (again, want) in [
            (BTreeSet::from([31]), json!([])),
            (BTreeSet::new(), json!([31])),
        ] {
            assert_eq!(
                value(&h.call_method1("bad_drops", (records(&h, &chunks)?, again))?)?,
                want
            );
        }
        assert_eq!(
            query(
                "standings",
                &["0 session schema=7 time=1000 character=c1
1 rep 1 76/5/3100,530/4/-
4 rep 0 76/6/9000"]
            )?,
            json!({"c1":{"76":[[1001,5,3100],[1004,6,9000]],"530":[[1001,4,null]]}})
        );
        assert_eq!(
            query(
                "layered",
                &[
                    "0 session start=login schema=7 time=1000
1 at 1 2 3 -
2 layer 1454 1 2
3 at 1 2 3 -",
                    "0 session start=chunk schema=7 time=1900
1 at 1 2 3 -",
                    "0 session start=reload schema=10 time=2000
1 at 1 2 3 - - -
2 group 5 0
3 instance pvp 30 0
4 at 1 2 3 - - -"
                ]
            )?,
            json!([1, 1, 2, 2, 2, 2, 3, 3, 4, 5, 5])
        );
        assert_eq!(
            query(
                "respawns",
                &[
                    "0 session start=login schema=4 time=1000 character=c1
5 unit plate 3242 12 normal 2 1413 500 500 0 - - -
10 kill 1 3242 0 1413 500 500
20 unit plate 3242 12 normal 2 1413 540 500 0 - - -
25 unit plate 3242 12 normal 2 1413 501 500 1 - - -
30 unit plate 3242 12 normal 2 1414 500 500 0 - - -
40 unit plate 3242 12 normal 2 1413 560 500 0 - - -
50 unit plate 3242 12 normal 2 1413 600 600 0 505 500 40
60 back 1 3242",
                    "0 session start=chunk schema=4 time=1100 character=c1
5 unit plate 3242 12 normal 2 1413 502 500 0 - - -",
                    "0 session start=reload schema=4 time=1200 character=c1
5 unit plate 3242 12 normal 2 1413 500 500 0 - - -"
                ]
            )?,
            json!({"3242":[{"at":1010,"map":1413,"x":500,"y":500,"seen":[[10,540,500],[95,502,500]]}]})
        );
        assert_eq!(
            query(
                "respawns",
                &["0 session start=login schema=7 time=1000 character=c1
5 unit plate 3242 12 normal 2 1413 500 500 0 - - -
10 kill 1 3242 0 1413 500 500
12 done 0 99 -
20 unit plate 3242 12 normal 2 1413 501 500 0 - - -"]
            )?["3242"][0]["seen"],
            json!([])
        );
        let chunks = [
            "0 session schema=4 time=1000 character=c1
1 recipes 165 200 0 2152/-,3753/-
2 recipes 165 205 1 9058/1001000",
            "0 session schema=4 time=2000 character=c2
1 recipes 185 75 0 2538/-",
            "0 session schema=4 time=3000 character=c1
1 recipes 165 210 0 2152/-",
        ];
        assert_eq!(
            query("recipes", &chunks)?,
            json!({"c1":{"165":{"rank":210,"at":3001,"spells":{"2152":{"ready":null,"at":3001}}}},"c2":{"185":{"rank":75,"at":2001,"spells":{"2538":{"ready":null,"at":2001}}}}})
        );
        let mid = query("recipes", &chunks[..1])?;
        let spells = &mid["c1"]["165"]["spells"];
        assert_eq!(
            spells.as_object().unwrap().keys().collect::<Vec<_>>(),
            ["2152", "3753", "9058"]
        );
        assert_eq!(spells["9058"]["ready"], 1001000);
        let edges = |chunks: &[&str]| h.call_method1("edges", (records(&h, chunks)?,));
        let stats = |chunks: &[&str]| {
            h.call_method1(
                "edge_stats",
                (edges(chunks)?, BTreeMap::from([(1413, (1000, 1000))])),
            )
        };
        let chunks = [
            "0 session start=login schema=13 time=1000 nameplateMaxDistance=45
1 at 1413 500 500 - 10 - - -
2 edge in 3242 1 0 0 0 1413 545 500 100
3 dialog gossip n3242 1413 500 500 1
4 edge near 3242 1 8 0 0 1413 528 500 200
5 edge near 3242 1 9 0 0 1413 510 500 300
6 edge out 3242 1 0 0 0 1413 500 544 400
7 edge in 3242 2 0 0 0 1413 900 900 500
8 edge in 3242 1 0 0 1 1413 520 500 600
9 edge out 3242 1 - 1 0 1413 500 500 700",
            "0 session start=chunk schema=13 time=1900 nameplateMaxDistance=45
1 edge in 3242 1 9 0 0 1414 500 500 800",
            "0 session start=reload schema=13 time=2000 nameplateMaxDistance=45
1 dialog gossip n3242 1413 100 100 1",
        ];
        assert_eq!(
            edges(&chunks)?
                .call_method0("keys")?
                .try_iter()?
                .map(|k| k?.extract::<(u32, u32)>())
                .collect::<PyResult<Vec<_>>>()?,
            [(1, 1)]
        );
        let st = stats(&chunks)?;
        assert!(
            st.call_method1("pop", ("reach",))?
                .eq(BTreeSet::from([45]))?
        );
        assert_eq!(
            value(&st)?,
            json!({"in":[[45.0,45.0]],"out":[[44.0,44.0]],"near":{"8":[[28.0,28.0]],"1":[[10.0,10.0]]},"rung":{},"outs":{"reach":1,"dead":1},"unplaced":1})
        );
        let st = stats(&[
            "0 session start=login schema=14 time=1000 nameplateMaxDistance=45
1 rungs 339/0/36,5185/0/40
2 dialog gossip n3242 1413 500 500 1
3 edge in 3242 1 0 0 0 1413 545 500 100 0.33 339:0
4 edge range 3242 1 0 0 0 1413 536.5 500 200 0.41 339:1,5185:1
5 edge range 3242 1 0 0 0 1413 541.25 500 300 0.38 339:1,5185:0",
        ])?;
        assert!(st.get_item("rung")?.eq(BTreeMap::from([
            ((339, 0, 36), vec![(36.5, py.None())]),
            ((5185, 0, 40), vec![(41.25, py.None())])
        ]))?);
        let found = edges(&[
            "0 session start=login schema=15 time=1000 nameplateMaxDistance=45
1 life 1 3242 Creature-0-1-1-1-3242-00000000AA
2 dialog gossip n3242 1413 500 500 1",
            "0 session start=reload schema=15 time=2000 nameplateMaxDistance=45
1 life 4 3242 Creature-0-1-1-1-3242-00000000AA
2 edge in 3242 4 0 0 0 1413 545 500 100 - -",
        ])?;
        assert!(found.len()? == 1 && found.contains("Creature-0-1-1-1-3242-00000000AA")?);
        let st = stats(&[
            "0 session start=login schema=28 time=1000 nameplateMaxDistance=45
1 rungs 339/0/36
2 dialog gossip n3242 1413 500 500 1
3 edge in 3242 1 0 0 0 1413 545 500 100 1 339:0 0 0 0 -1 0 7 0
4 edge hold 3242 1 0 0 0 1413 535 520 200 1 339:0 0 0 0 -1 0 7 0
5 edge out 3242 1 0 0 0 1413 500 544 300 1 339:0 0 0 0 -1 0 7 0",
        ])?;
        for (key, want) in [
            ("in", json!([[45.0, null]])),
            ("out", json!([[44.0, null]])),
            ("near", json!({})),
            ("rung", json!({})),
        ] {
            assert_eq!(value(&st.get_item(key)?)?, want);
        }
        let (lo, hi) = h.call_method1("wilson", (5, 10))?.extract::<(f64, f64)>()?;
        assert!(
            h.call_method1("wilson", (0, 0))?.is_none()
                && (lo - 0.2366).abs() <= 1e-3
                && (hi - 0.7634).abs() <= 1e-3
        );
        let bad = "0 session schema=11 time=1
1 kill 5 3242 0 1411 10 10
2 kill 5 3242 0 1411 1001 10
3 unit plate 1 0 normal 2 1411 0 0
4 unit plate 2 -1 elite 2 1411 4 5
5 kill 6 3242 0 1411 3 3
6 dialog quest n7 1411 3 3
6 dialog quest n7 1411 3 3";
        let mut got = vec![];
        for row in h
            .call_method1("impossible", (BTreeMap::from([(1, bad)]),))?
            .try_iter()?
        {
            let row = row?;
            got.push((
                row.get_item(2)?
                    .extract::<String>()?
                    .split(' ')
                    .next()
                    .unwrap()
                    .to_owned(),
                row.get_item(3)?
                    .extract::<String>()?
                    .split(" (")
                    .next()
                    .unwrap()
                    .to_owned(),
            ));
        }
        got.sort();
        assert_eq!(
            json!(got),
            json!([
                ["2", "a place off its map"],
                ["2", "kill number 5 used before"],
                ["3", "a level no creature has"],
                ["3", "a place off its map"]
            ])
        );
        Ok(())
    })
}
