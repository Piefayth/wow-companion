-- Flight masters on the map: one "taxi" record of the player's map whenever its list
-- changes in a session (the first look at each map, and a flight path learned). Per
-- node its TaxiNodes ID, its place on that map, its faction (Enum.FlightPathFaction)
-- and whether this character knows it. Read as Blizzard's world map reads them
-- (FlightPointDataProvider): C_TaxiMap.GetTaxiNodesForMap on a map that
-- C_TaxiMap.ShouldMapShowTaxiNodes says shows them, at each change of map (the zone events and the path's, H.MapChanged) and on
-- TAXI_NODE_STATUS_CHANGED. Out of a fight.
--
-- Measurement m17: whether Forever supplies them, "m17.calls" (lists read) against
-- "m17.some" (lists holding any); "m17.unshown", looks at a map said to show none.
local H = Harvest

local look = H.Calm(function()
	local m = H.Place()
	if not m then return end
	if not C_TaxiMap.ShouldMapShowTaxiNodes(m) then
		H.Count("m17.unshown")
		return
	end
	local nodes = C_TaxiMap.GetTaxiNodesForMap(m) or {}
	H.Count("m17.calls")
	if #nodes > 0 then H.Count("m17.some") end
	local rows = {}
	for _, info in ipairs(nodes) do
		local x, y = H.Point("taxi", info.position)
		local undiscovered = H.Read("taxi.undiscovered", info.isUndiscovered)
		local r = { node = H.Read("taxi.node", info.nodeID), x = x, y = y, faction = H.Read("taxi.faction", info.faction) }
		if undiscovered ~= nil then r.known = not undiscovered end
		if r.node then rows[#rows + 1] = r end
	end
	table.sort(rows, function(a, b) return a.node < b.node end)
	local rec = { kind = "taxi", map = m, rows = rows }
	if H.Changed("taxi" .. m, rec) then H.Write(rec) end
end)

H.MapChanged(look)
H.Events({
	PLAYER_ENTERING_WORLD = look,
	ZONE_CHANGED_NEW_AREA = look,
	ZONE_CHANGED = look,
	ZONE_CHANGED_INDOORS = look,
	TAXI_NODE_STATUS_CHANGED = look,
})
