"""Third-party Forever 1.60.1 addon torture-test & regression suite for WoWSim.

Covers our own Companion + SimpleController stack (always run) plus the
6 real-world Forever 1.60.1 third-party suites (LayerSwap, DungeonNav, Polestar,
Auctionator, EllesmereUI, and ElvUI 16.04 Forever) when their local directories
are present. Any missing external addon directory auto-skips cleanly on CI boxes.
"""
from __future__ import annotations

import os
from pathlib import Path
import sys
import unittest

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.boot import compatibility_stack, discover_all_addons
from wowsim.client import WoWSim

WOW_ADDONS = Path(os.environ.get("WC_WOW_ADDONS", r"S:\World of Warcraft\_forever_\Interface\AddOns"))
STAGED_ADDONS = Path(os.environ.get("WC_STAGED_ADDONS", r"S:\wc-think\wowsim-compat\addons"))


def _click_matching(lua, substr: str) -> str:
    return str(lua.eval(f"""(function()
        local target = ({substr!r}):lower()
        for idx, f in ipairs(FRAMES) do
            if f:IsVisible() then
                local clickable = f.kind == "Button" or f.kind == "CheckButton"
                    or (f.scripts and (f.scripts.OnClick or f.scripts.OnMouseDown or f.scripts.OnMouseUp))
                if clickable then
                    local parts = {{}}
                    if type(f.name) == "string" then parts[#parts+1] = f.name end
                    if type(f.text) == "string" then parts[#parts+1] = f.text end
                    if type(f.fontString) == "table" and type(f.fontString.text) == "string" then
                        parts[#parts+1] = f.fontString.text
                    end
                    for _, r in ipairs(f.regions or {{}}) do
                        if r.kind == "FontString" and type(r.text) == "string" then parts[#parts+1] = r.text end
                    end
                    for _, c in ipairs(f.children or {{}}) do
                        if c.kind == "FontString" and type(c.text) == "string" then parts[#parts+1] = c.text end
                    end
                    local hay = table.concat(parts, " "):lower()
                    if hay:find(target, 1, true) then
                        TRIGGER(f, "OnMouseDown", "LeftButton")
                        if f.Click then f:Click("LeftButton", false) end
                        TRIGGER(f, "OnMouseUp", "LeftButton")
                        return idx .. ":" .. hay:sub(1, 80)
                    end
                end
            end
        end
        return ""
    end)()"""))


def _run_slash(lua, command: str, arg: str = "") -> bool:
    cmd_l = command.strip().lower()
    fn = lua.eval("""function(cmd_l, arg)
        for k, v in pairs(_G) do
            if type(k) == "string" and k:sub(1, 6) == "SLASH_"
               and type(v) == "string" and v:lower() == cmd_l then
                local tag = k:match("^SLASH_(.+)%d+$")
                if tag and SlashCmdList and SlashCmdList[tag] then
                    SlashCmdList[tag](arg or "")
                    return true
                end
            end
        end
        return false
    end""")
    return bool(fn(cmd_l, arg))


class ThirdPartyCompatTests(unittest.TestCase):
    def test_companion_and_simplecontroller_stack(self):
        import work_budget

        def run_stack(addon_root: Path):
            stack = compatibility_stack(addon_root)
            sim = WoWSim(addon_root=addon_root, addons=stack)
            rep = sim.boot()
            w0 = int(sim.lua.eval("WORK_INSTRUCTIONS()"))
            sim.tick(0.1)
            tick_work = int(sim.lua.eval("WORK_INSTRUCTIONS()")) - w0
            return sim, rep, stack, tick_work

        addon_root = ROOT / "addon"
        sim, rep, stack, tick_work = run_stack(addon_root)
        self.assertGreaterEqual(len(stack), 24)
        self.assertEqual(rep.lua_errors, [])
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(rep.wc_problems, [])
        self.assertEqual(rep.duplicate_files, [], f"Duplicate files loaded: {rep.duplicate_files}")
        self.assertEqual(len(rep.addons_loaded), len(set(rep.addons_loaded)), "Duplicate addons loaded")
        head_work = {
            "boot_instructions": rep.boot_instructions,
            "tick_instructions": tick_work,
            "files_loaded": rep.files_loaded,
        }
        work_budget.compare_to_base(
            "wowsim_thirdparty",
            ["addon"],
            lambda root: (lambda r: {
                "boot_instructions": r[1].boot_instructions,
                "tick_instructions": r[3],
                "files_loaded": r[1].files_loaded,
            })(run_stack(root / "addon")),
            head=head_work,
            key_files=[Path(__file__), TOOLS / "wowsim" / "client.py"],
        )

    @unittest.skipUnless((WOW_ADDONS / "LayerSwap").is_dir(), "LayerSwap not installed locally")
    def test_layerswap(self):
        sim = WoWSim(addon_root=WOW_ADDONS, addons=["LayerSwap"])
        sim.boot()
        self.assertTrue(_run_slash(sim.lua, "/ls"))
        sim.tick(0.1)
        self.assertEqual(sim.lua_errors, [])

    @unittest.skipUnless((WOW_ADDONS / "DungeonNav").is_dir(), "DungeonNav not installed locally")
    def test_dungeonnav_interactive(self):
        sim = WoWSim(addon_root=WOW_ADDONS, addons=["DungeonNav"], enable_ui=True)
        sim.boot()
        self.assertTrue(_run_slash(sim.lua, "/dnav"))
        sim.tick(0.1)
        self.assertTrue(_click_matching(sim.lua, "Razorclaw the Butcher"))
        sim.tick(0.05)
        self.assertTrue(_click_matching(sim.lua, "3D"))
        sim.tick(0.05)
        self.assertEqual(sim.lua_errors, [])

    @unittest.skipUnless((WOW_ADDONS / "Polestar").is_dir(), "Polestar not installed locally")
    def test_polestar_all_addons_and_lod(self):
        ps = [n for n in sorted(discover_all_addons(WOW_ADDONS)) if n.startswith("Polestar")]
        self.assertGreaterEqual(len(ps), 3)
        sim = WoWSim(addon_root=WOW_ADDONS, addons=ps, enable_ui=True)
        sim.boot()
        self.assertTrue(bool(sim.lua.eval("C_AddOns.LoadAddOn('Polestar_Nav_Kalimdor')")))
        self.assertTrue(bool(sim.lua.eval("C_AddOns.LoadAddOn('Polestar_Guides_Horde')")))
        sim.tick(0.1)
        self.assertTrue(_click_matching(sim.lua, "Start guide"))
        sim.tick(0.1)
        self.assertEqual(sim.lua_errors, [])

        sim2 = WoWSim(addon_root=WOW_ADDONS, addons=ps, enable_ui=True)
        sim2.boot()
        self.assertTrue(bool(sim2.lua.eval("C_AddOns.LoadAddOn('Polestar_Nav_Kalimdor')")))
        self.assertTrue(bool(sim2.lua.eval("C_AddOns.LoadAddOn('Polestar_Guides_Horde')")))
        sim2.tick(0.1)
        self.assertTrue(_click_matching(sim2.lua, "Browse guides"))
        sim2.tick(0.1)
        self.assertEqual(sim2.lua_errors, [])

    @unittest.skipUnless((WOW_ADDONS / "Auctionator").is_dir(), "Auctionator not installed locally")
    def test_auctionator_ah_tabs(self):
        sim = WoWSim(addon_root=WOW_ADDONS, addons=["Auctionator"], enable_ui=True)
        sim.boot()
        sim.lua.execute("AuctionHouseFrame:Show()")
        sim.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", sim.lua.eval("Enum.PlayerInteractionType.Auctioneer"))
        sim.fire_event("AUCTION_HOUSE_SHOW")
        sim.tick(0.2)
        self.assertEqual(sim.lua_errors, [])
        for tab_name in ("Shopping", "Selling", "Cancelling"):
            self.assertTrue(_click_matching(sim.lua, tab_name), f"Auctionator tab missing: {tab_name}")
            sim.tick(0.05)
        self.assertEqual(sim.lua_errors, [])

    @unittest.skipUnless((STAGED_ADDONS / "EllesmereAddOns").is_dir(), "EllesmereAddOns not staged locally")
    def test_ellesmere_ui_20_eager_and_lod_options(self):
        root = STAGED_ADDONS / "EllesmereAddOns"
        specs = discover_all_addons(root)
        eager = [n for n, sp in sorted(specs.items()) if not sp.load_on_demand]
        self.assertEqual(len(eager), 20)
        sim = WoWSim(addon_root=root, addons=eager, enable_ui=True, blizzard_ui=True)
        sim.boot()
        for _ in range(4):
            sim.tick(0.2)
        self.assertEqual(sim.lua_errors, [])
        sim.lua.execute("""
            EllesmereUIDB = EllesmereUIDB or {}
            EllesmereUIDB.setupWizardDone = true
            EllesmereUI._setupWizardDue = nil
            EllesmereUI._setupWizardActive = nil
            SlashCmdList.EUIOPTIONS("")
        """)
        for _ in range(6):
            sim.tick(0.05)
        self.assertTrue(bool(sim.lua.eval("C_AddOns.IsAddOnLoaded('EllesmereUIOptions')")))
        self.assertTrue(bool(sim.lua.eval("EllesmereUI:IsShown()")))
        for label in ("Cooldown Manager", "Unit Frames"):
            self.assertTrue(_click_matching(sim.lua, label), f"EllesmereUI sidebar item missing: {label}")
            for _ in range(3):
                sim.tick(0.05)
            self.assertTrue(bool(sim.lua.eval("EllesmereUI:GetActivePage() ~= nil")))
        self.assertEqual(sim.lua_errors, [])

    @unittest.skipUnless((STAGED_ADDONS / "ElvUI_Packaged").is_dir(), "ElvUI 16.04 not staged locally")
    def test_elvui_1604_forever_and_lod_options(self):
        root = STAGED_ADDONS / "ElvUI_Packaged"
        sim = WoWSim(
            addon_root=root,
            addons=["ElvUI_Libraries", "ElvUI"],
            enable_ui=True,
            blizzard_ui=True,
        )
        sim.boot()
        for _ in range(8):
            sim.tick(0.2)
        self.assertTrue(bool(sim.lua.eval("ElvUI and ElvUI[1] and ElvUI[1].Initialized")))
        self.assertEqual(sim.lua_errors, [])
        self.assertTrue(_run_slash(sim.lua, "/ec"))
        for _ in range(5):
            sim.tick(0.2)
        self.assertTrue(bool(sim.lua.eval("C_AddOns.IsAddOnLoaded('ElvUI_Options')")))
        self.assertTrue(bool(sim.lua.eval("ElvUI[1].Libs.AceConfigDialog.OpenFrames.ElvUI ~= nil")))
        self.assertEqual(sim.lua_errors, [])


if __name__ == "__main__":
    unittest.main()
