-- Item tooltips: one line, the units bought on the player's own faction's house over the
-- last day and their median price, from Blizzard's auction data (tools/auctions.py writes
-- Sales.lua beside this file; the game reads it at a reload). Bought means gone while its
-- time left could not have run out: a cancel not reposted counts too. Blizzard is named
-- as the source, as its terms ask. The other houses are in tools/auctions.py sold.
local function item(tooltip, data)
	local sales = WowCompanionMarketSales
	local id = data and data.id
	if not sales or not id or (issecretvalue and issecretvalue(id)) then return end
	local row = sales.items[id]
	local cell = row and row[UnitFactionGroup("player")]
	if not cell then return end
	local units, each = cell:match("^(%d+),(%d+)$")
	tooltip:AddDoubleLine("Bought, last day (Blizzard)", ("%s at %s"):format(units, GetMoneyString(tonumber(each), true)),
		0.75, 0.68, 0.5, 0.95, 0.9, 0.75)
	tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("market tooltip", item, tooltip, data) end
end)
