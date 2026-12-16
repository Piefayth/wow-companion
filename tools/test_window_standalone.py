"""Proof that WowCompanion_Window + Compendium / Counter / Errands boot, open,
navigate, switch tabs (L1/R1), and open Triangle/Drawer menus under real Lua 5.1
WoWSim with WowCompanion_Agent and WowCompanion_Link completely disabled.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.client import WoWSim
from wowsim.world import AuctionListing, BagSlot, ItemDef


class StandaloneWindowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls._sim = WoWSim(addons=[], enable_ui=True, reuse_base_vm=True)
        cls._sim.boot(initial_frames=0)

    @classmethod
    def tearDownClass(cls) -> None:
        cls._sim.close()

    def _boot_subset(self, addons: list[str]) -> WoWSim:
        sim = self._sim
        sim.reset_for_boot(addons=addons)
        sim.boot()
        return sim

    def _assert_clean(self, sim: WoWSim) -> None:
        self.assertEqual(sim.lua_errors, [], f"Lua errors: {sim.lua_errors}")
        self.assertEqual(sim.wc_problems, [], f"WC problems: {sim.wc_problems}")

    def test_compendium_without_agent_or_link(self) -> None:
        sim = self._boot_subset([
            "WowCompanion",
            "WowCompanion_Settings",
            "WowCompanion_Window",
            "Harvest",
            "Compendium_Professions",
            "Harvest_Checklist",
            "WowCompanion_Compendium",
        ])
        self._run_compendium_without_agent_or_link(sim)

    def _run_compendium_without_agent_or_link(self, sim: WoWSim) -> None:
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Link", sim.loaded_addons)
        self.assertIn("WowCompanion_Window", sim.loaded_addons)
        self.assertIn("Compendium_Professions", sim.loaded_addons)
        self.assertIn("Harvest_Checklist", sim.loaded_addons)
        self.assertIn("WowCompanion_Compendium", sim.loaded_addons)

        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.add_bag_item(8170, count=20)
        sim.move_to(1451, 0.518, 0.391, zone="Silithus", subzone="Cenarion Hold")
        sim.tick(frames=6)

        # Open Companion window via neutral WC.Tap.Fire() (no Agent or Link!)
        sim.lua.execute(r"""
            assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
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
            assert(win:GetAttribute("tab") == "Compendium", "L1 must return to Compendium, got " .. tostring(win:GetAttribute("tab")))
        """)
        sim.tick(frames=10)

        # Navigate into an item page via neutral WC.Pages.Open and open Triangle/Drawer menu in controller mode
        sim.lua.execute(r"""
            assert(WC.Pages.CanOpen("thing", "item:8170"), "WC.Pages must resolve Compendium item:8170 without Agent")
            WC.Pages.Open("thing", "item:8170")
        """)
        sim.tick(frames=10)
        sim.lua.execute(r"""
            local win = WC.Window.Built()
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
            assert(not WC.Drawer.Open(), "Circle must close neutral WC.Drawer")
        """)

        # Exercise mouse mode switching & tab switching cleanly
        sim.set_input_mode("mouse")
        sim.tick(frames=4)
        sim.lua.execute(r"""
            assert(WC.Pages.ShowTab("Settings"))
            assert(WC.Window.Built():GetAttribute("tab") == "Settings")
            assert(WC.Pages.ShowTab("Compendium"))
            assert(WC.Window.Built():GetAttribute("tab") == "Compendium")
        """)
        sim.set_input_mode("controller")
        sim.tick(frames=4)

        self._assert_clean(sim)

    def test_compendium_counter_errands_without_agent_or_link(self) -> None:
        sim = self._boot_subset([
            "WowCompanion",
            "WowCompanion_Settings",
            "WowCompanion_ToolPage",
            "WowCompanion_Window",
            "WowCompanion_Market",
            "WowCompanion_Bags",
            "WowCompanion_Counter",
            "WowCompanion_Errands",
            "Harvest",
            "Compendium_Professions",
            "Harvest_Checklist",
            "WowCompanion_Compendium",
        ])
        self._run_compendium_counter_errands(sim)

    def _run_compendium_counter_errands(self, sim: WoWSim) -> None:
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Link", sim.loaded_addons)
        sim.tick(frames=6)

        sim.lua.execute(r"""
            local win = assert(WC.Window.Show(), "Window.Show failed")
            assert(win:IsShown())
            local names = {}
            for i, tab in ipairs(win.Tabs) do names[i] = tab.Text:GetText() end
            assert(#names == 4, "Expected 4 tabs (no Chat), got " .. table.concat(names, ", "))
            assert(names[#names] == "Settings", "Settings must always be last")
            for _, tabName in ipairs({ "Compendium", "Counter", "Errands", "Settings" }) do
                assert(WC.Pages.ShowTab(tabName), "Failed to show tab " .. tabName)
            end
            -- Verify Counter and Errands stand up cleanly and respond to L1/R1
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
            assert(not win:IsShown(), "Second Tap.Fire must hide window")
        """)
        sim.tick(frames=4)
        self._assert_clean(sim)

    def test_counter_standalone_without_agent_link_or_bags(self) -> None:
        sim = self._boot_subset([
            "WowCompanion",
            "WowCompanion_Settings",
            "WowCompanion_ToolPage",
            "WowCompanion_Window",
            "WowCompanion_Market",
            "WowCompanion_Counter",
        ])
        self._run_counter_standalone(sim)

    def _run_counter_standalone(self, sim: WoWSim) -> None:
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Link", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Bags", sim.loaded_addons)
        self.assertIn("WowCompanion_Window", sim.loaded_addons)
        self.assertIn("WowCompanion_Market", sim.loaded_addons)
        self.assertIn("WowCompanion_Counter", sim.loaded_addons)

        sim.world.bags = {b: {} for b in sim.world.bag_sizes}
        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.world.items[90201] = ItemDef(90201, "Ancient Relic", class_id=12, vendor_price=0)
        sim.register_item(90202, "Locked Silk", quality=1, ilvl=40, vendor_price=300, icon=132905)
        sim.add_bag_item(8170, count=20)
        sim.add_bag_item(90201, count=1)
        l_slot = sim.add_bag_item(90202, count=5)
        sim.world.bags[l_slot[0]][l_slot[1]] = BagSlot(90202, count=5, locked=True)
        sim.set_money(500000)

        sim.open_ah()
        sim.seed_ah_listings([
            AuctionListing(auction_id=101, item_id=8170, count=20, min_bid=25000, buyout=28000, seller="Skinner"),
        ])
        sim.open_mailbox()
        sim.receive_mail("Auction House", "Auction sale: Rugged Leather", money=1400)
        sim.tick(frames=6)

        sim.lua.execute(r"""
            assert(WC.Companion == nil, "WC.Companion must not exist without Agent")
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
            assert(win:GetAttribute("tab") == "Counter", "L1 must switch back to Counter")
        """)
        sim.tick(frames=6)
        self._assert_clean(sim)

    def test_panels_standalone_without_agent(self) -> None:
        sim = self._boot_subset([
            "WowCompanion",
            "WowCompanion_Settings",
            "WowCompanion_Window",
            "WowCompanion_Link",
            "WowCompanion_Panels",
        ])
        self._run_panels_standalone(sim)

    def _run_panels_standalone(self, sim: WoWSim) -> None:
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertIn("WowCompanion_Panels", sim.loaded_addons)
        self.assertIn("WowCompanion_Window", sim.loaded_addons)
        self.assertIn("WowCompanion_Link", sim.loaded_addons)
        sim.tick(frames=4)

        sim.lua.execute(r"""
            assert(WC.AgentStore == nil, "AgentStore must not exist without WowCompanion_Agent")
            assert(WC.Sandbox == nil, "Sandbox must not exist without WowCompanion_Agent")
            assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
            assert(WC.Panel and WC.PanelBuild, "WowCompanion_Panels API missing")
            assert(type(WowCompanionPanelsDB) == "table", "WowCompanionPanelsDB must initialize on ADDON_LOADED")

            local issues = {}
            WC.Module("StandalonePanelIssues"):On("PANEL_ISSUE", function(msg) issues[#issues + 1] = msg end)

            local win = assert(WC.Window.Show(), "Window.Show failed")
            assert(win:IsShown())

            local out = WC.Panel.Open({
                title = "Standalone Panel",
                lead = "Rendered with zero WowCompanion_Agent",
                sections = {
                    { kind = "facts", label = "Metrics", rows = {
                        { label = "Status", kind = "text", value = "Independent" },
                        { label = "Count", kind = "count", n = 7 },
                    } },
                },
            })
            assert(out == "panel opened: Standalone Panel", "Unexpected Open result: " .. tostring(out))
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
            WC.Link.Run({ kind = "panel", title = "With Issue", issues = { "bad section" },
                sections = { { kind = "facts", rows = { { label = "Ok", kind = "count", n = 1 } } } } })
            assert(#issues == 1 and issues[1] == "bad section", "PANEL_ISSUE must emit without Sandbox")
        """)
        sim.tick(frames=4)
        self._assert_clean(sim)

        # Verify SavedVariables persistence across /reload with zero Agent
        warm = sim.reload()
        self.assertEqual(warm.lua_errors, [], f"Reload errors: {warm.lua_errors}")
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertIn("WowCompanion_Panels", sim.loaded_addons)
        sim.lua.execute(r"""
            assert(WC.Panel.IsOpen(""), "Standalone panel must persist across /reload")
            assert(WC.Panel.Title("") == "With Issue", "Persisted title mismatch: " .. tostring(WC.Panel.Title("")))
        """)
        self._assert_clean(sim)

    def test_harvest_checklist_headless_without_window_or_compendium_ui(self) -> None:
        sim = self._boot_subset(["WowCompanion", "Harvest", "Harvest_Checklist"])
        self._run_harvest_checklist_headless(sim)

    def _run_harvest_checklist_headless(self, sim: WoWSim) -> None:
        self.assertIn("Harvest_Checklist", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Window", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Compendium", sim.loaded_addons)
        self.assertNotIn("Compendium_Professions", sim.loaded_addons)

        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.add_bag_item(8170, count=20)
        sim.move_to(1451, 0.518, 0.391, zone="Silithus", subzone="Cenarion Hold")
        sim.tick(frames=6)

        sim.lua.execute(r"""
            assert(WC.Window == nil, "WC.Window must not exist without WowCompanion_Window")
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
            assert(home.title == "Home", "unexpected home page title: " .. tostring(home.title))
        """)
        sim.tick(frames=4)
        self._assert_clean(sim)

if __name__ == "__main__":
    unittest.main()
