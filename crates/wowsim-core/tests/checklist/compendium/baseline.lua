local C = HarvestChecklist
local Cl, Store, FX = C.Claims, C.BookStore, C.BookIndex
local api = PROVIDED.compendium
C.Read()
for i=1,100 do TICK(.05,true) if Store.known() then break end end
assert(Store.known())
local function tagged(sections, text)
    for _, section in ipairs(sections) do
        for _, row in ipairs(section.rows) do
            if row.right == Cl.REFERENCE and row.name:find(text,1,true) then return true end
        end
    end
end
assert(Cl.BaselineHas() and #Cl.CREDITS() >= 3)
for id in Cl.BaselineIds("item") do assert(Cl.ItemName(id), id) end
for kind, read in pairs({quest=Cl.BaselineQuest, npc=Cl.BaselineNpc, object=Cl.BaselineObject}) do
    for id in Cl.BaselineIds(kind) do
        local row = read(id)
        for _, area in ipairs(row.instances) do assert(Cl.InstanceName(area), area) end
        for map, points in pairs(row.points) do
            local last = -1
            for _, point in ipairs(points) do
                assert(map>0 and point.x>=0 and point.x<=1000 and point.y>=0 and point.y<=1000, id)
                local value = point.x*1001 + point.y
                assert(value>last, id)
                last = value
            end
        end
    end
end
for _, id in ipairs({4742,4743,7848,4903,6501,6502,7761}) do
    local ref = api.thing("quest",id).baseline_unverified
    assert(ref and ref.source.tier=="baseline_unverified", id)
    local sections = C.BookZoneModel.questSections(id)
    if id==4742 or id==4743 or id==7848 then
        local giver = id==7848 and 14387 or 10299
        assert(ref.givers[1].npc==giver and ref.enders[1].npc==giver)
        assert(tagged(sections, "From ") and tagged(sections, "To "))
        if id==4742 or id==4743 then
            local inside
            for _,s in ipairs(sections) do if s.part=="offered-inside" then inside=s.rows[1] end end
            assert((inside~=nil)==(id==4742) and (not inside or inside.right=="Giver not recorded"),id)
            local q=api.thing("quest",id)
            assert(q.givers[1].id==giver and q.turnins[1].id==giver)
            assert(q.givers[1].reference and q.turnins[1].reference)
            assert(api.thing("npc",giver).instances[1].name)
            assert(not q.starts.spots[1] and not q.ends.spots[1])
        end
    end
end
assert(not C.BookZoneModel.reference(4742).next and not C.BookZoneModel.reference(4743).pre)
assert(not C.BookZoneModel.reference(4742).objectives)
local vaelan = Store.entry("npc",10296)
assert(vaelan.referenceOnly and not next(vaelan.maps) and not C.BookPlaces.subject(vaelan))
assert(tagged(C.BookEntityModel.sections(vaelan),"Inside Blackrock Spire"))
local ref = api.thing("npc",10296).baseline_unverified
assert(ref.instances[1]==1583 and not ref.points and not Store.catalogue.npcs[10296])
local answer=api.thing("npc",10296)
assert(answer.where:find("Inside Blackrock Spire",1,true) and answer.locationKind=="instance")
local found=PROVIDED.nav.find({kind="npc",name="Vaelan",zone="Blackrock Spire"})
assert(found[1] and found[1].locationKind=="instance" and not found[1].x)
local hidden=Cl.HiddenQuest
Cl.HiddenQuest=function() return {offers={{instance=1583}}} end
local anonymous
for _,s in ipairs(C.BookZoneModel.questSections(990099)) do
    if s.part=="offered-inside" then anonymous=s.rows[1] end
end
assert(anonymous and anonymous.right=="Giver not recorded")
Cl.HiddenQuest=hidden
local ways = C.BookItemModel.itemWaySections(11815)
assert(tagged({C.BookItemModel.getItSection(11815,ways)}, "Emperor Dagran Thaurissan"))
assert(api.thing("item",11815).baseline_unverified.npcDrops[1]==9019)
assert(not Cl.Item(11815))
local item = C.BookItemModel
assert(not item.reference(11815,{drop=true}))
assert(#Cl.BaselineItem(117).vendors>0 and #Cl.Item(117).vendors>0)
local food = api.thing("item",117).baseline_unverified
assert(not food or not food.vendors)
local source = C.BookZoneModel.questHowSections(7848)
local credited
for _, section in ipairs(source) do
    for _, row in ipairs(section.rows) do
        if row.name==Cl.REFERENCE and row.right=="QuestieDB-Forever v1.1.14" then credited=true end
    end
end
assert(credited)
local own = C.Book.blank(10299)
own.offers[4742] = { mine="offer" }
local origForQuest = FX.forQuest
FX.forQuest = function(q) if q == 4742 then return {own} end return origForQuest(q) end
assert(not C.BookZoneModel.reference(4742).givers)
FX.forQuest = origForQuest
local npc = Store.entry("npc",14387)
local map = 1427
local pts = Cl.BaselineNpc(14387).points[map]
local layer = {marks={}}
local before = C.Fused.Lookup(14387,map)
local originalMap = C.Map
C.Map = function(id) if id==map then return {w=2000,h=3000} end return originalMap(id) end
local subject = C.BookPlaces.subject(npc,map)
assert(subject.placed.reference and subject.placed.spots[1].x==pts[1].x*2)
C.BookLayers.placeLayers(subject,layer)
C.Map = originalMap
assert(layer.marks[1].other and layer.marks[1].locationKind=="reference" and not layer.heatKey and not layer.fused)
assert(C.Fused.Lookup(14387,map)==before and not Cl.Npc(14387).points[map])
local seen = C.Book.blank(14387)
seen.maps[map] = 1
assert(C.BookPlaces.referencePoints(seen)[map])
local rev = C.Facts().rev
rev["14387:1427"] = {n=1, located=1}
assert(not C.BookPlaces.referencePoints(seen)[map])
rev["14387:1427"] = nil
npc.claims.points[map] = {{x=10,y=5}}
assert(not C.BookPlaces.referencePoints(npc)[map])
local originalMap=C.Map
C.Map=function() return {w=1000,h=1000} end
local function settle(e,map)
    Store.sliceEnd=math.huge
    for i=1,100 do
        local p,pending=Store.placeOf(e,map)
        if not pending then return p end
        Store.solve()
        Store.resolve()
    end
    error("did not settle")
end
for kind,id in pairs({npc=6491,object=630863}) do
    local before=Store.entry(kind,id)
    local maps={}
    for m in pairs(before.maps) do maps[m]=true end
    if kind=="npc" then
        Store.onRecord({kind="unit",npc=id,map=99999,x=100,y=100},100,"A")
    else
        Store.onRecord({kind="object",src="object",id=id,map=99999,x=100,y=100},100,"A")
    end
    local after=Store.entry(kind,id)
    assert(after.maps[99999] and next(maps),kind)
    for m in pairs(maps) do assert(after.maps[m],m) end
    if kind=="object" then
        local area=settle(after,99999)
        assert(not area.spots[1] and area.source=="approach" and area.areas[1])
        Store.onRecord({kind="loot",src="object",id=id,map=99999,x=100,y=100},101,"A")
        assert(settle(after,99999).source=="direct_window")
    end
end
local runner=Store.entry("npc",205)
local ground=settle(runner,1431)
assert(ground.rank==4 and ground.areas[1] and not ground.spots[1])
local mixed=Store.entry("npc",12792)
for m in pairs(mixed.maps) do settle(mixed,m) end
local summary=api.thing("npc",12792)
assert(summary.instances[1].area==2917 and summary.spots[1].locationKind=="spot")
C.Map=originalMap
local original = CompendiumBaseline
CompendiumBaseline = nil
assert(not Cl.BaselineQuest(7848) and not Store.entry("npc",10296))
CompendiumBaseline = original
for query,key in pairs({Vaelan="npc:10296", ["Attunement to the Core"]="quest:7848", ["Hand of Justice"]="item:11815"}) do
    FX.search(query)
    FX.work(function() return false end, function() end)
    assert(FX.ix.entries[key] or Cl.BaselineName(key:match("^%a+"),tonumber(key:match("%d+$"))))
    Store.sliceEnd = math.huge
    for i=1,5 do Store.frameNo=Store.frameNo+1; Store.searchWork() end
    assert(FX.hits[key], query)
end
