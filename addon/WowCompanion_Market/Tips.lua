-- Item tooltips: one line, the units gone at the floor on the player's own faction's house
-- over the last day and their median price, from Blizzard's auction data (src/auctions.rs
-- writes Sales.lua beside this file; the game reads it at a reload). Gone at the floor:
-- its demand's filled (bought out of an auction that stayed) and cheap (gone early at or
-- under the cheapest auction of the item that stayed: bought, or cancelled at that price);
-- dear (above a cheaper one) is left out. Blizzard is named as the source, as its terms
-- ask. The other houses and sides are in `wow-companion auctions gone`.
local function item(tooltip, data)
	local demand = WowCompanionMarketDemand
	local id = data and data.id
	if not demand or not id or (issecretvalue and issecretvalue(id)) then return end
	local house = demand[UnitFactionGroup("player")]
	local cell = house and house[id]
	if not (cell and cell.median) then return end
	tooltip:AddDoubleLine("Gone at the floor, last day (Blizzard)", ("%d at %s"):format(cell.units, WC.Style.Money(cell.median)),
		0.75, 0.68, 0.5, 0.95, 0.9, 0.75)
	tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("market tooltip", item, tooltip, data) end
end)
