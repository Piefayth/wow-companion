local C = HarvestChecklist
local R, S, L, P, M = C.Game, C.BookStore, C.BookListModel, C.BookPlaces, Harvest.Model
local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
local origMapInfo, origMap = R.MapInfo, C.Map
R.MapInfo = function(id)
    if id == MAP or id == NEIGHBOUR then return { mapID = id, mapType = 3, name = "Zone " .. id } end
    return origMapInfo(id)
end
C.Map = function(id)
    if id == MAP or id == NEIGHBOUR then return mapDim end
    return origMap(id)
end
local curMap = MAP
R.PlayerMap = function() return curMap end
R.PlayerPlace = function() return 0.5, 0.5 end
R.PlayerFaction = function() return "Horde" end

-- Append a second zone (NEIGHBOUR) with a vendor and creature sighting to the planted journal chunk.
local z1, z2 = MAP, NEIGHBOUR
local extra = {
    M.Line({ kind = "at", map = z2, x = 480, y = 520 }, 500),
    M.Line({ kind = "dialog", what = "merchant", src = "npc", id = 72003, map = z2, x = 480, y = 520 }, 502),
    M.Line({ kind = "vendor", npc = 72003, map = z2, x = 480, y = 520, rows = { { item = 159, price = 5 } } }, 502),
    M.Line({ kind = "dialog", what = "gossip", src = "npc", id = 72004, map = z2, x = 700, y = 500 }, 505),
    M.Line({ kind = "unit", via = "plate", npc = 72004, map = z2, x = 700, y = 500, class = "normal",
        dead = false, combat = false, threat = -1, tap = false, mine = false, level = 10, reaction = 4, attack = true }, 505),
}
HarvestDB.chunks[HarvestDB.seq] = HarvestDB.chunks[HarvestDB.seq] .. "\n" .. table.concat(extra, "\n")

-- Finish journal read with Compendium tab closed -> claims + current zone prewarm run in tier-3 background slices.
local solvesBefore = S.solves
C.Read()
for i = 1, 800 do
    TICK(.05, true)
    for _, j in pairs(S.jobs) do
        if j.askers and j.askers.zone and not next(j.askers, next(j.askers)) then
            assert((j.parked and j.tier == nil or j.tier == S.RANK.zone) and not j.combat,
                "zone prewarm job ran outside tier-3 background: " .. tostring(j.key) .. " tier=" .. tostring(j.tier))
        end
    end
    if S.mapsReady() and S.during and S.during.warmed then break end
end
assert(S.mapsReady(), "claims did not finish in background")
assert(S.warmedMap == z1 and S.during and S.during.warmed, "current zone did not prewarm in background")
assert(S.solves > solvesBefore, "expected current zone places solved in background, solves=" .. S.solves)
assert(not S.places["72003:" .. z2] and not S.places["72004:" .. z2], "unrelated zone 2 should not prewarm")

-- First open of Services, Home, and current zone must open ready with zero additional solves
-- even after a full GC (proving "zone" prewarm retains current-zone geometry across GC).
local solvesAfterWarm1 = S.solves
local warmedBeforeGC = {}
S.eachWarmedPlace(function(e, p) warmedBeforeGC[C.BookFormat.keyOf(e)] = p.rank end)
assert(next(warmedBeforeGC), "expected warmed places on z1")
local z1PlacesBefore = {}
for k, v in pairs(S.places) do
    if k:match(":" .. z1 .. "$") and v then z1PlacesBefore[k] = true end
end
assert(next(z1PlacesBefore), "expected z1 weak places after prewarm")
collectgarbage("collect")
collectgarbage("collect")
for k in pairs(z1PlacesBefore) do
    assert(S.places[k] ~= nil, "zone prewarm did not retain weak place across GC: " .. k)
end
local warmedAfterGC = {}
S.eachWarmedPlace(function(e, p) warmedAfterGC[C.BookFormat.keyOf(e)] = p.rank end)
for k, r in pairs(warmedBeforeGC) do
    assert(warmedAfterGC[k] == r, "eachWarmedPlace changed after GC for " .. k)
end
local reader = S.mount(function() end)
local svc = S.read(reader, L.of, { place = P.list("services", nil, "Services") })
assert(not svc.waiting and not next(reader.awaited), "Services was not ready after prewarm + GC")
local zone = S.read(reader, L.of, { place = P.list("zone", z1, "Zone " .. z1) })
assert(not zone.waiting and not next(reader.awaited), "Current zone was not ready after prewarm + GC")
local home = S.read(reader, L.homeItems, { place = P.home() }, false)
assert(not home.waiting and not next(reader.awaited), "Home was not ready after prewarm + GC")
assert(S.solves == solvesAfterWarm1, "First open triggered extra solves: " .. (S.solves - solvesAfterWarm1))
svc, zone, home = nil, nil, nil
reader.close()

-- Zone change -> cancels old zone retention and prewarms new zone in background slices.
curMap = z2
S.wake()
assert(S.warmedMap == z2 and S.during and not S.during.warmed)
for i = 1, 800 do
    TICK(.05, true)
    if S.during and S.during.warmed then break end
end
assert(S.warmedMap == z2 and S.during and S.during.warmed, "zone 2 did not prewarm after zone change")
assert(S.places["72003:" .. z2] and S.places["72004:" .. z2],
    ("zone 2 places missing: p3=%s p4=%s ev3=%s ev4=%s book3=%s row3=%s"):format(
        tostring(S.places["72003:" .. z2]), tostring(S.places["72004:" .. z2]),
        tostring(C.Places.EvidenceRev(C.Facts(), 72003, z2)), tostring(C.Places.EvidenceRev(C.Facts(), 72004, z2)),
        tostring(S.book.npcs[72003]), tostring(S.during.rows["npc:72003"])))

local solvesAfterWarm2 = S.solves
reader = S.mount(function() end)
local svc2 = S.read(reader, L.of, { place = P.list("services", nil, "Services") })
assert(not svc2.waiting and not next(reader.awaited), "Services not ready after zone change")
local vendor2Found = false
for _, it in ipairs(svc2.items) do
    if it.key == "pick:vendor" and it.e and it.e.npc == 72003 then vendor2Found = true end
end
assert(vendor2Found, "Services did not show zone 2 prewarmed vendor")
local zone2 = S.read(reader, L.of, { place = P.list("zone", z2, "Zone " .. z2) })
assert(not zone2.waiting and not next(reader.awaited), "Zone 2 not ready after zone change")
assert(S.solves == solvesAfterWarm2, "Zone 2 first open triggered extra solves")
svc2, zone2 = nil, nil
reader.close()

-- Full GC after zone change: z2 survives under "zone", z1 weak geometry is freed while z1 answers stay.
collectgarbage("collect")
collectgarbage("collect")
assert(S.places["72003:" .. z2] and S.places["72004:" .. z2], "zone 2 prewarm did not survive GC")
for k in pairs(z1PlacesBefore) do
    assert(S.places[k] == nil, "old zone 1 weak geometry was not released on zone change: " .. k)
    assert(S.answers["place:npc:" .. k] ~= nil, "old zone 1 compact answer was lost on GC: " .. k)
end
