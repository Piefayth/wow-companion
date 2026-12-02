-- Item tooltips: units bought on each house over the last day, from Blizzard's auction
-- data (tools/auctions.py writes Sales.lua beside this file; the game reads it at a
-- reload). Bought means gone while its time left could not have run out: a cancel not
-- reposted counts too. Blizzard is named as the source, as its terms ask.
local function money(copper)
	return GetMoneyString(copper, true)
end

local function item(tooltip, data)
	local sales = WowCompanionMarketSales
	local id = data and data.id
	if not sales or not id or (issecretvalue and issecretvalue(id)) then return end
	local row = sales.items[id]
	if not row then return end
	local hours = math.floor((time() - sales.at) / 3600 + 0.5)
	tooltip:AddLine(("Bought, last day (Blizzard data, %s)"):format(hours < 1 and "this hour" or hours .. " h ago"),
		0.75, 0.68, 0.5)
	for _, house in ipairs(sales.houses) do
		local cell = row[house]
		if cell then
			local units, each = cell:match("^(%d+),(%d+)$")
			tooltip:AddDoubleLine("  " .. house, ("%s at %s"):format(units, money(tonumber(each))),
				0.75, 0.68, 0.5, 0.95, 0.9, 0.75)
		end
	end
	tooltip:Show()
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("market tooltip", item, tooltip, data) end
end)
