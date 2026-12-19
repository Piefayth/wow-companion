//! `wc-nav`: CLI for the walking-map pipeline (`wc_nav`), from CASC geometry through baked addon packs.
use anyhow::{Context, Result, bail, ensure};
use clap::{Parser, Subcommand};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::time::Instant;

use wc_nav::{bake, cost, env, fieldlap, mesh, pack, passages, places, travel, walkedpath};

#[derive(Parser)]
#[command(name = "wc-nav", about = "WoW Companion walking-map pipeline (CASC, Recast bake, join, pack)")]
struct Cli {
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Read one FileDataID from local CASC storage.
    Casc {
        fdid: u32,
        out: Option<PathBuf>,
    },
    /// Bake one map (or specific tx ty tiles) with vendored Recast.
    Bake {
        map_id: u32,
        coords: Vec<i32>,
        #[arg(long)]
        force: bool,
        #[arg(long)]
        jobs: Option<usize>,
    },
    /// Join baked ADTs of a map and print counts.
    Join {
        map_id: u32,
    },
    /// Join and pack a map's walking addons (`addon/WowCompanion_Walk<map>*`).
    Pack {
        map_id: u32,
        #[arg(long)]
        measure: bool,
        /// Write addons to an alternate output directory instead of `<checkout>/addon`.
        #[arg(long)]
        out_dir: Option<PathBuf>,
    },
    /// What a map's walking-map addons hold: folders, bytes, ADTs, polygons, packed drops, detail bytes.
    Held {
        map_id: u32,
        /// The addons' folder (defaults to `<checkout>/addon`).
        #[arg(long)]
        dir: Option<PathBuf>,
    },
    /// The polygons of a map's packed walking maps holding world point x y (x north, y west), each with its height.
    Floors {
        map_id: u32,
        #[arg(allow_negative_numbers = true)]
        x: f64,
        #[arg(allow_negative_numbers = true)]
        y: f64,
        /// The addons' folder (defaults to `<checkout>/addon`).
        #[arg(long)]
        dir: Option<PathBuf>,
    },
    /// What walks cost the game on the packed maps: parts loaded, pieces inflated, the longest step, the Lua heap.
    /// Walks are `ax ay az bx by bz` in sixes (the heights pick the floors), run in turn in one runtime (the first
    /// cold, the rest on what it read).
    Cost {
        map_id: u32,
        #[arg(allow_negative_numbers = true)]
        coords: Vec<f64>,
        /// The walking-map addons' folder (defaults to `<checkout>/addon`).
        #[arg(long)]
        dir: Option<PathBuf>,
    },
    /// Build `addon/WowCompanion_Travel/TravelData.lua` (and `LICENSE-DATA.txt`) from DB2 tables + EG Link.
    Travel {
        /// Write `TravelData.lua` and `LICENSE-DATA.txt` (omit to dry-run and verify against disk).
        #[arg(long)]
        write: bool,
        /// Override client build version (defaults to installed CASC build).
        #[arg(long)]
        build: Option<String>,
    },
    /// Check shipped passages and surveys with swept-body geometry tests.
    CheckPassages {
        /// Also certify every crossing against installed client CASC collision triangles.
        #[arg(long)]
        local_geometry: bool,
    },
    /// Print UiMapAssignment whole-map regions JSON (for Harvest walked-path conversion).
    WalkedpathRegions {
        /// Override client build version (defaults to installed CASC build).
        #[arg(long)]
        build: Option<String>,
    },
    /// Archive and summarize a saved field-lap or slope trace from `WowCompanion_Preferences.lua`.
    Fieldlap {
        save: Option<PathBuf>,
        #[arg(long)]
        out: Option<PathBuf>,
        #[arg(long)]
        slope: bool,
    },
}

fn parse_coords(coords: &[i32]) -> Result<Option<Vec<(i32, i32)>>> {
    if coords.is_empty() {
        return Ok(None);
    }
    ensure!(coords.len() % 2 == 0, "expected pairs of tx ty coordinates");
    Ok(Some(
        coords.chunks_exact(2).map(|c| (c[0], c[1])).collect(),
    ))
}

fn main() -> Result<()> {
    env::set_below_normal_priority();
    let cli = Cli::parse();
    match cli.cmd {
        Cmd::Casc { fdid, out } => {
            let s = env::storage()?;
            let Some(data) = s.read(fdid)? else {
                bail!("not in the local storage");
            };
            if let Some(p) = out {
                std::fs::write(&p, &data).with_context(|| format!("write {}", p.display()))?;
            }
            let prefix = &data[..data.len().min(4)];
            println!("{} bytes, {:?}", data.len(), String::from_utf8_lossy(prefix));
        }
        Cmd::Bake {
            map_id,
            coords,
            force,
            jobs,
        } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let jobs = jobs.unwrap_or_else(env::allowed_cpus);
            ctx.bake_map(map_id, parse_coords(&coords)?, force, jobs)?;
        }
        Cmd::Join { map_id } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let dir = ctx.folder(map_id);
            let t0 = Instant::now();
            let _m = mesh::join_dir(&ctx, map_id, &dir, &seeds, true)?;
            println!("join finished in {:.2}s", t0.elapsed().as_secs_f64());
        }
        Cmd::Pack {
            map_id,
            measure,
            out_dir,
        } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let dir = ctx.folder(map_id);
            let t0 = Instant::now();
            let m = mesh::join_dir(&ctx, map_id, &dir, &seeds, true)?;
            let (tiles, head) = pack::pack(&root, &m, pack::MARKS, true, None)?;
            if measure {
                let l = pack::layout(map_id, &tiles, &head)?;
                let raw: usize = head.detail.values().map(|b| b.decode().map(|d| d.len())).sum::<Result<usize>>()?;
                let mb = |b: usize| b as f64 / (1024.0 * 1024.0);
                println!(
                    "map {map_id}: {} ADTs, {} parts, tiles {:.1} MB + detail {:.1} MB in the addons ({:.1} MB raw detail) ({:.2}s)",
                    tiles.len(),
                    l.parts.len(),
                    mb(l.tile_bytes),
                    mb(l.detail_bytes),
                    mb(raw),
                    t0.elapsed().as_secs_f64()
                );
            } else {
                let out = pack::sources(map_id, &tiles, &head)?;
                let dest = out_dir.unwrap_or_else(|| root.join("addon"));
                let (names, total) = pack::write_addons(map_id, &dest, &out)?;
                println!(
                    "{}: {} addons, {} ADTs, {} polygons, {} components, {:.1} MB ({:.1} KB an ADT) in {:.2}s",
                    names[0],
                    names.len(),
                    tiles.len(),
                    head.polygons,
                    head.components,
                    total as f64 / (1024.0 * 1024.0),
                    total as f64 / 1024.0 / tiles.len().max(1) as f64,
                    t0.elapsed().as_secs_f64()
                );
            }
        }
        Cmd::Held { map_id, dir } => {
            let root = env::checkout_root()?;
            let h = pack::held(map_id, &dir.unwrap_or_else(|| root.join("addon")))?;
            println!(
                "map {map_id}: {} addons, {:.1} MB, {} ADTs, {} polygons, {} drops packed ({} in their region, {} into another region, {} into another ADT), detail lines {:.1} MB",
                h.addons,
                h.bytes as f64 / (1024.0 * 1024.0),
                h.adts,
                h.polygons,
                h.drops.iter().sum::<usize>(),
                h.drops[0],
                h.drops[1],
                h.drops[2],
                h.detail_bytes as f64 / (1024.0 * 1024.0)
            );
        }
        Cmd::Floors { map_id, x, y, dir } => {
            let root = env::checkout_root()?;
            for (p, h) in pack::floors_at(map_id, &dir.unwrap_or_else(|| root.join("addon")), x, y)? {
                println!("polygon {p}: {h:.2} yd");
            }
        }
        Cmd::Cost { map_id, coords, dir } => {
            ensure!(!coords.is_empty() && coords.len() % 6 == 0, "expected walks as ax ay az bx by bz");
            let root = env::checkout_root()?;
            let addon = dir.unwrap_or_else(|| root.join("addon"));
            let (lua, ops) = cost::runtime(&addon)?;
            let slice = cost::slice_ms(&addon)?;
            for w in coords.chunks_exact(6) {
                let c = cost::walk(&lua, &ops, slice, map_id, (w[0], w[1], w[2]), (w[3], w[4], w[5]))?;
                println!(
                    "{} {} -> {} {}: {} ({} steps, worst {:.1} ms, all {:.0} ms); {} loads ({:.1} MB, {:.0} ms, worst {:.1} ms), {} inflates ({:.0} ms, worst {:.1} ms); Lua heap {:.1} MB",
                    w[0], w[1], w[3], w[4],
                    c.seconds.map_or_else(|| c.reason.clone().unwrap_or_default(), |s| format!("{s:.1} s")),
                    c.steps, c.worst_step_ms, c.total_ms,
                    c.loads, c.load_bytes as f64 / (1024.0 * 1024.0), c.load_ms, c.worst_load_ms,
                    c.inflates, c.inflate_ms, c.worst_inflate_ms, c.heap_mb
                );
                for (at, n) in c.past.iter().take(8) {
                    println!("  past twice the slice: {n} samples at {at}");
                }
            }
        }
        Cmd::Travel { write, build } => {
            let root = env::checkout_root()?;
            let build_str = match build {
                Some(b) => b,
                None => env::installed_build()?.version,
            };
            if write {
                let (d, nbytes) = travel::write(&root, &build_str)?;
                let nf: usize = d.flights.values().map(|v| v.len()).sum();
                let timed: usize = d
                    .flights
                    .values()
                    .flat_map(|v| v.values())
                    .filter(|f| f.seconds.is_some())
                    .count();
                println!(
                    "TravelData.lua ({nbytes} B): {} nodes, {nf} flights ({timed} with players' seconds), speed {:.2} yd/s, {} transports, {} lifts, {} entrances, {} POIs",
                    d.nodes.len(),
                    d.speed,
                    d.transports.len(),
                    d.lifts.len(),
                    d.entrances.len(),
                    d.pois.len()
                );
            } else {
                let d = travel::build(&build_str)?;
                let made = travel::render_lua(&d);
                let disk = std::fs::read_to_string(
                    root.join("addon")
                        .join("WowCompanion_Travel")
                        .join("TravelData.lua"),
                )?
                .replace("\r\n", "\n");
                if disk == made {
                    println!("TravelData.lua is byte-identical ({} bytes)", made.len());
                } else {
                    let a: Vec<&str> = disk.lines().collect();
                    let b: Vec<&str> = made.lines().collect();
                    let k = a
                        .iter()
                        .zip(b.iter())
                        .position(|(x, y)| x != y)
                        .unwrap_or(a.len().min(b.len()));
                    println!(
                        "TravelData line {}: disk={:?} made={:?} ({} vs {} lines)",
                        k + 1,
                        a.get(k),
                        b.get(k),
                        a.len(),
                        b.len()
                    );
                    bail!("TravelData.lua differs from generated output");
                }
            }
        }
        Cmd::CheckPassages { local_geometry } => {
            let root = env::checkout_root()?;
            let n = passages::check_all(&root, local_geometry)?;
            println!("Synthetic sweep and shipped positions passed for {n} links");
        }
        Cmd::WalkedpathRegions { build } => {
            let build_str = match build {
                Some(b) => b,
                None => env::installed_build()?.version,
            };
            let regs = walkedpath::regions(&build_str)?;
            let ordered: BTreeMap<i32, (i32, [f64; 6])> = regs.into_iter().collect();
            println!("{}", serde_json::to_string(&ordered)?);
        }
        Cmd::Fieldlap { save, out, slope } => {
            let root = env::checkout_root()?;
            fieldlap::archive(&root, save, out, slope)?;
        }
    }
    Ok(())
}
