use super::*;
pub(super) fn bookmap() -> Game {
    let mut g = planted();
    g.fixture("spatial");
    g.fixture("compendium/bookmap");
    g.files("Harvest_Checklist", "BookLayers");
    g.files("WowCompanion_Compendium", "BookMap");
    g
}
#[test]
fn creature_map() {
    let mut g = claimed();
    g.fixture("spatial");
    g.files("WowCompanion", "Pages MapView");
    g.files("Harvest_Checklist", "Provide");
    g.fixture("compendium/creature_map");
}
#[test]
fn priority_live() {
    let mut g = closed(80, true);
    g.exec(&format!(r#"local env=setmetatable({{HarvestChecklist={{}}}},{{__index=_G}})
        REVERSE=setfenv(function()
        {}
        end,env)().BuildReverse({{quest={{[9]="a\tb\tc\td\te\tf\titem,2770,4"}},flight={{}},encounter={{}},roll={{}},instance={{}}}})"#,addon("Harvest_Checklist/Claims.lua")));
    g.fixture("compendium/open");
    g.fixture("compendium/direct");
    for (case, n) in [("priority", 50), ("find_cold", 50), ("find_warm", 0)] {
        let mut g = closed(n, false);
        g.fixture("compendium/open");
        g.fixture(&format!("compendium/{case}"));
    }
    bookmap().fixture("compendium/ownership");
    bookmap().fixture("compendium/live");
}
#[test]
fn map_look() {
    let mut saved = String::new();
    for n in [0, 0, 1, 1] {
        let mut g = closed(n, false);
        g.fixture("literal");
        g.set("RELOADED", &json!(!saved.is_empty()));
        g.exec(&saved);
        g.fixture("compendium/map_session");
        g.exec("LIMIT_PANEL=400");
        g.exec(include_str!("watch.lua"));
        saved = g
            .eval("return 'HarvestChecklistDB='..SAVE_LITERAL(HarvestChecklistDB)")
            .as_str()
            .unwrap()
            .into();
    }
}
#[test]
fn npc_identity() {
    pack_world(71309).fixture("compendium/npc_identity")
}
#[test]
fn claim_zones() {
    let mut g = pack_world(71309);
    g.exec("STAGE=0");
    g.fixture("compendium/zone_setup");
    g.projection();
    g.exec("reindex('CompendiumEGLink')");
    for f in ["zone_start", "beta_reports", "retry", "retry_identity"] {
        g.fixture(&format!("compendium/{f}"))
    }
    g.exec("for i=1,3 do STAGE,PUBLISHED,Q=i,0,{} timer() end");
    for f in ["resolved", "zone_geometry", "reopen", "zone_end"] {
        g.fixture(&format!("compendium/{f}"))
    }
}
