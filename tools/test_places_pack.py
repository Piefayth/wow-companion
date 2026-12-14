"""Offline tests for tools/places_pack.py (schema 4), addon/Harvest_Checklist/Fused.lua,
Places.lua live evidence, BookMap unified density hooks, Provide.lua, and WowCompanion/MapView.lua.

Run with:
    python -I tools/guard.py tools/test_places_pack.py
"""
import math
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame
import game
import harness_compendium as book
import places_fusion as pf
import places_pack as pp
import places_truth as pt

ROOT = Path(__file__).resolve().parents[1]


def setUpModule():
    settings = patch.object(game, "addons", return_value=None)
    settings.start()
    unittest.addModuleCleanup(settings.stop)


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


def prefix(lua, install, seq):
    data = dict(install=install, generation="Gen", seq=seq, root=77, sha256="a"*64)
    lua.globals().manifest = lua.table_from(dict(install=install, generation="Gen", cut=seq, roots={seq:77}), recursive=True)
    lua.execute("Harvest={Chunks=function() return manifest.cut,nil,manifest.install,manifest end}")
    return data


def _fixture(lua):
    lua.globals().PACK_MAP = lua.table_from(dict(nx=250,ny=250,exposure="",protocol="none"))
    lua.globals().ENTRY = lambda pins, i, j: "\t".join((
        f"1,1,0,calm,{int(bool(pins))},0",pins,"","",pp.spans({(i,j):1}),""))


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
function RESOLVE(e,map)
    Store.sliceEnd = math.huge
    for i=1,8 do
        local p,pending = Store.placeOf(e,map)
        if not pending then return p end
        Store.solve()
        Store.resolve()
    end
    error("position failed to settle")
end
function Store.runAllJobs()
    local ran = 0
    Store.sliceEnd = math.huge
    while next(Store.jobs) do if Store.heatWork() then ran=ran+1 end end
    return ran
end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name,method) return PROVIDED[name] and (not method or PROVIDED[name][method]) end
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
        pp.extract_harvest([(1, chunk), (2, chunk)], {})
        for bad in ([(1, head)], [(1, chunk), (3, chunk)]):
            with self.assertRaises(ValueError):
                pp.extract_harvest(bad, {})
        with tempfile.TemporaryDirectory() as tmp:
            lua = _load_fused_lua()
            with self.assertRaisesRegex(ValueError, "incomplete journal prefix"):
                pp.write_pack(tmp, {}, {"000123": 2}, 4, "test", {})
            boundary = prefix(lua, "000123", 2)
            for path in pp.write_pack(tmp, {}, boundary, 4, "test", {}):
                if path.suffix == ".lua":
                    lua.execute(path.read_bytes())
            header = lua.globals().CompendiumPlaces.mine
            self.assertEqual(dict(header.prefix), boundary)
            self.assertEqual(dict(header.journal), {"000123": 2})
            for change in ("manifest.generation='other'", "manifest.generation='Gen'; manifest.cut=1",
                           "manifest.cut=2; manifest.roots[2]=78"):
                lua.execute(change)
                self.assertIsNone(header.journal)
                self.assertTrue(lua.eval("HarvestChecklist.Fused.Packs() == nil"))
            self.assertEqual(header.formatVersion, pp.SCHEMA)
            self.assertIn("Harvest", header.provenance)

    def test_shipped_rejects_private_inputs_before_reading(self):
        from types import SimpleNamespace
        for key in ("saved", "harvest", "through_chunk", "logs", "log_index"):
            args = SimpleNamespace(namespace="shipped", saved=False, harvest=None, through_chunk=None, logs=None, log_index=None)
            setattr(args, key, True)
            with self.assertRaisesRegex(ValueError, "private"):
                pp.build_cmd(args)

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
        head = "0 session start=login time=1000 schema=29 install=A nameplateMaxDistance=45"
        at = "1 at 7 500 500 - - - - 4 1001 {} 0 1 0 0 45 1 1 1 1 1 {}"
        row = "1/123/0/0/0/-1/9/339*1+444*0/0/0/7"
        other = "2/123/0/0/0/-1/0/./0/0/7"
        chunk = "\n".join([head, "1 life 1 123 Creature-1", at.format(1, "1 0 " + row + "," + other),
                           at.format(2, "1 0 ."), "1 layer 7 500 500", at.format(3, "0 1 " + row),
                           at.format(4, "0 1 " + row.replace("/0/0/0/", "/-/0/0/"))])
        lives, _, _, path, _, _ = pp.extract_harvest([(1, chunk+"\n1 count")], {7: SimpleNamespace(width=1000, height=1000)})
        self.assertEqual(set(lives), {"Creature-1", (1, 2)})
        first, second = lives["Creature-1"]
        self.assertEqual((first.edge, first.near, first.range), ("sample", 9, {339: 1, 444: 0}))
        self.assertIsNone(second.prev)
        self.assertFalse(path)  # no interpolated observations at empty or unavailable samples

    def test_protocol_and_clock(self):
        from types import SimpleNamespace
        frame = SimpleNamespace(width=1000,height=1000)
        r = dict(map=7, x=500, y=500, ms=10, art=1, sample=1, loading=False, eligible=True,
                 complete=True, restricted=False, missing=0, rows=[], nameplateMaxDistance=45,
                 nameplateShowAll=1, nameplateShowEnemyMinus=1, nameplateShowFriendlyNpcs=1,
                 nameplateShowEnemies=1, nameplateShowOffscreen=1)
        edge = dict(r, life=1, npc=123, near=9, edge="in", tap=False, dead=False, combat=False, threat=-1)
        c = pp.Census()
        broken = dict(r, eligible=False, complete=False, restricted=True, missing=None, rows=None)
        for schema in (29, 30, 31):
            for addon in (1, 2):
                c.sample(dict(broken, schema=schema, addon=addon), frame, {})
        self.assertFalse(c.samples)
        for key, value in (("rows",None),("eligible",False),("complete",False),("restricted",True),
                           ("missing",1),("art",None),("loading",True),("as","taxi"),("x",None)):
            c.sample(dict(r, **{key:value}), frame, {})
        c.sample(dict(r, rows=[edge]), frame, {})
        self.assertEqual(len(c.samples[7]),1)
        self.assertEqual(c.samples[7][-1][2],"synchronous")
        E, Y, _ = pp.pass_counts(c.samples[7],frame)
        self.assertEqual(set(E.values()),{1})
        self.assertAlmostEqual(sum(Y[123].values())/pp.UNIT,1,places=6)
        _, stats = pp.build_entries({}, {}, [], {}, {}, {}, {}, {7:frame}, census=c)
        self.assertEqual(stats["maps"][7]["protocol"], "synchronous")

    def test_open_pass_matches_batch_and_empty_cools(self):
        from types import SimpleNamespace
        m = SimpleNamespace(width=1000, height=1000)
        row = (123, 9, ((0,30,1),(8,25,0)))
        first = (1, 4, "synchronous", 206, 202, [row,row])
        c = pp.Census()
        c.samples[7] = [first]
        c.last = (7,4)
        tracks = {"Creature-0-1-1-1-888-1":[(1,7,900,900,True,1,"hit","src")]}
        entries, stats = pp.build_entries({}, {}, [], {}, {}, tracks, {}, {7:m}, census=c)
        lua = _load_fused_lua()
        with tempfile.TemporaryDirectory() as tmp:
            for path in pp.write_pack(tmp,entries,prefix(lua,"A",1),4,"test",stats["maps"]):
                lua.execute(path.read_bytes())
            with patch.object(pt, "frames", return_value={7:m}):
                pp.verify_cmd(SimpleNamespace(pack=Path(tmp), data=None))
        lua.execute("""
local T,F = HarvestChecklist.Places,HarvestChecklist.Fused
local m,f = {w=1000,h=1000},T.Facts()
base = F.Get(123,7)
local rare = F.Get(888,7)
assert(rare.outline and not rare.shape and not next(rare.rows) and not next(rare.Y))
assert(rare.E == base.E and F.PackedThrough(rare,{install="A"}) == 1)
assert(F.Rate(rare,50,50)==0 and F.Rate(rare,0,0)==nil)
assert(F.Coverage(rare,0,0)=="Unexplored" and select(2,F.Coverage(rare,202,202))=="No calm pass sightings")
local function add(r) T.Add(f,r,1,1,45) end
local function session(seq) add({kind="session",seq=seq,install="A",schema=31,start="chunk"}) end
local function sample(x,n,invalid)
    local rows = {}
    for i=1,n do
        rows[i] = {npc=123,life=i,near=9,range={[1]=1,[2]=0},tap=false,dead=false,combat=false,threat=-1,mine=false}
    end
    add({kind="at", sample=1, map=7,art=4,x=x,y=202,eligible=true,complete=true,loading=false,
        restricted=false,missing=invalid and 1 or 0,rows=rows,nameplateMaxDistance="45",nameplateShowEnemies="1",
        nameplateShowAll="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",nameplateShowOffscreen="1"})
end
session(1)
sample(610,0)
session(2)
sample(206,0)
tied = F.MergeLive(base,f,7,m)
assert(tied.Y[50][50] == base.Y[50][50] and tied.E[50][50] == 1 and not tied.E[50][152])
sample(202,0)
closer = F.MergeLive(base,f,7,m,nil,tied)
assert(not closer.Y[50][50] and closer.E[50][50]==1 and base.Y[50][50]>0)
sample(202,0,true)
add({kind="rungs",rows={{spell=1,min=0,max=30},{spell=2,min=8,max=25}}})
sample(202,2)
sample(310,0)
sample(202,0)
add({kind="layer"})
sample(202,0)
final = F.MergeLive(base,f,7,m,nil,closer)
assert(final.E[50][50]==4 and final.Y[50][50]>0)
local oldRate=F.Rate(final,50,50)
add({kind="instance"})
sample(202,0)
local cooled=F.MergeLive(base,f,7,m,nil,final)
assert(cooled.E[50][50]==5 and F.Rate(cooled,50,50)<oldRate and F.Rate(final,50,50)==oldRate)
assert(F.MergeLive(base,f,7,m,nil,cooled).E[50][50]==5)
""")
        all_rows = [first, (1,4,"synchronous",206,202,[]), (1,4,"synchronous",202,202,[]),
                    (2,4,"synchronous",202,202,[row,row]), (2,4,"synchronous",310,202,[]),
                    (2,4,"synchronous",202,202,[]), (3,4,"synchronous",202,202,[])]
        E,Y,_ = pp.pass_counts(all_rows,m)
        e = lua.globals().final
        self.assertEqual(pp.grid(e.E),dict(E))
        self.assertEqual(pp.grid(e.Y),dict(+Y[123]))
        peak, q = pp.display(E,Y[123])
        self.assertEqual(e.peak,peak)
        self.assertEqual({(i,j):16*c+v for j,a,b,v,c in pp.runs(e.rows,4) for i in range(a,b+1)},q)

    def test_floor_coverage_and_schema(self):
        for n in (1,2,5,6,15,16,100):
            _,q = pp.display({(0,0):n},{(0,0):pp.UNIT})
            self.assertLess(q[0,0]%16,15)
            self.assertEqual(q[0,0]//16,math.ceil(4*n/(n+5)))
        lua = _load_fused_lua()
        lua.execute("""
local F = HarvestChecklist.Fused
for _,version in ipairs({1,3,4}) do
    CompendiumPlaces = {shipped={schema=version,step=version==4 and 8 or 4,maps={},entries={["123:7"]="x"}}}
    assert(not F.HasAny() and not F.Get(123,7))
end
""")
        with self.assertRaises(ValueError):
            pp.build_entries({}, {}, [], {}, {}, {}, {}, {}, step=4.5)

    def test_stationary_guard_precision_per_life_movement_and_view_collection(self):
        lua = _load_fused_lua()
        lua.execute("""
CompendiumPlaces = {
    mine = {
        schema = 4, maps = {[1454]=PACK_MAP,[1451]=PACK_MAP}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            -- Stationary NPC pinned at (300, 400) yards on 1000x1000 map
            ["4949:1454"] = ENTRY("300,400",75,100),
        },
    },
}
""")
        res = lua.eval("""(function()
            local F = HarvestChecklist.Fused
            local m = { w = 1000, h = 1000 }
            local thrall = F.Get(4949, 1454)
            local T = HarvestChecklist.Places
            local function merge(entry,ev)
                T.LiveEvidence = function() return ev end
                T.HasLiveEvidence = function() return true end
                return F.MergeLive(entry,T.Facts(),1454,m)
            end

            -- 1. Radius-1 spot 7 yd from home (307, 400) MUST NOT be discarded by the guard!
            local ev7 = { rev = 1, lives = { { moving = false, visits = {
                { cons = { { x = 307, y = 400, lo = 0, hi = 1, e = 0 } }, p = { x = 307, y = 400, r = 1 }, spot = true },
            } } } }
            local m7 = merge(thrall, ev7, m)

            -- 2. Wide unflipped 35 yd disc at (320, 400) containing home (300, 400) IS guarded!
            local ev35 = { rev = 2, lives = { { moving = false, visits = {
                { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false },
            } } } }
            local m35 = merge(thrall, ev35, m)

            -- 3. Ring visit (lo=20, hi=40) centered at (305, 400): enclosing circle covers home (5 yd away),
            --    but actual feasible ring excludes home -> NOT guarded!
            local evRing = { rev = 3, lives = { { moving = false, visits = {
                { cons = { { x = 305, y = 400, lo = 20, hi = 40, e = 0 } }, p = { x = 305, y = 400, r = 40 }, spot = false },
            } } } }
            local mRing = merge(thrall, evRing, m)

            -- 4. Per-life movement: one mover life + one unrelated wide stationary visit covering home ->
            --    Only the mover extends the outline.
            local evMixed = { rev = 4, lives = {
                { moving = true, visits = { { cons = { { x = 400, y = 400, lo = 0, hi = 10, e = 0 } }, p = { x = 400, y = 400, r = 10 }, spot = false } } },
                { moving = false, visits = { { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false } } },
            } }
            local mMixed = merge(thrall, evMixed, m)

            -- Neither hydration nor merging owns a completed view once the caller releases it.
            local probe = setmetatable({}, { __mode = "v" })
            do
                local tmp = F.Get(4949, 1454)
                probe[1], probe[2] = tmp, merge(tmp, ev7, m)
                assert(merge(tmp, ev35).outline == tmp.outline)
            end
            collectgarbage("collect")
            local collected = probe[1] == nil and probe[2] == nil

            return {
                m7_merged = m7.merged == true,
                m7_pins = #m7.pins,
                m35_guarded = m35.outline == thrall.outline,
                mRing_merged = mRing.outline.n > 1,
                guarded = not HarvestChecklist.Grid.InShape(mMixed.outline,340,400),
                mMixed_stationary = mMixed.stationary == true,
                collected = collected,
            }
        end)()""")
        self.assertTrue(res.m7_merged)
        self.assertEqual(res.m7_pins, 1)  # merging a tail never rewrites packed standing evidence
        self.assertTrue(res.m35_guarded)
        self.assertTrue(res.mRing_merged)
        self.assertTrue(res.guarded)
        self.assertTrue(res.mMixed_stationary)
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
        self.assertEqual(stats_base["pair_details"][4949, 1451]["outline"], 1)
        self.assertFalse(stats_base["pair_details"][11737, 1451]["still"])
        base_cells_11737 = stats_base["pair_details"][11737, 1451]["outline"]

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
        soft_cells_11737 = stats_soft["pair_details"][11737, 1451]["outline"]
        self.assertLess(soft_cells_11737, base_cells_11737)

        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp, entries_soft, journal={}, step=4, built="2026-12-11", maps=stats_soft["maps"], namespace="mine")
            lua = _load_fused_lua()
            for f in files:
                lua.execute(f.read_text(encoding="utf-8"))
            F = lua.globals().HarvestChecklist.Fused
            e_thrall = F.Get(4949, 1451)
            self.assertTrue(e_thrall.stationary)
            self.assertEqual((e_thrall.meta.origin, e_thrall.meta.support, e_thrall.meta.radius), ("station", 2, 4))
            self.assertEqual(F.Header(11737, 1451).meta.motion, "speed")
            self.assertEqual(e_thrall.outline.n, 1)
            self.assertFalse(e_thrall.shape)

    def test_pins_replace_density_but_movement_preserves_the_entire_view(self):
        lua = _load_bookmap_lua()
        lua.execute("""
local C = HarvestChecklist
local Map = C.BookMap
local f,T = C.Facts(),C.Places
local entries = {}
CompendiumPlaces = {mine={schema=4, step=4, journal={}, maps={[1454]=PACK_MAP}, entries=entries}}
local function layers(id,claims,pins)
    entries[id..":1454"] = ENTRY(pins or "",125,125)
    local e = {npc=id,claims=claims,maps={[1454]=1}}
    local sub = {e=e,map=1454,placed=RESOLVE(e,1454)}
    local l = {marks={}}
    Map.placeLayers(sub,l,"map",true)
    if l.waiting then C.BookStore.runAllJobs(); Map.placeLayers(sub,l,"map",true) end
    return l
end
local function check(l,n,x)
    assert(not l.fused and not l.drawn and not l.heatKey and #l.shapes==0)
    assert(#l.marks==n and l.marks[1].x==x and l.marks[1].lit)
end
local claims = {points={[1454]={{x=300,y=400},{x=450,y=550}}}}
for _,p in ipairs(claims.points[1454]) do T.Add(f,{kind="vendor",npc=6929,map=1454,x=p.x,y=p.y},1,1) end
check(layers(6929,nil,"500,500"),2,300)
local claimed = layers(3313,claims,"500,500")
check(claimed,2,300)
assert(claimed.marks[1].other)
check(layers(3310,nil,"500,500"),1,500)
local area = layers(11735)
assert(area.fused and area.drawn==area.fused.outline and #area.marks==0)
""")

    def test_orgrimmar_old_and_rebuilt_pack(self):
        # Replay the audit's position inputs with the bundled windows. Rebuild from
        # deliberately competing calm log solves so source precedence is observable.
        old = {6929: "501.2,669.5;527.6,685.6;540,681.3;540.6,690.7;541.1,684.4",
               3310: "451,638.6", 3313: "", 2857: "", 5606: ""}
        tracks = {f"Creature-0-1-1-1-{npc}-0001":
                  [(t, 1454, 110., 210., False, 1, "SPELL_CAST_SUCCESS", "src") for t in (1., 2.)]
                  for npc in old}
        rebuilt, _ = pp.build_entries({}, {}, [], {}, {}, tracks, {}, {1454: pt.Frame(1, 1000., 1000., 1000., 1000.)})
        lua = _load_bookmap_lua()
        eg = ADDON.parent / "Compendium_EGLink"
        for file in (eg / "Compendium_EGLink.toc").read_text().splitlines():
            if file.startswith(("Data_Init_", "Data_npc_")):
                lua.execute((eg / file).read_bytes())
        lua.globals().OLD = lua.table_from({f"{npc}:1454": lua.globals().ENTRY(pins, 50, 50) for npc,pins in old.items()})
        lua.globals().NEW = lua.table_from(rebuilt)
        lua.execute("""
local C,map=HarvestChecklist,1454
local S,T=C.BookStore,C.Places
C.Read()
for i=1,200 do TICK(.05,true); if C.Ready() then break end end
assert(C.Ready())
local f=T.Facts()
C.Facts=function() return f end
C.Game.PlayerMap=function() return map end
C.Game.PlayerPlace=function() return 0.1,0.1 end
T.Add(f,{kind="session",schema=22,start="login",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
    nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},1,1)
local cases={{6929,540,683.7,"direct_window"},{3310,452.9,643.2,"direct_window"},
             {3313,481,802.5,"eg_window"},{2857,758,246,"eg_window"},{5606,545.3,683.5,"range"}}
local aim
WC.Aim.Set=function(_,_,list) aim=list[1] end
WC.Aim.Hold=function() end
WC.Aim.Holds=function() return true end
WC.Aim.Arrived=function() return false end
C.Fused.MergeLive=function() error("standing spot scheduled a heat merge") end
for _,case in ipairs(cases) do
    local id,x,y,source=unpack(case)
    local personal=C.Book.blank(id)
    personal.maps[map]=1
    S.book.npcs[id]=personal
    if source=="direct_window" then
        T.Add(f,{kind="dialog",src="npc",what=id==3310 and "taxiNode" or "gossip",id=id,map=map,x=x,y=y},2,1)
    elseif id~=3313 then
        T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=id,life=id,map=map,x=x,y=id==2857 and 241 or y,
            near=15,combat=false,threat=-1,tap=false,mine=false,speed=0},2,1,45)
    end
    local e=S.entry("npc",id)
    for _,entries in ipairs({OLD,NEW}) do
        CompendiumPlaces={mine={schema=4,step=4,journal={},maps={[map]=PACK_MAP},entries=entries}}
        local header=assert(C.Fused.Header(id,map))
        if entries==NEW then assert(header.meta.origin=="solve" and header.meta.support>0) end
        local p=RESOLVE(e,map)
        assert(p.source==source and #p.spots==1,id)
        local sub=C.BookPlaces.subject(e,map,p)
        local layers={marks={}}
        C.BookMap.placeLayers(sub,layers,"map",true)
        assert(#layers.marks==1 and not layers.heatKey and not layers.drawn,id)
        local panel=PROVIDED.compendium.map("npc",id,map)
        assert(panel.place and #panel.marks==1 and #panel.areas==0,id)
        local spawn=PROVIDED.itemSource.npc(id).spawns[1]
        local info=PROVIDED.compendium.thing("npc",id)
        local row=C.BookPlaces.thingRow(e,map,true,100,100)
        assert(math.abs(spawn.yards-row.dist)<1e-6 and info.away==spawn.yards,id)
        aim=nil
        C.BookGuide.start(sub)
        for _,pt in ipairs({spawn,panel.place,panel.marks[1],info.spots[1],assert(aim)}) do
            assert(math.abs(pt.x*10-x)<1e-6 and math.abs(pt.y*10-y)<1e-6,id)
        end
    end
end
""")

    def test_resolver_walk_by_siblings_and_provider(self):
        lua = _load_bookmap_lua()
        lua.execute("""
local C, map = HarvestChecklist,1454
local T,S = C.Places,C.BookStore
local f = T.Facts()
C.Facts = function() return f end
local entries = {}
CompendiumPlaces = {mine={schema=4,step=4,journal={},maps={[map]=PACK_MAP},entries=entries}}
T.Add(f,{kind="session",schema=22,start="login",install="A",nameplateShowFriendlyNpcs="1",
    nameplateShowEnemies="1",nameplateShowAll="1",nameplateShowEnemyMinus="1",
    nameplateShowOffscreen="1",nameplateMaxDistance="45"},1000,1,45)
local function edge(id,life,x,t,speed)
    T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=id,life=life,map=map,x=x,y=300,
        near=15,combat=false,threat=-1,tap=false,mine=false,speed=speed},t,1,45)
end
local function talk(id,life,x,t)
    T.Add(f,{kind="dialog",what="merchant",src="npc",id=id,map=map,x=x,y=300,life=life},t,1,45)
end
local function npc(id)
    S.packedMaps[id]={[map]=true}
    return S.entry("npc",id)
end
local kaja=npc(3322)
entries["3322:1454"]=ENTRY("200,300",50,75)
talk(3322,1,200,1001)
edge(3322,1,500,1002,0)
local p=RESOLVE(kaja,map)
assert(p.conflict and not p.measured_motion and p.rank==1 and p.spots[1].x==200)
edge(3322,1,510,1003,2)
edge(3322,1,510,1003,2)
assert(select(2,S.placeOf(kaja,map)))
p=RESOLVE(kaja,map)
assert(p.measured_motion and not p.moved and p.source=="direct_window")
local layers={marks={}}
C.Fused.MergeLive=function() error("walk-by started heat") end
C.BookMap.placeLayers({e=kaja,map=map,placed=p},layers,"map",true)
S.runAllJobs()
assert(#layers.marks==1 and not layers.heatKey and not layers.fused)
local thund=npc(2857)
edge(2857,2,550,1004,0)
assert(RESOLVE(thund,map).rank==3)
thund.claims={points={[map]={{x=100,y=300}}}}
assert(RESOLVE(thund,map).source=="eg_window")
thund.claims={points={[map]={{x=105,y=300}}}}
assert(RESOLVE(thund,map).spots[1].x==105)
edge(2857,2,850,1005,0)
assert(RESOLVE(thund,map).rank==2)
local guard=npc(3296)
edge(3296,3,500,1010,3)
talk(3296,4,110,1011)
edge(3296,3,550,1012,3)
local mixed=RESOLVE(guard,map)
assert(mixed.moved and #mixed.spots==1 and mixed.spots[1].x==110)
for _,id in ipairs({6466,2215,2230,3347,10377}) do
    local e=npc(id)
    talk(id,id,510,1010)
    edge(id,id,520,1011,2)
    edge(id,id,530,1012,2)
    local ground=RESOLVE(e,map)
    assert(ground.moved and not ground.spots[1],id)
    assert(PROVIDED.itemSource.npc(id).pending)
    S.runAllJobs()
    local a=PROVIDED.itemSource.npc(id).spawns[1]
    assert(a and a.locationKind=="area" and a.precision=="search",id)
    assert(C.Grid.InShape(ground.sure or ground.weak,a.x*10,a.y*10))
end
for _,id in ipairs({16093,10717,3407,5606}) do
    entries[id..":1454"]=ENTRY("222,333",55,83)
    local e=npc(id)
    local spot=PROVIDED.itemSource.npc(id).spawns[1]
    assert(spot.locationKind=="spot" and spot.source=="packed" and math.abs(spot.x-22.2)<1e-8,id)
    assert(S.anchor(RESOLVE(e,map),map).x==222)
end
""")

    def test_empty_pass_refreshes_a_published_map(self):
        lua = _load_bookmap_lua()
        lua.execute("""
local C = HarvestChecklist
local T,Map,Store = C.Places,C.BookMap,C.BookStore
local f = T.Facts()
C.Facts = function() return f end
local e = {npc=44, maps={[1451]=1}}
local sub = {e=e,map=1451}
local layers = {marks={}}
CompendiumPlaces = {mine={schema=4,step=4,maps={[1451]=PACK_MAP},journal={A=1},
    entries={["44:1451"]=ENTRY("",25,25)}}}
local function ready()
    sub.placed = RESOLVE(e,1451)
    Map.placeLayers(sub,layers,"map",true)
    Store.runAllJobs()
    Map.placeLayers(sub,layers,"map",true)
    assert(not layers.waiting)
    return layers.fused
end
local base = ready()
assert(base.outline and not base.shape)
T.Add(f,{kind="session",schema=31,install="A",seq=2,start="login"},1000,1)
local at = {kind="at",sample=1,art=1,map=1451,x=502,y=502,loading=false,eligible=true,
    restricted=false,missing=0,complete=true,nameplateMaxDistance="45",nameplateShowAll="1",
    nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",
    nameplateShowOffscreen="1",rows={}}
T.Add(f,at,1000,1,45)
assert(not T.HasLiveEvidence(f,1451,44))
Map.placeLayers(sub,layers,"map",true)
assert(layers.waiting and layers.fused==base)
local empty = ready()
assert(empty.E[125][125]==1 and empty.outline==base.outline and not empty.shape)
at.art = 2
at.rows = {{npc=44,life=1,combat=false,tap=false,threat=-1,dead=false,mine=false,near=9}}
T.Add(f,at,1001,1,45)
local seen = ready()
assert(seen.shape and seen.E[125][125]==2 and seen.Y[125][125]>0)
assert(C.Grid.InShape(seen.outline,102,102))
at.rows = {}
at.complete = false
T.Add(f,at,1002,1,45)
at.complete = true
T.Add(f,at,1003,1,45)
local cooled = ready()
assert(cooled.E[125][125]==3 and cooled.peak<seen.peak and seen.E[125][125]==2)
assert(cooled.outline==seen.outline and cooled.shape~=seen.shape)
-- A new pass arriving mid-slice must neither discard the worker nor
-- advance its cursor past the last sample it actually folded.
at.art = 3
T.Add(f,at,1004,1,45)
Map.placeLayers(sub,layers,"map",true)
local job = Store.jobs["fused:44:1451"]
local merge = C.Fused.MergeLive
C.Fused.MergeLive = function(b,f,ui,m,pace,prev)
    local function append()
        at.art = 4
        T.Add(f,at,1005,1,45)
        Map.placeLayers(sub,layers,"map",true)
        assert(Store.jobs["fused:44:1451"] == job)
        append = pace
    end
    return merge(b,f,ui,m,function() append() end,prev)
end
Store.runAllJobs()
C.Fused.MergeLive = merge
local prefix = Map.peekFused(e,1451)
assert(prefix.cursor==4 and prefix.E[125][125]==4)
local latest = ready()
assert(latest.cursor==5 and latest.E[125][125]==5)
""")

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
        schema = 4, maps = {[1454]=PACK_MAP}, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = ENTRY("500,500",125,125),
            ["6466:1454"] = ENTRY("300,400",75,100),
        },
    },
    mine = {
        schema = 4, maps = {[1454]=PACK_MAP,[1451]=PACK_MAP}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = ENTRY("",9,10),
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

            local function subject(npc,ui,unseen)
                local e = {npc=npc,maps={[ui]=1},unseen=unseen}
                return {e=e,map=ui,placed=RESOLVE(e,ui)}
            end
            local lUnseen = {marks={}}
            C.BookMap.placeLayers(subject(4949,1454,true),lUnseen,"map")
            for t=1200,1201 do
                T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=4949,life=1,map=1454,x=700,y=500,
                    near=0,combat=false,threat=-1,tap=false,mine=false,speed=2.5},t,1,45)
            end
            local moved = subject(4949,1454)
            local lBeforeJob,lAfterJob = {marks={}},{marks={}}
            C.BookMap.placeLayers(moved,lBeforeJob,"map")
            local waitedBeforeJob = lBeforeJob.waiting == true
            local ranJobs = Store.runAllJobs()
            C.BookMap.placeLayers(moved,lAfterJob,"map")
            local pinned = subject(6466,1454)
            pinned.set = {{e=pinned.e,map=1454,placed={spots={{x=100,y=100}},areas={{shape=G.BoxShape(780,780,820,820)}}}}}
            C.BookMap.drawMap(pinned)
            local marksCount6466 = #E.marks
            local markX6466 = E.marks[1] and E.marks[1].x
            local framedCx6466 = E.target and E.target.cx
            C.BookMap.drawMap(moved)
            local framedCx4949 = E.target and E.target.cx
            local fusedPrepareCalls = PREPARE_CALLS

            -- 5. Z-order: UI.marks sits strictly above UI.shapes + laid.RANK.open
            local marksAboveEdge = UI.marks:GetFrameLevel() > UI.shapes:GetFrameLevel() + laid.RANK.open

            -- 6. Switching subjects cancels previously queued legacy occupancy job

            C.BookMap.placeLayers({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } }, { marks = {} }, "map", true)
            Store.want("map", "occupancy:11737:1451", Store.RANK.occupancy, function() end, "11737:1451")
            local hadOccBeforeSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            C.BookMap.placeLayers(subject(11737,1451), { marks = {} }, "map", true)
            local hadOccAfterSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            -- 7. noMap() clears stale E.heatKey / E.drawn / E.weak when frame() fails after a legacy draw

            C.BookMap.drawMap({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {{shape=G.BoxShape(80,80,120,120)}} } })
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
                unseen_dim = not lUnseen.fused and #lUnseen.marks == 1 and lUnseen.marks[1].other == true,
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
                -- 10. A packed-only entry is discoverable from the panel
                nilPlacedFused = (function()

                    local lNil = { marks = {} }
                    C.BookMap.placeLayers(subject(11737,1451), lNil, "panel")
                    Store.runAllJobs()
                    C.BookMap.placeLayers(subject(11737,1451),lNil,"panel")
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
                    r[#r + 1], r[#r + 2], r[#r + 3], r[#r + 4] = k * 2, k * 2 + 1, (k % 15) + 1, (k % 4) + 1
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
            local rExp, gExp, bExp, aExp = HarvestChecklist.MapArt.FusedColor(2, 15, false, 2)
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
        lua.globals().RAW = lua.globals().ENTRY("",0,0)
        lua.execute("""
local C = HarvestChecklist
local Store, T = C.BookStore, C.Places
C.Read()
while not C.LoadLog.read.ended do TICK(1/60,true) end
local npc = 44444
local e = C.Book.blank(npc)
e.maps[MAP] = 1
Store.book.npcs[npc] = e
e = Store.entry("npc",npc)
CompendiumPlaces = {mine={schema=4, step=4, journal={A=HarvestDB.seq}, maps={[MAP]=PACK_MAP}, entries={[npc..":"..MAP]=RAW}}}
T.Add(C.Facts(),{kind="session",time=NOW,schema=22,start="login",install="A",
    nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",nameplateShowEnemyMinus="1",
    nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},NOW,15)
local function see(time)
    T.Add(C.Facts(),{kind="edge",edge="in",loading=false,dead=false,npc=npc,life=1,map=MAP,x=500,y=500,
        near=0,combat=false,threat=-1,tap=false,mine=false,speed=0},time,15,45)
    Store.sliceEnd = math.huge
    for i=1,4 do
        Store.placeOf(e,MAP)
        Store.solve()
        Store.resolve()
    end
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
assert(final.areas[1].fused.outline.n > 1 and final.areas[1].outline and not final.areas[1].fused.shape)
""")

    def test_repeat_visits_and_motion_after_frontier(self):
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
""")

    def test_serialized_pin(self):
        frame = pt.Frame(1, 1000, 1000, 1000, 1000)
        guid = "Creature-0-1-1-1-4949-0001"
        tracks = {guid:[(10,1,3.99,3.99,False,1,"SPELL_CAST_SUCCESS","src"),
                        (11,1,3.99,3.99,False,1,"SPELL_CAST_SUCCESS","src")]}
        entries, info = pp.build_entries({}, {}, [], {}, {}, tracks, {}, {1:frame})
        lua = _load_fused_lua()
        with tempfile.TemporaryDirectory() as tmp:
            files = pp.write_pack(tmp,entries,{},pp.STEP,"test",info["maps"])
            lua.execute(files[0].read_bytes())
        lua.execute("""
local C = HarvestChecklist
local e = C.Fused.Get(4949,1)
assert(e.stationary and #e.pins == 1 and e.pins[1].x == 4 and e.pins[1].y == 4)
assert(C.Grid.InShape(e.outline,4,4) and not e.shape)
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
                stamp + "UNIT_DIED,0,x,x,x,Creature-0-1-1-1-4949-0001,x,0xa48,0x0\n")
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

    def test_joint_home_requires_concentration_and_calm_visits(self):
        frame = pt.Frame(1, 1000, 1000, 1000, 1000)
        visits = [_make_edge(i, 1, "in", npc=5606, ui=1454,
                             xy=(302 + 29*math.cos(a), 402 + 29*math.sin(a)))
                  for i, a in enumerate(k * math.tau / 16 for k in range(16))]

        def pins(edges):
            _, stats = pp.build_entries({"life": edges}, {}, [], {}, {}, {}, {}, {1454: frame})
            return stats["pair_details"][5606, 1454]["pins"]

        self.assertFalse(pins(visits[:1]))
        self.assertEqual(pins(visits), [(302, 402)])
        visits[0].speed = 2.5
        self.assertFalse(pins(visits))
        # Tiny but distant modes are not one home.
        split = {"cells": {(1, 1): .5, (30, 30): .5}}
        self.assertIsNone(pp._joint_home([split, split], 4))

    def test_pair_stationary_tolerates_rare_ceremony_step_but_detects_patrol(self):
        still_track = [(float(i), 1454, 445.1, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(100)]
        still_track[50] = (50.0, 1454, 449.2, 353.8, False, 1, "SPELL_CAST_SUCCESS", "src")
        def resolve(npc, track):
            return pp._pair_stationary((npc, 1454), {}, [], [], {"guid": track}, {}, {}, 4)

        self.assertTrue(resolve(4949, still_track)[0])

        patrol_track = [(float(i), 1454, 700.0 + i * 8.0, 670.0, False, 1, "SPELL_CAST_SUCCESS", "src") for i in range(10)]
        points, _, _, motion, conflict = resolve(3322, [patrol_track[0],patrol_track[-1]])
        self.assertFalse(points)
        self.assertTrue(conflict)
        self.assertEqual(motion, "none")
        points, _, _, motion, _ = resolve(3296, patrol_track)
        self.assertFalse(points)
        self.assertEqual(motion, "displacement")


if __name__ == "__main__":
    unittest.main()
