use super::*;
mod pages;
mod standalone;
mod tabs;

const CORE: &str = "WowCompanion";
const WINDOW: &str = "WowCompanion_Window";
const AGENT: &str = "WowCompanion_Agent";
const LINK: &str = "WowCompanion_Link";
const STYLE: &str = "Style StyleControls StyleTip StyleSummary StyleList";

fn function(src: &str, head: &str) -> String {
    let start = src.find(head).unwrap_or_else(|| panic!("missing {head}"));
    let indent = src[..start].rsplit_once('\n').unwrap().1;
    let end = format!("\n{indent}end\n");
    format!("{}{}", src[start..].split_once(&end).unwrap().0, end)
}

impl Game {
    fn case(&mut self, name: &str) {
        let path = format!("motion/{name}.lua");
        self.0
            .exec_named(
                &read(&format!("crates/wowsim-core/tests/checklist/{path}")),
                &format!("@{path}"),
            )
            .unwrap()
    }
    fn methods(&mut self, names: &str) {
        let src = addon("WowCompanion/Engine.lua");
        for n in names.split_whitespace() {
            self.exec(&function(&src, &format!("function WC.{n}(")))
        }
    }
    fn presses(&mut self) {
        self.exec(block(&addon("WowCompanion/Engine.lua"), "gate"));
        self.exec("if not WC.InCombat then function WC.InCombat() return InCombatLockdown()==true end end");
        self.methods("CombatOff");
    }
    fn namespace(&mut self, file: &str, args: &str) {
        self.exec(&format!("(function(...)\n{}\nend)({args})", addon(file)));
    }
}

fn raw() -> Game {
    let mut g = Game::new();
    g.exec(include_str!("../addons/load_all/client.lua"));
    g
}
#[test]
fn background() {
    let mut g = raw();
    g.case("clock");
    g.files(CORE, "Background");
    g.case("background");
}
#[test]
fn idle_reload() {
    let mut g = raw();
    g.case("clock");
    g.case("replay");
    g.files(CORE, "Background");
    g.case("replayed");
}
#[test]
fn suspended_reload() {
    for input in [false, true] {
        for hidden in [false, true] {
            let mut g = raw();
            g.case("clock");
            g.files(CORE, "Background");
            g.0.call_chunk_json(
                include_str!("motion/suspend.lua"),
                "@suspend.lua",
                &json!([input, hidden]),
            )
            .unwrap();
            g.files(CORE, "Background");
            g.case("resume");
        }
    }
}
#[test]
fn held_input_reload() {
    let mut g = raw();
    g.case("input");
    g.files(CORE, "Startup Background");
    g.files(WINDOW, "WindowKeys");
    g.case("pending");
    g.files(CORE, "Background");
    g.files(WINDOW, "WindowKeys");
    g.case("held");
}
#[test]
fn reader_reload() {
    let mut g = raw();
    g.case("store");
    g.files(CORE, "Startup Background");
    g.files("Harvest_Checklist", "BookStore");
    g.case("reader");
    g.files("Harvest_Checklist", "BookStore");
    g.exec("CHECK_AFTER_RELOAD()");
}
#[test]
fn core_motion() {
    let mut g = Game::new();
    g.case("group");
    g.exec(&format!(
        "function RELOAD()\n{}\nend RELOAD()",
        addon("WowCompanion/Motion.lua")
    ));
    g.case("tracks");
}
#[test]
fn collections() {
    let mut g = Game::new();
    g.case("collections");
    for name in ["Collections", "Editor"] {
        g.namespace(
            &format!("SimpleController/{name}.lua"),
            "'SimpleController',SC",
        )
    }
    g.case("collection_keys");
}
#[test]
fn simplecontroller() {
    let mut g = Game::new();
    g.exec("SC,CB={},{} SimpleController=SC math.randomseed(1)");
    g.namespace("SimpleController/Keys.lua", "'SimpleController',SC");
    g.namespace(
        "SimpleController_Bars/Model.lua",
        "'SimpleController_Bars',CB",
    );
    g.case("model");
}
#[test]
fn bars() {
    let mut g = Game::new();
    g.case("edit_mode");
    g.namespace("SimpleController_Bars/Shared.lua", "'Bars',CB");
    g.case("reconcile");
}
#[test]
fn lamp_scale() {
    let mut g = Game::new();
    g.exec("local frame=UIParent local tex=frame:CreateTexture() function Widget(k) return frame[k]~=nil or tex[k]~=nil end");
    g.case("lamp");
    g.presses();
    g.files(CORE, "Background Style");
    g.case("measure");
    for h in [2160, 1440, 1080, 768] {
        let v = g.eval(&format!("return {{LAMP_AT({h},94/48*768/2160,48)}}"));
        let b = v[0].as_array().unwrap();
        assert_eq!(b.len(), 4);
        assert!(b.iter().all(|x| x[2] == true));
        let top = |i: usize| b[i][0].as_f64().unwrap();
        let foot = |i: usize| b[i][1].as_f64().unwrap();
        let near = |a: f64, b: f64| assert!((a - b).abs() < 1e-6, "{h}: {a} vs {b}");
        let row = v[1].as_f64().unwrap();
        near(top(0), row);
        near(foot(2), 0.);
        near(top(3), 0.);
        for i in 0..3 {
            near(foot(i), top(i + 1))
        }
        let px = |u: f64| (u * 94. / 48. * f64::from(h) / 2160.).round().max(1.);
        if h == 2160 {
            assert_eq!((px(2.), px(2.5)), (4., 5.))
        }
        for i in [0, 2, 3] {
            near(top(i) - foot(i), px(if i == 3 { 2.5 } else { 2. }));
        }
        near((foot(0) + top(2)) / 2., row / 2.);
    }
}
#[test]
fn chat() {
    let mut g = Game::ui();
    g.case("viewport");
    g.presses();
    g.methods("ChildFrame");
    g.files(CORE, "ItemNames Background");
    g.files(CORE, STYLE);
    g.files(CORE, "ScrollBar Row Motion");
    g.files(WINDOW, "WindowStore");
    g.files(AGENT, "AgentStore Transcript");
    g.case("chat");
}
#[test]
fn rename_and_bind_combat() {
    let mut g = Game::ui();
    g.case("rename");
    g.files(CORE, "Background");
    g.files(LINK, "Conversations");
    g.exec("WC.Conversations.Rename=function() RENAMED=RENAMED+1 end");
    g.files(WINDOW, "WindowStore");
    g.files(AGENT, "AgentStore");
    g.exec("WC.WindowStore.SetBuilt(TEST_WIN)");
    g.files(AGENT, "Rename");
    g.files(LINK, "CompanionSettings");
    g.case("rename_lock");
}
#[test]
fn standin_combat() {
    let mut g = Game::ui();
    g.case("standin");
    g.files("WowCompanion_Counter", "StandIn");
    g.case("standin_lock");
}
#[test]
fn typing_menu_and_bags() {
    let mut g = Game::ui();
    g.case("style");
    g.presses();
    g.methods("ChildFrame");
    g.files(CORE, "Background");
    g.files(CORE, STYLE);
    g.exec("WC.Perf={Wrap=function(_,fn) return fn end}");
    g.files(CORE, "Motion");
    g.files(WINDOW, "WindowStore");
    g.files(AGENT, "AgentStore");
    g.exec("WC.WindowStore.SetBuilt(UIParent); WC.WindowStore.SetWindowBuilder(function() return UIParent end)");
    g.files(WINDOW, "Drawer");
    g.files(AGENT, "ConvMenu");
    g.files("SimpleController_Bags", "Open");
    g.case("menu");
}
#[test]
fn money_done() {
    let mut g = Game::new();
    g.case("money");
    g.files(CORE, "Row");
    g.exec(&format!(
        "local S=WC.Style\n{}",
        function(
            &addon("WowCompanion_ToolPage/ToolPage.lua"),
            "local WORTH ="
        )
    ));
    g.case("money_done");
}
#[test]
fn input_invariants() {
    assert!(!addon("WowCompanion_Window/WindowKeys.lua").contains(r#""TAB""#));
    assert!(!addon("WowCompanion_Agent/Jobs.lua").contains(r#"{ "PAD2", "Close" }"#));
    assert!(
        addon("WowCompanion_Window/Window.lua")
            .contains(r#"if not WC.InCombat() and not InCombatLockdown() and not least then"#)
    );
    assert!(
        addon("WowCompanion_ToolPage/Typing.lua").contains(r#"not t.cell or t.cell:IsVisible()"#)
    );
    assert!(addon("WowCompanion/Lines.lua").contains(r#"WC.ChildFrame("Frame", parent, true)"#));
    assert!(addon("WowCompanion_ToolPage/ToolPage.lua").contains(r#"tool:LetGo(nil)"#));
    assert!(!addon("WowCompanion_ToolPage/ToolMouse.lua").contains(r#"CreateFrame("EditBox""#));
    assert!(
        addon("WowCompanion_ToolPage/Typing.lua")
            .contains(r#"WC.Style.FieldBox("WowCompanionToolBox")"#)
    );
    assert!(
        addon("WowCompanion/StyleControls.lua")
            .contains(r#"CreateFrame("EditBox", name, UIParent)"#)
    );
    assert!(addon("WowCompanion/PageChrome.lua").contains(r#"type(a.disabled) == "string""#));
    assert!(addon("WowCompanion/StyleControls.lua").contains(
        r#"pcall(WC.ChildFrame, "Frame", foot, true, nil, "InputIconTextureFrameTemplate")"#
    ));
}
#[test]
fn mouse_controls() {
    let mut g = Game::ui();
    g.case("controls");
    g.methods("ChildFrame");
    g.presses();
    g.files(CORE, "Background");
    g.files(CORE, STYLE);
    g.files(CORE, "ScrollBar");
    g.files("WowCompanion_Settings", "Rows SettingsPage");
    let o = g.eval(include_str!("motion/mouse.lua"));
    g.exec("function WC.Saved(_,name) _G[name]=_G[name] or {} end previousRows=WC.SettingsPage.Count()");
    g.files("WowCompanion_Pins", "Pins");
    g.case("pins");
    g.case("bindings");
    g.files(LINK, "Conversations");
    g.exec(&format!(
        "{}\n{}",
        addon("WowCompanion_Link/Status.lua"),
        include_str!("motion/transitions.lua")
    ));
    g.files(LINK, "CompanionSettings");
    let k = g.eval(include_str!("motion/link.lua"));
    assert_eq!(o["ends"], "true false");
    assert_eq!(o["clicked"], "75 false");
    assert_eq!(o["off_arrow"], true);
    assert_eq!(o["held"], "true true true");
    assert_eq!(o["bottom"], "300 true");
    assert_eq!(o["dragged"], true);
    assert_eq!(o["drag_let_go"], true);
    assert_eq!(o["groove"], "175 100");
    assert_eq!(o["ignored"], "true true");
    assert_eq!(o["slider_face"], true);
    assert_eq!(o["slider"], "70 20 true");
    assert_eq!(k["taps"], 2);
    assert_eq!(k["clicks"], "LeftButtonUp");
    assert_eq!(k["addons_entry"], 1);
    assert_eq!(k["no_pad"], "beep");
    assert_eq!(k["pad"], "rumble,beep,both");
    assert_eq!(k["unread_value"], "The companion did not read it.");
    assert_eq!(
        k["unread_bind"],
        "Waiting... then Not set: The companion did not read it."
    );
    for (name, capture, value) in [("bound", "5.2", "BUTTON6"), ("middle", "5.3", "BUTTON3")] {
        assert_eq!(
            ["kind", "field", "capture", "value"].map(|f| k[name][f].as_str().unwrap()),
            ["bind", "talk", capture, value]
        );
    }
}
#[test]
fn positional_format() {
    raw().case("format")
}
