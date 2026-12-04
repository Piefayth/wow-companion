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
-- The same way, the map's graveyards and dungeon entrances (schema 17; the 2026-12-04 audit's 6),
-- as Blizzard's map reads them (SelectableGraveyardDataProvider, DungeonEntranceDataProvider): a
-- "graveyard" record (C_DeathInfo.GetGraveyardsForMap: per graveyard its ID, its AreaPOI, place and
-- whether it can be chosen) and an "entrance" record (C_EncounterJournal.GetDungeonEntrancesForMap:
-- per entrance its journal instance, AreaPOI and place), each once per change of a map's list in a
-- session. Measurement m37: whether Forever fills them ("m37.graveyards" lists read, ".some" holding any;
-- the same for "m37.entrances").
local H = Harvest

local look = H.Calm(function()
	local m = H.Place()
	if not m then return end
	local ids = C_AreaPoiInfo.GetAreaPOIForMap(m) or {}
	H.Count("m18.calls")
	if #ids > 0 then H.Count("m18.some") end
	local rows = {}
	for _, id in ipairs(ids) do
		local info = C_AreaPoiInfo.GetAreaPOIInfo(m, id)
		if info then
			local x, y = H.Point("poi", info.position)
			local r = { poi = H.Read("poi.id", info.areaPoiID), x = x, y = y, texture = H.Read("poi.texture", info.textureIndex),
				faction = H.Read("poi.faction", info.factionID), link = H.Read("poi.link", info.linkedUiMapID) }
			if r.poi then rows[#rows + 1] = r end
		end
	end
	table.sort(rows, function(a, b) return a.poi < b.poi end)
	local rec = { kind = "poi", map = m, rows = rows }
	if H.Changed("poi" .. m, rec) then H.Write(rec) end

	rows = {}
	local graves = C_DeathInfo.GetGraveyardsForMap(m) or {}
	H.Count("m37.graveyards")
	if #graves > 0 then H.Count("m37.graveyards.some") end
	for _, info in ipairs(graves) do
		local x, y = H.Point("graveyard", info.position)
		local r = { graveyard = H.Read("graveyard.id", info.graveyardID), poi = H.Read("graveyard.poi", info.areaPoiID), x = x, y = y,
			selectable = H.Read("graveyard.selectable", info.isGraveyardSelectable) }
		if r.graveyard then rows[#rows + 1] = r end
	end
	table.sort(rows, function(a, b) return a.graveyard < b.graveyard end)
	rec = { kind = "graveyard", map = m, rows = rows }
	if H.Changed("graveyard" .. m, rec) then H.Write(rec) end

	rows = {}
	local doors = C_EncounterJournal.GetDungeonEntrancesForMap(m) or {}
	H.Count("m37.entrances")
	if #doors > 0 then H.Count("m37.entrances.some") end
	for _, info in ipairs(doors) do
		local x, y = H.Point("entrance", info.position)
		local r = { instance = H.Read("entrance.instance", info.journalInstanceID), poi = H.Read("entrance.poi", info.areaPoiID), x = x, y = y }
		if r.instance then rows[#rows + 1] = r end
	end
	table.sort(rows, function(a, b) return a.instance < b.instance end)
	rec = { kind = "entrance", map = m, rows = rows }
	if H.Changed("entrance" .. m, rec) then H.Write(rec) end
end)

H.MapChanged(look)
H.Events({
	PLAYER_ENTERING_WORLD = look,
	ZONE_CHANGED_NEW_AREA = look,
	ZONE_CHANGED = look,
	ZONE_CHANGED_INDOORS = look,
	AREA_POIS_UPDATED = look,
})
