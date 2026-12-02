-- Lines on tooltips: a creature's kills and worth and an item's best source,
-- from the player's own record; a container's worth opened against its worth
-- sold unopened (D.Opening). Nothing when there is no record, or while the game
-- keeps the unit secret.
local D = WC.LootData
local secret = issecretvalue or function() return false end

local function creature(tooltip, data)
	local guid = data and data.guid
	if not guid or secret(guid) then return end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" then return end
	local e = D.Mob(tonumber(id))
	if e then
		tooltip:AddLine(("Loot: %d kills, %s each"):format(e.kills, D.Money(e.worth)), 0.75, 0.68, 0.5)
		tooltip:Show()
	end
end

local function item(tooltip, data)
	local id = data and data.id
	if not id or secret(id) then return end
	local worth, basis = D.Opening(id)
	if worth then
		tooltip:AddLine(("Opened: %s on average (%s)"):format(D.Money(worth), basis), 0.75, 0.68, 0.5)
		local p = WC.Use("price")
		local sealed = p and p.auction and p.auction(id)
		if sealed then
			sealed = sealed * (1 - D.HOME_CUT)
			local open = worth > sealed
			tooltip:AddLine(("%s: %s sold unopened"):format(open and "Open it" or "Sell it unopened", D.Money(sealed)),
				open and 0.3 or 1, open and 1 or 0.6, open and 0.3 or 0.2)
		end
	end
	local list = D.Sources()[id]
	local best = list and list[1]
	if best then
		tooltip:AddLine(("Looted: %s, %d of %d"):format(best.mob.name, best.n, best.of), 0.75, 0.68, 0.5)
	end
	if worth or best then tooltip:Show() end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("loot tooltip", creature, tooltip, data) end
end)
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("loot tooltip", item, tooltip, data) end
end)
