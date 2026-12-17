"""Authoritative Python-backed WoW game-world state exposed to Lua via real Blizzard APIs."""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, Iterable, Iterator, List, Optional, Tuple


@dataclass
class ItemDef:
    item_id: int
    name: str
    quality: int = 1
    ilvl: int = 50
    req_level: int = 0
    item_class: str = "Trade Goods"
    item_subclass: str = "Other"
    stack_size: int = 20
    equip_loc: str = ""
    icon: int = 134400
    vendor_price: int = 100
    class_id: int = 7
    subclass_id: int = 0
    cached: bool = True

    def link(self) -> str:
        colors = {
            0: "ff9d9d9d", 1: "ffffffff", 2: "ff1eff00",
            3: "ff0070dd", 4: "ffa335ee", 5: "ffff8000",
        }
        col = colors.get(self.quality, "ffffffff")
        return f"|c{col}|Hitem:{self.item_id}::::::::60:::::::|h[{self.name}]|h|r"


@dataclass
class BagSlot:
    item_id: int
    count: int = 1
    locked: bool = False


@dataclass
class AuctionListing:
    auction_id: int
    item_id: int
    count: int
    min_bid: int
    buyout: int
    bid_amount: int = 0
    seller: str = "GoblinTrader"
    time_left: int = 3  # 1=short, 2=medium, 3=long, 4=very long
    is_owner: bool = False


@dataclass
class MailItem:
    item_id: int
    count: int = 1


@dataclass(eq=False)
class MailEntry:
    mail_id: int
    sender: str
    subject: str
    money: int = 0
    cod: int = 0
    days_left: float = 29.5
    body: str = ""
    was_read: bool = False
    was_returned: bool = False
    is_invoice: bool = False
    is_gm: bool = False
    items: List[MailItem] = field(default_factory=list)


@dataclass
class MerchantEntry:
    item_id: int
    price: int
    quantity: int = 1
    num_available: int = -1  # -1 = unlimited


@dataclass
class QuestObjective:
    text: str
    obj_type: str = "item"
    fulfilled: int = 0
    required: int = 1


@dataclass
class QuestEntry:
    quest_id: int
    title: str
    level: int = 60
    objectives: List[QuestObjective] = field(default_factory=list)


# Authentic Classic Forever map definitions
DEFAULT_MAPS: Dict[int, Dict[str, Any]] = {
    947:  {"name": "Azeroth", "mapType": 1, "parentMapID": 946, "w": 40000, "h": 26667},
    1414: {"name": "Kalimdor", "mapType": 2, "parentMapID": 947, "w": 36800, "h": 24533},
    1415: {"name": "Eastern Kingdoms", "mapType": 2, "parentMapID": 947, "w": 35100, "h": 23400},
    1411: {"name": "Durotar", "mapType": 3, "parentMapID": 1414, "w": 5287, "h": 3525},
    1413: {"name": "The Barrens", "mapType": 3, "parentMapID": 1414, "w": 10133, "h": 6756},
    1454: {"name": "Orgrimmar", "mapType": 3, "parentMapID": 1414, "w": 1402, "h": 935},
    1456: {"name": "Thunder Bluff", "mapType": 3, "parentMapID": 1414, "w": 1043, "h": 695},
    1453: {"name": "Stormwind City", "mapType": 3, "parentMapID": 1415, "w": 1737, "h": 1158},
    1455: {"name": "Ironforge", "mapType": 3, "parentMapID": 1415, "w": 791, "h": 527},
    1446: {"name": "Tanaris", "mapType": 3, "parentMapID": 1414, "w": 6900, "h": 4600},
    1451: {"name": "Silithus", "mapType": 3, "parentMapID": 1414, "w": 3483, "h": 2322},
}

DEFAULT_ITEMS: Dict[int, ItemDef] = {
    8170:  ItemDef(8170, "Rugged Leather", 1, 50, 0, "Trade Goods", "Leather", 20, "", 134256, 500, 7, 6),
    14047: ItemDef(14047, "Runecloth", 1, 50, 0, "Trade Goods", "Cloth", 20, "", 132903, 400, 7, 5),
    13452: ItemDef(13452, "Elixir of the Mongoose", 1, 58, 46, "Consumable", "Elixir", 5, "", 134812, 1250, 0, 2),
    13468: ItemDef(13468, "Black Lotus", 2, 60, 0, "Trade Goods", "Herb", 10, "", 134207, 2500, 7, 9),
    13444: ItemDef(13444, "Major Mana Potion", 1, 55, 49, "Consumable", "Potion", 5, "", 134856, 1200, 0, 1),
    13446: ItemDef(13446, "Major Healing Potion", 1, 55, 45, "Consumable", "Potion", 5, "", 134834, 1000, 0, 1),
    10620: ItemDef(10620, "Thorium Ore", 1, 55, 0, "Trade Goods", "Metal & Stone", 10, "", 134578, 500, 7, 7),
    12363: ItemDef(12363, "Arcane Crystal", 2, 58, 0, "Trade Goods", "Metal & Stone", 10, "", 134109, 2500, 7, 7),
    6948:  ItemDef(6948, "Hearthstone", 1, 1, 0, "Miscellaneous", "Other", 1, "", 134414, 0, 15, 0),
}


_WORLD_BRIDGE_LUA = r"""
local W = ...

-- Player & World
function UnitName(u) return W.unit_name(u) end
function UnitFullName(u) return W.unit_full_name(u) end
function GetRealmName() return W.get_realm() end
function GetNormalizedRealmName() return W.get_realm() end
function UnitGUID(u) return W.unit_guid(u) end
function UnitClass(u) return W.unit_class(u) end
function UnitRace(u) return W.unit_race(u) end
function UnitLevel(u) return W.unit_level(u) end
function UnitFactionGroup(u) return W.unit_faction(u) end
function UnitExists(u) return W.unit_exists(u) end
function UnitHealth(u) return W.unit_health(u) end
function UnitHealthMax(u) return W.unit_health_max(u) end
function UnitPower(u) return W.unit_power(u) end
function UnitPowerMax(u) return W.unit_power_max(u) end
function UnitXP(u) return W.unit_xp(u) end
function UnitXPMax(u) return W.unit_xp_max(u) end
function UnitIsDeadOrGhost(u) return W.unit_is_dead(u) end
function UnitIsDead(u) return W.unit_is_dead(u) end
function UnitIsGhost(u) return W.unit_is_ghost(u) end
function IsMounted() return W.is_mounted() end
function UnitAffectingCombat(u) return W.in_combat(u) end
function GetMoney() return W.get_money() end
function GetZoneText() return W.get_zone() end
function GetRealZoneText() return W.get_zone() end
function GetSubZoneText() return W.get_subzone() end
function GetMinimapZoneText() return W.get_subzone() end
function GetBindLocation() return W.get_bind_location() end
function GetPlayerFacing() return W.get_facing() end
function UnitPosition(u) return W.unit_position(u) end

C_Map.GetBestMapForUnit = function(u) return W.get_best_map(u) end
C_Map.GetPlayerMapPosition = function(mapID, u)
	local x, y = W.get_player_map_pos(mapID, u)
	if not x then return nil end
	return { x = x, y = y, GetXY = function(s) return s.x, s.y end }
end
C_Map.GetMapInfo = function(mapID) return W.get_map_info(mapID) end
C_Map.GetMapWorldSize = function(mapID) return W.get_map_world_size(mapID) end

-- Items & Async Cache
function GetItemInfo(item)
	local n, link, q, ilvl, req, t, st, stack, eq, tex, sell, cid, scid, bt, exp, sid, craft = W.get_item_info(item)
	if n == nil then return end
	return n, link, q, ilvl, req, t, st, stack, eq, tex, sell, cid, scid, bt, exp, sid, craft
end
function GetItemInfoInstant(item) return W.get_item_info_instant(item) end
function GetItemCount(item, includeBank) return W.get_item_count(item, includeBank) end
function GetItemIcon(item) return W.get_item_icon(item) end
C_Item.GetItemInfo = GetItemInfo
C_Item.GetItemInfoInstant = GetItemInfoInstant
C_Item.GetItemCount = GetItemCount
C_Item.GetItemIconByID = GetItemIcon
C_Item.GetItemNameByID = function(id) local n = W.get_item_info(id) return n end
C_Item.GetItemQualityByID = function(id) local _, _, q = W.get_item_info(id) return q end
C_Item.GetItemQualityColor = function(q)
	local c = ITEM_QUALITY_COLORS[tonumber(q) or 1] or ITEM_QUALITY_COLORS[1]
	return c.r, c.g, c.b, c.hex
end
C_Item.GetDetailedItemLevelInfo = function(item)
	local _, _, _, ilvl = W.get_item_info(item)
	return ilvl
end
C_Item.GetItemMaxStackSizeByID = function(id) return W.get_item_max_stack(id) end
C_Item.IsItemDataCachedByID = function(id) return W.is_item_cached(id) end
C_Item.DoesItemExistByID = function(id) return W.does_item_exist(id) end
C_Item.DoesItemExist = function(loc) return W.does_item_exist_loc(loc) end
C_Item.GetItemGUID = function(loc) return W.get_item_guid(loc) end
C_Item.IsLocked = function(loc) return W.is_item_locked(loc) end
C_Item.IsBound = function(loc) return false end
C_Item.RequestLoadItemDataByID = function(id) W.request_item_data(id) end

-- Real Blizzard ItemMixin (CreateFromItemID / CreateFromBagAndSlot with async ContinueOnItemLoad)
do
	local waiters = {}
	local wf = CreateFrame("Frame")
	wf:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	wf:SetScript("OnEvent", function(_, _, itemID, ok)
		local list = waiters[itemID]
		if not list then return end
		waiters[itemID] = nil
		if ok then
			for _, fn in ipairs(list) do pcall(fn) end
		end
	end)
	local function makeItemObj(id)
		return {
			itemID = id,
			GetItemID = function(s) return s.itemID end,
			IsItemDataCached = function(s) return s.itemID ~= nil and C_Item.IsItemDataCachedByID(s.itemID) end,
			ContinueOnItemLoad = function(s, fn)
				if type(fn) ~= "function" then return end
				if s.itemID and C_Item.IsItemDataCachedByID(s.itemID) then
					fn()
				elseif s.itemID then
					waiters[s.itemID] = waiters[s.itemID] or {}
					waiters[s.itemID][#waiters[s.itemID] + 1] = fn
					C_Item.RequestLoadItemDataByID(s.itemID)
				end
			end,
		}
	end
	Item = {
		CreateFromItemID = function(_, id) return makeItemObj(tonumber(id)) end,
		CreateFromBagAndSlot = function(_, bag, slot) return makeItemObj(C_Container.GetContainerItemID(bag, slot)) end,
	}
end

-- Containers & Inventory
C_Container.GetContainerNumSlots = function(b) return W.bag_num_slots(b) end
C_Container.GetContainerNumFreeSlots = function(b) return W.bag_num_free_slots(b), 0 end
C_Container.CalculateTotalNumberOfFreeBagSlots = function() return W.bag_total_free_slots() end
C_Container.GetContainerItemID = function(b, s) return W.bag_item_id(b, s) end
C_Container.GetContainerItemLink = function(b, s) return W.bag_item_link(b, s) end
C_Container.GetContainerItemInfo = function(b, s) return W.bag_item_info(b, s) end
C_Container.GetContainerItemQuestInfo = function(b, s) return { isQuestItem = false, questID = nil, isActive = false } end
C_Container.GetContainerItemEquipmentSetInfo = function(b, s) return false end
C_Container.UseContainerItem = function(b, s) return W.use_bag_item(b, s) end
C_Container.PickupContainerItem = function(b, s) return W.pickup_bag_item(b, s) end
function GetCursorInfo() return W.cursor_info() end
function ClearCursor() W.clear_cursor() end
function GetInventoryItemID(u, slot) return W.get_equipped_id(u, slot) end
function GetInventoryItemLink(u, slot) return W.get_equipped_link(u, slot) end
function GetInventoryItemTexture(u, slot) return W.get_equipped_icon(u, slot) end
function GetInventoryItemQuality(u, slot) return W.get_equipped_quality(u, slot) end

-- Spells, Skills, Factions, Currencies
function IsPlayerSpell(id) return W.is_player_spell(id) end
function IsSpellKnown(id) return W.is_player_spell(id) end
function GetSpellInfo(id) return W.get_spell_info(id) end
C_Spell.GetSpellInfo = function(id) return W.c_get_spell_info(id) end
C_Spell.GetSpellName = function(id) local n = W.get_spell_info(id) return n end
C_Spell.DoesSpellExist = function(id) return W.get_spell_info(id) ~= nil end
function GetNumSkillLines() return W.num_skills() end
function GetSkillLineInfo(idx) return W.skill_info(idx) end
function GetNumFactions() return W.num_factions() end
function GetFactionInfo(idx) return W.faction_info(idx) end
C_CurrencyInfo.GetCurrencyListSize = function() return W.num_currencies() end
C_CurrencyInfo.GetCurrencyListInfo = function(idx) return W.currency_info(idx) end

-- Quests
function GetNumQuestLogEntries() return W.num_quests() end
function GetQuestLogTitle(idx) return W.quest_title(idx) end
function GetNumQuestLeaderBoards(idx) return W.num_quest_objs(idx) end
function GetQuestLogLeaderBoard(oi, qi) return W.quest_obj(qi, oi) end
C_QuestLog.GetNumQuestLogEntries = GetNumQuestLogEntries
C_QuestLog.GetInfo = function(idx) return W.c_quest_info(idx) end
C_QuestLog.GetQuestObjectives = function(qid) return W.c_quest_objs(qid) end
C_QuestLog.IsQuestFlaggedCompleted = function(qid) return W.is_quest_completed(qid) end
C_QuestLog.IsOnQuest = function(qid) return W.is_on_quest(qid) end
C_QuestLog.GetTitleForQuestID = function(qid) return W.quest_title_by_id(qid) end
C_QuestLog.GetAllCompletedQuestIDs = function() return W.completed_quest_ids() end

-- Classic Auction House
function CanSendAuctionQuery() return W.ah_can_query() end
function QueryAuctionItems(name, minL, maxL, page, usable, rarity, getAll)
	return W.ah_query(name, page, getAll)
end
function GetNumAuctionItems(listType) return W.ah_num_items(listType) end
function GetAuctionItemInfo(listType, idx) return W.ah_item_info(listType, idx) end
function GetAuctionItemLink(listType, idx) return W.ah_item_link(listType, idx) end
function GetAuctionItemTimeLeft(listType, idx) return W.ah_item_time_left(listType, idx) end
function PlaceAuctionBid(listType, idx, bid) return W.ah_place_bid(listType, idx, bid) end
function ClickAuctionSellItemButton() return W.ah_click_sell_slot() end
function GetAuctionSellItemInfo() return W.ah_sell_slot_info() end
function StartAuction(minBid, buyout, runTime, stackSize, numStacks)
	return W.ah_start_auction(minBid, buyout, runTime, stackSize, numStacks)
end
function CancelAuction(idx) return W.ah_cancel_auction(idx) end
function GetOwnerAuctionItems() return W.ah_query_owner() end

-- C_AuctionHouse backed by authoritative WorldState
C_AuctionHouse.GetNumReplicateItems = function() return W.ah_num_replicate() end
C_AuctionHouse.GetReplicateItemInfo = function(idx) return W.ah_replicate_info(idx) end
C_AuctionHouse.GetReplicateItemLink = function(idx) return W.ah_replicate_link(idx) end
C_AuctionHouse.GetReplicateItemTimeLeft = function(idx) return W.ah_replicate_time_left(idx) end
C_AuctionHouse.ReplicateItems = function() return W.ah_replicate() end
C_AuctionHouse.IsSellItemValid = function(loc) return W.ah_is_sell_valid(loc) end
C_AuctionHouse.SupportsCopperValues = function() return true end
C_AuctionHouse.GetItemCommodityStatus = function() return Enum.ItemCommodityStatus.Item end
C_AuctionHouse.GetItemKeyFromItem = function(loc) return W.ah_item_key_from_loc(loc) end
C_AuctionHouse.GetAvailablePostCount = function(loc) return W.ah_available_post_count(loc) end
C_AuctionHouse.GetItemKeyInfo = function(key) return W.ah_item_key_info(key) end
C_AuctionHouse.GetPostItemDeposit = function() return 350 end
C_AuctionHouse.CalculateItemDeposit = function() return 350 end
C_AuctionHouse.CalculateCommodityDeposit = function() return 350 end
C_AuctionHouse.HasFullItemSearchResults = function() return true end
C_AuctionHouse.HasFullOwnedAuctionResults = function() return true end
C_AuctionHouse.HasFullBidResults = function() return true end
C_AuctionHouse.HasSearchResults = function() return false end
C_AuctionHouse.RequestMoreItemSearchResults = function() end
C_AuctionHouse.SendBrowseQuery = function(q) return W.ah_send_browse(q) end
C_AuctionHouse.GetBrowseResults = function() return W.ah_browse_results() end
C_AuctionHouse.SendSearchQuery = function(key) return W.ah_send_search(key) end
C_AuctionHouse.RefreshItemSearchResults = function(key) return W.ah_send_search(key) end
C_AuctionHouse.GetNumItemSearchResults = function(key) return W.ah_num_search_results(key) end
C_AuctionHouse.GetItemSearchResultsQuantity = function(key) return W.ah_search_results_qty(key) end
C_AuctionHouse.GetItemSearchResultInfo = function(key, idx) return W.ah_search_result_info(key, idx) end
C_AuctionHouse.GetOwnedAuctions = function() return W.ah_owned_auctions() end
C_AuctionHouse.GetNumOwnedAuctions = function() return W.ah_num_owned() end
C_AuctionHouse.GetOwnedAuctionInfo = function(idx) return W.ah_owned_info(idx) end
C_AuctionHouse.QueryOwnedAuctions = function() return W.ah_query_owned_modern() end
C_AuctionHouse.GetBids = function() return W.ah_bids() end
C_AuctionHouse.GetNumBids = function() return W.ah_num_bids() end
C_AuctionHouse.GetBidInfo = function(idx) return W.ah_bid_info(idx) end
C_AuctionHouse.QueryBids = function() return W.ah_query_bids_modern() end

-- Mailbox
function GetInboxNumItems() return W.mail_num_items() end
function GetInboxHeaderInfo(idx) return W.mail_header(idx) end
function GetInboxItem(idx, attach) return W.mail_item(idx, attach) end
function GetInboxItemLink(idx, attach) return W.mail_item_link(idx, attach) end
function GetInboxText(idx) return W.mail_text(idx) end
function InboxItemCanDelete(idx) return W.mail_can_delete(idx) end
function TakeInboxItem(idx, attach) return W.mail_take_item(idx, attach) end
function TakeInboxMoney(idx) return W.mail_take_money(idx) end
function DeleteInboxItem(idx) return W.mail_delete(idx) end
function ReturnInboxItem(idx) return W.mail_return(idx) end
function ClickSendMailItemButton(slot)
    if slot >= 1 and slot <= ATTACHMENTS_MAX_SEND then return W.mail_click(slot) end
end
function HasSendMailItem(slot) return W.mail_has_attachment(slot) end
function GetSendMailItem(slot) return W.mail_attachment(slot) end
function GetSendMailItemLink(slot) return W.mail_attachment_link(slot) end
function GetSendMailPrice() return W.mail_price() end
function SendMail(target, subject, body) return W.mail_send(target, subject, body) end
function HasNewMail() return W.mail_has_new() end
function CheckInbox() return W.mail_check() end
function ClearSendMail() return W.mail_clear_send() end
function SetSendMailMoney(copper) return W.mail_set_send_money(copper) end
function GetSendMailMoney() return W.mail_get_send_money() end
function SetSendMailCOD(copper) return W.mail_set_send_cod(copper) end
function GetSendMailCOD() return W.mail_get_send_cod() end
C_Mail.IsCommandPending = function() return W.mail_command_pending() end

-- Merchant
function GetMerchantNumItems() return W.merchant_num_items() end
function GetMerchantItemInfo(idx) return W.merchant_item_info(idx) end
function GetMerchantItemLink(idx) return W.merchant_item_link(idx) end
function BuyMerchantItem(idx, qty) return W.merchant_buy(idx, qty) end
function CanMerchantRepair() return W.merchant_can_repair() end
function GetRepairAllCost() return W.merchant_repair_cost() end
function RepairAllItems(useGuild) return W.merchant_repair_all(useGuild) end
"""


class WorldState:
    """Single authoritative stateful WoW game world wired into WoWSim."""

    def __init__(
        self,
        player_name: str = "Thrall",
        realm: str = "Dreamscythe",
        player_class: Tuple[str, str, int] = ("Shaman", "SHAMAN", 7),
        race: Tuple[str, str, int] = ("Orc", "Orc", 2),
        faction: str = "Horde",
        level: int = 60,
        money: int = 125_4320,  # 125g 43s 20c
        map_id: int = 1454,
        pos_x: float = 0.50,
        pos_y: float = 0.65,
        facing: float = 0.0,
        zone: str = "Orgrimmar",
        subzone: str = "Valley of Strength",
        bind_location: str = "Orgrimmar",
    ) -> None:
        self.player_name = player_name
        self.realm = realm
        self.player_guid = "Player-5827-00000001"
        self.player_class = player_class
        self.race = race
        self.faction = faction
        self.level = level
        self.health = 4200
        self.health_max = 4200
        self.power = 5400
        self.power_max = 5400
        self.xp = 0
        self.xp_max = 1
        self.is_dead = False
        self.is_ghost = False
        self.mounted = False
        self.in_combat = False
        self.money = money
        self.map_id = map_id
        self.pos_x = pos_x
        self.pos_y = pos_y
        self.facing = facing
        self.zone = zone
        self.subzone = subzone
        self.bind_location = bind_location
        # The client's chat colours, sent at login as UPDATE_CHAT_COLOR: the stock ones a new
        # client has (Blizzard's defaults, as hex: say ffffff, party aaaaff, raid ff7f00...)
        self.chat_colors: Dict[str, Tuple[float, float, float]] = {
            t: tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) for t, h in (
                ("SAY", "ffffff"), ("PARTY", "aaaaff"), ("RAID", "ff7f00"), ("RAID_WARNING", "ff4800"),
                ("GUILD", "40ff40"), ("OFFICER", "40c040"), ("YELL", "ff4040"), ("WHISPER", "ff80ff"),
                ("EMOTE", "ff8040"), ("SYSTEM", "ffff00"), ("INSTANCE_CHAT", "ff7f00"),
            )
        }

        self.maps: Dict[int, Dict[str, Any]] = {k: dict(v) for k, v in DEFAULT_MAPS.items()}
        self.items: Dict[int, ItemDef] = {k: ItemDef(**vars(v)) for k, v in DEFAULT_ITEMS.items()}
        self.pending_item_loads: List[int] = []

        # Bags: bag_id -> { slot_idx (1-based): BagSlot }
        self.bag_sizes: Dict[int, int] = {0: 16, 1: 16, 2: 16, 3: 16, 4: 16}
        self.bags: Dict[int, Dict[int, BagSlot]] = {b: {} for b in self.bag_sizes}
        self.bags[0][1] = BagSlot(6948, 1)  # Hearthstone
        self.equipped: Dict[int, int] = {}  # inv_slot -> item_id

        # Spells, skills, factions, currencies, quests
        self.spells: Dict[int, Tuple[str, int]] = {
            8690: ("Hearthstone", 134414),
            2645: ("Ghost Wolf", 136095),
            2108: ("Leatherworking", 133611),
            8613: ("Skinning", 134366),
        }
        self.skills: List[Tuple[str, int, int]] = [
            ("Leatherworking", 300, 300),
            ("Skinning", 300, 300),
        ]
        self.factions: List[Tuple[str, int, int]] = [
            ("Orgrimmar", 7, 21000),
        ]
        self.currencies: List[Dict[str, Any]] = []
        self.quests: Dict[int, QuestEntry] = {}
        self.completed_quests: set[int] = set()

        # Economy & NPC interaction state
        self.ah_open: bool = False
        self.ah_listings: List[AuctionListing] = []
        self.ah_next_id: int = 1000
        self.bag_cursor: Optional[Tuple[int, int]] = None  # (bag, slot) on cursor
        self.ah_sell_slot: Optional[Tuple[int, int]] = None    # (bag, slot) placed in sell box
        self.ah_search_defer: bool = False
        self.pending_ah_searches: List[Dict[str, Any]] = []
        self._last_browse_query: str = ""

        self.mail_open: bool = False
        self.inbox: List[MailEntry] = []
        self.sent_mail: List[Dict[str, Any]] = []
        self.returned_mail: List[MailEntry] = []
        self.mail_next_id: int = 1
        self.send_mail_money: int = 0
        self.send_mail_cod: int = 0
        self._pending_mail: Optional[Callable[[], None]] = None
        self._send_slots: Dict[int, Tuple[int, int, BagSlot]] = {}
        self.postage = 30  # GetSendMailPrice fixture in tools/test_mailbox.py
        self.has_new_mail: bool = False

        self.merchant_open: bool = False
        self.merchant_items: List[MerchantEntry] = []
        self.merchant_can_repair: bool = True
        self.merchant_repair_cost: int = 0

        self._sim: Any = None

    def _parse_item_id(self, item: Any) -> Optional[int]:
        if item is None:
            return None
        if isinstance(item, int):
            return item
        if isinstance(item, float):
            return int(item)
        s = str(item)
        if s.isdigit():
            return int(s)
        # Extract itemID from hyperlink |Hitem:8170:...|h
        marker = "item:"
        idx = s.find(marker)
        if idx != -1:
            rest = s[idx + len(marker):]
            num = ""
            for ch in rest:
                if ch.isdigit():
                    num += ch
                else:
                    break
            if num:
                return int(num)
        # Match by item name
        sl = s.lower()
        for idef in self.items.values():
            if idef.name.lower() == sl:
                return idef.item_id
        return None

    def _check_hw(self, action: str) -> None:
        if self._sim is not None and self._sim.security is not None:
            self._sim.security.check_hardware_event(action)

    def _fire(self, event: str, *args: Any) -> None:
        if self._sim is not None and self._sim.lua is not None:
            self._sim.fire_event(event, *args)

    def _lua_table(self, data: Any) -> Any:
        lua = self._sim.lua
        if isinstance(data, dict):
            return lua.table_from({k: self._lua_table(v) for k, v in data.items()})
        if isinstance(data, (list, tuple)):
            return lua.table_from([self._lua_table(v) for v in data])
        return data

    def bind(self, sim: Any) -> None:
        """Bind all Blizzard world/inventory/economy APIs in `sim.lua` to this WorldState."""
        self._sim = sim

        def get_item_info(item: Any) -> Any:
            iid = self._parse_item_id(item)
            if iid is None or iid not in self.items:
                return None
            idef = self.items[iid]
            if not idef.cached:
                if iid not in self.pending_item_loads:
                    self.pending_item_loads.append(iid)
                return None
            return (
                idef.name, idef.link(), idef.quality, idef.ilvl, idef.req_level,
                idef.item_class, idef.item_subclass, idef.stack_size, idef.equip_loc,
                idef.icon, idef.vendor_price, idef.class_id, idef.subclass_id,
            )

        def get_item_info_instant(item: Any) -> Any:
            iid = self._parse_item_id(item)
            if iid is None:
                return None
            idef = self.items.get(iid)
            if idef is None:
                return (iid, "Trade Goods", "Other", "", 134400, 7, 0)
            return (iid, idef.item_class, idef.item_subclass, idef.equip_loc, idef.icon, idef.class_id, idef.subclass_id)

        def get_item_count(item: Any, include_bank: Any = False) -> int:
            iid = self._parse_item_id(item)
            if iid is None:
                return 0
            total = 0
            for slots in self.bags.values():
                for bs in slots.values():
                    if bs.item_id == iid:
                        total += bs.count
            return total

        def bag_item_info(b: int, s: int) -> Any:
            bs = self.bags.get(int(b), {}).get(int(s))
            if bs is None:
                return None
            idef = self.items.get(bs.item_id)
            cached = bool(idef and idef.cached)
            return self._lua_table({
                "iconFileID": idef.icon if idef else 134400,
                "stackCount": bs.count,
                "isLocked": bs.locked,
                "quality": idef.quality if idef else 1,
                "isReadable": False,
                "hasLoot": False,
                "itemName": idef.name if cached else None,
                "hyperlink": idef.link() if idef else f"|Hitem:{bs.item_id}|h[Item {bs.item_id}]|h",
                "isFiltered": False,
                "hasNoValue": (idef.vendor_price == 0) if idef else False,
                "itemID": bs.item_id,
                "isBound": False,
            })

        def use_bag_item(b: int, s: int) -> None:
            self._check_hw("UseContainerItem")
            b, s = int(b), int(s)
            bs = self.bags.get(b, {}).get(s)
            if bs is None:
                return
            if self.merchant_open:
                idef = self.items.get(bs.item_id)
                gain = (idef.vendor_price if idef else 0) * bs.count
                del self.bags[b][s]
                self.money += gain
                self._fire("BAG_UPDATE", b)
                self._fire("BAG_UPDATE_DELAYED")
                self._fire("PLAYER_MONEY")

        def pickup_bag_item(b: int, s: int) -> None:
            self.bag_cursor = (int(b), int(s))

        def cursor_info() -> Any:
            if self.bag_cursor:
                bag, pos = self.bag_cursor
                stack = self.bags.get(bag, {}).get(pos)
                if stack and stack.item_id in self.items:
                    return "item", stack.item_id, self.items[stack.item_id].link()
            return None

        def ah_list(list_type: str) -> List[AuctionListing]:
            lt = str(list_type or "list").lower()
            if lt == "owner":
                return [a for a in self.ah_listings if a.is_owner]
            return list(self.ah_listings)

        def ah_item_info(list_type: str, idx: int) -> Any:
            lst = ah_list(list_type)
            i = int(idx) - 1
            if not (0 <= i < len(lst)):
                return None
            a = lst[i]
            idef = self.items.get(a.item_id)
            name = idef.name if idef else f"Item {a.item_id}"
            icon = idef.icon if idef else 134400
            qual = idef.quality if idef else 1
            lvl = idef.req_level if idef else 0
            return (
                name, icon, a.count, qual, True, lvl, None,
                a.min_bid, 100, a.buyout, a.bid_amount,
                False, None, a.seller, a.seller, 0, a.item_id, False,
            )

        def ah_place_bid(list_type: str, idx: int, bid: int) -> None:
            self._check_hw("PlaceAuctionBid")
            bid = int(bid)
            lst = ah_list(list_type)
            i = int(idx) - 1
            if not (0 <= i < len(lst)):
                return
            a = lst[i]
            if bid > self.money:
                return
            self.money -= bid
            if a.buyout > 0 and bid >= a.buyout:
                self.ah_listings.remove(a)
                self.add_mail(
                    sender="Auction House",
                    subject=f"Auction won: {self.items[a.item_id].name if a.item_id in self.items else a.item_id}",
                    items=[MailItem(a.item_id, a.count)],
                )
            else:
                a.bid_amount = bid
            self._fire("PLAYER_MONEY")
            self._fire("AUCTION_ITEM_LIST_UPDATE")

        def ah_click_sell_slot() -> None:
            if self.bag_cursor is not None:
                self.ah_sell_slot = self.bag_cursor
                self.bag_cursor = None
                self._fire("NEW_AUCTION_UPDATE")

        def ah_sell_slot_info() -> Any:
            if self.ah_sell_slot is None:
                return None
            b, s = self.ah_sell_slot
            bs = self.bags.get(b, {}).get(s)
            if bs is None:
                return None
            idef = self.items.get(bs.item_id)
            return (
                idef.name if idef else f"Item {bs.item_id}",
                idef.icon if idef else 134400,
                bs.count,
                idef.quality if idef else 1,
                True,
                idef.vendor_price if idef else 100,
                bs.count,
                bs.item_id,
            )

        def ah_start_auction(min_bid: int, buyout: int, run_time: int, stack_size: int = 1, num_stacks: int = 1) -> None:
            self._check_hw("StartAuction")
            if self.ah_sell_slot is None:
                return
            b, s = self.ah_sell_slot
            bs = self.bags.get(b, {}).get(s)
            if bs is None:
                return
            st_sz = max(1, int(stack_size or bs.count))
            n_st = max(1, int(num_stacks or 1))
            total_take = min(bs.count, st_sz * n_st)
            for _ in range(n_st):
                if total_take <= 0:
                    break
                cnt = min(st_sz, total_take)
                total_take -= cnt
                self.ah_next_id += 1
                self.ah_listings.append(AuctionListing(
                    auction_id=self.ah_next_id,
                    item_id=bs.item_id,
                    count=cnt,
                    min_bid=int(min_bid),
                    buyout=int(buyout),
                    seller=self.player_name,
                    time_left=int(run_time or 3),
                    is_owner=True,
                ))
            bs.count -= min(bs.count, st_sz * n_st)
            if bs.count <= 0:
                del self.bags[b][s]
            self.ah_sell_slot = None
            self._fire("BAG_UPDATE", b)
            self._fire("BAG_UPDATE_DELAYED")
            self._fire("AUCTION_OWNED_LIST_UPDATE")
            self._fire("AUCTION_ITEM_LIST_UPDATE")

        def ah_cancel_auction(idx: int) -> None:
            self._check_hw("CancelAuction")
            owned = [a for a in self.ah_listings if a.is_owner]
            i = int(idx) - 1
            if not (0 <= i < len(owned)):
                return
            a = owned[i]
            self.ah_listings.remove(a)
            self.add_mail(
                sender="Auction House",
                subject=f"Auction cancelled: {self.items[a.item_id].name if a.item_id in self.items else a.item_id}",
                items=[MailItem(a.item_id, a.count)],
            )
            self._fire("AUCTION_OWNED_LIST_UPDATE")

        def _loc_bag_slot(loc: Any) -> Optional[Tuple[int, int]]:
            if loc is None:
                return None
            try:
                b = loc["bagID"]
                s = loc["slotIndex"]
                if b is not None and s is not None:
                    return (int(b), int(s))
            except Exception:
                return None
            return None

        def ah_is_sell_valid(loc: Any) -> bool:
            bs_pair = _loc_bag_slot(loc)
            if bs_pair is None:
                return False
            return bs_pair[1] in self.bags.get(bs_pair[0], {})

        def ah_item_key_from_loc(loc: Any) -> Any:
            bs_pair = _loc_bag_slot(loc)
            if bs_pair is None:
                return None
            bs = self.bags.get(bs_pair[0], {}).get(bs_pair[1])
            if bs is None:
                return None
            return self._lua_table({"itemID": bs.item_id, "itemLevel": 0, "itemSuffix": 0})

        def ah_available_post_count(loc: Any) -> int:
            bs_pair = _loc_bag_slot(loc)
            if bs_pair is None:
                return 0
            bs = self.bags.get(bs_pair[0], {}).get(bs_pair[1])
            return bs.count if bs is not None else 0

        def get_item_guid(loc: Any) -> Optional[str]:
            bs_pair = _loc_bag_slot(loc)
            if bs_pair is None:
                return None
            bs = self.bags.get(bs_pair[0], {}).get(bs_pair[1])
            if bs is None:
                return None
            return f"Item-5827-0-{bs_pair[0]}-{bs_pair[1]}-{bs.item_id}"

        def is_item_locked(loc: Any) -> bool:
            bs_pair = _loc_bag_slot(loc)
            if bs_pair is None:
                return False
            bs = self.bags.get(bs_pair[0], {}).get(bs_pair[1])
            return bool(bs.locked) if bs is not None else False

        def ah_item_key_info(key: Any) -> Any:
            if key is None:
                return None
            iid = key["itemID"]
            if iid is None:
                return None
            idef = self.items.get(int(iid))
            if idef is None or not idef.cached:
                return None
            return self._lua_table({
                "itemName": idef.name,
                "quality": idef.quality,
                "iconFileID": idef.icon,
                "isCommodity": False,
                "isEquipment": False,
            })

        def _key_item_id(key: Any) -> Optional[int]:
            if key is None:
                return None
            try:
                iid = key["itemID"]
                return int(iid) if iid is not None else None
            except Exception:
                return None

        def _search_matches(key: Any) -> List[AuctionListing]:
            iid = _key_item_id(key)
            if iid is None:
                return []
            return [a for a in self.ah_listings if a.item_id == iid]

        def _schedule_lua(fn: Any) -> None:
            if self._sim is not None and self._sim.lua is not None:
                c_timer = self._sim.lua.globals().C_Timer
                if c_timer is not None and c_timer.After is not None:
                    c_timer.After(0, fn)
                    return
            fn()

        def ah_send_browse(q: Any) -> None:
            if not self.ah_open:
                return
            words = ""
            if q is not None:
                try:
                    words = str(q["searchString"] or "").strip().lower()
                except Exception:
                    words = ""
            self._last_browse_query = words

            def _reply() -> None:
                if not self.ah_open:
                    return
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
                self._fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
                self._fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            _schedule_lua(_reply)

        def ah_browse_results() -> Any:
            by_id: Dict[int, Dict[str, Any]] = {}
            q = self._last_browse_query
            for a in self.ah_listings:
                idef = self.items.get(a.item_id)
                if q and idef and q not in idef.name.lower():
                    continue
                each = max(1, int(a.buyout // max(1, a.count))) if a.buyout > 0 else 0
                cur = by_id.get(a.item_id)
                if cur is None:
                    by_id[a.item_id] = {
                        "itemKey": {"itemID": a.item_id, "itemLevel": 0, "itemSuffix": 0},
                        "totalQuantity": a.count,
                        "minPrice": each,
                    }
                else:
                    cur["totalQuantity"] += a.count
                    if each > 0 and (cur["minPrice"] == 0 or each < cur["minPrice"]):
                        cur["minPrice"] = each
            return self._lua_table(list(by_id.values()))

        def ah_send_search(key: Any) -> None:
            iid = _key_item_id(key)
            if iid is None or not self.ah_open:
                return
            kdict = {"itemID": iid, "itemLevel": 0, "itemSuffix": 0}
            if self.ah_search_defer:
                self.pending_ah_searches.append(kdict)
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
                return
            def _reply() -> None:
                if not self.ah_open:
                    return
                ktbl = self._lua_table(kdict)
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
                self._fire("ITEM_SEARCH_RESULTS_UPDATED", ktbl)
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
                self._fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            _schedule_lua(_reply)

        def ah_search_result_info(key: Any, idx: int) -> Any:
            rows = _search_matches(key)
            i = int(idx) - 1
            if not (0 <= i < len(rows)):
                return None
            a = rows[i]
            each_buy = max(1, int(a.buyout // max(1, a.count))) if a.buyout > 0 else 0
            each_bid = max(1, int(a.min_bid // max(1, a.count))) if a.min_bid > 0 else 0
            return self._lua_table({
                "auctionID": a.auction_id,
                "itemKey": {"itemID": a.item_id, "itemLevel": 0, "itemSuffix": 0},
                "itemLink": self.items[a.item_id].link() if a.item_id in self.items else None,
                "quantity": a.count,
                "buyoutAmount": each_buy,
                "minBid": each_bid,
                "timeLeft": a.time_left,
                "containsOwnerItem": a.is_owner,
                "owners": [a.seller],
            })

        def _owned_rows() -> List[Dict[str, Any]]:
            out: List[Dict[str, Any]] = []
            for a in self.ah_listings:
                if a.is_owner:
                    out.append({
                        "auctionID": a.auction_id,
                        "itemKey": {"itemID": a.item_id, "itemLevel": 0, "itemSuffix": 0},
                        "quantity": a.count,
                        "buyoutAmount": a.buyout,
                        "bidAmount": a.bid_amount,
                        "status": 0,
                        "timeLeftSeconds": 28800,
                    })
            return out

        def _bid_rows() -> List[Dict[str, Any]]:
            out: List[Dict[str, Any]] = []
            for a in self.ah_listings:
                if a.bid_amount > 0 and not a.is_owner:
                    out.append({
                        "auctionID": a.auction_id,
                        "itemKey": {"itemID": a.item_id, "itemLevel": 0, "itemSuffix": 0},
                        "quantity": a.count,
                        "bidAmount": a.bid_amount,
                        "buyoutAmount": a.buyout,
                        "timeLeftSeconds": 7200,
                    })
            return out

        def ah_query_owned_modern() -> None:
            if not self.ah_open:
                return
            def _reply() -> None:
                if not self.ah_open:
                    return
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
                self._fire("OWNED_AUCTIONS_UPDATED")
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
                self._fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            _schedule_lua(_reply)

        def ah_query_bids_modern() -> None:
            if not self.ah_open:
                return
            def _reply() -> None:
                if not self.ah_open:
                    return
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
                self._fire("BIDS_UPDATED")
                self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
                self._fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
            _schedule_lua(_reply)

        def mail_header(idx: int) -> Any:
            i = int(idx) - 1
            if not (0 <= i < len(self.inbox)):
                return None
            m = self.inbox[i]
            icon = 134327
            if m.items:
                idef = self.items.get(m.items[0].item_id)
                if idef:
                    icon = idef.icon
            return (
                icon, icon, m.sender, m.subject, m.money, m.cod, m.days_left,
                len(m.items), m.was_read, m.was_returned, False,
                not m.is_gm and not m.is_invoice, m.is_gm,
            )

        def mail_can_delete(idx: int) -> bool:
            i = int(idx) - 1
            if not (0 <= i < len(self.inbox)):
                return False
            m = self.inbox[i]
            # MailFrame.lua:399-403,1049-1053,1114-1127: player mail carrying money,
            # items, or COD is returned rather than deleted until already returned.
            returnable = (
                not m.is_gm
                and not m.is_invoice
                and not m.was_returned
                and bool(m.sender)
                and (m.cod > 0 or m.money > 0 or len(m.items) > 0)
            )
            return not returnable

        def mail_item(idx: int, attach: int) -> Any:
            i, ai = int(idx) - 1, int(attach) - 1
            if not (0 <= i < len(self.inbox)) or not (0 <= ai < len(self.inbox[i].items)):
                return None
            mi = self.inbox[i].items[ai]
            idef = self.items.get(mi.item_id)
            return (
                idef.name if idef else f"Item {mi.item_id}",
                mi.item_id,
                idef.icon if idef else 134400,
                mi.count,
                idef.quality if idef else 1,
                True,
            )

        # Blizzard_MailFrame/MailFrame.lua:1633-1691 waits for one command and handles
        # MAIL_FAILED(itemID). Closing the mailbox cancels that specific completion.
        def mail_command(commit: Callable[[], bool], item_id: Optional[int] = None) -> None:
            if not self.mail_open or self._pending_mail is not None:
                return

            def complete() -> None:
                if self._pending_mail is not complete:
                    return
                self._pending_mail = None
                if not commit():
                    self._fire("MAIL_FAILED", item_id)

            self._pending_mail = complete
            _schedule_lua(complete)

        def mail_take_money(idx: int) -> None:
            if not 1 <= idx <= len(self.inbox):
                return
            letter = self.inbox[idx - 1]
            amount = letter.money

            def take() -> bool:
                if letter not in self.inbox or amount <= 0 or letter.money != amount:
                    return False
                self.money += amount
                letter.money = 0
                self._fire("PLAYER_MONEY")
                self._fire("MAIL_INBOX_UPDATE")
                return True

            mail_command(take)

        def mail_take_item(idx: int, attach: int) -> None:
            if not 1 <= idx <= len(self.inbox):
                return
            letter = self.inbox[idx - 1]
            if not 1 <= attach <= len(letter.items):
                return
            item = letter.items[attach - 1]
            cod = letter.cod

            def take() -> bool:
                if (letter not in self.inbox or attach > len(letter.items)
                        or letter.items[attach - 1] is not item or letter.cod != cod or cod > self.money):
                    return False
                slot = next(self._free_slots(self.bag_sizes), None)
                if slot is None:
                    return False
                # Publish no events until observers can see the entire transfer.
                letter.items.pop(attach - 1)
                letter.cod = 0
                self.money -= cod
                self.add_bag_item(item.item_id, item.count, *slot)
                if cod:
                    self._fire("PLAYER_MONEY")
                self._fire("MAIL_INBOX_UPDATE")
                return True

            mail_command(take, item.item_id)

        def mail_remove(idx: int, returning: bool) -> None:
            if not 1 <= idx <= len(self.inbox) or mail_can_delete(idx) == returning:
                return
            letter = self.inbox[idx - 1]

            def remove() -> bool:
                if letter not in self.inbox:
                    return False
                pos = self.inbox.index(letter)
                if mail_can_delete(pos + 1) == returning:
                    return False
                self.inbox.pop(pos)
                if returning:
                    self.returned_mail.append(letter)
                self._fire("CLOSE_INBOX_ITEM", pos + 1)
                self._fire("MAIL_INBOX_UPDATE")
                return True

            mail_command(remove)

        def mail_amount(copper: int, cod: bool) -> None:
            # SetSendMailMoney was measured callable by addons (WowCompanion_Market/Mail.lua).
            amount = max(0, int(copper))
            if cod:
                self._check_hw("SetSendMailCOD")
                self.send_mail_cod = amount
                if amount:
                    self.send_mail_money = 0
            else:
                self.send_mail_money = amount
                if amount:
                    self.send_mail_cod = 0

        def mail_click(slot: int) -> None:
            if not self.mail_open or self._pending_mail:
                return
            cursor = self.bag_cursor
            if cursor:
                bag, pos = cursor
                stack = self.bags[bag].get(pos)
                if not stack or stack.locked or stack.item_id not in self.items:
                    return
                stack.locked = True
            previous = self._send_slots.pop(slot, None)
            if previous:
                previous[2].locked = False
            self.bag_cursor = previous[:2] if previous else None
            if cursor:
                self._send_slots[slot] = (bag, pos, stack)
            self._fire("MAIL_SEND_INFO_UPDATE")

        def mail_attachment(slot: int) -> Any:
            if slot not in self._send_slots:
                return None
            stack = self._send_slots[slot][2]
            item = self.items[stack.item_id]
            return item.name, item.item_id, item.icon, stack.count, item.quality

        def mail_send(target: str, subject: str, body: str = "") -> None:
            self._check_hw("SendMail")
            money, cod = self.send_mail_money, self.send_mail_cod
            attachments = self._send_slots.copy()
            items = [MailItem(stack.item_id, stack.count) for _, _, stack in attachments.values()]

            def send() -> bool:
                # MailFrame.lua:1322-1353 gates COD on attachments and checks postage.
                cost = self.postage + money
                if (not target or not subject or (cod and not items) or cost > self.money
                        or (money, cod) != (self.send_mail_money, self.send_mail_cod)
                        or self._send_slots != attachments):
                    return False
                for (bag, pos, stack), item in zip(attachments.values(), items):
                    if (self.bags[bag].get(pos) is not stack or not stack.locked
                            or (stack.item_id, stack.count) != (item.item_id, item.count)):
                        return False
                self.money -= cost
                for bag, pos, _ in attachments.values():
                    del self.bags[bag][pos]
                self.sent_mail.append(dict(target=target, subject=subject, body=body or "",
                                           money=money, cod=cod, items=items))
                self.clear_send_mail()
                for bag in sorted({bag for bag, _, _ in attachments.values()}):
                    self._fire("BAG_UPDATE", bag)
                if items:
                    self._fire("BAG_UPDATE_DELAYED")
                self._fire("PLAYER_MONEY")
                self._fire("MAIL_SEND_SUCCESS")
                return True

            mail_command(send)

        def merchant_buy(idx: int, qty: int = 1) -> None:
            self._check_hw("BuyMerchantItem")
            i = int(idx) - 1
            if not (0 <= i < len(self.merchant_items)):
                return
            me = self.merchant_items[i]
            q = max(1, int(qty or 1))
            total = me.price * q
            if total > self.money:
                return
            self.money -= total
            self.add_bag_item(me.item_id, me.quantity * q)
            self._fire("PLAYER_MONEY")

        def quest_list() -> List[QuestEntry]:
            return [self.quests[qid] for qid in sorted(self.quests.keys())]

        def c_quest_info(idx: int) -> Any:
            ql = quest_list()
            i = int(idx) - 1
            if not (0 <= i < len(ql)):
                return None
            q = ql[i]
            return self._lua_table({
                "title": q.title, "questLogIndex": idx, "questID": q.quest_id,
                "level": q.level, "isHeader": False, "isCollapsed": False,
                "isComplete": all(o.fulfilled >= o.required for o in q.objectives) if q.objectives else False,
            })

        def c_quest_objs(qid: int) -> Any:
            q = self.quests.get(int(qid))
            if not q:
                return self._lua_table([])
            return self._lua_table([
                {
                    "text": f"{o.text}: {o.fulfilled}/{o.required}",
                    "type": o.obj_type,
                    "finished": o.fulfilled >= o.required,
                    "numFulfilled": o.fulfilled,
                    "numRequired": o.required,
                }
                for o in q.objectives
            ])

        w_api = {
            "unit_name": lambda u: self.player_name if u == "player" else None,
            "unit_full_name": lambda u: (self.player_name, self.realm) if u == "player" else (None, None),
            "get_realm": lambda: self.realm,
            "unit_guid": lambda u: self.player_guid if u == "player" else None,
            "unit_class": lambda u: self.player_class if u == "player" else (None, None, None),
            "unit_race": lambda u: self.race if u == "player" else (None, None, None),
            "unit_level": lambda u: self.level if u == "player" else 0,
            "unit_faction": lambda u: (self.faction, self.faction) if u in ("player", "npc") else (None, None),
            "unit_exists": lambda u: (u == "player") or (u == "npc" and (self.ah_open or self.merchant_open)),
            "unit_health": lambda u="player", *_: self.health if u == "player" else 0,
            "unit_health_max": lambda u="player", *_: self.health_max if u == "player" else 0,
            "unit_power": lambda u="player", *_: self.power if u == "player" else 0,
            "unit_power_max": lambda u="player", *_: self.power_max if u == "player" else 0,
            "unit_xp": lambda u="player", *_: self.xp,
            "unit_xp_max": lambda u="player", *_: self.xp_max,
            "unit_is_dead": lambda u="player", *_: (self.is_dead or self.is_ghost) if u == "player" else False,
            "unit_is_ghost": lambda u="player", *_: self.is_ghost if u == "player" else False,
            "is_mounted": lambda *_: self.mounted,
            "in_combat": lambda u=None, *_: self.in_combat,
            "get_money": lambda *_: self.money,
            "get_zone": lambda *_: self.zone,
            "get_subzone": lambda *_: self.subzone,
            "get_bind_location": lambda *_: self.bind_location,
            "get_facing": lambda *_: self.facing,
            "unit_position": lambda u="player", *_: (1600.0 + (self.pos_x - 0.5) * 1400.0, -4400.0 + (self.pos_y - 0.65) * 935.0, 0.0, 1) if u == "player" else (None, None, None, None),
            "get_best_map": lambda u="player", *_: self.map_id if u == "player" else None,
            "get_player_map_pos": lambda mid=None, u="player", *_: (self.pos_x, self.pos_y) if (u == "player" and isinstance(mid, (int, float)) and int(mid) == self.map_id) else (None, None),
            "get_map_info": lambda mid=None, *_: self._lua_table({"mapID": int(mid), **self.maps.get(int(mid), {"name": f"Map {mid}", "mapType": 3, "parentMapID": 1414})}) if isinstance(mid, (int, float)) else None,
            "get_map_world_size": lambda mid=None, *_: (self.maps.get(int(mid), {}).get("w", 1400), self.maps.get(int(mid), {}).get("h", 935)) if isinstance(mid, (int, float)) else (0, 0),
            "get_item_info": get_item_info,
            "get_item_info_instant": get_item_info_instant,
            "get_item_count": get_item_count,
            "get_item_icon": lambda item: (self.items[self._parse_item_id(item)].icon if self._parse_item_id(item) in self.items else 134400),
            "get_item_max_stack": lambda iid: (self.items[int(iid)].stack_size if int(iid) in self.items else 20),
            "is_item_cached": lambda iid: bool(int(iid) in self.items and self.items[int(iid)].cached),
            "does_item_exist": lambda iid: int(iid) in self.items,
            "does_item_exist_loc": ah_is_sell_valid,
            "get_item_guid": get_item_guid,
            "is_item_locked": is_item_locked,
            "request_item_data": lambda iid: self.pending_item_loads.append(int(iid)) if int(iid) not in self.pending_item_loads else None,
            "bag_num_slots": lambda b: self.bag_sizes.get(int(b), 0),
            "bag_num_free_slots": lambda b: max(0, self.bag_sizes.get(int(b), 0) - len(self.bags.get(int(b), {}))),
            "bag_total_free_slots": lambda: sum(max(0, self.bag_sizes.get(b, 0) - len(self.bags.get(b, {}))) for b in self.bag_sizes),
            "bag_item_id": lambda b, s: self.bags.get(int(b), {}).get(int(s)).item_id if self.bags.get(int(b), {}).get(int(s)) else None,
            "bag_item_link": lambda b, s: (self.items[self.bags[int(b)][int(s)].item_id].link() if (int(b) in self.bags and int(s) in self.bags[int(b)] and self.bags[int(b)][int(s)].item_id in self.items) else None),
            "bag_item_info": bag_item_info,
            "use_bag_item": use_bag_item,
            "pickup_bag_item": pickup_bag_item,
            "cursor_info": cursor_info,
            "clear_cursor": lambda: setattr(self, "bag_cursor", None),
            "get_equipped_id": lambda u, slot: self.equipped.get(int(slot)) if u == "player" else None,
            "get_equipped_link": lambda u, slot: self.items[self.equipped[int(slot)]].link() if (u == "player" and int(slot) in self.equipped and self.equipped[int(slot)] in self.items) else None,
            "get_equipped_icon": lambda u, slot: self.items[self.equipped[int(slot)]].icon if (u == "player" and int(slot) in self.equipped and self.equipped[int(slot)] in self.items) else None,
            "get_equipped_quality": lambda u, slot: self.items[self.equipped[int(slot)]].quality if (u == "player" and int(slot) in self.equipped and self.equipped[int(slot)] in self.items) else None,
            "is_player_spell": lambda sid, *_: isinstance(sid, (int, float)) and int(sid) in self.spells,
            "get_spell_info": lambda sid, *_: (self.spells[int(sid)][0], "", self.spells[int(sid)][1], 0, 0, 0, int(sid)) if (isinstance(sid, (int, float)) and int(sid) in self.spells) else None,
            "c_get_spell_info": lambda sid, *_: self._lua_table({"name": self.spells[int(sid)][0], "iconID": self.spells[int(sid)][1], "spellID": int(sid), "castTime": 0}) if (isinstance(sid, (int, float)) and int(sid) in self.spells) else None,
            "num_skills": lambda: len(self.skills),
            "skill_info": lambda idx: (self.skills[int(idx)-1][0], False, False, self.skills[int(idx)-1][1], 0, 0, self.skills[int(idx)-1][2]) if 1 <= int(idx) <= len(self.skills) else None,
            "num_factions": lambda: len(self.factions),
            "faction_info": lambda idx: (self.factions[int(idx)-1][0], "", self.factions[int(idx)-1][1], 0, 42000, self.factions[int(idx)-1][2]) if 1 <= int(idx) <= len(self.factions) else None,
            "num_currencies": lambda: len(self.currencies),
            "currency_info": lambda idx: self._lua_table(self.currencies[int(idx)-1]) if 1 <= int(idx) <= len(self.currencies) else None,
            "num_quests": lambda: (len(self.quests), len(self.quests)),
            "quest_title": lambda idx: (quest_list()[int(idx)-1].title, quest_list()[int(idx)-1].level, None, False, False, None, None, quest_list()[int(idx)-1].quest_id) if 1 <= int(idx) <= len(self.quests) else None,
            "num_quest_objs": lambda idx: len(quest_list()[int(idx)-1].objectives) if 1 <= int(idx) <= len(self.quests) else 0,
            "quest_obj": lambda qi, oi: (f"{quest_list()[int(qi)-1].objectives[int(oi)-1].text}: {quest_list()[int(qi)-1].objectives[int(oi)-1].fulfilled}/{quest_list()[int(qi)-1].objectives[int(oi)-1].required}", quest_list()[int(qi)-1].objectives[int(oi)-1].obj_type, quest_list()[int(qi)-1].objectives[int(oi)-1].fulfilled >= quest_list()[int(qi)-1].objectives[int(oi)-1].required) if (1 <= int(qi) <= len(self.quests) and 1 <= int(oi) <= len(quest_list()[int(qi)-1].objectives)) else None,
            "c_quest_info": c_quest_info,
            "c_quest_objs": c_quest_objs,
            "is_quest_completed": lambda qid, *_: isinstance(qid, (int, float)) and int(qid) in self.completed_quests,
            "is_on_quest": lambda qid, *_: isinstance(qid, (int, float)) and int(qid) in self.quests,
            "quest_title_by_id": lambda qid, *_: self.quests[int(qid)].title if (isinstance(qid, (int, float)) and int(qid) in self.quests) else None,
            "completed_quest_ids": lambda: self._lua_table(sorted(self.completed_quests)),
            "ah_can_query": lambda: (self.ah_open, self.ah_open),
            "ah_query": lambda name=None, page=0, get_all=False: self._fire("AUCTION_ITEM_LIST_UPDATE") if self.ah_open else None,
            "ah_num_items": lambda lt="list": (len(ah_list(lt)), len(ah_list(lt))),
            "ah_item_info": ah_item_info,
            "ah_item_link": lambda lt, idx: (self.items[ah_list(lt)[int(idx)-1].item_id].link() if (1 <= int(idx) <= len(ah_list(lt)) and ah_list(lt)[int(idx)-1].item_id in self.items) else None),
            "ah_item_time_left": lambda lt, idx: ah_list(lt)[int(idx)-1].time_left if 1 <= int(idx) <= len(ah_list(lt)) else 3,
            "ah_place_bid": ah_place_bid,
            "ah_click_sell_slot": ah_click_sell_slot,
            "ah_sell_slot_info": ah_sell_slot_info,
            "ah_start_auction": ah_start_auction,
            "ah_cancel_auction": ah_cancel_auction,
            "ah_query_owner": lambda: self._fire("AUCTION_OWNED_LIST_UPDATE") if self.ah_open else None,
            "ah_num_replicate": lambda: len(self.ah_listings),
            "ah_replicate_info": lambda idx: ah_item_info("list", int(idx) + 1),
            "ah_replicate_link": lambda idx: (self.items[self.ah_listings[int(idx)].item_id].link() if (0 <= int(idx) < len(self.ah_listings) and self.ah_listings[int(idx)].item_id in self.items) else None),
            "ah_replicate_time_left": lambda idx: self.ah_listings[int(idx)].time_left if 0 <= int(idx) < len(self.ah_listings) else 3,
            "ah_replicate": lambda: self._fire("REPLICATE_ITEM_LIST_UPDATE") if self.ah_open else None,
            "ah_is_sell_valid": ah_is_sell_valid,
            "ah_item_key_from_loc": ah_item_key_from_loc,
            "ah_available_post_count": ah_available_post_count,
            "ah_item_key_info": ah_item_key_info,
            "ah_send_browse": ah_send_browse,
            "ah_browse_results": ah_browse_results,
            "ah_send_search": ah_send_search,
            "ah_num_search_results": lambda key: len(_search_matches(key)),
            "ah_search_results_qty": lambda key: sum(a.count for a in _search_matches(key)),
            "ah_search_result_info": ah_search_result_info,
            "ah_owned_auctions": lambda: self._lua_table(_owned_rows()),
            "ah_num_owned": lambda: len(_owned_rows()),
            "ah_owned_info": lambda idx: self._lua_table(_owned_rows()[int(idx) - 1]) if 1 <= int(idx) <= len(_owned_rows()) else None,
            "ah_query_owned_modern": ah_query_owned_modern,
            "ah_bids": lambda: self._lua_table(_bid_rows()),
            "ah_num_bids": lambda: len(_bid_rows()),
            "ah_bid_info": lambda idx: self._lua_table(_bid_rows()[int(idx) - 1]) if 1 <= int(idx) <= len(_bid_rows()) else None,
            "ah_query_bids_modern": ah_query_bids_modern,
            "mail_num_items": lambda: (len(self.inbox), len(self.inbox)),
            "mail_header": mail_header,
            "mail_can_delete": mail_can_delete,
            "mail_item": mail_item,
            "mail_item_link": lambda idx, attach: (self.items[self.inbox[int(idx)-1].items[int(attach)-1].item_id].link() if (1 <= int(idx) <= len(self.inbox) and 1 <= int(attach) <= len(self.inbox[int(idx)-1].items) and self.inbox[int(idx)-1].items[int(attach)-1].item_id in self.items) else None),
            "mail_text": lambda idx: (self.inbox[int(idx)-1].body, None, None, False, False) if 1 <= int(idx) <= len(self.inbox) else None,
            "mail_take_item": mail_take_item,
            "mail_take_money": mail_take_money,
            "mail_delete": lambda idx: mail_remove(idx, returning=False),
            "mail_return": lambda idx: mail_remove(idx, returning=True),
            "mail_click": mail_click,
            "mail_has_attachment": self._send_slots.__contains__,
            "mail_attachment": mail_attachment,
            "mail_attachment_link": lambda slot: self.items[self._send_slots[slot][2].item_id].link() if slot in self._send_slots else None,
            "mail_price": lambda: self.postage,
            "mail_send": mail_send,
            "mail_has_new": lambda: self.has_new_mail,
            "mail_check": lambda: self._fire("MAIL_INBOX_UPDATE") if self.mail_open else None,
            "mail_clear_send": self.clear_send_mail,
            "mail_set_send_money": lambda c: mail_amount(c, cod=False),
            "mail_get_send_money": lambda: self.send_mail_money,
            "mail_set_send_cod": lambda c: mail_amount(c, cod=True),
            "mail_get_send_cod": lambda: self.send_mail_cod,
            "mail_command_pending": lambda: self._pending_mail is not None,
            "merchant_num_items": lambda: len(self.merchant_items),
            "merchant_item_info": lambda idx: (
                self.items[self.merchant_items[int(idx)-1].item_id].name if self.merchant_items[int(idx)-1].item_id in self.items else f"Item {self.merchant_items[int(idx)-1].item_id}",
                self.items[self.merchant_items[int(idx)-1].item_id].icon if self.merchant_items[int(idx)-1].item_id in self.items else 134400,
                self.merchant_items[int(idx)-1].price,
                self.merchant_items[int(idx)-1].quantity,
                self.merchant_items[int(idx)-1].num_available,
                True, True, False,
            ) if 1 <= int(idx) <= len(self.merchant_items) else None,
            "merchant_item_link": lambda idx: (self.items[self.merchant_items[int(idx)-1].item_id].link() if (1 <= int(idx) <= len(self.merchant_items) and self.merchant_items[int(idx)-1].item_id in self.items) else None),
            "merchant_buy": merchant_buy,
            "merchant_can_repair": lambda: self.merchant_can_repair,
            "merchant_repair_cost": lambda: (self.merchant_repair_cost, self.merchant_repair_cost > 0),
            "merchant_repair_all": lambda use_guild=False: self._repair_all(),
        }
        self._w_api_ref = w_api
        setup = sim.lua.eval(f"function(...) {_WORLD_BRIDGE_LUA} end")
        setup(sim.lua.table_from(w_api))

    def _repair_all(self) -> None:
        if self.merchant_repair_cost > 0 and self.merchant_repair_cost <= self.money:
            self.money -= self.merchant_repair_cost
            self.merchant_repair_cost = 0
            self._fire("PLAYER_MONEY")
            self._fire("UPDATE_INVENTORY_DURABILITY")

    # ---- High-level stateful mutators (fire real WoW events!) ----
    def register_item(self, idef: ItemDef) -> None:
        self.items[idef.item_id] = idef

    def deliver_item_info(self, item_id: Optional[int] = None) -> List[int]:
        """Deliver async GET_ITEM_INFO_RECEIVED for one item or all queued uncached items."""
        targets = [int(item_id)] if item_id is not None else list(self.pending_item_loads)
        delivered: List[int] = []
        for iid in targets:
            if iid in self.pending_item_loads:
                self.pending_item_loads.remove(iid)
            if iid in self.items:
                self.items[iid].cached = True
                delivered.append(iid)
                self._fire("GET_ITEM_INFO_RECEIVED", iid, True)
            else:
                self._fire("GET_ITEM_INFO_RECEIVED", iid, False)
        return delivered

    def move_to(
        self,
        map_id: int,
        x: float,
        y: float,
        facing: Optional[float] = None,
        zone: Optional[str] = None,
        subzone: Optional[str] = None,
    ) -> None:
        old_map, old_zone, old_sub = self.map_id, self.zone, self.subzone
        self.map_id = int(map_id)
        self.pos_x = float(x)
        self.pos_y = float(y)
        if facing is not None:
            self.facing = float(facing)
        if zone is not None:
            self.zone = zone
        elif self.map_id in self.maps:
            self.zone = self.maps[self.map_id]["name"]
        if subzone is not None:
            self.subzone = subzone
        if self.map_id != old_map or self.zone != old_zone:
            self._fire("ZONE_CHANGED_NEW_AREA")
        elif self.subzone != old_sub:
            self._fire("ZONE_CHANGED")

    def set_money(self, copper: int) -> None:
        self.money = max(0, int(copper))
        self._fire("PLAYER_MONEY")

    def _free_slots(self, bags: Iterable[int]) -> Iterator[Tuple[int, int]]:
        for bag in bags:
            for slot in range(1, self.bag_sizes[bag] + 1):
                if slot not in self.bags[bag]:
                    yield bag, slot

    def add_bag_item(self, item_id: int, count: int = 1, bag: int = 0, slot: Optional[int] = None) -> Tuple[int, int]:
        bag = int(bag)
        slots = self.bags.setdefault(bag, {})
        if slot is None:
            free = next(self._free_slots([bag]), None)
            if free is None:
                raise RuntimeError(f"Bag {bag} is full ({self.bag_sizes[bag]} slots)")
            _, slot = free
        slots[int(slot)] = BagSlot(int(item_id), int(count))
        self._fire("BAG_UPDATE", bag)
        self._fire("BAG_UPDATE_DELAYED")
        return (bag, int(slot))

    def remove_bag_item(self, bag: int, slot: int, count: Optional[int] = None) -> None:
        bag, slot = int(bag), int(slot)
        bs = self.bags.get(bag, {}).get(slot)
        if bs is None:
            return
        if count is None or count >= bs.count:
            del self.bags[bag][slot]
        else:
            bs.count -= int(count)
        self._fire("BAG_UPDATE", bag)
        self._fire("BAG_UPDATE_DELAYED")

    def equip_item(self, slot_id: int, item_id: Optional[int]) -> None:
        slot_id = int(slot_id)
        if item_id is None:
            self.equipped.pop(slot_id, None)
            self._fire("PLAYER_EQUIPMENT_CHANGED", slot_id, False)
        else:
            self.equipped[slot_id] = int(item_id)
            self._fire("PLAYER_EQUIPMENT_CHANGED", slot_id, True)

    def deliver_ah_searches(self, item_id: Optional[int] = None) -> List[int]:
        """Deliver deferred C_AuctionHouse item search responses to Lua."""
        delivered: List[int] = []
        keep: List[Dict[str, Any]] = []
        for kdict in list(self.pending_ah_searches):
            iid = int(kdict["itemID"])
            if item_id is not None and iid != int(item_id):
                keep.append(kdict)
                continue
            delivered.append(iid)
            ktbl = self._lua_table(kdict)
            self._fire("ITEM_SEARCH_RESULTS_UPDATED", ktbl)
            self._fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
            self._fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        self.pending_ah_searches = keep
        return delivered

    def close_mailbox(self) -> None:
        self.mail_open = False
        self._pending_mail = None
        self.clear_send_mail()

    def clear_send_mail(self) -> None:
        for _, _, stack in self._send_slots.values():
            stack.locked = False
        self._send_slots.clear()
        self.send_mail_money = self.send_mail_cod = 0

    def clear_inbox(self) -> None:
        self.inbox.clear()
        self.has_new_mail = False
        if self.mail_open:
            self._fire("MAIL_INBOX_UPDATE")

    def add_mail(self, sender: str, subject: str, money: int = 0, items: Optional[List[MailItem]] = None, body: str = "") -> MailEntry:
        self.mail_next_id += 1
        entry = MailEntry(
            mail_id=self.mail_next_id,
            sender=sender,
            subject=subject,
            money=int(money),
            body=body,
            items=list(items or []),
        )
        self.inbox.insert(0, entry)
        self.has_new_mail = True
        self._fire("UPDATE_PENDING_MAIL")
        if self.mail_open:
            self._fire("MAIL_INBOX_UPDATE")
        return entry
