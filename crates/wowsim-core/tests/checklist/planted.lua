local head = {kind="session", install="A", time=1000, schema=Harvest.Model.Schema.version, character="c1", class=1, race=2, faction="Horde",
            level=10, events={}, nameplateMaxDistance="45", nameplateShowFriendlyNpcs="1", nameplateShowEnemies="1",
            nameplateShowEnemyMinus="1", nameplateShowAll="1", nameplateShowOffscreen="1"}

local function calm(t)
    t.tap, t.combat, t.target, t.threat = false,false,false,-1
    return t
end
local function sighted(n,x,y,reaction,attack,fields)
    local t=calm(fields or {})
    t.kind,t.via,t.npc,t.level,t.class,t.reaction,t.map,t.x,t.y,t.attack="unit","plate",n,5,"normal",reaction or 5,MAP,x,y,attack or false
    return t
end
local wares={}
for i=0,29 do
    local r={item=200+i,price=5+i,stack=i==0 and 5 or 1, stock=-1, usable=true}
    if i==1 then r.purchasable,r.queststart=false,true end
    wares[i+1]=r
end
local function sample(i,x,y)
    local t={kind="at",map=MAP,x=x,y=y,sample=i,eligible=true,complete=true,loading=false,
        rows={calm{npc=4,life=40,near=9,dead=false,mine=false}}}
    for k,v in pairs(head) do if k:match("^nameplate") then t[k]=v end end
    return t
end
local recs = {
        {kind="dialog", what="gossip", src="npc", id=1, map=MAP, x=300, y=300},
        {kind="dialog", what="gossip", src="npc", id=2, map=MAP, x=700, y=300},
        {kind="dialog", what="banker", src="npc", id=2, map=MAP, x=700, y=300},
        sighted(3, 300, 700,nil,nil,{ctype=7, uclass=1, pvp=true}), sighted(4, 700, 700,nil,nil,{ctype=99, uclass=99}),
        sighted(6, 150, 500, 2, true,{ctype=10}),
        calm{kind="edge", edge="in", npc=4, life=40, near=9, dead=false, loading=false, map=MAP, x=700, y=700, ms=0},
        sample(1,700,700),sample(2,701,700),sample(3,700,701),
        {kind="offer", src="npc", id=1, window="gossip", rows={}},
        {kind="done", base=true, add="1"},
        {kind="log", rows={{quest=3, state="ready"}}},
        {kind="offer", src="npc", id=2, window="gossip", rows={{quest=5, state="offer", frequency=1, repeatable=true, trivial=true}}},
        {kind="handin", src="npc", id=2, quest=1, items={[104]=3}, rewards={[105]=1}, choices={[106]=1, [107]=2},
         currencies={[5]=2}, coin=150, xp=900, spells="900", skill=5},
        {kind="turnin", quest=1, xp=950, coin=160},
        calm{kind="unit", via="target", npc=3, level=5, class="normal", reaction=5, map=MAP, x=300, y=700, related=true, quests="3"},
        {kind="progress", quest=3, objective=1, have=2, need=8, map=MAP, x=310, y=690},
        {kind="progress", quest=3, objective=2, have=1, need=4, map=MAP, x=600, y=200},
        {kind="questmap", map=MAP, rows={{quest=3, x=320, y=680, type=0}}},
        {kind="questline", map=MAP, rows={{quest=5, line=77, x=700, y=300}, {quest=6, line=88, x=710, y=300}}},
        {kind="offer", src="npc", id=2, window="quest", rows={{quest=3, state="ready"}}},
        {kind="unit", via="plate", npc=50, level=5, class="normal", reaction=5, map=MAP, x=500, y=500},
        {kind="events", events={[141]=235469}},
        {kind="dialog", what="gossip", src="npc", id=60, map=MAP, x=560, y=440},
        {kind="dialog", what="open", src="object", id=61, map=MAP, x=562, y=440},
        {kind="events", events={}},
        {kind="at", map=MAP, x=560, y=441},
        {kind="at", map=MAP, x=500, y=500},
        {kind="loot", window="mine", src="object", id=31, map=MAP, x=480, y=460, items={[104]=2}},
        {kind="dialog", what="merchant", src="npc", id=8, map=MAP, x=520, y=520},
        {kind="vendor", npc=8, map=MAP, x=520, y=520, reaction=5,
         rows=wares},
        {kind="life", life=1, npc=7, guid="Creature-0-1-1-1-7-000000000A"},
        {kind="life", life=3, npc=7, guid="Creature-0-1-1-1-7-000000000C"},
        {kind="life", life=2, npc=7, guid="Creature-0-1-1-1-7-000000000B"},
        sighted(7, 250, 300, 2, true),
        {kind="trainer", npc=9, map=77, x=500, y=500, filtered=true, reaction=5, type=2,
         rows={{spell=7731, cost=10, level=5, state="available"}}},
        {kind="trainer", npc=15, map=MAP, x=660, y=660, reaction=5, type=2,
         rows={{spell=7620, cost=10, level=5, state="available"}}},
        {kind="trainer", npc=16, map=MAP, x=680, y=680, reaction=5, type=0,
         rows={{spell=818, cost=10, level=5, state="available"}}},
        {kind="trainer", npc=14, map=MAP, x=640, y=640, reaction=5,
         rows={{spell=901, cost=10, level=5, state="available"}}},
        sighted(12, 450, 450),
        {kind="dialog", what="gossip", src="npc", id=13, map=MAP, x=150, y=850},
        {kind="dialog", what="gossip", src="npc", id=13, map=MAP, x=850, y=150},
}
for _,p in ipairs({{1,200,200},{2,200,400},{1,300,200},{2,300,400},{3,700,300}}) do
    recs[#recs+1]=calm{kind="edge",edge="near",npc=7,life=p[1],near=15,speed=p[1]<3 and 2 or 0,
        dead=false,loading=false,map=MAP,x=p[2],y=p[3],ms=0}
end
local lines={Harvest.Model.Line(head,0)}
for i,r in ipairs(recs) do lines[i+1]=Harvest.Model.Line(r,i) end
chunks, NOW, WEST = {table.concat(lines,"\n")},1010+#recs,0.2
WALK = {
            HasGround = function() return true end,
            Ground = function(inst, x, y)
                local C, T = 64, HarvestChecklist.Grid.TILE
                return string.rep("\1", C * C), x - T / 2, y - T / 2, T / C, C, string.rep("\0", C * C)
            end,
            Reach = function() return { got = {}, Step = function() return true end } end }
