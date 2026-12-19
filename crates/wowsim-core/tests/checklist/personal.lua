local C = HarvestChecklist
local S, X, B, Cl, Fmt = C.BookStore, C.BookIndex, C.Book, C.Claims, C.BookFormat
local List, Entity, Item, Recipe, Zone, P =
    C.BookListModel, C.BookEntityModel, C.BookItemModel, C.BookRecipeModel, C.BookZoneModel, C.BookPlaces
local nav, api, src = PROVIDED.nav, PROVIDED.compendium, PROVIDED.itemSource

local CUR_MAP = 1454
C_TooltipInfo.GetHyperlink = function() return nil end
HIDE = {}
C_Map.GetBestMapForUnit = function() return CUR_MAP end
C_Map.GetPlayerMapPosition = function(m) if m == CUR_MAP then return { x = 0.5, y = 0.5 } end end
C_Map.GetMapWorldSize = function() return 1000, 1000 end
C_Map.GetMapInfo = function(m) return { mapID = m, name = "Zone " .. tostring(m), mapType = 3, parentMapID = 1 } end
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
UnitFactionGroup = function() return "Horde", "Horde" end
C.Game.PlayerFaction = function() return "Horde" end
C_QuestLog.IsOnQuest = function() return false end
C_QuestLog.ReadyForTurnIn = function() return false end
C.Game.OnQuest = function() return false end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method] ~= nil) end

C.journal.before = HarvestDB.seq
C.journal.liveSeq = HarvestDB.seq
-- Finish verification before warming places so the initial snapshot has a fixed start.
local reader = C.Read()
for i = 1, 2000 do
    if C.LoadLog.read.ended then
        TICK(0.05, true)
        if S.known() then break end
    else
        WC.Step(reader, debugprofilestop() + WC.SLICE)
    end
end
assert(C.LoadLog.read.ended and S.known(), "player saves did not settle")
assert(C.JournalRestored(), "cached WoWSim checkpoint should restore directly")

S.sliceEnd = math.huge
for i = 1, 200 do
    S.solve()
    S.resolve()
    TICK(0.05, true)
    if S.claimsPlaced() then break end
end

SAVES_RESULT = {
    census = {},
    npcs = {},
    objects = {},
    quests = {},
    items = {},
    nearest_by_map = {},
    search = {},
}

local function sortedKeys(dir)
    local out = {}
    for k in C.Checkpoint.Keys(dir) do
        if type(k) == "number" then out[#out + 1] = k end
    end
    table.sort(out)
    return out
end

local npcIds = sortedKeys(S.book.npcs)
local objIds = sortedKeys(S.book.objects)
local questIds = sortedKeys(S.book.quests)
local itemIds = sortedKeys(S.book.items)
local npcMaps = {}

for _, id in ipairs(npcIds) do
    local e = S.entry("npc", id)
    for m in pairs(e.maps or {}) do npcMaps[m] = true end
    local ans = {}
    for _, p in ipairs(X.PICKS) do
        local a = X.answers(e, p)
        if a ~= "no" then ans[p.key] = a end
    end
    local th = api.thing("npc", id)
    SAVES_RESULT.npcs[tostring(id)] = {
        name = Fmt.nameOf(e),
        side = Fmt.npcSide(e),
        atlas = Fmt.entryAtlas(e),
        answers = ans,
        serviceWords = X.serviceWords(e),
        thing_services = th.services,
        locationKind = th.locationKind,
    }
end

for _, id in ipairs(objIds) do
    local e = S.entry("object", id)
    local th = api.thing("object", id)
    SAVES_RESULT.objects[tostring(id)] = {
        name = Fmt.nameOf(e),
        atlas = Fmt.entryAtlas(e),
        serviceWords = X.serviceWords(e),
        locationKind = th.locationKind,
    }
end

for _, id in ipairs(questIds) do
    local givers, enders = {}, {}
    for _, g in ipairs(Zone.parties(id, "givers") or {}) do givers[#givers + 1] = Fmt.keyOf(g.entity) end
    for _, g in ipairs(Zone.parties(id, "enders") or {}) do enders[#enders + 1] = Fmt.keyOf(g.entity) end
    SAVES_RESULT.quests[tostring(id)] = { givers = givers, enders = enders }
end

for _, id in ipairs(itemIds) do
    local ws = {}
    for _, sec in ipairs(Item.itemWaySections(id) or {}) do
        ws[#ws + 1] = (sec.way or sec.label or "?") .. ":" .. #(sec.rows or {})
    end
    SAVES_RESULT.items[tostring(id)] = {
        short_way = Recipe.itemWayShort(id),
        ways = ws,
    }
end

-- Home nearestAll on every map present in personal NPCs
local mapList = {}
for m in pairs(npcMaps) do mapList[#mapList + 1] = m end
table.sort(mapList)
for _, m in ipairs(mapList) do
    CUR_MAP = m
    local tallies = List.nearestAll()
    local snap = {}
    for _, p in ipairs(X.PICKS) do
        local r = tallies[p.key]
        snap[p.key] = {
            here = r.here, all = r.all, unchecked = r.unchecked,
            best = r.best and Fmt.keyOf(r.best.e) or nil,
            near = r.near and Fmt.keyOf(r.near.e) or nil,
        }
    end
    SAVES_RESULT.nearest_by_map[tostring(m)] = snap
end

-- 25-query Search corpus on player's saves
for _, q in ipairs(SAVES_CORPUS) do
    local reader = S.mount()
    local ent = { place = P.home(), find = q }
    List.prepare(ent, nil, reader)
    S.sliceEnd = math.huge
    for i = 1, 200 do
        if S.searchWork() == false then break end
        TICK(0.05, true)
        if reader.search and not reader.search.job then break end
    end
    local model = S.read(reader, List.homeItems, ent)
    local hits = {}
    for _, row in ipairs(model and model.items or {}) do
        if not row.heading and row.kind ~= "field" and row.key ~= "note" and not (row.key and row.key:find("^page:")) then
            local r = row.resolve and List.resolve(row) or row
            hits[#hits + 1] = r.key
            if #hits >= 10 then break end
        end
    end
    reader.close()
    SAVES_RESULT.search[q] = hits
end

SAVES_RESULT.census = {
    npcs = #npcIds, objects = #objIds, quests = #questIds,
    items = #itemIds, maps = mapList,
}
