-- Harvest_Checklist, titled "Harvest: Compendium" (needs Harvest, Core and the Agent; reads Loot's
-- tallies when loaded; in the WowCompanion group, so install and the release take it): the
-- Companion window's Compendium tab (BookTab.lua), with no key of its own, all of it computed in
-- game, no PC step. What it says of a thing is what Harvest saw, what the game says of it and,
-- beside them and never folded in, what other players recorded (Claims.lua); nothing of a database.
--
-- The checklist's ground, all of it computed here: each map's grid from the game's own size
-- of it, the cells seen from every "at" record of Harvest's journal (HarvestDB.chunks: the
-- save keeps every chunk) and this session's path as Harvest writes it (Harvest.On), each
-- walked (seen whole: every creature's nameplate could show) or only visited (the nameplate
-- settings of its session's header lacked something: Grid.lua's G.Trusted, a setting a header
-- lacks counting as off; nothing recorded inside an instance stands on a map's cells, and a point
-- within a second of a burst of plate edges, the client's culling, sees nothing: G.Path), and what the
-- walking maps Sources.lua gives (ours, tools/nav; none in instances) say of each cell: ground, water swum, none,
-- none a walk from where players are reaches, ground the game puts on another map ("elsewhere",
-- C.Elsewhere: Game.lua's R.MapAt), levels further apart than a nameplate reaches
-- (each seen once a path point with a height came within that reach of all of it, in 3D). A cell
-- with no ground, unreachable or elsewhere is under no fog. The journal is read as background work
-- (WC.Background) from the first entering of the world (C.ReadProgress, C.LoadLog); the path live through
-- Harvest.On.
-- Every record, read back or live, goes on to C.OnRecord's takers (Creatures.lua, BookTab.lua). The checklist
-- keeps no table of its own.
local C = HarvestChecklist
local G = C.Grid
local R = C.Game -- every read of the game's (Game.lua)

local whole = {}    -- uiMapID -> { [cell] = time }: walked, first seen with every creature's plate showing (G.Visit)
local visited = {}  -- uiMapID -> { [cell] = missing }: visited and never walked, with ground
local off = {}      -- uiMapID -> { [cell] = "none" | "unreachable" | "elsewhere" }: no ground to ask about (C.Walk)
local away = {}     -- uiMapID -> { [cell] = uiMapID or false }: an "elsewhere" cell's map (false: none)
local swim = {}     -- uiMapID -> { [cell] = true }: water swum and no ground (C.Walk)
local tiles = {}    -- instance -> { { s, x0, y0, cs, n }, ... }: the walking maps' tiles C.Ground has read
local levels = {}   -- uiMapID -> { [cell] = true }: levels further apart than G.REACH (C.Walk)
local stacked = {}  -- uiMapID -> { [cell] = { total, unseen = { patch, ... }, when } }: those levels'
                    -- patches (G.Ground's floors) when the walking maps give their heights, and
                    -- the time the last was seen (G.Lifted)
local lifted = {}   -- uiMapID -> { { x, y, z, ze, reach, time }, ... }: the path's points with a
                    -- height, walked under trusted plates (G.Trusted)
local clear = {}    -- uiMapID -> the cells under no fog: walked, or off
local stamps = {}   -- uiMapID -> a count grown at each change of its clear cells (C.ClearStamp)
local points = {}   -- uiMapID -> { [cell] = { x, y, z, ze } }: the first walked point in each cell, or its first with a height (a reach's seeds)
local listeners = {}

-- fn() runs whenever a cell is walked or visited, and once the journal is read
function C.OnSeen(fn) listeners[#listeners + 1] = fn end
local function tell()
	for _, fn in ipairs(listeners) do
		local ok, err = pcall(fn)
		if not ok then geterrorhandler()(err) end
	end
end

-- fn(rec, time, character, reach, scope, events) for every record of Harvest's: the journal's as it
-- is read, then each live one as Harvest writes it (time the server's then, character the ID its
-- session header names, nil when none, reach the nameplates' distance its header gives, yards,
-- scope the UI session Harvest's creature lives are numbered in: the time of the login or reload
-- that began it (this session's too), events the holidays on when it was written, as the
-- header or the last events line gave them: { [eventID] = icon }, nil when unknown (before schema
-- 18, or before the calendar answered)); a record reaches each taker once
local takers = {}
-- the record kinds the journal's read hands on: the checklist's own (its headers, holidays,
-- instances, the path and the plates' edges) and each taker's. A line of another kind is skipped
-- before its fields are read (a soft target, a craft, a gain: a quarter of the journal's lines,
-- which nothing here reads). tools/test_data_coverage.py fails on a kind some reader reads that is
-- not here, so a taker cannot forget one.
local KINDS = { session = true }
-- fn(...) for every record; kinds: the record kinds fn reads, a list (the journal's read skips
-- every kind no taker names; a live record reaches every taker)
function C.OnRecord(fn, kinds)
	takers[#takers + 1] = fn
	for _, k in ipairs(kinds) do KINDS[k] = true end
end
function C.RecordKinds() return KINDS end
-- inside an instance (the session header's or the last instance line's type is not "none"):
-- what is recorded there stands on no open-world map's cells, so the takers get it unplaced
local function take(rec, time, character, reach, inside, scope, events)
	if inside and rec.map then
		local copy = {}
		for k, v in pairs(rec) do copy[k] = v end
		copy.map = nil
		rec = copy
	end
	for _, fn in ipairs(takers) do fn(rec, time, character, reach, scope, events) end
end

-- A map's grid (Grid.lua's G.Map), from its size in yards as the game gives it (the
-- hybrid minimap's C_Map.GetMapWorldSize); false for a map with no size (an instance)
-- and for a continent or the world, whose ground is their zones'.
local maps = {}
function C.Map(map)
	if maps[map] ~= nil then return maps[map] end
	local w, h = R.MapSize(map)
	local info = R.MapInfo(map)
	local m = false
	if w and h and w > 0 and h > 0 and info and info.mapType and info.mapType >= Enum.UIMapType.Zone then
		m = G.Map(w, h)
	end
	maps[map] = m
	return m
end

-- the path's point p (lifted's) sees the stacked levels' patches it came within reach of; true
-- when any did. Only the cells round it are asked: a patch further than reach / CELL cells away
-- lies beyond the reach.
local function lift(map, p)
	local st, m = stacked[map], C.Map(map)
	local here = st and m and G.Cell(m, p.x / 1000 * m.w, p.y / 1000 * m.h)
	if not here then return false end
	local k, row0, col0 = math.ceil(p.reach / G.CELL), math.floor(here / m.cols), here % m.cols
	local changed = false
	for row = math.max(0, row0 - k), math.min(m.rows - 1, row0 + k) do
		for col = math.max(0, col0 - k), math.min(m.cols - 1, col0 + k) do
			local c = st[row * m.cols + col]
			if c and #c.unseen > 0 then
				for i = #c.unseen, 1, -1 do
					if G.Lifted(m, p.x, p.y, p.z, p.ze, p.reach, c.unseen[i]) then
						table.remove(c.unseen, i)
						changed = true
					end
				end
				if #c.unseen == 0 then c.when = p.time end
			end
		end
	end
	return changed
end

-- the point x, y of map, at time, sees its cells under plates (G.Plates): each turns walked
-- (whole) or visited (G.Visit; a visited cell keeps what every visit lacked, G.Both); with its
-- height z (ze its error), the stacked levels it reaches (lift); true when any cell changed
local function see(map, x, y, plates, time, z, ze)
	local m = C.Map(map)
	if not m then return false end
	clear[map], whole[map], visited[map] = clear[map] or {}, whole[map] or {}, visited[map] or {}
	local shut, full, part, none = clear[map], whole[map], visited[map], off[map] or {}
	points[map] = points[map] or {}
	local here = G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
	-- a cell's earliest point, or its earliest with a height (it tells which floor it was on): by its
	-- time, never by which arrived first (live points fold before the journal's older ones)
	local was = here and points[map][here]
	if here and (not was or (z and not was.z) or ((z ~= nil) == (was.z ~= nil) and time and was.t and time < was.t)) then
		points[map][here] = { x = x, y = y, z = z, ze = ze, t = time }
	end
	local changed = false
	G.Visit(m, x, y, plates, function(cell, missing)
		-- a cell walked keeps the earliest time it was (whichever record arrived first)
		if full[cell] then
			if missing == 0 and time and full[cell] ~= true and time < full[cell] then full[cell] = time end
			return
		end
		if none[cell] then return end
		if missing == 0 then
			full[cell], shut[cell], part[cell], changed = time or true, true, nil, true
			stamps[map] = (stamps[map] or 0) + 1
		else
			local was = part[cell]
			part[cell] = was and G.Both(was, missing) or missing
			changed = changed or part[cell] ~= was
		end
	end)
	if z and G.Trusted(plates) then
		local p = { x = x, y = y, z = z, ze = ze, reach = G.REACH, time = time or GetServerTime() }
		lifted[map] = lifted[map] or {}
		lifted[map][#lifted[map] + 1] = p
		changed = lift(map, p) or changed
	end
	return changed
end

-- the path points that see the ground: on foot or as a ghost, not on a taxi (how far
-- below a flight the ground lies is unmeasured)
local function walking(as) return as == nil or as == "ghost" end

-- A stream of records (the journal's chunk being read, or the live session) feeds its path's
-- points through G.Path, which holds each a second and drops those a burst of plate edges came
-- near (the client's culling: those points saw less than their plates' reach), then sees the rest
local function path()
	return G.Path(function(p)
		return see(p.map, p.x, p.y, p.plates, p.time, p.z, p.ze)
	end)
end
-- one record of a stream at time under plates: its plate edge or path point to the stream's path,
-- and the points now old enough seen; true when a cell changed
local WALK = {
	edge = function(stream, rec, time) stream.edge(time, rec.ms) end,
	at = function(stream, rec, time, plates, inside)
		if not inside and rec.x and walking(rec.as) then
			stream.point(time, { map = rec.map, x = rec.x, y = rec.y, plates = plates, time = time, z = rec.z, ze = rec.ze })
		end
	end,
}
local function walk(stream, rec, time, plates, inside)
	local w = WALK[rec.kind]
	if w then w(stream, rec, time, plates, inside) end
	-- (a flush only once its oldest held point is due: most records come before)
	if not time or time > stream.due then
		local before = stream.seen
		stream.flush(time)
		return stream.seen ~= before
	end
	return false
end

-- The nameplate settings of this session, from its header as Harvest tells it (at login,
-- a reload, Record turned on, each new chunk): Harvest reads them only then, so a change
-- in between counts from the next header, as the journal's chunks have it. Until the first
-- header the schema is unknown, so nothing walked counts as seen whole (G.Plates).
local PLATES = { "nameplateShowFriendlyNpcs", "nameplateShowEnemies", "nameplateShowEnemyMinus", "nameplateShowAll",
	"nameplateShowOffscreen", "nameplateMaxDistance" }
local function settings(get)
	local out = {}
	for _, name in ipairs(PLATES) do out[name] = get(name) end
	return out
end
local plates = G.Plates(settings(R.CVar))
-- whether a record of this kind says the player is now inside an instance (nil: it says nothing)
local WITHIN = {
	session = function(rec) return rec.instance ~= nil and rec.instance ~= "none" end,
	instance = function(rec) return rec.type ~= nil and rec.type ~= "none" end,
}
local function within(rec)
	local w = WITHIN[rec.kind]
	if w then return w(rec) end
end
-- the kinds that say the holidays on (their events)
local HOLIDAYS = { session = true, events = true }
-- the checklist's own kinds (KINDS, above): its tables'
for _, t in ipairs({ WALK, WITHIN, HOLIDAYS }) do
	for kind in pairs(t) do KINDS[kind] = true end
end
local inside -- the live session's
local events -- the live session's holidays (nil: unknown)
-- the holidays on now as Harvest last recorded them ({ [eventID] = icon }; nil: unknown)
function C.EventsNow() return events end
local live = path()
-- the live path's held points seen once a second has passed, though no record came (the player
-- standing still); the clock runs only while a point is held
local clock = CreateFrame("Frame")
local function tick()
	local before = live.seen
	live.flush(GetServerTime())
	if live.seen ~= before then tell() end
	if live.held() == 0 then clock:SetScript("OnUpdate", nil) end
end
-- A live record is folded as the journal's read will fold it next session, so the Compendium never
-- says one thing before a reload and another after (one path for both): the record as its line
-- (Harvest's Model.Line, the text the journal holds) read back by Records (its values the line's: a
-- raw float live was the line's 14 digits read back), under the UI session's scope and character as
-- its headers give them, at the time it was written (Harvest tells a record as it writes it, in the
-- same second), each chunk's path its own stream, its held points seen as the chunk ends (a header
-- begins the next). tools/test_checklist.py folds a session live and reads its chunks back, and
-- requires the same facts.
local liveScope, liveWhose -- the live session's scope (its login's or reload's header time) and character
local liveHead = { current = true } -- the open chunk's { start, schema }, as the read's; its lines this Harvest's
local fold
-- (only what the journal holds: a record made with Record off is no one's next session)
Harvest.On(function(made, written)
	if not written then return end
	local dt = made.kind == "session" and 0 or GetServerTime() - (liveHead.start or GetServerTime())
	C.Records.Line(Harvest.Model.Line(made, dt), liveHead, fold)
end)
function fold(rec, time)
	local now = within(rec)
	if now ~= nil then inside = now end
	if HOLIDAYS[rec.kind] then events = rec.events end
	if rec.kind == "session" then
		plates, liveWhose = G.Plates(rec), rec.character
		if rec.start == "login" or rec.start == "reload" or not liveScope then liveScope = rec.time end
		local before = live.seen
		live.flush()
		if live.seen ~= before then tell() end
		live = path()
	end
	if walk(live, rec, time, plates, inside) then tell() end
	if live.held() > 0 then clock:SetScript("OnUpdate", tick) end
	take(rec, time, liveWhose, plates.reach, inside, liveScope, events)
end

-- The journal read once, from the first entering of the world (below), as background work (Core's
-- WC.Background: one budget a frame for every slicer, out of a fight; a budget of its own, beside the
-- Compendium's and WC.Background's, made frames of 10.8 ms, tools/load_all.py, 2026-12-05), oldest
-- first: the chunks closed before this session (those closed since came live). The
-- whole save (91 chunks, 593 KB, 15,996 records, 2026-12-02) took 94 ms in plain Lua 5.1 on
-- this PC, read into records and their facts (Creatures.lua, BookTab.lua), the longest chunk 4 ms, so a chunk
-- is read in parts. C.Ready() says whether it is done, C.ReadProgress() how far it is (bytes read
-- of the whole, for the tabs' waiting bar), and C.LoadLog what the read cost (for a look through
-- the strip: when it began and ended, its work, its frames).
local before = HarvestDB and HarvestDB.seq or 0 -- the last chunk closed before this session
local reading, ready
local total, done, at = 0, 0, nil -- the journal's bytes, those of the chunks read whole, the chunk in hand's progress
C.LoadLog = {}
function C.ReadProgress()
	if ready then return total, total end
	return done + (at and at() or 0), total
end
function C.Read()
	if reading then return end
	local queue = {}
	for n, text in pairs(HarvestDB and HarvestDB.chunks or {}) do
		if n <= before then
			queue[#queue + 1] = n
			total = total + #text
		end
	end
	table.sort(queue, function(a, b) return a > b end)
	local log = { began = GetTime(), chunks = #queue, bytes = total, work = 0, frames = 0 }
	C.LoadLog.read = log
	reading = true
	local read, chunk, whose, indoors -- the chunk being read, its session's nameplate settings and character, inside an instance
	local scope -- the UI session being read: the time of the login or reload that began it (chunks run oldest first)
	local held -- the holidays on as the chunk's header or its last events line gave them (nil: unknown)
	local stream -- the chunk's path (path(), above)
	log.dropped = 0 -- path points left out for a burst of plate edges near them
	local function each(rec, time)
		local now = within(rec)
		if now ~= nil then indoors = now end
		if HOLIDAYS[rec.kind] then held = rec.events end
		if rec.kind == "session" then
			chunk, whose = G.Plates(rec), rec.character
			if rec.start == "login" or rec.start == "reload" or not scope then scope = rec.time end
		end
		walk(stream, rec, time, chunk or G.Plates(), indoors)
		take(rec, time, whose, (chunk or G.Plates()).reach, indoors, scope, held)
	end
	local size = 0 -- the chunk in hand's bytes
	WC.Background(function(stop)
		local start = debugprofilestop()
		local function spent() return debugprofilestop() >= stop end
		while (read or #queue > 0) and not spent() do
			if not read then
				local text = HarvestDB.chunks[table.remove(queue)]
				read, at = C.Records.Reader(text, KINDS)
				size, chunk, whose, indoors, stream = #text, nil, nil, nil, path()
			end
			if read(each, spent) then
				stream.flush()
				log.dropped = log.dropped + stream.dropped
				read, at, done = nil, nil, done + size
			end
		end
		log.frames, log.work = log.frames + 1, log.work + debugprofilestop() - start
		if read or #queue > 0 then return false end
		log.ended = GetTime()
		ready = true
		tell()
		return true
	end)
end
function C.Ready() return ready end
-- begun as the world first shows after a login or reload, not at the first look at a tab (the
-- player, 2026-12-04: the Compendium changed beyond recognition when a read begun at its opening
-- ended), so a tab is normally ready when opened; the same slices, never in a fight
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_ENTERING_WORLD")
login:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	C.Read()
end)

-- The walking maps (Sources.Ground: terrain, water, buildings, slopes too steep to climb, the
-- sea the game tires you in left out), each map read once a session when first asked, after
-- the journal (its walked points seed the reach), tile by tile in slices, out of a fight. First,
-- once a session for each instance map, where walks from where players are get to
-- (Sources.Reach: the flight and transport nodes the maps were built with, and every cell's
-- first walked point, its first with a height where one has it). A cell is
-- then ground, water (swum), "none" (no ground or water), "unreachable" (only what no walk
-- gets to) or "elsewhere" (only ground the game puts on another map, C.Elsewhere: a child map's
-- rectangle holds its parent's and neighbours' ground, where the player stands on those maps;
-- measured on Orgrimmar 2026-12-04, 205 of its cells Durotar's, the Barrens', Ashenvale's and
-- Azshara's), none of the last three asked about; and a cell of ground or water may have levels further apart
-- than G.REACH (a plate's reach counts height), each level's patches seen by the path's points with a height (lift) when the
-- walking maps give the levels' heights. Where the walking maps
-- cannot tell (a part that would not load), cells stay as they are and the map is read again
-- when next asked. Where none are installed (instances), nothing is read and every cell is ground.
local reads = {}   -- uiMapID -> "reading", "read", or "partial" (some tiles unread)
local jobs = {}    -- { map, m, inst, top, left, tiles, found, unknown, partial, own }, oldest first
local reaches = {} -- instance map -> { handle (Sources.Reach's), done }

-- the walked points on instance map inst, in its world frame: a reach's seeds
local function seedsOn(inst)
	local out = {}
	for map, cells in pairs(points) do
		local m = C.Map(map)
		local i, top, left = R.MapOrigin(map)
		if m and i == inst then
			for _, p in pairs(cells) do
				out[#out + 1] = { x = top - p.y * m.h / 1000, y = left - p.x * m.w / 1000, z = p.z, ze = p.ze }
			end
		end
	end
	return out
end

local function finish(job)
	local none, wet, high, other = {}, {}, {}, {}
	local shut, full, part, f = clear[job.map] or {}, whole[job.map] or {}, visited[job.map] or {}, job.found
	for cell = 0, job.m.cols * job.m.rows - 1 do
		local kind = not job.unknown[cell] and G.Kind(f, cell)
		if kind then
			if kind == "ground" or kind == "water" then
				wet[cell] = kind == "water" or nil
				high[cell] = f.levels[cell] or nil
			else
				none[cell] = kind
				if kind == "elsewhere" then other[cell] = f.elsewhere[cell] end
				shut[cell], full[cell], part[cell] = true, nil, nil
			end
		end
	end
	local st = {}
	for cell, patches in pairs(f.floors or {}) do
		if high[cell] then st[cell] = { total = #patches, unseen = { unpack(patches) } } end
	end
	off[job.map], swim[job.map], levels[job.map], clear[job.map], stacked[job.map] = none, wet, high, shut, st
	stamps[job.map] = (stamps[job.map] or 0) + 1
	away[job.map] = other
	for _, p in ipairs(lifted[job.map] or {}) do lift(job.map, p) end
	reads[job.map] = job.partial and "partial" or "read"
	tell()
end
-- the maps' tiles read as background work (WC.Background: its stop the frame's one budget); true
-- once none is left
local function readTiles(stop)
	if not ready then return false end
	local function left() return stop - debugprofilestop() end
	while jobs[1] and left() > 0 do
		local job = jobs[1]
		local r = reaches[job.inst]
		if not r then
			r = { handle = C.Sources.Reach(job.inst, seedsOn(job.inst)) }
			reaches[job.inst] = r
		end
		if r.handle and not r.done then
			local done = r.handle.Step(left())
			if done == false then return false end
			-- nil: no reach now (its walking data not in memory): this read goes without, the next tries again
			r.done = done
			if not done then reaches[job.inst] = nil end
		end
		local tile = job.tiles[#job.tiles]
		if tile then
			local s, x0, y0, cs, cells, spread, floors = C.Sources.Ground(job.inst, tile.x, tile.y, r.done and r.handle or nil, left())
			if s == true then return false end
			table.remove(job.tiles)
			if s == nil then
				job.partial = true
				tile.cells(function(cell) job.unknown[cell] = true end)
			elseif s then
				G.Ground(job.m, job.top, job.left, s, x0, y0, cs, cells, spread, G.REACH, job.found, floors, job.own)
			end
		else
			table.remove(jobs, 1)
			finish(job)
		end
	end
	return not jobs[1]
end
function C.Walk(map)
	if reads[map] == "reading" or reads[map] == "read" or not C.Map(map) then return end
	-- the map's top left in the world (x north, y west) and the instance map it lies on
	local inst, top, left = R.MapOrigin(map)
	if not inst or not C.Sources.HasGround(inst) then return end
	local m = C.Map(map)
	-- the map the game puts a point on (H.Place's GetBestMapForUnit reads the same assignments):
	-- nil when it is this one
	local function own(east, south)
		local id = R.MapIDAt(map, math.min(1, math.max(0, east / m.w)), math.min(1, math.max(0, south / m.h)))
		if id == map then return nil end
		return id or false
	end
	local job = { map = map, m = m, inst = inst, top = top, left = left, tiles = {}, unknown = {}, own = own,
		found = { ground = {}, water = {}, missed = {}, levels = {} } }
	G.Tiles(job.m, job.top, job.left, function(x, y, cells)
		job.tiles[#job.tiles + 1] = { x = x, y = y, cells = cells }
	end)
	reads[map] = "reading"
	jobs[#jobs + 1] = job
	WC.Background(readTiles)
end

-- whether the walking maps put ground one can walk under the point east, south (yards) of map:
-- true, false (none: a wall, a cliff face, the sea, a tile with nothing), nil while its tile is
-- still read (ms milliseconds of reading a call: ask again); true without walking maps and on a tile
-- they cannot tell (Sources: every cell is ground; a tile they could not tell was called no ground,
-- and every square of Bounty Hunter Kolark's tiers in Orgrimmar went with it, his own spot too,
-- 2026-12-05). Their tiles' cells are 4.17 yd, the Compendium's squares' size; C.Off is
-- of whole cells (G.CELL) only, and Orgrimmar has none of them (2026-12-05).
function C.Ground(map, east, south, ms)
	local inst, top, left = R.MapOrigin(map)
	if not inst or not C.Sources.HasGround(inst) then return true end
	local x, y = top - south, left - east
	-- a tile read once is kept and answers every point on it (each point read its tile again, 25 ms
	-- of decoding a call; and two callers reading in slices dropped each other's read, so a moving
	-- creature's tiers in Orgrimmar never finished, 2026-12-05)
	local list = tiles[inst] or {}
	tiles[inst] = list
	for _, t in ipairs(list) do
		local i, j = math.floor((x - t[2]) / t[4]), math.floor((y - t[3]) / t[4])
		if i >= 0 and j >= 0 and i < t[5] and j < t[5] then
			return t[1] ~= false and t[1]:byte(i * t[5] + j + 1) == 1
		end
	end
	local s, x0, y0, cs, n = C.Sources.Ground(inst, x, y, nil, ms)
	if s == true then return nil end
	if s == nil then return true end
	if x0 and cs and n then list[#list + 1] = { type(s) == "string" and s or false, x0, y0, cs, n } end
	if type(s) ~= "string" then return false end
	return s:byte(math.floor((x - x0) / cs) * n + math.floor((y - y0) / cs) + 1) == 1
end

-- map's cells with no ground to ask about, { [cell] = "none" (no ground or water) |
-- "unreachable" (only ground no walk from where players are gets to) | "elsewhere" (only
-- ground the game puts on another map) }, as far as read
function C.Off(map) return off[map] or {} end
-- map's "elsewhere" cells, { [cell] = the uiMapID the game puts their ground on, false for none }
function C.Elsewhere(map) return away[map] or {} end
-- map's cells of water swum with no ground, { [cell] = true }
function C.Swim(map) return swim[map] or {} end
-- whether map's cell has levels further apart than G.REACH: nil when not; else { total, left,
-- when }: its levels' patches, those no point with a height has seen, and the time the last was
-- seen; total nil when the walking maps give no heights
function C.Level(map, cell)
	if not (levels[map] and levels[map][cell]) then return nil end
	local c = stacked[map] and stacked[map][cell]
	return c and { total = c.total, left = #c.unseen, when = c.when } or {}
end
-- map's cells under no fog (walked, or off), { [cell] = true }
function C.Clear(map) return clear[map] or {} end
-- a count that grows whenever map's clear cells change (the Compendium's fog is laid again then)
function C.ClearStamp(map) return stamps[map] or 0 end
-- map's cells walked (seen whole), { [cell] = time (the server's, first) }, and its cells
-- visited and never walked, { [cell] = missing } (G.Visit), neither holding an off cell
function C.Whole(map) return whole[map] or {} end
function C.Visited(map) return visited[map] or {} end

-- Where the player stands: uiMapID, and x, y in yards from the map's top left, on a
-- gridded map; the map alone elsewhere or when the game gives no place.
function C.Here()
	local map = R.PlayerMap()
	if not map or not C.Map(map) then return map end
	local x, y = R.PlayerPlace(map)
	if not x then return map end
	local m = C.Map(map)
	return map, x * m.w, y * m.h
end

-- What the checklist keeps for the session, by name (a memory probe through the strip walks it)
function C.Stores()
	return { whole = whole, visited = visited, off = off, away = away, swim = swim, tiles = tiles, levels = levels,
		stacked = stacked, lifted = lifted, clear = clear, points = points, maps = maps, reads = reads, jobs = jobs,
		reaches = reaches, facts = C.Facts() }
end
