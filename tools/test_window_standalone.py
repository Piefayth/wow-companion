"""Proof that WowCompanion_Window + Compendium / Counter / Errands boot, open,
navigate, switch tabs (L1/R1), and open Triangle/Drawer menus under real Lua 5.1
WoWSim with WowCompanion_Agent and WowCompanion_Link completely disabled.
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from wowsim.client import WoWSim


class StandaloneWindowTests(unittest.TestCase):
    def _assert_clean(self, sim: WoWSim) -> None:
        self.assertEqual(sim.lua_errors, [], f"Lua errors: {sim.lua_errors}")
        self.assertEqual(sim.wc_problems, [], f"WC problems: {sim.wc_problems}")

    def test_compendium_without_agent_or_link(self) -> None:
        sim = WoWSim(
            addons=["WowCompanion", "WowCompanion_Window", "Harvest", "Harvest_Checklist"],
            enable_ui=True,
        )
        sim.boot()
        self.assertNotIn("WowCompanion_Agent", sim.loaded_addons)
        self.assertNotIn("WowCompanion_Link", sim.loaded_addons)
        self.assertIn("WowCompanion_Window", sim.loaded_addons)
        self.assertIn("Harvest_Checklist", sim.loaded_addons)

        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.add_bag_item(8170, count=20)
        sim.move_to(1451, 0.518, 0.391, zone="Silithus", subzone="Cenarion Hold")
        sim.tick(frames=6)

        # Open Companion window via neutral WC.Tap.Fire() (no Agent or Link!)
        sim.lua.execute(r"""
            assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
            assert(WC.Link == nil, "WC.Link must not exist without WowCompanion_Link")
            assert(WC.Panel == nil, "WC.Panel must not exist without WowCompanion_Agent")
            assert(WC.Pad == nil, "WC.Pad must not exist without WowCompanion_Link")
            assert(WC.ConvMenu == nil, "WC.ConvMenu must not exist without WowCompanion_Agent")
            assert(WC.Window and WC.Window.Get and WC.Drawer, "WowCompanion_Window API missing")

            WC.Tap.Fire()
            local win = assert(WC.Window.Built(), "Window did not build on Tap.Fire")
            assert(win:IsShown(), "Window must be shown after Tap.Fire")
            assert(#win.Tabs == 2, "Expected 2 tabs (Compendium, Settings), got " .. tostring(#win.Tabs))
            assert(win.Tabs[1].Text:GetText() == "Compendium", "Tab 1 must be Compendium")
            assert(win.Tabs[2].Text:GetText() == "Settings", "Tab 2 must be Settings")
            assert(win.currentTab == 1, "Initial tab must be Compendium (1)")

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
            assert(win.currentTab == 2, "R1 must switch to Settings (tab 2), got " .. tostring(win.currentTab))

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
            assert(win.currentTab == 1, "L1 must return to Compendium (tab 1), got " .. tostring(win.currentTab))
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
            assert(WC.Window.Built().currentTab == 2)
            assert(WC.Pages.ShowTab("Compendium"))
            assert(WC.Window.Built().currentTab == 1)
        """)
        sim.set_input_mode("controller")
        sim.tick(frames=4)

        self._assert_clean(sim)

    def test_compendium_counter_errands_without_agent_or_link(self) -> None:
        sim = WoWSim(
            addons=[
                "WowCompanion",
                "WowCompanion_Window",
                "WowCompanion_Market",
                "WowCompanion_Bags",
                "WowCompanion_Errands",
                "Harvest",
                "Harvest_Checklist",
            ],
            enable_ui=True,
        )
        sim.boot()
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
            assert(win.currentTab == #names, "Full R1 cycle must return to starting tab")
            -- Close via neutral WC.Tap.Fire()
            WC.Tap.Fire()
            assert(not win:IsShown(), "Second Tap.Fire must hide window")
        """)
        sim.tick(frames=4)
        self._assert_clean(sim)


if __name__ == "__main__":
    unittest.main()
