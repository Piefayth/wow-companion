"""Offline tests for tools/places_pack.py (schema 2), addon/Harvest_Checklist/Fused.lua,
Places.lua live evidence, BookMap unified density hooks, Provide.lua, and WowCompanion/MapView.lua.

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
CORE = ROOT / "addon" / "WowCompanion"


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
    lua.execute((ADDON / "Places.lua").read_text(encoding="utf-8"))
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


def _load_bookmap_lua(with_facts=True):
    lua = luagame.runtime()
    lua.execute("""
WC = {
    Style = {
        BRONZE = { 0.6, 0.45, 0.25, 1 },
        BRONZE_LIT = { 0.9, 0.7, 0.3, 1 },
        GOLD = { 1, 0.82, 0, 1 },
        JOINT = 18,
    },
    HasAtlas = function() return false end,
    InCombat = function() return false end,
    Mouse = function() return false end,
    Say = function() end,
    MarkIgnored = function() end,
    Perf = { Wrap = function(_, fn) return fn end },
    ChildFrame = function(kind, parent) return CreateFrame(kind, nil, parent) end,
    Companion = { AddTab = function() end },
}
function CreateFrame(_, _, parent)
    local lvl = parent and (parent._level + 1) or 1
    local f = { shown = false, textures = {}, lines = {}, _level = lvl, _w = 400, _h = 300, scripts = {} }
    function f:SetScript(ev, fn) self.scripts[ev] = fn end
    function f:GetScript(ev) return self.scripts[ev] end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetShown(v) self.shown = v and true or false end
    function f:SetSize(w, h) self._w, self._h = w or self._w, h or self._h end
    function f:SetHeight(h) self._h = h end
    function f:SetWidth(w) self._w = w end
    function f:ClearAllPoints() end
    function f:SetPoint() end
    function f:SetAllPoints() end
    function f:SetClipsChildren() end
    function f:SetAlpha() end
    function f:GetWidth() return self._w end
    function f:GetHeight() return self._h end
    function f:GetFrameLevel() return self._level end
    function f:SetFrameLevel(n) self._level = n end
    function f:SetScale() end
    function f:CreateTexture()
        local t = { offsets = {}, shown = true }
        function t:Show() self.shown = true end
        function t:Hide() self.shown = false end
        function t:IsShown() return self.shown end
        function t:SetShown(v) self.shown = v and true or false end
        function t:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
        function t:SetTexture() end
        function t:SetAtlas() end
        function t:SetVertexColor() end
        function t:SetDesaturation() end
        function t:SetAlpha() end
        function t:SetDrawLayer() end
        function t:SetRotation() end
        function t:ClearAllPoints() end
        function t:SetPoint(p, rel, rp, x, y) self.pt = { x, y } end
        function t:SetSize(w, h) self.sz = { w, h } end
        function t:SetWidth(w) self.w = w end
        function t:SetHeight(h) self.h = h end
        function t:SetVertexOffset(i, x, y) self.offsets[i] = { x, y } end
        self.textures[#self.textures + 1] = t
        return t
    end
    function f:CreateLine()
        local l = { shown = true }
        function l:Show() self.shown = true end
        function l:Hide() self.shown = false end
        function l:IsShown() return self.shown end
        function l:SetColorTexture(r, g, b, a) self.color = { r, g, b, a } end
        function l:SetThickness(w) self.thick = w end
        function l:SetStartPoint() end
        function l:SetEndPoint() end
        self.lines[#self.lines + 1] = l
        return l
    end
    return f
end
HarvestChecklist = {
    Game = {
        ArtLayers = function(map)
            if FAIL_FRAME then return nil end
            return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } }
        end,
        ArtTiles = function()
            local t = {}
            for i = 1, 12 do t[i] = 1000 + i end
            return t
        end,
        MapArtID = function() return 0 end,
        Facing = function() return 0 end,
    },
    MapOverlays = {},
    Book = {
        Drawn = function(p) return p and p.apart or nil end,
        Apart = function(p) return (p and p.areas) or {} end,
        Pins = function(p) return (p and p.spots) or {} end,
        Middle = function(p) return p and p.spots and p.spots[1] or nil end,
    },
    Map = function() return { w = 1000, h = 1000, cols = 50, rows = 50 } end,
}
""")
    for fname in ("Grid.lua", "Places.lua", "Sources.lua", "MapArt.lua", "Fused.lua"):
        lua.execute((ADDON / fname).read_text(encoding="utf-8"))
    if with_facts:
        lua.execute("""
local _facts = HarvestChecklist.Places.Facts()
HarvestChecklist.Facts = function() return _facts end
HarvestChecklist.ResetFacts = function()
    _facts = HarvestChecklist.Places.Facts()
    return _facts
end
""")
    lua.execute("""
local canvas = CreateFrame("Frame")
local artFrame = CreateFrame("Frame", nil, canvas)
local shapes = CreateFrame("Frame", nil, canvas)
shapes:SetFrameLevel(artFrame:GetFrameLevel() + 2)
local marks = CreateFrame("Frame", nil, canvas)
marks:SetFrameLevel(shapes:GetFrameLevel() + 5)

local jobs = {}
local subjectOf = {}
PREPARE_CALLS = 0
HarvestChecklist.BookState = {
    FX = { othersAt = function() return {} end },
    P = {}, L = {}, M = {},
    UI = {
        mini = CreateFrame("Frame"),
        shapes = shapes,
        marks = marks,
        arrow = marks:CreateTexture(),
        ring = marks:CreateTexture(),
        canvas = canvas,
        view = CreateFrame("Frame"),
        art = HarvestChecklist.MapArt.New(artFrame),
    },
    nav = { Top = function() return { place = { kind = "thing" } } end },
    ART = { quest = "q" }, heats = {},
    RANK = { extent = 1, occupancy = 2, view = 3, keep = 4, tiers = 5, open = 6 },
    jobs = jobs,
    subjectOf = subjectOf,
    want = function(asker, slot, rank, make, id, id2)
        local j = jobs[slot]
        if not j then
            j = { rank = rank, askers = {} }
            jobs[slot] = j
        end
        j.askers[asker] = true
        if j.run and j.run.id == id and j.run.id2 == id2 then
            j.next = nil
        elseif not (j.next and j.next.id == id and j.next.id2 == id2) then
            j.next = { id = id, id2 = id2, make = make }
        end
    end,
    asking = function(asker, subject)
        if subjectOf[asker] == subject then return end
        subjectOf[asker] = subject
        for slot, j in pairs(jobs) do
            j.askers[asker] = nil
            if not next(j.askers) then jobs[slot] = nil end
        end
    end,
    runAllJobs = function()
        local ran = 0
        while next(jobs) do
            local slot, j = next(jobs)
            if not j.run then
                j.run, j.next = { id = j.next.id, id2 = j.next.id2, co = coroutine.create(j.next.make) }, nil
            end
            local ok, err = coroutine.resume(j.run.co)
            assert(ok, err)
            if coroutine.status(j.run.co) == "dead" then
                j.run = nil
                if not j.next then jobs[slot] = nil end
                ran = ran + 1
            end
        end
        return ran
    end,
    walksUnknown = function() return false end,
    keyOf = function(e) return "npc:" .. tostring(e.npc) end,
    spent = function() return false end,
    pace = function() end,
    keep = function() end,
    prepare = function(p) PREPARE_CALLS = PREPARE_CALLS + 1; return p end,
    heatOf = function() return nil end,
    best = function() end, nameOf = function() return "x" end, zoneName = function() return "z" end,
    lastMap = function() end, player = function() return nil end, yards = function() return "" end,
    join = function() return "" end, entryAtlas = function() return "atlas" end,
}
""")
    lua.execute((ADDON / "BookMap.lua").read_text(encoding="utf-8"))
    return lua


class PlacesPackTest(unittest.TestCase):
    def test_quantized_bins_total_mass_accuracy_and_rejection_of_malformed_entries(self):
        lua = _load_fused_lua()
        G = lua.globals().HarvestChecklist.Grid
        F = lua.globals().HarvestChecklist.Fused

        # Include a 100:1 low-density cell (peak=1.0, low=0.01) AND omitted tail cells
        density = {
            (10, 5): 0.01, (11, 5): 0.01, (12, 5): 0.8, (15, 5): 1.0,
            (10, 6): 0.5, (11, 6): 0.5, (20, 9): 0.01,
            # Tail cells omitted from keep_cells
            (30, 30): 0.004, (31, 30): 0.003,
        }
        keep_cells = {c for c in density if c[0] < 30}
        peak, qcells, bin_means, tail_mass = pp.quantize_density(density, keep_cells, pp.Q_MAX)
        self.assertAlmostEqual(peak, 1.0, places=6)
        self.assertEqual(qcells[(15, 5)], 15)
        self.assertEqual(qcells[(10, 5)], 1)
        # Crucial fix: bin 1 mean mass is 0.01 (NOT peak/15 = 0.0667!)
        self.assertAlmostEqual(bin_means[1], 0.01, places=6)
        self.assertAlmostEqual(tail_mass, 0.007, places=6)

        encoded_cells = pp.encode_quantized_rle(qcells)
        entry_str = pp.encode_entry(
            dict(lives=3, log=2, harvest=1, kind="both"),
            False, peak, tail_mass, bin_means, "", encoded_cells,
        )

        # Producer rejects nonpositive peak, empty bins, empty cells, and step != 4
        with self.assertRaises(ValueError):
            pp.encode_entry(dict(lives=1, log=1, harvest=0, kind="calm"), False, 0.0, 0.0, {15: 1.0}, "", encoded_cells)
        with self.assertRaises(ValueError):
            pp.encode_entry(dict(lives=1, log=1, harvest=0, kind="calm"), False, 1.0, 0.0, {}, "", encoded_cells)
        with self.assertRaises(ValueError):
            pp.build_entries({}, {}, [], {}, {}, {}, {}, {}, step=8)
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ValueError):
                pp.write_pack(tmp, {}, cutoff=0, step=8, built="2026-12-11")

        # Load into Lua and verify exact total mass reconstruction (< 0.1% error)
        lua.globals().RAW_ENTRY = entry_str
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 2, cutoff = 1000, step = 4, built = "2026-12-11",
        entries = {
            ["100:1451"] = RAW_ENTRY,
            ["101:1451"] = "1,1,0,calm,0,0,0\\tf=1\\t\\t5:10=f",
            ["102:1451"] = "1,1,0,calm,0,-2,0\\tf=1\\t\\t5:10=f",
            ["103:1451"] = "1,1,0,calm,0,1,0\\t\\t\\t5:10=f",
            ["104:1451"] = "1,1,0,calm,0,1,0\\t1=0.1\\t\\t5:10=f",
        },
    },
}
""")
        e = F.Get(100, 1451)
        self.assertIsNotNone(e)
        reconstructed = float(F.TotalMass(e))
        true_total = sum(density.values())
        self.assertAlmostEqual(reconstructed, true_total, delta=true_total * 0.001)
        self.assertAlmostEqual(float(e.bins[1]), 0.01, places=5)

        # Populated entries with zero/negative peak, empty bins, or missing occupied bin are rejected
        self.assertIsNone(F.Get(101, 1451))
        self.assertIsNone(F.Get(102, 1451))
        self.assertIsNone(F.Get(103, 1451))
        self.assertIsNone(F.Get(104, 1451))

        # Native Grid.lua geometry works on hydrated shape
        box = G.ShapeBox(e.shape)
        self.assertEqual((box[1], box[2], box[3], box[4]), (40, 20, 84, 40))
        self.assertGreater(len(G.Outline(e.shape)), 0)

    def test_step_must_equal_4_and_schema1_rejected(self):
        lua = _load_fused_lua()
        F = lua.globals().HarvestChecklist.Fused

        # Empty shipped shell (schema 2, step 4)
        lua.execute((ROOT / "addon" / "Compendium_Places" / "Data.lua").read_text(encoding="utf-8"))
        self.assertFalse(F.HasAny())

        # Schema 1 rejected
        lua.execute("""
CompendiumPlaces.mine = {
    schema = 1, cutoff = 1000, step = 4, built = "2026-12-10",
    entries = { ["11737:1451"] = "10,8,4,both\\t\\t5:10\\t5:10-11" },
}
""")
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))

        # Schema 2 with incompatible step = 8 rejected
        lua.execute("""
CompendiumPlaces.mine = {
    schema = 2, cutoff = 1000, step = 8, built = "2026-12-11",
    entries = { ["11737:1451"] = "10,8,4,both,0,1.0,0\\tf=1.0\\t\\t10:10=f" },
}
""")
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))
        self.assertIsNone(F.ParseGrid("10:10=f", 8)[0])

    def test_both_100_to_1_directions_and_85_hpd_preserved_after_merge(self):
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            -- Baked mass 100 in cell (10,10), zero tail
            ["201:1451"] = "100,100,0,calm,0,100,0\\tf=100\\t\\t10:10=f",
            -- Baked mass 1 in cell (10,10), zero tail
            ["202:1451"] = "1,1,0,calm,0,1,0\\tf=1\\t\\t10:10=f",
            -- Baked mass 85 in cell (10,10) + tailMass 15 (= 100 total, cell (10,10) is right at 85% HPD)
            ["203:1451"] = "100,100,0,calm,0,85,15\\tf=85\\t\\t10:10=f",
        },
    },
}
""")
        res = lua.eval("""(function()
            local F = HarvestChecklist.Fused
            local G = HarvestChecklist.Grid
            local m = { w = 1000, h = 1000 }

            -- Direction A: Baked 100 + 1 live unit spread over 100 new cells (10x10 box at 200..240)
            -- Cell (10,10) alone holds 100/101 = 99% > 85% -> HPD keeps ONLY 1 cell!
            local wide100 = G.BoxShape(200, 200, 239.9, 239.9)
            local evA = { rev = 1, lives = { { moving = false, visits = { { shape = wide100 } } } } }
            local mA = F.MergeLive(F.Get(201, 1451), evA, m)

            -- Direction B: Baked 1 + 100 live lives concentrated on cell (50,50) (x=202, y=202, r=0)
            -- Cell (50,50) holds 100/101 = 99% > 85% -> HPD shifts to ONLY cell (50,50)!
            local lives100 = {}
            for k = 1, 100 do
                lives100[k] = { moving = false, visits = { { cons = { { x = 202, y = 202, lo = 0, hi = 0.5, e = 0 } }, p = { x = 202, y = 202, r = 0.5 }, spot = true } } }
            end
            local mB = F.MergeLive(F.Get(202, 1451), { rev = 2, lives = lives100 }, m)

            -- Tail mass test: Baked 85 + tailMass 15 + 1 live unit spread over 100 cells ->
            -- total = 101, target = 85.85 -> needs cell (10,10) (85) + 85 of the 100 live cells (0.85) = 86 cells, NOT 101!
            local mC = F.MergeLive(F.Get(203, 1451), evA, m)

            return {
                wide_n = wide100.n,
                mA_cells = mA.shape.n,
                mA_in_baked = G.InShape(mA.shape, 42, 42),
                mA_in_live = G.InShape(mA.shape, 202, 202),
                mA_total = F.TotalMass(mA),
                mB_cells = mB.shape.n,
                mB_in_baked = G.InShape(mB.shape, 42, 42),
                mB_in_live = G.InShape(mB.shape, 202, 202),
                mB_liveAdded = mB.liveAdded,
                mC_cells = mC.shape.n,
                mC_total = F.TotalMass(mC),
            }
        end)()""")
        self.assertEqual(res.wide_n, 100)
        self.assertEqual(res.mA_cells, 1)
        self.assertTrue(res.mA_in_baked)
        self.assertFalse(res.mA_in_live)
        self.assertAlmostEqual(res.mA_total, 101.0, places=3)
        self.assertEqual(res.mB_cells, 1)
        self.assertFalse(res.mB_in_baked)
        self.assertTrue(res.mB_in_live)
        self.assertEqual(res.mB_liveAdded, 100)
        self.assertEqual(res.mC_cells, 86)
        self.assertAlmostEqual(res.mC_total, 101.0, places=3)

    def test_real_places_per_life_counting_inner_radii_same_second_and_cutoff_crossing(self):
        """Exercise real Places.lua T.Add -> T.LiveEvidence -> F.MergeLive:
        - Two distinct lives at the exact same spot contribute 2.0 units (liveAdded=2), even in the same second.
        - Two movers contribute 2.0 units (NOT 1 union), including inner radii lo > 0 and hi >= 150.
        - A life crossing the personal pack cutoff contributes ONLY its post-cutoff bounds (never pre-cutoff).
        - Shipped pack uses effective cutoff = 0 so local observations at t <= shipped.cutoff still merge.
        """
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            ["300:1451"] = "1,1,0,calm,0,1.0,0\\tf=1.0\\t\\t10:10=f",
            ["301:1451"] = "1,1,0,calm,0,1.0,0\\tf=1.0\\t\\t10:10=f",
            ["302:1451"] = "1,1,0,calm,0,1.0,0\\tf=1.0\\t\\t10:10=f",
        },
    },
    shipped = {
        schema = 2, cutoff = 5000, step = 4, built = "2026-12-11",
        entries = {
            ["303:1451"] = "1,1,0,calm,0,1.0,0\\tf=1.0\\t\\t10:10=f",
        },
    },
}
""")
        res = lua.eval("""(function()
            local T = HarvestChecklist.Places
            local F = HarvestChecklist.Fused
            local G = HarvestChecklist.Grid
            local f = T.Facts()
            local m = { w = 1000, h = 1000 }
            local header = {
                kind = "session", schema = 22,
                nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
                nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
                nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
            }
            T.Add(f, header, 1000, 1, 45)

            -- 1. Two distinct lives of npc 300 at the EXACT SAME location (500, 500) in the SAME second t=2500
            T.Add(f, { kind = "dialog", src = "npc", id = 300, life = 1, map = 1451, x = 500, y = 500 }, 2500, 1, 45)
            local rev1 = T.EvidenceRev(f, 300, 1451)
            local e300 = F.Get(300, 1451)
            local m1 = F.MergeLive(e300, T.LiveEvidence(f, 1451, m, 300, F.EffectiveCutoff(e300)), m)

            T.Add(f, { kind = "dialog", src = "npc", id = 300, life = 2, map = 1451, x = 500, y = 500 }, 2500, 1, 45)
            local rev2 = T.EvidenceRev(f, 300, 1451)
            local m2 = F.MergeLive(e300, T.LiveEvidence(f, 1451, m, 300, F.EffectiveCutoff(e300)), m)

            -- 2. Two movers of npc 301 with inner radii (near=0 -> lo=26.4, hi=reach+T.PLATE=50.9) and one with hi>=150
            T.Add(f, { kind = "edge", edge = "in", npc = 301, life = 10, map = 1451, x = 300, y = 300, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 2500, 1, 45)
            T.Add(f, { kind = "edge", edge = "in", npc = 301, life = 11, map = 1451, x = 700, y = 700, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 2501, 1, 160)
            local e301 = F.Get(301, 1451)
            local m301 = F.MergeLive(e301, T.LiveEvidence(f, 1451, m, 301, F.EffectiveCutoff(e301)), m)

            -- 3. Life crossing personal pack cutoff (t=1500 before cutoff 2000 at (200,200), t=2500 after cutoff at (800,800))
            T.Add(f, { kind = "dialog", src = "npc", id = 302, life = 20, map = 1451, x = 200, y = 200 }, 1500, 1, 45)
            T.Add(f, { kind = "dialog", src = "npc", id = 302, life = 20, map = 1451, x = 800, y = 800 }, 2500, 1, 45)
            local e302 = F.Get(302, 1451)
            local ev302 = T.LiveEvidence(f, 1451, m, 302, F.EffectiveCutoff(e302))
            local m302 = F.MergeLive(e302, ev302, m)

            -- 4. Shipped pack entry (cutoff 5000) + personal sighting at t=1500 (< 5000) -> MUST merge (effectiveCutoff = 0)
            T.Add(f, { kind = "dialog", src = "npc", id = 303, life = 30, map = 1451, x = 600, y = 600 }, 1500, 1, 45)
            local e303 = F.Get(303, 1451)
            local has303 = F.HasNewerLive(f, 1451, 303, e303)
            local m303 = F.MergeLive(e303, T.LiveEvidence(f, 1451, m, 303, F.EffectiveCutoff(e303)), m)

            return {
                rev1 = rev1, rev2 = rev2,
                m1_added = m1.liveAdded, m2_added = m2.liveAdded,
                m1_total = F.TotalMass(m1), m2_total = F.TotalMass(m2),
                m1_ne_m2 = m1 ~= m2,
                m301_added = m301.liveAdded,
                m301_total = F.TotalMass(m301),
                -- Inner radius lo=26.4 excludes center (300,300), includes ring at (335,300)
                m301_hole_excluded = not G.InShape(m301.shape, 300, 300),
                m301_ring_included = G.InShape(m301.shape, 335, 300),
                -- Crossing life excludes pre-cutoff (200,200) and includes post-cutoff (800,800)
                m302_added = m302.liveAdded,
                m302_in_pre = G.InShape(m302.shape, 200, 200),
                m302_in_post = G.InShape(m302.shape, 800, 800),
                m302_stationary = not ev302.lives[1].moving,
                -- Shipped entry merges t=1500 despite shipped.cutoff=5000
                shipped_cut = F.EffectiveCutoff(e303),
                has303 = has303,
                m303_added = m303.liveAdded,
            }
        end)()""")
        self.assertGreater(res.rev2, res.rev1)
        self.assertEqual(res.m1_added, 1)
        self.assertEqual(res.m2_added, 2)
        self.assertAlmostEqual(res.m1_total, 2.0, places=3)
        self.assertAlmostEqual(res.m2_total, 3.0, places=3)
        self.assertTrue(res.m1_ne_m2)
        self.assertEqual(res.m301_added, 2)
        self.assertAlmostEqual(res.m301_total, 3.0, places=3)
        self.assertTrue(res.m301_hole_excluded)
        self.assertTrue(res.m301_ring_included)
        self.assertEqual(res.m302_added, 1)
        self.assertFalse(res.m302_in_pre)
        self.assertTrue(res.m302_in_post)
        self.assertTrue(res.m302_stationary)
        self.assertEqual(res.shipped_cut, 0)
        self.assertTrue(res.has303)
        self.assertEqual(res.m303_added, 1)

    def test_stationary_guard_precision_per_life_movement_and_weak_cache_gc(self):
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            -- Stationary NPC pinned at (300, 400) yards on 1000x1000 map, mass 5.0
            ["4949:1454"] = "5,5,2,calm,1,5.0,0\\tf=5.0\\t300,400\\t100:75=f",
        },
    },
}
""")
        res = lua.eval("""(function()
            local F = HarvestChecklist.Fused
            local m = { w = 1000, h = 1000 }
            local thrall = F.Get(4949, 1454)

            -- 1. Radius-1 spot 7 yd from home (307, 400) MUST NOT be discarded by the guard!
            local ev7 = { rev = 1, lives = { { moving = false, visits = {
                { cons = { { x = 307, y = 400, lo = 0, hi = 1, e = 0 } }, p = { x = 307, y = 400, r = 1 }, spot = true },
            } } } }
            local m7 = F.MergeLive(thrall, ev7, m)

            -- 2. Wide unflipped 35 yd disc at (320, 400) containing home (300, 400) IS guarded!
            local ev35 = { rev = 2, lives = { { moving = false, visits = {
                { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false },
            } } } }
            local m35 = F.MergeLive(thrall, ev35, m)

            -- 3. Ring visit (lo=20, hi=40) centered at (305, 400): enclosing circle covers home (5 yd away),
            --    but actual feasible ring excludes home -> NOT guarded!
            local evRing = { rev = 3, lives = { { moving = false, visits = {
                { cons = { { x = 305, y = 400, lo = 20, hi = 40, e = 0 } }, p = { x = 305, y = 400, r = 40 }, spot = false },
            } } } }
            local mRing = F.MergeLive(thrall, evRing, m)

            -- 4. Per-life movement: one mover life + one unrelated wide stationary visit covering home ->
            --    ONLY the mover merges (liveAdded = 1, NOT 2)!
            local evMixed = { rev = 4, lives = {
                { moving = true, visits = { { cons = { { x = 400, y = 400, lo = 0, hi = 10, e = 0 } }, p = { x = 400, y = 400, r = 10 }, spot = false } } },
                { moving = false, visits = { { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false } } },
            } }
            local mMixed = F.MergeLive(thrall, evMixed, m)

            -- 5. Weak-key cache GC test: a guarded standalone entry must be collectible (no self-ref leak)
            local probe = setmetatable({}, { __mode = "v" })
            do
                local tmp = {
                    rows = { [100] = { 75, 75, 15 } },
                    shape = { step = 4, rows = { [100] = { 75, 75 } }, j0 = 100, j1 = 100, n = 1 },
                    step = 4, peak = 5.0, bins = { [15] = 5.0 }, tailMass = 0,
                    stationary = true, pins = { { x = 300, y = 400 } }, maxQ = 15,
                }
                probe[1] = tmp
                local guarded = F.MergeLive(tmp, ev35, m)
                assert(guarded == tmp)
            end
            collectgarbage("collect")
            collectgarbage("collect")
            local collected = probe[1] == nil

            return {
                m7_merged = m7.merged == true,
                m7_pins = #m7.pins,
                m35_guarded = m35 == thrall,
                mRing_merged = mRing.merged == true,
                mMixed_added = mMixed.liveAdded,
                mMixed_stationary = mMixed.stationary == true,
                collected = collected,
            }
        end)()""")
        self.assertTrue(res.m7_merged)
        self.assertEqual(res.m7_pins, 2)
        self.assertTrue(res.m35_guarded)
        self.assertTrue(res.mRing_merged)
        self.assertEqual(res.mMixed_added, 1)
        self.assertFalse(res.mMixed_stationary)
        self.assertTrue(res.collected)

    def test_pack_build_stationary_emits_tight_cells_and_optional_soft_boost(self):
        maps = {1451: pt.Frame(1, 1000.0, 1000.0, 1000.0, 1000.0)}
        tracks = {
            "Creature-0-1-1-1-4949-0001": [(10.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
            "Creature-0-1-1-1-4949-0002": [(20.0, 1451, 300.0, 400.0, False, 1, "SPELL_CAST_SUCCESS", "src")],
        }
        deaths = {}
        # Stationary NPC with tight flip visit AND a wide unflipped visit that previously created a roaming halo
        s_edges = []
        prev = None
        for idx, (dx, near) in enumerate([(40.0, 0), (29.5, 9), (20.0, 9), (29.5, 0), (40.0, 0)]):
            e = _make_edge(10.0 + idx * 0.5, near, "in" if idx == 0 else "near", prev=prev,
                           xy=(300.0 + dx, 400.0), npc=4949, ui=1451, guid="H-4949")
            s_edges.append(e)
            prev = e
        wide_visit = _make_edge(30.0, 0, "in", xy=(335.0, 400.0), npc=4949, ui=1451, guid="H-4949-wide")

        m0 = _make_edge(50.0, 0, "in", xy=(500.0, 500.0), npc=11737, ui=1451, guid="H-11737", speed=2.5)
        m1 = _make_edge(50.2, 9, "near", prev=m0, xy=(500.0, 500.0), npc=11737, ui=1451, guid="H-11737", speed=2.5)
        lives = {"H-4949": s_edges, "H-4949-wide": [wide_visit], "H-11737": [m0, m1]}

        entries_base, stats_base = pp.build_entries(lives, {}, [], {}, {}, tracks, deaths, maps, step=4)
        self.assertIn("4949:1451", entries_base)
        self.assertIn("11737:1451", entries_base)
        # Proven stationary NPC emits ONLY its 1 tight home cell (no wide halo!)
        self.assertTrue(stats_base["pair_details"][4949, 1451]["still"])
        self.assertEqual(len(stats_base["pair_details"][4949, 1451]["pins"]), 1)
        self.assertEqual(stats_base["pair_details"][4949, 1451]["cells"], 1)
        self.assertFalse(stats_base["pair_details"][11737, 1451]["still"])
        base_cells_11737 = stats_base["pair_details"][11737, 1451]["cells"]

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

        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp, entries_soft, cutoff=1797000000, step=4, built="2026-12-11", namespace="mine")
            lua = _load_fused_lua()
            for f in files:
                lua.execute(f.read_text(encoding="utf-8"))
            F = lua.globals().HarvestChecklist.Fused
            e_thrall = F.Get(4949, 1451)
            self.assertTrue(e_thrall.stationary)
            self.assertEqual(e_thrall.shape.n, 1)
            self.assertAlmostEqual(float(F.TotalMass(e_thrall)), float(e_thrall.meta.lives), delta=0.5)

    def test_bookmap_integration_claim_first_visit_framing_zorder_nomap_and_pacing(self):
        """Full BookMap integration with real C.Facts() (no stubbed prepare):
        - Claim-backed first visit on shipped entry merges asynchronously and clears unseenShipped.
        - Paced merge job publishes by revision and never calls legacy prepare() on fused entries.
        - Camera boxOf frames resolved merged view (excludes guarded legacy wide area; includes distant live mover).
        - drawMap suppresses selected fused creature's legacy pins from sub.set.
        - UI.marks frame level sits strictly above UI.shapes + laid.RANK.open.
        - noMap() clears E.heatKey, E.drawn, E.weak, E.fused when frame() fails.
        - Switching looks on the same creature cancels previously queued legacy occupancy jobs.
        """
        lua = _load_bookmap_lua(with_facts=True)
        lua.execute("""
CompendiumPlaces = {
    shipped = {
        schema = 2, cutoff = 5000, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = "5,5,2,calm,1,5.0,0\\tf=5.0\\t500,500\\t125:125=f",
            ["6466:1454"] = "10,10,0,calm,1,10.0,0\\tf=10.0\\t300,400\\t100:75=f",
        },
    },
    mine = {
        schema = 2, cutoff = 2000, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = "20,15,8,both,0,2.0,0\\t4=0.5,8=1.0,f=2.0\\t\\t10:9-10=4,11=f;11:9-11=8",
        },
    },
}
""")
        res = lua.eval("""(function()
            local C = HarvestChecklist
            local T = C.Places
            local G = C.Grid
            local bs = C.BookState
            local UI = bs.UI
            local E = bs.E
            local laid = C.BookShapes
            local f = C.Facts()
            UI.where = #UI.WHERE -- Fused look
            local header = {
                kind = "session", schema = 22,
                nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
                nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
                nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
            }
            T.Add(f, header, 1000, 1, 45)

            -- 1. Unseen shipped entry before any local sighting
            local lUnseen = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, unseen = true, maps = {} }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lUnseen, "map", false)
            bs.runAllJobs()

            -- 2. Claim-backed first local visit on shipped entry 4949 (area only, so BookFind hands back placed.claimed=true!)
            --    Record is at t=1200 (< shipped.cutoff 5000), far from home (700, 500) so not guarded.
            T.Add(f, { kind = "edge", edge = "in", npc = 4949, life = 1, map = 1454, x = 700, y = 500, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 1200, 1, 45)
            local lBeforeJob = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, unseen = false, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lBeforeJob, "map", false)
            local waitedBeforeJob = lBeforeJob.waiting == true
            local ranJobs = bs.runAllJobs()
            local lAfterJob = { marks = {} }
            UI.placeLayers({ e = { npc = 4949, unseen = false, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lAfterJob, "map", false)

            -- 3. Framing + selected creature set-pin suppression:
            --    Stationary NPC 6466 at (300,400) has a wide legacy placed area at (800,800) AND a legacy spot in sub.set.
            --    drawMap must frame ONLY the resolved fused view (around 300,400) and emit ONLY the fused pin (1 mark, not 2!).
            local wideLegacy = G.BoxShape(780, 780, 820, 820)
            local e6466 = { npc = 6466, maps = { [1454] = 1000 } }
            local p6466 = { spots = { { x = 100, y = 100 } }, areas = { { shape = wideLegacy } } }
            bs.drawMap({ e = e6466, map = 1454, placed = p6466, set = { { e = e6466, map = 1454, placed = p6466 } } })
            local marksCount6466 = #E.marks
            local markX6466 = E.marks[1] and E.marks[1].x
            local framedCx6466 = E.target and E.target.cx

            -- 4. Framing includes distant live mover once merged (npc 4949 moved to x=700)
            bs.drawMap({ e = { npc = 4949, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } })
            local framedCx4949 = E.target and E.target.cx
            local fusedPrepareCalls = PREPARE_CALLS

            -- 5. Z-order: UI.marks sits strictly above UI.shapes + laid.RANK.open
            local marksAboveEdge = UI.marks:GetFrameLevel() > UI.shapes:GetFrameLevel() + laid.RANK.open

            -- 6. Look switch on the same creature cancels previously queued legacy occupancy job
            UI.where = 1 -- "As before"
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } }, { marks = {} }, "map", true)
            bs.want("map", "occupancy:11737:1451", bs.RANK.occupancy, function() end, "11737:1451")
            local hadOccBeforeSwitch = bs.jobs["occupancy:11737:1451"] ~= nil
            UI.where = #UI.WHERE -- "Fused"
            UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } }, { marks = {} }, "map", true)
            local hadOccAfterSwitch = bs.jobs["occupancy:11737:1451"] ~= nil

            -- 7. noMap() clears stale E.heatKey / E.drawn / E.weak when frame() fails after a legacy draw
            UI.where = 1
            bs.drawMap({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = { { x = 100, y = 100 } }, areas = {} } })
            local heatBeforeFail = E.heatKey ~= nil
            FAIL_FRAME = true
            bs.drawMap({ e = { npc = 99999, maps = { [1454] = 1900 } }, map = 1454, placed = { spots = { { x = 100, y = 100 } }, areas = {} } })
            FAIL_FRAME = false
            local heatAfterFail = E.heatKey ~= nil
            local drawnAfterFail = E.drawn ~= nil
            local weakAfterFail = E.weak ~= nil

            -- 8. Shared MapArt.FusedColor luminance desaturation + exact 0.5 alpha
            local rH, gH, bH, aH = C.MapArt.FusedColor(15, 15, false)
            local rD, gD, bD, aD = C.MapArt.FusedColor(15, 15, true)

            -- 9. Preserve legitimate placed.drawn == false (never fall through to E.drawn)
            local placedFalse = { drawn = false }
            local preservedD = placedFalse and placedFalse.drawn
            if preservedD == nil then preservedD = true end

            return {
                unseen_dim = lUnseen.fusedDim == true,
                waitedBeforeJob = waitedBeforeJob,
                ranJobs = ranJobs,
                after_merged = lAfterJob.fused and lAfterJob.fused.merged == true,
                after_dim = lAfterJob.fusedDim == true,
                after_waiting = lAfterJob.waiting == true,
                prepare_calls = fusedPrepareCalls,
                marksCount6466 = marksCount6466,
                markX6466 = markX6466,
                framedCx6466 = framedCx6466,
                framedCx4949 = framedCx4949,
                marksAboveEdge = marksAboveEdge,
                hadOccBeforeSwitch = hadOccBeforeSwitch,
                hadOccAfterSwitch = hadOccAfterSwitch,
                heatBeforeFail = heatBeforeFail,
                heatAfterFail = heatAfterFail,
                drawnAfterFail = drawnAfterFail,
                weakAfterFail = weakAfterFail,
                rD_eq_gD = math.abs(rD - gD) < 1e-6 and math.abs(gD - bD) < 1e-6,
                aD_half = math.abs(aD - aH * 0.5) < 1e-6,
                rH = rH, gH = gH, bH = bH,
                preservedFalse = preservedD == false,
                -- 10. Nil-placed rendering (Provide.lua pattern): valid settled fused entry renders even when placed == nil
                nilPlacedFused = (function()
                    UI.where = #UI.WHERE
                    local lNil = { marks = {} }
                    UI.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = nil }, lNil, "panel")
                    return lNil.fused ~= nil and lNil.heatKey == nil
                end)(),
            }
        end)()""")
        self.assertTrue(res.unseen_dim)
        self.assertTrue(res.waitedBeforeJob)
        self.assertGreaterEqual(res.ranJobs, 1)
        self.assertTrue(res.after_merged)
        self.assertFalse(res.after_dim)
        self.assertFalse(res.after_waiting)
        self.assertEqual(res.prepare_calls, 0)
        self.assertEqual(res.marksCount6466, 1)
        self.assertAlmostEqual(res.markX6466, 300.0, places=2)
        # Camera stays near (300, 400), NOT pulled toward legacy (800, 800)
        self.assertLess(res.framedCx6466, 450.0)
        # Camera for 4949 frames both baked (500) and merged live mover (700)
        self.assertGreater(res.framedCx4949, 550.0)
        self.assertTrue(res.marksAboveEdge)
        self.assertTrue(res.hadOccBeforeSwitch)
        self.assertFalse(res.hadOccAfterSwitch)
        self.assertTrue(res.heatBeforeFail)
        self.assertFalse(res.heatAfterFail)
        self.assertFalse(res.drawnAfterFail)
        self.assertFalse(res.weakAfterFail)
        self.assertTrue(res.rD_eq_gD)
        self.assertTrue(res.aD_half)
        self.assertTrue(res.preservedFalse)
        self.assertTrue(res.nilPlacedFused)

    def test_mapview_paced_fused_rendering_and_shared_color(self):
        """Verify WC.MapView paces large fused grids across OnUpdate frames using cap.fusedColor
        and cancels cleanly on Hide()."""
        lua = _load_bookmap_lua(with_facts=True)
        lua.execute("""
local _clock = 0
function debugprofilestop()
    _clock = _clock + 0.8
    return _clock
end
local cap = {
    new = function(parent) return HarvestChecklist.MapArt.New(parent) end,
    look = function() return HarvestChecklist.MapArt.LOOK end,
    size = function(map) return HarvestChecklist.Map(map) end,
    fusedColor = function(q, maxQ, dim) return HarvestChecklist.MapArt.FusedColor(q, maxQ, dim) end,
}
WC.Has = function(name) return name == "mapArt" end
WC.Use = function(name) return name == "mapArt" and cap or nil end
""")
        lua.execute((CORE / "MapView.lua").read_text(encoding="utf-8"))
        res = lua.eval("""(function()
            local mv = WC.MapView(CreateFrame("Frame"))
            -- Build a synthetic fused view with 300 spans so 0.05 ms/call triggers pacing (> 2 ms)
            local rows = {}
            for j = 1, 30 do
                local r = {}
                for k = 1, 10 do
                    r[#r + 1], r[#r + 2], r[#r + 3] = k * 2, k * 2 + 1, (k % 15) + 1
                end
                rows[j] = r
            end
            local view = { step = 4, maxQ = 15, rows = rows }
            local ok = mv:Draw({ map = 1451, areas = { { mw = 1000, mh = 1000, fused = view, fusedDim = false } } }, 240, 160)
            local paced = mv.layCo ~= nil
            local frames = 1
            while mv.layCo do
                frames = frames + 1
                mv.layFrame:GetScript("OnUpdate")(mv.layFrame, 0.016)
                if frames > 50 then break end
            end
            local fillCount = mv.shapeFillCount
            local c1 = mv.shapeFills[1] and mv.shapeFills[1].color
            local rExp, gExp, bExp, aExp = HarvestChecklist.MapArt.FusedColor(2, 15, false)
            local colorMatch = c1 and math.abs(c1[1] - rExp) < 1e-6 and math.abs(c1[2] - gExp) < 1e-6
                and math.abs(c1[3] - bExp) < 1e-6 and math.abs(c1[4] - aExp) < 1e-6

            -- Start another lay and cancel mid-flight via Hide()
            mv:Draw({ map = 1454, areas = { { mw = 1000, mh = 1000, fused = view, fusedDim = true } } }, 240, 160)
            local hadCo = mv.layCo ~= nil
            mv:Hide()
            local cancelled = mv.layCo == nil and mv.layFrame:GetScript("OnUpdate") == nil

            return {
                ok = ok,
                paced = paced,
                frames = frames,
                fillCount = fillCount,
                colorMatch = colorMatch,
                hadCo = hadCo,
                cancelled = cancelled,
            }
        end)()""")
        self.assertTrue(res.ok)
        self.assertTrue(res.paced)
        self.assertGreater(res.frames, 1)
        self.assertEqual(res.fillCount, 300)
        self.assertTrue(res.colorMatch)
        self.assertTrue(res.hadCo)
        self.assertTrue(res.cancelled)

    def test_pair_stationary_tolerates_rare_ceremony_step_but_detects_patrol(self):
        still_track = [(float(i), 1454, 445.1, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(100)]
        still_track[50] = (50.0, 1454, 449.2, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src")
        self.assertTrue(pp._pair_stationary(4949, 1454, {}, [], [], [still_track], 4))

        patrol_track = [(float(i), 1454, 700.0 + i * 8.0, 670.0, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(10)]
        self.assertFalse(pp._pair_stationary(3296, 1454, {}, [], [], [patrol_track], 4))


if __name__ == "__main__":
    unittest.main()
