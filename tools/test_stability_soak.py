"""Production Lua 5.1 Compendium, navigation, and widget lifetime regressions."""
import unittest

from wowsim.client import WoWSim


class Stability(unittest.TestCase):
    def setUp(self):
        sim = self.sim = WoWSim(enable_ui=True)
        sim.boot()
        sim.register_item(8170, "Rugged Leather", quality=1, ilvl=50, vendor_price=500, icon=134256)
        sim.add_bag_item(8170, count=20)
        sim.move_to(1451, .518, .391, zone="Silithus", subzone="Cenarion Hold")
        sim.open_companion("Compendium")
        self.run_lua = sim.lua.execute
        self.run_lua("""
            assert(_VERSION == "Lua 5.1")
            C = HarvestChecklist
            P, U, S, X, R = C.BookPlaces, C.BookUI, C.BookStore, C.BookIndex, C.BookList
            WC.Companion.Open("compendium", P.home())
        """)
        sim.tick(frames=12)
        sim.security.start_draw_tracking()

    def tearDown(self):
        sim = self.sim
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(sim.wc_problems, [])
        self.assertEqual(sim.security.stop_draw_tracking(), [])
        self.assertFalse(sim.security.run_taint_audit().hits)

    def test_nearest_refresh(self):
        self.run_lua("""
            local map, LM = 1451, C.BookListModel
            local function snapshot(items)
                local settled = {}
                for _, row in ipairs(items) do
                    if row.service and row.e then
                        assert(row.right:find("yd"))
                        settled[row.key] = row.name
                    end
                end
                assert(settled["pick:inn"])
                return settled
            end
            local function compare(previous, items)
                local now = snapshot(items)
                for k, name in pairs(previous) do assert(now[k] == name, k) end
            end
            local services = {place=P.list("services", nil, "Services")}
            local home, all = snapshot(U.items), snapshot(LM.of(services).items)
            local function redraw()
                collectgarbage("collect")
                C.BookRedraw()
                compare(home, U.items)
                compare(all, LM.of(services).items)
            end
            redraw()
            -- A second innkeeper needs an asynchronous multi-point solve.
            local inn = C.Book.blank(999999)
            inn.maps[map], inn.windows.binder = 1, true
            inn.points = {[map]={{x=150,y=150},{x=170,y=180}}}
            local entries = X.byMap[map]
            entries[#entries+1] = inn
            local r = LM.nearestAll().inn
            assert(r.finding and r.near.e.npc == 15174 and not r.best)
            redraw()
            for i=1,20 do
                TICK(1/60,true)
                redraw()
                if i==10 then
                    assert(LM.nearestAll().inn.best.e == inn)
                    inn.positionRev = 2
                end
            end
            assert(inn.located[map].rev == 2)
        """)

    def test_compendium(self):
        self.run_lua("""
            local house = WC.Market.Home()
            local db = WowCompanionMarketDB
            db.scans = {{house=house,taken=time(),items={[8170]="20,28000,3;"}}}
            db.history = {[house]={times={time()},items={[8170]=""}}}
            WowCompanionLootDB.session = {at=time(),k=1,g={kill={n=1,c=80,i={[8170]={n=1,q=2}}}}}
            WC.LootData.Changed()
            local giver = assert(S.entry("npc",15176))
            giver.offers[8318] = {[C.BookFormat.me()]="offer"}
            pages = {P.home(), P.list("zone",1451,"Silithus"), P.list("zone",1454,"Orgrimmar"),
                P.list("nearby",nil,"Nearby"), P.list("zones",nil,"Zones"),
                P.list("services",nil,"Services"), P.list("dungeons",nil,"Dungeons"),
                P.list("recipes",nil,"Professions"), P.list("recipes",171,"Alchemy"),
                P.list("todo",nil,"To do"), P.list("recording",nil,"Recording"),
                P.list("haul",nil,"Haul"), P.list("market",nil,"Market"),
                P.list("browse",nil,"Browse"), P.list("session",nil,"Session"), P.spells(),
                P.thing("item:8170"), P.thing("npc:15174"), P.thing("quest:8318"),
                P.thing("recipe:2329"), P.spell(2329)}
            for _,p in ipairs(X.PICKS) do pages[#pages+1] = P.list("pick",p.key,p.name) end
            local map = P.map(C.BookNav:Top())
            map.map = 1451
            pages[#pages+1] = map
            C.journal.tx.restored = true
            -- Expire every slice, including catalogue publication before the next paint.
            local function drain(slot)
                local n = 0
                local fmt = C.BookFormat
                while S.jobs[slot] do
                    local wants, reader, awaited = fmt.wants, S.reader(), S.loading.W.awaited
                    WC.Step(S.jobs[slot],0)
                    assert(fmt.wants == wants and S.reader() == reader, "suspended reader leaked "..slot)
                    assert(S.loading.W.awaited == awaited, "suspended dependencies leaked")
                    n = n+1
                    assert(n < 50000, slot)
                end
                return n
            end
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
            resumes = 0
            function inspect(page)
                local slot = "model:"..tostring(S.loading.W)
                for i=1,300 do
                    resumes = resumes + drain(slot)
                    local q = S.loading.W.spell
                    if q then drain(q.slot) end
                    if S.loading.W.request.result or U.listDirty then C.BookRedraw() end
                    local pending = U.model.pendingModel
                    for _,row in ipairs(U.items) do if row.key == "pending" then pending = true end end
                    if not pending then break end
                    TICK(1/60,true)
                    assert(i<300,"stuck on "..page.id)
                end
                assert(C.BookNav:Top().place.id == page.id, page.id)
                assert(U.page:IsVisible() and not U.model.pendingModel, page.id)
                local function preview(b)
                    if WC.Mouse() then b:GetScript("OnEnter")(b) end
                    R.rowTip(b)
                    if b.stop then
                        local stop = b.stop
                        R.choose(stop)
                        assert(U.sel == stop)
                        b = assert(U.painted[stop])
                        C.BookPreview.draw()
                        if WC.Mouse() then
                            b:GetScript("OnMouseDown")(b,"RightButton")
                            b:GetScript("OnClick")(b,"RightButton")
                        else
                            U.showMore(b,U.padMenu())
                        end
                    end
                    b:GetScript("OnLeave")(b)
                end
                if page.kind == "map" then
                    U.drawShown()
                    U.showMore(U.mini,U.more())
                    assert(U.mini:IsVisible())
                    return 0
                end
                local targets = {}
                for _,b in ipairs(U.rowPool) do
                    if b:IsVisible() and b.entry then targets[#targets+1] = b.entry end
                end
                local function visit(it)
                    for _,b in ipairs(U.rowPool) do
                        if b:IsVisible() and b.entry == it then return preview(b) end
                    end
                    error("lost row "..it.key)
                end
                local top=U.vscroll
                for _,it in ipairs(targets) do R.setScroll(top) visit(it) end
                if page.kind=="home" then
                    R.layAll()
                    for stop,i in ipairs(U.stops) do
                        if U.items[i].tile then
                            R.setScroll(U.slotOf[stop].top)
                            visit(U.items[i])
                        end
                    end
                end
                return #targets
            end
        """)
        sim = self.sim
        for mode in ("controller", "mouse"):
            sim.set_input_mode(mode)
            count = 0
            for page in sim.lua.globals().pages.values():
                self.run_lua('WC.Companion.Open("compendium", ...)', page)
                n = sim.lua.globals().inspect(page)
                count += n
                if not n and page.kind != "map":
                    self.assertEqual(self.run_lua("return U.items[1].key"), "empty", page.id)
                self.assertFalse(sim.lua_errors or sim.wc_problems, page.id)
            self.assertGreater(count, len(sim.lua.globals().pages))
        self.assertGreater(sim.lua.globals().resumes, 0)


if __name__ == "__main__":
    unittest.main()
