local C = HarvestChecklist
local B, T, R, S, X, L, P, Fmt = C.Book, C.Places, C.Game, C.BookStore, C.BookIndex, C.BookListModel, C.BookPlaces, C.BookFormat
R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
R.MapOrigin = function(id) return 1, 1000, 1000 end
local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
C.Map = function() return mapDim end
R.PlayerMap = function() return MAP end
R.PlayerPlace = function() return 0.1, 0.1 end
R.PlayerFaction = function() return "Alliance" end
local mapArt = 1001
R.MapArtID = function() return mapArt end
local curMe = "charA"
C.Sources.CharacterID = function() return curMe end
Fmt.me = C.Sources.CharacterID
local doneQuests, onQuests = {}, {}
R.QuestDone = function(q) return doneQuests[q] == true end
R.QuestReady = function() return false end
R.OnQuest = function(q) return onQuests[q] == true end

C.Read()
for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
assert(S.mapsReady())

-- Helper to settle List.prepare for Home.
local reader = S.mount(function() end)
local ent = { place = P.home() }
local function settleHome()
    local m = L.prepare(ent, nil, reader)
    if S.pending(reader.model) then
        for i = 1, 50 do
            TICK(.05, true)
            if not S.pending(reader.model) then break end
        end
        m = L.prepare(ent, nil, reader)
    end
    return m
end

-- Finding 2a: Fmt.me() character identity must be part of homeCurrent.
S.onRecord({ kind = "offer", src = "npc", id = 66001, map = MAP, x = 100, y = 100,
    rows = { { quest = 66101, state = "offer" } } }, 10, "charA")
local mA = settleHome()
assert(mA.homeFacts[1][2] == "1", "expected 1 todo for charA, got " .. tostring(mA.homeFacts[1][2]))
curMe = "charB"
local mB = settleHome()
assert(mB.homeFacts[1][2] == "0", "reused charA todo count for charB: " .. tostring(mB.homeFacts[1][2]))

-- Finding 2b: QUEST_TURNED_IN and QUEST_REMOVED (without QUEST_LOG_UPDATE) must invalidate Home.
curMe = "charA"
assert(settleHome().homeFacts[1][2] == "1")
local homeEvFrame = WC.KeptFrame("HarvestChecklist/Home")
local onEv = homeEvFrame:GetScript("OnEvent")
doneQuests[66101] = true
onEv(homeEvFrame, "QUEST_TURNED_IN", 66101)
assert(settleHome().homeFacts[1][2] == "0", "QUEST_TURNED_IN did not invalidate cached Home todo count")

doneQuests[66101] = false
onQuests[66101] = true
onEv(homeEvFrame, "QUEST_ACCEPTED", 66101)
assert(settleHome().homeFacts[1][2] == "0")
onQuests[66101] = false
onEv(homeEvFrame, "QUEST_REMOVED", 66101)
assert(settleHome().homeFacts[1][2] == "1", "QUEST_REMOVED did not invalidate cached Home todo count")

-- Finding 2c: dev-load reload of BookListModel.lua must not reset quest revision counter to 0.
doneQuests[66101] = true
assert(loadstring(BLM_SRC, "@addon/Harvest_Checklist/BookListModel.lua"))()
L = C.BookListModel
assert(settleHome().homeFacts[1][2] == "0", "dev-load reload of BookListModel.lua reused stale ent.prepared")
doneQuests[66101] = false

-- Finding 5a: Phase art ID (R.MapArtID) change on same map must invalidate nearestAll / Home.
S.onRecord({ kind = "vendor", npc = 66002, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 20, "charA")
local ePhase = assert(S.entry("npc", 66002))
C.Facts().rev["66002:" .. MAP] = { n = 1 }
local place66002 = { spots = { { x = 100, y = 100, r = 0 }, { x = 400, y = 400, r = 0 } }, areas = {} }
S.places["66002:" .. MAP] = place66002
S.answers["place:npc:66002:" .. MAP] = { facts = C.Facts(), rev = 1, value = place66002 }
-- Interactions on two different phases (1001 at 100,100; 1002 at 400,400)
C.Facts().interactions[66002] = {
    { map = MAP, service = "merchant", art = 1001, source = "direct_window",
      surface = { c = 1, x = 900, y = 900, z = 0, ze = 0.1, mapX = 100, mapY = 100 } },
    { map = MAP, service = "merchant", art = 1002, source = "direct_window",
      surface = { c = 1, x = 600, y = 600, z = 0, ze = 0.1, mapX = 400, mapY = 400 } },
}
mapArt = 1001
local function tileRight(model, key)
    for _, it in ipairs(model.items) do if it.key == key then return it.right end end
end
local mPhase1 = settleHome()
local dPhase1 = tileRight(mPhase1, "pick:vendor")
assert(dPhase1 == "0 yd", "expected 0 yd in phase 1001, got " .. tostring(dPhase1))
mapArt = 1002
local mPhase2 = settleHome()
local dPhase2 = tileRight(mPhase2, "pick:vendor")
assert(dPhase2 ~= "0 yd" and dPhase2 ~= dPhase1, "phase art change reused wrong-phase distance: " .. tostring(dPhase2))

-- Finding 5b: Post-dialog `at` corroboration (`v.fixes = {fix}`) must bump EvidenceRev and invalidate candidates.
S.onRecord({ kind = "vendor", npc = 66003, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 30, "charA")
local eCorr = assert(S.entry("npc", 66003))
C.Facts().rev["66003:" .. MAP] = { n = 1 }
local place66003 = { spots = { { x = 100, y = 100, r = 0 }, { x = 400, y = 400, r = 0 } }, areas = {} }
S.places["66003:" .. MAP] = place66003
S.answers["place:npc:66003:" .. MAP] = { facts = C.Facts(), rev = 1, value = place66003 }
local facts = C.Facts()
facts.interactions[66003] = {
    { map = MAP, service = "merchant", art = 1002, x = 400, y = 400, enterX = 400, enterY = 400,
      source = "approach", services = {} },
}
facts.scopes["s1"] = {
    schema = 17, trust = true, stretch = 1, k = 1, art = 1002, lastMap = MAP,
    close = { L1 = { npc = 66003, map = MAP, x = 400, y = 400, visit = 1, opened = 50 } },
}
local _, sBefore = L.nearestAll()
local revBefore = T.EvidenceRev(facts, 66003, MAP)
T.Add(facts, { kind = "at", map = MAP, x = 400, y = 400, art = 1002, z = 10, ze = 0.1, ms = 100 }, 50, "s1")
local revAfter = T.EvidenceRev(facts, 66003, MAP)
assert(revAfter > revBefore, "post-dialog at corroboration did not bump EvidenceRev")
local _, sAfter = L.nearestAll()
assert(sAfter ~= sBefore, "post-dialog at corroboration reused stale services cache")

-- Finding 5c: C.Fused.Packs() swap before Store.wake() must invalidate candidates.
local _, sPack1 = L.nearestAll()
CompendiumPlaces = { shipped = { schema = 4, step = 4, maps = {}, entries = {} } }
local _, sPack2 = L.nearestAll()
assert(sPack2 ~= sPack1, "C.Fused.Packs() swap before Store.wake() reused stale services cache")
CompendiumPlaces = nil
