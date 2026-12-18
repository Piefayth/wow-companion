local M=Harvest.Model
local plate={nameplateMaxDistance="45",nameplateShowFriendlyNpcs="1",nameplateShowEnemies="1",
    nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1"}
local function with(t,extra)
    for k,v in pairs(extra) do t[k]=v end
    return t
end
local lines={}
local function emit(r) lines[#lines+1]=M.Line(r,#lines) end
emit(with({kind="session",install="A",time=1000,schema=M.Schema.version,character="c1",class=1,race=2,faction="Horde",level=10,events={}},plate))
local calm={tap=false,combat=false,target=false,threat=-1}
local function unit(n,x,y,extra)
    local hostile=n==6 or n==7
    return with(with({kind="unit",via="plate",npc=n,level=5,class="normal",reaction=hostile and 2 or 5,map=7,x=x,y=y,attack=hostile},calm),extra or {})
end
local function dialog(what,id,x,y,src) emit({kind="dialog",what=what,src=src or "npc",id=id,map=7,x=x,y=y}) end
dialog("gossip",1,300,300)
dialog("gossip",2,700,300)
dialog("banker",2,700,300)
emit(unit(3,300,700,{ctype=7,uclass=1,pvp=true}))
emit(unit(4,700,700,{ctype=99,uclass=99}))
emit(unit(6,150,500,{ctype=10}))
emit(with({kind="edge",edge="in",npc=4,life=40,near=9,dead=false,loading=false,map=7,x=700,y=700,ms=0},calm))
for i,p in ipairs({{700,700},{701,700},{700,701}}) do
    emit(with({kind="at",map=7,x=p[1],y=p[2],sample=i,eligible=true,complete=true,loading=false,
        rows={with({npc=4,life=40,near=9,dead=false,mine=false},calm)}},plate))
end
emit({kind="offer",src="npc",id=1,window="gossip",rows={}})
emit({kind="done",base=true,add="1"})
emit({kind="log",rows={{quest=3,state="ready"}}})
emit({kind="offer",src="npc",id=2,window="gossip",rows={{quest=5,state="offer",frequency=1,repeatable=true,trivial=true}}})
emit({kind="handin",src="npc",id=2,quest=1,items={[104]=3},rewards={[105]=1},choices={[106]=1,[107]=2},currencies={[5]=2},coin=150,xp=900,spells="900",skill=5})
emit({kind="turnin",quest=1,xp=950,coin=160})
emit(with({kind="unit",via="target",npc=3,level=5,class="normal",reaction=5,map=7,x=300,y=700,related=true,quests="3"},calm))
emit({kind="progress",quest=3,objective=1,have=2,need=8,map=7,x=310,y=690})
emit({kind="progress",quest=3,objective=2,have=1,need=4,map=7,x=600,y=200})
emit({kind="questmap",map=7,rows={{quest=3,x=320,y=680,type=0}}})
emit({kind="questline",map=7,rows={{quest=5,line=77,x=700,y=300},{quest=6,line=88,x=710,y=300}}})
emit({kind="offer",src="npc",id=2,window="quest",rows={{quest=3,state="ready"}}})
emit({kind="unit",via="plate",npc=50,level=5,class="normal",reaction=5,map=7,x=500,y=500})
emit({kind="events",events={[141]=235469}})
dialog("gossip",60,560,440)
dialog("open",61,562,440,"object")
emit({kind="events",events={}})
emit({kind="at",map=7,x=560,y=441})
emit({kind="at",map=7,x=500,y=500})
emit({kind="loot",window="mine",src="object",id=31,map=7,x=480,y=460,items={[104]=2}})
dialog("merchant",8,520,520)
local rows={}
for i=0,29 do
    local r={item=200+i,price=5+i,stack=i==0 and 5 or 1,stock=-1,usable=true}
    if i==1 then r.purchasable=false r.queststart=true end
    rows[i+1]=r
end
emit({kind="vendor",npc=8,map=7,x=520,y=520,reaction=5,rows=rows})
for _,n in ipairs({1,3,2}) do emit({kind="life",life=n,npc=7,guid=("Creature-0-1-1-1-7-%010X"):format(n+9)}) end
emit(unit(7,250,300))
for _,a in ipairs({{9,77,500,500,2,7731},{15,7,660,660,2,7620},{16,7,680,680,0,818},{14,7,640,640,2,901}}) do
    emit({kind="trainer",npc=a[1],map=a[2],x=a[3],y=a[4],filtered=a[1]==9,reaction=5,type=a[5],rows={{spell=a[6],cost=10,level=5,state="available"}}})
end
emit(unit(12,450,450))
dialog("gossip",13,150,850)
dialog("gossip",13,850,150)
for _,p in ipairs({{1,200,200},{2,200,400},{1,300,200},{2,300,400},{3,700,300}}) do
    emit(with({kind="edge",edge="near",npc=7,life=p[1],near=15,speed=p[1]==3 and 0 or 2,dead=false,loading=false,map=7,x=p[2],y=p[3],ms=0},calm))
end
HarvestDB={install="A",seq=1,chunks={table.concat(lines,"\n")}}
