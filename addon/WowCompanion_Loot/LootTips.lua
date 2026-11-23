-- One line on tooltips, from the player's own record: a creature's kills and
-- worth, an item's best source. Nothing when there is no record, or while the
-- game keeps the unit secret.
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
	local list = D.Sources()[id]
	local best = list and list[1]
	if best then
		tooltip:AddLine(("Looted: %s, %d of %d"):format(best.mob.name, best.n, best.of), 0.75, 0.68, 0.5)
		tooltip:Show()
	end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
	if tooltip == GameTooltip then pcall(creature, tooltip, data) end
end)
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then pcall(item, tooltip, data) end
end)
