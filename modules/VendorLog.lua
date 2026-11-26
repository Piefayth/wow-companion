-- What each vendor sells and for what, read from the game as the player opens one
-- (2026-11-26: Pawani's Merchant's Favor prices were never recorded; only trainers
-- were). Every item with its gold price, stack, stock, extended costs (items and
-- currencies) and the tooltip's "Requires" lines (reputation, skill), kept per NPC in
-- WowCompanionAgentDB.vendors across reloads. Only reads.
local M = WC.Module('VendorLog', { combat = 'wait' })

local function npcID()
	local guid = UnitGUID('npc')
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit('-', guid)
	if kind == 'Creature' then return tonumber(id) end
end

local function requires(i)
	local data = C_TooltipInfo.GetMerchantItem(i)
	local out = {}
	for _, line in ipairs(data and data.lines or {}) do
		local t = line.leftText
		if t and t:find('^Requires') then out[#out + 1] = t end
	end
	return out
end

local function record()
	local id = npcID()
	if not id then return end
	local list = {}
	for i = 1, GetMerchantNumItems() do
		local info = C_MerchantFrame.GetItemInfo(i)
		if info and info.name then
			local e = { name = info.name, item = GetMerchantItemID(i), price = info.price, stack = info.stackCount,
				stock = info.numAvailable, usable = info.isUsable, requires = requires(i) }
			if info.hasExtendedCost then
				e.cost = {}
				for c = 1, GetMerchantItemCostInfo(i) do
					local _, value, link, currency = GetMerchantItemCostItem(i, c)
					e.cost[#e.cost + 1] = { count = value, link = link, currency = currency }
				end
			end
			list[#list + 1] = e
		end
	end
	WowCompanionAgentDB.vendors = WowCompanionAgentDB.vendors or {}
	WowCompanionAgentDB.vendors[id] = { name = UnitName('npc'), at = time(), items = list }
end

function M:Enable()
	-- Items whose data has not loaded come back nameless; MERCHANT_UPDATE follows when it has.
	local function soon() C_Timer.After(0.3, function() pcall(record) end) end
	M:Event('MERCHANT_SHOW', soon)
	M:Event('MERCHANT_UPDATE', soon)
end
