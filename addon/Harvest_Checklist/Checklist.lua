-- Harvest_Checklist, titled "Harvest: Compendium" (needs Harvest, Core and WowCompanion_Window; reads Loot's
-- tallies when loaded; in the WowCompanion group, so install and the release take it): the
-- Companion window's Compendium tab (BookTab.lua), with no key of its own, derived from the same inputs in
-- game or by the verified PC checkpoint. What it says of a thing is what Harvest saw, what the game says of it and,
-- beside them and never folded in, what other players recorded (Claims.lua); nothing of a database.
--
-- The checklist's ground, all of it computed here: each map's grid from the game's own size
-- of it, the cells seen in the archived prefix and remaining journal chunks,
-- and this session's path as Harvest writes it (Harvest.On), each
-- walked (seen whole: every creature's nameplate could show) or only visited (the nameplate
-- settings of its session's header lacked something: Grid.lua's G.Trusted, a setting a header
-- lacks counting as off; nothing recorded inside an instance stands on a map's cells, and a point
-- within a second of a burst of plate edges, the client's culling, sees nothing: G.Path), and what the
-- walking maps Sources.lua gives (ours, crates/wc-nav; none in instances) say of each cell: ground, water swum, none,
-- none a walk from where players are reaches, ground the game puts on another map ("elsewhere",
-- C.Elsewhere: Game.lua's R.MapAt), levels further apart than a nameplate reaches
-- (each seen once a path point with a height came within that reach of all of it, in 3D). A cell
-- with no ground, unreachable or elsewhere is under no fog.
-- P3 folds closed chunks oldest first. Harvest.On supplies the live suffix.
-- Record subscribers, the journal cursor and terrain jobs live for the UI session.
local C = HarvestChecklist
local G = C.Grid
local R = C.Game -- every read of the game's (Game.lua)
local K = C.Checkpoint
local state = C.journal
if not state then
	state = {
		whole = {}, visited = {}, terrain = {}, drafting = {}, lifted = {}, heights = {}, clear = {}, grids = {}, stamps = {}, points = {},
		listeners = {}, reducers = {}, takers = {}, kinds = {}, maps = {}, kept = {},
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

-- fn(rec, time, character, reach, scope) for every record of Harvest's: the journal's as it
-- is read, then each live one as Harvest writes it (time the server's then, character the ID its
-- session header names, nil when none, reach the nameplates' distance its header gives, yards,
-- scope the UI session Harvest's creature lives are numbered in: the time of the login or reload
-- that began it (this session's too)); a record reaches each taker once
local takers = state.takers
-- the record kinds the journal's read hands on: the checklist's own (its headers, instances,
-- the path and the plates' edges) and each taker's. A line of another kind is skipped
-- before its fields are read (a soft target, a craft, a gain: a quarter of the journal's lines,
-- which nothing here reads). tools/test_data_coverage.py fails on a kind some reader reads that is
-- not here, so a taker cannot forget one.
local KINDS = state.kinds
-- Only reducers edit the checkpoint. Subscribers see the finished record.
function C.OnRecord(fn, kinds, writes)
	local list = writes and state.reducers or takers
	list[#list + 1] = fn
	for _, k in ipairs(kinds) do KINDS[k] = true end
end
local function publish(tx)
	if not tx then return end
	local after = tx.after
	tx.live,tx.after = nil,nil
	if after then for _,send in ipairs(after) do send() end end
end
function C.RecordKinds() return KINDS end
function C.JournalTx() return state.tx end
function C.JournalLive() return state.tx ~= nil and state.tx.live == true end
function C.AfterJournal(fn)
	local tx = state.tx
	tx.after = tx.after or {}
	tx.after[#tx.after + 1] = fn
end
function C.JournalRejected() return state.tx ~= nil and state.tx.rejected == true end
function C.JournalRestored() return state.tx ~= nil and state.tx.restored == true end
function C.JournalHashing() return state.hashing == true end
function C.JournalCut() return state.before, state.source and state.source.roots[state.before] end
function C.JournalLiveDir(dir, key)
	local d = state.tx and state.tx.dirs and state.tx.dirs[dir]
	return d ~= nil and d.live[key] ~= nil
end
-- inside an instance (the session header's or the last instance line's type is not "none"):
-- what is recorded there stands on no open-world map's cells, so the takers get it unplaced
local function take(rec, time, character, reach, inside, scope, tx)
	if inside and rec.map then
		local copy = {}
		for k, v in pairs(rec) do copy[k] = v end
		copy.map = nil
		rec = copy
	end
	for _, fn in ipairs(state.reducers) do fn(rec, time, character, reach, scope) end
	publish(tx)
	for _, fn in ipairs(takers) do fn(rec, time, character, reach, scope) end
end

-- A map's grid (Grid.lua's G.Map), from its size in yards: the size the journal's fold first
-- gridded it at (ground.grids, kept with the checkpoint and taken in as the read opens it, so a
-- cell's number means one place whatever build reads it), else as the game gives it (the hybrid minimap's
-- C_Map.GetMapWorldSize); false for a map with no size (an instance) and for a continent or the
-- world, whose ground is their zones'.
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
local function heightPage(map,i)
	return map..":"..math.floor((i-1)/64)
end
local function see(map, x, y, plates, time, z, ze)
	local m = C.Map(map)
	if not m then return false end
	if not K.Has(state.grids, map) then state.grids[map] = { w = m.w, h = m.h } end
	state.clear[map], state.whole[map], state.visited[map] = state.clear[map] or {}, state.whole[map] or {}, state.visited[map] or {}
	local shut, full, part = state.clear[map], state.whole[map], state.visited[map]
	local shown, draft = terrain[map], drafting[map]
	state.points[map] = state.points[map] or {}
	local here = G.Cell(m, x / 1000 * m.w, y / 1000 * m.h)
	-- Prefer points with a height, retaining one earliest seed per distinct floor band (>2 yd) in each cell.
	if here then
		local list = state.points[map][here]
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
		local i = (state.heights[map] or 0)+1
		local page = heightPage(map,i)
		local rows = state.lifted[page] or {}
		rows[i] = p
		state.lifted[page],state.heights[map] = rows,i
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
	edge = function(stream, rec, time)
		if rec.edge == "in" or rec.edge == "out" then stream.edge(time, rec.ms) end
	end,
	at = function(stream, rec, time, plates, inside)
		if rec.sample then
			if not rec.complete or rec.loading then return end
			plates = G.Plates(rec)
		end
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

-- Header settings for historical points and edge reach. New points carry their own.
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
-- the checklist's own kinds (KINDS, above): its tables'
for _, t in ipairs({ WALK, WITHIN }) do
	for kind in pairs(t) do KINDS[kind] = true end
end
state.live = state.live or path()
-- the live path's held points seen once a second has passed, though no record came (the player
-- standing still); the clock runs only while a point is held
state.clock = state.clock or CreateFrame("Frame")
local clock = state.clock
function state.tick()
	local before = state.live.seen
	if state.tx then state.tx.live = true end
	state.live.flush(GetServerTime())
	publish(state.tx)
	if state.live.seen ~= before then tell() end
	if state.live.held() == 0 then clock:SetScript("OnUpdate", nil) end
end
-- Until the closed prefix has been restored or replayed, keep the actual appended lines
-- in arrival order. They belong after the prefix, even if a new chunk closes during the read.
local harvestChunks = C.Sources.HarvestChunks
if not state.liveHead then
	local cut = harvestChunks()
	state.before = cut
	state.pending = {}
	state.liveHead = { current = true }
	state.liveSeq = cut
end
function state.fold(rec, time)
	local tx = state.tx
	if tx then tx.live = true end
	local changed
	local now = within(rec)
	if now ~= nil then state.inside = now end
	if rec.kind == "session" then
		-- Each session header opens one chunk, even when drained after later chunks close.
		state.liveSeq = (state.liveSeq or 0) + 1
		rec.seq = state.liveSeq
		state.plates, state.liveWhose = G.Plates(rec), rec.character
		if rec.start == "login" or rec.start == "reload" or not state.liveScope then state.liveScope = rec.time end
		local beforeSeen = state.live.seen
		state.live.flush()
		changed = state.live.seen ~= beforeSeen
		state.live = path()
	end
	changed = walk(state.live, rec, time, state.plates, state.inside) or changed
	if not state.pending and state.live.held() > 0 then clock:SetScript("OnUpdate", state.tick) end
	take(rec, time, state.liveWhose, state.plates.reach, state.inside, state.liveScope, tx)
	if changed then tell() end
end
if not state.onHarvest then C.Sources.OnHarvest(function(...) return state.onHarvest(...) end) end
function state.onHarvest(_, written, line)
	if written then
		if state.pending then state.pending[#state.pending + 1] = line else C.Records.Line(line, state.liveHead, state.fold) end
	end
end
if state.live.held() > 0 and not state.pending then clock:SetScript("OnUpdate", state.tick) end

-- The fold owns these roots. Only the field directories are installed up front.
local kept = state.kept
state.resets = state.resets or {}
local resets = state.resets
function C.Kept(name, owner, field, reset)
	kept[name] = {owner=owner,field=field,reset=reset}
end
function C.OnReset(name, fn)
	resets[name] = fn
end
local function clearSaved()
	for _, fn in pairs(resets) do fn() end
end
function C.Journal(name)
	local k = kept[name]
	return k.owner[k.field]
end
C.LoadLog = C.LoadLog or {}
-- A Compendium calculation's coroutine ended in error: kept in the load log and said once, with its
-- stack (WC.Stacked)
function C.Failed(label, co, err)
	local text = label .. ": " .. WC.Stacked(co, err)
	C.LoadLog.jobError = text
	WC.Problem("Compendium calculation failed (" .. text .. ")")
end
function C.ReadRestored() return C.LoadLog.read and C.LoadLog.read.restored end
function C.ReadPublished() return C.LoadLog.read and C.LoadLog.read.published end
function C.ReadProgress()
	if state.ready then return state.total, state.total, C.LoadLog.read.kept end
	return state.done + (state.at and state.at() or 0), state.total
end
function C.Read()
	if state.reading then return end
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
	local _,chunks,install,manifest = harvestChunks()
	local before = state.before
	local saved = HarvestChecklistDB.checkpoint
	local rejected, usingArchive
	local function reject(name)
		if rejected or C.LoadLog.read~=log then return end
		rejected,state.ready = true,nil
		C.LoadLog.checkpointError = "Rejected "..name
		if usingArchive then state.archiveRejected = true end
		HarvestChecklistDB.checkpoint = nil
		clearSaved()
		-- Re-enter through the same chronological reader. A damaged block
		-- can be discovered long after publication, even during a live edit.
		WC.Schedule({key="journal recovery",step=function()
			clock:SetScript("OnUpdate",nil)
			state.before = harvestChunks()
			state.liveSeq,state.pending = state.before,C.Sources.OpenLines()
			state.liveHead,state.live = {current=true},path()
			state.done,state.at,state.reading = 0,nil,nil
			for _,k in pairs(kept) do k.owner[k.field]=k.reset() end
			C.Read()
			return true
		end},3)
	end
	local stop
	local function spent() return debugprofilestop() >= stop end
	local function pause() if spent() then coroutine.yield() end end
	local function work()
		-- a block the fold reads first is decoded over the read's frames (K.Fetch)
		K.Slice(pause)
		mark("journal identity")
		local source,base,head,fromArchive = K.Source(before,chunks,install,manifest,saved,pause,state,not state.archiveRejected)
		usingArchive = fromArchive
		local cut = base and base.cut or 0
		local scope = head and head.scope
		if not base then
			clearSaved()
		else
			log.restored = cut
			if fromArchive then log.restoredFrom = "archive" end
		end
		state.source,state.total,state.done = source,source.bytes,head and head.bytes or 0
		log.bytes,log.chunks,log.dropped = state.total,before,0
		mark("directories")
		local ground = {whole={},visited={},points={},lifted={},heights={},clear={},grids={}}
		local roots = {ground=ground}
		for name in pairs(kept) do roots[name]=C.Journal(name) end
		local tx = K.Open(roots,base,head,reject)
		state.tx = tx
		for name,t in pairs(ground) do state[name]=t end
		-- grids asked before the checkpoint was open were the game's; the kept ones stand
		for map in pairs(maps) do maps[map]=nil end
		for map,g in K.Each(state.grids) do
			maps[map] = G.Map(g.w,g.h)
			pause()
		end
		for map in pairs(base and base.blocks["ground.clear"] or {}) do stamps[map]=(stamps[map] or 0)+1 end
		local write
		if cut < before then
			mark(base and "suffix" or "cold fold")
			-- The verified carried import precedes the numbered journal in a private archive.
			local first = cut == 0 and chunks[0] and 0 or cut + 1
			for seq=first,before do
				local text = chunks[seq]
				if text then
					local stream,chunk,whose,indoors = path()
					local cursor = {}
					local read,at = C.Records.Reader(text,KINDS,cursor)
					local function each(rec,time)
						tx.seq,tx.line = seq,cursor.ordinal
						local now = within(rec)
						if now~=nil then indoors=now end
						if rec.kind=="session" then
							rec.seq,chunk,whose = seq,G.Plates(rec),rec.character
							if rec.start=="login" or rec.start=="reload" or not scope then scope=rec.time end
						end
						walk(stream,rec,time,chunk or G.Plates(),indoors)
						take(rec,time,whose,(chunk or G.Plates()).reach,indoors,scope)
						tx.line = nil
					end
					state.at = at
					while not read(each,spent) do coroutine.yield() end
					tx.line = math.max(1, cursor.ordinal or 1)
					stream.flush()
					tx.line = nil
					log.dropped = log.dropped+stream.dropped
					state.at,state.done = nil,state.done+#text
				else
					log.missing = (log.missing or 0) + 1
				end
				pause()
			end
		end
		if rejected then return true end
		log.scope = scope
		-- Never let a partial replay outrank a complete archive on the next login.
		if log.missing then
			WC.Problem("Some journal history is missing. Rebuild the private Harvest archive.")
		elseif before>0 and (cut<before or base.generation~=source.generation) and source.roots[before] then
			write = K.Freeze(tx,source,before,install,scope)
			log.kept = {began=GetTime(),cut=before,blocks=0,done=0,total=tx.changes+1}
		elseif fromArchive then
			HarvestChecklistDB.checkpoint = base
		end
		-- the checkpoint the transaction's blocks are: the restored one, or the one written below
		local covering = not write and not log.missing and base or nil
		mark("publish")
		log.published = WC.WorkStats.frames
		state.ready = true
		if WC.StartupMark then WC.StartupMark("Journal folded",before) end
		tell()
		if state.pending then
			state.liveScope = scope
			mark("live drain")
			local i = 1
			while i<=#state.pending do
				C.Records.Line(state.pending[i],state.liveHead,state.fold)
				i = i+1
				pause()
			end
			state.pending = nil
			if state.live.held()>0 then clock:SetScript("OnUpdate",state.tick) end
		end
		if write then
			mark("checkpoint write")
			local writer = coroutine.create(write)
			local ok,out
			repeat
				ok,out = coroutine.resume(writer,pause,log.kept)
				if coroutine.status(writer)=="dead" then break end
				coroutine.yield()
			until false
			if rejected then return true end
			local _,current,id,m = harvestChunks()
			if not ok then
				log.kept.error = WC.Stacked(writer, out)
				WC.Problem("The Compendium checkpoint was not written: "..log.kept.error)
			elseif current==chunks and id==install and m==manifest and state.tx==tx
				and source.generation==out.generation and source.roots[before]==out.root then
				HarvestChecklistDB.checkpoint = out
				covering = out
				log.kept.done,log.kept.ended = log.kept.total,GetTime()
				if WC.StartupMark then WC.StartupMark("Journal kept",log.kept.blocks) end
			else
				log.kept.error = "Journal changed during checkpoint write"
			end
		end
		-- What the kept checkpoint holds, Harvest need not (Journal.lua's H.Covered), once every block of
		-- it is known intact (K.Verify) while a chunk it covers is still in Harvest's save
		if covering and not rejected then
			local held = false
			for n in pairs(chunks) do
				if n <= covering.cut then held = true break end
			end
			if held then mark("checkpoint verify") end
			if not held or K.Verify(tx,pause) and not rejected and state.tx==tx then
				C.Sources.Covered(covering.cut, covering.root)
			end
		end
		return true
	end
	local run = coroutine.create(work)
	mark(nil)
	log.work = since-epoch
	local resumePhase = "dispatch"
	local function job(deadline)
		if rejected then return true end
		stop = deadline
		local start = debugprofilestop()
		-- Attribute the gap to the suspended phase, not to CPU inside it.
		local gap = start-since
		local previous = phaseLog(resumePhase)
		previous.waitMS,log.waitMS = previous.waitMS+gap,log.waitMS+gap
		log.frames = log.frames+1
		phase,since = resumePhase,start
		local ok, result = coroutine.resume(run)
		if rejected then return true end
		resumePhase = phase
		mark(nil)
		local ms = since-start
		log.work,log.maxMS,log.wallMS = log.work+ms,math.max(log.maxMS,ms),since-epoch
		if not ok then
			log.error = WC.Stacked(run, result)
			error(log.error, 0)
		end
		if result then
			log.ended = GetTime()
		else
			log.yields=log.yields+1
			log.phases[resumePhase].yields=log.phases[resumePhase].yields+1
		end
		return result
	end
	local reader = {key="journal",step=job}
	WC.Schedule(reader,3)
	return reader
end
function C.Ready() return state.ready end
-- begun as the world first shows after a login or reload, not at the first look at a tab (the
-- player, 2026-12-04: the Compendium changed beyond recognition when a read begun at its opening
-- ended), so a tab is normally ready when opened; the same slices, never in a fight
if not state.login then
	state.login = CreateFrame("Frame")
	state.login:RegisterEvent("PLAYER_ENTERING_WORLD")
end
state.login:SetScript("OnEvent", function(self)
	self:UnregisterAllEvents()
	-- Travel is required by the terrain reader. Its compiled data loads in one
	-- indivisible client call, so acquire it while the world is still loading.
	C.Sources.LoadTravel()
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
-- when next asked. A missing, disabled or refused map leaves every cell as ground.
local reads = state.reads -- uiMapID -> reading, read, checking updated seeds, or partial
local jobs = state.jobs -- pending map reads, oldest first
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
	WC.Background(state.runTiles, "Journal tiles")
end

-- the walked points on instance map inst, in its world frame: a reach's seeds
local function seedsOn(inst, pause)
	local out = {}
	for map, cells in K.Each(state.points) do
		pause()
		local m = C.Map(map)
		local i, top, left = R.MapOrigin(map)
		if m and i == inst then
			for _, entries in pairs(cells) do
				for _, p in ipairs(entries) do
					out[#out + 1] = { x = top - p.y * m.h / 1000, y = left - p.x * m.w / 1000, z = p.z, ze = p.ze }
					pause()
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
	while i<=(state.heights[map] or 0) do
		pause()
		lift(v.stacked, job.m, state.lifted[heightPage(map,i)][i], pause)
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
		r = {}
		reaches[job.inst] = r
		r.handle = C.Sources.Reach(job.inst, seedsOn(job.inst, pause))
	end
	if r.handle and not r.done then
		count("reachMS", "reach seeds and drops")
		repeat
			pause()
			r.done = r.handle.Step(stop)
			if r.done == false then resumeNextFrame() end
		until r.done ~= false
	end
	if not r.done then
		-- A refused map or an unreadable seed leaves reach unknown.
		reaches[job.inst], reads[job.map], job.partial = nil, "partial", true
		count(nil)
		return true
	end
	G.Tiles(job.m, job.top, job.left, function(x, y, eachCell)
		local s, x0, y0, cs, cells, spread, floors
		count("tileMS", "read terrain tile")
		repeat
			pause()
			s, x0, y0, cs, cells, spread, floors = C.Sources.Ground(job.inst, x, y, r.handle, stop)
			if s == true then resumeNextFrame() end
		until s ~= true
		count("gridMS", "paint terrain row")
		if s == nil then
			job.partial = true
			eachCell(function(cell) job.unknown[cell] = true end)
		elseif s then
			G.Ground(job.m, job.top, job.left, s, x0, y0, cs, cells, spread, G.REACH, job.found, floors, job.own, pause)
		end
	end)
	count("gridMS", "classify cells")
	finish(job, pause, count)
	count(nil)
	return true
end
-- Compare reachable components, not seed coordinates. More footsteps on the
-- same floor do not require rasterizing the city. Each terrain job uses the components
-- of its published reach for the whole map.
local function revise(inst, q, stop)
	local function pause()
		if debugprofilestop() >= stop then stop = coroutine.yield(false) end
	end
	local replace, add = q.full, q.add
	q.full, q.add = nil, nil
	local probe = C.Sources.Reach(inst, replace and seedsOn(inst, pause) or add)
	local ok
	repeat
		pause()
		ok = probe and probe.Step(stop)
		if ok == false then stop = coroutine.yield(false) end
	until ok ~= false
	local old = reaches[inst]
	local different = not ok or not old or not old.done
	if ok and old and old.done then
		local a,b = old.handle and old.handle.got or {}, probe and probe.got or {}
		for k in pairs(b) do pause() if not a[k] then different = true; break end end
		if replace then
			for k in pairs(a) do pause() if not b[k] then different = true; break end end
		elseif different and probe and probe.got then
			for k in pairs(a) do pause() b[k] = true end
		end
	end
	if different then
		reaches[inst] = ok and {handle=probe, done=true} or nil
		for j=#jobs,1,-1 do pause() if jobs[j].inst==inst then table.remove(jobs,j) end end
		for id,i in pairs(mapInstance) do
			pause()
			if i==inst then
				drafting[id], terrain[id], reads[id] = nil, nil, nil
				stamps[id]=(stamps[id] or 0)+1
				if ok then C.Walk(id) else reads[id]="partial" end
			end
		end
		tell()
	end
	q.run = nil
	if q.full or q.add then return false end
	changes[inst]=nil
	for id,i in pairs(mapInstance) do
		if i==inst and reads[id]=="checking" then reads[id]="read" end
	end
	return true
end
function state.readTiles(stop)
	if not state.ready then return false end
	for inst, q in pairs(changes) do
		if debugprofilestop() >= stop then return false end
		q.run = q.run or coroutine.create(function(deadline) return revise(inst, q, deadline) end)
		local ok, done = coroutine.resume(q.run, stop)
		if not ok then
			local co = q.run
			q.run, changes[inst] = nil, nil
			error(WC.Stacked(co, done), 0)
		end
		if not done then return false end
	end
	while jobs[1] and debugprofilestop() < stop do
		local job = jobs[1]
		local at = debugprofilestop()
		local ok, done = coroutine.resume(job.run, stop)
		local now = debugprofilestop()
		if not ok then
			reads[job.map] = "partial"
			table.remove(jobs, 1)
			error(WC.Stacked(job.run, done), 0)
		end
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
	local job = { workMS = 0, map = map, m = m, inst = inst, top = top, left = left, unknown = {}, own = own,
		found = { best = {}, elsewhere = {}, levels = {} } }
	job.run = coroutine.create(function(stop) return readMap(job, stop) end)
	reads[map] = "reading"
	jobs[#jobs + 1] = job
	job.queued = debugprofilestop()
	WC.Background(state.runTiles, "Journal tiles")
end

-- Unknown ground stays nil. Only a tile still loading asks for another slice.
function C.Ground(map, east, south, stop)
	local inst, top, left = R.MapOrigin(map)
	if not (inst and top and left and C.Sources.HasGround(inst)) then return nil end
	local x, y = top - south, left - east
	local s, x0, y0, cs, n = C.Sources.Ground(inst, x, y, nil, stop)
	if s == true then return nil, true end
	if s == nil then return nil end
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
function C.WalkedShare(map)
	local m = map and C.Map(map)
	if not m then return nil end
	local memo = state.zoneWalked
	if not (memo and memo.map == map and memo.stamp == C.ClearStamp(map)) then
		local walked, off = 0, 0
		for _ in pairs(C.Whole(map)) do walked = walked + 1 end
		for _ in pairs(C.Off(map)) do off = off + 1 end
		memo = { map = map, stamp = C.ClearStamp(map), share = walked / math.max(1, m.cols * m.rows - off) }
		state.zoneWalked = memo
	end
	return memo.share
end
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
	return { whole = state.whole, visited = state.visited, terrain = terrain, lifted = state.lifted, clear = state.clear, points = state.points, maps = maps, reads = reads, jobs = jobs,
		reaches = reaches, stamps = stamps, facts = kept.places and C.Journal("places") or nil }
end
