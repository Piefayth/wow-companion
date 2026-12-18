local C = HarvestChecklist
local S, X, B, Cl, Fmt = C.BookStore, C.BookIndex, C.Book, C.Claims, C.BookFormat
local List, Entity, Item, Recipe, Zone, Spell, P =
    C.BookListModel, C.BookEntityModel, C.BookItemModel, C.BookRecipeModel,
    C.BookZoneModel, C.BookSpellModel, C.BookPlaces
local nav, api, src = PROVIDED.nav, PROVIDED.compendium, PROVIDED.itemSource

-- Map & player overrides
C_TooltipInfo.GetHyperlink = function() return nil end
HIDE = {}
local PLAYER_MAP, PLAYER_X, PLAYER_Y, PLAYER_FACTION = 1429, 0.415, 0.658, "Alliance"
C_Map.GetBestMapForUnit = function() return PLAYER_MAP end
C_Map.GetPlayerMapPosition = function(m)
    if m == PLAYER_MAP then return { x = PLAYER_X, y = PLAYER_Y } end
end
C_Map.GetMapWorldSize = function() return 1000, 1000 end
C_Map.GetMapInfo = function(m) return { mapID = m, name = "Zone " .. tostring(m), mapType = 3, parentMapID = 1 } end
C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
UnitFactionGroup = function() return PLAYER_FACTION, PLAYER_FACTION end
C.Game.PlayerFaction = function() return PLAYER_FACTION end
WC.Use = function(name) return PROVIDED[name] end
WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method] ~= nil) end
-- Make C_QuestLog deterministic (don't use mod-3 stub from GAME)
local ON_QUEST, READY_QUEST = {}, {}
C_QuestLog.IsOnQuest = function(q) return ON_QUEST[q] == true end
C_QuestLog.ReadyForTurnIn = function(q) return READY_QUEST[q] == true end
C.Game.OnQuest = function(q) return ON_QUEST[q] == true end

C.Read()
for i = 1, 200 do TICK(0.05, true); if C.Ready() and S.known() then break end end
S.sliceEnd = math.huge
for i = 1, 200 do
    S.solve()
    S.resolve()
    TICK(0.05, true)
    if S.claimsPlaced() then break end
end

PACKS_RESULT = {
    faction_census_K4 = {},
    entity_pages = { npc = {}, object = {}, item = {}, quest = {}, recipe = {}, spell = {} },
    agent_tools = { thing = {}, map = {}, live_place = {}, nav_find = {} },
    nav_nearest = {},
    panel_links = {},
    search = {},
}

local function spotSnap(sp)
    if not sp then return nil end
    return {
        map = sp.map, x = sp.x, y = sp.y,
        source = sp.source, locationKind = sp.locationKind,
        service = sp.service, role = sp.role, id = sp.id,
    }
end
local function sectionSnap(secs)
    local out = {}
    for _, sec in ipairs(secs or {}) do
        local rows = {}
        for i, r in ipairs(sec.rows or {}) do
            if i <= 12 then
                rows[#rows + 1] = {
                    key = r.key, name = r.name, right = r.right,
                    unseen = r.unseen == true, relation = r.relation,
                }
            end
        end
        out[#out + 1] = {
            key = sec.key, heading = sec.heading,
            row_count = #(sec.rows or {}),
            rows = rows,
        }
    end
    return out
end
local function settleEntity(kind, id)
    local e = S.entry(kind, id)
    if not e then return nil end
    for map in pairs(e.maps or {}) do S.placeOf(e, map) end
    S.sliceEnd = math.huge
    S.solve()
    S.resolve()
    return e
end

-- ===== B2: Full-pack K4 faction census across all EG Link NPCs =====
local fmtOnly, provOnly, bothAgree, bothDisagree = 0, 0, 0, 0
for id in pairs(CompendiumEGLink.npc or {}) do
    local e = S.entry("npc", id)
    if e then
        local fs = Fmt.npcSide(e)
        local react = e.claims and e.claims.react
        local a, h = react and react.A and react.A >= 4, react and react.H and react.H >= 4
        local ps = (a and not h) and "A" or (h and not a) and "H" or nil
        if fs and not ps then fmtOnly = fmtOnly + 1
        elseif ps and not fs then provOnly = provOnly + 1
        elseif fs and ps then
            if fs == ps then bothAgree = bothAgree + 1 else bothDisagree = bothDisagree + 1 end
        end
    end
end
PACKS_RESULT.faction_census_K4 = {
    finding = "Disagreement 3 (Probe 3): BookFormat.npcSide vs Provide.faction split across EG Link pack",
    decision = "Design §2.2 & §3.3 K4: Single Facts.NpcSide rule eliminates all splits",
    target_step = "Step 3",
    fmt_only = fmtOnly,
    provide_only = provOnly,
    both_agree = bothAgree,
    both_disagree = bothDisagree,
}

-- ===== B1: Sampled real-pack entities (§3.2) =====
local sampleNpcs = { 467, 1776, 54, 228, 1, 3128, 7156, 9033, 227853, 11098 }
for _, id in ipairs(sampleNpcs) do
    local e = settleEntity("npc", id)
    local where = {}
    for _, r in ipairs(Entity.whereRows(e) or {}) do
        where[#where + 1] = { key = r.key, name = r.name, right = r.right, unseen = r.unseen == true, relation = r.relation }
    end
    local svcs = {}
    for _, r in ipairs(Entity.serviceRows(e) or {}) do svcs[#svcs + 1] = r.name end
    local page = WC.Pages.Resolve("npc:" .. id)
    PACKS_RESULT.entity_pages.npc[tostring(id)] = {
        name = Fmt.nameOf(e),
        title = Fmt.titleOf(e),
        side = Fmt.npcSide(e),
        atlas = Fmt.entryAtlas(e),
        referenceOnly = e.referenceOnly == true,
        sections = sectionSnap(Entity.sections(e)),
        where_rows = where,
        service_rows = svcs,
        sell_count = #(Entity.sellRows(e) or {}),
        teach_count = #(Entity.teachRows(e) or {}),
        placeSpot = spotSnap(page and page.placeSpot),
    }
    local th = api.thing("npc", id)
    PACKS_RESULT.agent_tools.thing["npc:" .. id] = {
        name = th.name, title = th.title, atlas = th.atlas, where = th.where,
        locationKind = th.locationKind, services = th.services,
        spot_count = #(th.spots or {}),
        spot1 = spotSnap(th.spots and th.spots[1]),
        ware_count = #(th.wares or {}),
        lesson_count = #(th.lessons or {}),
        quest_count = #(th.quests or {}),
        drop_count = #(th.drops or {}),
        claimed = th.claimed and {
            kills = th.claimed.kills, windows = th.claimed.windows, place = th.claimed.place,
        } or nil,
        has_baseline = th.baseline_unverified ~= nil,
    }
    local sr = src.npc(id)
    PACKS_RESULT.agent_tools.thing["itemSource:npc:" .. id] = {
        name = sr.name, faction = sr.faction, locationKind = sr.locationKind,
        spawn_count = #(sr.spawns or {}),
        spawn1 = spotSnap(sr.spawns and sr.spawns[1]),
    }
end

-- NPC 7156 resolved place on map 1448 (verify Lua eg_died/DropTables suppresses Baseline)
local e7156 = settleEntity("npc", 7156)
local p7156 = S.placeOf(e7156, 1448)
PACKS_RESULT.agent_tools.map["npc:7156:1448"] = {
    source = p7156 and p7156.source or nil,
    rank = p7156 and p7156.rank or nil,
    reference = p7156 and p7156.reference or false,
    spots = p7156 and #(p7156.spots or {}) or 0,
    areas = p7156 and #(p7156.areas or {}) or 0,
}
local m54 = api.map("npc", 54, 1429, "repair")
PACKS_RESULT.agent_tools.map["npc:54:1429:repair"] = {
    place = spotSnap(m54 and m54.place),
    marks = m54 and #(m54.marks or {}) or 0,
}

-- Sampled Objects: 656399 (Guild Vault), 644437 (Mailbox), 1731 (Copper Vein), 33 (Baseline-only Locked Chest)
local sampleObjs = { 656399, 644437, 1731, 33 }
for _, id in ipairs(sampleObjs) do
    local e = settleEntity("object", id)
    local page = WC.Pages.Resolve("object:" .. id)
    PACKS_RESULT.entity_pages.object[tostring(id)] = {
        name = Fmt.nameOf(e),
        atlas = Fmt.entryAtlas(e),
        referenceOnly = e.referenceOnly == true,
        sections = sectionSnap(Entity.sections(e)),
        placeSpot = spotSnap(page and page.placeSpot),
    }
    local th = api.thing("object", id)
    PACKS_RESULT.agent_tools.thing["object:" .. id] = {
        name = th.name, locationKind = th.locationKind, where = th.where,
        spot_count = #(th.spots or {}),
        spot1 = spotSnap(th.spots and th.spots[1]),
        has_baseline = th.baseline_unverified ~= nil,
    }
end

-- Sampled Quests: 109 (split EG Link + Baseline givers), 4941 (chain), 376 (alsoDone)
local sampleQuests = { 109, 4941, 376 }
for _, id in ipairs(sampleQuests) do
    local givers = {}
    for _, g in ipairs(Zone.parties(id, "givers") or {}) do
        givers[#givers + 1] = { key = Fmt.keyOf(g.entity), source = g.source }
    end
    local enders = {}
    for _, g in ipairs(Zone.parties(id, "enders") or {}) do
        enders[#enders + 1] = { key = Fmt.keyOf(g.entity), source = g.source }
    end
    local ref = Zone.reference(id)
    local refGivers = {}
    for _, g in ipairs(ref and ref.givers or {}) do refGivers[#refGivers + 1] = Fmt.keyOf(g) end
    PACKS_RESULT.entity_pages.quest[tostring(id)] = {
        givers = givers,
        enders = enders,
        baseline_gap_givers = refGivers,
        sections = sectionSnap(Zone.questSections(id)),
    }
    local th = api.thing("quest", id)
    PACKS_RESULT.agent_tools.thing["quest:" .. id] = {
        title = th.title,
        giver_count = #(th.givers or {}),
        turnin_count = #(th.turnins or {}),
        prev = th.prev, next = th.next,
        alsoDone = th.alsoDone and { members = th.alsoDone.members, before = th.alsoDone.before } or nil,
    }
end
-- Quest 109 state variations (not on quest / on quest / ready)
for _, st in ipairs({ { "available", false, false }, { "active", true, false }, { "ready", true, true } }) do
    ON_QUEST[109], READY_QUEST[109] = st[2], st[3]
    local pr = WC.Pages.Row("quest:109", "q:", nil)
    local pg = WC.Pages.Resolve("quest:109")
    PACKS_RESULT.panel_links["quest109:" .. st[1]] = {
        right = pr and pr.right or nil,
        spot = spotSnap(pr and pr.spot),
        placeSpot = spotSnap(pg and pg.placeSpot),
    }
end
ON_QUEST[109], READY_QUEST[109] = false, false

-- Sampled Items: 11816 (Hand of Justice), 252850 (currency vendor), 271994 (quest reward),
--                4870 (quest-only drop), 18675 (Baseline-only), 5966 (crafted Guardian Gloves), 101 (AH-listed)
local sampleItems = { 11816, 252850, 271994, 4870, 18675, 5966, 101 }
for _, id in ipairs(sampleItems) do
    local waySecs = Item.itemWaySections(id)
    local ws = {}
    for _, sec in ipairs(waySecs or {}) do
        ws[#ws + 1] = { way = sec.way, label = sec.label, count = #(sec.rows or {}) }
    end
    local isrc = src.sources(id)
    local types = {}
    for _, r in ipairs(isrc or {}) do types[r.type] = (types[r.type] or 0) + 1 end
    PACKS_RESULT.entity_pages.item[tostring(id)] = {
        name = Cl.ItemName(id) or C_Item.GetItemNameByID(id),
        short_way = Recipe.itemWayShort(id),
        way_sections = ws,
        itemSource_types = types,
        itemSource_count = #(isrc or {}),
    }
    local th = api.thing("item", id)
    PACKS_RESULT.agent_tools.thing["item:" .. id] = {
        name = th.name,
        way_count = #(th.ways or {}),
        has_baseline = th.baseline_unverified ~= nil,
    }
end

-- Sampled Recipe (7156 Guardian Gloves), Spell (133), Encounter (236), Instance (230), Zone (1429)
PACKS_RESULT.entity_pages.recipe["7156"] = {
    sections = sectionSnap(Recipe.recipeSections(7156)),
    learn_short = Recipe.learnShort(7156),
    skill_words = Recipe.skillWords(7156),
}
PACKS_RESULT.entity_pages.spell["133"] = {
    sections = sectionSnap(Spell.sections(133, S.block({ key = "spell:133" }))),
}
local enc236 = api.thing("encounter", 236)
PACKS_RESULT.agent_tools.thing["encounter:236"] = {
    name = enc236.name, kills = enc236.kills, place = enc236.place, where = enc236.where,
    spot_count = #(enc236.spots or {}),
}
local inst230 = api.thing("instance", 230)
PACKS_RESULT.agent_tools.thing["instance:230"] = { name = inst230.name }
local zone1429 = api.zone(1429)
PACKS_RESULT.agent_tools.thing["zone:1429"] = {
    known = zone1429.known, seen = zone1429.seen, pending = zone1429.pending,
}

-- B3: Full-pack service and trainer destinations (deterministic instruction work). A full
-- collection before each call keeps the collector's timing, which the packs' sizes move, out of
-- every measurement on base and head alike (a weak cache anywhere on the path would otherwise
-- be rebuilt inside some calls and not others).
NEAREST_WORK = {}
local nearestFull = {
    "vendor", "repair", "mailbox", "bank", "flight", "innkeeper",
    "auction", "stable", "class", "trainer",
}
local nearestPeak, nearestTotal = 0, 0
for _, k in ipairs(nearestFull) do
    collectgarbage("collect")
    local w0 = WORK_INSTRUCTIONS()
    local pt, allPts, pend = nav.nearest(k)
    local w = WORK_INSTRUCTIONS() - w0
    NEAREST_WORK[k] = w
    nearestPeak = math.max(nearestPeak, w)
    nearestTotal = nearestTotal + w
    -- Ensure no baseline_unverified spot leaked into nav.nearest
    for _, sp in ipairs(allPts or {}) do
        assert(sp.source ~= "baseline_unverified", "nav.nearest(" .. k .. ") returned baseline_unverified")
    end
    PACKS_RESULT.nav_nearest[k] = {
        count = #(allPts or {}),
        pending = pend,
        first = pt and { npc = pt.npc, object = pt.object, map = pt.map, service = pt.service, source = pt.source } or nil,
    }
end
for _, line in ipairs({ 165, 356, 185 }) do
    collectgarbage("collect")
    local w0 = WORK_INSTRUCTIONS()
    local pt, allPts, pend = nav.nearest("trainer", line)
    local w = WORK_INSTRUCTIONS() - w0
    NEAREST_WORK["trainer_" .. line] = w
    nearestPeak = math.max(nearestPeak, w)
    nearestTotal = nearestTotal + w
    PACKS_RESULT.nav_nearest["trainer:" .. line] = {
        count = #(allPts or {}), pending = pend,
        first = pt and { npc = pt.npc, map = pt.map, source = pt.source } or nil,
    }
end
NEAREST_WORK.peak = nearestPeak
NEAREST_WORK.total = nearestTotal

-- ===== B4 & B5: Targeted full-pack nav.find, live_place, and pages (settled, single-shot GC-invariant) =====
local function settleJobs()
    S.sliceEnd = math.huge
    for _ = 1, 200 do
        if not next(S.jobs) then break end
        S.solve()
    end
end
local function findIdsOnce(q)
    local hits = nav.find(q) or {}
    local out = {}
    for _, h in ipairs(hits) do
        out[#out + 1] = { kind = h.kind, id = h.id, name = h.name, locationKind = h.locationKind, source = h.source }
    end
    return out
end
local function findIds(q)
    local out
    for _ = 1, 20 do
        out = findIdsOnce(q)
        local pending = false
        for _, h in ipairs(out) do
            if h.locationKind == "pending" then pending = true; break end
        end
        if not pending then break end
        settleJobs()
    end
    return out
end
local function livePlaceOnce(target, role)
    LIVE_PLACE_ARGS.role = role
    local p, v = LIVE_PLACE_RESOLVE(target)
    LIVE_PLACE_ARGS.role = nil
    return {
        spot = spotSnap(p),
        locationKind = v and v.locationKind or nil,
        role = v and v.role or nil,
    }
end
local function livePlace(target, role)
    local out
    for _ = 1, 20 do
        out = livePlaceOnce(target, role)
        if out.locationKind ~= "pending" then break end
        settleJobs()
    end
    return out
end
local function pageSnap(pg)
    return {
        waiting = pg and pg.waiting == true or false,
        placeSpot = spotSnap(pg and pg.placeSpot),
        mapPlace = spotSnap(pg and pg.map and pg.map.place),
    }
end
local pageOwner = {}
local uiReader = S.mount()
local uiEnt = { place = P.thing("object:656399") }
local function pagesOnce()
    local unowned = WC.Pages.Resolve("object:656399")
    local owned = WC.Pages.Resolve("object:656399", { owner = pageOwner })
    local uiModel = S.read(uiReader, List.of, uiEnt)
    local eVault = S.entry("object", 656399)
    local uiSub = S.read(uiReader, P.subject, eVault)
    return {
        unowned = pageSnap(unowned),
        owned = pageSnap(owned),
        ui_waiting = uiModel and uiModel.waiting == true or false,
        ui_pending = uiSub and uiSub.pending == true or false,
        ui_map = uiSub and uiSub.map or nil,
        ui_spots = uiSub and uiSub.placed and #(uiSub.placed.spots or {}) or 0,
    }
end
local function settlePages()
    local out
    for _ = 1, 20 do
        out = pagesOnce()
        if not out.unowned.waiting and not out.owned.waiting and not out.ui_waiting and not out.ui_pending then break end
        settleJobs()
    end
    return out
end
local function runAgentQueries(settle)
    local f = settle and findIds or findIdsOnce
    local lp = settle and livePlace or livePlaceOnce
    local pg = settle and settlePages or pagesOnce
    return {
        nav_find = {
            corina_repair = f({ kind = "npc", name = "Corina Steele", role = "repair", any = true }),
            guild_vault_bank = f({ kind = "object", name = "Guild Vault", role = "bank" }),
            guild_vault_guildBanker = f({ kind = "object", name = "Guild Vault", role = "guildBanker" }),
            avette_by_name = f({ kind = "npc", name = "Avette Fellwood", any = true }),
            quest109_starts = f({ kind = "quest", name = "Report to Gryan Stoutmantle", role = "starts" }),
            quest109_ends = f({ kind = "quest", name = "Report to Gryan Stoutmantle", role = "ends" }),
        },
        live_place = {
            ["npc:54"] = lp("npc:54"),
            ["object:656399"] = lp("object:656399"),
            ["quest:109:starts"] = lp("quest:109", "starts"),
            ["quest:109:ends"] = lp("quest:109", "ends"),
        },
        pages = pg(),
    }
end
local gcDiffs = {}
local function sameValue(a, b, path)
    if type(a) ~= type(b) then
        gcDiffs[#gcDiffs + 1] = (path or "$") .. ": type " .. type(a) .. " ~= " .. type(b)
        return
    end
    if type(a) ~= "table" then
        if a ~= b then gcDiffs[#gcDiffs + 1] = (path or "$") .. ": " .. tostring(a) .. " ~= " .. tostring(b) end
        return
    end
    for k, v in pairs(a) do sameValue(v, b[k], (path or "$") .. "." .. tostring(k)) end
    for k, v in pairs(b) do
        if a[k] == nil then gcDiffs[#gcDiffs + 1] = (path or "$") .. "." .. tostring(k) .. ": extra key after GC" end
    end
end
runAgentQueries(true)
local withoutGC = runAgentQueries(false)
collectgarbage("collect")
collectgarbage("collect")
local withGC = runAgentQueries(false)
sameValue(withoutGC, withGC, "agent_queries_gc")
GC_DIFFS = gcDiffs
local close = WC.Kept("Core/Pages").providers.compendium.close
if close then close(pageOwner) end
uiReader.close()
PACKS_RESULT.agent_tools.nav_find = withoutGC.nav_find
PACKS_RESULT.agent_tools.live_place = withoutGC.live_place

-- ===== B6: Full-pack Search (bounded warm index) =====
local packQueries = {
    "corina steele", "avette fellwood", "guild vault",
    "report to gryan", "hand of justice", "general angerforge",
    "guardian gloves", "deadwood den watcher",
}
for _, q in ipairs(packQueries) do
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
            hits[#hits + 1] = { key = r.key, name = r.name, right = r.right, why = r.why, unseen = r.unseen == true }
            if #hits >= 10 then break end
        end
    end
    reader.close()
    PACKS_RESULT.search[q] = hits
end
