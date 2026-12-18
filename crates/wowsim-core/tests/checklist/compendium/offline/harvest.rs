use super::*;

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
    g.files("Harvest_Checklist", "Sources Records");
    assert_eq!(g.eval("local group HarvestChecklist.Records.Line(groupLine,{current=true},function(r) group=r.group end) return group"),3);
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

fn collector() -> Game {
    let mut g = Game::ui();
    g.exec(include_str!("collector.lua"));
    g.files("Harvest","Model Core Journal Edges Units Soft Path Layers Kills Vendors Recipes Windows Travel Handins");
    g.exec(include_str!("collect.lua"));
    g
}
#[test]
fn record_off() {
    let mut g = collector();
    g.exec(include_str!("epoch.lua"));
    let chunk = g.eval("return HarvestDB.chunks[2]");
    let text = chunk.as_str().unwrap();
    assert!(!text.contains("offonly") && !text.contains("Creature-0-1-1-1-123-1"));
    g.files("Harvest_Checklist", "Sources Records");
    let rows = g.eval("local t={} HarvestChecklist.Records.Read(HarvestDB.chunks[2],function(r) t[#t+1]=r end) return t");
    let rows = rows.as_array().unwrap();
    let of = |kind: &str| {
        rows.iter()
            .enumerate()
            .filter(|(_, r)| r["kind"] == kind)
            .collect::<Vec<_>>()
    };
    let life = of("life");
    assert_eq!(life.len(), 1);
    assert!(life[0].1["guid"].as_str().unwrap().ends_with("-2"));
    assert_eq!(life[0].1["life"], 1);
    let units = of("unit");
    assert_eq!(units.len(), 2);
    assert!(life[0].0 < units[0].0);
    for ((_, unit), via) in units.iter().zip(["plate", "target"]) {
        assert_eq!(unit["via"], via);
        assert_eq!(unit["life"], 1)
    }
    assert_eq!(units[0].1["behind"], false);
    let vendors = of("vendor");
    assert_eq!(vendors.len(), 1);
    assert_eq!(vendors[0].1["x"], 600);
    assert!(rows.iter().all(|r| r["k"].is_null() && r["kind"] != "kill"));
    assert!(of("loot").iter().any(|(_, r)| r["id"] == 500));
    let mut g = Game::new();
    g.fixture("compendium/loot_setup");
    g.files("WowCompanion_Loot", "Loot");
    g.exec(include_str!("off_kill.lua"));
    g.exec("assert(WowCompanionLootDB.mobs[3100].k==1)");
    let mut g = Game::stage();
    g.exec("NOW=0 HarvestCharacterDB={id='c1'} HarvestDB={seq=0,chunks={}}");
    g.load_checklist();
    g.files("Harvest_Checklist", "Places Creatures Book");
    g.fixture("canon");
    g.exec(include_str!("off_fold.lua"));
}
