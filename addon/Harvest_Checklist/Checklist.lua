-- The checklist's ground, all of it computed here: each map's grid from the game's own size
-- of it, the cells seen from every "at" record of Harvest's journal (HarvestDB.chunks: the
-- save keeps every chunk) and this session's path as Harvest writes it (Harvest.On), each
-- complete or only visited by the nameplate settings of its session's header, and the
-- cells with no walkable ground from the walking maps Sources.lua gives, when it has any. Every
-- record, read back or live, goes on to C.OnRecord's takers (Tasks.lua). The checklist
-- keeps no table of its own.
local C = HarvestChecklist
local G = C.Grid

local seen = {}     -- uiMapID -> { [cell] = true }
local complete = {} -- uiMapID -> { [cell] = true }: seen with every creature's plate showing (G.Visit)
local visited = {}  -- uiMapID -> { [cell] = missing }: seen, not complete, with ground
local off = {}      -- uiMapID -> { [cell] = true }: no walkable ground in it (C.Walk)
local closed = {}   -- uiMapID -> the cells that are no task: seen, or with no ground
local listeners = {}

-- fn() runs whenever a cell turns seen or a cell's tasks may have changed (C.Changed), and
-- once the journal is read
function C.OnSeen(fn) listeners[#listeners + 1] = fn end
local function tell()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
end
C.Changed = tell

-- fn(rec, time) for every record of Harvest's: the journal's as it is read, then each live one
-- as Harvest writes it (time the server's then); a record reaches each taker once
local takers = {}
function C.OnRecord(fn) takers[#takers + 1] = fn end
local function take(rec, time)
	for _, fn in ipairs(takers) do fn(rec, time) end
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

-- the point x, y of map sees its cells under plates (G.Plates): each turns seen, and
-- complete or visited (G.Visit; a visited cell keeps what every visit lacked, G.Both);
-- true when any cell changed
local function see(map, x, y, plates)
	local m = C.Map(map)
	if not m then return false end
	seen[map], closed[map] = seen[map] or {}, closed[map] or {}
	complete[map], visited[map] = complete[map] or {}, visited[map] or {}
	local set, shut, full, part, groundless = seen[map], closed[map], complete[map], visited[map], off[map] or {}
	local changed = false
	G.Visit(m, x, y, plates, function(cell, missing)
		if not set[cell] then set[cell], shut[cell], changed = true, true, true end
		if full[cell] or groundless[cell] then return end
		if missing == 0 then
			full[cell], part[cell], changed = true, nil, true
		else
			local was = part[cell]
			part[cell] = was and G.Both(was, missing) or missing
			changed = changed or part[cell] ~= was
		end
	end)
	return changed
end

-- the path points that see the ground: on foot or as a ghost, not on a taxi (how far
-- below a flight the ground lies is unmeasured)
local function walking(as) return as == nil or as == "ghost" end

-- The nameplate settings of this session, from its header as Harvest tells it (at login,
-- a reload, Record turned on, each new chunk): Harvest reads them only then, so a change
-- in between counts from the next header, as the journal's chunks have it.
local plates = G.Plates({
	nameplateShowFriendlyNpcs = C_CVar.GetCVar("nameplateShowFriendlyNpcs"),
	nameplateShowEnemies = C_CVar.GetCVar("nameplateShowEnemies"),
	nameplateMaxDistance = C_CVar.GetCVar("nameplateMaxDistance"),
})
Harvest.On(function(rec)
	if rec.kind == "session" then
		plates = G.Plates({ nameplateShowFriendlyNpcs = rec.nameplateShowFriendlyNpcs,
			nameplateShowEnemies = rec.nameplateShowEnemies, nameplateMaxDistance = rec.nameplateMaxDistance })
	elseif rec.kind == "at" and rec.x and walking(rec.as) and see(rec.map, rec.x, rec.y, plates) then
		tell()
	end
	take(rec, GetServerTime())
end)

-- The journal read once, when first asked (the Explore tab's first show), 4 ms a frame,
-- oldest first: the chunks closed before this session (those closed since came live). The
-- whole save (91 chunks, 593 KB, 15,996 records, 2026-12-02) took 94 ms in plain Lua 5.1 on
-- this PC, read into records and their facts (Tasks.lua), the longest chunk 4 ms, so a chunk
-- is read in parts. C.Ready() says whether it is done.
local BUDGET = 4 -- milliseconds a frame
local before = HarvestDB and HarvestDB.seq or 0 -- the last chunk closed before this session
local reading, ready
function C.Read()
	if reading then return end
	local queue = {}
	for n in pairs(HarvestDB and HarvestDB.chunks or {}) do
		if n <= before then queue[#queue + 1] = n end
	end
	table.sort(queue, function(a, b) return a > b end)
	reading = CreateFrame("Frame")
	local read, chunk -- the chunk being read, and its session's nameplate settings
	local function each(rec, time)
		if rec.kind == "session" then
			chunk = G.Plates(rec)
		elseif rec.kind == "at" and rec.x and walking(rec.as) then
			see(rec.map, rec.x, rec.y, chunk or G.Plates())
		end
		take(rec, time)
	end
	reading:SetScript("OnUpdate", function(self)
		local start = debugprofilestop()
		local function spent() return debugprofilestop() - start >= BUDGET end
		while (read or #queue > 0) and not spent() do
			if not read then read, chunk = C.Records.Reader(HarvestDB.chunks[table.remove(queue)]), nil end
			if read(each, spent) then read = nil end
		end
		if read or #queue > 0 then return end
		self:SetScript("OnUpdate", nil)
		ready = true
		tell()
	end)
end
function C.Ready() return ready end

-- Walkable ground (Sources.Ground, walking maps: terrain, water, buildings, slopes too steep
-- to climb): map's cells with none read once a session, when first asked, tile by tile (a
-- decompress and a pass over a tile's 16,384 cells; a zone has 15 to 280 tiles), out of a
-- fight. A cell is called groundless only when every tile it lies in was read and none has
-- ground in it: where the walking maps cannot tell (not in memory, or not reaching
-- instances and other maps), cells stay tasks, and the map is read again when next asked.
-- Without walking maps, nothing is read and no cell is groundless.
local reads = {}  -- uiMapID -> "reading", "done", or "partial" (some tiles unread)
local jobs = {}   -- { map, m, inst, top, left, tiles, found, unknown, partial }, oldest first
local reader
local function finish(job)
	local set, shut, full, part = {}, closed[job.map] or {}, complete[job.map] or {}, visited[job.map] or {}
	for cell = 0, job.m.cols * job.m.rows - 1 do
		if not job.found[cell] and not job.unknown[cell] then
			set[cell], shut[cell], full[cell], part[cell] = true, true, nil, nil
		end
	end
	off[job.map], closed[job.map] = set, shut
	reads[job.map] = job.partial and "partial" or "done"
	tell()
end
local function readTiles(self)
	if InCombatLockdown() then return end
	local start = debugprofilestop()
	while jobs[1] and debugprofilestop() - start < BUDGET do
		local job = jobs[1]
		local tile = table.remove(job.tiles)
		if tile then
			local s, x0, y0, cs, cells = C.Sources.Ground(job.inst, tile.x, tile.y)
			if s == nil then
				job.partial = true
				tile.cells(function(cell) job.unknown[cell] = true end)
			elseif s then
				G.Ground(job.m, job.top, job.left, s, x0, y0, cs, cells, job.found)
			end
		else
			table.remove(jobs, 1)
			finish(job)
		end
	end
	if not jobs[1] then self:SetScript("OnUpdate", nil) end
end
function C.Walk(map)
	if reads[map] == "reading" or reads[map] == "done" or not C.Map(map) or not C.Sources.HasGround() then return end
	-- the map's top left in the world (x north, y west) and the instance map it lies on
	local inst, pos = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
	if not (inst and pos) or hidden(inst) or hidden(pos.x) or hidden(pos.y) then return end
	local job = { map = map, m = C.Map(map), inst = inst, top = pos.x, left = pos.y, tiles = {}, found = {}, unknown = {} }
	G.Tiles(job.m, job.top, job.left, function(x, y, cells)
		job.tiles[#job.tiles + 1] = { x = x, y = y, cells = cells }
	end)
	reads[map] = "reading"
	jobs[#jobs + 1] = job
	reader = reader or CreateFrame("Frame")
	reader:SetScript("OnUpdate", readTiles)
end

-- map's cells seen, { [cell] = true }
function C.Seen(map) return seen[map] or {} end
-- map's cells with no walkable ground, { [cell] = true }, as far as read
function C.Off(map) return off[map] or {} end
-- map's cells that are no task (seen, or with no ground), { [cell] = true }
function C.Closed(map) return closed[map] or {} end
-- map's complete cells, { [cell] = true }, and its visited ones, { [cell] = missing } (G.Visit),
-- neither holding a cell with no ground
function C.Complete(map) return complete[map] or {} end
function C.Visited(map) return visited[map] or {} end
-- map's complete cells, its visited ones, and its cells with ground: n, n, total
function C.Count(map)
	local m = C.Map(map)
	if not m then return 0, 0, 0 end
	local total, full, part = m.cols * m.rows, 0, 0
	for _ in pairs(C.Off(map)) do total = total - 1 end
	for _ in pairs(C.Complete(map)) do full = full + 1 end
	for _ in pairs(C.Visited(map)) do part = part + 1 end
	return full, part, total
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
