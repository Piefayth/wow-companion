use super::{addon, install, signatures, spec};
use crate::{
    lua_ffi::{self as ffi, LUA_GLOBALSINDEX, Result, lua_State},
    vm::Simulator,
};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    ffi::c_int,
    fs,
    path::{Path, PathBuf},
};

#[cfg(windows)]
fn faults() -> std::io::Result<u32> {
    use windows_sys::Win32::System::{
        ProcessStatus::{K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS},
        Threading::GetCurrentProcess,
    };
    let size = size_of::<PROCESS_MEMORY_COUNTERS>() as u32;
    let mut counters = PROCESS_MEMORY_COUNTERS {
        cb: size,
        ..Default::default()
    };
    // The pseudo-handle is borrowed and the output buffer matches the supplied size.
    if unsafe { K32GetProcessMemoryInfo(GetCurrentProcess(), &mut counters, size) } == 0 {
        return Err(std::io::Error::last_os_error());
    }
    Ok(counters.PageFaultCount)
}

unsafe extern "C-unwind" fn page_faults(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            #[cfg(windows)]
            let count = faults().map_err(|e| e.to_string())?;
            #[cfg(not(windows))]
            let count = 0;
            ffi::lua_pushnumber(l, count as f64);
            Ok(1)
        })
    }
}

pub fn driver() -> Result<Simulator> {
    let mut sim = Simulator::runtime(
        crate::tree::Tree::new(1280, 800, crate::text::Fonts::default()),
        crate::assets::Assets::default(),
    )?;
    unsafe {
        ffi::set_field_cfunc(sim.raw_state(), LUA_GLOBALSINDEX, c"FAULTS", page_faults);
    }
    sim.exec_host(
        concat!(
            r#"
        HUNG,FIRSTERR,GREW,WORK={},{},{},{}
        WORK_INSTRUCTIONS=debug.instructions
        os={date=os.date,time=os.time}
        dofile,loadfile=nil,nil
        WATCHDOG,HEAPLIMIT=3000*131072,2500*1024
        local poll=(function()
    "#,
            include_str!("../../tests/addons/load_all/drive.lua"),
            r#"
        end)()
        debug.sethook(poll,"",20000)
        for _,key in ipairs({"create","wrap"}) do
            local make=coroutine[key]
            coroutine[key]=function(fn)
                return make(function(...)
                    debug.sethook(poll,"",20000)
                    return fn(...)
                end)
            end
        end
    "#
        ),
        "@driver",
    )?;
    Ok(sim)
}

unsafe extern "C-unwind" fn read(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let mut path = PathBuf::from(ffi::arg_string(l, 1)?);
            let rel = if ffi::lua_gettop(l) == 2 {
                let rel = ffi::arg_string(l, 2)?;
                path.push(&rel);
                Some(rel)
            } else {
                None
            };
            let bytes = match crate::record::read_addon(&path) {
                Ok(bytes) => bytes,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(0),
                Err(e) => return Err(format!("{}: {e}", path.display())),
            };
            if let Some(rel) = rel
                && let Some(root) = std::env::var_os("WC_COVERAGE_ROOT")
            {
                let source = crate::boot::coverage_source()
                    .map_err(|e| e.0)?
                    .join("addon")
                    .join(&rel);
                if source.is_file()
                    && fs::canonicalize(source).ok() == fs::canonicalize(&path).ok()
                {
                    let bytes = fs::read(Path::new(&root).join("chunks").join(rel))
                        .map_err(|e| e.to_string())?;
                    ffi::push_bytes(l, &bytes);
                    return Ok(1);
                }
            }
            ffi::push_bytes(l, bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes));
            Ok(1)
        })
    }
}

fn interface() -> Result<PathBuf> {
    let root = addon().parent().unwrap();
    let rel = "docs/wow-ui-source/Interface";
    if root.join(rel).is_dir() {
        return Ok(root.join(rel));
    }
    let dotgit = root.join(".git");
    let git = if dotgit.is_file() {
        root.join(
            fs::read_to_string(dotgit)?
                .trim()
                .strip_prefix("gitdir: ")
                .unwrap(),
        )
    } else {
        dotgit
    };
    let common = if git.join("commondir").is_file() {
        git.join(fs::read_to_string(git.join("commondir"))?.trim())
            .canonicalize()?
    } else {
        let objects = fs::read_to_string(git.join("objects/info/alternates"))?;
        Path::new(objects.lines().next().unwrap())
            .parent()
            .unwrap()
            .to_owned()
    };
    Ok(common.parent().unwrap().join(rel))
}

type Names = BTreeMap<String, &'static str>;
type Methods = BTreeMap<String, bool>;

fn collect_ui(entry: fs::DirEntry, globals: &mut Names, known: &mut Methods) -> Result<()> {
    let path = entry.path();
    if entry.file_type()?.is_dir() {
        for entry in fs::read_dir(path)? {
            collect_ui(entry?, globals, known)?;
        }
    } else if path.extension().is_some_and(|s| s == "lua") {
        let bytes = crate::record::read_addon(&path)?;
        for line in String::from_utf8_lossy(&bytes).lines() {
            if let Some(rest) = line.trim_start().strip_prefix("function ") {
                if let Some((name, _)) = rest.split_once('(') {
                    if let Some((_, method)) = name.split_once(':') {
                        known.insert(method.trim().into(), true);
                    } else if line.starts_with("function ") && !name.contains('.') {
                        globals.insert(name.trim().into(), "function");
                    }
                }
            } else if let Some((name, rhs)) = line.split_once('=') {
                let name = name.trim_end();
                if !name.is_empty()
                    && name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
                    && ["{", "CreateFromMixins", "Mixin(", "CreateAndInitFromMixin"]
                        .iter()
                        .any(|p| rhs.trim_start().starts_with(p))
                {
                    globals.entry(name.into()).or_insert("table");
                }
            }
        }
    }
    Ok(())
}

pub fn client_maps(build: Option<&str>) -> Result<Value> {
    let version = match build {
        Some(b) => b.to_owned(),
        None => crate::installation::build()
            .map_err(|e| ffi::Error(e.to_string()))?
            .version,
    };
    let dir = crate::installation::gamedata(&version).map_err(|e| ffi::Error(e.to_string()))?;
    let maps = crate::installation::load_maps(&dir).map_err(|e| ffi::Error(e.to_string()))?;
    let mut data = json!({});
    for (id, m) in maps {
        let mut entry = json!({"name":m.name,"parent":m.parent,"type":m.kind});
        if let Some((instance, [left, right, bottom, top])) = m.bounds {
            entry["inst"] = json!(instance);
            entry["left"] = json!(left);
            entry["right"] = json!(right);
            entry["bottom"] = json!(bottom);
            entry["top"] = json!(top);
        }
        data[id.to_string()] = entry;
    }
    Ok(data)
}

pub fn client_names() -> Result<Value> {
    let dirs = std::sync::Mutex::new(fs::read_dir(interface()?.join("AddOns"))?);
    let mut globals = Names::new();
    let mut known = Methods::new();
    std::thread::scope(|scope| -> Result<()> {
        let mut readers = Vec::new();
        for _ in 0..std::thread::available_parallelism()?.get() {
            readers.push(scope.spawn(|| -> Result<_> {
                let mut names = Names::new();
                let mut methods = Methods::new();
                loop {
                    let Some(dir) = dirs.lock().unwrap().next() else {
                        break;
                    };
                    collect_ui(dir?, &mut names, &mut methods)?;
                }
                Ok((names, methods))
            }));
        }
        for reader in readers {
            let (names, methods) = reader.join().unwrap()?;
            for (name, kind) in names {
                if kind == "function" {
                    globals.insert(name, kind);
                } else {
                    globals.entry(name).or_insert(kind);
                }
            }
            known.extend(methods);
        }
        Ok(())
    })?;
    Ok(json!([globals, known]))
}

pub fn catalogue(root: &Path) -> Result<Value> {
    let mut specs = json!({});
    for dir in fs::read_dir(root)? {
        let name = dir?.file_name().to_string_lossy().into_owned();
        if root.join(&name).join(format!("{name}.toc")).is_file() {
            specs[&name] = spec(root, &name)?;
        }
    }
    Ok(specs)
}

pub fn run(
    specs: Value,
    config: &Value,
    ui: impl FnOnce() -> Result<Value>,
) -> Result<(Simulator, Value)> {
    let mut sim = driver()?;
    install(&mut sim, &specs)?;
    sim.call_host_chunk_json(
        r#"
        local a=...
        PLAYER,REALM=a.player,a.realm
        MAP,PX,PY,UIMAPS=1454,.793,.310,{}
        CLIENT_VERSION,CLIENT_BUILD=a.version,a.build
        for k,v in pairs(a.maps or {}) do UIMAPS[tonumber(k)]=v end
    "#,
        "@config",
        config,
    )?;
    sim.call_host_chunk_json(
        "local names=... Blizzard,KnownMethods=names[1],names[2]",
        "@ui",
        &ui()?,
    )?;
    unsafe {
        let l = sim.raw_state();
        ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"Read", read);
    }
    sim.exec_host(
        include_str!("../../tests/addons/load_all/client.lua"),
        "@client",
    )?;
    sim.call_host_chunk_json(
        concat!(
            r#"
        local api,known={},KnownMethods
        for label in (...):gmatch("([^\n]+)") do
            local name,member=label:match("^([%w_]+)[.:]?([%w_]*)%(")
            if name then
                known[member=="" and name or member]=true
                if member=="" then api[name]=true
                elseif label:find(".",1,true)==#name+1 then
                    api[name]=api[name] or {}
                    api[name][member]=true
                end
            end
        end
        (function(...)
    "#,
            include_str!("../../tests/addons/load_all/stand_in.lua"),
            r#"
        end)(api,known,Blizzard)
        Enum.CompressionMethod={Deflate=0,Zlib=1,Gzip=2}
        Tick=(function()
    "#,
            include_str!("../../tests/addons/load_all/tick.lua"),
            "\nend)()"
        ),
        "@stand_in",
        &json!(signatures()),
    )?;
    sim.exec_named(
        concat!(
            "function Fixture()\n",
            include_str!("../fixtures.lua"),
            "\nend"
        ),
        "@fixtures/Harvest.lua",
    )?;
    if config["again"].is_array() {
        let link = crate::record::read_addon_string(&addon().join("WowCompanion_Link/Link.lua"))?;
        let dev = link
            .split_once("-- dev_load >>>")
            .and_then(|p| p.1.split_once('\n'))
            .and_then(|p| p.1.split_once("-- <<< dev_load"))
            .ok_or_else(|| ffi::Error("missing dev_load block".into()))?
            .0;
        sim.exec_host(
            &format!("local handlers={{}}\n{dev}\nDEV_LOAD_AGAIN=runFile"),
            "@dev_load",
        )?;
        sim.exec_host(
            concat!(
                "local snapshot=(function()\n",
                include_str!("../../tests/addons/load_all/published.lua"),
                "\nend)()\n",
                "local function probes()\n",
                include_str!("../../tests/addons/load_all/devcheck.lua"),
                "\nend\n",
                include_str!("again.lua")
            ),
            "@again",
        )?;
    }
    crate::boot::setup_coverage(&mut sim)?;
    sim.exec_host(
        &format!("debug.getregistry().settle=(function()\n{}\nend)()", crate::SETTLE_LUA),
        "@settle.lua",
    )?;
    let metrics = sim.eval_json(include_str!("reload.lua"), "@reload", config)?;
    Ok((sim, metrics))
}
