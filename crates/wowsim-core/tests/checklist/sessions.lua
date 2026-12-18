math.randomseed(SEED)
local rand=math.random
local npcs={}
for i=1,6 do npcs[i]=rand(100,139) end
local function npc() return npcs[rand(1,6)] end
EVENTS={}
local function session(t,character,start,holiday)
    local function add(r) EVENTS[#EVENTS+1]={t,r} end
    local function head(why)
        local h=trusted(SCHEMA)
        h.time,h.character,h.instance,h.start,h.events=t,character,"none",why,{[holiday]=1}
        add(h)
    end
    head(start)
    add{kind="rungs",rows={{spell=339,min=0,max=30},{spell=5185,min=8,max=25}}}
    local x,y=uniform(200,800),uniform(200,800)
    local lives,n,fight={},0,false
    local function put(r,offset)
        r.map=7
        r.x=round(x+(offset and uniform(-offset,offset) or 0),1000)
        r.y=round(y+(offset and uniform(-offset,offset) or 0),1000)
        add(r)
    end
    for i=0,rand(150,299)-1 do
        t=t+pick(0,0,1,1,2)
        local p=rand()
        if i==120 then head("chunk")
        elseif i==60 then add{kind="events",events={[holiday]=1,[341]=2}}
        elseif i==80 or i==100 then fight=i==80
        elseif p<.28 then
            x=math.min(990,math.max(10,x+uniform(-8,8)))
            y=math.min(990,math.max(10,y+uniform(-8,8)))
            put{kind="at"}
        elseif p<.7 then
            local id=npc()
            if not lives[id] then n=n+1 lives[id]=n end
            local r=calm{kind="edge",edge=pick("in","near","range","hold","out"),npc=id,life=lives[id],near=rand(0,15),
                dead=false,loading=false,ms=t*1000+rand(0,998),range=rand()<.7 and {[339]=rand(0,1)} or {},speed=pick(0,0,0,7)}
            r.combat=fight
            put(r)
        elseif p<.78 then put(calm{kind="unit",via=pick("target","mouse","soft"),npc=npc(),level=rand(10,13),
            reaction=rand(2,5),class=pick("normal","elite"),near=rand(0,15)})
        elseif p<.81 then
            local id=npc()
            if lives[id] then add{kind="life",life=lives[id],guid=("Creature-0-1-1-1-%d-%04X"):format(id,lives[id])} end
        elseif p<.85 then put{kind="dialog",src="npc",id=npc(),what=pick("gossip","quest","vendor")}
        elseif p<.89 then
            local q,rows={71,72,73,74},{}
            for j=1,rand(0,3) do rows[j]={quest=table.remove(q,rand(#q)),frequency=rand(0,1),repeatable=rand()<.5,trivial=rand()<.5} end
            put{kind="offer",src="npc",id=npcs[1],window=pick("gossip","greeting","detail"),rows=rows}
        elseif p<.91 then add{kind="gossip",src="npc",id=npcs[2],rows={{icon=rand(0,4)}}}
        elseif p<.94 then put{kind="kill",k=i,npc=npc(),group=0}
        elseif p<.95 then put({kind="dialog",src="object",id=rand(900,902),what="open"},3)
        elseif p<.96 then put({kind="loot",window=pick("herb","mine","open"),src="object",id=rand(900,902),k=i,group=0},3)
        elseif p<.97 then put({kind="progress",quest=71,objective=rand(1,2),have=rand(0,7),need=8},2)
        elseif p<.975 then
            local q,rows={71,72,73},{}
            for j=1,2 do rows[j]={quest=table.remove(q,rand(#q)),x=round(uniform(100,900),1000),y=round(uniform(100,900),1000),type=0} end
            add{kind="questmap",map=7,rows=rows}
        elseif p<.985 then add{kind="instance",type=pick("none","none","party"),id=0}
        else add{kind="layer",from=1,to=2} end
    end
    return t
end
local t=session(1000,"c1","login",201)
t=session(t+5,"c1","reload",201)
CUT=#EVENTS
session(t+3600,"c2","login",202)
if not INTERLEAVE then CUT=#EVENTS end
function answers()
    local s=C.Stores()
    local a={walked=CANON(C.Whole(7)),visited=CANON({s.visited,s.points}),book=CANON(BOOK)}
    table.sort(npcs)
    for _,id in ipairs(npcs) do if not a[id] then a[id]=CANON(T.Places(C.Facts(),7,C.Map(7),id)) end end
    return a
end
