-- Flight masters on the map: one "taxi" record of the player's map whenever its list
-- changes in a session (the first look at each map, and a flight path learned). Per
-- node its TaxiNodes ID, its place on that map, its faction (Enum.FlightPathFaction)
-- and whether this character knows it. Read as Blizzard's world map reads them
-- (FlightPointDataProvider): C_TaxiMap.GetTaxiNodesForMap, at each change of map (the zone events
-- and the path's, H.MapChanged) and on TAXI_NODE_STATUS_CHANGED. Out of a fight. Blizzard's map
-- asks it only of a map C_TaxiMap.ShouldMapShowTaxiNodes says shows them, which on Forever was
-- no map walked (1,424 looks, 0 lists: the 2026-12-04 audit's 4), so it is asked whatever that
-- says, and the answer counted.
--
-- Measurement m17: whether Forever supplies them, "m17.calls" (lists read) against
-- "m17.some" (lists holding any); "m17.unshown", lists asked of a map said to show none, and
-- "m17.unshown.some" those holding any.
--
-- A flight master's own node: one "flight" record as its flight map opens (TAXIMAP_OPENED, once per
-- change in a session), as Polestar's recorder reads it: C_TaxiMap.GetAllTaxiNodes of the player's
-- continent, the node whose state is Current (Enum.FlightPathState) is the master's (node), and per
-- node of that list its state (reach) and, where it can be flown to, its cost in copper (TaxiNodeCost of its
-- slot, as Blizzard's flight map asks it), with the master's ID and the player's place.
local H = Harvest

local look = H.Calm(function()
	local m = H.Place()
	if not m then return end
	local shown = C_TaxiMap.ShouldMapShowTaxiNodes(m)
	local nodes = C_TaxiMap.GetTaxiNodesForMap(m) or {}
	H.Count("m17.calls")
	if #nodes > 0 then H.Count("m17.some") end
	if not shown then
		H.Count("m17.unshown")
		if #nodes > 0 then H.Count("m17.unshown.some") end
	end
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

-- the player's continent: the map the flight map's list is of
local function continent()
	local m = H.Read("flight.map", C_Map.GetBestMapForUnit("player"))
	for _ = 1, 8 do
		local info = m and C_Map.GetMapInfo(m)
		if not info then return m end
		if info.mapType == Enum.UIMapType.Continent then return m end
		m = info.parentMapID
	end
	return m
end

local function flight()
	local m = continent()
	if not m then return end
	local rows, node = {}, nil
	for _, info in ipairs(C_TaxiMap.GetAllTaxiNodes(m) or {}) do
		local id, state = H.Read("flight.node", info.nodeID), H.Read("flight.state", info.state)
		if id then
			local slot = H.Read("flight.slot", info.slotIndex)
			local r = { node = id, reach = state,
				cost = state == Enum.FlightPathState.Reachable and slot and H.Read("flight.cost", TaxiNodeCost(slot)) or nil }
			rows[#rows + 1] = r
			if state == Enum.FlightPathState.Current then node = id end
		end
	end
	table.sort(rows, function(a, b) return a.node < b.node end)
	local src, id = H.Parse(H.Read("flight.guid", UnitGUID("npc")))
	local map, x, y = H.Place()
	local rec = { kind = "flight", src = src, id = id, node = node, rows = rows }
	if not H.Changed("flight" .. (node or "-"), rec) then return end
	rec.map, rec.x, rec.y = map, x, y
	H.Write(rec)
end

H.MapChanged(look)
H.Events({
	PLAYER_ENTERING_WORLD = look,
	ZONE_CHANGED_NEW_AREA = look,
	ZONE_CHANGED = look,
	ZONE_CHANGED_INDOORS = look,
	TAXI_NODE_STATUS_CHANGED = look,
	TAXIMAP_OPENED = flight,
})
