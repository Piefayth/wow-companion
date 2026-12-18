local T=HarvestChecklist.Places
local f=T.Facts()
local m={w=1000,h=1000}
local function add(row,t) T.Add(f,row,t,1,45) end
add({kind="session",install="A",seq=1,schema=28,nameplateShowAll="1",nameplateShowOffscreen="1",
    nameplateMaxDistance="45",nameplateShowEnemyMinus="1",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1"},0)
add({kind="rungs",rows={{spell=5,min=0,max=30},{spell=6,min=0,max=40}}},0)
local function edge(t,kind,x,near,rung,speed)
    add({kind="edge",life=1,npc=7,map=3,edge=kind,x=x,y=200,near=near,range={[5]=rung,[6]=1},speed=speed,
        loading=false,tap=false,dead=false,combat=false,threat=-1,mine=false},t)
end
edge(1,"in",200,9,1,0)
edge(2,"near",206,0,0,0)
edge(3,"near",240,15,1,0)
local function life() return T.LiveEvidence(f,3,m,7).lives[1] end
local evidence=life()
assert(not evidence.moving and #T.LiveEvidence(f,4,m,7).lives==0)
local cons=evidence.visits[1].cons
local function bounds(x,lo,hi)
    for _,c in ipairs(cons) do
        if c.x==x and math.abs(c.lo+c.e-lo)<0.00001 and math.abs(c.hi-c.e-hi)<0.00001 then return end
    end
    error("missing range at "..x)
end
bounds(200,7.4,30.6)
bounds(206,30.1,43.7)
bounds(240,0,11.6)
edge(4,"hold",240,15,1,2.5)
edge(4,"hold",240,15,1,2.5)
assert(not life().moving)
edge(5,"hold",241,15,1,2.5)
assert(life().moving)
