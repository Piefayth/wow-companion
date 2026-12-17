//! `wc-dev addon-scan`: the file side of the game's startup over an AddOns folder, timed. The client lists the
//! folder, lists each addon folder and reads and parses its .toc files before any addon's Lua runs; this does the
//! same in Rust and times it. Each data read is timed twice: unbuffered (FILE_FLAG_NO_BUFFERING: the bytes come from
//! the disk, as on the first start after a boot; the folder listings may still come from the system's cache, which
//! nothing short of a reboot empties for the whole machine) and through the cache, as every later start reads them.
//! The client's own pass over what it read (dependencies, the AddOns list) is not modelled: it needs the game.
//!
//!     wc-dev addon-scan <AddOns folder>                              its scan (read only)
//!     wc-dev addon-scan <AddOns folder> --folders N --out <new dir>  a tree of N folders made from it, then its scan
use anyhow::{Context, Result, bail};
use std::{
    fs,
    io::Read,
    os::windows::fs::OpenOptionsExt,
    path::{Path, PathBuf},
    time::Instant,
};

#[derive(clap::Args)]
pub struct Scan {
    /// The AddOns folder: only read
    folder: PathBuf,
    /// Make a tree of this many addon folders in --out first, from the folder's own (then copies of its walking
    /// maps' part folders, numbered on), and scan that
    #[arg(long, requires = "out")]
    folders: Option<usize>,
    /// Where --folders makes its tree (must not exist)
    #[arg(long)]
    out: Option<PathBuf>,
    /// Scans through the cache timed after the unbuffered one, their median reported
    #[arg(long, default_value_t = 5)]
    warm: usize,
}

// FILE_FLAG_NO_BUFFERING (winbase.h): reads go to the disk, in whole sectors into a sector-aligned buffer
const NO_BUFFERING: u32 = 0x2000_0000;
// the largest sector size Windows supports (4Kn disks), so any disk's sectors divide it
const SECTOR: usize = 4096;

#[derive(Default, Clone, Copy)]
struct Tally {
    folders: usize,
    tocs: usize,
    bytes: usize,
    headers: usize,
    files: usize,
}

fn read_unbuffered(path: &Path, buf: &mut Vec<u8>) -> Result<Vec<u8>> {
    let mut f = fs::OpenOptions::new().read(true).custom_flags(NO_BUFFERING).open(path)?;
    let len = f.metadata()?.len() as usize;
    let whole = len.div_ceil(SECTOR).max(1) * SECTOR;
    buf.resize(whole + SECTOR, 0);
    let at = buf.as_ptr().align_offset(SECTOR);
    let mut got = 0;
    while got < len {
        let n = f.read(&mut buf[at + got..at + whole])?;
        if n == 0 {
            break;
        }
        got += n;
    }
    Ok(buf[at..at + got.min(len)].to_vec())
}

// a .toc's lines: "## Key: value" headers, other non-blank lines not comments the files it loads
fn parse(text: &[u8], t: &mut Tally) {
    for line in text.split(|&b| b == b'\n') {
        let line = line.trim_ascii();
        if line.starts_with(b"##") {
            if line.contains(&b':') {
                t.headers += 1;
            }
        } else if !line.is_empty() && !line.starts_with(b"#") {
            t.files += 1;
        }
    }
}

fn scan(folder: &Path, unbuffered: bool) -> Result<(f64, Tally)> {
    let mut t = Tally::default();
    let mut buf = Vec::new();
    let start = Instant::now();
    for entry in fs::read_dir(folder).with_context(|| folder.display().to_string())? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() {
            continue;
        }
        t.folders += 1;
        for file in fs::read_dir(entry.path())? {
            let path = file?.path();
            if path.extension().is_some_and(|e| e.eq_ignore_ascii_case("toc")) {
                let text = if unbuffered { read_unbuffered(&path, &mut buf)? } else { fs::read(&path)? };
                t.tocs += 1;
                t.bytes += text.len();
                parse(&text, &mut t);
            }
        }
    }
    Ok((start.elapsed().as_secs_f64() * 1000.0, t))
}

// the folder's addon folders recreated in out (each .toc copied, every other file made empty), then copies of its
// walking maps' part folders (WowCompanion_Walk<map>_<part>) numbered on past each map's last, until n folders
fn make(folder: &Path, out: &Path, n: usize) -> Result<()> {
    if out.exists() {
        bail!("{} exists: --out makes a new tree", out.display());
    }
    let mut names: Vec<String> = fs::read_dir(folder)?
        .filter_map(|e| e.ok())
        .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    let part = |name: &str| -> Option<(String, usize)> {
        let rest = name.strip_prefix("WowCompanion_Walk")?;
        let (map, k) = rest.split_once('_')?;
        Some((map.to_string(), k.parse().ok()?))
    };
    let parts: Vec<&String> = names.iter().filter(|n| part(n).is_some()).collect();
    if n > names.len() && parts.is_empty() {
        bail!("{} has no walking maps' part folders to copy past its own", folder.display());
    }
    let copy = |from: &str, to: &str| -> Result<()> {
        let dir = out.join(to);
        fs::create_dir_all(&dir)?;
        for file in fs::read_dir(folder.join(from))? {
            let file = file?;
            let name = file.file_name().to_string_lossy().into_owned();
            if name.to_ascii_lowercase().ends_with(".toc") {
                let text = fs::read_to_string(file.path())?.replace(from, to);
                fs::write(dir.join(name.replace(from, to)), text)?;
            } else if file.file_type()?.is_file() {
                fs::write(dir.join(&name), b"")?;
            }
        }
        Ok(())
    };
    for name in names.iter().take(n) {
        copy(name, name)?;
    }
    let mut last: std::collections::BTreeMap<String, usize> = std::collections::BTreeMap::new();
    for name in &parts {
        let (map, k) = part(name).unwrap();
        let e = last.entry(map).or_default();
        *e = (*e).max(k);
    }
    let mut made = names.len().min(n);
    for i in 0.. {
        if made >= n {
            break;
        }
        let from = parts[i % parts.len()];
        let (map, _) = part(from).unwrap();
        let k = last.get_mut(&map).unwrap();
        *k += 1;
        copy(from, &format!("WowCompanion_Walk{map}_{k}"))?;
        made += 1;
    }
    Ok(())
}

pub fn run(s: Scan) -> Result<bool> {
    let folder = match (&s.folders, &s.out) {
        (Some(n), Some(out)) => {
            make(&s.folder, out, *n)?;
            out.clone()
        }
        _ => s.folder.clone(),
    };
    let (cold, t) = scan(&folder, true)?;
    let mut warm = Vec::new();
    for _ in 0..s.warm.max(1) {
        warm.push(scan(&folder, false)?.0);
    }
    warm.sort_by(f64::total_cmp);
    println!(
        "{}: {} addon folders, {} .toc files ({} bytes, {} headers, {} files named)",
        folder.display(),
        t.folders,
        t.tocs,
        t.bytes,
        t.headers,
        t.files
    );
    println!(
        "unbuffered (the data from the disk): {cold:.1} ms; through the cache: median {:.1} ms of {} ({:.1}..{:.1})",
        warm[warm.len() / 2],
        warm.len(),
        warm[0],
        warm[warm.len() - 1]
    );
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_made_tree_holds_the_folders_asked_and_every_toc_parses() {
        let root = std::env::temp_dir().join(format!("wc-dev-scan-{}", std::process::id()));
        let src = root.join("AddOns");
        for (name, toc) in [
            ("Core", "## Title: Core\n## Group: WowCompanion\n\nCore.lua\n"),
            ("WowCompanion_Walk1_2", "## Title: part 2\n## LoadOnDemand: 1\n\nTiles.lua\n"),
        ] {
            fs::create_dir_all(src.join(name)).unwrap();
            fs::write(src.join(name).join(format!("{name}.toc")), toc).unwrap();
            fs::write(src.join(name).join("Tiles.lua"), "x").unwrap();
        }
        make(&src, &root.join("made"), 5).unwrap();
        let (_, t) = scan(&root.join("made"), true).unwrap();
        let (_, w) = scan(&root.join("made"), false).unwrap();
        fs::remove_dir_all(&root).unwrap();
        assert_eq!((t.folders, t.tocs, t.headers, t.files), (5, 5, 10, 5));
        assert_eq!((w.folders, w.tocs, w.bytes), (t.folders, t.tocs, t.bytes));
    }
}
