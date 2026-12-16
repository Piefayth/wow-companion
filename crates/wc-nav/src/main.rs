use anyhow::{Context, Result};
use clap::{Parser, Subcommand};
use std::path::PathBuf;
use std::time::Instant;

use wc_nav::{bake, casc, env};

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
}

fn parse_coords(coords: &[i32]) -> Result<Option<Vec<(i32, i32)>>> {
    if coords.is_empty() {
        return Ok(None);
    }
    anyhow::ensure!(coords.len() % 2 == 0, "expected pairs of tx ty coordinates");
    Ok(Some(
        coords.chunks_exact(2).map(|c| (c[0], c[1])).collect(),
    ))
}

fn main() -> Result<()> {
    env::set_below_normal_priority();
    let cli = Cli::parse();
    match cli.cmd {
        Cmd::Casc { fdid, out } => {
            let s = casc::Storage::open(None)?;
            let Some(data) = s.read(fdid)? else {
                anyhow::bail!("not in the local storage");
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
                    if let Some(off) = first {
                        let lo = off.saturating_sub(16);
                        let hi = (off + 32).min(rs_in.len()).min(py_in.len());
                        println!("  rust  : {:02x?}", &rs_in[lo..hi]);
                        println!("  python: {:02x?}", &py_in[lo..hi]);
                        let nt_rs = i32::from_le_bytes(rs_in[76..80].try_into().unwrap()) as usize;
                        let nt_py = i32::from_le_bytes(py_in[76..80].try_into().unwrap()) as usize;
                        println!("  nt rust={nt_rs} python={nt_py}");
                        if off >= 80 && off < 80 + nt_rs * 36 {
                            let tri_idx = (off - 80) / 36;
                            let base = 80 + tri_idx * 36;
                            let rf = |b: &[u8], i: usize| f32::from_le_bytes(b[base + i * 4..base + i * 4 + 4].try_into().unwrap());
                            println!("  tri[{tri_idx}] rust:   {:?}", (0..9).map(|i| rf(&rs_in, i)).collect::<Vec<_>>());
                            println!("  tri[{tri_idx}] python: {:?}", (0..9).map(|i| rf(&py_in, i)).collect::<Vec<_>>());
                        }
                    }
                }
                // Also run rcbake on py_in directly to isolate C++ vs Rust inputs!
                let npz_path = python_dir.join(format!("{tx}_{ty}.npz"));
                let expected = bake::load_npz(&npz_path)?;
                let raw_from_py = bake::exec_rcbake(&py_in)?;
                let adt_from_py = bake::merge_bands(bake::read_out_bytes(&raw_from_py)?)?;
                println!("rcbake(py_in) vs py.npz: {:?}", bake::compare_baked(&adt_from_py, &expected));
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
            anyhow::ensure!(failed == 0, "{failed} tile(s) differed from Python oracle");
        }
    }
    Ok(())
}
