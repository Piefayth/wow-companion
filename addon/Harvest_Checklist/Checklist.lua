-- Harvest_Checklist, titled "Harvest: Compendium" (needs Harvest, Core and the Agent; reads Loot's
-- tallies when loaded; in the WowCompanion group, so install and the release take it): the
-- Companion window's Compendium tab (BookTab.lua), with no key of its own, derived from the same inputs in
-- game or by the verified PC checkpoint. What it says of a thing is what Harvest saw, what the game says of it and,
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
-- Record subscribers, the journal cursor and terrain jobs live for the UI session.
local C = HarvestChecklist
local G = C.Grid
local R = C.Game -- every read of the game's (Game.lua)
local K = C.Checkpoint
local state = C.journal
if not state then
	state = {
		whole = {}, visited = {}, terrain = {}, drafting = {}, tiles = {}, lifted = {}, clear = {}, stamps = {}, points = {},
		listeners = {}, takers = {}, kinds = {}, maps = {}, holding = {}, kept = {}, keptOrder = {},
		reads = {}, jobs = {}, reaches = {}, mapInstance = {}, changes = {}, total = 0, done = 0,
	}
	C.journal = state
end
WC.Saved("Harvest_Checklist", "HarvestChecklistDB")
if WC and WC.StartupDeclare then
	WC.StartupDeclare("Journal folded", "Journal kept", "Shown page settled", "Pack claims ready", "Zone places found",
		"Item and recipe index ready", "Search index built", "Compendium awaiting zone data", "Compendium warm",
		"Search first answered", "Search answered", "Walk map complete")
end
if not state.login and WC.StartupWatch then
	WC.StartupWatch({
		start = "PLAYER_ENTERING_WORLD",
		stop = "Compendium warm",
		cutoff = "Compendium awaiting zone data",
		label = "World to Compendium warm",
		cutoffLabel = "World to Compendium waiting",
	})
end

-- Raw visits never depend on terrain. Readers use one published view per map;
-- only the classified prefix of a view being built subscribes to live changes.
local terrain, drafting = state.terrain, state.drafting
local tiles = state.tiles -- instance -> walking tiles C.Ground has read
local stamps = state.stamps -- uiMapID -> a count grown at each change of its clear cells (C.ClearStamp)
local listeners = state.listeners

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
local takers = state.takers
-- the record kinds the journal's read hands on: the checklist's own (its headers, holidays,
-- instances, the path and the plates' edges) and each taker's. A line of another kind is skipped
-- before its fields are read (a soft target, a craft, a gain: a quarter of the journal's lines,
-- which nothing here reads). tools/test_data_coverage.py fails on a kind some reader reads that is
-- not here, so a taker cannot forget one.
local KINDS = state.kinds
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
local maps = state.maps
function C.Map(map)
	if maps[map] ~= nil then return maps[map] end
	local w, h = R.MapSize(map)
	local info = R.MapInfo(map)
	if not info or not info.mapType then return false end
	local m = false
	if info.mapType >= Enum.UIMapType.Zone then
		if not w or not h or w <= 0 or h <= 0 then return false end
		m = G.Map(w, h)
	end
	maps[map] = m
	return m
end

-- the path's point p (lifted's) sees the stacked levels' patches it came within reach of; true
-- when any did. Only the cells round it are asked: a patch further than reach / CELL cells away
-- lies beyond the reach.
local function lift(st, m, p, pause)
	local here = st and m and G.Cell(m, p.x / 1000 * m.w, p.y / 1000 * m.h)
	if not here then return false end
	local k, row0, col0 = math.ceil(p.reach / G.CELL), math.floor(here / m.cols), here % m.cols
	local changed = false
	for row = math.max(0, row0 - k), math.min(m.rows - 1, row0 + k) do
		for col = math.max(0, col0 - k), math.min(m.cols - 1, col0 + k) do
			local c = st[row * m.cols + col]
			if c and c ~= true and #c.unseen > 0 then
				local keep = 0
				for _, patch in ipairs(c.unseen) do
					if pause then pause() end
					if G.Lifted(m, p.x, p.y, p.z, p.ze, p.reach, patch) then
						changed = true
					else
						keep = keep + 1
						c.unseen[keep] = patch
					end
				end
				for i = #c.unseen, keep + 1, -1 do c.unseen[i] = nil end
				if #c.unseen == 0 then c.when = p.time end
			end
		end
	end
	return changed
end

-- Copy a changed observation onto visible ground. No off cell owns a visit.
local function project(v, cell, time, missing)
	if time then
		v.whole[cell], v.clear[cell] = time, true
		if v.visited[cell] then v.visited[cell] = nil end
	elseif missing then
		v.visited[cell] = missing
	end
end

-- The journal keeps the earliest full visit, or the plates missing on every
-- partial visit. Terrain may hide the result, never destroy or change it.
local changedSeed
local function see(map, x, y, plates, time, z, ze)
	local m = C.Map(map)
	if not m then return false end
	state.clear[map], state.whole[map], state.visited[map] = state.clear[map] or {}, state.whole[map] or {}, state.visited[map] or {}
	local shut, full, part = state.clear[map], state.whole[map], state.visited[map]
	local shown, draft = terrain[map], drafting[map]
	state.points[map] = state.points[map] or {}
	local here = G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
	-- Prefer points with a height, retaining one earliest seed per distinct floor band (>2 yd) in each cell.
	if here then
		local entry = state.points[map][here]
		local list = entry and (entry.x and { entry } or entry) or nil
		if entry and entry.x then state.points[map][here] = list end
		local pt = { x = x, y = y, z = z, ze = ze, t = time }
		if not list then
			state.points[map][here] = { pt }
			changedSeed(map, m, pt, nil)
		elseif z == nil then
			if #list == 1 and list[1].z == nil then
				local was = list[1]
				if time and was.t and time < was.t then
					list[1] = pt
					if x ~= was.x or y ~= was.y or ze ~= was.ze then changedSeed(map, m, pt, was) end
				end
			end
		elseif #list == 1 and list[1].z == nil then
			local was = list[1]
			list[1] = pt
			changedSeed(map, m, pt, was)
		else
			local idx
			for i = 1, #list do
				if list[i].z and math.abs(list[i].z - z) <= 2 then idx = i; break end
			end
			if idx then
				local was = list[idx]
				if time and was.t and time < was.t then
					list[idx] = pt
					if x ~= was.x or y ~= was.y or z ~= was.z or ze ~= was.ze then changedSeed(map, m, pt, was) end
				end
			else
				list[#list + 1] = pt
				changedSeed(map, m, pt, nil)
			end
		end
	end
	local changed = false
	G.Visit(m, x, y, plates, function(cell, missing)
		local was = full[cell]
		if was then
			if missing ~= 0 or not time or was == true or time >= was then return end
			full[cell] = time
		elseif missing == 0 then
			full[cell], shut[cell], part[cell] = time or true, true, nil
		else
			local prev = part[cell]
			local mask = prev and G.Both(prev, missing) or missing
			if mask == prev then return end
			part[cell] = mask
		end
		if draft and cell <= draft.through and not draft.off[cell] then
			project(draft, cell, full[cell], part[cell])
		end
		if not shown or not shown.off[cell] then
			if shown then project(shown, cell, full[cell], part[cell]) end
			if not was and missing == 0 then stamps[map] = (stamps[map] or 0) + 1 end
			changed = changed or not was
		end
	end)
	if z and G.Trusted(plates) then
		local p = { x = x, y = y, z = z, ze = ze, reach = G.REACH, time = time or GetServerTime() }
		state.lifted[map] = state.lifted[map] or {}
		state.lifted[map][#state.lifted[map] + 1] = p
		changed = lift(shown and shown.stacked, m, p) or changed
	end
	return changed
end

-- the path points that see the ground: on foot or as a ghost, not on a taxi (how far
-- below a flight the ground lies is unmeasured)
local function walking(as) return as == nil or as == "ghost" end

-- A stream of records (the journal's chunk being read, or the live session) feeds its path's
-- points through G.Path, which holds each a second and drops those a burst of plate edges came
-- near (the client's culling: those points saw less than their plates' reach), then sees the rest
function state.seePoint(p) return see(p.map, p.x, p.y, p.plates, p.time, p.z, p.ze) end
local function path() return G.Path(function(p) return state.seePoint(p) end) end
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
if not state.plates then state.plates = G.Plates(settings(R.CVar)) end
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
-- the holidays on now as Harvest last recorded them ({ [eventID] = icon }; nil: unknown)
function C.EventsNow() return state.events end
state.live = state.live or path()
-- the live path's held points seen once a second has passed, though no record came (the player
-- standing still); the clock runs only while a point is held
state.clock = state.clock or CreateFrame("Frame")
local clock = state.clock
function state.tick()
	local before = state.live.seen
	state.live.flush(GetServerTime())
	if state.live.seen ~= before then tell() end
	if state.live.held() == 0 then clock:SetScript("OnUpdate", nil) end
end
-- Until the closed prefix has been restored or replayed, keep the actual appended lines
-- in arrival order. They belong after the prefix, even if a new chunk closes during the read.
local harvestChunks = C.Sources.HarvestChunks
if not state.liveHead then
	local cut, chunks = harvestChunks()
	state.before = cut
	state.pending = chunks and next(chunks) and {} or nil
	state.liveHead = { current = true }
end
function state.fold(rec, time)
	local now = within(rec)
	if now ~= nil then state.inside = now end
	if HOLIDAYS[rec.kind] then state.events = rec.events end
	if rec.kind == "session" then
		state.plates, state.liveWhose = G.Plates(rec), rec.character
		if rec.start == "login" or rec.start == "reload" or not state.liveScope then state.liveScope = rec.time end
		local beforeSeen = state.live.seen
		state.live.flush()
		if state.live.seen ~= beforeSeen then tell() end
		state.live = path()
	end
	if walk(state.live, rec, time, state.plates, state.inside) then tell() end
	if not state.pending and state.live.held() > 0 then clock:SetScript("OnUpdate", state.tick) end
	take(rec, time, state.liveWhose, state.plates.reach, state.inside, state.liveScope, state.events)
end
if not state.onHarvest then C.Sources.OnHarvest(function(...) return state.onHarvest(...) end) end
function state.onHarvest(_, written, line)
	if written then
		if state.pending then state.pending[#state.pending + 1] = line else C.Records.Line(line, state.liveHead, state.fold) end
	end
end
if state.live.held() > 0 and not state.pending then clock:SetScript("OnUpdate", state.tick) end

-- The journal read once, from the first entering of the world (below), as background work (Core's
-- WC.Background: one budget a frame for every slicer, out of a fight; a budget of its own, beside the
-- Compendium's and WC.Background's, made frames of 10.8 ms, tools/load_all.py, 2026-12-05), oldest
-- first: the chunks closed before this session (those closed since came live). The
-- whole save (91 chunks, 593 KB, 15,996 records, 2026-12-02) took 94 ms in plain Lua 5.1 on
-- this PC, read into records and their facts (Creatures.lua, BookTab.lua), the longest chunk 4 ms, so a chunk
-- is read in parts. C.Ready() says whether it is done, C.ReadProgress() how far it is (bytes read
-- of the whole, for the tabs' waiting bar), and C.LoadLog what the read cost (for a look through
-- the strip: when it began and ended, its work, its frames).

-- the checkpoint's parts not yet written
local holding = state.holding
-- what the checkpoint keeps besides the ground, by name: each owner's part (Creatures.lua's places,
-- BookFind.lua's book and solved places), get() giving it as a tree as its turn to be written comes,
-- restore(part) taking it back; waited: something applied over the part waits for it to be written
-- (the book: other players' claims), so it is written first and held no longer. The others are written
-- after the ground, in the order registered (the places solved last: those solved meanwhile kept too).
-- written(), when given, once the whole checkpoint holding the part is saved.
local kept, keptOrder = state.kept, state.keptOrder
function C.Kept(name, get, restore, waited, written)
	if not kept[name] then keptOrder[#keptOrder + 1] = name end
	kept[name] = { get = get, restore = restore, waited = waited, written = written }
end
-- whether a waited part is still unwritten
local function waitedOn()
	for name in pairs(holding) do
		if kept[name].waited then return true end
	end
	return false
end
-- whether the page shown waits on the journal (BookFind.lua's): the read is then the player's direction
function C.ReadWatched(fn) state.watched = fn end
C.LoadLog = C.LoadLog or {}
function C.ReadProgress()
	if state.ready then return state.total, state.total end
	return state.done + (state.at and state.at() or 0), state.total
end
local function readNeed()
	return (not state.ready or waitedOn()) and state.watched and state.watched() or false
end
function C.Read()
	if state.reading then
		if state.readJob then
			local need = readNeed()
			WC.Background(state.readJob, nil, need, need)
		end
		return
	end
	state.reading = true
	local epoch = debugprofilestop()
	local log = {began=GetTime(), frames=0, work=0, waitMS=0, maxMS=0, yields=0, phases={}}
	C.LoadLog.read = log
	local phase, since = "setup", epoch
	local function phaseLog(name)
		local p = log.phases[name]
		if not p then
			p = {ms=0,waitMS=0,maxSliceMS=0,peakMS=0,yields=0}
			log.phases[name] = p
		end
		return p
	end
	local function mark(name)
		if name == phase then return end
		local now = debugprofilestop()
		if phase then
			local p = phaseLog(phase)
			local ms = now - since
			p.ms, p.peakMS = p.ms + ms, math.max(p.peakMS,ms)
			if p.frame~=log.frames then p.frame,p.sliceMS=log.frames,0 end
			p.sliceMS=p.sliceMS+ms
			p.maxSliceMS=math.max(p.maxSliceMS,p.sliceMS)
		end
		phase, since = name, now
	end
	local function inputs()
		local queue = {}
		state.total = 0
		local _, chunks = harvestChunks()
		for n, text in pairs(chunks or {}) do
			if n <= state.before then queue[#queue+1]=n; state.total=state.total+#text end
		end
		table.sort(queue,function(a,b) return a>b end)
		log.chunks,log.bytes = #queue,state.total
		return queue
	end
	local queue = inputs()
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
	-- the fold kept by an earlier read (Checkpoint.lua), when it holds for this journal and game
	local _, _, install = harvestChunks()
	local saved = HarvestChecklistDB.checkpoint
	local restore = K.Holds(saved, install, state.before) and K.Reader(saved, mark)
	local drained = 0
	local size = 0 -- the chunk in hand's bytes
	local write -- the checkpoint's writer, while it writes
	local function work(stop)
		local function spent() return debugprofilestop() >= stop end
		if restore then
			local finished, snap = restore(spent)
			if not finished then return false end
			restore = nil
			if snap then
				mark("restore")
				for name, k in pairs(kept) do
					if snap[name] ~= nil then k.restore(snap[name]) end
				end
				-- the ground replaced whole: each map's stamp grows (C.ClearStamp), as a walked cell's does, so
				-- what was laid from it while the checkpoint was read (the fog, a map's share walked) is laid
				-- again (no terrain view is made before the read ends: readTiles)
				local grown = {}
				for _, t in ipairs({ state.clear, snap.clear }) do
					for map in pairs(t) do
						if not grown[map] then grown[map], stamps[map] = true, (stamps[map] or 0) + 1 end
					end
				end
				state.whole, state.visited, state.points, state.lifted, state.clear = snap.whole, snap.visited, snap.points, snap.lifted, snap.clear
				scope, held = snap.scope, snap.held
				log.restored = 0
				local _, chunks = harvestChunks()
				while queue[#queue] and queue[#queue] <= saved.cut do
					state.done = state.done + #chunks[table.remove(queue)]
					log.restored = log.restored + 1
				end
			end
		end
		if read or #queue>0 then mark(log.restored and "suffix" or "cold fold") end
		while (read or #queue > 0) and not spent() do
			if not read then
				local _, chunks = harvestChunks()
				local text = chunks[table.remove(queue)]
				read, state.at = C.Records.Reader(text, KINDS)
				size, chunk, whose, indoors, stream = #text, nil, nil, nil, path()
			end
			if read(each, spent) then
				stream.flush()
				log.dropped = log.dropped + stream.dropped
				read, state.at, state.done = nil, nil, state.done + size
			end
		end
		if read or #queue > 0 then return false end
		if not state.ready then
			log.scope, log.held = scope, held
			-- the fold is now that of the chunks closed before this session: kept (Checkpoint.lua) when this
			-- read folded any the checkpoint lacked, written while the live records wait (pending), its
			-- waited parts first (C.Holding); the pages read and drawn from meanwhile. What the page shown
			-- waits on goes first in each frame's slice (BookFind's work, the player's direction while it
			-- waits), the write in what is left: never ahead of the page, never behind what nobody waits on
			-- (the live records wait for it: a guide's end, a creature seen now)
			if state.pending and log.chunks > (log.restored or 0) then
				local parts, rest = {}, {}
				for _, name in ipairs(keptOrder) do
					table.insert(kept[name].waited and parts or rest, { name, kept[name].get })
					holding[name] = true
				end
				local ground = { whole = state.whole, visited = state.visited, points = state.points, lifted = state.lifted, clear = state.clear, held = held }
				for name, t in pairs(ground) do parts[#parts + 1] = { name, function() return t end } end
				for _, part in ipairs(rest) do parts[#parts + 1] = part end
				write = K.Writer({ scope = scope }, parts, function(name)
					holding[name] = nil
					if kept[name] and kept[name].waited then tell() end -- what waited on it waits no more (BookFind wakes on it)
				end)
				log.kept = { began = GetTime(), cut = state.before }
			end
			mark("publish")
			state.ready = true
			if WC.StartupMark then WC.StartupMark("Journal folded", log.chunks) end
			tell()
		end
		if write then
			mark("checkpoint write")
			local finished, saved, why = write(spent)
			if not finished then return false end
			write = nil
			-- the old checkpoint is replaced only by a whole new one: a logout before this, or a write that
			-- failed, keeps the old; a failure is said, every part released, and the read goes on
			if saved then
				saved.format, saved.install, saved.cut, saved.build = K.FORMAT, install, state.before, R.Build()
				HarvestChecklistDB.checkpoint = saved
				for _, name in ipairs(keptOrder) do
					if kept[name].written then kept[name].written() end
				end
				log.kept.ended, log.kept.pages = GetTime(), #saved.pages
				if WC.StartupMark then WC.StartupMark("Journal kept", #saved.pages) end
			else
				log.kept.error = why
				WC.Problem("The Compendium's checkpoint was not written (the last one kept): " .. why)
				local waited = waitedOn()
				for name in pairs(holding) do holding[name] = nil end
				if waited then tell() end
			end
		end
		if state.pending then
			-- the live records held go on from where the journal's left off: a header that begins no UI
			-- session (Record turned on) is in the read's, as the next read will have it
			if drained == 0 then state.liveScope, state.events = scope, held end
			mark("live drain")
			while drained < #state.pending do
				if spent() then return false end
				drained = drained + 1
				C.Records.Line(state.pending[drained], state.liveHead, state.fold)
			end
			state.pending = nil
			if state.live.held() > 0 then clock:SetScript("OnUpdate", state.tick) end
		end
		return true
	end
	mark(nil)
	log.work = since-epoch
	local resumePhase = "dispatch"
	-- the read is the player's direction (WC.Background's first use of the slice) while the page shown
	-- waits on it (watched): until the journal is folded, and while a waited part is unwritten
	local job
	job = function(stop)
		local start = debugprofilestop()
		-- Attribute the gap to the suspended phase, not to CPU inside it.
		local gap = start-since
		local previous = phaseLog(resumePhase)
		previous.waitMS,log.waitMS = previous.waitMS+gap,log.waitMS+gap
		log.frames = log.frames+1
		phase,since = resumePhase,start
		local ok, result = pcall(work,stop)
		resumePhase = phase
		mark(nil)
		local ms = since-start
		log.work,log.maxMS,log.wallMS = log.work+ms,math.max(log.maxMS,ms),since-epoch
		if not ok then log.error=tostring(result); error(result) end
		if result then
			state.readJob = nil
			log.ended = GetTime()
		else
			log.yields=log.yields+1
			log.phases[resumePhase].yields=log.phases[resumePhase].yields+1
			local need = readNeed()
			WC.Background(job, nil, need, need)
		end
		return result
	end
	state.readJob = job
	local need = readNeed()
	WC.Background(job, nil, need, need)
end
function C.Ready() return state.ready end
-- whether the checkpoint's part name is still to be written (it holds still till then: no claim is
-- applied over the book)
function C.Holding(name) return holding[name] == true end
-- begun as the world first shows after a login or reload, not at the first look at a tab (the
-- player, 2026-12-04: the Compendium changed beyond recognition when a read begun at its opening
-- ended), so a tab is normally ready when opened; the same slices, never in a fight
if not state.login then
	state.login = CreateFrame("Frame")
	state.login:RegisterEvent("PLAYER_ENTERING_WORLD")
end
state.login:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	C.Read()
end)

-- The walking maps (Sources.Ground: terrain, water, buildings, slopes too steep to climb, the
-- sea the game tires you in left out), read tile by tile, outside combat. Each instance
-- shares one reachable-component set calculated from fixed places and every cell's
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
local reads = state.reads -- uiMapID -> reading, read, checking updated seeds, or partial
local jobs = state.jobs -- { map, m, inst, top, left, tiles, found, unknown, partial, own }, oldest first
local reaches, mapInstance, changes = state.reaches, state.mapInstance, state.changes
state.runTiles = state.runTiles or function(stop) return state.readTiles(stop) end
-- Adding a seed can add connected ground and one-way drops. Replacing one
-- can remove them. Collect changes before the next terrain slice.
changedSeed = function(map, m, p, was)
	if not next(reaches) then return end
	local inst, top, left = R.MapOrigin(map)
	local r = inst and reaches[inst]
	if not r then return end
	local q = changes[inst]
	if not q then
		q = {}
		changes[inst] = q
		for id,i in pairs(mapInstance) do
			if i==inst and reads[id]=="read" then reads[id]="checking" end
		end
	end
	if was or not r.done then q.full = true end
	if not q.full then
		q.add = q.add or {}
		q.add[#q.add+1] = {x=top-p.y*m.h/1000, y=left-p.x*m.w/1000, z=p.z, ze=p.ze}
	end
	WC.Background(state.runTiles)
end

-- the walked points on instance map inst, in its world frame: a reach's seeds
local function seedsOn(inst)
	local out = {}
	for map, cells in pairs(state.points) do
		local m = C.Map(map)
		local i, top, left = R.MapOrigin(map)
		if m and i == inst then
			for _, entry in pairs(cells) do
				if entry.x then
					out[#out + 1] = { x = top - entry.y * m.h / 1000, y = left - entry.x * m.w / 1000, z = entry.z, ze = entry.ze }
				else
					for _, p in ipairs(entry) do
						out[#out + 1] = { x = top - p.y * m.h / 1000, y = left - p.x * m.w / 1000, z = p.z, ze = p.ze }
					end
				end
			end
		end
	end
	return out
end

local function finish(job, pause, count)
	local map, f = job.map, job.found
	local v = {off={}, away={}, swim={}, stacked={}, whole={}, visited={}, clear={}, through=-1}
	drafting[map] = v
	for cell = 0, job.m.cols * job.m.rows - 1 do
		pause()
		local kind = not job.unknown[cell] and G.Kind(f, cell)
		if kind and kind ~= "ground" and kind ~= "water" then
			v.off[cell], v.clear[cell] = kind, true
			if kind == "elsewhere" then v.away[cell] = f.elsewhere[cell] end
		else
			if kind then
				if kind == "water" then v.swim[cell] = true end
				if f.levels[cell] then
					local patches = f.floors and f.floors[cell]
					v.stacked[cell] = patches and { total=#patches, unseen=patches } or true
				end
			end
			local t = state.whole[map] and state.whole[map][cell]
			local missing = state.visited[map] and state.visited[map][cell]
			if t or missing then project(v, cell, t, missing) end
		end
		v.through = cell
	end
	count("gridMS", "replay walked floors")
	-- Height observations append even during a yield inside lift. Reaching the
	-- tail and exchanging the view are one uninterrupted operation.
	local i = 1
	while state.lifted[map] and state.lifted[map][i] do
		pause()
		lift(v.stacked, job.m, state.lifted[map][i], pause)
		i = i + 1
	end
	count("gridMS", "publish masked map")
	v.through, drafting[map], terrain[map] = nil, nil, v
	stamps[map] = (stamps[map] or 0) + 1
	reads[job.map] = job.partial and "partial" or "read"
	if not job.partial and WC.StartupMark then WC.StartupMark("Walk map complete", job.map) end
	count("gridMS", "notify map readers")
	tell()
end
-- A tile and the final floor replay can each span many frames. Yield from inside
-- a sample loop without repeating it; publish once the whole map has been classified.
local function readMap(job, stop)
	local function left() return stop - debugprofilestop() end
	local phase, label, at = "reachMS", "prepare reach", debugprofilestop()
	local function count(nextPhase, nextLabel)
		local now = debugprofilestop()
		local ms = now - at
		job[phase] = (job[phase] or 0) + ms
		if ms > (job.peakMS or 0) then job.peakMS, job.peakPhase = ms, label end
		phase, label, at = nextPhase, nextLabel, now
	end
	local function resumeNextFrame()
		count(phase, label)
		stop = coroutine.yield()
		at = debugprofilestop()
	end
	local function pause() if left() <= 0 then resumeNextFrame() end end
	local r = reaches[job.inst]
	if not r then
		r = { handle = C.Sources.Reach(job.inst, seedsOn(job.inst)) }
		reaches[job.inst] = r
	end
	if r.handle and not r.done then
		count("reachMS", "reach seeds and drops")
		repeat
			pause()
			r.done = r.handle.Step(left())
			if r.done == false then resumeNextFrame() end
		until r.done ~= false
	end
	if not r.done then
		-- An unreadable seed tile leaves reach unknown, not unrestricted.
		reaches[job.inst], reads[job.map], job.partial = nil, "partial", true
		count(nil)
		return true
	end
	for i = #job.tiles, 1, -1 do
		local tile = job.tiles[i]
		local s, x0, y0, cs, cells, spread, floors
		count("tileMS", "read terrain tile")
		repeat
			pause()
			s, x0, y0, cs, cells, spread, floors = C.Sources.Ground(job.inst, tile.x, tile.y, r.handle, left())
			if s == true then resumeNextFrame() end
		until s ~= true
		count("gridMS", "paint terrain row")
		if s == nil then
			job.partial = true
			tile.cells(function(cell) job.unknown[cell] = true end)
		elseif s then
			G.Ground(job.m, job.top, job.left, s, x0, y0, cs, cells, spread, G.REACH, job.found, floors, job.own, pause)
		end
		job.tiles[i] = nil
	end
	count("gridMS", "classify cells")
	finish(job, pause, count)
	count(nil)
	return true
end
-- Compare reachable components, not seed coordinates. More footsteps on the
-- same floor do not require rasterizing the city. Ground keys tiles by handle
-- identity, so never change a published handle's components in place.
local function revise(inst, q, stop)
	if not q.started then
		q.replace = q.full
		q.probe = C.Sources.Reach(inst, q.full and seedsOn(inst) or q.add)
		q.started, q.full, q.add = true, nil, nil
	end
	local ok = q.probe and q.probe.Step(stop-debugprofilestop())
	if ok == false then return false end
	local old = reaches[inst]
	local different = not ok or not old or not old.done
	if ok and old and old.done then
		local a,b = old.handle and old.handle.got or {}, q.probe and q.probe.got or {}
		for k in pairs(b) do if not a[k] then different = true; break end end
		if q.replace then
			for k in pairs(a) do if not b[k] then different = true; break end end
		elseif different and q.probe and q.probe.got then
			for k in pairs(a) do b[k] = true end
		end
	end
	if different then
		reaches[inst] = ok and {handle=q.probe, done=true} or nil
		for j=#jobs,1,-1 do if jobs[j].inst==inst then table.remove(jobs,j) end end
		for id,i in pairs(mapInstance) do
			if i==inst then
				drafting[id], terrain[id], reads[id] = nil, nil, nil
				stamps[id]=(stamps[id] or 0)+1
				if ok then C.Walk(id) else reads[id]="partial" end
			end
		end
		tell()
	end
	q.started, q.probe = nil, nil
	if ok and (q.full or q.add) then return false end
	changes[inst]=nil
	for id,i in pairs(mapInstance) do
		if i==inst and reads[id]=="checking" then reads[id]="read" end
	end
	return true
end
function state.readTiles(stop)
	if not state.ready then return false end
	for inst,q in pairs(changes) do
		if debugprofilestop() >= stop or not revise(inst,q,stop) then return false end
	end
	while jobs[1] and debugprofilestop() < stop do
		local job = jobs[1]
		local at = debugprofilestop()
		local done = job.run(stop)
		local now = debugprofilestop()
		local ms = now - at
		job.workMS, job.maxMS = job.workMS + ms, math.max(job.maxMS or 0, ms)
		if not done then return false end
		C.LoadLog.terrain = {map=job.map, partial=job.partial or false, reachMS=job.reachMS or 0, tileMS=job.tileMS or 0, gridMS=job.gridMS or 0, maxMS=job.maxMS, peakPhase=job.peakPhase, peakMS=job.peakMS, workMS=job.workMS, waitMS=now-job.queued-job.workMS}
		table.remove(jobs, 1)
	end
	return not jobs[1] and not next(changes)
end
function C.Walk(map)
	if reads[map] == "reading" or reads[map] == "read" or reads[map] == "checking" or not C.Map(map) then return end
	-- the map's top left in the world (x north, y west) and the instance map it lies on
	local inst, top, left = R.MapOrigin(map)
	if not inst or not C.Sources.HasGround(inst) then return end
	mapInstance[map] = inst
	local m = C.Map(map)
	-- the map the game puts a point on (H.Place's GetBestMapForUnit reads the same assignments):
	-- nil when it is this one
	local function own(east, south)
		local id = R.MapIDAt(map, math.min(1, math.max(0, east / m.w)), math.min(1, math.max(0, south / m.h)))
		if id == map then return nil end
		return id or false
	end
	local job = { workMS = 0, map = map, m = m, inst = inst, top = top, left = left, tiles = {}, unknown = {}, own = own,
		found = { best = {}, elsewhere = {}, levels = {} } }
	G.Tiles(job.m, job.top, job.left, function(x, y, cells)
		job.tiles[#job.tiles + 1] = { x = x, y = y, cells = cells }
	end)
	job.run = coroutine.wrap(function(stop) return readMap(job, stop) end)
	reads[map] = "reading"
	jobs[#jobs + 1] = job
	job.queued = debugprofilestop()
	WC.Background(state.runTiles)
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
	local i = math.min(n - 1, math.max(0, math.floor((x - x0) / cs)))
	local j = math.min(n - 1, math.max(0, math.floor((y - y0) / cs)))
	return s:byte(i * n + j + 1) == 1
end

-- map's cells with no ground to ask about, { [cell] = "none" (no ground or water) |
-- "unreachable" (only ground no walk from where players are gets to) | "elsewhere" (only
-- ground the game puts on another map) }, as far as read
function C.Off(map) return terrain[map] and terrain[map].off or {} end
-- map's "elsewhere" cells, { [cell] = the uiMapID the game puts their ground on, false for none }
function C.Elsewhere(map) return terrain[map] and terrain[map].away or {} end
-- map's cells of water swum with no ground, { [cell] = true }
function C.Swim(map) return terrain[map] and terrain[map].swim or {} end
-- whether map's cell has levels further apart than G.REACH: nil when not; else { total, left,
-- when }: its levels' patches, those no point with a height has seen, and the time the last was
-- seen; total nil when the walking maps give no heights
function C.Level(map, cell)
	local v = terrain[map]
	local c = v and v.stacked[cell]
	if c == true then return {} end -- stacked, but the terrain supplies no heights
	return c and { total = c.total, left = #c.unseen, when = c.when }
end
-- map's cells under no fog (walked, or off), { [cell] = true }
function C.Clear(map) return terrain[map] and terrain[map].clear or state.clear[map] or {} end
-- a count that grows whenever map's clear cells change (the Compendium's fog is laid again then)
function C.ClearStamp(map) return stamps[map] or 0 end
-- map's cells walked (seen whole), { [cell] = time (the server's, first) }, and its cells
-- visited and never walked, { [cell] = missing } (G.Visit), neither holding an off cell
function C.Whole(map) return terrain[map] and terrain[map].whole or state.whole[map] or {} end
function C.Visited(map) return terrain[map] and terrain[map].visited or state.visited[map] or {} end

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
	return { whole = state.whole, visited = state.visited, terrain = terrain, tiles = tiles, lifted = state.lifted, clear = state.clear, points = state.points, maps = maps, reads = reads, jobs = jobs,
		reaches = reaches, stamps = stamps, facts = C.Facts() }
end
