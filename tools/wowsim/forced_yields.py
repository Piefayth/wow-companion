"""Exercise cooperative work at every budget check in the real Lua 5.1 VM."""
import unittest
import zlib

from wowsim.client import WoWSim
from wowsim.compendium import inputs


# Expire only the budget predicates. A scheduler's outer admission test and
# retry loops waiting for more budget must still be able to make progress.
GUARDS = {
    "Harvest_Checklist/BookStore.lua": (
        "spent() then coroutine.yield()",
        "debugprofilestop() >= stop then coroutine.yield()",
        "Store.sliceEnd < math.huge then coroutine.yield",
    ),
    "Harvest_Checklist/Checklist.lua": (
        "spent() then coroutine.yield()",
        "left() <= 0 then resumeNextFrame()",
        "debugprofilestop() >= stop then stop = coroutine.yield(false)",
    ),
    "Harvest_Checklist/BookSpellModel.lua": ("Store.spent()",),
    "WowCompanion_Travel/Walk.lua": ("not task.more()", "not running.more() then coroutine.yield()"),
    "WowCompanion_Nav/Arrow.lua": ("not more()",),
    "WowCompanion_Errands/Route.lua": ("not more()",),
    "WowCompanion_Counter/AuctionBuying.lua": ("debugprofilestop() > deadline then",),
    "WowCompanion_Market/Market.lua": ("debugprofilestop() >= stop then stop = coroutine.yield()",),
    "WowCompanion/MapView.lua": ("debugprofilestop() >= mv.layStop",),
}


def guard_models(sim):
    sim.lua.execute("""
        local C = HarvestChecklist
        local S = C.BookStore
        local active = setmetatable({}, {__mode="k"})
        local slice, read = C.Checkpoint.Slice, S.read
        C.Checkpoint.Slice = function(pause)
            active[coroutine.running()] = pause
            slice(pause)
        end
        S.read = function(...)
            assert(not active[coroutine.running()], "protected model read")
            return read(...)
        end
        local call = WC.Perf.Call
        WC.Perf.Call = function(label,...)
            assert(not active[coroutine.running()], "protected call in model: "..label)
            return call(label,...)
        end
    """)


def forced_source(path, key, sites):
    """Expire the declared budgets without moving any source lines."""
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    for guard in GUARDS[key]:
        matches = [i for i, line in enumerate(lines) if guard in line]
        assert matches, (key, guard)
        for i in matches:
            site = f"{key}:{i+1}"
            sites.add(site)
            predicate = guard.partition(" then")[0]
            lines[i] = lines[i].replace(predicate, f'expire("{site}")', 1)
    return "".join(lines)


class YieldSim(WoWSim):
    def _spawn_vm(self):
        plan = super()._spawn_vm()
        self.sites = set()
        self.lua.execute("""
            assert(_VERSION=="Lua 5.1")
            local protected, extended, resume = pcall, xpcall, coroutine.resume
            hits, violations = {}, {}
            function expire(site)
                if coroutine.running() then hits[site] = true return true end
            end
            local function observe(co, ok, ...)
                if not ok and tostring((...)):find("yield across",1,true) then
                    violations[#violations+1] = co and debug.traceback(co, tostring((...))) or debug.traceback(tostring((...)))
                end
                return ok,...
            end
            pcall = function(...) return observe(nil, protected(...)) end
            xpcall = function(fn, handler)
                return extended(fn, function(err) observe(nil, false, err) return handler(err) end)
            end
            coroutine.resume = function(co, ...) return observe(co, resume(co, ...)) end
        """)
        return plan

    def _execute_lua_file(self, path, addon_name, addon_ns):
        key = path.relative_to(self.addon_root).as_posix()
        if key not in GUARDS:
            return super()._execute_lua_file(path, addon_name, addon_ns)
        self.lua.execute(forced_source(path, key, self.sites), addon_name, addon_ns, name="@" + key)


class ForcedYields(unittest.TestCase):
    def test_detector(self):
        sim = YieldSim()
        sim.boot()
        sim.lua.execute("""
            local function pause() coroutine.yield() end
            local function trap(fn)
                local before = #violations
                coroutine.resume(coroutine.create(fn))
                assert(#violations>before, "illegal yield went unobserved")
            end
            trap(function() for _ in pause do end end)
            trap(function() pcall(pause) end)
            trap(function() xpcall(pause,function() return "masked" end) end)
            trap(function() table.sort({2,1},pause) end)
            trap(function() string.gsub("a","a",pause) end)
            trap(function() local x = setmetatable({}, {__index=pause}).key end)
            trap(function() setmetatable({}, {__newindex=pause}).key = 1 end)
            trap(WC.Perf.Wrap("invalid",pause))
        """)

    def test_jobs(self):
        chunk, = inputs(71346, plant=True)
        sv = 'HarvestDB={install="A",seq=1,chunks={[1]=[=[' + chunk + ']=]}}'
        sim = YieldSim(enable_ui=True, saved_vars={"Harvest": sv})
        sim.boot()
        self.assertEqual(sim.lua_errors, [])
        guard_models(sim)
        lua = sim.lua
        run = lua.execute
        run("""
            C = HarvestChecklist
            S = C.BookStore
            function untilDone(done)
                for n=1,10000 do
                    if done() then return n end
                    TICK(1/60,true)
                    assert(not SIM_LUA_ERRORS[1],SIM_LUA_ERRORS[1])
                    assert(not SIM_PROBLEMS[1],SIM_PROBLEMS[1])
                end
                error("work never finished")
            end
            untilDone(function() return C.Ready() and HarvestChecklistDB.checkpoint and S.mapsReady() end)
        """)
        sim.register_item(8170, "Rugged Leather", vendor_price=500)
        sim.register_item(14047, "Runecloth", vendor_price=400)
        lua.globals().compress = lambda s: zlib.compress(s.encode())

        run(r"""
            local I = WC.Inflate
            local raw = ("Rugged Leather, Runecloth\n"):rep(32)
            local task = I.Start(compress(raw),#raw)
            local clock, t = debugprofilestop, 0
            function debugprofilestop() t=t+1 return t end
            local status, body = I.Step(task,1)
            assert(status=="pending")
            while status=="pending" do
                status, body = I.Step(task,t+2)
                assert(t<100000)
            end
            debugprofilestop = clock
            assert(status=="done" and body==raw,body)
            local h, M, X = WC.Market.Home(), WC.Market, WC.AuctionBuying
            local e, data = C_EncodingUtil, "8170\t20\t1400\n14047\t5\t400\n"
            local bytes = e.EncodeBase64(e.CompressString(data, Enum.CompressionMethod.Zlib))
            local co = coroutine.create(M.CatalogueBlock)
            local ok, rows = coroutine.resume(co,h,bytes,0)
            assert(ok and not rows)
            ok,rows = coroutine.resume(co,0)
            assert(ok and not rows)
            ok,rows = coroutine.resume(co,0)
            assert(ok and rows[1].id==8170 and rows[2].low==400)
            WowCompanionMarketDB.scans = {{house=h,taken=time(),items={[8170]="20,28000,3;",[14047]="5,2000,3;"}}}
            local doors = X.front.items()
            untilDone(function() return not X.Building() end)
            X.cat.items[8170].perDay = 1
            local sold
            for _,d in ipairs(doors) do if d.key=="sold" then sold=d.dest.place end end
            local prepare, calls = WC.Row.Prepare, 0
            WC.Row.Prepare = function(rows,stop)
                calls=calls+1
                return prepare(rows,calls==1 and 0 or stop)
            end
            assert(#sold.items()==0)
            untilDone(function() return #sold.items()>0 end)
            assert(sold.items()[1].id==8170 and calls>=2)
            WC.Row.Prepare = prepare
        """)
        sim.move_to(1451, .518, .391, zone="Silithus")
        run("""
            -- Prewarm path under forced yields: zone change + Services/zone warmer + park/resume.
            S.wake()
            untilDone(function() return S.warmedMap == 1451 and S.during and S.during.warmed end)
            local M = WowCompanionCompendium.BookMap
            if M and M.pinWarm and M.pinWarm.specs then
                untilDone(function() return M.pinWarm.idx > #M.pinWarm.specs end)
            end
        """)
        run("""
            function UnitPosition() return -6863.2,725,45.66211,1 end
            function GetUnitSpeed() return 0,7,0,4.72 end
            Harvest.Height = function(cb) cb(45.66211,.1) return true end
            local nav = WC.Use("nav")
            local goal = {world={c=1,x=-6858.8,y=755.1}}
            assert(nav.aim(1451,52,39,"Inn",goal)=="accepted")
            untilDone(function()
                local a,mode,angle=WC.Arrow.Display()
                return mode=="route" and angle
            end)
            nav.release()
            local E = WC.Errands
            for i=1,2 do
                local id = assert(E.Add{text="Stop "..i,plan="Tour",step=i,everyone=true,
                    place={map=1451,x=52,y=39},done={have={item=8170,count=100}}})
                E.Get(id).place.world = {c=1,x=-6858.8,y=755.1-i}
                E.Resolve(E.Get(id))
            end
            assert(E.Route("Tour",true))
            untilDone(function() return E.RouteRecord("Tour") end)
        """)
        run("""
            local mv = WC.MapView(UIParent)
            local a = {mw=100,mh=100,fill={{1,1,2,2,3,3}},outline={{1,1,2,1,2,2,1,2}}}
            assert(mv:Draw({map=1451,areas={a}},240,160))
            untilDone(function() return mv:StepLay(math.huge) end)
            local prev = C.LoadLog.pendingClaimZones
            local info = C.Game.MapInfo
            C.Game.MapInfo = function() end
            S.projectMap(-101,{})
            C.Game.MapInfo = info
            assert(C.LoadLog.pendingClaimZones == prev+1)
            C.BookFormat.wideMap[-101] = false
            S.retryZones()
            untilDone(function() return C.LoadLog.pendingClaimZones==prev end)
            -- Store.read inside a coroutine must not wrap in pcall (Lua 5.1 C-call boundary).
            local readCo = coroutine.create(function()
                return S.read(WowCompanionCompendium.BookReader(), function()
                    coroutine.yield("ok")
                    return 42
                end)
            end)
            local rok, rv = coroutine.resume(readCo)
            assert(rok and rv == "ok", tostring(rv))
            rok, rv = coroutine.resume(readCo)
            assert(rok and rv == 42, tostring(rv))
            C.journal.tx.restored = true
            local me = C.BookFormat.me()
            S.book.taxis = S.book.taxis or {}
            S.book.travel = S.book.travel or {}
            S.book.recipes = S.book.recipes or {}
            S.book.crafts = S.book.crafts or {}
            S.book.taxis[1451] = { [me] = { t = 100, rows = { { node = 1, x = 500, y = 500, known = true } } } }
            S.book.travel[me] = { count = 1 }
            S.book.travel[me .. ":0"] = { { kind = "flight", from = { map = 1451, x = 500, y = 500 }, to = { map = 1454, x = 400, y = 400 } } }
            S.book.recipes[me] = { [2329] = true }
            S.book.crafts[2329] = { [me] = { n = 1, line = 171, lo = 1, hi = 5, places = {} } }
            CompendiumProfessions.Recipes[2329] = CompendiumProfessions.Recipes[2329] or { "Elixir of Lion's Strength", { 8170, 1 }, { 8170, 1 } }
            local P = C.BookPlaces
            local FX = C.BookIndex
            -- Cold posting lookups inside a paced coroutine must never cross a metamethod boundary.
            FX.resetPostings()
            assert(not FX.cachedPosting("byMap")
                and not FX.cachedPosting("byQuest") and not FX.cachedPosting("services"))
            local coldCo = coroutine.create(function()
                C.Checkpoint.Slice(S.pace)
                local m = FX.forMap(1451)
                local it = S.observations(8170)
                local q = FX.forQuest(1)
                local sv = FX.forService("vendor")
                C.Checkpoint.Slice(nil)
                return m, it, q, sv
            end)
            local coldYields = 0
            while true do
                S.setSliceEnd(0)
                local ok, r1 = coroutine.resume(coldCo)
                assert(ok, tostring(r1))
                if coroutine.status(coldCo) == "dead" then
                    assert(r1 and #r1 > 0, "expected Silithus posting entries")
                    break
                end
                coldYields = coldYields + 1
                assert(coldYields < 10000, "cold posting coroutine never finished")
            end
            assert(coldYields > 0, "expected forced yields inside cold FX.for* lookups")
            local W = WowCompanionCompendium
            local w = S.mount(nil, W.BookList.stage)
            for _, place in ipairs({
                P.home(),
                P.list("zone", 1451, "Silithus"),
                P.list("zone", 1454, "Orgrimmar"),
                P.list("zone", "none", "Unplaced"),
                P.list("recipes", nil, "Professions"),
                P.thing("item:8170"),
                P.thing("recipe:2329"),
                P.spells(),
            }) do
                FX.resetPostings()
                collectgarbage("collect")
                C.BookListModel.prepare({place=place, filter="all"}, nil, w)
                untilDone(function()
                    local model = S.jobs["model:"..tostring(w)]
                    if model then WC.Step(model, math.huge) end
                    if w.spell and S.jobs[w.spell.slot] then WC.Step(S.jobs[w.spell.slot], math.huge) end
                    return not model and (not w.spell or not S.jobs[w.spell.slot])
                end)
            end
            -- Cold-cache Home -> Silithus through the real BookTab UI.
            WC.Window.Show()
            WC.Pages.ShowTab("Compendium")
            local UI = W.BookUI
            FX.resetPostings()
            collectgarbage("collect")
            UI.push(P.list("zone", 1451, "Silithus"))
            untilDone(function()
                return not S.pending("model:"..tostring(UI.reader)) and UI.model and not UI.model.pendingModel
            end)
            assert(not UI.model.failed, tostring(UI.model.failed))
            assert(#W.BookList.items() > 0, "expected Silithus rows")
            UI.pop()
            local query = {}
            C.BookIndex.search("leather",query)
            for i=1,10000 do if S.searchWork(query)==true then break end end
            assert(query.query=="leather",tostring(query.query))
            local j = C.journal
            C.Sources.HasGround = function() return true end
            C.Sources.Reach = function()
                local pending = true
                return {got={},Step=function()
                    if pending then pending=false return false end
                    return true
                end}
            end
            C.Sources.Ground = function() return nil end
            C.Walk(1454)
            untilDone(function() return j.readTiles(math.huge) end)
            j.changes[1] = {full=true}
            untilDone(function() return j.readTiles(math.huge) end)
        """)
        self.assertEqual(set(lua.globals().hits), sim.sites)
        self.assertEqual({site.split(":")[0] for site in sim.sites}, set(GUARDS))
        self.assertEqual(list(lua.globals().violations.values()), [])
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(sim.wc_problems, [])

        # Verify that if a model job fails while "Reading records" is visibly shown, the error
        # is reported once (no retry loop) and the top-right wait bar clears cleanly.
        run("""
            local UI, P, FX = WowCompanionCompendium.BookUI, C.BookPlaces, C.BookIndex
            local origOf = C.BookListModel.of
            local boomCalls = 0
            C.BookListModel.of = function(...)
                for _ = 1, 5 do coroutine.yield("frame") end
                boomCalls = boomCalls + 1
                error("injected model failure")
            end
            FX.resetPostings()
            UI.push(P.list("zone", 1451, "Silithus"))
            assert(UI.reader.state() == "Reading records", tostring(UI.reader.state()))
            local sawWaitBar = false
            for _ = 1, 200 do
                TICK(0.1, true)
                if UI.wait:Shown() then sawWaitBar = true end
                if UI.model and UI.model.failed then break end
            end
            assert(sawWaitBar, "expected Reading records wait bar to become visible before failure")
            assert(UI.model and UI.model.failed, "expected model failure fallback")
            for _ = 1, 10 do TICK(0.05, true) end
            C.BookListModel.of = origOf
            assert(boomCalls == 1, "expected single failure with no retry loop, got " .. boomCalls)
            assert(not UI.reader.state(), "expected cleared loader state, got " .. tostring(UI.reader.state()))
            assert(not UI.waiting, "expected UI.waiting false after failure")
            assert(not UI.wait:Active(), "expected UI.wait inactive after failure")
            assert(not UI.wait:Shown(), "expected UI.wait hidden after failure")
        """)
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(len(sim.wc_problems), 1, sim.wc_problems)
        self.assertIn("Compendium calculation failed", sim.wc_problems[0])
        self.assertIn("injected model failure", sim.wc_problems[0])
        # The failure names where the job's own stack stood: an error the VM raises itself (a yield
        # across a C call, 2026-12-14) names no line, and the runner's stack is not the job's.
        self.assertIn("Harvest_Checklist/", sim.wc_problems[0].split("injected model failure", 1)[1])

        # A job whose transaction is withdrawn under it (WC.WITHDRAWN, a rejected checkpoint block)
        # is cancelled, never a failure, and the page asks again.
        run("""
            local UI, P, FX = WowCompanionCompendium.BookUI, C.BookPlaces, C.BookIndex
            local origOf = C.BookListModel.of
            local withdrawn = 0
            C.BookListModel.of = function(...)
                coroutine.yield("frame")
                withdrawn = withdrawn + 1
                C.BookListModel.of = origOf
                error(WC.WITHDRAWN, 0)
            end
            FX.resetPostings()
            UI.pop()
            UI.push(P.list("zone", 1451, "Silithus"))
            local function settled()
                return withdrawn == 1 and not S.pending("model:"..tostring(UI.reader)) and UI.model and not UI.model.pendingModel
            end
            for _ = 1, 2000 do
                if settled() then break end
                TICK(1/60, true)
            end
            assert(settled(), "the withdrawn job was never asked again")
            assert(not UI.model.failed, tostring(UI.model.failed))
            assert(#WowCompanionCompendium.BookList.items() > 0, "expected Silithus rows after the withdrawn job")
        """)
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(len(sim.wc_problems), 1, sim.wc_problems)


if __name__ == "__main__":
    unittest.main()
