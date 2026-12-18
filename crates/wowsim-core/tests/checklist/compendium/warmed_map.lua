local C = HarvestChecklist
local S, FX, B, T = C.BookStore, C.BookIndex, C.Book, C.Places
local nav, api = PROVIDED.nav, PROVIDED.compendium
local use = WC.Use
WC.Use = function(k) if k == "compendium" then return api end return use(k) end
local AWAY = 1453
C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
C.Game.MapInfo = C_Map.GetMapInfo
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
C.Game.PlayerFaction = function() return "Alliance" end
C.Read()
for i = 1, 200 do TICK(.05, true); if S.mapsReady() and S.during and S.during.warmed then break end end
assert(S.mapsReady() and S.warmedMap and S.warmedMap ~= AWAY)
local HERE = S.warmedMap

-- Player stands on HERE at (0.10, 0.10) = (100, 100) yd so B.Ground/B.Place measure player-relative boundary points.
C_Map.GetBestMapForUnit = function() return HERE end
C_Map.GetPlayerMapPosition = function(map) if map == HERE then return { x = 0.10, y = 0.10 } end end
local px, py = 100, 100

local LABELS = {
    [99121] = "WarmedArea Wolf",
    [99122] = "WarmedMover Stag",
    [99123] = "WarmedPacked Bear",
    [99124] = "WarmedSpot Guard",
}
local origLabel = C.NpcLabel
C.NpcLabel = function(id, cl, raw)
    if LABELS[id] then return LABELS[id] end
    return origLabel(id, cl, raw)
end

local syntheticClaims = {}
local function addMap(e, map)
    e.maps[map] = 100
    FX.project(e)
    FX.projectMaps(e)
end

-- Enable trusted plates in C.Facts() so edge sightings produce area / moving shapes.
T.Add(C.Facts(), {
    kind = "session", schema = 31, start = "login", install = "A",
    nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
    nameplateShowAll = "1", nameplateShowEnemyMinus = "1",
    nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
}, 50, 1, 45)

-- 1) Habitat on HERE (planted bug: player at (0.10,0.10), zone release + GC moved nav.find 421.45 -> 427.13 yd)
local habClaim = {
    name = "WarmedHabitat Ore", windows = {}, offers = {}, takes = {},
    died = { [HERE] = { { x = 420, y = 440 }, { x = 460, y = 450 } } },
}
syntheticClaims[#syntheticClaims + 1] = habClaim
local habObj = B.blank(nil, 99120)
habObj.maps[HERE] = 100
S.book.objects[99120] = habObj
C.Claims.cache.object[99120] = habClaim
local eHab = S.applyClaim("object", 99120, habClaim)
addMap(eHab, HERE)

-- 2) Personal live area NPC on HERE (range sighting, no spot)
local areaNpc = B.blank(99121)
areaNpc.maps[HERE] = 100
S.book.npcs[99121] = areaNpc
FX.project(areaNpc)
T.Add(C.Facts(), {
    kind = "edge", edge = "in", loading = false, dead = false, npc = 99121, life = 101,
    map = HERE, x = 500, y = 400, near = 9, combat = false, threat = -1, tap = false, mine = false, speed = 0,
}, 100, 1, 45)

-- 3) Personal live moving NPC on HERE (with tiers)
local moverNpc = B.blank(99122)
moverNpc.maps[HERE] = 100
S.book.npcs[99122] = moverNpc
FX.project(moverNpc)
T.Add(C.Facts(), {
    kind = "edge", edge = "in", loading = false, dead = false, npc = 99122, life = 201,
    map = HERE, x = 350, y = 300, near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 3,
}, 101, 1, 45)
T.Add(C.Facts(), {
    kind = "edge", edge = "in", loading = false, dead = false, npc = 99122, life = 201,
    map = HERE, x = 410, y = 320, near = 15, combat = false, threat = -1, tap = false, mine = false, speed = 3,
}, 102, 1, 45)

-- 4) Packed moving NPC on HERE
local packedHeader = {
    npc = 99123, ui = HERE, source = "mine",
    stationary = false, pins = {},
    meta = { motion = "speed", origin = "packed" },
    map = { nx = 250, ny = 250, exposure = "" },
}
local fakePack = { entries = { ["99123:" .. HERE] = true } }
local origLookup, origHeader, origGround = C.Fused.Lookup, C.Fused.Header, C.Fused.Ground
C.Fused.Lookup = function(id, map)
    if id == 99123 and map == HERE then return fakePack, "99123:" .. HERE, "mine" end
    return origLookup(id, map)
end
C.Fused.Header = function(id, map)
    if id == 99123 and map == HERE then return packedHeader end
    return origHeader(id, map)
end
C.Fused.Ground = function(id, map, facts, m, paced)
    if id == 99123 and map == HERE then return C.Grid.BoxShape(320, 340, 380, 400) end
    return origGround(id, map, facts, m, paced)
end
local packedNpc = B.blank(99123)
packedNpc.maps[HERE] = 100
S.book.npcs[99123] = packedNpc
FX.project(packedNpc)
FX.packedMaps[99123] = { [HERE] = true }
local ePacked = S.entry("npc", 99123)
FX.projectMaps(ePacked)

-- 5) Personal direct-window spot NPC on HERE
local spotNpc = B.blank(99124)
spotNpc.maps[HERE] = 100
S.book.npcs[99124] = spotNpc
FX.project(spotNpc)
T.Add(C.Facts(), {
    kind = "interaction", src = "npc", id = 99124, what = "merchant", map = HERE, art = 2169,
    x = 260, y = 310, inst = C.Game.MapOrigin(HERE), north = 31, west = 26, z = 10, ze = .1,
}, 105, 1)

-- 6) Multi-window claim object on HERE
local claimHere = {
    name = "WarmedClaim Box", windows = {}, offers = {}, takes = {},
    points = { [HERE] = { { x = 220, y = 260 }, { x = 232, y = 264 } } },
}
syntheticClaims[#syntheticClaims + 1] = claimHere
local claimObj = B.blank(nil, 99125)
claimObj.maps[HERE] = 100
S.book.objects[99125] = claimObj
C.Claims.cache.object[99125] = claimHere
local eClaim = S.applyClaim("object", 99125, claimHere)
addMap(eClaim, HERE)

-- Re-prewarm HERE so "zone" holds weak drawing geometry for every warmed entity.
FX.resetPostings()
S.during.warmed = false
for _ = 1, 200 do
    S.wake()
    TICK(.05, true)
    if S.during and S.during.warmed then break end
end
assert(S.during and S.during.warmed, "HERE did not re-warm")

local function settle()
    S.sliceEnd = math.huge
    for _ = 1, 200 do
        if not next(S.jobs) then break end
        for _, j in pairs(S.jobs) do S.resolve(j) end
        TICK(.05, true)
    end
end

local function fmtSpot(s)
    if not s then return "none" end
    return ("%s:%.6f:%.6f:%s"):format(
        tostring(s.locationKind), s.x or -1, s.y or -1,
        s.yards and ("%.6f"):format(s.yards) or "nil")
end
local function fmtPlace(p)
    if not p then return "none" end
    local k, near, far = B.Place(p, px, py)
    return ("%s:%s:%s"):format(
        tostring(k),
        near and ("%.6f"):format(near) or "nil",
        far and ("%.6f"):format(far) or "nil")
end

local function askWarmedOnce(includeMapPage)
    local fHab = nav.find({ kind = "object", name = "WarmedHabitat Ore", any = true })[1]
    local fArea = nav.find({ kind = "npc", name = "WarmedArea Wolf", any = true })[1]
    local fMover = nav.find({ kind = "npc", name = "WarmedMover Stag", any = true })[1]
    local fPacked = nav.find({ kind = "npc", name = "WarmedPacked Bear", any = true })[1]
    local fSpot = nav.find({ kind = "npc", name = "WarmedSpot Guard", any = true })[1]
    local fClaim = nav.find({ kind = "object", name = "WarmedClaim Box", any = true })[1]
    local _, lpHab = resolve("object:99120")
    local _, lpArea = resolve("npc:99121")
    local _, lpMover = resolve("npc:99122")
    local _, lpPacked = resolve("npc:99123")
    local _, lpSpot = resolve("npc:99124")
    local _, lpClaim = resolve("object:99125")
    local pClaim = WC.Pages.Resolve("object:99125")
    local rHab = S.localRow(S.entry("object", 99120), HERE, px, py)
    local rArea = S.localRow(S.entry("npc", 99121), HERE, px, py)
    local rMover = S.localRow(S.entry("npc", 99122), HERE, px, py)
    local rPacked = S.localRow(S.entry("npc", 99123), HERE, px, py)
    local rSpot = S.localRow(S.entry("npc", 99124), HERE, px, py)
    local rClaim = S.localRow(S.entry("object", 99125), HERE, px, py)
    local out = {
        fHab = fmtSpot(fHab),
        fArea = fmtSpot(fArea),
        fMover = fmtSpot(fMover),
        fPacked = fmtSpot(fPacked),
        fSpot = fmtSpot(fSpot),
        fClaim = fmtSpot(fClaim),
        lpHab = fmtSpot(lpHab),
        lpArea = fmtSpot(lpArea),
        lpMover = fmtSpot(lpMover),
        lpPacked = fmtSpot(lpPacked),
        lpSpot = fmtSpot(lpSpot),
        lpClaim = fmtSpot(lpClaim),
        pClaim = fmtSpot(pClaim and pClaim.placeSpot),
        rowHab = fmtPlace(rHab and rHab.placed) .. ":" .. tostring(rHab and rHab.dist and ("%.6f"):format(rHab.dist)),
        rowArea = fmtPlace(rArea and rArea.placed) .. ":" .. tostring(rArea and rArea.dist and ("%.6f"):format(rArea.dist)),
        rowMover = fmtPlace(rMover and rMover.placed) .. ":" .. tostring(rMover and rMover.dist and ("%.6f"):format(rMover.dist)),
        rowPacked = fmtPlace(rPacked and rPacked.placed) .. ":" .. tostring(rPacked and rPacked.dist and ("%.6f"):format(rPacked.dist)),
        rowSpot = fmtPlace(rSpot and rSpot.placed) .. ":" .. tostring(rSpot and rSpot.dist and ("%.6f"):format(rSpot.dist)),
        rowClaim = fmtPlace(rClaim and rClaim.placed) .. ":" .. tostring(rClaim and rClaim.dist and ("%.6f"):format(rClaim.dist)),
    }
    if includeMapPage then
        local pHab = WC.Pages.Resolve("object:99120")
        out.pHab = fmtSpot(pHab and pHab.placeSpot)
    end
    return out
end

-- Settle all warmed-map answers (including moving tiers on HERE).
for _ = 1, 20 do
    local r = askWarmedOnce()
    if r.fHab:match("^area:") and r.fArea:match("^area:") and r.fMover:match("^area:")
        and r.fPacked:match("^area:") and r.fSpot:match("^spot:") and r.fClaim:match("^spot:") then
        break
    end
    settle()
end
-- Ensure weak geometry for every warmed entity is alive BEFORE zone release.
assert(S.projections["habitat:object:99120:" .. HERE] ~= nil, "warmed habitat geometry should be alive before zone release")
assert(S.places["99121:" .. HERE] ~= nil, "warmed area geometry should be alive before zone release")
assert(S.places["99122:" .. HERE] ~= nil, "warmed mover geometry should be alive before zone release")
assert(S.projections["packed:npc:99123:" .. HERE] ~= nil, "warmed packed geometry should be alive before zone release")
assert(S.places["99124:" .. HERE] ~= nil, "warmed spot geometry should be alive before zone release")

-- Verify boundary-point measurement (habitat nearest boundary is closer than first occupied cell).
local habAns = S.answers["habitat:object:99120:" .. HERE].value
local firstX, firstY = B.Ground(habAns.areas[1].shape)
local nearX, nearY, nearD = B.Ground(habAns.areas[1].shape, px, py)
local firstD = math.sqrt((firstX - px) ^ 2 + (firstY - py) ^ 2)
assert(nearD < firstD - 1, ("expected nearest boundary (%.2f) strictly closer than first cell (%.2f)"):format(nearD, firstD))

local before = askWarmedOnce(true)
settle()
assert(not next(S.jobs), "expected settled jobs before zone release, got: " .. tostring(next(S.jobs)))
assert(before.fHab:match("^area:"), "before.fHab=" .. tostring(before.fHab))
assert(before.fArea:match("^area:"), "before.fArea=" .. tostring(before.fArea))
assert(before.fMover:match("^area:"), "before.fMover=" .. tostring(before.fMover))
assert(before.fPacked:match("^area:"), "before.fPacked=" .. tostring(before.fPacked))
assert(before.fSpot:match("^spot:"), "before.fSpot=" .. tostring(before.fSpot))
assert(before.fClaim:match("^spot:"), "before.fClaim=" .. tostring(before.fClaim))
-- Verify B.Place returned distinct near < far for area on warmed map.
local kArea, nearArea, farArea = B.Place(S.answers["place:npc:99121:" .. HERE].value, px, py)
assert(kArea == "area" and farArea > nearArea + 1, "B.Place on compact area must preserve near < far")

-- Release zone retention and force full GC while player stays on HERE at (0.10, 0.10).
S.asking("zone", nil)
S.during = nil
eHab, ePacked, eClaim, habAns = nil, nil, nil, nil
collectgarbage("collect")
collectgarbage("collect")
assert(S.projections["habitat:object:99120:" .. HERE] == nil, "habitat geometry must be GC-collected after zone release")
assert(S.places["99121:" .. HERE] == nil, "area geometry must be GC-collected after zone release")
assert(S.places["99122:" .. HERE] == nil, "mover geometry must be GC-collected after zone release")
assert(S.projections["packed:npc:99123:" .. HERE] == nil, "packed geometry must be GC-collected after zone release")
assert(S.places["99124:" .. HERE] == nil, "spot geometry must be GC-collected after zone release")

-- Ask ONCE after GC: every answer must match bit-for-bit, queue zero jobs, and rebuild zero geometry.
local after = askWarmedOnce(false)
for k, v in pairs(after) do
    assert(before[k] == v, "warmed-map GC changed " .. k .. ": " .. tostring(before[k]) .. " -> " .. tostring(v))
end
assert(not next(S.jobs), "post-GC warmed-map answer asks must queue zero jobs, got: " .. tostring(next(S.jobs)))
assert(S.projections["habitat:object:99120:" .. HERE] == nil, "post-GC answer must not rebuild habitat geometry")
assert(S.places["99121:" .. HERE] == nil and S.places["99122:" .. HERE] == nil,
    "post-GC answer must not rebuild personal geometry")
-- Unowned page with a habitat map still returns the identical placeSpot immediately (while queuing drawing geometry).
local pHabAfter = WC.Pages.Resolve("object:99120")
assert(fmtSpot(pHabAfter and pHabAfter.placeSpot) == before.pHab,
    "post-GC page placeSpot changed: " .. tostring(before.pHab) .. " -> " .. tostring(fmtSpot(pHabAfter and pHabAfter.placeSpot)))
settle()

-- Planted admitsWindow divergence case:
-- Two identical NPCs (99130 kept live in S.places, 99131 GC'd from S.places), each with
-- 1 direct window spot AND 1 unlinked range area that reaches that spot (so B.Apart is empty).
-- Feeding an unlinked range observation admitting the spot MUST behave identically regardless of GC:
-- neither may skip re-solving or bump ans.rev.
local function seedSpotPlusReachingArea(id)
    local npc = B.blank(id)
    npc.maps[AWAY] = 100
    S.book.npcs[id] = npc
    FX.project(npc)
    T.Add(C.Facts(), {
        kind = "interaction", src = "npc", id = id, what = "merchant", map = AWAY, art = 2169,
        x = 300, y = 300, inst = C.Game.MapOrigin(AWAY), north = 30, west = 30, z = 10, ze = .1,
    }, 200, 1)
    T.Add(C.Facts(), {
        kind = "edge", edge = "in", loading = false, dead = false, npc = id, life = id,
        map = AWAY, x = 325, y = 300, near = 9, combat = false, threat = -1, tap = false, mine = false, speed = 0,
    }, 201, 1, 45)
end
seedSpotPlusReachingArea(99130)
seedSpotPlusReachingArea(99131)
-- Control NPC 99132: direct window spot ONLY (no areas), GC'd -> admitsWindow MUST admit.
local ctrlNpc = B.blank(99132)
ctrlNpc.maps[AWAY] = 100
S.book.npcs[99132] = ctrlNpc
FX.project(ctrlNpc)
T.Add(C.Facts(), {
    kind = "interaction", src = "npc", id = 99132, what = "merchant", map = AWAY, art = 2169,
    x = 300, y = 300, inst = C.Game.MapOrigin(AWAY), north = 30, west = 30, z = 10, ze = .1,
}, 200, 1)

S.placeOf(S.entry("npc", 99130), AWAY)
S.placeOf(S.entry("npc", 99131), AWAY)
S.placeOf(S.entry("npc", 99132), AWAY)
settle()

local keepGeom = assert(S.places["99130:" .. AWAY], "expected live geometry for 99130")
local ans130 = assert(S.answers["place:npc:99130:" .. AWAY])
local ans131 = assert(S.answers["place:npc:99131:" .. AWAY])
local ans132 = assert(S.answers["place:npc:99132:" .. AWAY])
-- Verify the exact planted precondition: 1 direct spot, 1 area, 0 apart areas.
for _, p in ipairs({ keepGeom, ans130.value, ans131.value }) do
    assert(#p.spots == 1 and p.spots[1].direct and not p.moved and not p.conflict and not p.measured_motion,
        ("unexpected place flags: spots=%d moved=%s conflict=%s"):format(#p.spots, tostring(p.moved), tostring(p.conflict)))
    assert(#p.areas == 1 and #B.Apart(p) == 0,
        ("expected 1 spot-reaching area (apart=0), got areas=%d apart=%d"):format(#p.areas, #B.Apart(p)))
end
assert(#ans132.value.spots == 1 and ans132.value.spots[1].direct and #ans132.value.areas == 0)

-- GC collects 99131 and 99132 weak geometry while keepGeom keeps 99130 alive.
collectgarbage("collect")
collectgarbage("collect")
assert(S.places["99130:" .. AWAY] == keepGeom, "99130 geometry must stay alive")
assert(S.places["99131:" .. AWAY] == nil, "99131 geometry must be GC-collected")
assert(S.places["99132:" .. AWAY] == nil, "99132 geometry must be GC-collected")

local rev130Before, rev131Before, rev132Before = ans130.rev, ans131.rev, ans132.rev
-- Feed an unlinked range observation admitting the (300,300) spot to all three.
for _, id in ipairs({ 99130, 99131, 99132 }) do
    T.Add(C.Facts(), {
        kind = "unit", npc = id, map = AWAY, x = 315, y = 300, near = 9,
        dead = false, combat = false, threat = -1, tap = false, mine = false, speed = 0,
    }, 210, 1, 45)
end
assert(S.stale["99130:" .. AWAY] == true and ans130.rev == rev130Before,
    "live 99130 with spot-reaching area must mark stale and not bump ans.rev")
assert(S.stale["99131:" .. AWAY] == true and ans131.rev == rev131Before,
    "GC'd 99131 with spot-reaching area must also mark stale and not bump ans.rev")
assert(not S.stale["99132:" .. AWAY] and ans132.rev > rev132Before,
    "GC'd 99132 with direct spot only must be admitted and advance ans.rev")
local p130, pend130, stale130 = S.placeOf(S.entry("npc", 99130), AWAY)
local p131, pend131, stale131 = S.placeOf(S.entry("npc", 99131), AWAY)
local p132, pend132, stale132 = S.placeOf(S.entry("npc", 99132), AWAY)
assert(p130 and p131 and not (pend130 or pend131) and stale130 and stale131,
    "both 99130 and 99131 keep their place, stale, while a background re-solve runs")
assert(p132 and not (pend132 or stale132), "admitted 99132 must stay fresh without re-solving")

-- Reference-only entries never form claim/habitat answers in S.answers.
local refNpc = B.blank(99135)
refNpc.unseen, refNpc.referenceOnly = true, true
refNpc.claims = { died = { [AWAY] = { { x = 400, y = 400 } } } }
local refP, refPend = S.placeOf(refNpc, AWAY)
assert(not refPend and (refP == nil or refP.reference), "referenceOnly must never resolve to claim/habitat")
assert(S.answers["claim:npc:99135:" .. AWAY] == nil and S.answers["habitat:npc:99135:" .. AWAY] == nil,
    "referenceOnly must never populate S.answers")

C.Fused.Lookup, C.Fused.Header, C.Fused.Ground = origLookup, origHeader, origGround
WC.Use = use
