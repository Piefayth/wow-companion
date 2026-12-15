-- Points of interest on the map: one "poi" record of the player's map whenever its
-- list changes in a session. Per POI its AreaPOI ID, its place on that map, its icon
-- (textureIndex, where the game gives one), the faction it belongs to and the map it
-- leads into, where given. Read as Blizzard's world map reads them (AreaPOIDataProvider):
-- C_AreaPoiInfo.GetAreaPOIForMap, then C_AreaPoiInfo.GetAreaPOIInfo of each, at each
-- change of map (the zone events and the path's, H.MapChanged) and on AREA_POIS_UPDATED. Out of a fight.
--
-- Measurement m18: whether Forever supplies them, "m18.calls" (lists read) against
-- "m18.some" (lists holding any).
--
-- The map's graveyards as Blizzard's map reads them (SelectableGraveyardDataProvider): a "graveyard"
-- record (C_DeathInfo.GetGraveyardsForMap: per graveyard its ID, its AreaPOI, place and whether it can
-- be chosen) of the player's map, read only when the server's list has come (REQUEST_CEMETERY_LIST_RESPONSE,
-- CEMETERY_PREFERENCE_UPDATED, the provider's own two events), so an empty list is the server's answer;
-- once per change of a map's list in a session (schema 25: before it, read at each change of map,
-- before any answer, an empty list said nothing: 308 reads, every one empty, m37). Measurement m37:
-- "m37.graveyards" lists read, ".some" holding any. (The dungeon entrances' reader,
-- C_EncounterJournal.GetDungeonEntrancesForMap, is gone: it answered nothing on Forever, 308 of 308
-- empty, Orgrimmar's included; the client's own table holds them, WowCompanion_Travel's.)
local H = Harvest

local look = H.Calm(function()
	local m = H.Place()
	if not m then return end
	local ids = H.Read("poi.list", C_AreaPoiInfo.GetAreaPOIForMap(m))
	if not ids then return end
	H.Count("m18.calls")
	if #ids > 0 then H.Count("m18.some") end
	local rows = {}
	for _, id in ipairs(ids) do
		local info = C_AreaPoiInfo.GetAreaPOIInfo(m, id)
		if info then
			local x, y = H.Point("poi", info.position)
			local r = { poi = H.Read("poi.id", info.areaPoiID), x = x, y = y, texture = H.Read("poi.texture", info.textureIndex),
				faction = H.Read("poi.faction", info.factionID), link = H.Read("poi.link", info.linkedUiMapID) }
			if not r.poi or not x then return end
			rows[#rows + 1] = r
		else return end
	end
	table.sort(rows, function(a, b) return a.poi < b.poi end)
	local rec = { kind = "poi", map = m, rows = rows }
	if H.Changed("poi" .. m, rec) then H.Write(rec) end
end)

-- the server's list of the map's graveyards, as it answers
local function readGraveyards(m)
	local rows = {}
	local graves = H.Read("graveyard.list", C_DeathInfo.GetGraveyardsForMap(m))
	if not graves then return end
	H.Count("m37.graveyards")
	if #graves > 0 then H.Count("m37.graveyards.some") end
	for _, info in ipairs(graves) do
		local x, y = H.Point("graveyard", info.position)
		local r = { graveyard = H.Read("graveyard.id", info.graveyardID), poi = H.Read("graveyard.poi", info.areaPoiID), x = x, y = y,
			selectable = H.Read("graveyard.selectable", info.isGraveyardSelectable) }
		if not r.graveyard or not x then return end
		rows[#rows + 1] = r
	end
	table.sort(rows, function(a, b) return a.graveyard < b.graveyard end)
	local rec = { kind = "graveyard", map = m, rows = rows }
	if H.Changed("graveyard" .. m, rec) then H.Write(rec) end
end

local function graveyards()
	local map, epoch = H.Place(), H.Epoch()
	if not map then return end
	H.Calm(function()
		if H.Epoch() == epoch and H.Place() == map then readGraveyards(map) end
	end)()
end

H.MapChanged("Pois", look)
H.Events("Pois", {
	PLAYER_ENTERING_WORLD = look,
	ZONE_CHANGED_NEW_AREA = look,
	ZONE_CHANGED = look,
	ZONE_CHANGED_INDOORS = look,
	AREA_POIS_UPDATED = look,
	REQUEST_CEMETERY_LIST_RESPONSE = graveyards,
	CEMETERY_PREFERENCE_UPDATED = graveyards,
})
