"""Shipped posting parity, demand, evidence and per-block budgets in real Lua 5.1."""
from hashlib import sha256
from time import perf_counter

from data.compendium_index import ADDON, regenerate
from harness_compendium import setup


def shipped():
    lua, _ = setup(17, chunks=[], packs=True)
    for source in ("EGLink", "DropTables", "Baseline"):
        folder = ADDON / ("Compendium_" + source)
        name = "Compendium" + source
        body = regenerate(folder, name)
        filename = "Data_Index_" + sha256(body).hexdigest()[:16] + ".lua"
        files = (folder / (folder.name + ".toc")).read_text().splitlines()
        assert [f for f in files if f.startswith("Data_Index")] == [filename]
        assert (folder / filename).read_text(encoding="utf8") == body.decode()
        if source == "Baseline":
            for f in files:
                if f.endswith(".lua"):
                    lua.execute((folder / f).read_bytes())
        constants = lua.execute("""
            local seen,n={},0
            local function count(t)
                for k,v in pairs(t) do
                    if not seen[k] then seen[k],n=true,n+1 end
                    if type(v)=="table" then count(v)
                    elseif not seen[v] then seen[v],n=true,n+1 end
                end
            end
            count(...)
            return n
        """, lua.globals()[name].index)
        print(source, len(body), "bytes,", constants, "constant upper bound")
        assert len(body) < 32_000_000 and constants < 131072
    idle = lua.execute("""
        local c=HarvestChecklist
        local s,x=c.BookStore,c.BookIndex
        local function heap() collectgarbage();collectgarbage();return collectgarbage("count") end
        c.Game.MapInfo=function(id) return {mapID=id,mapType=3,name="Zone "..id} end
        local before=heap()
        c.Read()
        for i=1,500 do TICK(.05,true); if s.mapsReady() and x.built then break end end
        local delta=heap()-before
        assert(s.mapsReady() and x.built and not x.namesDone and s.solves==0)
        assert(not next(s.catalogue.npcs) and not next(s.catalogue.objects))
        assert(not next(x.byMap) and not next(x.services) and not next(s.places))
        local function demand()
            local a=x.byMap[1429]
            assert(a[s.entry("npc",255)])
            assert(not rawget(x.byMap,1453))
        end
        demand()
        heap()
        assert(not rawget(x.byMap,1429) and not s.catalogue.npcs[255])
        demand()
        x.search("Gerard Tiller")
        s.sliceEnd=math.huge
        assert(s.searchWork() and x.hits["npc:255"])
        c.Game.QuestTitle=function() end
        local name=PROVIDED.compendium.questName(7848)
        assert(name:find(c.Claims.REFERENCE,1,true),name)
        c.Game.QuestTitle=function() return "Client title" end
        assert(PROVIDED.compendium.questName(7848)=="Client title")
        -- Regression: title-only riding trainers whose coords live in Baseline (e.g. Kar Stormsinger 3690 in Mulgore 1412)
        -- must appear in Riding Trainers with their Mulgore reference location intact.
        local ridingById = {}
        for _, e in ipairs(x.serviceList("riding")) do
            if e.npc then ridingById[e.npc] = e end
        end
        for _, id in ipairs({3690, 4732, 4753, 4773, 7953, 265756}) do
            assert(ridingById[id], "missing riding trainer npc:" .. id)
        end
        local ridingPage = c.BookListModel.of({ place = c.BookPlaces.list("pick", "riding", "Riding trainer") })
        local karRow
        for _, row in ipairs(ridingPage.items) do
            if row.e and row.e.npc == 3690 then karRow = row; break end
        end
        assert(karRow, "Kar Stormsinger (3690) missing from Riding Trainers pick list")
        local karLocs = s.locations(karRow.e)
        local sawMulgore = false
        for _, loc in ipairs(karLocs) do
            if loc.map == 1412 and loc.placed and loc.placed.reference then sawMulgore = true end
        end
        assert(sawMulgore, "Kar Stormsinger (3690) missing Mulgore (1412) Baseline reference location")
        -- Regression: Home warm-reload refresh must keep showing the prior rendered model instead of strobing to pending.
        x.search("")
        c.journal.tx = { restored = true }
        local homeEnt = { place = c.BookPlaces.home() }
        local first = c.BookListModel.prepare(homeEnt, nil, "page")
        assert(first.loading and first.items[1] and first.items[1].key == "pending")
        for i = 1, 200 do TICK(.05, true); if homeEnt.prepare and homeEnt.prepare.result then break end end
        local ready = c.BookListModel.prepare(homeEnt, nil, "page")
        assert(not ready.loading and #ready.items > 1 and ready.items[1].key ~= "pending")
        local refresh = c.BookListModel.prepare(homeEnt, nil, "page")
        assert(not refresh.loading and refresh.items == ready.items, "Home refresh flickered back to pending placeholder")
        return delta
    """)
    print("Idle Lua growth over packs and harness, KiB", round(idle, 1))


def pages():
    lua, _ = setup(17, chunks=[])
    lua.globals().cpu = lambda: perf_counter() * 1000
    print("Largest sighting and travel pages in bytes, encode and decode ms", lua.execute("""
        local c=HarvestChecklist
        local t,b,k=c.Places,c.Book,c.Checkpoint
        local facts,book=t.Facts(),b.Facts()
        for i=1,2048 do
            local rec={kind="unit",npc=47,map=i<1900 and 7 or i,x=100+i/1000,y=180}
            t.Add(facts,rec,i,1)
            t.Add(facts,rec,i,1)
            b.Add(book,{kind="jump",from=1,fx=2,fy=3,map=7,x=4,y=5,spell=i,ago=3,load=1},i,"c1")
        end
        assert(book.travel.c1.count==2048)
        local n,encode,decode=0,0,0
        local function check(name,blocks)
            local bytes=0
            for id,page in pairs(blocks) do
                if page.x then assert(#page.x<=32); n=n+#page.x end
                if page[1] then assert(#page<=b.TRAVEL_PAGE) end
                local start=cpu()
                local blob=k.Encode(name,id,page,1,1)
                local mid=cpu()
                assert(k.Decode(name,id,blob))
                encode,decode=math.max(encode,mid-start),math.max(decode,cpu()-mid)
                bytes=math.max(bytes,#blob)
            end
            return bytes
        end
        local sight=check("places.seenAt",facts.seenAt)
        assert(n==2048,n)
        local travel=check("book.travel",book.travel)
        assert(sight<8192 and travel<8192)
        return sight,travel,encode,decode
    """))


def evidence():
    lua, _ = setup(17, chunks=[], claims=True)
    lua.execute((ADDON / "WowCompanion_Agent/PanelBuild.lua").read_bytes())
    lua.execute("""
        local c,api=HarvestChecklist,PROVIDED.compendium
        local s=c.BookStore
        local _,searching=PROVIDED.nav.find({kind="npc",name="Missing"})
        assert(searching)
        local row=WC.Pages.Row("npc:900","fixture:")
        assert(row.pending and not row.spot)
        local _,_,pending=PROVIDED.nav.nearest("vendor")
        assert(pending)
        local _,ready=PROVIDED.itemSource.sources(159)
        assert(ready==false)
        c.Read()
        for i=1,500 do TICK(.05,true); if s.known() then break end end
        assert(s.known())
        local absent=api.thing("npc",9999999)
        assert(not absent.pending and absent.locationKind=="absent")
        local m=c.Map(MAP)
        local solved={map=MAP,placed={spots={{x=m.w/2,y=m.h/2,r=124}},areas={},reference=true}}
        local work={map=MAP+1,pending=true}
        local function order(a,b)
            s.locations=function() return {a,b} end
            return WC.Pages.Row("npc:900","fixture:")
        end
        row=order(work,solved)
        assert(row.pending and not row.spot)
        row=order(solved,work)
        assert(not row.pending and row.spot.locationKind=="reference" and not row.spot.radius)
        assert(row.right:find("Reference",1,true))
        local use,has=WC.Use,WC.Has
        WC.Use=function(k) return PROVIDED[k] or use(k) end
        WC.Has=function(k,m) return PROVIDED[k] and PROVIDED[k][m]~=nil or has(k,m) end
        for _,kind in ipairs({"reference","area"}) do
            local spot={map=MAP,x=20,y=25,locationKind=kind,yards=42}
            local label=WC.LiveValue.LocationLabel(kind)
            PROVIDED.itemSource.npc=function() return {spawns={spot}} end
            local distance=WC.LiveValue.Read({kind="distance",target="npc:900"})
            assert(distance.value==label.." · "..WC.Style.Yards(42))
            api.map=function() return {name="Test",marks=kind=="reference" and {spot} or {},place=spot} end
            local page=WC.PanelBuild.Build({sections={{kind="map",map=MAP,route=true,marks={{to="npc:900"}}}}})
            assert(not page.map.stops[1] and not WC.PanelBuild.Pin(spot))
            assert(page.items[1].right==distance.value and page.items[1].name=="Test")
            if kind=="reference" then assert(page.map.marks[1].locationKind==kind) end
        end
        local pins={set=function() return true end}
        WC.Use=function(k) if k=="pins" then return pins end end
        local point={map=MAP,x=20,y=25}
        assert(WC.Aim.Set("fixture",1,{point})=="pins-only")
        pins.set=function() return false end
        assert(WC.Aim.Set("fixture",2,{point})=="rejected" and WC.Aim.Holds("fixture",1))
        local nav={aim=function() return "deferred" end}
        WC.Use=function(k) if k=="nav" then return nav end end
        assert(WC.Aim.Set("fixture",3,{point})=="deferred" and WC.Aim.Holds("fixture",3))
        nav.aim=function() return "rejected" end
        assert(WC.Aim.Set("fixture",4,{point})=="rejected" and WC.Aim.Holds("fixture",3))
    """)


if __name__ == "__main__":
    evidence()
    pages()
    shipped()
