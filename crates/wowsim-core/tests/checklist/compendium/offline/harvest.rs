use super::*;
use pyo3::exceptions::PyValueError;
use std::collections::{HashMap, HashSet};
fn harvest(f: impl for<'py> FnOnce(Python<'py>, &Obj<'py>) -> PyResult<()>) {
    offline(|py| f(py, py.import("harvest")?.as_any()))
}
fn model() -> Game {
    let mut g = Game::model();
    g.fixture("rules");
    g.seed(1);
    g
}
fn fixture(g: &mut Game, name: &str) {
    g.fixture(&format!("compendium/offline/{name}"))
}

#[test]
fn digest() {
    let mut g = model();
    let mut r = Random::new(20261216);
    harvest(|py, h| {
        for size in (0..40).chain(4088..4104).chain([8192, 8199, 12289]) {
            let data = (0..size).map(|_| r.below(256) as u8).collect::<Vec<_>>();
            let start = r.int(1, 4294967290);
            let root = r.pick(&[None, Some(1), Some(start)]);
            let want: u32 = h
                .call_method1("digest", (PyBytes::new(py, &data), root.unwrap_or(1)))?
                .extract()?;
            g.set("bytes", &json!(data));
            g.set("root", &json!(root));
            let got=g.eval("local s,at={},{} for i,b in ipairs(bytes) do s[i]=string.char(b) end
                local d=M.Digest(table.concat(s),root,function(n) at[#at+1]=n end) return {d,unpack(at)}");
            let mut expected = vec![want];
            expected.extend((1..=size).step_by(4096).map(|i| size.min(i + 4095)));
            assert_eq!(got, json!(expected));
        }
        Ok(())
    })
}
#[test]
fn schema() {
    let mut g = model();
    let schema = g.eval("return M.Schema");
    harvest(|_, h| {
        assert_eq!(schema["version"], 33);
        assert_eq!(value(&h.getattr("SCHEMA")?)?, 33);
        let before = h.getattr("BEFORE")?;
        let versions = schema["BEFORE"].as_array().unwrap();
        assert_eq!(versions.len(), before.len()?);
        for (i, v) in versions.iter().enumerate() {
            assert_eq!(*v, value(&before.get_item(i + 1)?)?)
        }
        for k in ["SOURCES", "FIELDS", "ROWS"] {
            assert_eq!(schema[k], value(&h.getattr(k)?)?, "{k}")
        }
        let flags: HashSet<String> = h.getattr("FLAGS")?.extract()?;
        assert_eq!(
            flags,
            schema["FLAGS"]
                .as_object()
                .unwrap()
                .keys()
                .cloned()
                .collect()
        );
        let records: Vec<Value> = serde_json::from_str(include_str!("records.json")).unwrap();
        g.set("records", &json!(records));
        let lines=g.eval("local function fields(t,sep)
            for k,v in pairs(t) do
                if k=='rows' then for _,row in ipairs(v) do fields(row,'+') end
                elseif type(v)=='table' then
                    if #v>0 then t[k]=table.concat(v,sep)
                    elseif next(v) then local a={} for id,n in pairs(v) do a[tonumber(id)]=n end t[k]=a
                    elseif ({add=true,drop=true,spells=true,quests=true,bonus=true,creatures=true,area=true,hops=true,objectives=true})[k] then t[k]=nil end
                end
            end end
            local lines={} for i,r in ipairs(records) do fields(r,',') lines[i]=M.Line(r,7) end return lines");
        for (i, r) in records.iter().enumerate() {
            let line = lines[i].as_str().unwrap();
            let mut back = value(&h.call_method1("parse_line", (line,))?)?;
            back.as_object_mut().unwrap().remove("dt");
            assert_eq!(&back, r, "{line}")
        }
        let line=g.eval("return M.Line({kind='session',install='00ab',schema=1,build='1.60.1.71139',prof={[393]=150,[182]=75}},0)");
        let header = value(&h.call_method1("parse_line", (line.as_str().unwrap(),))?)?;
        for (f, v) in [
            ("install", json!("00ab")),
            ("schema", json!(1)),
            ("build", json!("1.60.1.71139")),
            ("prof", json!("182:75,393:150")),
        ] {
            assert_eq!(header[f], v)
        }
        let line = g.eval("return M.Line({kind='session',schema=18,events={[141]=235469}},0)");
        assert_eq!(
            value(&h.call_method1("parse_line", (line.as_str().unwrap(),))?)?["events"],
            json!({"141":235469})
        );
        Ok(())
    })
}

#[test]
fn older_journals() {
    harvest(|py, h| {
        let read = |s: &str| value(&h.call_method1("records", (vec![s],))?);
        let unit = json!({"via":"plate","npc":3242,"level":12,"class":"normal","reaction":2,"map":1413,"x":501,"y":499});
        let mut g = model();
        g.set("unit", &unit);
        let now = g.eval("unit.kind='unit' unit.dead=false unit.attack=true return M.Line(unit,3)");
        let base = "3 unit plate 3242 12 normal 2";
        for (head, tail, fields) in [
            (
                "schema=33",
                now.as_str().unwrap().to_string(),
                json!({"attack":true,"dead":false,"quests":[]}),
            ),
            (
                "schema=4",
                format!("{base} 1413 501 499 0 503 497 12"),
                json!({"dead":false,"cx":503,"cy":497,"cd":12}),
            ),
            ("schema=3", format!("{base} 1413 501 499"), json!({})),
            (
                "schema=1",
                format!("{base} - 1413 501 499\n4 can 1 4 1 1"),
                json!({"health":null}),
            ),
            (
                "start=carried",
                format!("{base} - 1413 501 499"),
                json!({"health":null}),
            ),
        ] {
            let rows = read(&format!("0 session {head} time=100\n{tail}"))?;
            let mut want = unit.clone();
            want.as_object_mut()
                .unwrap()
                .extend(fields.as_object().unwrap().clone());
            if head == "schema=33" {
                for f in h
                    .getattr("FIELDS")?
                    .get_item("unit")?
                    .extract::<Vec<String>>()?
                {
                    want.as_object_mut()
                        .unwrap()
                        .entry(f)
                        .or_insert(Value::Null);
                }
            }
            want["at"] = json!(103);
            want["dt"] = json!(3);
            want["kind"] = json!("unit");
            assert_eq!(rows[1], want);
            assert_eq!(
                &rows.as_array().unwrap()[2..],
                if head == "schema=1" {
                    vec![json!({"dt":4,"kind":"can","at":104})]
                } else {
                    vec![]
                }
            );
        }
        for (word, want) in [
            ("141:235469,409:0", json!({"141":235469,"409":0})),
            (".", json!({})),
            ("-", Value::Null),
        ] {
            let r = read(&format!("0 session schema=18 time=100 events={word}"))?;
            assert_eq!(r[0].get("events"), Some(&want));
        }
        let loot =
            read("0 session schema=9 time=100\n3 loot fish o35591 - 0 1454 500 420 0 6291:1 - -")?;
        assert!(loot[1].get("facing").is_none());
        assert_eq!(loot[1]["items"], json!({"6291":1}));
        let mut at = json!({"dt":3,"kind":"at","map":1454,"x":500,"y":420,"as":null,"at":103});
        assert_eq!(
            read("0 session schema=7 time=100\n3 at 1454 500 420 -")?[1],
            at
        );
        let rows = read(
            "0 session schema=27 time=100\n3 at 1454 500 420 - 17.1 0.01 1519,5148 1453\n4 kill 1 3242 0 1413 500 499 0",
        )?;
        at["z"] = json!(17.1);
        at["ze"] = json!(0.01);
        at["area"] = json!([1519, 5148]);
        at["art"] = json!(1453);
        assert_eq!(rows[1], at);
        assert_eq!(
            rows[2],
            json!({"dt":4,"kind":"kill","k":1,"npc":3242,"group":0,"map":1413,"x":500,"y":499,"late":false,"at":104})
        );
        let rows = read("0 session schema=6 time=100 quest=844.2\n3 quest 844.2,845.1")?;
        assert_eq!(
            rows[1],
            json!({"dt":3,"kind":"quest","open":"844.2,845.1","at":103})
        );
        assert_eq!(rows[0]["quest"], "844.2");
        let records = |chunks: Vec<&str>| h.call_method1("records", (chunks,));
        let fold =
            |name: &str, chunks: Vec<&str>| value(&h.call_method1(name, (records(chunks)?,))?);
        assert_eq!(
            fold(
                "path_tracking",
                vec![
                    "0 session start=login schema=8 time=1000 character=c1\n900 count path.free=3 path.tracked.Quest=1 height=2 place.map=4",
                    "0 session start=chunk schema=8 time=1900 character=c1\n50 count path.fight=2 path.free=1 height=1",
                    "0 session start=reload schema=8 time=3000 character=c1\n9 count place.map=1",
                    "0 session start=login schema=8 time=4000 character=c2\n9 count path.unplaced=5"
                ]
            )?,
            json!([[1000,"c1",{"free":4,"tracked.Quest":1,"fight":2,"height":3}],[4000,"c2",{"unplaced":5}]])
        );
        let chunks = vec![
            "0 session start=login schema=7 time=1000 character=c1\n1 done 1 27,31 -\n2 log 27/held/1+3\n5 level 12\n9 done 0 28 31",
            "0 session start=login schema=7 time=2000 character=c2\n1 done 0 5 -",
            "0 session start=reload schema=7 time=3000 character=c1\n1 log -\n2 done 1 40 -\n3 done 0 41 -",
        ];
        assert_eq!(
            fold("quests", vec![chunks[0]])?["c1"],
            json!({"done":{"27":1001,"28":1009},"base":1001,"dropped":[[1009,31]],"log":{"27":{"quest":27,"state":"held","objectives":[1,3]}},"log_at":1002,"levels":[[1005,12]]})
        );
        let q = fold("quests", chunks.clone())?;
        assert_eq!(q["c1"]["done"], json!({"40":3002,"41":3003}));
        assert_eq!(q["c1"]["log"], json!({}));
        assert_eq!(q["c2"]["done"], json!({"5":2001}));
        assert!(q["c2"]["base"].is_null());
        let recs = records(chunks)?;
        for (repeatable, want) in [(vec![31], json!([])), (vec![], json!([31]))] {
            assert_eq!(
                value(&h.call_method1("bad_drops", (&recs, PySet::new(py, repeatable)?))?)?,
                want
            )
        }
        assert_eq!(
            fold(
                "standings",
                vec![
                    "0 session schema=7 time=1000 character=c1\n1 rep 1 76/5/3100,530/4/-\n4 rep 0 76/6/9000"
                ]
            )?,
            json!({"c1":{"76":[[1001,5,3100],[1004,6,9000]],"530":[[1001,4,null]]}})
        );
        assert_eq!(
            fold(
                "layered",
                vec![
                    "0 session start=login schema=7 time=1000\n1 at 1 2 3 -\n2 layer 1454 1 2\n3 at 1 2 3 -",
                    "0 session start=chunk schema=7 time=1900\n1 at 1 2 3 -",
                    "0 session start=reload schema=10 time=2000\n1 at 1 2 3 - - -\n2 group 5 0\n3 instance pvp 30 0\n4 at 1 2 3 - - -"
                ]
            )?,
            json!([1, 1, 2, 2, 2, 2, 3, 3, 4, 5, 5])
        );
        assert_eq!(
            fold(
                "respawns",
                vec![
                    "0 session start=login schema=4 time=1000 character=c1\n5 unit plate 3242 12 normal 2 1413 500 500 0 - - -\n10 kill 1 3242 0 1413 500 500\n20 unit plate 3242 12 normal 2 1413 540 500 0 - - -\n25 unit plate 3242 12 normal 2 1413 501 500 1 - - -\n30 unit plate 3242 12 normal 2 1414 500 500 0 - - -\n40 unit plate 3242 12 normal 2 1413 560 500 0 - - -\n50 unit plate 3242 12 normal 2 1413 600 600 0 505 500 40\n60 back 1 3242",
                    "0 session start=chunk schema=4 time=1100 character=c1\n5 unit plate 3242 12 normal 2 1413 502 500 0 - - -",
                    "0 session start=reload schema=4 time=1200 character=c1\n5 unit plate 3242 12 normal 2 1413 500 500 0 - - -"
                ]
            )?,
            json!({"3242":[{"at":1010,"map":1413,"x":500,"y":500,"seen":[[10,540,500],[95,502,500]]}]})
        );
        assert_eq!(
            fold(
                "respawns",
                vec![
                    "0 session start=login schema=7 time=1000 character=c1\n5 unit plate 3242 12 normal 2 1413 500 500 0 - - -\n10 kill 1 3242 0 1413 500 500\n12 done 0 99 -\n20 unit plate 3242 12 normal 2 1413 501 500 0 - - -"
                ]
            )?["3242"][0]["seen"],
            json!([])
        );
        let chunks = vec![
            "0 session schema=4 time=1000 character=c1\n1 recipes 165 200 0 2152/-,3753/-\n2 recipes 165 205 1 9058/1001000",
            "0 session schema=4 time=2000 character=c2\n1 recipes 185 75 0 2538/-",
            "0 session schema=4 time=3000 character=c1\n1 recipes 165 210 0 2152/-",
        ];
        let mid = fold("recipes", vec![chunks[0]])?;
        let spells = &mid["c1"]["165"]["spells"];
        assert_eq!(
            spells.as_object().unwrap().keys().collect::<Vec<_>>(),
            ["2152", "3753", "9058"]
        );
        assert_eq!(spells["9058"]["ready"], 1001000);
        assert_eq!(
            fold("recipes", chunks)?,
            json!({"c1":{"165":{"rank":210,"at":3001,"spells":{"2152":{"ready":null,"at":3001}}}},"c2":{"185":{"rank":75,"at":2001,"spells":{"2538":{"ready":null,"at":2001}}}}})
        );
        let edges = |chunks: Vec<&str>| h.call_method1("edges", (records(chunks)?,));

        let found = edges(vec![
            "0 session start=login schema=13 time=1000 nameplateMaxDistance=45\n1 at 1413 500 500 - 10 - - -\n2 edge in 3242 1 0 0 0 1413 545 500 100\n3 dialog gossip n3242 1413 500 500 1\n4 edge near 3242 1 8 0 0 1413 528 500 200\n5 edge near 3242 1 9 0 0 1413 510 500 300\n6 edge out 3242 1 0 0 0 1413 500 544 400\n7 edge in 3242 2 0 0 0 1413 900 900 500\n8 edge in 3242 1 0 0 1 1413 520 500 600\n9 edge out 3242 1 - 1 0 1413 500 500 700",
            "0 session start=chunk schema=13 time=1900 nameplateMaxDistance=45\n1 edge in 3242 1 9 0 0 1414 500 500 800",
            "0 session start=reload schema=13 time=2000 nameplateMaxDistance=45\n1 dialog gossip n3242 1413 100 100 1",
        ])?;
        assert!(found.len()? == 1 && found.contains((1, 1))?);
        let st = stats(h, &found)?;
        assert_eq!(
            st.call_method1("pop", ("reach",))?
                .extract::<HashSet<i32>>()?,
            HashSet::from([45])
        );
        assert_eq!(
            value(&st)?,
            json!({"in":[[45.0,45.0]],"out":[[44.0,44.0]],"near":{"8":[[28.0,28.0]],"1":[[10.0,10.0]]},"rung":{},"outs":{"reach":1,"dead":1},"unplaced":1})
        );
        let rung=stats(h,&edges(vec!["0 session start=login schema=14 time=1000 nameplateMaxDistance=45\n1 rungs 339/0/36,5185/0/40\n2 dialog gossip n3242 1413 500 500 1\n3 edge in 3242 1 0 0 0 1413 545 500 100 0.33 339:0\n4 edge range 3242 1 0 0 0 1413 536.5 500 200 0.41 339:1,5185:1\n5 edge range 3242 1 0 0 0 1413 541.25 500 300 0.38 339:1,5185:0"])?)?.get_item("rung")?;
        assert_eq!(rung.len()?, 2);
        for (k, x) in [((339, 0, 36), 36.5), ((5185, 0, 40), 41.25)] {
            assert_eq!(value(&rung.get_item(k)?)?, json!([[x, null]]))
        }
        let found = edges(vec![
            "0 session start=login schema=15 time=1000 nameplateMaxDistance=45\n1 life 1 3242 Creature-0-1-1-1-3242-00000000AA\n2 dialog gossip n3242 1413 500 500 1",
            "0 session start=reload schema=15 time=2000 nameplateMaxDistance=45\n1 life 4 3242 Creature-0-1-1-1-3242-00000000AA\n2 edge in 3242 4 0 0 0 1413 545 500 100 - -",
        ])?;
        assert!(found.len()? == 1 && found.contains("Creature-0-1-1-1-3242-00000000AA")?);
        let (lo, hi): (f64, f64) = h.call_method1("wilson", (5, 10))?.extract()?;
        assert!(
            h.call_method1("wilson", (0, 0))?.is_none()
                && (lo - 0.2366).abs() <= 1e-3
                && (hi - 0.7634).abs() <= 1e-3
        );
        let chunk = "0 session schema=11 time=1\n1 kill 5 3242 0 1411 10 10\n2 kill 5 3242 0 1411 1001 10\n3 unit plate 1 0 normal 2 1411 0 0\n4 unit plate 2 -1 elite 2 1411 4 5\n5 kill 6 3242 0 1411 3 3\n6 dialog quest n7 1411 3 3\n6 dialog quest n7 1411 3 3";
        let mut bad = vec![];
        for r in h
            .call_method1("impossible", (HashMap::from([(1, chunk)]),))?
            .try_iter()?
        {
            let r = r?;
            let line: String = r.get_item(2)?.extract()?;
            let why: String = r.get_item(3)?.extract()?;
            bad.push(format!(
                "{} {}",
                line.split(' ').next().unwrap(),
                why.split(" (").next().unwrap()
            ))
        }
        bad.sort();
        assert_eq!(
            bad,
            [
                "2 a place off its map",
                "2 kill number 5 used before",
                "3 a level no creature has",
                "3 a place off its map"
            ]
        );
        Ok(())
    })
}
fn stats<'py>(h: &Obj<'py>, found: &Obj<'py>) -> PyResult<Obj<'py>> {
    h.call_method1("edge_stats", (found, HashMap::from([(1413, (1000, 1000))])))
}
#[test]
fn settings() {
    let mut g = Game::new();
    for (log, acl, warn, enabled) in [
        (None, Some("0"), true, true),
        (Some(true), Some("1"), false, true),
        (Some(false), Some("0"), false, false),
        (Some(true), None, false, true),
    ] {
        fixture(&mut g, "settings");
        g.set("HarvestDB", &json!({"combatLog":log}));
        g.set("acl", &json!(acl));
        g.exec("C_CVar=acl and {GetCVar=function(n) return n=='advancedCombatLogging' and acl or '0' end, SetCVar=function() SET_CALLS=SET_CALLS+1 end}");
        g.files("Harvest", "Settings");
        assert_eq!(g.eval("HANDLERS.PLAYER_LOGIN() return {LABELS.HARVEST_COMBAT_LOG:find('Advanced Combat Logging')~=nil,LOGGED>0,SET_CALLS}"),json!([warn,enabled,0]))
    }
    let mut g = model();
    for _ in 0..200 {
        fixture(&mut g, "mode");
        g.files("Harvest", "Mode");
        g.exec("check_mode()")
    }
}
#[test]
fn sources() {
    let mut g = Game::new();
    fixture(&mut g, "pois");
    g.files("Harvest", "Pois");
    g.exec("Move() Fire('ZONE_CHANGED_NEW_AREA')
        local poi=false
        for _,r in ipairs(WRITTEN) do assert(r.kind~='graveyard') if r.kind=='poi' and #r.rows==1 then poi=true end end
        assert(poi)
        WRITTEN={} GRAVES={{graveyardID=5,areaPoiID=9,position={x=.2,y=.3},isGraveyardSelectable=true}}
        Fire('REQUEST_CEMETERY_LIST_RESPONSE',false)
        assert(#WRITTEN==1 and WRITTEN[1].kind=='graveyard' and #WRITTEN[1].rows==1)
        GRAVES={} WRITTEN={} Fire('CEMETERY_PREFERENCE_UPDATED')
        assert(#WRITTEN==1 and WRITTEN[1].kind=='graveyard' and #(WRITTEN[1].rows or {})==0)
        WRITTEN={} Fire('PLAYER_ENTERING_WORLD') Fire('ZONE_CHANGED') Fire('AREA_POIS_UPDATED')
        for _,r in ipairs(WRITTEN) do assert(r.kind~='entrance' and r.kind~='graveyard') end");
    fixture(&mut g, "recipes");
    g.files("Harvest", "Model Recipes");
    g.exec(
        r#"Fire("NEW_RECIPE_LEARNED", 2152, nil, nil)
local rec = WRITTEN[1]
HIDDEN["learned.spell"] = true
Fire("NEW_RECIPE_LEARNED", 2153, nil, nil)
local n = #WRITTEN
local fields = Harvest.Model.Schema.FIELDS.learned
assert(rec.kind=="learned" and rec.spell==2152 and n==1 and table.concat(fields,",")=="spell")"#,
    );
    let windows = super::super::addon("Harvest/Windows.lua");
    let start = windows.find("local function variant(link)").unwrap();
    let body = windows[start..].split_once("\nend").unwrap().0;
    g.exec(&format!("{body}\nend\ncheck_variant=variant"));
    for (link, suffix, bonus) in [
        ("item:16712::::::::1:1485::1::1:28:5239:::::", None, None),
        (
            "item:9768::::::::23:1484:::1:12720::::::",
            None,
            Some("12720"),
        ),
        (
            "item:15211::::::::30:1484:::2:6654:1691::::::",
            None,
            Some("6654,1691"),
        ),
        ("item:15210::::::-19::30:1484:::::::::", Some(-19), None),
        ("item:2592::::::::23:1484:::::::::", None, None),
    ] {
        let got = g.eval(&format!(
            "local s,b=check_variant('{link}') return {{suffix=s,bonus=b}}"
        ));
        assert_eq!(got["suffix"], json!(suffix));
        assert_eq!(got["bonus"], json!(bonus))
    }
    let mut g = Game::new();
    fixture(&mut g, "windows");
    g.files("Harvest", "Model Windows");
    fixture(&mut g, "errors");
    harvest(|_, h| {
        let line = g.eval("return groupLine");
        assert_eq!(
            value(&h.call_method1("parse_line", (line.as_str().unwrap(),))?)?["group"],
            3
        );
        Ok(())
    })
}
fn lines(g: &mut Game) -> Vec<String> {
    serde_json::from_value(g.eval("return LINES")).unwrap()
}
fn parsed(h: &Obj, lines: &[String]) -> PyResult<Vec<Value>> {
    lines
        .iter()
        .map(|s| value(&h.call_method1("parse_line", (s,))?))
        .collect()
}
fn journal_lines(chunks: &[String]) -> Vec<&str> {
    chunks
        .iter()
        .flat_map(|s| s.lines())
        .filter(|s| !s.contains(" count"))
        .collect()
}
#[test]
fn rerun_height() {
    let mut g = collector();
    fixture(&mut g, "taxi");
    g.files("Harvest", "Height");
    fixture(&mut g, "reload");
    g.files("Harvest", "Height");
    fixture(&mut g, "resumed");
    let emitted = lines(&mut g);
    harvest(|py, h| {
        let rows = parsed(h, &emitted)?;
        assert_eq!(
            rows[..5].iter().map(|r| &r["kind"]).collect::<Vec<_>>(),
            ["session", "at", "layer", "at", "layer"]
        );
        assert!(rows[1]["z"].is_null());
        assert_eq!(rows[3]["z"], 20);
        let db = data(py, g.eval("return HarvestDB"))?;
        let chunks: Vec<String> = db.get_item("chunks")?.extract()?;
        let numbered = chunks
            .iter()
            .enumerate()
            .map(|(i, c)| (i + 1, c))
            .collect::<HashMap<_, _>>();
        db.set_item("chunks", &numbered)?;
        h.call_method1("verified_prefix", (&db, numbered))?;
        assert_eq!(journal_lines(&chunks), emitted);
        Ok(())
    });
    fixture(&mut g, "altitude")
}
#[test]
fn evidence() {
    let mut g = collector();
    fixture(&mut g, "evidence");
    harvest(|_, h| {
        let rows = parsed(h, &lines(&mut g))?;
        assert_eq!(
            rows.iter()
                .filter(|r| r["kind"] == "handin")
                .map(|r| &r["quest"])
                .collect::<Vec<_>>(),
            [27]
        );
        let npc = |k: &str| {
            rows.iter()
                .filter(|r| r["kind"] == k && r["src"] == "npc")
                .collect::<Vec<_>>()
        };
        let loot = npc("loot");
        assert_eq!(loot.len(), 1);
        assert_eq!(loot[0]["items"], json!({"9768":2}));
        assert_eq!(npc("variant").len(), 1);
        Ok(())
    })
}
#[test]
fn height() {
    let mut g = model();
    g.files("Harvest", "Anchors");
    fixture(&mut g, "noise");
    fixture(&mut g, "height")
}
#[test]
fn travel() {
    let mut g = model();
    let mut rng = Random::new(1);
    for _ in 0..60 {
        g.seed(rng.below(1 << 30));
        fixture(&mut g, "travel")
    }
}
#[test]
fn schedules() {
    let mut g = model();
    fixture(&mut g, "schedule");
    harvest(|py, h| {
        for name in ["fixed", "emptied"] {
            schedule(py, h, name, &g.eval(&format!("return {name}()")))?
        }
        for seed in 1..=300 {
            for name in ["world", "pouches", "state"] {
                g.seed(seed);
                let got = g.eval(&format!("return {name}()"));
                schedule(py, h, name, &got)?;
            }
        }
        Ok(())
    })
}
fn schedule<'py>(py: Python<'py>, h: &Obj<'py>, name: &str, got: &Value) -> PyResult<()> {
    if name == "state" {
        for check in got.as_array().into_iter().flatten() {
            let records = h.call_method1("records", (data(py, check["chunks"].clone())?,))?;
            let who = check["who"].as_str().unwrap();
            if let Some(done) = check["done"].as_array() {
                let q = h
                    .call_method1("quests", (records,))?
                    .get_item(who)?
                    .get_item("done")?;
                assert_eq!(
                    q.try_iter()?
                        .map(|x| x?.extract())
                        .collect::<PyResult<HashSet<u32>>>()?,
                    serde_json::from_value::<HashSet<u32>>(json!(done)).unwrap()
                )
            } else if check.get("done").is_some() {
                assert_eq!(
                    h.call_method1("quests", (records,))?
                        .get_item(who)?
                        .get_item("done")?
                        .len()?,
                    0
                )
            } else {
                let rep = h.call_method1("standings", (records,))?.get_item(who)?;
                let want = check["rep"].as_array().unwrap();
                assert_eq!(rep.len()?, want.len());
                for row in want {
                    assert_eq!(
                        value(
                            &rep.get_item(row[0].as_u64().unwrap())?
                                .get_item(-1)?
                                .get_item(1)?
                        )?,
                        row[1]
                    )
                }
            }
        }
        return Ok(());
    }
    let recs = PyList::empty(py);
    for pair in got["out"].as_array().into_iter().flatten() {
        let r = &pair[0];
        let line = pair[1].as_str().unwrap();
        let row = h.call_method1("parse_line", (line,))?;
        recs.append(&row)?;
        let back = value(&row)?;
        for (field, v) in back.as_object().unwrap() {
            if field != "dt" {
                if h.getattr("LISTS")?.contains(field)? && r[field].is_null() {
                    assert_eq!(v, &json!([]))
                } else {
                    assert_eq!(v, &r[field], "{line} {field}")
                }
            }
        }
        for field in h
            .getattr("FIELDS")?
            .get_item(r["kind"].as_str().unwrap())?
            .extract::<Vec<String>>()?
        {
            if field == "source" {
                assert!(back.get("src").is_some() && back.get("id").is_some())
            } else {
                assert!(back.get(&field).is_some(), "{line} {field}")
            }
        }
    }
    if name == "world" {
        let facts = h.call_method1("facts", (&recs,))?;
        let mut counts = [0u64; 3];
        for group in facts.get_item(0)?.call_method0("values")?.try_iter()? {
            for c in group?.call_method0("values")?.try_iter()? {
                let c = c?;
                counts[0] += c.getattr("kills")?.extract::<u64>()?;
                counts[1] += c.getattr("opened")?.getattr("n")?.extract::<u64>()?;
            }
        }
        let other = facts.get_item(1)?;
        for key in other.try_iter()? {
            let key = key?;
            if key.get_item(0)?.eq("unlinked kill")? {
                counts[2] += other.get_item(key)?.getattr("n")?.extract::<u64>()?
            }
        }
        assert_eq!(got["counts"], json!(counts))
    }
    if name == "emptied" {
        let c = h
            .call_method1("facts", (recs,))?
            .get_item(0)?
            .get_item("solo")?
            .get_item(9)?;
        assert!(
            c.getattr("unopened")?.eq(1)?
                && c.getattr("skinned")?.eq(1)?
                && c.getattr("opened")?.getattr("n")?.eq(0)?
        );
    }
    Ok(())
}
#[test]
fn snapshots() {
    let mut g = collector();
    fixture(&mut g, "snapshots");
    let samples: Vec<String> = serde_json::from_value(g.eval("return samples")).unwrap();
    let chunks: Vec<String> = serde_json::from_value(g.eval("return HarvestDB.chunks")).unwrap();
    let epoch = chunks
        .last()
        .unwrap()
        .lines()
        .take_while(|s| !s.contains(" at "))
        .collect::<Vec<_>>();
    for token in [" life 1 3242 ", " rungs "] {
        assert!(epoch.iter().any(|s| s.contains(token)))
    }
    assert_eq!(journal_lines(&chunks), lines(&mut g));
    harvest(|_, h| {
        let r = parsed(h, &samples)?;
        for i in [0, 2, 3] {
            assert!(r[i]["complete"] == true && r[i]["eligible"] == true && r[i]["missing"] == 0);
            assert_eq!(
                r[i]["rows"].as_array().unwrap().len(),
                if i == 3 { 3 } else { 0 }
            );
        }
        assert!(r[1]["restricted"] == true && r[1]["complete"] == false && r[1]["rows"].is_null());
        assert_eq!(r[4]["missing"], 1);
        assert!(r[5]["rows"].is_null() && r[5]["missing"].is_null() && r[5]["eligible"] == false);
        assert_eq!(
            r[6..11]
                .iter()
                .map(|v| v.get("edge").unwrap_or(&v["kind"]))
                .collect::<Vec<_>>(),
            ["at", "near", "range", "out", "layer"]
        );
        let f = &r[6];
        assert!(f["complete"] == true && f["mounted"] == true && f["z"] == 12.3 && f["ze"] == 0.05);
        assert!(f["map"] == 1413 && f["art"] == 1414 && f["ms"] == 12345 && r[9]["ms"] == 12345);
        let rows = f["rows"].as_array().unwrap();
        assert_eq!(rows.len(), 3);
        for (i, row) in rows.iter().enumerate() {
            assert!(row["npc"] == 3242 && row["life"] == i + 1 && row["dead"] == (i == 2))
        }
        let first = &rows[0];
        assert!(
            first["near"] == 9
                && first["range"] == json!({"339":1})
                && first["combat"] == false
                && first["tap"] == false
                && first["threat"] == -1
        );
        assert!(rows[1]["combat"] == true && rows[1]["threat"] == 3);
        let loading = &r[11];
        assert!(
            loading["map"] == 7
                && loading["loading"] == true
                && loading["eligible"] == false
                && loading["complete"] == false
        );
        assert!(loading["rows"][0]["dead"] == true && loading["rows"][0]["tap"] == true);
        assert!(r[12]["eligible"] == true && r[12]["complete"] == false && r[12]["missing"] == 2);
        for k in ["threat", "near", "range"] {
            assert!(r[12]["rows"][0][k].is_null())
        }
        assert_eq!(r[13]["missing"], 2);
        for v in &r[14..17] {
            assert_eq!(v["eligible"], false)
        }
        assert_eq!(r[14]["nameplateShowEnemies"], "0");
        assert!(
            r[17]["z"] == 9
                && r[18]["z"] == 25.2
                && r[19]["z"].is_null()
                && r[19]["complete"] == true
        );
        let recs = h.call_method1("records", (chunks,))?;
        let records = value(&recs)?;
        let of = |k: &str| {
            records
                .as_array()
                .unwrap()
                .iter()
                .filter(|v| v["kind"] == k)
                .collect::<Vec<_>>()
        };
        let services = of("interaction");
        assert_eq!(services.len(), 3);
        for (v, (what, z, ze)) in services.iter().zip([
            ("merchant", json!(6), json!(0.01)),
            ("merchant", Value::Null, Value::Null),
            ("banker", json!(16.4), json!(0.02)),
        ]) {
            assert!(
                v["what"] == what && v["id"] == 3331 && v["z"] == z && v["ze"] == ze,
                "{v}"
            )
        }
        let s = services[0];
        assert!(s["repair"] == true && s["inst"] == 1 && s["map"] == 7);
        assert!(s["north"] == 1753.78555322 && s["west"] == -4317.38351367);
        g.set("services", &json!(services));
        g.exec("local surface=Harvest.Model.InteractionSurface local v=surface(services[1])
            assert(v.c==1 and v.x==services[1].north and v.y==services[1].west and v.z==6 and v.ze==.065 and surface(services[2])==nil)");
        assert_eq!(of("vendor").len(), 2);
        let at = of("at");
        for (i, a) in at.iter().enumerate() {
            assert_eq!(a["sample"], i + 1)
        }
        assert!(
            at.windows(2)
                .all(|p| p[0]["ms"].as_u64().unwrap() <= p[1]["ms"].as_u64().unwrap())
        );
        assert!(at[at.len() - 2]["z"].is_null() && at.last().unwrap()["sample"] == r[19]["sample"]);
        assert!(
            h.call_method1("layered", (&recs,))?.get_item(-1)?.eq(3)?
                && of("kill")[0]["ms"] == 14500
        );
        let mut totals = [0usize; 2];
        for c in h
            .call_method1("snapshot_counts", (&recs,))?
            .call_method0("values")?
            .try_iter()?
        {
            let c = c?;
            for (i, k) in ["attempts", "missing"].iter().enumerate() {
                totals[i] += c.get_item(*k)?.extract::<usize>()?
            }
        }
        assert_eq!(totals, [at.len(), 5]);
        let hold=h.call_method1("records",(vec!["0 session start=login schema=28 time=1000 nameplateMaxDistance=45\n1 rungs 339/0/36\n2 dialog gossip n3242 1413 500 500 1\n3 edge in 3242 1 0 0 0 1413 545 500 100 1 339:0 0 0 0 -1 0 7 0\n4 edge hold 3242 1 0 0 0 1413 535 520 200 1 339:0 0 0 0 -1 0 7 0\n5 edge out 3242 1 0 0 0 1413 500 544 300 1 339:0 0 0 0 -1 0 7 0"],))?;
        let st = stats(h, &h.call_method1("edges", (hold,))?)?;
        for (k, v) in [
            ("in", json!([[45.0, null]])),
            ("out", json!([[44.0, null]])),
            ("near", json!({})),
            ("rung", json!({})),
        ] {
            assert_eq!(value(&st.get_item(k)?)?, v)
        }
        let old = h
            .call_method1(
                "records",
                (vec![
                    "0 session schema=28 time=100\n3 at 1413 500 510 - - - 17 42 789",
                ],),
            )?
            .get_item(1)?;
        assert!(old.get_item("ms")?.eq(789)? && !old.contains("sample")? && !old.contains("rows")?);
        Ok(())
    })
}

#[test]
fn journal_queries() {
    let mut g = model();
    let a = "0 session time=10 install=A schema=31 start=login\n1 level 41\n2 count";
    let b = "0 session time=20 install=A schema=31 start=chunk\n3 level 42\n4 count";
    g.set("chunks", &json!([a, b]));
    let m=g.eval("local m={bytes=0,roots={}} for i,s in ipairs(chunks) do M.Commit(m,i,#s,M.Digest(s)) end return m");
    harvest(|py, h| {
        let (_tmp, root) = temp(py)?;
        let save = root.join("synthetic.lua");
        let newer = root.join("2.txt");
        let older = root.join("1.txt");
        let put = |generation: &str, corrupt: u64, pruned: bool| {
            let head = if pruned {
                "[2]=".to_string()
            } else {
                format!("{a:?},")
            };
            let r = m["root"].as_u64().unwrap();
            let first = m["roots"][0].as_u64().unwrap() + corrupt;
            fs::write(
                &save,
                format!(
                    "HarvestDB={{[\"install\"]=\"A\",[\"seq\"]=2,[\"chunks\"]={{{head}{b:?}}},[\"manifest\"]={{[\"install\"]=\"A\",[\"generation\"]=\"{generation}\",[\"cut\"]=2,[\"bytes\"]={},[\"root\"]={r},[\"roots\"]={{{first},{r}}}}}}}",
                    m["bytes"]
                ),
            )
        };
        let j = h.call_method0("Journal")?;
        let refresh = || j.call_method0("refresh");
        let select = |k: &str| j.call_method1("select", (k,))?.get_item(-1);
        let reject = || assert!(refresh().unwrap_err().is_instance_of::<PyValueError>(py));
        {
            let saves = h.getattr("saves")?;
            let _newest = patch(&saves, "newest", &constant(py, &save)?)?;
            let _store = patch(h, "store", &constant(py, &root)?)?;
            put("G", 0, false)?;
            refresh()?;
            let last = select("level")?;
            assert!(last.get_item("at")?.eq(23)?);
            {
                let fail = constant(py, ())?;
                fail.setattr(
                    "side_effect",
                    py.get_type::<pyo3::exceptions::PyAssertionError>(),
                )?;
                let _vars = patch(&saves, "variables", &fail)?;
                let _parse = patch(h, "parse_line", &fail)?;
                refresh()?;
                assert!(select("level offer")?.is(&last));
            }
            fs::write(&newer, b)?;
            refresh()?;
            assert!(select("level")?.is(&last) && j.getattr("copied_through")?.eq(0)?);
            put("G", 0, true)?;
            reject();
            fs::write(&older, a)?;
            refresh()?;
            assert!(select("level")?.is(&last) && j.getattr("copied_through")?.eq(2)?);
            let chunks = j.getattr("chunks")?;
            let keys = || {
                j.getattr("chunks")?
                    .try_iter()?
                    .map(|k| k?.extract::<usize>())
                    .collect::<PyResult<Vec<_>>>()
            };
            assert_eq!(keys()?, [1, 2]);
            let snap = root.join("snap");
            fs::create_dir(&snap)?;
            let one = snap.join("1.txt");
            let two = snap.join("2.txt");
            fs::write(&one, a)?;
            let archive =
                |paths: Vec<&PathBuf>| h.call_method1("archive_prefix", (paths, &chunks, "A"));
            assert_eq!(value(&archive(vec![&one])?)?, json!({"1":a}));
            fs::write(&two, a)?;
            for paths in [vec![&two], vec![&one, &two]] {
                assert!(
                    archive(paths)
                        .unwrap_err()
                        .is_instance_of::<PyValueError>(py)
                )
            }
            for restored in [false, true] {
                if restored {
                    put("G", 0, false)?;
                    refresh()?;
                    assert!(select("level")?.is(&last))
                }
                fs::write(&older, a.replace("41", "40"))?;
                reject();
                fs::write(&older, a)?;
            }
            let tail = root.join("3.txt");
            fs::write(&tail, b)?;
            reject();
            fs::remove_file(tail)?;
            put("G", 1, false)?;
            reject();
            put("H", 0, false)?;
            refresh()?;
            assert!(
                j.getattr("prefix")?.get_item("generation")?.eq("H")?
                    && !select("level")?.is(&last)
            );
            fs::write(root.join("0.txt"), "0 session start=carried time=1")?;
            refresh()?;
            assert_eq!(keys()?, [0, 1, 2]);
            fs::write(save, "HarvestDB={}")?;
            refresh()?;
            assert!(keys()?.is_empty());
        }
        j.setattr("db", data(py, json!({"install":"A","schema":31}))?)?;
        j.setattr("chunks",HashMap::from([(3,"0 session schema=31 install=A time=1\n1 container 42 - - - 1\n1 trainer 42 1 2 3 0 - -/10/1/2/available/99,-/2/1/2/available/98,99/4/1/2/available/- 4 3\n3 unit plate 42 99")]))?;
        let io = py.import("io")?;
        let sys = py.import("sys")?;
        {
            let _yards = patch(
                h,
                "map_yards",
                &constant(py, HashMap::from([(1, (1000, 500))]))?,
            )?;
            let out = io.call_method0("StringIO")?;
            let _capture = patch(&sys, "stdout", &out)?;
            let point =
                |x, y, mode: Option<&str>| json!({"kind":"at","map":1,"x":x,"y":y,"as":mode});
            h.call_method1("print_path",(data(py,json!([point(0,0,None),{"kind":"session","start":"chunk"},point(3,8,None),point(10,0,Some("taxi")),point(0,30,None)]))?,))?;
            assert!(out.call_method0("getvalue")?.contains("on foot 5.0 yd")?);
        }
        let requests =
            b"[\"rates\"]\n[\"trainers\"]\n[\"check\"]\n[\"bad-action\"]\n[\"trainers\",\"98\"]\n";
        let input = io.call_method1(
            "TextIOWrapper",
            (io.call_method1("BytesIO", (PyBytes::new(py, requests),))?,),
        )?;
        let out = io.call_method0("StringIO")?;
        let _capture = patch(&sys, "stdout", &out)?;
        let _stdin = patch(&sys, "stdin", &input)?;
        let _refresh = patch(&j, "refresh", &constant(py, ())?)?;
        h.call_method1("serve", (&j,))?;
        let replies = out
            .call_method0("getvalue")?
            .extract::<String>()?
            .lines()
            .map(|s| serde_json::from_str::<(u32, String)>(s).unwrap())
            .collect::<Vec<_>>();
        assert_eq!(
            replies.iter().map(|r| r.0).collect::<Vec<_>>(),
            [0, 0, 0, 1, 0],
            "{replies:?}"
        );
        assert!(
            replies[0].1.contains("1 busy")
                && replies[0].1.contains("0 item trials, 0 coin trials")
        );
        for s in ["item 99", "item 98", "spell 99", "10 training points"] {
            assert!(replies[1].1.contains(s))
        }
        assert!(replies[2].1.contains("chunk 3 line 4") && !replies[4].1.contains("item 99"));
        Ok(())
    })
}
