"""Offline tests for tools/places_pack.py (schema 4), addon/Harvest_Checklist/Fused.lua,
Places.lua live evidence, BookMap unified density hooks and Provide.lua.

Run with:
    python -I tools/guard.py tools/test_places_pack.py
"""
from contextlib import ExitStack
import math
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import compendium
import luagame
import game
import places_fusion as pf
import pack_publish
import places_pack as pp
import places_truth as pt

ROOT = Path(__file__).resolve().parents[1]


def setUpModule():
    settings = patch.object(game, "addons", return_value=None)
    settings.start()
    unittest.addModuleCleanup(settings.stop)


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


def prefix(lua, install, seq):
    data = dict(install=install, generation="Gen", seq=seq, root=77, sha256="a"*64)
    lua.globals().manifest = lua.table_from(dict(install=install, generation="Gen", cut=seq, roots={seq:77}), recursive=True)
    lua.execute("Harvest={Chunks=function() return manifest.cut,nil,manifest.install,manifest end}")
    return data


from wowsim.compendium import spatial_fixture, bookmap


def _load_fused_lua():
    lua = luagame.runtime()
    spatial_fixture(lua)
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
            with pack_publish.writer(out.with_name(".places.pack-lock")), self.assertRaises(OSError):
                pp.write_pack(out, {}, {}, 4, "busy", {})
            latest = pp.write_pack(out, {}, {}, 4, "last", {})
            self.assertEqual(list(out.glob("*.lua")), latest)
            self.assertIn(latest[0].name, toc.read_text())

    def test_closed_prefix(self):
        head = "0 session start=login install=000123 time=1000 schema=29"
        chunk = head + "\n0 count"
        pp.extract_harvest(compendium.archive([(1, chunk), (2, chunk)]), {})
        for bad in ([(1, head)], [(1, chunk), (3, chunk)], [(1, chunk), (2, chunk.replace("000123", "B"))],
                    [(1, chunk + "\n1 count")], [(1, head + "\n" + chunk)], [(0, chunk)]):
            with self.assertRaises(ValueError):
                pp.extract_harvest(compendium.archive(bad), {})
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
        stack = ExitStack()
        self.addCleanup(stack.close)
        read = stack.enter_context(compendium.offline())
        seq = 0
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
                    seq += 1
                    lives, *_ = pp.extract_harvest([(seq, read(chunk, seq))], maps)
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
        records = compendium.archive([(1, chunk+"\n1 count")])
        lives, _, _, path, _, _ = pp.extract_harvest(records, {7: SimpleNamespace(width=1000, height=1000)})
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
        with self.assertRaises(ValueError):
            pp.build_entries({}, {}, [], {}, {}, {}, {}, {}, step=4.5)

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

    def test_orgrimmar_old_and_rebuilt_pack(self):
        # Replay the audit's position inputs with the bundled windows. Rebuild from
        # deliberately competing calm log solves so source precedence is observable.
        old = {6929: "501.2,669.5;527.6,685.6;540,681.3;540.6,690.7;541.1,684.4",
               3310: "451,638.6", 3313: "", 2857: "", 5606: ""}
        tracks = {f"Creature-0-1-1-1-{npc}-0001":
                  [(t, 1454, 110., 210., False, 1, "SPELL_CAST_SUCCESS", "src") for t in (1., 2.)]
                  for npc in old}
        rebuilt, _ = pp.build_entries({}, {}, [], {}, {}, tracks, {}, {1454: pt.Frame(1, 1000., 1000., 1000., 1000.)})
        lua = bookmap()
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
        C.BookLayers.placeLayers(sub,layers,"map",true)
        assert(#layers.marks==1 and not layers.heatKey and not layers.drawn,id)
        local panel=PROVIDED.compendium.map("npc",id,map)
        assert(panel.place and #panel.marks==1 and #panel.areas==0,id)
        local spawn=PROVIDED.itemSource.npc(id).spawns[1]
        local info=PROVIDED.compendium.thing("npc",id)
        local row=C.BookPlaces.thingRow(e,map,true,100,100)
        assert(math.abs(spawn.yards-row.dist)<1e-6 and info.away==spawn.yards,id)
        aim=nil
        WowCompanionCompendium.BookGuide.start(sub)
        for _,pt in ipairs({spawn,panel.place,panel.marks[1],info.spots[1],assert(aim)}) do
            assert(math.abs(pt.x*10-x)<1e-6 and math.abs(pt.y*10-y)<1e-6,id)
        end
    end
end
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
