use super::*;

fn lines(lua: &Bound<'_, PyAny>) -> PyResult<Vec<String>> {
    lua.call_method1("eval", ("LINES",))?
        .call_method0("values")?
        .try_iter()?
        .map(|line| line?.extract())
        .collect()
}

#[test]
fn samples() {
    with_tools(|py| {
        let h = py.import("harvest")?;
        let c = py.import("wowsim.compendium")?;
        let lua = c.call_method0("collector")?;
        let steps = lua.call_method1("execute", (include_str!("snapshots.lua"),))?;
        let step = |name: &str| parse(&h, &steps.get_item(name)?.extract::<String>()?);
        for key in ["empty", "secrets", "populated"] {
            let e = step(key)?;
            assert!(e["complete"] == true && e["eligible"] == true && e["missing"] == 0);
            assert_eq!(
                e["rows"].as_array().unwrap().len(),
                if key == "populated" { 3 } else { 0 }
            );
        }
        let e = step("combat")?;
        assert!(e["restricted"] == true && e["complete"] == false && e["rows"].is_null());
        assert_eq!(step("missing")?["missing"], 1);
        let e = step("blocked")?;
        assert!(e["rows"].is_null() && e["missing"].is_null() && e["eligible"] == false);
        let after = (1..=5)
            .map(|i| step(&format!("after{i}")))
            .collect::<PyResult<Vec<_>>>()?;
        assert_eq!(
            after
                .iter()
                .map(|r| r.get("edge").unwrap_or(&r["kind"]))
                .collect::<Vec<_>>(),
            ["at", "near", "range", "out", "layer"]
        );
        let f = &after[0];
        assert!(f["complete"] == true && f["mounted"] == true && f["z"] == 12.3 && f["ze"] == 0.05);
        assert!(
            f["map"] == 1413 && f["art"] == 1414 && f["ms"] == 12345 && after[3]["ms"] == 12345
        );
        let rows = f["rows"].as_array().unwrap();
        assert_eq!(
            rows.iter()
                .map(|r| json!([r["npc"], r["life"], r["dead"]]))
                .collect::<Vec<_>>(),
            [
                json!([3242, 1, false]),
                json!([3242, 2, false]),
                json!([3242, 3, true])
            ]
        );
        let r = &rows[0];
        assert!(
            r["near"] == 9
                && r["range"] == json!({"339":1})
                && r["combat"] == false
                && r["tap"] == false
                && r["threat"] == -1
        );
        assert!(rows[1]["combat"] == true && rows[1]["threat"] == 3);
        let e = step("loading")?;
        assert!(
            e["map"] == 7
                && e["loading"] == true
                && e["eligible"] == false
                && e["complete"] == false
        );
        assert!(e["rows"][0]["dead"] == true && e["rows"][0]["tap"] == true);
        let e = step("partial")?;
        assert!(e["eligible"] == true && e["complete"] == false && e["missing"] == 2);
        for k in ["threat", "near", "range"] {
            assert_eq!(e["rows"][0].get(k), Some(&Value::Null));
        }
        assert_eq!(step("forbidden")?["missing"], 2);
        assert_eq!(step("hidden")?["nameplateShowEnemies"], "0");
        for k in ["hidden", "taxi", "ghost"] {
            assert_eq!(step(k)?["eligible"], false);
        }
        assert_eq!(step("low")?["z"], 9);
        assert_eq!(step("high")?["z"], 25.2);
        let resumed = step("resumed")?;
        assert!(resumed["z"].is_null() && resumed["complete"] == true);
        let chunks = lua
            .call_method1("eval", ("HarvestDB.chunks",))?
            .call_method0("values")?
            .try_iter()?
            .map(|c| c?.extract::<String>())
            .collect::<PyResult<Vec<_>>>()?;
        let recs = h.call_method1("records", (&chunks,))?;
        let decoded = value(&recs)?;
        let of = |kind: &str| {
            decoded
                .as_array()
                .unwrap()
                .iter()
                .filter(|r| r["kind"] == kind)
                .collect::<Vec<_>>()
        };
        let services = of("interaction");
        assert_eq!(
            services
                .iter()
                .map(|r| json!([r["what"], r["id"], r["z"], r["ze"]]))
                .collect::<Vec<_>>(),
            [
                json!(["merchant", 3331, 6, 0.01]),
                json!(["merchant", 3331, null, null]),
                json!(["banker", 3331, 16.4, 0.02])
            ]
        );
        let first = services[0];
        assert!(first["repair"] == true && first["inst"] == 1 && first["map"] == 7);
        assert!(first["north"] == 1753.78555322 && first["west"] == -4317.38351367);
        let actual = recs.try_iter()?.collect::<PyResult<Vec<_>>>()?;
        let service = actual
            .iter()
            .filter(|r| r.get_item("kind").unwrap().eq("interaction").unwrap())
            .collect::<Vec<_>>();
        let surface = lua.call_method1("eval", ("Harvest.Model.InteractionSurface",))?;
        let low = surface.call1((lua.call_method1("table_from", (service[0],))?,))?;
        assert!(
            low.getattr("c")?.eq(1)?
                && low.getattr("x")?.eq(1753.78555322)?
                && low.getattr("y")?.eq(-4317.38351367)?
                && low.getattr("z")?.eq(6)?
                && low.getattr("ze")?.eq(0.065)?
        );
        assert!(
            surface
                .call1((lua.call_method1("table_from", (service[1],))?,))?
                .is_none()
        );
        assert_eq!(of("vendor").len(), 2);
        let before = chunks.last().unwrap().split_once(" at ").unwrap().0;
        assert!(before.contains(" life 1 3242 ") && before.contains(" rungs "));
        assert_eq!(
            chunks
                .iter()
                .flat_map(|c| c.lines())
                .filter(|s| !s.contains(" count "))
                .collect::<Vec<_>>(),
            lines(&lua)?
        );
        let samples = of("at");
        for (i, r) in samples.iter().enumerate() {
            assert_eq!(r["sample"], i + 1);
        }
        assert!(
            samples
                .iter()
                .map(|r| r["ms"].as_i64().unwrap())
                .is_sorted()
        );
        assert!(samples[samples.len() - 2]["z"].is_null());
        assert_eq!(samples.last().unwrap()["sample"], resumed["sample"]);
        assert!(h.call_method1("layered", (&recs,))?.get_item(-1)?.eq(3)?);
        assert_eq!(of("kill")[0]["ms"], 14500);
        let mut attempts = 0;
        let mut missing = 0;
        for counter in h
            .call_method1("snapshot_counts", (&recs,))?
            .call_method0("values")?
            .try_iter()?
        {
            let c = counter?;
            attempts += c.get_item("attempts")?.extract::<usize>()?;
            missing += c.get_item("missing")?.extract::<usize>()?;
        }
        assert_eq!((attempts, missing), (samples.len(), 5));
        Ok(())
    })
}

#[test]
fn height_reload_and_evidence() {
    with_tools(|py| {
        let h = py.import("harvest")?;
        let c = py.import("wowsim.compendium")?;
        let lua = c.call_method0("collector")?;
        let height = read("addon/Harvest/Height.lua");
        for code in [
            include_str!("rerun_height.lua"),
            &height,
            include_str!("before_height.lua"),
            &height,
            include_str!("after_height.lua"),
        ] {
            lua.call_method1("execute", (code,))?;
        }
        let original = lines(&lua)?;
        let r = original
            .iter()
            .map(|l| parse(&h, l))
            .collect::<PyResult<Vec<_>>>()?;
        assert_eq!(
            r[..5].iter().map(|r| &r["kind"]).collect::<Vec<_>>(),
            ["session", "at", "layer", "at", "layer"]
        );
        assert!(r[1]["z"].is_null() && r[3]["z"] == 20);
        let db = c.call_method1("snapshot", (lua.call_method1("eval", ("HarvestDB",))?,))?;
        h.call_method1("verified_prefix", (&db, db.get_item("chunks")?))?;
        let chunks = db.get_item("chunks")?.extract::<BTreeMap<u32, String>>()?;
        assert_eq!(
            original,
            chunks
                .values()
                .flat_map(|c| c.lines())
                .filter(|s| !s.contains(" count"))
                .collect::<Vec<_>>()
        );
        lua.call_method1("execute", (include_str!("moving.lua"),))?;
        let lua = c.call_method0("collector")?;
        lua.call_method1("execute", (include_str!("evidence.lua"),))?;
        let r = lines(&lua)?
            .iter()
            .map(|l| parse(&h, l))
            .collect::<PyResult<Vec<_>>>()?;
        assert_eq!(
            r.iter()
                .filter(|r| r["kind"] == "handin")
                .map(|r| &r["quest"])
                .collect::<Vec<_>>(),
            [27]
        );
        let npc = |kind: &str| {
            r.iter()
                .filter(|r| r["src"] == "npc" && r["kind"] == kind)
                .collect::<Vec<_>>()
        };
        assert_eq!(
            npc("loot").iter().map(|r| &r["items"]).collect::<Vec<_>>(),
            [&json!({"9768":2})]
        );
        assert_eq!(npc("variant").len(), 1);
        Ok(())
    })
}

#[test]
fn settings() {
    for (enabled, acl, warn, log) in [
        ("nil", Some("0"), true, true),
        ("true", Some("1"), false, true),
        ("false", Some("0"), false, false),
        ("true", None, false, true),
    ] {
        let mut g = Game::new();
        g.fixture("settings");
        g.run(&format!("HarvestDB={{combatLog={enabled}}} C_CVar=nil"));
        if let Some(v) = acl {
            g.run(&format!("C_CVar={{GetCVar=function(n) return n=='advancedCombatLogging' and '{v}' or '0' end,SetCVar=function() SET_CALLS=SET_CALLS+1 end}}"));
        }
        g.run(&read("addon/Harvest/Settings.lua"));
        assert_eq!(g.eval("HANDLERS.PLAYER_LOGIN() return {contains(LABELS.HARVEST_COMBAT_LOG,'Advanced Combat Logging'),LOGGED>0,SET_CALLS}"),json!([warn,log,0]));
    }
}

#[test]
fn sources() {
    let mut g = Game::new();
    g.fixture("pois");
    g.run(&read("addon/Harvest/Pois.lua"));
    g.run(r#"Move()
Fire("ZONE_CHANGED_NEW_AREA")
local poi=false
for _,r in ipairs(WRITTEN) do assert(r.kind~="graveyard") if r.kind=="poi" and #r.rows==1 then poi=true end end
assert(poi)
WRITTEN={}
GRAVES={{graveyardID=5,areaPoiID=9,position={x=0.2,y=0.3},isGraveyardSelectable=true}}
Fire("REQUEST_CEMETERY_LIST_RESPONSE",false)
assert(#WRITTEN==1 and WRITTEN[1].kind=="graveyard" and #WRITTEN[1].rows==1)
GRAVES, WRITTEN={},{}
Fire("CEMETERY_PREFERENCE_UPDATED")
assert(#WRITTEN==1 and WRITTEN[1].kind=="graveyard" and #WRITTEN[1].rows==0)
WRITTEN={}
Fire("PLAYER_ENTERING_WORLD")
Fire("ZONE_CHANGED")
Fire("AREA_POIS_UPDATED")
for _,r in ipairs(WRITTEN) do assert(r.kind~="entrance" and r.kind~="graveyard") end"#);
    let mut g = Game::new();
    g.fixture("learned");
    g.run(&read("addon/Harvest/Model.lua"));
    g.run(&read("addon/Harvest/Recipes.lua"));
    assert_eq!(
        g.eval(
            r#"Fire("NEW_RECIPE_LEARNED", 2152, nil, nil)
local rec = WRITTEN[1]
HIDDEN["learned.spell"] = true
Fire("NEW_RECIPE_LEARNED", 2153, nil, nil)
local n = #WRITTEN
local fields = Harvest.Model.Schema.FIELDS.learned
return {rec and rec.kind, rec and rec.spell, n, fields and table.concat(fields, ",")}"#
        ),
        json!(["learned", 2152, 1, "spell"])
    );
    let windows = read("addon/Harvest/Windows.lua");
    let mut g = Game::new();
    g.run(&format!(
        "{}\nVARIANT=variant",
        function(&windows, "local function variant(link)")
    ));
    for (link, want) in [
        (
            "item:16712::::::::1:1485::1::1:28:5239:::::",
            json!([false, false]),
        ),
        (
            "item:9768::::::::23:1484:::1:12720::::::",
            json!([false, "12720"]),
        ),
        (
            "item:15211::::::::30:1484:::2:6654:1691::::::",
            json!([false, "6654,1691"]),
        ),
        ("item:15210::::::-19::30:1484:::::::::", json!([-19, false])),
        ("item:2592::::::::23:1484:::::::::", json!([false, false])),
    ] {
        assert_eq!(
            g.call(
                "local a,b=VARIANT(...) return {a or false,b or false}",
                &json!(link)
            ),
            want
        );
    }
    g.fixture("empty");
    g.run(&read("addon/Harvest/Model.lua"));
    g.run(&windows);
    g.run("Fire('PLAYER_LOGIN')");
    g.fixture("empty_check");
    let line = g.eval("return GROUPED");
    with_tools(|py| {
        assert_eq!(
            parse(&py.import("harvest")?, line.as_str().unwrap())?["group"],
            3
        );
        Ok(())
    })
}
