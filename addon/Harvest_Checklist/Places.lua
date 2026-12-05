-- Where a creature stands, from Harvest's records alone, with no game calls (property-tested:
-- python -I tools/test_checklist.py). Each record bounds the creature's distance from where the
-- player stood (T.Add: a nameplate within the plates' reach, the interaction distances and the
-- spell ranges as read, a window within its reach), and its place is where every bound of one
-- life holds (Grid.lua's G.Region; a life is one GUID, Harvest's Edges.lua): a spot, an area, or
-- where it roams when its bounds share no point (it moved, proven). Where the player walked and a
-- standing life's plate did not show cuts ground from its place (T.ABSENT, placeOf), the weaker
-- evidence: presence overrules it. Only a creature seen undisturbed is placed (calm: a pulled one is
-- seen where it was dragged). How often it was there when its ground was looked at is T.Occupancy's. A database never puts a thing
-- anywhere: its spawns are claims about a world that changes by season, quest state and phase (the
-- player, 2026-12-03). The Compendium (BookTab.lua) asks it of each creature it shows.
local T = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Places = T

-- The distances a record bounds, measured on Forever (player/research/plate-triangulation-results.md,
-- run 10, the truth a circle fitted to interaction distance 1's crossings; a bound too wide only
-- places less, one too narrow can call a creature that stood still one that moved):
-- CheckInteractDistance's indexes 1 to 4 (Harvest's `near` bits), { least, most } yards at which
-- each changes: 1 26.4 to 30.6 across creature kinds, 4 the same distance (28.9 on one); 2 and 3
-- read 9.5 on one creature, their spread across kinds unmeasured and taken as 1's (2.1 either way)
T.NEAR = { { 26.4, 30.6 }, { 7.4, 11.6 }, { 7.4, 11.6 }, { 26.4, 30.6 } }
-- a spell's range (Harvest's edge `range`, its rungs line's yards) changes this far past its
-- maximum: 0.6 to 1.8 yd on three spells (the creature's combat reach, most likely), widened by half
-- a yard each way for the kinds unmeasured
T.RANGE = { 0.1, 2.3 }
-- yards past the plates' reach (the header's nameplateMaxDistance) a creature with a plate may
-- stand: the target's plate shows further (run 3), by how much unmeasured
T.PLATE = 15
-- a window of a creature (gossip, merchant, quest, trainer) opens within interaction distance 2:
-- the edges round each window recorded so far had all four distances within (near 15)
T.WINDOW = T.NEAR[2][2]
-- a place no wider than this (its radius, yards) is a spot, a pin on the map: known at least as
-- exactly as a window opened by the creature places it (T.WINDOW), plus the rounding of the
-- record that bounds it most tightly (a place Harvest wrote in whole thousandths, before schema
-- 14, was rounded by up to half of one each way: a window recorded so is still a window's place;
-- which records were rounded is their session header's schema, never a guess from their values).
-- A wider one is an area: where it may stand, not where it stands
T.SPOT = T.WINDOW
-- A creature's plate missing where the player stood says it stood beyond this many yards from
-- there: Grid.lua's REACH, the nearest a plate was seen to come in (the same yards "walked" reads).
-- An absence is the weaker evidence (culling, height, a soft target can hide a plate in reach): it
-- is only read where it is trusted (T.Add's "at"), and never against presence (placeOf: a cut that
-- leaves no point a positive record allows is overruled, counted)
local Grid = HarvestChecklist.Grid
T.ABSENT = Grid.REACH
-- plate edges this close together are the client's culling, not distance (Grid.lua's BURST)
local BURST, BURST_MS = Grid.BURST, Grid.BURST_MS
-- the side of the squares the path's points are found by, thousandths of the map (a map's yards are
-- known only when a place on it is solved)
local PATH_BUCKET = 20

-- What Harvest's records say of where creatures stood: bounds on a creature's distance from the
-- player's places (thousandths of the map), { x, y, lo, hi }: it stood between lo and hi yards
-- from there; times are the server's when the record was written.
function T.Facts()
	return {
		lives = {},    -- life:map -> { npc, map, bounds = { bound, ... }, has = { [bound's text] = true }, first,
		               -- last }: one creature's life (Harvest's Edges.lua), the bounds its edges and windows
		               -- set on one map and the server's times of its first and last; life its GUID where a
		               -- life line named one, else scope:number (scope the UI session its numbers count in)
		guids = {},    -- scope:number -> the GUID Harvest's life line gave that life
		livesOf = {},  -- npc -> { life, ... }: the same lives, by creature
		sights = {},   -- npc -> map -> { bound, ... }: a sighting no life names, each a creature of its own
		               -- (a unit line not by its plate, read under trusted settings; a vendor's or trainer's list; a
		               -- window before schema 13; a vignette the creature's own place, lo and hi 0)
		rungs = {},    -- scope -> { [spell] = { min, max } }: the spell ranges its edges read (Harvest's rungs)
		scopes = {},   -- scope -> { schema, trust, rounded (its places in whole thousandths), stretch, k (its path points so far), open = { [life] =
		               -- run }, ring (its latest plate edges, for bursts), last and lastI (its last path point: its map's paths and index), pending }
		paths = {},    -- map -> { x, y, t (the server's second), sk (scope and stretch), k, ok (trusted), rd (rounded): where the player walked, one
		               -- array a field (a table a point made the collector's work show in the replay's
		               -- frames), by = { [bucket] = { index, ... } }, of = { [stretch] = { index, ... } } };
		               -- a stretch is one layer and instance between moves
		peace = {},    -- npc -> true: seen only as the player could not attack it, never killed
		when = {},     -- "npc:id" | "object:id" | "ware:npc:item" -> the holidays on at every sighting of it
		               -- whose holidays are known (their intersection, { [eventID] = true }), false when
		               -- some known sighting had none of them in common (T.When)
		seenAt = {},   -- "npc:id" | "object:id" -> map -> { x, y, n, by = { [bucket] = { index, ... } }, has }:
		               -- where the player stood at each sighting of it (T.When's chances outside its holidays)
		reads = {},    -- npc -> { events, ... }: the holidays on at each read of its shop whole (T.When's for a ware)
		chance = {},   -- key -> { [map] = { pos, pts } } how far T.When has looked, or true once a chance was found
		stats = { cut = 0, overruled = 0, lives = 0 }, -- absences applied, overruled by presence, lives cut
		looks = {},    -- map -> { n (its path points counted), cells = { [j] = { [i] = looks } } }: T.Occupancy's
		touched = {},  -- npc -> a count of its edges folded (T.Occupancy's answer made again when it grew)
		occ = {},      -- npc:map -> { touched, n, answer }: T.Occupancy's, kept while neither grew
		speeds = {},   -- npc -> the most yards a second any edge of it read (Harvest's speed and runspeed, schema
		               -- 21): how far it can move between two of a life's readings (T.Occupancy)
	}
end
-- a UI session's state as its records are folded in order (its header first)
local function scopeOf(f, scope)
	local sc = f.scopes[scope]
	if not sc then
		sc = { stretch = 1, k = 0, open = {}, ring = {} }
		f.scopes[scope] = sc
	end
	return sc
end

-- a bound of lo to hi yards from the record's place: in the list l unless one the same is
-- (has: its texts), true when added; rd whether the place was written in whole thousandths
local function bound(l, has, rec, lo, hi, rd)
	local text = ("%s %s %s %s"):format(rec.x, rec.y, lo, hi)
	if has[text] then return false end
	has[text] = true
	l[#l + 1] = { x = rec.x, y = rec.y, lo = lo, hi = hi, rd = rd or nil }
	return true
end
-- whether scope's records give their places in whole thousandths (before schema 14)
local function roundedIn(f, scope)
	local sc = scope and f.scopes[scope]
	return sc and sc.rounded or false
end
-- a sighting of creature npc no life names: lo to hi yards from the record's place
local function sight(f, npc, rec, lo, hi, scope)
	if not (npc and rec.map and rec.x and rec.y) then return false end
	local maps = f.sights[npc] or {}
	f.sights[npc] = maps
	local s = maps[rec.map] or { has = {} }
	maps[rec.map] = s
	return bound(s, s.has, rec, lo, hi, roundedIn(f, scope))
end
-- the life of one creature on the record's map, as scope (the UI session) numbers it: its GUID's
-- where a life line named one (one GUID across reloads is one life), seen at time t; and whether
-- that widened its times
local function life(f, scope, n, npc, rec, t)
	if not (scope and n and npc and rec.map and rec.x and rec.y) then return nil, false end
	local id = ("%s:%s"):format(scope, n)
	local key = ("%s:%s"):format(f.guids[id] or id, rec.map)
	local l = f.lives[key]
	if not l then
		l = { npc = npc, map = rec.map, bounds = {}, has = {} }
		f.lives[key] = l
		local of = f.livesOf[npc] or {}
		f.livesOf[npc] = of
		of[#of + 1] = l
	end
	local wider = false
	if t then
		if not l.first or t < l.first then l.first, wider = t, true end
		if not l.last or t > l.last then l.last, wider = t, true end
	end
	return l, wider
end
-- The plate runs of a life (Harvest's in and out edges) on one scope's stretch, where the absences
-- of its plate are read (placeOf): { from = the path points before its in, to = before its out (nil
-- while it shows), plain (its out a distance's: past every interaction distance, alive, no loading
-- screen, not in a burst), burst (its in in a burst: the gap before it culling's), st = { k, lo, hi,
-- ... } (its states: from the path point after k on, it stood lo to hi yards from wherever the player
-- stood, each calm edge's interaction distances and spell ranges and the plate's reach, held until the
-- next edge changed them: T.Occupancy's) }
local function runsOf(l, sk)
	l.runs = l.runs or {}
	local r = l.runs[sk]
	if not r then
		r = {}
		l.runs[sk] = r
	end
	return r
end
-- a plate edge in or out (ms the client's clock) of life l: its run opened or closed, and the
-- scope's latest edges checked for a burst
local function plate(sc, l, rec)
	local sk, run = sc.sk, nil
	if rec.edge == "in" then
		local list = runsOf(l, sk)
		run = { from = sc.k, st = {} }
		list[#list + 1] = run
		sc.open[l] = run
		l.sk = l.sk or {}
		l.sk[sk] = true
	elseif rec.edge == "out" then
		run = sc.open[l]
		if not run then return false end
		sc.open[l] = nil
		run.to = sc.k
		run.plain = rec.near == 0 and not rec.dead and not rec.loading
	else
		return false
	end
	if not rec.ms then return true end
	local ring = sc.ring
	ring[#ring + 1] = { ms = rec.ms, l = l, edge = rec.edge, run = run }
	while #ring > 0 and ring[1].ms < rec.ms - BURST_MS do table.remove(ring, 1) end
	if #ring >= BURST then
		-- culling: no out among them a distance's, no gap ending in one of them an absence's, and
		-- the path points round it untrusted
		for _, e in ipairs(ring) do
			if e.edge == "out" then
				e.run.plain = false
			else
				e.run.burst = true
				local list = runsOf(e.l, sk)
				for i = 2, #list do
					if list[i] == e.run then list[i - 1].plain = false end
				end
			end
		end
		if sc.last then sc.last.ok[sc.lastI] = false end
		sc.pending = true
	end
	return true
end
-- the header's nameplate settings under which a plate's showing and its absence were measured, and
-- the only ones a nameplate's reading places a creature under (the player, 2026-12-04: old readings
-- under other settings blown away): Grid.lua's G.Trusted, the same test "walked" reads
local function trusted(rec) return Grid.Trusted(Grid.Plates(rec)) end
-- A record of a creature undisturbed (Harvest's H.Disturbed, schema 19): out of a fight, the player
-- not on its threat list, untagged by others. Only such a one says where it stands: a pulled creature
-- (a party tags it far off and drags it to the player, whose plate sees it first) is seen where it was
-- dragged (the player, 2026-12-04: "the undisturbed state has much higher confidence"). Having a
-- target is not disturbance: idle town creatures out of a fight have one (2 of 10 plates in
-- Orgrimmar, read 2026-12-04; the orphans' made every one of their stretches "disturbed", so no
-- absence of theirs was ever read). A record without the fields (before schema 19) or with one
-- unread is not.
local function calm(rec)
	return rec.combat == false and rec.threat == -1 and rec.tap == false
end
-- a stretch ends (a layer move, an instance left or entered): the creatures in view then are gone
-- from it, their runs closed with no distance read
local function stretch(sc, scope)
	for _, run in pairs(sc.open) do
		run.to, run.plain = sc.k, false
	end
	sc.open = {}
	sc.stretch = sc.stretch + 1
	sc.sk = scope .. "#" .. sc.stretch
	sc.last = nil
end

-- an edge's bounds go on the life being folded (T.Add's edge), without a closure an edge
local edgeLife, edgeRec, edgeChanged, edgeRd, edgeLo, edgeHi
local function addEdge(lo, hi)
	edgeChanged = bound(edgeLife.bounds, edgeLife.has, edgeRec, lo, hi, edgeRd) or edgeChanged
	if lo > edgeLo then edgeLo = lo end
	if hi < edgeHi then edgeHi = hi end
end
-- the interaction distances' bounds of near (Harvest's bits): within each one set, past each one not
local function nearBounds(near, add)
	for i, yards in ipairs(T.NEAR) do
		if near % (2 ^ i) >= 2 ^ (i - 1) then add(0, yards[2]) else add(yards[1], math.huge) end
	end
end
-- an edge's spell ranges: { [spell] = 1 within, 0 beyond }, a table live or "id:n,..." read back
local function ranges(v)
	if type(v) == "table" then return v end
	local out = {}
	for spell, n in tostring(v or ""):gmatch("(%d+):(%d+)") do out[tonumber(spell)] = tonumber(n) end
	return out
end

-- Fold one of Harvest's records (Model.lua's shape, as Harvest.On hands it over or Records.lua
-- reads it back) into facts f: time the server's when it was written, scope the UI session its
-- lives are numbered in (a login or reload begins one), reach the nameplates' distance then
-- (yards; its session header's nameplateMaxDistance). True when the facts changed.
-- When a thing was seen (the player, 2026-12-04: "we should carry when"): the holidays on at a
-- sighting (Harvest's Holidays.lua, the session header and its events lines: { [eventID] = icon },
-- nil when unknown) narrow its set to those on at every known sighting. A thing whose set is not
-- empty was only ever seen while those were on: a holiday's (Children's Week's orphans), never one
-- standing there all year. Sightings with the holidays unknown (before schema 18) neither prove nor
-- disprove it.
local function keysOf(rec)
	local kind = rec.kind
	if kind == "unit" or kind == "kill" or (kind == "edge" and not rec.loading) or kind == "trainer" then
		return rec.npc and { "npc:" .. rec.npc }
	elseif kind == "vendor" then
		if not rec.npc then return nil end
		local out = { "npc:" .. rec.npc }
		for _, row in ipairs(rec.rows or {}) do
			if row.item then out[#out + 1] = ("ware:%s:%s"):format(rec.npc, row.item) end
		end
		return out
	elseif kind == "dialog" or kind == "vignette" or kind == "object" or kind == "loot" then
		if rec.src == "npc" and rec.id then return { "npc:" .. rec.id } end
		if rec.src == "object" and rec.id then return { "object:" .. rec.id } end
	end
end
-- where the player stood at a sighting of key (once a place: thousandths to the place's own digits)
local function seenAt(f, key, rec)
	if key:sub(1, 5) == "ware:" or not (rec.map and rec.x and rec.y) then return end
	local maps = f.seenAt[key] or {}
	f.seenAt[key] = maps
	local at = maps[rec.map]
	if not at then
		at = { x = {}, y = {}, by = {}, has = {} }
		maps[rec.map] = at
	end
	local text = rec.x .. " " .. rec.y
	if at.has[text] then return false end
	at.has[text] = true
	local i = #at.x + 1
	at.x[i], at.y[i] = rec.x, rec.y
	local b = math.floor(rec.x / PATH_BUCKET) .. " " .. math.floor(rec.y / PATH_BUCKET)
	local list = at.by[b] or {}
	at.by[b] = list
	list[#list + 1] = i
	return true
end
local function seenWhen(f, rec, events)
	local keys = keysOf(rec)
	if not keys then return false end
	local placed = false
	for _, key in ipairs(keys) do placed = seenAt(f, key, rec) or placed end
	if not events then return placed end
	-- a shop read whole: a chance for each of its wares not on it to have been seen (T.When)
	if rec.kind == "vendor" and rec.npc and rec.rows and not rec.hid then
		local list = f.reads[rec.npc] or {}
		f.reads[rec.npc] = list
		list[#list + 1] = events
		placed = true
	end
	local changed = placed
	for _, key in ipairs(keys) do
		local was = f.when[key]
		if was == nil then
			local set
			for id in pairs(events) do
				set = set or {}
				set[id] = true
			end
			f.when[key], changed = set or false, true
		elseif was then
			local left
			for id in pairs(was) do
				if events[id] then
					left = left or {}
					left[id] = true
				end
			end
			if not left then f.when[key], changed = false, true
			else
				for id in pairs(was) do
					if not left[id] then
						f.when[key], changed = left, true
						break
					end
				end
			end
		end
	end
	return changed
end
-- whether any of the holidays in set were on in events ({ [eventID] = icon }; nil: unknown, never on)
function T.During(set, events)
	if not events then return false end
	for id in pairs(set) do
		if events[id] then return true end
	end
	return false
end
-- map -> { w, h } yards (Checklist's C.Map), for T.When's chances; set by the checklist, a test's own
local sizeOf
function T.Sizes(fn) sizeOf = fn end
-- whether path point n of P (trusted, its holidays known, none of set on) lies within REACH yards of
-- sighting place q of at, on a map of size m
local function outside(P, n, set)
	local ev = P.ev[n]
	return P.ok[n] and type(ev) == "table" and not T.During(set, ev)
end
local function near(P, n, at, q, m)
	local dx, dy = (P.x[n] - at.x[q]) / 1000 * m.w, (P.y[n] - at.y[q]) / 1000 * m.h
	return dx * dx + dy * dy <= Grid.REACH * Grid.REACH
end
-- whether key had a chance to be seen outside set: for a creature or object, a trusted point walked
-- with its holidays known and none of set on, within a plate's reach (REACH, the nearest a plate was
-- measured to come in) of a place the player stood at a sighting of it; for a ware, a whole read of
-- its shop with none of set on. Without one, being seen only during set proves nothing: a holiday on
-- through every record (a week's Call to Arms: every creature seen that week was "its") is no
-- holiday's creature. Looked for incrementally (f.chance: the places and points already compared),
-- and once found it holds (a point outside a set is outside every narrower one).
local function chance(f, key, set)
	local c = f.chance[key]
	if c == true then return true end
	if key:sub(1, 5) == "ware:" then
		local npc = tonumber(key:match("^ware:(%d+):"))
		for _, ev in ipairs(f.reads[npc] or {}) do
			if not T.During(set, ev) then
				f.chance[key] = true
				return true
			end
		end
		return false
	end
	if not sizeOf then return false end
	c = c or {}
	f.chance[key] = c
	for map, at in pairs(f.seenAt[key] or {}) do
		local P, m = f.paths[map], sizeOf(map)
		if P and m then
			local done = c[map] or { pos = 0, pts = 0 }
			c[map] = done
			local rx, ry = Grid.REACH / m.w * 1000, Grid.REACH / m.h * 1000
			-- each new place against every point near it
			for q = done.pos + 1, #at.x do
				for i = math.floor((at.x[q] - rx) / PATH_BUCKET), math.floor((at.x[q] + rx) / PATH_BUCKET) do
					for j = math.floor((at.y[q] - ry) / PATH_BUCKET), math.floor((at.y[q] + ry) / PATH_BUCKET) do
						for _, n in ipairs(P.by[i .. " " .. j] or {}) do
							if n <= done.pts and outside(P, n, set) and near(P, n, at, q, m) then
								f.chance[key] = true
								return true
							end
						end
					end
				end
			end
			done.pos = #at.x
			-- each new point against every place near it
			for n = done.pts + 1, #P.x do
				if outside(P, n, set) then
					for i = math.floor((P.x[n] - rx) / PATH_BUCKET), math.floor((P.x[n] + rx) / PATH_BUCKET) do
						for j = math.floor((P.y[n] - ry) / PATH_BUCKET), math.floor((P.y[n] + ry) / PATH_BUCKET) do
							for _, q in ipairs(at.by[i .. " " .. j] or {}) do
								if near(P, n, at, q, m) then
									f.chance[key] = true
									return true
								end
							end
						end
					end
				end
			end
			done.pts = #P.x
		end
	end
	return false
end
-- the holidays a thing ("npc:id", "object:id", "ware:npc:item") was only ever seen during, {
-- [eventID] = true }: seen at every sighting whose holidays are known while one of them was on, and
-- looked for at least once while none was (chance); nil otherwise (seen outside them, its times
-- unknown, or never looked for outside them)
function T.When(f, key)
	local set = f.when[key]
	if not set then return nil end
	return chance(f, key, set) and set or nil
end

local heldEvents -- the holidays T.Add's record was written under (its caller's), for the path's points
local add
function T.Add(f, rec, time, scope, reach, events)
	local when = seenWhen(f, rec, events)
	heldEvents = events
	local changed = add(f, rec, time, scope, reach)
	heldEvents = nil
	return changed or when
end
function add(f, rec, time, scope, reach)
	local kind = rec.kind
	if kind == "unit" then
		-- whether the player could attack it (T.Places' absences round a life's runs ask it)
		local was = rec.npc and f.peace[rec.npc]
		if rec.npc and rec.attack ~= nil then
			if rec.attack then f.peace[rec.npc] = false elseif f.peace[rec.npc] == nil then f.peace[rec.npc] = true end
		end
		local peace = rec.npc and f.peace[rec.npc] ~= was
		-- placed only under trusted settings (trusted), where a plate's sighting is its life's "in"
		-- edge too (Harvest's Units.lua and Edges.lua read the same NAME_PLATE_UNIT_ADDED): the edge
		-- places it, with its life. Another way of seeing it (target, mouse, soft) bounds it by the
		-- interaction distances when read (T.NEAR): on its life when the record names one (schema 20:
		-- its plate had shown), so one moment of a creature that walks never stands as a spot of its
		-- own beside its life's roaming; else a sighting no life names. Nothing without a bound
		local sc = scope and f.scopes[scope]
		if rec.via == "plate" or not (sc and sc.trust) or not rec.near or not calm(rec) then return peace or false end
		if rec.life then
			local l, wider = life(f, scope, rec.life, rec.npc, rec, time)
			if not l then return peace or false end
			local changed = wider
			nearBounds(rec.near, function(lo, hi) changed = bound(l.bounds, l.has, rec, lo, hi, sc.rounded) or changed end)
			return changed or peace or false
		end
		local lo, hi = 0, math.huge
		nearBounds(rec.near, function(x, z) lo, hi = math.max(lo, x), math.min(hi, z) end)
		return hi < math.huge and sight(f, rec.npc, rec, lo, hi, scope) or peace or false
	elseif kind == "edge" then
		-- one life's bounds at an edge (Harvest's Edges.lua), none during a loading screen: within
		-- the plates' reach while it has a plate (every edge but its going), the interaction
		-- distances' and the spell ranges' bounds as read (T.NEAR, T.RANGE: a range with a minimum
		-- bounds only from within, being beyond it two places at once)
		local fast = math.max(rec.speed or 0, rec.runspeed or 0)
		if rec.npc and fast > (f.speeds[rec.npc] or 0) then
			f.speeds[rec.npc] = fast
			f.touched[rec.npc] = (f.touched[rec.npc] or 0) + 1
		end
		local sc = scope and f.scopes[scope]
		if not (sc and sc.trust) then return false end -- placed only under trusted settings (trusted)
		if rec.loading then
			-- no bound, but a run it ends is ended with no distance read
			local id = scope and rec.life and ("%s:%s"):format(scope, rec.life)
			local l = id and rec.map and f.lives[("%s:%s"):format(f.guids[id] or id, rec.map)]
			if l and sc.open[l] then
				sc.open[l].to, sc.open[l].plain = sc.k, false
				sc.open[l] = nil
				return true
			end
			return false
		end
		local l, wider = life(f, scope, rec.life, rec.npc, rec, time)
		if not l then return false end
		f.touched[l.npc] = (f.touched[l.npc] or 0) + 1
		sc.sk = sc.sk or scope .. "#" .. sc.stretch
		local ran = plate(sc, l, rec)
		if not calm(rec) then
			-- a disturbed creature (calm) bounds nothing, and on this stretch its plate's absences say
			-- nothing either (absent): in a fight it may stand anywhere, before and after
			l.disturbed = l.disturbed or {}
			l.disturbed[sc.sk] = true
			return wider or ran
		end
		-- a life its own edge read moving (Harvest's speed, schema 21: GetUnitSpeed's current speed) stood in
		-- no one place while watched: its bounds are moments apart, never one place (placeOf: where it roams)
		local moved = (rec.speed or 0) > 0 and not l.moving
		if moved then l.moving = true end
		edgeLife, edgeRec, edgeChanged, edgeRd, edgeLo, edgeHi = l, rec, wider or ran or moved, sc.rounded, 0, math.huge
		if rec.edge ~= "out" and reach and reach > 0 then addEdge(0, reach + T.PLATE) end
		if rec.near then nearBounds(rec.near, addEdge) end
		local rungs = f.rungs[scope]
		if rungs then
			for spell, n in pairs(ranges(rec.range)) do
				local r = rungs[spell]
				if r and n == 1 then
					addEdge(r.min > 0 and r.min + T.RANGE[1] or 0, r.max + T.RANGE[2])
				elseif r and n == 0 and r.min == 0 then
					addEdge(r.max + T.RANGE[1], math.huge)
				end
			end
		end
		edgeLife, edgeRec = nil, nil
		-- its state from here on while its plate shows: a ring round wherever the player stands (the
		-- interaction distances and spell ranges are the game's from the player's own place)
		local run = rec.edge ~= "out" and sc.open[l]
		if run then
			local st = run.st
			st[#st + 1], st[#st + 2], st[#st + 3] = sc.k, edgeLo, edgeHi
		end
		return edgeChanged
	elseif kind == "life" then
		-- the GUID of a life Harvest numbered in this UI session: its edges and windows from here
		-- on go on the GUID's life (Edges.lua writes it before the life's first edge)
		if not (scope and rec.life and rec.guid) then return false end
		f.guids[("%s:%s"):format(scope, rec.life)] = rec.guid
		return false
	elseif kind == "rungs" then
		-- read only as later edges are folded: no question changes with it
		if not scope then return false end
		local rungs = {}
		for _, row in ipairs(rec.rows or {}) do
			if row.spell and row.min and row.max then rungs[row.spell] = { min = row.min, max = row.max } end
		end
		f.rungs[scope] = rungs
		return false
	elseif kind == "dialog" then
		-- within a window's reach (T.WINDOW): of its life when the line names one, else a sighting
		if rec.src ~= "npc" then return false end
		local l, wider = life(f, scope, rec.life, rec.id, rec, time)
		if l then
			l.window = true -- a window's spot is proof: never cut (placeOf)
			return bound(l.bounds, l.has, rec, 0, T.WINDOW, roundedIn(f, scope)) or wider
		end
		return sight(f, rec.id, rec, 0, T.WINDOW, scope)
	elseif kind == "session" then
		-- its header: the schema and nameplate settings the records after it were written under
		if not scope then return false end
		local had = f.scopes[scope]
		local sc = scopeOf(f, scope)
		local schema, trust = tonumber(rec.schema) or 0, trusted(rec)
		local changed = not had or sc.schema ~= schema or sc.trust ~= trust or not sc.sk
		sc.schema, sc.trust, sc.rounded = schema, trust, schema < 14
		sc.sk = sc.sk or scope .. "#" .. sc.stretch
		if rec.instance ~= nil and rec.instance ~= "none" then
			stretch(sc, scope)
			changed = true
		end
		return changed
	elseif kind == "layer" or kind == "instance" then
		if not scope then return false end
		stretch(scopeOf(f, scope), scope)
		return true
	elseif kind == "kill" then
		if not rec.npc or f.peace[rec.npc] == false then return false end
		f.peace[rec.npc] = false
		return true
	elseif kind == "at" then
		-- where the player walked, kept for the absences of the plates not shown there (placeOf):
		-- trusted only on foot, under the header's settings an absence was measured under, and away
		-- from a burst. (A plate shown is no bound along the path: a target's plate reaches past
		-- T.PLATE by an unmeasured amount, and walking out with Runthak targeted made him "moved".)
		if not (scope and rec.map and rec.x and rec.y) then return false end
		local sc = scopeOf(f, scope)
		sc.sk = sc.sk or scope .. "#" .. sc.stretch
		sc.k = sc.k + 1
		local P = f.paths[rec.map]
		if not P then
			P = { x = {}, y = {}, t = {}, sk = {}, k = {}, ok = {}, ev = {}, rd = {}, by = {}, of = {} }
			f.paths[rec.map] = P
		end
		local i = #P.x + 1
		P.x[i], P.y[i], P.sk[i], P.k[i] = rec.x, rec.y, sc.sk, sc.k
		P.t[i] = time or false
		P.ok[i] = sc.trust and not rec.as and not sc.pending or false
		P.ev[i] = heldEvents or false -- the holidays on as it was walked (false: unknown)
		P.rd[i] = sc.rounded or false
		sc.pending = false
		sc.last, sc.lastI = P, i
		local key = math.floor(rec.x / PATH_BUCKET) .. " " .. math.floor(rec.y / PATH_BUCKET)
		local list = P.by[key] or {}
		P.by[key] = list
		list[#list + 1] = i
		local ofSk = P.of[sc.sk] or {} -- the stretch's points on this map, in their order (k grows)
		P.of[sc.sk] = ofSk
		ofSk[#ofSk + 1] = i
		return true
	elseif kind == "vendor" or kind == "trainer" then
		return sight(f, rec.npc, rec, 0, T.WINDOW, scope)
	elseif kind == "vignette" then
		return rec.src == "npc" and sight(f, rec.id, rec, 0, 0, scope) or false
	end
	return false
end

-- A list of bounds in yards on map m (yards(b) each: cons), the tightest, and the place where
-- every one holds (p: G.Region; nil when none does or none bounds how far), kept for each list
-- while it grows no longer: a life's bounds only grow, and its creature's questions are made
-- again at each of its records
local regions = setmetatable({}, { __mode = "k" })
local singles = setmetatable({}, { __mode = "k" }) -- a sighting's bound -> its list of one, kept as regions' key
local function solved(bounds, m, yards, pace, moving)
	local c = regions[bounds]
	if c and c.n == #bounds and c.m == m and c.moving == moving then return c end
	local cons, tight, p = {}, nil, nil
	for i, b in ipairs(bounds) do
		if pace and i % 256 == 0 then pace() end -- a life of thousands of bounds (a guard's)
		cons[i] = yards(b)
		if not tight or cons[i].hi < tight.hi then tight = cons[i] end
	end
	if tight and tight.hi < math.huge and not moving then
		if #cons == 1 then
			p = cons[1].lo <= cons[1].hi and { x = cons[1].x, y = cons[1].y, r = cons[1].hi } or nil
		else
			p = HarvestChecklist.Grid.Region(cons, pace)
		end
		-- the rounding the spot test allows (T.SPOT): the tightest bound's, which the place lies in;
		-- and its bounds, which its true shape is drawn from (T.Shape)
		if p then p.e, p.cons = tight.e or 0, cons end
	end
	c = { n = #bounds, m = m, moving = moving, cons = cons, tight = tight, p = p }
	regions[bounds] = c
	return c
end

-- The place of one list of bounds on map m (yards: its size): solved (above), and when they share
-- no point (it moved) its patches: where it was at each record, its bounds then (one moment's, all
-- round the one place the player stood: the ring between the farthest least and the nearest most,
-- none when they share no point). A bound in yards: a place in whole thousandths (rd: as Harvest wrote
-- every one before schema 14) was rounded up to half of one each way, which widens it by that much.
-- whether the path's point k of stretch sk, where life l was seen, read its plate missing where a plate
-- would have shown: between two of its runs whose first ended at a distance and whose second began
-- outside a burst (it was there before and after, so then too), or before its first or after its
-- last when the player could never attack it (peace: no one of the player's side ends its life, so
-- it stood there all the stretch); never while its plate showed, nor on a stretch where it was seen
-- disturbed (calm: in a fight it can be anywhere)
local function absent(l, sk, k, peace)
	if l.disturbed and l.disturbed[sk] then return false end
	local prev, nxt
	for _, r in ipairs(l.runs[sk]) do
		if r.from < k and (not r.to or k <= r.to) then return false end
		if r.to and r.to < k then prev = r elseif r.from >= k and not nxt then nxt = r end
	end
	if prev and nxt then return prev.plain and not nxt.burst end
	if nxt then return peace and not nxt.burst end
	if prev then return peace and prev.plain end
	return false
end
-- The place of a life standing still (s.p) less the ground its plate's absences rule out (T.ABSENT
-- round each trusted path point absent says it was missing at), each cut a fallible reading that
-- presence overrules: a cut that alone would leave no square its positive records allow is
-- overruled, and so are all of them when together they would (f.stats counts both). A life with a
-- window's spot is never cut. Once per solve.
local function cut(f, l, s, m, pace)
	if s.cutDone then return end
	s.cutDone = true
	local p = s.p
	if not (p and l and l.sk and l.runs) or l.window then return end
	local P = f.paths[l.map]
	if not P then return end
	local G = HarvestChecklist.Grid
	local shape = T.Shape(p, pace)
	if not shape then return end
	local rounded = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	local reach = p.r + T.ABSENT
	local cx, cy = p.x / m.w * 1000, p.y / m.h * 1000
	local rx, ry = reach / m.w * 1000, reach / m.h * 1000
	local peace = f.peace[l.npc] == true
	-- a creature only seen during a holiday was away outside it: only a point walked while it was on cuts
	local during = T.When(f, "npc:" .. l.npc)
	local cuts, over = {}, 0
	for i = math.floor((cx - rx) / PATH_BUCKET), math.floor((cx + rx) / PATH_BUCKET) do
		for j = math.floor((cy - ry) / PATH_BUCKET), math.floor((cy + ry) / PATH_BUCKET) do
			for _, n in ipairs(P.by[i .. " " .. j] or {}) do
				local sk = P.sk[n]
				if P.ok[n] and l.sk[sk] and (not during or T.During(during, P.ev[n] or nil)) then
					local px, py = P.x[n], P.y[n]
					local x, y = px / 1000 * m.w, py / 1000 * m.h
					local lo = T.ABSENT - (P.rd[n] and rounded or 0)
					if (x - p.x) ^ 2 + (y - p.y) ^ 2 < (p.r + lo) ^ 2 and absent(l, sk, P.k[n], peace) then
						local c = { x = x, y = y, lo = lo }
						if G.Covers(shape, c) then over = over + 1 else cuts[#cuts + 1] = c end
					end
				end
			end
		end
	end
	if pace then pace() end
	local left = #cuts > 0 and G.Cut(shape, cuts)
	if #cuts > 0 and not left then over, cuts = over + #cuts, {} end
	f.stats.overruled = f.stats.overruled + over
	if not left then return end
	f.stats.cut, f.stats.lives = f.stats.cut + #cuts, f.stats.lives + 1
	local x, y, r = G.Encircle(left)
	s.p = { x = x, y = y, r = math.min(r, p.r), cons = p.cons, e = p.e, shape = left }
end

local function placeOf(bounds, m, pace, f, l)
	local rounded = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	local s = solved(bounds, m, function(b)
		local e = b.rd and rounded or 0
		return { x = b.x / 1000 * m.w, y = b.y / 1000 * m.h, lo = math.max(0, b.lo - e), hi = b.hi + e, e = e }
	end, pace, l and l.moving)
	if not s.p and not s.patches and s.tight and s.tight.hi < math.huge then
		local by, order = {}, {}
		for _, c in ipairs(s.cons) do
			local k = c.x .. " " .. c.y
			local a = by[k]
			if not a then
				a = { x = c.x, y = c.y, lo = 0, r = math.huge }
				by[k], order[#order + 1] = a, a
			end
			a.lo, a.r = math.max(a.lo, c.lo), math.min(a.r, c.hi)
		end
		s.patches = {}
		for _, a in ipairs(order) do
			if a.r < math.huge and a.lo <= a.r then
				s.patches[#s.patches + 1] = { x = a.x, y = a.y, lo = a.lo, r = a.r, cons = { { x = a.x, y = a.y, lo = a.lo, hi = a.r } } }
			end
		end
	end
	if f and l then cut(f, l, s, m, pace) end
	return s
end

-- A place's true shape (Grid.lua's G.Shape: every point its bounds allow), made when first asked
-- and kept with it: the circle round a place only says how wide it is (a spot or an area); where
-- it may stand, whether a point is in it and how far one is from it are its shape's
function T.Shape(p, pace)
	if p.shape == nil then
		local G = HarvestChecklist.Grid
		p.shape = G.Shape(p.cons, p.x, p.y, p.r + G.SHAPE, pace) or false
	end
	return p.shape or nil
end
-- whether shape a lies wholly in b (none never does)
local function within(a, b, pace)
	local sa, sb = T.Shape(a, pace), T.Shape(b, pace)
	return sa and sb and HarvestChecklist.Grid.ShapeWithin(sa, sb) or false
end

-- An area's and where it roams' ground less the squares looked at T.NEVER times or more with it never
-- there (T.Occupancy; the player, 2026-12-04: "orphan circle so big still; heat map proves we have the
-- data"): where it could be and repeated looking has not ruled it out. Presence trumps: a square it
-- was there at any look of, or inside a place a sighting with no life put it (a moment's presence
-- occupancy cannot count), is never cut. An area left with no square is gone; a spot is never cut.
-- areas, roams as they stand after the cut.
T.NEVER = 10
local function carve(f, map, m, id, areas, roams, sighted, pace)
	if #areas == 0 and not roams then return areas, roams end
	local occ = T.Occupancy(f, map, m, id, pace)
	if not occ then return areas, roams end
	local G = HarvestChecklist.Grid
	local S = occ.step
	local holes, any = {}, false
	for j, row in pairs(occ.cells) do
		for i, c in pairs(row) do
			if c[2] == 0 and c[1] >= T.NEVER then
				local x, y, kept = (i + 0.5) * S, (j + 0.5) * S, false
				for _, p in ipairs(sighted) do
					local sp = T.Shape(p, pace)
					if sp and G.InShape(sp, x, y) then kept = true break end
				end
				if not kept then
					holes[j] = holes[j] or {}
					holes[j][i] = true
					any = true
				end
			end
		end
		if pace then pace() end
	end
	if not any then return areas, roams end
	local out = {}
	for _, a in ipairs(areas) do
		local s = T.Shape(a, pace)
		local left = s and G.Less(s, holes)
		if left == s then
			out[#out + 1] = a
		elseif left then
			local x, y, r = G.Encircle(left)
			out[#out + 1] = { x = x, y = y, r = math.min(r, a.r), cons = a.cons, e = a.e, shape = left }
		end
	end
	return out, roams and G.Less(roams, holes)
end

-- Where creature id stands on map (m: its size in yards, { w, h }), from Harvest's records alone:
-- each life's place, where all its bounds hold (G.Region), and each sighting no life names its
-- own. A place holding a smaller one of the same creature says nothing that one does not, and is
-- left out. pace, when given, is called after each life, sighting and place weighed (the Compendium
-- yields there, so one creature's first solve spreads over frames: between a guard's last sighting and
-- its first shape it ran 18 ms unpaced in the game, 2026-12-04). What is left, { spots, areas, patches, moved,
-- atOnce }:
--   spots    places no wider than T.SPOT ({ x, y, r } yards): where it stands; the spots of one ID
--            that overlap are one spot (the tightest of them), as many as the distinct spots it
--            stands on
--   areas    the wider places: where it may stand, each with its true shape (T.Shape)
--   patches  the lives whose bounds share no point moved while watched (proven): where each was at
--            each moment Harvest read it (the bounds one record set, from one place of the
--            player's: a ring round it, { x, y, lo, r }, with its shape), all of them where it
--            roams, a patch inside another left out; nil when none did. roams is their shapes'
--            union (Grid.lua's G.Union): where it roams, as one place drawn, measured and walked moved is whether one did, and atOnce then how many of it were seen at once
--            at most: lives of it seen over times that overlap, which only lives on one layer can
--            (each layer's copy has its own GUID)
local function before(a, b)
	if a.r ~= b.r then return a.r < b.r end
	if a.x ~= b.x then return a.x < b.x end
	return a.y < b.y
end
local function apart(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end
local BUCKET = 20 -- yards: the side of the squares T.Places finds a place's neighbours in
-- the most lives of a list seen over times that overlap: a sweep of their first and last
local function atOnce(lives)
	local ends = {}
	for _, l in ipairs(lives) do
		if l.first then
			ends[#ends + 1] = { t = l.first, d = 1 }
			ends[#ends + 1] = { t = l.last, d = -1 }
		end
	end
	table.sort(ends, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		return a.d > b.d -- one life's start before another's end at the same second: both seen then
	end)
	local n, most = 0, 1
	for _, e in ipairs(ends) do
		n = n + e.d
		if n > most then most = n end
	end
	return most
end
function T.Places(f, map, m, id, pace)
	local rounded = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	local places, patches, sighted = {}, {}, {}
	local function placed(bounds, l)
		local s = placeOf(bounds, m, pace, f, l)
		if not s.tight or s.tight.hi == math.huge then return end -- no bound on how far: no place
		if not s.p then
			for _, r in ipairs(s.patches) do
				patches[#patches + 1] = r
				if not l then sighted[#sighted + 1] = r end
			end
			return true
		end
		places[#places + 1] = s.p
		if not l then sighted[#sighted + 1] = s.p end
	end
	local moved = false
	local mine = {}
	for _, l in ipairs(f.livesOf[id] or {}) do
		if l.map == map then
			mine[#mine + 1] = l
			moved = placed(l.bounds, l) or moved
			if pace then pace() end
		end
	end
	local maps = f.sights[id]
	for _, b in ipairs(maps and maps[map] or {}) do
		local one = singles[b] or { b }
		singles[b] = one
		placed(one)
		if pace then pace() end
	end
	-- smallest first, each kept unless one kept already lies inside its shape (the same place again
	-- among them; a vendor's crescent beside its window's spot holds no spot, so it stays: the
	-- player, 2026-12-04, its pin and its outlying ground both). Each looks only at the places near
	-- it (BUCKET yards squares): a place inside another has its circle inside the other's, and spots
	-- that overlap are within two spots' widths (all against all took 100 ms for the guards' 665
	-- places, 2026-12-04)
	table.sort(places, before)
	local kept, near = {}, {}
	local function bucket(x, y) return math.floor(x / BUCKET) .. " " .. math.floor(y / BUCKET) end
	local function around(p, r, fn)
		for i = math.floor((p.x - r) / BUCKET), math.floor((p.x + r) / BUCKET) do
			for j = math.floor((p.y - r) / BUCKET), math.floor((p.y + r) / BUCKET) do
				for _, b in ipairs(near[i .. " " .. j] or {}) do
					if fn(b) then return true end
				end
			end
		end
		return false
	end
	for _, a in ipairs(places) do
		if pace then pace() end
		if not around(a, a.r, function(b) return b.r <= a.r and apart(a, b) + b.r <= a.r and within(b, a, pace) end) then
			kept[#kept + 1] = a
			local k = bucket(a.x, a.y)
			near[k] = near[k] or {}
			table.insert(near[k], a)
		end
	end
	-- the spots that overlap one another: one spot, the tightest of them (kept is smallest first)
	local function spot(a) return a.r <= T.SPOT + (a.e or 0) end
	local spots, areas, joined = {}, {}, {}
	near = {}
	local index = {}
	for i, a in ipairs(kept) do
		if spot(a) then
			index[a] = i
			local k = bucket(a.x, a.y)
			near[k] = near[k] or {}
			table.insert(near[k], a)
		end
	end
	for i, a in ipairs(kept) do
		if pace then pace() end
		if spot(a) and not joined[i] then
			joined[i] = true
			local group, n = { a }, 1
			while n <= #group do
				local g = group[n]
				around(g, 2 * (T.SPOT + rounded), function(b)
					if not joined[index[b]] and apart(g, b) <= g.r + b.r then
						joined[index[b]] = true
						group[#group + 1] = b
					end
				end)
				n = n + 1
			end
			spots[#spots + 1] = a
		end
	end
	for _, a in ipairs(kept) do
		if not spot(a) then areas[#areas + 1] = a end
	end
	local whole
	if #patches > 0 then
		-- a patch inside another adds nothing to where it roams: widest first, each kept unless
		-- a kept one's shape holds its shape
		table.sort(patches, function(a, b)
			if a.r ~= b.r then return a.r > b.r end
			if a.x ~= b.x then return a.x < b.x end
			return a.y < b.y
		end)
		whole = {}
		for _, a in ipairs(patches) do
			if pace then pace() end
			local inside = false
			for _, b in ipairs(whole) do
				if apart(a, b) + a.r <= b.r and within(a, b, pace) then inside = true break end
			end
			if not inside then whole[#whole + 1] = a end
		end
	end
	-- every area and patch with its shape made now, the solve's pace still at hand
	for _, a in ipairs(areas) do
		if pace then pace() end
		T.Shape(a, pace)
	end
	local roams
	if whole then
		local shapes = {}
		for _, a in ipairs(whole) do
			if pace then pace() end
			shapes[#shapes + 1] = T.Shape(a, pace)
		end
		roams = HarvestChecklist.Grid.Union(shapes, pace)
	end
	areas, roams = carve(f, map, m, id, areas, roams, sighted, pace)
	return { spots = spots, areas = areas, patches = whole, roams = roams, moved = moved, atOnce = moved and atOnce(mine) or nil }
end

-- Occupancy (the player, 2026-12-04: "if I've walked in places x y z and almost never see an orphan
-- in place a from distance b, surely you can narrow it down"): for each square of the map (Grid.lua's
-- G.SHAPE yards), how many times it was looked at and how many of those an id was there. A look is a
-- path point Harvest trusts (the header's settings an absence was measured under, on foot, away from a
-- burst: the absences' own test) within Grid.REACH of the square: had one of it stood there, its plate
-- would have shown. It was there at a look when a plate of one of its lives showed then and that life's
-- state (Places' runs: the calm edges' interaction distances, spell ranges and the plate's reach, held
-- round wherever the player stood until an edge changed them) puts the square's middle in its ring. A
-- stretch where a life of it was seen disturbed counts neither (in a fight it can be anywhere); a
-- holiday's creature only counts the looks made while its holiday was on. With the creature's speed
-- measured (f.speeds: the most yards a second any edge of it read), one life's readings bound each
-- other: at a look it stood within each other reading's ring of that life widened by how far it can
-- move between the two (speed x (the seconds apart + T.LAG)), so a presence marks only the squares
-- every such ring allows, the life's track; with no speed read, each look's own ring alone (as before
-- schema 21). Counts, never a probability
-- without its sample: { step, cells = { [j] = { [i] = { looks, there } } } } (squares looked at only),
-- nil when nothing was looked at. pace as T.Places'. Kept (f.occ) until its edges or the path grow:
-- the looks of the map's path are counted once for every creature (f.looks), each new point added.
local OCC_PACE = 64 -- path points between paces
-- seconds two readings' times may differ from the moments they hold: the journal's times are whole
-- seconds (1), the interaction distances and ranges are asked every 0.2 s (Edges.lua), and a path
-- point waits for its height fix's frames before it is written (Height.lua: four, 0.3 s at 15 fps)
T.LAG = 1 + 0.2 + 0.3
local function squaresOf(px, py, R, S, fn)
	local r2 = R * R
	for j = math.floor((py - R) / S), math.floor((py + R) / S) do
		local dy = (j + 0.5) * S - py
		for i = math.floor((px - R) / S), math.floor((px + R) / S) do
			local dx = (i + 0.5) * S - px
			local d2 = dx * dx + dy * dy
			if d2 <= r2 then fn(i, j, d2) end
		end
	end
end
local function bump(cells, i, j, n)
	local row = cells[j]
	if not row then
		row = {}
		cells[j] = row
	end
	row[i] = (row[i] or 0) + n
end
-- T.Occupancy's answer kept for id on map and whether it still holds (true: nothing grew since)
function T.OccupancyKept(f, map, id)
	local c = f.occ[id .. ":" .. map]
	local P = f.paths[map]
	if not c then return nil, false end
	return c.answer, c.touched == (f.touched[id] or 0) and c.n == (P and #P.x or 0) and c.during == T.When(f, "npc:" .. id)
end
function T.Occupancy(f, map, m, id, pace)
	local P = f.paths[map]
	if not P then return nil end
	local G = HarvestChecklist.Grid
	local S, R = G.SHAPE, G.REACH
	local N = #P.x
	-- the map's looks, every creature's, each point counted once
	local L = f.looks[map]
	if not L then
		L = { n = 0, cells = {} }
		f.looks[map] = L
	end
	while L.n < N do
		L.n = L.n + 1
		local i = L.n
		if P.ok[i] then
			squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, function(a, b) bump(L.cells, a, b, 1) end)
		end
		if pace and i % OCC_PACE == 0 then pace() end
	end
	local key = id .. ":" .. map
	local during = T.When(f, "npc:" .. id)
	local c = f.occ[key]
	if c and c.touched == (f.touched[id] or 0) and c.n == N and c.during == during then return c.answer end
	-- this creature's: the stretches it was seen disturbed on, and its holiday
	local lives, out = {}, {}
	for _, l in ipairs(f.livesOf[id] or {}) do
		if l.map == map then lives[#lives + 1] = l end
		for sk in pairs(l.disturbed or {}) do out[sk] = true end
	end
	local function counts(i) return P.ok[i] and not out[P.sk[i]] and (not during or T.During(during, P.ev[i] or nil)) end
	-- the looks it does not count, taken off the map's
	local less = {}
	if next(out) or during then
		for i = 1, N do
			if P.ok[i] and not counts(i) then
				squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, function(a, b) bump(less, a, b, 1) end)
			end
			if pace and i % (OCC_PACE * 16) == 0 then pace() end
		end
	end
	-- where it was at each look its plates showed: each point's rings, every life's, each with the other
	-- readings of its life that narrow it (speed known)
	local v = f.speeds[id]
	local rings, order = {}, {}
	for _, l in ipairs(lives) do
		-- the life's readings: its state at each trusted path point while its plate showed
		local ri, rlo, rhi = {}, {}, {}
		for sk, list in pairs(l.runs or {}) do
			local pts = P.of[sk]
			if pts and not out[sk] then
				for _, run in ipairs(list) do
					local st = run.st
					if st and #st > 0 then
						-- the first of the stretch's points after the run's start (k grows along pts)
						local lo, hi = 1, #pts
						while lo <= hi do
							local mid = math.floor((lo + hi) / 2)
							if P.k[pts[mid]] <= run.from then lo = mid + 1 else hi = mid - 1 end
						end
						local s = 1
						for q = lo, #pts do
							local i = pts[q]
							local k = P.k[i]
							if run.to and k > run.to then break end
							while s + 3 <= #st and st[s + 3] < k do s = s + 3 end
							if st[s] < k and P.ok[i] then
								local n = #ri + 1
								ri[n], rlo[n], rhi[n] = i, st[s + 1], st[s + 2]
							end
						end
						if pace then pace() end
					end
				end
			end
		end
		for a = 1, #ri do
			local i = ri[a]
			if counts(i) then
				local r = rings[i]
				if not r then
					r = {}
					rings[i] = r
					order[#order + 1] = i
				end
				-- the other readings that cut ground within this one's ring and reach: each widened by
				-- how far the life could move between them; one that cuts nothing there is left out
				local cons = false
				local ti = P.t[i]
				if v and v > 0 and ti then
					local xi, yi = P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h
					local Rc = math.min(R, rhi[a])
					for b = 1, #ri do
						local j = ri[b]
						local tj = P.t[j]
						if b ~= a and tj then
							local w = v * (math.abs(ti - tj) + T.LAG)
							local xj, yj = P.x[j] / 1000 * m.w, P.y[j] / 1000 * m.h
							local d = math.sqrt((xi - xj) ^ 2 + (yi - yj) ^ 2)
							local lo, hi = rlo[b] - w, rhi[b] + w
							if hi < d + Rc or (lo > 0 and lo > d - Rc) then
								cons = cons or {}
								local c = #cons
								lo = lo > 0 and lo or 0
								cons[c + 1], cons[c + 2], cons[c + 3], cons[c + 4] = xj, yj, lo * lo, hi * hi
							end
						end
					end
				end
				r[#r + 1], r[#r + 2], r[#r + 3] = rlo[a], rhi[a], cons
			end
			if pace and a % OCC_PACE == 0 then pace() end
		end
	end
	local there = {}
	for n, i in ipairs(order) do
		local r = rings[i]
		local px, py = P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h
		squaresOf(px, py, R, S, function(a, b, d2)
			for q = 1, #r, 3 do
				local lo = r[q]
				local hi = r[q + 1]
				if d2 >= lo * lo and d2 <= hi * hi then
					local cons, fits = r[q + 2], true
					if cons then
						local sx, sy = (a + 0.5) * S, (b + 0.5) * S
						for c = 1, #cons, 4 do
							local e2 = (sx - cons[c]) ^ 2 + (sy - cons[c + 1]) ^ 2
							if e2 < cons[c + 2] or e2 > cons[c + 3] then
								fits = false
								break
							end
						end
					end
					if fits then
						bump(there, a, b, 1)
						return
					end
				end
			end
		end)
		if pace and n % OCC_PACE == 0 then pace() end
	end
	local cells, any = {}, false
	for j, row in pairs(L.cells) do
		local minus, at = less[j], there[j]
		for i, n in pairs(row) do
			local looks = n - (minus and minus[i] or 0)
			if looks > 0 then
				local dst = cells[j]
				if not dst then
					dst = {}
					cells[j] = dst
				end
				dst[i] = { looks, at and at[i] or 0 }
				any = true
			end
		end
	end
	local answer = any and { step = S, cells = cells } or nil
	f.occ[key] = { touched = f.touched[id] or 0, n = N, during = during, answer = answer }
	return answer
end

return T
