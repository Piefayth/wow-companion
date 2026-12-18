local C = HarvestChecklist
local store, list = C.BookStore, C.BookListModel
local origMap = C_Map.GetBestMapForUnit
local curMap = NEIGHBOUR
C_Map.GetBestMapForUnit = function() return curMap end
store.wake()
for _ = 1, 10000 do
    TICK(.05)
    if store.known() and store.mapsReady() then break end
end
assert(store.known() and store.mapsReady())

local function keysOf(items)
    local out = {}
    for i, it in ipairs(items) do out[i] = it.key end
    return out
end
local function assertNoDupHeadings(items, label)
    local seen = {}
    for _, it in ipairs(items) do
        if it.heading then
            assert(not seen[it.key], label .. ": duplicate heading " .. tostring(it.key))
            seen[it.key] = true
        end
    end
end

-- Open current zone before its places are solved (e.g. walking into MAP before prewarm).
curMap = MAP
local place = C.BookPlaces.list("zone", MAP, "Test Zone")
local ent = { place = place }
local m1 = list.of(ent)
ent.order = m1.order
assert(m1.waiting, "expected zone to be waiting before places solve")
-- the rows whose place is known show at once; one still waiting for its place is not shown
for _, it in ipairs(m1.items) do
    assert(it.key ~= "head:here", "provisional head:here must never appear")
    assert(it.heading or it.note or it.kind == "fact" or not it.pending, "a row waiting for its place showed: " .. tostring(it.key))
end
assertNoDupHeadings(m1.items, "waiting")
local firstKeys = keysOf(m1.items)
local function holds(items, shown, label)
    for i, key in ipairs(shown) do
        assert(items[i] and items[i].key == key, label .. ": shown row " .. key .. " moved from " .. i)
    end
end

-- Solve places and redraw the same entry (as BookTab.draw carries ent.order).
store.sliceEnd = math.huge
store.solve()
local m2 = list.of(ent)
ent.order = m2.order
assert(not m2.waiting and not m2.claimsPending, "expected zone to be settled after solve")
assertNoDupHeadings(m2.items, "settled")
if not (#firstKeys == 1 and firstKeys[1] == "pending") then holds(m2.items, firstKeys, "solved") end
-- the rows placed since go after every row shown, under Added since
local laterAt
for i, it in ipairs(m2.items) do if it.key == "head:later" then laterAt = i end end
assert(laterAt == nil or laterAt > #firstKeys, "Added since comes after the rows shown")
-- the one reorder is the next time the list is entered: the same rows, in order, no Added since
local fresh = list.of({ place = place })
local freshSet, settledSet = {}, {}
for _, it in ipairs(fresh.items) do
    assert(it.key ~= "head:later", "a list entered again has no Added since")
    if not it.heading then freshSet[it.key] = true end
end
for _, it in ipairs(m2.items) do if not it.heading then settledSet[it.key] = true end end
for k in pairs(freshSet) do assert(settledSet[k], "entered again, row " .. k .. " was missing before") end
for k in pairs(settledSet) do assert(freshSet[k], "entered again, row " .. k .. " went") end
local settledKeys = keysOf(m2.items)

-- A late entity in a zone shown: the rows shown stay where they are, the list never blanks,
-- and the late row goes after them under Added since.
store.onRecord({ kind = "unit", npc = 99901, map = MAP, x = 400, y = 600, reaction = 5, level = 5 }, 999, "me")
local mLive = list.of(ent)
ent.order = mLive.order
holds(mLive.items, settledKeys, "live sighting")
store.solve()
local m3 = list.of(ent)
ent.order = m3.order
assertNoDupHeadings(m3.items, "after late row")
holds(m3.items, settledKeys, "after late row")
local foundLate = false
for i, it in ipairs(m3.items) do
    if it.key == "npc:99901" then foundLate = true assert(i > #settledKeys, "the late entity went after the rows shown") end
end
assert(foundLate, "late entity must appear in settled zone list")

-- If claims fail, zone must settle honestly instead of hanging behind pending forever.
store.claimsDone, store.claimsMarked, store.claims.failed = false, false, true
local mFail = list.of({ place = place })
assert(not mFail.waiting and not mFail.claimsPending, "failed claims must not hang zone list behind pending")
store.claims.failed, store.claimsDone, store.claimsMarked = nil, true, true

C_Map.GetBestMapForUnit = origMap
