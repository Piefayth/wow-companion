"""Player footsteps are not NPC heights. Replay a real shop visit, then adversarial wall and deck scenes.

    python -I tools/guard.py tools/test_service_approach.py [--journal]

The optional census checks endpoints, not end-to-end routes or coverage of every NPC.
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import plan_replay
import harness_walk as walk


KARETH = """
local head="0 session schema=29 time=100 start=login nameplateMaxDistance=45 nameplateShowAll=1 nameplateShowEnemies=1 nameplateShowFriendlyNpcs=1 nameplateShowEnemyMinus=1 nameplateShowOffscreen=1"
local edge="383 edge near 3331 28 15 0 0 1454 451.642 553.518 219120347 1 . 0 0 0 -1 0 8 1"
local at="383 at 1454 452.433 554.462 - 5.9 0.09 - 2176 219120549 105 0 0 0 1 45.000000 1 1 1 1 1 0 - -"
local unit="387 unit target 3331 30 normal 5 1454 454.807 558.189 0 0 15 0 5 2 1 1 - - 7 0 - 0 0 -1 28"
local shop="387 dialog merchant n3331 1454 454.807 558.189 28"
local function fold(a,b,c,d,gap)
    local f,read=reader()
    read(table.concat({head,a,b,gap or "",c,d},string.char(10)))
    return f
end
local function get(f) return surfaces(f,3331,1454,"merchant") end
local f=fold(edge,at,unit,shop)
local list=assert(get(f))
assert(not surfaces(f,3331,1454,"bank") and not surfaces(f,3331,1454,nil,2177))
local s=list[1]
assert(not surfaces(f,3331,1454,"repair"))
local repair=assert(surfaces(f,3331,1454,"repair",2176,true))
assert(#repair==1 and repair[1].window and repair[1].z==s.z)
assert(not surfaces(f,3331,1454,"repair",2177,true))
assert(not surfaces(f,3319,1454,"repair",2176,true))
assert(#list==1 and s.z==5.9 and math.abs(s.ze-.145)<1e-8 and s.ms==219120549)
assert(math.abs(s.x-1755.2241)<.001 and math.abs(s.window.x-1751.738)<.001)
assert(math.abs(s.window.entryX-1756.10726)<.001)
local within=assert(get(fold(edge:gsub("near","in"),at,unit,shop)))
assert(within[1].window.entryY==s.window.entryY)
for _,bad in ipairs({edge:gsub(" 15 "," 9 "),edge:gsub("near","out"),edge:gsub(" 28 "," 29 "),
                       edge:gsub("0 8 1","1 8 1"),""}) do assert(not get(fold(bad,at,unit,shop))) end
for _,bad in ipairs({at:gsub("5.9 0.09","- -"),at:gsub("105 0 0 0","105 0 0 1"),
                       at:gsub(" %- 5.9"," ghost 5.9"),""}) do assert(not get(fold(edge,bad,unit,shop))) end
for _,gap in ipairs({"385 layer", "385 instance", "385 session time=101 schema=29 start=reload",
                      edge:gsub("near","out"), at:gsub("2176","2177"),""}) do
    if gap~="" then assert(not get(fold(edge,at,unit,shop,gap)),gap) end
end
assert(not get(fold(edge,at,"",shop)))
assert(not get(fold(edge,at,unit:gsub("558.189","558.2"),shop)))
assert(not get(fold(edge,at,unit,shop:gsub("3331","3332"),"")))
local T,cache=WC.Travel,{}
local function route(from,options)
    local j=T.Plan(from,{c=1,x=s.window.x,y=s.window.y,surfaces=options},nil,{run=7,swim=4.72},cache,"Horde")
    local i=0
    while not j.Step(function() i=i+1 return i%17~=0 end) do end
    return j.legs,j.reason
end
aboveKareth={c=1,x=s.x,y=s.y,z=46.348}
local start=aboveKareth
local legs=assert(route(start,list))
local repairLegs=assert(route(start,repair))
assert(not T.Arrived(repairLegs,repairLegs[#repairLegs].walk.endpoint))
local e=legs[#legs].walk.endpoint
assert(e.a==1832 and e.p==5364 and not T.Arrived(legs,e))
assert(legs.seconds*7>300 and legs.seconds*7<320)
-- The window's XY alone gives no floor: every deck is planned, none chosen.
-- Directly above the shop the ways to its decks part at once: words, no way.
local raw,why=route(start,nil)
assert(not raw and why==T.UNKNOWN_FLOOR..": lower or upper",tostring(why))
local wide={x=s.x,y=s.y,z=s.z,ze=42,window=s.window}
assert(not route(start,{wide}))
local P=HarvestChecklist.Places
-- EG Link object 180451 reports a mailbox visit, with no floor or confirmed arrival.
local mailbox={windows={mailInfo=true},points={[1451]={{x=517,y=379}}}}
local c,_,top,left,width,height=unpack(maps[1451])
local visits=assert(P.Visits(mailbox,1451,c,top,left,{w=width,h=height}))
local v=visits[1]
assert(#visits==1 and v.c==c and not v.z)
local mail=T.Plan({c=c,x=v.x,y=v.y},{c=c,x=v.x,y=v.y,visits=visits},nil,{run=7,swim=4.72},{})
while not mail.Step(function() return true end) do end
assert(mail.legs and not T.Arrived(mail.legs,mail.legs[#mail.legs].walk.endpoint))
P.Add(f,{kind="interaction",src="npc",id=3331,map=1454,inst=1,art=2176,what="merchant",
         north=s.window.x,west=s.window.y,z=6,ze=.1},500,100,45)
local exact=get(f)
assert(#exact==1 and not exact[1].window)
assert(surfaces(f,3331,1454,"repair",2176,true)[1].window)
local direct=assert(route(start,exact))
assert(direct[#direct].walk.endpoint.p==5223 and T.Arrived(direct,direct[#direct].walk.endpoint))
return legs.seconds*7
"""

CITY = """
local f,read=reader()
read([[0 session schema=29 time=100 start=login
198 edge near 3319 146 15 0 0 1454 556.667 736.144 188480885 0.98 2893:1,5185:1 0 0 0 -1 0 8 1
198 at 1454 556.6 736.251 - 8 0.23 - 2176
198 unit target 3319 30 normal 6 1454 559.462 730.045 0 0 15 0 5 3 1 1 - - 7 0 - 0 0 -1 146
199 dialog merchant n3319 1454 559.462 730.045 146
199 at 1454 559.462 730.045 - 7.7 0.05 - 2176
337 flight n4551 11 1458 634.824 483.488 .
408 flight n3310 23 1454 452.233 638.588 .
472 edge near 3332 42 15 0 0 1454 704.347 295.937 1802839084 1 2893:1,5185:1 0 0 0 -1 0 8 1
472 at 1454 703.203 294.611 - 22.9 0.48 - 2176
473 at 1454 699.718 289.108 - 23.6 0.38 - 2176
475 unit target 3332 35 normal 6 1454 696.72 290.43 0 0 15 0 5 2 1 1 - - 7 0 - 0 0 -1 42
475 dialog gossip n3332 1454 696.72 290.43 42
476 dialog trainer n3332 1454 696.72 290.43 42
]])
local T,cache=WC.Travel,{}
local function check(id,service,poly,node)
    local map=id==4551 and 1458 or 1454
    local from=map==1458 and {c=0,x=1566.5,y=265,z=-42.5} or aboveKareth
    local s=assert(surfaces(f,id,map,service),id)
    assert(not surfaces(f,id,map,"bank"))
    local w=s[1].window
    local j=T.Plan(from,{c=from.c,x=w.x,y=w.y,surfaces=s},nil,{run=7,swim=4.72},cache,"Horde")
    local tick=0
    while not j.Step(function() tick=tick+1 return tick%17~=0 end) do end
    local l=assert(j.legs,j.reason)
    local e=l[#l].walk.endpoint
    assert(e.p==poly and not e.boundary and not T.Arrived(l,e),id)
    assert(l.surface.window.node==node)
    if id==3332 then
        local crossed
        for _,leg in ipairs(l) do if leg.kind=="passage" then crossed=true end end
        assert(crossed and e.x==w.x and e.y==w.y and l.surface.z==22.9)
    elseif id==3319 then
        assert(l.surface.z==7.7 and e.x==w.x and e.y==w.y)
    else
        assert(e.x==T.Data.nodes[node].x and e.y==T.Data.nodes[node].y)
    end
end
check(3332,"trainer",8021)
check(3319,"merchant",6485)
check(3310,"taxiNode",3423,23)
check(4551,"taxiNode",4560,11)
"""

SCENE = """
local T, cache=WC.Travel,{}
local function test(x,y,tx,ty,z,expect,entryX,entryY)
    local s={c=1,x=x,y=y,z=z,ze=.1,window={x=tx,y=ty,span=23.2,entryX=entryX,entryY=entryY}}
    local j=T.Plan({c=1,x=x-1,y=y,z=z},{c=1,x=tx,y=ty,surfaces={s}},nil,{run=7,swim=4.72},cache,"test")
    while not j.Step(function() return true end) do end
    assert((j.legs~=nil)==expect,table.concat({x,y,tx,ty,z,tostring(entryX),tostring(j.reason)},","))
    if expect then
        local e=j.legs[#j.legs].walk.endpoint
        assert(e.x==x and e.y==y and not T.Arrived(j.legs,e))
    end
end
for i=1,200 do
    local y=20+i*.731
    -- Reuse the same start and measured endpoint, change only the window.
    test(247,y,246,y,0,true)
    test(247,y,253,y,0,false)
    test(247,y,250,y,0,false)
    test(247,y,246,y,0,true)
    test(247,y+300,253,y+300,0,true)
    test(100,y,101,y,0,false)
    test(100,y,101,y,12,false)
    -- Another tile would be needed to exclude an alternate path across the seam.
    test(100,y/10,101,y/10,0,false,98,y/10)
    y=y+40
    test(100,y,101,y,0,true,98,y)
    test(100,y,101,y,12,true,98,y)
    test(100,y,101,y,0,false,72,y)
    test(100,y,101,y,0,false)
    test(247,y,253,y,0,false,246,y)
    -- Close enough to walk off the upper edge and back underneath.
    test(145,y,146,y,12,false,143,y)
    T.Data.transfers[1]={kind="lift",seconds=5,stops={{c=1,x=105,y=y,z=0},{c=1,x=105,y=y,z=12}}}
    test(100,y,101,y,0,false,98,y)
    T.Data.transfers[1]=nil
        T.Data.passages[1]={stops={{c=1,x=105,y=y,z=0},{c=1,x=110,y=y,z=0}}}
        test(100,y,101,y,0,false,98,y)
        T.Data.passages[1]=nil
end
"""

STORE = """
local C=HarvestChecklist
local mailbox={windows={mailInfo=true},points={[1451]={{x=517,y=379}}}}
C.Claims={Object=function(id) return id==180451 and mailbox or nil end,Npc=function() end}
C.Book={Facts=function() return {} end,Apart=function() return {} end,RecordKinds=function() return {} end}
C.Game={MapOrigin=function() return 1,100,200 end}
C.Map=function() return {w=1000,h=1000} end
local function noop() end
C.BookFormat,C.BookIndex,C.LoadLog,C.Fused={},{install=noop,subscribe=noop},{},{Header=noop}
C.OnRecord,C.ReadWatched,C.OnNpcChanged,C.Kept,C.OnSeen,C.OnReset,WC.KeptEvents=noop,noop,noop,noop,noop,noop,noop
WC.Module=function() return {On=noop} end
assert(loadfile(...))()
local Store=C.BookStore
-- A thing's reports are its visits because it has a recorded window, whoever asks (a service pick or its own
-- page: no service named); a claim with no window has none.
local v=assert(Store.visits({object=180451},1451))
assert(#v==1 and v[1].c==1 and v[1].x==100-379 and v[1].y==200-517 and not v[1].z)
mailbox.windows={}
assert(not Store.visits({object=180451},1451))
"""


def main():
    store = plan_replay.runtime(60)
    for name in ("Harvest_Checklist/Grid", "Harvest_Checklist/Places"):
        store.execute(Path(plan_replay.ADDON, name + ".lua").read_text(encoding="utf8"))
    store.execute(STORE, str(Path(plan_replay.ADDON, "Harvest_Checklist/BookStore.lua")))
    print("A thing's reported positions are its visits by its own recorded window, whoever asks")
    lua = plan_replay.runtime(60)
    lua.execute("Harvest={}")
    for name in ("Harvest/Model", "Harvest_Checklist/Grid", "Harvest_Checklist/Sources",
                 "Harvest_Checklist/Records", "Harvest_Checklist/Places"):
        lua.execute(Path(plan_replay.ADDON, name + ".lua").read_text(encoding="utf8"))
    lua.execute(plan_replay.READER)
    print("Kareth from directly above: %.2f yd, no arrival; exact window supersedes" % lua.execute(KARETH))
    lua.execute(CITY)
    print("Lumak, Sana, Doras, Michael Garrett: full routes to the expected floors, no false arrival")
    t = walk
    terrain = t.ground() + t.slab(249.9, 250.1, -20, 300, 6, 0, under=False) + t.ground(12, x1=150)
    walk.game(t.one(terrain), arrow=False).execute(SCENE)
    print("3200 checks: open floor, thin wall, unmapped seam, stacked decks, drops, lifts, passages, cache reuse")
    if "--journal" in sys.argv:
        import harvest
        lua.execute("F,read=reader()")
        for chunk in harvest.journal()[1]:
            lua.globals().read(chunk)
        print(lua.execute(CENSUS))


CENSUS = """
local T=WC.Travel
local ids,ok,seen,accepted={},{},0,0
local routes,cache={},{}
for id,list in pairs(F.interactions) do
    local visited={}
    for _,r in ipairs(list) do
        if maps[r.map] and not visited[r.map] then
            visited[r.map]=true
            local options=surfaces(F,id,r.map) or {}
            for _,s in ipairs(options) do
                if s.window then
                    ids[id],seen=true,seen+1
                    local start={c=s.c,x=s.x,y=s.y,z=s.z,ze=s.ze,key="start"}
                    s.key,s.interaction="goal",true
                    local j=T.Approach({start,s},function() end,{})
                    local done,point
                    repeat done,point=j() until done
                    if point then
                        ok[id],accepted=true,accepted+1
                        if r.map==1454 then
                            local w=s.window
                            s.window={x=w.x,y=w.y,span=w.span}
                            local control=T.Approach({start,s},function() end,{})
                            repeat done,point=control() until done
                            s.window=w
                            if not point then routes[id]=options end
                        end
                    end
                end
            end
        end
    end
end
local function count(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local rejected={}
for id in pairs(ids) do if not ok[id] then rejected[#rejected+1]=id end end
table.sort(rejected)
-- From the upper level above Kareth, replay the full planner for Orgrimmar
-- visits that needed the local floor test. Don't count a boundary as success.
local finished={}
for id,options in pairs(routes) do
    local w=options[1].window
    local j=T.Plan(aboveKareth,{c=1,x=w.x,y=w.y,surfaces=options},nil,{run=7,swim=4.72},cache,"Horde")
    local tick=0
    while not j.Step(function() tick=tick+1 return tick%17~=0 end) do end
    if j.legs then
        local legs=j.legs
        local e=legs[#legs].walk.endpoint
        local s=legs.surface
        local to=legs[#legs].to
        assert((e.x==s.x and e.y==s.y) or
               (e.x==s.window.x and e.y==s.window.y and e.a==to.a and e.p==to.p))
        assert(not e.boundary and not T.Arrived(legs,e))
        finished[#finished+1]=id
    end
end
table.sort(finished)
print(("Full Orgrimmar plans: %d/%d to recorded approaches: %s"):format(#finished,count(routes),table.concat(finished,", ")))
return ("%d/%d footsteps for %d/%d NPCs, five maps, direct fixes excluded; rejected: %s"):format(
    accepted,seen,count(ok),count(ids),table.concat(rejected,", "))
"""

if __name__ == "__main__":
    main()
