use super::*;
pub(super) fn bookmap() -> PooledGame {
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
#[test]
fn map_overlays() {
    use std::{
        collections::{BTreeMap, HashMap},
        fmt::Write,
    };
    let file = addon("WowCompanion_Compendium/MapOverlays.lua");
    let build = file
        .lines()
        .find_map(|line| line.strip_prefix("build = \"")?.strip_suffix("\","))
        .unwrap();
    let rows = |table: &str, fields: &str| {
        let t = wc_nav::gamedata::load_table(build, table).unwrap();
        let columns: Vec<_> = fields
            .split_whitespace()
            .map(|c| t.col(c).unwrap())
            .collect();
        t.rows
            .iter()
            .map(|r| {
                columns
                    .iter()
                    .map(|&c| t.get(r, c).parse::<i64>().unwrap())
                    .collect::<Vec<_>>()
            })
            .collect::<Vec<_>>()
    };
    let mut arts = BTreeMap::new();
    let mut zones = HashMap::new();
    for r in rows("UiMapXMapArt", "UiMapID UiMapArtID") {
        arts.insert(r[1], vec![]);
        zones.insert(r[0], r[1]);
    }
    let styles: HashMap<_, _> = rows("UiMapArt", "ID UiMapArtStyleID")
        .iter()
        .map(|r| (r[0], r[1]))
        .collect();
    let sizes: HashMap<_, _> = rows(
        "UiMapArtStyleLayer",
        "UiMapArtStyleID LayerIndex TileWidth TileHeight",
    )
    .iter()
    .filter(|r| r[1] == 0)
    .map(|r| (r[0], (r[2], r[3])))
    .collect();
    let mut tiles = HashMap::new();
    for r in rows(
        "WorldMapOverlayTile",
        "WorldMapOverlayID LayerIndex RowIndex ColIndex FileDataID",
    ) {
        assert_eq!(r[1], 0);
        assert!(
            tiles
                .entry(r[0])
                .or_insert_with(BTreeMap::new)
                .insert((r[2], r[3]), r[4])
                .is_none()
        );
    }
    let mut overlays = rows(
        "WorldMapOverlay",
        "ID UiMapArtID PlayerConditionID Flags TextureWidth TextureHeight OffsetX OffsetY",
    );
    overlays.sort_by_key(|r| r[0]);
    for row in overlays {
        let &[id, art, condition, flags, w, h, x, y] = row.as_slice() else {
            unreachable!()
        };
        let Some(list) = arts.get_mut(&art) else {
            continue;
        };
        assert_eq!((condition, flags & !4), (0, 0));
        let Some(grid) = tiles.remove(&id) else {
            continue;
        };
        let (tw, th) = sizes[&styles[&art]];
        let mut values = vec![w, h, x, y];
        for j in 0..(h + th - 1) / th {
            for i in 0..(w + tw - 1) / tw {
                values.push(grid[&(j, i)])
            }
        }
        assert_eq!(values.len(), grid.len() + 4);
        list.push(values);
    }
    for (map, count) in [(1411, 11), (1429, 12), (1420, 17)] {
        assert_eq!(arts[&zones[&map]].len(), count)
    }
    let mut expected = format!(
        r#"-- Generated by tools/make_map_overlays.py from the game client's WorldMapOverlay and WorldMapOverlayTile
-- (build {build}); never edited by hand. By map art (C_Map.GetMapArtID), its overlays: {{ width, height,
-- x, y (art pixels), then its tiles' files row by row }}, all of them, explored or not (MapArt.lua).
WowCompanionCompendium = WowCompanionCompendium or {{}}
WowCompanionCompendium.MapOverlays = {{
build = "{build}",
"#
    );
    for (art, overlays) in arts {
        if overlays.is_empty() {
            continue;
        }
        writeln!(expected, "[{art}] = {{").unwrap();
        for row in overlays {
            writeln!(
                expected,
                "{{{}}},",
                row.iter().map(i64::to_string).collect::<Vec<_>>().join(",")
            )
            .unwrap()
        }
        expected.push_str("},\n")
    }
    expected.push_str("}\n");
    assert!(file == expected, "regenerate MapOverlays.lua");
}
