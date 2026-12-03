-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. Today that is Polestar (an optional integration,
-- integrations/Polestar.md): its database (Polestar.Codex: where creatures and objects stand,
-- their roles, the quests they give and take), its gathering nodes (Polestar.Gather: each herb,
-- ore and fishing pool's object IDs and skill line, from the world database's spawns) and its
-- walking maps (Polestar_NavEngine.Ground and .Reach, from its fixed places:
-- Polestar.Nav.GetTravelData).
-- Without it every function answers nothing, and the checklist runs on Harvest's own records:
-- questions of what Harvest saw, every cell ground (none called groundless, unreachable, water or
-- of levels). Delete the Polestar parts and the same holds.
--   S.State()        "absent" (no database), "unread", "waiting" (for a fight's end),
--                    "reading", "ready"
--   S.Read()         start reading the database, once, a few milliseconds a frame out of a fight
--   S.OnReady(fn)    fn() once the database is read
--   S.Spawns(map)    { { kind = "npc" | "object", id, x, y }, ... }: where each stands on map,
--                    yards east and south of its top left (w, h its size); empty until ready
--   S.Npc(id)        { vendor, trainer, class (a class trainer's, "DRUID"), quest (gives or
--                    takes one), service (any other role), faction ("A", "H", "AH" for both; nil for neither),
--                    after (the quest after which it sells) }, or nil when the database lacks it
--   S.Quest(id)      a quest's conditions as the database states them, or nil when it lacks the
--                    quest: { title, level, min (the level it needs), side ("A", "H"; nil: both),
--                    races, classes ({ [race or class ID] = true } of those it takes; nil: any),
--                    all (quests every one of which it needs), any (one of which), closedBy (whose
--                    taking closes it), parent (in the log while it is offered), skill, rank (a
--                    profession's skill line and rank), standing ({ faction, standing }: the one
--                    its rewards need, by the database's word), repeatable, unseen (no recording
--                    has shown it on Forever), rotation (one of a set offered one at a time: the
--                    set's name), direct (handed in at one talk, never in the log) }
--   S.Starts(npc), S.Ends(npc)  the quests a creature gives, takes: { quest, ... }, or nil
--   S.Object(id)     { treasure, loot (it holds loot), quest (starts, takes or is an objective
--                    of one), mailbox, gather (a gathering node's skill line: 182 Herbalism,
--                    186 Mining, 356 Fishing) }, or nil
--   S.Ground(inst, x, y, reach, ms)  the walking maps' tile holding world point x, y (x north,
--                    y west) of instance map inst: s (C * C bytes: 1 ground, 2 water swum, 0 neither:
--                    walls, the sea the game tires you in; with reach, 3 where no walk from where
--                    players are gets to any of it), x0, y0, cell size, C, spread (C * C bytes: the
--                    yards between the cell's highest and lowest surface counted, floors over one
--                    another), floors ({ [byte] = { z, ... } }: the heights of a cell's surfaces
--                    counted, for cells of more than one; nil while the walking maps give none:
--                    a Polestar before our nav-ground fork's floors gives the spread alone);
--                    false for a tile with nothing; nil when it cannot tell; true while the
--                    read, ms milliseconds a call, is not done (ask again)
--   S.HasGround()    whether S.Ground can answer at all
--   S.Reach(inst, points)  where walks from where players are get to on inst, for S.Ground: the
--                    points ({ x, y } world points the player walked) and the database's fixed
--                    places (flight masters, inns, boat, zeppelin and portal ends); a handle whose
--                    .Step(ms) works that long and says whether it is done (nil: not now); nil
--                    when the walking maps cannot tell
local S = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Sources = S

local BUDGET = 4 -- milliseconds a frame
local hidden = issecretvalue or function() return false end

local state = "absent"
local npcs, objects = {}, {}
local raw = {}     -- uiMapID -> { kinds, ids, xs, ys, frames }: the database's spawns as it gives them (x, y 0-100)
local placed = {}  -- uiMapID -> S.Spawns' answer
local ready = {}
local MOB = {}     -- the facts of every creature with no role, side or quest
local quests = {}  -- quest -> S.Quest's answer
local starts, ends = {}, {} -- npc -> { quest, ... }

local function codex()
	local C = Polestar and Polestar.Codex
	if type(C) == "table" and C.Load and C.Each and C.Npc and C.Object and C.Quest then return C end
end

function S.State()
	if state == "absent" and codex() then return "unread" end
	return state
end
function S.OnReady(fn) ready[#ready + 1] = fn end

local function spawnsOf(kind, id, list)
	for _, s in ipairs(list or {}) do
		if s.map and s.x and s.y then
			local r = raw[s.map]
			if not r then
				r = { kinds = {}, ids = {}, xs = {}, ys = {}, frames = {} }
				raw[s.map] = r
			end
			local n = #r.ids + 1
			r.kinds[n], r.ids[n], r.xs[n], r.ys[n], r.frames[n] = kind, id, s.x, s.y, s.f or false
		end
	end
end

-- a mask's IDs: bit k (from 0) is ID k + 1, as Blizzard's race and class masks are; the
-- database's race masks give the two Skyborne races bits 32 (High Order, race 95) and 33
-- (Windshaper, 96), past Blizzard's (C_CreatureInfo.GetRaceInfo names them, 2026-12-02)
local BEYOND = { [32] = 95, [33] = 96 }
local function ids(mask, beyond)
	if not mask or mask <= 0 then return nil end
	local out, k = {}, 0
	while mask > 0 do
		if mask % 2 == 1 then out[(beyond and beyond[k]) or k + 1] = true end
		mask, k = math.floor(mask / 2), k + 1
	end
	return out
end
local SIDES = { A = "A", H = "H" }
local function list(t) return t and #t > 0 and t or nil end
-- a quest's record as plain conditions (S.Quest)
local function conditions(q)
	return { title = q.title, level = q.level, min = q.minLevel, side = SIDES[q.faction],
		races = ids(q.races, BEYOND), classes = ids(q.classes), all = list(q.pre), any = list(q.preAny),
		closedBy = list(q.closedBy), parent = q.parent, skill = q.skill, rank = q.skillRank,
		standing = q.repFaction and { faction = q.repFaction, standing = q.repStanding } or nil,
		repeatable = q.repeatable, unseen = q.unseen, rotation = q.rotation, direct = q.direct }
end

-- the whole database, a pass over each kind (measured in game 2026-12-02: its 10,692 creatures
-- 342 ms, 1,518 objects 42 ms, 6,196 quests 222 ms), yielding when a frame's budget is spent
local started
local function pass(C)
	local n = 0
	local function pace()
		n = n + 1
		if n % 25 == 0 and debugprofilestop() - started > BUDGET then coroutine.yield() end
	end
	local questObject = {}
	local function index(t, npcs, id)
		for _, npc in ipairs(npcs or {}) do
			t[npc] = t[npc] or {}
			t[npc][#t[npc] + 1] = id
		end
	end
	C.Each("quest", function(id)
		local q = C.Quest(id)
		if q then
			quests[id] = conditions(q)
			index(starts, q.start and q.start.npc, id)
			index(ends, q["end"] and q["end"].npc, id)
			for _, o in ipairs(q.start and q.start.object or {}) do questObject[o] = true end
			for _, o in ipairs(q["end"] and q["end"].object or {}) do questObject[o] = true end
			for _, o in ipairs(q.objectives or {}) do
				if o.type == "object" and o.id then questObject[o.id] = true end
			end
		end
		pace()
	end)
	local function creature(id)
		local r = C.Npc(id)
		if r and r.spawns and #r.spawns > 0 then
			local info = {}
			for _, role in ipairs(r.roles or {}) do
				local kind, what = role:match("^([^:]+):?(.*)$")
				if kind == "vendor" then info.vendor = true
				elseif kind == "trainer" then info.trainer = true
				elseif kind == "class" then info.trainer, info.class = true, what
				else info.service = true end
			end
			info.quest = (starts[id] or ends[id]) and true or nil
			info.faction = (r.faction == "A" or r.faction == "H" or r.faction == "AH") and r.faction or nil
			info.after = r.vendorAfter
			npcs[id] = next(info) and info or MOB
			spawnsOf("npc", id, r.spawns)
		end
		pace()
	end
	C.Each("npc", creature)
	C.Each("rare", creature)
	local G = Polestar.Gather
	if not (type(G) == "table" and G.KindOf and G.Kind) then G = nil end
	local function gather(id)
		local kind = G and G.KindOf(id)
		kind = kind and G.Kind(kind)
		return kind and kind.line
	end
	local function object(id)
		local r = C.Object(id)
		if r and r.spawns and #r.spawns > 0 then
			objects[id] = { treasure = r.treasure or nil, loot = r.loot and #r.loot > 0 or nil,
				quest = questObject[id], mailbox = r.mailbox, gather = gather(id) }
			spawnsOf("object", id, r.spawns)
		end
		pace()
	end
	C.Each("object", object)
	C.Each("treasure", object)
end

local reader
function S.Read()
	local C = codex()
	if not C or reader then return end
	state = "waiting"
	local job = coroutine.create(function()
		if not C.Load() then error("Polestar's database did not load") end
		pass(C)
	end)
	reader = CreateFrame("Frame")
	reader:SetScript("OnUpdate", function(self)
		if InCombatLockdown() then
			state = "waiting"
			return
		end
		state = "reading"
		started = debugprofilestop()
		local ok, err = coroutine.resume(job)
		if not ok then
			self:SetScript("OnUpdate", nil)
			wipe(npcs) wipe(objects) wipe(raw) wipe(quests) wipe(starts) wipe(ends)
			state = "absent"
			geterrorhandler()(err)
		elseif coroutine.status(job) == "dead" then
			self:SetScript("OnUpdate", nil)
			state = "ready"
			for _, fn in ipairs(ready) do
				local fine, e = pcall(fn)
				if not fine then geterrorhandler()(e) end
			end
		end
	end)
end

-- a database point of map (x, y 0-100, in its own frame f: "e" its Era map's) as yards east
-- and south of the live map's top left (top, left in the world: x north, y west)
local function yards(map, x, y, f, w, h, top, left)
	if not f then return x * w / 100, y * h / 100 end
	local P = Polestar and Polestar.Compat
	if not (P and P.MapToWorld and top) then return nil end
	local ok, c, wx, wy = pcall(P.MapToWorld, map, x, y, f)
	if not (ok and c and wx and wy) then return nil end
	return left - wy, top - wx
end

function S.Spawns(map, w, h)
	if state ~= "ready" then return {} end
	if placed[map] then return placed[map] end
	local out, r = {}, raw[map]
	if r then
		local _, pos = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(0, 0))
		local top, left
		if pos and not hidden(pos.x) and not hidden(pos.y) then top, left = pos.x, pos.y end
		for i = 1, #r.ids do
			local ex, sy = yards(map, r.xs[i], r.ys[i], r.frames[i] or nil, w, h, top, left)
			if ex and ex >= 0 and sy >= 0 and ex <= w and sy <= h then
				out[#out + 1] = { kind = r.kinds[i], id = r.ids[i], x = ex, y = sy }
			end
		end
	end
	placed[map] = out
	return out
end

function S.Npc(id) return npcs[id] end
function S.Object(id) return objects[id] end
function S.Quest(id) return quests[id] end
function S.Starts(npc) return starts[npc] end
function S.Ends(npc) return ends[npc] end

local function engine()
	local E = Polestar_NavEngine
	if type(E) == "table" and type(E.Ground) == "function" and type(E.Reach) == "function" then return E end
end
function S.HasGround() return engine() ~= nil end
function S.Ground(inst, x, y, reach, ms)
	local E = engine()
	if not E then return nil end
	local ok, s, x0, y0, cs, cells, spread, floors = pcall(E.Ground, inst, x, y, reach and reach.inner, ms)
	if not ok then return nil end
	return s, x0, y0, cs, cells, spread, type(floors) == "table" and floors or nil
end

-- the database's fixed places on inst: where players arrive (Polestar's travel data)
local function places(inst, out)
	local N = Polestar and Polestar.Nav
	local ok, d = pcall(function() return N.GetTravelData() end)
	if not (ok and type(d) == "table") then return end
	local function add(p)
		if type(p) == "table" and p.c == inst and type(p.wx) == "number" and type(p.wy) == "number" then
			out[#out + 1] = { x = p.wx, y = p.wy, z = type(p.z) == "number" and p.z or nil }
		end
	end
	for _, list in ipairs({ d.taxi, d.inns }) do
		for _, p in ipairs(list or {}) do add(p) end
	end
	for _, list in ipairs({ d.transports, d.portals }) do
		for _, t in ipairs(list or {}) do
			if type(t) == "table" then add(t.a) add(t.b) end
		end
	end
end
function S.Reach(inst, points)
	local E = engine()
	if not E then return nil end
	local seeds = {}
	for _, p in ipairs(points) do seeds[#seeds + 1] = { x = p.x, y = p.y } end
	places(inst, seeds)
	local ok, R = pcall(E.Reach, inst, seeds)
	if not (ok and R) then return nil end
	local failed
	return { Step = function(ms)
		if failed then return nil end
		local fine, done = pcall(R.Step, ms)
		if not fine then
			failed = true
			geterrorhandler()(done)
			return nil
		end
		return done
	end, inner = R }
end
