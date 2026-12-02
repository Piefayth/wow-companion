-- The checklist's state: the Walk tasks of every gridded map and the ground seen, live.
-- What was seen comes from three places, each a set of path points: Harvest_Tasks's
-- Tasks.lua (written on the PC up to its chunk `seq`, loaded when the Explore tab first
-- shows), the journal's chunks after it (HarvestDB, kept in the save), and this session's
-- path as Harvest writes it (Harvest.On). The checklist keeps no table of its own.
local C = HarvestChecklist
local G = C.Grid

local tasks       -- HarvestTasks, once loaded
local seen = {}   -- uiMapID -> { [cell] = true }
local early = {}  -- this session's walking points before the tasks loaded: { map, x, y }
local listeners = {}

-- fn() runs whenever a cell turns seen
function C.OnSeen(fn) listeners[#listeners + 1] = fn end

-- the point x, y of map sees its cells; true when one of them was not seen before
local function see(map, x, y)
	local m = tasks.maps[map]
	if not m then return false end
	seen[map] = seen[map] or {}
	local set, new = seen[map], false
	G.Seen(tasks, m, x, y, function(cell)
		if not set[cell] then
			set[cell], new = true, true
		end
	end)
	return new
end

-- the path points that see the ground: on foot or as a ghost (harvest.py's WALKING)
local function walking(as) return as == nil or as == "ghost" end

-- The tasks, loaded on first asking; nil when Harvest_Tasks holds none yet.
function C.Tasks()
	if tasks then return tasks end
	if not C_AddOns.IsAddOnLoaded("Harvest_Tasks") then C_AddOns.LoadAddOn("Harvest_Tasks") end
	if type(HarvestTasks) ~= "table" or type(HarvestTasks.maps) ~= "table" then return nil end
	tasks = HarvestTasks
	for map, m in pairs(tasks.maps) do seen[map] = G.Runs(m.seen) end
	-- the journal's chunks the file was made without: all of them for another install's
	local d = HarvestDB
	local after = d and d.install == tasks.install and tasks.seq or 0
	for n, text in pairs(d and d.chunks or {}) do
		if n > after then
			G.Steps(text, function(map, x, y, as)
				if x and walking(as) then see(map, x, y) end
			end)
		end
	end
	for _, p in ipairs(early) do see(p[1], p[2], p[3]) end
	early = nil
	return tasks
end

Harvest.On(function(rec)
	if rec.kind ~= "at" or not rec.x or not walking(rec.as) then return end
	if not tasks then
		if early then early[#early + 1] = { rec.map, rec.x, rec.y } end
		return
	end
	if see(rec.map, rec.x, rec.y) then
		for _, fn in ipairs(listeners) do
			local ok, err = pcall(fn)
			if not ok then geterrorhandler()(err) end
		end
	end
end)

-- map's cells seen, { [cell] = true }, and how many of them
function C.Seen(map)
	local set, n = seen[map] or {}, 0
	for _ in pairs(set) do n = n + 1 end
	return set, n
end

-- Where the player stands: uiMapID, and x, y in yards from the map's top left, on a
-- gridded map; nil elsewhere (an instance, a continent) or when the game gives no place.
local hidden = issecretvalue or function() return false end
function C.Here()
	local map = C_Map.GetBestMapForUnit("player")
	if not map or hidden(map) or not (tasks and tasks.maps[map]) then return map end
	local pos = C_Map.GetPlayerMapPosition(map, "player")
	if not pos or hidden(pos.x) or hidden(pos.y) then return map end
	local m = tasks.maps[map]
	return map, pos.x * m.w, pos.y * m.h
end
