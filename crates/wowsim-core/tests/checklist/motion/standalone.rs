use super::*;
use wowsim_core::{
    assets::Assets,
    pack,
    text::Fonts,
    tree::{Map, Tree},
};

const BOOK: &str = "WowCompanion_Compendium";
const PROFESSIONS: &str = "Compendium_Professions";
const MARKET: &str = "WowCompanion_Market";
const COUNTER: &str = "WowCompanion_Counter";
const BAGS: &str = "WowCompanion_Bags";
const PANELS: &str = "WowCompanion_Panels";

fn client() -> Game {
    let bytes = wowsim_core::record::read_addon(
        &Path::new(ROOT).join("addon/WowCompanion_Fonts/Fonts/BarlowSemiCondensed.ttf"),
    )
    .unwrap();
    let font = ab_glyph::FontArc::try_from_vec(bytes).unwrap();
    let mut tree = Tree::new(1280, 800, Fonts::new(font));
    tree.world.maps.insert(
        1451,
        Map {
            name: "Silithus".into(),
            kind: 3,
            parent: 1414,
            bounds: Some((1, [2537.5, -945.834, -8281.25, -5958.334])),
        },
    );
    let items = [
        (8170, "Rugged Leather", 7, 50, 500, 134256),
        (90201, "Ancient Relic", 12, 1, 0, 134400),
        (90202, "Locked Silk", 7, 40, 300, 132905),
    ]
    .map(|(id, name, class, level, vendor, icon)| {
        json!({
            "id":id,"name":name,"classID":class,"quality":1,"ilvl":level,"vendor":vendor,
            "icon":icon,"stack":20,"req":0,"subclassID":0
        })
    });
    let mut g = Game(pack::assemble(tree, Assets::default(), &items, &json!({})).unwrap());
    wowsim_core::offline::public_player(&mut g.0).unwrap();
    g.0.exec_host(include_str!("../../../src/session.lua"), "@session.lua")
        .unwrap();
    g.0.manage_addons(&Path::new(ROOT).join("addon"), &[], Default::default())
        .unwrap();
    g
}

fn boot(mut g: Game, addons: &[&str], absent: &[&str]) -> Game {
    for name in addons {
        g.0.load_addon(name).unwrap();
    }
    g.case("standalone/login");
    g.exec("WaitSettled()");
    for name in addons.iter().chain(absent) {
        assert_eq!(
            g.eval(&format!("return C_AddOns.IsAddOnLoaded('{name}')")),
            addons.contains(name),
            "{name}"
        );
    }
    g
}

fn silithus(g: &mut Game) {
    g.0.tree_mut().world.position = (1451, 0.518, 0.391);
    g.exec("AddBagItem(8170,20) function GetSubZoneText() return 'Cenarion Hold' end FIRE('ZONE_CHANGED_NEW_AREA')");
    g.exec("WaitSettled()");
}

#[test]
fn compendium_without_agent_or_link() {
    let mut g = boot(
        client(),
        &[WINDOW, PROFESSIONS, "Harvest_Checklist", BOOK],
        &[AGENT, LINK],
    );
    silithus(&mut g);
    g.case("standalone/compendium");
    g.exec("WaitSettled()");
    g.exec("assert(WC.Pages.CanOpen('thing','item:8170')) WC.Pages.Open('thing','item:8170')");
    g.exec("WaitSettled()");
    g.case("standalone/drawer");
    g.exec("inputMode(true)");
    g.exec("WaitSettled()");
    g.exec(
        r#"assert(WC.Pages.ShowTab("Settings"))
assert(WC.Window.Built():GetAttribute("tab") == "Settings")
assert(WC.Pages.ShowTab("Compendium"))
assert(WC.Window.Built():GetAttribute("tab") == "Compendium")"#,
    );
    g.exec("inputMode(false)");
    g.exec("WaitSettled()");
}

#[test]
fn compendium_and_counter_without_agent_or_link() {
    let mut g = boot(
        client(),
        &[BAGS, COUNTER, PROFESSIONS, BOOK],
        &[AGENT, LINK],
    );
    g.case("standalone/tabs");
    g.exec("WaitSettled()");
}

#[test]
fn counter_without_agent_link_or_bags() {
    let mut g = client();
    g.exec("CreateFrame('Frame','MailFrame',UIParent) MailFrame:SetSize(384,512) MailFrame:Hide()");
    let mut g = boot(g, &[WINDOW, MARKET, COUNTER], &[AGENT, LINK, BAGS]);
    g.exec(
        r#"Populate()
SetBag(0,16,{{id=8170,count=20},{id=90201,count=1},{id=90202,count=5}})
C_Item.LockItem(ItemLocation:CreateFromBagAndSlot(0,3))
FIRE("BAG_UPDATE",0)
FIRE("BAG_UPDATE_DELAYED")
FIRE("AUCTION_HOUSE_SHOW")
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
MailFrame:Show()
FIRE("MAIL_SHOW")
FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.MailInfo)
FIRE("MAIL_INBOX_UPDATE")"#,
    );
    g.exec("WaitForScreen(function() return not WC.Trade.Ready() and 'auction queries' end)");
    g.case("standalone/counter");
    g.exec("WaitForScreen(function() return WC.Trade.Posting() and 'auction post' end)");
    g.exec("assert(not WC.Trade.Posting() and WC.Trade.Posted().how == 'created')");
}

#[test]
fn panels_without_agent() {
    let addons = [WINDOW, LINK, PANELS];
    let mut g = boot(client(), &addons, &[AGENT]);
    g.case("standalone/panel");
    g.exec("WaitSettled()");
    g.0.event("PLAYER_LOGOUT", ()).unwrap();
    let mut fresh = client();
    fresh.set(
        "WowCompanionPanelsDB",
        &g.eval("return WowCompanionPanelsDB"),
    );
    let mut g = boot(fresh, &addons, &[AGENT]);
    g.exec(r#"assert(WC.Panel.IsOpen("") and WC.Panel.Title("") == "Standalone Panel")"#);
}

#[test]
fn headless_checklist() {
    let mut g = boot(
        client(),
        &["Harvest_Checklist"],
        &[WINDOW, BOOK, PROFESSIONS],
    );
    silithus(&mut g);
    g.case("standalone/headless");
    g.exec("WaitSettled()");
}

#[test]
fn sandbox() {
    let mut g = client();
    g.case("standalone/controller");
    g.exec(r#"
        WowCompanionAgentDB = {
            mailOwner = "Player-A", lines = { [""] = 5 }, kitTrace = { "old" },
            blockedAudit = "previous audit", context = "previous export",
        }
        WowCompanionModulesDB = { Probe = { count = 2 } }
    "#);
    let mut g = boot(
        g,
        &[
            "SimpleController_Wheels",
            "WowCompanion_Settings",
            MARKET,
            AGENT,
        ],
        &[],
    );
    g.case("standalone/sandbox");
    g.exec("local d=Diagnostics() assert(not d.errors[1],d.errors[1]) assert(not d.problems[1],d.problems[1])");
}
