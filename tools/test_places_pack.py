"""Offline tests for tools/places_pack.py (schema 2), addon/Harvest_Checklist/Fused.lua, and BookMap unified density hooks.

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
    lua.execute("HarvestChecklist = { Places = { SPOT = 11.6 } }")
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
    def test_quantized_rle_round_trip_into_native_grid_lua_shape(self):
        lua = _load_fused_lua()
        G = lua.globals().HarvestChecklist.Grid
        F = lua.globals().HarvestChecklist.Fused

        # Build a density field with distinct levels across adjacent cells
        density = {
            (10, 5): 0.2, (11, 5): 0.2, (12, 5): 0.8, (15, 5): 1.0,
            (10, 6): 0.5, (11, 6): 0.5, (20, 9): 0.05,
        }
        peak, qcells = pp.quantize_density(density, set(density), pp.Q_MAX)
        self.assertAlmostEqual(peak, 1.0, places=6)
        self.assertEqual(qcells[(15, 5)], 15)
        self.assertEqual(qcells[(10, 5)], 3)
        self.assertEqual(qcells[(12, 5)], 12)
        self.assertEqual(qcells[(20, 9)], 1)

        encoded = pp.encode_quantized_rle(qcells)
        self.assertEqual(encoded, "5:10-11=3,12=c,15=f;6:10-11=8;9:20=1")

        rows, shape = F.ParseGrid(encoded, 4)
        self.assertEqual(shape.step, 4)
        self.assertEqual(shape.j0, 5)
        self.assertEqual(shape.j1, 9)
        self.assertEqual(shape.n, len(density))

        # Adjacent runs with different levels (10-11=3 and 12=c) merge into one binary span 10..12 in shape
        row5_bin = shape.rows[5]
        self.assertEqual((row5_bin[1], row5_bin[2], row5_bin[3], row5_bin[4]), (10, 12, 15, 15))
        # Quantized runs preserve exact level per run
        row5_q = rows[5]
        self.assertEqual(tuple(row5_q[i] for i in range(1, 10)), (10, 11, 3, 12, 12, 12, 15, 15, 15))

        # Every encoded cell center is inside; neighbors outside are not
        for i, j in density:
            self.assertTrue(G.InShape(shape, (i + 0.5) * 4, (j + 0.5) * 4))
        self.assertFalse(G.InShape(shape, (13 + 0.5) * 4, (5 + 0.5) * 4))
        self.assertFalse(G.InShape(shape, (10 + 0.5) * 4, (7 + 0.5) * 4))

        # Native Grid.lua geometry operations work directly on hydrated shape
        box = G.ShapeBox(shape)
        self.assertEqual((box[1], box[2], box[3], box[4]), (40, 20, 84, 40))
        outline = G.Outline(shape)
        self.assertGreater(len(outline), 0)

    def test_shipped_vs_local_provenance_schema2_only_and_live_cutoff(self):
        lua = _load_fused_lua()
        F = lua.globals().HarvestChecklist.Fused

        # Empty shipped shell (schema 2) -> HasAny() false, Get() nil
        lua.execute((ROOT / "addon" / "Compendium_Places" / "Data.lua").read_text(encoding="utf-8"))
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))

        # Schema 1 packs are cleanly ignored (zero backwards-compatibility shims)
        lua.execute("""
CompendiumPlaces.mine = {
    schema = 1, cutoff = 1000, step = 4, built = "2026-12-10",
    entries = { ["11737:1451"] = "10,8,4,both\\t\\t5:10\\t5:10-11" },
}
""")
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))

        # Populate schema-2 shipped and mine packs with overlapping and distinct entries
        lua.execute("""
CompendiumPlaces.shipped = {
    schema = 2, cutoff = 1000, step = 4, built = "2026-12-10",
    entries = {
        ["11737:1451"] = "10,8,4,both,0,0.65\\t\\t5:9-12=8;6:9-12=f",
        ["4949:1454"] = "5,5,2,calm,1,4.5\\t318.2,379.4\\t94:79=f",
    },
}
CompendiumPlaces.mine = {
    schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
    entries = {
        ["11737:1451"] = "25,20,10,both,0,1.25\\t\\t5:10=f,11=7",
    },
}
""")
        self.assertTrue(F.HasAny())
        # Personal pack wins over shipped for 11737:1451
        e_mine = F.Get(11737, 1451)
        self.assertEqual(e_mine.source, "mine")
        self.assertEqual(e_mine.cutoff, 2000)
        self.assertEqual(e_mine.meta.lives, 25)
        self.assertFalse(e_mine.stationary)
        self.assertAlmostEqual(e_mine.peak, 1.25, places=4)
        self.assertEqual(e_mine.shape.n, 2)
        self.assertEqual(e_mine.maxQ, 15)
        # Cached on repeat call (same Lua table object)
        self.assertTrue(lua.eval("function(a, b) return a == b end")(F.Get(11737, 1451), e_mine))

        # Shipped pack serves 4949:1454 with stationary=true and pins
        e_ship = F.Get(4949, 1454)
        self.assertEqual(e_ship.source, "shipped")
        self.assertEqual(e_ship.cutoff, 1000)
        self.assertTrue(e_ship.stationary)
        self.assertAlmostEqual(e_ship.peak, 4.5, places=4)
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

    def test_merge_live_numerical_sum_caching_and_stationary_pin_guard(self):
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            -- Roamer with 1 baked cell (10, 10) at peak = 1.0 life-mass
            ["11737:1451"] = "10,8,4,both,0,1.0\\t\\t10:10=f",
            -- Stationary NPC pinned at (300, 400) yards on 1000x1000 map -> thousandths (300, 400), cell (75, 100)
            ["4949:1454"] = "12,10,5,calm,1,5.0\\t300,400\\t100:75=f",
        },
    },
}
""")
        res = lua.eval("""(function()
            local F = HarvestChecklist.Fused
            local G = HarvestChecklist.Grid
            local m = { w = 1000, h = 1000 }

            local roamer = F.Get(11737, 1451)
            -- 1. Empty freshPlaced -> returns exact same entry object (O(1), zero allocation)
            local sameEmpty = F.MergeLive(roamer, { spots = {}, areas = {} }, m) == roamer

            -- 2. Fresh 2x2 area overlapping (10,10) and extending to (11,11): adds 1.0/4 = 0.25 per cell
            --    Cell (10,10) becomes 1.0 + 0.25 = 1.25 (q=15), cells (11,10),(10,11),(11,11) become 0.25 (q=3)
            local freshBox = G.BoxShape(40, 40, 48, 48)
            local fpRoam = { spots = {}, areas = { { shape = freshBox } }, last = 2500 }
            local merged = F.MergeLive(roamer, fpRoam, m)
            local mergedRepeat = F.MergeLive(roamer, fpRoam, m)
            local cacheHit = (merged == mergedRepeat)

            -- 3. Stationary-pin guard: wide unflipped live disc (r=45 yd) containing pin (300, 400) -> suppressed!
            local thrall = F.Get(4949, 1454)
            local wideDisc = G.Discs({ { x = 330, y = 400 } }, 45)
            local fpWide = { spots = {}, areas = { { x = 330, y = 400, r = 45, shape = wideDisc } }, moved = false, last = 2600 }
            local guardedWide = (F.MergeLive(thrall, fpWide, m) == thrall)

            -- 4. Stationary-pin guard: gossip spot (r=11.6 yd) at (304, 400) containing existing pin -> suppressed!
            local fpNearSpot = { spots = { { x = 304, y = 400, r = 11.6 } }, areas = {}, moved = false, last = 2650 }
            local guardedNearSpot = (F.MergeLive(thrall, fpNearSpot, m) == thrall)

            -- 5. Stationary NPC with genuinely NEW narrowed spot far away at (500, 400) -> DOES merge + adds pin!
            local fpFarSpot = { spots = { { x = 500, y = 400, r = 3 } }, areas = {}, moved = false, last = 2700 }
            local mergedNewSpot = F.MergeLive(thrall, fpFarSpot, m)

            -- 6. Stationary NPC with live movement (moved = true) -> DOES merge!
            local fpMoved = {
                spots = {}, areas = {}, moved = true, last = 2800,
                movers = { { last = 2800, bounds = { { x = 320, y = 400, lo = 8, hi = 12 } } } },
            }
            local mergedMoved = F.MergeLive(thrall, fpMoved, m)

            return {
                sameEmpty = sameEmpty,
                cacheHit = cacheHit,
                mergedFlag = merged.merged == true,
                liveAdded = merged.liveAdded,
                mergedCells = merged.shape.n,
                mergedPeak = merged.peak,
                q10_10 = merged.rows[10][3],
                q11_10 = merged.rows[10][6],
                guardedWide = guardedWide,
                guardedNearSpot = guardedNearSpot,
                newSpotMerged = mergedNewSpot.merged == true,
                newSpotPins = #mergedNewSpot.pins,
                newSpotCells = mergedNewSpot.shape.n,
                movedMerged = mergedMoved.merged == true,
                movedStationary = mergedMoved.stationary == true,
                movedCells = mergedMoved.shape.n,
            }
        end)()""")
        self.assertTrue(res.sameEmpty)
        self.assertTrue(res.cacheHit)
        self.assertTrue(res.mergedFlag)
        self.assertEqual(res.liveAdded, 1)
        self.assertEqual(res.mergedCells, 4)
        self.assertAlmostEqual(res.mergedPeak, 1.25, places=4)
        self.assertEqual(res.q10_10, 15)
        self.assertEqual(res.q11_10, 3)
        self.assertTrue(res.guardedWide)
        self.assertTrue(res.guardedNearSpot)
        self.assertTrue(res.newSpotMerged)
        self.assertEqual(res.newSpotPins, 2)
        self.assertGreater(res.newSpotCells, 1)
        self.assertTrue(res.movedMerged)
        self.assertFalse(res.movedStationary)
        self.assertGreater(res.movedCells, 1)

    def test_pack_build_write_and_load_with_optional_soft_boost(self):
        maps = {1451: pt.Frame(1, 1000.0, 1000.0, 1000.0, 1000.0)}
        tracks = {
            "Creature-0-1-1-1-4949-0001": [(10.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
            "Creature-0-1-1-1-4949-0002": [(20.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
        }
        deaths = {}
        s_edges = []
        prev = None
        for idx, (dx, near) in enumerate([(40.0, 0), (29.5, 9), (20.0, 9), (29.5, 0), (40.0, 0)]):
            e = _make_edge(10.0 + idx * 0.5, near, "in" if idx == 0 else "near", prev=prev,
                           xy=(300.0 + dx, 400.0), npc=4949, ui=1451, guid="H-4949")
            s_edges.append(e)
            prev = e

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
        base_cells_11737 = stats_base["pair_details"][11737, 1451]["cells"]
        self.assertGreater(base_cells_11737, 0)

        # 2. Optional soft-target boost narrows roaming density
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
        soft_cells_11737 = stats_soft["pair_details"][11737, 1451]["cells"]
        self.assertLess(soft_cells_11737, base_cells_11737)

        # 3. Write schema-2 pack to disk and load into Lua + Fused.lua
        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp, entries_soft, cutoff=1797000000, step=4, built="2026-12-11", namespace="mine")
            self.assertTrue((Path(tmp) / "Compendium_PlacesLocal.toc").is_file())
            lua = _load_fused_lua()
            for f in files:
                lua.execute(f.read_text(encoding="utf-8"))
            F = lua.globals().HarvestChecklist.Fused
            self.assertTrue(F.HasAny())
            e_thrall = F.Get(4949, 1451)
            self.assertEqual(e_thrall.source, "mine")
            self.assertTrue(e_thrall.stationary)
            self.assertGreater(e_thrall.peak, 0)
            self.assertEqual(len(e_thrall.pins), 1)
            self.assertAlmostEqual(e_thrall.pins[1].x, 300.0, delta=0.5)
            self.assertAlmostEqual(e_thrall.pins[1].y, 400.0, delta=0.5)
            self.assertGreater(e_thrall.shape.n, 0)
            e_flayer = F.Get(11737, 1451)
            self.assertFalse(e_flayer.stationary)
            self.assertGreater(e_flayer.peak, 0)
            self.assertEqual(e_flayer.shape.n, soft_cells_11737)

    def test_bookmap_unified_fused_renderer_heat_retirement_and_legacy_guard(self):
        """Exercise BookMap.lua's unified Fused layer, Teal+Gold ramp, live merge, shipped dimming,
        heatKey == nil retirement, and UI.heatView placed == nil guard directly in Lua 5.1."""
        lua = luagame.runtime()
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
    local f = { shown = false, textures = {}, lines = {} }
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
    function f:CreateTexture()
        local t = { offsets = {} }
        function t:Show() self.shown = true end
        function t:Hide() self.shown = false end
        function t:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
        function t:ClearAllPoints() end
        function t:SetPoint(p, rel, rp, x, y) self.pt = { x, y } end
        function t:SetSize(w, h) self.sz = { w, h } end
        function t:SetVertexOffset(i, x, y) self.offsets[i] = { x, y } end
        self.textures[#self.textures + 1] = t
        return t
    end
    function f:CreateLine()
        local l = {}
        function l:Show() self.shown = true end
        function l:Hide() self.shown = false end
        function l:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
        function l:SetThickness(w) self.thick = w end
        function l:SetStartPoint() end
        function l:SetEndPoint() end
        self.lines[#self.lines + 1] = l
        return l
    end
    return f
end
CompendiumPlaces = {
    shipped = {
        schema = 2, cutoff = 1000, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = "5,5,2,calm,1,4.0\\t500,500\\t12:12=f",
        },
    },
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = "20,15,8,both,0,2.0\\t\\t10:9-10=4,11=f;11:9-11=8",
        },
    },
}
HarvestChecklist = {
    Game = { ArtLayers = function() end, ArtTiles = function() return {} end, MapArtID = function() return 0 end, Facing = function() return 0 end },
    MapOverlays = {},
    Places = { SPOT = 11.6 },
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

        res = lua.eval("""(function()
            local UI = HarvestChecklist.BookState.UI
            local laid = HarvestChecklist.BookShapes
            local G = HarvestChecklist.Grid
            local defName = UI.WHERE[UI.where].name

            -- 1. Personal pack entry without newer live -> unified fused layer, 0 legacy shapes, heatKey == nil
            local l1 = { marks = {} }
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {}, last = 1900 } }, l1, "panel", true)

            -- 2. Personal pack entry WITH newer live observations after cutoff -> merged into ONE unified fused layer
            --    (still 0 legacy shapes, NO separate light-blue live overlay, heatKey == nil!)
            local liveShape = G.BoxShape(100, 100, 112, 112)
            local l2 = { marks = {} }
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 2500 } }, map = 1451,
                placed = { spots = { { x = 105, y = 105 } }, areas = { { shape = liveShape } }, apart = liveShape, drawn = liveShape, last = 2500 } }, l2, "panel", true)

            -- 3. Shipped entry for UNSEEN creature -> fusedDim=true, half-alpha desaturated edge, pin other=true, heatKey==nil
            local l3 = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, unseen = true, maps = {} }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, l3, "panel", false)

            -- 4. Shipped entry for SEEN creature -> fusedDim=false, full edge alpha, pin other=nil, heatKey==nil
            local l4 = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, maps = { [1454] = 900 } }, map = 1454, placed = { spots = {}, areas = {}, last = 900 } }, l4, "panel", false)

            -- 5. Exercise laid.lay on a "fused" layer directly and verify Teal+Gold blend + dim alpha ratio
            local rLow, gLow, bLow, aLow = laid.blendFused(1, 15, false)
            local rHigh, gHigh, bHigh, aHigh = laid.blendFused(15, 15, false)
            local _, _, _, aHighDim = laid.blendFused(15, 15, true)
            local flayer = { kind = "fused", key = l1.fused, look = laid.FUSED_SEEN, frame = CreateFrame(), tex = {}, lines = {}, k = 1 }
            laid.lay(flayer)

            -- 6. Legacy UI.heatView with placed == nil must never error
            local heatNilOk, heatNilVal = pcall(UI.heatView, { npc = 99999, map = 1451 }, nil, nil, nil)

            -- 7. UI.isFusedEntry distinguishes fused entries vs absent entries
            local fusedYes = UI.isFusedEntry({ npc = 11737 }, 1451)
            local fusedNo = UI.isFusedEntry({ npc = 99999 }, 1451)

            return {
                defName = defName,
                l1_has_fused = l1.fused ~= nil,
                l1_shapes = #l1.shapes,
                l1_heatKey_nil = l1.heatKey == nil,
                l1_dim = l1.fusedDim == true,
                l2_has_fused = l2.fused ~= nil,
                l2_merged = l2.fused.merged == true,
                l2_shapes = #l2.shapes,
                l2_marks = #l2.marks,
                l2_heatKey_nil = l2.heatKey == nil,
                l3_dim = l3.fusedDim == true,
                l3_edge_a = l3.fusedEdge[4],
                l3_pin_other = l3.marks[1].other == true,
                l3_heatKey_nil = l3.heatKey == nil,
                l4_dim = l4.fusedDim == true,
                l4_edge_a = l4.fusedEdge[4],
                l4_pin_other = l4.marks[1].other == true,
                l4_heatKey_nil = l4.heatKey == nil,
                rLow = rLow, bLow = bLow, aLow = aLow,
                rHigh = rHigh, gHigh = gHigh, aHigh = aHigh,
                aHighDim = aHighDim,
                laid_nt = flayer.nt,
                laid_done = flayer.done == true,
                heatNilOk = heatNilOk,
                heatNilValNil = heatNilVal == nil,
                fusedYes = fusedYes,
                fusedNo = fusedNo,
            }
        end)()""")
        self.assertEqual(res.defName, "Fused")
        self.assertTrue(res.l1_has_fused)
        self.assertEqual(res.l1_shapes, 0)
        self.assertTrue(res.l1_heatKey_nil)
        self.assertFalse(res.l1_dim)
        self.assertTrue(res.l2_has_fused)
        self.assertTrue(res.l2_merged)
        self.assertEqual(res.l2_shapes, 0)
        self.assertEqual(res.l2_marks, 0)
        self.assertTrue(res.l2_heatKey_nil)
        self.assertTrue(res.l3_dim)
        self.assertAlmostEqual(res.l3_edge_a, res.l4_edge_a * 0.5, places=4)
        self.assertTrue(res.l3_pin_other)
        self.assertTrue(res.l3_heatKey_nil)
        self.assertFalse(res.l4_dim)
        self.assertFalse(res.l4_pin_other)
        self.assertTrue(res.l4_heatKey_nil)
        # Teal low -> Gold high, dimmed at exact 0.5 alpha
        self.assertLess(res.rLow, res.bLow)
        self.assertGreater(res.rHigh, 0.9)
        self.assertAlmostEqual(res.aHighDim, res.aHigh * 0.5, places=4)
        # 10:9-10=4, 11=f, 11:9-11=8 -> 3 horizontal texture spans
        self.assertEqual(res.laid_nt, 3)
        self.assertTrue(res.laid_done)
        self.assertTrue(res.heatNilOk)
        self.assertTrue(res.heatNilValNil)
        self.assertTrue(res.fusedYes)
        self.assertFalse(res.fusedNo)

    def test_pair_stationary_tolerates_rare_ceremony_step_but_detects_patrol(self):
        still_track = [(float(i), 1454, 445.1, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(100)]
        still_track[50] = (50.0, 1454, 449.2, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src")
        self.assertTrue(pp._pair_stationary(4949, 1454, {}, [], [], [still_track], 4))

        patrol_track = [(float(i), 1454, 700.0 + i * 8.0, 670.0, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(10)]
        self.assertFalse(pp._pair_stationary(3296, 1454, {}, [], [], [patrol_track], 4))


if __name__ == "__main__":
    unittest.main()
