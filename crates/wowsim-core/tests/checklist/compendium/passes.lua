CompendiumPlaces={mine={schema=4,step=4,maps={[7]=PACK_MAP,[1]=PACK_MAP},journal={A=1},entries={
    ["4949:1"]=ENTRY("4,4",1,1),["123:7"]=ENTRY("",50,50),["888:7"]=ENTRY("",225,225)
}}}

local C = HarvestChecklist
local e = C.Fused.Get(4949,1)
assert(e.stationary and #e.pins == 1 and e.pins[1].x == 4 and e.pins[1].y == 4)
assert(C.Grid.InShape(e.outline,4,4) and not e.shape)
local T,F = HarvestChecklist.Places,HarvestChecklist.Fused
local m,f = {w=1000,h=1000},T.Facts()
local base = F.Get(123,7)
local rare = F.Get(888,7)
assert(rare.outline and not rare.shape and not next(rare.rows) and not next(rare.Y))
assert(rare.E == base.E and F.PackedThrough(rare,{install="A"}) == 1)
local function add(r) T.Add(f,r,1,1,45) end
local function session(seq) add({kind="session",seq=seq,install="A",schema=31,start="chunk"}) end
local function sample(x,n,invalid)
    local rows = {}
    for i=1,n do
        rows[i] = {npc=123,life=i,near=9,range={[1]=1,[2]=0},tap=false,dead=false,combat=false,threat=-1,mine=false}
    end
    add({kind="at", sample=1, map=7,art=4,x=x,y=202,eligible=true,complete=true,loading=false,
        restricted=false,missing=invalid and 1 or 0,rows=rows,nameplateMaxDistance="45",nameplateShowEnemies="1",
        nameplateShowAll="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemyMinus="1",nameplateShowOffscreen="1"})
end
session(1)
add({kind="rungs",rows={{spell=1,min=0,max=30},{spell=2,min=8,max=25}}})
sample(206,2)
base.journal={}
base=F.MergeLive(base,f,7,m)
base.journal={A=1}
rare.E=base.E
assert(F.Rate(rare,50,50)==0 and F.Rate(rare,0,0)==nil)
assert(F.Coverage(rare,0,0)=="Unexplored" and select(2,F.Coverage(rare,202,202))=="No calm pass sightings")
sample(610,0)
session(2)
sample(206,0)
local tied = F.MergeLive(base,f,7,m)
assert(tied.Y[50][50] == base.Y[50][50] and tied.E[50][50] == 1 and not tied.E[50][152])
sample(202,0)
local closer = F.MergeLive(base,f,7,m,nil,tied)
assert(not closer.Y[50][50] and closer.E[50][50]==1 and base.Y[50][50]>0)
sample(202,0,true)
add({kind="rungs",rows={{spell=1,min=0,max=30},{spell=2,min=8,max=25}}})
sample(202,2)
sample(310,0)
sample(202,0)
add({kind="layer"})
sample(202,0)
local final = F.MergeLive(base,f,7,m,nil,closer)
assert(final.E[50][50]==4 and final.Y[50][50]>0)
local function pace() end
local grid,species = F.PassDelta(base,final,f,pace)
local restored = assert(F.Resume(base,grid,species,f,pace))
assert(F.Rate(restored,50,50)==F.Rate(final,50,50))
local oldRate=F.Rate(final,50,50)
add({kind="instance"})
sample(202,0)
local cooled=F.MergeLive(base,f,7,m,nil,restored)
assert(cooled.E[50][50]==5 and F.Rate(cooled,50,50)<oldRate and F.Rate(final,50,50)==oldRate)
assert(F.MergeLive(base,f,7,m,nil,cooled).E[50][50]==5)
local newer = F.PassDelta(base,cooled,f,pace)
assert(not F.Resume(base,newer,species,f,pace), "mixed pass cursors")
base.journal.A=2
assert(not F.Resume(base,grid,species,f,pace), "restored a different pack prefix")

-- The first species never appears. Its sibling needs the empty samples
-- on both sides of a sighting to decide which disk won each cell.
f=T.Facts()
session(1)
local absent,seen = F.Get(888,7),F.Get(123,7)
absent.journal,seen.journal = {},{}
sample(202,0)
sample(206,1)
sample(210,0)
add({kind="layer"})
sample(410,0)
add({kind="layer"})
sample(610,0)
local empty=F.MergeLive(absent,f,7,m)
local shared=F.MergeLive(seen,f,7,m)
assert(shared.E==empty.E and not next(empty.Y))
assert(not shared.Y[50][50] and shared.Y[50][51]>0 and not shared.Y[50][52])
assert(shared.E[50][102]==1 and shared.open.n==empty.open.n)
sample(610,1)
local nextSeen=F.MergeLive(seen,f,7,m,nil,shared)
local nextEmpty=F.MergeLive(absent,f,7,m,nil,empty)
assert(nextSeen.E==nextEmpty.E and nextSeen.E~=shared.E and not next(nextEmpty.Y))
assert(not nextSeen.Y[50][152] and nextSeen.Y[50][51]==shared.Y[50][51])
