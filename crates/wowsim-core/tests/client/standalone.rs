use super::*;
fn leather(s: &Sim) -> PyResult<()> {
    s.call_method1(
        "register_item",
        (8170, "Rugged Leather", 1, 50, 500, 134256),
    )?;
    s.call_method1("add_bag_item", (8170, 20))?;
    Ok(())
}
#[test]
fn compendium_without_agent_or_link() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec![
                    "WowCompanion",
                    "WowCompanion_Settings",
                    "WowCompanion_Window",
                    "Harvest",
                    "Compendium_Professions",
                    "Harvest_Checklist",
                    "WowCompanion_Compendium",
                ],
                enable_ui = true
            ),
        )?;
        s.boot()?;
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Agent")?);
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Link")?);
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Window")?
        );
        assert!(
            s.getattr("loaded_addons")?
                .contains("Compendium_Professions")?
        );
        assert!(s.getattr("loaded_addons")?.contains("Harvest_Checklist")?);
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Compendium")?
        );
        leather(&s)?;
        s.call_method1(
            "move_to",
            (1451, 0.518, 0.391, py.None(), "Silithus", "Cenarion Hold"),
        )?;
        s.tick(1. / 60., 6)?;
        s.lua(r#"assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
assert(WC.Link == nil, "WC.Link must not exist without WowCompanion_Link")
assert(WC.Panel == nil, "WC.Panel must not exist without WowCompanion_Panels")
assert(WC.Pad == nil, "WC.Pad must not exist without WowCompanion_Link")
assert(WC.ConvMenu == nil, "WC.ConvMenu must not exist without WowCompanion_Agent")
assert(WC.Window and WC.Window.Get and WC.Drawer, "WowCompanion_Window API missing")

WC.Tap.Fire()
local win = assert(WC.Window.Built(), "Window did not build on Tap.Fire")
assert(win:IsShown(), "Window must be shown after Tap.Fire")
assert(#win.Tabs == 2, "Expected 2 tabs (Compendium, Settings), got " .. tostring(#win.Tabs))
assert(win.Tabs[1].Text:GetText() == "Compendium", "Tab 1 must be Compendium")
assert(win.Tabs[2].Text:GetText() == "Settings", "Tab 2 must be Settings")
assert(win:GetAttribute("tab") == "Compendium", "Initial tab must be Compendium")

-- Controller focus + L1/R1 shoulder switching (without WC.Pad!)
GamepadMode.FrameControlsManager:SetFocus(win)
assert(WC.IsFocused(win), "Window must hold controller focus")
local function clickBtn(name, down)
    local b = assert(_G[name], "Missing button " .. name)
    b:Click("LeftButton", down)
end
-- R1 -> Settings
clickBtn("WCWinTabNext", true)
clickBtn("WCWinTabNext", false)
assert(win:GetAttribute("tab") == "Settings", "R1 must switch to Settings, got " .. tostring(win:GetAttribute("tab")))

-- Settings Status section must only contain neutral facts (no Agent/Link facts)
local statusLabels = {}
for _, entry in ipairs(WC.Kept("SettingsPage").rows or {}) do
    if entry.row and entry.row.section == "Status" and type(entry.row.label) == "string" then
        statusLabels[entry.row.label] = true
    end
end
for _, want in ipairs({ "Map pins", "Wheels", "Addon links", "Combat", "Problems" }) do
    assert(statusLabels[want], "Missing neutral Status fact: " .. want)
end
for _, forbidden in ipairs({ "Companion app", "Messages", "My modules", "Blocked actions", "Export" }) do
    assert(not statusLabels[forbidden], "Agent/Link Status fact leaked into standalone window: " .. forbidden)
end

-- L1 -> back to Compendium
clickBtn("WCWinTabPrev", true)
clickBtn("WCWinTabPrev", false)
assert(win:GetAttribute("tab") == "Compendium", "L1 must return to Compendium, got " .. tostring(win:GetAttribute("tab")))"#)?;
        s.tick(1. / 60., 10)?;
        s.lua(r#"assert(WC.Pages.CanOpen("thing", "item:8170"), "WC.Pages must resolve Compendium item:8170 without Agent")
WC.Pages.Open("thing", "item:8170")"#)?;
        s.tick(1. / 60., 10)?;
        s.lua(
            r#"local win = WC.Window.Built()
GamepadMode.FrameControlsManager:SetFocus(win)
local function clickBtn(name, down)
    local b = assert(_G[name], "Missing button " .. name)
    b:Click("LeftButton", down)
end
-- Step down a row and press Triangle -> Drawer opens
clickBtn("WCWinDown", true)
clickBtn("WCWinDown", false)
clickBtn("WCWinTriangle", true)
assert(WC.Drawer.Open(), "Triangle must open neutral WC.Drawer on Compendium without Agent")
assert(_G.WCConvMenu and _G.WCConvMenu.list and #_G.WCConvMenu.list > 0, "Drawer list empty")

-- Step inside drawer and close with Circle
clickBtn("WCWinDown", true)
clickBtn("WCWinDown", false)
clickBtn("WCWinBack", true)
assert(not WC.Drawer.Open(), "Circle must close neutral WC.Drawer")"#,
        )?;
        s.mode("mouse")?;
        s.tick(1. / 60., 4)?;
        s.lua(
            r#"assert(WC.Pages.ShowTab("Settings"))
assert(WC.Window.Built():GetAttribute("tab") == "Settings")
assert(WC.Pages.ShowTab("Compendium"))
assert(WC.Window.Built():GetAttribute("tab") == "Compendium")"#,
        )?;
        s.mode("controller")?;
        s.tick(1. / 60., 4)?;
        s.clean()?;
        Ok(())
    })
}

#[test]
fn compendium_and_counter_without_agent_or_link() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec![
                    "WowCompanion",
                    "WowCompanion_Settings",
                    "WowCompanion_ToolPage",
                    "WowCompanion_Window",
                    "WowCompanion_Market",
                    "WowCompanion_Bags",
                    "WowCompanion_Counter",
                    "Harvest",
                    "Compendium_Professions",
                    "Harvest_Checklist",
                    "WowCompanion_Compendium",
                ],
                enable_ui = true
            ),
        )?;
        s.boot()?;
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Agent")?);
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Link")?);
        s.tick(1. / 60., 6)?;
        s.lua(r#"local win = assert(WC.Window.Show(), "Window.Show failed")
assert(win:IsShown())
local names = {}
for i, tab in ipairs(win.Tabs) do names[i] = tab.Text:GetText() end
assert(#names == 3, "Expected 3 tabs (no Chat, no Errands: it goes with the Agent), got " .. table.concat(names, ", "))
assert(names[#names] == "Settings", "Settings must always be last")
for _, tabName in ipairs({ "Compendium", "Counter", "Settings" }) do
    assert(WC.Pages.ShowTab(tabName), "Failed to show tab " .. tabName)
end
-- Verify Counter stands up cleanly and the tabs respond to L1/R1
GamepadMode.FrameControlsManager:SetFocus(win)
local function clickBtn(name, down)
    local b = assert(_G[name], "Missing button " .. name)
    b:Click("LeftButton", down)
end
for _ = 1, #names do
    clickBtn("WCWinTabNext", true)
    clickBtn("WCWinTabNext", false)
end
assert(win:GetAttribute("tab") == names[#names], "Full R1 cycle must return to starting tab")
-- Close via neutral WC.Tap.Fire()
WC.Tap.Fire()
assert(not win:IsShown(), "Second Tap.Fire must hide window")"#)?;
        s.tick(1. / 60., 4)?;
        s.clean()?;
        Ok(())
    })
}

#[test]
fn counter_standalone_without_agent_link_or_bags() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec![
                    "WowCompanion",
                    "WowCompanion_Settings",
                    "WowCompanion_ToolPage",
                    "WowCompanion_Window",
                    "WowCompanion_Market",
                    "WowCompanion_Counter",
                ],
                enable_ui = true
            ),
        )?;
        s.boot()?;
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Agent")?);
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Link")?);
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Bags")?);
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Window")?
        );
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Market")?
        );
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Counter")?
        );
        let w = s.world()?;
        let bags = PyDict::new(py);
        for k in w.getattr("bag_sizes")?.try_iter()? {
            bags.set_item(k?, PyDict::new(py))?;
        }
        w.setattr("bags", &bags)?;
        leather(&s)?;
        let m = py.import("wowsim.world")?;
        w.getattr("items")?.set_item(
            90201,
            m.getattr("ItemDef")?.call(
                (90201, "Ancient Relic"),
                kw!(py, class_id = 12, vendor_price = 0).as_ref(),
            )?,
        )?;
        s.call_method1("register_item", (90202, "Locked Silk", 1, 40, 300, 132905))?;
        s.call_method1("add_bag_item", (90201,))?;
        let (bag, slot): (i32, i32) = s.call_method1("add_bag_item", (90202, 5))?.extract()?;
        bags.get_item(bag)?
            .unwrap()
            .set_item(slot, m.getattr("BagSlot")?.call1((90202, 5, true))?)?;
        s.money(500000)?;
        s.call_method0("open_ah")?;
        let item = m
            .getattr("AuctionListing")?
            .call1((101, 8170, 20, 25000, 28000, 0, "Skinner"))?;
        s.call_method1("seed_ah_listings", (vec![item],))?;
        s.call_method0("open_mailbox")?;
        s.call_method1(
            "receive_mail",
            ("Auction House", "Auction sale: Rugged Leather", 1400),
        )?;
        s.tick(1. / 60., 6)?;
        s.lua(r#"assert(WC.Companion == nil, "WC.Companion must not exist without Agent")
assert(WC.Link == nil, "WC.Link must not exist without Link")
assert(WC.BagsEval == nil, "WC.BagsEval must not exist without Bags")
assert(WC.Use("bagsEval") == nil, "bagsEval capability must be nil without Bags")
assert(WC.Market and WC.Market.Rule and WC.Market.Worth, "Auction rule must live on WC.Market")
assert(WC.AuctionPlan and WC.AuctionPost and WC.AuctionBuying and WC.MailPlaces, "Counter API missing")

-- StandIn automatically opened the window to Counter when mailbox opened
local win = assert(WC.Window.Built(), "Window did not build via StandIn")
assert(win:IsShown(), "Window must be shown via StandIn")
assert(#win.Tabs == 2, "Expected 2 tabs (Counter, Settings), got " .. tostring(#win.Tabs))
assert(win.Tabs[1].Text:GetText() == "Counter", "Tab 1 must be Counter")
assert(win.Tabs[2].Text:GetText() == "Settings", "Tab 2 must be Settings")
assert(win:GetAttribute("tab") == "Counter", "Initial tab must be Counter")

-- Verify Counter pages & AH/Mail places resolve cleanly
local frontPage = assert(WC.Pages.Resolve("counter"), "Counter front page did not resolve")
assert(#frontPage.items >= 6, "Expected AH + Mailbox doors on Counter front")
local inboxPage = assert(WC.Pages.Resolve("counter:inbox"), "Counter inbox page did not resolve")
assert(#inboxPage.items >= 1, "Expected seeded mail in Counter inbox")

-- Seed a fresh live commodity look for Rugged Leather (8170) at 1400c each (well above 500c vendor)
-- and verify AuctionPlan + WC.Trade.CanPost + WC.AuctionPost work with ZERO WowCompanion_Bags!
local tool = assert(WC.AuctionBuying.Tool(), "Counter tool missing")
tool:Draw()

C_AuctionHouse.GetItemCommodityStatus = function() return Enum.ItemCommodityStatus.Commodity end
C_AuctionHouse.GetAvailablePostCount = function() return 20 end
C_AuctionHouse.CalculateCommodityDeposit = function(_, len, qty) return len * qty * 10 end
C_AuctionHouse.NeedsConfirmationForUseOfCommodity = function() return false end
C_AuctionHouse.IsThrottledMessageSystemReady = function() return true end

-- Deliver fresh look via Trade.Fresh so PostModel and AuctionPlan see 1400c live price
local loc = ItemLocation:CreateFromBagAndSlot(0, 1)
local key, as = WC.Trade.LookKey(8170, loc)
local origFresh = WC.Trade.Fresh
WC.Trade.Fresh = function(k)
    if k == as or k == 8170 then
        return { id = 8170, full = true, commodity = true, at = time(), total = 20,
            rows = { { each = 1400, units = 20, mine = false } } }
    end
    return origFresh(k)
end

local plan = WC.AuctionPlan()
assert(#plan == 1, "Expected exactly 1 eligible item in AuctionPlan (quest & locked excluded), got " .. tostring(#plan))
local e = plan[1]
assert(e.id == 8170 and e.q == 20 and e.post == true and e.verdict == "auction",
    "Unbound Rugged Leather must be postable standalone without Bags")

local canPost, why = WC.Trade.CanPost(e.link, e.q, e.p, e.length)
assert(canPost == true, "WC.Trade.CanPost must succeed without Bags: " .. tostring(why))

-- Post through WC.Press / WCAuctionPost and verify Trade's live PostModel state
WCAuctionPost(e.key)
local posting = assert(WC.Trade.Posting(), "Standalone Counter post must enter PostModel sent state")
assert(posting.state == "sent" and posting.id == 8170 and posting.units == 20 and posting.each == 1400,
    "Unexpected standalone posting state: " .. tostring(posting.state))

-- Browse Buy front and an item BuyPlace, open Triangle drawer, close drawer, and switch tabs via R1/L1
tool:Push(WC.AuctionBuying.front)
tool:Draw()
assert(tool:Top() == WC.AuctionBuying.front, "Failed to push Buy front")
tool:Push(WC.AuctionBuying.BuyPlace(8170))
tool:Draw()
assert(tool:Top().id == "buy:8170", "Failed to push item BuyPlace")

GamepadMode.FrameControlsManager:SetFocus(win)
local function clickBtn(name, down)
    local b = assert(_G[name], "Missing button " .. name)
    b:Click("LeftButton", down)
end
clickBtn("WCWinTriangle", true)
assert(WC.Drawer.Open(), "Triangle must open neutral WC.Drawer on standalone Counter")
assert(_G.WCConvMenu and _G.WCConvMenu.list and #_G.WCConvMenu.list > 0, "Drawer list empty")
clickBtn("WCWinBack", true)
assert(not WC.Drawer.Open(), "Circle must close neutral WC.Drawer")

-- R1 -> Settings, L1 -> back to Counter
clickBtn("WCWinTabNext", true)
clickBtn("WCWinTabNext", false)
assert(win:GetAttribute("tab") == "Settings", "R1 must switch to Settings")
clickBtn("WCWinTabPrev", true)
clickBtn("WCWinTabPrev", false)
assert(win:GetAttribute("tab") == "Counter", "L1 must switch back to Counter")"#)?;
        s.tick(1. / 60., 6)?;
        s.clean()?;
        Ok(())
    })
}

#[test]
fn panels_standalone_without_agent() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec![
                    "WowCompanion",
                    "WowCompanion_Settings",
                    "WowCompanion_Window",
                    "WowCompanion_Link",
                    "WowCompanion_Panels",
                ],
                enable_ui = true
            ),
        )?;
        s.boot()?;
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Agent")?);
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Panels")?
        );
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Window")?
        );
        assert!(s.getattr("loaded_addons")?.contains("WowCompanion_Link")?);
        s.tick(1. / 60., 4)?;
        s.lua(r#"assert(WC.AgentStore == nil, "AgentStore must not exist without WowCompanion_Agent")
assert(WC.Sandbox == nil, "Sandbox must not exist without WowCompanion_Agent")
assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
assert(WC.Panel and WC.PanelBuild, "WowCompanion_Panels API missing")
assert(type(WowCompanionPanelsDB) == "table", "WowCompanionPanelsDB must initialize on ADDON_LOADED")

local issues = {}
WC.Module("StandalonePanelIssues"):On("PANEL_ISSUE", function(msg) issues[#issues + 1] = msg end)

local win = assert(WC.Window.Show(), "Window.Show failed")
assert(win:IsShown())

-- the panel held in the inbox, as the companion carries it (src/turn/draft.rs `carry`)
local ok, out = WC.Link.Dispatch({ kind = "panel", slot = "", rev = 1, page = 1, job = 0, writer = 0, body = {
    title = "Standalone Panel",
    lead = "Rendered with zero WowCompanion_Agent",
    sections = {
        { kind = "facts", label = "Metrics", rows = {
            { label = "Status", kind = "text", value = "Independent" },
            { label = "Count", kind = "count", n = 7 },
        } },
    },
}}, "Mail.state", "panel")
assert(ok and out == "panel", "Unexpected result: " .. tostring(out))
assert(WC.Panel.IsOpen(""), "Panel must be open on default slot")
assert(WC.Panel.Title("") == "Standalone Panel")
assert(WowCompanionPanelsDB.panels and WowCompanionPanelsDB.panels[""] and WowCompanionPanelsDB.panels[""].open == true)

local visible, right, inset = WC.Panel.Layout(win, true)
assert(visible == true, "WC.Panel.Layout must show panel")
assert(right and right >= 120, "WC.Panel.Layout must return right width")
assert(inset and inset < 0, "WC.Panel.Layout must return negative chat inset")
assert(_G.WowCompanionPanel and _G.WowCompanionPanel:IsShown(), "WowCompanionPanel root must be shown")
assert(WC.Kept("Panels/Panel").built and WC.Kept("Panels/Panel").built.title == "Standalone Panel")

-- Slot switching works without AgentStore / WowCompanion_ViewSlot
WC.Panel.OnConversation("alt", "")
assert(not WC.Panel.IsOpen(), "Alt slot must start closed")
WC.Panel.OnConversation("", "alt")
assert(WC.Panel.IsOpen() and WC.Panel.Title() == "Standalone Panel")

-- Validation issues broadcast via PANEL_ISSUE bus without WC.Sandbox
WC.Panel.Issues({ "bad section" })
assert(#issues == 1 and issues[1] == "bad section", "PANEL_ISSUE must emit without Sandbox")"#)?;
        s.tick(1. / 60., 4)?;
        s.clean()?;
        assert!(
            s.call_method0("reload")?
                .getattr("lua_errors")?
                .is_empty()?
        );
        assert!(!s.getattr("loaded_addons")?.contains("WowCompanion_Agent")?);
        assert!(
            s.getattr("loaded_addons")?
                .contains("WowCompanion_Panels")?
        );
        s.lua(r#"assert(WC.Panel.IsOpen(""), "Standalone panel must persist across /reload")
-- a page with issues never replaces the panel
assert(WC.Panel.Title("") == "Standalone Panel", "Persisted title mismatch: " .. tostring(WC.Panel.Title("")))"#)?;
        s.clean()?;
        Ok(())
    })
}

#[test]
fn harvest_checklist_headless_without_window_or_compendium_ui() {
    client(|py| {
        let s = Sim::new(
            py,
            kw!(
                py,
                addons = vec!["WowCompanion", "Harvest", "Harvest_Checklist"],
                enable_ui = true
            ),
        )?;
        s.boot()?;
        assert!(s.getattr("loaded_addons")?.contains("Harvest_Checklist")?);
        assert!(
            !s.getattr("loaded_addons")?
                .contains("WowCompanion_Window")?
        );
        assert!(
            !s.getattr("loaded_addons")?
                .contains("WowCompanion_Compendium")?
        );
        assert!(
            !s.getattr("loaded_addons")?
                .contains("Compendium_Professions")?
        );
        leather(&s)?;
        s.call_method1(
            "move_to",
            (1451, 0.518, 0.391, py.None(), "Silithus", "Cenarion Hold"),
        )?;
        s.tick(1. / 60., 6)?;
        s.lua(r#"assert(WC.Window == nil, "WC.Window must not exist without WowCompanion_Window")
assert(WowCompanionCompendium == nil, "WowCompanionCompendium must not exist without WowCompanion_Compendium")
assert(CompendiumProfessions == nil, "CompendiumProfessions must not exist without Compendium_Professions")
assert(HarvestChecklist and HarvestChecklist.BookLayers and HarvestChecklist.BookStore, "Headless Harvest_Checklist API missing")
assert(HarvestChecklist.BookUI == nil and HarvestChecklist.BookMap == nil, "UI globals must not live on HarvestChecklist")

local comp = assert(WC.Use("compendium"), "compendium capability must register headlessly")
local item = assert(comp.thing("item", 8170), "compendium.thing(item) failed headlessly")
assert(item.id == 8170 and item.name == "Rugged Leather", "unexpected item summary: " .. tostring(item.name))
local zone = assert(comp.zone(1451), "compendium.zone failed headlessly")
assert(zone.id == 1451, "unexpected zone summary")

local page = assert(WC.Pages.Resolve("item:8170"), "WC.Pages.Resolve must work headlessly")
assert(page.title == "Rugged Leather", "unexpected page title: " .. tostring(page.title))
local home = assert(WC.Pages.Resolve("compendium"), "WC.Pages.Resolve(compendium) failed headlessly")
assert(home.title == "Home", "unexpected home page title: " .. tostring(home.title))"#)?;
        s.tick(1. / 60., 4)?;
        s.clean()?;
        Ok(())
    })
}
