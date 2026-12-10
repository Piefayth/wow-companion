-- Our walking mesh's reader and the walk on it (WowCompanion_Walk<instance map>, load on demand, baked by tools/nav/
-- with Recast from the game client's own terrain, buildings and models and written by tools/nav/pack.py, which
-- says the bytes; docs/proposals/navmesh.md is the design). Each map is one addon, WowCompanion_Walk<inst> (its
-- components' reach, the drops between them, which part holds each ADT), and its ADTs a few more,
-- WowCompanion_Walk<inst>_<part>, at most 1 MB each (pack.py's FILE): a map's addon is loaded when the map is first
-- asked about and a part when an ADT in it is, never in a fight. The bytes are this file's alone: the Compendium (Harvest_Checklist's
-- Sources.lua) asks the ground through T.TileAt, T.Reach and T.GroundRead.
--
-- The mesh. An ADT (tx, ty; key ty * 64 + tx; its least corner x0 = (31 - ty) * TILE, y0 = (31 - tx) * TILE) is
-- 1024 cells of CS (0.52 yd) a side: convex polygons, each ground or water swum, over vertices (vx, vz cells
-- along world y and x from the least corner; a height in voxels of CH). Two polygons of an ADT are joined across
-- an edge they share; across an ADT's border by a seam (mesh.py's rule, packed on both sides); a drop
-- leads one way from a ground polygon's open edge to the polygon it lands on. Polygons joined by edges and seams
-- are a component; the map's part says which components a walk from a fixed place (the client's flight and
-- transport nodes) gets to, and which a drop leads to from which.
--   T.Maps                 { [inst] = { reach, drops, parts, marks (the bound's landmarks), tiles } }: what the maps'
--                          addons fill
--   T.Game                 the game as the reader asks it: AddOnExists(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not), Fight();
--                          tools/test_walkmaps.py stands in for it
--   T.HasWalkMaps(inst)    whether the walking maps of inst are installed
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked to
--                          from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; partOf: a byte an
--                          ADT); true while it is being loaded (ask again: its load, then each of its three
--                          strings inflated, a call each); nil where none is installed or it would not load
--   T.TileAt(x, y)         the key of the ADT holding world point x, y (x north, y west) and its least corner x0,
--                          y0 (yards); nil off the maps. For the Compendium an ADT is T.CELLS cells of T.CELL a side:
--                          cell (I, J) is I cells along x from x0 and J along y from y0, I * T.CELLS + J + 1 in what
--                          T.GroundRead says of it
--   T.Reach(inst, points)  where walks get to on inst: from the fixed places and from the points ({ x, y, z, ze }:
--                          world points a player walked, z the height where known, ze its error). A point stands
--                          on the polygons holding it whose height range (their vertices', widened by a climb and
--                          ze) holds z; on all holding it when it has none; it seeds their components when they are
--                          one. A handle: .got (the components reached that no walk from a fixed place gets to),
--                          .id, .Step(more): true when done, false to be gone on with, nil when it cannot tell
--                          (an ADT would not load or is not the shape its counts say). nil where inst has no maps
--   T.GroundRead(inst, key, reach)  ADT key's cells read: false where the map holds nothing there, true while the
--                          map or the ADT's part is loaded (ask again), nil when it would not load; else a job whose
--                          .Step(more) is true when read (nil: the bytes cannot be read; false: go on with it),
--                          then .kinds (T.CELLS * T.CELLS bytes: 1 ground, 2 water swum, 0 neither; with reach, a
--                          T.Reach handle done, 3 where no walk gets to any polygon of the cell, and only polygons
--                          reached count below), .spread (the yards between the cell's highest and lowest
--                          surface, at most 255) and .floors ({ [cell] = { z, ... } }: the heights of a cell's
--                          floors when more than one, a floor beginning where a surface is more than FLOOR over
--                          the one under it). A cell holds a polygon where the polygon holds one of the cell's
--                          4 x 4 sample points (every 2 cells of the mesh, at their middles); the polygon's
--                          surface there is its height at those points, their mean
--   T.Walk(from, to, speeds) -> a job: job.Step(more) works while more() and is true when done; then job.seconds
--                          (nil: no way) and job.path ({ { x, y, z, swim, drop }, ... }: from, each corner, to; swim
--                          the yards swum from the point before, omitted on dry stretches; drop: reached by a drop
--                          from the point before), job.corridor (what the arrow follows: T.Steer) and job.reason
--                          when there is no way. from and to are places ({ c, x, y, z }: c the instance map, x north
--                          and y west, z the height when known); speeds { run, swim }, yards a second.
--     A place stands on the polygons holding its point: with a height, the one T.Locate chooses; without, every
--     one, each a start (or each a goal); a place naming its polygon (a, p: T.Approach's point on it) on that one,
--     whatever is over or under it. A place on none stands on the nearest point of the nearest polygon within
--     OFF yards, joined at run speed; further than that it has no way. A goal no walk and drop from the start's
--     components reaches (the map's component drops) has no way, found before any search.
--     The search (A*) is over crossing points: a portal (an edge two polygons share, or a seam's overlap) has one
--     every CROSS yards, at the middles of its equal pieces; a drop's takeoff and landing are points too. From a
--     point, every point of each polygon it is in costs the straight line (inside: polygons are convex) over the
--     polygon's speed (run on ground, swim on water); a takeoff leads only to its landing, run over the flat. The
--     estimate is the bound (below, at "The bound": the landmarks' labels through the exits of a point's region, and
--     the straight line), in yards over the faster speed: consistent, so the goal's first pop is the fastest way over
--     that graph (job.searched its seconds, job.expanded the points expanded; the least f open is no bound on the
--     straightened way's seconds, so the planner bounds a walk by its straight line alone).
--     The way found is straightened: cut at its fixed points (the places, each takeoff and landing, each portal
--     between ground and water), each stretch pulled tight through its portals (the funnel), then each shore
--     crossing slid along its portal to where the two speeds' seconds are least (golden section), and the funnel
--     again, until nothing moves by MOVED yards or ROUNDS rounds. Its seconds are each leg's flat length over its
--     stretch's speed, a drop's leg run: never more than the search's.
--     Between two askings of more() a walk does one unit of work at most: a load, an ADT's string inflated, a slice
--     of its decoding (DECODE items), 64 of the map's component drops, 64 relaxations of a point's expansion, 64 of a
--     region's exits valued, a slice of the straightening.
--   T.Locate(c, x, y, z, was)  the polygon a body at world point x, y stands on, among ADTs read already (never a
--                          load: a frame's read): was (a place T.Locate gave) kept while it holds the point, or
--                          left for a polygon across one of its portals that does; else of those holding it, with z
--                          the one whose height range (its vertices', widened by a climb) is nearest z, without z
--                          the only one. -> a place { c, a (ADT key), p (polygon), x, y } or nil, and why: "floors"
--                          (more than one, no height to choose by), "nowhere" (none within OFF), "unread"
--   T.Load(c, x, y)        one unit toward reading the ADT under world point x, y (a background job's: T.Locate never
--                          loads): true when read, or none, or it cannot be; false to ask again
--   T.Steer(walk, at, x, y, from)  the arrow's aim along a walk's corridor from world point x, y on place at
--                          (T.Locate's): its header, at the function
--   T.Mesh                 the reader's own (an ADT read, a polygon's neighbours and drops), for tools/test_walkmaps.py
--   T.CELL, T.CELLS        the Compendium's cell (4.17 yd) and an ADT's cells a side (128)
local T = WC.Travel
local byte = string.byte
local floor, ceil, sqrt, abs, min, max = math.floor, math.ceil, math.sqrt, math.abs, math.min, math.max

T.Maps = {}
T.Game = {
	AddOnExists = function(name)
		local got, _, _, _, reason = C_AddOns.GetAddOnInfo(name)
		return got ~= nil and reason ~= "MISSING"
	end,
	LoadAddOn = function(name) return (C_AddOns.LoadAddOn(name)) == true end,
	Inflate = function(s)
		local ok, b = pcall(C_EncodingUtil.DecodeBase64, s)
		if not ok or not b then return nil end
		local done, out = pcall(C_EncodingUtil.DecompressString, b, Enum.CompressionMethod.Zlib)
		return done and out or nil
	end,
	Fight = function() return InCombatLockdown() end,
}

local function name(inst, part) return "WowCompanion_Walk" .. inst .. (part and "_" .. part or "") end

-- The job running (job() below), and whether it has worked since this frame's resume: a load or an inflate is a
-- unit that cannot be cut, so in a job it begins a frame of its own (fresh()), never on top of a frame's slice.
local running
local function fresh()
	if running and running.worked then coroutine.yield() end
end

local none = {}
function T.HasWalkMaps(inst) return T.Maps[inst] ~= nil or (not none[inst] and T.Game.AddOnExists(name(inst))) end

function T.WalkMaps(inst)
	local d = T.Maps[inst]
	if not d then
		if none[inst] then return nil end
		if not T.Game.AddOnExists(name(inst)) then
			none[inst] = true
			return nil
		end
		if T.Game.Fight() then return true end
		fresh()
		T.Game.LoadAddOn(name(inst))
		if not T.Maps[inst] then
			none[inst] = true
			return nil
		end
		return true
	end
	if not d.partOf then
		-- one of its three strings a call; partOf last, so the map is whole once it is there
		local got
		fresh()
		if not d.fixed then
			got = T.Game.Inflate(d.reach)
			d.fixed = got
		elseif not d.dropBytes then
			got = T.Game.Inflate(d.drops)
			d.dropBytes, d.dropCount, d.tried = got, got and #got / 8, {}
		else
			got = T.Game.Inflate(d.parts)
			d.partOf = got
		end
		if not got then
			T.Maps[inst], none[inst] = nil, true
			return nil
		end
		return true
	end
	return d
end

-- the ADT's string: false where the map holds none, true while its part is loaded, nil when it would not load
local function source(d, inst, key)
	local part = byte(d.partOf, key + 1)
	if part == 0 then return false end
	local src = d.tiles[key]
	if src then return src end
	if d.tried[part] then return nil end
	if T.Game.Fight() then return true end
	fresh()
	-- (another reader may have loaded it while this one waited for its frame)
	if d.tiles[key] then return d.tiles[key] end
	if d.tried[part] then return nil end
	d.tried[part] = true
	T.Game.LoadAddOn(name(inst, part))
	return true
end

-- the uint32 at index k (from 1) of a list of count laid as four byte planes from o
local function planes(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end
local function plane2(s, o, count, k) return byte(s, o + k) + byte(s, o + count + k) * 256 end

-- The mesh's constants: tools/nav/bake.py's
local TILE = 1600 / 3
local CELLS = 1024
local CS = TILE / CELLS -- yards a cell
local CH = 0.25 -- yards a voxel
local NVP = 6
local CLIMB = 6 -- voxels: Recast's whole voxels of STEP 1.6 yd
local SPACING = 10 -- cells: a drop's takeoffs are the middles of pieces of an open edge, ceil(its cells * 2 / SPACING)
local LAND_REACH = 1.3 -- cells: a landing lies on its polygon or within this of it (bake.py's MAX_ERR, mesh.py's LAND_REACH)
local UNREACHED = 65535 -- a label that reaches no landmark (tools/nav/bound.py)
local GRID = 32 -- cells a side of a locate bucket
local BUCKETS = CELLS / GRID
-- Proposed, for the player's approval (docs/proposals/navmesh.md): crossing points every CROSS yards of a portal;
-- a place off the mesh joined to its nearest point within OFF yards; the straightening's slide stops when no
-- crossing moves by MOVED yards, or after ROUNDS rounds
local CROSS = 8
local OFF = 3
local MOVED, ROUNDS = 1e-4, 4
local DECODE = 256 -- items an ADT's decoding takes between two askings of more()

-- the key of ADT (tx, ty), nil off the 64 x 64 grid (a key one more or less is the next ADT of the row only inside it)
local function keyAt(tx, ty)
	if tx >= 0 and tx <= 63 and ty >= 0 and ty <= 63 then return ty * 64 + tx end
end

-- world x, y of vertex v of A
local function wx(A, v) return A.x0 + A.vz[v] * CS end
local function wy(A, v) return A.y0 + A.vx[v] * CS end
-- the key of the ADT beyond A's border dir (1 vx = 0, 2 vx = 1024, 3 vz = 0, 4 vz = 1024; nil off the grid)
local function beyondKey(A, dir)
	if dir == 1 then return keyAt(A.txi + 1, A.ty) elseif dir == 2 then return keyAt(A.txi - 1, A.ty)
	elseif dir == 3 then return keyAt(A.txi, A.ty + 1) else return keyAt(A.txi, A.ty - 1) end
end
-- a seam overlap's world end points on A's side (its border dir) and heights: ax, ay, az, bx, by, bz
local function seamEnds(A, dir, s)
	local hz0, hz1 = s.za0 * CH, s.za1 * CH
	if dir <= 2 then
		local y = A.y0 + (dir == 1 and 0 or CELLS) * CS
		return A.x0 + s.lo * CS, y, hz0, A.x0 + s.hi * CS, y, hz1
	end
	local x = A.x0 + (dir == 3 and 0 or CELLS) * CS
	return x, A.y0 + s.lo * CS, hz0, x, A.y0 + s.hi * CS, hz1
end

-- ADTs ----------------------------------------------------------------------------------------------------------
-- An ADT read (A) keeps its bytes (A.b, pack.py's layout) and reads most of them where they lie (Detour's tiles are
-- used in place, with no decoding). Decoded whole: the vertices (vx, vz, vh: voxels with its base), by polygon pn its
-- count, pw water, pc its component, pv its vertices by edge e = (p - 1) * NVP + j, each vertex's edges (out, nxt: the
-- shared-vertex rule's lists), each polygon's drops (d0, d1: its first and last, of its own ADT's and then the others',
-- numbered on), the seams (by edge: seam, each overlap's record with its crossing points' labels) and the drop groups
-- into other ADTs (groups). Worked out when first asked: a polygon's neighbours (nb, ne: neighbours()), its drops'
-- points (dropsOf()), the locate grid (gridded()). A polygon's region is reg(A, p), read in place; each region's exits
-- (the bound's) are listed by the last stage. Read in stages, a slice of DECODE items at a time by whoever asks first
-- (decode()).
local KEEP = 16
local adts = setmetatable({}, { __mode = "v" })
local kept, tick = {}, 0

local function keep(A)
	A.kept = true
	local n = #kept + 1
	kept[n] = A
	if n > KEEP then
		local old = 1
		for i = 2, n do
			if kept[i].tick < kept[old].tick then old = i end
		end
		kept[old].kept = false
		kept[old], kept[n] = kept[n], nil
	end
end

local function u32(b, pos)
	local a, c, d, e = byte(b, pos, pos + 3)
	return a + c * 256 + d * 65536 + e * 16777216
end
local function u16(b, pos) return byte(b, pos) + byte(b, pos + 1) * 256 end

-- polygon p of A's region in its ADT
local function reg(A, p) return plane2(A.b, A.org, A.np, p) end
-- an overlap of cols columns' crossing points (tools/nav/bound.py's crossings())
local function seamPoints(cols) return max(1, ceil(cols * CS / CROSS)) end

-- the ADT's bytes read into its arrays, one slice a call; true when read, nil when its bytes are not what its counts say
local function decode(A)
	local b = A.b
	if A.stage == "src" then
		fresh()
		-- (another reader may have taken this stage while this one waited for its frame)
		if A.stage ~= "src" then return true end
		b = T.Game.Inflate(A.src)
		A.src = nil
		if not b or #b < 28 then return nil end
		local nv, np = u16(b, 1), u16(b, 3)
		local base = u32(b, 13)
		if base >= 2147483648 then base = base - 4294967296 end
		A.b, A.nv, A.np, A.nc, A.nj, A.ns, A.ng, A.base = b, nv, np, u16(b, 5), u16(b, 7), u16(b, 9), u16(b, 11), base
		-- the drops' three lists: landing in the takeoff's region, in another region of the ADT, in another ADT
		A.nl = { u32(b, 17), u32(b, 21), u32(b, 25) }
		A.nd = A.nl[1] + A.nl[2] + A.nl[3]
		A.ov, A.ok = 28, 28 + 6 * nv
		A.of = A.ok + np
		A.oo = A.of + 2 * np
		A.vx, A.vz, A.vh, A.pn, A.pw, A.pc, A.pv = {}, {}, {}, {}, {}, {}, {}
		A.stage, A.at, A.x, A.z, A.y = "verts", 1, 0, 0, 0
		return true
	end
	local at, stop = A.at, A.at + DECODE - 1
	if A.stage == "verts" then
		local nv, o = A.nv, A.ov
		stop = min(stop, nv)
		local vx, vz, vh, x, z, y = A.vx, A.vz, A.vh, A.x, A.z, A.y
		for i = at, stop do
			x = (x + plane2(b, o, nv, i)) % 65536
			z = (z + plane2(b, o + 2 * nv, nv, i)) % 65536
			y = (y + plane2(b, o + 4 * nv, nv, i)) % 65536
			vx[i], vz[i], vh[i] = x, z, A.base + y
		end
		A.x, A.z, A.y = x, z, y
		if stop < nv then A.at = stop + 1 return true end
		A.stage, A.at, A.others = "count", 1, 0
		return true
	end
	if A.stage == "count" then
		-- the polygons' vertices past their first: where the fields after them begin
		local np, kat, total = A.np, A.ok, A.others
		stop = min(at + 4 * DECODE - 1, np)
		for p = at, stop do total = total + byte(b, kat + p) % 4 + 2 end
		A.others = total
		if stop < np then A.at = stop + 1 return true end
		A.oc = A.oo + 2 * total
		A.occ = A.oc + 2 * np
		A.org = A.occ + 4 * A.nc
		A.ol = { A.org + 2 * np }
		A.ol[2] = A.ol[1] + 10 * A.nl[1]
		A.ol[3] = A.ol[2] + 10 * A.nl[2]
		A.oj = A.ol[3] + 10 * A.nl[3]
		A.os = A.oj + 6 * A.nj
		if A.os + 9 * A.ns > #b then return nil end
		A.stage, A.at, A.f, A.k, A.k0 = "polys", 1, 0, 0, 0
		return true
	end
	if A.stage == "polys" then
		-- DECODE vertices of polygons a slice
		local np = A.np
		local pn, pw, pv, f, k = A.pn, A.pw, A.pv, A.f, A.k
		local kat, fat, oat = A.ok, A.of, A.oo
		local total = A.others
		stop = np
		for p = at, np do
			if k - A.k0 >= DECODE then stop = p - 1 break end
			local kind = byte(b, kat + p)
			local n = kind % 4 + 3
			pn[p], pw[p] = n, kind >= 4
			f = (f + plane2(b, fat, np, p)) % 65536
			local e = (p - 1) * NVP
			pv[e + 1] = f + 1
			for j = 2, n do
				k = k + 1
				local v = (f + plane2(b, oat, total, k)) % 65536 + 1
				if v > A.nv then return nil end
				pv[e + j] = v
			end
			A.pc[p] = planes(b, A.occ, A.nc, plane2(b, A.oc, np, p) + 1)
		end
		A.f, A.k, A.k0 = f, k, k
		if stop < np then A.at = stop + 1 return true end
		A.stage, A.at, A.out, A.nxt = "list", np, {}, {}
		return true
	end
	if A.stage == "list" then
		-- each vertex's edges, listed from the last polygon back, so each list is in order of polygon and edge (pack.py's
		-- paired(): edge a -> c is across the first edge c -> a)
		local pn, pv, out, nxt, work = A.pn, A.pv, A.out, A.nxt, 0
		local p = at
		while p >= 1 do
			if work >= DECODE then A.at = p return true end
			local n, e = pn[p], (p - 1) * NVP
			for j = n, 1, -1 do
				local a = pv[e + j]
				nxt[e + j], out[a] = out[a], e + j
			end
			work = work + n
			p = p - 1
		end
		-- the edges joined otherwise than the rule: polygon * 8 + edge across, 0 none
		local o, k, np = A.oj, A.nj, A.np
		A.jn, A.nb, A.ne, A.paired = {}, {}, {}, {}
		for i = 1, k do
			local q, j = plane2(b, o, k, i) + 1, byte(b, o + 2 * k + i) + 1
			local r, s = plane2(b, o + 3 * k, k, i), byte(b, o + 5 * k + i) + 1
			if q > np or j > A.pn[q] or r > np then return nil end
			A.jn[(q - 1) * NVP + j] = r * 8 + (r > 0 and s or 0)
		end
		A.stage, A.at, A.r0, A.r1, A.poly = "drops", 1, { {}, {}, {} }, { {}, {}, {} }, 0
		A.tx, A.tz, A.lx, A.lz, A.lk, A.lq, A.dj = {}, {}, {}, {}, {}, {}, {}
		return true
	end
	if A.stage == "drops" then
		-- each polygon's run in each list (r0, r1: its first and last drop), the drops numbered across the lists in turn
		local nd = A.nd
		stop = min(stop, nd)
		local poly, list, first = A.poly, A.list or 1, A.first or 0
		for k = at, stop do
			while k > first + A.nl[list] do first, list, poly = first + A.nl[list], list + 1, 0 end
			poly = (poly + plane2(b, A.ol[list], A.nl[list], k - first)) % 65536
			local p = poly + 1
			if p > A.np then return nil end
			local r0, r1 = A.r0[list], A.r1[list]
			if not r0[p] then r0[p] = k end
			r1[p] = k
		end
		A.poly, A.list, A.first = poly, list, first
		if stop < nd then A.at = stop + 1 return true end
		A.stage, A.at, A.list, A.first = "seams", 1, nil, nil
		return true
	end
	if A.stage == "seams" then
		-- the seams over the ADT's borders, each overlap's record on its polygon's edge (both sides pack their own):
		-- { lo, hi (columns), za0, za1 (its heights there, voxels), dir (the border: 1 vx = 0, 2 vx = 1024, 3 vz = 0,
		-- 4 vz = 1024), a (this ADT), p (its polygon), oa, op (the ADT beyond and its polygon), k (the canonical key's
		-- base: the ADT whose line is 1024, its polygon, the overlap's first column), lab (its first point's label
		-- index), m (its points) }; then the groups into other ADTs { p, j, lk, lq, w, lab }
		local ns, o, K = A.ns, A.os, A.K
		A.seam, A.slab, A.groups, A.glab = {}, {}, {}, {}
		local pts = 0
		for i = 1, ns do
			local dir = byte(b, o + i)
			local p, j = plane2(b, o + ns, ns, i) + 1, byte(b, o + 3 * ns + i) + 1
			local lo = plane2(b, o + 4 * ns, ns, i)
			local hi = lo + byte(b, o + 6 * ns + i)
			local q = plane2(b, o + 7 * ns, ns, i) + 1
			if p > A.np or j > A.pn[p] or dir < 1 or dir > 4 then return nil end
			local e = (p - 1) * NVP
			local a, c = A.pv[e + j], A.pv[e + j % A.pn[p] + 1]
			local along = dir <= 2 and A.vz or A.vx
			local ca, cc, ha, hc = along[a], along[c], A.vh[a], A.vh[c]
			if ca > cc then ca, cc, ha, hc = cc, ca, hc, ha end
			local function z(col) return ha + (hc - ha) * (col - ca) / (cc - ca) end
			local ok = beyondKey(A, dir)
			if not ok then return nil end
			local hk, hp = A.key, p
			if dir == 1 or dir == 3 then hk, hp = ok, q end
			local s = { lo = lo, hi = hi, za0 = z(lo), za1 = z(hi), dir = dir, a = A.key, p = p, oa = ok, op = q,
				k = (((hk * 2 + (dir <= 2 and 0 or 1)) * 65536 + hp) * 1024 + lo) * 8, lab = pts, m = seamPoints(hi - lo) }
			pts = pts + s.m
			local list = A.seam[e + j]
			if not list then list = {} A.seam[e + j] = list end
			list[#list + 1] = s
		end
		o = o + 9 * ns
		A.pts, A.olab = pts, o
		o = o + 2 * K * pts
		local ng = A.ng
		local poly = 0
		for i = 1, ng do
			poly = (poly + plane2(b, o, ng, i)) % 65536
			local code = byte(b, o + 3 * ng + i)
			local lk = keyAt(A.txi + floor(code / 3) - 1, A.ty + code % 3 - 1)
			local g = { p = poly + 1, j = byte(b, o + 2 * ng + i) + 1, lk = lk, lq = plane2(b, o + 4 * ng, ng, i) + 1,
				w = byte(b, o + 6 * ng + i), lab = i - 1 }
			if not lk or g.p > A.np or g.j > A.pn[g.p] then return nil end
			A.groups[i] = g
		end
		o = o + 7 * ng
		A.oglab = o
		if o + 2 * K * ng ~= #b then return nil end
		A.stage, A.at, A.v = "labels", 1, 0
		return true
	end
	if A.stage == "labels" then
		-- the seam points' labels, then the groups': each landmark's run of differences, DECODE a slice
		local K, pts, ng = A.K, A.pts, A.ng
		local total = K * (pts + ng)
		stop = min(stop, total)
		local v = A.v
		for t = at, stop do
			local lab, o, n, c = A.slab, A.olab, pts, t - 1
			if c >= K * pts then lab, o, n, c = A.glab, A.oglab, ng, c - K * pts end
			local i, m = floor(c / n) + 1, c % n + 1
			if m == 1 then v = 0 end
			v = (v + plane2(b, o + 2 * n * (i - 1), n, m)) % 65536
			lab[(m - 1) * K + i] = v
		end
		A.v = v
		if stop < total then A.at = stop + 1 return true end
		A.stage, A.at, A.exits, A.seen, A.v = "exits", 1, {}, {}, nil
		return true
	end
	if A.stage == "exits" then
		-- each region's exits (the bound's: its seam points, its groups of drops into other regions), boxes in world
		-- yards { x0, y0, x1, y1, kind (1 seam point, 2 a group into another ADT, 3 into another region here), ref
		-- (the point's label index; the group; the landing polygon) }, six numbers an exit; the seams and the other
		-- ADTs' groups in the first call, then DECODE of the ADT's own drops a slice
		local exits = A.exits
		local function add(r, x0, y0, x1, y1, kind, ref)
			local list = exits[r]
			if not list then list = {} exits[r] = list end
			local n = #list
			list[n + 1], list[n + 2], list[n + 3], list[n + 4], list[n + 5], list[n + 6] = x0, y0, x1, y1, kind, ref
		end
		local function box(p, j)
			local e = (p - 1) * NVP
			local a, c = A.pv[e + j], A.pv[e + j % A.pn[p] + 1]
			local xa, xc, ya, yc = wx(A, a), wx(A, c), wy(A, a), wy(A, c)
			return min(xa, xc), min(ya, yc), max(xa, xc), max(ya, yc)
		end
		if at == 1 then
			for _, list in pairs(A.seam) do
				for _, s in ipairs(list) do
					local ax, ay, _, bx, by = seamEnds(A, s.dir, s)
					local r = reg(A, s.p)
					for c = 0, s.m - 1 do
						local f = (c + 0.5) / s.m
						local x, y = ax + (bx - ax) * f, ay + (by - ay) * f
						add(r, x, y, x, y, 1, s.lab + c)
					end
				end
			end
			for _, g in ipairs(A.groups) do
				local x0, y0, x1, y1 = box(g.p, g.j)
				add(reg(A, g.p), x0, y0, x1, y1, 2, g)
			end
		end
		local nd, o = A.nl[2], A.ol[2]
		stop = min(stop, nd)
		local poly, seen = A.ep or 0, A.seen
		for k = at, stop do
			poly = (poly + plane2(b, o, nd, k)) % 65536
			local p = poly + 1
			local q = plane2(b, o + 8 * nd, nd, k) + 1
			local j = byte(b, o + 2 * nd + k) + 1
			if q > A.np or p > A.np or j > A.pn[p] then return nil end
			local id = ((p - 1) * NVP + j) * 65536 + q
			if not seen[id] then
				seen[id] = true
				local x0, y0, x1, y1 = box(p, j)
				add(reg(A, p), x0, y0, x1, y1, 3, q)
			end
		end
		A.ep = poly
		if stop < nd then A.at = stop + 1 return true end
		A.stage, A.seen, A.ep = "ready", nil, nil
		return true
	end
	return true
end

-- polygon p of A's neighbours worked out (nb, ne: the polygon across each edge and its edge there): the shared-vertex
-- rule, then the packed joins
local function neighbours(A, p)
	if A.paired[p] then return end
	A.paired[p] = true
	local pn, pv, nb, ne, out, nxt, jn = A.pn, A.pv, A.nb, A.ne, A.out, A.nxt, A.jn
	local n, e = pn[p], (p - 1) * NVP
	for j = 1, n do
		local q = jn[e + j]
		if q then
			if q > 0 then nb[e + j], ne[e + j] = floor(q / 8), q % 8 end
		else
			local a, c = pv[e + j], pv[e + j % n + 1]
			local x = out[c]
			while x do
				local r = floor((x - 1) / NVP) + 1
				local s = x - (r - 1) * NVP
				if pv[(r - 1) * NVP + s % pn[r] + 1] == a then
					nb[e + j], ne[e + j] = r, s
					break
				end
				x = nxt[x]
			end
		end
	end
end

-- polygon p of A's drops worked out (by drop k: tx, tz the takeoff, lx, lz the landing's cell middle in A's frame,
-- lk its ADT, lq its polygon, dj the edge): true, nil when the bytes are not what they say
local function dropsOf(A, p)
	local b = A.b
	local base = 0
	for list = 1, 3 do
		local k0, k1, o, n = A.r0[list][p], A.r1[list][p], A.ol[list], A.nl[list]
		if k0 and not A.lk[k0] then
			local pv, pn, vx, vz = A.pv, A.pn, A.vx, A.vz
			local e, cnt = (p - 1) * NVP, pn[p]
			for k = k0, k1 do
				local i = k - base
				local j = byte(b, o + 2 * n + i) + 1
				local slot = byte(b, o + 3 * n + i)
				local dx, dz = plane2(b, o + 4 * n, n, i), plane2(b, o + 6 * n, n, i)
				if dx >= 32768 then dx = dx - 65536 end
				if dz >= 32768 then dz = dz - 65536 end
				if j > cnt then return nil end
				local a, c = pv[e + j], pv[e + j % cnt + 1]
				local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
				local slots = max(1, ceil(sqrt(ex * ex + ez * ez) * 2 / SPACING))
				local t = (slot + 0.5) / slots
				local tx, tz = vx[a] + t * ex, vz[a] + t * ez
				local lx, lz = floor(tx) + dx + 0.5, floor(tz) + dz + 0.5
				local lk = keyAt(A.txi - floor(lx / CELLS), A.ty - floor(lz / CELLS))
				if not lk then return nil end
				A.tx[k], A.tz[k], A.lx[k], A.lz[k], A.lk[k], A.dj[k] = tx, tz, lx, lz, lk, j
				A.lq[k] = plane2(b, o + 8 * n, n, i) + 1
			end
		end
		base = base + n
	end
	return true
end

-- ADT key of inst's map d, read or being read, nil while not ready (each call does one slice of its reading: ask
-- again), false where the map holds none, "fail" when it cannot be read. hold: the caller's own, kept while it
-- works; without one nothing is loaded or read (a frame's look)
local function adt(inst, d, key, hold)
	if key < 0 or key > 4095 then return false end
	local id = inst * 4096 + key
	local A = hold and hold[id] or adts[id]
	if A and A.stage == "ready" then
		tick = tick + 1
		A.tick = tick
		if hold then
			hold[id] = A
			if not A.kept then keep(A) end
		end
		return A
	end
	if A and A.stage == "fail" then return "fail" end
	if not hold then
		if A == nil and d.partOf and byte(d.partOf, key + 1) == 0 then return false end
		return nil
	end
	if not A then
		local src = source(d, inst, key)
		if src == true then return nil end
		if src == false then return false end
		if not src then return "fail" end
		A = { src = src, stage = "src", id = id, key = key, inst = inst, txi = key % 64, ty = floor(key / 64), K = d.marks or 0 }
		A.x0, A.y0 = (31 - A.ty) * TILE, (31 - A.txi) * TILE
		adts[id] = A
	end
	hold[id] = A
	tick = tick + 1
	A.tick = tick
	if not A.kept then keep(A) end
	if not decode(A) then A.stage, A.b, A.src = "fail", nil, nil return "fail" end
	return nil
end

-- Point location -------------------------------------------------------------------------------------------------
-- A's locate grid, built only for an ADT a place is located on (a search crosses hundreds it never locates on): one
-- slice of DECODE bucket entries a call (a polygon's all at once: at most an ADT's 1,024); true when built
local function gridded(A)
	if A.grid then return true end
	local grid = A.building
	if not grid then grid = { at = 1 } A.building = grid end
	local np, pn, pv, vx, vz = A.np, A.pn, A.pv, A.vx, A.vz
	local work = 0
	for p = grid.at, np do
		if work >= DECODE then grid.at = p return false end
		local e = (p - 1) * NVP
		local x0, x1, z0, z1 = CELLS, 0, CELLS, 0
		for j = 1, pn[p] do
			local v = pv[e + j]
			x0, x1, z0, z1 = min(x0, vx[v]), max(x1, vx[v]), min(z0, vz[v]), max(z1, vz[v])
		end
		for bx = min(floor(x0 / GRID), BUCKETS - 1), min(floor(x1 / GRID), BUCKETS - 1) do
			for bz = min(floor(z0 / GRID), BUCKETS - 1), min(floor(z1 / GRID), BUCKETS - 1) do
				local cell = bx * BUCKETS + bz + 1
				local list = grid[cell]
				if not list then list = {} grid[cell] = list end
				list[#list + 1] = p
				work = work + 1
			end
		end
	end
	grid.at = nil
	A.grid, A.building = grid, nil
	return true
end
-- polygon p of A's vertices' least and greatest height (voxels)
local function heights(A, p)
	local e, n, pv, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vh
	local lo, hi = vh[pv[e + 1]], vh[pv[e + 1]]
	for j = 2, n do lo, hi = min(lo, vh[pv[e + j]]), max(hi, vh[pv[e + j]]) end
	return lo, hi
end
-- whether polygon p of A holds the point (px, pz in A's cells; its edges count), and its height there (voxels:
-- the triangle of its fan from vertex 0 holding it), its vertices' least and greatest height
local function holds(A, p, px, pz)
	local e, n, pv, vx, vz, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz, A.vh
	for j = 1, n do
		local a, c = pv[e + j], pv[e + j % n + 1]
		-- Recast winds its polygons so an inner point's cross product with each edge is at most 0
		if (vx[c] - vx[a]) * (pz - vz[a]) - (vz[c] - vz[a]) * (px - vx[a]) > 0 then return false end
	end
	local a = pv[e + 1]
	local lo, hi = heights(A, p)
	local h
	for t = 2, n - 1 do
		local b, c = pv[e + t], pv[e + t + 1]
		local den = (vz[b] - vz[c]) * (vx[a] - vx[c]) + (vx[c] - vx[b]) * (vz[a] - vz[c])
		if den ~= 0 then
			local l1 = ((vz[b] - vz[c]) * (px - vx[c]) + (vx[c] - vx[b]) * (pz - vz[c])) / den
			local l2 = ((vz[c] - vz[a]) * (px - vx[c]) + (vx[a] - vx[c]) * (pz - vz[c])) / den
			local l3 = 1 - l1 - l2
			if l1 >= 0 and l2 >= 0 and l3 >= 0 then h = l1 * vh[a] + l2 * vh[b] + l3 * vh[c] break end
		end
	end
	if not h then
		h = 0
		for j = 1, n do h = h + vh[pv[e + j]] end
		h = h / n
	end
	return true, h, lo, hi
end
-- the polygons of A holding point (px, pz; cells), into out (polygon, height, least, greatest four a polygon): how many
local function holding(A, px, pz, out)
	local bx, bz = min(max(floor(px / GRID), 0), BUCKETS - 1), min(max(floor(pz / GRID), 0), BUCKETS - 1)
	local list, m = A.grid[bx * BUCKETS + bz + 1], 0
	if not list then return 0 end
	for i = 1, #list do
		local p = list[i]
		local ok, h, lo, hi = holds(A, p, px, pz)
		if ok then
			out[m + 1], out[m + 2], out[m + 3], out[m + 4] = p, h, lo, hi
			m = m + 4
		end
	end
	return m / 4
end
-- the nearest point of polygon p of A's edges to (px, pz), its distance (cells) and its height there (voxels)
local function nearestOn(A, p, px, pz)
	local e, n, pv, vx, vz, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz, A.vh
	local best, bx, bz, bh
	for j = 1, n do
		local a, c = pv[e + j], pv[e + j % n + 1]
		local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
		local L = ex * ex + ez * ez
		local t = L == 0 and 0 or max(0, min(1, ((px - vx[a]) * ex + (pz - vz[a]) * ez) / L))
		local qx, qz = vx[a] + t * ex, vz[a] + t * ez
		local dd = (qx - px) ^ 2 + (qz - pz) ^ 2
		if not best or dd < best then best, bx, bz, bh = dd, qx, qz, vh[a] + t * (vh[c] - vh[a]) end
	end
	return bx, bz, sqrt(best), bh
end
-- by a height (voxels) the candidate standing there: of those whose height range widened by a climb holds it, the
-- nearest height there; none when none holds it (the point is then off the mesh at that height)
local function byHeight(out, m, h)
	local best, bd, bh
	for i = 0, m - 1 do
		local p, ph, lo, hi = out[4 * i + 1], out[4 * i + 2], out[4 * i + 3] - CLIMB, out[4 * i + 4] + CLIMB
		if h >= lo and h <= hi and (not best or abs(ph - h) < bh) then best, bh = p, abs(ph - h) end
	end
	return best
end

-- the place a point stands on, from the ADTs given by get(key) -> A (its grid built) or not: the polygons it may be on, into out
-- (polygon, its key, x, y four a place; x, y snapped to the polygon off it): how many, or nil, why. A place that
-- names its polygon (a, p: ADT key and polygon, a point T.Approach found on it) stands on that one
local function standing(get, x, y, z, out, a, p)
	if a then
		local A = get(a)
		if not A then return nil, A == false and "nowhere" or "unread" end
		out[1], out[2], out[3], out[4] = p, a, x, y
		return 1
	end
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil, "nowhere" end
	local key = ty * 64 + tx
	local A = get(key)
	if not A then return nil, A == false and "nowhere" or "unread" end
	local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
	local cand = {}
	local m = holding(A, px, pz, cand)
	if m > 0 then
		if z then
			local p = byHeight(cand, m, z / CH)
			if p then
				out[1], out[2], out[3], out[4] = p, key, x, y
				return 1
			end
		else
			for i = 0, m - 1 do out[4 * i + 1], out[4 * i + 2], out[4 * i + 3], out[4 * i + 4] = cand[4 * i + 1], key, x, y end
			return m
		end
	end
	-- off the mesh: the nearest point within OFF yards, of the polygons of the ADTs it reaches
	local r, best, bd = OFF / CS, nil, nil
	for dx = -1, 1 do
		for dz = -1, 1 do
			local B = (dx == 0 and dz == 0) and A or nil
			local qx, qz = px - dx * CELLS, pz - dz * CELLS
			if not B and qx >= -r and qx <= CELLS + r and qz >= -r and qz <= CELLS + r then
				local k = keyAt(tx - dx, ty - dz)
				B = false
				if k then B = get(k) end
				if B == nil then return nil, "unread" end
			end
			if B then
				local seen = {}
				for bx = max(floor((qx - r) / GRID), 0), min(floor((qx + r) / GRID), BUCKETS - 1) do
					for bz = max(floor((qz - r) / GRID), 0), min(floor((qz + r) / GRID), BUCKETS - 1) do
						for _, p in ipairs(B.grid[bx * BUCKETS + bz + 1] or {}) do
							if not seen[p] then
								seen[p] = true
								local sx, sz, dd = nearestOn(B, p, qx, qz)
								local okz = true
								if z then
									-- (the nearest point is on the polygon's edge, which rounding may put outside it)
									local lo, hi = heights(B, p)
									okz = z / CH >= lo - CLIMB and z / CH <= hi + CLIMB
								end
								if dd <= r and okz and (not bd or dd < bd) then
									best, bd = { p, B.key, B.x0 + sz * CS, B.y0 + sx * CS }, dd
								end
							end
						end
					end
				end
			end
		end
	end
	if not best then return nil, "nowhere" end
	out[1], out[2], out[3], out[4] = best[1], best[2], best[3], best[4]
	return 1
end

function T.Locate(c, x, y, z, was)
	local d = T.Maps[c]
	if not d or not d.partOf then return nil, "unread" end
	local function get(key)
		local A = adt(c, d, key, nil)
		if A and not A.grid then return nil end
		return A
	end
	if was and was.c == c then
		local A = adt(c, d, was.a, nil)
		if A then
			local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
			if holds(A, was.p, px, pz) then return was end
			-- across one of its portals: an edge, or a seam into the ADT beyond
			local e = (was.p - 1) * NVP
			neighbours(A, was.p)
			for j = 1, A.pn[was.p] do
				local q = A.nb[e + j]
				if q and holds(A, q, px, pz) then return { c = c, a = was.a, p = q, x = x, y = y } end
				local list = A.seam[e + j]
				if list then
					for _, s in ipairs(list) do
						local key, p = s.oa, s.op
						local B = adt(c, d, key, nil)
						if B and holds(B, p, (y - B.y0) / CS, (x - B.x0) / CS) then return { c = c, a = key, p = p, x = x, y = y } end
					end
				end
			end
		end
	end
	local out = {}
	local m, why = standing(get, x, y, z, out)
	if not m then return nil, why end
	if m > 1 then return nil, "floors" end
	return { c = c, a = out[2], p = out[1], x = out[3], y = out[4] }
end

-- one unit toward reading the ADT under world point x, y of map c (then among the KEEP read last, where T.Locate
-- finds it): true when it is read, or there is none or it cannot be; false to ask again
function T.Load(c, x, y)
	local d = T.WalkMaps(c)
	if d == true then return false end
	if not d then return true end
	local key = keyAt(31 - floor(y / TILE), 31 - floor(x / TILE))
	if not key then return true end
	local A = adt(c, d, key, {})
	if A == nil then return false end
	return type(A) ~= "table" or gridded(A)
end

-- The ground as the Compendium asks it (T.TileAt, T.Reach, T.GroundRead) -----------------------------------------
local char, concat = string.char, table.concat
local FLOOR = 2 -- yards: surfaces of a cell closer than this are one floor
local COMPENDIUM = 128 -- the Compendium's cells an ADT a side
local NONE = {}
local function always() return true end
T.CELL, T.CELLS = TILE / COMPENDIUM, COMPENDIUM

function T.TileAt(x, y)
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil end
	return ty * 64 + tx, (31 - ty) * TILE, (31 - tx) * TILE
end

-- The walk over the map's component drops: from the components in from, as far as it needs to know whether one of
-- want is reached (drops sorted by the component left, 64 at most between two askings of more()); r.beyond: the
-- components a walk from the map's fixed places gets to are left out (reached already: T.Reach).
local function reaching(from, want)
	local r = { got = {}, queue = {}, head = 1, any = false, at = false, beyond = false }
	for c in pairs(from) do
		r.got[c] = true
		r.queue[#r.queue + 1] = c
		if want[c] then r.any = true end
	end
	return r
end
local function reachSome(d, r, want, more)
	local got, queue = r.got, r.queue
	local drops, cnt = d.dropBytes, d.dropCount
	while not r.any do
		local c = queue[r.head]
		if not c then return true end
		local lo = r.at
		if not lo then
			local hi
			lo, hi = 1, cnt + 1
			while lo < hi do
				local mid = floor((lo + hi) / 2)
				if planes(drops, 0, cnt, mid) < c then lo = mid + 1 else hi = mid end
			end
		end
		local stop = lo + 64
		while lo < stop and lo <= cnt and planes(drops, 0, cnt, lo) == c do
			local to = planes(drops, 4 * cnt, cnt, lo)
			if not got[to] and not (r.beyond and byte(d.fixed, to + 1) > 0) then
				got[to] = true
				queue[#queue + 1] = to
				if want[to] then r.any = true end
			end
			lo = lo + 1
		end
		if lo < stop then r.head, r.at = r.head + 1, false else r.at = lo end
		if not more() then return r.any end
	end
	return true
end

-- a coroutine's job: Step(more) resumes it; inside, pace() yields when more() says to stop
local function job(body)
	local task = { more = always }
	function task.pace()
		task.worked = true
		if not task.more() then coroutine.yield() end
	end
	local co = coroutine.create(function() return body(task) end)
	function task.resume(more)
		task.more = more or always
		task.worked = false
		local was = running
		running = task
		local ok, a, b = coroutine.resume(co)
		running = was
		if not ok then error(a, 0) end
		if coroutine.status(co) == "dead" then return true, a, b end
		return false
	end
	return task
end
-- A of inst's map d by key, loaded and read through J's paces; false where none; nil when it cannot be read
local function need(J, inst, d, key, hold)
	while true do
		local A = adt(inst, d, key, hold)
		if A == "fail" then return nil end
		if A ~= nil then return A end
		J.pace()
	end
end

local reaches = 0
function T.Reach(inst, points)
	if not T.HasWalkMaps(inst) then return nil end
	reaches = reaches + 1
	local walk = reaching(NONE, NONE)
	walk.beyond = true
	local handle = { id = reaches, got = walk.got }
	local J = job(function(J)
		local d = T.WalkMaps(inst)
		while d == true do J.pace() d = T.WalkMaps(inst) end
		if not d then return nil end
		local hold = {}
		local function get(key)
			local A = need(J, inst, d, key, hold)
			if A then while not gridded(A) do J.pace() end end
			return A
		end
		local seeds, cand = {}, {}
		for _, p in ipairs(points) do
			local A = get(select(1, T.TileAt(p.x, p.y)) or -1)
			if A == nil then return nil end
			if A then
				local px, pz = (p.y - A.y0) / CS, (p.x - A.x0) / CS
				local m = holding(A, px, pz, cand)
				local one
				for i = 0, m - 1 do
					local q = cand[4 * i + 1]
					local fits = true
					if p.z then
						local h = p.z / CH
						local e = (p.ze or 0) / CH + CLIMB
						fits = h >= cand[4 * i + 3] - e and h <= cand[4 * i + 4] + e
					end
					if fits then
						local c = A.pc[q]
						if one == nil then one = c elseif one ~= c then one = false end
					end
				end
				if one then seeds[#seeds + 1] = one end
			end
			J.pace()
		end
		for _, c in ipairs(seeds) do
			if not walk.got[c] and byte(d.fixed, c + 1) == 0 then
				walk.got[c] = true
				walk.queue[#walk.queue + 1] = c
			end
		end
		while not reachSome(d, walk, NONE, J.more) do coroutine.yield() end
		return true
	end)
	local result
	function handle.Step(more)
		if result ~= nil or handle.failed then return result end
		local done, ok = J.resume(more)
		if not done then return false end
		if not ok then handle.failed = true return nil end
		result = true
		return true
	end
	return handle
end

function T.GroundRead(inst, key, reach)
	local d = T.WalkMaps(inst)
	if d == nil or d == true then return d end
	local part = byte(d.partOf, key + 1)
	if part == 0 then return false end
	if not d.tiles[key] then
		local src = source(d, inst, key)
		if src == nil then return nil end
		return true
	end
	local got, fixed = reach and reach.got, d.fixed
	local read = {}
	local J = job(function(J)
		local hold = {}
		local A = need(J, inst, d, key, hold)
		if not A then return nil end
		-- each polygon's surfaces in the cells it holds sample points of: (cell, sum, count) per polygon and cell
		local surf = {} -- [cell] = { z, z, ... } one a polygon reached; kind per cell
		local kinds, missed, work = {}, {}, 0
		local vx, vz, vh, pv, pn = A.vx, A.vz, A.vh, A.pv, A.pn
		for p = 1, A.np do
			local c = A.pc[p]
			local reached = not got or got[c] or byte(fixed, c + 1) > 0
			local kind = A.pw[p] and 2 or 1
			local e, n = (p - 1) * NVP, pn[p]
			local sums, counts = {}, {}
			local a = pv[e + 1]
			for t = 2, n - 1 do
				local b, cc = pv[e + t], pv[e + t + 1]
				local den = (vz[b] - vz[cc]) * (vx[a] - vx[cc]) + (vx[cc] - vx[b]) * (vz[a] - vz[cc])
				if den ~= 0 then
					local x0, x1 = min(vx[a], vx[b], vx[cc]), max(vx[a], vx[b], vx[cc])
					local z0, z1 = min(vz[a], vz[b], vz[cc]), max(vz[a], vz[b], vz[cc])
					-- sample points at odd cells: 2s + 1
					for sx = max(ceil((x0 - 1) / 2), 0), min(floor((x1 - 1) / 2), 511) do
						local X = 2 * sx + 1
						for sz = max(ceil((z0 - 1) / 2), 0), min(floor((z1 - 1) / 2), 511) do
							local Z = 2 * sz + 1
							local l1 = ((vz[b] - vz[cc]) * (X - vx[cc]) + (vx[cc] - vx[b]) * (Z - vz[cc])) / den
							local l2 = ((vz[cc] - vz[a]) * (X - vx[cc]) + (vx[a] - vx[cc]) * (Z - vz[cc])) / den
							local l3 = 1 - l1 - l2
							work = work + 1
							if work % 4096 == 0 then J.pace() end
							if l1 >= 0 and l2 >= 0 and l3 >= 0 then
								local cell = floor(sz / 4) * COMPENDIUM + floor(sx / 4) + 1
								sums[cell] = (sums[cell] or 0) + (l1 * vh[a] + l2 * vh[b] + l3 * vh[cc]) * CH
								counts[cell] = (counts[cell] or 0) + 1
							end
						end
					end
				end
			end
			for cell, s in pairs(sums) do
				if reached then
					local list = surf[cell]
					if not list then list = {} surf[cell] = list end
					list[#list + 1] = s / counts[cell]
					if kind == 1 or not kinds[cell] then kinds[cell] = kind end
				else
					missed[cell] = true
				end
			end
			work = work + 1
			if work % 64 == 0 then J.pace() end
		end
		local k, s, floors = {}, {}, {}
		for cell = 1, COMPENDIUM * COMPENDIUM do
			local list = surf[cell]
			if list then
				table.sort(list)
				local lo, hi = list[1], list[#list]
				k[cell], s[cell] = kinds[cell], min(255, floor(hi - lo))
				local fl
				for i = 2, #list do
					if list[i] - list[i - 1] > FLOOR then
						fl = fl or { list[1] }
						fl[#fl + 1] = list[i]
					end
				end
				-- a floor's height is its lowest surface's
				if fl then floors[cell] = fl end
			else
				k[cell], s[cell] = missed[cell] and 3 or 0, 0
			end
			if cell % 4096 == 0 then J.pace() end
		end
		local ka, sa = {}, {}
		for i = 1, COMPENDIUM * COMPENDIUM, 4096 do
			ka[#ka + 1] = char(unpack(k, i, i + 4095))
			sa[#sa + 1] = char(unpack(s, i, i + 4095))
		end
		read.kinds, read.spread, read.floors = concat(ka), concat(sa), floors
		return true
	end)
	local failed
	function read.Step(more)
		if read.kinds then return true end
		if failed then return nil end
		local done, ok = J.resume(more)
		if not done then return false end
		if not ok then failed = true return nil end
		return true
	end
	return read
end

-- The search's open points: a binary heap by f, the greater g first among equals, each entry three numbers (the
-- point's number, f, g), kept 1,024 entries to a table (H[row], rows from 0): one array of them all would be copied
-- whole each time it doubled.
local function push(H, id, f, gg)
	local i = H.n + 1
	H.n = i
	while i > 1 do
		local p = floor(i / 2)
		local row = H[floor((p - 1) / 1024)]
		local at = (p - 1) % 1024 * 3
		local pf, pg = row[at + 2], row[at + 3]
		if pf < f or (pf == f and pg >= gg) then break end
		local to = H[floor((i - 1) / 1024)]
		if not to then to = {} H[floor((i - 1) / 1024)] = to end
		local ta = (i - 1) % 1024 * 3
		to[ta + 1], to[ta + 2], to[ta + 3] = row[at + 1], pf, pg
		i = p
	end
	local to = H[floor((i - 1) / 1024)]
	if not to then to = {} H[floor((i - 1) / 1024)] = to end
	local ta = (i - 1) % 1024 * 3
	to[ta + 1], to[ta + 2], to[ta + 3] = id, f, gg
end
local function pop(H)
	local top = H[0]
	local id, f = top[1], top[2]
	local n = H.n
	local last = H[floor((n - 1) / 1024)]
	local la = (n - 1) % 1024 * 3
	local lid, lf, lg = last[la + 1], last[la + 2], last[la + 3]
	n = n - 1
	H.n = n
	if n == 0 then return id, f end
	local i = 1
	while true do
		local l = 2 * i
		if l > n then break end
		local m, row = l, H[floor((l - 1) / 1024)]
		local at = (l - 1) % 1024 * 3
		local mf, mg = row[at + 2], row[at + 3]
		if l < n then
			local r2 = H[floor(l / 1024)]
			local a2 = l % 1024 * 3
			local rf, rg = r2[a2 + 2], r2[a2 + 3]
			if rf < mf or (rf == mf and rg > mg) then m, row, at, mf, mg = l + 1, r2, a2, rf, rg end
		end
		if lf < mf or (lf == mf and lg >= mg) then break end
		local to = H[floor((i - 1) / 1024)]
		local ta = (i - 1) % 1024 * 3
		to[ta + 1], to[ta + 2], to[ta + 3] = row[at + 1], mf, mg
		i = m
	end
	local to = H[floor((i - 1) / 1024)]
	local ta = (i - 1) % 1024 * 3
	to[ta + 1], to[ta + 2], to[ta + 3] = lid, lf, lg
	return id, f
end

-- The walk ------------------------------------------------------------------------------------------------------
-- A point of the search is numbered as it is found (W.idx: its key, unique for that point on that map, to its
-- number; SHARDS tables by key) and kept by number, ROW points to a table (W.P[row], rows from 0; a point's fields
-- from its slot(W, n) on): X, Y, Z (world), KIND (PORTAL, LANDING, START, GOAL), its polygons (A1, P1 and for a
-- portal's A2, P2: ADT keys and polygons), AUX (a portal's edge: within an ADT the edge's number in the polygon of
-- the two with the lower number, across a border its seam; a landing's drop, its index in the ADT of the polygon it
-- is reached across, the one of its best g), G, PAR (the point come from), VIA (the polygon crossed to it, as key *
-- 65536 + polygon) and SHUT (closed). A drop's takeoff is no point of its own: its one way on is its drop, so its
-- landing is reached across the takeoff's polygon at the seconds of both (the same ways, fewer points); a landing is
-- its cell (the middle of the one it lands in) on its polygon, one point however many drops land there. Keys: a
-- portal's under 2^43, a seam's KIND + under 2^46, a landing's 2 * KIND + under KIND, the starts' 3 * KIND + i, the
-- goal's 4 * KIND.
-- A search holds millions of points: one table of them all would be copied whole each time it grew, and marked whole
-- in one step of the collector, both in one frame.
local PORTAL, LANDING, START, GOAL = 1, 3, 4, 5
local KIND = 2 ^ 48
local ROW, SHARDS = 1024, 1021
local X, Y, Z, KND, A1, P1, A2, P2, G, PAR, VIA, SHUT, AUX, HH, LB = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
local STRIDE = 15

local function slot(W, n)
	local i = n - 1
	return W.P[floor(i / ROW)], i % ROW * STRIDE
end
local function field(W, n, f)
	local r, o = slot(W, n)
	return r[o + f]
end

local function point(W, key, x, y, z, kind, a1, p1, a2, p2, aux)
	local shard = key % SHARDS
	local idx = W.idx[shard]
	if not idx then idx = {} W.idx[shard] = idx end
	local n = idx[key]
	if n then return n end
	n = W.n + 1
	W.n = n
	idx[key] = n
	local i = n - 1
	local row = W.P[floor(i / ROW)]
	if not row then row = {} W.P[floor(i / ROW)] = row end
	local o = i % ROW * STRIDE
	row[o + X], row[o + Y], row[o + Z], row[o + KND], row[o + A1], row[o + P1], row[o + A2], row[o + P2], row[o + AUX] =
		x, y, z, kind, a1, p1, a2, p2, aux
	return n
end

-- The bound (tools/nav/bound.py's relaxed graph; docs/proposals/navmesh.md): a point's estimate is the most of the
-- straight line to the goal and the least, over the exits of its region, of the yards to the exit (its box) and the
-- exit's own: a seam point's from its labels (the landmarks' differential bound, max(0, label - the goal's)), a group
-- into another ADT's its arc and its landing polygon's labels, a group into another region here its arc and the
-- landing polygon's box's estimate there; in a goal's region the yards to the goal point too. Yards, times the walk's
-- 1 / the faster speed. Consistent (each part is; the most of them too), so the first pop of the goal is the fastest.
local huge = math.huge
local function boxbox(a0, b0, a1, b1, x0, y0, x1, y1)
	local dx = x0 > a1 and x0 - a1 or (a0 > x1 and a0 - x1 or 0)
	local dy = y0 > b1 and y0 - b1 or (b0 > y1 and b0 - y1 or 0)
	return sqrt(dx * dx + dy * dy)
end
-- the landmarks' bound from labels lab at base (+ 1 .. the walk's K)
local function piLab(W, lab, base)
	local v, cp = 0, W.cp
	for i = 1, W.K do
		local c = cp[i]
		if c then
			local L = lab[base + i]
			if L == UNREACHED then return huge end
			if L - c > v then v = L - c end
		end
	end
	return v
end
-- polygon q of A's box, widened by LAND_REACH (where every landing on it lies): x0, y0, x1, y1
local function landBox(A, q)
	local e, n, pv, vx, vz = (q - 1) * NVP, A.pn[q], A.pv, A.vx, A.vz
	local x0, x1, z0, z1 = CELLS, 0, CELLS, 0
	for j = 1, n do
		local v = pv[e + j]
		x0, x1, z0, z1 = min(x0, vx[v]), max(x1, vx[v]), min(z0, vz[v]), max(z1, vz[v])
	end
	return A.x0 + (z0 - LAND_REACH) * CS, A.y0 + (x0 - LAND_REACH) * CS, A.x0 + (z1 + LAND_REACH) * CS, A.y0 + (x1 + LAND_REACH) * CS
end
local hBox
-- region r of A's exits with their own estimates, by estimate (x0, y0, x1, y1, estimate: five numbers an exit), once a walk
local function valued(W, A, r)
	local per = W.rx[A.id]
	if not per then per = {} W.rx[A.id] = per end
	local got = per[r]
	if got then return got end
	local list, K = A.exits[r] or NONE, A.K
	local vals, idx = {}, {}
	for i = 1, #list, 6 do
		local kind, ref = list[i + 4], list[i + 5]
		local v
		if kind == 1 then v = piLab(W, A.slab, ref * K)
		elseif kind == 2 then v = ref.w + piLab(W, A.glab, ref.lab * K)
		else
			local x0, y0, x1, y1 = landBox(A, ref)
			v = boxbox(list[i], list[i + 1], list[i + 2], list[i + 3], x0, y0, x1, y1) + hBox(W, A, reg(A, ref), x0, y0, x1, y1)
		end
		idx[#idx + 1] = i
		vals[i] = v
		if #idx % 64 == 0 then W.pace() end
	end
	table.sort(idx, function(a, b) return vals[a] < vals[b] end)
	local out = {}
	for n, i in ipairs(idx) do
		local m = (n - 1) * 5
		out[m + 1], out[m + 2], out[m + 3], out[m + 4], out[m + 5] = list[i], list[i + 1], list[i + 2], list[i + 3], vals[i]
	end
	per[r] = out
	return out
end
-- the bound from a box (a point: x0 = x1, y0 = y1) in region r of A; with under, once it is known to be no more than
-- under, a value no more than under (the caller takes the most of the two)
function hBox(W, A, r, x0, y0, x1, y1, under)
	local best = huge
	local goals = W.gr[A.key]
	goals = goals and goals[r]
	if goals then
		for _, gp in ipairs(goals) do best = min(best, boxbox(x0, y0, x1, y1, gp[1], gp[2], gp[1], gp[2])) end
	end
	local list = valued(W, A, r)
	if under then
		if best <= under then return best end
		if list[1] then
			local d = boxbox(x0, y0, x1, y1, list[1], list[2], list[3], list[4]) + list[5]
			if d <= under then return d end
			if d < best then best = d end
		end
	end
	for m = 1, #list, 5 do
		local v = list[m + 4]
		if v >= best then break end
		-- (the way to the exit compared squared, its root taken only when it is the least)
		local dx = list[m] > x1 and list[m] - x1 or (x0 > list[m + 2] and x0 - list[m + 2] or 0)
		local dy = list[m + 1] > y1 and list[m + 1] - y1 or (y0 > list[m + 3] and y0 - list[m + 3] or 0)
		local room = best - v
		local dd = dx * dx + dy * dy
		if dd < room * room then best = sqrt(dd) + v end
	end
	return best
end
-- point n's estimate (yards), worked out when it is first popped; get(key) reads an ADT
local function estimate(W, n, row, o, get)
	local x, y = row[o + X], row[o + Y]
	local h = sqrt((W.gx - x) ^ 2 + (W.gy - y) ^ 2)
	local kind, v = row[o + KND], 0
	if kind == GOAL then return 0 end
	local aux = row[o + AUX]
	if kind == PORTAL and type(aux) == "table" then
		local S = W.adtOf(aux.a)
		v = piLab(W, S.slab, row[o + LB] * S.K)
	else
		local A = get(row[o + A1])
		if not A then return h end
		-- (a landing too is a point of its polygon's region: a drop to its own region is a way there like any)
		v = hBox(W, A, reg(A, row[o + P1]), x, y, x, y, h)
	end
	return max(h, v)
end

local function relax(W, from, to, cost, via)
	-- a polygon's edges may be long (its crossing points many): 64 relaxations a unit
	W.relaxed = W.relaxed + 1
	if W.relaxed % 64 == 0 then W.pace() end
	local j = to - 1
	local g = W.gn + cost
	local row, o = W.P[floor(j / ROW)], j % ROW * STRIDE
	local old = row[o + G]
	if old and old <= g then return end
	if row[o + SHUT] then return end
	row[o + G], row[o + PAR], row[o + VIA] = g, from, via
	local h = row[o + HH]
	if not h then
		local dx, dy = W.gx - row[o + X], W.gy - row[o + Y]
		h = sqrt(dx * dx + dy * dy)
	end
	push(W.heap, to, g + h * W.fast, g)
	return row, o
end

-- the crossing points of a portal from (ax, ay) to (bx, by): how many, and the c-th's x, y, z
local function crossings(ax, ay, bx, by)
	return max(1, ceil(sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) / CROSS))
end

-- every point of polygon p of A, relaxed from point n at the polygon's speed
local function expandPolygon(W, n, A, p)
	local inv = A.pw[p] and W.ss or W.sr
	W.gn = field(W, n, G)
	local x, y = field(W, n, X), field(W, n, Y)
	local via = A.key * 65536 + p
	local e, cnt, pv = (p - 1) * NVP, A.pn[p], A.pv
	neighbours(A, p)
	local nb, ne = A.nb, A.ne
	for j = 1, cnt do
		local q = nb[e + j]
		if q then
			-- the crossing points along the edge as the polygon of the two with the lower number winds it
			local a, c = pv[e + j], pv[e + j % cnt + 1]
			if q < p then a, c = c, a end
			local ax, ay, bx, by = wx(A, a), wy(A, a), wx(A, c), wy(A, c)
			local m = crossings(ax, ay, bx, by)
			local base, edge
			if p < q then base, edge = ((1 * 4096 + A.key) * 65536 + p) * 8 + j - 1, e + j
			else base, edge = ((1 * 4096 + A.key) * 65536 + q) * 8 + ne[e + j] - 1, (q - 1) * NVP + ne[e + j] end
			for k = 0, m - 1 do
				local f = (k + 0.5) / m
				local px, py = ax + (bx - ax) * f, ay + (by - ay) * f
				local id = point(W, base * 2048 + k, px, py, (A.vh[a] + (A.vh[c] - A.vh[a]) * f) * CH, PORTAL, A.key, p, A.key, q, edge)
				if id ~= n then relax(W, n, id, sqrt((px - x) ^ 2 + (py - y) ^ 2) * inv, via) end
			end
		end
		local list = A.seam[e + j]
		if list then
			for _, s in ipairs(list) do
				local ax, ay, az, bx, by, bz = seamEnds(A, s.dir, s)
				local m = s.m
				for k = 0, m - 1 do
					local f = (k + 0.5) / m
					local px, py = ax + (bx - ax) * f, ay + (by - ay) * f
					local id = point(W, KIND + s.k + k, px, py, az + (bz - az) * f, PORTAL, s.a, s.p, s.oa, s.op)
					local row, o = slot(W, id)
					if not row[o + AUX] then row[o + AUX], row[o + LB] = s, s.lab + k end
					if id ~= n then relax(W, n, id, sqrt((px - x) ^ 2 + (py - y) ^ 2) * inv, via) end
				end
			end
		end
	end
	if not A.pw[p] and (A.r0[1][p] or A.r0[2][p] or A.r0[3][p]) then
		if not dropsOf(A, p) then error("an ADT's drops are not what they say", 0) end
		-- (a takeoff's drops are in a run: the way to it worked out once; its own ADT's, then into the others)
		local px, py, to
		for list = 1, 3 do
			local k0, k1 = A.r0[list][p], A.r1[list][p]
			for k = k0 or 1, k0 and k1 or 0 do
				local tx, ty = A.x0 + A.tz[k] * CS, A.y0 + A.tx[k] * CS
				if tx ~= px or ty ~= py then px, py, to = tx, ty, sqrt((tx - x) ^ 2 + (ty - y) ^ 2) * inv end
				-- the landing's cell in its own ADT's frame, and its middle from there (the same point from every ADT)
				local lk, cx, cz = A.lk[k], floor(A.lx[k]) % CELLS, floor(A.lz[k]) % CELLS
				local lx, ly = (31 - floor(lk / 64)) * TILE + (cz + 0.5) * CS, (31 - lk % 64) * TILE + (cx + 0.5) * CS
				local id = point(W, 2 * KIND + ((lk * 65536 + A.lq[k]) * CELLS + cx) * CELLS + cz, lx, ly, nil, LANDING, lk, A.lq[k])
				local row, o = relax(W, n, id, to + sqrt((lx - tx) ^ 2 + (ly - ty) ^ 2) * W.sr, via)
				if row then row[o + AUX] = k end
			end
		end
	end
	local gp = W.goals[via]
	if gp then
		relax(W, n, W.goal, sqrt((gp[1] - x) ^ 2 + (gp[2] - y) ^ 2) * inv + gp[3], via)
	end
end

-- the polygon key's centroid (x, y)
local function centroid(A, p)
	local e, n, sx, sy = (p - 1) * NVP, A.pn[p], 0, 0
	for j = 1, n do
		local v = A.pv[e + j]
		sx, sy = sx + wx(A, v), sy + wy(A, v)
	end
	return sx / n, sy / n
end

-- The simple stupid funnel: the corners ({ x, y, z }) from start to end through the portals items[i0..i1] (each
-- { "P", left, right, ... }, their ends { x, y, z }), into out; with limit, no more than that many. Nothing is made:
-- the corners are the portals' own ends. -> the index in items of the last corner's portal (i0 - 1: none)
local function tri(ax, ay, bx, by, cx, cy) return (cx - ax) * (by - ay) - (bx - ax) * (cy - ay) end
local function funnel(sx, sy, ex, ey, items, i0, i1, out, pace, limit)
	-- (the ends are this call's own: a funnel paced across a yield never shares them with another)
	local FROM, TO = { sx, sy }, { ex, ey }
	local last = i1 + 1 -- the end, as a portal of its own
	local apex, left, right = FROM, FROM, FROM
	local ai, li, ri = i0 - 1, i0 - 1, i0 - 1
	local i, steps = i0, 0
	while i <= last do
		steps = steps + 1
		if steps % 64 == 0 then pace() end
		local l, r = TO, TO
		if i <= i1 then l, r = items[i][2], items[i][3] end
		local restart = false
		if tri(apex[1], apex[2], right[1], right[2], r[1], r[2]) <= 0 then
			if (apex[1] == right[1] and apex[2] == right[2]) or tri(apex[1], apex[2], left[1], left[2], r[1], r[2]) > 0 then
				right, ri = r, i
			else
				out[#out + 1] = left
				apex, ai = left, li
				if limit and #out >= limit then return ai end
				left, right, li, ri = apex, apex, ai, ai
				i, restart = ai + 1, true
			end
		end
		if not restart and tri(apex[1], apex[2], left[1], left[2], l[1], l[2]) >= 0 then
			if (apex[1] == left[1] and apex[2] == left[2]) or tri(apex[1], apex[2], right[1], right[2], l[1], l[2]) < 0 then
				left, li = l, i
			else
				out[#out + 1] = right
				apex, ai = right, ri
				if limit and #out >= limit then return ai end
				left, right, li, ri = apex, apex, ai, ai
				i, restart = ai + 1, true
			end
		end
		if not restart then i = i + 1 end
	end
	return ai
end

-- The way found, straightened (T.Walk's header): items in order, each a fixed point { "F", x, y, z, drop, speed of
-- the leg to it }, a portal { "P", left, right, speed } or a shore portal { "S", left, right, speed before, speed
-- after, t }; -> the path's points and seconds, and the corridor's stretches for T.Steer
local function pulled(items, run, pace)
	local pts = {}
	local fixed = {}
	for i, it in ipairs(items) do
		if i % 64 == 0 then pace() end
		if it[1] == "F" then
			fixed[#fixed + 1] = { i, it[2], it[3], it[4], it[5], it[6] }
		elseif it[1] == "S" then
			local l, r, t = it[2], it[3], it[6]
			fixed[#fixed + 1] = { i, l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t, l[3] + (r[3] - l[3]) * t, false, it[4] }
		end
	end
	local f0 = fixed[1]
	pts[1] = { x = f0[2], y = f0[3], z = f0[4], speed = run, item = f0[1] }
	for k = 2, #fixed do
		local a, b = fixed[k - 1], fixed[k]
		-- what lies between two fixed points is portals
		local sp = a[1] + 1 < b[1] and items[a[1] + 1][4] or b[6] or run
		if b[5] then
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = run, drop = true, item = b[1] }
		else
			local corners = {}
			funnel(a[2], a[3], b[2], b[3], items, a[1] + 1, b[1] - 1, corners, pace)
			for _, c in ipairs(corners) do
				if not ((c[1] == a[2] and c[2] == a[3]) or (c[1] == b[2] and c[2] == b[3])) then
					pts[#pts + 1] = { x = c[1], y = c[2], z = c[3], speed = sp, item = a[1] + 0.5 }
				end
			end
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = sp, item = b[1] }
		end
	end
	return pts
end

local function straighten(W, chain, pace)
	local run = W.run
	local items = {}
	local s = chain[1]
	local sr, so = slot(W, s)
	items[1] = { "F", W.from.x, W.from.y, sr[so + Z], false, run }
	if sr[so + X] ~= W.from.x or sr[so + Y] ~= W.from.y then items[2] = { "F", sr[so + X], sr[so + Y], sr[so + Z], false, run } end
	W.startItem = #items
	for idx = 2, #chain do
		local n = chain[idx]
		local row, o = slot(W, n)
		local via = row[o + VIA]
		local sp = W.speed(via)
		local kind = row[o + KND]
		if kind == PORTAL then
			local aux, ax, ay, az, bx, by, bz = row[o + AUX]
			if type(aux) == "table" then
				ax, ay, az, bx, by, bz = seamEnds(W.adtOf(aux.a), aux.dir, aux)
			else
				local A = W.adtOf(row[o + A1])
				local p, j = floor((aux - 1) / NVP) + 1, (aux - 1) % NVP + 1
				local a, c = A.pv[aux], A.pv[(p - 1) * NVP + j % A.pn[p] + 1]
				ax, ay, az, bx, by, bz = wx(A, a), wy(A, a), A.vh[a] * CH, wx(A, c), wy(A, c), A.vh[c] * CH
			end
			local nxt = chain[idx + 1] and field(W, chain[idx + 1], VIA)
			local fr = via
			local to = nxt
			if not to then
				local k1, k2 = row[o + A1] * 65536 + row[o + P1], row[o + A2] * 65536 + row[o + P2]
				to = k1 == via and k2 or k1
			end
			if fr ~= to then
				local fa, fp = W.adtOf(floor(fr / 65536)), fr % 65536
				local ta, tp = W.adtOf(floor(to / 65536)), to % 65536
				local cfx, cfy = centroid(fa, fp)
				local ctx, cty = centroid(ta, tp)
				local dx, dy = ctx - cfx, cty - cfy
				local pa, pb = { ax, ay, az }, { bx, by, bz }
				local mx, my = (pa[1] + pb[1]) / 2, (pa[2] + pb[2]) / 2
				local left, right = pa, pb
				if dx * (pa[2] - my) - dy * (pa[1] - mx) <= 0 then left, right = pb, pa end
				local sf, st = W.speed(fr), W.speed(to)
				-- a shore portal begins where the search crossed it
				local lx, ly = right[1] - left[1], right[2] - left[2]
				local L2 = lx * lx + ly * ly
				local t0 = L2 > 0 and max(0, min(1, ((row[o + X] - left[1]) * lx + (row[o + Y] - left[2]) * ly) / L2)) or 0.5
				if sf ~= st then items[#items + 1] = { "S", left, right, sf, st, t0, fr, to }
				else items[#items + 1] = { "P", left, right, sp, fr, to } end
			end
		elseif kind == LANDING then
			-- its takeoff, with the open edge it leaves by (the arrow aims over it at the landing), then the landing
			local A, p, k = W.adtOf(floor(via / 65536)), via % 65536, row[o + AUX]
			local e = (p - 1) * NVP
			local a, c = A.pv[e + A.dj[k]], A.pv[e + A.dj[k] % A.pn[p] + 1]
			items[#items + 1] = { "F", A.x0 + A.tz[k] * CS, A.y0 + A.tx[k] * CS, nil, false, sp,
				edge = { wx(A, a), wy(A, a), wx(A, c), wy(A, c), row[o + X], row[o + Y] } }
			items[#items + 1] = { "F", row[o + X], row[o + Y], row[o + Z], true, run, node = idx }
		elseif kind == GOAL then
			local gp = W.goals[via]
			if gp and (gp[1] ~= W.to.x or gp[2] ~= W.to.y) then
				items[#items + 1] = { "F", gp[1], gp[2], row[o + Z], false, sp }
				items[#items + 1] = { "F", W.to.x, W.to.y, row[o + Z], false, run }
			else
				items[#items + 1] = { "F", W.to.x, W.to.y, row[o + Z], false, sp }
			end
		end
		if idx % 16 == 0 then pace() end
	end
	local pts
	-- each round's way is kept only when no slower than the best before it (a slide is priced against corners the
	-- round before found, so a round can make the whole slower)
	local function seconds(p)
		local sum = 0
		for k = 2, #p do sum = sum + sqrt((p[k].x - p[k - 1].x) ^ 2 + (p[k].y - p[k - 1].y) ^ 2) / p[k].speed end
		return sum
	end
	local function shores()
		local ts = {}
		for i, it in ipairs(items) do if it[1] == "S" then ts[i] = it[6] end end
		return ts
	end
	local best, bestSec, bestT
	for _ = 1, ROUNDS do
		pts = pulled(items, run, pace)
		local sec = seconds(pts)
		if best and sec > bestSec then
			for i, t in pairs(bestT) do items[i][6] = t end
			break
		end
		best, bestSec, bestT = pts, sec, shores()
		local moved = false
		local q = 1 -- the points are in the items' order: A the last before shore item i, B the first after
		for i, it in ipairs(items) do
			if it[1] == "S" then
				while pts[q + 1] and pts[q + 1].item < i do q = q + 1 end
				local A, B = pts[q], pts[q + 1]
				if B and B.item == i then B = pts[q + 2] or B end
				local l, r = it[2], it[3]
				local function cost(t)
					local px, py = l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t
					return sqrt((px - A.x) ^ 2 + (py - A.y) ^ 2) / it[4] + sqrt((B.x - px) ^ 2 + (B.y - py) ^ 2) / it[5]
				end
				local lo, hi, gr = 0, 1, (sqrt(5) - 1) / 2
				for _ = 1, 40 do
					local c1, c2 = hi - gr * (hi - lo), lo + gr * (hi - lo)
					if cost(c1) < cost(c2) then hi = c2 else lo = c1 end
				end
				local t = (lo + hi) / 2
				local len = sqrt((r[1] - l[1]) ^ 2 + (r[2] - l[2]) ^ 2)
				if abs(t - it[6]) * len > MOVED then moved = true end
				it[6] = t
				pace()
			end
		end
		if not moved then break end
	end
	pts = pulled(items, run, pace)
	if best and seconds(pts) > bestSec then
		for i, t in pairs(bestT) do items[i][6] = t end
		pts = best
	end
	return pts, items
end

local function stepWalk(W, J)
	local d = T.WalkMaps(W.inst)
	while d == true do J.pace() d = T.WalkMaps(W.inst) end
	if not d then W.job.reason = "no walking map here" return end
	local inst, hold = W.inst, W.hold
	W.adtOf = function(key) return hold[inst * 4096 + key] end
	local function get(key) return need(J, inst, d, key, hold) end
	local function located(key)
		local A = get(key)
		if A then while not gridded(A) do J.pace() end end
		return A
	end
	local sp = { W.from, W.to }
	local stands = {}
	for i = 1, 2 do
		local out = {}
		local m, why = standing(located, sp[i].x, sp[i].y, sp[i].z, out, sp[i].a, sp[i].p)
		if not m then
			W.job.reason = why == "nowhere" and T.NO_FOOTING or "unreadable"
			return
		end
		stands[i] = { m = m, out = out }
	end
	-- the goal's polygons: the point on each and the seconds from it to the goal (run, off the mesh)
	local goals, want, from = {}, {}, {}
	local g = stands[2]
	for i = 0, g.m - 1 do
		local p, key, x, y = g.out[4 * i + 1], g.out[4 * i + 2], g.out[4 * i + 3], g.out[4 * i + 4]
		goals[key * 65536 + p] = { x, y, sqrt((x - W.to.x) ^ 2 + (y - W.to.y) ^ 2) * W.sr }
		want[hold[inst * 4096 + key].pc[p]] = true
	end
	local s = stands[1]
	for i = 0, s.m - 1 do from[hold[inst * 4096 + s.out[4 * i + 2]].pc[s.out[4 * i + 1]]] = true end
	-- the start's components lead to the goal's (the map's drops), or there is no way
	local r = reaching(from, want)
	while not reachSome(d, r, want, J.more) do coroutine.yield() end
	if not r.any then W.job.reason = "no way" return end
	W.goals = goals
	-- the bound: the goal's regions with their goal points, and the goal's distance to each landmark: the least over
	-- its region's exits of the way to the exit and the exit's (Goldenberg et al.'s bounds table), and of several
	-- goals the most (a way to any of them is at least its distance to the landmark less theirs at most)
	W.K, W.cp, W.gr, W.rx = d.marks or 0, {}, {}, {}
	for gk, gp in pairs(goals) do
		local key, p = floor(gk / 65536), gk % 65536
		local r = reg(hold[inst * 4096 + key], p)
		local byKey = W.gr[key] or {}
		W.gr[key] = byKey
		byKey[r] = byKey[r] or {}
		byKey[r][#byKey[r] + 1] = gp
	end
	local memo = {}
	-- the way from a box in region r of A to each landmark, through the region's exits: a seam point's label, a group
	-- into another ADT's arc and label, a group into another region here its arc and its landing box's way (memo);
	-- each a way of the relaxed graph, so no less than the box's distance there
	local function toMarks(A, r, x0, y0, x1, y1)
		local out, K = {}, A.K
		for i = 1, W.K do out[i] = huge end
		local list = A.exits[r] or NONE
		for m = 1, #list, 6 do
			local kind, ref = list[m + 4], list[m + 5]
			local d = boxbox(x0, y0, x1, y1, list[m], list[m + 1], list[m + 2], list[m + 3])
			local sub, lab, base, add = nil, nil, 0, d
			if kind == 1 then lab, base = A.slab, ref * K
			elseif kind == 2 then lab, base, add = A.glab, ref.lab * K, d + ref.w
			else
				local key = A.id * 65536 + ref
				sub = memo[key]
				if not sub then
					local q0, q1, q2, q3 = landBox(A, ref)
					sub = toMarks(A, reg(A, ref), q0, q1, q2, q3)
					sub.w = boxbox(list[m], list[m + 1], list[m + 2], list[m + 3], q0, q1, q2, q3)
					memo[key] = sub
				end
				add = d + sub.w
			end
			for i = 1, W.K do
				local L
				if sub then L = sub[i] else L = lab[base + i] if L == UNREACHED then L = huge end end
				if add + L < out[i] then out[i] = add + L end
			end
			if m % 384 == 1 then J.pace() end
		end
		return out
	end
	local most = {}
	for i = 1, W.K do most[i] = 0 end
	for key, byKey in pairs(W.gr) do
		local A = hold[inst * 4096 + key]
		for r, gps in pairs(byKey) do
			for _, gp in ipairs(gps) do
				local to = toMarks(A, r, gp[1], gp[2], gp[1], gp[2])
				for i = 1, W.K do most[i] = max(most[i], to[i]) end
			end
		end
	end
	for i = 1, W.K do
		if most[i] < huge then W.cp[i] = most[i] end
	end
	W.goal = point(W, 4 * KIND, W.to.x, W.to.y, W.to.z, GOAL)
	for i = 0, s.m - 1 do
		local p, key, x, y = s.out[4 * i + 1], s.out[4 * i + 2], s.out[4 * i + 3], s.out[4 * i + 4]
		local n = point(W, 3 * KIND + i, x, y, W.from.z, START, key, p)
		local row, o = slot(W, n)
		local g = sqrt((x - W.from.x) ^ 2 + (y - W.from.y) ^ 2) * W.sr
		row[o + G], row[o + PAR] = g, 0
		push(W.heap, n, g + sqrt((W.gx - x) ^ 2 + (W.gy - y) ^ 2) * W.fast, g)
	end
	local pops = 0
	while W.heap.n > 0 do
		local n, f = pop(W.heap)
		local row, o = slot(W, n)
		-- (a point is pushed again each time its g falls: its older entries pop closed, paced as any unit; a point is
		-- pushed at the straight line's estimate, and at its first pop the bound is worked out and it is pushed again
		-- at that when more: lazy A*, Tolpin et al. 2013)
		pops = pops + 1
		if pops % 64 == 0 then J.pace() end
		local due = not row[o + SHUT]
		if due then
			local h = row[o + HH]
			if not h then
				h = estimate(W, n, row, o, get)
				row[o + HH] = h
				local f2 = row[o + G] + h * W.fast
				if f2 > f then push(W.heap, n, f2, row[o + G]) due = false end
			elseif f < row[o + G] + h * W.fast then
				due = false
			end
		end
		if due then
			row[o + SHUT] = true
			if n == W.goal then break end
			W.job.expanded = W.job.expanded + 1
			local kind = row[o + KND]
			for side = 1, (kind == PORTAL and 2 or 1) do
				local key, p = row[o + A1], row[o + P1]
				if side == 2 then key, p = row[o + A2], row[o + P2] end
				local A = get(key)
				if A == nil then W.job.reason = "unreadable" return end
				if A then expandPolygon(W, n, A, p) end
			end
			J.pace()
		end
	end
	if not field(W, W.goal, SHUT) then W.job.reason = "no way" return end
	local back, n = {}, W.goal
	while n ~= 0 do
		back[#back + 1] = n
		n = field(W, n, PAR)
		if #back % 1024 == 0 then J.pace() end
	end
	local chain = {}
	for i = #back, 1, -1 do chain[#chain + 1] = back[i] end
	W.job.searched = field(W, W.goal, G)
	local pts, items = straighten(W, chain, J.pace)
	local seconds, path = 0, {}
	for i, p in ipairs(pts) do
		local q = { x = p.x, y = p.y, z = p.z }
		if i > 1 then
			local a = pts[i - 1]
			local len = sqrt((p.x - a.x) ^ 2 + (p.y - a.y) ^ 2)
			seconds = seconds + len / p.speed
			if p.drop then q.drop = true
			elseif p.speed == W.swim and W.swim ~= W.run then q.swim = len end
		end
		path[i] = q
	end
	W.job.seconds, W.job.path = seconds, path
	-- the corridor: the polygons crossed in order (cells: { key * 65536 + polygon, the item it is entered at }), the
	-- items, and each fixed item's point in the path
	local cells, at = { { field(W, chain[1], A1) * 65536 + field(W, chain[1], P1), W.startItem } }, {}
	for i, it in ipairs(items) do
		if it[1] == "P" or it[1] == "S" then cells[#cells + 1] = { it[#it], i }
		elseif it[1] == "F" and it[5] then
			local n = chain[it.node]
			cells[#cells + 1] = { field(W, n, A1) * 65536 + field(W, n, P1), i }
		end
	end
	-- (corner: by stretch, its end's item, each point of the path in it by x and y to its index)
	local cum, corner = { 0 }, {}
	for k, pt in ipairs(pts) do
		if pt.item == floor(pt.item) then at[pt.item] = k end
		if k > 1 then cum[k] = cum[k - 1] + sqrt((pt.x - pts[k - 1].x) ^ 2 + (pt.y - pts[k - 1].y) ^ 2) end
	end
	local stretch
	for k = #pts, 1, -1 do
		local pt = pts[k]
		if pt.item == floor(pt.item) then stretch = {} corner[pt.item] = stretch end
		stretch[pt.x] = stretch[pt.x] or {}
		stretch[pt.x][pt.y] = k
	end
	W.job.corridor = { cells = cells, items = items, at = at, cum = cum, corner = corner, tails = {}, inst = inst,
		run = W.run, swim = W.swim }
end

function T.Walk(from, to, speeds)
	local walk = { expanded = 0 }
	local W = { job = walk, inst = from.c, from = from, to = to, gx = to.x, gy = to.y,
		run = speeds.run, swim = speeds.swim, sr = 1 / speeds.run, ss = 1 / speeds.swim,
		fast = 1 / max(speeds.run, speeds.swim),
		heap = { n = 0 }, idx = {}, n = 0, P = {}, hold = {} }
	W.speed = function(via)
		if not via then return W.run end
		local A = W.hold[W.inst * 4096 + floor(via / 65536)]
		return A and A.pw[via % 65536] and W.swim or W.run
	end
	local J = job(function(J) stepWalk(W, J) end)
	W.pace, W.relaxed = J.pace, 0
	function walk.Step(more)
		if walk.done then return true end
		local done = J.resume(more)
		if done then
			-- the search and its ADTs let go: the path and the corridor are what is kept
			walk.done, W, J = true, nil, nil
		end
		return done
	end
	return walk
end

-- The arrow on a walk's corridor ---------------------------------------------------------------------------------
-- T.Steer(walk, at, x, y, from) -> where a body at world point x, y on place at (T.Locate's) goes next along the walk:
-- the first corner of the funnel from there through the portals left of the stretch it is in (to the stretch's end:
-- a takeoff, a landing, a shore crossing, the goal; standing on that end, the next stretch's, but the goal's), the
-- yards from there to the stretch's end through it, whether the stretch is swum, the path index of the stretch's
-- end, and the cell (the corridor's polygons in order) at's polygon is: the first from index from on, else the last
-- before it (they may step back). nil when at's polygon is on none. The yards past the corner are the path's own when the corner is
-- a point of the path in that stretch (a way's suffix from one of its corners is the fastest from there), else the
-- funnel from the corner through the portals past its own, worked out once a stretch and corner and kept. Straight
-- on to a takeoff from inside its polygon, it aims over the takeoff's edge at the landing where the line there
-- leaves the polygon by that edge (the polygon is convex: nothing else is crossed).
local scratch = {}
local function clear(t) for n = #t, 1, -1 do t[n] = nil end end
function T.Steer(walk, at, x, y, from)
	local C = walk.corridor
	if not C or not at then return nil end
	local cells, items = C.cells, C.items
	local key = at.a * 65536 + at.p
	local ci
	from = from or 1
	for i = from, #cells do
		if cells[i][1] == key then ci = i break end
	end
	if not ci then
		for i = min(from, #cells + 1) - 1, 1, -1 do
			if cells[i][1] == key then ci = i break end
		end
	end
	if not ci then return nil end
	local i0, fx, fy, j = cells[ci][2] + 1, nil, nil, nil
	for i = i0, #items do
		local it = items[i]
		local px, py
		if it[1] == "F" then
			px, py = it[2], it[3]
		elseif it[1] == "S" then
			local l, r, t = it[2], it[3], it[6]
			px, py = l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t
		end
		if px then
			fx, fy, j = px, py, i
			if px ~= x or py ~= y or i == #items then break end
			i0 = i + 1
		end
	end
	if not fx then return nil end
	local speed = j > i0 and items[i0][4] or (items[j][1] == "F" and items[j][6] or items[j][4])
	local swum, k = speed == C.swim and C.swim ~= C.run, C.at[j]
	-- the first corner; one on the start itself (it stands on a portal's end, which may be the end of the next few)
	-- is no corner: the funnel again from past that portal
	local first, ai, c = scratch, i0 - 1, nil
	repeat
		clear(first)
		ai = funnel(x, y, fx, fy, items, ai + 1, j - 1, first, always, 1)
		c = first[1]
	until not (c and c[1] == x and c[2] == y)
	if not c or (c[1] == fx and c[2] == fy) then
		local e = items[j].edge
		if e and j == i0 then
			local d1 = tri(x, y, e[5], e[6], e[1], e[2])
			local d2 = tri(x, y, e[5], e[6], e[3], e[4])
			if d1 * d2 <= 0 and tri(e[1], e[2], e[3], e[4], x, y) * tri(e[1], e[2], e[3], e[4], e[5], e[6]) <= 0 then
				return e[5], e[6], sqrt((fx - x) ^ 2 + (fy - y) ^ 2), swum, k, ci
			end
		end
		return fx, fy, sqrt((fx - x) ^ 2 + (fy - y) ^ 2), swum, k, ci
	end
	local cx, cy = c[1], c[2]
	local tail
	local mine = C.corner[j]
	local pk = mine and mine[cx] and mine[cx][cy]
	if pk then
		tail = C.cum[k] - C.cum[pk]
	else
		local tails = C.tails[j]
		if not tails then tails = {} C.tails[j] = tails end
		local kept = tails[cx] and tails[cx][cy]
		if not kept then
			local corners = {}
			funnel(cx, cy, fx, fy, items, ai + 1, j - 1, corners, always)
			local px, py = cx, cy
			kept = 0
			for n = 1, #corners do
				kept = kept + sqrt((corners[n][1] - px) ^ 2 + (corners[n][2] - py) ^ 2)
				px, py = corners[n][1], corners[n][2]
			end
			kept = kept + sqrt((fx - px) ^ 2 + (fy - py) ^ 2)
			tails[cx] = tails[cx] or {}
			tails[cx][cy] = kept
		end
		tail = kept
	end
	return cx, cy, sqrt((cx - x) ^ 2 + (cy - y) ^ 2) + tail, swum, k, ci
end

-- the reader's own, for tools/test_walkmaps.py: an ADT read (adt(inst, d, key, hold)), a polygon's neighbours and
-- its drops worked out
T.Mesh = { adt = adt, neighbours = neighbours, dropsOf = dropsOf }

-- Resolve a goal in component space before pricing a single walk: the pin when a walk from the start's components
-- (by the places on the way: flights, transports) reaches one of its; else the nearest mapped point a walk reaches.
T.NO_FOOTING = "no mapped footing here"
function T.Approach(places, flights, memo)
	local budget
	local function pace() if not budget() then coroutine.yield() end end
	local hold = {}
	local function resolve()
		local pin, start = places[2], places[1]
		-- the components place p stands on: { [comp] = true }, and its map
		local function surface(p)
			local d = T.WalkMaps(p.c)
			while d == true do coroutine.yield() d = T.WalkMaps(p.c) end
			if not d then return {} end
			local out = {}
			local m = standing(function(key)
				while true do
					local A = adt(p.c, d, key, hold)
					if A == "fail" then return false end
					if A == false then return A end
					if A and gridded(A) then return A end
					coroutine.yield()
				end
			end, p.x, p.y, p.z, out, p.a, p.p)
			local set = {}
			for i = 0, (m or 0) - 1 do
				local A = hold[p.c * 4096 + out[4 * i + 2]]
				set[A.pc[out[4 * i + 1]]] = true
			end
			return set, d
		end
		local src, startMap = surface(start)
		if not next(src) then return nil, startMap and T.NO_FOOTING or "no walking map here" end
		local target, d = surface(pin)
		if not d then return nil, "no destination walking map" end
		local function touches(a, b)
			for c in pairs(a) do if b[c] then return true end end
		end
		if start.c == pin.c and touches(src, target) then return pin end

		local ids = {}
		for c in pairs(src) do ids[#ids + 1] = c end
		table.sort(ids)
		local sig = { start.c, table.concat(ids, ","), pin.key }
		for i = 3, #places do sig[#sig + 1] = places[i].key end
		local key = table.concat(sig, ":")
		if memo.key == key then return memo.result or nil end
		local function finish(p) memo.key, memo.result = key, p return p end

		-- the nearest point of a polygon whose component is allowed (any, without), ADTs nearest first: a place on that
		-- polygon (its height there, and the polygon itself: a point on its edge may be held by a polygon over or under it)
		local function nearest(allowed)
			local best, bx, by, bz, ba, bp, found
			local ptx, pty = 31 - floor(pin.y / TILE), 31 - floor(pin.x / TILE)
			for ring = 0, 63 do
				if best and (ring - 1) * TILE > sqrt(best) then break end
				for tx = ptx - ring, ptx + ring do
					for ty = pty - ring, pty + ring do
						if (abs(tx - ptx) == ring or abs(ty - pty) == ring) and tx >= 0 and tx <= 63 and ty >= 0 and ty <= 63
							and byte(d.partOf, ty * 64 + tx + 1) > 0 then
							local A
							repeat
								A = adt(pin.c, d, ty * 64 + tx, hold)
								if A == nil then coroutine.yield() end
							until A ~= nil
							if A and A ~= "fail" then
								local px, pz = (pin.y - A.y0) / CS, (pin.x - A.x0) / CS
								for p = 1, A.np do
									local c = A.pc[p]
									if not allowed or allowed[c] then
										local sx, sz, dd, h = nearestOn(A, p, px, pz)
										dd = dd * CS
										if not best or dd * dd < best then
											best, bx, by, bz, ba, bp, found = dd * dd, A.x0 + sz * CS, A.y0 + sx * CS, h * CH, A.key, p, { [c] = true }
										elseif dd * dd == best then found[c] = true end
									end
									if p % 64 == 0 then pace() end
								end
							end
						end
					end
				end
			end
			if bx then return { c = pin.c, x = bx, y = by, z = bz, a = ba, p = bp, key = "s" .. pin.c .. "/" .. bx .. "/" .. by }, found end
		end
		local nearestAny, comps
		if not next(target) then
			nearestAny, comps = nearest()
			if not nearestAny then return finish(nil) end
			nearestAny.closest = true -- no mapped point, even across another service, is closer
			if start.c == pin.c and touches(src, comps) then return finish(nearestAny) end
		end

		-- Walks leave the start or an actual transit arrival. Reaching a stop on foot enables its service, not every
		-- floor under that stop.
		local reaches, at, boarded, sets, maps = {}, {}, {}, {}, {}
		local function seed(p, set, map)
			if not map or not next(set) then return end
			local r = reaches[p.c]
			if not r then r = reaching({}, {}) reaches[p.c] = r maps[p.c] = map end
			for c in pairs(set) do
				if not r.got[c] then r.got[c] = true r.queue[#r.queue + 1] = c end
			end
		end
		seed(start, src, T.Maps[start.c])
		repeat
			local changed = false
			local r = reaches[pin.c]
			if r and touches(r.got, target) then return finish(pin) end
			if r and comps and touches(r.got, comps) then return finish(nearestAny) end
			for i = 3, #places do
				pace()
				local p = places[i]
				r = reaches[p.c]
				if (at[i] or r) and not sets[i] then sets[i], maps[p.c] = surface(p) end
				if at[i] == true then
					seed(p, sets[i], maps[p.c]) at[i] = 2 changed = true
				end
				if not boarded[i] and (at[i] or r and touches(sets[i], r.got)) then
					boarded[i] = true
					local fl = p.node and flights(i)
					for j = 3, #places do
						local q = places[j]
						if i ~= j and not at[j] and (fl and q.node and fl[q.node] and fl[q.node].seconds or p.transport and p.transport == q.transport) then
							at[j] = true changed = true
						end
					end
				end
			end
			-- a dock or master on a component reached already costs no drops; the drops are walked only at a fixed point
			if not changed then
				for inst, walk in pairs(reaches) do
					if walk.queue[walk.head] then
						while not reachSome(maps[inst], walk, {}, budget) do coroutine.yield() end
						changed = true
					end
				end
				if not changed then break end
			end
		until false
		local r = reaches[pin.c]
		return finish(r and nearest(r.got))
	end
	local co = coroutine.create(resolve)
	return function(more)
		budget = more
		local ok, p, why = coroutine.resume(co)
		if not ok then error(p) end
		return coroutine.status(co) == "dead", p, why
	end
end
