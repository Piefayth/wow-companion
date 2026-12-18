local C = HarvestChecklist
local R, S, L, P = C.Game, C.BookStore, C.BookListModel, C.BookPlaces
R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
R.PlayerMap = function() return MAP end
R.PlayerPlace = function() return 0.5, 0.5 end

-- Distinct non-empty labels for claims and model.
local claimsWords = S.loading.claims.words
local modelWords = S.loading.model.words
local placesWords = S.loading.places.words
assert(type(claimsWords) == "string" and #claimsWords > 0)
assert(type(modelWords) == "string" and #modelWords > 0)
assert(claimsWords ~= modelWords, "claims and model must have distinct words: " .. claimsWords)

C.Read()
for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
assert(S.mapsReady())

-- Interleaving model and places on one page: one monotonic wait, never flipping back to model.
local reader = S.mount(function() end)
local ent = { place = P.list("zone", MAP, "Zone " .. MAP) }
reader.place = ent
local slot = "model:" .. tostring(reader)
reader.model = slot

local function startModel()
    S.jobs[slot] = { key = slot, askers = {} }
end
local function finishModel(remaining)
    S.jobs[slot] = nil
    reader.awaited = {}
    for _, k in ipairs(remaining) do reader.awaited[k] = true end
end

local keys = { "71001:" .. MAP, "71002:" .. MAP, "71003:" .. MAP, "71004:" .. MAP, "71005:" .. MAP }
local seenWords, shares = {}, {}
local function sample()
    local words, d, t, _, stage, stages, measured = reader.state()
    assert(words ~= nil, "expected active wait")
    assert(stage == 1 and stages == 1, "expected unified single-stage wait")
    if #shares > 0 then
        assert(d >= shares[#shares], ("progress went backwards: %d -> %d (%s)"):format(shares[#shares], d, words))
    end
    assert(d < 1000, "wait reported 100% while still pending: " .. d)
    seenWords[#seenWords + 1] = words
    shares[#shares + 1] = d
    return words, d, t, measured
end

-- 1. Initial model build before places are known -> model words, unmeasured.
startModel()
local w0, d0, t0, m0 = sample()
assert(w0 == modelWords and d0 == 0 and t0 == 0 and not m0, tostring(w0))

-- 2. Model finishes and discovers 5 places -> advances to places words, measured.
finishModel(keys)
local w1, d1, t1, m1 = sample()
assert(w1 == placesWords and d1 == 0 and t1 == 1000 and m1, tostring(w1))

-- 3. First place solves -> progress strictly increases.
local function publishPlace(k, x)
    local v = { spots = { { x = x, y = 10, r = 0 } }, areas = {} }
    S.places[k] = v
    S.answers["place:npc:" .. k] = { facts = C.Facts(), rev = 0, value = v }
end
publishPlace(keys[1], 10)
local w2, d2 = sample()
assert(w2 == placesWords and d2 > d1, ("expected increase after solve 1: %d -> %d"):format(d1, d2))

-- 4. Model starts again while places 2..5 are still pending -> MUST NOT flip back to model words.
startModel()
local w3, d3, t3, m3 = sample()
assert(w3 == placesWords and d3 == d2 and t3 == 1000 and m3,
    ("flipped back during interleaving model: %s (%d)"):format(tostring(w3), d3))

-- 5. Place 2 solves while model is running -> progress still strictly increases.
publishPlace(keys[2], 20)
local w4, d4 = sample()
assert(w4 == placesWords and d4 > d3, ("expected increase during model: %d -> %d"):format(d3, d4))

-- 6. Model finishes and resets reader.awaited to only the 3 remaining unsolved places.
finishModel({ keys[3], keys[4], keys[5] })
local w5, d5 = sample()
assert(w5 == placesWords and d5 == d4,
    ("model rebuild reset progress: %d -> %d"):format(d4, d5))

-- 7. Places 3..5 solve one by one; final model rebuild starts after place 5 solves.
local prev = d5
for i = 3, 5 do
    publishPlace(keys[i], i * 10)
    if i == 5 then startModel() end
    local wi, di = sample()
    assert(wi == placesWords and di > prev,
        ("solve %d did not advance monotonically: %s %d -> %d"):format(i, tostring(wi), prev, di))
    prev = di
end

-- 8. Final model finishes -> wait clears cleanly.
finishModel({})
assert(reader.state() == nil, "wait did not clear after model and places settled")
assert(reader.wait == nil, "reader.wait was not cleared")

-- Verify no stage ever reappeared after leaving it.
local closed = {}
local lastWord
for _, w in ipairs(seenWords) do
    if lastWord and w ~= lastWord then closed[lastWord] = true end
    assert(not closed[w], "stage label flipped back to " .. w)
    lastWord = w
end

-- Also verify claims -> places transition uses distinct claims words and advances monotonically.
local claimsReader = S.mount(function() end)
local svcEnt = { place = P.list("services", nil, "Services") }
claimsReader.place = svcEnt
S.claimsDone = false
S.claimsMarked = false
S.claims.failed = nil
S.claims.done, S.claims.total = 0, 10
local cw0, cd0 = claimsReader.state()
assert(cw0 == claimsWords and cd0 == 0, tostring(cw0))
S.claims.done = 5
local cw1, cd1 = claimsReader.state()
assert(cw1 == claimsWords and cd1 > cd0, ("claims progress stuck: %d -> %d"):format(cd0, cd1))
S.claims.done = 10
local cw2, cd2 = claimsReader.state()
assert(cw2 == claimsWords and cd2 > cd1 and cd2 < 1000)
-- Claims finishes, places still pending -> advances monotonically into places.
S.claimsDone, S.claimsMarked = true, true
claimsReader.awaited["71099:" .. MAP] = true
local pw0, pd0 = claimsReader.state()
assert(pw0 == placesWords and pd0 >= cd2 and pd0 < 1000,
    ("claims -> places jump failed: %s %d vs %d"):format(tostring(pw0), pd0, cd2))
publishPlace("71099:" .. MAP, 10)
assert(claimsReader.state() == nil)
reader.close()
claimsReader.close()
