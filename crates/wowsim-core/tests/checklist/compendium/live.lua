local c=HarvestChecklist
local t,m,s,g=c.Places,c.BookLayers,c.BookStore,c.Grid
local f=t.Facts()
c.Facts=function() return f end
local id,map=44444,1451
local e={npc=id,maps={[map]=1}}
CompendiumPlaces={mine={schema=4,step=4,journal={},maps={[map]=PACK_MAP},
    entries={["44444:1451"]=ENTRY("",0,0)}}}
t.Add(f,{kind="session",schema=31,install="A",seq=2,start="login",
    nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",nameplateShowEnemyMinus="1",
    nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},1,1)
local unit={kind="unit",via="soft",dead=false,npc=id,map=map,x=500,y=500,near=15,
    combat=false,threat=-1,tap=false,mine=false,attack=true}
local function write(i)
    t.Add(f,unit,i,1,45)
    s.onRecord(unit,i,"player")
end
local n=0
for _,target in ipairs({500,5000}) do
    for i=n+1,target do write(i) end
    m.resolveFused(e,map,"map")
    s.runAllJobs()
    local before=m.peekFused(e,map)
    local rev=t.EvidenceRev(f,id,map)
    assert(before and rev>0 and #f.sights[id][map].events==target)
    local patches=s.stats.patches
    local blocked={{g,"Shape"},{g,"Union"},{g,"Outline"},{t,"Places"},
        {c.Fused,"MergeLive"},{c.BookIndex,"mark"}}
    for _,p in ipairs(blocked) do
        p[3]=p[1][p[2]]
        p[1][p[2]]=function() error("redundant "..p[2]) end
    end
    n=target+1
    write(n)
    local after,_,busy=m.resolveFused(e,map,"map")
    assert(not busy and after==before and t.EvidenceRev(f,id,map)==rev)
    assert(s.stats.patches==patches and #f.sights[id][map].events==n)
    for _,p in ipairs(blocked) do p[1][p[2]]=p[3] end
    print("equal +1",target,"zero solves, raster or patches")
end
local dims=c.Map(map)
local visits=t.LiveEvidence(f,map,dims,id)
assert(#visits.lives==1 and visits.lives[1].count==n)
local base=m.peekFused(e,map)
local patches=s.stats.patches
local at={kind="at",sample=1,art=1,map=map,x=502,y=502,loading=false,eligible=true,
    restricted=false,missing=0,complete=true,nameplateMaxDistance="45",nameplateShowAll="1",
    nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",
    nameplateShowOffscreen="1",rows={}}
local shape,outline=g.Shape,g.Outline
g.Shape=function() error("cursor raster") end
g.Outline=function() error("cursor outline") end
t.Add(f,at,n,1,45)
m.resolveFused(e,map,"map")
s.runAllJobs()
local fresh=m.peekFused(e,map)
assert(fresh.cursor==1 and fresh.E[125][125]==1)
assert(base.paint==fresh.paint and base.outline==fresh.outline and patches==s.stats.patches)
g.Shape,g.Outline=shape,outline
local slot="fused:"..id..":"..map
local key=id..":"..map
local pinPlace={spots={{x=dims.w/2,y=dims.h/2,direct=true}},areas={}}
s.places[key]=pinPlace
s.answers["place:npc:"..key]={facts=f,rev=t.EvidenceRev(f,id,map),value=pinPlace}
unit.x=502
write(n+1)
local after=t.LiveEvidence(f,map,dims,id,nil,nil,visits)
assert(#after.lives==2 and visits.lives[1].count==n)
assert(not s.stale[key],"admitted pin went stale")
assert(not s.jobs[slot],"closed map started raster")
m.resolveFused(e,map,"map")
local j=s.jobs[slot]
s.sliceEnd=0
WC.Step(j,0)
assert(j and s.jobs[slot]==j)
local cancelled=s.stats.cancelled
for i=2,49 do
    unit.x=502+i
    write(n+i)
    s.onRecord({kind="kill",npc=id,map=map},n+i,"player")
    m.resolveFused(e,map,"map")
    assert(s.jobs[slot]==j)
end
local peak,frames,first=0,0
local patches=s.stats.patches
for i=1,5000 do
    TICK(1/60,true)
    frames=i
    assert(s.stats.patches-patches<=1,"multiple patches")
    patches=s.stats.patches
    peak=math.max(peak,WC.WorkStats.live)
    if not s.jobs[slot] then
        first=first or frames
        local v,_,pending=m.resolveFused(e,map,"map")
        if not pending then assert(v.rev==t.EvidenceRev(f,id,map)); break end
    end
end
assert(not s.jobs[slot] and s.stats.cancelled==cancelled)
assert(s.book.npcs[id].kills==48 and #f.sights[id][map].events==n+49)
assert(s.stale[key],"excluded pin retained")
assert(peak>0 and peak<=0.5,peak)
assert(first and first<=6,first)
assert(frames<=60,frames)
assert(not c.LoadLog.jobError)
print("fixed pass burst",49,"live peak",peak,"first",first,"frames",frames)
