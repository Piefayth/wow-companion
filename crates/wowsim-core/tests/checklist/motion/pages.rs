use super::*;
const COUNTER: &str = "WowCompanion_Counter";
const MARKET: &str = "WowCompanion_Market";
const TOOL: &str = "WowCompanion_ToolPage";

fn market() -> Game {
    let mut g = Game::ui();
    g.exec("function RegisterStateDriver() end function UnregisterStateDriver() end");
    let trade = addon("WowCompanion_Market/Trade.lua");
    let engine = addon("WowCompanion/Engine.lua");
    g.exec(&format!(
        "{}\n{}\nWINDOW=CreateFrame('Frame',nil,UIParent) WELL=CreateFrame('Frame',nil,WINDOW)
    GamepadMode={{FrameControlsManager={{isUIFocused=true,focusedFrame=WINDOW}}}}
    InputUtil={{IsGamepadUIEnabled=function() return true end}}\n{}\n{}",
        include_str!("market.lua"),
        function(&trade, "function T.BidQuote("),
        function(&engine, "local function manager("),
        function(&engine, "function WC.IsFocused(")
    ));
    g
}

fn page(name: &str) -> Game {
    if name == "book" {
        return Game::setup(Input::Planted, false);
    }
    let mut g = market();
    if name == "mail" {
        g.case("mail")
    } else {
        g.files(MARKET, "ReadModel")
    }
    g.presses();
    if name == "errands" {
        g.case("errands")
    } else {
        g.methods("Pointed")
    }
    g.methods("ChildFrame");
    if name == "counter" {
        g.case("offers")
    }
    if name != "mail" {
        g.exec(&format!(
            "WC.Errands=WC.Errands or {{}} local E=WC.Errands\n{}",
            block(&addon("WowCompanion_Errands/Errands.lua"), "offers")
        ));
    }
    if name == "counter" {
        g.files(MARKET, "PostModel");
        g.exec("Market={}");
        g.namespace("WowCompanion_Market/HouseQueue.lua", "'Market',Market");
        g.exec(&format!(
            "{}\n{}",
            include_str!("posting.lua"),
            function(
                &addon("WowCompanion_Market/Trade.lua"),
                "function T.PostQuote("
            )
        ));
        g.exec(&format!("{}\n WC.Market.Bonuses=bonusesOf WC.Market.Version=function(link) return WC.Market.Bonuses(link) or '' end",function(&addon("WowCompanion_Market/Market.lua"),"local function bonusesOf(")));
    }
    g.files(CORE, "ItemNames Background");
    g.files(CORE, STYLE);
    g.files(
        CORE,
        "Motion ScrollBar Chart Lines MapView Nav Row PageChrome",
    );
    g.files(TOOL, "ToolPage ToolMouse");
    if name == "errands" {
        g.files("WowCompanion_Errands", "ErrandsRoute");
        g.exec("local make=WC.ToolPage function WC.ToolPage(...) TOOL=make(...) return TOOL end");
    } else {
        g.files(TOOL, "Typing");
        g.files(COUNTER, "AuctionBuy AuctionBuying");
        match name {
            "counter" => {
                g.files(COUNTER, "AuctionCounter");
                g.case("indicators")
            }
            "mail" => g.files(COUNTER, "MailPlaces"),
            _ => panic!("{name}"),
        }
        g.exec(
            "STYLE_MONEY=WC.Style.Money WC.Style.Money=function(c) return math.floor(c)..'c' end",
        );
    }
    g.exec("PAGE=CreateFrame('Frame',nil,WELL) PAGE.host={head=CreateFrame('Frame',nil,PAGE),setAnchor=function(x,to) CURSOR_ANCHOR={to and to.parent,x,to} end}");
    g
}
#[test]
fn input_parity() {
    let mut g = page("errands");
    g.case("parity");
    g.case("chat_keys");
    g.files(WINDOW, "WindowStore");
    g.files(AGENT, "AgentStore Jobs");
    g.case("jobs");
    g.files(WINDOW, "WindowKeys");
    g.case("prompts");
}

fn rows(g: &mut Game) {
    g.files(CORE, "Row PageChrome");
    g.case("rows");
}
fn walk(name: &str, shapes: &[&str]) {
    let mut g = page(name);
    let snap = g.0.snapshot();
    g.case("walk");
    let mouse = read(&format!(
        "crates/wowsim-core/tests/checklist/motion/{name}_mouse.lua"
    ));
    let result = g.eval(&format!("return {{(function()\n{mouse}\nend)()}}"));
    assert_eq!(result[0], "");
    if name != "errands" {
        assert!(result[1].as_f64().unwrap() > 0.);
    }
    g.0.restore(&snap);
    g.exec("KEYS_BUILT,BUILT=BUILT,false");
    g.case("keys");
    rows(&mut g);
    g.files(WINDOW, "WindowKeys");
    g.case("cross");
    g.exec("BUILT=KEYS_BUILT");
    assert_eq!(
        g.eval(&read(&format!(
            "crates/wowsim-core/tests/checklist/motion/{name}_cross.lua"
        ))),
        ""
    );
    let walked = g.eval("return table.concat(WALKED,'\\n')");
    for shape in shapes {
        assert!(
            walked.as_str().unwrap().contains(shape),
            "{shape} missing from {walked}"
        )
    }
}
#[test]
fn auction_buttons() {
    walk(
        "counter",
        &[
            "[command/secure//]",
            "[thing/hold//]",
            "[command/hold//]",
            "[thing/fn//]",
        ],
    )
}
#[test]
fn mail_buttons() {
    walk(
        "mail",
        &["[thing/hold//]", "[command/hold//field]", "[command/fn//]"],
    )
}
#[test]
fn errands_buttons() {
    walk("errands", &["[thing/secure//]"])
}
#[test]
fn book_buttons() {
    walk("book", &[])
}
#[test]
fn chrome() {
    let mut g = page("counter");
    let snap = g.0.snapshot();
    for name in [
        "progress_reuse",
        "page_wait_onset_suppresses_short_unmeasured_flashes",
        "row_precedence_and_purity",
        "list_owns_layout",
        "tool_chart_header_and_gutter",
        "release_compares_typed_terms",
        "confirmation_revalidates_secure_release",
        "counter_reload_keeps_open_search",
        "sell_queries_only_during_selected_refresh",
    ] {
        g.0.restore(&snap);
        g.case(name);
        if name == "counter_reload_keeps_open_search" {
            g.files(COUNTER, "AuctionBuying AuctionCounter");
            g.exec("checkReload()")
        }
    }
    page("errands").case("errands_map_without_a_position");
}
#[test]
fn posts_query_only_the_rested_post() {
    let mut g = page("counter");
    g.files(CORE, "Pages");
    g.files(COUNTER, "CounterPages");
    g.case("posts_query_only_the_rested_post");
}
#[test]
fn panel() {
    let mut g = market();
    g.methods("ChildFrame");
    let engine = addon("WowCompanion/Engine.lua");
    g.exec(&format!(
        "local kept=function() return {{}} end\n{}",
        &engine[engine.find("local providers = kept").unwrap()
            ..engine.find("-- An addon's own saved table").unwrap()]
    ));
    g.case("panel_setup");
    g.presses();
    g.files(CORE, "Providers/Pins Aim Background");
    g.files(CORE, STYLE);
    rows(&mut g);
    g.case("lists");
    g.files("WowCompanion_Nav", "Arrow");
    g.files(
        CORE,
        "ScrollBar Chart Lines MapView ItemNames LiveValue Nav",
    );
    g.files(TOOL, "ToolPage ToolMouse");
    g.files(CORE, "Pages");
    g.files("WowCompanion_Errands", "ErrandsRoute ErrandsPages");
    g.files(COUNTER, "AuctionBuy AuctionCounter MailPlaces CounterPages");
    g.files(CORE, "Motion");
    g.files(WINDOW, "WindowStore WindowKeys");
    g.files("WowCompanion_Panels", "PanelBuild Panel");
    g.case("carry");
    g.exec("WC.WindowStore.SetBuilt(WINDOW); WC.WindowStore.SetWindowBuilder(function() return WINDOW end); WowCompanion_ViewSlot=function() return VIEW_SLOT end");
    g.case("panel_tab");
    let w = addon("WowCompanion_Window/Window.lua");
    let c = addon("WowCompanion_Agent/ChatTab.lua");
    g.exec(&format!(
        "{}\nlocal K=WC.Kept('Agent/ChatTab') local ASK_H=28\n{}\n{}\n{}",
        &w[w.find("local RIM =").unwrap()..w.find("-- The tabs").unwrap()],
        &c[c.find("local function publishSlots").unwrap()
            ..c.find("-- Agent/Link Status facts").unwrap()],
        &c[c.find("local function layoutChatRoom").unwrap()
            ..c.find("local function chatInsides").unwrap()],
        include_str!("panel_room.lua")
    ));
    g.case("panel_map_chart_and_flow");
}
