-- Item tooltips: how many of the item each of your characters holds, and where.
local function item(tooltip, data)
	local id = data and data.id
	if not id or (issecretvalue and issecretvalue(id)) then return end
	local total, rows = WC.Alts.Count(id)
	if #rows == 0 or (#rows == 1 and rows[1].me) then return end
	tooltip:AddDoubleLine("Your characters", total, 0.75, 0.68, 0.5, 0.95, 0.9, 0.75)
	for _, r in ipairs(rows) do
		local where = {}
		if r.bags > 0 then where[#where + 1] = "bags " .. r.bags end
		if r.bank > 0 then where[#where + 1] = "bank " .. r.bank end
		if r.mail > 0 then where[#where + 1] = "mail " .. r.mail end
		tooltip:AddDoubleLine("  " .. r.name, table.concat(where, ", "), 0.75, 0.68, 0.5, 0.75, 0.68, 0.5)
	end
	tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("alts tooltip", item, tooltip, data) end
end)
