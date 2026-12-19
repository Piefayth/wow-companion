use super::maps::bookmap;
use super::*;

fn fused() -> Game {
    let mut g = Game::new();
    g.fixture("spatial");
    g.files("Harvest_Checklist", "Game Grid Places");
    g.exec(include_str!("sources.lua"));
    g.files("Harvest_Checklist", "Fused");
    g
}
#[test]
fn maps() {
    let mut g = Game::new();
    g.exec("WC={Kept=function() return {} end} HarvestChecklist={BookStore={},BookFormat={}}");
    g.files("Harvest_Checklist", "BookLayers");
    g.exec(include_str!("ramp.lua"));
    for case in ["floor", "guard", "frontier"] {
        fused().fixture(&format!("compendium/offline/{case}"))
    }
    for case in ["pins", "siblings", "refresh", "framing"] {
        bookmap().fixture(&format!("compendium/offline/{case}"))
    }
    let mut g = bookmap();
    g.exec(include_str!("mapview.lua"));
    g.files("WowCompanion", "MapView");
    g.exec(include_str!("paced.lua"));
    let mut g = super::super::planted();
    g.fixture("spatial");
    g.exec("RAW=ENTRY('',0,0)");
    g.exec(include_str!("panel.lua"));
}

#[test]
fn map_overlays() {
    let mut g = Game::new();
    g.exec(include_str!("overlays.lua"));
    g.files("Harvest_Checklist", "Game");
    g.files("WowCompanion_Compendium", "MapOverlays MapArt");
    g.exec("draw(1411,2169,11) draw(1429,2153,12) draw(1420,2126,17)");
}
