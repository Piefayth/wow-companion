local C = HarvestChecklist
local S, P, Layers = C.BookStore, C.BookPlaces, C.BookLayers
local api = PROVIDED.compendium
local MAPS = { 1453, 1454, 1455, 1456 }
C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
C.Game.MapInfo = C_Map.GetMapInfo
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
C.Game.PlayerFaction = function() return "Alliance" end
C.Read()
for i = 1, 200 do TICK(.05, true); if S.mapsReady() and not next(S.jobs) then break end end
assert(S.mapsReady() and not next(S.jobs))

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end
local function drain()
    S.sliceEnd = math.huge
    for _ = 1, 100 do
        local any = false
        for _, j in pairs(S.jobs) do
            if j.place or j.key:match("^fill:") then any = true; S.resolve(j) end
        end
        if not any then break end
    end
end

local baseAnswers = count(S.answers)
local N_HAB, N_CLAIM = 120, 40
local habIds, claimIds, packClaims = {}, {}, {}
for i = 1, N_HAB do
    local id = 98000 + i
    local m = MAPS[(i - 1) % #MAPS + 1]
    local cl = { name = "Hab " .. id, windows = {}, offers = {}, takes = {},
        died = { [m] = { { x = 100 + (i % 700), y = 100 + ((i * 7) % 700) } } } }
    packClaims[id] = cl
    C.Claims.cache.object[id] = cl
    S.applyClaim("object", id, cl)
    habIds[i] = { id = id, map = m }
end
for i = 1, N_CLAIM do
    local id = 98500 + i
    local m = MAPS[(i - 1) % #MAPS + 1]
    local cl = { name = "Claim " .. id, windows = {}, offers = {}, takes = {},
        points = { [m] = { { x = 200, y = 200 }, { x = 220, y = 210 } } } }
    packClaims[id] = cl
    C.Claims.cache.object[id] = cl
    S.applyClaim("object", id, cl)
    claimIds[i] = { id = id, map = m }
end

-- One drawn habitat owned by an active mounted reader
local drawnId, drawnMap = 98999, MAPS[1]
local drawnClaim = { name = "Drawn Hab", windows = {}, offers = {}, takes = {},
    died = { [drawnMap] = { { x = 400, y = 400 }, { x = 430, y = 420 } } } }
C.Claims.cache.object[drawnId] = drawnClaim
local eDrawn = S.applyClaim("object", drawnId, drawnClaim)
local drawReader = S.mount()
local function drawOnce()
    local sub = S.read(drawReader, P.subject, eDrawn, drawnMap)
    local layers = { marks = {} }
    if sub and sub.placed then Layers.placeLayers(sub, layers, drawReader) end
    return sub, layers
end
drawOnce(); drain(); drawOnce(); drain()

-- Simulate long session: ask all 160 distinct entities via providers, twice
local firstPass = {}
for pass = 1, 2 do
    for i = 1, N_HAB do
        local id = habIds[i].id
        api.thing("object", id)
        if pass == 1 then drain() end
        local r = api.thing("object", id)
        assert(r and r.locationKind == "area", "habitat " .. id .. " did not settle")
        if pass == 1 then firstPass[id] = r.spots[1].x .. ":" .. r.spots[1].y
        else assert(firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y, "habitat answer drifted on pass 2") end
    end
    for i = 1, N_CLAIM do
        local id = claimIds[i].id
        api.thing("object", id)
        if pass == 1 then drain() end
        local r = api.thing("object", id)
        assert(r and r.locationKind == "spot", "claim " .. id .. " did not settle")
        if pass == 1 then firstPass[id] = r.spots[1].x .. ":" .. r.spots[1].y
        else assert(firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y, "claim answer drifted on pass 2") end
    end
end

-- Full GC: answer table bounded strictly by facts, geometry bounded strictly by the 1 drawn page
collectgarbage("collect")
collectgarbage("collect")
assert(S.owners.provider == nil, "provider owner must never be created")
assert(count(S.answers) == baseAnswers + N_HAB + N_CLAIM + 1,
    ("answer table not bounded by facts: got %d, expected %d"):format(count(S.answers), baseAnswers + N_HAB + N_CLAIM + 1))
assert(count(S.projections) == 1 and S.projections["habitat:object:" .. drawnId .. ":" .. drawnMap] ~= nil,
    ("geometry cache not bounded by drawn pages: got %d projections"):format(count(S.projections)))

-- Close the drawing reader -> geometry cache drops to 0, while all 160 provider answers stay instant and identical
drawReader.close()
collectgarbage("collect")
collectgarbage("collect")
assert(count(S.projections) == 0, "geometry cache must drop to 0 once nothing is drawn, got " .. count(S.projections))

for i = 1, N_HAB do
    local id = habIds[i].id
    local r = api.thing("object", id)
    assert(r and r.locationKind == "area" and firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y,
        "post-GC habitat answer changed for " .. id)
end
for i = 1, N_CLAIM do
    local id = claimIds[i].id
    local r = api.thing("object", id)
    assert(r and r.locationKind == "spot" and firstPass[id] == r.spots[1].x .. ":" .. r.spots[1].y,
        "post-GC claim answer changed for " .. id)
end
assert(not next(S.jobs), "post-GC single-shot provider answers must queue zero jobs")
assert(count(S.projections) == 0, "post-GC provider answers must not rebuild geometry")
