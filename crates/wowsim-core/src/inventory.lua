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
local items={}
for _,item in ipairs(...) do items[item.id]=item end
local FIXTURE_SPELLS={
	[8921] = {name="Moonfire", icon=136096, desc="Burns the enemy for Arcane damage and causes additional Arcane damage over 12 sec."},
	[2108] = {name="Leatherworking", icon=136247, desc="Craft leather armor and kits from hides and scales."},
	[10621] = {name="Wolfshead Helm", icon=133072, desc="Creates a Wolfshead Helm."},
	[2018] = {name="Blacksmithing", icon=136241, desc="Forge metal weapons and armor."},
	[5185] = {name="Healing Touch", icon=136041, desc="Heals a friendly target for a large amount."},
	[1126] = {name="Mark of the Wild", icon=136078, desc="Increases armor, all attributes, and all resistances for 30 min."},
}
function IsSpellKnown(id) return FIXTURE_SPELLS[id] ~= nil end
C_Spell = {
    GetSpellInfo=function(id) local s=FIXTURE_SPELLS[id] if s then return {name=s.name, iconID=s.icon, spellID=id} end end,
	GetSpellName = function(id) local s = FIXTURE_SPELLS[id] return s and s.name or ("Spell " .. tostring(id)) end,
	GetSpellTexture = function(id) local s = FIXTURE_SPELLS[id] return s and s.icon or 136096 end,
	GetSpellDescription = function(id) local s = FIXTURE_SPELLS[id] return s and s.desc or "" end,
	GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
	IsSpellDataCached = function() return true end,
	RequestLoadSpellData = function() end,
}
function GetSpellInfo(id)
	local s = FIXTURE_SPELLS[id]
	if not s then return nil end
	return s.name, "", s.icon, 0, 0, 0, id
end

-- Bags / Inventory / Mail / Auction House fixtures
local FIXTURE_BAGS = {
	[0] = {},
}
function GetInventoryItemID(_, slot) return slot == 16 and 11815 or nil end
function GetInventoryItemLink(_, slot) return slot == 16 and "|cff0070dd|Hitem:11815|h[Hand of Justice]|h|r" or nil end

C_Item = {
	IsItemDataCachedByID = function() return true end,
	RequestLoadItemDataByID = function() end,
	GetItemNameByID = function(id) local it = items[id] return it and it.name or nil end,
	GetItemMaxStackSizeByID = function(id) local it = items[id] return it and it.stack end,
	GetItemIconByID = function(id) local it = items[id] return it and it.icon or 134400 end,
	GetItemQualityByID = function(id) local it = items[id] return it and it.quality or 1 end,
	GetItemQualityColor = function(q)
		local c = ITEM_QUALITY_COLORS[q or 1] or ITEM_QUALITY_COLORS[1]
		return c.r, c.g, c.b, c.hex
	end,
	GetDetailedItemLevelInfo = function(id) local it = items[id] return it and it.ilvl or 50 end,
	GetItemInfo = function(id)
		local nid = tonumber(id)
		if not nid and type(id) == "string" then nid = tonumber(id:match("item:(%d+)")) end
		local it = nid and items[nid]
		if not it then return nil end
		local q = ITEM_QUALITY_COLORS[it.quality or 1] or ITEM_QUALITY_COLORS[1]
		local link = q.hex .. "|Hitem:" .. nid .. "|h[" .. it.name .. "]|h|r"
		return it.name, link, it.quality, it.ilvl, it.req, it.cls, it.sub, it.stack, "", it.icon, it.vendor
	end,
	GetItemInfoInstant = function(id)
		local it = items[tonumber(id) or 0]
		if not it then return id, "Trade Goods", "Other", "", 134400, 7, 0 end
		return tonumber(id), it.cls, it.sub, "", it.icon, it.classID, it.subclassID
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
	IsLocked = function() return false end,
	IsBound = function() return false end,
}
ItemLocation = {
	CreateFromBagAndSlot = function(_, bag, slot) return { bagID = bag, slotIndex = slot, IsBagAndSlot=function() return true end, GetBagAndSlot=function() return bag,slot end, IsValid=function() return C_Container.GetContainerItemID(bag,slot)~=nil end } end,
}
Item = {
	CreateFromItemID = function(_, id)
		return {
			itemID = id,
			ContinueOnItemLoad = function(_, fn) if fn then fn() end end,
			IsItemDataCached = function() return true end,
		}
	end,
	CreateFromBagAndSlot = function(_, bag, slot)
		local b = FIXTURE_BAGS[bag]
		local e = b and b[slot]
		return {
			itemID = e and e.id or 0,
			ContinueOnItemLoad = function(_, fn) if fn then fn() end end,
			IsItemDataCached = function() return true end,
		}
	end,
}
C_Container = {
    CalculateTotalNumberOfFreeBagSlots = function() return C_Container.GetContainerNumFreeSlots(0) end,
	GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
	GetContainerNumFreeSlots = function(b) return b == 0 and 16-#FIXTURE_BAGS[0] or 0 end,
	GetContainerItemID = function(b, s) local bag = FIXTURE_BAGS[b] return bag and bag[s] and bag[s].id or nil end,
	GetContainerItemInfo = function(b, s)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		if not e then return nil end
		local it = items[e.id] or {}
		return {
			itemID = e.id, stackCount = e.count, iconFileID = it.icon or 134400,
			quality = it.quality or 1, isLocked = false, isBound = false, hasLoot = false,
			hyperlink = "|cffffffff|Hitem:" .. e.id .. "|h[" .. (it.name or "Item") .. "]|h|r",
		}
	end,
	GetItemCooldown = function() return 0, 0, 1 end,
	GetBagName = function(b) return b == 0 and "Backpack" or nil end,
	GetContainerItemEquipmentSetInfo = function() return false end,
	GetContainerItemQuestInfo = function() return { isQuestItem = false, questID = nil, isActive = false } end,
}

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
		local bag = FIXTURE_BAGS[loc.bagID]
		local e = bag and bag[loc.slotIndex]
		_UI_POSTED[#_UI_POSTED + 1] = { itemID = e and e.id, qty = qty, bid = bid, buyout = buyout, dur = dur }
		C_Timer.After(0, function() FIRE("AUCTION_HOUSE_AUCTION_CREATED", 7000 + #_UI_POSTED) end)
		return true
	end,
	PostCommodity = function(loc, dur, qty, unitPrice)
		local bag = FIXTURE_BAGS[loc.bagID]
		local e = bag and bag[loc.slotIndex]
		_UI_POSTED[#_UI_POSTED + 1] = { itemID = e and e.id, qty = qty, unitPrice = unitPrice, dur = dur }
		C_Timer.After(0, function() FIRE("AUCTION_HOUSE_AUCTION_CREATED", 7000 + #_UI_POSTED) end)
		return true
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
}

-- Mailbox API
local MAIL_ITEMS = {}
local letters = {
	{ sender = "Auction House", subject = "Auction successful: Rugged Leather (20)", money = 27550, cod = 0, days = 29.5, items = 0, read = false },
	{ sender = "Auction House", subject = "Auction won: Black Lotus", money = 0, cod = 0, days = 28.2, items = 1, read = false, itemID = 13468, count = 1 },
	{ sender = "Thrag", subject = "Raid consumables for BWL", money = 50000, cod = 0, days = 18.0, items = 1, read = true, itemID = 13452, count = 5 },
}
function GetInboxNumItems() return #MAIL_ITEMS, #MAIL_ITEMS end
function GetInboxHeaderInfo(i)
	local m = MAIL_ITEMS[i]
	if not m then return end
	return nil, nil, m.sender, m.subject, m.money, m.cod, m.days, m.items, m.read, false, false, false, false
end
function GetInboxItem(i, slot)
	local m = MAIL_ITEMS[i]
	if not (m and m.itemID and slot == 1) then return end
	local it = items[m.itemID]
	return it.name, m.itemID, it.icon, m.count, it.quality, true
end
function GetInboxItemLink(i, slot)
	local m = MAIL_ITEMS[i]
	if not (m and m.itemID and slot == 1) then return end
	local it = items[m.itemID]
	return "|cffffffff|Hitem:" .. m.itemID .. "|h[" .. it.name .. "]|h|r"
end
ATTACHMENTS_MAX_SEND,ATTACHMENTS_MAX_RECEIVE=12,12
C_Mail={}
function C_Mail.IsCommandPending() return false end
function C_Mail.CanCheckInbox() return true,0 end
function C_Mail.IsCODEnabled() return true end
function C_Mail.HasInboxMoney(i) return MAIL_ITEMS[i] and MAIL_ITEMS[i].money>0 or false end
function InboxItemCanDelete(i)
    local m=MAIL_ITEMS[i]
    return m and m.items==0 and m.money==0 or false
end
function GetInboxText(i) return MAIL_ITEMS[i] and (MAIL_ITEMS[i].body or "") end
function GetInboxInvoiceInfo() end
function CursorHasItem() return false end
function GetSendMailCOD() return 0 end
function GetSendMailPrice() return 30 end
function GetSendMailItemLink() end
function HasSendMailItem() return false end
function SetSendMailShowing(on) end
function HasNewMail()
    for _,m in ipairs(MAIL_ITEMS) do if not m.read then return true end end
    return false
end
function CheckInbox() end
function GetSendMailMoney() return 0 end
function GetSendMailItem() return nil end
function SendMail() end

C_AuctionHouse.RefreshItemSearchResults=C_AuctionHouse.SendSearchQuery
GetItemInfo=C_Item.GetItemInfo
GetItemCount=C_Item.GetItemCount
GetContainerNumSlots=C_Container.GetContainerNumSlots
function GetMoney() return 4821540 end
function AddBagItem(id,count)
    local bag=FIXTURE_BAGS[0]
    bag[#bag+1]={id=id,count=count}
    FIRE("BAG_UPDATE",0)
    FIRE("BAG_UPDATE_DELAYED")
end
function Populate()
    populated=true
    MAIL_ITEMS=letters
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
