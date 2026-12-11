"""Offline tests for tools/places_pack.py, addon/Harvest_Checklist/Fused.lua, and BookMap fused hooks.

Run with:
    python -I tools/guard.py tools/test_places_pack.py
"""
import math
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame
import places_fusion as pf
import places_pack as pp
import places_truth as pt

ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "addon" / "Harvest_Checklist"


def _make_edge(t, near, edge="near", prev=None, xy=(200.0, 200.0), npc=100, ui=1451,
               guid="H-1", scope=1, life=1, speed=0.0, dead=0):
    e = pf.Edge()
    e.scope, e.life, e.guid, e.npc, e.ui = scope, life, guid, npc, ui
    e.t, e.edge, e.near, e.prev, e.xy, e.range = t, edge, near, prev, xy, None
    e.dead, e.loading, e.tap, e.combat = dead, 0, 0, 0
    e.threat, e.mine, e.speed, e.runspeed, e.reach, e.rungs = -1, 0, speed, 8.0, 45.0, 1
    e.flips, e.blur, e.pos_sigma = [], 0.0, 0.0
    return e


def _make_soft(t, facing, xy=(200.0, 200.0), npc=100, ui=1451, guid="H-1", scope=1, life=1,
               soft="enemy", arc=1, reach=45.0):
    s = pf.Soft()
    s.scope, s.life, s.guid, s.npc, s.ui = scope, life, guid, npc, ui
    s.t, s.soft, s.arc, s.reach, s.facing, s.xy = t, soft, arc, reach, facing, xy
    s.near, s.combat, s.target, s.threat, s.blur = None, 0, 0, -1, 0.0
    return s


def _load_fused_lua():
    lua = luagame.runtime()
    lua.execute("HarvestChecklist = {}")
    lua.execute((ADDON / "Grid.lua").read_text(encoding="utf-8"))
    lua.execute("""
HarvestChecklist.Sources = {
    Places = function()
        local d = CompendiumPlaces
        if type(d) == "table" and (type(d.mine) == "table" or type(d.shipped) == "table") then return d end
    end
}
""")
    lua.execute((ADDON / "Fused.lua").read_text(encoding="utf-8"))
    return lua


class PlacesPackTest(unittest.TestCase):
    def test_rle_round_trip_into_native_grid_lua_shapes(self):
        lua = _load_fused_lua()
        G = lua.globals().HarvestChecklist.Grid
        F = lua.globals().HarvestChecklist.Fused

        cells = {(10, 5), (11, 5), (12, 5), (15, 5), (10, 6), (11, 6), (20, 9)}
        encoded = pp.encode_rle(cells)
        self.assertEqual(encoded, "5:10-12,15;6:10-11;9:20")

        shape = F.ParseShape(encoded, 4)
        self.assertEqual(shape.step, 4)
        self.assertEqual(shape.j0, 5)
        self.assertEqual(shape.j1, 9)
        self.assertEqual(shape.n, len(cells))

        # Every encoded cell center is inside; neighbors outside are not
        for i, j in cells:
            self.assertTrue(G.InShape(shape, (i + 0.5) * 4, (j + 0.5) * 4))
        self.assertFalse(G.InShape(shape, (13 + 0.5) * 4, (5 + 0.5) * 4))
        self.assertFalse(G.InShape(shape, (10 + 0.5) * 4, (7 + 0.5) * 4))

        # Native Grid.lua geometry operations (ShapeBox, Outline, Fill, ShapeWithin) work directly
        box = G.ShapeBox(shape)
        self.assertEqual((box[1], box[2], box[3], box[4]), (40, 20, 84, 40))
        outline = G.Outline(shape)
        self.assertGreater(len(outline), 0)
        fill = G.Fill(shape)
        self.assertGreater(len(fill), 0)

        sub_shape = F.ParseShape(pp.encode_rle({(10, 5), (11, 5), (10, 6)}), 4)
        self.assertTrue(G.ShapeWithin(sub_shape, shape))
        self.assertFalse(G.ShapeWithin(shape, sub_shape))

    def test_shipped_vs_local_provenance_and_live_cutoff(self):
        lua = _load_fused_lua()
        F = lua.globals().HarvestChecklist.Fused

        # Empty shipped shell -> HasAny() false, Get() nil
        lua.execute((ROOT / "addon" / "Compendium_Places" / "Data.lua").read_text(encoding="utf-8"))
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))

        # Populate shipped and mine packs with overlapping and distinct entries
        lua.execute("""
CompendiumPlaces.shipped = {
    schema = 1, cutoff = 1000, step = 4, built = "2026-12-10",
    entries = {
        ["11737:1451"] = "10,8,4,both\\t\\t5:10-11\\t5:9-12;6:9-12",
        ["4949:1454"] = "5,5,2,calm\\t318.2,379.4\\t94:79\\t94:79",
    },
}
CompendiumPlaces.mine = {
    schema = 1, cutoff = 2000, step = 4, built = "2026-12-11",
    entries = {
        ["11737:1451"] = "25,20,10,both\\t\\t5:10\\t5:10-11",
    },
}
""")
        self.assertTrue(F.HasAny())
        # Personal pack wins over shipped for 11737:1451
        e_mine = F.Get(11737, 1451)
        self.assertEqual(e_mine.source, "mine")
        self.assertEqual(e_mine.cutoff, 2000)
        self.assertEqual(e_mine.meta.lives, 25)
        self.assertEqual(e_mine.core.n, 1)
        self.assertEqual(e_mine.body.n, 2)
        # Cached on repeat call (same Lua table object)
        self.assertTrue(lua.eval("function(a, b) return a == b end")(F.Get(11737, 1451), e_mine))

        # Shipped pack serves 4949:1454 with pins
        e_ship = F.Get(4949, 1454)
        self.assertEqual(e_ship.source, "shipped")
        self.assertEqual(e_ship.cutoff, 1000)
        self.assertEqual(len(e_ship.pins), 1)
        self.assertAlmostEqual(e_ship.pins[1].x, 318.2, places=3)
        self.assertAlmostEqual(e_ship.pins[1].y, 379.4, places=3)

        # Live session cutoff check
        fn = lua.eval("""function(F)
            return {
                older = F.HasNewerLive({ last = 1999 }, 2000),
                equal = F.HasNewerLive({ last = 2000 }, 2000),
                newer = F.HasNewerLive({ last = 2001 }, 2000),
                claimed = F.HasNewerLive({ last = 2500, claimed = true }, 2000),
                mover = F.HasNewerLive({ movers = { { last = 2100 } } }, 2000),
                seen = F.HasNewerLive({ last = 1500 }, 2000, 2200),
            }
        end""")
        res = fn(F)
        self.assertFalse(res.older)
        self.assertFalse(res.equal)
        self.assertTrue(res.newer)
        self.assertFalse(res.claimed)
        self.assertTrue(res.mover)
        self.assertTrue(res.seen)

    def test_pack_build_write_and_load_with_optional_soft_boost(self):
        maps = {1451: pt.Frame(1, 1000.0, 1000.0, 1000.0, 1000.0)}
        # Build a stationary NPC (station in log) and a roaming NPC (single ring crossing)
        tracks = {
            "Creature-0-1-1-1-4949-0001": [(10.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
            "Creature-0-1-1-1-4949-0002": [(20.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
        }
        deaths = {}
        # Stationary NPC 4949 edges crossing ring A at 29.5 yd (calibrates sensors too)
        s_edges = []
        prev = None
        for idx, (dx, near) in enumerate([(40.0, 0), (29.5, 9), (20.0, 9), (29.5, 0), (40.0, 0)]):
            e = _make_edge(10.0 + idx * 0.5, near, "in" if idx == 0 else "near", prev=prev,
                           xy=(300.0 + dx, 400.0), npc=4949, ui=1451, guid="H-4949")
            s_edges.append(e)
            prev = e

        # Moving NPC 11737: single crossing of ring A from (500, 500) -> 360-deg ring without soft
        m0 = _make_edge(50.0, 0, "in", xy=(500.0, 500.0), npc=11737, ui=1451, guid="H-11737", speed=2.5)
        m1 = _make_edge(50.2, 9, "near", prev=m0, xy=(500.0, 500.0), npc=11737, ui=1451, guid="H-11737", speed=2.5)
        lives = {"H-4949": s_edges, "H-11737": [m0, m1]}

        # 1. Baseline build with ZERO soft records works cleanly
        entries_base, stats_base = pp.build_entries(lives, {}, [], {}, {}, tracks, deaths, maps, step=4)
        self.assertIn("4949:1451", entries_base)
        self.assertIn("11737:1451", entries_base)
        self.assertTrue(stats_base["pair_details"][4949, 1451]["still"])
        self.assertEqual(len(stats_base["pair_details"][4949, 1451]["pins"]), 1)
        self.assertFalse(stats_base["pair_details"][11737, 1451]["still"])
        self.assertEqual(stats_base["pair_details"][11737, 1451]["pins"], [])
        base_body_11737 = stats_base["pair_details"][11737, 1451]["body_cells"]

        # 2. Add calibrated soft records on station 4949 (to calibrate cone) + 1 soft observation on 11737
        soft_by_life = {
            "H-4949": [
                _make_soft(10.0 + i * 0.2, facing=math.pi / 2 + (i - 3) * 0.15, xy=(320.0, 400.0),
                           npc=4949, ui=1451, guid="H-4949", soft="enemy", arc=1)
                for i in range(8)
            ],
            "H-11737": [
                _make_soft(50.2, facing=0.0, xy=(500.0, 500.0), npc=11737, ui=1451, guid="H-11737",
                           soft="enemy", arc=1)
            ],
        }
        entries_soft, stats_soft = pp.build_entries(lives, {}, [], {}, soft_by_life, tracks, deaths, maps, step=4)
        self.assertGreaterEqual(stats_soft["soft_samples"], 5)
        soft_body_11737 = stats_soft["pair_details"][11737, 1451]["body_cells"]
        self.assertLess(soft_body_11737, base_body_11737)

        # 3. Write pack to disk and load into Lua + Fused.lua
        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp, entries_soft, cutoff=1797000000, step=4, built="2026-12-11", namespace="mine")
            self.assertTrue((Path(tmp) / "Compendium_PlacesLocal.toc").is_file())
            lua = _load_fused_lua()
            for f in files:
                lua.execute(f.read_text(encoding="utf-8"))
            F = lua.globals().HarvestChecklist.Fused
            G = lua.globals().HarvestChecklist.Grid
            self.assertTrue(F.HasAny())
            e_thrall = F.Get(4949, 1451)
            self.assertEqual(e_thrall.source, "mine")
            self.assertEqual(len(e_thrall.pins), 1)
            self.assertAlmostEqual(e_thrall.pins[1].x, 300.0, delta=0.5)
            self.assertAlmostEqual(e_thrall.pins[1].y, 400.0, delta=0.5)
            self.assertTrue(G.ShapeWithin(e_thrall.core, e_thrall.body))
            e_flayer = F.Get(11737, 1451)
            self.assertTrue(G.ShapeWithin(e_flayer.core, e_flayer.body))

    def test_bookmap_place_layers_fused_shipped_unseen_and_live_overlay(self):
        """Exercise BookMap.lua's UI.placeLayers directly in Lua 5.1 for Fused look."""
        lua = luagame.runtime()
        # Minimal environment to load Grid.lua, MapArt.lua, Sources.lua, Fused.lua, BookMap.lua
        lua.execute("""
WC = {
    Style = { BRONZE_LIT = { 0.9, 0.7, 0.3, 1 } },
    HasAtlas = function() return false end,
    InCombat = function() return false end,
    Mouse = function() return false end,
    Say = function() end,
    Perf = { Wrap = function(_, fn) return fn end },
    ChildFrame = function() return CreateFrame("Frame") end,
    Companion = { AddTab = function() end },
}
function CreateFrame()
    local f = { shown = false }
    function f:SetScript() end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetSize() end
    function f:ClearAllPoints() end
    function f:SetPoint() end
    function f:GetWidth() return 400 end
    function f:GetHeight() return 300 end
    function f:GetFrameLevel() return 1 end
    function f:SetFrameLevel() end
    function f:SetScale() end
    return f
end
CompendiumPlaces = {
    shipped = {
        schema = 1, cutoff = 1000, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = "5,5,2,calm\\t500,500\\t12:12\\t12:11-13",
        },
    },
    mine = {
        schema = 1, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = "20,15,8,both\\t\\t10:10-11\\t10:9-12;11:9-12",
        },
    },
}
HarvestChecklist = {
    Game = { ArtLayers = function() end, ArtTiles = function() return {} end, MapArtID = function() return 0 end, Facing = function() return 0 end },
    MapOverlays = {},
    Places = {},
    Book = {
        Drawn = function(p) return p and p.apart or nil end,
        Apart = function() return {} end,
        Pins = function(p) return p and p.spots or {} end,
        Middle = function() return nil end,
    },
    Map = function() return { w = 1000, h = 1000, cols = 50, rows = 50 } end,
}
""")
        for fname in ("Grid.lua", "Sources.lua", "MapArt.lua", "Fused.lua"):
            lua.execute((ADDON / fname).read_text(encoding="utf-8"))
        lua.execute("""
HarvestChecklist.BookState = {
    FX = { othersAt = function() return {} end },
    P = {}, L = {}, M = {}, UI = { mini = CreateFrame(), shapes = CreateFrame(), marks = CreateFrame(), arrow = CreateFrame(), canvas = CreateFrame(), view = CreateFrame() },
    nav = { Top = function() return { place = { kind = "thing" } } end },
    ART = { quest = "q" }, heats = {},
    RANK = { extent = 1, tiers = 2, view = 3, open = 4, keep = 5 },
    jobs = {},
    want = function() end,
    asking = function() end,
    walksUnknown = function() return false end,
    keyOf = function(e) return "npc:" .. tostring(e.npc) end,
    spent = function() return false end,
    pace = function() end,
    prepare = function() end,
    heatOf = function() return nil end,
    best = function() end, nameOf = function() return "x" end, zoneName = function() return "z" end,
    lastMap = function() end, player = function() return nil end, yards = function() return "" end,
    join = function() return "" end, entryAtlas = function() return "atlas" end,
}
""")
        lua.execute((ADDON / "BookMap.lua").read_text(encoding="utf-8"))

        # Check default look picked Fused because CompendiumPlaces has entries
        res = lua.eval("""(function()
            local UI = HarvestChecklist.BookState.UI
            local G = HarvestChecklist.Grid
            local defName = UI.WHERE[UI.where].name

            -- 1. Personal pack entry without newer live observations -> body + core only (2 shapes)
            local l1 = { marks = {} }
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {}, last = 1900 } }, l1, "panel")

            -- 2. Personal pack entry WITH newer live observations after cutoff -> body + core + live overlay (3 shapes + live pin)
            local liveShape = G.BoxShape(100, 100, 112, 112)
            local l2 = { marks = {} }
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 2500 } }, map = 1451,
                placed = { spots = { { x = 105, y = 105 } }, areas = {}, apart = liveShape, drawn = liveShape, last = 2500 } }, l2, "panel")

            -- 3. Shipped entry for UNSEEN creature -> half alpha + pin other=true
            local l3 = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, unseen = true, maps = {} }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, l3, "panel")

            -- 4. Shipped entry for SEEN creature -> full alpha + pin other=nil
            local l4 = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, maps = { [1454] = 900 } }, map = 1454, placed = { spots = {}, areas = {}, last = 900 } }, l4, "panel")

            return {
                defName = defName,
                l1_shapes = #l1.shapes,
                l1_body_edge = l1.shapes[1].edge ~= nil,
                l1_core_edge = l1.shapes[2].edge ~= nil,
                l2_shapes = #l2.shapes,
                l2_marks = #l2.marks,
                l3_core_alpha = l3.shapes[2].fill[4],
                l3_pin_other = l3.marks[1].other == true,
                l4_core_alpha = l4.shapes[2].fill[4],
                l4_pin_other = l4.marks[1].other == true,
            }
        end)()""")
        self.assertEqual(res.defName, "Fused")
        self.assertEqual(res.l1_shapes, 2)
        self.assertFalse(res.l1_body_edge)
        self.assertTrue(res.l1_core_edge)
        self.assertEqual(res.l2_shapes, 3)
        self.assertEqual(res.l2_marks, 1)
        self.assertAlmostEqual(res.l3_core_alpha, res.l4_core_alpha * 0.5, places=4)
        self.assertTrue(res.l3_pin_other)
        self.assertFalse(res.l4_pin_other)

    def test_pair_stationary_tolerates_rare_ceremony_step_but_detects_patrol(self):
        # 100 calm points at (445, 354) + 1 rare 4 yd step (like Thrall world buff) -> stationary
        still_track = [(float(i), 1454, 445.1, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(100)]
        still_track[50] = (50.0, 1454, 449.2, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src")
        self.assertTrue(pp._pair_stationary(4949, 1454, {}, [], [], [still_track], 4))

        # Patrolling guard moving 8 yd every step -> not stationary
        patrol_track = [(float(i), 1454, 700.0 + i * 8.0, 670.0, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(10)]
        self.assertFalse(pp._pair_stationary(3296, 1454, {}, [], [], [patrol_track], 4))


if __name__ == "__main__":
    unittest.main()
