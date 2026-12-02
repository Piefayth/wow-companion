-- The checklist's state, all of it computed here: each map's grid from the game's own size
-- of it, and the cells seen from every "at" record of Harvest's journal (HarvestDB.chunks:
-- the save keeps every chunk) and this session's path as Harvest writes it (Harvest.On).
-- The checklist keeps no table of its own.
local C = HarvestChecklist
local G = C.Grid

local seen = {}   -- uiMapID -> { [cell] = true }
local listeners = {}

-- fn() runs whenever a cell turns seen, and once the journal is read
function C.OnSeen(fn) listeners[#listeners + 1] = fn end
local function tell()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
end

-- A map's grid (Grid.lua's G.Map), from its size in yards as the game gives it (the
-- hybrid minimap's C_Map.GetMapWorldSize); false for a map with no size (an instance)
-- and for a continent or the world, whose ground is their zones'.
local hidden = issecretvalue or function() return false end
local maps = {}
function C.Map(map)
	if maps[map] ~= nil then return maps[map] end
	local w, h = C_Map.GetMapWorldSize(map)
	local info = C_Map.GetMapInfo(map)
	local m = false
	if w and h and not hidden(w) and not hidden(h) and w > 0 and h > 0
		and info and info.mapType and info.mapType >= Enum.UIMapType.Zone then
		m = G.Map(w, h)
	end
	maps[map] = m
	return m
end

-- the point x, y of map sees its cells; true when one of them was not seen before
local function see(map, x, y)
	local m = C.Map(map)
	if not m then return false end
	seen[map] = seen[map] or {}
	local set, new = seen[map], false
	G.Seen(m, x, y, function(cell)
		if not set[cell] then
			set[cell], new = true, true
		end
	end)
	return new
end

-- the path points that see the ground: on foot or as a ghost, not on a taxi (how far
-- below a flight the ground lies is unmeasured)
local function walking(as) return as == nil or as == "ghost" end

Harvest.On(function(rec)
	if rec.kind == "at" and rec.x and walking(rec.as) and see(rec.map, rec.x, rec.y) then tell() end
end)

-- The journal read once, when first asked (the Explore tab's first show), a few chunks a
-- frame: the whole save (76 chunks, 431 KB, 2026-12-02) took 28 ms in plain Lua 5.1 on
-- this PC, at most 2 ms a chunk. C.Ready() says whether it is done.
local BUDGET = 4 -- milliseconds a frame
local reading, ready
function C.Read()
	if reading then return end
	local queue = {}
	for _, text in pairs(HarvestDB and HarvestDB.chunks or {}) do queue[#queue + 1] = text end
	reading = CreateFrame("Frame")
	reading:SetScript("OnUpdate", function(self)
		local start = debugprofilestop()
		while #queue > 0 and debugprofilestop() - start < BUDGET do
			G.Steps(table.remove(queue), function(map, x, y, as)
				if x and walking(as) then see(map, x, y) end
			end)
		end
		if #queue > 0 then return end
		self:SetScript("OnUpdate", nil)
		ready = true
		tell()
	end)
end
function C.Ready() return ready end

-- map's cells seen, { [cell] = true }, and how many of them
function C.Seen(map)
	local set, n = seen[map] or {}, 0
	for _ in pairs(set) do n = n + 1 end
	return set, n
end

-- Where the player stands: uiMapID, and x, y in yards from the map's top left, on a
-- gridded map; the map alone elsewhere or when the game gives no place.
function C.Here()
	local map = C_Map.GetBestMapForUnit("player")
	if not map or hidden(map) or not C.Map(map) then return map end
	local pos = C_Map.GetPlayerMapPosition(map, "player")
	if not pos or hidden(pos.x) or hidden(pos.y) then return map end
	local m = C.Map(map)
	return map, pos.x * m.w, pos.y * m.h
end
