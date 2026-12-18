use super::*;

fn panel() -> Game {
    let mut g = Game::ui();
    g.fixture("counter_game");
    g.engine("ChildFrame");
    g.run(&format!(
        "local kept=function() return {{}} end\n{}",
        section(
            &addon("/Engine"),
            "local providers = kept",
            "-- An addon's own saved table"
        )
    ));
    g.case("panel");
    g.presses();
    g.files("", "Providers/Pins Aim Background");
    g.styles();
    g.files("", "Row PageChrome");
    g.case("rows");
    g.case("lists");
    g.files("_Nav", "Arrow");
    g.files("", "ScrollBar Chart Lines MapView ItemNames LiveValue Nav");
    g.files("_ToolPage", "ToolPage ToolMouse");
    g.files("", "Pages");
    g.files("_Errands", "ErrandsRoute ErrandsPages");
    g.files(
        "_Counter",
        "AuctionBuy AuctionCounter MailPlaces CounterPages",
    );
    g.files("", "Motion");
    g.files("_Window", "WindowStore WindowKeys");
    g.files("_Panels", "PanelBuild Panel");
    g.case("carry");
    g.run("WC.WindowStore.SetBuilt(WINDOW); WC.WindowStore.SetWindowBuilder(function() return WINDOW end); WowCompanion_ViewSlot = function() return VIEW_SLOT end");
    g.case("compendium");
    let chat = addon("_Agent/ChatTab");
    g.run(
        &[
            section(&addon("_Window/Window"), "local RIM =", "-- The tabs"),
            "local K=WC.Kept('Agent/ChatTab') local ASK_H=28",
            section(
                &chat,
                "local function publishSlots",
                "-- Agent/Link Status facts",
            ),
            section(
                &chat,
                "local function layoutChatRoom",
                "local function chatInsides",
            ),
            include_str!("layout.lua"),
        ]
        .join("\n"),
    );
    g
}

#[test]
fn pages() {
    let mut g = panel();
    g.run(&format!("local items=WC.PanelBuild.Build(({}).body).items assert(#items==2 and items[1].dest.to=='npc:11735' and items[2].dest.to=='item:8170')",read("tools/panel_contract.txt")));
    assert_eq!(g.eval(include_str!("pages.lua")), "ok");
}
#[test]
fn drafts() {
    for mouse in [false, true] {
        let mut g = panel();
        g.files("_Agent", "JobsModel");
        g.run(&format!("MOUSE={mouse}"));
        g.case("drafts")
    }
}
#[test]
fn errands() {
    let mut g = panel();
    g.run("WC.Errands=WC.Errands or {}");
    g.offers();
    for case in [include_str!("errands.lua"), include_str!("cross.lua")] {
        assert_eq!(g.eval(case), "");
    }
}
#[test]
fn uncached_icons() {
    let mut g = panel();
    g.files("_Items", "Items Data");
    g.run(&read("addon/Harvest_Checklist/Game.lua"));
    g.case("icons")
}
#[test]
fn recycled() {
    panel().case("recycled")
}
#[test]
fn build() {
    panel().case("build")
}
#[test]
fn scroll() {
    panel().case("scroll")
}
#[test]
fn search() {
    panel().case("search")
}
#[test]
fn documentation() {
    let guide = read("docs/ui-style.md");
    for doc in [&guide, &read("docs/proposals/agent-panel.md")] {
        assert!(!doc.contains("WCPanelPress"));
    }
    let row = guide
        .lines()
        .find(|l| l.trim_start().starts_with("- **Holdings"))
        .unwrap();
    assert!(
        row.contains("each nonzero count on its own row")
            && !row.to_lowercase().contains("one line")
    );
    for p in read("agent/rules.md").to_lowercase().split("\n\n") {
        if p.contains("`inventory`") || p.contains("holdings") {
            assert!(!p.contains("one line"));
        }
    }
}
