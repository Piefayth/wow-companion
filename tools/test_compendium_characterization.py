"""Characterization tests for Compendium facts, services, search, map/guide,
entity pages, Errands, panel links, and agent tools (Step 0).

Records exact current behaviour across every surface in design.md §3.1 and
every sample set in §3.2:
  1. Fixture world (with UI Map/Guide, Errands/Route, WC.Pages): all 15
     FX.PICKS, all 8 extra services, every alias, EVERY prefix and fragment of
     each role/quick-pick, Search, Map & Guide, Errands, Panel Links, and all
     documented known-wrong answers (K1-K8, Decisions 5.2 and 5.3).
  2. Full shipped packs (Compendium_EGLink, Compendium_DropTables,
     Compendium_Baseline, WowCompanion_Items, Compendium_Professions,
     Compendium_Spells): every sampled entity of every kind, faction census,
     nav.nearest results, Search, Pages, and src/mcp/live/place.lua.
  3. Read-only copy of the player's saves (via tools/saves.py, never writing
     to player/ or WTF/). Keep its checkpoint and golden outside the checkout.

Run normally to assert against tools/compendium_characterization_golden.json.
Pass --record only when deliberately updating golden expectations for a
planned migration step (Steps 2-7).

That it catches each disagreement's fix, naming the changed answer, is proved by
`wc-dev plant tools/plants/compendium_characterization/lua -- python -I
tools/guard.py tools/test_compendium_characterization.py` (the Rust suite's own plants
are beside them, in rust/).
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

TOOLS = Path(__file__).resolve().parent
ROOT = TOOLS.parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import guard  # noqa: E402
import saves  # noqa: E402
import work_budget  # noqa: E402
from wowsim.blizzard_shared import work_fixture
from wowsim.compendium import (  # noqa: E402
    MODEL,
    OPEN,
    SCHEMA,
    load_addon_files,
    plain,
    reindex,
    setup,
    to_lua,
)

GOLDEN_PATH = TOOLS / "compendium_characterization_golden.json"
CACHE_DIR = Path(tempfile.gettempdir()) / "compendium-characterization"

# All 15 FX.PICKS + 8 extra services from design.md §3.1
ALL_PICKS = [
    "vendor", "repair", "mailbox", "bank", "flight", "inn", "auction", "stable",
    "class", "profession", "pet", "riding", "reagent", "general", "food",
]
EXTRA_SERVICES = [
    "trainer", "guildBanker", "barber", "blackMarketAuctioneer",
    "transmogrifier", "itemUpgrade", "voidStorage", "arcaneReforger",
]
ROLE_ALIASES = [
    "innkeeper", "merchant", "auctioneer", "flight master", "stable master",
    "guild bank", "banker", "warband bank", "black market", "spirit healer",
    "battlemaster", "transmog", "reagents", "general goods", "food and drink",
    "class trainer", "profession trainer", "pet trainer", "riding trainer",
]
ROLE_FRAGMENTS = [
    "ank", "end", "pair", "rain", "mail", "box", "ight", "tab", "ding",
    "guild", "vault", "ban", "vend", "rep", "train", "inn", "auc", "fligh",
    "stab", "rid", "barb", "mog", "void", "reforg", "upgr", "reag", "gen",
    "ood", "prof", "clas",
]
PROFESSION_ROLES = ["trainer:165", "trainer:356", "trainer:185", "trainer:999"]


def build_role_query_set() -> list[str]:
    """Every quick pick, every role, every alias, EVERY prefix of each key,
    representative fragments, profession roles, empty and unknown."""
    seen: set[str] = set()
    out: list[str] = []

    def add(q: str) -> None:
        if q not in seen:
            seen.add(q)
            out.append(q)

    for key in ALL_PICKS + EXTRA_SERVICES + ROLE_ALIASES:
        add(key)
        for n in range(1, len(key)):
            add(key[:n])
    for frag in ROLE_FRAGMENTS + PROFESSION_ROLES + ["", "nonexistent_role"]:
        add(frag)
    return out


# Fixed 25-query corpus for local player's saves Search characterization (§3.2)
SAVES_SEARCH_CORPUS = [
    "a", "ba", "ban", "bank", "rep", "repair", "repairs", "vend", "vendor",
    "inn", "innkeeper", "auc", "auction", "mail", "mailbox", "flight",
    "trainer", "riding", "guild", "guild bank", "quest", "copper", "linen",
    "potion", "stone",
]


def _round_floats(v: Any) -> Any:
    if isinstance(v, float):
        if v != v:  # NaN
            return "NaN"
        return round(v, 4)
    if isinstance(v, dict):
        return {str(k): _round_floats(val) for k, val in sorted(v.items(), key=lambda kv: str(kv[0]))}
    if isinstance(v, list):
        return [_round_floats(x) for x in v]
    return v


def _load_pack_toc(lua: Any, pack_name: str, addon_root: Path = ROOT / "addon") -> None:
    toc = addon_root / pack_name / f"{pack_name}.toc"
    files = [
        f"{pack_name}/{line.strip()}"
        for line in toc.read_text(encoding="utf-8").splitlines()
        if line.strip().endswith(".lua")
    ]
    load_addon_files(lua, files, addon_root=addon_root)


def _sha256_files(paths: list[Path]) -> str:
    h = hashlib.sha256()
    for p in paths:
        try:
            label = p.relative_to(ROOT).as_posix()
        except ValueError:
            label = p.name
        h.update(label.encode("utf-8") + b"\0")
        h.update(hashlib.sha256(p.read_bytes()).digest())
    return h.hexdigest()


# ---------------------------------------------------------------------------
# 1. Fixture World (all 15 picks, 8 extra services, all prefixes/fragments,
#    Search, Map & Guide, Errands, Panel Links, K1-K8, Decisions 5.2 & 5.3)
# ---------------------------------------------------------------------------

FIXTURE_CLAIMS_AND_WORLD = r"""
local C = HarvestChecklist
local S, X, B, Cl, Fmt = C.BookStore, C.BookIndex, C.Book, C.Claims, C.BookFormat
local List, Entity, Item, Recipe, Zone, Spell, P =
    C.BookListModel, C.BookEntityModel, C.BookItemModel, C.BookRecipeModel,
    C.BookZoneModel, C.BookSpellModel, C.BookPlaces

-- Map setup: 1431 (Duskwood, primary), 1429 (Elwynn), 1456 (Thunder Bluff), 1436 (Westfall), 1435 (Swamp of Sorrows)
local MAP_NAMES = {
    [7] = "Test Zone",
    [1429] = "Elwynn Forest",
    [1431] = "Duskwood",
    [1435] = "Swamp of Sorrows",
    [1436] = "Westfall",
    [1456] = "Thunder Bluff",
    [77] = "Away Zone",
}
local PLAYER_MAP, PLAYER_X, PLAYER_Y = 1431, 0.730, 0.444
local PLAYER_FACTION = "Alliance"
function SET_PLAYER(map, x, y, faction)
    if map then PLAYER_MAP = map end
    if x then PLAYER_X = x end
    if y then PLAYER_Y = y end
    if faction then PLAYER_FACTION = faction end
end
C_Map.GetBestMapForUnit = function() return PLAYER_MAP end
C_Map.GetPlayerMapPosition = function(m)
    if m == PLAYER_MAP then return { x = PLAYER_X, y = PLAYER_Y } end
end
C_Map.GetMapWorldSize = function(m)
    if MAP_NAMES[m] then return 1000, 1000 end
    return 0, 0
end
C_Map.GetMapInfo = function(m)
    if MAP_NAMES[m] then return { mapID = m, name = MAP_NAMES[m], mapType = 3, parentMapID = 1 } end
end
C_Map.GetMapArtID = function(m) return MAP_NAMES[m] and 2169 or nil end
local LAYER = { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } }
C_Map.GetMapArtLayers = function(m) return MAP_NAMES[m] and LAYER or nil end
C_Map.GetWorldPosFromMapPos = function(m, pos)
    if MAP_NAMES[m] then return 0, { x = (pos.x or 0) * 1000, y = (pos.y or 0) * 1000 } end
end
UnitFactionGroup = function() return PLAYER_FACTION, PLAYER_FACTION end
C.Game.PlayerFaction = function() return PLAYER_FACTION end

-- Item class overrides so reagent (class 5), general (class 7/1), food (class 0, sub 5) work deterministically
local ITEM_CLASS = {
    [5001] = { 5, 0, "Arcane Powder" },        -- reagent
    [5002] = { 7, 0, "Simple Wood" },          -- general (Trade Goods)
    [5003] = { 0, 5, "Refreshing Spring Water" }, -- food & drink
    [5004] = { 2, 0, "Short Sword" },          -- weapon (plain vendor ware)
    [999902] = { 7, 0, "Harvest Only Thread" }, -- K7 Harvest-only vendor item
    [101] = { 7, 0, "Market Herb" },           -- AH-listed item (BOOK_LOOT)
    [159] = { 0, 5, "Claimed Cloth" },
    [2589] = { 7, 0, "Linen Cloth" },
}
local origItemName = C_Item.GetItemNameByID
C_Item.GetItemNameByID = function(id)
    if ITEM_CLASS[id] then return ITEM_CLASS[id][3] end
    return origItemName(id)
end
C_Item.GetItemInfoInstant = function(id)
    local info = ITEM_CLASS[id]
    if info then return id, "Type", "Sub", "", 1, info[1], info[2] end
    return id, "Consumable", "Food", "", 1, 0, 0
end
C.Game.ItemClass = function(id)
    local info = ITEM_CLASS[id]
    if info then return info[1], info[2] end
    return nil, nil
end

-- Tooltip overrides: deterministic (nil unless explicitly planted, e.g. dynamic riding trainer NPC 999901 for K5)
RIDING_TOOLTIP_READY = false
local CUSTOM_TIPS = {
    [999901] = function()
        if not RIDING_TOOLTIP_READY then return nil end
        return { lines = { { leftText = "Randal Hunter", type = 2 }, { leftText = "Riding Trainer", type = 0 } } }
    end,
    [7012] = function()
        return { lines = { { leftText = "Ulpian Horseman", type = 2 }, { leftText = "Riding Trainer", type = 0 } } }
    end,
}
C_TooltipInfo.GetHyperlink = function(link)
    local id = tonumber(tostring(link):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
    if id and CUSTOM_TIPS[id] then return CUSTOM_TIPS[id]() end
    return nil
end

-- Wire CompendiumEGLink + CompendiumDropTables + CompendiumBaseline fixtures
CompendiumEGLink = {
    npc = {}, object = {}, quest = {}, vendor = {}, trainer = {},
    loot = {}, lootOf = {}, flight = {}, route = {}, item = {}, also = {},
    builds = { "1.60.1.71346" }, repo = "JIVESCORP/eg-link-output-wowf",
    commit = "fixture", product = "wowf", credit = "fixture",
}
CompendiumDropTables = {
    mob = {}, item = {}, repo = "valcheffnet/DropTables", commit = "fixture",
    built = 0, submissions = 1, imports = {}, credit = "fixture",
}
CompendiumBaseline = {
    meta = { source = "QuestieDB-Forever v1.1.14", commit = "fixture", licence = "GPL-3.0", packed = "2026-12-15" },
    npc = {}, object = {}, quest = {}, item = {}, instance = {},
    index = { byMap = {}, members = { npc = "", object = "", quest = "" }, services = {} },
}
WowCompanionItems = WowCompanionItems or { data = "" }
WowCompanionItems.data = "\n5001\tArcane Powder\t\t\t0\n5002\tSimple Wood\t\t\t0\n5003\tRefreshing Spring Water\t\t\t0\n5004\tShort Sword\t\t\t0\n999902\tHarvest Only Thread\t\t\t0\n101\tMarket Herb\t\t\t0\n"

-- Helper to construct EG Link NPC rows (17 tab-separated columns matching Claims.lua)
-- 1:name 2:title 3:side 4:lo 5:hi 6:rank 7:ctype 8:windows 9:points 10:offers 11:takes 12:repairs 13:trainerType 14:builds 15:members 16:died 17:react
local function egNpc(id, name, title, side, wins, map, x, y, repairs, ttype, react)
    local pts = map and (map .. "," .. x .. "," .. y) or ""
    CompendiumEGLink.npc[id] = table.concat({
        name, title or "", side or "", "30", "30", "0", "Humanoid",
        wins or "", pts, "", "", repairs or "", ttype or "", "1", "3", "", react or "A5;H5"
    }, "\t")
end
local function egObj(id, name, wins, map, x, y)
    local pts = map and (map .. "," .. x .. "," .. y) or ""
    CompendiumEGLink.object[id] = table.concat({ name, "3", wins or "", pts, "", "", "1", "3" }, "\t")
end

-- Entities covering EVERY ONE of the 15 FX.PICKS + 8 extra services + bank variants
egNpc(7001, "Verna Plainvendor", "Weaponsmith", "A", "merchant", 1431, 710, 440, "", "", "A5")
CompendiumEGLink.vendor[7001] = "i5004,100,1,-1,////\t1\t3"

egNpc(7002, "Rory Repairman", "Blacksmith", "A", "merchant", 1431, 715, 440, "1", "", "A5")
CompendiumEGLink.vendor[7002] = "i5004,100,1,-1,////\t1\t3"

egObj(7003, "Duskwood Mailbox", "mailInfo", 1431, 720, 440)

egNpc(7004, "Bram Personalbanker", "Banker", "A", "banker", 1431, 722, 440, "", "", "A5")
egNpc(7005, "Cora Charbanker", "Banker", "A", "characterBanker", 1431, 724, 440, "", "", "A5")
egNpc(7006, "Wren Warbanker", "Warband Banker", "A", "accountBanker", 1431, 726, 440, "", "", "A5")
egNpc(7007, "Felicia Flight", "Gryphon Master", "A", "taxiNode", 1431, 728, 440, "", "", "A5")
egNpc(7008, "Ina Innkeeper", "Innkeeper", "A", "binder", 1431, 732, 440, "", "", "A5")
egNpc(7009, "Audrey Auctioneer", "Auctioneer", "A", "auctioneer", 1431, 734, 440, "", "", "A5")
egNpc(7010, "Stan Stable", "Stable Master", "A", "stableMaster", 1431, 736, 440, "", "", "A5")

-- Trainers: class (type 0), profession (type 2, Leatherworking 165 & Fishing 356 & Cooking 185), pet (type 3), riding
egNpc(7011, "Clara Classtrainer", "Warrior Trainer", "A", "trainer", 1431, 738, 440, "", "0", "A5")
CompendiumEGLink.trainer[7011] = "78,10,1,1,////\t1\t3"

egNpc(7012, "Ulpian Horseman", "Riding Trainer", "A", "trainer", 1431, 740, 440, "", "0", "A5")

egNpc(7013, "Paula Proftrainer", "Leatherworking Trainer", "A", "trainer", 1431, 742, 440, "", "2", "A5")
CompendiumEGLink.trainer[7013] = "2153,10,165,1,////\t1\t3"

egNpc(7014, "Finn Fishtrainer", "Fishing Trainer", "A", "trainer", 1431, 744, 440, "", "2", "A5")
CompendiumEGLink.trainer[7014] = "7620,10,356,1,////\t1\t3"

egNpc(7015, "Caleb Cooktrainer", "Cooking Trainer", "A", "trainer", 1431, 746, 440, "", "2", "A5")
CompendiumEGLink.trainer[7015] = "2550,10,185,1,////\t1\t3"

egNpc(7016, "Pete Pettrainer", "Pet Trainer", "A", "trainer", 1431, 748, 440, "", "3", "A5")

-- Specialty vendors: reagent, general, food
egNpc(7017, "Reggie Reagents", "Reagents", "A", "merchant", 1431, 750, 440, "", "", "A5")
CompendiumEGLink.vendor[7017] = "i5001,50,1,-1,////\t1\t3"

egNpc(7018, "Gina General", "General Goods", "A", "merchant", 1431, 752, 440, "", "", "A5")
CompendiumEGLink.vendor[7018] = "i5002,20,1,-1,////\t1\t3"

egNpc(7019, "Freda Food", "Food & Drink", "A", "merchant", 1431, 754, 440, "", "", "A5")
CompendiumEGLink.vendor[7019] = "i5003,10,5,-1,////\t1\t3"

-- Extra services: guildBanker (Guild Vault object:656399!), barber, blackMarketAuctioneer, transmogrifier, itemUpgrade, voidStorage, arcaneReforger
egObj(656399, "Guild Vault", "guildBanker", 1431, 756, 440)
egNpc(7020, "Boris Barber", "Barber", "A", "barber", 1431, 758, 440, "", "", "A5")
egNpc(7021, "Madam Goya", "Leader of the Black Market", "A", "blackMarketAuctioneer", 1431, 760, 440, "", "", "A5")
egNpc(7022, "Tessa Transmog", "Transmogrifier", "A", "transmogrifier", 1431, 762, 440, "", "", "A5")
egNpc(7023, "Ugo Upgrader", "Item Upgrade", "A", "itemUpgrade", 1431, 764, 440, "", "", "A5")
egNpc(7024, "Vera Void", "Vaultkeeper", "A", "voidStorage", 1431, 766, 440, "", "", "A5")
egNpc(7025, "Arnie Reforger", "Arcane Reforger", "A", "arcaneReforger", 1431, 768, 440, "", "", "A5")

-- K3: NPC 54 (Corina Steele) EG Link repair=true
egNpc(54, "Corina Steele", "Weaponsmith", "A", "merchant", 1429, 415, 658, "1", "", "A5")
CompendiumEGLink.vendor[54] = "i5004,100,1,-1,////\t1\t3"

-- K4: Faction split NPCs 467 (cl.side='A', empty react) & 1776 (cl.side=nil, react={H=5})
egNpc(467, "The Defias Traitor", "", "A", "gossip", 1436, 426, 717, "", "", "")
egNpc(1776, "Magtoor", "", "", "gossip", 1435, 258, 315, "", "", "H5")

-- Away-zone NPC for Map away pin test
egNpc(7030, "Faraway Scout", "Scout", "A", "gossip", 77, 500, 500, "", "", "A5")

-- Quest 109 fixture with split EG Link + Baseline givers
CompendiumEGLink.quest[109] = table.concat({
    "Report to Gryan Stoutmantle", "10", "5", "40", "", "", "", "", "", "", "", "A", "1", "n7001", "n7002", ""
}, "\t")

-- Baseline NPCs/objects/quests in exact Data_npc/Data_object/Data_quest format
CompendiumBaseline.npc[228] = "Avette Fellwood\t24\t24\t\t1431\t1431:e`iU\t\tx|{A\t\tA\tBowyer\t16388"
CompendiumBaseline.npc[1] = "Waypoint (Only GM can see it)\t1\t1\t\t\t\t\t\t\tAH\tVisual\t"
CompendiumBaseline.npc[233] = "Farmer Saldean\t15\t15\t\t1436\t1436:li}F\t\t\t\tA\t\t"
CompendiumBaseline.object[33] = "Locked Chest\t1436:li}F\t\tkC\t"
CompendiumBaseline.quest[109] = "Report to Gryan Stoutmantle\t10\t9\t1429\tn233,n237,n240,n261,n294,n963\tn234\t\t\t\t\t"
"""


def run_fixture_suite() -> dict[str, Any]:
    """Run exhaustive fixture-world characterization across all surfaces in §3.1."""
    lua, _ = setup(17, plant=True, claims=False, packs=False, headless=False)
    # Load Errands Route.lua so we characterize Errands E.Spots directly on real Provide.lua
    lua.execute(r"""
        WC.Errands = WC.Errands or {}
        WC.Kept = WC.Kept or function() return {} end
        WC.YardsTo = WC.YardsTo or function(map, x, y)
            local m = HarvestChecklist.Map(map)
            if not m then return nil end
            local pmap = C_Map.GetBestMapForUnit("player")
            local pos = C_Map.GetPlayerMapPosition(pmap)
            if not pos or map ~= pmap then return nil end
            local dx = (x / 100 - pos.x) * m.w
            local dy = (y / 100 - pos.y) * m.h
            return math.sqrt(dx * dx + dy * dy)
        end
        WC.Use = function(name) return PROVIDED[name] end
        WC.Has = function(name, method) return PROVIDED[name] and (not method or PROVIDED[name][method] ~= nil) end
    """)
    load_addon_files(lua, ("WowCompanion_Items/Items.lua", "WowCompanion_Errands/Route.lua"))
    lua.execute(FIXTURE_CLAIMS_AND_WORLD)
    # Reindex EGLink, DropTables, and Baseline using the exact compendium_index.py pipeline
    reindex(lua, "CompendiumEGLink")
    reindex(lua, "CompendiumDropTables")
    reindex(lua, "CompendiumBaseline")
    lua.execute(r"""
        local C = HarvestChecklist
        -- Refresh Claims generation after building pack indexes
        C.Claims.cache = nil
        C.Claims.Generation()
        C.Read()
        for i = 1, 200 do TICK(0.05, true); if C.Ready() and C.BookStore.known() then break end end
        -- Finish indexing & claim work
        C.BookStore.sliceEnd = math.huge
        for i = 1, 200 do
            TICK(0.05, true)
            if C.BookIndex.isBuilt() and C.BookStore.claimsPlaced() then break end
        end
    """)

    role_queries = build_role_query_set()
    lua.globals().ROLE_QUERIES = to_lua(lua, role_queries)

    # Plant synthetic entities for K5 (999901 riding trainer), K7 (item 999902 sold by 999903),
    # and K3 (NPC 54 Harvest repair=false)
    lua.execute(r"""
        local C = HarvestChecklist
        local S, X, B, Cl, Fmt = C.BookStore, C.BookIndex, C.Book, C.Claims, C.BookFormat
        local List, Entity, Item, Recipe, Zone, P =
            C.BookListModel, C.BookEntityModel, C.BookItemModel, C.BookRecipeModel, C.BookZoneModel, C.BookPlaces
        local nav, api, src = PROVIDED.nav, PROVIDED.compendium, PROVIDED.itemSource

        local function settle()
            S.sliceEnd = math.huge
            for i = 1, 100 do
                S.solve()
                S.resolve()
                TICK(0.05, true)
            end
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
            {"npc", 7025}, {"npc", 54}, {"npc", 228}, {"npc", 1}, {"npc", 467}, {"npc", 1776},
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
    """)

    return _round_floats(plain(lua.globals().RESULT))


# ---------------------------------------------------------------------------
# 2. Full Shipped Packs Suite (every sampled entity in §3.2 across all surfaces)
# ---------------------------------------------------------------------------

def _boot_real_packs(addon_root: Path) -> Any:
    lua, _ = setup(17, chunks=[], packs=True, headless=True, addon_root=addon_root)
    for pack in ("Compendium_Baseline", "WowCompanion_Items", "Compendium_Spells"):
        _load_pack_toc(lua, pack, addon_root=addon_root)
    work_budget.install_clock(lua)
    return lua


def run_real_packs_suite(addon_root: Path) -> tuple[dict[str, Any], dict[str, int]]:
    """Run real-pack characterization against shipped EGLink, DropTables,
    Baseline, Items, Professions, and Spells packs."""
    lua = _boot_real_packs(addon_root)

    # Load src/mcp/live/place.lua helper to test MCP live place resolution
    place_helper = (ROOT / "src" / "mcp" / "live" / "place.lua").read_text(encoding="utf-8")

    lua.execute("local a = {}\n" + place_helper + "\nLIVE_PLACE_RESOLVE = resolve\nLIVE_PLACE_ARGS = a\n")
    lua.execute(r"""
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
    """)

    return (
        _round_floats(plain(lua.globals().PACKS_RESULT)),
        {k: int(v) for k, v in lua.globals().NEAREST_WORK.items()},
        list(plain(lua.globals().GC_DIFFS) or []),
    )


# ---------------------------------------------------------------------------
# 3. Read-Only Copy of Player's Saves (with content-hashed WoWSim checkpoint)
# ---------------------------------------------------------------------------

def _checkpoint_cache_key(harvest_path: Path) -> str:
    inputs = [
        harvest_path,
        ROOT / "addon" / "Harvest" / "Model.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Grid.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Records.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Checkpoint.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Checklist.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Places.lua",
        ROOT / "addon" / "Harvest_Checklist" / "Book.lua",
        ROOT / "addon" / "Harvest_Checklist" / "BookIndex.lua",
        TOOLS / "luagame.py",
    ]
    return _sha256_files(inputs)[:24]


def _ensure_cached_checkpoint(harvest_copy: Path, cache_key: str) -> Path:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    cp_path = CACHE_DIR / f"saves-cp-{cache_key}.lua"
    with guard.produce(cp_path) as stage:
        if stage is not None:
            import harvest
            db = saves.read(harvest_copy).variables["HarvestDB"]
            _, full_chunks = harvest.journal_chunks(db, harvest.archive(db))
            lua, _ = setup(17, chunks=[], headless=True)
            lua.execute(harvest_copy.read_bytes(), name="@Harvest.lua")
            lua.globals().HarvestDB.chunks = lua.table_from(full_chunks)
            lua.execute(r"""
                local C = HarvestChecklist
                C.Game.MapInfo = function(m) return { mapID = m, mapType = 3, name = "Zone " .. tostring(m) } end
                C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
                C.journal.before = HarvestDB.seq
                C.journal.liveSeq = HarvestDB.seq
                C.Read()
                for i = 1, 50000 do
                    TICK(0.05, true)
                    if C.LoadLog.read.ended then break end
                end
                assert(C.LoadLog.read and C.LoadLog.read.ended, "checkpoint fold did not finish")
                for i = 1, 5000 do
                    TICK(0.05, true)
                    if HarvestChecklistDB and HarvestChecklistDB.checkpoint then break end
                end
                local cp = assert(HarvestChecklistDB and HarvestChecklistDB.checkpoint, "checkpoint not written")
                local function ser(v, out)
                    local t = type(v)
                    if t == "string" then out[#out + 1] = string.format("%q", v)
                    elseif t == "number" or t == "boolean" then out[#out + 1] = tostring(v)
                    elseif t == "table" then
                        out[#out + 1] = "{"
                        for k, val in pairs(v) do
                            if type(k) == "string" then
                                out[#out + 1] = "[" .. string.format("%q", k) .. "]="
                            else
                                out[#out + 1] = "[" .. tostring(k) .. "]="
                            end
                            ser(val, out)
                            out[#out + 1] = ","
                        end
                        out[#out + 1] = "}"
                    end
                end
                local out = { "HarvestChecklistDB = { checkpoint = " }
                ser(cp, out)
                out[#out + 1] = " }\n"
                CP_LUA = table.concat(out)
            """)
            stage.write(lua.globals().CP_LUA.encode("utf-8"))
    return cp_path


def run_player_saves_suite(record: bool = False) -> dict[str, Any] | None:
    """Characterize every personal entity, Home nearestAll, and 25-query Search
    against a read-only copy of this PC's SavedVariables (skipped if absent)."""
    harvest_src = saves.newest("Harvest")
    if not harvest_src:
        return None
    loot_src = saves.newest("WowCompanion_Loot")

    with tempfile.TemporaryDirectory(prefix="wc_compendium_saves_") as tmp:
        tmp_dir = Path(tmp)
        harvest_copy = tmp_dir / "Harvest.lua"
        shutil.copyfile(harvest_src, harvest_copy)
        loot_copy = None
        if loot_src:
            loot_copy = tmp_dir / "WowCompanion_Loot.lua"
            shutil.copyfile(loot_src, loot_copy)

        # Compute content hash on our temp read-only copy
        save_hash = _sha256_files([p for p in (harvest_copy, loot_copy) if p])[:24]
        cp_key = _checkpoint_cache_key(harvest_copy)
        cp_path = _ensure_cached_checkpoint(harvest_copy, cp_key)

        lua, _ = setup(17, chunks=[], packs=True, headless=True)
        for pack in ("Compendium_Baseline", "WowCompanion_Items"):
            _load_pack_toc(lua, pack)
        lua.execute(harvest_copy.read_bytes(), name="@Harvest.lua")
        lua.execute(cp_path.read_bytes(), name="@cached_cp.lua")
        if loot_copy:
            lua.execute(loot_copy.read_bytes(), name="@WowCompanion_Loot.lua")

        lua.globals().SAVES_CORPUS = to_lua(lua, SAVES_SEARCH_CORPUS)
        lua.execute(r"""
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
            -- Finish the checkpoint before warming places so the size of the verification
            -- scan cannot change which answers are pending in the initial snapshot.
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
        """)

        actual = _round_floats(plain(lua.globals().SAVES_RESULT))
        assert actual["census"]["npcs"] > 0, "expected personal NPCs in player saves"
        assert len(actual["search"]) == 25, "expected 25-query search corpus"

        # The private golden follows the exact save snapshot.
        saves_golden_path = CACHE_DIR / f"saves-golden-v1-{save_hash}.json"
        if record:
            saves_golden_path.unlink(missing_ok=True)
        if record or not saves_golden_path.is_file():
            with guard.produce(saves_golden_path) as stage:
                if stage is not None:
                    stage.write((json.dumps(actual, indent=2, sort_keys=True) + "\n").encode("utf-8"))
        else:
            expected = json.loads(saves_golden_path.read_text(encoding="utf-8"))
            diffs = _diff(expected, actual)
            assert not diffs, "Player saves characterization diverged:\n" + "\n".join(diffs[:25])

        census = actual["census"]
        return {**census, "maps": len(census["maps"])}


# ---------------------------------------------------------------------------
# Golden diffing & entrypoint
# ---------------------------------------------------------------------------

def _diff(expected: Any, actual: Any, path: str = "$") -> list[str]:
    if type(expected) is not type(actual):
        return [f"{path}: type {type(expected).__name__} != {type(actual).__name__} ({expected!r} vs {actual!r})"]
    if isinstance(expected, dict):
        diffs: list[str] = []
        for k in sorted(set(expected) | set(actual)):
            if k not in expected:
                diffs.append(f"{path}.{k}: unexpected key {actual[k]!r}")
            elif k not in actual:
                diffs.append(f"{path}.{k}: missing key (expected {expected[k]!r})")
            else:
                diffs.extend(_diff(expected[k], actual[k], f"{path}.{k}"))
        return diffs
    if isinstance(expected, list):
        if len(expected) != len(actual):
            return [f"{path}: len {len(expected)} != {len(actual)}"]
        diffs = []
        for i, (e, a) in enumerate(zip(expected, actual)):
            diffs.extend(_diff(e, a, f"{path}[{i}]"))
        return diffs
    if expected != actual:
        return [f"{path}: {expected!r} != {actual!r}"]
    return []


def main() -> None:
    record = "--record" in sys.argv[1:]
    t0 = time.perf_counter()
    fixture = run_fixture_suite()
    t1 = time.perf_counter()
    expected = None if record else json.loads(GOLDEN_PATH.read_text(encoding="utf-8"))
    try:
        packs, _, gc_diffs = work_budget.compare_to_base(
            "compendium_nearest", run_real_packs_suite, lambda result: result[1], fixture=work_fixture())
    except AssertionError as regression:
        # A change both wrong and costlier is named by what it got wrong in the fixture too.
        diffs = [] if record else _diff(expected["fixture"], fixture, "$.fixture")
        if not diffs:
            raise
        raise AssertionError(f"Compendium characterization diverged ({len(diffs)} diffs):\n"
                             + "\n".join(diffs[:40]) + f"\n{regression}") from None
    assert not gc_diffs, "Agent queries diverged after GC:\n" + "\n".join(gc_diffs[:20])
    t2 = time.perf_counter()

    actual = {
        "schema_version": 1,
        "role_query_count": len(build_role_query_set()),
        "fixture": fixture,
        "real_packs": packs,
    }

    if record:
        GOLDEN_PATH.write_text(json.dumps(actual, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print(f"Recorded golden to {GOLDEN_PATH} ({GOLDEN_PATH.stat().st_size:,} bytes)")
    else:
        diffs = _diff(expected, actual)
        assert not diffs, (
            f"Compendium characterization diverged ({len(diffs)} diffs):\n"
            + "\n".join(diffs[:40])
        )

    saves_census = run_player_saves_suite(record=record)
    t3 = time.perf_counter()

    print(
        f"Compendium characterization passed: roles={actual['role_query_count']}, "
        f"fixture={t1-t0:.2f}s, packs={t2-t1:.2f}s, saves={t3-t2:.2f}s"
        + (f" (saves census: {saves_census})" if saves_census else " (saves: skipped)")
    )


if __name__ == "__main__":
    main()
