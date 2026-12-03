-- The checklist's ground, all of it computed here: each map's grid from the game's own size
-- of it, the cells seen from every "at" record of Harvest's journal (HarvestDB.chunks: the
-- save keeps every chunk) and this session's path as Harvest writes it (Harvest.On), each
-- seen whole or only walked by the nameplate settings of its session's header, and what the
-- walking maps Sources.lua gives (when it has any) say of each cell: ground, water swum, none,
-- none a walk from where players are reaches, levels too far apart for a path with no height.
-- Every record, read back or live, goes on to C.OnRecord's takers (Questions.lua). The checklist
-- keeps no table of its own.
local C = HarvestChecklist
local G = C.Grid

local seen = {}     -- uiMapID -> { [cell] = true }
local whole = {}    -- uiMapID -> { [cell] = time }: first seen with every creature's plate showing (G.Visit)
local visited = {}  -- uiMapID -> { [cell] = missing }: seen, never whole, with ground
local off = {}      -- uiMapID -> { [cell] = "none" | "unreachable" }: no ground to ask about (C.Walk)
local swim = {}     -- uiMapID -> { [cell] = true }: water swum and no ground (C.Walk)
local levels = {}   -- uiMapID -> { [cell] = true }: levels further apart than RADIUS (C.Walk)
local clear = {}    -- uiMapID -> the cells under no fog: seen, or off
local points = {}   -- uiMapID -> { [cell] = { x, y } }: the first walked point in each cell (a reach's seeds)
local listeners = {}

-- fn() runs whenever a cell turns seen or a cell's questions may have changed (C.Changed), and
-- once the journal is read
function C.OnSeen(fn) listeners[#listeners + 1] = fn end
local function tell()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
end
C.Changed = tell

-- fn(rec, time, reach, character) for every record of Harvest's: the journal's as it is read,
-- then each live one as Harvest writes it (time the server's then, reach the yards its
-- session's nameplates reached, character the ID its session header names, nil when none); a
-- record reaches each taker once
local takers = {}
function C.OnRecord(fn) takers[#takers + 1] = fn end
local function take(rec, time, reach, character)
	for _, fn in ipairs(takers) do fn(rec, time, reach, character) end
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

-- the point x, y of map, at time, sees its cells under plates (G.Plates): each turns seen,
-- and whole or visited (G.Visit; a visited cell keeps what every visit lacked, G.Both);
-- true when any cell changed
local function see(map, x, y, plates, time)
	local m = C.Map(map)
	if not m then return false end
	seen[map], clear[map] = seen[map] or {}, clear[map] or {}
	whole[map], visited[map] = whole[map] or {}, visited[map] or {}
	local set, shut, full, part, none = seen[map], clear[map], whole[map], visited[map], off[map] or {}
	points[map] = points[map] or {}
	local here = G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
	if here and not points[map][here] then points[map][here] = { x = x, y = y } end
	local changed = false
	G.Visit(m, x, y, plates, function(cell, missing)
		if not set[cell] then set[cell], shut[cell], changed = true, true, true end
		if full[cell] or none[cell] then return end
		if missing == 0 then
			full[cell], part[cell], changed = time or true, nil, true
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
	elseif rec.kind == "at" and rec.x and walking(rec.as) and see(rec.map, rec.x, rec.y, plates, GetServerTime()) then
		tell()
	end
	take(rec, GetServerTime(), plates.reach, HarvestCharacterDB and HarvestCharacterDB.id)
end)

-- The journal read once, when first asked (the Explore tab's first show), 4 ms a frame,
-- oldest first: the chunks closed before this session (those closed since came live). The
-- whole save (91 chunks, 593 KB, 15,996 records, 2026-12-02) took 94 ms in plain Lua 5.1 on
-- this PC, read into records and their facts (Questions.lua), the longest chunk 4 ms, so a chunk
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
	local read, chunk, whose -- the chunk being read, its session's nameplate settings and character
	local function each(rec, time)
		if rec.kind == "session" then
			chunk, whose = G.Plates(rec), rec.character
		elseif rec.kind == "at" and rec.x and walking(rec.as) then
			see(rec.map, rec.x, rec.y, chunk or G.Plates(), time)
		end
		take(rec, time, (chunk or G.Plates()).reach, whose)
	end
	reading:SetScript("OnUpdate", function(self)
		local start = debugprofilestop()
		local function spent() return debugprofilestop() - start >= BUDGET end
		while (read or #queue > 0) and not spent() do
			if not read then read, chunk, whose = C.Records.Reader(HarvestDB.chunks[table.remove(queue)]), nil, nil end
			if read(each, spent) then read = nil end
		end
		if read or #queue > 0 then return end
		self:SetScript("OnUpdate", nil)
		ready = true
		tell()
	end)
end
function C.Ready() return ready end

-- The walking maps (Sources.Ground: terrain, water, buildings, slopes too steep to climb, the
-- sea the game tires you in left out), each map read once a session when first asked, after
-- the journal (its walked points seed the reach), tile by tile in slices, out of a fight. First,
-- once a session for each instance map, where walks from where players are get to
-- (Sources.Reach: the database's fixed places and every cell's first walked point). A cell is
-- then ground, water (swum), "none" (no ground or water) or "unreachable" (only what no walk
-- gets to), neither asked about; and a cell of ground or water may have levels further apart
-- than RADIUS, which a path with no height cannot tell apart. Where the walking maps
-- cannot tell (not in memory, instances, other maps), cells stay as they are and the map is
-- read again when next asked. Without walking maps, nothing is read and every cell is ground.
local reads = {}   -- uiMapID -> "reading", "read", or "partial" (some tiles unread)
local jobs = {}    -- { map, m, inst, top, left, tiles, found, unknown, partial }, oldest first
local reaches = {} -- instance map -> { handle (Sources.Reach's), done }
local reader

-- the walked points on instance map inst, in its world frame: a reach's seeds
local function seedsOn(inst)
	local out = {}
	for map, cells in pairs(points) do
		local m = C.Map(map)
		local i, pos = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
		if m and i == inst and pos and not hidden(i) and not hidden(pos.x) and not hidden(pos.y) then
			for _, p in pairs(cells) do
				out[#out + 1] = { x = pos.x - p.y * m.h / 1000, y = pos.y - p.x * m.w / 1000 }
			end
		end
	end
	return out
end

local function finish(job)
	local none, wet, high = {}, {}, {}
	local shut, full, part, f = clear[job.map] or {}, whole[job.map] or {}, visited[job.map] or {}, job.found
	for cell = 0, job.m.cols * job.m.rows - 1 do
		local kind = not job.unknown[cell] and G.Kind(f, cell)
		if kind then
			if kind == "ground" or kind == "water" then
				wet[cell] = kind == "water" or nil
				high[cell] = f.levels[cell] or nil
			else
				none[cell] = kind
				shut[cell], full[cell], part[cell] = true, nil, nil
			end
		end
	end
	off[job.map], swim[job.map], levels[job.map], clear[job.map] = none, wet, high, shut
	reads[job.map] = job.partial and "partial" or "read"
	tell()
end
local function readTiles(self)
	if InCombatLockdown() or not ready then return end
	local start = debugprofilestop()
	local function left() return BUDGET - (debugprofilestop() - start) end
	while jobs[1] and left() > 0 do
		local job = jobs[1]
		local r = reaches[job.inst]
		if not r then
			r = { handle = C.Sources.Reach(job.inst, seedsOn(job.inst)) }
			reaches[job.inst] = r
		end
		if r.handle and not r.done then
			local done = r.handle.Step(left())
			if done == false then return end
			-- nil: no reach now (its walking data not in memory): this read goes without, the next tries again
			r.done = done
			if not done then reaches[job.inst] = nil end
		end
		local tile = job.tiles[#job.tiles]
		if tile then
			local s, x0, y0, cs, cells, spread = C.Sources.Ground(job.inst, tile.x, tile.y, r.done and r.handle or nil, left())
			if s == true then return end
			table.remove(job.tiles)
			if s == nil then
				job.partial = true
				tile.cells(function(cell) job.unknown[cell] = true end)
			elseif s then
				G.Ground(job.m, job.top, job.left, s, x0, y0, cs, cells, spread, G.RADIUS, job.found)
			end
		else
			table.remove(jobs, 1)
			finish(job)
		end
	end
	if not jobs[1] then self:SetScript("OnUpdate", nil) end
end
function C.Walk(map)
	if reads[map] == "reading" or reads[map] == "read" or not C.Map(map) or not C.Sources.HasGround() then return end
	-- the map's top left in the world (x north, y west) and the instance map it lies on
	local inst, pos = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
	if not (inst and pos) or hidden(inst) or hidden(pos.x) or hidden(pos.y) then return end
	local job = { map = map, m = C.Map(map), inst = inst, top = pos.x, left = pos.y, tiles = {}, unknown = {},
		found = { ground = {}, water = {}, missed = {}, levels = {} } }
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
-- map's cells with no ground to ask about, { [cell] = "none" (no ground or water) |
-- "unreachable" (only ground no walk from where players are gets to) }, as far as read
function C.Off(map) return off[map] or {} end
-- map's cells of water swum with no ground, { [cell] = true }
function C.Swim(map) return swim[map] or {} end
-- map's cells whose levels lie further apart than RADIUS, { [cell] = true }
function C.Levels(map) return levels[map] or {} end
-- map's cells under no fog (seen, or off), { [cell] = true }
function C.Clear(map) return clear[map] or {} end
-- map's cells seen whole, { [cell] = time (the server's, first) }, and its cells seen and never
-- whole, { [cell] = missing } (G.Visit), neither holding an off cell
function C.Whole(map) return whole[map] or {} end
function C.Visited(map) return visited[map] or {} end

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
