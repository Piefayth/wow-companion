local C = HarvestChecklist
local S, R = C.BookStore, C.Game
local M1, WIDE = 1429, 1415
local wideReady = false
local origInfo, origAt, origRect = R.MapInfo, R.MapAt, R.MapRect
R.MapInfo = function(m)
    if m == WIDE then return wideReady and { mapID = m, mapType = 2, name = "Wide" } or { mapID = m } end
    if m == M1 then return { mapID = m, mapType = 3, name = "Zone1" } end
    return origInfo(m)
end
R.MapAt = function(m, x, y)
    if m == WIDE then return wideReady and { mapID = M1, mapType = 3 } or nil end
    return origAt(m, x, y)
end
R.MapRect = function(z, on)
    if z == M1 and on == WIDE then return 0, 1, 0, 1 end
    return origRect(z, on)
end
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
C.Read()
for i = 1, 200 do TICK(.05, true); if S.known() then break end end
assert(S.known())

-- Subject A: settled multi-window claim on M1
local claimA = { windows = {}, offers = {}, takes = {}, points = { [M1] = { { x = 100, y = 100 }, { x = 200, y = 200 } } } }
C.Claims.cache.object[99201] = claimA
local eA = S.applyClaim("object", 99201, claimA)
local _, pendA = S.placeOf(eA, M1, "testA")
assert(pendA)
S.sliceEnd = math.huge
S.solve()
local pA1, pendA1 = S.placeOf(eA, M1, "testA")
assert(pA1 and not pendA1, "subject A did not settle")
local recA = S.answers["claim:object:99201:" .. M1]
assert(recA, "subject A answer missing")

-- Subject B: queued in-flight multi-window claim job on M1 (not yet published)
local claimB = { windows = {}, offers = {}, takes = {}, points = { [M1] = { { x = 300, y = 300 }, { x = 400, y = 400 } } } }
C.Claims.cache.object[99202] = claimB
local eB = S.applyClaim("object", 99202, claimB)
local _, pendB = S.placeOf(eB, M1, "testB")
assert(pendB and S.jobs["place:claim:object:99202:" .. M1], "subject B job not queued")

-- Subject C: has a multi-window claim on M1 AND a blocked continent point on WIDE
local claimC = {
    windows = {}, offers = {}, takes = {},
    points = {
        [M1] = { { x = 500, y = 500 }, { x = 520, y = 520 } },
        [WIDE] = { { x = 600, y = 600 } },
    },
}
C.Claims.cache.object[99203] = claimC
local eC = S.applyClaim("object", 99203, claimC)
assert(S.zoneRetry.subscriptions[eC], "subject C should have a zone retry subscription")
-- Settle C's initial M1 projection before WIDE resolves
local _, pendC = S.placeOf(eC, M1, "testC")
assert(pendC)
-- Step ONLY C's job, leaving B's job in-flight
S.sliceEnd = math.huge
S.resolve(S.jobs["place:claim:object:99203:" .. M1])
local pC1, pendC1 = S.placeOf(eC, M1, "testC")
assert(pC1 and not pendC1 and #pC1.spots == 2, "subject C initial projection expected 2 spots")
assert(S.jobs["place:claim:object:99202:" .. M1], "subject B job must still be in-flight")

-- Now WIDE resolves and retryZones re-applies subject C
wideReady = true
S.retryZones()
for i = 1, 100 do
    TICK(.05, true)
    if not S.zoneRetry.running and not S.zoneRetry.subscriptions[eC] then break end
end
assert(not S.zoneRetry.subscriptions[eC], "subject C retry did not complete")
assert(S.claimRev["object:99203"] == 1, "subject C claimRev should bump to 1")
assert(S.claimRev["object:99201"] == nil and S.claimRev["object:99202"] == nil,
    "unrelated subjects must not bump claimRev")

-- Subject A must STILL be fresh (not stale, no job queued, same projection record)
local pA2, pendA2 = S.placeOf(eA, M1, "testA")
assert(pA2 == pA1 and not pendA2 and not S.jobs["place:claim:object:99201:" .. M1],
    "unrelated subject A was staled by subject C retry")
assert(S.answers["claim:object:99201:" .. M1] == recA, "subject A answer was replaced")

-- Subject B's already-queued job must publish (not be discarded)
S.sliceEnd = math.huge
S.solve()
local pB, pendB2 = S.placeOf(eB, M1, "testB")
assert(pB and not pendB2 and #pB.spots == 2,
    "unrelated subject B in-flight job was discarded by subject C retry")

-- Subject C itself MUST be stale after retry and refresh to 3 spots
local pC2, pendC2, staleC = S.placeOf(eC, M1, "testC")
assert(pC2 == pC1 and not pendC2 and staleC, "retried subject C projection must be kept, marked stale")
S.sliceEnd = math.huge
S.solve()
local pC3, pendC3 = S.placeOf(eC, M1, "testC")
assert(pC3 and not pendC3 and #pC3.spots == 3,
    "retried subject C did not refresh to 3 spots, got " .. tostring(pC3 and #pC3.spots))

S.asking("testA", nil); S.asking("testB", nil); S.asking("testC", nil)

-- BookLayers.placeLayers must never mutate a strong compact answer when geometryOf returns nil without waiting.
local eM = S.entry("npc", 99209)
if not eM then
    local row = C.Book.blank(99209)
    row.maps[M1] = 1
    S.book.npcs[99209] = row
    eM = S.entry("npc", 99209)
end
local ans = {
    spots = {},
    areas = { { shape = C.Grid.BoxShape(100, 100, 140, 140) } },
    moved = true,
    revision = 1,
}
S.answers["place:npc:99209:" .. M1] = { facts = C.Facts(), rev = 1, value = ans }
local origCMap = C.Map
C.Map = function() return nil end
local layers = { marks = {} }
C.BookLayers.placeLayers({ e = eM, map = M1, placed = ans }, layers, "testAns")
C.Map = origCMap
assert(ans.drawn == nil and ans.apart == nil and ans.areas[1].shape.fill == nil,
    "BookLayers.placeLayers mutated compact answer when geometryOf returned nil without waiting")
assert(not layers.waiting and not layers.placed and #layers.shapes == 0)
