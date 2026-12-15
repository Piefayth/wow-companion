-- Containers opened from the bags that pay with no loot window (Forever's Coin
-- Pouches): told from the slot's lock, the coin and the bags (Model.lua has the
-- rules). One that shows its loot is a loot window like any other (Windows.lua). The windows
-- that move money or items (BUSY: trade, merchant, bank, mail, the auction house, the guild
-- bank), told by the game's interaction events, hold the openings' coin and items unknown.
local H = Harvest
local M = H.Model

-- every bag item's count
local function counts()
	local t = {}
	for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then t[info.itemID] = (t[info.itemID] or 0) + info.stackCount end
		end
	end
	return t
end

local function slotNow(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if info then return info.itemID, info.stackCount end
end

local function money() M.Money(H.Session(), GetMoney()) end

local T = Enum.PlayerInteractionType
local BUSY = { [T.TradePartner] = true, [T.Merchant] = true, [T.Banker] = true, [T.MailInfo] = true,
	[T.Auctioneer] = true, [T.GuildBanker] = true }
local open = {}
local function busy(shown)
	return function(kind)
		kind = H.Read("busy.type", kind)
		if not (kind and BUSY[kind]) then return end
		open[kind] = shown or nil
		M.Busy(H.Session(), next(open) ~= nil)
	end
end

H.Events("Containers", {
	PLAYER_LOGIN = money,
	PLAYER_MONEY = money,
	-- a worn item's lock has no slot: not a bag's
	ITEM_LOCK_CHANGED = function(bag, slot)
		if not slot then return end
		local info = C_Container.GetContainerItemInfo(bag, slot)
		M.Lock(H.Session(), bag, slot, info and { id = info.itemID, locked = info.isLocked, loot = info.hasLoot, stack = info.stackCount },
			GetCursorInfo() ~= nil, counts)
	end,
	BAG_UPDATE_DELAYED = function() M.Bags(H.Session(), slotNow, counts) end,
	PLAYER_INTERACTION_MANAGER_FRAME_SHOW = busy(true),
	PLAYER_INTERACTION_MANAGER_FRAME_HIDE = busy(false),
})
