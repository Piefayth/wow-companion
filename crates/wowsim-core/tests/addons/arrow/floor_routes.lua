-- a height given wins over the polygon kept
local low = locate(x,y,6,LOW)
local roof = locate(x,y,46.22,ROOF,low)
locate(x,y,6,LOW,roof)
-- the gate's deck (25.2) over the ground (measured 12.98 and 9)
local DECK, GROUND = floorAt(1444.8,-4420,25.2), floorAt(1444.8,-4420,9)
assert(DECK ~= GROUND)
local under = {c=1,x=1444.8,y=-4420,z=9,a=1832,p=GROUND,dataset=dataset}
local deck = locate(1444.8,-4420,25.2,DECK,under)
local ground = locate(1444.8,-4420,12.980924425137,GROUND,deck)
locate(1444.8,-4420,25.2,DECK,ground)
local back = T.Locate(1,1444.8,-4420,9,deck)
assert(not back or back.p ~= deck.p)
local speed, kept = {run=7,swim=4.72}, {}
local function route(start, goal)
    goal.c,goal.x,goal.y = 1,x,y
    local j = T.Plan(start,goal,nil,speed,kept,"Horde")
    while not j.Step(function() return true end) do end
    return j.legs,j.reason
end
local function check(start,goal,p)
    local legs,reason = route(start,goal)
    assert(legs, tostring(reason) .. " from " .. start.p .. " to " .. p)
    local last = legs[#legs]
    local walk = last.walk
    assert(last.kind == "walk" and walk.endpoint.p == p and walk.endpoint.a == 1832)
    local cells = walk.corridor.cells
    assert(cells[1][1] == start.a*65536+start.p and cells[#cells][1] == 1832*65536+p)
    assert(walk.path[#walk.path].x == x and walk.path[#walk.path].y == y)
    assert(T.Arrived(legs,walk.endpoint) and not T.Arrived(legs,roof))
    return legs
end
local explicit = {c=1,x=x,y=y,a=1832,p=LOW,dataset=dataset}
for _,s in ipairs(starts) do
    local start = {c=1,x=s[1],y=s[2],a=1832,p=floorAt(s[1],s[2],s[3]),dataset=dataset}
    -- The XY alone gives no floor: all three decks planned, none chosen.
    -- The way ends where their ways part, or there are only the words.
    local words = T.UNKNOWN_FLOOR..": lowest or middle or highest"
    -- A guide's point, of no creature or thing, tells no more.
    for _,goal in ipairs({{},{point={}}}) do
        local legs,reason = route(start,goal)
        local split = legs and legs[#legs]
        assert(split and split.kind=="split" and split.name==words and not T.Arrived(legs,split.to)
            or not legs and reason==words,tostring(reason))
    end
    local a = check(start,{z=6},LOW)
    local b = check(start,{z=16.35},MID)
    check(start,{surfaces={explicit}},LOW)
    local missing,why=route(start,{surfaces={{z=17}}})
    assert(not missing and why==T.UNKNOWN_FLOOR)
    check(start,{surfaces={explicit,{c=1,x=x,y=y,z=16.35}}},a.seconds < b.seconds and LOW or MID)
end
local other,problem = T.Locate(1,1656.9699707031,-4425.3837890625)
assert(not other and problem == "floors", tostring(other and other.p or problem))
local legs = check(roof,{z=6},LOW)
assert(legs.seconds > 0 and not T.Arrived(legs,roof))
-- (Orgrimmar's arch and, since the bake splits a watershed region over itself, Thunder Bluff's inner spiral are
-- walked on the maps baked 2026-12-16: from the spiral's foot the way to its flight master is a walk, its
-- surveyed passage unused; the passages still crossed are narrow_passage_handoff's)
local spiral
for _,link in ipairs(T.Data.passages) do if link.stops[1].x==-1196.25 then spiral=link end end
local foot=spiral.stops[1]
local j=T.Plan({c=foot.c,x=foot.x,y=foot.y,z=foot.z},{c=1,x=T.Data.nodes[22].x,y=T.Data.nodes[22].y,z=T.Data.nodes[22].z},nil,{run=7,swim=4.72},{},"Horde")
while not j.Step(function() return true end) do end
assert(j.legs and #j.legs==1 and j.legs[1].kind=="walk",tostring(j.reason or j.legs and #j.legs))
local old = T.Maps[1]
local replacement = {}
for k,v in pairs(old) do if k ~= "dataset" then replacement[k] = v end end
T.Maps[1] = replacement
assert(not T.Arrived(legs,low))
while not T.Load(1,x,y,hold) do end
local stale,issue = route(locate(x,y,46.22,ROOF),{surfaces={explicit}})
assert(not stale and issue == "stale surface",tostring(issue))
