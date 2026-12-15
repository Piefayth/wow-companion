-- Each opening records the player's interaction position independently of inventory.
-- Merchant windows: one "vendor" record when one opens and again whenever what it lists
-- changes while it is open (rows arrive late: about 4 in 10 have no data at
-- MERCHANT_SHOW; a purchase changes a stock). A list with rows still unread is read again as
-- each item's data arrives (ITEM_DATA_LOAD_RESULT, GET_ITEM_INFO_RECEIVED: Forever answers a
-- vendor's items with them, QuestieTrace found; heard only while the open window lacks a row),
-- until every row is read: the game's MERCHANT_UPDATE does not follow an item's data arriving,
-- and 15 of 73 visits never got a whole list waiting for it (the audit, M26). Nothing
-- is asked of the server for it: the merchant window's own rows load what they show. Per row the
-- item ID, its price in copper, stack, stock (-1: unlimited), whether the player can use
-- it, and its extended cost as item and currency IDs with counts, whether the player can buy it
-- now and whether it starts a quest (purchasable, queststart: C_MerchantFrame.GetItemInfo's;
-- schema 17); and the NPC's reaction to the
-- player (reaction: UnitReaction), which its prices are for: a vendor's price falls with the
-- player's standing with it (29 rows 10% apart by character, the Fable audit's 1), so a price is
-- this standing's, never the item's. Whether the NPC repairs (repair: CanMerchantRepair, the
-- merchant window's own repair buttons' test; schema 16). A row the game gave no
-- data for, or hid any part of, is left out and counted (hid): that list proves no
-- absence. Forever's merchant window is the classic one, with no filter: the API's
-- GetMerchantFilter answers retail's class default all the same, so it is never read
-- (it marked every list filtered, 2026-12-02).
local H = Harvest
local M = H.Model

local last -- the open window's last list, as a line without its time and place
local giver
local open -- the observation taken when this window opened

local function costs(i, row)
	local count = H.Read("vendor.costs", GetMerchantItemCostInfo(i))
	if not count then return false end
	for c = 1, count do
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
		usable = H.Read("vendor.usable", info.isUsable), items = {}, currencies = {},
		purchasable = H.Read("vendor.purchasable", info.isPurchasable), queststart = H.Read("vendor.queststart", info.isQuestStartItem) }
	if not (r.item and r.price and r.stack and r.stock and r.usable ~= nil) then return nil end
	local extended = H.Read("vendor.extended", info.hasExtendedCost)
	if extended == nil or extended and not costs(i, r) then return nil end
	return r
end

-- the items' data arriving, heard while the open window lacks a row
local arriving = H.Frame("Vendors.arriving")
arriving:UnregisterAllEvents()
local function waiting(on)
	for _, event in ipairs({ "ITEM_DATA_LOAD_RESULT", "GET_ITEM_INFO_RECEIVED" }) do
		if on then arriving:RegisterEvent(event) else arriving:UnregisterEvent(event) end
	end
end

local function read()
	if not open or open.src ~= "npc" then return end
	local _, _, guid = H.Source("npc", "vendor")
	if not guid or guid ~= giver then return end
	local count = H.Read("vendor.rows", GetMerchantNumItems())
	if not count then return waiting(true) end
	local rows, hid = {}, 0
	for i = 1, count do
		local r = row(i)
		if r then rows[#rows + 1] = r else hid = hid + 1 end
	end
	waiting(hid > 0)
	local rec = { kind = "vendor", npc = open.id, rows = rows, hid = hid > 0 and hid or nil,
		reaction = H.Read("vendor.reaction", UnitReaction("npc", "player")), repair = open.repair }
	local line = M.Line(rec, 0)
	if line == last then return end
	last = line
	rec.map, rec.x, rec.y = open.map, open.x, open.y
	H.Write(rec)
end

local function show()
	last = nil
	open, giver = H.Interaction("merchant", "npc", H.Read("vendor.repair", CanMerchantRepair()))
	read()
end

local function recordVendor()
	if open then show() end
end
H.Hook("afterSwitch", "Vendors", recordVendor)

H.Events("Vendors", {
	MERCHANT_SHOW = show,
	MERCHANT_UPDATE = read,
	MERCHANT_CLOSED = function()
		open, last, giver = nil, nil, nil
		waiting(false)
	end,
})
arriving:SetScript("OnEvent", function() if open then read() end end)
