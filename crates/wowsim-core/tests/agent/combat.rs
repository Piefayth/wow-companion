use super::*;
#[path = "../shared/platform.rs"]
mod platform;
fn window(locked: bool) -> Game {
    let mut g = Game::from(platform::platform());
    g.run(&format!("START_LOCKDOWN={locked}"));
    g.kept();
    g.case("lockdown");
    g.run("SIM_SECURITY.guard()");
    g.files("", "Engine");
    g.case("engine");
    g.files("_Link", "Catalog Wire Link");
    g.case("link");
    g
}
fn load(g: &mut Game, conversations: bool) {
    g.files("", "Aim Background");
    g.styles();
    g.files(
        "",
        "ScrollBar Chart Lines MapView ItemNames LiveValue Nav Pages",
    );
    g.files("_Settings", "Rows SettingsPage");
    g.files("_Link", "Conversations CompanionSettings");
    g.files("", "Row PageChrome");
    g.files("_ToolPage", "ToolMouse ToolPage");
    g.files("", "Motion");
    g.files("_Window", "WindowStore FocusArt Drawer WindowKeys Window");
    g.files("_Panels", "PanelBuild Panel");
    g.files("_Agent", "AgentStore ItemView Transcript JobsModel Jobs");
    if conversations {
        g.files("_Agent", "Rename")
    }
    g.files("_Agent", "ConvMenu ConvList ChatTab");
}
fn no_refusals(g: &mut Game) {
    g.run(r#"assert(#SIM_REFUSED == 0, table.concat(SIM_REFUSED, "\n"))"#);
}
fn cold(g: &mut Game) {
    g.files("_Agent", "Agent");
    assert_eq!(g.eval(include_str!("cold.lua")), "ok")
}
#[test]
fn conversations() {
    let mut g = window(true);
    g.case("conversations");
    g.files("", "Board");
    load(&mut g, true);
    g.files("_Link", "Pad");
    cold(&mut g);
    g.case("tabs");
    no_refusals(&mut g);
}
#[test]
fn picker() {
    let mut g = window(true);
    g.run("WC.Board = { toastBoard = function() end, SetPoster = function() end } WC.Export = { Context = function() end, NoteForms = function() end } WC.Sandbox = { loadModules = function() end }");
    load(&mut g, false);
    cold(&mut g);
    assert_eq!(g.eval(include_str!("picker.lua")), "ok");
    no_refusals(&mut g);
}
#[test]
fn owner() {
    let mut g = window(false);
    load(&mut g, false);
    g.run("WC.Errands={}");
    g.files("_Errands", "ErrandsPages");
    assert_eq!(
        g.eval(concat!(include_str!("login.lua"), include_str!("tab.lua"))),
        "ok"
    );
    no_refusals(&mut g);
}
#[test]
fn transcript_in_combat() {
    let mut g = window(false);
    load(&mut g, false);
    g.case("transcript_combat");
    no_refusals(&mut g);
}
#[test]
fn lockdown_and_replays() {
    let mut g = window(false);
    load(&mut g, false);
    assert_eq!(
        g.eval(concat!(
            include_str!("login.lua"),
            include_str!("combat.lua")
        )),
        "ok"
    );
    no_refusals(&mut g);
    g.files("_Settings", "Rows SettingsPage");
    g.files("", "Motion");
    g.files("_Agent", "Transcript");
    g.files("_Window", "WindowKeys");
    assert_eq!(g.eval(include_str!("rerun.lua")), "ok");
    no_refusals(&mut g);
    g.case("tracker");
    g.files("_Errands", "ErrandsTracker");
    g.run("WC.Send('ERRANDS_CHANGED')");
    g.case("created");
    for _ in 0..3 {
        g.run("PREV=TRACKER:GetScript('OnUpdate')");
        g.files("", "Tap");
        g.files("_Market", "Coins");
        g.files("_Agent", "Transcript");
        g.files("_Errands", "ErrandsTracker");
        g.case("replay")
    }
    g.case("actions");
    g.files("_Agent", "Steps");
    g.case("macros");
    g.case("profiler");
    g.files("", "Perf");
    g.case("perf")
}
#[test]
fn controller_replays() {
    let mut g = Game::from(platform::platform());
    g.kept();
    g.case("lockdown");
    g.run("SIM_SECURITY.guard()");
    g.case("controllers");
    for table in ["WHEELS", "PRIVATE", "PRIVATE", "PRIVATE"] {
        for file in ["Spin/Spin", "Keyboard/ChatSend", "Wheels/Icons"] {
            let src = read(&format!("addon/SimpleController_{file}.lua"));
            g.run(&format!(
                "(function(...)\n{src}\nend)('controller',{table})"
            ));
        }
        g.case("bindings")
    }
    g.run("FIRE('PLAYER_REGEN_DISABLED'); assert(COUNT_BINDINGS(SimpleControllerChatWatcher)==0)")
}
#[test]
fn templates() {
    assert!(!addon("/Background").contains("COMBAT_SLICE"));
    let map = addon("_Compendium/BookMap");
    assert!(map.contains("WC.InCombat()") && map.contains("WC.ShowMenu(list, Map.mini)"));
    assert!(
        addon("/PageChrome")
            .contains("WC.Mouse() and not WC.InCombat() and not InCombatLockdown()")
    );
    assert!(!addon("_Window/Window").contains("PanelTopTabButtonTemplate"));
    let re = regex::Regex::new(
        r#"(?:WC\.ChildFrame\s*\(|pcall\s*\(\s*WC\.ChildFrame\s*,)[^;)]*?"([^"]+)"\s*\)"#,
    )
    .unwrap();
    for dir in std::fs::read_dir(wowsim_core::offline::addon())
        .unwrap()
        .flatten()
        .filter(|d| d.path().is_dir())
    {
        for path in std::fs::read_dir(dir.path())
            .unwrap()
            .map(|f| f.unwrap().path())
            .filter(|p| p.extension().is_some_and(|e| e == "lua"))
        {
            let src = wowsim_core::record::read_addon_string(&path).unwrap();
            for caps in re.captures_iter(&src) {
                let prefix = &src[caps.get(0).unwrap().start()..caps.get(1).unwrap().start()];
                if prefix.matches(',').count() >= 4 + usize::from(prefix.starts_with("pcall")) {
                    for tpl in caps[1].split(',').map(str::trim).filter(|t| !t.is_empty()) {
                        assert!(
                            matches!(
                                tpl,
                                "SecureFrameTemplate"
                                    | "SecureActionButtonTemplate"
                                    | "SecureHandlerStateTemplate"
                                    | "SecureHandlerClickTemplate"
                                    | "SecureHandlerShowHideTemplate"
                                    | "InputIconTextureFrameTemplate"
                            ),
                            "{path:?}: {tpl}"
                        );
                    }
                }
            }
        }
    }
}

#[test]
fn records_loaded_addon_files_end_to_end() {
    use std::{collections::BTreeSet, env, fs, path::Path, process::Command};
    let dir = super::temp::Temp::new("addon-deps");
    let log = dir.0.join("deps.txt");
    let addon_root = Path::new(game::ROOT).join("addon");
    let exe = env::current_exe().unwrap();

    let ok = Command::new(&exe)
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .env("WC_ADDON_DEPS", &log)
        .env("WC_ADDON_DEPS_ROOT", &addon_root)
        .args(["--exact", "combat::controller_replays"])
        .output()
        .unwrap();
    assert!(
        ok.status.success(),
        "stdout: {}\nstderr: {}",
        String::from_utf8_lossy(&ok.stdout),
        String::from_utf8_lossy(&ok.stderr)
    );
    let recorded: BTreeSet<String> = fs::read_to_string(&log)
        .unwrap()
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(String::from)
        .collect();
    for expected in [
        "addon/SimpleController_Spin/Spin.lua",
        "addon/SimpleController_Keyboard/ChatSend.lua",
        "addon/SimpleController_Wheels/Icons.lua",
        "addon/WowCompanion/Startup.lua",
    ] {
        assert!(recorded.contains(expected), "missing {expected} in {recorded:?}");
    }
    assert!(
        !recorded.contains("addon/WowCompanion_Market/Coins.lua"),
        "unexpected Coins.lua in {recorded:?}"
    );

    // An uncreatable WC_ADDON_DEPS path must fail loudly instead of silently recording nothing.
    let bad = Command::new(&exe)
        .current_dir(env!("CARGO_MANIFEST_DIR"))
        .env("WC_ADDON_DEPS", dir.0.join("no-such-dir/deps.txt"))
        .env("WC_ADDON_DEPS_ROOT", &addon_root)
        .args(["--exact", "combat::controller_replays"])
        .output()
        .unwrap();
    assert!(!bad.status.success(), "broken WC_ADDON_DEPS must fail loudly");
}
