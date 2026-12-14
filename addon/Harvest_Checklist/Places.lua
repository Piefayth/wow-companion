-- Where a creature stands, from Harvest's records alone, with no game calls (property-tested:
-- python -I tools/guard.py tools/test_checklist.py). Each record bounds the creature's distance from where the
-- player stood (T.Add: a nameplate within the plates' reach, the interaction distances and the
-- spell ranges as read, a window within its reach), and its place is where every bound of one
-- life holds. A conflict preserves the window and records incompatible range
-- evidence separately. Only measured speed can classify a life as moving.
-- A plate missing where the player stood rules nothing out: measured, a creature standing within
-- 25.6 yd of the player had no plate 13% of the time in Orgrimmar and 53% in Booty Bay (the plate
-- probe's runs, 2026-12-03; heights, culling), and nothing in the records tells those apart from a
-- creature away (tools/sim_places.py: absences cut standing creatures' true spots). Only a creature seen undisturbed is placed (calm: a pulled one is
-- seen where it was dragged). How often it was there when its ground was looked at is T.Occupancy's. A database never puts a thing
-- anywhere: its spawns are claims about a world that changes by season, quest state and phase (the
-- player, 2026-12-03). The Compendium (BookTab.lua) asks it of each creature it shows.
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Places = HarvestChecklist.Places or {}
local T = HarvestChecklist.Places

-- The distances a record bounds, measured on Forever (player/research/plate-triangulation-results.md,
-- run 10, the truth a circle fitted to interaction distance 1's crossings; a bound too wide only
-- places less, one too narrow can call a creature that stood still one that moved):
-- CheckInteractDistance's indexes 1 to 4 (Harvest's `near` bits), { least, most } yards at which
-- each changes: 1 26.4 to 30.6 across creature kinds, 4 the same distance (28.9 on one); 2 and 3
-- read 9.5 on one creature, their spread across kinds unmeasured and taken as 1's (2.1 either way)
T.NEAR = { { 26.4, 30.6 }, { 7.4, 11.6 }, { 7.4, 11.6 }, { 26.4, 30.6 } }
-- a spell's range (Harvest's edge `range`, its rungs line's yards) changes this far past its
-- maximum: 0.6 to 1.8 yd on three spells on the plate probe (the creature's combat reach, most
-- likely); on the real journal (2026-12-05: the 355 lives whose every edge read them standing still,
-- each at the point deepest inside its bounds) the 2,639 readings within a range lay at most 3.7 yd
-- past it (its 99.9th percentile 2.4), the 1,049 beyond one at least 0.8 past it: the most read is
-- the upper margin (2.3 called Lumak, a trainer who never moves, a creature that moved by 0.14 yd)
T.RANGE = { 0.1, 3.7 }
-- yards past the plates' reach (the header's nameplateMaxDistance) a creature with a plate may stand,
-- measured on the plate probe's runs with the reach at 45 (every edge with a truth, out of a fight, past
-- every interaction distance): an untargeted plate (Harvest's edge mine false, schema 22) went at 50.9
-- at most (runs 9 and 10, 72 edges); the player's target's shows from farther (75.8 in run 3, no most
-- known), so a plate that is the player's target or a soft target bounds nothing; one whose edge does
-- not say (before schema 22, or unread) was the farthest any plate was seen at, 111.6
T.PLATE = 50.9 - 45
T.PLATE_ANY = 111.6 - 45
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
local Grid = HarvestChecklist.Grid
-- plate edges this close together are the client's culling, not distance (Grid.lua's BURST)
local BURST, BURST_MS = Grid.BURST, Grid.BURST_MS
-- the side of the squares the path's points are found by, thousandths of the map (a map's yards are
-- known only when a place on it is solved)
local PATH_BUCKET = 20
-- the square at i, j (in squares) as one number, a square's key (never a string made at every point)
local function square(i, j) return i * 65536 + j end
local NONE = {}

-- What Harvest's records say of where creatures stood: bounds on a creature's distance from the
-- player's places (thousandths of the map), { x, y, lo, hi }: it stood between lo and hi yards
-- from there; times are the server's when the record was written.
function T.Facts()
	return {
		interactions = {}, -- NPC -> window fixes and separately qualified approaches
		lives = {},    -- life:map -> { npc, map, bounds = { bound, ... }, has (bound's, the ones held), events
		               -- (bound's), first, last }: one creature's life (Harvest's Edges.lua), the bounds its
		               -- edges and windows set on one map and the server's times of its first and last; life
		               -- its GUID where a life line named one, else scope:number (scope the UI session its
		               -- numbers count in)
		guids = {},    -- scope:number -> the GUID Harvest's life line gave that life
		livesOf = {},  -- npc -> { life:map, ... }: the same lives' keys, by creature
		sights = {},   -- npc -> map -> { bound, ... }: a sighting no life names, each a creature of its own
		               -- (a unit line not by its plate, read under trusted settings; a vendor's or trainer's list; a
		               -- window before schema 13; a vignette the creature's own place, lo and hi 0)
		rungs = {},    -- scope -> { [spell] = { min, max } }: the spell ranges its edges read (Harvest's rungs)
		scopes = {},   -- scope -> { schema, trust, rounded (its places in whole thousandths), stretch, k (its path points so far), open = { [life:map] =
		               -- its run's index in the life's runs of this stretch }, ring (its latest plate edges, for bursts), lastMap and
		               -- lastI (its last path point: its map and index in the map's paths), pending }
		paths = {}, walked = {}, -- current tail by map, completed pages by map and offset
		squares = {}, stretches = {}, -- observation ordinals by square/holiday and stretch
		holidays = {}, -- the sets of holidays records were written under ({ [eventID] = icon }), each once: a path
		               -- point's and a shop read's are an index here
		holidayAt = {}, -- a set's text (its IDs and icons in order) -> its index in holidays
		when = {},     -- "npc:id" | "object:id" | "ware:npc:item" -> the holidays on at every sighting of it
		               -- whose holidays are known (their intersection, { [eventID] = true }), false when
		               -- some known sighting had none of them in common (T.When)
		seenAt = {},   -- bounded sighting pages for holiday comparisons
		reads = {},    -- npc -> { holidays, ... }: the holidays on at each read of its shop whole (an index in
		               -- holidays; T.When's for a ware)
		touched = {},  -- npc -> a count of its edges folded (T.Occupancy's answer made again when it grew)
		passes = {}, passCount = {}, passEpoch = 0, pathRev = {},
		rev = {},      -- npc:map -> revision and latest located chunk
	}
end
-- Derived readers share work for one installed fold without writing into it.
local readers = setmetatable({}, { __mode = "k" })
local function derived(f)
	local memo = readers[f]
	if not memo then
		memo = { chance={}, looks={}, occ={} }
		readers[f] = memo
	end
	return memo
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

-- The current observation collects all range bounds on this record before position deduplication.
local now = {}
local heldEvents -- index of this record's holidays in f.holidays
local function bound(l, has, rec, lo, hi, rd, ev, direct)
	local e = now.event
	if not e then
		e = { seq = now.seq, t = now.t, visit = now.visit, ms = rec.ms, sk = now.sk, x = rec.x, y = rec.y,
			lo = lo, hi = hi, rd = rd or nil, direct = direct }
		ev[#ev + 1], now.event = e, e
	else
		e.lo, e.hi = math.max(e.lo, lo), math.min(e.hi, hi)
	end
	-- the place as one number (thousandths to three decimals, as seenAt's), then its distances (a
	-- bound's text made at every bound was most of the creatures' share of the journal's read,
	-- 2026-12-05)
	local q = math.floor(rec.x * 1000 + 0.5) * 4194304 + math.floor(rec.y * 1000 + 0.5)
	if direct then q = -q - 1 end
	if rd then q = q + 8796093022208 end
	local at = has[q]
	if not at then
		at = {}
		has[q] = at
	end
	for i = 1, #at, 2 do
		if at[i] == lo and at[i + 1] == hi then return false end
	end
	now.unique = true
	at[#at + 1], at[#at + 2] = lo, hi
	l[#l + 1] = { x = rec.x, y = rec.y, lo = lo, hi = hi, rd = rd or nil, direct = direct, t = now.t }
	return true
end
-- whether scope's records give their places in whole thousandths (before schema 14)
local function roundedIn(f, scope)
	local sc = scope and f.scopes[scope]
	return sc and sc.rounded or false
end
-- Only readers with a published prefix need per-life notifications.
-- Weak keys release abandoned passes without changing the checkpoint.
local readers = setmetatable({}, {__mode="k"})
local function observed(f, npc, map, located, changed)
	local key = npc .. ":" .. map
	local r = f.rev[key] or { n = 0 }
	f.rev[key] = r
	local crossed = located and r.located and now.seq ~= r.located and HarvestChecklist.Fused
	if crossed then
		local through = HarvestChecklist.Fused.PackedThrough(HarvestChecklist.Fused.Header(npc,map),f)
		crossed = through and r.located <= through and (not now.seq or now.seq > through)
	end
	if located then r.located = now.seq or false end
	if readers[r] and now.lifeKey then
		for _,changedLives in pairs(readers[r]) do changedLives[now.lifeKey] = true end
	end
	if not (now.unique or changed or crossed) then return end
	r.n = r.n + 1
	if T.PlaceDirty then
		local life = now.lifeKey and f.lives[now.lifeKey]
		T.PlaceDirty(npc,map,now.event,life)
	end
end
function T.EvidenceRev(f, npc, map)
	local r = f and npc and map and f.rev[npc .. ":" .. map]
	return r and r.n or 0
end
-- One facts tree belongs to one installation. Only numbered observations can be packed.
local function unpacked(seq, through)
	return not through or not seq or seq > through
end
function T.HasLiveEvidence(f, map, id, through)
	local r = f and id and map and f.rev[id .. ":" .. map]
	return r ~= nil and r.located ~= nil and unpacked(r.located, through)
end
-- a sighting of creature npc no life names: lo to hi yards from the record's place
local function sight(f, npc, rec, lo, hi, scope)
	if not (npc and rec.map and rec.x and rec.y) then return false end
	local maps = f.sights[npc] or {}
	f.sights[npc] = maps
	local s = maps[rec.map] or { has = {}, events = {} }
	maps[rec.map] = s
	if now.t and (not s.last or now.t > s.last) then s.last = now.t end
	bound(s, s.has, rec, lo, hi, roundedIn(f, scope), s.events, rec.kind ~= "unit" and rec.kind ~= "soft" or nil)
	-- An immutable run start lets any reader count equal events up to
	-- its own cursor. A session boundary can cross the packed frontier.
	local b,previous = now.event,s.events[#s.events-1]
	if previous and previous.seq==b.seq and previous.x==b.x and previous.y==b.y
		and previous.lo==b.lo and previous.hi==b.hi and previous.rd==b.rd and previous.direct==b.direct then
		b.run = previous.run or #s.events-1
	end
	observed(f,npc,rec.map,hi<math.huge,b.direct and previous and previous.seq~=b.seq)
	return true
end
-- the life of one creature on the record's map, as scope (the UI session) numbers it: its GUID's
-- where a life line named one (one GUID across reloads is one life), seen at time t; and whether
-- that widened its times
local function life(f, scope, n, npc, rec, t)
	if not (scope and n and npc and rec.map) then return nil, false end
	local id = ("%s:%s"):format(scope, n)
	local key = ("%s:%s"):format(f.guids[id] or id, rec.map)
	now.lifeKey = key
	local l = f.lives[key]

	if not l then
		l = { id = f.guids[id] or id, npc = npc, map = rec.map, bounds = {}, has = {}, events = {} }
		f.lives[key] = l
		local of = f.livesOf[npc] or {}
		f.livesOf[npc] = of
		of[#of + 1] = key
	end
	-- Plate runs delimit visits. A window outside an open run is its own visit.
	if rec.edge == "in" or ((rec.kind == "edge" or rec.sample) and (not l.visit or l.visitSk ~= now.sk)) then
		l.visit, l.visitSk = #l.events + 1, now.sk
	end
	now.visit = (l.visitSk == now.sk and l.visit) or (#l.events + 1)
	if rec.edge == "out" then l.visit = nil end
	local wider = false
	if t then
		if not l.first or t < l.first then l.first, wider = t, true end
		if not l.last or t > l.last then l.last, wider = t, true end
	end
	return l, wider, key
end
-- the run of life l (its key) open on scope sc's stretch, nil when none is
local function openRun(sc, l, key)
	local i = sc.open[key]
	return i and l.runs[sc.sk][i]
end
-- The plate runs of a life (Harvest's in and out edges) on one scope's stretch: { from = the path
-- points before its in, to = before its out (nil while it shows), k, lo, hi, ... (its states: from
-- the path point after k on, it stood lo to hi yards from wherever the player stood, each calm edge's
-- interaction distances and spell ranges and the plate's reach, held until the next edge changed them:
-- T.Occupancy's) }
local function runsOf(l, sk)
	l.runs = l.runs or {}
	local r = l.runs[sk]
	if not r then
		r = {}
		l.runs[sk] = r
	end
	return r
end
local PATH_PAGE = 128
local function page(f,map,i)
	local tail = f.paths[map]
	if i>tail.start then return tail end
	return f.walked[map..":"..(math.floor((i-1)/PATH_PAGE)*PATH_PAGE)]
end
-- Count bursts across the current scope's plate edges.
local function plate(f, sc, l, key, rec)
	local sk, run = sc.sk, nil
	if sc.schema >= 29 then
		-- Only real arrivals and departures count toward bursts. Each new path
		-- sample supplies its own rings, so there is no edge state to carry.
		if rec.edge ~= "in" and rec.edge ~= "out" then return false end
	elseif rec.edge == "in" then
		local list = runsOf(l, sk)
		run = { from = sc.k }
		list[#list + 1] = run
		sc.open[key] = #list
	elseif rec.edge == "out" then
		run = openRun(sc, l, key)
		if not run then return false end
		sc.open[key] = nil
		run.to = sc.k
	else
		return false
	end
	if not rec.ms then return true end
	local ring = sc.ring
	ring[#ring + 1] = rec.ms
	while #ring > 0 and ring[1] < rec.ms - BURST_MS do table.remove(ring, 1) end
	if #ring >= BURST then
		-- culling: the path points round it untrusted (T.Occupancy's looks)
		if sc.lastMap then
			page(f,sc.lastMap,sc.lastI).ok[sc.lastI] = false
			f.pathRev[sc.lastMap] = f.pathRev[sc.lastMap]+1
		end
		sc.pending = true
	end
	return true
end
-- the header's nameplate settings under which a plate's showing was measured, and
-- the only ones a nameplate's reading places a creature under (the player, 2026-12-04: old readings
-- under other settings blown away): Grid.lua's G.Trusted, the same test "walked" reads
local function trusted(rec) return Grid.Trusted(Grid.Plates(rec)) end
-- A record of a creature undisturbed (Harvest's H.Disturbed, schema 19): out of a fight, the player
-- not on its threat list, untagged by others. Only such a one says where it stands: a pulled creature
-- (a party tags it far off and drags it to the player, whose plate sees it first) is seen where it was
-- dragged (the player, 2026-12-04: "the undisturbed state has much higher confidence"). Having a
-- target is not disturbance: idle town creatures out of a fight have one (2 of 10 plates in
-- Orgrimmar, read 2026-12-04; the orphans' made every one of their stretches "disturbed"). A record
-- without the fields (before schema 19) or with one unread is not.
local function calm(rec)
	return rec.combat == false and rec.threat == -1 and rec.tap == false
end
-- a stretch ends (a layer move, an instance left or entered): the creatures in view then are gone
-- from it, their runs closed
local function stretch(f, sc, scope)
	for key, i in pairs(sc.open) do
		f.lives[key].runs[sc.sk][i].to = sc.k
	end
	sc.open = {}
	sc.stretch = sc.stretch + 1
	sc.sk = scope .. "#" .. sc.stretch
	sc.lastMap, sc.lastI, sc.art = nil, nil, nil
	sc.ring, sc.pending = {}, false
end

-- an edge's bounds go on the life being folded (T.Add's edge), without a closure an edge
local edgeLife, edgeRec, edgeChanged, edgeRd, edgeLo, edgeHi, edgeSaw
local function addEdge(lo, hi)
	if not (edgeRec.x and edgeRec.y) then return end
	edgeSaw = true
	edgeChanged = bound(edgeLife.bounds, edgeLife.has, edgeRec, lo, hi, edgeRd, edgeLife.events) or edgeChanged
	if lo > edgeLo then edgeLo = lo end
	if hi < edgeHi then edgeHi = hi end
end
-- the interaction distances' bounds of near (Harvest's bits): within each one set, past each one not
local BIT = { 1, 2, 4, 8 } -- each distance's bit (a power a record was a share of the read, 2026-12-05)
local function nearBounds(near, add)
	for i, yards in ipairs(T.NEAR) do
		local bit = BIT[i]
		if near % (2 * bit) >= bit then add(0, yards[2]) else add(yards[1], math.huge) end
	end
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
-- a thing's one key as a list, made once a thing (every record's list and string were a share of
-- the journal's read, 2026-12-05); read only
local oneKey = { npc = {}, object = {} }
local function keyList(side, id)
	local l = oneKey[side][id]
	if not l then
		l = { side .. ":" .. id }
		oneKey[side][id] = l
	end
	return l
end
-- the keys a record of each kind is a sighting of (SEEN[kind](rec) -> a list, or nil)
local SEEN = {}
local function creature(rec) return rec.npc and keyList("npc", rec.npc) end
SEEN.unit, SEEN.kill, SEEN.trainer = creature, creature, creature
function SEEN.edge(rec) return not rec.loading and creature(rec) or nil end
function SEEN.at(rec)
	if not rec.rows or rec.loading then return end
	local keys = {}
	for _, row in ipairs(rec.rows) do
		if row.npc then keys[#keys + 1] = keyList("npc", row.npc)[1] end
	end
	return keys
end
function SEEN.vendor(rec)
	if not rec.npc then return nil end
	local out = { "npc:" .. rec.npc }
	for _, row in ipairs(rec.rows or {}) do
		if row.item then out[#out + 1] = ("ware:%s:%s"):format(rec.npc, row.item) end
	end
	return out
end
local function source(rec)
	if rec.src == "npc" and rec.id then return keyList("npc", rec.id) end
	if rec.src == "object" and rec.id then return keyList("object", rec.id) end
end
SEEN.dialog, SEEN.vignette, SEEN.object, SEEN.loot = source, source, source, source
local function keysOf(rec)
	local keys = SEEN[rec.kind]
	return keys and keys(rec)
end
-- Split on successive digits of the exact recorded coordinate. A leaf
-- owns at most 32 points, even when every sighting is in one map square.
local function insertSight(pages,key,at,q,x,y)
	if at.children then
		local digit = math.floor(q/at.scale)%32
		local child = key..":"..digit
		if not at.children[digit] then
			at.children[digit] = true
			pages[child] = {scale=at.scale*32}
		end
		return insertSight(pages,child,pages[child],q,x,y)
	end
	if not at.has then at.has,at.x,at.y,at.by = {},{},{},{} end
	if at.has[q] then return false end
	if #at.x==32 then
		local old,xs,ys = at.has,at.x,at.y
		at.has,at.x,at.y,at.by,at.children = nil,nil,nil,nil,{}
		for value,i in pairs(old) do insertSight(pages,key,at,value,xs[i],ys[i]) end
		return insertSight(pages,key,at,q,x,y)
	end
	local i = #at.x+1
	at.has[q],at.x[i],at.y[i] = i,x,y
	local b = square(math.floor(x/PATH_BUCKET),math.floor(y/PATH_BUCKET))
	local list = at.by[b] or {}
	at.by[b],list[#list+1] = list,i
	return true
end
local function seenAt(f,key,rec)
	if key:sub(1,5)=="ware:" or not (rec.map and rec.x and rec.y) then return end
	local pages = f.seenAt
	local root = pages[key]
	if not root then
		root = {map=rec.map,scale=1}
		pages[key] = root
	end
	local at = root
	if root.map~=rec.map then
		local address = key..":"..rec.map
		at = pages[address]
		if not at then
			at = {map=rec.map,scale=1,following=root.following}
			root.following,pages[address] = address,at
		end
	end
	local q = math.floor(rec.x*1000+0.5)*4194304+math.floor(rec.y*1000+0.5)
	return insertSight(f.seenAt,key..":"..rec.map,at,q,rec.x,rec.y)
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
		list[#list + 1] = heldEvents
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
			-- narrowed only when one it holds is off now (a set made at every record was most of them)
			local off = false
			for id in pairs(was) do
				if not events[id] then off = true break end
			end
			if off then
				local left
				for id in pairs(was) do
					if events[id] then
						left = left or {}
						left[id] = true
					end
				end
				f.when[key], changed = left or false, true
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
-- whether a creature can stand at x, y yards of map: false only where the walking maps say no ground
-- one can walk (a wall, a building, a cliff); set by the Compendium (its Checklist reads them), every
-- square ground without (the solver itself reads nothing of the game)
local floorOf
function T.Floor(fn) floorOf = fn end
local function near(P, n, at, q, m)
	local dx, dy = (P.x[n] - at.x[q]) / 1000 * m.w, (P.y[n] - at.y[q]) / 1000 * m.h
	return dx * dx + dy * dy <= Grid.REACH * Grid.REACH
end
-- whether key had a chance to be seen outside set: for a creature or object, a trusted point walked
-- with its holidays known and none of set on, within a plate's reach (REACH, the nearest a plate was
-- measured to come in) of a place the player stood at a sighting of it; for a ware, a whole read of
-- its shop with none of set on. Without one, being seen only during set proves nothing: a holiday on
-- through every record (a week's Call to Arms: every creature seen that week was "its") is no
-- holiday's creature. Looked for incrementally (derived(f).chance: the places and points already compared
-- under set; a narrower set looks again, since a point under a holiday it dropped is outside it), and
-- once found it holds (a point outside a set is outside every narrower one). Only the points in the
-- squares round the thing's places are looked at, and of them only those walked under holidays none
-- of set: the work is the few walks near the thing outside its holidays, never every point walked (a
-- creature's first ask walked the map's whole path, and To do's first open stood for seconds on a
-- town's holiday creatures, 2026-12-09).
local function chance(f, key, set)
	local c = derived(f).chance[key]
	if c == true then return true end
	if key:sub(1, 5) == "ware:" then
		local npc = tonumber(key:match("^ware:(%d+):"))
		for _, i in ipairs(f.reads[npc] or {}) do
			if not T.During(set, f.holidays[i]) then
				derived(f).chance[key] = true
				return true
			end
		end
		return false
	end
	if not sizeOf then return false end
	if not c or c.set ~= set then
		c = { set = set }
		derived(f).chance[key] = c
	end
	local function visit(map,address,at)
		if at.children then
			for digit in pairs(at.children) do
				local child = address..":"..digit
				if visit(map,child,f.seenAt[child]) then return true end
			end
			return
		end
		local P, m = f.paths[map], sizeOf(map)
		local done = c[address] or { pos = 0, pts = 0 }
		c[address] = done
		if P and m and (done.pos < #at.x or done.pts < P.n) then
			local pos, pts = done.pos, done.pts
			local away = {} -- holidays (an index in f.holidays) -> whether none of set is among them
			local rx, ry = Grid.REACH / m.w * 1000, Grid.REACH / m.h * 1000
			-- each square of places against the points walked under holidays none of set in the squares
			-- within reach of it: every such point against the square's new places, the points walked
			-- since against all of them
			for _, places in pairs(at.by) do
				local fresh = places[#places] > pos
				local q1 = places[1]
				local bi, bj = math.floor(at.x[q1] / PATH_BUCKET), math.floor(at.y[q1] / PATH_BUCKET)
				for i = math.floor((bi * PATH_BUCKET - rx) / PATH_BUCKET), math.floor(((bi + 1) * PATH_BUCKET + rx) / PATH_BUCKET) do
					for j = math.floor((bj * PATH_BUCKET - ry) / PATH_BUCKET), math.floor(((bj + 1) * PATH_BUCKET + ry) / PATH_BUCKET) do
						for ev, list in pairs(f.squares[map..":"..square(i,j)] or NONE) do
							local out = away[ev]
							if out == nil then
								out = not T.During(set, f.holidays[ev])
								away[ev] = out
							end
							-- (in the order walked: the newest first, down to those already compared)
							for k = out and #list or 0, 1, -1 do
								local n = list[k]
								if n <= pts and not fresh then break end
								-- (a burst after it may have made it untrusted since)
								local points = page(f,map,n)
								if points.ok[n] then
									for k2 = #places, 1, -1 do
										local q = places[k2]
										if n <= pts and q <= pos then break end
										if near(points, n, at, q, m) then
											derived(f).chance[key] = true
											return true
										end
									end
								end
							end
						end
					end
				end
			end
			done.pos, done.pts = #at.x, P.n
		end
	end
	local at = f.seenAt[key]
	while at do
		if visit(at.map,key..":"..at.map,at) then return true end
		at = at.following and f.seenAt[at.following]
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

-- the index in f.holidays of the set events (nil: unknown), each set kept once
local texts = setmetatable({}, { __mode = "k" }) -- a set's text, made once a set
local function holidayOf(f, events)
	if not events then return nil end
	local text = texts[events]
	if not text then
		local ids = {}
		for id, icon in pairs(events) do ids[#ids + 1] = id .. "=" .. tostring(icon) end
		table.sort(ids)
		text = table.concat(ids, ",")
		texts[events] = text
	end
	local i = f.holidayAt[text]
	if not i then
		local copy = {}
		for id, icon in pairs(events) do copy[id] = icon end
		i = (f.holidayCount or 0) + 1
		f.holidayCount = i
		f.holidays[i], f.holidayAt[text] = copy, i
	end
	return i
end
local add
function T.Add(f, rec, time, scope, reach, events)
	local sc = scope and f.scopes[scope]
	now.t, now.sk, now.seq = time, sc and sc.sk or scope, f.seq
	now.visit, now.event, now.unique, now.lifeKey = nil,nil,nil,nil
	heldEvents = holidayOf(f, events)
	local when = seenWhen(f, rec, events)
	local changed = add(f, rec, time, scope, reach)
	heldEvents, now.event = nil, nil
	return changed or when
end
-- What T.Add folds of each record kind: byKind[kind](f, rec, time, scope, reach) -> whether the facts
-- changed. The table, with SEEN's (where a thing was seen), is the kinds Places reads (T.KINDS): a
-- kind it handles is declared by having a handler, so the journal's read never skips one it reads.
local byKind = {}
local function remember(f, rec, fields)
	local id = rec.src == "object" and -rec.id or rec.id
	local list = f.interactions[id] or {}
	f.interactions[id] = list
	fields.map, fields.service = rec.map, rec.what
	fields.source = fields.fixes and "approach" or "direct_window"
	list[#list+1] = fields
	return #list
end
-- The flight map names both the NPC and the current node. Keep that identity,
-- not a nearby node inferred from coordinates or from a flight path.
byKind.flight = function(f, rec, time, scope)
	if rec.src ~= "npc" or not (rec.id and rec.node and rec.map and rec.x and rec.y) then return false end
	sight(f, rec.id, rec, 0, T.WINDOW, scope)
	for _, v in ipairs(f.interactions[rec.id] or {}) do
		if v.node == rec.node and v.map == rec.map and v.x == rec.x and v.y == rec.y then return false end
	end
	remember(f, rec, {node=rec.node, x=rec.x, y=rec.y})
	return true
end
byKind.interaction = function(f, rec, time, scope)
	if not (rec.map and rec.id and rec.what) then return false end
	if rec.src == "npc" then sight(f, rec.id, rec, 0, T.WINDOW, scope)
	elseif rec.src ~= "object" then return false end
	local surface = HarvestChecklist.Sources.InteractionSurface(rec)
	if not surface then return false end
	-- Keep the map observation and its client timestamp with the measured world surface.
	surface.mapX, surface.mapY, surface.ms = rec.x, rec.y, rec.ms
	remember(f, rec, {art=rec.art, repair=rec.repair, surface=surface})
	return true
end
local function offers(v,k)
	return k == v.service or v.node and k == "taxiNode" or v.services and v.services[k]
		or k == "repair" and v.service == "merchant" and v.repair
end
-- Only actual reported service positions, never a kill, reference or
-- inferred centre. These are 2D pins; they confer no height or arrival.
function T.Visits(claim, map, inst, top, left, m)
	local points = claim and claim.points[map]
	if not (points and inst and top and left and m) then return end
	local v = claim.windows
	if not (v.banker or v.characterBanker or v.accountBanker or v.auctioneer or v.binder
		or v.stableMaster or v.trainer or v.merchant or v.taxiNode) then return end
	local visits = {}
	for i,p in ipairs(points) do
		visits[i] = {c=inst,x=top-p.y*m.h/1000,y=left-p.x*m.w/1000,span=T.WINDOW}
	end
	return visits
end
function T.Surfaces(f, npc, map, inst, art, service, top, left, m, node, claim, confirmed)
	local out, approaches, contact, seen = nil, nil, nil, {}
	local function add(x,y,z,ze,ms,w,other)
		local s = {c=inst,x=x,y=y,z=z,ze=ze,ms=ms,window=w}
		if other then
			contact = contact or {}
			contact[#contact+1] = s
		else
			approaches = approaches or {}
			approaches[#approaches+1] = s
		end
	end
	for _, v in ipairs(f.interactions[npc] or {}) do
		local matches = not service or offers(v,service)
		if type(service) == "table" then
			for k, wanted in pairs(service) do if wanted and offers(v,k) then matches = true break end end
		end
		-- A qualified approach to this stationary NPC remains an approach
		-- when the book confirms a different service. Never count it as
		-- opening that service, or substitute another NPC at the counter.
		if (matches or confirmed and v.fixes) and v.map == map and (not v.art or v.art == art) then
			if matches and v.surface and v.surface.c == inst then
				out = out or {}
				out[#out+1] = v.surface
			elseif not out and inst and top and left and m and v.x and v.y then
				local x, y = top-v.y*m.h/1000, left-v.x*m.w/1000
				if matches and v.node then
					local travel = HarvestChecklist.Sources.Travel()
					local n = travel and travel.Data and travel.Data.nodes and travel.Data.nodes[v.node]
					if n and n.c == inst and n.z and not seen[v.node] and (n.x-x)^2+(n.y-y)^2 <= T.WINDOW^2 then
						add(n.x,n.y,n.z,0,nil,{x=x,y=y,node=v.node,span=T.WINDOW})
						seen[v.node] = true
					end
				elseif v.fixes and not f.lives[v.life].moving then
					local w = {x=x,y=y,entryX=v.enterY and top-v.enterY*m.h/1000,
						entryY=v.enterX and left-v.enterX*m.w/1000,span=2*T.WINDOW}
					for _, a in ipairs(v.fixes) do
						add(top-a.y*m.h/1000,left-a.x*m.w/1000,a.z,a.ze,a.ms,w,not matches)
					end
				end
			end
		end
	end
	-- A recorded NPC-to-flight-node identity supplies a 3D destination even
	-- before a personal visit. Require a window on this map within reach of
	-- that exact node; never transfer a node's height to a 2D map estimate.
	if not (out or approaches) and node and claim and claim.windows.taxiNode and top and left and m
		and (not service or service == "taxiNode" or type(service) == "table" and service.taxiNode) then
		local travel = HarvestChecklist.Sources.Travel()
		local n = travel and travel.Data and travel.Data.nodes and travel.Data.nodes[node]
		if n and n.c == inst and n.z then
			for _, p in ipairs(claim.points[map] or {}) do
				local x, y = top-p.y*m.h/1000, left-p.x*m.w/1000
				if (n.x-x)^2+(n.y-y)^2 <= T.WINDOW^2 then
					add(n.x,n.y,n.z,0,nil,{x=n.x,y=n.y,node=node,span=T.WINDOW})
					break
				end
			end
		end
	end
	return out or approaches or contact
end
-- Keep the measured footsteps inside an uninterrupted close-range interval.
-- Require a second reading at the actual window for that same life. Neither
-- the range bits nor a matching XY turn a footstep into an interaction fix.
local function proximity(sc, rec, row)
	if not (sc and row.life) then return end
	local a = sc.close and sc.close[row.life]
	if rec.loading ~= false or row.dead ~= false or row.near ~= 15 or row.speed ~= 0
		or not (row.npc and rec.map and calm(row)) or rec.edge == "out" then
		if a then sc.close[row.life] = nil end
	elseif not a or a.npc ~= row.npc or a.map ~= rec.map or rec.edge == "in" or rec.edge == "near" then
		sc.close = sc.close or {}
		local visit = {npc=row.npc, map=rec.map}
		-- A plate first seen already in range supplies the same positive
		-- observation as a range change. Neither puts the NPC on a circle.
		if rec.edge == "near" or rec.edge == "in" then visit.enterX, visit.enterY = rec.x, rec.y end
		sc.close[row.life] = visit
	end
end
byKind.unit = function(f, rec, time, scope, reach)
	-- placed only under trusted settings (trusted), where a plate's sighting is its life's "in"
	-- edge too (Harvest's Units.lua and Edges.lua read the same NAME_PLATE_UNIT_ADDED): the edge
	-- places it, with its life. Another way of seeing it (target, mouse, soft) bounds it by the
	-- interaction distances when read (T.NEAR): on its life when the record names one (schema 20:
	-- its plate had shown), so one moment of a creature that walks never stands as a spot of its
	-- own beside its life's roaming; else a sighting no life names. Nothing without a bound
	local sc = scope and f.scopes[scope]
	local a = sc and sc.close and sc.close[rec.life]
	if a then
		if rec.map ~= a.map or rec.npc ~= a.npc or rec.dead ~= false or rec.near ~= 15 or not calm(rec) then
			sc.close[rec.life] = nil
		else
			a.x, a.y = rec.x, rec.y
		end
	end
	if rec.via == "plate" or not (sc and sc.trust and rec.x and rec.y) or not rec.near or not calm(rec) then return false end
	if rec.life then
		local l = life(f, scope, rec.life, rec.npc, rec, time)
		if not l then return false end
		nearBounds(rec.near, function(lo, hi) bound(l.bounds, l.has, rec, lo, hi, sc.rounded, l.events) end)
		if now.event then observed(f,l.npc,rec.map,now.event.hi < math.huge) end
		return true
	end
	local lo, hi = 0, math.huge
	nearBounds(rec.near, function(x, z) lo, hi = math.max(lo, x), math.min(hi, z) end)
	return hi < math.huge and sight(f, rec.npc, rec, lo, hi, scope) or false
end
-- Both edges (including archived holds) and synchronous rows supply the same
-- distance bounds. A snapshot row has no edge transition.
local function observation(f, rec, time, scope, reach, row)
	local sc = scope and f.scopes[scope]
	if not sc or not (rec.sample or sc.trust) then return false end
	if rec.loading ~= false then
		-- Only a known non-loading observation can give a bound.
		local id = scope and rec.life and ("%s:%s"):format(scope, rec.life)
		local key = id and rec.map and ("%s:%s"):format(f.guids[id] or id, rec.map)
		local l = key and f.lives[key]
		if l then l.visit = nil end
		local run = l and openRun(sc, l, key)
		if run then
			run.to = sc.k
			sc.open[key] = nil
			return true
		end
		return false
	end
	local l, wider, key = life(f, scope, row.life, row.npc, rec, time)
	if not l then return false end
	f.touched[l.npc] = (f.touched[l.npc] or 0) + 1
	sc.sk = sc.sk or scope .. "#" .. sc.stretch
	local ran = rec.edge and plate(f, sc, l, key, rec)
	if row.dead ~= false then
		l.visit = nil
		return wider or ran
	end
	if not calm(row) then
		l.visit = nil
		if not (l.disturbed and l.disturbed[sc.sk]) and T.PlaceDirty then T.PlaceDirty(l.npc,rec.map) end
		-- Only historical edge runs infer future rings from a previous reading.
		l.disturbed = l.disturbed or {}
		l.disturbed[sc.sk] = true
		if sc.schema < 29 then
			l.from = l.from or {}
			if not l.from[sc.sk] then l.from[sc.sk] = sc.k end
		end
		return wider or ran
	end
	-- A second distinct positive reading establishes sustained motion. Replaying
	-- the same sample or losing a range intersection cannot corroborate it.
	local moved = (row.speed or 0) > 0
	local moving,measured = l.moving,l.speedAt~=nil
	if moved then
		local stamp = tostring(time) .. ":" .. tostring(rec.ms)
		if l.speedAt and l.speedAt ~= stamp then l.moving = true end
		l.speedAt, l.movedSeq = stamp, now.seq
	end
	edgeLife, edgeRec, edgeChanged, edgeRd, edgeLo, edgeHi, edgeSaw = l, rec, wider or ran or moved, sc.rounded, 0, math.huge, false
	if rec.edge ~= "out" and reach and reach > 0 and row.mine ~= true then
		addEdge(0, reach + (row.mine == false and T.PLATE or T.PLATE_ANY))
	end
	if row.near then nearBounds(row.near, addEdge) end
	local rungs = f.rungs[scope]
	if rungs then
		for spell, n in pairs(row.range or NONE) do
			local r = rungs[spell]
			if r and n == 1 then
				addEdge(r.min > 0 and r.min + T.RANGE[1] or 0, r.max + T.RANGE[2])
			elseif r and n == 0 and r.min == 0 then
				addEdge(r.max + T.RANGE[1], math.huge)
			end
		end
	end
	edgeLife, edgeRec = nil, nil
	if edgeSaw then now.event.speed = row.speed end
	local transition = moving~=l.moving or (not measured and moved)
	if edgeSaw or moved then
		observed(f,l.npc,rec.map,edgeHi < math.huge or moved,transition or edgeSaw and now.visit==#l.events)
	elseif ran and T.PlaceDirty then T.PlaceDirty(l.npc, rec.map) end
	local run = rec.edge ~= "out" and openRun(sc, l, key)
	if rec.sample and edgeSaw then
		local list = runsOf(l, sc.sk)
		run = { from = sc.k, to = sc.k + 1 }
		list[#list + 1] = run
	end
	if run and (#run == 0 or run[#run - 1] ~= edgeLo or run[#run] ~= edgeHi) then
		run[#run + 1], run[#run + 2], run[#run + 3] = sc.k, edgeLo, edgeHi
	end
	return edgeSaw or edgeChanged
end
byKind.edge = function(f, rec, time, scope, reach)
	proximity(f.scopes[scope], rec, rec)
	return observation(f, rec, time, scope, reach, rec)
end
byKind.life = function(f, rec, time, scope, reach)
	-- the GUID of a life Harvest numbered in this UI session: its edges and windows from here
	-- on go on the GUID's life (Edges.lua writes it before the life's first edge)
	if not (scope and rec.life and rec.guid) then return false end
	f.guids[("%s:%s"):format(scope, rec.life)] = rec.guid
	return false
end
byKind.rungs = function(f, rec, time, scope, reach)
	-- read only as later edges are folded: no question changes with it
	if not scope then return false end
	local rungs = {}
	for _, row in ipairs(rec.rows or {}) do
		if row.spell and row.min and row.max then rungs[row.spell] = { min = row.min, max = row.max } end
	end
	f.rungs[scope] = rungs
	return false
end
byKind.dialog = function(f, rec, time, scope, reach)
	-- within a window's reach (T.WINDOW): of its life when the line names one, else a sighting
	if rec.src ~= "npc" or not (rec.x and rec.y) then return false end
	local l, _, key = life(f, scope, rec.life, rec.id, rec, time)
	if l then
		local sc = f.scopes[scope]
		local a = sc and sc.close and sc.close[rec.life]
		if a and a.npc == rec.id and a.map == rec.map and a.x == rec.x and a.y == rec.y
			and not l.moving and rec.what then
			if a.visit then
				local v = f.interactions[rec.id][a.visit]
				if v.x == rec.x and v.y == rec.y then v.services[rec.what] = true end
			elseif a.fixes then
				a.visit = remember(f, rec, {art=sc.art, fixes=a.fixes, life=key, x=rec.x, y=rec.y,
					enterX=a.enterX, enterY=a.enterY, services={}})
				a.fixes, a.opened = nil, time
			end
		end
		bound(l.bounds, l.has, rec, 0, T.WINDOW, roundedIn(f, scope), l.events, true)
		observed(f,l.npc,rec.map,true,now.visit==#l.events)
		return true
	end
	return sight(f, rec.id, rec, 0, T.WINDOW, scope)
end
byKind.gossip, byKind.offer, byKind.handin = byKind.dialog, byKind.dialog, byKind.dialog
-- A cursor addresses an immutable prefix. Appending only opens its tail page.
local PASS_PAGE = 32
local function passKey(map,i) return map..":"..math.floor((i-1)/PASS_PAGE) end
function T.Pass(f,map,i)
	return f.passes[passKey(map,i)][(i-1)%PASS_PAGE+1]
end
local function breakPass(f)
	f.passEpoch = f.passEpoch + 1
	f.passBreak = f.seq or false
	f.passMap, f.passArt = nil, nil
end

-- Keep just the measurements needed to replay a pass. Rungs can change
-- between samples, so freeze the measured ranges here.
local function sample(f, rec, scope)
	if not (rec.sample and rec.map and rec.art and rec.x and rec.y and rec.x >= 0 and rec.x <= 1000
		and rec.y >= 0 and rec.y <= 1000 and (rec.x ~= 0 or rec.y ~= 0)
		and not rec.as and rec.eligible == true and rec.complete == true
		and rec.loading == false and rec.restricted == false and rec.missing == 0 and rec.rows
		and tonumber(rec.nameplateMaxDistance) == Grid.SETTING and trusted(rec)) then
		breakPass(f)
		return
	end
	if f.passMap and (f.passMap ~= rec.map or f.passArt ~= rec.art) then breakPass(f) end
	f.passMap, f.passArt = rec.map, rec.art
	local i = (f.passCount[rec.map] or 0)+1
	local key = passKey(rec.map,i)
	local list = f.passes[key] or {}
	f.passes[key],f.passCount[rec.map] = list,i
	local s = { x=rec.x, y=rec.y, art=rec.art, epoch=f.passEpoch, seq=f.seq, split=f.passBreak }
	list[#list+1] = s
	local seen, rungs = {}, f.rungs[scope] or NONE
	for _, row in ipairs(rec.rows) do
		if row.life and row.npc and not seen[row.life] and row.dead == false and calm(row) then
			seen[row.life] = true
			local r = { npc=row.npc, near=row.near }
			s[#s+1] = r
			for spell, hit in pairs(row.range or NONE) do
				local rung = rungs[spell]
				if rung then r[#r+1] = {rung.min, rung.max, hit} end
			end
		end
	end
	if T.PassDirty then T.PassDirty(rec.map) end
end

byKind.session = function(f, rec, time, scope, reach)
	local gap = f.seq and rec.seq and rec.seq ~= f.seq+1
	f.install, f.seq = rec.install, rec.seq
	if rec.start ~= "chunk" or gap then
		breakPass(f)
	elseif not f.passBreak and rec.seq then
		f.passBreak = rec.seq-1
	end
	if not scope then return false end
	local had = f.scopes[scope]
	local sc = scopeOf(f, scope)
	local schema, trust = tonumber(rec.schema) or 0, trusted(rec)
	local changed = not had or sc.schema ~= schema or sc.trust ~= trust or not sc.sk
	sc.schema, sc.trust, sc.rounded = schema, trust, schema < 14
	sc.sk = sc.sk or scope .. "#" .. sc.stretch
	if rec.start == "on" or (rec.instance ~= nil and rec.instance ~= "none") then
		sc.close = nil
		stretch(f, sc, scope)
		changed = true
	end
	return changed
end
byKind.layer = function(f, rec, time, scope, reach)
	breakPass(f)
	if not scope then return false end
	local sc = scopeOf(f, scope)
	sc.close = nil
	stretch(f, sc, scope)
	return true
end
byKind.instance = byKind.layer
byKind.at = function(f, rec, time, scope, reach)
	if not scope then return false end
	sample(f, rec, scope)
	local sc = scopeOf(f, scope)
	if not (rec.map and rec.x and rec.y) then
		sc.close = nil
		if rec.sample and sc.lastMap then stretch(f, sc, scope) return true end
		return false
	end
	sc.sk = sc.sk or scope .. "#" .. sc.stretch
	local usable = sc.trust and not rec.as
	-- An unavailable plate census ends coverage, not a separately recorded
	-- range interval. A map change, a taxi, ghost travel or loading invalidates it.
	local changedMap = sc.lastMap and (rec.map ~= sc.lastMap or rec.art ~= sc.art)
	if changedMap or rec.as or rec.loading or rec.sample and rec.loading == nil then sc.close = nil end
	if rec.sample then
		local distance = tonumber(rec.nameplateMaxDistance)
		local eligible = rec.eligible and rec.loading == false and distance == Grid.SETTING and trusted(rec)
		usable = eligible and rec.complete
		if changedMap or sc.lastMap and not eligible then stretch(f, sc, scope) end
		now.sk = sc.sk
		if not rec.as then
			for _, row in ipairs(rec.rows or NONE) do proximity(sc, rec, row) end
		end
		-- Harvest freezes eligibility with the sample. A partial scan can still give bounds.
		if eligible then
			for _, row in ipairs(rec.rows or NONE) do
				if row.dead ~= nil and row.combat ~= nil and row.threat ~= nil and row.tap ~= nil and row.mine ~= nil then
					now.event, now.visit, now.unique, now.lifeKey = nil,nil,nil,nil
					observation(f, rec, time, scope, distance, row)
				end
			end
		end
	end
	sc.art = rec.art
	for _, a in pairs(sc.close or NONE) do
		if a.map == rec.map and rec.art and rec.z and rec.ze then
			local fix = {x=rec.x, y=rec.y, z=rec.z, ze=rec.ze+0.055, ms=rec.ms}
			local v = a.visit and f.interactions[a.npc][a.visit]
			-- The sample may be written just after the window. Only that
			-- same tick and exact position corroborate it, never a later pass.
			if v and time and time == a.opened and v.x == rec.x and v.y == rec.y and v.art == rec.art then
				v.fixes = {fix}
			else
				a.fixes = a.fixes or {}
				a.fixes[#a.fixes+1] = fix
			end
		else
			a.fixes = nil
		end
		a.x, a.y, a.visit, a.opened = nil, nil, nil, nil
	end
	sc.k = sc.k + 1
	local P = f.paths[rec.map]
	if not P or P.n-P.start==PATH_PAGE then
		if P then f.walked[rec.map..":"..P.start]=P end
		local start = P and P.n or 0
		P = {start=start,n=start,x={},y={},sk={},k={},ok={},ev={}}
		f.paths[rec.map] = P
	end
	local i = P.n+1
	P.n = i
	f.pathRev[rec.map] = (f.pathRev[rec.map] or 0)+1
	P.x[i], P.y[i], P.sk[i], P.k[i] = rec.x, rec.y, sc.sk, sc.k
	P.ok[i] = usable and not sc.pending or false
	P.ev[i] = heldEvents or false -- the holidays on as it was walked (an index in f.holidays; false: unknown)
	sc.pending = false
	sc.lastMap, sc.lastI = rec.map, i
	if P.ok[i] and P.ev[i] then
		local key = rec.map..":"..square(math.floor(rec.x / PATH_BUCKET), math.floor(rec.y / PATH_BUCKET))
		local evs = f.squares[key] or {}
		f.squares[key] = evs
		local list = evs[P.ev[i]] or {}
		evs[P.ev[i]] = list
		list[#list + 1] = i
	end
	local key = rec.map..":"..sc.sk
	local ofSk = f.stretches[key] or {}
	f.stretches[key] = ofSk
	ofSk[#ofSk + 1] = i
	return true
end
byKind.vendor = function(f, rec, time, scope, reach)
	return sight(f, rec.npc, rec, 0, T.WINDOW, scope)
end
byKind.trainer = byKind.vendor
byKind.vignette = function(f, rec, time, scope, reach)
	return rec.src == "npc" and sight(f, rec.id, rec, 0, 0, scope) or false
end
function add(f, rec, time, scope, reach)
	local h = byKind[rec.kind]
	if h then return h(f, rec, time, scope, reach) or false end
	return false
end
-- the record kinds T.Add reads: its handlers' and where-seen's
T.KINDS = {}
do
	local has = {}
	for _, t in ipairs({ byKind, SEEN }) do
		for kind in pairs(t) do
			if not has[kind] then has[kind], T.KINDS[#T.KINDS + 1] = true, kind end
		end
	end
	table.sort(T.KINDS)
end

-- A list of bounds in yards on map m (yards(b) each: cons), the tightest, and the place where
-- every one holds (p: G.Region; nil when none does or none bounds how far), kept for each list
-- while it grows no longer: a life's bounds only grow, and its creature's questions are made
-- again at each of its records
local regions = setmetatable({}, { __mode = "k" })
local function conOrder(a, b)
	if a.hi ~= b.hi then return a.hi < b.hi end
	if a.lo ~= b.lo then return a.lo < b.lo end
	if a.x ~= b.x then return a.x < b.x end
	if a.y ~= b.y then return a.y < b.y end
	return (a.e or 0) < (b.e or 0)
end
local singles = setmetatable({}, { __mode = "k" }) -- a sighting's bound -> its list of one, kept as regions' key
local function solved(bounds, m, yards, pace, moving)
	local c = regions[bounds]
	if c and c.n == #bounds and c.m == m and c.moving == moving then return c end
	local cons, tight, p = {}, nil, nil
	for i, b in ipairs(bounds) do
		if pace and i % 256 == 0 then pace() end -- a life of thousands of bounds (a guard's)
		cons[i] = yards(b)
	end
	-- in one order whatever order the records came in (live ones fold before the journal's older
	-- ones: the same bounds, the same place): the tightest first
	table.sort(cons, conOrder)
	tight = cons[1]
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

-- The place of one list of bounds on map m (yards: its size): solved (above). A bound in yards: a
-- place in whole thousandths (rd: as Harvest wrote every one before schema 14) was rounded up to half
-- of one each way, which widens it by that much.
local function placeOf(bounds, m, pace, l)
	local rounded = math.sqrt(m.w * m.w + m.h * m.h) / 2000
	return solved(bounds, m, function(b)
		local e = b.rd and rounded or 0
		return { x = b.x / 1000 * m.w, y = b.y / 1000 * m.h, lo = math.max(0, b.lo - e), hi = b.hi + e, e = e, direct = b.direct }
	end, pace, l and l.moving)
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

-- Where creature id stands on map (m: its size in yards, { w, h }), from Harvest's records alone:
-- each life's place, where all its bounds hold (G.Region), and each sighting no life names its
-- own. A place holding a smaller one of the same creature says nothing that one does not, and is
-- left out. pace, when given, is called after each life, sighting and place weighed (the Compendium
-- yields there, so one creature's first solve spreads over frames: between a guard's last sighting and
-- its first shape it ran 18 ms unpaced in the game, 2026-12-04). What is left, { spots, areas, sure,
-- weak, moved, atOnce }:
--   spots    places no wider than T.SPOT ({ x, y, r } yards): where it stands; the spots of one ID
--            that overlap are one spot (the tightest of them), as many as the distinct spots it
--            stands on
--   areas    the wider places: where it may stand, each with its true shape (T.Shape)
--   movers   lives with sustained measured speed, for T.Tiers
--   conflict incompatible stationary bounds, without a motion inference
-- Direct first, then radius, place and a ring before the disc round the same middle (its
-- tightest bound's least distance), so two places alike but for that are in one order whatever order
-- their records came in
local function before(a, b)
	if a.direct ~= b.direct then return a.direct == true end
	if a.r ~= b.r then return a.r < b.r end
	if a.x ~= b.x then return a.x < b.x end
	if a.y ~= b.y then return a.y < b.y end
	local la, lb = a.cons and a.cons[1].lo or 0, b.cons and b.cons[1].lo or 0
	return la > lb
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
	local places, movers, conflict, measured = {}, {}, false, false
	local uncertain = {}
	local function placed(bounds, l)
		if l and l.speedAt then measured = true end
		if l and l.moving then movers[#movers + 1] = l; return end
		local s = placeOf(bounds, m, pace, l)
		if not s.tight or s.tight.hi == math.huge then return end
		local windows = {}
		for _, b in ipairs(bounds) do
			if b.direct then windows[#windows+1] = b end
		end
		if not s.p then
			conflict = true
			if #windows > 0 then s = placeOf(windows, m, pace) end
		end
		if not s.p or l and l.speedAt and #windows == 0 then
			for _, b in ipairs(s.cons) do
				if b.hi < math.huge then
					local shape = Grid.Shape({b}, b.x, b.y, b.hi, pace)
					if shape then uncertain[#uncertain+1] = shape end
				end
			end
			return
		end
		local p = s.p
		p.direct, p.life, p.support = #windows > 0 or nil, l and l.id, #s.cons
		p.source = p.direct and "direct_window" or "range"
		places[#places+1] = p
	end
	local mine, last = {}, nil
	for _, key in ipairs(f.livesOf[id] or {}) do
		local l = f.lives[key]
		if l.map == map then
			mine[#mine + 1] = l
			if l.last and (not last or l.last > last) then last = l.last end
			placed(l.bounds, l)
			if pace then pace() end
		end
	end
	local moved = #movers > 0
	-- Evidence without a life cannot distinguish a patrol from a sibling.
	-- A separate standing life must overlap a mover in time.
	if moved then
		local siblings = {}
		for _, l in ipairs(mine) do
			if not l.speedAt and l.first then
				if pace then pace() end
				for _, v in ipairs(movers) do
					if v.first and l.first <= v.last and v.first <= l.last then siblings[l.id] = l; break end
				end
			end
		end
		for i = #places, 1, -1 do
			local p = places[i]
			local sibling = siblings[p.life]
			if not sibling or not (p.direct or sibling.last > sibling.first) then table.remove(places, i) end
		end
	end
	local maps = f.sights[id]
	local sm = maps and maps[map]
	if sm and sm.last and (not last or sm.last > last) then last = sm.last end
	for _, b in ipairs(not moved and sm or NONE) do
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
	-- Cluster overlapping spots within a provenance class.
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
					if g.direct == b.direct and not joined[index[b]] and apart(g, b) <= g.r + b.r then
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
	-- every area with its shape made now, the solve's pace still at hand
	for _, a in ipairs(areas) do
		if pace then pace() end
		T.Shape(a, pace)
	end
	local ground = #uncertain>0 and Grid.Union(uncertain, pace)
	if ground then areas[#areas+1] = {shape=ground, source=conflict and "conflict" or "measured_motion"} end
	return { spots = spots, areas = areas, moved = moved, measured_motion = measured, conflict = conflict, movers = moved and movers or nil,
		atOnce = moved and atOnce(mine) or nil, last = last }
end

-- Freeze the append frontier before the first yield. Unchanged visits keep
-- their identity, including when another life changes on this map.
local function shallow(t)
	local a = {}
	for k,v in pairs(t or NONE) do a[k] = v end
	return a
end
function T.LiveEvidence(f,map,m,id,through,pace,prior)
	local out = {rev=T.EvidenceRev(f,id,map),lives={},tails={},through=through}
	local changes = {}
	if not (f and map and m and id) then return out end
	local sm = f.sights[id] and f.sights[id][map]
	out.last = sm and #sm.events or 0
	local sources = {}
	local r = f.rev[id..":"..map]
	local watch = r and readers[r]
	if r and not watch then
		watch = setmetatable({}, {__mode="k"})
		readers[r] = watch
	end
	local function capture(key)
		local l = f.lives[key]
		if not l or l.map~=map then return end
		local moving = l.moving and unpacked(l.movedSeq,through) or false
		if not moving and (#l.events==0 or not unpacked(l.events[#l.events].seq,through)) then return end
		out.tails[key] = {id=l.id,last=#l.events,moving=moving}
		sources[#sources+1] = key
	end
	if prior and watch and watch[prior] then
		out.tails = shallow(prior.tails)
		for key in pairs(watch[prior]) do capture(key) end
	else
		for _,key in ipairs(f.livesOf[id] or NONE) do capture(key) end
	end
	if watch then watch[out] = {} end
	local mw,mh = m.w/1000,m.h/1000
	local rounded = math.sqrt(m.w*m.w+m.h*m.h)/2000
	local function con(b)
		local e = b.rd and rounded or 0
		return {x=b.x*mw,y=b.y*mh,lo=math.max(0,b.lo-e),hi=b.hi+e,e=e}
	end
	-- A visit can gain bounds until a run closes. Only its open tail is
	-- copied. A motion transition changes how every visit contributes.
	for _,key in ipairs(sources) do
		local l,state = f.lives[key],out.tails[key]
		local old = prior and prior.tails[key]
		if state~=old then
			local visits = shallow(old and old.groups)
			local all = shallow(old and old.all)
			local v = visits[#visits]
			local first = #visits+1
			for i=(old and old.last or 0)+1,state.last do
				local b = l.events[i]
				if unpacked(b.seq,through) then
					if not v or v.id~=b.visit then
						v = {id=b.visit,cons={}}
						visits[#visits+1] = v
					elseif first>#visits then
						v = {id=v.id,cons=shallow(v.cons),finite=v.finite}
						visits[#visits],first = v,#visits
					end
					local c = con(b)
					v.cons[#v.cons+1],all[#all+1] = c,c
					if c.hi<math.huge then v.finite = true end
				end
				if pace then pace() end
			end
			if prior then changes[#changes+1] = {old=old,new=state} end
			state.groups,state.all,state.visits = visits,all,{}
			for i,visit in ipairs(visits) do
				if visit.finite then
					if i>=first and not state.moving then
						table.sort(visit.cons,conOrder)
						visit.p = Grid.Region(visit.cons,pace)
						if visit.p then visit.spot = visit.p.r <= T.SPOT+visit.cons[1].e end
					end
					table.insert(state.visits,visit)
				end
			end
			state.conflict = not state.moving and #state.visits>0 and not Grid.Region(all,pace)
		end
		if pace then pace() end
	end
	for _,state in pairs(out.tails) do
		if #state.visits>0 or state.moving then table.insert(out.lives,state) end
	end
	out.singles = shallow(prior and prior.singles)
	local i,after = out.last,prior and prior.last or 0
	while i>after do
		local b = sm.events[i]
		local first = math.max(b.run or i,after+1)
		local count = i-first+1
		i = first-1
		if unpacked(b.seq,through) and b.hi<math.huge and b.lo<=b.hi then
			local key = ("%.3f:%.3f:%.17g:%.17g:%s:%s"):format(b.x,b.y,b.lo,b.hi,tostring(b.rd),tostring(b.direct))
			local old = out.singles[key]
			if old then
				out.singles[key] = {moving=false,count=old.count+count,visits=old.visits}
			else
				local c = con(b)
				local v = {cons={c},p={x=c.x,y=c.y,r=c.hi,e=c.e},spot=c.hi<=T.SPOT+c.e}
				out.singles[key] = {moving=false,count=count,visits={v}}
				if prior then changes[#changes+1] = {new=out.singles[key]} end
			end
		end
		if pace then pace() end
	end
	for _,life in pairs(out.singles) do table.insert(out.lives,life) end
	return out,changes
end

-- Where a creature that moves may be (the second consultant's model, scratchpad agy/report.md,
-- 2026-12-05, approved by the player then): for each of its lives that moved (T.Places' movers), each
-- record's sighting placed where every other record of the same stretch allows it, given how far it
-- can walk between them (a square kept when its worst bound, less that walk, misses by no more than the
-- best square's, and half a square's diagonal); between two sightings in a row, the corridor of squares
-- it can pass through in the time between them. Each square of a sighting or corridor is ranked by how
-- often a moving life of it was there when the square was looked at, (there + 1) / (looks + T.EMPTY)
-- (T.Occupancy's counts, its moving lives' for "there"), against the best square of the same sighting
-- or corridor: Sure at a third of that best or more (the player's approval, 2026-12-05), in a sighting,
-- or in a corridor with G.REACH yards of slack or less; Weakly at a tenth or more (approved 2026-12-05;
-- a square never looked at rates 1 / T.EMPTY, a tenth of the most any can, so the Weakly cut never
-- drops ground not looked at). Its speed: the fastest its edges read (schema 21), else T.WALK, 2.5 yd/s,
-- a walk (approved 2026-12-05). A sighting or corridor of more squares than one plate's circle (pi *
-- ((G.SETTING + T.PLATE) / G.SHAPE)^2, 508) places nothing, nor a corridor with more slack than a
-- plate's reach: a creature unseen that long may be anywhere. Measured against the simulator's truth
-- (24 fresh worlds) and the real journal: the orphan's Sure + Weakly 99.9% of its true seconds at
-- 5.5 times its true ground (the union it replaces: 100% at 10.9 times; on the journal 618 squares
-- for its 3,850), Bounty Hunter Kolark's held-out shadow walk 96.6% where it had been looked at.
-- { sure, weak } (Grid shapes; weak holds sure), nil with neither. pace as T.Places', and given: its
-- ground is asked of the walking maps, which answer "ask again" while a tile is read (or held by a
-- fight), and only a pace that yields lets the read go on (asked in a loop of one frame, the frame
-- never ended).
T.WALK = 2.5
T.SURE, T.WEAK = 1 / 3, 1 / 10
T.EMPTY = 10 -- the looks a square needs to say "never" (BookTab's UI.OCC_EMPTY), its rate's prior
local function scratch()
	return { ax = {}, ay = {}, lo = {}, hi = {}, t = {}, ms = {}, keys = {}, devs = {}, rel = {}, walk = {},
	cells = {}, kx0 = {}, kx1 = {}, ky0 = {}, ky1 = {}, kcx = {}, kcy = {}, kr = {}, ke = {},
	rates = {}, seen = {}, part = {} }
end
local function empty(t) for k in pairs(t) do t[k] = nil end end
-- What T.Tiers keeps of the creature it last made (one memo per fold), so the
-- next solve of the same creature (its records grew: a new sighting, a kill while farming) works out only
-- what changed: { id, map, runs = { [life] = { [stretch] = run } }, floor = { [square] = ground } }. A run
-- is one stretch of one life's sightings worked out: { n (its sightings), v (its life's speed), cells (the
-- squares of each sighting and corridor in turn, its sightings' first), ends (where each ends in cells),
-- sure (whether each may be Sure), sights (how many are sightings) }, which only its own sightings and speed decide; the ranking against the occupancy (which
-- grows with every look) is made again each time. One creature's alone (every creature's kept was what a
-- session's browsing piled up, T.Occupancy's lesson).
local function memoOf(f, map, id)
	local memo = derived(f).tiers
	if not (memo and memo.id == id and memo.map == map) then
		memo = { id = id, map = map, runs = setmetatable({}, { __mode = "k" }), floor = {} }
		derived(f).tiers = memo
	end
	return memo
end
-- told(done, total) as the work goes, total T.TiersParts' (the Compendium's bar)
-- The parts of T.Tiers' work for movers on map, known before it begins, so its share only grows: its
-- sightings, each twice (worked out, a stretch the memo holds at once; then its squares ranked and their
-- ground asked), the map's path points the occupancy has not counted yet, and its four last steps (each
-- tier's fragments dropped, each made a shape)
T.TIERS_LAST = 4
function T.TiersParts(f, map, movers)
	local P, L = f.paths[map], derived(f).looks[map]
	local total = T.TIERS_LAST + (P and P.n - (L and L.n or 0) or 0)
	for _, l in ipairs(movers or NONE) do total = total + 2 * #l.events end
	return total
end
function T.Tiers(f, map, m, id, movers, pace, told)
	assert(pace, "T.Tiers asks the walking maps: it needs a pace")
	if not (movers and #movers > 0) then return nil end
	local G = HarvestChecklist.Grid
	local S = G.SHAPE
	local h = S / math.sqrt(2)
	local plate = G.SETTING + T.PLATE
	local circle = math.floor(math.pi * (plate / S) ^ 2)
	local nx, ny = math.ceil(m.w / S), math.ceil(m.h / S)
	local memo = memoOf(f, map, id)
	local done, total = 0, T.TiersParts(f, map, movers)
	local function tell(n)
		done = done + n
		if told then told(done, total) end
	end
	tell(0)
	local W = scratch()
	local ax, ay, lo, hi, tt, ms = W.ax, W.ay, W.lo, W.hi, W.t, W.ms
	local keys, devs, rel, walk, cells = W.keys, W.devs, W.rel, W.walk, W.cells
	local kx0, kx1, ky0, ky1, kcx, kcy, kr, ke = W.kx0, W.kx1, W.ky0, W.ky1, W.kcx, W.kcy, W.kr, W.ke
	local function between(a, b)
		local p, q = ms[a], ms[b]
		if p and q then return math.abs(p - q) / 1000 end
		return math.abs(tt[a] - tt[b]) + 1 -- whole seconds: one more for the stamps' rounding
	end
	-- the least yards from x, y into kept sighting k (by its box and its circle)
	local function into(x, y, k)
		local dx = math.max(0, kx0[k] - x, x - kx1[k])
		local dy = math.max(0, ky0[k] - y, y - ky1[k])
		return math.max(math.sqrt(dx * dx + dy * dy), math.max(0, math.sqrt((x - kcx[k]) ^ 2 + (y - kcy[k]) ^ 2) - kr[k]))
	end
	local mw, mh, eps = m.w / 1000, m.h / 1000, math.sqrt(m.w * m.w + m.h * m.h) / 2000
	-- the squares cells[1..nc] as the run's next sighting or corridor
	local function put(run, nc, sure)
		local into = run.cells
		local at = #into
		for q = 1, nc do into[at + q] = cells[q] end
		run.ends[#run.ends + 1] = at + nc
		run.sure[#run.sure + 1] = sure
	end
	-- one stretch's sightings (ax..ms[1..n]) worked out into run: each placed, then the corridors between
	-- them in a row
	local function section(n, v, run)
		local nk = 0
		for k = 1, n do
			if hi[k] < math.huge then
				local rad = hi[k] + h
				local x0, x1, y0, y1 = 0, m.w, 0, m.h
				for j = 1, n do
					if hi[j] < math.huge then
						local r = hi[j] + v * between(k, j) + h
						x0, x1 = math.max(x0, ax[j] - r), math.min(x1, ax[j] + r)
						y0, y1 = math.max(y0, ay[j] - r), math.min(y1, ay[j] + r)
					end
					if pace and j % 256 == 0 then pace() end
				end
				if x1 < x0 or y1 < y0 then
					x0, x1 = math.max(0, ax[k] - rad), math.min(m.w, ax[k] + rad)
					y0, y1 = math.max(0, ay[k] - rad), math.min(m.h, ay[k] + rad)
				end
				local i0, i1 = math.max(0, math.floor(x0 / S)), math.min(nx - 1, math.ceil(x1 / S) - 1)
				local j0, j1 = math.max(0, math.floor(y0 / S)), math.min(ny - 1, math.ceil(y1 / S) - 1)
				if i1 >= i0 and j1 >= j0 then
					-- the other records that can bind a square of this box at all, nearest in time first
					-- (they bind most, so a square out of the running is found after the fewest)
					local nr = 0
					local limit = math.sqrt(2) * rad
					for d = 1, n - 1 do
						for side = -1, 1, 2 do
							local j = k + side * d
							if j >= 1 and j <= n then
								local w = v * between(k, j)
								local sep = math.sqrt((ax[j] - ax[k]) ^ 2 + (ay[j] - ay[k]) ^ 2)
								if sep + limit - hi[j] > w or lo[j] - math.max(0, sep - limit) > w then
									nr = nr + 1
									rel[nr], walk[nr] = j, w
								end
							end
						end
						if pace and d % 128 == 0 then pace() end
					end
					local outer, inner = math.max(0, hi[k] - h), lo[k] + h
					local least = outer > inner and math.pi * (outer * outer - inner * inner) / (S * S) or 0
					local whole = ax[k] - outer >= 0 and ax[k] + outer <= m.w and ay[k] - outer >= 0 and ay[k] + outer <= m.h
					-- a ring wider than a plate's circle with nothing to narrow it: none of its squares
					if not (nr == 0 and whole and least > circle) then
						-- paced by the records weighed (a row of a wide box against hundreds of records
						-- ran 14 ms unpaced). A square is kept when its worst miss is within the best
						-- square's (or none) and half a square's diagonal: one whose miss so far is past
						-- the best so far's by more is out whatever the rest say, and is left there
						local nkeys, best, weighed = 0, math.huge, 0
						for j = j0, j1 do
							local py = (j + 0.5) * S
							for i = i0, i1 do
								local px = (i + 0.5) * S
								local own = math.sqrt((px - ax[k]) ^ 2 + (py - ay[k]) ^ 2)
								local dv = math.max(own - hi[k], lo[k] - own)
								local out = math.max(0, best) + h
								local r = 1
								while r <= nr and dv <= out do
									local o = rel[r]
									local d = math.sqrt((px - ax[o]) ^ 2 + (py - ay[o]) ^ 2)
									local miss = math.max(d - hi[o], lo[o] - d) - walk[r]
									if miss > dv then dv = miss end
									r = r + 1
								end
								weighed = weighed + r
								if pace and weighed >= 256 then
									weighed = 0
									pace()
								end
								if dv <= out then
									nkeys = nkeys + 1
									keys[nkeys], devs[nkeys] = j * nx + i, dv
									if dv < best then best = dv end
								end
							end
						end
						local tol = math.max(0, best) + h
						local nc = 0
						for q = 1, nkeys do
							if devs[q] <= tol then
								nc = nc + 1
								cells[nc] = keys[q]
							end
						end
						if nc > 0 and nc <= circle then
							put(run, nc, true)
							run.sights = run.sights + 1
							-- summed up for the corridors: its box and the circle round the box's middle
							local bx0, bx1, by0, by1 = math.huge, -math.huge, math.huge, -math.huge
							for q = 1, nc do
								local x, y = (cells[q] % nx + 0.5) * S, (math.floor(cells[q] / nx) + 0.5) * S
								bx0, bx1, by0, by1 = math.min(bx0, x), math.max(bx1, x), math.min(by0, y), math.max(by1, y)
							end
							local cx, cy, r2 = (bx0 + bx1) / 2, (by0 + by1) / 2, 0
							for q = 1, nc do
								local dx, dy = (cells[q] % nx + 0.5) * S - cx, (math.floor(cells[q] / nx) + 0.5) * S - cy
								r2 = math.max(r2, dx * dx + dy * dy)
							end
							nk = nk + 1
							kx0[nk], kx1[nk], ky0[nk], ky1[nk], kcx[nk], kcy[nk], kr[nk], ke[nk] = bx0, bx1, by0, by1, cx, cy, math.sqrt(r2), k
						end
					end
				end
			end
			tell(1)
			if pace then pace() end
		end
		-- the corridors between sightings in a row
		for q = 1, nk - 1 do
			if pace then pace() end
			local A, B = q, q + 1
			local dt = between(ke[A], ke[B])
			local reach = v * dt
			local gx = math.max(0, kx0[A] - kx1[B], kx0[B] - kx1[A])
			local gy = math.max(0, ky0[A] - ky1[B], ky0[B] - ky1[A])
			local gap = math.max(math.sqrt(gx * gx + gy * gy), math.max(0, math.sqrt((kcx[B] - kcx[A]) ^ 2 + (kcy[B] - kcy[A]) ^ 2) - kr[A] - kr[B]))
			local most = reach - gap
			if dt > 0 and most >= -2 * h and most <= plate + 0.3 then
				local pad = math.max(0, most) / 2 + S
				local i0 = math.max(0, math.floor((math.max(0, math.min(kx0[A], kx0[B]) - pad)) / S))
				local i1 = math.min(nx - 1, math.ceil(math.min(m.w, math.max(kx1[A], kx1[B]) + pad) / S) - 1)
				local j0 = math.max(0, math.floor((math.max(0, math.min(ky0[A], ky0[B]) - pad)) / S))
				local j1 = math.min(ny - 1, math.ceil(math.min(m.h, math.max(ky1[A], ky1[B]) + pad) / S) - 1)
				local nc, least = 0, math.huge
				for j = j0, j1 do
					local py = (j + 0.5) * S
					for i = i0, i1 do
						local px = (i + 0.5) * S
						local sd = into(px, py, A) + into(px, py, B)
						if sd < least then least = sd end
						if sd <= reach + 2 * h then
							nc = nc + 1
							cells[nc] = j * nx + i
						end
					end
					if pace then pace() end
				end
				local slack = math.max(0, reach - least)
				if nc > 0 and nc <= circle and slack <= plate + 0.3 then put(run, nc, slack <= G.REACH) end
			end
		end
	end
	-- each life's stretches, in the order first seen (a life's stretches follow one another), worked out
	-- or taken from the memo while their sightings and its speed are as they were
	local runs = {}
	for _, l in ipairs(movers) do
		local list = l.events
		local v = 0
		for i, e in ipairs(list) do
			if i%64==0 then pace() end
			if (e.speed or 0) > v then v = e.speed end
		end
		if v <= 0 then v = T.WALK end
		local order, count = {}, {}
		for i, e in ipairs(list) do
			if i%64==0 then pace() end
			local sk = e.sk or ""
			if not count[sk] then order[#order + 1] = sk end
			count[sk] = (count[sk] or 0) + 1
		end
		local kept = memo.runs[l] or {}
		memo.runs[l] = kept
		for _, sk in ipairs(order) do
			if not (l.disturbed and l.disturbed[sk]) then
				local run = kept[sk]
				if run and run.n == count[sk] and run.v == v then
					tell(run.n)
				else
					run = { n = count[sk], v = v, cells = {}, ends = {}, sure = {}, sights = 0 }
					local n = 0
					for i, e in ipairs(list) do
						if i%64==0 then pace() end
						if (e.sk or "") == sk then
							local d = e.rd and eps or 0
							n = n + 1
							ax[n], ay[n], lo[n], hi[n], tt[n], ms[n] = e.x * mw, e.y * mh, math.max(0, e.lo - d), e.hi + d, e.t or 0, e.ms or false
						end
					end
					section(n, v, run)
					kept[sk] = run
				end
				runs[#runs + 1] = run
			else
				kept[sk] = nil
				tell(2 * count[sk])
			end
		end
	end
	-- Each square of a sighting or corridor ranked by how often a moving life of it was there when the
	-- square was looked at (T.Occupancy's counts, its moving lives' for "there"), against the best of the
	-- same sighting or corridor: Sure at T.SURE of that best or more, Weakly at T.WEAK (which holds Sure);
	-- The floor reader may load a walking tile. Check the frame budget
	-- after each query and cache only definitive answers.
	if pace then pace() end
	local all = T.Occupancy(f, map, m, id, pace, nil, tell)
	if pace then pace() end
	local only = {}
	for _, l in ipairs(movers) do only[l] = true end
	local moving = T.Occupancy(f, map, m, id, pace, only)
	if pace then pace() end
	local rates = W.rates
	empty(rates)
	local function rate(q)
		local r = rates[q]
		if not r then
			local i, j = q % nx, math.floor(q / nx)
			local n = all and T.OccAt(all, i, j) or 0
			local _, t = 0, 0
			if moving then _, t = T.OccAt(moving, i, j) end
			r = (t + 1) / (math.max(0, n) + T.EMPTY)
			rates[q] = r
		end
		return r
	end
	local floor = memo.floor
	local function ground(q)
		if not floorOf or floor[q] ~= nil then return end
		local x, y = (q % nx + 0.5) * S, (math.floor(q / nx) + 0.5) * S
		floor[q] = floorOf(map, x, y)
		if pace then pace() end
	end
	local sure, weak = {}, {}
	for _, run in ipairs(runs) do
		local from, list = 1, run.cells
		for g, to in ipairs(run.ends) do
			local best = 0
			for q = from, to do
				local r = rate(list[q])
				if r > best then best = r end
			end
			local cutSure, cutWeak = T.SURE * best - 1e-12, T.WEAK * best - 1e-12
			local maySure = run.sure[g]
			for q = from, to do
				local c = list[q]
				local r = rate(c)
				if r >= cutWeak and not weak[c] then
					weak[c] = true
					ground(c)
				end
				if maySure and r >= cutSure then sure[c] = true end
			end
			from = to + 1
			if g <= run.sights then tell(1) end
			if pace then pace() end
		end
		tell(run.n - run.sights)
	end
	-- Exclude known walls and fragments smaller than the narrowest band a reading
	-- gives: an interaction ring changes over T.NEAR[2]'s 4.2 yd (11.6 less 7.4, measured), so a
	-- disc of that radius, pi * 4.2^2 / 16, 3.5 squares, is the least a reading can tell apart; a
	-- fragment of 3 squares or fewer is the squares' rounding, never a place (the critic, 2026-12-05:
	-- "tiny detached fragments"). A Weakly fragment dropped takes the Sure inside it
	local least = math.floor(math.pi * (T.NEAR[2][2] - T.NEAR[2][1]) ^ 2 / (S * S))
	local function clean(set, within)
		for q in pairs(set) do
			if floor[q] == false then set[q] = nil end
		end
		local seen, part = W.seen, W.part
		empty(seen)
		local function reach(n, np)
			if set[n] and not seen[n] then
				seen[n] = true
				np = np + 1
				part[np] = n
			end
			return np
		end
		-- (paced every 64 squares reached: a pace each was most of the work's frames, 2026-12-10)
		local steps = 0
		for q in pairs(set) do
			if not seen[q] and (not within or within[q]) then
				local np, k = 1, 1
				part[1] = q
				seen[q] = true
				while k <= np do
					local c = part[k]
					k = k + 1
					steps = steps + 1
					if pace and steps % 64 == 0 then pace() end
					local i, j = c % nx, math.floor(c / nx)
					if i > 0 then np = reach(c - 1, np) end
					if i < nx - 1 then np = reach(c + 1, np) end
					if j > 0 then np = reach(c - nx, np) end
					if j < ny - 1 then np = reach(c + nx, np) end
				end
				if np <= least then
					for c = 1, np do set[part[c]] = nil end
				end
			end
		end
	end
	clean(weak)
	tell(1)
	for q in pairs(sure) do
		if not weak[q] then sure[q] = nil end
	end
	clean(sure)
	tell(1)
	if pace then pace() end
	local s = G.Cells(sure, nx, pace)
	tell(1)
	local w = G.Cells(weak, nx, pace)
	tell(1)
	if not w then
		-- With no walkable corridor, the finite sightings still delimit search ground.
		local shapes = {}
		for _,l in ipairs(movers) do
			for _,b in ipairs(placeOf(l.bounds,m,pace,l).cons) do
				if b.hi < math.huge then shapes[#shapes+1] = G.Shape({b},b.x,b.y,b.hi,pace) end
			end
		end
		w = G.Union(shapes,pace)
	end
	if w then return { sure = s, weak = w } end
end


-- Occupancy (the player, 2026-12-04: "if I've walked in places x y z and almost never see an orphan
-- in place a from distance b, surely you can narrow it down"): for each square of the map (Grid.lua's
-- G.SHAPE yards), how many times it was looked at and how many of those an id was there. A look is a
-- path point Harvest trusts (the header's settings the plates were measured under, on foot, away from a
-- burst) within Grid.REACH of the square: had one of it stood there, its plate would most often have
-- shown (measured: not always, 13% to 53% of the time none did; Places' header), so the counts are what
-- the heat map and the guide show, never a cut of where it may stand. It was there at a look when a plate of one of its lives showed then and that life's
-- sampled interaction distances, spell ranges and plate reach put the square's middle in its ring.
-- Older journals carry calm edge state forward until disturbed (l.from) or the plate leaves. A
-- holiday's creature only counts the looks made while its holiday was on. Counts, never a probability
-- without its sample: { step, looks (the map's looks, derived(f).looks[map].cells, shared by every creature),
-- outs (the looks of the stretches it was seen disturbed on, each the map's layer of that stretch,
-- derived(f).looks[map].of[stretch], shared too), less (with a holiday: every look it does not count), there },
-- each { [j] = { [i] = n } }, read through T.OccAt and T.OccEach; nil when nothing was looked at. pace as T.Places';
-- counted(n), when given, as each n of the map's path points not counted before is (T.Tiers' parts). Kept (derived(f).occ) until its edges
-- or the path grow: the looks of the map's path are counted once for every creature (derived(f).looks), each new
-- point added; a creature keeps only its own counts (each kept a copy of every square looked at, 1 to
-- 2.4 MB a creature, and a session's browsing kept them all: 103 MB in the replay, 2026-12-05). A kept
-- answer reads the map's looks as they stand, a point or two ahead of its own counts until made again.
local OCC_PACE = 8 -- path points between paces (each lays up to ~130 squares: 64 made a 15 ms slice once every creature's map made its occupancy, 2026-12-05)
-- fn(i, j, d2, a, b) for each square within R of px, py: what fn lays into handed as a and b, so
-- one function serves every point (a closure a path point was most of what an occupancy made the
-- collector take, its frames paying for it, 2026-12-05)
local function squaresOf(px, py, R, S, fn, a, b)
	local r2 = R * R
	for j = math.floor((py - R) / S), math.floor((py + R) / S) do
		local dy = (j + 0.5) * S - py
		for i = math.floor((px - R) / S), math.floor((px + R) / S) do
			local dx = (i + 0.5) * S - px
			local d2 = dx * dx + dy * dy
			if d2 <= r2 then fn(i, j, d2, a, b) end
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
-- a square counted into cells, and into lay too when there is one
local function count(i, j, _, cells, lay)
	bump(cells, i, j, 1)
	if lay then bump(lay, i, j, 1) end
end
-- a square counted into there when its middle (d2 its square of yards away) is in one of ring's bands
local function inRing(i, j, d2, ring, there)
	for q = 1, #ring, 2 do
		local lo, hi = ring[q], ring[q + 1]
		if d2 >= lo * lo and d2 <= hi * hi then
			bump(there, i, j, 1)
			return
		end
	end
end
-- an occupancy answer's counts at square i, j: its looks (0 never looked at) and its times there
function T.OccAt(a, i, j)
	local row = a.looks[j]
	local n = row and row[i]
	if not n then return 0, 0 end
	local minus = a.less and a.less[j]
	n = n - (minus and minus[i] or 0)
	for _, lay in ipairs(a.outs or NONE) do
		local r = lay[j]
		n = n - (r and r[i] or 0)
	end
	local at = a.there[j]
	return n, n > 0 and at and at[i] or 0
end
-- fn(i, j, looks, there) for every square of the answer looked at; pace (T.Places') after each row
function T.OccEach(a, fn, pace)
	for j, row in pairs(a.looks) do
		for i in pairs(row) do
			local n, t = T.OccAt(a, i, j)
			if n > 0 then fn(i, j, n, t) end
		end
		if pace then pace() end
	end
end
-- The Crown (the arrow's ring inside a creature's area; the player picked it, 2026-12-05,
-- player/research/own-navigation-plan-2026-12-05.md section 8): what the heat says of each of twelve
-- ways from the player, so the needle's ring shows the warm ways at a glance and the needle points at
-- the warmest. Seen from the middle of the square the player stands on (pi, pj: so a result holds for
-- the whole square), over every other square of shape s (an area's) that keep(x, y) allows (the
-- Compendium's: ground one can walk), a square's warmth is the share it was there of its looks as sure
-- as its sample, there / (looks + empty) (the map's heat: there / looks weighed by looks / (looks +
-- empty)); a square looked at fewer than empty times is unknown, never cold. Way k (1 to 12) holds the
-- squares whose bearing (clockwise from north, the map's up) is within 15 degrees of (k - 1) * 30.
-- visited[key] (a square's "i j") marks squares gone to and found empty (notched); skip[key] squares the
-- creature was seen at (never notched, never aimed at again); fresh[key] unknown squares the player has
-- just looked at (within G.REACH of where they stood this time: the counts not in yet), never the
-- unknown ground aimed at.
-- The square aimed at changes only on evidence (the player: the needle must not flicker): current (the
-- key aimed at) stays while it is still a candidate unless the warmest's share is surely greater, its
-- Wilson lower bound (95%, as tools/harvest.py's) above current's upper bound; equals never swap.
--   -> ways { [k] = { w = 0..1 (the way's warmest not gone to, over the warmest of all ways; 0 when
--      none is warm), unknown = true (only unknown ground that way), notched = true (a square gone to
--      that way as warm as any not) } | nil (no ground of s that way) }, best { k (its "i j"), x, y, w,
--      there, looks, d2 (yards squared from the player's square) } (nil with none warm), under (the
--      player's square: { looks, there, visited }, nil off s), unlooked { k, x, y, d2 } (the nearest
--      unknown square not just looked at, nil with none), known (whether any square of s but the
--      player's was looked at empty times or more: the Crown says something)
local Z = 1.959964
local function wilson(there, looks)
	local p, z2 = there / looks, Z * Z / looks
	local mid = (p + z2 / 2) / (1 + z2)
	local half = Z * math.sqrt(p * (1 - p) / looks + z2 / (4 * looks)) / (1 + z2)
	return mid - half, mid + half
end
-- T.CrownJob(...) the same as work done in slices: job.Step(more) works while more() says time is left and
-- returns true once done, then job.ways, .best, .under, .unlooked, .known hold the answer (an area of 3,600
-- squares is about 7 ms of Lua: never one frame's). T.Crown(...) runs one to its end.
function T.CrownJob(s, a, pi, pj, keep, visited, skip, fresh, current, empty)
	local S = s.step
	local px, py = (pi + 0.5) * S, (pj + 0.5) * S
	local raw, notch, unknown, best, cur, unlooked, under, known = {}, {}, {}, nil, nil, nil, nil, false
	local gone = next(visited) ~= nil or next(skip) ~= nil or next(fresh) ~= nil or current ~= nil
	local order = {}
	for j in pairs(s.rows) do order[#order + 1] = j end
	local job, n = {}, 0
	local function row(j)
		local r = s.rows[j]
		for q = 1, #r, 2 do
			for i = r[q], r[q + 1] do
				local x, y = (i + 0.5) * S, (j + 0.5) * S
				if keep(x, y) then
					local looks, there = 0, 0
					if a then looks, there = T.OccAt(a, i, j) end
					local key = gone and (i .. " " .. j) or nil
					if i == pi and j == pj then
						under = { looks = looks, there = there, visited = key and visited[key] or false }
					else
						local k = math.floor(((math.atan2(x - px, py - y) / (2 * math.pi) * 12) + 0.5) % 12) + 1
						local d2 = (x - px) ^ 2 + (y - py) ^ 2
						if looks < empty then
							unknown[k] = true
							if not (key and (visited[key] or fresh[key])) and (not unlooked or d2 < unlooked.d2) then
								unlooked = { k = key or (i .. " " .. j), x = x, y = y, d2 = d2 }
							end
						else
							known = true
							local w = there / (looks + empty)
							if key and visited[key] then
								if w > (notch[k] or -1) then notch[k] = w end
							else
								if w > (raw[k] or -1) then raw[k] = w end
								if w > 0 and not (key and skip[key]) then
									local c = { k = key or (i .. " " .. j), x = x, y = y, w = w, there = there, looks = looks, d2 = d2 }
									if not best or w > best.w or (w == best.w and d2 < best.d2) then best = c end
									if current and c.k == current then cur = c end
								end
							end
						end
					end
				end
			end
		end
	end
	function job.Step(more)
		while n < #order do
			n = n + 1
			row(order[n])
			if not more() then return n >= #order and job.Finish() or false end
		end
		return job.Finish()
	end
	function job.Finish()
		if job.ways then return true end
		if cur and best ~= cur then
			local lo = wilson(best.there, best.looks)
			local _, hi = wilson(cur.there, cur.looks)
			if lo <= hi then best = cur end
		end
		local peak = 0
		for _, w in pairs(raw) do if w > peak then peak = w end end
		local ways = {}
		for k = 1, 12 do
			if raw[k] then
				ways[k] = { w = peak > 0 and raw[k] / peak or 0, notched = notch[k] ~= nil and notch[k] >= raw[k] or nil }
			elseif notch[k] then
				ways[k] = { w = 0, notched = true }
			elseif unknown[k] then
				ways[k] = { unknown = true }
			end
		end
		job.ways, job.best, job.under, job.unlooked, job.known = ways, best, under, unlooked, known
		return true
	end
	return job
end
function T.Crown(...)
	local job = T.CrownJob(...)
	job.Step(function() return true end)
	return job.ways, job.best, job.under, job.unlooked, job.known
end
-- T.Occupancy's answer kept for id on map and whether it still holds (true: nothing grew since)
function T.OccupancyKept(f, map, id)
	local c = derived(f).occ[id .. ":" .. map]
	local P = f.paths[map]
	if not c then return nil, false end
	return c.answer, c.touched == (f.touched[id] or 0) and c.n == (P and P.n or 0) and c.during == T.When(f, "npc:" .. id)
end
function T.Occupancy(f, map, m, id, pace, only, counted)
	local P = f.paths[map]
	if not P then return nil end
	local G = HarvestChecklist.Grid
	local S, R = G.SHAPE, G.REACH
	local N, touched = P.n, f.touched[id] or 0
	-- the map's looks, every creature's, each point counted once
	local L = derived(f).looks[map]
	if not L then
		L = { n = 0, cells = {}, of = {} }
		derived(f).looks[map] = L
	end
	local told = L.n
	while L.n < N do
		L.n = L.n + 1
		local i = L.n
		local P = page(f,map,i)
		if P.ok[i] then
			squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, count, L.cells, L.of[P.sk[i]])
		end
		if i % OCC_PACE == 0 then
			if counted then counted(i - told) end
			told = i
			if pace then pace() end
		end
	end
	if counted and L.n > told then counted(L.n - told) end
	if pace then pace() end
	local key = id .. ":" .. map .. (only and ":moving" or "")
	local during = T.When(f, "npc:" .. id)
	local c = derived(f).occ[key]
	if c and c.touched == (f.touched[id] or 0) and c.n == N and c.during == during then return c.answer end
	-- this creature's: the stretches it was seen disturbed on, and its holiday
	local lives, out = {}, {}
	for _, key in ipairs(f.livesOf[id] or {}) do
		local l = f.lives[key]
		if l.map == map and (not only or only[l]) then lives[#lives + 1] = l end
		if pace then pace() end
	end
	local function counts(P,i) return P.ok[i] and not out[P.sk[i]] and (not during or T.During(during, f.holidays[P.ev[i]])) end
	-- the looks it does not count, taken off the map's: the stretches it was seen disturbed on, each a
	-- layer of the map's made once for every creature (a copy each, 220 KB a creature in a city, 11 MB
	-- in the replay, 2026-12-05); with a holiday, every look outside it besides, its own
	local less, outs = {}, nil
	if next(out) and not during then
		outs = {}
		for sk in pairs(out) do
			local lay = L.of[sk]
			if not lay then
				lay = {}
				for q, i in ipairs(f.stretches[map..":"..sk] or NONE) do
					local P = page(f,map,i)
					if i <= L.n and P.ok[i] then
						squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, count, lay)
					end
					if pace and q % OCC_PACE == 0 then pace() end
				end
				L.of[sk] = lay
				if pace then pace() end
			end
			outs[#outs + 1] = lay
		end
	elseif during then
		for i = 1, N do
			local P = page(f,map,i)
			if P.ok[i] and not counts(P,i) then
				squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, count, less)
			end
			if pace and i % OCC_PACE == 0 then pace() end -- each lays its squares as a look does (16 times as many between paces made a heat slice of 10 ms in Alterac Valley, 2026-12-05)
		end
	end
	-- where it was at each look its plates showed: each point's rings, every life's
	local rings, order = {}, {}
	for _, l in ipairs(lives) do
		for sk, list in pairs(l.runs or {}) do
			local pts = f.stretches[map..":"..sk]
			if pts and not out[sk] then
				for _, run in ipairs(list) do
					local st = run
					if #st > 0 then
						-- the first of the stretch's points after the run's start (k grows along pts)
						local lo, hi = 1, #pts
						while lo <= hi do
							local mid = math.floor((lo + hi) / 2)
							if page(f,map,pts[mid]).k[pts[mid]] <= run.from then lo = mid + 1 else hi = mid - 1 end
						end
						local s = 1
						for q = lo, #pts do
							if pace and q % 256 == 0 then pace() end
							local i = pts[q]
							local P = page(f,map,i)
							local k = P.k[i]
							if run.to and k > run.to then break end
							if l.from and l.from[sk] and k >= l.from[sk] then break end
							while s + 3 <= #st and st[s + 3] < k do s = s + 3 end
							if st[s] < k and counts(P,i) then
								local r = rings[i]
								if not r then
									r = {}
									rings[i] = r
									order[#order + 1] = i
								end
								r[#r + 1], r[#r + 2] = st[s + 1], st[s + 2]
							end
						end
						if pace then pace() end
					end
				end
			end
		end
	end
	local there = {}
	for n, i in ipairs(order) do
		local P = page(f,map,i)
		squaresOf(P.x[i] / 1000 * m.w, P.y[i] / 1000 * m.h, R, S, inRing, rings[i], there)
		if pace and n % OCC_PACE == 0 then pace() end
	end
	local answer = { step = S, looks = L.cells, outs = outs, less = next(less) and less or nil, there = there }
	local any = false
	for j, row in pairs(L.cells) do
		for i in pairs(row) do
			if T.OccAt(answer, i, j) > 0 then
				any = true
				break
			end
		end
		if any then break end
	end
	if not any then answer = nil end
	derived(f).occ[key] = { touched = touched, n = N, during = during, answer = answer }
	return answer
end

return T
