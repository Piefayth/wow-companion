local C = HarvestChecklist
local S, X, B, Cl, Fmt = C.BookStore, C.BookIndex, C.Book, C.Claims, C.BookFormat
local List, Entity, Item, Recipe, Zone, P =
    C.BookListModel, C.BookEntityModel, C.BookItemModel, C.BookRecipeModel, C.BookZoneModel, C.BookPlaces
local nav, api, src = PROVIDED.nav, PROVIDED.compendium, PROVIDED.itemSource

local function settle()
    S.sliceEnd = math.huge
    local prev
    for i = 1, 300 do
        S.solve()
        S.resolve()
        TICK(0.05, true)
        if S.claimsReady() and X.built and not next(S.jobs) then
            local sig = (S.solves or 0) .. ":" .. tostring(X.built)
            if sig == prev then return end
            prev = sig
        else
            prev = nil
        end
    end
    error("roles fixture did not settle within 300 frames")
end

-- Plant K3: NPC 54 (Corina Steele) observed in Harvest with repair=false
S.onRecord({ kind = "dialog", what = "merchant", src = "npc", id = 54, map = 1429, x = 415, y = 658 }, 100, "c1")
S.onRecord({ kind = "vendor", npc = 54, map = 1429, x = 415, y = 658, repair = false,
    rows = { { item = 5004, price = 100, stack = 1, stock = -1, usable = true } } }, 101, "c1")

-- Plant K5: Harvest-only trainer 999901 BEFORE tooltip arrives
S.onRecord({ kind = "trainer", npc = 999901, map = 1431, x = 700, y = 440, reaction = 5, type = 0,
    rows = { { spell = 33388, cost = 1000, level = 20, state = "available" } } }, 102, "c1")

-- Plant K7: Harvest-only vendor 999903 selling Harvest-only item 999902
S.onRecord({ kind = "dialog", what = "merchant", src = "npc", id = 999903, map = 1431, x = 705, y = 440 }, 103, "c1")
S.onRecord({ kind = "vendor", npc = 999903, map = 1431, x = 705, y = 440, repair = false,
    rows = { { item = 999902, price = 250, stack = 1, stock = -1, usable = true } } }, 104, "c1")

settle()

-- Capture fixture results
RESULT = {
    picks_and_services = {},
    role_matrix = { npc = {}, object = {}, nearest = {} },
    search = {},
    map_and_guide = {},
    errands = {},
    panel_links = {},
    known_wrong = {},
}

-- ===== D5.3: Baseline-only NPC 228 BEFORE any personal Harvest record =====
local d53_name = nav.find({ kind = "npc", name = "Avette Fellwood", any = true })
local d53_role = nav.find({ kind = "npc", role = "repair", any = true, max = 50 })
local d53_title = nav.find({ kind = "npc", title = "Bowyer", any = true })
local function hasId(list, target)
    for _, h in ipairs(list or {}) do if h.id == target then return true end end
    return false
end
RESULT.known_wrong.D5_3_nav_find_baseline_role_and_title = {
    finding = "Design §5.3: nav.find queries Baseline only when name~='' and not title and not role",
    decision = "Decision 5.3: role queries in nav.find will return Tier 3 Baseline gap-fills tagged unverified, ranked below Tier 1/2, never where Tier 1/2 proved no/unchecked",
    target_step = "Step 2 / Step 3",
    by_name_includes_228 = hasId(d53_name, 228),
    by_role_repair_includes_228 = hasId(d53_role, 228),
    by_title_bowyer_includes_228 = hasId(d53_title, 228),
    by_name_source = d53_name[1] and d53_name[1].source or nil,
}

-- ===== A1: Quick picks & Services across every fixture entity =====
local svcIds = {
    {"npc", 7001}, {"npc", 7002}, {"object", 7003}, {"npc", 7004}, {"npc", 7005},
    {"npc", 7006}, {"npc", 7007}, {"npc", 7008}, {"npc", 7009}, {"npc", 7010},
    {"npc", 7011}, {"npc", 7012}, {"npc", 7013}, {"npc", 7014}, {"npc", 7015},
    {"npc", 7016}, {"npc", 7017}, {"npc", 7018}, {"npc", 7019}, {"object", 656399},
    {"npc", 7020}, {"npc", 7021}, {"npc", 7022}, {"npc", 7023}, {"npc", 7024},
    {"npc", 7025}, {"npc", 7026}, {"npc", 54}, {"npc", 228}, {"npc", 1}, {"npc", 467}, {"npc", 1776},
}
local function serviceRowNames(e)
    local out = {}
    for _, r in ipairs(Entity.serviceRows(e) or {}) do out[#out + 1] = r.name end
    return out
end
for _, spec in ipairs(svcIds) do
    local kind, id = spec[1], spec[2]
    local e = S.entry(kind, id)
    local key = kind .. ":" .. id
    local ans = {}
    for _, p in ipairs(X.PICKS) do
        local v = X.answers(e, p)
        if v ~= "no" then ans[p.key] = v end
    end
    local hints = kind == "npc" and X.serviceHints(e, Cl.BaselineNpc(id)) or {}
    local pickRows = {}
    for _, p in ipairs(X.PICKS) do
        local pr = List.pickRow(e, p, 1431, 730, 444)
        if pr then
            pickRows[p.key] = {
                relation = pr.relation,
                unchecked = pr.unchecked,
                lead = pr.lead,
                why = pr.why,
                right = pr.right,
                elsewhere = pr.elsewhere,
                ref = pr.placed and pr.placed.reference or false,
            }
        end
    end
    RESULT.picks_and_services[key] = {
        answers = ans,
        hints = hints,
        serviceWords = X.serviceWords(e),
        says = Fmt.says(e),
        atlas = Fmt.entryAtlas(e),
        serviceRows = serviceRowNames(e),
        pickRows = pickRows,
    }
end

-- nearestAll, professionLevel, professionTrainers
local tallies = List.nearestAll()
local nearestSnap = {}
for _, p in ipairs(X.PICKS) do
    local r = tallies[p.key]
    nearestSnap[p.key] = {
        here = r.here, all = r.all, unchecked = r.unchecked,
        best = r.best and { key = Fmt.keyOf(r.best.e), dist = r.best.dist, ref = r.best.placed and r.best.placed.reference or false } or nil,
        near = r.near and { key = Fmt.keyOf(r.near.e), dist = r.near.dist, ref = r.near.placed and r.near.placed.reference or false } or nil,
    }
end
RESULT.picks_and_services._nearestAll = nearestSnap
local profRows = List.professionLevel({})
local profSnap = {}
for _, r in ipairs(profRows or {}) do
    profSnap[#profSnap + 1] = { key = r.key, name = r.name, right = r.right, heading = r.heading }
end
RESULT.picks_and_services._professionLevel = profSnap
local lwTrainers = List.professionTrainers({}, 165)
local lwSnap = {}
for _, r in ipairs(lwTrainers or {}) do
    lwSnap[#lwSnap + 1] = { key = r.key, name = r.name, right = r.right, heading = r.heading, elsewhere = r.elsewhere }
end
RESULT.picks_and_services._professionTrainers_165 = lwSnap

-- ===== A2: Exhaustive role queries, aliases, EVERY prefix & fragments =====
local function snapFind(list)
    local out = {}
    for _, h in ipairs(list or {}) do
        out[#out + 1] = {
            kind = h.kind, id = h.id, name = h.name,
            locationKind = h.locationKind, source = h.source,
        }
    end
    return out
end
for _, q in ipairs(ROLE_QUERIES) do
    local npcHits = nav.find({ kind = "npc", role = q, max = 50 })
    local objHits = nav.find({ kind = "object", role = q, max = 50 })
    -- Record compact deterministic summary (IDs + metadata)
    RESULT.role_matrix.npc[q] = snapFind(npcHits)
    RESULT.role_matrix.object[q] = snapFind(objHits)
end
-- nav.nearest for all 15 picks + extra services + aliases + profession lines
local nearestKinds = {
    "vendor", "repair", "mailbox", "bank", "flight", "inn", "innkeeper",
    "auction", "stable", "class", "profession", "pet", "riding",
    "reagent", "general", "food", "trainer", "guildBanker", "barber",
    "blackMarketAuctioneer", "transmogrifier", "itemUpgrade", "voidStorage",
    "arcaneReforger", "nonexistent_role",
}
for _, k in ipairs(nearestKinds) do
    local pt, allPts, pend = nav.nearest(k)
    local ids = {}
    for _, s in ipairs(allPts or {}) do
        ids[#ids + 1] = { npc = s.npc, object = s.object, map = s.map, service = s.service, kind = s.locationKind, source = s.source }
    end
    RESULT.role_matrix.nearest[k] = {
        first = pt and { npc = pt.npc, object = pt.object, map = pt.map, service = pt.service, source = pt.source } or nil,
        count = #ids,
        ids = ids,
        pending = pend,
    }
end
for _, line in ipairs({ 165, 356, 185, 999 }) do
    local pt, allPts, pend = nav.nearest("trainer", line)
    RESULT.role_matrix.nearest["trainer:" .. line] = {
        first = pt and { npc = pt.npc, map = pt.map, service = pt.service, source = pt.source } or nil,
        count = #(allPts or {}),
        pending = pend,
    }
end

-- ===== D5.2: Guild Vault object:656399 vs bank / ban / guild bank / guildBanker =====
local gv = S.entry("object", 656399)
RESULT.known_wrong.D5_2_guild_vault_vs_bank = {
    finding = "Disagreement 7 (Probe 4D): nav.find substring-matches 'bank' against 'Guild bank', while FX.answers(bank)='no' and role='guildBanker' fails",
    decision = "Decision 5.2: bank means player's own bank (banker/characterBanker/accountBanker) only, everywhere; Guild Vaults answer guildBanker / 'guild bank'",
    target_step = "Step 2",
    fx_answers_bank = X.answers(gv, X.pick("bank")),
    nav_find_bank = hasId(nav.find({ kind = "object", name = "Guild Vault", role = "bank" }), 656399),
    nav_find_ban = hasId(nav.find({ kind = "object", name = "Guild Vault", role = "ban" }), 656399),
    nav_find_guild_bank = hasId(nav.find({ kind = "object", name = "Guild Vault", role = "guild bank" }), 656399),
    nav_find_guildBanker = hasId(nav.find({ kind = "object", name = "Guild Vault", role = "guildBanker" }), 656399),
    nav_nearest_bank_includes_gv = false,
}
local _, bankAll = nav.nearest("bank")
for _, s in ipairs(bankAll or {}) do
    if s.object == 656399 then RESULT.known_wrong.D5_2_guild_vault_vs_bank.nav_nearest_bank_includes_gv = true end
end

-- ===== K3: NPC 54 (Corina Steele) Harvest repair=false vs EG Link repairs=true =====
local e54 = S.entry("npc", 54)
local thing54 = api.thing("npc", 54)
local find54 = nav.find({ kind = "npc", name = "Corina Steele", role = "repair", any = true })
RESULT.known_wrong.K3_harvest_repair_false_vs_eglink = {
    finding = "Disagreement 2 (Probe 2): Provide.lua:166,366 uses 'B.Fact or B.Claimed' (Lua false or true == true)",
    decision = "Design §2.3 & §3.3 K3: Tier 1 explicit negative repair=false overrides Tier 2 EG Link repairs=true everywhere",
    target_step = "Step 2",
    fact_repair = B.Fact(e54, "repair"),
    claimed_repair = B.Claimed(e54, "repair"),
    fx_answers_repair = X.answers(e54, X.pick("repair")),
    entity_service_rows = serviceRowNames(e54),
    fx_service_words = X.serviceWords(e54),
    compendium_thing_services = thing54.services,
    nav_find_role_repair_includes_54 = hasId(find54, 54),
}

-- ===== K4: Faction/side disagreement (NPC 467 & NPC 1776) =====
local e467, e1776 = S.entry("npc", 467), S.entry("npc", 1776)
SET_PLAYER(1436, 0.426, 0.717, "Horde")
local find467_horde = nav.find({ kind = "npc", name = "The Defias Traitor" })
SET_PLAYER(1435, 0.258, 0.315, "Alliance")
local find1776_ally = nav.find({ kind = "npc", name = "Magtoor" })
SET_PLAYER(1431, 0.730, 0.444, "Alliance")
RESULT.known_wrong.K4_faction_split = {
    finding = "Disagreement 3 (Probe 3): BookFormat.npcSide vs Provide.faction disagree on c.side-only and single-side react NPCs",
    decision = "Design §2.2 & §3.3 K4: Single Facts.NpcSide rule everywhere",
    target_step = "Step 3",
    npc467_fmt_side = Fmt.npcSide(e467),
    npc467_itemSource_faction = src.npc(467).faction,
    npc467_nav_find_horde_includes = hasId(find467_horde, 467),
    npc1776_fmt_side = Fmt.npcSide(e1776),
    npc1776_itemSource_faction = src.npc(1776).faction,
    npc1776_nav_find_alliance_includes = hasId(find1776_ally, 1776),
}

-- ===== K5: Riding trainer tooltip arrives after fold (NPC 999901) =====
local function inPersonalService(svc, targetKey)
    local rec = X.personal.search and X.personal.search[targetKey]
    if rec and rec.services and rec.services[svc] then return true end
    local pages = X.personal.services
    if not pages then return false end
    for k, page in pairs(pages) do
        if k == svc or (type(k) == "string" and k:sub(1, #svc + 1) == (svc .. ":")) then
            for _, v in ipairs(page) do
                if v == targetKey then return true end
            end
        end
    end
    return false
end
local function inForService(svc, targetNpc)
    for _, entry in ipairs(X.forService(svc) or {}) do
        if entry.npc == targetNpc then return true end
    end
    return false
end
local e999901 = S.entry("npc", 999901)
local k5_before_ans = X.answers(e999901, X.pick("riding"))
local k5_before_in = inPersonalService("riding", "npc:999901")
local k5_before_for_service = inForService("riding", 999901)
RIDING_TOOLTIP_READY = true
-- Simulate TOOLTIP_DATA_UPDATE arriving after fold (bumping Creatures.index.revision)
C.NpcUpdate("TOOLTIP_DATA_UPDATE")
local k5_after_title = Fmt.titleOf(e999901)
X.ans[e999901] = nil
local k5_after_ans = X.answers(e999901, X.pick("riding"))
local k5_after_in = inPersonalService("riding", "npc:999901")
local k5_after_for_service = inForService("riding", 999901)
RESULT.known_wrong.K5_riding_tooltip_stale_posting = {
    finding = "Disagreement 4 (Probe 4A): Store.npcChanged never re-projects FX.personal.services['riding'] after tooltip arrival",
    decision = "Design §2.4 & §3.3 K5: FX.syncServicePostings updates services['riding'] immediately on tooltip arrival",
    target_step = "Step 2",
    before_answers = k5_before_ans,
    before_in_personal_services = k5_before_in,
    before_in_forService_riding = k5_before_for_service,
    after_title = k5_after_title,
    after_answers = k5_after_ans,
    after_in_personal_services = k5_after_in,
    after_in_forService_riding = k5_after_for_service,
}

-- ===== K6: Ephemeral referenceOnly entity identity (Baseline-only NPC 233) =====
local r233a = S.entry("npc", 233)
local r233b = S.entry("npc", 233)
RESULT.known_wrong.K6_reference_only_identity = {
    finding = "Disagreement 5 (Probe 4B): BookStore.entry allocates fresh table on every call for Baseline-only entities",
    decision = "Design §2.4 & §3.3 K6: Cache Baseline-only entities in weak catalogue.reference stamped with claimsGen",
    target_step = "Step 3",
    same_table = (r233a == r233b),
    referenceOnly = r233a and r233a.referenceOnly or false,
}

-- ===== K7: Harvest-only vendor item 999902 missing in Recipe.itemWayShort =====
local wayShort = Recipe.itemWayShort(999902)
local waySecs = Item.itemWaySections(999902)
local secSummary = {}
for _, sec in ipairs(waySecs or {}) do
    secSummary[#secSummary + 1] = { way = sec.way, label = sec.label, count = #(sec.rows or {}) }
end
RESULT.known_wrong.K7_harvest_vendor_item_short_way = {
    finding = "Disagreement 6 (Probe 4C): BookRecipeModel.itemWayShort never checks Harvest Store.itemSources vendors",
    decision = "Design §2.2 & §3.3 K7: Facts.ItemShortWay reads unified item observations including Harvest vendors",
    target_step = "Step 5",
    recipe_itemWayShort = wayShort,
    item_itemWaySections = secSummary,
}

-- ===== K1 & K2: NPC 228 (Avette Fellwood) repair=nil vs repair=false =====
-- 1A: vendor sighting, repair=nil, NO solved spot (record sighting via Book.Add without spatial interaction)
B.Add(S.book, { kind = "dialog", what = "merchant", src = "npc", id = 228, map = 1431 }, 200, "c1")
local e228 = S.entry("npc", 228)
X.project(e228)
X.ans[e228] = nil
local repPick = X.pick("repair")
local k1_pick = List.pickRow(e228, repPick, 1431, 730, 444)
local k1_tallies_solo = List.nearestAll({ e228 })
local k1_tallies = List.nearestAll()
local k1_src = src.npc(228, "repair")
local k1_map = api.map("npc", 228, 1431, "repair")
local k1_prow = WC.Pages.Row("npc:228", "step:", { map = 1431, service = "repair" })
local function spotSnap(sp)
    if not sp then return nil end
    return { map = sp.map, x = sp.x, y = sp.y, source = sp.source, locationKind = sp.locationKind, service = sp.service }
end
RESULT.known_wrong.K1_npc228_repair_nil = {
    finding = "Finding 15 / Disagreement 1A: observed vendor with repair=nil (note: fix/source-wins 6f58f272 fixed pickRow.unchecked/relation, but serviceHints, nearestAll, pickRow.ref, itemSource, compendium.map, Pages.Row still leak Baseline coords)",
    decision = "Design §2.3 & §3.3 K1: Services.Answer=('unchecked','personal'), LocationPolicy allowRef=false -> no Baseline coord leak",
    target_step = "Step 2 & Step 4",
    fx_answers = X.answers(e228, repPick),
    fx_serviceHints_repair = X.serviceHints(e228, Cl.BaselineNpc(228)).repair,
    pickRow = k1_pick and {
        relation = k1_pick.relation, unchecked = k1_pick.unchecked, why = k1_pick.why,
        right = k1_pick.right, ref = k1_pick.placed and k1_pick.placed.reference or false,
    } or nil,
    nearestAll_solo_repair = {
        unchecked = k1_tallies_solo.repair.unchecked,
        all = k1_tallies_solo.repair.all,
        best = k1_tallies_solo.repair.best and Fmt.keyOf(k1_tallies_solo.repair.best.e) or nil,
        near = k1_tallies_solo.repair.near and Fmt.keyOf(k1_tallies_solo.repair.near.e) or nil,
        near_ref = k1_tallies_solo.repair.near and k1_tallies_solo.repair.near.placed and k1_tallies_solo.repair.near.placed.reference or false,
    },
    nearestAll_full_repair = {
        unchecked = k1_tallies.repair.unchecked,
        all = k1_tallies.repair.all,
        best = k1_tallies.repair.best and Fmt.keyOf(k1_tallies.repair.best.e) or nil,
        near = k1_tallies.repair.near and Fmt.keyOf(k1_tallies.repair.near.e) or nil,
        near_ref = k1_tallies.repair.near and k1_tallies.repair.near.placed and k1_tallies.repair.near.placed.reference or false,
    },
    itemSource_spawn1 = spotSnap(k1_src.spawns and k1_src.spawns[1]),
    compendium_map_place = spotSnap(k1_map and k1_map.place),
    pages_row_spot = spotSnap(k1_prow and k1_prow.spot),
}

-- 1B (K2): vendor sighting with explicit repair=false
B.Add(S.book, { kind = "vendor", npc = 228, map = 1431, repair = false, rows = {} }, 201, "c1")
e228 = S.entry("npc", 228)
X.ans[e228] = nil
local k2_pick = List.pickRow(e228, repPick, 1431, 730, 444)
local k2_src = src.npc(228, "repair")
local k2_map = api.map("npc", 228, 1431, "repair")
local k2_prow = WC.Pages.Row("npc:228", "step:", { map = 1431, service = "repair" })
local k2_errand_spots, k2_errand_pend, k2_errand_why = WC.Errands.Spots({
    id = 901, text = "Repair at Avette", place = { npc = 228, service = "repair" }
})
RESULT.known_wrong.K2_npc228_repair_false = {
    finding = "Disagreement 1B: NPC 228 explicitly proved repair=false still returns Baseline coords stamped service='repair'",
    decision = "Design §2.3 & §3.3 K2: LocationPolicy returns allowed=false -> itemSource, compendium.map, Pages.Row, Errands return nil/absent",
    target_step = "Step 4",
    fx_answers = X.answers(e228, repPick),
    pickRow_is_nil = (k2_pick == nil),
    itemSource_spawn1 = spotSnap(k2_src.spawns and k2_src.spawns[1]),
    compendium_map_place = spotSnap(k2_map and k2_map.place),
    pages_row_spot = spotSnap(k2_prow and k2_prow.spot),
    errands_spots_count = #(k2_errand_spots or {}),
    errands_why = k2_errand_why,
}

-- ===== A3: Compendium Search (fixture) =====
local searchQueries = {
    "v", "ve", "ven", "vend", "vendor",
    "rep", "repairs", "bank", "guild", "guild bank",
    "riding", "leatherworking trainer", "auctioneer", "innkeeper",
    "verna", "corina", "avette", "harvest only thread", "arcane powder",
    "report to gryan", "duskwood", "nonexistent_xyz",
}
local function runSearch(q)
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
            hits[#hits + 1] = {
                key = r.key, name = r.name, right = r.right, why = r.why,
                unseen = r.unseen == true, relation = r.relation,
            }
            if #hits >= 20 then break end
        end
    end
    reader.close()
    return hits
end
for _, q in ipairs(searchQueries) do
    RESULT.search[q] = runSearch(q)
end

-- ===== A4 & K8: Compendium Map & Guide (BookMap, BookTab, BookGuide) =====
-- Promote NPC 228 to repair=true with a real solved spot on map 1431
S.onRecord({ kind = "vendor", npc = 228, map = 1431, x = 730, y = 444, repair = true,
    rows = { { item = 5004, price = 100, stack = 1, stock = -1, usable = true } } }, 202, "c1")
S.onRecord({ kind = "dialog", what = "merchant", src = "npc", id = 228, map = 1431, x = 730, y = 444 }, 203, "c1")
settle()
e228 = S.entry("npc", 228)
X.ans[e228] = nil

local W = WowCompanionCompendium
local BMap, BUI, BGuide = W.BookMap, W.BookUI, W.BookGuide
BOOKPAGE:Show()
BUI.shift:SetSize(968, 612)
W.BookPreview.frame():SetSize(600, 500)
W.BookList.scrollFrame():SetSize(320, 500)

-- Set up Aim capture for Guide checks
local aimCalls = {}
local aimHeldKey = nil
WC.Aim.Can = function() return true end
WC.Aim.Watch = function() return function() return true end end
WC.Aim.Holds = function(owner, key) return owner == "compendium" and aimHeldKey == key end
WC.Aim.Arrived = function() return false end
WC.Aim.Release = function(owner) if owner == "compendium" then aimHeldKey = nil end end
WC.Aim.Set = function(owner, key, points)
    aimHeldKey = key
    aimCalls[#aimCalls + 1] = { key = key, n = #(points or {}), p1 = points and points[1] and {
        map = points[1].map, locationKind = points[1].locationKind, service = points[1].service,
    } or nil }
    return "accepted"
end

-- Build two pickRows for NPC 228: vendor and repair
local vendRow = List.pickRow(e228, X.pick("vendor"), 1431, 730, 444)
local repRow = List.pickRow(e228, X.pick("repair"), 1431, 730, 444)
-- Simulate opening Map from a stop list containing vendorRow FIRST, with subject = repairRow (K8!)
-- Note: BookMap.drawMapPlace matches subject against stops by keyOf(it.e) == keyOf(subject.e)
local origStops = BMap.mapStops
local vStop = { key = "pick:vendor:npc:228", e = e228, map = 1431, placed = vendRow.placed, service = "vendor", atlas = vendRow.atlas, name = vendRow.name }
local rStop = { key = "pick:repair:npc:228", e = e228, map = 1431, placed = repRow.placed, service = "repair", atlas = repRow.atlas, name = repRow.name }
BMap.mapStops = function(ent)
    if ent.place.testStops then return ent.place.testStops end
    return origStops(ent)
end
local mapEnt = { place = { kind = "map", map = 1431, subject = rStop, testStops = { vStop, rStop } } }
BMap.drawMapPlace(mapEnt)
local k8_chosen_key = BMap.mapChosen and BMap.mapChosen.key or nil
local k8_chosen_service = BMap.mapChosen and BMap.mapChosen.service or nil

-- Test BookTab.subjectRow() via openSubjectMap + GD.intent() (BookTab.lua:644-653)
-- Use a stop list containing rStop so Map.chosen() genuinely holds c.service == "repair";
-- BookTab.subjectRow() currently drops c.service when calling P.subject.
BMap.mapStops = function(ent)
    if ent.place.testStops then return ent.place.testStops end
    if ent.place.subject == rStop then return { rStop } end
    return origStops(ent)
end
BUI.openSubjectMap(1431, rStop)
TICK(0.05, true)
local intentKey, _, intentRow = BGuide.intent()
local k8_chosen_service_for_subjectRow = BMap.chosen() and BMap.chosen().service or nil
local k8_subject_service = intentRow and intentRow.service or nil

-- Test Map Back, Away pin (map 77), Ground cell, Moving mob (planted NPC 7 on map 7)
local eAway = S.entry("npc", 7030)
local awaySub = P.subject(eAway, 77)
BUI.openSubjectMap(77, awaySub)
TICK(0.05, true)
local awayChosen = BMap.mapChosen and {
    key = BMap.mapChosen.key,
    map = 77,
    ref = BMap.mapChosen.placed and BMap.mapChosen.placed.reference or false,
} or nil

-- Ground cell selection on map 1431
local groundEnt = { place = { kind = "map", map = 1431, testStops = {} }, cursor = "ground:125" }
BMap.drawMapPlace(groundEnt)
local groundSnap = BMap.mapGround and { cell = BMap.mapGround.cell, x = BMap.mapGround.x, y = BMap.mapGround.y } or nil

-- Guide start + step on repair service, then revoke repair=false and step again!
BGuide.start({ key = "npc:228", e = e228, map = 1431, placed = repRow.placed, service = "repair", name = repRow.name })
local guideStarted = BGuide.cur ~= nil
local guideService = BGuide.cur and BGuide.cur.service or nil
local guidePlacesCount = BGuide.cur and #(BGuide.cur.places or {}) or 0
-- Revoke repair=false on NPC 228 and call GD.step()
B.Add(S.book, { kind = "vendor", npc = 228, map = 1431, repair = false, rows = {} }, 204, "c1")
X.ans[e228] = nil
BGuide.step()
local guideStillActiveAfterRevoke = BGuide.cur ~= nil
BGuide.stop()
-- Restore repair=true
B.Add(S.book, { kind = "vendor", npc = 228, map = 1431, repair = true, rows = {} }, 205, "c1")
X.ans[e228] = nil
BMap.mapStops = origStops

RESULT.known_wrong.K8_map_selection_and_guide_service = {
    finding = "Disagreement 9 (Probe 6): BookMap.lua:897 matches by keyOf(e) alone, collapsing pick:repair onto pick:vendor; BookTab.lua:647 omits c.service; BookGuide.step does not stop when service is revoked",
    decision = "Design §4 Step 6 & §3.3 K8: BookMap matches (keyOf(e), service); BookTab.subjectRow passes c.service; BookGuide uses Store.placeFor and stops on revocation",
    target_step = "Step 6",
    vendor_row_key = vendRow.key,
    repair_row_key = repRow.key,
    same_entity_key = (vendRow.key == repRow.key),
    drawMapPlace_chosen_key = k8_chosen_key,
    drawMapPlace_chosen_service = k8_chosen_service,
    subjectRow_chosen_service_input = k8_chosen_service_for_subjectRow,
    subjectRow_service_on_map = k8_subject_service,
    guide_still_active_after_repair_revoked = guideStillActiveAfterRevoke,
}
RESULT.map_and_guide = {
    away_pin = awayChosen,
    ground_cell = groundSnap,
    guide_started = guideStarted,
    guide_service = guideService,
    guide_places_count = guidePlacesCount,
    aim_calls_count = #aimCalls,
}

-- ===== A5: Errands E.Spots resolution =====
local errandCases = {
    nearest_repair = { id = 1, text = "Nearest repair", place = { nearest = "repair" } },
    nearest_bank = { id = 2, text = "Nearest bank", place = { nearest = "bank" } },
    nearest_inn = { id = 3, text = "Nearest inn", place = { nearest = "innkeeper" } },
    nearest_trainer_lw = { id = 4, text = "LW trainer", place = { nearest = "trainer", line = 165 } },
    npc_repair = { id = 5, text = "Rory Repairman", place = { npc = 7002, service = "repair" } },
    object_mailbox = { id = 6, text = "Mailbox", place = { object = 7003 } },
    sells_reagent = { id = 7, text = "Buy Arcane Powder", place = { sells = 5001 } },
    sells_harvest_only = { id = 8, text = "Buy Harvest Thread", place = { sells = 999902 } },
    explicit_map = { id = 9, text = "Pinned spot", place = { map = 1431, x = 50, y = 50, name = "Road" } },
}
for name, errand in pairs(errandCases) do
    local spots, pend, why = WC.Errands.Spots(errand)
    local ss = {}
    for _, sp in ipairs(spots or {}) do
        ss[#ss + 1] = {
            map = sp.map, x = sp.x, y = sp.y, npc = sp.npc, object = sp.object,
            service = sp.service, locationKind = sp.locationKind, source = sp.source,
        }
    end
    RESULT.errands[name] = { count = #ss, pending = pend == true, why = why, spots = ss }
end

-- ===== A6: Panel Links (WC.Pages.Row & WC.Pages.Resolve) =====
local rowSpecs = {
    plain_npc_7002 = { "npc:7002", "p:", nil },
    step_npc_7002_repair = { "npc:7002", "s:", { map = 1431, service = "repair" } },
    plain_obj_656399 = { "object:656399", "p:", nil },
    plain_item_5001 = { "item:5001", "p:", nil },
    step_item_5001_need2 = { "item:5001", "s:", { need = 2 } },
    plain_quest_109 = { "quest:109", "p:", nil },
    step_quest_109_starts = { "quest:109", "s:", { role = "starts" } },
    step_quest_109_ends = { "quest:109", "s:", { role = "ends" } },
    plain_recipe_2153 = { "recipe:2153", "p:", nil },
    plain_spell_78 = { "spell:78", "p:", nil },
    plain_zone_1431 = { "zone:1431", "p:", nil },
    pick_repair = { "compendium:pick:repair", "p:", nil },
}
for label, spec in pairs(rowSpecs) do
    local r = WC.Pages.Row(spec[1], spec[2], spec[3])
    RESULT.panel_links["row:" .. label] = r and {
        name = r.name, icon = r.icon, atlas = r.atlas, detail = r.detail,
        right = r.right, available = r.available, pending = r.pending,
        spot = spotSnap(r.spot),
        state = r.state and { words = r.state.words, tone = r.state.tone } or nil,
    } or nil
end
local resolveAddrs = {
    "npc:7002", "object:656399", "item:5001", "quest:109",
    "recipe:2153", "spell:78", "zone:1431", "compendium:pick:repair",
}
for _, addr in ipairs(resolveAddrs) do
    local pg = WC.Pages.Resolve(addr)
    local itemKeys = {}
    for i, it in ipairs(pg and pg.items or {}) do
        if i <= 15 then itemKeys[#itemKeys + 1] = it.key end
    end
    RESULT.panel_links["resolve:" .. addr] = pg and {
        title = pg.title,
        item_count = #(pg.items or {}),
        first_item_keys = itemKeys,
        placeSpot = spotSnap(pg.placeSpot),
    } or nil
end
