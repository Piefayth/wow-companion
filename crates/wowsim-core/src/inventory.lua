AUCTION_DURATION_ONE,AUCTION_DURATION_TWO,AUCTION_DURATION_THREE="12 Hours","24 Hours","48 Hours"
local populated=false
NORMAL_FONT_COLOR = CreateColor(1, 0.82, 0, 1)
HIGHLIGHT_FONT_COLOR = CreateColor(1, 1, 1, 1)
GRAY_FONT_COLOR = CreateColor(0.5, 0.5, 0.5, 1)
RED_FONT_COLOR = CreateColor(1, 0.1, 0.1, 1)
GREEN_FONT_COLOR = CreateColor(0.1, 1, 0.1, 1)
ITEM_QUALITY_COLORS = {
	[0] = { r = 0.62, g = 0.62, b = 0.62, hex = "|cff9d9d9d", color = CreateColor(0.62, 0.62, 0.62, 1) },
	[1] = { r = 1.00, g = 1.00, b = 1.00, hex = "|cffffffff", color = CreateColor(1, 1, 1, 1) },
	[2] = { r = 0.12, g = 1.00, b = 0.00, hex = "|cff1eff00", color = CreateColor(0.12, 1, 0, 1) },
	[3] = { r = 0.00, g = 0.44, b = 0.87, hex = "|cff0070dd", color = CreateColor(0, 0.44, 0.87, 1) },
	[4] = { r = 0.64, g = 0.21, b = 0.93, hex = "|cffa335ee", color = CreateColor(0.64, 0.21, 0.93, 1) },
	[5] = { r = 1.00, g = 0.50, b = 0.00, hex = "|cffff8000", color = CreateColor(1, 0.5, 0, 1) },
}
local items, cached = {}, {}
for _, item in ipairs(...) do items[item.id], cached[item.id] = item, item end
function CacheItem(id, data)
	if data then items[id]=data end
	cached[id]=assert(items[id])
end
function EvictItem(id)
	cached[id] = nil
end
local function itemID(item)
	return tonumber(item) or (type(item) == "string" and tonumber(item:match("item:(%d+)")))
end
local FIXTURE_SPELLS={
	[8921] = {name="Moonfire", icon=136096, desc="Burns the enemy for Arcane damage and causes additional Arcane damage over 12 sec."},
	[2108] = {name="Leatherworking", icon=136247, desc="Craft leather armor and kits from hides and scales."},
	[10621] = {name="Wolfshead Helm", icon=133072, desc="Creates a Wolfshead Helm."},
	[2018] = {name="Blacksmithing", icon=136241, desc="Forge metal weapons and armor."},
	[5185] = {name="Healing Touch", icon=136041, desc="Heals a friendly target for a large amount."},
	[1126] = {name="Mark of the Wild", icon=136078, desc="Increases armor, all attributes, and all resistances for 30 min."},
}
function IsSpellKnown(id) return FIXTURE_SPELLS[id] ~= nil end
function IsPlayerSpell(id) return FIXTURE_SPELLS[id] ~= nil end
local SPELL_SCHOOLS = {
	{ 1, "Physical" }, { 2, "Holy" }, { 4, "Fire" }, { 8, "Nature" },
	{ 16, "Frost" }, { 32, "Shadow" }, { 64, "Arcane" },
}
C_Spell = {
    GetSpellInfo=function(id) local s=FIXTURE_SPELLS[id] if s then return {name=s.name, iconID=s.icon, spellID=id} end end,
	GetSpellName = function(id) local s = FIXTURE_SPELLS[id] return s and s.name or ("Spell " .. tostring(id)) end,
	GetSpellTexture = function(id) local s = FIXTURE_SPELLS[id] return s and s.icon or 136096 end,
	GetSpellDescription = function(id) local s = FIXTURE_SPELLS[id] return s and s.desc or "" end,
	GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
	GetSpellCooldownDuration = function() return nil end,
	GetSpellLink = function(id)
		local s = FIXTURE_SPELLS[tonumber(id) or 0]
		if s then return format("|cff71d5ff|Hspell:%d:0|h[%s]|h|r", tonumber(id), s.name) end
	end,
	GetSchoolString = function(mask)
		mask = tonumber(mask) or 0
		local parts = {}
		for _, pair in ipairs(SPELL_SCHOOLS) do
			if bit.band(mask, pair[1]) ~= 0 then parts[#parts + 1] = pair[2] end
		end
		return table.concat(parts, ", ")
	end,
	GetSpellPowerCost = function() return {} end,
	GetOverrideSpell = function(id) return tonumber(id) or 0 end,
	IsSpellHarmful = function() return false end,
	IsSpellHelpful = function() return false end,
	IsSpellInRange = function() return nil end,
	IsSpellPassive = function() return false end,
	IsSpellUsable = function(id) return FIXTURE_SPELLS[tonumber(id) or 0] ~= nil, false end,
	PickupSpell = function() end,
	IsSpellDataCached = function() return true end,
	RequestLoadSpellData = function() end,
}
C_SpellBook.IsSpellKnown = function(id) return FIXTURE_SPELLS[tonumber(id) or 0] ~= nil end
C_SpellBook.FindBaseSpellByID = function(id) return FIXTURE_SPELLS[tonumber(id) or 0] and tonumber(id) or nil end
C_SpellBook.GetSpellBookItemInfo = function() return nil end
C_SpellBook.GetSpellBookSkillLineInfo = function() return nil end
function GetSpellInfo(id)
	local s = FIXTURE_SPELLS[id]
	if not s then return nil end
	return s.name, "", s.icon, 0, 0, 0, id
end

-- Bags / Inventory / Mail / Auction House fixtures
local FIXTURE_BAGS, capacity = {[0]={}}, {[0]=16}
function SetBag(b, size, slots)
    capacity[b], FIXTURE_BAGS[b] = size, slots
end
local cursorItem = nil
function CursorSlot()
    if cursorItem then return cursorItem.bag, cursorItem.slot end
end
local lockedSlots = {}
local function slotKey(bag, slot) return tostring(bag) .. ":" .. tostring(slot) end
local function itemLinkOf(id)
	local it = items[tonumber(id) or 0]
	if not it then return nil end
	local q = ITEM_QUALITY_COLORS[it.quality or 1] or ITEM_QUALITY_COLORS[1]
	return q.hex .. "|Hitem:" .. tonumber(id) .. "|h[" .. it.name .. "]|h|r"
end
local ITEM_CLASSES = {
	[0] = "Consumable", [1] = "Container", [2] = "Weapon", [3] = "Gem", [4] = "Armor",
	[5] = "Reagent", [6] = "Projectile", [7] = "Trade Goods", [8] = "Item Enhancement",
	[9] = "Recipe", [10] = "Money", [11] = "Quiver", [12] = "Quest", [13] = "Key",
	[14] = "Permanent", [15] = "Miscellaneous", [16] = "Glyph", [17] = "Battle Pets",
}
local ITEM_SUBCLASSES = {
	[0] = { [0] = "Explosives", [1] = "Potions", [2] = "Elixirs", [3] = "Flasks", [4] = "Scrolls", [5] = "Food & Drink", [7] = "Bandages", [8] = "Other" },
	[1] = { [0] = "Bag", [1] = "Soul Bag", [2] = "Herb Bag", [3] = "Enchanting Bag", [4] = "Engineering Bag" },
	[2] = { [0] = "One-Handed Axes", [1] = "Two-Handed Axes", [2] = "Bows", [3] = "Guns", [4] = "One-Handed Maces", [5] = "Two-Handed Maces", [6] = "Polearms", [7] = "One-Handed Swords", [8] = "Two-Handed Swords", [10] = "Staves", [13] = "Fist Weapons", [14] = "Miscellaneous", [15] = "Daggers", [16] = "Thrown", [18] = "Crossbows", [19] = "Wands", [20] = "Fishing Pole" },
	[4] = { [0] = "Miscellaneous", [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate", [6] = "Shields", [7] = "Librams", [8] = "Idols", [9] = "Totems" },
	[5] = { [0] = "Reagent" },
	[6] = { [2] = "Arrow", [3] = "Bullet" },
	[7] = { [1] = "Parts", [5] = "Cloth", [6] = "Leather", [7] = "Metal & Stone", [8] = "Cooking", [9] = "Herb", [10] = "Elemental", [11] = "Other", [12] = "Enchanting" },
	[9] = { [0] = "Book", [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing" },
	[11] = { [2] = "Quiver", [3] = "Ammo Pouch" },
	[12] = { [0] = "Quest" },
	[13] = { [0] = "Key", [1] = "Lockpick" },
	[15] = { [0] = "Junk", [1] = "Reagent", [2] = "Pet", [3] = "Holiday", [4] = "Other", [5] = "Mount" },
}
local INV_SLOTS = {
	[1] = "HEADSLOT", [2] = "NECKSLOT", [3] = "SHOULDERSLOT", [4] = "SHIRTSLOT",
	[5] = "CHESTSLOT", [6] = "WAISTSLOT", [7] = "LEGSSLOT", [8] = "FEETSLOT",
	[9] = "WRISTSLOT", [10] = "HANDSSLOT", [11] = "FINGER0SLOT", [12] = "FINGER1SLOT",
	[13] = "TRINKET0SLOT", [14] = "TRINKET1SLOT", [15] = "BACKSLOT", [16] = "MAINHANDSLOT",
	[17] = "SECONDARYHANDSLOT", [18] = "RANGEDSLOT", [19] = "TABARDSLOT",
}
local equipped={[16]={id=11815,link="|cff0070dd|Hitem:11815|h[Hand of Justice]|h|r",icon=133443}}
function EquipItem(slot,id)
    equipped[slot]=id and {id=id,link=itemLinkOf(id),icon=items[id].icon}
    FIRE("PLAYER_EQUIPMENT_CHANGED",slot,id~=nil)
end
function GetInventoryItemID(_,slot) local item=equipped[slot] return item and item.id end
function GetInventoryItemLink(_,slot) local item=equipped[slot] return item and item.link end
function GetInventoryItemTexture(_,slot) local item=equipped[slot] return item and item.icon end
function GetInventoryItemDurability(_,slot) if equipped[slot] then return 100,100 end end
C_PaperDollInfo = {
	GetInventorySlotInfoForInvSlot = function(slot)
		local name = INV_SLOTS[tonumber(slot) or 0]
		if name then return tonumber(slot), 134400, false, name end
	end,
}
C_PlayerInfo = { CanUseItem = function() return true end }
C_NewItems = { RemoveNewItem = function() end }
function DressUpItemLink() return false end

C_Item = {
	IsItemDataCachedByID = function(id) return cached[itemID(id)] ~= nil end,
	RequestLoadItemDataByID = function() end,
	GetItemNameByID = function(id) local it = cached[itemID(id)] return it and it.name end,
	GetItemMaxStackSizeByID = function(id) local it = items[id] return it and it.stack end,
	GetItemIconByID = function(id) local it = items[id] return it and it.icon or 134400 end,
	GetItemQualityByID = function(id) local it = items[id] return it and it.quality or 1 end,
	GetItemQualityColor = function(q)
		local c = ITEM_QUALITY_COLORS[q or 1] or ITEM_QUALITY_COLORS[1]
		return c.r, c.g, c.b, c.hex
	end,
	GetItemClassInfo = function(c) return ITEM_CLASSES[tonumber(c) or -1] or "" end,
	GetItemSubClassInfo = function(c, s)
		local t = ITEM_SUBCLASSES[tonumber(c) or -1]
		return t and t[tonumber(s) or -1] or "", false
	end,
	GetItemInventoryTypeByID = function(id)
		local it = items[itemID(id)]
		return it and it.invType or 0
	end,
	GetItemLink = function(loc)
		if not loc then return nil end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		return e and itemLinkOf(e.id) or nil
	end,
	GetItemStats = function() return {} end,
	GetItemCooldown = function() return 0, 0, true end,
	GetItemFamily = function() return 0 end,
	GetItemIDByGUID = function(guid)
		if type(guid) == "string" then
			return tonumber(guid:match("(%d+)$"))
		end
	end,
	GetItemSpell = function() return nil, nil end,
	IsConsumableItem = function(id)
		local it = items[tonumber(id) or 0]
		return it ~= nil and it.classID == 0
	end,
	IsDressableItemByID = function(id)
		local it = items[tonumber(id) or 0]
		return it ~= nil and (it.classID == 2 or it.classID == 4)
	end,
	IsEquippableItem = function(id)
		local it = items[tonumber(id) or 0]
		return it ~= nil and (it.classID == 2 or it.classID == 4)
	end,
	IsItemInRange = function() return nil end,
	IsUsableItem = function(id) return items[tonumber(id) or 0] ~= nil, false end,
	GetDetailedItemLevelInfo = function(id) local it = items[id] return it and it.ilvl or 50 end,
	GetItemInfo = function(id)
		local nid = itemID(id)
		local it = cached[nid]
		if not it then return end
		local link = it.link or itemLinkOf(nid)
		return it.name, link, it.quality, it.ilvl, it.req, it.cls, it.sub, it.stack, it.equipLoc or "", it.icon, it.vendor
	end,
	GetItemInfoInstant = function(id)
		local it = items[tonumber(id) or 0]
		if not it then return id, "Trade Goods", "Other", "", 134400, 7, 0 end
		return tonumber(id), it.cls, it.sub, it.equipLoc or "", it.icon, it.classID, it.subclassID
	end,
	GetItemCount = function(id, bank)
		local total = 0
		for _, bag in pairs(FIXTURE_BAGS) do
			for _, slot in pairs(bag) do
				if slot.id == id then total = total + slot.count end
			end
		end
		if bank and id == 8170 then total = total + 40 end
		return total
	end,
	DoesItemExist = function(loc)
		if not loc then return false end
		local b = FIXTURE_BAGS[loc.bagID]
		return b ~= nil and b[loc.slotIndex] ~= nil
	end,
	DoesItemExistByID = function(id)
		return items[tonumber(id) or 0] ~= nil
	end,
	GetItemGUID = function(loc)
		if not loc then return nil end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		if not e then return nil end
		return ("Item-5827-0-%d-%d-%d"):format(loc.bagID, loc.slotIndex, e.id)
	end,
	LockItem = function(loc)
		if loc and loc.bagID ~= nil and loc.slotIndex ~= nil then
			lockedSlots[slotKey(loc.bagID, loc.slotIndex)] = true
		end
	end,
	UnlockItem = function(loc)
		if loc and loc.bagID ~= nil and loc.slotIndex ~= nil then
			lockedSlots[slotKey(loc.bagID, loc.slotIndex)] = nil
		end
	end,
	PickupItem = function(id)
		local nid = itemID(id)
		if nid then cursorItem = { kind = "item", id = nid, link = itemLinkOf(nid) } end
	end,
	DropItemOnUnit = function() cursorItem = nil end,
	IsLocked = function(loc)
		if loc and loc.bagID ~= nil and loc.slotIndex ~= nil then
			return lockedSlots[slotKey(loc.bagID, loc.slotIndex)] == true
		end
		return false
	end,
	IsBound = function() return false end,
}
ItemLocation = {
	CreateFromBagAndSlot = function(_, bag, slot) return { bagID = bag, slotIndex = slot, IsBagAndSlot=function() return true end, GetBagAndSlot=function() return bag,slot end, IsValid=function() return C_Container.GetContainerItemID(bag,slot)~=nil end } end,
}
do
	local waiters = {}
	local wf = CreateFrame("Frame")
	wf:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	wf:SetScript("OnEvent", function(_, _, itemID, ok)
		local list = waiters[itemID]
		if not list then return end
		waiters[itemID] = nil
		if ok then
			for _, fn in ipairs(list) do fn() end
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

C_Container = {
    CalculateTotalNumberOfFreeBagSlots = function()
        local free = 0
        for b in pairs(capacity) do free = free + C_Container.GetContainerNumFreeSlots(b) end
        return free
    end,
    GetContainerNumSlots = function(b) return capacity[b] or 0 end,
    GetContainerNumFreeSlots = function(b)
        local free = capacity[b] or 0
        for _ in pairs(FIXTURE_BAGS[b] or {}) do free = free - 1 end
        return free
    end,
	GetContainerItemID = function(b, s) local bag = FIXTURE_BAGS[b] return bag and bag[s] and bag[s].id or nil end,
	GetContainerItemLink = function(b, s)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		return e and itemLinkOf(e.id) or nil
	end,
	GetContainerItemCooldown = function() return 0, 0, 1 end,
	GetContainerItemInfo = function(b, s)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		if not e then return nil end
		local it = items[e.id] or {}
		return {
			itemID = e.id, stackCount = e.count, iconFileID = it.icon or 134400,
			quality = it.quality or 1, isLocked = lockedSlots[slotKey(b, s)] == true,
			isBound = false, hasLoot = false,
			hyperlink = itemLinkOf(e.id) or ("|cffffffff|Hitem:" .. e.id .. "|h[" .. (it.name or "Item") .. "]|h|r"),
		}
	end,
	ContainerIDToInventoryID = function(b)
		b = tonumber(b) or 0
		if b >= 1 then return 30 + b end
	end,
	PickupContainerItem = function(b, s)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		if cursorItem then
			cursorItem = nil
		elseif e then
			cursorItem = { kind = "item", id = e.id, link = itemLinkOf(e.id), bag = b, slot = s, count = e.count }
		end
	end,
	SplitContainerItem = function(b, s, qty)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		if e and qty and qty > 0 and qty <= e.count then
			cursorItem = { kind = "item", id = e.id, link = itemLinkOf(e.id), bag = b, slot = s, count = qty }
		end
	end,
	SetItemSearch = function() end,
	GetItemCooldown = function() return 0, 0, 1 end,
	GetBagName = function(b) return b == 0 and "Backpack" or nil end,
	GetContainerItemEquipmentSetInfo = function() return false end,
	GetContainerItemQuestInfo = function() return { isQuestItem = false, questID = nil, isActive = false } end,
}
function ContainerFrame_GetContainerNumSlots(b)
	local n = C_Container.GetContainerNumSlots(b)
	return n, n
end
function ClearCursor() cursorItem = nil end
function PutItemInBackpack() cursorItem = nil return true end
function PutItemInBag() cursorItem = nil return true end
function PickupBagFromSlot() end
function PutKeyInKeyRing() cursorItem = nil return true end
function DeleteCursorItem() cursorItem = nil end
function InRepairMode() return false end
function GetCursorInfo()
	if cursorItem then return cursorItem.kind, cursorItem.id, cursorItem.link end
end

-- Auction House & Mailbox live fixtures (Counter Sell/Buy/Posts/Bids/Inbox/Send!)
_UI_POSTED = {}
_UI_BOUGHT = {}
local function isCommodity(id)
	local it = id and items[id]
	return it ~= nil and (it.stack or 1) > 1
end
local function fixturePrice(id, idx)
	local baseMap = { [8170] = 1435, [14047] = 1190, [13468] = 885000, [13452] = 48000, [13444] = 24500, [10620] = 4200, [12363] = 485000, [15417] = 85000 }
	local base = baseMap[id] or 1500
	local mult = ({ 1.0, 1.06, 1.14 })[idx] or 1.2
	local qtys = { 20, 10, 20 }
	return math.floor(base * mult), qtys[idx] or 5
end
local function post(loc, duration, quantity, prices)
	local bag = FIXTURE_BAGS[loc.bagID]
	local item = bag and bag[loc.slotIndex]
	local index = #_UI_POSTED + 1
	prices.itemID, prices.dur, prices.qty = item and item.id, duration, quantity
	_UI_POSTED[index] = prices
	C_Timer.After(0, function() FIRE("AUCTION_HOUSE_AUCTION_CREATED", 7000 + index) end)
	return false -- needsConfirmation
end
C_AuctionHouse = {
	IsThrottledMessageSystemReady = function() return true end,
	IsSellItemValid = function() return true end,
	SupportsCopperValues = function() return true end,
	GetItemCommodityStatus = function(loc)
		local b = loc and FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		if not e then return Enum.ItemCommodityStatus.Unknown end
		return isCommodity(e.id) and Enum.ItemCommodityStatus.Commodity or Enum.ItemCommodityStatus.Item
	end,
	MakeItemKey = function(id, ilvl, suf) return { itemID = id, itemLevel = ilvl or 0, itemSuffix = suf or 0 } end,
	GetItemKeyFromItem = function(loc)
		if not loc then return nil end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		if not e then return nil end
		return { itemID = e.id, itemLevel = 0, itemSuffix = 0 }
	end,
	GetAvailablePostCount = function(loc)
		if not loc then return 0 end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		return e and e.count or 0
	end,
	GetItemKeyInfo = function(key)
		local it = key and items[key.itemID]
		if not it then return nil end
		return { itemName = it.name, quality = it.quality, iconFileID = it.icon, isCommodity = isCommodity(key.itemID), isEquipment = false }
	end,
	GetPostItemDeposit = function() return 350 end,
	CalculateItemDeposit = function() return 350 end,
	CalculateCommodityDeposit = function() return 350 end,
	PostItem = function(loc, dur, qty, bid, buyout)
		return post(loc, dur, qty, { bid = bid, buyout = buyout })
	end,
	PostCommodity = function(loc, dur, qty, unitPrice)
		return post(loc, dur, qty, { unitPrice = unitPrice })
	end,
	HasSearchResults = function() return false end,
	SendBrowseQuery = function() end,
	SendSearchQuery = function(key)
		if key then
			C_Timer.After(0, function()
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
				if isCommodity(key.itemID) then
					FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID)
				else
					FIRE("ITEM_SEARCH_RESULTS_UPDATED", key)
				end
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
				FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			end)
		end
	end,
	RefreshCommoditySearchResults = function(id)
		if id then
			C_Timer.After(0, function()
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
				FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", id)
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
				FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			end)
		end
	end,
	GetNumBrowseResults = function() return 0 end,
	GetBrowseResults = function() return {} end,
	HasFullBrowseResults = function() return true end,
	HasFullItemSearchResults = function() return true end,
	HasFullCommoditySearchResults = function() return true end,
	HasFullOwnedAuctionResults = function() return true end,
	HasFullBidResults = function() return true end,
	GetNumCommoditySearchResults = function(id) return id and 3 or 0 end,
	GetCommoditySearchResultsQuantity = function(id) return id and 50 or 0 end,
	GetCommoditySearchResultInfo = function(id, idx)
		local each, qty = fixturePrice(id or 8170, idx)
		return {
			itemID = id or 8170, quantity = qty, unitPrice = each,
			numOwnerItems = 0, containsOwnerItem = false,
			owners = { "Grommash" }, totalNumberOfOwners = 1,
		}
	end,
	GetNumItemSearchResults = function(key)
		if not key then return 0 end
		return 3
	end,
	GetItemSearchResultsQuantity = function(key)
		if not key then return 0 end
		return 50
	end,
	GetItemSearchResultInfo = function(key, idx)
		local id = key and key.itemID or 8170
		local each, qty = fixturePrice(id, idx)
		return {
			auctionID = 9000 + id * 10 + idx, itemKey = key, quantity = qty,
			buyoutAmount = each,
			minBid = math.floor(each * 0.9),
			timeLeft = 2, containsOwnerItem = false, owners = { "Grommash" },
		}
	end,
	PlaceBid = function(aid, amt) _UI_BOUGHT[#_UI_BOUGHT + 1] = { auctionID = aid, amount = amt } end,
	GetOwnedAuctions = function()
        if not populated then return {} end
		return {
			{ auctionID = 5001, itemKey = { itemID = 8170 }, quantity = 20, buyoutAmount = 29000, status = 0, timeLeftSeconds = 28800 },
			{ auctionID = 5002, itemKey = { itemID = 14047 }, quantity = 20, buyoutAmount = 24000, status = 0, timeLeftSeconds = 14400 },
		}
	end,
	GetNumOwnedAuctions = function() return #C_AuctionHouse.GetOwnedAuctions() end,
	GetOwnedAuctionInfo = function(i) return C_AuctionHouse.GetOwnedAuctions()[i] end,
	GetBids = function()
		return {
			{ auctionID = 6001, itemKey = { itemID = 13468 }, bidAmount = 820000, minBid = 820005, buyoutAmount = 950000, bidder = UnitGUID("player"), timeLeft = 2 },
		}
	end,
	GetNumBids = function() return 1 end,
	GetBidInfo = function(i) return C_AuctionHouse.GetBids()[i] end,
	CanCancelAuction = function() return true end,
	GetCancelCost = function() return 0 end,
	CancelAuction = function() end,
	QueryOwnedAuctions = function()
		C_Timer.After(0, function()
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
			FIRE("OWNED_AUCTIONS_UPDATED")
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
			FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end)
	end,
	QueryBids = function()
		C_Timer.After(0, function()
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
			FIRE("BIDS_UPDATED")
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
			FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end)
	end,
	CloseAuctionHouse = function() end,
	GetAuctionItemSubClasses = function(classID)
		local t = ITEM_SUBCLASSES[tonumber(classID) or -1]
		local out = {}
		if t then
			for k in pairs(t) do out[#out + 1] = k end
			table.sort(out)
		end
		return out
	end,
	GetTimeLeftBandInfo = function(band)
		local bands = { [0] = { 0, 1800 }, [1] = { 1800, 7200 }, [2] = { 7200, 43200 }, [3] = { 43200, 172800 } }
		local b = bands[band]
		if b then return b[1], b[2] end
		return 0, 0
	end,
	GetQuoteDurationRemaining = function() return 60 end,
	StartCommoditiesPurchase = function() end,
	ConfirmCommoditiesPurchase = function() end,
	CancelCommoditiesPurchase = function() end,
	GetNumReplicateItems = function() return 0 end,
	GetReplicateItemInfo = function() return nil end,
	GetReplicateItemLink = function() return nil end,
	GetReplicateItemTimeLeft = function() return 0 end,
}

local playerMoney = 4821540
function GetMoney() return playerMoney end
function SetMoney(n)
    playerMoney=n
    FIRE("PLAYER_MONEY")
end
local function room()
    for b=0,NUM_BAG_SLOTS do
        local slots=C_Container.GetContainerNumSlots(b) or 0
        if slots>0 then
            local bag=FIXTURE_BAGS[b]
            if not bag then bag={} FIXTURE_BAGS[b]=bag end
            for i=1,slots do
                if not bag[i] then return b,i end
            end
        end
    end
end
local function changed(b)
    FIRE("BAG_UPDATE",b)
    FIRE("BAG_UPDATE_DELAYED")
end
function AddBagItem(id,count)
    local b,i=room()
    assert(b,"bags full")
    FIXTURE_BAGS[b][i]={id=id,count=count or 1}
    changed(b)
    return b,i
end
function RemoveBagItem(b,i,count)
    local item=assert(FIXTURE_BAGS[b][i])
    count=count or item.count
    assert(count>0 and item.count>=count)
    item.count=item.count-count
    if item.count==0 then FIXTURE_BAGS[b][i]=nil end
    changed(b)
end

function C_Container.UseContainerItem(b,i)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: UseContainerItem")
    RemoveBagItem(b,i,1)
end

MailFrame=CreateFrame("Frame","MailFrame",UIParent)
MailFrame:Hide()
function MailFrame:RefreshInbox()
    CheckInbox()
    self.inboxBeingChecked=true
end
local inbox,pending={},nil
local sent,returned={},{}
function ReceiveMail(sender,subject,money,attachments,cod)
    table.insert(inbox,1,{sender=sender,subject=subject,money=money or 0,cod=cod or 0,items=attachments or {}})
    FIRE("UPDATE_PENDING_MAIL")
    FIRE("MAIL_INBOX_UPDATE")
end
function SetInboxCOD(i,cod)
    inbox[i].cod=cod
    FIRE("MAIL_INBOX_UPDATE")
end
function SentMail() return CopyTable(sent) end
function ReturnedMail() return CopyTable(returned) end
function GetInboxNumItems() return #inbox,#inbox end
function GetInboxHeaderInfo(i)
    local m=inbox[i]
    if not m then return end
    local n=0
    for _ in pairs(m.items) do n=n+1 end
    return nil,nil,m.sender,m.subject,m.money,m.cod,m.days or 30,n,m.read or false,false,false,m.sender~="Auction House",false
end
function GetInboxItem(i,slot)
    local a=inbox[i] and inbox[i].items[slot]
    if a then
        local it=items[a.id] or {} -- the item's data can still be unloaded
        return it.name,a.id,it.icon,a.count,it.quality,true
    end
end
function GetInboxItemLink(i,slot)
    local a=inbox[i] and inbox[i].items[slot]
    if a then return itemLinkOf(a.id) end
end
ATTACHMENTS_MAX_SEND,ATTACHMENTS_MAX_RECEIVE=12,12
C_Mail={}
function C_Mail.IsCommandPending() return pending~=nil end
function C_Mail.CanCheckInbox() return true,0 end
function C_Mail.IsCODEnabled() return true end
function C_Mail.HasInboxMoney(i) return inbox[i] and inbox[i].money>0 or false end
function InboxItemCanDelete(i)
    local m=inbox[i]
    return m and not next(m.items) and m.money==0 or false
end
function GetInboxText(i) return inbox[i] and (inbox[i].body or "") end
function GetInboxInvoiceInfo() end
function HasNewMail()
    for _,m in ipairs(inbox) do if not m.read then return true end end
    return false
end
function CheckInbox() end
function CloseMail()
    pending=nil
    MailFrame:Hide()
    FIRE("MAIL_CLOSED")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE",Enum.PlayerInteractionType.MailInfo)
end
local function submit(commit)
    if pending then return end
    pending=commit
    C_Timer.After(0,function()
        if pending~=commit then return end
        pending=nil
        commit()
    end)
end
local function claim(i,apply)
    local m=inbox[i]
    submit(function()
        if not m or inbox[i]~=m then return FIRE("MAIL_FAILED") end
        if apply(m) then FIRE("MAIL_INBOX_UPDATE") end
    end)
end
function TakeInboxMoney(i)
    claim(i,function(m)
        local n=m.money
        m.money=0
        SetMoney(playerMoney+n)
        return true
    end)
end
function TakeInboxItem(i,slot)
    claim(i,function(m)
        local a=m.items[slot]
        if not a or m.cod>playerMoney or not room() then
            FIRE("MAIL_FAILED",a and a.id)
            return
        end
        local cod=m.cod
        m.items[slot],m.cod,playerMoney=nil,0,playerMoney-cod
        AddBagItem(a.id,a.count)
        if cod>0 then FIRE("PLAYER_MONEY") end
        return true
    end)
end
function DeleteInboxItem(i)
    claim(i,function()
        if not InboxItemCanDelete(i) then return FIRE("MAIL_FAILED") end
        return table.remove(inbox,i)
    end)
end
function ReturnInboxItem(i)
    claim(i,function()
        returned[#returned+1]=table.remove(inbox,i)
        return true
    end)
end
local amount,cod,attachments,showing=0,0,{},false
function CursorHasItem() return cursorItem~=nil and cursorItem.kind=="item" end
function GetSendMailCOD() return cod end
function SetSendMailCOD(n) cod=floor(tonumber(n) or 0) end
function GetSendMailPrice() return 30 end
function GetSendMailItemLink(slot)
    local a=attachments[slot or 1]
    return a and a.link
end
function HasSendMailItem(slot) return attachments[slot or 1]~=nil end
function ClickSendMailItemButton(slot)
    slot=slot or 1
    attachments[slot],cursorItem=cursorItem,attachments[slot]
    FIRE("MAIL_SEND_INFO_UPDATE")
end
function SetSendMailShowing(on) showing=on end
function IsSendMailShowing() return showing end
function GetSendMailMoney() return amount end
function SetSendMailMoney(n) amount=floor(tonumber(n) or 0) return true end
function GetSendMailItem(slot)
    local a=attachments[slot or 1]
    if not a then return end
    local it=items[a.id] or {}
    return it.name,a.id,it.icon or 134400,a.count,it.quality or 1
end
function SendMail(target,subject,body)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: SendMail")
    local message={target=target,subject=subject,body=body,money=amount,cod=cod,items=CopyTable(attachments)}
    local cost=amount+GetSendMailPrice()
    submit(function()
        if cost>playerMoney or message.cod>0 and not next(message.items) then return FIRE("MAIL_FAILED") end
        local required={}
        for _,a in pairs(message.items) do
            local item=FIXTURE_BAGS[a.bag] and FIXTURE_BAGS[a.bag][a.slot]
            if not item or item.id~=a.id then return FIRE("MAIL_FAILED",a.id) end
            required[item]=(required[item] or 0)+a.count
            if item.count<required[item] then return FIRE("MAIL_FAILED",a.id) end
        end
        amount,cod,attachments=0,0,{}
        sent[#sent+1]=message
        playerMoney=playerMoney-cost
        for _,a in pairs(message.items) do RemoveBagItem(a.bag,a.slot,a.count) end
        FIRE("PLAYER_MONEY")
        FIRE("MAIL_SEND_SUCCESS")
    end)
end
C_AuctionHouse.RefreshItemSearchResults=C_AuctionHouse.SendSearchQuery
GetItemInfo=C_Item.GetItemInfo
GetItemCount=C_Item.GetItemCount
GetContainerNumSlots=C_Container.GetContainerNumSlots
function Populate()
    populated=true
    inbox={
        {sender="Auction House",subject="Auction successful: Rugged Leather (20)",money=27550,cod=0,days=29.5,items={}},
        {sender="Auction House",subject="Auction won: Black Lotus",money=0,cod=0,days=28.2,items={{id=13468,count=1}}},
        {sender="Thrag",subject="Raid consumables for BWL",money=50000,cod=0,days=18,read=true,items={{id=13452,count=5}}},
    }
    FIXTURE_BAGS[0]={
		[1] = { id = 8170, count = 20 },
		[2] = { id = 14047, count = 20 },
		[3] = { id = 13468, count = 3 },
		[4] = { id = 13444, count = 5 },
		[5] = { id = 10620, count = 10 },
		[6] = { id = 15417, count = 8 },
		[7] = { id = 12363, count = 2 },
	}
end
