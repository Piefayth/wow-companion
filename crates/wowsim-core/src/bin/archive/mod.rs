//! Build only from the journal. Neither the installed archive nor the saved
//! checkpoint contains enough evidence to reconstruct the item directory.
use super::Result;
use mlua::{Lua, Table, Value};
use std::{collections::BTreeMap, fs, io::Write, path::Path, process};
use wowsim_core::{boot::load_addon, pack, tree::Map};

const NAME: &str = "Harvest_Archive";

fn literal(out: &mut Vec<u8>, value: Value) -> Result<()> {
    match value {
        Value::Boolean(b) => write!(out, "{b}")?,
        Value::Integer(n) => write!(out, "{n}")?,
        Value::Number(n) if n.is_finite() => write!(out, "{n}")?,
        Value::String(s) => {
            out.push(b'"');
            for &b in s.as_bytes().iter() {
                match b {
                    b'"' | b'\\' => out.extend([b'\\', b]),
                    b'\n' => out.extend(b"\\n"),
                    b' '..=b'~' => out.push(b),
                    _ => write!(out, "\\{b:03}")?,
                }
            }
            out.push(b'"');
        }
        Value::Table(t) => {
            out.push(b'{');
            for entry in t.pairs::<Value, Value>() {
                let (key, value) = entry?;
                out.push(b'[');
                literal(out, key)?;
                out.extend(b"]=");
                literal(out, value)?;
                out.extend(b",\n");
            }
            out.push(b'}');
        }
        _ => return Err("invalid saved value".into()),
    }
    Ok(())
}

fn save_bytes(name: &str, data: Table) -> Result<Vec<u8>> {
    let mut out = format!("{name} = ").into_bytes();
    literal(&mut out, Value::Table(data))?;
    out.push(b'\n');
    Ok(out)
}

fn read_save(lua: &Lua, bytes: &[u8]) -> Result<Table> {
    let env = lua.create_table()?;
    lua.load(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes))
        .set_name("@Harvest.lua")
        .set_environment(env.clone())
        .exec()?;
    Ok(env.get("HarvestDB")?)
}

fn journal(lua: &Lua, db: &Table, dir: &Path) -> Result<(Table, u32)> {
    let install: String = db.get("install")?;
    if install.is_empty()
        || !install
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
    {
        return Err("invalid Harvest install".into());
    }
    let seq: u32 = db.get("seq")?;
    let chunks: Table = db.get("chunks")?;
    let copies = lua.create_table()?;
    let folder = dir.join(install);
    if folder.try_exists()? {
        wowsim_core::record::dir(&folder);
        for file in fs::read_dir(folder)? {
            let path = file?.path();
            if path.extension().is_none_or(|x| x != "txt") {
                continue;
            }
            let Some(stem) = path.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            if !stem.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            let n = stem.parse::<u32>()?;
            if stem != n.to_string() || n > seq {
                return Err("ambiguous chunk or copy past the journal".into());
            }
            wowsim_core::record::file(&path);
            let raw = fs::read_to_string(path)?;
            if let Some(saved) = chunks.get::<Option<mlua::String>>(n)?
                && saved.as_bytes().as_ref() != raw.as_bytes()
            {
                return Err(format!("conflicting copies of chunk {n}").into());
            }
            copies.set(n, raw)?;
        }
    }
    let mut cut = 0;
    while cut < seq && copies.contains_key(cut + 1)? {
        cut += 1
    }
    let prefix = lua
        .load(include_str!("verify.lua"))
        .set_name("@verify.lua")
        .call::<Table>((db, copies, cut))?;
    Ok((prefix, cut))
}

fn csv_rows(text: &str) -> Vec<Vec<String>> {
    let mut rows = Vec::new();
    for line in text.trim_start_matches('\u{feff}').lines() {
        let line = line.trim_end_matches('\r');
        if line.is_empty() {
            continue;
        }
        let mut fields = Vec::new();
        let mut chars = line.chars().peekable();
        loop {
            let mut field = String::new();
            if chars.peek() == Some(&'"') {
                chars.next();
                while let Some(c) = chars.next() {
                    if c == '"' {
                        if chars.peek() == Some(&'"') {
                            chars.next();
                            field.push('"');
                        } else {
                            break;
                        }
                    } else {
                        field.push(c);
                    }
                }
            } else {
                while let Some(&c) = chars.peek() {
                    if c == ',' {
                        break;
                    }
                    field.push(c);
                    chars.next();
                }
            }
            fields.push(field);
            if chars.peek() == Some(&',') {
                chars.next();
            } else {
                break;
            }
        }
        rows.push(fields);
    }
    rows
}

fn load_maps(dir: &Path) -> Result<BTreeMap<u32, Map>> {
    let col = |header: &[String], name: &str| -> Result<usize> {
        header
            .iter()
            .position(|h| h == name)
            .ok_or_else(|| format!("missing CSV column {name}").into())
    };
    let uimap_path = dir.join("UiMap.csv");
    wowsim_core::record::file(&uimap_path);
    let uimap_rows = csv_rows(&fs::read_to_string(uimap_path)?);
    let header = uimap_rows.first().ok_or("empty UiMap.csv")?;
    let (i_id, i_name, i_type, i_parent) = (
        col(header, "ID")?,
        col(header, "Name_lang")?,
        col(header, "Type")?,
        col(header, "ParentUiMapID")?,
    );
    let mut maps = BTreeMap::new();
    for row in &uimap_rows[1..] {
        maps.insert(
            row[i_id].parse()?,
            Map {
                name: row[i_name].clone(),
                kind: row[i_type].parse()?,
                parent: row[i_parent].parse()?,
                bounds: None,
            },
        );
    }
    let assign_path = dir.join("UiMapAssignment.csv");
    wowsim_core::record::file(&assign_path);
    let assign_rows = csv_rows(&fs::read_to_string(assign_path)?);
    let header = assign_rows.first().ok_or("empty UiMapAssignment.csv")?;
    let (i_min0, i_min1, i_max0, i_max1) = (
        col(header, "UiMin_0")?,
        col(header, "UiMin_1")?,
        col(header, "UiMax_0")?,
        col(header, "UiMax_1")?,
    );
    let (i_r0, i_r1, i_r3, i_r4) = (
        col(header, "Region_0")?,
        col(header, "Region_1")?,
        col(header, "Region_3")?,
        col(header, "Region_4")?,
    );
    let (i_mid, i_ord, i_inst) = (
        col(header, "UiMapID")?,
        col(header, "OrderIndex")?,
        col(header, "MapID")?,
    );
    let mut best: BTreeMap<u32, (i32, i32, [f64; 4])> = BTreeMap::new();
    for row in &assign_rows[1..] {
        let span = (
            row[i_min0].parse::<f64>()?,
            row[i_min1].parse::<f64>()?,
            row[i_max0].parse::<f64>()?,
            row[i_max1].parse::<f64>()?,
        );
        if span != (0.0, 0.0, 1.0, 1.0) {
            continue;
        }
        let mid: u32 = row[i_mid].parse()?;
        let ord: i32 = row[i_ord].parse()?;
        if best.get(&mid).is_some_and(|&(prev, _, _)| ord >= prev) {
            continue;
        }
        best.insert(
            mid,
            (
                ord,
                row[i_inst].parse()?,
                [
                    row[i_r4].parse()?,
                    row[i_r1].parse()?,
                    row[i_r0].parse()?,
                    row[i_r3].parse()?,
                ],
            ),
        );
    }
    for (mid, (_, inst, bounds)) in best {
        if let Some(map) = maps.get_mut(&mid) {
            map.bounds = Some((inst, bounds));
        }
    }
    Ok(maps)
}

fn require_closed() -> Result<()> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let list = process::Command::new("tasklist")
            .args(["/NH", "/FO", "CSV"])
            .creation_flags(0x08000000) // CREATE_NO_WINDOW
            .output()?;
        let names = String::from_utf8_lossy(&list.stdout).to_ascii_lowercase();
        if !list.status.success()
            || names.contains("\"wow.exe\"")
            || names.contains("\"wowclassic.exe\"")
        {
            return Err("close WoW before pruning Harvest.lua".into());
        }
    }
    Ok(())
}

fn prune(
    lua: &Lua,
    home: &Path,
    save: &Path,
    original: &[u8],
    db: Table,
    prefix: Table,
) -> Result<()> {
    let dir = home.join("harvest");
    let cut: u32 = prefix.get("seq")?;
    let chunks: Table = db.get("chunks")?;
    let count = chunks.clone().pairs::<Value, Value>().count();
    for n in 1..=cut {
        chunks.set(n, Value::Nil)?
    }
    let data = save_bytes("HarvestDB", db.clone())?;
    let restored = read_save(lua, &data)?;
    let (after, available) = journal(lua, &restored, &dir)?;
    if available != cut {
        return Err("copied prefix changed before prune".into());
    }
    let same = lua
        .load(include_str!("same.lua"))
        .eval::<mlua::Function>()?;
    same.call::<()>((db, restored))?;
    same.call::<()>((prefix, after))?;
    let backups = home.join("backups/harvest-prune");
    fs::create_dir_all(&backups)?;
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)?
        .as_nanos();
    let backup = backups.join(format!("Harvest-before-prune-{cut}-{stamp}.lua"));
    fs::File::create_new(&backup)?.write_all(original)?;
    let part = save.with_extension("lua.part");
    let mut file = fs::File::create_new(&part)?;
    let swapped = (|| -> Result<()> {
        file.write_all(&data)?;
        drop(file);
        if fs::read(&backup)? != original || fs::read(&part)? != data || fs::read(save)? != original {
            return Err("prune verification failed or Harvest.lua changed".into());
        }
        fs::rename(&part, save)?;
        Ok(())
    })();
    if swapped.is_err() {
        let _ = fs::remove_file(&part);
    }
    swapped?;
    let kept = chunks.pairs::<Value, Value>().count();
    println!(
        "Pruned {} chunks from Harvest.lua ({kept} kept)",
        count - kept
    );
    Ok(())
}

pub(super) fn run(root: &Path, args: Vec<String>) -> Result<()> {
    let [mode, home, addons, save, version] = args.as_slice() else {
        return Err("expected mode, companion data, AddOns, Harvest.lua and client version".into());
    };
    if !matches!(mode.as_str(), "status" | "build" | "prune") {
        return Err("invalid mode".into());
    }
    let home = Path::new(home);
    let addons = Path::new(addons);
    let save = Path::new(save);
    let full_version = version.as_str();
    let (version, build) = full_version.rsplit_once('.').ok_or("missing client build")?;
    wowsim_core::record::file(save);
    let original = fs::read(save)?;
    let maps = load_maps(&home.join("gamedata").join(full_version))?;
    let sim = pack::load_headless(maps)?;
    let lua = &sim.lua;
    lua.load("local v,b=...; function GetBuildInfo() return v,b end")
        .call::<()>((version, build))?;
    load_addon(lua, root, "Harvest")?;
    let db = read_save(lua, &original)?;
    let store = home.join("harvest");
    let (prefix, cut) = journal(lua, &db, &store)?;
    let seq: u32 = db.get("seq")?;
    let chunks: Table = db.get("chunks")?;
    let count = chunks.pairs::<Value, Value>().count();
    println!("build={build} journal_chunks={seq} sv_chunks={count} copied_through={cut}");
    if mode == "status" {
        return Ok(());
    }
    if cut == 0 {
        return Err("no complete copied prefix".into());
    }
    let g = lua.globals();
    g.set("HarvestDB", prefix.clone())?;
    g.set("HarvestChecklistDB", lua.create_table()?)?;
    load_addon(lua, root, "WowCompanion")?;
    load_addon(lua, root, "Harvest_Checklist")?;
    let same = lua
        .load(include_str!("same.lua"))
        .eval::<mlua::Function>()?;
    let (checkpoint, check): (Table, mlua::Function) = lua
        .load(include_str!("fold.lua"))
        .set_name("@fold.lua")
        .call(same)?;
    let data = save_bytes("HarvestArchiveDB", checkpoint)?;
    let checklist_toc = root.join("Harvest_Checklist/Harvest_Checklist.toc");
    wowsim_core::record::file(&checklist_toc);
    let interface = fs::read_to_string(checklist_toc)?;
    let interface = interface
        .lines()
        .find(|s| s.starts_with("## Interface:"))
        .ok_or("missing TOC interface")?;
    fs::create_dir_all(addons)?;
    let stage = addons.join(format!(".Harvest-stage-{}", process::id()));
    fs::create_dir(&stage)?;
    let result = (|| -> Result<()> {
        let archive = stage.join(NAME);
        fs::create_dir(&archive)?;
        fs::write(
            archive.join("Harvest_Archive.toc"),
            format!(
                "{interface}\n## Title: Harvest: Personal Archive\n## Group: WowCompanion\n\nArchive.lua\n"
            ),
        )?;
        fs::write(archive.join("Archive.lua"), data)?;
        load_addon(lua, &stage, NAME)?;
        let (before, after): (String, String) = check.call(())?;
        println!("Journal: {before}\nArchive: {after}");
        if fs::read(save)? != original {
            return Err("Harvest.lua changed during compilation".into());
        }
        let target = addons.join(NAME);
        let old = stage.join("previous");
        if target.try_exists()? {
            fs::rename(&target, &old)?
        }
        if let Err(e) = fs::rename(&archive, &target) {
            if old.exists() {
                fs::rename(&old, &target)?
            }
            return Err(e.into());
        }
        println!("Built and verified Harvest_Archive (cut={cut}, build={build})");
        Ok(())
    })();
    if result.is_ok() || !stage.join("previous").exists() {
        fs::remove_dir_all(stage)?
    }
    result?;
    if mode == "prune" {
        require_closed()?;
        prune(lua, home, save, &original, db, prefix)?;
    }
    Ok(())
}

#[test]
fn prune_only_verified_copies() -> Result<()> {
    let lua = Lua::new();
    lua.load(include_str!("../../../../../addon/Harvest/Model.lua"))
        .exec()?;
    let db: Table = lua
        .load(
            r#"
        local m = {install="A", generation="G", bytes=0, roots={}}
        local chunks = {}
        for i=1,2 do
            local s = "0 session install=A time="..i.."\n1 count"
            chunks[i] = s
            Harvest.Model.Commit(m,i,#s,Harvest.Model.Digest(s))
        end
        return {install="A", seq=2, on=true, chunks=chunks, manifest=m}
    "#,
        )
        .eval()?;
    let home = std::env::temp_dir().join(format!("harvest-prune-{}", process::id()));
    fs::create_dir(&home)?;
    let save = home.join("Harvest.lua");
    let store = home.join("harvest");
    fs::create_dir_all(store.join("A"))?;
    let original = save_bytes("HarvestDB", db.clone())?;
    fs::write(&save, &original)?;
    let first = store.join("A/1.txt");
    let chunks: Table = db.get("chunks")?;
    fs::write(&first, chunks.get::<String>(1)?)?;
    let (prefix, cut) = journal(&lua, &db, &store)?;
    assert_eq!(cut, 1);
    fs::remove_file(&first)?;
    assert!(
        prune(
            &lua,
            &home,
            &save,
            &original,
            read_save(&lua, &original)?,
            prefix.clone()
        )
        .is_err()
    );
    assert_eq!(fs::read(&save)?, original);
    fs::write(&first, chunks.get::<String>(1)?)?;
    fs::write(&save, b"HarvestDB = {}")?;
    assert!(
        prune(
            &lua,
            &home,
            &save,
            &original,
            read_save(&lua, &original)?,
            prefix.clone()
        )
        .is_err()
    );
    assert!(!save.with_extension("lua.part").exists());
    fs::remove_dir_all(home.join("backups/harvest-prune"))?;
    fs::write(&save, &original)?;
    prune(&lua, &home, &save, &original, db, prefix)?;
    let pruned = read_save(&lua, &fs::read(&save)?)?;
    let kept: Table = pruned.get("chunks")?;
    assert!(!kept.contains_key(1)? && kept.contains_key(2)?);
    assert!(pruned.get::<bool>("on")?);
    let backup = fs::read_dir(home.join("backups/harvest-prune"))?
        .next()
        .unwrap()?;
    assert_eq!(fs::read(backup.path())?, original);
    fs::remove_dir_all(home)?;
    Ok(())
}
