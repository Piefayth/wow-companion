local C = HarvestChecklist
local B, R, S, X, Fmt = C.Book, C.Game, C.BookStore, C.BookIndex, C.BookFormat
R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
C.Map = function() return mapDim end
R.PlayerMap = function() return MAP end
R.PlayerPlace = function() return 0.5, 0.5 end
C.Read()
for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
assert(S.mapsReady())
S.wake()
assert(S.warmedMap == MAP and S.during)

-- Finding 3a: Store.localRow must refresh NPC name after general TOOLTIP_DATA_UPDATE.
local origId, origTip = R.CreatureIdentity, R.TooltipUpdate
local npcName, npcTitle = nil, nil
R.CreatureIdentity = function(id)
    if id == 12345 then return npcName, nil, nil, npcName ~= nil end
    if id == 55510 then return "Randal", npcTitle, nil, npcTitle ~= nil end
    return origId(id)
end
R.TooltipUpdate = function(arg)
    if arg == nil then return true end
    return origTip(arg)
end
S.onRecord({ kind = "unit", npc = 12345, map = MAP, x = 500, y = 500 }, 10, "me")
local eNpc = assert(S.entry("npc", 12345))
local place12345 = { spots = { { x = 500, y = 500, r = 0 } }, areas = {} }
S.places["12345:" .. MAP] = place12345
S.answers["place:npc:12345:" .. MAP] = { facts = C.Facts(), rev = C.Places.EvidenceRev(C.Facts(), 12345, MAP), value = place12345 }
local r1 = S.localRow(eNpc, MAP, 500, 500)
assert(r1.name == "Creature 12345", r1.name)
npcName = "Bramwell"
C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
S.dirty("npc")
local r2 = S.localRow(eNpc, MAP, 500, 500)
assert(r2.name == "Bramwell", "stale localRow NPC name after general tooltip update: " .. tostring(r2.name))

-- Finding 3b: Store.localRow must refresh object name after item arrival.
local origItemName = R.ItemName
local itemName = nil
R.ItemName = function(id)
    if id == 77701 then return itemName end
    return origItemName(id)
end
S.onRecord({ kind = "loot", src = "object", id = 55501, map = MAP, x = 500, y = 500, items = { [77701] = 1 } }, 11, "me")
local eObj = assert(S.entry("object", 55501))
local ro1 = S.localRow(eObj, MAP, 500, 500)
assert(ro1.name == "Container", ro1.name)
itemName = "Silver Ore"
Fmt.arrived("items", 77701)
S.dirty("item", 77701)
local ro2 = S.localRow(eObj, MAP, 500, 500)
assert(ro2.name == "Silver Ore (container)", "stale localRow object name after item arrival: " .. tostring(ro2.name))
R.ItemName = origItemName

-- Finding 3c: Store.localRow must refresh quest-object name after quest arrival.
local origQuestTitle = R.QuestTitle
local qTitle = nil
R.QuestTitle = function(id)
    if id == 88801 then return qTitle end
    return origQuestTitle(id)
end
S.onRecord({ kind = "offer", src = "object", id = 55502, map = MAP, x = 500, y = 500, rows = { { quest = 88801, state = "offer" } } }, 12, "me")
local eQObj = assert(S.entry("object", 55502))
local rq1 = S.localRow(eQObj, MAP, 500, 500)
assert(rq1.name == "Something with a quest", rq1.name)
qTitle = "Wanted: Hogger"
Fmt.arrived("quests", 88801)
S.dirty("quest", 88801)
local rq2 = S.localRow(eQObj, MAP, 500, 500)
assert(rq2.name == "Wanted: Hogger (object)", "stale localRow quest-object name: " .. tostring(rq2.name))
R.QuestTitle = origQuestTitle

-- Finding 3d: Store.dirty("list") with key == nil must flush Store.during.rows.
assert(next(S.during.rows) ~= nil)
S.dirty("list")
assert(next(S.during.rows) == nil, "Store.dirty('list') with nil key left stale Store.during.rows")

-- Finding 4: FX.ans[e] must invalidate on general TOOLTIP_DATA_UPDATE so riding trainers update.
S.onRecord({ kind = "unit", npc = 55510, map = MAP, x = 510, y = 510 }, 13, "me")
local eRider = assert(S.entry("npc", 55510))
local beforeAns = X.answersOf(eRider)
assert(not beforeAns.riding)
npcTitle = "Riding Trainer"
C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
local afterWanted = X.answersOf(eRider, { X.pick("riding") })
assert(afterWanted.riding == "yes", "stale FX.ans[e] defeated general TOOLTIP_DATA_UPDATE (wanted)")
local afterFull = X.answersOf(eRider)
assert(afterFull.riding == "yes", "stale FX.ans[e] defeated general TOOLTIP_DATA_UPDATE (full)")

R.CreatureIdentity, R.TooltipUpdate = origId, origTip
