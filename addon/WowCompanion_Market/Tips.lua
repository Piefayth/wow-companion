-- Item tooltips: one line, the units gone at the floor on the player's own faction's house
-- over the last day and their median price, from Blizzard's auction data (tools/auctions.py
-- writes Sales.lua beside this file; the game reads it at a reload). Gone at the floor:
-- auctions.py's filled (bought out of an auction that stayed) and cheap (gone early at or
-- under the cheapest auction of the item that stayed: bought, or cancelled at that price);
-- dear (above a cheaper one) is left out. Blizzard is named as the source, as its terms
-- ask. The other houses and sides are in tools/auctions.py gone.
local function item(tooltip, data)
	local demand = WowCompanionMarketDemand
	local id = data and data.id
	if not demand or not id or (issecretvalue and issecretvalue(id)) then return end
	local row = demand.items[id]
	local cell = row and row[UnitFactionGroup("player")]
	if not cell then return end
	local units, each = cell:match("^(%d+),(%d+)$")
	tooltip:AddDoubleLine("Gone at the floor, last day (Blizzard)", ("%s at %s"):format(units, GetMoneyString(tonumber(each), true)),
		0.75, 0.68, 0.5, 0.95, 0.9, 0.75)
	tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("market tooltip", item, tooltip, data) end
end)
