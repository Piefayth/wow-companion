//! Whole-map UI assignment conversions for Harvest walked paths, ported from `tools/nav/walkedpath.py`.
use anyhow::Result;
use std::collections::HashMap;

use crate::gamedata;

/// Single whole-map assignments keyed by UiMapID: `(map_id, [Region_0..Region_5])`.
pub fn regions(build: &str) -> Result<HashMap<i32, (i32, [f64; 6])>> {
    let tbl = gamedata::load_table(build, "UiMapAssignment")?;
    let ui_c = tbl.col("UiMapID")?;
    let map_c = tbl.col("MapID")?;
    let umin0 = tbl.col("UiMin_0")?;
    let umin1 = tbl.col("UiMin_1")?;
    let umax0 = tbl.col("UiMax_0")?;
    let umax1 = tbl.col("UiMax_1")?;
    let r_cols = [
        tbl.col("Region_0")?,
        tbl.col("Region_1")?,
        tbl.col("Region_2")?,
        tbl.col("Region_3")?,
        tbl.col("Region_4")?,
        tbl.col("Region_5")?,
    ];

    let mut grouped: HashMap<i32, Vec<usize>> = HashMap::new();
    for (idx, row) in tbl.rows.iter().enumerate() {
        let ui: i32 = tbl.get(row, ui_c).parse()?;
        grouped.entry(ui).or_default().push(idx);
    }

    let mut out = HashMap::new();
    for (ui, indices) in grouped {
        if indices.len() != 1 {
            continue;
        }
        let row = &tbl.rows[indices[0]];
        let whole = tbl.get(row, umin0).parse::<f64>()? == 0.0
            && tbl.get(row, umin1).parse::<f64>()? == 0.0
            && tbl.get(row, umax0).parse::<f64>()? == 1.0
            && tbl.get(row, umax1).parse::<f64>()? == 1.0;
        if whole {
            let map_id: i32 = tbl.get(row, map_c).parse()?;
            let mut reg = [0.0f64; 6];
            for k in 0..6 {
                reg[k] = tbl.get(row, r_cols[k]).parse()?;
            }
            out.insert(ui, (map_id, reg));
        }
    }
    Ok(out)
}

pub fn ground(
    maps: &HashMap<i32, (i32, [f64; 6])>,
    ui_map: i32,
    x_thousandths: f64,
    y_thousandths: f64,
    z: Option<f64>,
) -> Option<(i32, f64, f64, Option<f64>, f64)> {
    let &(c, r) = maps.get(&ui_map)?;
    let wide = r[4] - r[1];
    let tall = r[3] - r[0];
    let wx = r[3] - y_thousandths / 1000.0 * tall;
    let wy = r[4] - x_thousandths / 1000.0 * wide;
    let err = wide.max(tall) / 2000.0 * 1.5;
    Some((c, wx, wy, z, err))
}
