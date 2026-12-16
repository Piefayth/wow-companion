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
        /// Optional directory holding Python .npz files instead of Rust .adt cache.
        #[arg(long)]
        npz_dir: Option<PathBuf>,
    },
    /// Join and pack a map's walking addons (`addon/WowCompanion_Walk<map>*`).
    Pack {
        map_id: u32,
        #[arg(long)]
        measure: bool,
        /// Write addons to an alternate output directory instead of `<checkout>/addon`.
        #[arg(long)]
        out_dir: Option<PathBuf>,
        /// Optional directory holding Python .npz files instead of Rust .adt cache.
        #[arg(long)]
        npz_dir: Option<PathBuf>,
    },
    /// Verify per-ADT Rust bakes bit-for-bit against a Python target/nav/<build>/<map>-<hash>/ directory.
    OracleBake {
        map_id: u32,
        python_dir: PathBuf,
        coords: Vec<i32>,
        #[arg(long)]
        jobs: Option<usize>,
        #[arg(long)]
        compare_in: Option<PathBuf>,
    },
    /// Compare already-baked Rust .adt cache files bit-for-bit against Python .npz files.
    VerifyCache {
        map_id: u32,
        python_dir: PathBuf,
    },
    /// Compare packed Walk<map>* Lua output against a reference directory of Walk<map>* addons.
    OraclePack {
        map_id: u32,
        reference_addon_dir: PathBuf,
        /// Optional directory holding Python .npz files instead of Rust .adt cache.
        #[arg(long)]
        npz_dir: Option<PathBuf>,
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

fn decode_lua_blob(val: &str) -> Result<Vec<u8>> {
    let trimmed = val.trim();
    if let Some(s) = trimmed.strip_prefix('"').and_then(|s| s.strip_suffix('"')) {
        return places::inflate_b64_zlib(s);
    }
    let inner = trimmed
        .strip_prefix('{')
        .and_then(|s| s.strip_suffix('}'))
        .context("expected lua string or table")?;
    let mut out = Vec::new();
    for part in inner.split(',') {
        let s = part
            .trim()
            .strip_prefix('"')
            .and_then(|s| s.strip_suffix('"'))
            .context("expected quoted piece")?;
        out.extend_from_slice(&places::inflate_b64_zlib(s)?);
    }
    Ok(out)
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
        Cmd::Join { map_id, npz_dir } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let (dir, use_npz) = match npz_dir {
                Some(d) => (d, true),
                None => (ctx.folder(map_id), false),
            };
            let t0 = Instant::now();
            let _m = mesh::join_dir(&ctx, map_id, &dir, use_npz, &seeds, true)?;
            println!("join finished in {:.2}s", t0.elapsed().as_secs_f64());
        }
        Cmd::Pack {
            map_id,
            measure,
            out_dir,
            npz_dir,
        } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let (dir, use_npz) = match npz_dir {
                Some(d) => (d, true),
                None => (ctx.folder(map_id), false),
            };
            let t0 = Instant::now();
            let m = mesh::join_dir(&ctx, map_id, &dir, use_npz, &seeds, true)?;
            let (tiles, head) = pack::pack(&root, &m, pack::MARKS, true, None)?;
            let out = pack::sources(map_id, &tiles, &head)?;
            if measure {
                let total: usize = out
                    .values()
                    .flat_map(|fs| fs.iter())
                    .map(|(_, b)| b.len())
                    .sum();
                println!(
                    "{} addons, {} ADTs, {:.1} MB ({:.2}s)",
                    out.len(),
                    tiles.len(),
                    total as f64 / (1024.0 * 1024.0),
                    t0.elapsed().as_secs_f64()
                );
            } else {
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
        Cmd::OracleBake {
            map_id,
            python_dir,
            coords,
            jobs,
            compare_in,
        } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            if let Some(ref py_in_path) = compare_in {
                let coords = parse_coords(&coords)?.context("coords required with --compare-in")?;
                let (tx, ty) = coords[0];
                let py_in = std::fs::read(py_in_path)?;
                let inp = ctx.inputs(map_id, tx, ty)?;
                let rs_in = bake::pack_in(&inp);
                println!("RCB2 len: rust={} python={}", rs_in.len(), py_in.len());
                if rs_in == py_in {
                    println!("RCB2 payload is 100% BYTE-IDENTICAL!");
                } else {
                    let first = rs_in.iter().zip(&py_in).position(|(a, b)| a != b);
                    println!("First differing byte at {:?}", first);
                }
                let npz_path = python_dir.join(format!("{tx}_{ty}.npz"));
                let expected = bake::load_npz(&npz_path)?;
                let raw_from_py = bake::exec_rcbake(&py_in)?;
                let adt_from_py = bake::merge_bands(bake::read_out_bytes(&raw_from_py)?)?;
                println!(
                    "rcbake(py_in) vs py.npz: {:?}",
                    bake::compare_baked(&adt_from_py, &expected)
                );
                return Ok(());
            }
            let wanted = match parse_coords(&coords)? {
                Some(w) => w,
                None => {
                    let mut list = Vec::new();
                    for entry in std::fs::read_dir(&python_dir)? {
                        let p = entry?.path();
                        if p.extension().is_some_and(|e| e == "npz") {
                            let stem = p.file_stem().unwrap().to_string_lossy();
                            if let Some((a, b)) = stem.split_once('_') {
                                list.push((a.parse::<i32>()?, b.parse::<i32>()?));
                            }
                        }
                    }
                    list.sort();
                    list
                }
            };
            let jobs = jobs.unwrap_or_else(env::allowed_cpus);
            let pool = rayon::ThreadPoolBuilder::new().num_threads(jobs.max(1)).build()?;
            let t0 = Instant::now();
            use rayon::prelude::*;
            let results: Vec<Result<(i32, i32, usize, usize, f64)>> = pool.install(|| {
                wanted
                    .par_iter()
                    .map(|&(tx, ty)| {
                        let ts = Instant::now();
                        let npz_path = python_dir.join(format!("{tx}_{ty}.npz"));
                        let expected = bake::load_npz(&npz_path)?;
                        let inp = ctx.inputs(map_id, tx, ty)?;
                        let actual = bake::run_inputs(&inp)?;
                        bake::compare_baked(&actual, &expected)
                            .with_context(|| format!("tile {tx}_{ty} mismatch"))?;
                        Ok((
                            tx,
                            ty,
                            actual.polys.len(),
                            actual.links.len(),
                            ts.elapsed().as_secs_f64(),
                        ))
                    })
                    .collect()
            });
            let mut failed = 0usize;
            for r in results {
                match r {
                    Ok((tx, ty, np, nl, sec)) => {
                        if wanted.len() <= 50 {
                            println!("EXACT {tx}_{ty}: {np} polys, {nl} links ({sec:.2}s)");
                        }
                    }
                    Err(e) => {
                        eprintln!("FAIL: {e:#}");
                        failed += 1;
                    }
                }
            }
            println!(
                "oracle-bake map {map_id}: {}/{} bit-identical in {:.2}s",
                wanted.len() - failed,
                wanted.len(),
                t0.elapsed().as_secs_f64()
            );
            ensure!(failed == 0, "{failed} tile(s) differed from Python oracle");
        }
        Cmd::VerifyCache { map_id, python_dir } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let rs_dir = ctx.folder(map_id);
            let mut coords = Vec::new();
            for entry in std::fs::read_dir(&python_dir)? {
                let p = entry?.path();
                if p.extension().is_some_and(|e| e == "npz") {
                    let stem = p.file_stem().unwrap().to_string_lossy();
                    if let Some((a, b)) = stem.split_once('_') {
                        coords.push((a.parse::<i32>()?, b.parse::<i32>()?));
                    }
                }
            }
            coords.sort();
            let t0 = Instant::now();
            use rayon::prelude::*;
            let errs: Vec<String> = coords
                .par_iter()
                .filter_map(|&(tx, ty)| {
                    let py = match bake::load_npz(&python_dir.join(format!("{tx}_{ty}.npz"))) {
                        Ok(v) => v,
                        Err(e) => return Some(format!("{tx}_{ty} load npz: {e:#}")),
                    };
                    let rs = match bake::load_adt(&rs_dir.join(format!("{tx}_{ty}.adt"))) {
                        Ok(v) => v,
                        Err(e) => return Some(format!("{tx}_{ty} load adt: {e:#}")),
                    };
                    match bake::compare_baked(&rs, &py) {
                        Ok(()) => None,
                        Err(e) => Some(format!("{tx}_{ty}: {e:#}")),
                    }
                })
                .collect();
            for e in errs.iter().take(10) {
                eprintln!("FAIL: {e}");
            }
            println!(
                "verify-cache map {map_id}: {}/{} bit-identical in {:.2}s",
                coords.len() - errs.len(),
                coords.len(),
                t0.elapsed().as_secs_f64()
            );
            ensure!(errs.is_empty(), "{} tile(s) differed", errs.len());
        }
        Cmd::OraclePack {
            map_id,
            reference_addon_dir,
            npz_dir,
        } => {
            let root = env::checkout_root()?;
            let ctx = bake::BakeContext::open(&root)?;
            let seeds = places::seeds(&root, map_id)?;
            let (dir, use_npz) = match npz_dir {
                Some(d) => (d, true),
                None => (ctx.folder(map_id), false),
            };
            let t0 = Instant::now();
            let m = mesh::join_dir(&ctx, map_id, &dir, use_npz, &seeds, true)?;
            let (tiles, head) = pack::pack(&root, &m, pack::MARKS, true, None)?;
            let rust_out = pack::sources(map_id, &tiles, &head)?;

            let main = pack::addon_name(map_id, None);
            let prefix = format!("{main}_");
            let mut ref_files: BTreeMap<(String, String), String> = BTreeMap::new();
            for entry in std::fs::read_dir(&reference_addon_dir)? {
                let entry = entry?;
                let name = entry.file_name().to_string_lossy().into_owned();
                if name == main || name.starts_with(&prefix) {
                    for f in std::fs::read_dir(entry.path())? {
                        let f = f?;
                        let fname = f.file_name().to_string_lossy().into_owned();
                        if fname.ends_with(".lua") {
                            let body = std::fs::read_to_string(f.path())?.replace("\r\n", "\n");
                            ref_files.insert((name.clone(), fname), body);
                        }
                    }
                }
            }
            let mut rust_files: BTreeMap<(String, String), String> = BTreeMap::new();
            for (name, fs) in &rust_out {
                for (fname, body) in fs {
                    if fname.ends_with(".lua") {
                        rust_files.insert((name.clone(), fname.clone()), body.clone());
                    }
                }
            }

            let mut exact_lua = 0usize;
            let mut diff_lua = 0usize;
            let all_keys: std::collections::BTreeSet<_> =
                rust_files.keys().chain(ref_files.keys()).cloned().collect();
            for k in &all_keys {
                match (rust_files.get(k), ref_files.get(k)) {
                    (Some(a), Some(b)) if a == b => exact_lua += 1,
                    (Some(a), Some(b)) => {
                        diff_lua += 1;
                        let pos = a.bytes().zip(b.bytes()).position(|(x, y)| x != y);
                        println!(
                            "DIFF {}/{}: len rust={} ref={} first_diff={:?}",
                            k.0,
                            k.1,
                            a.len(),
                            b.len(),
                            pos
                        );
                        if diff_lua <= 5 {
                            if let Some(p) = pos {
                                let lo = p.saturating_sub(40);
                                println!("  rust: {:?}", &a[lo..(p + 80).min(a.len())]);
                                println!("  ref : {:?}", &b[lo..(p + 80).min(b.len())]);
                            }
                        }
                    }
                    (Some(_), None) => {
                        diff_lua += 1;
                        println!("EXTRA in rust: {}/{}", k.0, k.1);
                    }
                    (None, Some(_)) => {
                        diff_lua += 1;
                        println!("MISSING in rust: {}/{}", k.0, k.1);
                    }
                    (None, None) => {}
                }
            }

            // If any .lua differed, pinpoint exact uncompressed T[key] / D[key] diffs!
            if diff_lua > 0 {
                let mut ref_t: BTreeMap<usize, Vec<u8>> = BTreeMap::new();
                let mut ref_d: BTreeMap<usize, Vec<u8>> = BTreeMap::new();
                for ((_, fname), body) in &ref_files {
                    if fname != "Tiles.lua" {
                        continue;
                    }
                    for line in body.lines().skip(1) {
                        if let Some(rest) = line.strip_prefix("T[") {
                            let (k_s, val) = rest.split_once("]=").unwrap();
                            let key: usize = k_s.parse()?;
                            let raw = decode_lua_blob(val)?;
                            ref_t.insert(key, raw);
                        } else if let Some(rest) = line.strip_prefix("D[") {
                            let (k_s, val) = rest.split_once("]=").unwrap();
                            let key: usize = k_s.parse()?;
                            let raw = decode_lua_blob(val)?;
                            ref_d.insert(key, raw);
                        }
                    }
                }
                let mut t_diffs = 0usize;
                let mut d_diffs = 0usize;
                for (&(tx, ty), blob) in &tiles {
                    let key = (ty * 64 + tx) as usize;
                    let rs_raw = blob.decode()?;
                    let py_raw = ref_t.get(&key).context("missing ref tile")?;
                    if &rs_raw != py_raw {
                        t_diffs += 1;
                        if t_diffs <= 3 {
                            let pos = rs_raw.iter().zip(py_raw).position(|(a, b)| a != b);
                            println!("UNCOMP T[{key}] ({tx}_{ty}) DIFF: len rs={} py={} first={:?}", rs_raw.len(), py_raw.len(), pos);
                            let u_rs = pack::unpack_tile(&rs_raw, pack::MARKS)?;
                            let u_py = pack::unpack_tile(py_raw, pack::MARKS)?;
                            if u_rs.verts != u_py.verts { println!("  verts differ"); }
                            if u_rs.polys != u_py.polys { println!("  polys differ"); }
                            if u_rs.water != u_py.water { println!("  water differs"); }
                            if u_rs.comps != u_py.comps { println!("  comps differ"); }
                            if u_rs.base != u_py.base { println!("  base differs"); }
                            if u_rs.drops != u_py.drops { println!("  drops differ: {} vs {}", u_rs.drops.len(), u_py.drops.len()); }
                            if u_rs.nei != u_py.nei { println!("  nei differs"); }
                            if u_rs.regs != u_py.regs { println!("  regs differ"); }
                            if u_rs.srows != u_py.srows { println!("  srows differ"); }
                            if u_rs.slab != u_py.slab { println!("  slab differs"); }
                            if u_rs.grows != u_py.grows { println!("  grows differ"); }
                            if u_rs.glab != u_py.glab { println!("  glab differs"); }
                            if u_rs.ipolys != u_py.ipolys { println!("  ipolys differ"); }
                            if u_rs.ilab != u_py.ilab { println!("  ilab differs"); }
                        }
                    }
                }
                for (&(tx, ty), blob) in &head.detail {
                    let key = (ty * 64 + tx) as usize;
                    let rs_raw = blob.decode()?;
                    let mut py_raw = Vec::new();
                    let mut idx = 1usize;
                    while let Some(chunk) = ref_d.get(&(key * 256 + idx)) {
                        py_raw.extend_from_slice(chunk);
                        idx += 1;
                    }
                    if rs_raw != py_raw {
                        d_diffs += 1;
                        if d_diffs <= 3 {
                            let pos = rs_raw.iter().zip(&py_raw).position(|(a, b)| a != b);
                            println!("UNCOMP D[{key}] ({tx}_{ty}) DIFF: len rs={} py={} first={:?}", rs_raw.len(), py_raw.len(), pos);
                        }
                    }
                }
                println!("Uncompressed diffs: {t_diffs} tiles, {d_diffs} details");
            }
            println!(
                "oracle-pack map {map_id}: {exact_lua}/{} .lua files BYTE-IDENTICAL, {diff_lua} differed ({:.2}s)",
                all_keys.len(),
                t0.elapsed().as_secs_f64()
            );
            ensure!(diff_lua == 0, "{diff_lua} .lua files differed from Python reference");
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
