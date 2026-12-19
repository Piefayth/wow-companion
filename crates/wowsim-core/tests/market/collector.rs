use super::*;

fn collector() -> Game {
    let mut g = Game::new();
    g.fixture("collector");
    for file in "Model Core Journal Edges Units Soft Path Layers Kills Vendors Recipes Windows Travel Handins"
        .split_whitespace()
    {
        g.run(&read(&format!("addon/Harvest/{file}.lua")));
    }
    g.fixture("observe");
    g
}
fn lines(g: &mut Game) -> Vec<String> {
    serde_json::from_value(g.eval("return LINES")).unwrap()
}

#[test]
fn samples() {
    let mut lua = collector();
    let steps = lua.eval(include_str!("snapshots.lua"));
    let step = |name: &str| parse(steps[name].as_str().unwrap());
    for key in ["empty", "secrets", "populated"] {
        let e = step(key);
        assert!(e["complete"] == true && e["eligible"] == true && e["missing"] == 0);
        assert_eq!(
            e["rows"].as_array().unwrap().len(),
            if key == "populated" { 3 } else { 0 }
        );
    }
    let e = step("combat");
    assert!(e["restricted"] == true && e["complete"] == false && e["rows"].is_null());
    assert_eq!(step("missing")["missing"], 1);
    let e = step("blocked");
    assert!(e["rows"].is_null() && e["missing"].is_null() && e["eligible"] == false);
    let after = (1..=5).map(|i| step(&format!("after{i}"))).collect::<Vec<_>>();
    assert_eq!(
        after
            .iter()
            .map(|r| r.get("edge").unwrap_or(&r["kind"]))
            .collect::<Vec<_>>(),
        ["at", "near", "range", "out", "layer"]
    );
    let f = &after[0];
    assert!(f["complete"] == true && f["mounted"] == true && f["z"] == 12.3 && f["ze"] == 0.05);
    assert!(f["map"] == 1413 && f["art"] == 1414 && f["ms"] == 12345 && after[3]["ms"] == 12345);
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
    let e = step("loading");
    assert!(e["map"] == 7 && e["loading"] == true && e["eligible"] == false && e["complete"] == false);
    assert!(e["rows"][0]["dead"] == true && e["rows"][0]["tap"] == true);
    let e = step("partial");
    assert!(e["eligible"] == true && e["complete"] == false && e["missing"] == 2);
    for k in ["threat", "near", "range"] {
        assert_eq!(e["rows"][0].get(k), Some(&Value::Null));
    }
    assert_eq!(step("forbidden")["missing"], 2);
    assert_eq!(step("hidden")["nameplateShowEnemies"], "0");
    for k in ["hidden", "taxi", "ghost"] {
        assert_eq!(step(k)["eligible"], false);
    }
    assert_eq!(step("low")["z"], 9);
    assert_eq!(step("high")["z"], 25.2);
    let resumed = step("resumed");
    assert!(resumed["z"].is_null() && resumed["complete"] == true);
    let chunks: Vec<String> = serde_json::from_value(lua.eval("return HarvestDB.chunks")).unwrap();
    let decoded = records(&chunks);
    let of = |kind: &str| decoded.iter().filter(|r| r["kind"] == kind).collect::<Vec<_>>();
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
    let surface = "return Harvest.Model.InteractionSurface(...)";
    let low = lua.call(surface, services[0]);
    assert!(
        low["c"] == 1
            && low["x"] == 1753.78555322
            && low["y"] == -4317.38351367
            && low["z"] == 6
            && low["ze"] == 0.065
    );
    assert!(lua.call(surface, services[1]).is_null());
    assert_eq!(of("vendor").len(), 2);
    let before = chunks.last().unwrap().split_once(" at ").unwrap().0;
    assert!(before.contains(" life 1 3242 ") && before.contains(" rungs "));
    assert_eq!(
        chunks
            .iter()
            .flat_map(|c| c.lines())
            .filter(|s| !s.contains(" count "))
            .collect::<Vec<_>>(),
        lines(&mut lua)
    );
    let samples = of("at");
    for (i, r) in samples.iter().enumerate() {
        assert_eq!(r["sample"], i + 1);
    }
    assert!(samples.iter().map(|r| r["ms"].as_i64().unwrap()).is_sorted());
    assert!(samples[samples.len() - 2]["z"].is_null());
    assert_eq!(samples.last().unwrap()["sample"], resumed["sample"]);
    assert_eq!(layered(&decoded).last(), Some(&3));
    assert_eq!(of("kill")[0]["ms"], 14500);
    let mut counts = BTreeMap::<String, (usize, usize)>::new();
    for r in of("at").into_iter().filter(|r| r.get("sample").is_some()) {
        let conditions = r
            .as_object()
            .unwrap()
            .iter()
            .filter(|(k, _)| {
                matches!(
                    k.as_str(),
                    "map" | "art" | "mounted" | "as" | "loading" | "restricted" | "eligible"
                ) || k.starts_with("nameplate")
            })
            .collect::<BTreeMap<_, _>>();
        let c = counts
            .entry(serde_json::to_string(&conditions).unwrap())
            .or_default();
        c.0 += 1;
        if r["complete"] != true {
            c.1 += r["missing"].as_u64().unwrap_or(0) as usize;
        }
    }
    assert_eq!(
        counts.values().fold((0, 0), |(a, b), (x, y)| (a + x, b + y)),
        (samples.len(), 5)
    );
}

#[test]
fn height_reload_and_evidence() {
    let mut lua = collector();
    let height = read("addon/Harvest/Height.lua");
    for code in [
        include_str!("rerun_height.lua"),
        &height,
        include_str!("before_height.lua"),
        &height,
        include_str!("after_height.lua"),
    ] {
        lua.run(code);
    }
    let original = lines(&mut lua);
    let r = original.iter().map(|l| parse(l)).collect::<Vec<_>>();
    assert_eq!(
        r[..5].iter().map(|r| &r["kind"]).collect::<Vec<_>>(),
        ["session", "at", "layer", "at", "layer"]
    );
    assert!(r[1]["z"].is_null() && r[3]["z"] == 20);
    lua.run(&format!(
        "local verify=function(...) {} end verify(HarvestDB,{{}},HarvestDB.seq)",
        include_str!("../../src/bin/archive/verify.lua")
    ));
    let chunks: Vec<String> = serde_json::from_value(lua.eval("return HarvestDB.chunks")).unwrap();
    assert_eq!(
        original,
        chunks
            .iter()
            .flat_map(|c| c.lines())
            .filter(|s| !s.contains(" count"))
            .collect::<Vec<_>>()
    );
    lua.fixture("moving");
    let mut lua = collector();
    lua.fixture("evidence");
    let r = lines(&mut lua).iter().map(|l| parse(l)).collect::<Vec<_>>();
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
    assert_eq!(parse(line.as_str().unwrap())["group"], 3);
}

#[test]
fn interaction_height_retry() {
    let mut lua = collector();
    lua.run(
        r#"
local H = Harvest
local height = H.State("Height")
local pathState = H.State("Path")
local pathFrame = H.Frame("Path")
local function tick(dt)
    NOW = NOW + dt
    pathFrame:GetScript("OnUpdate")(pathFrame, dt)
end

NORTH, WEST, FALLING, BLOCK, HEIGHT_CALLS = 1742.5, -4318.9, false, nil, 0
UnitPosition = function() return NORTH, WEST, 0, 1 end
IsFalling = function() return FALLING end
UNITS.npc = { guid = "Creature-0-1-1-1-3323-0001", controlled = false }

function H.Height(done, rec, stationary)
    HEIGHT_CALLS = HEIGHT_CALLS + 1
    if BLOCK then return false, BLOCK end
    local job = { stationary = stationary }
    assert(H.Write(rec, job))
    height.job = job
    function FIX(z, ze)
        height.job = nil
        done(z, ze, nil, job)
    end
    return true
end

-- Seed an 'at' sample so pathState.sample is non-zero before interaction retries,
-- then mark a tracker active so look() stationary lift checks don't hijack mock FIX().
STEP()
FIX(33.4, 0.05)
local baseSample = pathState.sample
assert(baseSample == 1)
C_SuperTrack.GetHighestPrioritySuperTrackingType = function() return 1 end

-- 1) Tooltip block writes immediate z=nil interaction, then retries once tooltip clears.
BLOCK = "tooltip"
FIRE("MERCHANT_SHOW")
assert(pathState.retry ~= nil)
local afterShow = #LINES
tick(0.15)
tick(0.15)
assert(#LINES == afterShow, "still-blocked ticks must not duplicate interaction lines")
BLOCK = nil
tick(0.15)
assert(H.HeightBusy() and pathState.retry == nil)
FIX(33.4, 0.04)
assert(#LINES == afterShow + 1)
local callsAfterRetry = HEIGHT_CALLS
tick(0.15)
assert(HEIGHT_CALLS == callsAfterRetry, "completed retry must not re-fire")

-- 2) Moving before tooltip clears cancels retry.
BLOCK = "tooltip"
FIRE("MERCHANT_SHOW")
assert(pathState.retry ~= nil)
NORTH = NORTH + 0.5
BLOCK = nil
local callsBeforeMove = HEIGHT_CALLS
tick(0.15)
assert(pathState.retry == nil and not H.HeightBusy() and HEIGHT_CALLS == callsBeforeMove)

-- 3) Falling before tooltip clears cancels retry permanently.
BLOCK = "tooltip"
FIRE("MERCHANT_SHOW")
assert(pathState.retry ~= nil)
FALLING = true
BLOCK = nil
local callsBeforeFall = HEIGHT_CALLS
tick(0.15)
assert(pathState.retry == nil and not H.HeightBusy() and HEIGHT_CALLS == callsBeforeFall)
FALLING = false
tick(0.15)
assert(HEIGHT_CALLS == callsBeforeFall)

-- 4) Retry that aborts mid-read (z=nil) drops cleanly without duplicating or touching sample.
BLOCK = "tooltip"
FIRE("MERCHANT_SHOW")
local beforeAbort = #LINES
BLOCK = nil
tick(0.15)
assert(H.HeightBusy())
FIX(nil, nil)
assert(#LINES == beforeAbort, "aborted retry must not write a duplicate z=nil line")
assert(pathState.sample == baseSample, "aborted interaction retry must not decrement path sample")

-- 5) Non-retryable block (unplaced) does not schedule a retry.
BLOCK = "unplaced"
FIRE("MERCHANT_SHOW")
assert(pathState.retry == nil)

FIRE("PLAYER_LOGOUT")
"#,
    );
    let chunks: Vec<String> = serde_json::from_value(lua.eval("return HarvestDB.chunks")).unwrap();
    let decoded = records(&chunks);
    let interactions: Vec<_> = decoded
        .iter()
        .filter(|r| r["kind"] == "interaction")
        .collect();
    assert_eq!(
        interactions
            .iter()
            .map(|r| json!([r["what"], r["id"], r["z"], r["ze"]]))
            .collect::<Vec<_>>(),
        [
            json!(["merchant", 3323, null, null]),
            json!(["merchant", 3323, 33.4, 0.04]),
            json!(["merchant", 3323, null, null]),
            json!(["merchant", 3323, null, null]),
            json!(["merchant", 3323, null, null]),
            json!(["merchant", 3323, null, null]),
        ]
    );
    assert_eq!(interactions[1]["north"], interactions[0]["north"]);
    assert_eq!(interactions[1]["west"], interactions[0]["west"]);
    assert_eq!(interactions[1]["inst"], 1);
    assert_eq!(interactions[1]["repair"], true);

    let counts = decoded
        .iter()
        .find(|r| r["kind"] == "count")
        .expect("count line");
    assert_eq!(counts["interaction.tooltip"], 4);
    assert_eq!(counts["interaction.retry"], 2);
    assert_eq!(counts["interaction.unplaced"], 1);

    lua.run(&format!(
        "local verify=function(...) {} end verify(HarvestDB,{{}},HarvestDB.seq)",
        include_str!("../../src/bin/archive/verify.lua")
    ));
    assert_eq!(
        chunks
            .iter()
            .flat_map(|c| c.lines())
            .filter(|s| !s.contains(" count "))
            .collect::<Vec<_>>(),
        lines(&mut lua)
    );
}
