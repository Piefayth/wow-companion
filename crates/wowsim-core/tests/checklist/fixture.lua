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

-- Entities covering 16 of the 17 FX.PICKS (all except honor) + 7 extra services + bank variants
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

egNpc(7026, "Bart Battlemaster", "Warsong Gulch Battlemaster", "A", "battleMaster", 1431, 770, 440, "", "", "A5")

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
