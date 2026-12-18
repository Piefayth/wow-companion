local C = HarvestChecklist
local S, FX, B, List, P, Layers = C.BookStore, C.BookIndex, C.Book, C.BookListModel, C.BookPlaces, C.BookLayers
local nav, api = PROVIDED.nav, PROVIDED.compendium
local use = WC.Use
WC.Use = function(k) if k == "compendium" then return api end return use(k) end
local AWAY = 1453
local AWAY2 = 1454
C_Map.GetMapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. m } end
C.Game.MapInfo = C_Map.GetMapInfo
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
C.Game.PlayerFaction = function() return "Alliance" end
C.Read()
for i = 1, 200 do TICK(.05, true); if S.mapsReady() and S.during and S.during.warmed then break end end
assert(S.mapsReady() and S.warmedMap and S.warmedMap ~= AWAY and S.warmedMap ~= AWAY2)
local HERE = S.warmedMap

-- Distinct labels so every asker queries its own isolated entity (zero overlap!)
local LABELS = {
    [99101] = "FindPlace Guard",
    [99104] = "NearestVendor Guard",
    [99105] = "LivePlace Guard",
    [99108] = "SpotApproach Guard",
    [99118] = "PackedPatrol Wolf",
}
local origLabel = C.NpcLabel
C.NpcLabel = function(id, cl, raw)
    if LABELS[id] then return LABELS[id] end
    return origLabel(id, cl, raw)
end

local function seedPersonalNpc(id, map, x, y)
    local npc = B.blank(id)
    npc.maps[map] = 100
    S.book.npcs[id] = npc
    FX.project(npc)
    C.Places.Add(C.Facts(), {
        kind = "interaction", src = "npc", id = id, what = "merchant", map = map, art = 2169,
        x = x, y = y, inst = C.Game.MapOrigin(map), north = y / 10, west = x / 10, z = 10, ze = .1,
    }, 100, 1)
end
local syntheticClaims = {} -- simulates immutable pack backing store for synthetic test claims
local function seedClaimObj(id, name, ptsByMap, extra)
    local cl = { name = name, windows = {}, offers = {}, takes = {}, points = ptsByMap }
    for k, v in pairs(extra or {}) do cl[k] = v end
    syntheticClaims[#syntheticClaims + 1] = cl
    C.Claims.cache.object[id] = cl
    return S.applyClaim("object", id, cl)
end
local function seedHabitatObj(id, name, map, diedPts)
    local cl = { name = name, windows = {}, offers = {}, takes = {}, died = { [map] = diedPts } }
    syntheticClaims[#syntheticClaims + 1] = cl
    C.Claims.cache.object[id] = cl
    return S.applyClaim("object", id, cl)
end
local function seedFlipObj(id, name)
    local cl = {
        name = name, windows = {}, offers = {}, takes = {},
        points = {
            [AWAY] = { { x = 100, y = 100 }, { x = 110, y = 110 } },
            [AWAY2] = { { x = 200, y = 200 } },
        },
    }
    syntheticClaims[#syntheticClaims + 1] = cl
    local obj = B.blank(nil, id)
    obj.maps[AWAY2] = 100
    S.book.objects[id] = obj
    C.Claims.cache.object[id] = cl
    return S.applyClaim("object", id, cl)
end

-- 1) nav.find: personal live NPC (99101), multi-window claim object (99102), habitat object (99103)
seedPersonalNpc(99101, AWAY, 300, 600)
S.book.objects[99102] = B.blank(nil, 99102)
seedClaimObj(99102, "FindClaim Box", { [AWAY] = { { x = 200, y = 300 }, { x = 210, y = 305 } } })
S.book.objects[99103] = B.blank(nil, 99103)
seedHabitatObj(99103, "FindHabitat Ore", AWAY, { { x = 420, y = 440 }, { x = 460, y = 450 } })

-- 2) nav.nearest: isolated off-zone multi-window auctioneer NPC (99104)
local nearClaim = {
    name = "NearestVendor Guard",
    windows = { auctioneer = true },
    react = { A = 5, H = 5 },
    offers = {}, takes = {},
    points = { [AWAY] = { { x = 310, y = 320 }, { x = 325, y = 330 } } },
}
local nearNpc = B.blank(99104)
nearNpc.windows.auctioneer = 100
nearNpc.maps[AWAY] = 100
S.book.npcs[99104] = nearNpc
C.Claims.cache.npc[99104] = nearClaim
local eNear = S.applyClaim("npc", 99104, nearClaim)
FX.project(eNear)
FX.mark(eNear)

-- 3) live_place: personal live NPC (99105), multi-window claim object (99106), habitat object (99107)
seedPersonalNpc(99105, AWAY, 350, 620)
seedClaimObj(99106, "LiveClaim Box", { [AWAY] = { { x = 230, y = 330 }, { x = 240, y = 335 } } })
seedHabitatObj(99107, "LiveHabitat Ore", AWAY, { { x = 510, y = 520 }, { x = 540, y = 530 } })

-- 4) nav.spotApproach: isolated personal live NPC (99108)
seedPersonalNpc(99108, AWAY, 300, 600)

-- 5) Unowned WC.Pages.Resolve: multi-window claim object (99109) and habitat object (99110)
seedClaimObj(99109, "UnownedClaim Box", { [AWAY] = { { x = 260, y = 360 }, { x = 270, y = 365 } } })
seedHabitatObj(99110, "UnownedHabitat Ore", AWAY, { { x = 610, y = 620 }, { x = 630, y = 635 } })

-- 6) Owned WC.Pages.Resolve: habitat object (99111)
seedHabitatObj(99111, "OwnedHabitat Ore", AWAY, { { x = 710, y = 720 }, { x = 735, y = 730 } })

-- 7) Mounted UI reader + BookLayers draw: habitat object (99112)
seedHabitatObj(99112, "UiHabitat Ore", AWAY, { { x = 810, y = 820 }, { x = 835, y = 830 } })

-- 8) Store.lastMap (99113), Store.bestLocation unowned (99114), searchWork scoring (99115)
seedFlipObj(99113, "LastMapFlip Chest")
seedFlipObj(99114, "BestLocFlip Chest")
local eSearch = seedFlipObj(99115, "SearchFlipZebra Chest")
S.book.objects[99115].name = "SearchFlipZebra Chest"
S.book.objects[99115].opened = 1
FX.project(eSearch)
FX.mark(eSearch)
FX.search("SearchFlipZebra")
for _ = 1, 50 do
    FX.work(function() return false end, function() end, S.claimsDone)
    if FX.isNamesDone() and FX.indexIdle() then break end
end
FX.search("")

-- 9) Store.localRow (99116)
seedClaimObj(99116, "LocalRow Box", { [AWAY] = { { x = 150, y = 160 }, { x = 165, y = 175 } } })

-- 10) Store.eachWarmedPlace on HERE (99117)
local wObj = B.blank(nil, 99117)
wObj.maps[HERE] = 100
S.book.objects[99117] = wObj
FX.project(wObj)
local eWarmed = seedClaimObj(99117, "WarmedHere Box", { [HERE] = { { x = 410, y = 410 }, { x = 425, y = 420 } } })
FX.projectMaps(eWarmed)
FX.resetPostings()
FX.mark(eWarmed)
-- Re-prewarm HERE so 99117 is warmed under "zone"
S.during.warmed = false
for i = 1, 200 do
    S.wake()
    TICK(.05, true)
    if S.during and S.during.warmed then break end
end
assert(S.during and S.during.warmed, "HERE did not re-warm")

-- 11) Packed moving NPC (99118) via live_place
local packedHeader = {
    npc = 99118, ui = AWAY, source = "mine",
    stationary = false, pins = {},
    meta = { motion = "speed", origin = "packed" },
    map = { nx = 250, ny = 250, exposure = "" },
}
local fakePack = { entries = { ["99118:" .. AWAY] = true } }
local origLookup, origHeader, origGround = C.Fused.Lookup, C.Fused.Header, C.Fused.Ground
C.Fused.Lookup = function(id, map)
    if id == 99118 and map == AWAY then return fakePack, "99118:" .. AWAY, "mine" end
    return origLookup(id, map)
end
C.Fused.Header = function(id, map)
    if id == 99118 and map == AWAY then return packedHeader end
    return origHeader(id, map)
end
C.Fused.Ground = function(id, map, facts, m, paced)
    if id == 99118 and map == AWAY then return C.Grid.BoxShape(120, 140, 160, 180) end
    return origGround(id, map, facts, m, paced)
end
FX.packedMaps[99118] = { [AWAY] = true }

local function settle()
    S.sliceEnd = math.huge
    for _ = 1, 200 do
        if not next(S.jobs) then break end
        for _, j in pairs(S.jobs) do
            if j.place or j.key:match("^fill:") then S.resolve(j) end
        end
        TICK(.05, true)
    end
end

local pageOwner = {}
local uiReader = S.mount()

local function runSearchOnce()
    FX.search("")
    FX.search("SearchFlipZebra")
    S.sliceEnd = math.huge
    for _ = 1, 50 do
        if not FX.job then break end
        S.searchWork(FX)
    end
    local row = FX.top and FX.top[1]
    return row and row.away or nil
end

local function askOnce(checkDraw)
    local fPlace = nav.find({ kind = "npc", name = "FindPlace Guard", any = true })
    local fClaim = nav.find({ kind = "object", name = "FindClaim Box", any = true })
    local fHab = nav.find({ kind = "object", name = "FindHabitat Ore", any = true })
    local nearBest, _, nearPend = nav.nearest("auction")
    local _, lpPlace = resolve("npc:99105")
    local _, lpClaim = resolve("object:99106")
    local _, lpHab = resolve("object:99107")
    local _, lpPacked = resolve("npc:99118")
    local pin = { npc = 99108, map = AWAY, x = 30, y = 60 }
    local surf, _, pt = nav.spotApproach(pin, true)
    local pUnownedClaim = WC.Pages.Resolve("object:99109")
    local pUnownedHab = WC.Pages.Resolve("object:99110")
    local pOwnedHab = WC.Pages.Resolve("object:99111", { owner = pageOwner })
    local e112 = S.entry("object", 99112)
    local uiSub = S.read(uiReader, P.subject, e112)
    local uiLayers = { marks = {} }
    if uiSub and uiSub.placed then Layers.placeLayers(uiSub, uiLayers, uiReader) end
    local e113 = S.entry("object", 99113)
    local e114 = S.entry("object", 99114)
    local e116 = S.entry("object", 99116)
    local lastMap = S.lastMap(e113)
    local bestUnowned = S.bestLocation(e114)
    local searchAway = runSearchOnce()
    local localRow = S.localRow(e116, AWAY)
    local warmedRank
    S.eachWarmedPlace(function(e, p)
        if e.object == 99117 then warmedRank = p.rank end
    end)
    return {
        findPlace = fPlace[1] and fPlace[1].locationKind or "none",
        findClaim = fClaim[1] and fClaim[1].locationKind or "none",
        findHab = fHab[1] and fHab[1].x and (fHab[1].locationKind .. ":" .. math.floor(fHab[1].x * 10 + 0.5) .. ":" .. math.floor(fHab[1].y * 10 + 0.5)) or (fHab[1] and fHab[1].locationKind or "none"),
        nearest = (not nearPend and nearBest and nearBest.npc == 99104) and "ready" or "pending",
        lpPlace = lpPlace and lpPlace.locationKind or "none",
        lpClaim = lpClaim and lpClaim.locationKind or "none",
        lpHab = lpHab and (lpHab.locationKind .. ":" .. tostring(lpHab.x) .. ":" .. tostring(lpHab.y)) or "none",
        lpPacked = lpPacked and (lpPacked.locationKind .. ":" .. tostring(lpPacked.x) .. ":" .. tostring(lpPacked.y)) or "none",
        spotApproach = (surf ~= false and pt ~= nil) and "ready" or "pending",
        pUnownedClaim = pUnownedClaim and not pUnownedClaim.waiting and pUnownedClaim.placeSpot and pUnownedClaim.placeSpot.locationKind or "pending",
        pUnownedHabAnswer = pUnownedHab and pUnownedHab.placeSpot and pUnownedHab.placeSpot.x and (pUnownedHab.placeSpot.locationKind .. ":" .. math.floor(pUnownedHab.placeSpot.x * 10 + 0.5)) or "none",
        pOwnedHab = pOwnedHab and not pOwnedHab.waiting and pOwnedHab.map and #pOwnedHab.map.areas == 1 and pOwnedHab.placeSpot and pOwnedHab.placeSpot.locationKind or "pending",
        uiHabDrawn = (uiSub and not uiSub.pending and uiLayers.shapes[1] and not uiLayers.waiting) and "drawn" or "pending",
        lastMap = lastMap,
        bestUnowned = bestUnowned and bestUnowned.map or nil,
        searchAway = searchAway,
        localRow = localRow and not localRow.pending and localRow.placed and localRow.placed.rank or "pending",
        warmedRank = warmedRank,
    }
end

-- Settle everything once (pre-settle searchFlip/bestLocation maps via placeOf since unowned bestLocation peeks)
S.placeOf(S.entry("object", 99114), AWAY)
S.placeOf(S.entry("object", 99115), AWAY)
for _ = 1, 20 do
    local r = askOnce()
    if r.findPlace == "spot" and r.findClaim == "spot" and r.findHab:match("^area:")
        and r.nearest == "ready" and r.lpPlace == "spot" and r.lpClaim == "spot"
        and r.lpHab:match("^area:") and r.lpPacked:match("^area:")
        and r.spotApproach == "ready" and r.pUnownedClaim == "spot"
        and r.pUnownedHabAnswer:match("^area:") and r.pOwnedHab == "area"
        and r.uiHabDrawn == "drawn" and r.lastMap == AWAY2
        and r.bestUnowned == AWAY2 and r.searchAway == ("Zone " .. AWAY2)
        and r.localRow == 2 and r.warmedRank == 2 then break end
    settle()
end
local before = askOnce()
assert(before.findPlace == "spot", "setup findPlace: " .. tostring(before.findPlace))
assert(before.findClaim == "spot", "setup findClaim: " .. tostring(before.findClaim))
assert(before.findHab:match("^area:"), "setup findHab: " .. tostring(before.findHab))
assert(before.nearest == "ready", "setup nearest: " .. tostring(before.nearest))
assert(before.lpPlace == "spot", "setup lpPlace: " .. tostring(before.lpPlace))
assert(before.lpClaim == "spot", "setup lpClaim: " .. tostring(before.lpClaim))
assert(before.lpHab:match("^area:"), "setup lpHab: " .. tostring(before.lpHab))
assert(before.lpPacked:match("^area:"), "setup lpPacked: " .. tostring(before.lpPacked))
assert(before.spotApproach == "ready", "setup spotApproach: " .. tostring(before.spotApproach))
assert(before.pUnownedClaim == "spot", "setup pUnownedClaim: " .. tostring(before.pUnownedClaim))
assert(before.pUnownedHabAnswer:match("^area:"), "setup pUnownedHabAnswer: " .. tostring(before.pUnownedHabAnswer))
assert(before.pOwnedHab == "area", "setup pOwnedHab: " .. tostring(before.pOwnedHab))
assert(before.uiHabDrawn == "drawn", "setup uiHabDrawn: " .. tostring(before.uiHabDrawn))
assert(before.lastMap == AWAY2, "setup lastMap: " .. tostring(before.lastMap))
assert(before.bestUnowned == AWAY2, "setup bestUnowned: " .. tostring(before.bestUnowned))
assert(before.searchAway == ("Zone " .. AWAY2), "setup searchAway: " .. tostring(before.searchAway))
assert(before.localRow == 2, "setup localRow: " .. tostring(before.localRow))
assert(before.warmedRank == 2, "setup warmedRank: " .. tostring(before.warmedRank))
assert(S.owners.provider == nil, "provider owner must not exist")

-- Force full GC, verify unowned off-zone geometry was freed while drawn geometry survived, then ask ONCE
collectgarbage("collect")
collectgarbage("collect")
assert(S.projections["habitat:object:99103:" .. AWAY] == nil, "unowned nav.find habitat geometry must be GC-collected")
assert(S.projections["habitat:object:99107:" .. AWAY] == nil, "unowned live_place habitat geometry must be GC-collected")
assert(S.projections["habitat:object:99110:" .. AWAY] == nil, "unowned page habitat geometry must be GC-collected")
assert(S.projections["packed:npc:99118:" .. AWAY] == nil, "unowned packed geometry must be GC-collected")
assert(S.places["99101:" .. AWAY] == nil and S.places["99105:" .. AWAY] == nil, "unowned off-zone personal geometry must be GC-collected")
assert(S.projections["habitat:object:99111:" .. AWAY] ~= nil, "owned page must retain its habitat geometry")
assert(S.projections["habitat:object:99112:" .. AWAY] ~= nil, "mounted UI reader must retain its habitat geometry")

local after = askOnce()
for k, v in pairs(before) do
    assert(after[k] == v, "GC changed " .. k .. ": " .. tostring(v) .. " -> " .. tostring(after[k]))
end
assert(S.owners.provider == nil, "provider owner must not be created after GC")

-- Closing drawing owners releases their weak geometry while compact answers remain in S.answers
uiReader.close()
WC.Kept("Core/Pages").providers.compendium.close(pageOwner)
collectgarbage("collect")
collectgarbage("collect")
assert(S.projections["habitat:object:99111:" .. AWAY] == nil, "closing pageOwner must release habitat geometry")
assert(S.projections["habitat:object:99112:" .. AWAY] == nil, "closing uiReader must release habitat geometry")
assert(S.answers["habitat:object:99111:" .. AWAY] ~= nil and S.answers["habitat:object:99112:" .. AWAY] ~= nil,
    "compact answers must remain after drawing owners close")

-- Re-decoding a pack claim into a fresh table (as Claims.cache does after GC) must still hit Store.answers
local freshCopy = { name = "LiveClaim Box", windows = {}, offers = {}, takes = {},
    points = { [AWAY] = { { x = 230, y = 330 }, { x = 240, y = 335 } } } }
syntheticClaims[#syntheticClaims + 1] = freshCopy
S.catalogue.objects[99106] = nil
C.Claims.cache.object[99106] = freshCopy
local _, lpReDecoded = resolve("object:99106")
assert(lpReDecoded and lpReDecoded.locationKind == "spot" and not next(S.jobs),
    "re-decoded pack claim after Claims.cache GC must still hit Store.answers without re-solving")

C.Fused.Lookup, C.Fused.Header, C.Fused.Ground = origLookup, origHeader, origGround
WC.Use = use
