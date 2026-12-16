//! Saved joint field lap & slope trace reader and archiver, ported from `tools/nav/fieldlap.py`.
use anyhow::{Context, Result, bail, ensure};
use mlua::Table;
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use crate::bake::{BakeContext, Quads};
use crate::geometry::TILE;
use crate::{env, places};

pub const FIELDS: &[&str] = &[
    "seconds",
    "leg",
    "continent",
    "north",
    "west",
    "height",
    "facing",
    "speed",
    "companion_state",
    "companion_angle",
    "polestar_state",
    "polestar_angle",
    "max_frame_seconds",
];

pub const SLOPE_FIELDS: &[&str] = &[
    "seconds",
    "leg",
    "continent",
    "north",
    "west",
    "raw_unit_z",
    "facing",
    "speed",
    "companion_state",
    "companion_angle",
    "polestar_state",
    "polestar_angle",
    "max_frame_seconds",
    "falling",
    "swimming",
    "mounted",
    "flying",
    "companion_floor_candidates",
    "terrain_degrees",
    "grade_along_motion_degrees",
];

#[derive(Clone, Debug)]
pub struct TraceData {
    pub schema: i64,
    pub result: String,
    pub rows: Vec<String>,
    pub events: Vec<String>,
}

fn remainder_2pi(x: f64) -> f64 {
    let two_pi = 2.0 * std::f64::consts::PI;
    let q = (x / two_pi).round_ties_even();
    x - q * two_pi
}

fn median(mut v: Vec<f64>) -> f64 {
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    if n % 2 == 1 {
        v[n / 2]
    } else {
        (v[n / 2 - 1] + v[n / 2]) / 2.0
    }
}

pub fn report(data: &TraceData) -> Result<(Vec<Vec<String>>, Vec<String>)> {
    ensure!(data.schema == 1, "not a schema-1 field trace");
    let mut rows = Vec::with_capacity(data.rows.len());
    for line in &data.rows {
        let r: Vec<String> = line.split('|').map(str::to_string).collect();
        ensure!(r.len() == FIELDS.len(), "incomplete sample");
        rows.push(r);
    }
    let events: Vec<(&str, i32, &str)> = data
        .events
        .iter()
        .filter_map(|line| {
            let mut it = line.splitn(3, '|');
            Some((it.next()?, it.next()?.parse().ok()?, it.next()?))
        })
        .collect();

    let mut out = vec![format!(
        "{}; {} common-pose samples. Frame gaps include both add-ons and the client.",
        data.result,
        rows.len()
    )];
    for i in 1..=4i32 {
        let leg: Vec<&Vec<String>> = rows
            .iter()
            .filter(|r| r[1].parse::<i32>().ok() == Some(i))
            .collect();
        let starts: Vec<f64> = events
            .iter()
            .filter(|&&(_, k, s)| k == i && s.starts_with("aim "))
            .filter_map(|&(t, _, _)| t.parse().ok())
            .collect();
        if starts.is_empty() {
            continue;
        }
        let finish: Option<f64> = events
            .iter()
            .filter(|&&(_, k, s)| k == i && s.starts_with("confirmed beside "))
            .filter_map(|&(t, _, _)| t.parse().ok())
            .next();
        let lead = if i <= 2 { "Companion" } else { "Polestar" };
        let fin_s = match finish {
            Some(f) => format!("confirmed at {:.2}s", f - starts[0]),
            None => "not confirmed".to_string(),
        };
        out.push(format!("Leg {i} ({lead} lead), {fin_s}"));
        if leg.is_empty() {
            out.push("  no paired observations".to_string());
            continue;
        }
        for (label, j, usable) in [("Companion", 9usize, "route"), ("Polestar", 11usize, "travel")] {
            let seen: Vec<f64> = leg
                .iter()
                .filter(|r| r[j] != "-" && r[j - 1] == usable)
                .filter_map(|r| r[0].parse::<f64>().ok().map(|t| t - starts[0]))
                .collect();
            let mut states: BTreeMap<&str, usize> = BTreeMap::new();
            for r in &leg {
                *states.entry(r[j - 1].as_str()).or_insert(0) += 1;
            }
            let first_s = seen
                .first()
                .map(|v| format!("{v:.2}s"))
                .unwrap_or_else(|| "not observed".to_string());
            let hidden = leg.iter().filter(|r| r[j] == "-").count();
            let states_s: Vec<String> = states
                .iter()
                .map(|(k, v)| format!("'{k}': {v}"))
                .collect();
            out.push(format!(
                "  {label}: first routed needle {first_s}; no visible needle {hidden}/{} samples; states {{{}}}",
                leg.len(),
                states_s.join(", ")
            ));
        }
        let diffs: Vec<f64> = leg
            .iter()
            .filter(|r| r[9] != "-" && r[11] != "-" && r[8] == "route" && r[10] == "travel")
            .filter_map(|r| {
                let a: f64 = r[9].parse().ok()?;
                let b: f64 = r[11].parse().ok()?;
                Some(remainder_2pi(a - b).to_degrees().abs())
            })
            .collect();
        let worst_ms = leg
            .iter()
            .filter_map(|r| r.last()?.parse::<f64>().ok())
            .fold(0.0f64, f64::max)
            * 1000.0;
        let diff_s = if !diffs.is_empty() {
            let mx = diffs.iter().copied().fold(0.0f64, f64::max);
            format!(
                "  Paired routed angles: n={}, median {:.1} deg, max {:.1} deg",
                diffs.len(),
                median(diffs),
                mx
            )
        } else {
            "  No paired routed angles".to_string()
        };
        out.push(format!("{diff_s}; worst observed frame {worst_ms:.1} ms."));
    }
    Ok((rows, out))
}

/// Client terrain gradient `(dz/dn, dz/dw)` at world `(n, w)` on tile quads.
pub fn terrain_gradient(n: f64, w: f64, quads: &Quads) -> Option<(f64, f64)> {
    let size = TILE;
    let cell = size / 128.0;
    let u = n.rem_euclid(size) / cell;
    let v = w.rem_euclid(size) / cell;
    let i = (u as usize).min(127);
    let j = (v as usize).min(127);
    if !quads.there[i][j] {
        return None;
    }
    let a = u - i as f64;
    let b = v - j as f64;
    let z0 = quads.outer[i][j] as f64;
    let zn = quads.outer[i + 1][j] as f64;
    let zw = quads.outer[i][j + 1] as f64;
    let z11 = quads.outer[i + 1][j + 1] as f64;
    let mid = quads.inner[i][j] as f64;
    let (g, h) = if b <= a.min(1.0 - a) {
        (zn - z0, 2.0 * mid - z0 - zn)
    } else if a <= b.min(1.0 - b) {
        (2.0 * mid - z0 - zw, zw - z0)
    } else if a >= b.max(1.0 - b) {
        (zn + z11 - 2.0 * mid, z11 - zn)
    } else {
        (z11 - zw, zw + z11 - 2.0 * mid)
    };
    Some((g / cell, h / cell))
}

pub fn slope_report<F>(
    data: &TraceData,
    mut gradient: F,
) -> Result<(Vec<(Vec<String>, Option<f64>, Option<f64>)>, Vec<String>)>
where
    F: FnMut(f64, f64) -> Option<(f64, f64)>,
{
    if data.schema != 2 {
        bail!("unrecognized slope trace");
    }
    let mut rows = Vec::with_capacity(data.rows.len());
    let mut prev: Option<(String, Option<(f64, f64, f64)>)> = None;
    for line in &data.rows {
        let r: Vec<String> = line.split('|').map(str::to_string).collect();
        ensure!(r.len() == SLOPE_FIELDS.len() - 2, "incomplete slope sample");
        let point = if r[2] == "-" || r[3] == "-" || r[4] == "-" {
            None
        } else {
            Some((r[2].parse::<f64>()?, r[3].parse::<f64>()?, r[4].parse::<f64>()?))
        };
        let mut angle = None;
        let mut grade = None;
        if let Some((c, n, w)) = point {
            if c == 1.0 {
                if let Some((gn, gw)) = gradient(n, w) {
                    angle = Some(gn.hypot(gw).atan().to_degrees());
                    if let Some((ref pl, Some((pc, pn, pw)))) = prev {
                        if *pl == r[1] && pc == c {
                            let dn = n - pn;
                            let dw = w - pw;
                            if dn != 0.0 || dw != 0.0 {
                                grade = Some(((dn * gn + dw * gw) / dn.hypot(dw)).atan().to_degrees());
                            }
                        }
                    }
                }
            }
        }
        prev = Some((r[1].clone(), point));
        rows.push((r, angle, grade));
    }

    let mut out = vec![format!(
        "{}; {} paired poses. Terrain beneath a pose is not measured body height.",
        data.result,
        rows.len()
    )];
    let ev: Vec<Vec<&str>> = data
        .events
        .iter()
        .map(|e| e.split('|').collect())
        .collect();
    for (i, name) in [
        ("1", "walk up"),
        ("3", "walk down"),
        ("5", "jump up"),
        ("7", "walk across"),
    ] {
        let leg: Vec<_> = rows.iter().filter(|(r, _, _)| r[1] == i).collect();
        if leg.is_empty() {
            continue;
        }
        let result = ev
            .iter()
            .find(|e| e.len() >= 3 && e[1] == i && (e[2] == "at endpoint" || e[2] == "player ended short"))
            .map(|e| e[2])
            .unwrap_or("incomplete");
        let falling = leg.iter().filter(|(r, _, _)| r[13] == "1").count();
        let over50 = leg
            .iter()
            .filter(|(_, a, _)| a.is_some_and(|v| v > 50.0))
            .count();
        out.push(format!(
            "{name}: {result}; falling flag present {falling}/{} samples; over 50 degrees underneath {over50}. Inspect the trajectory; an endpoint or a short attempt is not a passability verdict.",
            leg.len()
        ));
    }
    Ok((rows, out))
}

fn csv_cell(s: &str) -> String {
    if s.contains([',', '"', '\n', '\r']) {
        format!("\"{}\"", s.replace('"', "\"\""))
    } else {
        s.to_string()
    }
}

fn write_csv(path: &Path, header: &[&str], rows: &[Vec<String>]) -> Result<()> {
    let mut out = String::new();
    out.push_str(&header.iter().map(|s| csv_cell(s)).collect::<Vec<_>>().join(","));
    out.push('\n');
    for r in rows {
        out.push_str(&r.iter().map(|s| csv_cell(s)).collect::<Vec<_>>().join(","));
        out.push('\n');
    }
    std::fs::write(path, out.as_bytes())?;
    Ok(())
}

fn read_trace(t: &Table) -> Result<(TraceData, String, String)> {
    let schema: i64 = t.get("schema")?;
    let result: String = t.get("result")?;
    let at: mlua::Value = t.get("at")?;
    let at_str = match at {
        mlua::Value::Integer(n) => n.to_string(),
        mlua::Value::Number(n) => format!("{}", n as i64),
        mlua::Value::String(s) => s.to_str()?.to_string(),
        _ => "0".to_string(),
    };
    let client: mlua::Value = t.get("client")?;
    let client_str = match client {
        mlua::Value::Integer(n) => n.to_string(),
        mlua::Value::Number(n) => format!("{}", n as i64),
        mlua::Value::String(s) => s.to_str()?.to_string(),
        _ => String::new(),
    };
    let rows_t: Table = t.get("rows")?;
    let mut rows = Vec::new();
    for i in 1..=rows_t.raw_len() {
        rows.push(rows_t.get::<String>(i)?);
    }
    let events_t: Table = t.get("events")?;
    let mut events = Vec::new();
    for i in 1..=events_t.raw_len() {
        events.push(events_t.get::<String>(i)?);
    }
    Ok((
        TraceData {
            schema,
            result,
            rows,
            events,
        },
        at_str,
        client_str,
    ))
}

pub fn archive(checkout: &Path, save: Option<PathBuf>, out_dir: Option<PathBuf>, slope: bool) -> Result<PathBuf> {
    let save_path = match save {
        Some(p) => p,
        None => {
            let client = env::need_client_dir()?;
            let mut found = Vec::new();
            let account = client.join("WTF").join("Account");
            if account.is_dir() {
                for acc in std::fs::read_dir(&account)? {
                    let acc = acc?.path();
                    if !acc.is_dir() {
                        continue;
                    }
                    for realm in std::fs::read_dir(&acc)? {
                        let realm = realm?.path();
                        if !realm.is_dir() {
                            continue;
                        }
                        for ch in std::fs::read_dir(&realm)? {
                            let p = ch?.path().join("SavedVariables").join("WowCompanion_Preferences.lua");
                            if p.is_file() {
                                found.push(p);
                            }
                        }
                    }
                }
            }
            found
                .into_iter()
                .max_by_key(|p| p.metadata().and_then(|m| m.modified()).ok())
                .context("No saved field lap yet. Reload or log out after the walk.")?
        }
    };
    let raw = std::fs::read(&save_path)?;
    let text = String::from_utf8_lossy(&raw);
    let clean = text.strip_prefix('\u{feff}').unwrap_or(&text);
    let lua = places::lua_runtime()?;
    lua.load(clean).exec()?;
    let key = if slope { "WCSlopeLog" } else { "WCLapLog" };
    let val: mlua::Value = lua.globals().get(key)?;
    let tbl = match val {
        mlua::Value::Table(t) => {
            if slope {
                t.get::<Table>(t.raw_len())?
            } else {
                t
            }
        }
        _ => bail!("No saved run in this file."),
    };
    let (data, at_str, client_str) = read_trace(&tbl)?;
    let (fields, rows, summary): (&[&str], Vec<Vec<String>>, Vec<String>) = if slope {
        let ctx = BakeContext::open(checkout)?;
        let build_leaf = ctx.storage.version.rsplit('.').next().unwrap_or("");
        ensure!(build_leaf == client_str, "Terrain build differs from the field run.");
        let (srows, summary) = slope_report(&data, |n, w| {
            let tx = 31 - (w / TILE).floor() as i32;
            let ty = 31 - (n / TILE).floor() as i32;
            let tile = ctx.tile(1, tx, ty).ok().flatten()?;
            terrain_gradient(n, w, &tile.quads)
        })?;
        let flat = srows
            .into_iter()
            .map(|(mut r, ang, gr)| {
                r.push(ang.map(|v| v.to_string()).unwrap_or_default());
                r.push(gr.map(|v| v.to_string()).unwrap_or_default());
                r
            })
            .collect();
        (SLOPE_FIELDS, flat, summary)
    } else {
        let (r, s) = report(&data)?;
        (FIELDS, r, s)
    };

    let digest = Sha256::digest(&raw);
    let mut hex12 = String::with_capacity(12);
    for b in &digest[..6] {
        use std::fmt::Write;
        let _ = write!(hex12, "{b:02x}");
    }
    let out_base = match out_dir {
        Some(d) => d,
        None => env::home_dir().join("fieldlaps"),
    };
    let dest = out_base.join(format!("{key}-{at_str}-{hex12}"));
    std::fs::create_dir_all(&dest)?;
    std::fs::write(dest.join("raw.lua"), &raw)?;
    write_csv(&dest.join("poses.csv"), fields, &rows)?;
    let mut sum_txt = summary.join("\n");
    if !data.events.is_empty() {
        sum_txt.push('\n');
        sum_txt.push_str(&data.events.join("\n"));
    }
    sum_txt.push('\n');
    std::fs::write(dest.join("summary.txt"), sum_txt.as_bytes())?;
    for line in &summary {
        println!("{line}");
    }
    println!("Evidence: {}", dest.display());
    Ok(dest)
}
