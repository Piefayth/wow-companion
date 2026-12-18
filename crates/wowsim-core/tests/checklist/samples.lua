local h=trusted(SCHEMA)
h.character,h.instance="c1","none"
local rows={}
for i=1,6 do
    rows[i]={npc=9,life=i,near=15,dead=false,tap=false,combat=false,threat=-1,mine=false,
        speed=0,runspeed=7,range={[339]=1}}
end
local function sample(i,rs)
    local r={kind="at",map=7,art=1,x=500,y=500,ms=20000,sample=i,mounted=false,eligible=true,
        restricted=false,complete=true,loading=false,missing=0,rows=rs}
    for k,v in pairs(h) do if k:match("^nameplate") then r[k]=v end end
    return r
end
local first=sample(1,{})
first.ms=1000
BURST={{1,h},{2,first}}
for i=1,5 do BURST[#BURST+1]={2,{kind="edge",edge="in",map=7,art=1,x=500,y=500,npc=11,life=i,loading=false,ms=1000+i}} end
local incomplete,restricted=sample(3,{{}}),sample(4)
local dead,art=sample(5,{{}}),sample(6,{})
for k,v in pairs(rows[1]) do incomplete.rows[1][k],dead.rows[1][k]=v,v end
incomplete.x,incomplete.complete,incomplete.missing,incomplete.rows[1].tap=800,false,1,nil
restricted.x,restricted.restricted,restricted.eligible,restricted.complete,restricted.missing=800,true,false,false,nil
dead.rows[1].dead,art.art=true,2
local again=trusted(SCHEMA)
again.character,again.instance,again.time,again.start="c1","none",26,"on"
local last=sample(7,{})
last.art=2
SAMPLES={{1,h},{2,{kind="rungs",rows={{spell=339,min=0,max=5}}}},{20,sample(1,rows)},{21,sample(2,{})},
    {22,incomplete},{23,restricted},{24,{kind="layer",map=7}},{24,dead},{25,art},{26,again},{27,last}}

local head=trusted(28)
head.character,head.instance="c1","none"
HOLDS={{1,head}}
local function edges(k,x)
    for i=1,6 do
        local t=k=="in" and i or 20
        HOLDS[#HOLDS+1]={t,calm{kind="edge",edge=k,npc=i,life=i,near=0,dead=false,loading=false,map=7,x=x,y=500,ms=t*1000,mine=false}}
    end
end
edges("in",500)
HOLDS[#HOLDS+1]={20,{kind="at",map=7,x=510,y=500,ms=20000}}
edges("hold",510)
function checkHolds()
    local f=T.Facts()
    T.Add(f,trusted(28),1,"s",45)
    for i=2,#HOLDS do T.Add(f,HOLDS[i][2],HOLDS[i][1],"s",45) end
    T.Add(f,{kind="at",map=7,x=520,y=500,ms=21000},21,"s",45)
    equal(f.paths[7].ok,{true,true})
    assert(next(C.Whole(7)))
end
function checkBurst(warm)
    local f,m=C.Facts(),G.Map(600,600)
    local held
    if warm~=nil then
        if warm then held=T.Occupancy(f,7,m,9) end
        for i=3,#BURST do NOW=BURST[i][1] LIVE(BURST[i][2]) end
        assert(f.paths[7].n==1 and not select(2,T.OccupancyKept(f,7,9)))
    end
    assert(f.pathRev[7]==2 and not f.paths[7].ok[1])
    assert(T.Occupancy(f,7,m,9)==nil)
    if warm then equal({T.OccAt(held,75,75)},{1,0}) end
end
function checkSamples()
    local f=C.Facts()
    equal(f.paths[7].ok,{true,true,false,false,true,true,true})
    equal(f.paths[7].sk,{"1#1","1#1","1#1","1#2","1#3","1#4","1#5"})
    assert(f.lifeAt[9].n==6)
    for i=1,6 do
        local life=T.LifeAt(f,9,i)
        assert(#life.events==1 and life.events[1].hi==8.7)
    end
    assert(next(C.Whole(7)))
    local occ=T.Occupancy(f,7,G.Map(600,600),9)
    local i=math.floor(300/G.SHAPE)
    equal({T.OccAt(occ,i,i)},{5,1})
end
