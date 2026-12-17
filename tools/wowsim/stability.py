"""Production Lua 5.1 Compendium, navigation, and widget lifetime regressions."""
import unittest

from wowsim.client import WoWSim
from wowsim.forced_yields import guard_models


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
            C, W = HarvestChecklist, WowCompanionCompendium
            P, U, S, X, R = C.BookPlaces, W.BookUI, C.BookStore, C.BookIndex, W.BookList
            WC.Companion.Open("compendium", P.home())
        """)
        sim.tick(frames=12)
        sim.security.start_draw_tracking()

    def tearDown(self):
        sim = self.sim
        audit = sim.security.run_taint_audit()
        self.assertTrue(audit.done)
        self.assertEqual(audit.hits, [])
        self.assertEqual(sim.lua_errors, [])
        self.assertEqual(sim.wc_problems, [])
        self.assertEqual(sim.security.stop_draw_tracking(), [])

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
            local home, all = snapshot(R.items()), snapshot(LM.of(services).items)
            local function redraw()
                W.BookRedraw()
                compare(home, R.items())
                compare(all, LM.of(services).items)
            end
            collectgarbage("collect")
            redraw()
            -- A second innkeeper needs an asynchronous multi-point solve.
            local inn = C.Book.blank(999999)
            inn.maps[map], inn.windows.binder = 1, true
            inn.points = {[map]={{x=150,y=150},{x=170,y=180}}}
            local entries = X.forMap(map)
            entries[#entries+1] = inn
            local r = LM.nearestAll().inn
            assert(r.finding and r.near.e.npc == 15174 and not r.best)
            collectgarbage("collect")
            redraw()
            for i=1,20 do
                TICK(1/60,true)
                redraw()
                if i==10 then
                    assert(LM.nearestAll().inn.best.e == inn)
                    inn.positionRev = 2
                    collectgarbage("collect")
                end
            end
            assert(S.answers["claim:npc:999999:" .. map].rev == 2)
        """)

    def test_compendium(self):
        self.cancelled_layers()
        guard_models(self.sim)
        self.sim.register_item(17020, "Arcane Powder", class_id=5)
        self.sim.register_item(117, "Tough Jerky", class_id=0, subclass_id=5)
        self.run_lua("""
            local legend = WC.Style.Legend(U.page,0,0)
            local held = {{"PAD1","Hold to open",true}}
            assert(legend:Set(held,1)==0)
            assert(legend:Set(held,300)>0)
            assert(legend:Set({},300)==0)
            local house = WC.Market.Home()
            local db = WowCompanionMarketDB
            db.scans = {{house=house,taken=time(),items={[8170]="20,28000,3;"}}}
            db.history = {[house]={times={time()},items={[8170]=""}}}
            WowCompanionLootDB.session = {at=time(),k=1,g={kill={n=1,c=80,i={[8170]={n=1,q=2}}}}}
            WC.LootData.Changed()
            C.journal.fold({kind="vendor",npc=15174,rows={{item=17020},{item=117}}},time())
            C.journal.fold({kind="trainer",npc=3407,type=C.BookFormat.TRAINER.pet,filtered=false,rows={}},time())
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
            local map = P.map(W.BookNav:Top())
            map.map = 1451
            pages[#pages+1] = map
            C.journal.tx.restored = true
            -- Expire every slice, including catalogue publication before the next paint.
            local function drain(slot)
                local n = 0
                local fmt = C.BookFormat
                while S.jobs[slot] do
                    local readerObj = W.BookReader()
                    local wants, reader, awaited = fmt.wants, S.reader(), readerObj.awaited
                    WC.Step(S.jobs[slot],0)
                    assert(fmt.wants == wants and S.reader() == reader, "suspended reader leaked "..slot)
                    assert(readerObj.awaited == awaited, "suspended dependencies leaked")
                    n = n+1
                    assert(n < 50000, slot)
                end
                return n
            end
            resumes = 0
            function inspect(page)
                local readerObj = W.BookReader()
                local slot = "model:"..tostring(readerObj)
                for i=1,600 do
                    resumes = resumes + drain(slot)
                    local q = readerObj.spell
                    if q then drain(q.slot) end
                    if readerObj.request.result or U.listDirty then W.BookRedraw() end
                    local pending = U.model.pendingModel
                    for _,row in ipairs(R.items()) do if row.key == "pending" then pending = true end end
                    if not pending then break end
                    TICK(1/60,true)
                    assert(i<600,"stuck on "..page.id)
                end
                assert(W.BookNav:Top().place.id == page.id, page.id)
                assert(U.page:IsVisible() and not U.model.pendingModel, page.id)
                local function preview(b)
                    b:GetScript("OnEnter")(b)
                    R.rowTip(b)
                    if b.stop then
                        local stop = b.stop
                        R.choose(stop)
                        assert(R.selected() == stop)
                        b = assert(R.painted()[stop])
                        W.BookPreview.draw()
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
                    U.showMore(W.BookMap.frame(),U.more())
                    assert(W.BookMap.frame():IsVisible())
                    return 0
                end
                local targets = {}
                for _,b in ipairs(R.pool()) do
                    if b:IsVisible() and b.entry then targets[#targets+1] = b.entry end
                end
                local function visit(it)
                    for _,b in ipairs(R.pool()) do
                        if b:IsVisible() and b.entry == it then return preview(b) end
                    end
                    error("lost row "..it.key)
                end
                local top=R.scroll()
                for _,it in ipairs(targets) do R.setScroll(top) visit(it) end
                if page.kind=="home" then
                    R.layAll()
                    local items, slotOf = R.items(), R.slotOf()
                    for stop,i in ipairs(R.stops()) do
                        if items[i].tile then
                            R.setScroll(slotOf[stop].top)
                            visit(items[i])
                        end
                    end
                end
                return #targets
            end
        """)
        sim = self.sim
        for mode in ("controller", "mouse"):
            sim.set_input_mode(mode)
            self.assertEqual(self.run_lua("return WC.Mouse()"), mode == "mouse")
            count = 0
            for page in sim.lua.globals().pages.values():
                self.run_lua('WC.Companion.Open("compendium", ...)', page)
                n = sim.lua.globals().inspect(page)
                count += n
                if page.kind != "map":
                    self.assertGreater(n, 0, page.id)
                self.assertFalse(sim.lua_errors or sim.wc_problems, page.id)
            self.assertGreater(count, len(sim.lua.globals().pages))
        self.assertGreater(sim.lua.globals().resumes, 0)

    def test_navigation_and_live_panel(self):
        sim = self.sim
        self.widget_failure()
        self.run_lua("""
            local P = WC.Panel
            layouts = 0
            P.RegisterWidget("position", {
                live=true, create=function(frame) return frame:CreateFontString(nil,"OVERLAY") end,
                layout=function(label)
                    layouts = layouts+1
                    label:SetText(("%.2f, %.2f"):format(UnitPosition("player")))
                    return 20
                end
            })
            PANEL_REV = (PANEL_REV or 0) + 1
            WC.Link.Dispatch({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Walking",sections={{id="here",kind="widget",name="position"},
                {kind="list",entries={{to="item:8170"},{to="npc:15174"}}}}}}, "Mail.state", "panel")
            local panel = WC.Kept("Panels/Panel")
            assert(panel.ui.panel:IsVisible() and panel.built.hasLive)
            Minimap:SetSize(160,160)
            C_Minimap.GetViewRadius = function() return 140 end
            local route = WCPins.Route
            local calls = 0
            WCPins.Route = function(...) calls=calls+1 return route(...) end
            local north, west, z, speed
            function UnitPosition() return north, west, z, 1 end
            function GetUnitSpeed() return speed, 7, 0, 4.72 end
            Harvest.Height = function(cb) cb(z,.1) return true end
            local k = WC.Kept("Route")
            function walk(map,x,y,h,gx,gy,gh)
                north,west,z,speed = x,y,h,0
                local goal = {world={c=1,x=gx,y=gy},z=gh}
                assert(WC.Use("nav").aim(map,50,50,"Walk",goal) == "accepted")
                local pool = k.miniPool
                for i=1,200 do
                    TICK(1/60,true)
                    local a,mode,angle = WC.Arrow.Display()
                    if mode=="route" and angle and pool.shownSegs>0 then break end
                    assert(i<200, mode)
                end
                local function check()
                    local a,mode,angle = WC.Arrow.Display()
                    assert(mode=="route" and angle and a.height==(speed==0 and "measured" or "continuous"), mode.." "..tostring(a.height))
                    assert(not WCPins.routeError and not WCPins.routeMapError, WCPins.routeError)
                    assert(k.route.lines and pool.shownSegs>0)
                    return a.way.path
                end
                for i=1,120 do TICK(1/60,true) check() end
                local frames, segments, marks, ticks = #FRAMES, #pool.segs, #pool.marks, layouts
                calls = 0
                for i=1,600 do
                    TICK(1/60,true)
                    check()
                    assert(calls==0, "republished idle route at "..i)
                    assert(#FRAMES==frames and #pool.segs==segments and #pool.marks==marks, i)
                end
                assert(layouts>ticks)
                local path = check()
                local dx,dy = path[2].x-x, path[2].y-y
                local length = math.sqrt(dx*dx+dy*dy)
                assert(length>0)
                speed = math.min(7,length*30/200)
                for i=1,200 do
                    north,west = x+dx/length*speed*i/60, y+dy/length*speed*i/60
                    TICK(1/60,true)
                    check()
                end
            end
        """)
        for name, map_id, start, goal in [
            ("Silithus", 1451, (-6863.2, 725, 45.66211), (-6858.8, 755.1, None)),
            ("Orgrimmar", 1454, (1663, -4400.1, 19.4), (1552.7, -4414.2, 9)),
        ]:
            sim.move_to(map_id, .518, .391, zone=name)
            sim.lua.globals().walk(map_id, *start, *goal)

        self.retired_pins()

    def retired_pins(self):
        self.run_lua("""
            Minimap:SetSize(160,160)
            C_Minimap.GetViewRadius = function() return 140 end
            function WorldMapFrame:GetCanvas() return self.ScrollContainer end
            function WorldMapFrame:GetMapID() return 1454 end
            local k = WC.Kept("Pins")
            k.mapEvents:GetScript("OnEvent")(k.mapEvents,"ADDON_LOADED","Blizzard_WorldMap")
            WorldMapFrame:Show()
            local function draw()
                k.draw()
                k.mapLayer:GetScript("OnUpdate")(k.mapLayer,.1)
                assert(not WCPins.lastError and not WCPins.mapError)
            end
            local pin = {world={x=1600,y=-4400,c=1}}
            WCPins.Set({pin,pin,pin})
            draw()
            local hides = 0
            for _,pool in ipairs({k.miniPool,k.mapPool}) do
                local dot = pool[3].dot
                assert(dot:IsShown())
                local hide = dot.Hide
                dot.Hide = function(...) hides=hides+1 return hide(...) end
            end
            WCPins.Set({pin})
            draw()
            assert(hides == 2)
            draw()
            assert(hides == 2, "retired pins hidden again")
            local position = UnitPosition
            function UnitPosition() error("hidden") end
            draw()
            assert(not k.miniPool[1].dot:IsShown())
            UnitPosition = position
            draw()
            assert(k.miniPool[1].dot:IsShown())
            local reported, handler = {}, geterrorhandler
            function geterrorhandler() return function(err) table.insert(reported,err) end end
            local bad = {world=pin.world,color=42}
            WCPins.Set({pin,bad})
            k.draw()
            k.draw()
            assert(#reported==1 and reported[1]:find("lastError"))
            assert(not k.miniPool[1].dot:IsShown() and not k.miniPool[2].dot:IsShown())
            geterrorhandler = handler
            WCPins.Clear()
            draw()
            for _,pool in ipairs({k.miniPool,k.mapPool}) do
                for _,p in ipairs(pool) do assert(not p.dot:IsShown()) end
            end
        """)

    def cancelled_layers(self):
        self.run_lua("""
            local mv = WC.MapView(UIParent)
            local function begin(n)
                local fill = {}
                for i=1,n do fill[i]={i,i+1,1,1,2,2} end
                local area = {mw=100,mh=100,fill=fill,outline={{1,1,2,1,2,2,1,2}}}
                assert(mv:Draw({map=1451,areas={area}},240,160))
                assert(mv.layCo)
            end
            local function finish()
                local steps = 0
                while not mv:StepLay(0) do
                    steps=steps+1
                    assert(steps<100)
                end
                return steps
            end
            begin(32)
            for i=1,20 do assert(not mv:StepLay(0)) end
            begin(2)
            for i=1,10 do assert(not mv:StepLay(0)) end
            begin(1)
            finish()
            assert(#mv.front.fills==20 and mv.front.fills[1]:IsShown())
            for i=2,20 do assert(not mv.front.fills[i]:IsShown()) end
            begin(1)
            assert(finish()==5)
            begin(1)
            assert(finish()==5, "retired regions consumed more slices")
        """)

    def widget_failure(self):
        self.sim.open_companion("Chat")
        self.run_lua("""
            local P, attempts = WC.Panel, 0
            local k = WC.Kept("Panels/Panel")
            P.RegisterWidget("fault", {
                live=true,
                create=function() attempts=attempts+1 error("broken constructor") end,
                layout=function() error("not constructed") end,
            })
            PANEL_REV = (PANEL_REV or 0) + 1
            WC.Link.Dispatch({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Test",sections={{kind="widget",name="fault",id="w"}}}}, "Mail.state", "panel")
            assert(k.ui.widgetHosts.w.fallbackLines)
            local frames = #FRAMES
            for i=1,10 do TICK(.5,true) end
            assert(attempts==1 and #FRAMES==frames, attempts)
            local layouts = 0
            P.RegisterWidget("fault", {
                create=function(h) return h end,
                layout=function() layouts=layouts+1 return 3000 end,
            })
            assert(k.ui.widgetHosts.w.inner:IsVisible())
            assert(layouts==1,"overflow repeated layout "..layouts)
        """)
