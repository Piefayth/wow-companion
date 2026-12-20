//! The map layers, inventory and art exercised by WoWSim sessions.
use super::Result;
use crate::installation::{art, companion, table};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    path::{Path, PathBuf},
    process::Command,
};

pub(super) const TEXTURES: &[u32] = &[
    130718, 130841, 130862, 130863, 130871, 130924, 131072, 132161, 132164, 132261, 132268, 132794,
    132882, 132903, 133134, 133471, 133473, 133604, 133628, 133633, 133639, 133741, 133743, 133753,
    133784, 133785, 133787, 133849, 133971, 134109, 134207, 134248, 134252, 134256, 134269, 134327,
    134355, 134357, 134366, 134376, 134400, 134414, 134441, 134578, 134582, 134812, 134834, 134842,
    134856, 134909, 134939,
    135215, 135966, 136041, 136078, 136096, 136240, 136241, 136243, 136244, 136245, 136246, 136247,
    136248, 136249, 136430, 136431, 136467, 136810, 137008, 137056, 237381, 237617, 237618, 237620,
    312922, 374155, 423809, 423811, 423813, 1319037, 2056011, 8093548, 8093549, 8093550, 8093586,
    8093679, 8093771, 8093873, 8093939, 8093940, 8093941, 8093942, 8093943, 8093956, 8093957,
    8093958, 8093960, 8093961, 8093962, 8093963, 8093964, 8093965, 8093966, 8093967,
];

pub(super) const PATHS: &[&str] = &[
    r"Interface\Tooltips\UI-Tooltip-Background",
    r"Interface\DialogFrame\UI-DialogBox-Background-Dark",
    r"Interface\DialogFrame\UI-DialogBox-Border",
    r"Interface\MoneyFrame\UI-GoldIcon",
    r"Interface\MoneyFrame\UI-SilverIcon",
    r"Interface\MoneyFrame\UI-CopperIcon",
    r"Interface\Icons\UI_Chat",
    r"Interface\Icons\INV_Misc_QuestionMark",
    r"Interface\Icons\Ability_DualWield",
    r"Interface\Buttons\CheckButtonHilight",
    r"Interface\Common\spacer",
    r"Interface\Minimap\MinimapArrow",
    r"Interface\Minimap\UI-Minimap-Background",
    r"Interface\Minimap\MiniMap-TrackingBorder",
];

pub(super) const ATLASES: &str = "
        ammunition auctioneer auctionhouse-icon-clock auctionhouse-nav-button
        auctionhouse-nav-button-tertiary-filterline auctionhouse-ui-loadingspinner background banker
        battlemaster chatballon checkbox-minimal checkmark-minimal checkmark-minimal-disabled circlemask class
        common-dropdown-c-button common-dropdown-c-button-open common-icon-backarrow common-icon-checkmark
        common-icon-forwardarrow common-icon-redx common-search-clearbutton common-search-magnifyingglass
        communities-icon-notification crosshair_buy_32 crosshair_repairnpc_32 crosshair_trainer_32 flightmaster
        focus food gamepad-ps-buttoncircle-normal gamepad-ps-buttoncrox-normal gamepad-ps-buttonsquare-normal
        gamepad-ps-buttontriangle-normal gamepad-ps-dpadleftright-normal gamepad-ps-dpadup-normal
        gamepad-ps-dpadupdown-normal gamepad-ps-triggerl1-normal gamepad-ps-triggerl2-normal
        gamepad-ps-triggerr1-normal gamepad-ps-triggerr2-normal gear housefinder_neighborhood-friends-icon
        innkeeper mailbox map-filter-button map-filter-button-down minimal-scrollbar-track-bottom
        minimal-scrollbar-track-top none object poi-town profession professions_tracking_herb
        professions_tracking_ore questnormal questsharing-padlock questturnin raidframe-icon-rez reagents repair
        stablemaster talents-node-circle-gray talents-node-circle-yellow target ui-dialogbox-background-dark
        ui-diamonddialogbox-border ui-frame-innerbotleftcorner ui-frame-innerbotright ui-frame-innertopleft
        ui-frame-innertopright ui-hud-actionbar-pagedownarrow-up ui-hud-actionbar-pageuparrow-up
        ui-hud-calendar-14-up ui-hud-minimap-tracking-up ui-lfg-declinemark ui-lfg-pendingmark ui-lfg-readymark
        ui-questtracker-secondary-objective-header ui-scrollbar-endcap-bottom ui-scrollbar-endcap-top
        uiframe-activetab-left uiframe-activetab-right uiframe-tab-left uiframe-tab-right
        uitools-icon-chevron-right uitools-icon-close vignettekill vignetteloot voicechat-icon-mic
        waypoint-mappin-tracked waypoint-mappin-untracked
";

fn items_path(args: &[&str]) -> Result<PathBuf> {
    let output = Command::new(companion()?)
        .arg("items")
        .args(args)
        .output()?;
    if !output.status.success() {
        return Err(String::from_utf8_lossy(&output.stderr).into_owned().into());
    }
    Ok(String::from_utf8(output.stdout)?.trim().into())
}

pub(super) fn census() -> Result<PathBuf> {
    items_path(&["snapshot"])
}

pub(super) fn items(path: &Path, version: &str, ids: &mut BTreeSet<u32>) -> Result<Vec<Value>> {
    let snapshot: Value = serde_json::from_slice(&crate::record::read(path)?)?;
    if snapshot["build"] != version {
        return Err(format!(
            "item census build {} differs from {version}",
            snapshot["build"]
        )
        .into());
    }
    let mut out = vec![];
    for id in [
        2318, 4234, 8170, 14047, 13452, 13468, 13444, 13446, 10620, 12363, 12811, 15417, 13510,
        14344, 11815, 8345, 4304, 8368, 8146, 8343, 8172, 13463, 13467, 8925, 13511, 13512,
    ] {
        let row = &snapshot["items"][id.to_string()];
        let (class, subclass) = (row[12].as_u64(), row[13].as_u64());
        let (cls, sub) = match (class, subclass) {
            (Some(0), Some(i @ 1..=3)) => {
                ("Consumable", ["Potion", "Elixir", "Flask"][i as usize - 1])
            }
            (Some(4), Some(0)) => ("Armor", "Miscellaneous"),
            (Some(4), Some(2)) => ("Armor", "Leather"),
            (Some(7), Some(i)) => (
                "Trade Goods",
                match i {
                    5 => "Cloth",
                    6 => "Leather",
                    7 => "Metal & Stone",
                    9 => "Herb",
                    11 => "Other",
                    12 => "Enchanting",
                    _ => return Err(format!("unknown trade goods subclass {i}").into()),
                },
            ),
            _ => return Err(format!("missing or unknown item {id}").into()),
        };
        ids.insert(row[14].as_u64().ok_or("missing item icon")?.try_into()?);
        out.push(json!({"id":id,"name":row[1],"quality":row[2],"ilvl":row[3],"req":row[4],
            "vendor":row[6],"stack":row[8],"classID":class,"subclassID":subclass,"cls":cls,"sub":sub,"icon":row[14]}));
    }
    Ok(out)
}

#[derive(serde::Deserialize)]
#[allow(non_snake_case)]
struct Art {
    ID: u64,
    UiMapArtStyleID: u32,
}

#[derive(serde::Deserialize, serde::Serialize)]
#[serde(rename_all(serialize = "camelCase", deserialize = "PascalCase"))]
struct Layer {
    #[serde(rename(deserialize = "UiMapArtStyleID"), skip_serializing)]
    style: u32,
    layer_index: usize,
    layer_width: u32,
    layer_height: u32,
    tile_width: u32,
    tile_height: u32,
    min_scale: f64,
    max_scale: f64,
}

#[derive(serde::Deserialize)]
#[allow(non_snake_case)]
struct Tile {
    UiMapArtID: u64,
    LayerIndex: usize,
    RowIndex: u32,
    ColIndex: u32,
    FileDataID: u32,
}

pub(super) fn tables(dir: &Path, version: &str) -> Result<Vec<PathBuf>> {
    let mut paths = vec![];
    for name in [
        "UiMap",
        "UiMapAssignment",
        "UiMapArt",
        "UiMapArtStyleLayer",
        "UiMapArtTile",
        "UiMapXMapArt",
    ] {
        let path = dir.join(format!("{name}.csv"));
        if !crate::record::is_file(&path) {
            items_path(&["table-path", name, "--build", version])?;
        }
        paths.push(path);
    }
    Ok(paths)
}

pub(super) fn maps(dir: &Path, ids: &mut BTreeSet<u32>) -> Result<Value> {
    let assignments = art(dir)?;
    let mut styles = BTreeMap::new();
    for r in table::<Art>(dir, "UiMapArt")? {
        let a = r?;
        styles.insert(a.ID, a.UiMapArtStyleID);
    }
    let layers = table::<Layer>(dir, "UiMapArtStyleLayer")?.collect::<csv::Result<Vec<_>>>()?;
    let mut tiles = BTreeMap::new();
    for r in table::<Tile>(dir, "UiMapArtTile")? {
        let t = r?;
        tiles
            .entry((t.UiMapArtID, t.LayerIndex))
            .or_insert_with(BTreeMap::new)
            .insert((t.RowIndex, t.ColIndex), t.FileDataID);
    }
    let mut out = json!({});
    for map in [1454, 1451] {
        let id = *assignments.get(&map).ok_or("missing map art")?;
        let style = styles.get(&id).ok_or("missing map style")?;
        let mut selected: Vec<_> = layers.iter().filter(|l| l.style == *style).collect();
        if selected.is_empty() {
            return Err(format!("no art layers for map {map}").into());
        }
        selected.sort_by_key(|l| l.layer_index);
        let mut images = json!({});
        for layer in &selected {
            let files: Vec<_> = tiles
                .get(&(id, layer.layer_index))
                .ok_or("missing map tiles")?
                .values()
                .copied()
                .collect();
            ids.extend(&files);
            images[(layer.layer_index + 1).to_string()] = json!(files);
        }
        out[map.to_string()] = json!({"art_id":id,"layers":selected,"tiles":images});
    }
    Ok(out)
}
