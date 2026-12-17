//! Build only from the journal. Neither the installed archive nor the saved
//! checkpoint contains enough evidence to reconstruct the item directory.
use super::Result;
use std::{
    collections::BTreeMap,
    ffi::{CStr, c_int},
    fs,
    io::Write,
    path::{Path, PathBuf},
    process,
};
use wowsim_core::{
    lua_ffi::{self as ffi, LUA_TBOOLEAN, LUA_TNIL, LUA_TNUMBER, LUA_TSTRING, LUA_TTABLE, lua_State},
    pack,
    tree::Map,
    vm::Simulator,
};

const NAME: &str = "Harvest_Archive";

unsafe fn table_pair_count(l: *mut lua_State, idx: c_int) -> usize {
    unsafe {
        let abs = ffi::abs_index(l, idx);
        let mut count = 0usize;
        ffi::lua_pushnil(l);
        while ffi::lua_next(l, abs) != 0 {
            ffi::lua_pop(l, 1);
            count += 1;
        }
        count
    }
}

unsafe fn get_field_string(l: *mut lua_State, tbl: c_int, key: &CStr) -> Result<String> {
    unsafe {
        let abs = ffi::abs_index(l, tbl);
        ffi::lua_getfield(l, abs, key.as_ptr());
        let res = ffi::arg_string(l, -1).map_err(|e| format!("{}: {e}", key.to_string_lossy()));
        ffi::lua_pop(l, 1);
        Ok(res?)
    }
}

unsafe fn get_field_u32(l: *mut lua_State, tbl: c_int, key: &CStr) -> Result<u32> {
    unsafe {
        let abs = ffi::abs_index(l, tbl);
        ffi::lua_getfield(l, abs, key.as_ptr());
        let v = ffi::arg_f64(l, -1).map_err(|e| format!("{}: {e}", key.to_string_lossy()));
        ffi::lua_pop(l, 1);
        let v = v?;
        if !v.is_finite() || v.fract() != 0.0 || v < 0.0 || v > u32::MAX as f64 {
            return Err(format!("{}: invalid u32 {v}", key.to_string_lossy()).into());
        }
        Ok(v as u32)
    }
}

unsafe fn push_field_table(l: *mut lua_State, tbl: c_int, key: &CStr) -> Result<c_int> {
    unsafe {
        let abs = ffi::abs_index(l, tbl);
        ffi::lua_getfield(l, abs, key.as_ptr());
        if ffi::lua_type(l, -1) != LUA_TTABLE {
            ffi::lua_pop(l, 1);
            return Err(format!("{}: expected table", key.to_string_lossy()).into());
        }
        Ok(ffi::lua_gettop(l))
    }
}

unsafe fn literal(out: &mut Vec<u8>, l: *mut lua_State, idx: c_int) -> Result<()> {
    unsafe {
        ffi::lua_checkstack(l, 6);
        let abs = ffi::abs_index(l, idx);
        match ffi::lua_type(l, abs) {
            LUA_TBOOLEAN => write!(out, "{}", ffi::lua_toboolean(l, abs) != 0)?,
            LUA_TNUMBER => {
                let n = ffi::lua_tonumber(l, abs);
                if !n.is_finite() {
                    return Err("invalid saved value".into());
                }
                if n.fract() == 0.0 && (n as i64) as f64 == n {
                    write!(out, "{}", n as i64)?;
                } else {
                    write!(out, "{n}")?;
                }
            }
            LUA_TSTRING => {
                let bytes = ffi::read_bytes(l, abs).unwrap_or_default();
                out.push(b'"');
                for &b in bytes {
                    match b {
                        b'"' | b'\\' => out.extend([b'\\', b]),
                        b'\n' => out.extend(b"\\n"),
                        b' '..=b'~' => out.push(b),
                        _ => write!(out, "\\{b:03}")?,
                    }
                }
                out.push(b'"');
            }
            LUA_TTABLE => {
                out.push(b'{');
                ffi::lua_pushnil(l);
                while ffi::lua_next(l, abs) != 0 {
                    out.push(b'[');
                    let res = (|| -> Result<()> {
                        literal(out, l, -2)?;
                        out.extend(b"]=");
                        literal(out, l, -1)?;
                        out.extend(b",\n");
                        Ok(())
                    })();
                    if let Err(e) = res {
                        ffi::lua_pop(l, 2);
                        return Err(e);
                    }
                    ffi::lua_pop(l, 1);
                }
                out.push(b'}');
            }
            _ => return Err("invalid saved value".into()),
        }
        Ok(())
    }
}

unsafe fn save_bytes(name: &str, l: *mut lua_State, idx: c_int) -> Result<Vec<u8>> {
    let mut out = format!("{name} = ").into_bytes();
    unsafe { literal(&mut out, l, idx)? };
    out.push(b'\n');
    Ok(out)
}

/// Execute a SavedVariables file in a fresh environment and push `HarvestDB` on the stack.
unsafe fn read_save(l: *mut lua_State, bytes: &[u8]) -> Result<c_int> {
    unsafe {
        let top = ffi::lua_gettop(l);
        let src = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
        ffi::load_chunk(l, src, "@Harvest.lua")?;
        ffi::lua_newtable(l);
        let env = ffi::lua_gettop(l);
        ffi::lua_pushvalue(l, env);
        ffi::lua_setfenv(l, -3);
        // Move chunk above env so env remains below after pcall pops chunk.
        ffi::lua_pushvalue(l, -2);
        if let Err(e) = ffi::pcall(l, 0, 0) {
            ffi::lua_settop(l, top);
            return Err(e.into());
        }
        ffi::lua_getfield(l, env, c"HarvestDB".as_ptr());
        if ffi::lua_type(l, -1) != LUA_TTABLE {
            ffi::lua_settop(l, top);
            return Err("missing HarvestDB table".into());
        }
        ffi::lua_replace(l, top + 1);
        ffi::lua_settop(l, top + 1);
        Ok(top + 1)
    }
}

/// Verify journal and external chunk copies; leaves `prefix` table on stack and returns `cut`.
unsafe fn journal(l: *mut lua_State, db_idx: c_int, dir: &Path) -> Result<(c_int, u32)> {
    unsafe {
        let top = ffi::lua_gettop(l);
        let db = ffi::abs_index(l, db_idx);
        let install = get_field_string(l, db, c"install")?;
        if install.is_empty()
            || !install
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        {
            return Err("invalid Harvest install".into());
        }
        let seq = get_field_u32(l, db, c"seq")?;
        let chunks = push_field_table(l, db, c"chunks")?;
        ffi::lua_newtable(l);
        let copies = ffi::lua_gettop(l);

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
                    ffi::lua_settop(l, top);
                    return Err("ambiguous chunk or copy past the journal".into());
                }
                wowsim_core::record::file(&path);
                let raw = fs::read_to_string(path)?;
                ffi::lua_rawgeti(l, chunks, n as c_int);
                if let Some(saved) = ffi::read_bytes(l, -1)
                    && saved != raw.as_bytes()
                {
                    ffi::lua_settop(l, top);
                    return Err(format!("conflicting copies of chunk {n}").into());
                }
                ffi::lua_pop(l, 1);
                ffi::push_str(l, &raw);
                ffi::lua_rawseti(l, copies, n as c_int);
            }
        }
        let mut cut = 0u32;
        while cut < seq {
            ffi::lua_rawgeti(l, copies, (cut + 1) as c_int);
            let present = ffi::lua_type(l, -1) != LUA_TNIL;
            ffi::lua_pop(l, 1);
            if !present {
                break;
            }
            cut += 1;
        }
        ffi::load_chunk(l, include_bytes!("verify.lua"), "@verify.lua")?;
        ffi::lua_pushvalue(l, db);
        ffi::lua_pushvalue(l, copies);
        ffi::lua_pushnumber(l, cut as f64);
        if let Err(e) = ffi::pcall(l, 3, 1) {
            ffi::lua_settop(l, top);
            return Err(e.into());
        }
        if ffi::lua_type(l, -1) != LUA_TTABLE {
            ffi::lua_settop(l, top);
            return Err("verify.lua did not return a table".into());
        }
        ffi::lua_replace(l, top + 1);
        ffi::lua_settop(l, top + 1);
        Ok((top + 1, cut))
    }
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

unsafe fn prune(
    l: *mut lua_State,
    home: &Path,
    save: &Path,
    original: &[u8],
    db_idx: c_int,
    prefix_idx: c_int,
) -> Result<()> {
    unsafe {
        let top = ffi::lua_gettop(l);
        let db = ffi::abs_index(l, db_idx);
        let prefix = ffi::abs_index(l, prefix_idx);
        let dir = home.join("harvest");
        let cut = get_field_u32(l, prefix, c"seq")?;
        let chunks = push_field_table(l, db, c"chunks")?;
        let count = table_pair_count(l, chunks);
        for n in 1..=cut {
            ffi::lua_pushnil(l);
            ffi::lua_rawseti(l, chunks, n as c_int);
        }
        let data = save_bytes("HarvestDB", l, db)?;
        let restored = match read_save(l, &data) {
            Ok(idx) => idx,
            Err(e) => {
                ffi::lua_settop(l, top);
                return Err(e);
            }
        };
        let (after, available) = match journal(l, restored, &dir) {
            Ok(v) => v,
            Err(e) => {
                ffi::lua_settop(l, top);
                return Err(e);
            }
        };
        if available != cut {
            ffi::lua_settop(l, top);
            return Err("copied prefix changed before prune".into());
        }
        ffi::load_chunk(l, include_bytes!("same.lua"), "@same.lua")?;
        if let Err(e) = ffi::pcall(l, 0, 1) {
            ffi::lua_settop(l, top);
            return Err(e.into());
        }
        let same = ffi::lua_gettop(l);
        for (a, b) in [(db, restored), (prefix, after)] {
            ffi::lua_pushvalue(l, same);
            ffi::lua_pushvalue(l, a);
            ffi::lua_pushvalue(l, b);
            if let Err(e) = ffi::pcall(l, 2, 0) {
                ffi::lua_settop(l, top);
                return Err(e.into());
            }
        }
        let kept = table_pair_count(l, chunks);
        ffi::lua_settop(l, top);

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
            if fs::read(&backup)? != original
                || fs::read(&part)? != data
                || fs::read(save)? != original
            {
                return Err("prune verification failed or Harvest.lua changed".into());
            }
            fs::rename(&part, save)?;
            Ok(())
        })();
        if swapped.is_err() {
            let _ = fs::remove_file(&part);
        }
        swapped?;
        println!(
            "Pruned {} chunks from Harvest.lua ({kept} kept)",
            count - kept
        );
        Ok(())
    }
}

/// A headless client of `full_version` whose addon manager knows `root` and `extra`, with
/// `saves` as their SavedVariables files.
fn client(
    maps: BTreeMap<u32, Map>,
    full_version: &str,
    root: &Path,
    extra: &[PathBuf],
    saves: BTreeMap<String, Vec<u8>>,
) -> Result<Simulator> {
    let (version, build) = full_version.rsplit_once('.').ok_or("missing client build")?;
    let mut sim = pack::load_headless(maps)?;
    let l = sim.raw_state();
    unsafe {
        ffi::load_chunk(
            l,
            b"local v,b=...; function GetBuildInfo() return v,b end",
            "@build_info",
        )?;
        ffi::push_str(l, version);
        ffi::push_str(l, build);
        ffi::pcall(l, 2, 0)?;
    }
    sim.manage_addons(root, extra, saves)?;
    Ok(sim)
}

pub(super) fn run(root: &Path, args: Vec<String>) -> Result<()> {
    let [mode, home, addons, save, full_version] = args.as_slice() else {
        return Err("expected mode, companion data, AddOns, Harvest.lua and client version".into());
    };
    if !matches!(mode.as_str(), "status" | "build" | "prune") {
        return Err("invalid mode".into());
    }
    let home = Path::new(home);
    let addons = Path::new(addons);
    let save = Path::new(save);
    let build = full_version.rsplit_once('.').ok_or("missing client build")?.1;
    wowsim_core::record::file(save);
    let original = fs::read(save)?;
    // Two clients, so each runs the game's order (files, save, ADDON_LOADED): the first is
    // Harvest with no save, whose code checks the journal read from the player's save as data;
    // the second starts from the copied prefix that check gives as Harvest's save.
    let mut verifier = client(BTreeMap::new(), full_version, root, &[], BTreeMap::new())?;
    verifier.load_addon("Harvest")?;
    let v = verifier.raw_state();
    let (db, prefix, cut) = unsafe {
        let db = read_save(v, &original)?;
        let store = home.join("harvest");
        let (prefix, cut) = journal(v, db, &store)?;
        let seq = get_field_u32(v, db, c"seq")?;
        let chunks = push_field_table(v, db, c"chunks")?;
        let count = table_pair_count(v, chunks);
        ffi::lua_pop(v, 1);
        println!("build={build} journal_chunks={seq} sv_chunks={count} copied_through={cut}");
        (db, prefix, cut)
    };
    if mode == "status" {
        return Ok(());
    }
    if cut == 0 {
        return Err("no complete copied prefix".into());
    }
    let harvest = unsafe { save_bytes("HarvestDB", v, prefix)? };
    // A build stages the archive's folder before the client starts, since the addon list is
    // fixed at startup; its data is written once the fold has made it.
    fs::create_dir_all(addons)?;
    let stage = addons.join(format!(".Harvest-stage-{}", process::id()));
    fs::create_dir(&stage)?;
    let result = (|| -> Result<()> {
        let archive = stage.join(NAME);
        let checklist_toc = root.join("Harvest_Checklist/Harvest_Checklist.toc");
        wowsim_core::record::file(&checklist_toc);
        let interface = fs::read_to_string(checklist_toc)?;
        let interface = interface
            .lines()
            .find(|s| s.starts_with("## Interface:"))
            .ok_or("missing TOC interface")?;
        fs::create_dir(&archive)?;
        fs::write(
            archive.join("Harvest_Archive.toc"),
            format!(
                "{interface}\n## Title: Harvest: Personal Archive\n## Group: WowCompanion\n\nArchive.lua\n"
            ),
        )?;
        let maps = load_maps(&home.join("gamedata").join(full_version))?;
        let mut sim = client(
            maps,
            full_version,
            root,
            std::slice::from_ref(&archive),
            BTreeMap::from([("Harvest".to_owned(), harvest)]),
        )?;
        sim.load_addon("Harvest_Checklist")?;
        let l = sim.raw_state();
        let (data, check_idx) = unsafe {
            ffi::load_chunk(l, include_bytes!("same.lua"), "@same.lua")?;
            ffi::pcall(l, 0, 1)?;
            ffi::load_chunk(l, include_bytes!("fold.lua"), "@fold.lua")?;
            ffi::lua_insert(l, -2); // put fold chunk below `same` arg
            ffi::pcall(l, 1, 2)?; // returns (checkpoint, check)
            let check_idx = ffi::lua_gettop(l);
            let checkpoint_idx = check_idx - 1;
            let data = save_bytes("HarvestArchiveDB", l, checkpoint_idx)?;
            (data, check_idx)
        };
        fs::write(archive.join("Archive.lua"), data)?;
        sim.load_addon(NAME)?;
        let (before, after) = unsafe {
            ffi::lua_pushvalue(l, check_idx);
            ffi::pcall(l, 0, 2)?;
            let before = ffi::arg_string(l, -2)?;
            let after = ffi::arg_string(l, -1)?;
            ffi::lua_pop(l, 2);
            (before, after)
        };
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
        fs::remove_dir_all(&stage)?
    }
    result?;
    if mode == "prune" {
        require_closed()?;
        unsafe { prune(v, home, save, &original, db, prefix)? };
    }
    Ok(())
}

#[test]
fn prune_only_verified_copies() -> Result<()> {
    let mut sim = pack::load_headless(BTreeMap::new())?;
    sim.exec_named(
        include_str!("../../../../../addon/Harvest/Model.lua"),
        "@Model.lua",
    )?;
    let l = sim.raw_state();
    unsafe {
        ffi::load_chunk(
            l,
            br#"
        local m = {install="A", generation="G", bytes=0, roots={}}
        local chunks = {}
        for i=1,2 do
            local s = "0 session install=A time="..i.."\n1 count"
            chunks[i] = s
            Harvest.Model.Commit(m,i,#s,Harvest.Model.Digest(s))
        end
        return {install="A", seq=2, on=true, chunks=chunks, manifest=m}
    "#,
            "@test_db",
        )?;
        ffi::pcall(l, 0, 1)?;
        let db = ffi::lua_gettop(l);

        let home = std::env::temp_dir().join(format!("harvest-prune-{}", process::id()));
        if home.exists() {
            fs::remove_dir_all(&home)?;
        }
        fs::create_dir(&home)?;
        let save = home.join("Harvest.lua");
        let store = home.join("harvest");
        fs::create_dir_all(store.join("A"))?;
        let original = save_bytes("HarvestDB", l, db)?;
        fs::write(&save, &original)?;
        let first = store.join("A/1.txt");
        let chunks = push_field_table(l, db, c"chunks")?;
        ffi::lua_rawgeti(l, chunks, 1);
        let chunk1 = ffi::arg_string(l, -1)?;
        ffi::lua_pop(l, 1);
        fs::write(&first, &chunk1)?;

        let (prefix, cut) = journal(l, db, &store)?;
        assert_eq!(cut, 1);
        fs::remove_file(&first)?;
        let saved_db = read_save(l, &original)?;
        assert!(prune(l, &home, &save, &original, saved_db, prefix).is_err());
        ffi::lua_pop(l, 1);
        assert_eq!(fs::read(&save)?, original);

        fs::write(&first, &chunk1)?;
        fs::write(&save, b"HarvestDB = {}")?;
        let saved_db = read_save(l, &original)?;
        assert!(prune(l, &home, &save, &original, saved_db, prefix).is_err());
        ffi::lua_pop(l, 1);
        assert!(!save.with_extension("lua.part").exists());

        fs::remove_dir_all(home.join("backups/harvest-prune"))?;
        fs::write(&save, &original)?;
        prune(l, &home, &save, &original, db, prefix)?;

        let pruned = read_save(l, &fs::read(&save)?)?;
        let kept = push_field_table(l, pruned, c"chunks")?;
        ffi::lua_rawgeti(l, kept, 1);
        let has1 = ffi::lua_type(l, -1) != LUA_TNIL;
        ffi::lua_pop(l, 1);
        ffi::lua_rawgeti(l, kept, 2);
        let has2 = ffi::lua_type(l, -1) != LUA_TNIL;
        ffi::lua_pop(l, 1);
        assert!(!has1 && has2);
        ffi::lua_getfield(l, pruned, c"on".as_ptr());
        assert!(ffi::lua_toboolean(l, -1) != 0);
        ffi::lua_pop(l, 1);

        let backup = fs::read_dir(home.join("backups/harvest-prune"))?
            .next()
            .unwrap()?;
        assert_eq!(fs::read(backup.path())?, original);
        fs::remove_dir_all(home)?;
    }
    Ok(())
}
