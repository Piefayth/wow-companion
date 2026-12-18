#![cfg(feature = "lua")]
#[path = "../shared/game.rs"]
mod game;
use game::{Game, addon, read};
mod combat;
mod panel;
mod receipts;
mod transcript;

impl Game {
    fn case(&mut self, name: &str) {
        self.scenario("agent", name)
    }
    fn styles(&mut self) {
        self.files("", "Style StyleControls StyleTip StyleSummary StyleList")
    }
    fn window() -> Self {
        let mut g = Self::ui();
        g.case("window");
        g.case("viewport");
        g.case("modules");
        g.presses();
        g.engine("ChildFrame");
        g.files("", "ItemNames Background");
        g.styles();
        g.files("", "ScrollBar Row Motion");
        g.files("_Window", "WindowStore");
        g.files("_Agent", "AgentStore Transcript");
        g
    }
    fn sandbox() -> Self {
        let mut g = Self::new();
        g.case("sandbox");
        g.presses();
        g.files("_Agent", "AgentStore Sandbox");
        g
    }
}

fn section<'a>(source: &'a str, from: &str, to: &str) -> &'a str {
    let start = source.find(from).unwrap();
    source[start..].split_once(to).unwrap().0
}

#[test]
fn providers() {
    let mut g = Game::new();
    g.case("provider_setup");
    g.files("", "Engine");
    g.case("providers");
}

#[test]
fn startup_clock() {
    let mut g = Game::new();
    g.case("clock");
    for case in ["declare", "map", "entering"] {
        g.run("WC=nil");
        g.files("", "Startup");
        g.case(case);
    }
}
mod actions;
mod jobs;
mod preview;
#[path = "../shared/random.rs"]
mod random;
mod saves;
#[test]
fn ui_isolation() {
    let mut g = Game::ui();
    g.run("assert(debug.gethook()==nil and debug.gethook(coroutine.create(function() end))==nil)");
    g.case("ui");
    Game::ui().run("TICK(2) assert(not calls and not GetCurrentKeyBoardFocus())");
    g.run("TICK(0) assert(calls==2)");
}
#[test]
fn instruction_clock() {
    let sample = || {
        let mut g = Game::new();
        g.run("debug.counter(true)");
        (
            g.eval(include_str!("clock_span.lua")),
            g.eval("return math.random()"),
        )
    };
    assert_eq!(sample(), sample());
}
#[path = "../shared/temp.rs"]
mod temp;

#[test]
fn dev_permission() {
    use std::{fs, process::Command};
    let dir = temp::Temp::new("permissions");
    let cfg = dir.0.join("wow-companion");
    fs::create_dir(&cfg).unwrap();
    let path = cfg.join("settings.toml");
    fs::write(&path,"schema_version = \"1\"\nconversations = \"main l1 -quick c2\"\ndev_load_l1 = \"on\"\ndev_load_quick = \"on\"\n").unwrap();
    let permission = |slot: Option<&str>, tool: bool| {
        let mut cmd =
            Command::new(std::path::Path::new(game::ROOT).join("target/debug/wow-companion.exe"));
        cmd.arg("dev-permission")
            .env("LOCALAPPDATA", &dir.0)
            .env_remove("WOW_COMPANION_SLOT")
            .env_remove("WOW_COMPANION_TOOL");
        if tool {
            cmd.env("WOW_COMPANION_TOOL", "test");
        }
        if let Some(name) = slot {
            cmd.env("WOW_COMPANION_SLOT", name);
        }
        cmd.output().unwrap().status.success()
    };
    for slot in ["", "quick", "c2"] {
        assert!(!permission(Some(slot), false))
    }
    assert!(permission(Some("l1"), false));
    assert!(!permission(Some("l1"), true));
    assert!(permission(None, false));
    fs::write(
        &path,
        "schema_version = \"1\"\ndev_load_main = \"on\" junk\n",
    )
    .unwrap();
    assert!(!permission(Some(""), false));
}

#[test]
fn worktree_player_data() -> std::io::Result<()> {
    use std::fs;
    use wc_nav::env::player_data_dir;
    let dir = temp::Temp::new("worktree");
    let root = &dir.0;
    let git = root.join(".git/worktrees/w");
    let wt = root.join("worktrees/w");
    fs::create_dir_all(&git)?;
    fs::create_dir_all(&wt)?;
    fs::write(git.join("commondir"), "../..\n")?;
    fs::write(wt.join(".git"), "gitdir: ../../.git/worktrees/w\n")?;
    let data = root.join("player");
    fs::create_dir(&data)?;
    fs::write(data.join("profile.md"), "terms")?;
    assert_eq!(player_data_dir(root), data);
    assert_eq!(player_data_dir(&wt).canonicalize()?, data.canonicalize()?);
    assert_eq!(fs::read(player_data_dir(&wt).join("profile.md"))?, b"terms");
    fs::create_dir(wt.join("player"))?;
    assert_eq!(player_data_dir(&wt), wt.join("player"));
    Ok(())
}
