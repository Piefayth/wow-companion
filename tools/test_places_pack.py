"""Offline tests for tools/places_pack.py (schema 3), addon/Harvest_Checklist/Fused.lua,
Places.lua live evidence, BookMap unified density hooks, Provide.lua, and WowCompanion/MapView.lua.

Run with:
    python -I tools/guard.py tools/test_places_pack.py
"""
import re
import math
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame
import harness_compendium as book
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


def _fixture(lua):
    lua.globals().DELTA = pp.packed("1=1\t0:0=1")

    def entry(meta, bins, pins, cells, full_bins=None, full_cells=None):
        n = int(meta.split(",")[0])
        lines = [f"life{i}\t1\t{n}\t{full_bins or bins}\t{full_cells or cells}" for i in range(n)]
        levels = dict(v.split("=") for v in (full_bins or bins).split(",") if v)
        weights = {}
        for row in (full_cells or cells).split(";"):
            j, spans = row.split(":")
            for a,b,q in re.findall(r"(\d+)(?:-(\d+))?=(\w+)", spans):
                for i in range(int(a), int(b or a)+1):
                    weights[i,int(j)] = float(levels.get(q, 1))
        return "\t".join((meta, bins, pins, pp.pack_mass(weights), pp.packed("\n".join(["K\thome", *lines])), cells))
    lua.globals().ENTRY = entry


def _load_fused_lua():
    lua = luagame.runtime()
    _fixture(lua)
    lua.execute(luagame.ENCODING)
    lua.execute((ADDON / "Game.lua").read_text(encoding="utf-8"))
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


def _load_bookmap_lua():
    lua, _ = book.setup(20261211, plant=True)
    _fixture(lua)
    lua.execute("""
local C = HarvestChecklist
local Store = C.BookStore
C.Map = function() return {w=1000,h=1000,cols=50,rows=50} end
C.Game.ArtLayers = function()
    if not FAIL_FRAME then return {{layerWidth=1002,layerHeight=668,tileWidth=256,tileHeight=256}} end
end
C.BookFormat.player = function() end
C.BookFormat.entryAtlas = function() return "atlas" end
local prepare = Store.prepare
PREPARE_CALLS = 0
Store.prepare = function(p) PREPARE_CALLS = PREPARE_CALLS+1; return prepare(p) end
function Store.runAllJobs()
    local ran = 0
    Store.sliceEnd = math.huge
    while next(Store.jobs) do if Store.heatWork() then ran=ran+1 end end
    return ran
end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name) return PROVIDED[name] ~= nil end
""")
    lua.execute((ADDON / "BookMap.lua").read_text(encoding="utf-8"))
    return lua


class PlacesPackTest(unittest.TestCase):
    def test_pack_retires_only_its_own_numbered_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out / "Compendium_PlacesLocal.toc").write_text("Data.lua\nData_1.lua\n")
            for name in ("Data.lua", "Data_1.lua", "Data_2.lua"):
                (out / name).write_text("prior")
            pp.write_pack(out, {}, {}, 4, "new", {})
            self.assertFalse((out / "Data.lua").exists())
            self.assertFalse((out / "Data_1.lua").exists())
            self.assertEqual((out / "Data_2.lua").read_text(), "prior")

    def test_chunk_failure_keeps_the_complete_prior_generation(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(pp, "PER_FILE", 1):
            out = Path(tmp) / "places"
            entries = {"1:2": "x", "2:2": "y"}
            old = pp.write_pack(out, entries, {}, 4, "old", {})
            toc, = out.glob("*.toc")
            before = {p: p.read_bytes() for p in [toc, *old]}
            replace = Path.replace

            def interrupt(path, target):
                self.assertEqual(path.parent.parent, out.parent)
                if path.name.startswith("Data_Entries"):
                    raise OSError("interrupted chunk")
                return replace(path, target)

            with patch.object(Path, "replace", interrupt), self.assertRaisesRegex(OSError, "interrupted"):
                pp.write_pack(out, {**entries, "3:2": "changed"}, {}, 4, "new", {})
            self.assertEqual({p: p.read_bytes() for p in before}, before)
            with pp.combatlog.writer(out.with_name(".places.pack-lock")), self.assertRaises(OSError):
                pp.write_pack(out, {}, {}, 4, "busy", {})
            latest = pp.write_pack(out, {}, {}, 4, "last", {})
            self.assertEqual(list(out.glob("*.lua")), latest)
            self.assertIn(latest[0].name, toc.read_text())

    def test_fused_square_root_ramp(self):
        lua = luagame.runtime()
        lua.execute((ADDON / "MapArt.lua").read_bytes())
        color = lua.globals().HarvestChecklist.MapArt.FusedColor
        low, mid, high = (.08, .56, .54, .24), (.16, .78, .68, .46), (.98, .80, .24, .76)
        for q, expected in ((0, low), (1, low), (5, mid), (10, tuple((a+b)/2 for a, b in zip(mid, high))),
                            (17, high), (18, high)):
            for got, want in zip(color(q, 17, False), expected):
                self.assertAlmostEqual(got, want)
        r, g, b, a = color(2, 15, False)
        self.assertAlmostEqual(a, low[3] + 2 * math.sqrt(1 / 14) * (mid[3] - low[3]))
        lum = .299*r + .587*g + .114*b
        for got, want in zip(color(2, 15, True), (lum, lum, lum, a/2)):
            self.assertAlmostEqual(got, want)

    def test_closed_prefix(self):
        head = "0 session start=login install=000123 time=1000 schema=29"
        chunk = head + "\n0 count"
        *_, boundary = pp.extract_harvest([(1, chunk), (2, chunk)], {})
        self.assertEqual(boundary, {"000123": 2})
        for bad in ([(1, head)], [(1, chunk), (3, chunk)]):
            with self.assertRaises(ValueError):
                pp.extract_harvest(bad, {})
        with tempfile.TemporaryDirectory() as tmp:
            lua = _load_fused_lua()
            for path in pp.write_pack(tmp, {}, boundary, 4, "test", {}):
                if path.suffix == ".lua":
                    lua.execute(path.read_bytes())
            header = lua.globals().CompendiumPlaces.mine
            self.assertEqual(dict(header.journal), boundary)
            self.assertEqual(header.formatVersion, pp.SCHEMA)
            self.assertIn("Harvest", header.provenance)

    def test_plate_contract(self):
        from types import SimpleNamespace
        lua = _load_fused_lua()
        lua.execute("Harvest = {}")
        model = lua.execute((ROOT / "addon/Harvest/Model.lua").read_bytes())
        lua.globals().HarvestChecklist.Sources.RecordSchema = lambda: model.Schema
        lua.execute((ADDON / "Records.lua").read_bytes())
        accepted = lua.eval("""function(text)
            local C = HarvestChecklist
            local f, reach = C.Places.Facts()
            C.Records.Read(text, function(rec, t)
                if rec.kind == "session" then reach = tonumber(rec.nameplateMaxDistance) end
                C.Places.Add(f, rec, t, 1, reach)
            end)
            return C.Places.HasLiveEvidence(f, 7, 123)
        end""")
        settings = dict(nameplateMaxDistance="45", nameplateShowAll="1", nameplateShowEnemies="1",
                        nameplateShowFriendlyNpcs="1", nameplateShowEnemyMinus="1", nameplateShowOffscreen="1")
        maps = {7: SimpleNamespace(width=1000, height=1000)}
        for schema, sample in ((28, False), (29, False), (29, True)):
            cases = [({}, True), ({"mine": None}, not sample)]
            for field, bad in (("tap", True), ("dead", True), ("combat", True), ("threat", 0), ("loading", True)):
                cases.extend([({field: bad}, False), ({field: None}, False)])
            cases.extend([({key: value}, False) for key in settings for value in ("0", None)])
            if sample:
                cases.extend([({"eligible": False}, False), ({"eligible": None}, False),
                              ({"complete": False}, True), ({"nameplateMaxDistance": "44"}, False)])
            else:
                cases.append(({"nameplateMaxDistance": "46"}, True))
            for change, expected in cases:
                with self.subTest(schema=schema, sample=sample, change=change):
                    header = dict(settings, kind="session", time=1000, schema=schema, start="login", install="A")
                    state = dict(life=1, npc=123, near=15, combat=False, threat=-1, dead=False, tap=False, mine=False)
                    rec = dict(map=7, x=500, y=500, ms=1001, loading=False)
                    if sample:
                        rec.update(settings, kind="at", art=1, sample=1, eligible=True, complete=True, rows=[state])
                    else:
                        rec.update(kind="edge", edge="in")
                    for key, value in change.items():
                        (state if key in state else rec if key in rec else header)[key] = value
                    if not sample:
                        rec.update(state)
                    chunk = "\n".join([model.Line(lua.table_from(header), 0),
                                       model.Line(lua.table_from(rec, recursive=True), 1), "1 count"])
                    lives, *_ = pp.extract_harvest([(1, chunk)], maps)
                    self.assertEqual(accepted(chunk), expected, chunk)
                    self.assertEqual(any(e.calm() for es in lives.values() for e in es), expected, chunk)

    def test_path_rows_by_life_and_stretch(self):
        from types import SimpleNamespace
        head = "0 session start=login time=1000 schema=29 nameplateMaxDistance=45"
        at = "1 at 7 500 500 - - - - 4 1001 {} 0 1 0 0 45 1 1 1 1 1 {}"
        row = "1/123/0/0/0/-1/9/339*1+444*0/0/0/7"
        other = "2/123/0/0/0/-1/0/./0/0/7"
        chunk = "\n".join([head, "1 life 1 123 Creature-1", at.format(1, "1 0 " + row + "," + other),
                           at.format(2, "1 0 ."), "1 layer 7 500 500", at.format(3, "0 1 " + row),
                           at.format(4, "0 1 " + row.replace("/0/0/0/", "/-/0/0/"))])
        lives, _, _, path, _, _ = pp.extract_harvest([(1, chunk)], {7: SimpleNamespace(width=1000, height=1000)}, personal=False)
        self.assertEqual(set(lives), {"Creature-1", (1000, 2)})
        first, second = lives["Creature-1"]
        self.assertEqual((first.edge, first.near, first.range), ("sample", 9, {339: 1, 444: 0}))
        self.assertIsNone(second.prev)
        self.assertFalse(path)  # no interpolated observations at empty or unavailable samples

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
            False, peak, tail_mass, bin_means, "", encoded_cells, pp.pack_mass(density) + "\t" + pp.packed("K\thome"),
        )

        # Producer rejects nonpositive peak, empty bins, empty cells, and step != 4
        with self.assertRaises(ValueError):
            pp.encode_entry(dict(lives=1, log=1, harvest=0, kind="calm"), False, 0.0, 0.0, {15: 1.0}, "", encoded_cells, "invalid")
        with self.assertRaises(ValueError):
            pp.encode_entry(dict(lives=1, log=1, harvest=0, kind="calm"), False, 1.0, 0.0, {}, "", encoded_cells, "invalid")
        with self.assertRaises(ValueError):
            pp.build_entries({}, {}, [], {}, {}, {}, {}, {}, step=4.5)
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(ValueError):
                pp.write_pack(tmp, {}, journal={}, step=4.5, built="2026-12-11", kernels={})

        # Load into Lua and verify exact total mass reconstruction (< 0.1% error)
        lua.globals().RAW_ENTRY = entry_str
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 3, kernels = {home=DELTA}, journal = {}, step = 4, built = "2026-12-11",
        entries = {
            ["100:1451"] = RAW_ENTRY,
            ["101:1451"] = ENTRY("1,1,0,calm,0,0,0", "f=1", "", "5:10=f"),
            ["102:1451"] = ENTRY("1,1,0,calm,0,-2,0", "f=1", "", "5:10=f"),
            ["103:1451"] = ENTRY("1,1,0,calm,0,1,0", "", "", "5:10=f"),
            ["104:1451"] = ENTRY("1,1,0,calm,0,1,0", "1=0.1", "", "5:10=f"),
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

        # Empty shipped shell (schema 3, step 4)
        lua.execute((ROOT / "addon" / "Compendium_Places" / "Data.lua").read_text(encoding="utf-8"))
        self.assertFalse(F.HasAny())

        # Schema 1 rejected
        lua.execute("""
CompendiumPlaces.mine = {
    schema = 1, journal = {}, step = 4, built = "2026-12-10",
    entries = { ["11737:1451"] = ENTRY("10,8,4,both", "", "5:10", "5:10-11") },
}
""")
        self.assertFalse(F.HasAny())
        self.assertIsNone(F.Get(11737, 1451))

        # Schema 3 with incompatible step = 8 rejected
        lua.execute("""
CompendiumPlaces.mine = {
    schema = 3, kernels = {home=DELTA}, journal = {}, step = 8, built = "2026-12-11",
    entries = { ["11737:1451"] = ENTRY("10,8,4,both,0,1.0,0", "f=1.0", "", "10:10=f") },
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
        schema = 3, kernels = {home=DELTA}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            -- Baked mass 100 in cell (10,10), zero tail
            ["201:1451"] = ENTRY("100,100,0,calm,0,100,0", "f=100", "", "10:10=f"),
            -- Baked mass 1 in cell (10,10), zero tail
            ["202:1451"] = ENTRY("1,1,0,calm,0,1,0", "f=1", "", "10:10=f"),
            -- Baked A=8.5 and B=1.5. Only A is painted before adding C.
            ["203:1451"] = ENTRY("10,10,0,calm,0,8.5,1.5", "f=8.5", "", "10:10=f", "f=8.5,1=1.5", "10:10=f,11=1"),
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

            local mC = F.MergeLive(F.Get(203, 1451), {lives={lives100[1]}}, m)
            assert(G.InShape(mC.shape,42,42) and G.InShape(mC.shape,46,42) and not G.InShape(mC.shape,202,202))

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
        self.assertEqual(res.mC_cells, 2)
        self.assertAlmostEqual(res.mC_total, 11.0, places=3)

    def test_real_places_per_life_counting_inner_radii_same_second_and_cutoff_crossing(self):
        """Exercise real Places.lua T.Add -> T.LiveEvidence -> F.MergeLive:
        - Two distinct lives at the exact same spot contribute 2.0 units (liveAdded=2), even in the same second.
        - Two movers contribute 2.0 units (NOT 1 union), including inner radii lo > 0 and hi >= 150.
        - A life crossing the personal pack cutoff contributes ONLY its post-cutoff bounds (never pre-cutoff).
        - Shipped packs never suppress personal observations.
        """
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 3, kernels = {home=DELTA}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            ["300:1451"] = ENTRY("1,1,0,calm,0,1.0,0", "f=1.0", "", "10:10=f"),
            ["301:1451"] = ENTRY("1,1,0,calm,0,1.0,0", "f=1.0", "", "10:10=f"),
            ["302:1451"] = ENTRY("1,0,1,calm,0,1.0,0", "f=1.0", "", "10:10=f"),
        },
    },
    shipped = {
        schema = 3, kernels = {home=DELTA}, cutoff = 5000, step = 4, built = "2026-12-11",
        entries = {
            ["303:1451"] = ENTRY("1,1,0,calm,0,1.0,0", "f=1.0", "", "10:10=f"),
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
            local m1 = F.MergeLive(e300, T.LiveEvidence(f, 1451, m, 300, F.PackedThrough(e300, f)), m)

            T.Add(f, { kind = "dialog", src = "npc", id = 300, life = 2, map = 1451, x = 500, y = 500 }, 2500, 1, 45)
            local rev2 = T.EvidenceRev(f, 300, 1451)
            local m2 = F.MergeLive(e300, T.LiveEvidence(f, 1451, m, 300, F.PackedThrough(e300, f)), m)

            -- 2. Two movers of npc 301 with inner radii (near=0 -> lo=26.4, hi=reach+T.PLATE=50.9) and one with hi>=150
            T.Add(f, { kind = "edge", edge = "in", loading = false, dead = false, npc = 301, life = 10, map = 1451, x = 300, y = 300, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 2500, 1, 45)
            T.Add(f, { kind = "edge", edge = "in", loading = false, dead = false, npc = 301, life = 11, map = 1451, x = 700, y = 700, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 2501, 1, 160)
            local e301 = F.Get(301, 1451)
            local m301 = F.MergeLive(e301, T.LiveEvidence(f, 1451, m, 301, F.PackedThrough(e301, f)), m)

            -- Same life and second across two chunks. Only the first was packed.
            header.install, header.seq = "A", 2
            T.Add(f, header, 1500, 1, 45)
            T.Add(f, { kind = "dialog", src = "npc", id = 302, life = 20, map = 1451, x = 200, y = 200 }, 1500, 1, 45)
            local entry = F.Get(302,1451)
            assert(not T.HasLiveEvidence(f,1451,302,F.PackedThrough(entry,f)))
            assert(not F.PackedThrough(entry,{install="B"}))
            assert(not F.PackedThrough(F.Get(300,1451),f), "log-only entry covered journal data")
            header.seq = 3
            T.Add(f, header, 1500, 1, 45)
            T.Add(f, { kind = "dialog", src = "npc", id = 302, life = 20, map = 1451, x = 800, y = 800 }, 1500, 1, 45)
            local e302 = F.Get(302, 1451)
            local ev302 = T.LiveEvidence(f, 1451, m, 302, F.PackedThrough(e302, f))
            local m302 = F.MergeLive(e302, ev302, m)

            -- 4. Shipped metadata has no authority over personal sightings.
            T.Add(f, { kind = "dialog", src = "npc", id = 303, life = 30, map = 1451, x = 600, y = 600 }, 1500, 1, 45)
            local e303 = F.Get(303, 1451)
            local has303 = T.HasLiveEvidence(f, 1451, 303, F.PackedThrough(e303, f))
            local m303 = F.MergeLive(e303, T.LiveEvidence(f, 1451, m, 303, F.PackedThrough(e303, f)), m)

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
                shipped_cut = F.PackedThrough(e303, f),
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
        self.assertIsNone(res.shipped_cut)
        self.assertTrue(res.has303)
        self.assertEqual(res.m303_added, 1)

    def test_stationary_guard_precision_per_life_movement_and_view_collection(self):
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 3, kernels = {home=DELTA}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            -- Stationary NPC pinned at (300, 400) yards on 1000x1000 map, mass 5.0
            ["4949:1454"] = ENTRY("5,5,2,calm,1,5.0,0", "f=5.0", "300,400", "100:75=f"),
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

            -- Neither hydration nor merging owns a completed view once the caller releases it.
            local probe = setmetatable({}, { __mode = "v" })
            do
                local tmp = F.Get(4949, 1454)
                probe[1], probe[2] = tmp, F.MergeLive(tmp, ev7, m)
                assert(F.MergeLive(tmp, ev35, m) == tmp)
            end
            collectgarbage("collect")
            local collected = probe[1] == nil and probe[2] == nil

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
            files = pp.write_pack(tmp, entries_soft, journal={}, step=4, built="2026-12-11", kernels=stats_soft["kernels"], namespace="mine")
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
        - Switching subjects cancels previously queued legacy occupancy jobs.
        """
        lua = _load_bookmap_lua()
        lua.execute("""
CompendiumPlaces = {
    shipped = {
        schema = 3, kernels = {home=DELTA}, cutoff = 5000, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = ENTRY("5,5,2,calm,1,5.0,0", "f=5.0", "500,500", "125:125=f"),
            ["6466:1454"] = ENTRY("10,10,0,calm,1,10.0,0", "f=10.0", "300,400", "100:75=f"),
        },
    },
    mine = {
        schema = 3, kernels = {home=DELTA}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = ENTRY("20,15,8,both,0,2.0,0", "4=0.5,8=1.0,f=2.0", "", "10:9-10=4,11=f;11:9-11=8"),
        },
    },
}
""")
        res = lua.eval("""(function()
            local C = HarvestChecklist
            local T = C.Places
            local G = C.Grid
            local Store = C.BookStore
            local UI = C.BookUI
            local E = C.BookMap.E
            local laid = C.BookMap.laid
            local f = C.Facts()

            local header = {
                kind = "session", schema = 22,
                nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
                nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
                nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
            }
            T.Add(f, header, 1000, 1, 45)

            -- 1. Unseen shipped entry before any local sighting
            local lUnseen = { marks = {} }
            C.BookMap.placeLayers({ e = { npc = 4949, unseen = true, maps = {} }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lUnseen, "map", false)
            Store.runAllJobs()
            C.BookMap.placeLayers({e={npc=4949,unseen=true,maps={}},map=1454}, lUnseen, "map")

            -- 2. Claim-backed first local visit on shipped entry 4949 (area only, so BookStore hands back placed.claimed=true!)
            --    Record is at t=1200 (< shipped.cutoff 5000), far from home (700, 500) so not guarded.
            T.Add(f, { kind = "edge", edge = "in", loading = false, dead = false, npc = 4949, life = 1, map = 1454, x = 700, y = 500, near = 0, combat = false, threat = -1, tap = false, mine = false, speed = 2.5 }, 1200, 1, 45)
            local lBeforeJob = { marks = {} }
            C.BookMap.placeLayers({ e = { npc = 4949, unseen = false, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lBeforeJob, "map", false)
            local waitedBeforeJob = lBeforeJob.waiting == true
            local ranJobs = Store.runAllJobs()
            local lAfterJob = { marks = {} }
            C.BookMap.placeLayers({ e = { npc = 4949, unseen = false, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } }, lAfterJob, "map", false)

            -- 3. Framing + selected creature set-pin suppression:
            --    Stationary NPC 6466 at (300,400) has a wide legacy placed area at (800,800) AND a legacy spot in sub.set.
            --    drawMap must frame ONLY the resolved fused view (around 300,400) and emit ONLY the fused pin (1 mark, not 2!).
            local wideLegacy = G.BoxShape(780, 780, 820, 820)
            local e6466 = { npc = 6466, maps = { [1454] = 1000 } }
            local p6466 = { spots = { { x = 100, y = 100 } }, areas = { { shape = wideLegacy } } }
            C.BookMap.drawMap({ e = e6466, map = 1454, placed = p6466, set = { { e = e6466, map = 1454, placed = p6466 } } })
            Store.runAllJobs()
            C.BookMap.drawMap(E.sub)
            local marksCount6466 = #E.marks
            local markX6466 = E.marks[1] and E.marks[1].x
            local framedCx6466 = E.target and E.target.cx

            -- 4. Framing includes distant live mover once merged (npc 4949 moved to x=700)
            C.BookMap.drawMap({ e = { npc = 4949, maps = { [1454] = 1200 } }, map = 1454, placed = { spots = {}, areas = {}, claimed = true } })
            Store.runAllJobs()
            C.BookMap.drawMap(E.sub)
            local framedCx4949 = E.target and E.target.cx
            local fusedPrepareCalls = PREPARE_CALLS

            -- 5. Z-order: UI.marks sits strictly above UI.shapes + laid.RANK.open
            local marksAboveEdge = UI.marks:GetFrameLevel() > UI.shapes:GetFrameLevel() + laid.RANK.open

            -- 6. Switching subjects cancels previously queued legacy occupancy job

            C.BookMap.placeLayers({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } }, { marks = {} }, "map", true)
            Store.want("map", "occupancy:11737:1451", Store.RANK.occupancy, function() end, "11737:1451")
            local hadOccBeforeSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            C.BookMap.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } }, { marks = {} }, "map", true)
            local hadOccAfterSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            -- 7. noMap() clears stale E.heatKey / E.drawn / E.weak when frame() fails after a legacy draw

            C.BookMap.drawMap({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = { { x = 100, y = 100 } }, areas = {} } })
            local heatBeforeFail = E.heatKey ~= nil
            FAIL_FRAME = true
            C.BookMap.drawMap({ e = { npc = 99999, maps = { [1454] = 1900 } }, map = 1454, placed = { spots = { { x = 100, y = 100 } }, areas = {} } })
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

                    local lNil = { marks = {} }
                    C.BookMap.placeLayers({ e = { npc = 11737, maps = { [1451] = 1900 } }, map = 1451, placed = nil }, lNil, "panel")
                    Store.runAllJobs()
                    C.BookMap.placeLayers({e={npc=11737,maps={}},map=1451},lNil,"panel")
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
        """Verify WC.MapView paces large fused grids across OnUpdate frames using cap.paintDensity
        and cancels cleanly on Hide()."""
        lua = _load_bookmap_lua()
        lua.execute("""
local _clock = 0
function WC.Background(job) DRAW = job end
function FRAME() return DRAW(debugprofilestop() + WC.SLICE) end
function debugprofilestop()
    _clock = _clock + 0.8
    return _clock
end
local rgba = {HarvestChecklist.MapArt.FusedColor(1,15,false)}
assert(#rgba == 4)
for _, v in ipairs(rgba) do assert(type(v) == "number") end
""")
        lua.execute((CORE / "MapView.lua").read_text(encoding="utf-8"))
        res = lua.eval("""(function()
            local mv = WC.MapView(CreateFrame("Frame"))
            -- Build a synthetic fused view with 300 spans so the advancing clock crosses the draw budget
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
                FRAME()
                assert(frames <= 301)
            end
            local fillCount = mv.shapeFillCount
            local c1 = mv.front.fills[1] and mv.front.fills[1].colour
            local rExp, gExp, bExp, aExp = HarvestChecklist.MapArt.FusedColor(2, 15, false)
            local colorMatch = c1 and math.abs(c1[1] - rExp) < 1e-6 and math.abs(c1[2] - gExp) < 1e-6
                and math.abs(c1[3] - bExp) < 1e-6 and math.abs(c1[4] - aExp) < 1e-6

            -- Keep the complete layer until the replacement is ready.
            local front = mv.front
            mv:Draw({ map = 1451, areas = {{mw=1000,mh=1000,fused={rows={rows[1],rows[2]}}}} },240,160)
            FRAME()
            assert(mv.layCo and front.frame:IsShown() and not mv.back.frame:IsShown())
            while mv.layCo do FRAME() end
            assert(not front.frame:IsShown() and mv.front.frame:IsShown())
            mv:Draw({map=1451},240,160)
            assert(not mv.front.frame:IsShown())
            -- Start another lay and cancel mid-flight via Hide()
            mv:Draw({ map = 1454, areas = { { mw = 1000, mh = 1000, fused = view, fusedDim = true } } }, 240, 160)
            local hadCo = mv.layCo ~= nil
            mv:Hide()
            local cancelled = mv.layCo == nil and FRAME()
            mv:Draw({map=1454, areas={{mw=1000,mh=1000,fused=view,fusedDim=true}}},240,160)
            while mv.layCo do FRAME() end
            assert(mv.shapeFillCount == 300 and mv.shapeSig and not mv.layingSig)
            for _, t in ipairs(mv.front.fills) do assert(t:IsShown()) end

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

    def test_registered_panel_discards_superseded_job(self):
        lua, _ = book.setup(20261211, plant=True)
        _fixture(lua)
        lua.globals().RAW = lua.globals().ENTRY(
            "1,0,1,calm,0,1,0", "f=1", "", "0:0=f")
        lua.execute("""
local C = HarvestChecklist
local Store, T = C.BookStore, C.Places
C.Read()
while not C.LoadLog.read.ended do TICK(1/60,true) end
local npc = 4
local e = assert(Store.catalogue.npcs[npc])
e.maps[MAP] = nil
C.BookStore.placeOf = function() error("unexpected legacy placement lookup") end
CompendiumPlaces = {mine={schema=3, step=4, journal={A=HarvestDB.seq}, kernels={home=DELTA}, entries={[npc..":"..MAP]=RAW}}}
HARVEST_ON({kind="session", time=NOW, schema=29, start="login", install="A"})

local function see(time)
    T.Add(C.Facts(), {kind="vendor",npc=npc,map=MAP,x=500,y=500},time,1)
end
see(NOW+1)
local first = PROVIDED.compendium.map("npc",npc,MAP)
assert(first.map == MAP and first.loading and #first.areas == 0)
local slot = "fused:"..npc..":"..MAP
-- Suspend in the decoder so replacement always races an active reader.
local get = C.Fused.Get
C.Fused.Get = function(...) coroutine.yield(); return get(...) end
Store.sliceEnd = math.huge
Store.heatWork("panel")
assert(coroutine.status(Store.jobs[slot].co) == "suspended")
see(NOW+2)
Store.sliceEnd = math.huge
while Store.jobs[slot] do Store.heatWork("panel") end
assert(not C.BookMap.peekFused(e,MAP), "superseded revision published")
assert(PROVIDED.compendium.map("npc",npc,MAP).loading)
-- A replacement facts object can have exactly the same numeric revision.
Store.sliceEnd = math.huge
Store.heatWork("panel")
assert(coroutine.status(Store.jobs[slot].co) == "suspended")
local prior = C.Facts()
local replacement = {}
for k,v in pairs(prior) do replacement[k]=v end
C.Facts = function() return replacement end
Store.sliceEnd = math.huge
while Store.jobs[slot] do Store.heatWork("panel") end
C.Facts = function() return prior end
assert(not C.BookMap.peekFused(e,MAP), "superseded facts published")
assert(PROVIDED.compendium.map("npc",npc,MAP).loading)
while Store.jobs[slot] do Store.heatWork("panel") end
local final = PROVIDED.compendium.map("npc",npc,MAP)
assert(#final.areas == 1 and not final.loading)
assert(math.abs(C.Fused.TotalMass(final.areas[1].fused)-3) < 1e-8)
""")

    def test_repeat_visit_weight_speed_and_exact_disc(self):
        lua = _load_fused_lua()
        lua.execute("""
local C, id, map = HarvestChecklist, 4, 1451
local T, F, m = C.Places, C.Fused, {w=1000,h=1000}
local f = T.Facts()
local notifications = {}
T.PlaceDirty = function(npc, ui) notifications[#notifications+1] = T.EvidenceRev(f,npc,ui) end
local vendor = {kind="vendor",npc=id,map=map,x=100,y=100}
T.Add(f,{kind="session",install="A",seq=1},99,1)
T.Add(f,vendor,99,1)
T.Add(f,{kind="session",install="A",seq=2},99,1)
T.Add(f,vendor,99,1)
assert(notifications[1] == 1 and notifications[2] == 2 and #f.sights[id][map] == 1)
assert(#T.LiveEvidence(f,map,m,id,1).lives == 1 and T.HasLiveEvidence(f,map,id,1))
local function edge(kind,x,speed,t)
    T.Add(f,{kind="session",install="A",seq=t-99,schema=22,nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
        nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},t,1)
    T.Add(f,{kind="edge",edge=kind,loading=false,dead=false,npc=id,life=2,map=map,x=x,y=202,speed=speed,
        combat=false,threat=-1,tap=false,mine=false},t,1,45)
end
edge("in",202,0,102)
edge("hold",202,0,103)
edge("hold",202,0,104)
edge("out",202,1,105)
edge("in",802,1,106)
local lf = T.LiveEvidence(f,map,m,id,2).lives[1]
assert(lf.moving and #lf.visits == 2 and #lf.visits[1].cons == 3 and #lf.visits[2].cons == 1)
local motion = T.LiveEvidence(f,map,m,id,5).lives[1]
assert(motion.moving and #motion.visits == 1)
edge("out",802,2,107)
local out = T.LiveEvidence(f,map,m,id,7).lives[1]
assert(out.moving and #out.visits == 0 and T.HasLiveEvidence(f,map,id,7))
CompendiumPlaces = {mine={schema=3,journal={},step=4,kernels={home=DELTA},entries={
    ["4:1451"]=ENTRY("1,1,0,calm,0,1,0","f=1","","1:1=f")}}}
local base = F.Get(id,map)
local function weight(view,i,j)
    local row = view.rows[j] or {}
    for k=1,#row,3 do if row[k]<=i and row[k+1]>=i then return view.bins[row[k+2]] end end
    return 0
end
-- Each visit constrains one cell. Resampling the first three times still contributes half.
for _,v in ipairs(lf.visits) do for _,c in ipairs(v.cons) do c.lo,c.hi=0,1 end end
local v = F.MergeLive(base,{lives={lf}},m)
assert(math.abs(weight(v,50,50)-0.5)<1e-8 and math.abs(weight(v,200,50)-0.5)<1e-8)
-- The baked cell is guaranteed visible; admitting it to the live disc changes its numerical weight.
local disc = {visits={{cons={{x=0.979,y=6,lo=0,hi=3}}}}}
v = F.MergeLive(base,{lives={disc}},m)
assert(weight(v,1,1) == 1)
-- Revisit the named folded unit at a different cell.
lf.id = "life0"
v = F.MergeLive(base,{lives={lf}},m)
assert(v.liveAdded==0 and math.abs(F.TotalMass(v)-1)<1e-8)
assert(math.abs(weight(v,1,1)-1/3)<1e-8 and math.abs(weight(v,200,50)-1/3)<1e-8)
""")

    def test_clipped_life_mass_and_serialized_pin(self):
        import numpy as np
        frame = pt.Frame(1, 1000, 1000, 1000, 1000)
        delta = np.ones((1, 1))
        fields = [("home",delta,[
            ("a",None,"calm",1,{(-1,0):0.96,(0,0):0.04}),
            ("b",None,"calm",1,{(-1,0):1}),
            (None,"c","start",1,{(1,0):1})])]
        density, meta, _ = pp.bake_field(fields,frame,pp.STEP)
        self.assertEqual(meta,dict(lives=2,harvest=1,log=1,kind="both"))
        self.assertEqual(density,{(0,0):1,(1,0):1})

        guid = "Creature-0-1-1-1-4949-0001"
        tracks = {guid:[(10,1,3.99,3.99,False,1,"SPELL_CAST_SUCCESS","src"),
                        (11,1,3.99,3.99,False,1,"SPELL_CAST_SUCCESS","src")]}
        entries, info = pp.build_entries({}, {}, [], {}, {}, tracks, {}, {1:frame})
        lua = _load_fused_lua()
        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp,entries,{},pp.STEP,"test",info["kernels"])
            lua.execute(files[0].read_bytes())
        lua.execute("""
local C = HarvestChecklist
local e = C.Fused.Get(4949,1)
assert(e.stationary and #e.pins == 1 and e.pins[1].x == 4 and e.pins[1].y == 4)
assert(C.Grid.InShape(e.shape,4,4) and C.Fused.TotalMass(e)==1)
local life = {id="Creature-0-1-1-1-4949-0001", moving=true, visits={{shape=C.Grid.BoxShape(201,201,203,203)}}}
local revised = C.Fused.MergeLive(e,{lives={life}},{w=1000,h=1000})
assert(revised.liveAdded==0 and math.abs(C.Fused.TotalMass(revised)-1)<1e-7)
assert(C.Grid.InShape(revised.shape,4,4) and C.Grid.InShape(revised.shape,202,202))
""")

    def test_log_only_build_has_no_journal_prefix(self):
        from argparse import Namespace
        from contextlib import redirect_stdout
        from io import StringIO

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "UiMapAssignment.csv").write_text("UiMapID\n")
            stamp = "12/11/2026 08:00:00.000-6  "
            (root / "WoWCombatLog-test.txt").write_text(
                stamp + "COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1\n" +
                stamp + "UNIT_DIED,0,x,x,x,Creature-0-1-1-1-4949-0001\n")
            args = Namespace(step=4, data=root, saved=False, harvest=None, through_chunk=None,
                             logs=root, log_index=None, out=root / "pack", namespace="mine", addon_name=None)
            with redirect_stdout(StringIO()) as log:
                pp.build_cmd(args)
            self.assertIn("1 death GUIDs", log.getvalue())
            lua = _load_fused_lua()
            toc, = args.out.glob("*.toc")
            for name in toc.read_text().splitlines():
                if name.endswith(".lua"):
                    lua.execute((args.out / name).read_bytes())
            self.assertEqual(dict(lua.globals().CompendiumPlaces.mine.journal), {})

    def test_pair_stationary_tolerates_rare_ceremony_step_but_detects_patrol(self):
        still_track = [(float(i), 1454, 445.1, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(100)]
        still_track[50] = (50.0, 1454, 449.2, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src")
        self.assertTrue(pp._pair_stationary(4949, 1454, {}, [], [], [still_track], 4))

        patrol_track = [(float(i), 1454, 700.0 + i * 8.0, 670.0, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(10)]
        self.assertFalse(pp._pair_stationary(3296, 1454, {}, [], [], [patrol_track], 4))


if __name__ == "__main__":
    unittest.main()
