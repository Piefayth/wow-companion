-- Merchant windows: one "vendor" record when one opens and again whenever what it lists
-- changes while it is open (rows arrive late: about 4 in 10 have no data at
-- MERCHANT_SHOW and come with MERCHANT_UPDATE; a purchase changes a stock). Per row the
-- item ID, its price in copper, stack, stock (-1: unlimited), whether the player can use
-- it, and its extended cost as item and currency IDs with counts. A row the game gave no
-- data for, or hid any part of, is left out and counted (hid): that list proves no
-- absence. Forever's merchant window is the classic one, with no filter: the API's
-- GetMerchantFilter answers retail's class default all the same, so it is never read
-- (it marked every list filtered, 2026-12-02).
local H = Harvest
local M = H.Model

local last -- the open window's last list, as a line without its time and place

local function costs(i, row)
	for c = 1, H.Read("vendor.costs", GetMerchantItemCostInfo(i)) or 0 do
		local _, n, link = GetMerchantItemCostItem(i, c)
		n, link = H.Read("vendor.cost", n), H.Read("vendor.costlink", link)
		local kind, id = (link or ""):match("|H(%a+):(%d+)")
		local into = kind == "item" and row.items or kind == "currency" and row.currencies
		if not n or not into then return false end
		into[tonumber(id)] = (into[tonumber(id)] or 0) + n
	end
	return true
end

local function row(i)
	local info = C_MerchantFrame.GetItemInfo(i)
	if not info or not H.Read("vendor.loaded", info.name) then return nil end
	local r = { item = H.Read("vendor.item", GetMerchantItemID(i)), price = H.Read("vendor.price", info.price),
		stack = H.Read("vendor.stack", info.stackCount), stock = H.Read("vendor.stock", info.numAvailable),
		usable = H.Read("vendor.usable", info.isUsable), items = {}, currencies = {} }
	if not (r.item and r.price and r.stack and r.stock and r.usable ~= nil) then return nil end
	if H.Read("vendor.extended", info.hasExtendedCost) and not costs(i, r) then return nil end
	return r
end

local function read()
	local src, npc = H.Parse(H.Read("vendor.guid", UnitGUID("npc")))
	if src ~= "npc" then return end
	local rows, hid = {}, 0
	for i = 1, H.Read("vendor.rows", GetMerchantNumItems()) or 0 do
		local r = row(i)
		if r then rows[#rows + 1] = r else hid = hid + 1 end
	end
	local rec = { kind = "vendor", npc = npc, rows = rows, hid = hid > 0 and hid or nil }
	local line = M.Line(rec, 0)
	if line == last then return end
	last = line
	rec.map, rec.x, rec.y = H.Place()
	H.Write(rec)
end

H.Events({
	MERCHANT_SHOW = function() last = nil read() end,
	MERCHANT_UPDATE = read,
	MERCHANT_CLOSED = function() last = nil end,
})
