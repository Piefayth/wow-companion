use anyhow::{Context, Result, bail, ensure};
use clap::{Parser, Subcommand};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::time::Instant;

use wc_nav::{bake, env, fieldlap, mesh, pack, passages, places, travel, walkedpath};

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
    /// Which polygons' footprints overlap another's (the ones that keep their detail mesh), and what the pairs are.
    Overlaps {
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
            let s = wc_nav::casc::Storage::open(None)?;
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
        Cmd::Overlaps { map_id } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let m = mesh::join_dir(&ctx, map_id, &ctx.folder(map_id), &seeds, false)?;
            overlap_report(&m);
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
                    "map {map_id}: {} ADTs, {} parts (the part index holds 255), tiles {:.1} MB + detail {:.1} MB in the addons ({:.1} MB raw detail) ({:.2}s)",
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
        Cmd::Travel { write, build } => {
            let root = env::checkout_root()?;
            let build_str = match build {
                Some(b) => b,
                None => wc_nav::casc::Storage::open(None)?.version,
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
                None => wc_nav::casc::Storage::open(None)?.version,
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

/// The overlapping pairs told apart by what they are: across an ADT border, water, convexity, and how far apart their
/// polygons' height ranges lie (in voxels; a body is HEIGHT over its feet).
fn overlap_report(m: &mesh::Mesh) {
    let at = |g: u32| {
        let ki = m.offset.partition_point(|&o| o <= g as usize) - 1;
        (ki, g as usize - m.offset[ki])
    };
    let convex = |a: &mesh::Adt, i: usize| {
        let n = a.count[i];
        (0..n).all(|j| {
            let p = a.verts[a.poly[i][j] as usize];
            let q = a.verts[a.poly[i][(j + 1) % n] as usize];
            let r = a.verts[a.poly[i][(j + 2) % n] as usize];
            let c = (q[0] - p[0]) as i64 * (r[2] - p[2]) as i64 - (q[2] - p[2]) as i64 * (r[0] - p[0]) as i64;
            c <= 0
        })
    };
    let range = |a: &mesh::Adt, i: usize| {
        let ys = (0..a.count[i]).map(|j| a.base + a.verts[a.poly[i][j] as usize][1] as i64);
        (ys.clone().min().unwrap(), ys.max().unwrap())
    };
    let pairs = mesh::overlaps(&m.adts);
    let (mut cross, mut water, mut bent, mut gaps) = (0usize, 0usize, 0usize, BTreeMap::<i64, usize>::new());
    for &(p, q) in &pairs {
        let ((ka, i), (kb, j)) = (at(p), at(q));
        let (a, b) = (&m.adts[ka], &m.adts[kb]);
        cross += (ka != kb) as usize;
        water += (a.area[i] == wc_nav::bake::A_WATER || b.area[j] == wc_nav::bake::A_WATER) as usize;
        bent += (!convex(a, i) || !convex(b, j)) as usize;
        let ((la, ha), (lb, hb)) = (range(a, i), range(b, j));
        let gap = la.max(lb) - ha.min(hb);
        let bucket = if gap <= 0 { 0 } else if gap <= 8 { 8 } else if gap <= 16 { 16 } else { 1000 };
        *gaps.entry(bucket).or_default() += 1;
    }
    let total = *m.offset.last().unwrap_or(&0);
    let mut reflex = 0usize;
    for a in &m.adts {
        for i in 0..a.m {
            if !convex(a, i) {
                reflex += 1;
                if reflex <= 5 {
                    let vs: Vec<[i32; 3]> = (0..a.count[i]).map(|j| a.verts[a.poly[i][j] as usize]).collect();
                    println!("not convex: ADT {}_{} polygon {i}: {vs:?}", a.tx, a.ty);
                }
            }
        }
    }
    println!("{reflex} polygons not convex");
    // what the kept detail meshes hold: their own vertices again, the extra samples (and how many lie on whole cells),
    // and their triangles
    let (mut own, mut extra, mut whole, mut tris, mut kept) = (0usize, 0usize, 0usize, 0usize, 0usize);
    for a in &m.adts {
        for i in 0..a.m {
            if !a.keeps[i] {
                continue;
            }
            kept += 1;
            let (v, t) = a.detail_slice(i);
            let n = a.count[i].min(v.len());
            own += n;
            extra += v.len() - n;
            whole += v[n..].iter().filter(|p| p[0].fract() == 0.0 && p[2].fract() == 0.0).count();
            tris += t.len();
        }
    }
    println!("{kept} detail meshes kept: {own} own vertices again, {extra} samples ({whole} on whole cells), {tris} triangles");
    let over = mesh::overlapping(&m.adts, &m.offset).iter().filter(|&&o| o).count();
    println!("{} polygons, {over} overlapping another; {} pairs: {cross} across an ADT border, {water} with water, {bent} with a polygon not convex", total, pairs.len());
    println!("height ranges apart (voxels) -> pairs: {gaps:?} (0: ranges meet; 8: within a body; 16: within two; 1000: more)");
}
