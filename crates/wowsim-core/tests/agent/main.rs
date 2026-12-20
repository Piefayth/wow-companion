#![cfg(feature = "lua")]

#[macro_use]
extern crate wowsim_harness;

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
fn snapshot_preserves_nonfinite_numbers() {
    let edits = Game::ui().eval(concat!(
        "local flush = (function(...)\n",
        include_str!("snapshot.lua"),
        r#"
        end)()
        local color = {GetRGBA = function() return 0/0, math.huge, -math.huge, 1 end}
        local texture = UIParent:CreateTexture()
        texture:SetGradient("VERTICAL", color, color)
        texture:SetVertexColor(color:GetRGBA())
        return flush()
        "#
    ));
    let mut replay = Game::ui();
    replay.run("function CreateColor(...) return {...} end");
    replay.run(edits.as_str().unwrap());
    replay.run(r#"
        local function check(nan, pos, neg, alpha)
            assert(type(nan) == "number" and nan ~= nan and pos == math.huge and neg == -math.huge and alpha == 1)
        end
        local texture = nodes[#nodes]
        check(texture:GetVertexColor())
        check(unpack(texture.gradient[2]))
        check(unpack(texture.gradient[3]))
    "#)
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
    fs::write(&path,"schema_version = \"1\"\nconversations = \"main l1 l2 -quick c2\"\nmode_l1 = \"dev\"\nmode_l2 = \"live\"\nmode_quick = \"live\"\n").unwrap();
    let permission = |slot: Option<&str>, tool: bool| {
        let mut cmd = Command::new(wowsim_core::record::companion());
        cmd.arg("dev-permission")
            .env("LOCALAPPDATA", &dir.0)
            .env_remove("WOW_COMPANION_DATA")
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
    assert!(permission(Some("l2"), false));
    assert!(!permission(Some("l1"), true));
    assert!(permission(None, false));
    fs::write(
        &path,
        "schema_version = \"1\"\nmode_main = \"live\" junk\n",
    )
    .unwrap();
    assert!(!permission(Some(""), false));
}
