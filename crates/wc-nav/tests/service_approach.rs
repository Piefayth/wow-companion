//! Replay real shop visits and adversarial wall/deck scenes.

#[macro_use]
extern crate wc_tickets;

use std::path::PathBuf;

use wc_nav::geometry::TILE;
use wc_nav::harness;

fn checkout() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .to_path_buf()
}

const KARETH: &str = r##"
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
local held={}
while not T.Load(1,s.x,s.y,held) do end
-- the walk ends on the floor Kareth was measured on
local kareth=assert(T.Locate(1,s.x,s.y,s.z))
assert(e.a==kareth.a and e.p==kareth.p and not T.Arrived(legs,e))
assert(legs.seconds*7>300 and legs.seconds*7<320)
local raw,why=route(start,nil)
assert(not raw and why==T.UNKNOWN_FLOOR..": lower or upper",tostring(why))
local wide={x=s.x,y=s.y,z=s.z,ze=42,window=s.window}
assert(not route(start,{wide}))
local P=HarvestChecklist.Places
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
-- the walk ends on the floor at the window's measured height
local window=assert(T.Locate(1,s.window.x,s.window.y,6))
local de=direct[#direct].walk.endpoint
assert(de.a==window.a and de.p==window.p and T.Arrived(direct,de))
"##;

const CITY: &str = r##"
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
local function check(id,service,node)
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
    -- the walk ends on the floor at the service's measured height, or the flight master's fixed place's
    local place=node and T.Maps[from.c].places["n"..node]
    local z=l.surface.z or place and place[3]
    local held={}
    while not T.Load(from.c,e.x,e.y,held) do end
    local floor=assert(T.Locate(from.c,e.x,e.y,z),id)
    assert(e.a==floor.a and e.p==floor.p and not e.boundary and not T.Arrived(l,e),id)
    assert(l.surface.window.node==node)
    if id==3332 then
        -- the trainer's measured approach sees its window: the walk stops there (approachContact)
        assert(e.x==s[1].x and e.y==s[1].y and T.Sight(from.c,e,e.x,e.y,w.x,w.y) and l.surface.z==22.9)
    elseif id==3319 then
        assert(l.surface.z==7.7 and e.x==w.x and e.y==w.y)
    else
        assert(e.x==T.Data.nodes[node].x and e.y==T.Data.nodes[node].y)
    end
end
check(3332,"trainer")
check(3319,"merchant")
check(3310,"taxiNode",23)
check(4551,"taxiNode",11)
"##;

const SCENE: &str = r##"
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
    test(247,y,246,y,0,true)
    test(247,y,253,y,0,false)
    test(247,y,250,y,0,false)
    test(247,y,246,y,0,true)
    test(247,y+300,253,y+300,0,true)
    test(100,y,101,y,0,false)
    test(100,y,101,y,12,false)
    test(100,y/10,101,y/10,0,false,98,y/10)
    y=y+40
    test(100,y,101,y,0,true,98,y)
    test(100,y,101,y,12,true,98,y)
    test(100,y,101,y,0,false,72,y)
    test(100,y,101,y,0,false)
    test(247,y,253,y,0,false,246,y)
    test(145,y,146,y,12,false,143,y)
    T.Data.transfers[1]={kind="lift",seconds=5,stops={{c=1,x=105,y=y,z=0},{c=1,x=105,y=y,z=12}}}
    test(100,y,101,y,0,false,98,y)
    T.Data.transfers[1]=nil
    T.Data.passages[1]={stops={{c=1,x=105,y=y,z=0},{c=1,x=110,y=y,z=0}}}
    test(100,y,101,y,0,false,98,y)
    T.Data.passages[1]=nil
end
"##;

const STORE: &str = r##"
return function(path)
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
    assert(loadfile(path))()
    local Store=C.BookStore
    local v=assert(Store.visits({object=180451},1451))
    assert(#v==1 and v[1].c==1 and v[1].x==100-379 and v[1].y==200-517 and not v[1].z)
    mailbox.windows={}
    assert(not Store.visits({object=180451},1451))
end
"##;

#[test]
fn service_approach_replay_and_adversarial_scenes() {
    let root = checkout();
    let addon = root.join("addon");

    // 1. BookStore visits
    let store = harness::plan_replay_runtime(&root, 60.0).unwrap();
    for name in ["Harvest_Checklist/Grid.lua", "Harvest_Checklist/Places.lua"] {
        let bytes = std::fs::read(addon.join(name)).unwrap();
        store.load(&bytes).set_name(name).exec().unwrap();
    }
    let store_fn: mlua::Function = store.load(STORE).eval().unwrap();
    let book_store = addon.join("Harvest_Checklist/BookStore.lua");
    store_fn
        .call::<()>(book_store.to_string_lossy().to_string())
        .unwrap();

    // 2. Kareth + City NPCs
    let lua = harness::plan_replay_runtime(&root, 60.0).unwrap();
    lua.load("Harvest={}").exec().unwrap();
    for name in [
        "Harvest/Model.lua",
        "Harvest_Checklist/Grid.lua",
        "Harvest_Checklist/Sources.lua",
        "Harvest_Checklist/Records.lua",
        "Harvest_Checklist/Places.lua",
    ] {
        let bytes = std::fs::read(addon.join(name)).unwrap();
        lua.load(&bytes).set_name(name).exec().unwrap();
    }
    lua.load(harness::PLAN_REPLAY_READER).exec().unwrap();
    lua.load(KARETH).set_name("KARETH").exec().unwrap();
    lua.load(CITY).set_name("CITY").exec().unwrap();

    // 3. Adversarial 3200-check synthetic scene
    let mut terrain = harness::ground_default(0.0);
    terrain.extend(harness::slab(249.9, 250.1, -20.0, 300.0, 6.0, 0.0, false));
    terrain.extend(harness::ground(
        12.0,
        -20.0,
        150.0,
        -20.0,
        TILE + 20.0,
        16.0,
        0.0,
        0.0,
        None,
    ));
    let m = harness::one_scene(&root, terrain, vec![], &[]).unwrap();
    let scene_lua = harness::game(&root, &m, false).unwrap();
    scene_lua.load(SCENE).set_name("SCENE").exec().unwrap();
}
