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
assert(not x.cachedPosting("byMap") and not x.cachedPosting("services") and not next(s.places))
local function demand()
    local a=x.forMap(1429)
    assert(a[s.entry("npc",255)])
    assert(not x.cachedPosting("byMap",1453))
end
demand()
heap()
assert(not x.cachedPosting("byMap",1429) and not s.catalogue.npcs[255])
-- a service's list outlives a collection: a nearest costs the same whenever the collector ran
assert(x.forService("vendor") and heap() and x.cachedPosting("services","vendor"))
demand()
x.search("Gerard Tiller")
s.sliceEnd=math.huge
assert(s.searchWork() and x.hits["npc:255"])
c.Game.QuestTitle=function() end
local name=PROVIDED.compendium.questName(7848)
assert(name:find(c.Claims.REFERENCE,1,true),name)
local function hit(query,key)
    x.search(query)
    assert(s.searchWork() and x.hits[key],query)
    for _,r in ipairs(c.BookListModel.of({place=c.BookPlaces.home()}).items) do
        if r.key==key then
            if r.resolve then r.resolve(r) end
            assert(not (r.name..r.right):find("Reference",1,true),key)
            return r
        end
    end
    error(key)
end
local quest=hit("Attunement to the Core","quest:7848")
assert(quest.name=="Attunement to the Core" and quest.right=="Quest" and quest.unseen)
assert(c.BookZoneModel.reference(7848).source.tier=="baseline_unverified")
c.Game.QuestTitle=function() return "Client title" end
assert(PROVIDED.compendium.questName(7848)=="Client title")
local kildar=hit("Wolf Riding Instructor","npc:4752")
assert(kildar.name=="Kildar · Horde" and kildar.right=="Zone 1454")
assert(hit("Mechanostrider Pilot","npc:7954").name=="Binjy Featherwhistle · Alliance")
assert(hit("Vaelan","npc:10296").right:find("Blackrock Spire",1,true))
local item={item=11815}
c.BookItemModel.itemHit(item)
assert(item.right=="Item" and item.unseen)
local expected={
    [3690]="Kar Stormsinger · Horde", [4732]="Randal Hunter · Alliance",
    [4752]="Kildar · Horde", [4753]="Jartsam · Alliance",
    [4772]="Ultham Ironhorn · Alliance", [4773]="Velma Warnam · Horde",
    [7953]="Xar'Ti · Horde", [7954]="Binjy Featherwhistle · Alliance",
    [265756]="Genn Fairweather"
}
local page=c.BookListModel.of({place=c.BookPlaces.list("pick","riding","Riding trainers")})
local trainers={}
for _,r in ipairs(page.items) do
    if r.e then
        local id=r.e.npc
        assert(not trainers[id] and r.name==expected[id],r.name)
        assert(r.right:match("^Zone %d+$"),r.right)
        trainers[id]=r
    end
end
for id in pairs(expected) do assert(trainers[id],id) end
for id,map in pairs({[3690]=1412,[4752]=1454,[4772]=1426,[7954]=1426}) do
    local e=trainers[id].e
    assert(not e.maps[map] and s.locations(e,map)[1].placed.reference,id)
    if id~=3690 then assert(trainers[id].relation=="baseline_unverified",id) end
end
local e=kildar.e
assert(e.referenceOnly and not s.catalogue.npcs[4752] and not x.answersOf(e).riding)
local ref=c.BookEntityModel.reference(e)
assert(ref.source.tier=="baseline_unverified" and ref.title=="Wolf Riding Instructor")
assert(ref.side=="H" and ref.services.riding and c.Claims.BaselineNpc(4752).npcFlags==17)
local oldMap=c.Map
c.Map=function() return {w=1000,h=1000} end
local row=c.BookListModel.pickRow(e,x.pick("riding"),1454,500,500)
assert(row.placed.reference and row.right==WC.Style.Yards(row.dist) and not row.elsewhere)
local anchor=s.anchors(row.placed,1454,e,"riding")[1]
assert(anchor.kind=="reference" and not anchor.surfaces and not anchor.visits)
assert(c.BookFormat.whereWords(row.placed,500,500,true):find(c.Claims.REFERENCE,1,true))
c.Map=oldMap
for key,id in pairs({vendor=228,repair=228,inn=6272,flight=8609,stable=9980}) do
    local npc=s.entry("npc",id)
    local pick=c.BookListModel.pickRow(npc,x.pick(key))
    assert(pick.relation=="baseline_unverified" and pick.name:match(" · Alliance$"),key)
    assert(not x.answersOf(npc)[key] and not npc.maps[pick.map],key)
end
local merchant=c.Book.blank(228)
merchant.windows.merchant,merchant.facts=true,{repair=false}
assert(not c.BookListModel.pickRow(merchant,x.pick("repair")))
assert(c.BookListModel.nearestAll({merchant}).vendor.all==0)
merchant.claims={windows={},react={A=2,H=5}}
assert(c.BookFormat.npcSide(merchant)=="H")
assert(c.BookListModel.nearestAll({merchant}).vendor.all==1)
merchant.claims.react.A=4
assert(not c.BookFormat.npcSide(merchant))
local facts=c.BookRecipeModel.itemFacts
c.BookRecipeModel.itemFacts=function() return {types={{key="defined:eglink-quest"}}} end
assert(c.BookItemModel.howDoorSection(999999).rows[1].name=="From EG Link quest data")
c.BookRecipeModel.itemFacts=facts
-- Regression: Home never blanks to a pending placeholder on first open, refresh, or reopen.
x.search("")
c.journal.tx = { restored = true }
local homeEnt, reader = { place = c.BookPlaces.home() }, s.mount()
local first = c.BookListModel.prepare(homeEnt, nil, reader)
assert(first.waiting and not first.loading and #first.items > 1 and first.items[1].key == "home:find",
    "Home first open blanked to pending placeholder")
assert(c.BookListModel.prepare(homeEnt, nil, reader) == first, "Home skeleton reallocated while waiting")
for i = 1, 200 do TICK(.05, true); if reader.request.result then break end end
local ready = c.BookListModel.prepare(homeEnt, nil, reader)
assert(not ready.waiting and not ready.loading and #ready.items > 1 and ready.items[1].key == "home:find")
local refresh = c.BookListModel.prepare(homeEnt, nil, reader)
assert(not refresh.loading and refresh.items == ready.items, "Home refresh flickered back to pending placeholder")
reader.close()
collectgarbage("collect")
local reopenedReader = s.mount()
local reopened = c.BookListModel.prepare(homeEnt, nil, reopenedReader)
assert(not reopened.loading and reopened.items == ready.items, "Reopening Home flickered back to pending placeholder")
assert(reopened == ready and not s.pending("model:" .. tostring(reopenedReader)), "Unchanged Home scheduled another build")
-- Regression: once a Home tile distance has settled, neither stale re-solves
-- nor Lua GC after leaving/returning to Home may ever unload it back to pending.
local tileBefore
for _, it in ipairs(ready.items) do
    if it.tile and it.e and it.e.npc and it.right and it.right ~= c.BookFormat.PENDING and it.right ~= "--" then
        tileBefore = it
        break
    end
end
if tileBefore then
    local k = tileBefore.e.npc .. ":" .. tileBefore.map
    s.stale[k] = true
    s.asking("focus", nil)
    collectgarbage("collect")
    local afterStale = c.BookListModel.homeItems(homeEnt)
    local tileAfter
    for _, it in ipairs(afterStale.items) do
        if it.key == tileBefore.key then tileAfter = it; break end
    end
    assert(tileAfter and tileAfter.right ~= c.BookFormat.PENDING and tileAfter.right ~= "--",
        "Settled Home tile unloaded back to pending after stale+GC: " .. tostring(tileAfter and tileAfter.right))
end
reopenedReader.close()
local function refreshNeeded(message)
    local nextReader = s.mount()
    c.BookListModel.prepare(homeEnt, nil, nextReader)
    assert(s.pending("model:" .. tostring(nextReader)), message)
    nextReader.close()
end
local original = x.HomePicks()[1].key
x.SetHomePick(1, "battlemaster")
assert(x.HomePicks()[1].key == original, "SetHomePick must ignore browse-only battlemaster")
HarvestChecklistDB = HarvestChecklistDB or {}
HarvestChecklistDB.homePicks = { "battlemaster", "repair", "mailbox", "bank", "flight", "inn", "auction", "class", "profession", "stable" }
assert(x.HomePicks()[1].key == x.DEFAULT_PICKS[1], "HomePicks must fall back from saved browse-only pick")
HarvestChecklistDB.homePicks = nil
local bm = {}
for _, e in ipairs(s.serviceList("battlemaster")) do if e.npc then bm[e.npc] = true end end
assert(bm[7410] and bm[347], "serviceList('battlemaster') must include EG Link and Baseline battlemasters")
x.SetHomePick(1, "food")
refreshNeeded("Changed Home services reused the old model")
x.SetHomePick(1, original)
c.Book.TouchGen()
refreshNeeded("Replaced book reused the old model")
-- Regression: a creature's missing or rejected life page must never crash Places or Occupancy.
local fakeFacts = c.Places.Facts()
fakeFacts.lifeAt[77777] = { n = 1, at = { ["77777:missing-life:1411"] = 1 } }
local res = c.Places.Places(fakeFacts, 1411, { w = 1000, h = 1000 }, 77777)
assert(res and #res.spots == 0, "Places.Places crashed or failed on a missing life page")
local occ = c.Places.Occupancy(fakeFacts, 1411, { w = 1000, h = 1000 }, 77777)
assert(occ == nil or type(occ) == "table", "Places.Occupancy crashed on a missing life page")
return delta
