-- Containers opened from the bags that pay with no loot window (Forever's Coin
-- Pouches): told from the slot's lock, the coin and the bags (Model.lua has the
-- rules). One that shows its loot is a loot window like any other (Windows.lua).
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

local function money() M.Money(H.model, GetMoney()) end

H.Events({
	PLAYER_LOGIN = money,
	PLAYER_MONEY = money,
	-- a worn item's lock has no slot: not a bag's
	ITEM_LOCK_CHANGED = function(bag, slot)
		if not slot then return end
		local info = C_Container.GetContainerItemInfo(bag, slot)
		M.Lock(H.model, bag, slot, info and { id = info.itemID, locked = info.isLocked, loot = info.hasLoot, stack = info.stackCount },
			GetCursorInfo() ~= nil, counts)
	end,
	BAG_UPDATE_DELAYED = function() M.Bags(H.model, slotNow, counts) end,
})
