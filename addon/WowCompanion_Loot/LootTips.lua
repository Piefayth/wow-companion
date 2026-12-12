-- Observed sample sizes and estimated values, including incomplete appraisals.
local D = WC.LootData
local secret = issecretvalue or function() return false end

local function creature(tooltip, data)
	local guid = data and data.guid
	if not guid or secret(guid) then return end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" then return end
	local e = D.Mob(tonumber(id))
	if e then
		local value = e.worth and WC.Style.Money(e.worth) .. " estimated" or "unpriced"
		if e.worth and e.missing > 0 then value = value .. (" + %d unpriced"):format(e.missing) end
		tooltip:AddLine(("Loot: %d resolved corpses, %s each"):format(e.corpses, value), 0.75, 0.68, 0.5)
		tooltip:Show()
	end
end

local function item(tooltip, data)
	local id = data and data.id
	if not id or secret(id) then return end
	local worth, basis = D.Opening(id)
	if basis then
		local value = worth and "~" .. WC.Style.Money(worth) .. " on average" or "unpriced"
		tooltip:AddLine(("Opened: %s (%s)"):format(value, basis), 0.75, 0.68, 0.5)
		tooltip:Show()
	end
end

TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("loot tooltip", creature, tooltip, data) end
end)
TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
	if tooltip == GameTooltip then WC.Safely("loot tooltip", item, tooltip, data) end
end)
