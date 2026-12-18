local C = HarvestChecklist
local T,Map,Store = C.Places,C.BookLayers,C.BookStore
local f = T.Facts()
C.Facts = function() return f end
local e = {npc=44, maps={[1451]=1}}
local sub = {e=e,map=1451}
local layers = {marks={}}
CompendiumPlaces = {mine={schema=4,step=4,maps={[1451]=PACK_MAP},journal={A=1},
    entries={["44:1451"]=ENTRY("",25,25)}}}
local function ready()
    sub.placed = RESOLVE(e,1451)
    Map.placeLayers(sub,layers,"map",true)
    Store.runAllJobs()
    Map.placeLayers(sub,layers,"map",true)
    assert(not layers.waiting)
    return layers.fused
end
local base = ready()
assert(base.outline and not base.shape)
T.Add(f,{kind="session",schema=31,install="A",seq=2,start="login"},1000,1)
local at = {kind="at",sample=1,art=1,map=1451,x=502,y=502,loading=false,eligible=true,
    restricted=false,missing=0,complete=true,nameplateMaxDistance="45",nameplateShowAll="1",
    nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",
    nameplateShowOffscreen="1",rows={}}
T.Add(f,at,1000,1,45)
assert(not T.HasLiveEvidence(f,1451,44))
Map.placeLayers(sub,layers,"map",true)
assert(layers.waiting and layers.fused==base)
local empty = ready()
assert(empty.E[125][125]==1 and empty.outline==base.outline and not empty.shape)
at.art = 2
at.rows = {{npc=44,life=1,combat=false,tap=false,threat=-1,dead=false,mine=false,near=9}}
T.Add(f,at,1001,1,45)
local seen = ready()
assert(seen.shape and seen.E[125][125]==2 and seen.Y[125][125]>0)
assert(C.Grid.InShape(seen.outline,102,102))
at.rows = {}
at.complete = false
T.Add(f,at,1002,1,45)
at.complete = true
T.Add(f,at,1003,1,45)
local cooled = ready()
assert(cooled.E[125][125]==3 and cooled.peak<seen.peak and seen.E[125][125]==2)
assert(cooled.outline==seen.outline and cooled.shape~=seen.shape)
-- A new pass arriving mid-slice must neither discard the worker nor
-- advance its cursor past the last sample it actually folded.
at.art = 3
T.Add(f,at,1004,1,45)
Map.placeLayers(sub,layers,"map",true)
local job = Store.jobs["fused:44:1451"]
local merge = C.Fused.MergeLive
C.Fused.MergeLive = function(b,f,ui,m,pace,prev)
    local function append()
        at.art = 4
        T.Add(f,at,1005,1,45)
        Map.placeLayers(sub,layers,"map",true)
        assert(Store.jobs["fused:44:1451"] == job)
        append = pace
    end
    return merge(b,f,ui,m,function() append() end,prev)
end
Store.runAllJobs()
C.Fused.MergeLive = merge
local prefix = Map.peekFused(e,1451)
assert(prefix.cursor==4 and prefix.E[125][125]==4)
local latest = ready()
assert(latest.cursor==5 and latest.E[125][125]==5)
