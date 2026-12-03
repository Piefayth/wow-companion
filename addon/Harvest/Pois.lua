-- Points of interest on the map: one "poi" record of the player's map whenever its
-- list changes in a session. Per POI its AreaPOI ID, its place on that map, its icon
-- (textureIndex, where the game gives one), the faction it belongs to and the map it
-- leads into, where given. Read as Blizzard's world map reads them (AreaPOIDataProvider):
-- C_AreaPoiInfo.GetAreaPOIForMap, then C_AreaPoiInfo.GetAreaPOIInfo of each, at each
-- change of map (the zone events and the path's, H.MapChanged) and on AREA_POIS_UPDATED. Out of a fight.
--
-- Measurement m18: whether Forever supplies them, "m18.calls" (lists read) against
-- "m18.some" (lists holding any).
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
end)

H.MapChanged(look)
H.Events({
	PLAYER_ENTERING_WORLD = look,
	ZONE_CHANGED_NEW_AREA = look,
	ZONE_CHANGED = look,
	ZONE_CHANGED_INDOORS = look,
	AREA_POIS_UPDATED = look,
})
