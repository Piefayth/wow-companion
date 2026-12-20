local c = HarvestChecklist
local f, store = c.BookIndex, c.BookStore
local function resolved(entry)
    local p, pending = store.placeOf(entry, MAP)
    if pending then
        store.wake()
        drain()
        p, pending = store.placeOf(entry, MAP)
    end
    assert(not pending)
    return p
end
do
    local e = store.entry("npc", 900011)
    assert(not store.book.npcs[900011] and not resolved(e) and #store.othersAt(e, MAP) == 0)
end
local startHere = c.BookListModel.nearestAll().repair.here
f.search("test zone")
local oldQuery = assert(f.job)
store.onRecord({kind="unit", npc=900012, map=88}, 10, "tester")
assert(not store.entry("npc", 900012).unseen)

-- The catalogue is weak. Keep the synthetic entries whose revisions we follow
-- across retries, one replaced before the retry and one while it is running.
local function claim(map, ...)
    return {points={[map]={...}}, windows={}, offers={}, takes={}}
end
local apply = store.applyClaim
local before = apply("object", 990001, claim(1415, {x=901,y=300}))
apply("object", 990001, claim(99, {x=1,y=2}))
local during = apply("object", 990002, claim(1414, {x=125,y=10}, {x=350,y=30}))
store.applyClaim = function(kind, id, raw, prev, pause)
    if id ~= 990002 or not prev then return apply(kind, id, raw, prev, pause) end
    local function replace()
        apply(kind, id, claim(87, {x=1,y=1}))
        pause()
    end
    return apply(kind, id, raw, prev, replace)
end
for i=1,3 do
    STAGE, PUBLISHED, Q = i, 0, {}
    timer()
end
store.applyClaim = apply
collectgarbage("collect")

local objects = store.catalogue.objects
assert(objects[990001] == before and before.maps[99] and not before.maps[1415])
assert(objects[990002] == during and during.maps[87] and not during.maps[1414])
local e = store.entry("npc", 900011)
assert(c.LoadLog.pendingClaimZones == 0 and store.claimsMarked)
assert(e.maps[MAP] == 0 and not e.maps[1414] and e.claims.points[MAP] and c.Claims.Npc(900011).points[1414])
assert(resolved(e) and #store.othersAt(e, MAP) == 1)
assert(c.BookListModel.nearestAll().repair.here > startHere)
assert(f.job and f.job.text == "test zone" and (f.job ~= oldQuery or not f.job.m))
assert(f.ix.entries["npc:900011"].has.test and f.ix.entries["npc:900011"].has.zone)
local changed = store.entry("npc", 900012)
assert(changed.maps[88] == 10 and changed.maps[MAP] == 0 and changed.claims.points[MAP])
Q, PUBLISHED = {}, 0
timer()
assert(next(Q) == nil and PUBLISHED == 0)
