-- Quests the map offers: one "questline" record of the player's map whenever its list
-- changes in a session. Per available quest its ID, its quest line's, and where its
-- giver stands on that map. Read as Blizzard's world map reads them
-- (QuestOfferDataProvider): on a map that shows quests (not a world, continent or
-- cosmic map), the server is asked for the map's quest lines
-- (C_QuestLine.RequestQuestLinesForMap) when the player's map changes (the zone events and the path's,
-- H.MapChanged) and when the
-- game says it needs asking again; C_QuestLine.GetAvailableQuestLines when the game
-- says they have come (QUESTLINE_UPDATE) and when the quest log changes. Out of a fight.
--
-- Measurement m16: whether Forever supplies them, "m16.calls" (lists read) against
-- "m16.some" (lists holding any).
local H = Harvest

local NO_QUESTS = { [Enum.UIMapType.Cosmic] = true, [Enum.UIMapType.World] = true, [Enum.UIMapType.Continent] = true }

-- the player's map, when it is one that shows quests
local function map()
	local m = H.Place()
	local info = m and C_Map.GetMapInfo(m)
	if info and not NO_QUESTS[info.mapType] then return m end
end

local asked
H.Hook("reset", "Questlines", function() asked = nil end)

local ask = H.Calm(function()
	local m = map()
	if not m or m == asked then return end
	asked = m
	C_QuestLine.RequestQuestLinesForMap(m)
end)

local read = H.Calm(function()
	local m = map()
	if not m or asked ~= m then return end
	local lines = H.Read("questline.list", C_QuestLine.GetAvailableQuestLines(m))
	if not lines then return end
	H.Count("m16.calls")
	if #lines > 0 then H.Count("m16.some") end
	local rows = {}
	for _, info in ipairs(lines) do
		local x, y = H.Point("questline", info)
		local r = { quest = H.Read("questline.quest", info.questID), line = H.Read("questline.line", info.questLineID), x = x, y = y }
		if not r.quest or not x then return end
		rows[#rows + 1] = r
	end
	table.sort(rows, function(a, b) return a.quest < b.quest end)
	local rec = { kind = "questline", map = m, rows = rows }
	if H.Changed("questline" .. m, rec) then H.Write(rec) end
end)

H.MapChanged("Questlines", ask)
H.Events("Questlines", {
	PLAYER_ENTERING_WORLD = ask,
	ZONE_CHANGED_NEW_AREA = ask,
	ZONE_CHANGED = ask,
	ZONE_CHANGED_INDOORS = ask,
	QUESTLINE_UPDATE = function(requestRequired)
		if requestRequired then
			asked = nil
			ask()
		else
			read()
		end
	end,
	QUEST_LOG_UPDATE = read,
})
