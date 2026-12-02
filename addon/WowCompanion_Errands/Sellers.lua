-- Which vendors sell which item, for an errand's `sells` place (Errands.lua), kept from
-- Harvest's vendor records (every merchant window the player opens, handed here by
-- Harvest.On) as WowCompanionErrandsDB.sells[npcID] = { [itemID] = true }. A list with
-- nothing left out and no filter on is that vendor's whole list and replaces what it
-- had; any other only adds, since what it lacks proves nothing (tools/harvest.py's
-- `vendors` reads the journal by the same rule).
local E = WC.Errands

function E.Sells()
	WowCompanionErrandsDB.sells = WowCompanionErrandsDB.sells or {}
	return WowCompanionErrandsDB.sells
end

Harvest.On(function(rec)
	if rec.kind ~= "vendor" or not WowCompanionErrandsDB then return end
	local all = E.Sells()
	-- a list with nothing left out is the whole list (Harvest's Vendors.lua)
	local items = not rec.hid and {} or all[rec.npc] or {}
	for _, r in ipairs(rec.rows) do items[r.item] = true end
	all[rec.npc] = items
end)
