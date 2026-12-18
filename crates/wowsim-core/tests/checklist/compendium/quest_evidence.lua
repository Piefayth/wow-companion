local C,api,nav=HarvestChecklist,PROVIDED.compendium,PROVIDED.nav
local S,B=C.BookStore,C.Book
local cold=api.zone(1429)
assert(cold.pending and not cold.known and not cold.seen)
C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
C.Map=function() return {w=1000,h=1000,cols=250,rows=250} end
C.Game.PlayerFaction=function() return "Alliance" end
C.Game.OnQuest=function() return false end
local function quest(id) return api.thing("quest",id) end
local q=quest(16)
assert(q.givers[1].id==255 and q.givers[1].reference and not q.givers[1].spot)
assert(q.givers[1].name:find(C.Claims.REFERENCE,1,true))
assert(not q.starts.spots[1] and q.turnins[1].id==255 and q.turnins[1].claimed)
assert(q.ends.pending)
C.Read()
for i=1,100 do TICK(.05,true); if C.Ready() then break end end
S.sliceEnd=math.huge
S.solve()
q=quest(16)
assert(q.ends.spots[1].locationKind=="spot" and q.ends.spots[1].role=="ends")
assert(not WC.Pages.Resolve("quest:16").placeSpot)
C.Game.OnQuest=function() end
assert(not WC.Pages.Resolve("quest:16").placeSpot)
C.Game.OnQuest=function() return true end
assert(WC.Pages.Resolve("quest:16").placeSpot.role=="ends")
local direct=api.thing("npc",255)
assert(direct.spots[1].locationKind=="spot" and direct.spots[1].map==1429)
assert(direct.quests[1].id==16 and direct.quests[1].role=="take")
for _,role in ipairs({"starts","ends"}) do
    local found=nav.find({kind="quest",name="Give Gerard a Drink",role=role})
    if role=="starts" then assert(#found==0)
    else assert(found[1].id==255 and found[1].locationKind=="spot") end
end
for _,x in ipairs({100,104}) do
    B.Add(S.book,{kind="questmap",map=MAP,rows={{quest=99005,x=x,y=150,type=0}}},1,"c1")
    local page=WC.Pages.Resolve("quest:99005")
    local row
    for _,r in ipairs(page.items) do if r.key=="q:area:"..MAP then row=r end end
    assert(row and row.spot.locationKind=="area" and row.spot.source=="questmap")
    assert(not row.placed.spots[1] and not page.placeSpot)
    local layers={marks={}}
    C.BookLayers.placeLayers(row,layers)
    assert(not layers.marks[1] and layers.shapes[1].shape)
    local aim
    WC.Aim.Holds=function() return true end
    WC.Aim.Hold=function() end
    WC.Aim.Arrived=function() error("arrival for a hint") end
    WC.Aim.Set=function(_,_,points) aim=points[1] end
    WowCompanionCompendium.BookGuide.start(row)
    WowCompanionCompendium.BookGuide.step()
    assert(aim and aim.locationKind=="area" and not aim.radius)
end
