-- What each vendor sells and for what, read from the game as the player opens one
-- (2026-11-26: Pawani's Merchant's Favor prices were never recorded; only trainers
-- were). Every item with its gold price, stack, stock, extended costs (items and
-- currencies) and the tooltip's "Requires" lines (reputation, skill), kept per NPC in
-- WowCompanionErrandsDB.vendors: an errand's `sells` place goes to the vendors in it
-- (Errands.lua), and agents read it. Only reads.
local M = WC.Module("VendorLog", { combat = "wait" })

local function vendors()
	WowCompanionErrandsDB.vendors = WowCompanionErrandsDB.vendors or {}
	return WowCompanionErrandsDB.vendors
end
WC.Errands.Vendors = vendors

local function npcID()
	local guid = UnitGUID("npc")
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Creature" then return tonumber(id) end
end

local function requires(i)
	local data = C_TooltipInfo.GetMerchantItem(i)
	local out = {}
	for _, line in ipairs(data and data.lines or {}) do
		local t = line.leftText
		if t and t:find("^Requires") then out[#out + 1] = t end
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
	vendors()[id] = { name = UnitName("npc"), at = time(), items = list }
end

function M:Enable()
	-- the record the agent module of the same name kept in the Agent's save until
	-- 2026-12-01, taken over once (the vendors not visited since are not recorded again)
	local old = WowCompanionAgentDB.vendors
	if old then
		local mine = vendors()
		for id, v in pairs(old) do
			if not (mine[id] and mine[id].at >= v.at) then mine[id] = v end
		end
		WowCompanionAgentDB.vendors = nil
	end
	-- Items whose data has not loaded come back nameless; MERCHANT_UPDATE follows when it has.
	local function soon() C_Timer.After(0.3, record) end
	M:Event("MERCHANT_SHOW", soon)
	M:Event("MERCHANT_UPDATE", soon)
end
