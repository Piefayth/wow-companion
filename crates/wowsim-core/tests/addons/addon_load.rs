use super::fixtures::{addon, install, signatures, simulator, spec};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    env,
    ffi::c_int,
    fs,
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};
use wowsim_core::{
    lua_ffi::{self as ffi, LUA_GLOBALSINDEX, Result, lua_State},
    vm::Simulator,
};

fn selected(chain: &[&str], settings: &str) -> Result<Value> {
    let mut specs = json!({});
    for name in chain {
        specs[*name] = spec(addon(), name)?
    }
    for line in settings.lines() {
        let (name, state) = line.split_once(':').unwrap();
        specs[name]["enabled"] = json!(state.trim() == "enabled");
    }
    Ok(specs)
}

#[test]
fn dependencies() -> Result<()> {
    let chain = [
        "WowCompanion",
        "WowCompanion_Travel",
        "WowCompanion_Walk1",
        "WowCompanion_Walk1_1",
    ];
    for state in ["disabled", "enabled"] {
        let mut sim = simulator()?;
        let specs = selected(&chain, &format!("WowCompanion_Walk1: {state}\n"))?;
        install(&mut sim, &specs)?;
        sim.call_host_chunk_json(
            include_str!("load_all/dependencies.lua"),
            "@dependencies",
            &json!([chain, state == "enabled"]),
        )?;
    }
    Ok(())
}

#[test]
fn published_values_and_walk_reload() -> Result<()> {
    let mut sim = simulator()?;
    install(
        &mut sim,
        &selected(
            &[
                "WowCompanion",
                "WowCompanion_Travel",
                "WowCompanion_Walk0",
                "WowCompanion_Walk1",
                "WowCompanion_Walk1_1",
            ],
            "WowCompanion_Walk1: disabled",
        )?,
    )?;
    sim.exec_host(
        concat!(
            r#"
        EVENTS, FRAMES, UPDATERS, HOOKS, BORN, HOOKED = {}, {}, {}, {}, 0, 0
        function time() return 0 end
        snapshot=(function()
    "#,
            include_str!("load_all/published.lua"),
            "\nend)()"
        ),
        "@published",
    )?;
    sim.exec_host(include_str!("load_all/publication.lua"), "@publication")?;
    let link = fs::read_to_string(addon().join("WowCompanion_Link/Link.lua"))?;
    let dev = link
        .split_once("-- dev_load >>>")
        .unwrap()
        .1
        .split_once('\n')
        .unwrap()
        .1
        .split_once("-- <<< dev_load")
        .unwrap()
        .0;
    let sources = json!({
        "walk":fs::read_to_string(addon().join("WowCompanion_Travel/Walk.lua"))?,
        "map":fs::read_to_string(addon().join("WowCompanion_Walk0/Map.lua"))?,
        "dev":dev,"check":include_str!("load_all/devcheck.lua")
    });
    sim.call_host_chunk_json(include_str!("load_all/again.lua"), "@again", &sources)
}

fn driver() -> Result<Simulator> {
    let mut sim = simulator()?;
    sim.exec_host(
        concat!(
            r#"
        HUNG,FIRSTERR,GREW,WORK={},{},{},{}
        CPU_MS,WORK_INSTRUCTIONS=debugprofilestop,debug.instructions
        WATCHDOG,HEAPLIMIT=3000*131072,2500*1024
        function FAULTS() return 0 end
        local poll=(function()
    "#,
            include_str!("load_all/drive.lua"),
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

#[test]
fn coroutine_watchdog() -> Result<()> {
    driver()?.exec(
        r#"
        WATCHDOG=20000
        local job = coroutine.create(function()
            coroutine.yield()
            for i = 1, WATCHDOG * 2 do end
        end)
        assert(coroutine.resume(job))
        RUN("background", "test", function()
            resumed, why = coroutine.resume(job)
        end)
        assert(resumed == false and why:find("WATCHDOG: background", 1, true), why)
        assert(#HUNG == 1 and HUNG[1]:match("^background"))
    "#,
    )
}

unsafe extern "C-unwind" fn read(l: *mut lua_State) -> c_int {
    unsafe {
        ffi::callback(l, |l| {
            let path = ffi::arg_string(l, 1)?;
            match fs::read(&path) {
                Ok(bytes) => {
                    ffi::push_bytes(l, bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes))
                }
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(0),
                Err(e) => return Err(format!("{path}: {e}")),
            }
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
        let bytes = fs::read(path)?;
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

fn client_names() -> Result<Value> {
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

fn reload(root: &Path, window: Option<String>, ui: impl FnOnce() -> Result<Value>) -> Result<Value> {
    let mut sim = driver()?;
    let mut specs = json!({});
    if window.is_some() {
        specs["WowCompanion_Window"] =
            json!({"files":["Window.lua"],"meta":{},"requires":[],"optional":[]});
    } else {
        for dir in fs::read_dir(root)? {
            let name = dir?.file_name().to_string_lossy().into_owned();
            if root.join(&name).join(format!("{name}.toc")).is_file() {
                specs[&name] = spec(root, &name)?;
            }
        }
    }
    install(&mut sim, &specs)?;
    sim.call_host_chunk_json(
        "local names=... Blizzard,KnownMethods=names[1],names[2]",
        "@ui",
        &ui()?,
    )?;
    unsafe {
        let l = sim.raw_state();
        ffi::set_field_cfunc(l, LUA_GLOBALSINDEX, c"Read", read);
        ffi::lua_pushcfunction(l, ffi::luaopen_os);
        ffi::push_str(l, "os");
        ffi::pcall(l, 1, 0)?;
    }
    sim.exec_host(include_str!("load_all/client.lua"), "@client")?;
    sim.call_host_chunk_json(
        concat!(
            r#"
        PLAYER,REALM="Kaelor","Nightslayer"
        MAP,PX,PY,UIMAPS=1454,.793,.310,{}
        CLIENT_VERSION,CLIENT_BUILD="1.60.1","0"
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
            include_str!("load_all/stand_in.lua"),
            r#"
        end)(api,known,Blizzard)
        Enum.CompressionMethod={Deflate=0,Zlib=1,Gzip=2}
        Tick=(function()
    "#,
            include_str!("load_all/tick.lua"),
            "\nend)()"
        ),
        "@stand_in",
        &json!(signatures()),
    )?;
    sim.exec_named(
        concat!(
            "function Fixture()\n",
            include_str!("../../src/fixtures.lua"),
            "\nend"
        ),
        "@fixtures/Harvest.lua",
    )?;
    sim.eval_json(
        include_str!("load_all/reload.lua"),
        "@reload",
        &json!([root, if window.is_some() { 2 } else { 3600 }, window]),
    )
}

#[test]
fn reload_regressions() -> Result<()> {
    let measure = |file, event, frame| {
        reload(
            addon(),
            Some(format!(
                r#"
        local function work(n)
            local s = 0
            for i = 1, n do s = s + i end
        end
        work({file})
        local big, small = CreateFrame("Frame"), CreateFrame("Frame")
        for _, f in ipairs({{big, small}}) do f:RegisterEvent("PLAYER_ENTERING_WORLD") end
        big:SetScript("OnEvent", function() work(200000) end)
        small:SetScript("OnEvent", function() work({event}) end)
        small:SetScript("OnUpdate", function() work(FRAMENO == 1 and 10 or {frame}) end)
    "#
            )),
            || Ok(json!([{}, {}])),
        )
    };
    let clean = measure(0, 0, 0)?;
    for (head, metric, handler) in [
        (
            measure(1000000, 0, 0)?,
            "load WowCompanion_Window/Window.lua",
            None,
        ),
        (
            measure(0, 100000, 0)?,
            "PLAYER_ENTERING_WORLD",
            Some("PLAYER_ENTERING_WORLD on "),
        ),
        (measure(0, 0, 1)?, "frames", Some("OnUpdate of ")),
    ] {
        for peak in ["peak_frame", "peak_handler", "peak_event"] {
            assert_eq!(head[peak], clean[peak], "{peak}")
        }
        assert_ne!(head[metric], clean[metric], "missing delta {metric}");
        if let Some(key) = handler {
            assert!(
                head.as_object()
                    .unwrap()
                    .iter()
                    .any(|(name, value)| name.starts_with(key) && value != &clean[name]),
                "missing delta {key}"
            );
        }
    }
    Ok(())
}

// A second path to exactly the same tree, including lazy map packs. No developer
// privileges are needed for a local directory junction on Windows.
struct Checkout(PathBuf);
impl Drop for Checkout {
    fn drop(&mut self) {
        let _ = fs::remove_file(self.0.join("metrics.json"));
        #[cfg(windows)]
        let _ = fs::remove_dir(self.0.join("addon"));
        #[cfg(unix)]
        let _ = fs::remove_file(self.0.join("addon"));
        let _ = fs::remove_dir(&self.0);
    }
}

impl Checkout {
    fn new() -> Result<Self> {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join(format!("target/other checkout {}", std::process::id()));
        fs::create_dir_all(dir.parent().unwrap())?;
        fs::create_dir(&dir)?;
        let checkout = Self(dir);
        #[cfg(windows)]
        {
            let result = Command::new("cmd.exe")
                .current_dir(&checkout.0)
                .args(["/d", "/c", "mklink", "/j", "addon", r"..\..\..\..\addon"])
                .stdout(Stdio::null())
                .status()?;
            assert!(result.success(), "{result:?}");
        }
        #[cfg(unix)]
        std::os::unix::fs::symlink(addon(), checkout.0.join("addon"))?;
        Ok(checkout)
    }
}

#[test]
fn load_all() -> Result<()> {
    const OTHER: &str = "WOWSIM_RELOAD_CHECKOUT";
    if let Some(dir) = env::var_os(OTHER) {
        let dir = PathBuf::from(dir);
        let metrics = reload(&dir.join("addon"), None, || {
            Ok(serde_json::from_str(&io::read_to_string(io::stdin())?).unwrap())
        })?;
        fs::write(dir.join("metrics.json"), metrics.to_string())?;
        return Ok(());
    }
    // Scan the client once while both processes read their own addon manifests.
    let ui = std::thread::spawn(client_names);
    let checkout = Checkout::new()?;
    let mut child = Command::new(env::current_exe()?)
        .env(OTHER, &checkout.0)
        .stdin(Stdio::piped())
        .args(["--exact", "addon_load::load_all"])
        .spawn()?;
    let here = reload(addon(), None, || {
        let names = ui.join().unwrap()?;
        child
            .stdin
            .take()
            .unwrap()
            .write_all(&serde_json::to_vec(&names).unwrap())?;
        Ok(names)
    });
    let status = child.wait()?;
    let here = here?;
    assert!(status.success(), "{status}");
    for key in [
        "peak_frame",
        "peak_handler",
        "peak_event",
        "frames",
        "saved fixtures/Harvest",
        "load WowCompanion_Window/Window.lua",
        "PLAYER_ENTERING_WORLD",
    ] {
        assert!(here[key].as_u64().unwrap() > 0, "{key}");
    }
    let other: Value = serde_json::from_slice(&fs::read(checkout.0.join("metrics.json"))?).unwrap();
    let metrics = here.as_object().unwrap();
    assert_eq!(metrics.len(), other.as_object().unwrap().len());
    for (key, value) in metrics {
        assert_eq!(Some(value), other.get(key), "{key}");
    }
    Ok(())
}
