use super::fixtures::{addon, install, simulator, spec};
use serde_json::{Value, json};
use std::{
    env, fs,
    io::{self, Write},
    path::{Path, PathBuf},
    process::{Command, Stdio},
};
use wowsim_core::{
    lua_ffi::Result,
    offline::reload::{catalogue, client_maps, client_names, driver, run},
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
    let link = wowsim_core::record::read_addon_string(&addon().join("WowCompanion_Link/Link.lua"))?;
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
        "walk":wowsim_core::record::read_addon_string(&addon().join("WowCompanion_Travel/Walk.lua"))?,
        "map":wowsim_core::record::read_addon_string(&addon().join("WowCompanion_Walk0/Map.lua"))?,
        "dev":dev,"check":include_str!("load_all/devcheck.lua")
    });
    sim.call_host_chunk_json(include_str!("load_all/again.lua"), "@again", &sources)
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

fn reload(
    root: &Path,
    window: Option<String>,
    maps: Option<Value>,
    ui: impl FnOnce() -> Result<Value>,
) -> Result<Value> {
    let specs = if window.is_some() {
        json!({"WowCompanion_Window":{"files":["Window.lua"],"meta":{},"requires":[],"optional":[]}})
    } else {
        catalogue(root)?
    };
    let mut config = json!({"root":root,"window":window,"open":"home",
        "player":"Kaelor","realm":"Nightslayer","version":"1.60.1","build":"0"});
    if let Some(maps) = maps {
        config["maps"] = maps;
    }
    if window.is_some() {
        config["frames"] = json!(2);
    } else {
        config["settle"] = json!(3600);
    }
    run(specs, &config, ui).map(|(_, metrics)| metrics)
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
            None,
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
        let mut input: Value = serde_json::from_str(&io::read_to_string(io::stdin())?).unwrap();
        let maps = input["maps"].take();
        let names = input["names"].take();
        let metrics = reload(&dir.join("addon"), None, Some(maps), || Ok(names))?;
        fs::write(dir.join("metrics.json"), metrics.to_string())?;
        return Ok(());
    }
    // Scan the client once while both processes read their own addon manifests.
    let ui = std::thread::spawn(|| -> Result<(Value, Value)> { Ok((client_names()?, client_maps(None)?)) });
    let checkout = Checkout::new()?;
    let mut child = Command::new(env::current_exe()?)
        .env(OTHER, &checkout.0)
        .stdin(Stdio::piped())
        .args(["--exact", "addon_load::load_all"])
        .spawn()?;
    let (names, maps) = ui.join().unwrap()?;
    child
        .stdin
        .take()
        .unwrap()
        .write_all(&serde_json::to_vec(&json!({"names": names, "maps": maps})).unwrap())?;
    let here = reload(addon(), None, Some(maps), || Ok(names));
    let status = child.wait()?;
    let here = here?;
    assert!(status.success(), "{status}");
    for key in [
        "peak_frame",
        "peak_handler",
        "peak_event",
        "frames",
        "settled_frame",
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
