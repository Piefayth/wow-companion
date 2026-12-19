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
    C.BookIndex.packedMaps[id]={[map]=true}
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
local _, pending, stale = S.placeOf(kaja,map)
assert(stale and not pending) -- the known place kept while its refresh runs
p=RESOLVE(kaja,map)
assert(p.measured_motion and not p.moved and p.source=="direct_window")
local layers={marks={}}
C.Fused.MergeLive=function() error("walk-by started heat") end
C.BookLayers.placeLayers({e=kaja,map=map,placed=p},layers,"map",true)
S.runAllJobs()
assert(#layers.marks==1 and not layers.heatKey and not layers.fused)
local thund=npc(2857)
edge(2857,2,550,1004,0)
assert(RESOLVE(thund,map).rank==3)
S.applyClaim("npc",2857,{points={[map]={{x=100,y=300}}}})
assert(RESOLVE(thund,map).source=="eg_window")
S.applyClaim("npc",2857,{points={[map]={{x=105,y=300}}}})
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
