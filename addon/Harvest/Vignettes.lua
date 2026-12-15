-- Vignettes: what the game marks beyond nameplate range (rares, treasures, events).
-- One "vignette" record per vignette the game lists in a session: its vignette ID (the
-- client's Vignette table says the rest), what it stands for (the creature or object
-- ID of its GUID), its type (Enum.VignetteType), the quest it rewards, and where it is
-- on the player's map. Read as Blizzard's world map reads them (VignetteDataProvider:
-- GetVignettes, GetVignetteInfo of each, GetVignettePosition on the map shown), out of
-- a fight. One that stands for another player is never recorded.
--
-- Measurement m15: whether Forever lists vignettes at all, "m15.calls" (lists asked
-- for) against "m15.some" (lists holding any).
local H = Harvest

-- An unresolved position stays eligible for the next update.
local function vignette(guid, map)
	local info = C_VignetteInfo.GetVignetteInfo(guid)
	if not info then return false end
	local object = H.Read("vignette.object", info.objectGUID)
	if object and object:match("^Player") then return true end
	local src, id = H.Parse(object)
	local quest = H.Read("vignette.quest", info.rewardQuestID)
	-- on the player's map, else its parents' (SilverDragon's fallback: a vignette may be placed
	-- only on a zone's or continent's map), the map it was placed on written with it
	local x, y
	while map and not x do
		x, y = H.Point("vignette", C_VignetteInfo.GetVignettePosition(guid, map))
		if not x then
			local up = C_Map.GetMapInfo(map)
			map = up and H.Read("vignette.parent", up.parentMapID)
			if map == 0 then map = nil end
		end
	end
	if not x then return false end
	H.Write({ kind = "vignette", vignette = H.Read("vignette.id", info.vignetteID), src = src, id = id,
		type = H.Read("vignette.type", info.type), quest = quest ~= 0 and quest or nil, map = map, x = x, y = y })
	return true
end

local seen = {}
H.Hook("reset", "Vignettes", function() seen = {} end)

local look = H.Calm(function()
	local list = H.Read("vignette.list", C_VignetteInfo.GetVignettes())
	if not list then return end
	H.Count("m15.calls")
	if #list > 0 then H.Count("m15.some") end
	local map = H.Place()
	for _, guid in ipairs(list) do
		guid = H.Read("vignette.guid", guid)
		if guid and not seen[guid] then seen[guid] = vignette(guid, map) end
	end
end)

H.Events("Vignettes", { VIGNETTES_UPDATED = look, VIGNETTE_MINIMAP_UPDATED = look })
