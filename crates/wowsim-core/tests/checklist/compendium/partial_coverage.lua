local C = HarvestChecklist
local R, S, L, P, Fmt = C.Game, C.BookStore, C.BookListModel, C.BookPlaces, C.BookFormat
local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
C.Map = function() return mapDim end
local curMap, curX, curY = MAP, 0.1, 0.1
R.PlayerMap = function() return curMap end
R.PlayerPlace = function() if curMap then return curX, curY end end
R.PlayerFaction = function() return "Alliance" end
local sessionHaul = { at = time() - 300, k = 2, runs = { { key = "kill", n = 2, c = 100, i = {} } } }
C.Sources.Loot = function() return {
    Haul = function() return sessionHaul end,
    Drops = function() return {}, 0, 0 end,
} end

C.Read()
for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
assert(S.mapsReady())

-- Seed one narrow-map vendor so Home and Services have a measured candidate.
S.onRecord({ kind = "vendor", npc = 67001, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 10, "me")
C.Facts().rev["67001:" .. MAP] = { n = 1 }
local place67001 = { spots = { { x = 100, y = 100, r = 0 } }, areas = {} }
S.places["67001:" .. MAP] = place67001
S.answers["place:npc:67001:" .. MAP] = { facts = C.Facts(), rev = 1, value = place67001 }

local function byKey(items, key)
    for _, it in ipairs(items) do if it.key == key then return it end end
end

-- Finding 6a & 6b: Partial coverage (claims still completing: mapsReady == false, failed == nil)
S.claimsDone = false
S.claimsMarked = false
S.claims.failed = nil
assert(not S.mapsReady())

local svcEnt = { place = P.list("services", nil, "Services") }
assert(S.loading.claims.forPlace(svcEnt), "Services must declare claims dependency in needsClaims")
assert(S.loading.claims.pending(svcEnt), "Services claims loader must be pending while mapsReady is false")

local svcPartial = L.of(svcEnt)
local svcHead = byKey(svcPartial.items, "head:services")
assert(svcHead and svcHead.heading == "Nearest so far",
    "Services partial view must label heading 'Nearest so far', got " .. tostring(svcHead and svcHead.heading))
local svcVendor = byKey(svcPartial.items, "pick:vendor")
assert(svcVendor and svcVendor.right == "0 yd" and svcVendor.partial == true,
    "Services partial measured row must carry partial=true")
assert(svcPartial.waiting == true)

local homeEnt = { place = P.home() }
local homePartial = L.homeItems(homeEnt, false)
local homeHead = byKey(homePartial.items, "head:nearest")
assert(homeHead and homeHead.heading == "Nearest so far",
    "Home partial view must label heading 'Nearest so far', got " .. tostring(homeHead and homeHead.heading))
local homeVendor = byKey(homePartial.items, "pick:vendor")
assert(homeVendor and homeVendor.right == "0 yd" and homeVendor.partial == true,
    "Home partial measured tile must carry partial=true")
assert(homePartial.waiting == true)

-- Finding 6c: Claims failed -> honest incomplete label, no permanent '...' or stuck waiting.
S.claims.failed = true
local homeFailed = L.homeItems(homeEnt, false)
local fh = byKey(homeFailed.items, "head:nearest")
assert(fh and fh.heading == "Nearest so far" and fh.right == "records incomplete",
    "Home failed claims must show 'Nearest so far' / 'records incomplete'")
local fBank = byKey(homeFailed.items, "pick:bank")
assert(fBank and fBank.right == "--", "Home failed claims missing tile must show '--', got " .. tostring(fBank and fBank.right))
assert(homeFailed.homeFacts[1][2] == "--", "Home failed claims To do must not stay pending")
assert(not homeFailed.waiting, "Home failed claims must not stay stuck waiting")

local svcFailed = L.of(svcEnt)
local sfh = byKey(svcFailed.items, "head:services")
assert(sfh and sfh.heading == "Nearest so far" and sfh.right == "records incomplete",
    "Services failed claims must show 'Nearest so far' / 'records incomplete'")
local sfBank = byKey(svcFailed.items, "pick:bank")
assert(sfBank and sfBank.right == "--", "Services failed claims missing row must show '--'")
assert(not svcFailed.waiting, "Services failed claims must not stay stuck waiting")

-- Restore mapsReady -> complete labels restored.
S.claims.failed = nil
S.claimsDone = true
S.claimsMarked = true
assert(S.mapsReady())
local svcReady = L.of(svcEnt)
assert(byKey(svcReady.items, "head:services").heading == "Nearest")
assert(not byKey(svcReady.items, "pick:vendor").partial)
local homeReady = L.homeItems(homeEnt, false)
assert(byKey(homeReady.items, "head:nearest").heading == "Nearest")
assert(not byKey(homeReady.items, "pick:vendor").partial)

-- Finding 7: Cold Home with R.PlayerMap() == nil must not stay stuck on skeleton;
-- it must show Session age & worth and 'no map known', then recover when map becomes known.
curMap = nil
local reader = S.mount(function() end)
local nilEnt = { place = P.home() }
local function settle()
    local m = L.prepare(nilEnt, nil, reader)
    if S.pending(reader.model) then
        for i = 1, 50 do
            TICK(.05, true)
            if not S.pending(reader.model) then break end
        end
        m = L.prepare(nilEnt, nil, reader)
    end
    return m
end
local mNil = settle()
local sessRow = byKey(mNil.items, "home:session")
assert(sessRow and sessRow.right:find("5m", 1, true) and sessRow.right:find(Fmt.money(100), 1, true),
    "nil-map Home left Session blank (stuck on skeleton): " .. tostring(sessRow and sessRow.right))
local nh = byKey(mNil.items, "head:nearest")
assert(nh and nh.right == "no map known", "nil-map Home must say 'no map known', got " .. tostring(nh and nh.right))
assert(byKey(mNil.items, "pick:vendor").right == "--", "nil-map Home tile must show '--'")
assert(mNil.homeFacts[1][2] == "--", "nil-map Home To do must show '--'")
assert(not mNil.waiting, "nil-map Home must not stay stuck waiting")

-- Recover when R.PlayerMap() becomes known.
curMap, curX, curY = MAP, 0.1, 0.1
local mRec = settle()
assert(byKey(mRec.items, "home:here").name == "Zone " .. MAP, "did not recover zone name when map became known")
assert(byKey(mRec.items, "pick:vendor").right == "0 yd", "did not recover nearest vendor when map became known")
assert(byKey(mRec.items, "head:nearest").right == nil)
assert(mRec.homeFacts[1][2] == "0")
