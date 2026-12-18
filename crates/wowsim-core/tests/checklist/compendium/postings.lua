local C,api,nav=HarvestChecklist,PROVIDED.compendium,PROVIDED.nav
local S,X=C.BookStore,C.BookIndex
C.Game.MapInfo=function(m) return {mapID=m,mapType=3,name="Zone "..m} end
C.Map=function() return {w=1000,h=1000,cols=250,rows=250} end
C.Read()
for i=1,100 do TICK(.05,true) if S.known() then break end end
assert(S.known() and S.claimsPlaced())
local function check(map,known,seen)
    local z=api.zone(map)
    assert(not z.pending and z.known==known and z.seen==seen,map)
end
local function sight(map)
    S.onRecord({kind="unit",npc=68,map=map,x=500,y=500,level=3},10,"c1")
end
sight(1453)
local e=S.entry("npc",68)
assert(C.Claims.BaselineNpc(68).points[1429] and not e.maps[1429])
assert(S.locations(e,1429)[1].placed.reference)
check(1453,1,1)
check(1429,0,0)
sight(1429)
check(1429,1,1)
local function replace(map)
    local pack={schema=4,step=4,maps={},entries={}}
    if map then
        pack.maps[map]={}
        pack.entries["99005:"..map]="1,1,1,spot,1,1	100,200	"
    end
    CompendiumPlaces={shipped=pack}
    assert(not S.known() and api.zone(7).pending)
    for i=1,100 do TICK(.05,true) if S.known() then break end end
    assert(S.known())
end
replace(7)
check(7,1,0)
replace(8)
check(7,0,0)
check(8,1,0)
assert(not C.Fused.Lookup(99005,7) and C.Fused.Lookup(99005,8))
assert(not S.catalogue.npcs[99005].maps[7] and not X.forMap(7))
replace(nil)
check(8,0,0)
assert(not S.catalogue.npcs[99005] and not X.forMap(8))

C.Game.PlayerMap=function() end
local home=C.BookListModel.homeItems({})
for _,row in ipairs(home.items) do
    if row.key=="home:here" then assert(row.right=="") end
    assert(row.right~="none on this map")
end
local function flight(who,node,t)
    S.onRecord({kind="flight",src="npc",id=900,node=node,rows={{node=5}}},t,who)
end
flight("c1",1,55)
flight("alt",2,60)
flight("c1",3,55)
flight("c1",4,54)
C.Checkpoint.Each=function() error("scanned a directory for flight charts") end
assert(#nav.flightCharts()==1 and nav.flightCharts()[1].node==3)
HarvestCharacterDB.id="alt"
assert(nav.flightCharts()[1].node==2)
HarvestCharacterDB.id="new"
assert(#nav.flightCharts()==0)
