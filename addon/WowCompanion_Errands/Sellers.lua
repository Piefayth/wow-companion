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
	local items = rec.filtered == false and not rec.hid and {} or all[rec.npc] or {}
	for _, r in ipairs(rec.rows) do items[r.item] = true end
	all[rec.npc] = items
end)

-- Until 2026-12-01 the companion recorded vendors itself (VendorLog: the Agent's save,
-- then Errands'), trainers and hand-ins (agent modules, the Agent's save). The vendors
-- are taken into this index once; prices, trainers and hand-ins were carried into the
-- journal on the PC (tools/harvest.py carry) before this ran. The old tables go.
local M = WC.Module("Sellers")
function M:Enable()
	local all = E.Sells()
	for _, old in pairs({ WowCompanionAgentDB.vendors or {}, WowCompanionErrandsDB.vendors or {} }) do
		for npc, v in pairs(old) do
			local items = all[npc] or {}
			for _, i in pairs(v.items or {}) do
				if i.item then items[i.item] = true end
			end
			all[npc] = items
		end
	end
	WowCompanionAgentDB.vendors, WowCompanionAgentDB.trainers, WowCompanionAgentDB.favorLog = nil, nil, nil
	WowCompanionErrandsDB.vendors = nil
end
