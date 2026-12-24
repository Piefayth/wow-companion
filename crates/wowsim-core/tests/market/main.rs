#![cfg(feature = "lua")]

#[macro_use]
extern crate wowsim_harness;

mod bags;
mod game;
mod harvest;
mod models;
#[path = "../shared/random.rs"]
mod random;
mod schedules;
#[path = "../shared/temp.rs"]
mod temp;
mod tools;
use game::Game;

#[test]
fn bags_evaluate() {
    let mut g = Game::new();
    g.fixture("bags_evaluate_setup");
    g.files("_Bags", "BagsEvaluate");
    g.fixture("bags_evaluate");
}

#[test]
fn bags_swap() {
    let mut g = Game::new();
    g.fixture("bags_swap_setup");
    g.files("_Bags", "BagsEvaluate BagSwap");
    g.fixture("bags_swap");
}

#[test]
fn errands_row_input() {
    let mut g = Game::route();
    g.engine("Pointed");
    g.fixture("errands_row_input_setup");
    g.files("_Window", "WindowKeys");
    g.fixture("errands_row_input");
}

#[test]
fn counter_buy_mouse() {
    let mut g = Game::shop();
    g.files("_Market", "ReadModel");
    g.fixture("counter_buy_mouse_setup");
    g.files("", "ItemNames Row");
    g.worth();
    g.files("", "Chart");
    g.files("_Counter", "AuctionBuy AuctionBuying");
    g.fixture("counter_buy_mouse");
}

#[test]
fn item_card() {
    let mut g = Game::counter();
    g.fixture("item_card");
}

#[test]
fn item_asks() {
    let mut g = Game::route();
    g.fixture("item_asks");
}

#[test]
fn selection_leaves() {
    let mut g = Game::route();
    g.fixture("selection_leaves");
}

#[test]
fn tool_page_waits() {
    let mut g = Game::route();
    g.fixture("tool_page_waits");
}

#[test]
fn errands_house() {
    let mut g = Game::counter();
    g.files("", "LiveValue");
    g.run("NUM_BAG_SLOTS=0 GetInventoryItemID=function() end WC.LiveValue.bankAt=time()");
    g.fixture("house_setup");
    g.files("_Errands", "ErrandsRoute");
    g.result("errands_house", "o");
    g.keys();
    g.fixture("house_mouse");
}

#[test]
fn mail_places() {
    let mut g = Game::mail();
    g.fixture("mail_places");
    let mut g = Game::ui();
    g.fixture("errands_game");
    g.errands();
    g.run("for _,m in ipairs(MODULES) do if m.Enable then m:Enable() end end");
    g.fixture("draft");
    g.presses();
    g.files("_Market", "Mail");
    g.fixture("send");
    let mut g = Game::new();
    g.files("_Items", "Items Data");
    g.fixture("names");
}

#[test]
fn errands_route() {
    let mut g = Game::route();
    g.files("", "LiveValue");
    g.run("NUM_BAG_SLOTS=0 GetInventoryItemID=function() end");
    g.result("route_walk", "walk");
    g.run("o=walk(TOOL) WC.Saved=WC.Saved or function() end");
    g.files("_Window", "WindowStore Drawer");
    g.files("_Agent", "AgentStore ConvMenu");
    g.fixture("drawer");
    g.fixture("errands_route");
    let mut g = Game::ui();
    g.fixture("errands_game");
    g.errands();
    g.fixture("ownership");
    let mut g = Game::route();
    g.fixture("destinations");
    g.files("_Errands", "Route");
    g.fixture("routing");
    Game::route().fixture("away");
    Game::route().fixture("shape");
    Game::route().fixture("changes");
    Game::route().fixture("distance");
    Game::route().fixture("route_reads");
}

#[test]
fn auction_counter() {
    let mut g = Game::counter();
    g.result("auction_counter", "o");
    g.keys();
    g.result("counter_mouse", "mo");
    g.fixture("counter_check");
}

const MAIL_FILES: &str = "HouseLog HouseQueue Coins PostModel PurchaseModel ReadModel Trade Mail";
fn mailbox_game() -> Game {
    let mut g = Game::new();
    g.fixture("mail_game");
    g.presses();
    g.engine("Held");
    g
}
#[test]
fn mailbox() {
    let mut g = mailbox_game();
    g.run("WC.Link={Question=function(kind,fn) WC.Link[kind]=fn end} Market={OnOwnTrades=function() end}");
    g.files("_Market", MAIL_FILES);
    g.fixture("readiness");
    g.fixture("letters");
    g.result("open", "o");
    g.fixture("mailbox");
    g.fixture("agreement");
    g.fixture("waiting")
}
#[test]
fn caller_permissions() {
    let sandbox = game::read("addon/WowCompanion_Agent/Sandbox.lua");
    let api = sandbox
        .split_once("C_AuctionHouse = {")
        .unwrap()
        .1
        .split_once('}')
        .unwrap()
        .0;
    let members = regex::Regex::new(r"(\w+) = true")
        .unwrap()
        .find_iter(api)
        .map(|m| m.as_str())
        .collect::<Vec<_>>()
        .join(",");
    assert!(!members.is_empty());
    for way in [
        "control",
        "from a chunk of agent code",
        "inside a callback the sandbox wrapped",
        "tail-called from a run of agent code",
        "handed straight to the game, no press round it",
        "from agent code inside a press of the player's",
        "from agent code with the gate's names on WC replaced",
    ] {
        let mut g = mailbox_game();
        g.run(&format!("REFUSED={{{members}}} WAY={way:?} Market={{}}"));
        g.fixture("caller");
        g.files("_Market", "Market");
        g.files("_Market", MAIL_FILES);
        g.result("attempts", "problems,tried");
        g.run("assert(not next(problems), table.concat(problems,' / '))");
        if way == "control" {
            g.files("_Market", "Trade");
            g.run("assert(WC.Trade.Gone(1)==nil,'reload resurrected a disproved listing record')");
        } else {
            g.run("assert(tried>=80,tried)")
        }
    }
}

#[test]
fn auction_house() {
    fn companion() -> Game {
        let mut g = Game::new();
        g.fixture("stand_in");
        g.run("local c = COMPANION(); WC.Window = { Get = c.window }; WC.Pages = { ShowTab = c.ShowTab, Open = c.Open }; WC.Companion = c");
        g
    }
    let mut g = Game::new();
    g.fixture("stand_in");
    g.files("_Counter", "StandIn AuctionHouse");
    g.run("assert(FRAMES==0)");
    let mut g = companion();
    g.files("_Counter", "StandIn AuctionHouse");
    g.fixture("auction_house");
    let mut g = companion();
    g.run(r#"MAILOPEN = false
WC.Mail = { Open = function() return MAILOPEN end }
WC.AuctionBuying.Tool = function() return { Home = function() LOG[#LOG + 1] = "Home" end } end
Enum = { PlayerInteractionType = { MailInfo = 17, Banker = 8 } }
function CloseMail() LOG[#LOG + 1] = "CloseMail" end
MailFrame = { name = "MailFrame", shown = false, IsShown = function(s) return s.shown end,
	GetWidth = function() return 384 end, GetHeight = function() return 512 end, GetScale = function() return 1 end }
function MAILBOX(open, kind, defer)
	MAILOPEN, MailFrame.shown = open, open
	EVENTS(nil, open and "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", kind or 17)
	if not defer then FLUSH() end
end"#);
    g.files("_Counter", "StandIn Mailbox");
    g.fixture("mail_house")
}
fn seller(g: &mut Game) {
    g.run("Market={}");
    g.files("_Market", "HouseQueue PostModel");
    g.result("post_game", "seller")
}
#[test]
fn auction_plan() {
    let mut g = Game::new();
    g.fixture("plan_game");
    g.presses();
    g.fixture("plan_inventory");
    g.files("_Bags", "BagsEvaluate");
    g.files("_Counter", "AuctionPost");
    g.fixture("plan_check");
    let mut g = Game::new();
    g.fixture("plan_game");
    g.presses();
    g.files("_Counter", "AuctionPost");
    g.run("WC.Send = function(e, ...) if BUS[e] then BUS[e](...) end end");
    for reset in [true, false] {
        seller(&mut g);
        g.run(&format!("reset_first={reset}"));
        g.fixture("plan_reset")
    }
    g.fixture("auction_plan")
}
#[test]
fn errand_kinds() {
    let mut g = Game::ui();
    g.fixture("errands_game");
    g.fixture("errands_before");
    g.errands();
    g.run("Market={}");
    g.files("_Market", "HouseQueue PostModel");
    g.run(concat!(
        "function post()\n",
        include_str!("post_game.lua"),
        "\nend"
    ));
    g.fixture("errand_kinds");
    let rules = wowsim_core::record::read_dir(std::path::Path::new(game::ROOT).join("agent"))
        .unwrap()
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|e| e == "md"))
        .map(|p| wowsim_core::record::read_to_string(p).unwrap())
        .collect::<String>();
    for kind in "have collected bid bought posted visit reach quest level skill known scanned sent currency cancelled".split_whitespace(){
 assert!(regex::Regex::new(&format!(r#""{kind}"\s*:"#)).unwrap().is_match(&rules),"{kind}");
 }
    let design = game::read("docs/proposals/ah-trading.md");
    assert!(
        !regex::Regex::new(r"\bWCAH(?:Buy(?:Each)?|Cancel|Post)\b")
            .unwrap()
            .is_match(&(rules + design.split_once("## The design").unwrap().1))
    )
}
