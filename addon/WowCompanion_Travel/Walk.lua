-- Our walking mesh's reader and the walk on it (WowCompanion_Walk<instance map>, load on demand, baked by tools/nav/
-- with Recast from the game client's own terrain, buildings and models and written by tools/nav/pack.py, which
-- says the bytes; docs/proposals/navmesh.md is the design). Each map is one addon, WowCompanion_Walk<inst> (its
-- components' reach, the drops between them, which part holds each ADT), and its ADTs a few more,
-- WowCompanion_Walk<inst>_<part>. A map's addon is loaded when the map is first
-- asked about and a part when an ADT in it is, in a fight too (data only: the channel's slots load so in fights). The bytes are this file's alone: the Compendium (Harvest_Checklist's
-- Sources.lua) asks the ground through T.TileAt, T.Reach and T.GroundRead.
--
-- The mesh. An ADT (tx, ty; key ty * 64 + tx; its least corner x0 = (31 - ty) * TILE, y0 = (31 - tx) * TILE) is
-- 1024 cells of CS (0.52 yd) a side: convex polygons, each ground or water swum, over vertices (vx, vz cells
-- along world y and x from the least corner; a height in voxels of CH). Two polygons of an ADT are joined across
-- an edge they share; across an ADT's border by a seam (mesh.py's rule, packed on both sides); a drop
-- leads one way from a ground polygon's open edge to the polygon it lands on. Polygons joined by edges and seams
-- are a component; the map's part says which components a walk from a fixed place (the client's flight and
-- transport nodes) gets to, and which a drop leads to from which.
--   T.Maps                 { [inst] = { reach, drops, parts, marks (the bound's landmarks), places (packed
--                          standing components per fixed travel place id: { x, y, z or false, comp, ... }), tiles } }:
--                          what the maps' addons fill
--   T.Game                 the game as the reader asks it: AddOnExists(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not);
--                          tools/test_walkmaps.py stands in for it
--   T.Tracing              the plan stepping now, while it is traced (Plan.lua's: { trace, clock }), nil between: its
--                          loads, inflates (n and ms) and decodeMs (the ADTs' reading past their inflate) are counted
--                          into its trace
--   T.HasWalkMaps(inst)    whether the walking maps of inst are installed
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked to
--                          from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; partOf: a byte an
--                          ADT); true while it is being loaded (ask again: its load, then each piece of its three
--                          blobs inflated, a call each); nil where none is installed or it would not load
--   T.TileAt(x, y)         the key of the ADT holding world point x, y (x north, y west) and its least corner x0,
--                          y0 (yards); nil off the maps. For the Compendium an ADT is T.CELLS cells of T.CELL a side:
--                          cell (I, J) is I cells along x from x0 and J along y from y0, I * T.CELLS + J + 1 in what
--                          T.GroundRead says of it
--   T.Reach(inst, points)  where walks get to on inst: from the fixed places and from the points ({ x, y, z, ze }:
--                          world points a player walked, z the height where known, ze its error). A point stands
--                          on polygons compatible with the local height and error, seeding their components when they are
--                          one. A handle: .got (the components reached that no walk from a fixed place gets to),
--                          .Step(more): true when done, false to be gone on with, nil when it cannot tell
--                          (an ADT would not load or is not the shape its counts say). nil where inst has no maps
--   T.GroundRead(inst, key, reach, more)  ADT key's cells read: false where the map holds nothing there, true while the
--                          map or the ADT's part is loaded (ask again), nil when it would not load; else a job whose
--                          .Step(more) is true when read (nil: the bytes cannot be read; false: go on with it),
--                          then .kinds (T.CELLS * T.CELLS bytes: 1 ground, 2 water swum, 0 neither; with reach, a
--                          T.Reach handle done, 3 where no walk gets to any polygon of the cell, and only polygons
--                          reached count below), .spread (the yards between the cell's highest and lowest
--                          surface, at most 255) and .floors ({ [cell] = { z, ... } }: the heights of a cell's
--                          floors when more than one, a floor beginning where a surface is more than FLOOR over
--                          the one under it). The map keeps one raster per ADT. Each reach filters its
--                          component-dependent cells from the same samples. A cell holds a polygon where the polygon holds one of the cell's
--                          4 x 4 sample points (every 2 cells of the mesh, at their middles); the polygon's
--                          surface there is its height at those points, their mean
--   T.WalkFrom(from, speeds, closures, policy) -> S.To(to) returns a walk job (T.Walk's shape).
--                          Optional closures share complete reachability inside one search. A handle
--                          reuses the exact closed shortest-path tree and re-keys the open frontier across
--                          sequential targets from the same start (exact by consistency of the ALT bound); S.Close()
--                          releases the search state.
--   T.Walk(from, to, speeds) -> a job: job.Step(more) works while more() and is true when done; then job.seconds
--                          (nil: no way) and job.path ({ { x, y, z, swim, drop }, ... }: from, each corner, to; swim
--                          the yards swum from the point before, omitted on dry stretches; drop: reached by a drop
--                          from the point before), job.corridor (what the arrow follows: T.Steer) and job.reason
--                          when there is no way. from and to are places ({ c, x, y, z }: c the instance map, x north
--                          and y west, z the height when known); speeds { run, swim }, yards a second.
--     A position resolves only on a single local floor, or with a polygon of this dataset. The player
--     and fixed transit nodes can stand within OFF of a boundary. A destination requires actual support.
--     The search (A*) is over crossing points: a portal (an edge two polygons share, or a seam's overlap) has one
--     every CROSS yards, at the middles of its equal pieces; a drop's takeoff and landing are points too. From a
--     point, every point of each polygon it is in (for a portal, the side other than the one crossed to reach it: by
--     the triangle inequality on a convex uniform-speed polygon the incoming side was already relaxed directly from
--     the parent) costs the straight line over the polygon's speed (run on ground, swim on water); a takeoff leads
--     only to its landing, run over the flat. The estimate is the bound (below, at "The bound": the landmarks' labels
--     through the exits of a point's region, and the straight line), in yards over the faster speed, computed eagerly
--     for loaded ADTs and lazily on first pop for landings in unread ADTs: consistent, so the goal's first pop is the
--     fastest way over that graph (job.searched its seconds, job.expanded the points expanded; the least f open is no
--     bound on the straightened way's seconds, so the planner bounds a walk by its straight line alone).
--     The way found is straightened: cut at its fixed points (the places, each landing, each portal between ground
--     and water), each stretch pulled tight through its portals at the baked takeoff point, then each shore
--     crossing slid along its portal to where the two speeds' seconds are least (golden section), and the funnel
--     again, until nothing moves by MOVED yards or ROUNDS rounds. Its seconds are each leg's flat length over its
--     stretch's speed, a drop's leg run: never more than the search's.
--     Between two askings of more() a walk does one unit of work at most: a load, a piece (up to CHUNK raw bytes) of
--     an ADT inflated, a slice of its decoding (DECODE items), 64 of the map's component drops, 64 relaxations of a
--     region's exits valued, a slice of the straightening.
--   T.Locate(c, x, y, z, was, ze)  A new measurement always resolves afresh against local contact heights.
--                          Without one, continuity follows portals from was until a discontinuity.
--                          -> a place { c, a (ADT key), p (polygon), dataset, x, y } or nil, and why: "floors"
--                          (more than one, no height to choose by), "nowhere" (none within OFF), "unread" (not read
--                          yet, or read and let go: T.Load reads it), "unreadable" (its bytes would not read), "no map"
--                          (no walking map of c is installed, or it would not load)
--   T.Load(c, x, y, hold)  one unit toward reading what T.Locate reads at world point x, y (a background job's: T.Locate
--                          never loads), the ADTs kept in hold (the caller's table) while it is kept: true once T.Locate
--                          there says something other than "unread", false to ask again
--   T.Hold(walk, hold)     one unit toward reading every ADT the walk's corridor crosses, kept in hold the same way: true
--                          once all are read (what T.Locate, T.Sight and T.Steer read along the way, never let go while
--                          the way is followed), false to ask again
--   T.Steer(walk, at, x, y)  the arrow's aim along a walk from world point x, y on place at (T.Locate's), the walk's
--                          corridor followed as Detour's dtPathCorridor is: its header, at the function
--   T.Sight(c, at, x, y, tx, ty, res)  whether the straight line from x, y on place at to tx, ty lies on the mesh at one
--                          speed (Detour's raycast): its header, at the function
--   T.Mesh                 the reader's own (an ADT read, a polygon's neighbours and drops), for tools/test_walkmaps.py and test_arrow.py
--   T.CELL, T.CELLS        the Compendium's cell (4.17 yd) and an ADT's cells a side (128)
local T = WC.Travel
local byte, char, concat = string.byte, string.char, table.concat
local floor, ceil, sqrt, abs, min, max = math.floor, math.ceil, math.sqrt, math.abs, math.min, math.max

-- filled once by each walking map addon's load, which never runs again in a UI session: kept across a second run
T.Maps = T.Maps or {}
T.Game = {
	AddOnExists = function(name)
		local got, _, _, _, reason = C_AddOns.GetAddOnInfo(name)
		return got ~= nil and reason ~= "MISSING", reason
	end,
	LoadAddOn = function(name) return C_AddOns.LoadAddOn(name) end,
	Inflate = function(s)
		local ok, b = pcall(C_EncodingUtil.DecodeBase64, s)
		if not ok or not b then return nil end
		local done, out = pcall(C_EncodingUtil.DecompressString, b, Enum.CompressionMethod.Zlib)
		return done and out or nil
	end,
}

local function name(inst, part) return "WowCompanion_Walk" .. inst .. (part and "_" .. part or "") end

-- The job running (job() below), and whether work has already been done in this Background frame: a load (or an
-- unchunked inflate) cannot be cut, so in a job it begins a frame of its own (fresh()), never on top of a slice.
local running, workedFrame
local function sliceStart()
	return WC.WorkStats and WC.WorkStats.active
end
local function markWorked()
	if running then running.worked = true end
	workedFrame = sliceStart()
end
local function fresh()
	if not running then return end
	local s = sliceStart()
	while running.worked or (s and workedFrame == s) or not running.more() do
		coroutine.yield()
		s = sliceStart()
	end
end

-- A load or an inflate, counted into the trace of the plan stepping (T.Tracing): n and ms of each kind ("load",
-- "inflate")
local function counted(kind, fn, arg)
	markWorked()
	local tr = T.Tracing
	if not tr then return fn(arg) end
	local t0 = tr.clock()
	local got, why = fn(arg)
	local ms = tr.clock() - t0
	tr = tr.trace
	tr[kind .. "s"], tr[kind .. "Ms"] = (tr[kind .. "s"] or 0) + 1, (tr[kind .. "Ms"] or 0) + ms
	return got, why
end

-- One piece of a chunked (table of base64+zlib strings) or whole (string) blob: returns the joined bytes when done,
-- false when more pieces remain, or nil on corrupt data.
local function inflateStep(holder, src)
	if type(src) == "table" then
		local i = (holder.inAt or 0) + 1
		local piece = counted("inflate", T.Game.Inflate, src[i])
		if not piece then holder.inParts, holder.inAt = nil, nil return nil end
		local parts = holder.inParts
		if not parts then parts = {} holder.inParts = parts end
		parts[i] = piece
		if i < #src then holder.inAt = i return false end
		local out = concat(parts)
		holder.inParts, holder.inAt = nil, nil
		return out
	end
	fresh()
	return counted("inflate", T.Game.Inflate, src)
end

-- A pack without a content digest has session-only identity. Saving and reloading
-- the empty token cannot make an old polygon valid in a different session.
function T.Dataset(c)
	local d = T.Maps[c]
	if not d then return end
	if not d.dataset then d.dataset = {} end
	return d.dataset
end

-- Registration is authoritative. A refusal leaves the package pending, and
-- all readers share one synchronous attempt per Background frame.
local packages, loadedFrame = {}
local function load(inst, part, key)
	local id = name(inst, part)
	local function registered()
		local d = T.Maps[inst]
		return d and (not part or d.tiles[key])
	end
	fresh()
	if registered() then return true end
	local frame = sliceStart()
	if packages[id] == "loading" or frame and frame == loadedFrame then
		if running then coroutine.yield() end
		return true
	end
	if packages[id] == "corrupt" or packages[id] == "absent" then return nil end
	local exists, reason = T.Game.AddOnExists(id)
	if not exists then
		if reason and reason ~= "MISSING" then
			packages[id] = reason
			if running then coroutine.yield() end
			return true
		end
		packages[id] = "absent"
		return nil
	end
	loadedFrame, packages[id] = frame, "loading"
	local ok, why = counted("load", T.Game.LoadAddOn, id)
	packages[id] = registered() and "ready" or ok and "corrupt" or why == "MISSING" and "absent" or why or "pending"
	if running then coroutine.yield() end
	if packages[id] ~= "corrupt" and packages[id] ~= "absent" then return true end
end

function T.HasWalkMaps(inst)
	return T.Maps[inst] ~= nil or T.Game.AddOnExists(name(inst))
end

function T.WalkMaps(inst)
	local d = T.Maps[inst]
	if not d then return load(inst) end
	if d.corrupt then return nil end
	if not d.partOf then
		-- one piece (or unchunked string) a call; partOf last, so the map is whole once it is there
		if running and not running.more() then coroutine.yield() end
		if d.partOf then return d end
		local got
		if not d.fixed then
			got = inflateStep(d, d.reach)
			if got and got ~= false then d.fixed = got end
		elseif not d.dropBytes then
			got = inflateStep(d, d.drops)
			if got and #got % 8 ~= 0 then got = nil end
			if got then d.dropBytes, d.dropCount = got, #got / 8 end
		else
			got = inflateStep(d, d.parts)
			if got and #got ~= 4096 then got = nil end
			if got then d.partOf = got end
		end
		if got == nil then
			d.corrupt = true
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
	if not part then return nil end
	if d.tiles[key] then return d.tiles[key] end
	if packages[name(inst,part)] == "ready" then return nil end
	return load(inst, part, key)
end

-- the uint32 at index k (from 1) of a list of count laid as four byte planes from o
local function planes(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end
local function plane2(s, o, count, k) return byte(s, o + k) + byte(s, o + count + k) * 256 end
local function unzigzag(u) return u % 2 == 0 and u * 0.5 or -(u + 1) * 0.5 end
local BIT8 = { 1, 2, 4, 8, 16, 32, 64, 128 }
local TERRAIN_BYTES = 68098 -- 2048 vbits + 4257*2 anchors + 12384*2 row4 deltas + 16384*2 inner residuals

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
-- Proposed, for the player's approval (docs/proposals/navmesh.md): crossing points every CROSS yards of a portal;
-- a place off the mesh joined to its nearest point within OFF yards; the straightening's slide stops when no
-- crossing moves by MOVED yards, or after ROUNDS rounds
local CROSS = 8
local OFF = 3
local MOVED, ROUNDS = 1e-4, 4
local DECODE = 256 -- items an ADT's decoding takes between two askings of more()
local LSUB = 16
local LSTEP = CELLS / LSUB -- 64 cells a locate bucket (built incrementally during "polys" decoding)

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
-- into other ADTs (groups). Worked out when first asked: a polygon's neighbours (nb, ne: neighbours()) and its drops'
-- points (dropsOf()). A polygon's region is reg(A, p), read in place; each region's exits (the bound's) are collected
-- during seams, groups and exits decoding. Read in stages, a slice of DECODE items at a time by whoever asks first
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
		if type(A.src) == "table" then
			if running and not running.more() then coroutine.yield() end
			if A.stage ~= "src" then return true end
			b = inflateStep(A, A.src)
			if b == false then return true end
			A.src = nil
		else
			fresh()
			-- (another reader may have taken this stage while this one waited for its frame)
			if A.stage ~= "src" then return true end
			b = counted("inflate", T.Game.Inflate, A.src)
			A.src = nil
		end
		if not b or #b < 32 then return nil end
		local heights = u16(b, #b-1)
		if heights ~= 0 and heights ~= 33025 then return nil end
		A.endMesh = #b - 2 - (heights > 0 and TERRAIN_BYTES or 0)
		if heights > 0 then A.terrain = A.endMesh end
		local nv, np = u16(b, 1), u16(b, 3)
		local base = u32(b, 15)
		if base >= 2147483648 then base = base - 4294967296 end
		A.b, A.nv, A.np, A.nc, A.nj, A.ns, A.ng, A.ni, A.base = b, nv, np, u16(b, 5), u16(b, 7), u16(b, 9), u16(b, 11), u16(b, 13), base
		-- the drops' three lists: landing in the takeoff's region, in another region of the ADT, in another ADT
		A.nl = { u32(b, 19), u32(b, 23), u32(b, 27) }
		A.nd = A.nl[1] + A.nl[2] + A.nl[3]
		A.ov, A.ok = 30, 30 + 6 * nv
		A.of = A.ok + np
		A.oo = A.of + 2 * np
		if A.oo > A.endMesh then return nil end
		A.vx, A.vz, A.vh, A.pn, A.pw, A.pc, A.pv, A.out, A.tail = {}, {}, {}, {}, {}, {}, {}, {}, {}
		A.stage, A.at, A.x, A.z, A.y = "verts", 1, 0, 0, 0
		return true
	end
	local at, stop = A.at, A.at + DECODE - 1
	if A.stage == "verts" then
		local nv, o = A.nv, A.ov
		stop = min(stop, nv)
		local vx, vz, vh, out, tail, x, z, y = A.vx, A.vz, A.vh, A.out, A.tail, A.x, A.z, A.y
		for i = at, stop do
			x = (x + unzigzag(plane2(b, o, nv, i))) % 65536
			z = (z + unzigzag(plane2(b, o + 2 * nv, nv, i))) % 65536
			y = (y + unzigzag(plane2(b, o + 4 * nv, nv, i))) % 65536
			vx[i], vz[i], vh[i], out[i], tail[i] = x, z, A.base + y, false, false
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
		if A.os + 9 * A.ns > A.endMesh then return nil end
		local loc = {}
		for i = 1, LSUB * LSUB do loc[i] = false end
		A.loc = loc
		A.stage, A.at, A.f, A.k, A.k0 = "polys", 1, 0, 0, 0
		return true
	end
	if A.stage == "polys" then
		-- DECODE vertices of polygons a slice, building the 16 x 16 locate grid A.loc in lockstep
		local np = A.np
		local pn, pw, pv, vx, vz, loc, f, k = A.pn, A.pw, A.pv, A.vx, A.vz, A.loc, A.f, A.k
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
			local v1 = f + 1
			if v1 > A.nv then return nil end
			pv[e + 1] = v1
			local x0, x1, z0, z1 = vx[v1], vx[v1], vz[v1], vz[v1]
			for j = 2, n do
				k = k + 1
				local v = (f + plane2(b, oat, total, k)) % 65536 + 1
				if v > A.nv then return nil end
				pv[e + j] = v
				local xv, zv = vx[v], vz[v]
				if xv < x0 then x0 = xv elseif xv > x1 then x1 = xv end
				if zv < z0 then z0 = zv elseif zv > z1 then z1 = zv end
			end
			-- Fill unused slots so A.pv stays 100% dense in Lua 5.1's array part (never spills to hash on triangles)
			for j = n + 1, NVP do pv[e + j] = 0 end
			local component = plane2(b, A.oc, np, p) + 1
			if component > A.nc then return nil end
			A.pc[p] = planes(b, A.occ, A.nc, component)
			if A.pc[p] >= #A.map.fixed then return nil end
			local bx0, bx1 = max(0, floor(x0 / LSTEP)), min(LSUB - 1, floor(x1 / LSTEP))
			local bz0, bz1 = max(0, floor(z0 / LSTEP)), min(LSUB - 1, floor(z1 / LSTEP))
			for bx = bx0, bx1 do
				local row = bx * LSUB + 1
				for bz = bz0, bz1 do
					local idx = row + bz
					local bucket = loc[idx]
					if not bucket then bucket = {} loc[idx] = bucket end
					bucket[#bucket + 1] = p
				end
			end
		end
		A.f, A.k, A.k0 = f, k, k
		if stop < np then A.at = stop + 1 return true end
		A.stage, A.at, A.nxt, A.surfaced = "list", 1, {}, true
		return true
	end
	if A.stage == "list" then
		-- each vertex's edges in ascending order of polygon and edge (pack.py's paired(): edge a -> c is across the
		-- first edge c -> a), built forward into dense 1-based arrays so out/nxt/tail never spill into hash tables
		local np, pn, pv, out, nxt, tail, work = A.np, A.pn, A.pv, A.out, A.nxt, A.tail, 0
		local p = at
		while p <= np do
			if work >= DECODE then A.at = p return true end
			local n, e = pn[p], (p - 1) * NVP
			for j = 1, NVP do nxt[e + j] = false end
			for j = 1, n do
				local ej = e + j
				local a = pv[ej]
				local t = tail[a]
				if t then nxt[t] = ej else out[a] = ej end
				tail[a] = ej
			end
			work = work + n
			p = p + 1
		end
		A.tail = nil
		A.jn, A.nb, A.ne, A.paired = {}, {}, {}, {}
		A.stage, A.at = "joins", 1
		return true
	end
	if A.stage == "joins" then
		-- the edges joined otherwise than the rule: polygon * 8 + edge across, 0 none (sliced for hash-insert GC)
		local o, k, np = A.oj, A.nj, A.np
		stop = min(at + 15, k)
		for i = at, stop do
			local q, j = plane2(b, o, k, i) + 1, byte(b, o + 2 * k + i) + 1
			local r, s = plane2(b, o + 3 * k, k, i), byte(b, o + 5 * k + i) + 1
			if q > np or j > A.pn[q] or r > np then return nil end
			A.jn[(q - 1) * NVP + j] = r * 8 + (r > 0 and s or 0)
		end
		if stop < k then A.at = stop + 1 return true end
		A.stage, A.at, A.r0, A.r1, A.poly = "drops", 1, { {}, {}, {} }, { {}, {}, {} }, 0
		A.tx, A.tz, A.lx, A.lz, A.lk, A.lq, A.dj = {}, {}, {}, {}, {}, {}, {}
		return true
	end
	if A.stage == "drops" then
		-- each polygon's run in each list (r0, r1: its first and last drop), capped at 8 new hash keys a slice
		local nd = A.nd
		stop = min(stop, nd)
		local poly, list, first, made = A.poly, A.list or 1, A.first or 0, 0
		for k = at, stop do
			while k > first + A.nl[list] do first, list, poly = first + A.nl[list], list + 1, 0 end
			poly = (poly + plane2(b, A.ol[list], A.nl[list], k - first)) % 65536
			local p = poly + 1
			if p > A.np then return nil end
			local r0, r1 = A.r0[list], A.r1[list]
			if not r0[p] then r0[p] = k made = made + 1 end
			r1[p] = k
			if made >= 8 then stop = k break end
		end
		A.poly, A.list, A.first = poly, list, first
		if stop < nd then A.at = stop + 1 return true end
		A.stage, A.at, A.list, A.first = "seams", 1, nil, nil
		return true
	end
	if A.stage == "seams" then
		-- the seams over the ADT's borders, 64 rows a slice, each overlap's record on its polygon's edge (both sides
		-- pack their own) and its crossing points added to its region's exits
		local ns, o = A.ns, A.os
		if at == 1 then
			A.seam, A.slab, A.sflab, A.groups, A.glab, A.gflab, A.ip, A.ilab, A.exits, A.pts = {}, {}, {}, {}, {}, {}, {}, {}, {}, 0
		end
		local exits, pts = A.exits, A.pts
		stop = min(at + 3, ns)
		for i = at, stop do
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
			local span = cc - ca
			local slope = (hc - ha) / span
			local ok = beyondKey(A, dir)
			if not ok then return nil end
			local hk, hp = A.key, p
			if dir == 1 or dir == 3 then hk, hp = ok, q end
			local m = seamPoints(hi - lo)
			local s = { lo = lo, hi = hi, za0 = ha + slope * (lo - ca), za1 = ha + slope * (hi - ca), dir = dir,
				a = A.key, p = p, oa = ok, op = q,
				k = (((hk * 2 + (dir <= 2 and 0 or 1)) * 65536 + hp) * 1024 + lo) * 8, lab = pts, m = m }
			local list = A.seam[e + j]
			if not list then list = {} A.seam[e + j] = list end
			list[#list + 1] = s
			local ax, ay, _, bx, by = seamEnds(A, dir, s)
			local r = reg(A, p)
			local ex = exits[r]
			if not ex then ex = {} exits[r] = ex end
			local en = #ex
			local dx, dy = bx - ax, by - ay
			for c0 = 0, m - 1 do
				local f = (c0 + 0.5) / m
				local x, y = ax + dx * f, ay + dy * f
				ex[en + 1], ex[en + 2], ex[en + 3], ex[en + 4], ex[en + 5], ex[en + 6] = x, y, x, y, 1, pts + c0
				en = en + 6
			end
			pts = pts + m
		end
		A.pts = pts
		if stop < ns then A.at = stop + 1 return true end
		o = o + 9 * ns
		A.olab = o
		A.osflab = o + 2 * A.K * pts
		A.og = o + 4 * A.K * pts
		A.stage, A.at, A.gpoly = "groups", 1, 0
		return true
	end
	if A.stage == "groups" then
		-- the drop groups into other ADTs, 64 rows a slice, added to their regions' exits
		local ng, o = A.ng, A.og
		local poly, exits = A.gpoly, A.exits
		stop = min(at + 3, ng)
		for i = at, stop do
			poly = (poly + plane2(b, o, ng, i)) % 65536
			local code = byte(b, o + 3 * ng + i)
			local lk = keyAt(A.txi + floor(code / 3) - 1, A.ty + code % 3 - 1)
			local p, j = poly + 1, byte(b, o + 2 * ng + i) + 1
			local g = { p = p, j = j, lk = lk, lq = plane2(b, o + 4 * ng, ng, i) + 1,
				w = byte(b, o + 6 * ng + i), lab = i - 1 }
			if not lk or p > A.np or j > A.pn[p] then return nil end
			A.groups[i] = g
			local e = (p - 1) * NVP
			local a, c = A.pv[e + j], A.pv[e + j % A.pn[p] + 1]
			local xa, xc, ya, yc = wx(A, a), wx(A, c), wy(A, a), wy(A, c)
			local r = reg(A, p)
			local ex = exits[r]
			if not ex then ex = {} exits[r] = ex end
			local en = #ex
			ex[en + 1], ex[en + 2], ex[en + 3], ex[en + 4], ex[en + 5], ex[en + 6] =
				xa < xc and xa or xc, ya < yc and ya or yc, xa > xc and xa or xc, ya > yc and ya or yc, 2, g
		end
		A.gpoly = poly
		if stop < ng then A.at = stop + 1 return true end
		o = o + 7 * ng
		A.oglab = o
		A.ogflab = o + 2 * A.K * ng
		A.oi = o + 4 * A.K * ng
		if A.oi + 2 * (1 + A.K) * A.ni ~= A.endMesh then return nil end
		A.stage, A.at, A.v, A.gpoly = "inlands", 1, 0, nil
		return true
	end
	if A.stage == "inlands" then
		-- incoming cross-ADT landing polygons, delta-coded into a dense 1-based array
		local ni, o = A.ni, A.oi
		stop = min(stop, ni)
		local ip, v = A.ip, A.v
		for i = at, stop do
			v = (v + plane2(b, o, ni, i)) % 65536
			local q = v + 1
			if q > A.np then return nil end
			ip[i] = q
		end
		A.v = v
		if stop < ni then A.at = stop + 1 return true end
		A.oilab = o + 2 * ni
		A.stage, A.at, A.v = "labels", 1, 0
		return true
	end
	if A.stage == "labels" then
		-- seam points' backward/forward labels, drop groups' backward/forward labels, then incoming landings' forward
		-- labels: each landmark's run of differences, DECODE a slice, stored landmark-major in dense 1-based arrays
		local K, pts, ng, ni = A.K, A.pts, A.ng, A.ni
		local nS, nG, nI = K * pts, K * ng, K * ni
		local total = 2 * nS + 2 * nG + nI
		stop = min(stop, total)
		local v = A.v
		for t = at, stop do
			local lab, o, n, c = A.slab, A.olab, pts, t - 1
			if c >= nS then
				c = c - nS
				if c < nS then lab, o, n = A.sflab, A.osflab, pts
				else
					c = c - nS
					if c < nG then lab, o, n = A.glab, A.oglab, ng
					else
						c = c - nG
						if c < nG then lab, o, n = A.gflab, A.ogflab, ng
						else lab, o, n, c = A.ilab, A.oilab, ni, c - nG end
					end
				end
			end
			local i, m = floor(c / n) + 1, c % n + 1
			if m == 1 then v = 0 lab[i] = {} end
			v = (v + unzigzag(plane2(b, o + 2 * n * (i - 1), n, m))) % 65536
			lab[i][m] = v
		end
		A.v = v
		if stop < total then A.at = stop + 1 return true end
		A.stage, A.at, A.seen, A.v = "exits", 1, {}, nil
		return true
	end
	if A.stage == "exits" then
		-- the ADT's own inter-region drops added to each region's exits (capped at 4 new tables or 32 drops a slice
		-- so a pending Lua 5.1 GC sweep never runs more than a few incremental steps before more() is checked)
		local exits, nd, o = A.exits, A.nl[2], A.ol[2]
		stop = min(at + 31, nd)
		local poly, lq, seen, made = A.ep or 0, A.elq or 0, A.seen, 0
		for k = at, stop do
			local dp = plane2(b, o, nd, k)
			poly = (poly + dp) % 65536
			if k == 1 or dp ~= 0 then lq = 0 end
			lq = (lq + unzigzag(plane2(b, o + 8 * nd, nd, k))) % 65536
			local p = poly + 1
			local q = lq + 1
			local j = byte(b, o + 2 * nd + k) + 1
			if q > A.np or p > A.np or j > A.pn[p] then return nil end
			local id = ((p - 1) * NVP + j) * 65536 + q
			if not seen[id] then
				seen[id] = true
				made = made + 1
				local e = (p - 1) * NVP
				local a, c = A.pv[e + j], A.pv[e + j % A.pn[p] + 1]
				local xa, xc, ya, yc = wx(A, a), wx(A, c), wy(A, a), wy(A, c)
				local r = reg(A, p)
				local ex = exits[r]
				if not ex then ex = {} exits[r] = ex made = made + 1 end
				local en = #ex
				ex[en + 1], ex[en + 2], ex[en + 3], ex[en + 4], ex[en + 5], ex[en + 6] =
					xa < xc and xa or xc, ya < yc and ya or yc, xa > xc and xa or xc, ya > yc and ya or yc, 3, q
				if made >= 4 then stop = k break end
			end
		end
		A.ep, A.elq = poly, lq
		if stop < nd then A.at = stop + 1 return true end
		A.stage, A.seen, A.ep, A.elq = "ready", nil, nil, nil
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
			local dx, dz, lq = 0, 0, 0
			for k = k0, k1 do
				local i = k - base
				local j = byte(b, o + 2 * n + i) + 1
				local slot = byte(b, o + 3 * n + i)
				dx = dx + unzigzag(plane2(b, o + 4 * n, n, i))
				dz = dz + unzigzag(plane2(b, o + 6 * n, n, i))
				lq = (lq + unzigzag(plane2(b, o + 8 * n, n, i))) % 65536
				if j > cnt then return nil end
				local a, c = pv[e + j], pv[e + j % cnt + 1]
				local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
				local slots = max(1, ceil(sqrt(ex * ex + ez * ez) * 2 / SPACING))
				if slot >= slots then return nil end
				local t = (slot + 0.5) / slots
				local tx, tz = vx[a] + t * ex, vz[a] + t * ez
				local lx, lz = floor(tx) + dx + 0.5, floor(tz) + dz + 0.5
				local lk = keyAt(A.txi - floor(lx / CELLS), A.ty - floor(lz / CELLS))
				if not lk then return nil end
				A.tx[k], A.tz[k], A.lx[k], A.lz[k], A.lk[k], A.dj[k] = tx, tz, lx, lz, lk, j
				A.lq[k] = lq + 1
			end
		end
		base = base + n
	end
	return true
end

-- ADT key of inst's map d, read or being read, nil while not ready (each call does one slice of its reading: ask
-- again), false where the map holds none, "fail" when it cannot be read. hold: the caller's own, kept while it
-- works; without one nothing is loaded or read (a frame's look). surface: its polygons, their vertices and
-- components are enough (A.surfaced: read so far; where a place stands and on what component, T.Approach's
-- question); the rest of the reading waits for a walk that needs it
local function adt(inst, d, key, hold, surface)
	if key < 0 or key > 4095 then return false end
	local id = inst * 4096 + key
	local A = hold and hold[id] or adts[id]
	if A and A.map ~= d then A = nil end
	if A and A.stage == "fail" then return "fail" end
	if A and (A.stage == "ready" or surface and A.surfaced) then
		tick = tick + 1
		A.tick = tick
		if hold then
			hold[id] = A
			if not A.kept then keep(A) end
		end
		return A
	end
	if not hold then
		local part = d.partOf and byte(d.partOf,key+1)
		if part==0 then return false end
		if part and not d.tiles[key] then
			local state=packages[name(inst,part)]
			if state=="corrupt" or state=="absent" or state=="ready" then return "fail" end
		end
		return nil
	end
	if not A then
		local src = source(d, inst, key)
		if src == true then return nil end
		if src == false then return false end
		if not src then return "fail" end
		A = { map = d, src = src, stage = "src", id = id, key = key, inst = inst, txi = key % 64, ty = floor(key / 64), K = d.marks or 0 }
		A.x0, A.y0 = (31 - A.ty) * TILE, (31 - A.txi) * TILE
		adts[id] = A
	end
	hold[id] = A
	tick = tick + 1
	A.tick = tick
	if not A.kept then keep(A) end
	-- (the first stage's inflate is counted on its own, and may wait for a frame of its own: not timed here)
	local tr = A.stage ~= "src" and T.Tracing
	local t0 = tr and tr.clock()
	local ok = decode(A)
	if tr then tr.trace.decodeMs = (tr.trace.decodeMs or 0) + tr.clock() - t0 end
	if not ok then A.stage, A.surfaced, A.b, A.src = "fail", nil, nil, nil return "fail" end
	if surface and A.surfaced then return A end
	return nil
end

-- Point location -------------------------------------------------------------------------------------------------
-- Every ADT builds its 16 x 16 locate bucket index A.loc incrementally during "polys" decoding, so T.Locate,
-- T.Approach, T.Walk and T.Reach all query point location in O(1) without ever stalling a frame.
-- Triangle fan contact height in voxels at this point, including boundary edges.
local function holds(A, p, px, pz)
	local e, n, pv, vx, vz, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz, A.vh
	for j = 1, n do
		local a, c = pv[e + j], pv[e + j % n + 1]
		-- Recast winds its polygons so an inner point's cross product with each edge is at most 0
		if (vx[c] - vx[a]) * (pz - vz[a]) - (vz[c] - vz[a]) * (px - vx[a]) > 0 then return false end
	end
	local a = pv[e + 1]
	for t = 2, n - 1 do
		local b, c = pv[e + t], pv[e + t + 1]
		local den = (vz[b] - vz[c]) * (vx[a] - vx[c]) + (vx[c] - vx[b]) * (vz[a] - vz[c])
		if den ~= 0 then
			local l1 = ((vz[b] - vz[c]) * (px - vx[c]) + (vx[c] - vx[b]) * (pz - vz[c])) / den
			local l2 = ((vz[c] - vz[a]) * (px - vx[c]) + (vx[a] - vx[c]) * (pz - vz[c])) / den
			local l3 = ((vz[a] - vz[b]) * (px - vx[b]) + (vx[b] - vx[a]) * (pz - vz[b])) / den
			if l1 >= 0 and l2 >= 0 and l3 >= 0 then return true, l1 * vh[a] + l2 * vh[b] + l3 * vh[c] end
		end
	end
	return false
end

local function outerAt(b, o_anc, o_del, r, c)
	local g = floor(c * 0.25)
	local rem = c - g * 4
	local v = plane2(b, o_anc, 4257, r * 33 + g + 1)
	if rem > 0 then
		local base = r * 96 + g * 3
		for s = 1, rem do
			v = (v + unzigzag(plane2(b, o_del, 12384, base + s))) % 65536
		end
	end
	return v
end

-- Recast keeps the outline of a walkable region, not the bumps and
-- hollows inside it. For bare land use the ADT triangle at the contact.
-- px runs west, pz north. Each 8-by-8 cell quad has a centre and four
-- corners. The larger offset from the centre selects the opposite edge.
local function contactHeight(A, p, px, pz)
	local o = A.terrain
	if not o or A.pw[p] or px < 0 or px >= CELLS or pz < 0 or pz >= CELLS then return end
	local i, j = floor(pz / 8), floor(px / 8)
	local b = A.b
	local idx = i * 128 + j
	if floor(byte(b, o + floor(idx * 0.125) + 1) / BIT8[idx % 8 + 1]) % 2 == 0 then return end
	local o_anc = o + 2048
	local o_del = o_anc + 8514
	local o_inn = o_del + 24768
	local z00 = outerAt(b, o_anc, o_del, i, j)
	local z10 = outerAt(b, o_anc, o_del, i + 1, j)
	local z01 = outerAt(b, o_anc, o_del, i, j + 1)
	local z11 = outerAt(b, o_anc, o_del, i + 1, j + 1)
	local center = (floor((z00 + z10 + z01 + z11) * 0.25) + unzigzag(plane2(b, o_inn, 16384, idx + 1))) % 65536
	local u, v = pz / 8 - i - .5, px / 8 - j - .5
	local d, t, a, c
	if abs(u) >= abs(v) then
		d, t = abs(u), v
		if u > 0 then a, c = z10, z11 else a, c = z00, z01 end
	else
		d, t = abs(v), u
		if v > 0 then a, c = z01, z11 else a, c = z00, z10 end
	end
	return (center - 32768 + (d - t) * (a - center) + (d + t) * (c - center)) / (16 * CH)
end

-- Exact 3D convex-hull Z interval [zlo, zhi] (voxels) across all valid triangulations of convex polygon p (n >= 4).
-- On planar ramps/floors zlo == zhi == fan height; on warped WMO/over-cave polygons this removes arbitrary v1 fan bias.
local function hullBand(A, p, px, pz)
	local e, n, pv, vx, vz, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz, A.vh
	local zlo, zhi = math.huge, -math.huge
	for i = 1, n - 2 do
		local a = pv[e + i]
		local ax, az, ah = vx[a], vz[a], vh[a]
		for j = i + 1, n - 1 do
			local b = pv[e + j]
			local bx, bz, bh = vx[b], vz[b], vh[b]
			for k = j + 1, n do
				local c = pv[e + k]
				local cx, cz, ch = vx[c], vz[c], vh[c]
				local den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
				if den ~= 0 then
					local l1 = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / den
					local l2 = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / den
					local l3 = 1 - l1 - l2
					if l1 >= -1e-9 and l2 >= -1e-9 and l3 >= -1e-9 then
						local hh = l1 * ah + l2 * bh + l3 * ch
						if hh < zlo then zlo = hh end
						if hh > zhi then zhi = hh end
					end
				end
			end
		end
	end
	if zlo <= zhi then return zlo, zhi end
end

local function compatible(h, z, ze)
	return not z or abs(h * CH - z) <= CLIMB * CH + (ze or 0)
end

-- Exact geometric check that surface height g (voxels) belongs to polygon p's layer rather than a deck above/below it.
local function nearPolyZ(A, p, g, fh)
	local dz = abs(g - fh) * CH
	if dz <= 6.5 then return true end
	if dz > 20.0 then return false end
	local e, n, pv, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vh
	local vlo = vh[pv[e + 1]]
	local vhi = vlo
	for j = 2, n do
		local h = vh[pv[e + j]]
		if h < vlo then vlo = h elseif h > vhi then vhi = h end
	end
	return g >= vlo - CLIMB and g <= vhi + CLIMB
end

-- Refine one contact, never collapse stacked polygons onto one level.
local function contactsAt(A, px, pz, out, z, ze, only, measured, elevation)
	local bx = max(0, min(LSUB - 1, floor(px / LSTEP)))
	local bz = max(0, min(LSUB - 1, floor(pz / LSTEP)))
	local list = A.loc[bx * LSUB + bz + 1]
	if not list then return 0 end
	local m, level, single, height = 0
	for _, p in ipairs(list) do
		local inside, h = holds(A, p, px, pz)
		if p == measured then h = elevation end
		if inside and z and A.terrain then
			if single == nil then single, height = p, h else single = false end
		end
		if inside and (not only or only == p) and compatible(h, z, ze) then
			m = m + 1
			out[m] = p
			if level == nil then level = h elseif level ~= h then level = false end
		end
	end
	if single and (not only or only == single) then
		local ground = single ~= measured and contactHeight(A, single, px, pz)
		if ground and not nearPolyZ(A, single, ground, height) then ground = nil end
		local h = ground or height
		if compatible(h, z, ze) then
			out[1] = single
			return 1, h
		end
		if ground then return 0, nil, ground end
	end
	-- Fallback for stacked/curved WMO & covered-terrain polygons when fan height misses the true surface:
	-- (1) exact CASC contactHeight if the polygon belongs to that surface layer (within 6.5 yd of its fan height),
	-- (2) exact 3D vertex convex-hull Z-band (hullBand) for warped n >= 4 polygons without a surface height.
	if m == 0 and z then
		local tol = CLIMB * CH + (ze or 0)
		local surf
		for _, p in ipairs(list) do
			if (not only or only == p) and p ~= measured then
				local inside, fh = holds(A, p, px, pz)
				if inside then
					if not A.pw[p] and surf == nil then surf = contactHeight(A, p, px, pz) or false end
					local g = not A.pw[p] and surf
					if g and abs(g - fh) * CH <= 6.5 and compatible(g, z, ze) then
						m = m + 1
						out[m] = p
						if level == nil then level = g elseif level ~= g then level = false end
					elseif A.pn[p] >= 4 then
						local zlo, zhi = hullBand(A, p, px, pz)
						if zlo and z >= zlo * CH - tol and z <= zhi * CH + tol then
							local h = max(zlo, min(zhi, z / CH))
							m = m + 1
							out[m] = p
							if level == nil then level = h elseif level ~= h then level = false end
						end
					end
				end
			end
		end
	end
	return m, level
end
-- Match the exact surveyed endpoint. The control must resolve uniquely
-- in the same convex polygon. Never adjust another floor or nearby XY.
local surveys = {}
for _, survey in ipairs(T.Data and T.Data.surveys or {}) do
	local b = survey.stops[2]
	if b then surveys[b.x] = survey.stops end
end
local function holding(A, x, y, out, z, ze, only)
	local px,pz = (y-A.y0)/CS, (x-A.x0)/CS
	local survey = z and surveys[x]
	if survey and survey[2].c == A.inst and survey[2].y == y then
		local a, control = survey[1], {}
		if contactsAt(A,(a.y-A.y0)/CS,(a.x-A.x0)/CS,control,a.z) == 1 then
			return contactsAt(A,px,pz,out,z,ze,only,control[1],survey[2].z/CH)
		end
	end
	return contactsAt(A,px,pz,out,z,ze,only)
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
		local dx, dz = qx - px, qz - pz
		local dd = dx * dx + dz * dz
		if not best or dd < best then best, bx, bz, bh = dd, qx, qz, vh[a] + t * (vh[c] - vh[a]) end
	end
	return bx, bz, sqrt(best), bh
end
-- the point px, pz (cells) of an ADT in the cells of the one dx, dz over from it (dx along vx), where it is within OFF
-- yards of that one: the ADTs a place off the mesh is looked for in (standing, T.Load)
local function within(px, pz, dx, dz)
	local r = OFF / CS
	local qx, qz = px - dx * CELLS, pz - dz * CELLS
	if qx >= -r and qx <= CELLS + r and qz >= -r and qz <= CELLS + r then return qx, qz end
end
local function transit(p) return p.node or p.transport or p.lift end

local function failedTile(A) return A == "fail" and "unreadable" or A == false and "nowhere" or "unread" end

-- Surface references are meaningful only for their map, bake and contact point.
-- A computed boundary from Approach already lies on its edge (subject to rounding).
local function standing(get, point, out, allowEdge, candBuf, wasComp)
	local x, y, z, ze = point.x, point.y, point.z, point.ze
	local a, p = point.a, point.p
	if a or p then
		if not (a and p and point.dataset and point.dataset == T.Dataset(point.c)) then return nil, "stale surface" end
		local A = get(a)
		if not A or A == "fail" then return nil, failedTile(A) end
		if not A.pn[p] then return nil, "invalid surface" end
		if point.contacts then
			local candidates = candBuf or {}
			local n=holding(A,x,y,candidates,z,ze)
			if n~=#point.contacts then return nil,"stale surface" end
			for i=1,n do
				if candidates[i]~=point.contacts[i] or A.pc[candidates[i]]~=A.pc[p] then return nil,"invalid surface" end
				local j=(i-1)*4
				out[j+1],out[j+2],out[j+3],out[j+4]=candidates[i],a,x,y
			end
			return n
		end
		if not point.boundary then
			if z then
				if holding(A, x, y, out, z, ze, p) == 0 then return nil, "invalid surface" end
			elseif not holds(A,p,(y-A.y0)/CS,(x-A.x0)/CS) then return nil, "invalid surface" end
		end
		out[1], out[2], out[3], out[4] = p, a, x, y
		return 1
	end
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil, "nowhere" end
	local key = ty * 64 + tx
	local A = get(key)
	if A == false and not allowEdge then return nil, "no destination walking tile" end
	if not A or A == "fail" then return nil, failedTile(A) end
	local cand = candBuf or {}
	local m, level, rejectedGround = holding(A, x, y, cand, z, ze)
	if level == false then return nil, "floors", A, cand end
	if m > 0 then
		for i = 2, m do
			if A.pc[cand[i]] ~= A.pc[cand[1]] then return nil, "floors", A, cand end
		end
		for i = 0, m - 1 do out[4 * i + 1], out[4 * i + 2], out[4 * i + 3], out[4 * i + 4] = cand[i + 1], key, x, y end
		return m
	end
	if not allowEdge then return nil, "nowhere" end
	local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
	-- off the mesh: the nearest point within OFF yards, of the polygons of the ADTs it reaches.
	-- An edge on the same bare terrain that rejected this exact contact cannot outrank it (Silithus depression),
	-- while an elevated deck/balcony (> 6.5 yd above that bare ground) remains reachable. When already projecting off-mesh
	-- from `wasComp`, prefer an edge on `wasComp` over an unrelated disconnected trim polygon.
	local r = OFF / CS
	local bq, bk, bx, by, bd
	local bqS, bkS, bxS, byS, bdS
	for dx = -1, 1 do
		for dz = -1, 1 do
			local qx, qz = within(px, pz, dx, dz)
			local B = qx and A
			if B and (dx ~= 0 or dz ~= 0) then
				local k = keyAt(tx - dx, ty - dz)
				B = false
				if k then B = get(k) end
				if B == nil or B == "fail" then return nil, failedTile(B) end
			end
			if B then
				local pn, pv, vx, vz, pc = B.pn, B.pv, B.vx, B.vz, B.pc
				local qx0, qx1, qz0, qz1 = qx - r, qx + r, qz - r, qz + r
				local function consider(q)
					local e, n = (q - 1) * NVP, pn[q]
					local v1 = pv[e + 1]
					local x0, x1, z0, z1 = vx[v1], vx[v1], vz[v1], vz[v1]
					for j = 2, n do
						local v = pv[e + j]
						local xv, zv = vx[v], vz[v]
						if xv < x0 then x0 = xv elseif xv > x1 then x1 = xv end
						if zv < z0 then z0 = zv elseif zv > z1 then z1 = zv end
					end
					if x1 >= qx0 and x0 <= qx1 and z1 >= qz0 and z0 <= qz1 then
						local sx, sz, dd, h = nearestOn(B, q, qx, qz)
						if dd <= r and compatible(h, z, ze) and (not rejectedGround or abs(h - rejectedGround) * CH > 6.5) then
							if wasComp and pc[q] == wasComp then
								if not bdS or dd < bdS then
									bqS, bkS, bxS, byS, bdS = q, B.key, B.x0 + sz * CS, B.y0 + sx * CS, dd
								end
							elseif not bd or dd < bd then
								bq, bk, bx, by, bd = q, B.key, B.x0 + sz * CS, B.y0 + sx * CS, dd
							end
						end
					end
				end
				local g = B.loc
				local bx0, bx1 = max(0, floor(qx0 / LSTEP)), min(LSUB - 1, floor(qx1 / LSTEP))
				local bz0, bz1 = max(0, floor(qz0 / LSTEP)), min(LSUB - 1, floor(qz1 / LSTEP))
				for bx = bx0, bx1 do
					local row = bx * LSUB + 1
					for bz = bz0, bz1 do
						local list = g[row + bz]
						if list then
							for i = 1, #list do consider(list[i]) end
						end
					end
				end
			end
		end
	end
	if bqS then
		out[1], out[2], out[3], out[4] = bqS, bkS, bxS, byS
		return 1
	end
	if not bq then return nil, "nowhere" end
	out[1], out[2], out[3], out[4] = bq, bk, bx, by
	return 1
end

-- Moving along the surface (Detour's dtNavMeshQuery::moveAlongSurface): T.Locate's move from the place it kept, and the
-- walk's corridor's (T.Steer)
local NODES, STACK = 64, 48 -- moveAlongSurface's: the tiny node pool's size and MAX_STACK
-- polygon key (ADT * 65536 + polygon) of map c, read already: its ADT and number
local function polyAt(c, key)
	local d = T.Maps[c]
	local A = d and adt(c, d, floor(key / 65536), nil)
	if type(A) == "table" then return A, key % 65536 end
end
-- the polygons across polygon p of A's edges (Detour's links; map c's ADTs read already), into NB: key and the portal's
-- ends (ax, ay, bx, by), five a polygon -> how many
local NB = {}
local function around(c, A, p)
	local d = T.Maps[c]
	neighbours(A, p)
	local e, n, pv, m = (p - 1) * NVP, A.pn[p], A.pv, 0
	for j = 1, n do
		local q = A.nb[e + j]
		if q then
			local a, b = pv[e + j], pv[e + j % n + 1]
			NB[m + 1], NB[m + 2], NB[m + 3], NB[m + 4], NB[m + 5] = A.key * 65536 + q, wx(A, a), wy(A, a), wx(A, b), wy(A, b)
			m = m + 5
		end
		local list = A.seam[e + j]
		for i = 1, list and #list or 0 do
			local s = list[i]
			if type(adt(c, d, s.oa, nil)) == "table" then
				local ax, ay, _, bx, by = seamEnds(A, s.dir, s)
				NB[m + 1], NB[m + 2], NB[m + 3], NB[m + 4], NB[m + 5] = s.oa * 65536 + s.op, ax, ay, bx, by
				m = m + 5
			end
		end
	end
	return m / 5
end
local function segDist2(px, py, ax, ay, bx, by)
	local ex, ey = bx - ax, by - ay
	local L = ex * ex + ey * ey
	local t = L > 0 and max(0, min(1, ((px - ax) * ex + (py - ay) * ey) / L)) or 0
	local dx, dy = ax + ex * t - px, ay + ey * t - py
	return dx * dx + dy * dy, t
end
-- from polygon from of map c at x0, y0 toward x, y: breadth first through the portals within the circle on the move
-- (its middle, half its length), until polygon to, or without to the first polygon holding the point -> into VIS the
-- polygons from from to it, how many; nil when none is reached
local QK, QP, VIS = {}, {}, {}
local function moveAlong(c, from, x0, y0, x, y, to, slack)
	local cx, cy = (x0 + x) / 2, (y0 + y) / 2
	local r = sqrt((x - x0) ^ 2 + (y - y0) ^ 2) / 2 + (slack or 0.001)
	local r2 = r * r
	QK[1], QP[1] = from, 0
	local n, head, found = 1, 1, nil
	while head <= n do
		local i = head
		head = head + 1
		local key = QK[i]
		local A, p = polyAt(c, key)
		if key == to or not to and A and holds(A, p, (y - A.y0) / CS, (x - A.x0) / CS) then found = i break end
		for k = 0, A and around(c, A, p) - 1 or -1 do
			local nk = NB[5 * k + 1]
			local seen = false
			for s = 1, n do if QK[s] == nk then seen = true break end end
			if not seen and n < NODES and n - head + 1 < STACK
				and segDist2(cx, cy, NB[5 * k + 2], NB[5 * k + 3], NB[5 * k + 4], NB[5 * k + 5]) <= r2 then
				n = n + 1
				QK[n], QP[n] = nk, i
			end
		end
	end
	if not found then return nil end
	local m, i = 0, found
	while i > 0 do m, i = m + 1, QP[i] end
	for k = #VIS, m + 1, -1 do VIS[k] = nil end
	i = found
	for k = m, 1, -1 do VIS[k], i = QK[i], QP[i] end
	return m
end

local locC, locD
local function locGet(key) return adt(locC, locD, key, nil) end
local locOut, locPt, locCand = {}, {}, {}

function T.Locate(c, x, y, z, was, ze)
	local d = T.Maps[c]
	local state = packages[name(c)]
	if not d and state == "absent" then return nil, "no map" end
	if d and d.corrupt or not d and state == "corrupt" then return nil, "unreadable" end
	if not d or not d.partOf then return nil, "unread" end
	local dataset = T.Dataset(c)
	local synthZ, wasComp = false, nil
	if not z and was and not was.off and was.c == c and was.dataset == dataset then
		local A = adt(c, d, was.a, nil)
		if A and A ~= "fail" then
			wasComp = A.pc[was.p]
			local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
			-- (kept, its point the one last located on it: the next move begins there)
			if holds(A, was.p, px, pz) then
				if was.x~=x or was.y~=y then was.contacts=nil end
				was.x, was.y = x, y
				return was
			end
			-- moved along the surface from where it was last located, across the portals the move crosses (an edge, or a seam into the
			-- ADT beyond), to the first polygon holding the point: the walk's corridor moves the same way (T.Steer). (Any
			-- neighbour holding the point, polygons over each other at a vertex three share put the player on one the move
			-- never crossed into, and the corridor, moved as Detour's is, could not follow them there: planned again,
			-- Silithus, tools/arrow_follow.py --busy, 2026-12-10)
			local fromKey = was.a * 65536 + was.p
			local n = moveAlong(c, fromKey, was.x, was.y, x, y)
			if not n then n = moveAlong(c, fromKey, was.x, was.y, x, y, nil, 0.5) end
			if n then
				local key = VIS[n]
				return { c = c, dataset = dataset, a = floor(key / 65536), p = key % 65536, x = x, y = y }
			end
			-- left by an edge no portal crosses, with no height given: at was's height where it left it (taken as the only
			-- polygon holding the point, the ground under the Orgrimmar gate's deck stood the player there whenever they
			-- brushed its parapet, and the arrow sent them along the ground, 2026-12-10)
			local _, _, _, h = nearestOn(A, was.p, px, pz)
			z, synthZ = h * CH, true
		end
	elseif not z and was and was.off and was.c == c and was.dataset == dataset then
		-- Keep vertical floor lock while brushing a bridge/ramp parapet across consecutive frames
		local A = adt(c, d, was.a, nil)
		if A and A ~= "fail" then
			wasComp = A.pc[was.p]
			local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
			local _, _, _, h = nearestOn(A, was.p, px, pz)
			z, synthZ = h * CH, true
		end
	end
	locC, locD = c, d
	locPt.x, locPt.y, locPt.z, locPt.ze = x, y, z, ze
	local m, why = standing(locGet, locPt, locOut, true, locCand, wasComp)
	if not m and synthZ and why == "nowhere" then
		-- If multiple stacked floors exist here (rather than single ground under a deck), report "floors"
		-- immediately so callers can probe real height instead of stranding a frame on stale synthesized "nowhere".
		locPt.z = nil
		local m2, why2 = standing(locGet, locPt, locOut, true, locCand, wasComp)
		if not m2 and why2 == "floors" then return nil, "floors" end
	end
	if not m then return nil, why end
	local at={c=c,dataset=dataset,a=locOut[2],p=locOut[1],x=locOut[3],y=locOut[4],off=x~=locOut[3] or y~=locOut[4]}
	if m>1 and not at.off then
		at.contacts={}
		for i=1,m do at.contacts[i]=locOut[4*i-3] end
	end
	return at
end

-- one unit toward reading what T.Locate reads at world point x, y of map c (the ADT under it and those within OFF of
-- it), each kept in hold while the caller keeps hold (other readers' reads never push it out): true once T.Locate
-- there says something other than "unread"; false to ask again
function T.Load(c, x, y, hold)
	local d = T.WalkMaps(c)
	if d == true then return false end
	if not d then return true end
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	local key = keyAt(tx, ty)
	if not key then return true end
	local A = adt(c, d, key, hold)
	if A == nil then return false end
	if not A or A == "fail" then return true end
	local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
	for dx = -1, 1 do
		for dz = -1, 1 do
			local k = (dx ~= 0 or dz ~= 0) and within(px, pz, dx, dz) and keyAt(tx - dx, ty - dz)
			if k and adt(c, d, k, hold) == nil then return false end
		end
	end
	return true
end

function T.Hold(walk, hold)
	local C = walk.corridor
	if not C then return true end
	local d = T.WalkMaps(C.inst)
	if d == true then return false end
	if not d then return true end
	for _, key in ipairs(C.adts) do
		if adt(C.inst, d, key, hold) == nil then return false end
	end
	return true
end

-- The ground as the Compendium asks it (T.TileAt, T.Reach, T.GroundRead) -----------------------------------------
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
		markWorked()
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
function T.Footing(hold, walk, position)
	return job(function(J)
		while true do
			local x,y,_,c = position()
			if not c or T.Load(c,x,y,hold) and (not walk or T.Hold(walk,hold)) then return end
			J.pace()
		end
	end).resume
end
-- A of inst's map d by key, loaded and read (as far as surface asks: adt's) through J's paces; false where none;
-- nil when it cannot be read
local function need(J, inst, d, key, hold, surface)
	while true do
		local A = adt(inst, d, key, hold, surface)
		if A == "fail" then return nil end
		if A ~= nil then return A end
		J.pace()
	end
end

-- A completed read that returned nil failed. Only nonblocking reads can still be pending.
local function contacts(J, inst, d, hold, surface)
	return function(key)
		local A = need(J, inst, d, key, hold, surface)
		if A == nil then return "fail" end
		return A
	end
end

function T.Reach(inst, points)
	if not T.HasWalkMaps(inst) then return nil end
	local walk = reaching(NONE, NONE)
	walk.beyond = true
	local handle = { got = walk.got }
	local J = job(function(J)
		local d = T.WalkMaps(inst)
		while d == true do J.pace() d = T.WalkMaps(inst) end
		if not d then return nil end
		local hold = {}
		local cand = {}
		for _, p in ipairs(points) do
			local A = need(J, inst, d, select(1, T.TileAt(p.x, p.y)) or -1, hold, true)
			if A == nil then return nil end
			if A then
				local m, level = holding(A, p.x, p.y, cand, p.z, p.ze)
				local one
				if level == false then m = 0 end
				for i = 1, m do
					local c = A.pc[cand[i]]
					if one == nil then one = c elseif one ~= c then one = false end
				end
				if one and not walk.got[one] and byte(d.fixed, one + 1) == 0 then
					walk.got[one] = true
					walk.queue[#walk.queue + 1] = one
				end
			end
			J.pace()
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

-- A cell's surfaces are (signed component, height) pairs. Fixed components share tag 1;
-- other components use their id + 2. Water has the negative tag.
local function cellGround(surfaces, got)
	if #surfaces == 2 and not got then return surfaces[1] > 0 and 1 or 2, 0 end
	local heights, kind = {}, 2
	for i = 1, #surfaces, 2 do
		local tag = surfaces[i]
		if not got or abs(tag) == 1 or got[abs(tag) - 2] then
			heights[#heights + 1] = surfaces[i + 1]
			if tag > 0 then kind = 1 end
		end
	end
	if #heights == 0 then return 3, 0 end
	if #heights == 1 then return kind, 0 end
	table.sort(heights)
	local levels
	for i = 2, #heights do
		if heights[i] - heights[i - 1] > FLOOR then
			levels = levels or { heights[1] }
			levels[#levels + 1] = heights[i]
		end
	end
	return kind, min(255, floor(heights[#heights] - heights[1])), levels
end

local function groundBytes(cells, pace)
	local chunks = {}
	for i = 1, #cells, COMPENDIUM do
		chunks[#chunks + 1] = char(unpack(cells, i, i + COMPENDIUM - 1))
		pace()
	end
	return concat(chunks)
end

local function groundJob(body)
	local read = {}
	local J = job(function(J) return body(J, read) end)
	function read.Step(more)
		if not J then return read.kinds and true end
		local done, ok = J.resume(more)
		if not done then return false end
		J = nil
		return ok
	end
	return read
end

-- One surface raster per map tile. After sampling, keep packed cells and just the
-- exceptions a new reach can change. Navigation's vertices and links may be released.
local function sampleGround(inst, d, key)
	return groundJob(function(J, read)
		local A = need(J, inst, d, key, {}, true)
		if not A then d.ground[key] = nil return nil end
		local surf = {}
		local changes, work = {}, 0
		local vx, vz, vh, pv, pn = A.vx, A.vz, A.vh, A.pv, A.pn
		for p = 1, A.np do
			local c = A.pc[p]
			local component = byte(d.fixed, c + 1) > 0 and 1 or c + 2
			local tag = A.pw[p] and -component or component
			local e, n = (p - 1) * NVP, pn[p]
			local sums, counts = {}, {}
			local a = pv[e + 1]
			for t = 2, n - 1 do
				local b, cc = pv[e + t], pv[e + t + 1]
				local den = (vz[b] - vz[cc]) * (vx[a] - vx[cc]) + (vx[cc] - vx[b]) * (vz[a] - vz[cc])
				if den ~= 0 then
					local x0, x1 = min(vx[a], vx[b], vx[cc]), max(vx[a], vx[b], vx[cc])
					local z0, z1 = min(vz[a], vz[b], vz[cc]), max(vz[a], vz[b], vz[cc])
					-- the triangle's terms read once, not at every sample (the same sums in the same order:
					-- the same answers; each sample's table reads were most of an ADT's 0.36 s, 2026-12-10)
					local ax1, az1, ax2, az2 = vz[b] - vz[cc], vx[cc] - vx[b], vz[cc] - vz[a], vx[a] - vx[cc]
					local cx, cz, ha, hb, hc = vx[cc], vz[cc], vh[a], vh[b], vh[cc]
					local s0, s1 = max(ceil((z0 - 1) / 2), 0), min(floor((z1 - 1) / 2), 511)
					-- sample points at odd cells: 2s + 1
					for sx = max(ceil((x0 - 1) / 2), 0), min(floor((x1 - 1) / 2), 511) do
						local dx = 2 * sx + 1 - cx
						local p1, p2, col = ax1 * dx, ax2 * dx, floor(sx / 4) + 1
						for sz = s0, s1 do
							local dz = 2 * sz + 1 - cz
							local l1 = (p1 + az1 * dz) / den
							local l2 = (p2 + az2 * dz) / den
							local l3 = 1 - l1 - l2
							work = work + 1
							if work % COMPENDIUM == 0 then J.pace() end
							if l1 >= 0 and l2 >= 0 and l3 >= 0 then
								local cell = floor(sz / 4) * COMPENDIUM + col
								sums[cell] = (sums[cell] or 0) + (l1 * ha + l2 * hb + l3 * hc) * CH
								counts[cell] = (counts[cell] or 0) + 1
							end
						end
					end
				end
			end
			for cell, sum in pairs(sums) do
				work = work + 1
				if work % COMPENDIUM == 0 then J.pace() end
				local list = surf[cell]
				if not list then
					list = {}
					surf[cell] = list
				end
				list[#list + 1], list[#list + 2] = tag, sum / counts[cell]
			end
			work = work + 1
			if work % 64 == 0 then J.pace() end
		end
		local kinds, spread, floors = {}, {}, {}
		for cell = 1, COMPENDIUM * COMPENDIUM do
			local list = surf[cell]
			if list then
				kinds[cell], spread[cell], floors[cell] = cellGround(list)
				local component = abs(list[1])
				for i = 3, #list, 2 do
					if abs(list[i]) ~= component then changes[cell] = list break end
				end
				if not changes[cell] and component > 1 then changes[cell] = component - 2 end
			else
				kinds[cell], spread[cell] = 0, 0
			end
			if cell % COMPENDIUM == 0 then J.pace() end
		end
		read.kinds, read.spread, read.floors = groundBytes(kinds, J.pace), groundBytes(spread, J.pace), floors
		read.changes = changes
		return true
	end)
end

-- Map acquisition uses the same job discipline as sampling. An unready
-- map can be shared by requests for many cells and tiles.
local acquiring = {}
function T.GroundRead(inst, key, reach, more)
	local d = T.Maps[inst]
	if not (d and d.partOf) then
		acquiring[inst] = acquiring[inst] or job(function(J)
			local map = T.WalkMaps(inst)
			while map == true do J.pace() map = T.WalkMaps(inst) end
			return map
		end)
		local done, map = acquiring[inst].resume(more)
		if not done then return true end
		acquiring[inst] = nil
		if not map then return nil end
		d = map
	end
	d.ground = d.ground or {}
	local tile = d.ground[key]
	if not tile then
		if byte(d.partOf, key + 1) == 0 then return false end
		tile = sampleGround(inst, d, key)
		d.ground[key] = tile
	end
	if not reach then return tile end
	return groundJob(function(J, read)
		local ok = tile.Step(J.more)
		while ok == false do coroutine.yield() ok = tile.Step(J.more) end
		if not ok then return nil end
		if not next(tile.changes) then
			read.kinds, read.spread, read.floors = tile.kinds, tile.spread, tile.floors
			return true
		end
		local kinds, spread, floors = {}, {}, {}
		for cell = 1, #tile.kinds do
			local change = tile.changes[cell]
			if type(change) == "table" then
				kinds[cell], spread[cell], floors[cell] = cellGround(change, reach.got)
			elseif change and not reach.got[change] then
				kinds[cell], spread[cell] = 3, 0
			else
				kinds[cell], spread[cell], floors[cell] = byte(tile.kinds, cell), byte(tile.spread, cell), tile.floors[cell]
			end
			if cell % COMPENDIUM == 0 then J.pace() end
		end
		read.kinds, read.spread, read.floors = groundBytes(kinds, J.pace), groundBytes(spread, J.pace), floors
		return true
	end)
end

-- The walk ------------------------------------------------------------------------------------------------------
-- A point of the search is numbered 1..W.n as it is found (W.idx: its key to its number, SHARDS 1-based tables by
-- key; internal portal crossings are allocated contiguously per edge and cached in W.ebase / W.em without hashing).
-- Point fields are kept in chunked-4096 structure-of-arrays tables (1-based outer chunk b, 1-based offset o):
-- PX, PY, PZ (world), PKND (PORTAL, LANDING, START, GOAL), PA1, PP1 (and for a portal PA2, PP2: ADT keys and
-- polygons), PAUX (a portal's edge number in the lower-numbered polygon, or its seam record; a landing's drop index),
-- PG, PPAR (the point come from), PVIA (the polygon crossed to it, key * 65536 + polygon), PSHUT (closed), PH (cached
-- estimate in yards) and HPOS (current 1-based index in the open heap, nil when not open).
-- Chunking at 4,096 keeps every table small enough that Lua 5.1's array doubling and atomic table-mark never spike a
-- frame. A drop's takeoff is no point of its own: its landing is reached across the takeoff's polygon at the seconds
-- of both; a landing is its cell middle on its polygon, one point however many drops land there. Keys: a seam's
-- KIND + under 2^46, a landing's 2 * KIND + under KIND, the starts' 3 * KIND + i, the goal's 4 * KIND.
local PORTAL, LANDING, START, GOAL = 1, 3, 4, 5
local KIND = 2 ^ 48
local SHARDS = 1021
local CHUNK = 4096
local INV_CHUNK = 1 / CHUNK
local huge = math.huge

local chunkPool, heapPool, edgePool, shardPool = {}, {}, {}, {}
local MAX_POOL_CHUNKS, MAX_POOL_HEAPS, MAX_POOL_EDGES, MAX_POOL_SHARDS = 16, 6, 12, 128

local function popEdgeTable()
	local n = #edgePool
	if n > 0 then
		local t = edgePool[n]
		edgePool[n] = nil
		return t
	end
	return {}
end

local function popShardTable()
	local n = #shardPool
	if n > 0 then
		local t = shardPool[n]
		shardPool[n] = nil
		return t
	end
	return {}
end

local function ensureChunk(W, b)
	local n = #chunkPool
	if n > 0 then
		local c = chunkPool[n]
		chunkPool[n] = nil
		W.PX[b], W.PY[b], W.PZ[b], W.PKND[b] = c[1], c[2], c[3], c[4]
		W.PA1[b], W.PP1[b], W.PA2[b], W.PP2[b] = c[5], c[6], c[7], c[8]
		W.PG[b], W.PPAR[b], W.PVIA[b], W.PSHUT[b] = c[9], c[10], c[11], c[12]
		W.PAUX[b], W.PH[b], W.HPOS[b] = c[13], c[14], c[15]
		W.pace()
		return
	end
	W.PX[b], W.PY[b], W.PZ[b], W.PKND[b] = {}, {}, {}, {}
	W.pace()
	W.PA1[b], W.PP1[b], W.PA2[b], W.PP2[b] = {}, {}, {}, {}
	W.pace()
	W.PG[b], W.PPAR[b], W.PVIA[b], W.PSHUT[b] = {}, {}, {}, {}
	W.pace()
	W.PAUX[b], W.PH[b], W.HPOS[b] = {}, {}, {}
	W.pace()
end

local function releaseFrontier(W)
	if not W or W.closed then return end
	W.closed = true
	local total = W.n
	local nb = #W.PX
	for b = 1, nb do
		if #chunkPool < MAX_POOL_CHUNKS then
			local used = min(CHUNK, total - (b - 1) * CHUNK)
			local PG, PSHUT, PAUX, PH, HPOS = W.PG[b], W.PSHUT[b], W.PAUX[b], W.PH[b], W.HPOS[b]
			for i = 1, used do
				PG[i], PSHUT[i], PAUX[i], PH[i], HPOS[i] = nil, nil, nil, nil, nil
			end
			chunkPool[#chunkPool + 1] = {
				W.PX[b], W.PY[b], W.PZ[b], W.PKND[b],
				W.PA1[b], W.PP1[b], W.PA2[b], W.PP2[b],
				PG, W.PPAR[b], W.PVIA[b], PSHUT, PAUX, PH, HPOS,
			}
		end
	end
	for _, et in pairs(W.edge) do
		if #edgePool < MAX_POOL_EDGES then
			for k in pairs(et) do et[k] = nil end
			edgePool[#edgePool + 1] = et
		end
	end
	for _, st in pairs(W.idx) do
		if #shardPool < MAX_POOL_SHARDS then
			for k in pairs(st) do st[k] = nil end
			shardPool[#shardPool + 1] = st
		end
	end
	if W.heap and W.heap.release then W.heap.release() end
end

local function newPoint(W, x, y, z, kind, a1, p1, a2, p2, aux)
	local n = W.n + 1
	W.n = n
	local j = n - 1
	local b = floor(j * INV_CHUNK) + 1
	local o = n - (b - 1) * CHUNK
	if not W.PX[b] then ensureChunk(W, b) end
	W.PX[b][o], W.PY[b][o], W.PZ[b][o], W.PKND[b][o] = x, y, z, kind
	W.PA1[b][o], W.PP1[b][o], W.PA2[b][o], W.PP2[b][o], W.PAUX[b][o] = a1, p1, a2, p2, aux
	if o == 129 or o == 257 or o == 513 or o == 1025 or o == 2049 then W.pace() end
	return n
end

local function pointByKey(W, key, x, y, z, kind, a1, p1, a2, p2, aux)
	local shard = key % SHARDS + 1
	local idx = W.idx[shard]
	if not idx then idx = popShardTable() W.idx[shard] = idx end
	local n = idx[key]
	if n then return n end
	n = newPoint(W, x, y, z, kind, a1, p1, a2, p2, aux)
	idx[key] = n
	return n
end

local function getField(T, n)
	local b = floor((n - 1) * INV_CHUNK) + 1
	return T[b][n - (b - 1) * CHUNK]
end

-- The search's open points: a flat 1-based 4-ary min-heap by f (greater g first on ties) with in-place decrease-key
-- via chunked HPOS. The live frontier stays small (under 10k even on cross-continent walks), so flat 1-based SoA
-- arrays avoid paging math without risking a GC frame spike, and decrease-key eliminates stale duplicate pops.
local function makeHeap(HPOS)
	local hid, hf, hg
	local pn = #heapPool
	if pn > 0 then
		local h = heapPool[pn]
		heapPool[pn] = nil
		hid, hf, hg = h[1], h[2], h[3]
	else
		hid, hf, hg = {}, {}, {}
	end
	local H = { n = 0 }
	function H.release()
		if #heapPool < MAX_POOL_HEAPS and hid then
			heapPool[#heapPool + 1] = { hid, hf, hg }
		end
		hid, hf, hg = nil, nil, nil
	end
	function H.pushOrDec(id, f, gg)
		local j = id - 1
		local b = floor(j * INV_CHUNK) + 1
		local o = id - (b - 1) * CHUNK
		local hp = HPOS[b]
		local i = hp[o]
		if i then
			if f > hf[i] or (f == hf[i] and gg <= hg[i]) then return end
		else
			i = H.n + 1
			H.n = i
		end
		while i > 1 do
			local p = floor((i + 2) * 0.25)
			local pf = hf[p]
			if pf < f or (pf == f and (hg[p] > gg or hg[p] == gg and hid[p] < id)) then break end
			local pid = hid[p]
			hid[i], hf[i], hg[i] = pid, pf, hg[p]
			local pb = floor((pid - 1) * INV_CHUNK) + 1
			HPOS[pb][pid - (pb - 1) * CHUNK] = i
			i = p
		end
		hid[i], hf[i], hg[i] = id, f, gg
		hp[o] = i
	end
	function H.pop()
		local id, f = hid[1], hf[1]
		local b = floor((id - 1) * INV_CHUNK) + 1
		HPOS[b][id - (b - 1) * CHUNK] = nil
		local n = H.n
		local lid, lf, lg = hid[n], hf[n], hg[n]
		n = n - 1
		H.n = n
		if n == 0 then return id, f end
		local i = 1
		while true do
			local c1 = 4 * i - 2
			if c1 > n then break end
			local m, mf = c1, hf[c1]
			local c2 = c1 + 1
			if c2 <= n then
				local f2 = hf[c2]
				if f2 < mf or (f2 == mf and (hg[c2] > hg[m] or hg[c2] == hg[m] and hid[c2] < hid[m])) then m, mf = c2, f2 end
				local c3 = c1 + 2
				if c3 <= n then
					local f3 = hf[c3]
					if f3 < mf or (f3 == mf and (hg[c3] > hg[m] or hg[c3] == hg[m] and hid[c3] < hid[m])) then m, mf = c3, f3 end
					local c4 = c1 + 3
					if c4 <= n then
						local f4 = hf[c4]
						if f4 < mf or (f4 == mf and (hg[c4] > hg[m] or hg[c4] == hg[m] and hid[c4] < hid[m])) then m, mf = c4, f4 end
					end
				end
			end
			if lf < mf or (lf == mf and (lg > hg[m] or lg == hg[m] and lid < hid[m])) then break end
			local mid = hid[m]
			hid[i], hf[i], hg[i] = mid, mf, hg[m]
			local mb = floor((mid - 1) * INV_CHUNK) + 1
			HPOS[mb][mid - (mb - 1) * CHUNK] = i
			i = m
		end
		hid[i], hf[i], hg[i] = lid, lf, lg
		local lb = floor((lid - 1) * INV_CHUNK) + 1
		HPOS[lb][lid - (lb - 1) * CHUNK] = i
		return id, f
	end
	-- Re-key every open node for a new target on the same single-source search (dropping any previous GOAL node),
	-- pushing lazily at straight-line distance (PH cleared); O(H.n) bottom-up 4-ary Floyd heapify.
	function H.rekey(W, pace)
		local PX, PY, PG, PKND = W.PX, W.PY, W.PG, W.PKND
		local gx, gy, fast = W.gx, W.gy, W.fast
		local m = 0
		for i = 1, H.n do
			local id = hid[i]
			local j = id - 1
			local b = floor(j * INV_CHUNK) + 1
			local o = id - (b - 1) * CHUNK
			if PKND[b][o] == GOAL then
				HPOS[b][o] = nil
			else
				m = m + 1
				local dx, dy = gx - PX[b][o], gy - PY[b][o]
				local g = PG[b][o]
				hid[m], hf[m], hg[m] = id, g + sqrt(dx * dx + dy * dy) * fast, g
				HPOS[b][o] = m
			end
			if i % 256 == 0 then pace() end
		end
		for i = m + 1, H.n do hid[i], hf[i], hg[i] = nil, nil, nil end
		H.n = m
		for start = floor((m + 2) * 0.25), 1, -1 do
			local i = start
			local id, f, g = hid[i], hf[i], hg[i]
			while true do
				local c1 = 4 * i - 2
				if c1 > m then break end
				local k, kf = c1, hf[c1]
				local c2 = c1 + 1
				if c2 <= m then
					local f2 = hf[c2]
					if f2 < kf or (f2 == kf and (hg[c2] > hg[k] or hg[c2] == hg[k] and hid[c2] < hid[k])) then k, kf = c2, f2 end
					local c3 = c1 + 2
					if c3 <= m then
						local f3 = hf[c3]
						if f3 < kf or (f3 == kf and (hg[c3] > hg[k] or hg[c3] == hg[k] and hid[c3] < hid[k])) then k, kf = c3, f3 end
						local c4 = c1 + 3
						if c4 <= m then
							local f4 = hf[c4]
							if f4 < kf or (f4 == kf and (hg[c4] > hg[k] or hg[c4] == hg[k] and hid[c4] < hid[k])) then k, kf = c4, f4 end
						end
					end
				end
				if f < kf or (f == kf and (g > hg[k] or g == hg[k] and id < hid[k])) then break end
				local kid = hid[k]
				hid[i], hf[i], hg[i] = kid, kf, hg[k]
				local kb = floor((kid - 1) * INV_CHUNK) + 1
				HPOS[kb][kid - (kb - 1) * CHUNK] = i
				i = k
			end
			hid[i], hf[i], hg[i] = id, f, g
			local ib = floor((id - 1) * INV_CHUNK) + 1
			HPOS[ib][id - (ib - 1) * CHUNK] = i
			if start % 256 == 0 then pace() end
		end
	end
	return H
end

-- The bound (tools/nav/bound.py's relaxed graph; docs/proposals/navmesh.md): a point's estimate is the most of the
-- straight line to the goal and the least, over the exits of its region, of the yards to the exit (its box) and the
-- exit's own: a seam point's from its labels (the landmarks' differential bound, max(0, label - the goal's)), a group
-- into another ADT's its arc and its landing polygon's labels, a group into another region here its arc and the
-- landing polygon's box's estimate there; in a goal's region the yards to the goal point too. Yards, times the walk's
-- 1 / the faster speed. Consistent (each part is; the most of them too), so the first pop of the goal is the fastest.
local function boxbox(a0, b0, a1, b1, x0, y0, x1, y1)
	local dx = x0 > a1 and x0 - a1 or (a0 > x1 and a0 - x1 or 0)
	local dy = y0 > b1 and y0 - b1 or (b0 > y1 and b0 - y1 or 0)
	return sqrt(dx * dx + dy * dy)
end
-- the two-direction ALT bound from landmark-major backward blab[1..K][m] (d(u, L)) and forward flab[1..K][m] (d(L, u))
local function piLab(W, blab, flab, m)
	local K, v, cp, cf = W.K, 0, W.cp, W.cf
	for i = 1, K do
		local c = cp[i]
		if c then
			local L = blab[i][m]
			if L == UNREACHED then return huge end
			local d = L - c
			if d > v then v = d end
		end
		local f = cf[i]
		if f then
			local L = flab[i][m]
			if L ~= UNREACHED then
				local d = f - L
				if d > v then v = d end
			end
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
		local xv, zv = vx[v], vz[v]
		if xv < x0 then x0 = xv end
		if xv > x1 then x1 = xv end
		if zv < z0 then z0 = zv end
		if zv > z1 then z1 = zv end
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
	local list = A.exits[r] or NONE
	local vals, idx = {}, {}
	local nlist, ne = #list, 0
	for i = 1, nlist, 6 do
		local kind, ref = list[i + 4], list[i + 5]
		local v
		if kind == 1 then v = piLab(W, A.slab, A.sflab, ref + 1)
		elseif kind == 2 then v = ref.w + piLab(W, A.glab, A.gflab, ref.lab + 1)
		else
			local x0, y0, x1, y1 = landBox(A, ref)
			v = boxbox(list[i], list[i + 1], list[i + 2], list[i + 3], x0, y0, x1, y1) + hBox(W, A, reg(A, ref), x0, y0, x1, y1)
		end
		ne = ne + 1
		idx[ne], vals[ne] = ne, v
		if ne % 32 == 0 then W.pace() end
	end
	-- In-place heapsort on idx[1..ne] by vals[idx[k]] (O(n log n) worst-case, zero allocations, paced)
	for i = floor(ne * 0.5), 1, -1 do
		local k = i
		local id = idx[k]
		local vk = vals[id]
		while true do
			local c = k + k
			if c > ne then break end
			local cid = idx[c]
			local vc = vals[cid]
			if c < ne then
				local c2id = idx[c + 1]
				local vc2 = vals[c2id]
				if vc2 > vc then c, cid, vc = c + 1, c2id, vc2 end
			end
			if vc <= vk then break end
			idx[k] = cid
			k = c
		end
		idx[k] = id
		if i % 64 == 0 then W.pace() end
	end
	for n = ne, 2, -1 do
		local id = idx[n]
		local vk = vals[id]
		idx[n] = idx[1]
		local m = n - 1
		local k = 1
		while true do
			local c = k + k
			if c > m then break end
			local cid = idx[c]
			local vc = vals[cid]
			if c < m then
				local c2id = idx[c + 1]
				local vc2 = vals[c2id]
				if vc2 > vc then c, cid, vc = c + 1, c2id, vc2 end
			end
			if vc <= vk then break end
			idx[k] = cid
			k = c
		end
		idx[k] = id
		if n % 64 == 0 then W.pace() end
	end
	local out = {}
	local m = 0
	for n = 1, ne do
		local k = idx[n]
		local vi = vals[k]
		if vi < huge then
			local i = (k - 1) * 6 + 1
			out[m + 1], out[m + 2], out[m + 3], out[m + 4], out[m + 5] = list[i], list[i + 1], list[i + 2], list[i + 3], vi
			m = m + 5
		end
		if n % 32 == 0 then W.pace() end
	end
	per[r] = out
	W.pace()
	return out
end

-- Exact sub-tile exit filter for point queries in hBox: divides an ADT into BSUB x BSUB buckets and prunes exits
-- whose minimum possible value over the bucket exceeds the minimum worst-case value U over the bucket (exact by
-- convexity of distance to a box and the triangle inequality; docs/proposals/navmesh.md).
local BSUB = 16
local BSTEP = TILE / BSUB
local function bucketExits(W, A, r, list, bx, by)
	local rk = A.id * 65536 + r
	local bmap = W.rb[rk]
	if not bmap then bmap = {} W.rb[rk] = bmap end
	local bk = bx * BSUB + by + 1
	local sub = bmap[bk]
	if sub then return sub end
	local c0, d0 = A.x0 + bx * BSTEP, A.y0 + by * BSTEP
	local c1, d1 = c0 + BSTEP, d0 + BSTEP
	local nlist = #list
	if nlist <= 25 then bmap[bk] = list return list end
	local U = huge
	for m = 1, nlist, 5 do
		if m % 320 == 1 and m > 1 then W.pace() end
		local v = list[m + 4]
		if v >= U then break end
		local a0, b0, a1, b1 = list[m], list[m + 1], list[m + 2], list[m + 3]
		local dx0 = a0 > c0 and a0 - c0 or (c0 > a1 and c0 - a1 or 0)
		local dx1 = a0 > c1 and a0 - c1 or (c1 > a1 and c1 - a1 or 0)
		local mdx = dx0 > dx1 and dx0 or dx1
		local dy0 = b0 > d0 and b0 - d0 or (d0 > b1 and d0 - b1 or 0)
		local dy1 = b0 > d1 and b0 - d1 or (d1 > b1 and d1 - b1 or 0)
		local mdy = dy0 > dy1 and dy0 or dy1
		local cand = v + sqrt(mdx * mdx + mdy * mdy)
		if cand < U then U = cand end
	end
	local out = {}
	local k = 0
	local U2 = U + 1e-6
	for m = 1, nlist, 5 do
		if m % 320 == 1 and m > 1 then W.pace() end
		local v = list[m + 4]
		if v > U2 then break end
		local a0, b0, a1, b1 = list[m], list[m + 1], list[m + 2], list[m + 3]
		local dx = a0 > c1 and a0 - c1 or (c0 > a1 and c0 - a1 or 0)
		local dy = b0 > d1 and b0 - d1 or (d0 > b1 and d0 - b1 or 0)
		local room = U2 - v
		if dx * dx + dy * dy <= room * room then
			out[k + 1], out[k + 2], out[k + 3], out[k + 4], out[k + 5] = a0, b0, a1, b1, v
			k = k + 5
			if k % 20 == 0 then W.pace() end
		end
	end
	bmap[bk] = out
	W.pace()
	return out
end

-- the bound from a box (a point: x0 = x1, y0 = y1) in region r of A; with under, once it is known to be no more than
-- under, a value no more than under (the caller takes the most of the two)
function hBox(W, A, r, x0, y0, x1, y1, under)
	local best = huge
	local goals = W.gr[A.key]
	goals = goals and goals[r]
	if goals then
		for i = 1, #goals do
			local gp = goals[i]
			local d = boxbox(x0, y0, x1, y1, gp[1], gp[2], gp[1], gp[2])
			if d < best then best = d end
		end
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
	if x0 == x1 and y0 == y1 and #list > 25 then
		local bx = floor((x0 - A.x0) / BSTEP)
		local by = floor((y0 - A.y0) / BSTEP)
		if bx >= 0 and bx < BSUB and by >= 0 and by < BSUB then
			list = bucketExits(W, A, r, list, bx, by)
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

-- deferred estimate (yards) for a landing whose ADT was unread when first discovered; get(key) reads the ADT
local function estimate(W, b, o, get)
	local x, y = W.PX[b][o], W.PY[b][o]
	local dx, dy = W.gx - x, W.gy - y
	local h = sqrt(dx * dx + dy * dy)
	local A = get(W.PA1[b][o])
	if not A then return h end
	local v = hBox(W, A, reg(A, W.PP1[b][o]), x, y, x, y, h)
	return v > h and v or h
end

-- Fresh and reused frontiers choose the same parent on a tied goal.
local function relaxGoal(W,via,n,g)
	local b=floor((W.goal-1)*INV_CHUNK)+1
	local o=W.goal-(b-1)*CHUNK
	if W.PSHUT[b][o] then return end
	local old,polygon=W.PG[b][o],W.PVIA[b][o]
	if not old or g<old or g==old and (via<polygon or via==polygon and n<W.PPAR[b][o]) then
		W.PG[b][o],W.PPAR[b][o],W.PVIA[b][o],W.PH[b][o]=g,n,via,0
		W.heap.pushOrDec(W.goal,g,g)
	end
end

-- every point of polygon p of A, relaxed from point n (at chunk nb_n, offset no_n) at the polygon's speed;
-- self_edge is n's internal edge number when n is an internal portal crossing (skipped on non-shore edges: exact by
-- triangle inequality because n's parent on the same-speed incoming side already relaxed all crossings on self_edge).
local function expandPolygon(W, n, nb_n, no_n, A, p, self_edge)
	local wp = A.pw[p]
	local inv = wp and W.ss or W.sr
	local gn = W.PG[nb_n][no_n]
	local x, y = W.PX[nb_n][no_n], W.PY[nb_n][no_n]
	local gx, gy, fast = W.gx, W.gy, W.fast
	local via = A.key * 65536 + p
	local e, cnt, pv = (p - 1) * NVP, A.pn[p], A.pv
	local PX, PY, PG, PH, PSHUT, PPAR, PVIA = W.PX, W.PY, W.PG, W.PH, W.PSHUT, W.PPAR, W.PVIA
	local pushOrDec = W.heap.pushOrDec
	local vx, vz, vh, x0, y0 = A.vx, A.vz, A.vh, A.x0, A.y0
	local edgeMap = W.edge[A.id]
	if not edgeMap then edgeMap = popEdgeTable() W.edge[A.id] = edgeMap end
	neighbours(A, p)
	local nb, ne = A.nb, A.ne
	local reg_p = reg(A, p)
	for j = 1, cnt do
		local ej = e + j
		local q = nb[ej]
		if q then
			local edge = p < q and ej or ((q - 1) * NVP + ne[ej])
			if edge ~= self_edge or wp ~= A.pw[q] then
				local packed = edgeMap[edge]
				local id0, m
				if packed then
					m = packed % 1024
					id0 = (packed - m) / 1024
				else
					-- the crossing points along the edge as the lower-numbered polygon winds it, allocated contiguously
					local a, c = pv[ej], pv[e + j % cnt + 1]
					if q < p then a, c = c, a end
					local ax, ay = x0 + vz[a] * CS, y0 + vx[a] * CS
					local bx, by = x0 + vz[c] * CS, y0 + vx[c] * CS
					local ex, ey = bx - ax, by - ay
					m = max(1, ceil(sqrt(ex * ex + ey * ey) / CROSS))
					local ha, hd = vh[a], vh[c] - vh[a]
					id0 = W.n + 1
					local pmin, pmax = p < q and p or q, p < q and q or p
					for k = 0, m - 1 do
						local f = (k + 0.5) / m
						newPoint(W, ax + ex * f, ay + ey * f, (ha + hd * f) * CH, PORTAL, A.key, pmin, A.key, pmax, edge)
					end
					edgeMap[edge] = id0 * 1024 + m
				end
				local id1 = id0 + m - 1
				local cb = floor((id0 - 1) * INV_CHUNK) + 1
				local pxb, pyb, pgb, phb, psh, ppr, pvi = PX[cb], PY[cb], PG[cb], PH[cb], PSHUT[cb], PPAR[cb], PVIA[cb]
				local base_off = (cb - 1) * CHUNK
				for id = id0, id1 do
					local co = id - base_off
					if co > CHUNK then
						cb = cb + 1
						base_off = (cb - 1) * CHUNK
						co = id - base_off
						pxb, pyb, pgb, phb, psh, ppr, pvi = PX[cb], PY[cb], PG[cb], PH[cb], PSHUT[cb], PPAR[cb], PVIA[cb]
					end
					if id ~= n and not psh[co] then
						W.relaxed = W.relaxed + 1
						if W.relaxed % 64 == 0 then W.pace() end
						local px, py = pxb[co], pyb[co]
						local dx, dy = px - x, py - y
						local g = gn + sqrt(dx * dx + dy * dy) * inv
						local old = pgb[co]
						if not old or g < old then
							pgb[co], ppr[co], pvi[co] = g, n, via
							local h = phb[co]
							if not h then
								local hx, hy = gx - px, gy - py
								h = sqrt(hx * hx + hy * hy)
								local v = hBox(W, A, reg_p, px, py, px, py, h)
								if v > h then h = v end
								phb[co] = h
							end
							pushOrDec(id, g + h * fast, g)
						end
					end
				end
			end
		end
		local list = A.seam[ej]
		if list then
			for si = 1, #list do
				local s = list[si]
				local ax, ay, az, bx, by, bz = seamEnds(A, s.dir, s)
				local m = s.m
				local ex, ey, ez = bx - ax, by - ay, bz - az
				for k = 0, m - 1 do
					local f = (k + 0.5) / m
					local px, py = ax + ex * f, ay + ey * f
					local id = pointByKey(W, KIND + s.k + k, px, py, az + ez * f, PORTAL, s.a, s.p, s.oa, s.op)
					local cb = floor((id - 1) * INV_CHUNK) + 1
					local co = id - (cb - 1) * CHUNK
					if not W.PAUX[cb][co] then W.PAUX[cb][co] = s end
					if id ~= n and not PSHUT[cb][co] then
						W.relaxed = W.relaxed + 1
						if W.relaxed % 64 == 0 then W.pace() end
						local dx, dy = px - x, py - y
						local g = gn + sqrt(dx * dx + dy * dy) * inv
						local old = PG[cb][co]
						if not old or g < old then
							PG[cb][co], PPAR[cb][co], PVIA[cb][co] = g, n, via
							local h = PH[cb][co]
							if not h then
								local hx, hy = gx - px, gy - py
								h = sqrt(hx * hx + hy * hy)
								local v = piLab(W, A.slab, A.sflab, s.lab + k + 1)
								if v > h then h = v end
								PH[cb][co] = h
							end
							pushOrDec(id, g + h * fast, g)
						end
					end
				end
			end
		end
	end
	if W.drops and not wp and (A.r0[1][p] or A.r0[2][p] or A.r0[3][p]) then
		if not dropsOf(A, p) then error("an ADT's drops are not what they say", 0) end
		-- (a takeoff's drops are in a run: the way to it worked out once; its own ADT's, then into the others)
		local px, py, to
		local sr, hold, inst4096 = W.sr, W.hold, W.inst4096
		local txA, tzA, lxA, lzA, lkA, lqA = A.tx, A.tz, A.lx, A.lz, A.lk, A.lq
		for list = 1, 3 do
			local k0, k1 = A.r0[list][p], A.r1[list][p]
			if k0 then
				for k = k0, k1 do
					local tx, ty = x0 + tzA[k] * CS, y0 + txA[k] * CS
					if tx ~= px or ty ~= py then
						px, py = tx, ty
						local dx, dy = tx - x, ty - y
						to = sqrt(dx * dx + dy * dy) * inv
					end
					-- the landing's cell in its own ADT's frame, and its middle from there (the same point from every ADT)
					local lk, cx, cz = lkA[k], floor(lxA[k]) % CELLS, floor(lzA[k]) % CELLS
					local lx, ly = (31 - floor(lk / 64)) * TILE + (cz + 0.5) * CS, (31 - lk % 64) * TILE + (cx + 0.5) * CS
					local lq = lqA[k]
					local id = pointByKey(W, 2 * KIND + ((lk * 65536 + lq) * CELLS + cx) * CELLS + cz, lx, ly, nil, LANDING, lk, lq)
					local cb = floor((id - 1) * INV_CHUNK) + 1
					local co = id - (cb - 1) * CHUNK
					if not PSHUT[cb][co] then
						W.relaxed = W.relaxed + 1
						if W.relaxed % 64 == 0 then W.pace() end
						local ddx, ddy = lx - tx, ly - ty
						local g = gn + to + sqrt(ddx * ddx + ddy * ddy) * sr
						local old = PG[cb][co]
						if not old or g < old then
							PG[cb][co], PPAR[cb][co], PVIA[cb][co], W.PAUX[cb][co] = g, n, via, k
							local h = PH[cb][co]
							if not h then
								local hx, hy = gx - lx, gy - ly
								h = sqrt(hx * hx + hy * hy)
								-- Eager when landing ADT is already ready; stay lazy for unread ADTs (never load on relax)
								if not old then
									local B = lk == A.key and A or hold[inst4096 + lk]
									if B and B.stage == "ready" then
										local v = hBox(W, B, reg(B, lq), lx, ly, lx, ly, h)
										if v > h then h = v end
										PH[cb][co] = h
									end
								end
							end
							pushOrDec(id, g + h * fast, g)
						end
					end
				end
			end
		end
	end
	local gp = W.goals[via]
	if gp then
		W.relaxed = W.relaxed + 1
		local dx,dy=gp[1]-x,gp[2]-y
		relaxGoal(W,via,n,gn+sqrt(dx*dx+dy*dy)*inv+gp[3])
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

-- The simple stupid funnel: the corners ({ x, y, z }) from start to end through the portals pre[1..] (each { left,
-- right }) and then items[i0..i1] (each { "P", left, right, ... }; their ends { x, y, z }), into out; with marks, each
-- corner's portal's index in items at the corner's own; with stop (x to y to a path index), none past the first corner
-- it holds that is not the start itself (MIN_TARGET2 its square distance). Nothing is made: the corners are the portals'
-- own ends.
-- -> the index in items of the last corner's portal (i0 - 1 - #pre: none), and stop's index when it stopped
local MIN_TARGET2 = 0.01 ^ 2 -- (yards: Detour's findCorners prunes corners this near the start, MIN_TARGET_DIST)
local F_FROM, F_TO = { 0, 0 }, { 0, 0 }
local function tri(ax, ay, bx, by, cx, cy) return (cx - ax) * (by - ay) - (bx - ax) * (cy - ay) end
local function funnel(sx, sy, ex, ey, items, i0, i1, out, pace, marks, pre, stop)
	-- (synchronous steering calls with pace==always reuse F_FROM/F_TO with zero allocation; paced calls allocate their own)
	local FROM, TO
	if pace == always then
		F_FROM[1], F_FROM[2], F_TO[1], F_TO[2] = sx, sy, ex, ey
		FROM, TO = F_FROM, F_TO
	else
		FROM, TO = { sx, sy }, { ex, ey }
	end
	local first = i0 - (pre and #pre or 0)
	local last = i1 + 1 -- the end, as a portal of its own
	local apex, left, right = FROM, FROM, FROM
	local ai, li, ri = first - 1, first - 1, first - 1
	local i, steps = first, 0
	while i <= last do
		steps = steps + 1
		if steps % 64 == 0 then pace() end
		local l, r = TO, TO
		if i < i0 then
			local pp = pre[i - first + 1]
			l, r = pp[1], pp[2]
		elseif i <= i1 then
			l, r = items[i][2], items[i][3]
		end
		local corner
		if tri(apex[1], apex[2], right[1], right[2], r[1], r[2]) <= 0 then
			if (apex[1] == right[1] and apex[2] == right[2]) or tri(apex[1], apex[2], left[1], left[2], r[1], r[2]) > 0 then
				right, ri = r, i
			else
				corner, ai = left, li
			end
		end
		if not corner and tri(apex[1], apex[2], left[1], left[2], l[1], l[2]) >= 0 then
			if (apex[1] == left[1] and apex[2] == left[2]) or tri(apex[1], apex[2], right[1], right[2], l[1], l[2]) < 0 then
				left, li = l, i
			else
				corner, ai = right, ri
			end
		end
		if corner then
			out[#out + 1] = corner
			if marks then marks[#out] = ai end
			local s = stop and stop[corner[1]]
			s = s and s[corner[2]]
			if s and (corner[1] - sx) ^ 2 + (corner[2] - sy) ^ 2 > MIN_TARGET2 then return ai, s end
			apex, left, right, li, ri = corner, corner, corner, ai, ai
			i = ai + 1
		else
			i = i + 1
		end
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
		if it[1] == "F" then
			fixed[#fixed + 1] = { i, it[2], it[3], it[4], it[5], it[6] }
			if #fixed % 8 == 0 then pace() end
		elseif it[1] == "S" then
			local l, r, t = it[2], it[3], it[6]
			fixed[#fixed + 1] = { i, l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t, l[3] + (r[3] - l[3]) * t, false, it[4] }
			if #fixed % 8 == 0 then pace() end
		elseif i % 64 == 0 then
			pace()
		end
	end
	local f0 = fixed[1]
	pts[1] = { x = f0[2], y = f0[3], z = f0[4], speed = run, item = f0[1] }
	for k = 2, #fixed do
		local a, b = fixed[k - 1], fixed[k]
		-- what lies between two fixed points is portals
		local sp = a[1] + 1 < b[1] and items[a[1] + 1][4] or b[6] or run
		local corners, marks = {}, {}
		funnel(a[2], a[3], b[2], b[3], items, a[1] + 1, b[1] - 1, corners, pace, marks)
		local last, lastPos = a, a[1]
		for ci, c in ipairs(corners) do
			if not ((c[1] == a[2] and c[2] == a[3]) or (c[1] == b[2] and c[2] == b[3])) then
				pts[#pts + 1] = { x = c[1], y = c[2], z = c[3], speed = sp, item = a[1] + 0.5 }
				last, lastPos = { 0, c[1], c[2] }, marks[ci]
			end
			if ci % 8 == 0 then pace() end
		end
		if b[5] then
			-- a drop: where the way crosses its takeoff's piece (a point of the path when no corner of it is: the drop
			-- begins there), then the landing, reached by the drop
			local d = items[b[1] - 1]
			if lastPos ~= b[1] - 1 then
				local l, r = d[2], d[3]
				local ux, uy = r[1] - l[1], r[2] - l[2]
				local vx, vy = b[2] - last[2], b[3] - last[3]
				local den = vx * uy - vy * ux
				local f = den ~= 0 and max(0, min(1, ((l[1] - last[2]) * vy - (l[2] - last[3]) * vx) / den)) or 0.5
				pts[#pts + 1] = { x = l[1] + ux * f, y = l[2] + uy * f, z = l[3] + (r[3] - l[3]) * f, speed = sp, item = a[1] + 0.5 }
			end
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = run, drop = true, item = b[1] }
		else
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = sp, item = b[1] }
		end
		if k % 8 == 0 then pace() end
	end
	return pts
end

local function straighten(W, chain, pace)
	local run = W.run
	local items = {}
	local s = chain[1]
	local sx, sy, sz = getField(W.PX, s), getField(W.PY, s), getField(W.PZ, s)
	items[1] = { "F", W.from.x, W.from.y, sz, false, run }
	if sx ~= W.from.x or sy ~= W.from.y then items[2] = { "F", sx, sy, sz, false, run } end
	W.startItem = #items
	for idx = 2, #chain do
		local n = chain[idx]
		local via = getField(W.PVIA, n)
		local sp = W.speed(via)
		local kind = getField(W.PKND, n)
		if kind == PORTAL then
			local aux, ax, ay, az, bx, by, bz = getField(W.PAUX, n)
			if type(aux) == "table" then
				ax, ay, az, bx, by, bz = seamEnds(W.adtOf(aux.a), aux.dir, aux)
			else
				local A = W.adtOf(getField(W.PA1, n))
				local p, j = floor((aux - 1) / NVP) + 1, (aux - 1) % NVP + 1
				local a, c = A.pv[aux], A.pv[(p - 1) * NVP + j % A.pn[p] + 1]
				ax, ay, az, bx, by, bz = wx(A, a), wy(A, a), A.vh[a] * CH, wx(A, c), wy(A, c), A.vh[c] * CH
			end
			local nxt = chain[idx + 1] and getField(W.PVIA, chain[idx + 1])
			local fr = via
			local to = nxt
			if not to then
				local k1, k2 = getField(W.PA1, n) * 65536 + getField(W.PP1, n), getField(W.PA2, n) * 65536 + getField(W.PP2, n)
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
				local t0 = L2 > 0 and max(0, min(1, ((getField(W.PX, n) - left[1]) * lx + (getField(W.PY, n) - left[2]) * ly) / L2)) or 0.5
				if sf ~= st then items[#items + 1] = { "S", left, right, sf, st, t0, fr, to }
				else items[#items + 1] = { "P", left, right, sp, fr, to } end
			end
		elseif kind == LANDING then
			-- Only the sampled midpoint has a verified landing.
			local A, p, k = W.adtOf(floor(via / 65536)), via % 65536, getField(W.PAUX, n)
			local e = (p - 1) * NVP
			local a, c = A.pv[e + A.dj[k]], A.pv[e + A.dj[k] % A.pn[p] + 1]
			local ex, ez, eh = A.vx[c] - A.vx[a], A.vz[c] - A.vz[a], A.vh[c] - A.vh[a]
			local L2 = ex * ex + ez * ez
			local t = ((A.tx[k] - A.vx[a]) * ex + (A.tz[k] - A.vz[a]) * ez) / L2
			local takeoff = { A.x0 + A.tz[k]*CS, A.y0 + A.tx[k]*CS, (A.vh[a]+t*eh)*CH }
			local nx, ny = getField(W.PX, n), getField(W.PY, n)
			local land, q = W.adtOf(getField(W.PA1,n)), getField(W.PP1,n)
			local px,pz = (ny-land.y0)/CS, (nx-land.x0)/CS
			local _, h = holds(land,q,px,pz)
			if not h then h = select(4, nearestOn(land,q,px,pz)) end
			local nz = h * CH
			items[#items + 1] = { "P", takeoff, takeoff, sp, via, false, drop = true }
			items[#items + 1] = { "F", nx, ny, nz, true, run, node = idx }
		elseif kind == GOAL then
			local gp = W.goals[via]
			local nz = getField(W.PZ, n)
			if gp and (gp[1] ~= W.to.x or gp[2] ~= W.to.y) then
				items[#items + 1] = { "F", gp[1], gp[2], nz, false, sp }
				items[#items + 1] = { "F", W.to.x, W.to.y, nz, false, run }
			else
				items[#items + 1] = { "F", W.to.x, W.to.y, nz, false, sp }
			end
		end
		if idx % 4 == 0 then pace() end
	end
	local pts
	-- each round's way is kept only when no slower than the best before it (a slide is priced against corners the
	-- round before found, so a round can make the whole slower)
	local function seconds(p)
		local sum = 0
		for k = 2, #p do
			local dx, dy = p[k].x - p[k - 1].x, p[k].y - p[k - 1].y
			sum = sum + sqrt(dx * dx + dy * dy) / p[k].speed
		end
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
					local d1x, d1y = px - A.x, py - A.y
					local d2x, d2y = B.x - px, B.y - py
					return sqrt(d1x * d1x + d1y * d1y) / it[4] + sqrt(d2x * d2x + d2y * d2y) / it[5]
				end
				local lo, hi, gr = 0, 1, (sqrt(5) - 1) / 2
				for _ = 1, 40 do
					local c1, c2 = hi - gr * (hi - lo), lo + gr * (hi - lo)
					if cost(c1) < cost(c2) then hi = c2 else lo = c1 end
				end
				local t = (lo + hi) / 2
				local lx, ly = r[1] - l[1], r[2] - l[2]
				local len = sqrt(lx * lx + ly * ly)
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

-- Packed standing components for a fixed travel place (d.places[id] = { x, y, z or false, comp, ... },
-- written offline by pack.py); verified against coordinates so stale or synthetic places fall back to standing().
local function packedComps(d, p)
	if not (p and transit(p) and p.id and d and d.places) then return nil end
	local e = d.places[p.id]
	if not (e and e[1] == p.x and e[2] == p.y and e[3] == (p.z or false)) then return nil end
	local set = {}
	for i = 4, #e do set[e[i]] = true end
	return set
end

-- Relax any already-closed point on goal polygon `via` into W.goal (exact closed-set reuse when switching targets
-- on a single-source search: Koenig & Likhachev / Goldberg & Harrelson). Every closed point on `via` is a START on
-- `via`, an internal portal crossing on one of `via`'s edges, a seam crossing on one of `via`'s edges, or a closed
-- LANDING on `via`.
local function relaxClosedGoal(W, via, gp, pace)
	local key, p = floor(via / 65536), via % 65536
	local A = W.hold[W.inst4096 + key]
	if not A then return end
	local inv = A.pw[p] and W.ss or W.sr
	local PX,PY,PG,PSHUT=W.PX,W.PY,W.PG,W.PSHUT
	local gpx, gpy, gpCost = gp[1], gp[2], gp[3]
	local function tryClosed(n)
		local nb = floor((n - 1) * INV_CHUNK) + 1
		local no = n - (nb - 1) * CHUNK
		if PSHUT[nb][no] then
			local dx, dy = gpx - PX[nb][no], gpy - PY[nb][no]
			relaxGoal(W,via,n,PG[nb][no]+sqrt(dx*dx+dy*dy)*inv+gpCost)
		end
	end
	for i = 1, #W.starts do
		local n = W.starts[i]
		local nb = floor((n - 1) * INV_CHUNK) + 1
		local no = n - (nb - 1) * CHUNK
		if W.PA1[nb][no] * 65536 + W.PP1[nb][no] == via then tryClosed(n) end
	end
	neighbours(A, p)
	local e, cnt, nb, ne = (p - 1) * NVP, A.pn[p], A.nb, A.ne
	local edgeMap = W.edge[A.id]
	for j = 1, cnt do
		local ej = e + j
		local q = nb[ej]
		if q and edgeMap then
			local edge = p < q and ej or ((q - 1) * NVP + ne[ej])
			local packed = edgeMap[edge]
			if packed then
				local m = packed % 1024
				local id0 = (packed - m) / 1024
				for id = id0, id0 + m - 1 do tryClosed(id) end
			end
		end
		local list = A.seam[ej]
		if list then
			for si = 1, #list do
				local s = list[si]
				for k = 0, s.m - 1 do
					local kkey = KIND + s.k + k
					local shard = W.idx[kkey % SHARDS + 1]
					local id = shard and shard[kkey]
					if id then tryClosed(id) end
				end
			end
		end
	end
	local landed = W.closedLandings[via]
	if landed then
		for i = 1, #landed do tryClosed(landed[i]) end
	end
	pace()
end

-- A failed directed search has exhausted all drops from this exact set. Only then
-- can another target use the result. Packed and measured sources may differ.
local function connected(W, from, want, J)
	local keys = {}
	for k in pairs(from) do
		if want[k] then return true end
		keys[#keys + 1] = k
	end
	if not W.drops then return false end
	table.sort(keys)
	local key = table.concat(keys, ",")
	local d = W.d
	local cache = W.closures[d]
	if not cache or cache.dataset ~= d.dataset then
		cache = { dataset = d.dataset }
		W.closures[d] = cache
	end
	local got = cache[key]
	if got then
		for k in pairs(want) do if got[k] then return true end end
		return false
	end
	local r = reaching(from, want)
	while not reachSome(d, r, want, J.more) do coroutine.yield() end
	if not r.any then cache[key] = r.got end
	return r.any
end

local function stepWalk(W, to, walk, J, boundOnly, limit)
	if to.c ~= W.inst then walk.reason = "different maps" return end
	local d = W.d
	if not d then
		d = T.WalkMaps(W.inst)
		while d == true do J.pace() d = T.WalkMaps(W.inst) end
		if not d then walk.reason = T.NO_WALK_MAP return end
		W.d = d
	end
	if W.fromFail then walk.reason = W.fromFail return end
	local pf, pt = W.fromComps or packedComps(d, W.from), packedComps(d, to)
	if pf and pt then
		if not next(pf) or not next(pt) then walk.reason = T.NO_FOOTING return end
		if not connected(W, pf, pt, J) then walk.reason = "no way" return end
	end
	local inst, hold = W.inst, W.hold
	local function get(key) return need(J, inst, d, key, hold) end
	local contact = contacts(J, inst, d, hold)
	if not W.fromComps then
		local out = {}
		local m, why = standing(contact, W.from, out, transit(W.from))
		if not m then
			W.fromFail = why == "nowhere" and T.NO_FOOTING or why
			walk.reason = W.fromFail
			return
		end
		local fromComps = {}
		for i = 0, m - 1 do fromComps[hold[inst * 4096 + out[4 * i + 2]].pc[out[4 * i + 1]]] = true end
		W.fromStands, W.fromComps = { m = m, out = out }, fromComps
	end
	local gout = {}
	local gm, gwhy = standing(contact, to, gout, transit(to))
	if not gm then
		walk.reason = gwhy == "nowhere" and T.NO_FOOTING or gwhy
		return
	end
	-- the goal's polygons: the point on each and the seconds from it to the goal (run, off the mesh)
	local goals, want = {}, {}
	for i = 0, gm - 1 do
		local p, key, x, y = gout[4 * i + 1], gout[4 * i + 2], gout[4 * i + 3], gout[4 * i + 4]
		local dx, dy = x - to.x, y - to.y
		goals[key * 65536 + p] = { x, y, sqrt(dx * dx + dy * dy) * W.sr }
		want[hold[inst * 4096 + key].pc[p]] = true
	end
	-- the start's components lead to the goal's (the map's drops), or there is no way
	if not connected(W, W.fromComps, want, J) then walk.reason = "no way" return end
	W.to, W.gx, W.gy, W.goals = to, to.x, to.y, goals
	-- the bound: the goal's regions with their goal points, and the goal's distance to each landmark: the least over
	-- its region's exits of the way to the exit and the exit's (Goldenberg et al.'s bounds table), and of several
	-- goals the most (a way to any of them is at least its distance to the landmark less theirs at most)
	W.K, W.cp, W.gr, W.rx = d.marks or 0, {}, {}, {}
	W.cf, W.rb = {}, {}
	for gk, gp in pairs(goals) do
		local key, p = floor(gk / 65536), gk % 65536
		local r = reg(hold[inst * 4096 + key], p)
		local byKey = W.gr[key] or {}
		W.gr[key] = byKey
		byKey[r] = byKey[r] or {}
		byKey[r][#byKey[r] + 1] = gp
	end
	-- the way from a box in region r of A to each landmark, through the region's exits: a seam point's label, a group
	-- into another ADT's arc and label, a group into another region here its arc and its landing box's way (cached on
	-- immutable A); each a way of the relaxed graph, so no less than the box's distance there
	local function toMarks(A, r, x0, y0, x1, y1)
		local out = {}
		for i = 1, W.K do out[i] = huge end
		local list = A.exits[r] or NONE
		local memo = A.toMarksMemo
		if not memo then memo = {} A.toMarksMemo = memo end
		for m = 1, #list, 6 do
			local kind, ref = list[m + 4], list[m + 5]
			local d = boxbox(x0, y0, x1, y1, list[m], list[m + 1], list[m + 2], list[m + 3])
			local sub, lab, idx, add = nil, nil, 0, d
			if kind == 1 then lab, idx = A.slab, ref + 1
			elseif kind == 2 then lab, idx, add = A.glab, ref.lab + 1, d + ref.w
			else
				local q0, q1, q2, q3 = landBox(A, ref)
				sub = memo[ref]
				if not sub then
					sub = toMarks(A, reg(A, ref), q0, q1, q2, q3)
					memo[ref] = sub
				end
				add = d + boxbox(list[m], list[m + 1], list[m + 2], list[m + 3], q0, q1, q2, q3)
			end
			for i = 1, W.K do
				local L
				if sub then L = sub[i] else L = lab[i][idx] if L == UNREACHED then L = huge end end
				if add + L < out[i] then out[i] = add + L end
			end
			if m % 384 == 1 then J.pace() end
		end
		return out
	end
	-- Share a budget counter across regions and recursive calls, even short lists.
	local remaining = 32
	local function landmarkStep()
		remaining = remaining - 1
		if remaining == 0 then remaining = 32 J.pace() end
	end
	-- Incoming cross-ADT landing polygons and intra-ADT inter-region drops depend only on immutable ADT geometry A;
	-- cache on A itself (freed automatically on LRU eviction) instead of rebuilding per WalkFrom.To() call.
	local function ensureIn(A)
		local ic = A.inCross
		if ic then return ic, A.inDrop end
		ic = {}
		local idr = {}
		for idx = 1, A.ni do
			local rq = reg(A, A.ip[idx])
			local list = ic[rq]
			if not list then list = {} ic[rq] = list end
			list[#list + 1] = idx
			landmarkStep()
		end
		for rsrc, list in pairs(A.exits) do
			for m = 1, #list, 6 do
				if list[m + 4] == 3 then
					local q = list[m + 5]
					local rq = reg(A, q)
					local dl = idr[rq]
					if not dl then dl = {} idr[rq] = dl end
					-- Keep a reference to the existing exit instead of copying its box.
					local n = #dl
					dl[n+1], dl[n+2], dl[n+3], dl[n+4] = list, m, rsrc, false
				end
				landmarkStep()
			end
		end
		A.inCross, A.inDrop = ic, idr
		return ic, idr
	end
	-- lower bound on distance from each landmark to a box in region r of A, over all entries of r: its seam points,
	-- incoming cross-ADT landing polygons, and incoming intra-ADT inter-region drops (acyclic region DAG, memoized)
	local function fromMarks(A, r, x0, y0, x1, y1)
		local out = {}
		for i = 1, W.K do out[i] = huge end
		local list = A.exits[r] or NONE
		for m = 1, #list, 6 do
			if list[m + 4] == 1 then
				local ref = list[m + 5] + 1
				local d = boxbox(x0, y0, x1, y1, list[m], list[m + 1], list[m + 2], list[m + 3])
				for i = 1, W.K do
					local L = A.sflab[i][ref]
					if L ~= UNREACHED and d + L < out[i] then out[i] = d + L end
				end
			end
			landmarkStep()
		end
		local ic, idr = ensureIn(A)
		local cList = ic[r]
		if cList then
			for k = 1, #cList do
				local idx = cList[k]
				local q0, q1, q2, q3 = landBox(A, A.ip[idx])
				local d = boxbox(x0, y0, x1, y1, q0, q1, q2, q3)
				for i = 1, W.K do
					local L = A.ilab[i][idx]
					if L ~= UNREACHED and d + L < out[i] then out[i] = d + L end
				end
				landmarkStep()
			end
		end
		local dList = idr[r]
		if dList then
			for k = 1, #dList, 4 do
				landmarkStep()
				local dr, m, sub = dList[k], dList[k+1], dList[k+3]
				if not sub then
					sub = fromMarks(A, dList[k+2], dr[m], dr[m+1], dr[m+2], dr[m+3])
					dList[k+3] = sub
				end
				local q0, q1, q2, q3 = landBox(A, dr[m+5])
				local add = boxbox(dr[m], dr[m+1], dr[m+2], dr[m+3], q0, q1, q2, q3) + boxbox(q0, q1, q2, q3, x0, y0, x1, y1)
				for i = 1, W.K do
					local L = sub[i]
					if L < huge and add + L < out[i] then out[i] = add + L end
				end
			end
		end
		return out
	end
	if W.K > 0 then
		local most, least = {}, {}
		for i = 1, W.K do most[i], least[i] = 0, huge end
		for key, byKey in pairs(W.gr) do
			local A = hold[inst * 4096 + key]
			for r, gps in pairs(byKey) do
				for _, gp in ipairs(gps) do
					local toM = toMarks(A, r, gp[1], gp[2], gp[1], gp[2])
					local frM = fromMarks(A, r, gp[1], gp[2], gp[1], gp[2])
					for i = 1, W.K do
						if toM[i] > most[i] then most[i] = toM[i] end
						if frM[i] < least[i] then least[i] = frM[i] end
					end
				end
			end
		end
		for i = 1, W.K do
			if most[i] < huge then W.cp[i] = most[i] end
			if least[i] < huge then W.cf[i] = least[i] end
		end
	end
	if boundOnly then
		local s = W.fromStands
		local minF
		for i = 0, s.m - 1 do
			local p, key, x, y = s.out[4 * i + 1], s.out[4 * i + 2], s.out[4 * i + 3], s.out[4 * i + 4]
			local dx, dy = x - W.from.x, y - W.from.y
			local g = sqrt(dx * dx + dy * dy) * W.sr
			local hx, hy = W.gx - x, W.gy - y
			local h = sqrt(hx * hx + hy * hy)
			local A = hold[W.inst4096 + key]
			local v = hBox(W, A, reg(A, p), x, y, x, y, h)
			if v > h then h = v end
			local f = g + h * W.fast
			if not minF or f < minF then minF = f end
		end
		walk.bound = minF
		return
	end
	W.goalSeq = W.goalSeq + 1
	W.goal = pointByKey(W, 4 * KIND + W.goalSeq, to.x, to.y, to.z, GOAL)
	local heap = W.heap
	local pop, pushOrDec = heap.pop, heap.pushOrDec
	if not W.ready then
		local s = W.fromStands
		for i = 0, s.m - 1 do
			local p, key, x, y = s.out[4 * i + 1], s.out[4 * i + 2], s.out[4 * i + 3], s.out[4 * i + 4]
			local n = pointByKey(W, 3 * KIND + i, x, y, W.from.z, START, key, p)
			W.starts[#W.starts + 1] = n
			local b = floor((n - 1) * INV_CHUNK) + 1
			local o = n - (b - 1) * CHUNK
			local dx, dy = x - W.from.x, y - W.from.y
			local g = sqrt(dx * dx + dy * dy) * W.sr
			W.PG[b][o], W.PPAR[b][o] = g, 0
			local hx, hy = W.gx - x, W.gy - y
			local h = sqrt(hx * hx + hy * hy)
			local A = hold[W.inst4096 + key]
			local v = hBox(W, A, reg(A, p), x, y, x, y, h)
			if v > h then h = v end
			W.PH[b][o] = h
			pushOrDec(n, g + h * W.fast, g)
		end
		W.ready = true
	else
		for b = 1, #W.PX do W.PH[b] = {} end
		heap.rekey(W, J.pace)
		for gk, gp in pairs(goals) do
			relaxClosedGoal(W, gk, gp, J.pace)
		end
	end
	local PSHUT, PH, PG, PKND, PA1, PP1, PA2, PP2, PAUX, PVIA =
		W.PSHUT, W.PH, W.PG, W.PKND, W.PA1, W.PP1, W.PA2, W.PP2, W.PAUX, W.PVIA
	local fast, goal, pops = W.fast, W.goal, 0
	while heap.n > 0 do
		local n, f = pop()
		pops = pops + 1
		if pops % 64 == 0 then J.pace() end
		local b = floor((n - 1) * INV_CHUNK) + 1
		local o = n - (b - 1) * CHUNK
		-- Open nodes without a cached bound (unread cross-ADT landings, or re-keyed frontier nodes) compute their bound on first pop
		local h = PH[b][o]
		local due = true
		if not h then
			h = estimate(W, b, o, get)
			PH[b][o] = h
			local f2 = PG[b][o] + h * fast
			if f2 > f then pushOrDec(n, f2, PG[b][o]) due = false end
		end
		if due then
			if limit and f > limit and n ~= goal then
				pushOrDec(n, f, PG[b][o])
				walk.cutoff = f
				return
			end
			PSHUT[b][o] = true
			if n == goal then break end
			walk.expanded = walk.expanded + 1
			local kind = PKND[b][o]
			if kind == PORTAL then
				local via = PVIA[b][o]
				local aux = PAUX[b][o]
				local self_edge = type(aux) == "number" and aux or nil
				-- Skip the incoming polygon: its parent already relaxed every point of it directly (triangle inequality)
				local a1, p1 = PA1[b][o], PP1[b][o]
				if a1 * 65536 + p1 ~= via then
					local A1 = get(a1)
					if A1 == nil then walk.reason = "unreadable" return end
					if A1 then expandPolygon(W, n, b, o, A1, p1, self_edge) end
				end
				local a2, p2 = PA2[b][o], PP2[b][o]
				if a2 * 65536 + p2 ~= via then
					local A2 = get(a2)
					if A2 == nil then walk.reason = "unreadable" return end
					if A2 then expandPolygon(W, n, b, o, A2, p2, self_edge) end
				end
			else
				local a1, p1 = PA1[b][o], PP1[b][o]
				if kind == LANDING then
					local via = a1 * 65536 + p1
					local list = W.closedLandings[via]
					if not list then list = {} W.closedLandings[via] = list end
					list[#list + 1] = n
				end
				local A1 = get(a1)
				if A1 == nil then walk.reason = "unreadable" return end
				if A1 then expandPolygon(W, n, b, o, A1, p1, nil) end
			end
			J.pace()
		end
	end
	if not getField(PSHUT, goal) then walk.reason = "no way" return end
	local back, n = {}, goal
	while n ~= 0 do
		back[#back + 1] = n
		n = getField(W.PPAR, n)
		if #back % 1024 == 0 then J.pace() end
	end
	local chain = {}
	for i = #back, 1, -1 do chain[#chain + 1] = back[i] end
	walk.searched = getField(PG, goal)
	local pts, items = straighten(W, chain, J.pace)
	local seconds, path = 0, {}
	for i, p in ipairs(pts) do
		local q = { x = p.x, y = p.y, z = p.z }
		if i > 1 then
			local a = pts[i - 1]
			local dx, dy = p.x - a.x, p.y - a.y
			local len = sqrt(dx * dx + dy * dy)
			seconds = seconds + len / p.speed
			if p.drop then q.drop = true walk.drops = walk.drops + 1
			elseif p.speed == W.swim and W.swim ~= W.run then q.swim = len end
		end
		path[i] = q
		if i % 8 == 0 then J.pace() end
	end
	-- the corridor: the polygons crossed in order (cells: { key * 65536 + polygon, the item it is entered at }), the
	-- items, and each fixed item's point in the path
	local cells, at = { { getField(PA1, chain[1]) * 65536 + getField(PP1, chain[1]), W.startItem } }, {}
	for i, it in ipairs(items) do
		-- (a takeoff's portal enters no cell: the landing's is the landing's own, the next stretch's start)
		if (it[1] == "P" and not it.drop) or it[1] == "S" then cells[#cells + 1] = { it[#it], i }
		elseif it[1] == "F" and it[5] then
			local n = chain[it.node]
			cells[#cells + 1] = { getField(PA1, n) * 65536 + getField(PP1, n), i }
		end
		if i % 8 == 0 then J.pace() end
	end
	-- (corner: by stretch, its end's item, each point of the path in it by x and y to its index)
	local cum, corner = { 0 }, {}
	for k, pt in ipairs(pts) do
		if pt.item == floor(pt.item) then at[pt.item] = k end
		if k > 1 then
			local dx, dy = pt.x - pts[k - 1].x, pt.y - pts[k - 1].y
			cum[k] = cum[k - 1] + sqrt(dx * dx + dy * dy)
		end
		if k % 64 == 0 then J.pace() end
	end
	-- (adts: the ADTs its cells lie in, each once)
	local adts, seenKey = {}, {}
	for _, cell in ipairs(cells) do
		local key = floor(cell[1] / 65536)
		if not seenKey[key] then seenKey[key], adts[#adts + 1] = true, key end
	end
	local stretch
	for k = #pts, 1, -1 do
		local pt = pts[k]
		if pt.item == floor(pt.item) then stretch = {} corner[pt.item] = stretch end
		stretch[pt.x] = stretch[pt.x] or {}
		stretch[pt.x][pt.y] = k
		if k % 8 == 0 then J.pace() end
	end
	if d ~= T.Maps[inst] then walk.reason = "stale surface" return end
	local last = getField(W.PVIA, goal)
	local first = chain[1]
	walk.seconds, walk.path = seconds, path
	walk.startpoint = { c=inst, dataset=T.Dataset(inst), a=getField(PA1, first), p=getField(PP1, first), x=W.from.x, y=W.from.y }
	walk.endpoint = { c=inst, dataset=T.Dataset(inst), a=floor(last / 65536), p=last % 65536, x=to.x, y=to.y }
	walk.corridor = { cells = cells, items = items, at = at, cum = cum, corner = corner, inst = inst,
		run = W.run, swim = W.swim, adts = adts }
end

-- Reusable single-source multi-target search: S = T.WalkFrom(from, speeds); S.To(to) returns a walk job that reuses
-- the exact closed shortest-path tree and re-keys the open frontier across sequential targets from `from`.
local function frontier(from, speeds, closures, drops)
	local HPOS = {}
	local W = { inst = from.c, inst4096 = from.c * 4096, from = from, drops = drops,
		run = speeds.run, swim = speeds.swim, sr = 1 / speeds.run, ss = 1 / speeds.swim,
		fast = 1 / max(speeds.run, speeds.swim),
		heap = makeHeap(HPOS), idx = {}, n = 0, hold = {}, closures = closures or {},
		PX = {}, PY = {}, PZ = {}, PKND = {}, PA1 = {}, PP1 = {}, PA2 = {}, PP2 = {},
		PG = {}, PPAR = {}, PVIA = {}, PSHUT = {}, PAUX = {}, PH = {}, HPOS = HPOS,
		edge = {}, starts = {}, closedLandings = {}, goalSeq = 0 }
	W.adtOf = function(key) return W.hold[W.inst4096 + key] end
	W.speed = function(via)
		if not via then return W.run end
		local A = W.hold[W.inst4096 + floor(via / 65536)]
		return A and A.pw[via % 65536] and W.swim or W.run
	end
	return W
end

-- Components are exactly the portal and seam closure. Keep the level
-- frontier separate from the one that also explores one-way descents.
function T.WalkFrom(from, speeds, closures, policy)
	local S, sources = {}, {}
	local function search(mode,to,walk,J,boundOnly,limit)
		local W = sources[mode]
		if not W then
			W = frontier(from,speeds,closures,mode=="fastest")
			sources[mode] = W
		end
		W.pace, W.relaxed = J.pace, 0
		stepWalk(W,to,walk,J,boundOnly,limit)
	end
	function S.To(to, boundOnly, limit)
		local walk = { expanded = 0, drops = 0 }
		local J = job(function(J)
			if S.busy then error("WalkFrom: concurrent target search", 0) end
			S.busy = true
			search(policy or "level",to,walk,J,boundOnly,limit)
			if not policy and walk.reason=="no way" then
				walk.reason = nil
				search("fastest",to,walk,J,boundOnly,limit)
			end
			S.busy = false
		end)
		function walk.Step(more)
			if walk.done then return true end
			local done = J.resume(more)
			if done then walk.done, J = true, nil end
			return done
		end
		return walk
	end
	function S.Close()
		if sources then
			for _, W in pairs(sources) do releaseFrontier(W) end
			sources = nil
		end
	end
	return S
end

function T.Walk(from, to, speeds)
	return T.WalkFrom(from, speeds).To(to)
end

-- The arrow on a walk's corridor ---------------------------------------------------------------------------------
-- T.Sight(c, at, x, y, tx, ty, res) -> whether the straight line from world point x, y on place at (T.Locate's) to tx,
-- ty lies on the mesh: polygon after polygon, each the one across the edge the line leaves the last by (an edge two
-- share, or a seam's overlap holding the crossing), all ground or all water as at's is (one speed, so the line is the
-- fastest between its ends); when clear, returns true, 1 and the final tile and polygon;
-- when not, false and the fraction of the line before what stops it. Detour's
-- dtNavMeshQuery::raycast: with res (a list, empty), the polygons the line crosses into it (keys ADT * 65536 +
-- polygon, at's first), at most RES of them, as raycast's path. Only ADTs read already (a frame's read): one not read
-- is no sight. Nothing is made.
local seen = {} -- the polygons of a run of crossings that made no way along the line (through a vertex several share)
-- (a point counts as on an edge's line within 1e-6 cells of it (ON2 its square): the rounding of world points carried through cells, far
-- under the mesh's own cell, so that a line along a wall, from a corner of it to the next, stays on the mesh)
local ON2 = 1e-12
local RES = 32 -- polygons a ray's path holds (Detour's optimizePathVisibility and optimizePathTopology: MAX_RES)
function T.Sight(c, at, x, y, tx, ty, res)
	if at.c ~= c or at.dataset ~= T.Dataset(c) then return false, 0 end
	local d = T.Maps[c]
	local A = d and adt(c, d, at.a, nil)
	if type(A) ~= "table" then return false, 0 end
	local p, t, run = at.p, 0, 0
	if res then res[1] = at.a * 65536 + p end
	local water = A.pw[p]
	while true do
		local sx, sz = (y - A.y0) / CS, (x - A.x0) / CS
		local fx, fz = (ty - A.y0) / CS, (tx - A.x0) / CS
		local e, n, pv, vx, vz = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz
		-- where the line leaves the polygon: of the edges whose outside its end is in, the crossing nearest its start
		-- (each edge's side: at most 0 inside, Recast's winding); none: it ends inside
		local out, jo = 1, nil
		for j = 1, n do
			local a, b = pv[e + j], pv[e + j % n + 1]
			local ex, ez = vx[b] - vx[a], vz[b] - vz[a]
			local ne = ex * (fz - vz[a]) - ez * (fx - vx[a])
			if ne > 0 and ne * ne > ON2 * (ex * ex + ez * ez) then
				local ns = ex * (sz - vz[a]) - ez * (sx - vx[a])
				local f = ns < 0 and ns / (ns - ne) or 0
				if f < out then out, jo = f, j end
			end
		end
		if not jo then return true, 1, A.key, p end
		local dx, dz = fx - sx, fz - sz
		neighbours(A, p)
		local B, q = A, A.nb[e + jo]
		if not q then
			local list = A.seam[e + jo]
			for i = 1, list and #list or 0 do
				local sm = list[i]
				local along = sm.dir <= 2 and sz + out * dz or sx + out * dx
				if along >= sm.lo and along <= sm.hi then
					local O = adt(c, d, sm.oa, nil)
					if type(O) == "table" then B, q = O, sm.op end
					break
				end
			end
		end
		if not q or B.pw[q] ~= water then return false, out end
		if res and #res < RES then res[#res + 1] = B.key * 65536 + q end
		if out > t then
			t, run = out, 0
		else
			-- no way made along the line (it crosses at a vertex): a polygon met twice in such a run is a loop round it
			local key = B.key * 65536 + q
			for i = 1, run do if seen[i] == key then return false, out end end
			run = run + 1
			seen[run] = key
		end
		A, p = B, q
	end
end

-- T.Steer(walk, at, x, y) -> where a body at world point x, y on place at (T.Locate's) goes next along the walk:
-- the needle's point, the yards from there to the end of the stretch it is in (a takeoff's landing, a shore crossing,
-- the goal), whether the stretch is swum, the path index of the stretch's end, the path index the way goes on from
-- after the corners (the line's: path[mk + 1] on), and the corners (a list of { x, y }, the needle's point first;
-- Steer's own, read before the next call); nil when the corridor cannot be followed to the player (planned again).
-- The walk's corridor is Detour's dtPathCorridor (recastnavigation's DetourCrowd/Source/DetourPathCorridor.cpp, zlib):
-- a list of polygons from the one the player stands on to the goal's, kept as the polygons the player has been led
-- through off the plan's own (front, theirs first) and the plan's cells from ci on; the position it was last moved to
-- (x, y). Each call, as Detour's crowd does for an agent (dtCrowd::update):
--   movePosition: the corridor's start moved along the surface to the player (moveAlongSurface: breadth first from its
--     first polygon through portals near the move, until the polygon T.Locate stands them on: our dtPointInPolygon,
--     floors told apart) and the polygons crossed merged into its front (dtMergeCorridorStartMoved): cutting a corner
--     or drifting off the plan's polygons keeps it from the player, no plan. When the move finds no way there and the
--     player stands on, or near, the landing of the corridor's next drop, the corridor goes on from that landing
--     (moveOverOffmeshConnection); else it cannot be followed: a fall elsewhere, another floor, a teleport;
--   optimizePathTopology, whenever the move took the player onto a polygon off the corridor: a search of ITER
--     expansions from the player's polygon toward the goal, the corridor's front cut to the furthest of its polygons the
--     search touched (finalizeSlicedFindPathPartial, dtMergeCorridorStartShortcut). (Detour's crowd runs it every
--     OPT_TIME_THR 0.5 s, one agent an update; its own words: "The more inaccurate the agent movement, the more
--     beneficial this function becomes. Simply adjust the frequency of the call to match the needs to the agent." A
--     player is not steered by the corridor at all: on the timer the needle pointed back through the portal just crossed
--     for up to half a second each time a cut corner took them off the plan's polygons, tools/arrow_follow.py --cut. Run
--     at every polygon the player entered, its search by the portals' middles bent corridors the visibility ray had made
--     straight, and the needle went to corners beside a player riding the straight line, Durotar's coast);
--   findCorners: the funnel from the player through the front's portals and then the stretch's (findStraightPath), to
--     the first corner that is a point of the path (the rest of the stretch is the path's own: a fastest way's suffix
--     from one of its corners is the fastest from there) or the stretch's end; corners at the player pruned;
--   optimizePathVisibility: a ray (T.Sight) from the player toward the second corner, RANGE yards long; clear, the
--     corridor's front cut to the furthest of its polygons the ray crossed (dtMergeCorridorStartShortcut), and the
--     corners found again (Detour's crowd steers by the corners found before; the needle shows the corridor as it is).
-- A stretch that ends at a drop's landing crosses the takeoff's piece of edge as a portal, so the needle aims over the
-- edge at the landing wherever the line crosses the piece.
local RADIUS = 0.3056 -- yards: the body's (tools/nav/bake.py's RADIUS, CreatureModelData's CollisionWidth / 2)
local RANGE = 30 * RADIUS -- yards: pathOptimizationRange as Detour sets it (RecastDemo's Tool_Crowd.cpp: radius * 30)
local ITER = 32 -- optimizePathTopology's MAX_ITER
local H_SCALE = 0.999 -- dtNavMeshQuery's: the search's estimate scaled under the true distance
local function clear(t) for n = #t, 1, -1 do t[n] = nil end end

-- the corridor's path (Detour's m_path): front[1 ..], then cells[ci ..]; the furthest place in it of polygon key, or nil
local function placeOf(C, key)
	local idx = C.index[key]
	local c = idx and idx[#idx]
	if c and c >= C.ci then return #C.front + c - C.ci + 1 end
	local f = C.front
	for i = #f, 1, -1 do if f[i] == key then return i end end
end
-- the furthest polygon of the path among v[1 .. n]: its place in the path and in v (the least of v's, as Detour's)
local function furthest(C, v, n)
	local fp, fv
	for j = 1, n do
		local i = placeOf(C, v[j])
		if i and (not fp or i > fp) then fp, fv = i, j end
	end
	return fp, fv
end
-- the path from place fp on, after the polygons given (the new front), as the corridor
local function rejoin(C, fp, front)
	local nf = #C.front
	if fp > nf then
		C.ci = C.ci + fp - nf - 1
	else
		for i = fp, nf do front[#front + 1] = C.front[i] end
	end
	C.front, C.pre = front, nil
end
-- dtMergeCorridorStartMoved: the polygons moved through, the player's first, in place of the path up to the furthest
-- of them in it -> true when the player's polygon is none of the path's (the move left the corridor)
local function mergeMoved(C, v, n)
	local fp, fv = furthest(C, v, n)
	if not fp or fp == 1 and fv == n then return end
	local front = {}
	for k = n, fv + 1, -1 do front[#front + 1] = v[k] end
	rejoin(C, fp, front)
	return fv < n
end
-- dtMergeCorridorStartShortcut: v (from the corridor's first polygon) in place of the path up to the furthest of
-- them in it; returns without allocating when v already matches the corridor prefix up to fp.
local function mergeShortcut(C, v, n)
	local fp, fv = furthest(C, v, n)
	if not fp or fv <= 1 then return end
	if fv == fp then
		local nf, same = #C.front, true
		for k = 1, fv - 1 do
			local cur = k <= nf and C.front[k] or C.cells[C.ci + k - nf - 1][1]
			if cur ~= v[k] then same = false break end
		end
		if same then return end
	end
	local front = {}
	for k = 1, fv - 1 do front[#front + 1] = v[k] end
	rejoin(C, fp, front)
end

-- the front's portals ({ left, right } a polygon, into the next or the plan's cell ci), oriented as straighten's (by
-- the way from one polygon's middle to the next's); nil when one is not read
local function portalsOf(C)
	if C.pre then return C.pre end
	local pre, front = {}, C.front
	for i = 1, #front do
		local from, to = front[i], front[i + 1] or C.cells[C.ci][1]
		local A, p = polyAt(C.inst, from)
		local B, q = polyAt(C.inst, to)
		if not (A and B) then return nil end
		local m = around(C.inst, A, p)
		local pa, pb
		for k = 0, m - 1 do
			if NB[5 * k + 1] == to then pa, pb = { NB[5 * k + 2], NB[5 * k + 3] }, { NB[5 * k + 4], NB[5 * k + 5] } break end
		end
		if not pa then return nil end
		local cfx, cfy = centroid(A, p)
		local ctx, cty = centroid(B, q)
		local dx, dy = ctx - cfx, cty - cfy
		local mx, my = (pa[1] + pb[1]) / 2, (pa[2] + pb[2]) / 2
		if dx * (pa[2] - my) - dy * (pa[1] - mx) <= 0 then pa, pb = pb, pa end
		pre[i] = { pa, pb }
	end
	C.pre = pre
	return pre
end

-- optimizePathTopology: dtNavMeshQuery's sliced A* (initSlicedFindPath, updateSlicedFindPath) from the corridor's first
-- polygon at x, y toward its last at the goal, ITER expansions; its nodes at the portals' middles (getEdgeMidPoint),
-- costs their distances; then the way to the furthest polygon of the corridor it touched (finalizeSlicedFindPathPartial)
-- merged (dtMergeCorridorStartShortcut)
local AK, AP, AC, AT, AX, AY, AF, AI, RESV = {}, {}, {}, {}, {}, {}, {}, {}, {}
local OPEN, SHUT = 1, 2
local function topology(C, x, y)
	local cells = C.cells
	if #C.front + #cells - C.ci + 1 < 3 then return end
	local endKey, gx, gy = cells[#cells][1], C.gx, C.gy
	local n = 1
	AK[1], AP[1], AC[1], AX[1], AY[1], AF[1] = C.front[1] or cells[C.ci][1], 0, 0, x, y, OPEN
	AT[1] = sqrt((x - gx) ^ 2 + (y - gy) ^ 2) * H_SCALE
	AI[AK[1]] = 1
	for _ = 1, ITER do
		local best
		for i = 1, n do
			if AF[i] == OPEN and (not best or AT[i] < AT[best]) then best = i end
		end
		if not best then break end
		AF[best] = SHUT
		local key = AK[best]
		if key == endKey then break end
		local A, p = polyAt(C.inst, key)
		local parent = AP[best] > 0 and AK[AP[best]]
		for k = 0, A and around(C.inst, A, p) - 1 or -1 do
			local nk = NB[5 * k + 1]
			local i = AI[nk]
			if nk ~= parent and not (i and AP[i] ~= 0 and AP[i] == AP[best]) then
				if not i then
					n = n + 1
					i = n
					AI[nk], AK[i], AF[i] = i, nk, 0
					AX[i], AY[i] = (NB[5 * k + 2] + NB[5 * k + 4]) / 2, (NB[5 * k + 3] + NB[5 * k + 5]) / 2
				end
				local cost = AC[best] + sqrt((AX[i] - AX[best]) ^ 2 + (AY[i] - AY[best]) ^ 2)
				local h = sqrt((AX[i] - gx) ^ 2 + (AY[i] - gy) ^ 2)
				if nk == endKey then cost, h = cost + h, 0 else h = h * H_SCALE end
				local total = cost + h
				if not (AF[i] ~= 0 and total >= AT[i]) then
					AP[i], AC[i], AT[i], AF[i] = best, cost, total, OPEN
				end
			end
		end
	end
	-- the furthest polygon of the corridor among the search's nodes, the way to it
	local fp, fi
	for i = 1, n do
		local at = placeOf(C, AK[i])
		if at and (not fp or at > fp) then fp, fi = at, i end
	end
	for i = 1, n do AI[AK[i]] = nil end
	local m, i = 0, fi
	while i > 0 do m, i = m + 1, AP[i] end
	clear(RESV)
	i = fi
	for k = m, 1, -1 do RESV[k], i = AK[i], AP[i] end
	mergeShortcut(C, RESV, min(m, RES))
end

local CORNERS, RAY = {}, {}
-- findCorners: into CORNERS -> the stretch's end (its point, item and path index), the path index the corners end at
-- when they end at one of the path's points, the stretch's first item
local function corners(C, x, y)
	local items = C.items
	local i0, fx, fy, j = C.cells[C.ci][2] + 1, nil, nil, nil
	local i = i0
	while i <= #items do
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
			if i == #items or #C.front > 0 or not (px == x and py == y) then break end
			i0 = i + 1
		end
		i = i + 1
	end
	if not fx then return nil end
	local pre = portalsOf(C)
	if not pre then return nil end
	clear(CORNERS)
	local _, pk = funnel(x, y, fx, fy, items, i0, j - 1, CORNERS, always, nil, pre, C.corner[j])
	while CORNERS[1] and (CORNERS[1][1] - x) ^ 2 + (CORNERS[1][2] - y) ^ 2 <= MIN_TARGET2 do table.remove(CORNERS, 1) end
	return fx, fy, j, C.at[j], pk, i0
end

-- A crossing can outlast the mesh on both lips. Enter on a verified
-- floor; keep continuity only inside the surveyed strip. A fresh height
-- always wins, including over a projection to a lip on another level.
function T.InPassage(at, x, y, link, z, ze, crossing)
	local a,b = link.stops[1],link.stops[2]
	local d,t = segDist2(x,y,a.x,a.y,b.x,b.y)
	if d > link.halfWidth^2 then return false end
	local function floorAt(t)
		if not link.riseFrom then return a.z end
		local length = sqrt((b.x-a.x)^2+(b.y-a.y)^2)
		return a.z+(b.z-a.z)*max(0,t*length-link.riseFrom)/(length-link.riseFrom)
	end
	if z then return compatible(floorAt(t)/CH,z,ze) end
	if crossing then return true end
	if not at or not at.a or not at.p or at.c ~= a.c or at.dataset ~= T.Dataset(a.c) then return false end
	local A, p = polyAt(at.c, at.a*65536+at.p)
	if not A then return false end
	local inside,h = holds(A,p,(at.y-A.y0)/CS,(at.x-A.x0)/CS)
	return inside and compatible(h,floorAt(t))
end

function T.Steer(walk, at, x, y)
	local C = walk.corridor
	if not C or not at or at.c ~= C.inst or at.dataset ~= walk.endpoint.dataset
		or at.dataset ~= T.Dataset(C.inst) then return nil end
	local cells, path = C.cells, walk.path
	if not C.index then
		local index, landings = {}, {}
		for c, cell in ipairs(cells) do
			local list = index[cell[1]]
			if not list then list = {} index[cell[1]] = list end
			list[#list + 1] = c
			local it = C.items[cell[2]]
			if it[1] == "F" and it[5] then landings[#landings + 1] = c end
		end
		C.index, C.landings, C.front, C.ci, C.x, C.y = index, landings, {}, 1, path[1].x, path[1].y
		C.gx, C.gy = path[#path].x, path[#path].y
	end
	-- movePosition; over the corridor's next drop (moveOverOffmeshConnection) when the player stands on its landing's
	-- polygon, or the move finds no way to them but one from that landing does. For brief off-mesh projections (at.off),
	-- move along the mesh to the projected point (at.x, at.y) while funneling from the player's true (x, y) for smooth rejoin.
	local sx, sy = at.off and at.x or x, at.off and at.y or y
	local key = at.a * 65536 + at.p
	local c
	for _, l in ipairs(C.landings) do if l > C.ci then c = l break end end
	if c and cells[c][1] == key then
		C.front, C.ci, C.pre = {}, c, nil
	else
		local fromKey = C.front[1] or cells[C.ci][1]
		local n = moveAlong(C.inst, fromKey, C.x, C.y, sx, sy, key)
		if not n then
			local step = sqrt((sx - C.x) ^ 2 + (sy - C.y) ^ 2)
			n = moveAlong(C.inst, fromKey, C.x, C.y, sx, sy, key, max(2.0, step * 0.5))
		end
		if not n and c then
			local it = C.items[cells[c][2]]
			n = moveAlong(C.inst, cells[c][1], it[2], it[3], sx, sy, key)
			if not n then
				local step = sqrt((sx - it[2]) ^ 2 + (sy - it[3]) ^ 2)
				n = moveAlong(C.inst, cells[c][1], it[2], it[3], sx, sy, key, max(2.0, step * 0.5))
			end
			if n then C.front, C.ci, C.pre = {}, c, nil end
		end
		if n then
			if mergeMoved(C, VIS, n) then C.left = (C.left or 0) + 1 topology(C, sx, sy) end
		else
			-- Jump/hop onto a corridor polygon or adjacent polygon within 15 yd without skipping a drop
			local fp = placeOf(C, key)
			local maxFp = c and (#C.front + c - C.ci) or nil
			if fp and (not maxFp or fp <= maxFp) and (sx - C.x) ^ 2 + (sy - C.y) ^ 2 <= 225 then
				rejoin(C, fp, {})
			elseif (sx - C.x) ^ 2 + (sy - C.y) ^ 2 <= 225 then
				-- Bounded A* reconnect from player's polygon to nearest corridor polygon ahead
				local endKey, gx, gy = cells[#cells][1], C.gx, C.gy
				local rn = 1
				AK[1], AP[1], AC[1], AX[1], AY[1], AF[1] = key, 0, 0, sx, sy, OPEN
				AT[1] = sqrt((sx - gx) ^ 2 + (sy - gy) ^ 2) * H_SCALE
				AI[key] = 1
				for _ = 1, ITER do
					local best
					for i = 1, rn do
						if AF[i] == OPEN and (not best or AT[i] < AT[best]) then best = i end
					end
					if not best then break end
					AF[best] = SHUT
					local bk = AK[best]
					local bfp = placeOf(C, bk)
					if bfp and (not maxFp or bfp <= maxFp) then break end
					if bk == endKey then break end
					local A, p = polyAt(C.inst, bk)
					local parent = AP[best] > 0 and AK[AP[best]]
					for k = 0, A and around(C.inst, A, p) - 1 or -1 do
						local nk = NB[5 * k + 1]
						local i = AI[nk]
						if nk ~= parent and not (i and AP[i] ~= 0 and AP[i] == AP[best]) then
							if not i then
								rn = rn + 1
								i = rn
								AI[nk], AK[i], AF[i] = i, nk, 0
								AX[i], AY[i] = (NB[5 * k + 2] + NB[5 * k + 4]) / 2, (NB[5 * k + 3] + NB[5 * k + 5]) / 2
							end
							local cost = AC[best] + sqrt((AX[i] - AX[best]) ^ 2 + (AY[i] - AY[best]) ^ 2)
							local h = sqrt((AX[i] - gx) ^ 2 + (AY[i] - gy) ^ 2) * H_SCALE
							local total = cost + h
							if not (AF[i] ~= 0 and total >= AT[i]) then
								AP[i], AC[i], AT[i], AF[i] = best, cost, total, OPEN
							end
						end
					end
				end
				local rfp, rfi
				for i = 1, rn do
					local hit = placeOf(C, AK[i])
					if hit and (not maxFp or hit <= maxFp) and (not rfp or hit > rfp) then rfp, rfi = hit, i end
				end
				for i = 1, rn do AI[AK[i]] = nil end
				if rfp and rfi then
					local m, idx = 0, rfi
					while idx > 0 do m, idx = m + 1, AP[idx] end
					clear(RESV)
					idx = rfi
					for k = m, 1, -1 do RESV[k], idx = AK[idx], AP[idx] end
					local front = {}
					for k = 1, m - 1 do front[k] = RESV[k] end
					rejoin(C, rfp, front)
					C.left = (C.left or 0) + 1
				else
					-- Last resort: player stepped onto an elevated curb/pedestal (e.g. 1-poly step) whose verified drop
					-- lands directly on a corridor polygon without skipping a planned drop.
					local A, p = polyAt(C.inst, key)
					if A and not A.pw[p] and (A.r0[1][p] or A.r0[2][p] or A.r0[3][p]) and dropsOf(A, p) then
						local bestD2, blx, bly, bfp
						local lxA, lzA, lkA, lqA = A.lx, A.lz, A.lk, A.lq
						for list = 1, 3 do
							local k0, k1 = A.r0[list][p], A.r1[list][p]
							if k0 then
								for dk = k0, k1 do
									local lk, lq = lkA[dk], lqA[dk]
									local hit = placeOf(C, lk * 65536 + lq)
									if hit and (not maxFp or hit <= maxFp) then
										local cx, cz = floor(lxA[dk]) % CELLS, floor(lzA[dk]) % CELLS
										local lx = (31 - floor(lk / 64)) * TILE + (cz + 0.5) * CS
										local ly = (31 - lk % 64) * TILE + (cx + 0.5) * CS
										local d2 = (lx - sx) ^ 2 + (ly - sy) ^ 2
										if not bestD2 or d2 < bestD2 then bestD2, blx, bly, bfp = d2, lx, ly, hit end
									end
								end
							end
						end
						if blx then
							C.left = (C.left or 0) + 1
							local fx, fy, j, ck = corners(C, C.x, C.y)
							ck = ck or #path
							local rem = sqrt(bestD2) + (fx and sqrt((fx - blx) ^ 2 + (fy - bly) ^ 2) or 0)
							clear(CORNERS)
							return blx, bly, rem, false, ck, ck, CORNERS
						end
					end
					return nil
				end
			else
				return nil
			end
		end
	end
	C.x, C.y = sx, sy
	local fx, fy, j, k, pk, i0 = corners(C, sx, sy)
	if not fx then return nil end
	-- optimizePathVisibility, toward the second corner (Detour's corners go on past the stretch's end: the path's)
	local nx, ny
	if CORNERS[2] then nx, ny = CORNERS[2][1], CORNERS[2][2]
	elseif CORNERS[1] and pk and pk < k then nx, ny = path[pk + 1].x, path[pk + 1].y
	elseif CORNERS[1] and not pk then nx, ny = fx, fy
	else
		local c = CORNERS[1]
		nx, ny = c and c[1] or fx, c and c[2] or fy
	end
	local dist = sqrt((nx - sx) ^ 2 + (ny - sy) ^ 2)
	if dist >= 0.01 then
		local s = RANGE / dist
		clear(RAY)
		local clearLine, t = T.Sight(C.inst, at, sx, sy, sx + (nx - sx) * s, sy + (ny - sy) * s, RAY)
		if (clearLine or t > 0.99) and #RAY > 1 then
			local front, ci = C.front, C.ci
			mergeShortcut(C, RAY, #RAY)
			if C.front ~= front or C.ci ~= ci then
				fx, fy, j, k, pk, i0 = corners(C, sx, sy)
				if not fx then return nil end
			end
		end
	end
	local items = C.items
	local speed = j > i0 and items[i0][4] or (items[j][1] == "F" and items[j][6] or items[j][4])
	local swum = speed == C.swim and C.swim ~= C.run
	local yards, px, py = 0, x, y
	for m = 1, #CORNERS do
		local c = CORNERS[m]
		yards = yards + sqrt((c[1] - px) ^ 2 + (c[2] - py) ^ 2)
		px, py = c[1], c[2]
	end
	if pk then yards = yards + C.cum[k] - C.cum[pk]
	else yards = yards + sqrt((fx - px) ^ 2 + (fy - py) ^ 2) end
	local c = CORNERS[1]
	return c and c[1] or fx, c and c[2] or fy, yards, swum, k, pk or (c and k - 1 or k), CORNERS
end

-- the reader's own, for tools/test_walkmaps.py: an ADT read (adt(inst, d, key, hold)), a polygon's neighbours and
-- its drops worked out
T.Mesh = { adt = adt, neighbours = neighbours, dropsOf = dropsOf }

-- A bare XY can intersect geometry no walk can reach (e.g. a detached roof).
-- Keep everything reachable from ANY baked travel seed, plus the actual start
-- and every possible landing on this map, including jumps and one-way drops.
-- Never rank floors by distance, height or cost. This is not an NPC observation.
local function pinContact(J, places, src, surface, d, A, cand, pin)
	local contact, level
	local function include(p)
		local _, h = holds(A, p, (pin.y - A.y0) / CS, (pin.x - A.x0) / CS)
		if contact then return level == h and A.pc[contact] == A.pc[p] end
		contact, level = p, h
		return true
	end
	-- Two already accessible levels settle the question without loading any landings.
	for _, p in ipairs(cand) do
		if byte(d.fixed, A.pc[p] + 1) > 0 and not include(p) then return end
	end
	local extra = {}
	local function seed(c)
		if byte(d.fixed, c + 1) == 0 then extra[c] = true end
	end
	if places[1].c == pin.c then for c in pairs(src) do seed(c) end end
	for i = 3, #places do
		if places[i].c == pin.c then
			local set, _, why, tile, possible = surface(places[i])
			if why == "floors" then
				for _, p in ipairs(possible) do seed(tile.pc[p]) end
			elseif why then return
			else for c in pairs(set) do seed(c) end end
			J.pace()
		end
	end
	local r = reaching(extra, NONE)
	r.beyond = true
	while not reachSome(d, r, NONE, J.more) do coroutine.yield() end
	for _, p in ipairs(cand) do
		if r.got[A.pc[p]] and not include(p) then return end
	end
	return contact
end

-- Resolve the exact endpoint before pricing walks. Only an unconstrained pin
-- outside walking reach can end at a mapped boundary instead.
T.UNKNOWN_FLOOR = "Destination floor unknown"
T.NO_FOOTING, T.NO_WALK_MAP = "no mapped footing here", "no walking map here"
-- A recorded in-range edge, footstep and window in one stationary life constrain
-- a walk that stayed in range. Every point on it is within two interaction
-- radii of each observation. Flood every portal and drop that could fit:
-- a second floor reachable without leaving those bounds is still ambiguous.
-- A positive witness is stricter: a straight walk, or a chain of ordinary
-- portals wholly inside the bounds. Convex cells join those crossings.
local function localFloor(J, get, pin, at, tile, candidates, straight)
	local w = pin.window
	if not (w.entryX and w.entryY) then return end
	local r2 = w.span^2
	local function inside(x,y,u,v)
		return segDist2(pin.x,pin.y,x,y,u,v) <= r2 and segDist2(w.x,w.y,x,y,u,v) <= r2
			and segDist2(w.entryX,w.entryY,x,y,u,v) <= r2
	end
	if not inside(w.entryX,w.entryY,w.entryX,w.entryY) then return false end
	-- Local polygon adjacency alone cannot exclude a floor reached via
	-- a lift or a surveyed connection across a break in the mesh.
	for _, links in ipairs({T.Data.liftLinks or {}, T.Data.passages or {}}) do
		for _, link in pairs(links) do
			for _, stop in ipairs(link.stops) do
				if stop.c == pin.c and inside(stop.x,stop.y,stop.x,stop.y) then return false end
			end
		end
	end
	-- around() only sees decoded seams. Hold every tile the interval touches.
	for _, x in ipairs({pin.x-w.span, pin.x+w.span}) do
		for _, y in ipairs({pin.y-w.span, pin.y+w.span}) do
			local k = T.TileAt(x,y)
			if not k or type(get(k)) ~= "table" then return false end
		end
	end
	local queue, seen = {}, {}
	local function add(key, walk)
		-- A later all-walk witness upgrades a merely possible crossing.
		if seen[key] == nil or walk and not seen[key] then seen[key],queue[#queue+1] = walk,key end
	end
	add(at.a*65536+at.p, true)
	local i = 1
	while i <= #queue do
		J.pace()
		local key = queue[i]
		local A, p = polyAt(pin.c,key)
		if not A or not dropsOf(A,p) then return false end
		for j = 1, around(pin.c,A,p)*5, 5 do
			local x,y,u,v = NB[j+1],NB[j+2],NB[j+3],NB[j+4]
			if inside(x,y,u,v) then add(NB[j], seen[key] and inside(x,y,x,y) and inside(u,v,u,v)) end
		end
		for list = 1, 3 do
			for k = A.r0[list][p] or 1, A.r1[list][p] or 0 do
				local x, y = A.x0 + A.tz[k]*CS, A.y0 + A.tx[k]*CS
				if inside(x,y,x,y) then add(A.lk[k]*65536 + A.lq[k], false) end
			end
		end
		i = i+1
	end
	local found
	for _, p in ipairs(candidates) do
		local walk = seen[tile.key*65536+p]
		if walk ~= nil or straight == p then
			if found or not walk and straight ~= p then return end
			found = p
		end
	end
	return found
end

-- Stop at a measured approach only with a clear final walk. When the
-- visit rounds an obstacle, route all the way to the proven dialog cell.
local function approachContact(J, d, hold, pin)
	local w, c = pin.window, pin.c
	if not (pin.z and pin.ze and w.x and w.y and w.span) then return false end
	if (pin.x-w.x)^2 + (pin.y-w.y)^2 > w.span^2 then return false end
	local get = contacts(J, c, d, hold)
	local src, dest = {}, {}
	if standing(get, pin, src, false) ~= 1 then return false end
	if w.node then
		local node = T.Data.nodes[w.node]
		if not node or node.c ~= c or node.x ~= pin.x or node.y ~= pin.y or node.z ~= pin.z then return false end
	end
	-- A footstep at the window itself already fixes its unique surface.
	if pin.x == w.x and pin.y == w.y then return pin end
	local n, why, tile, candidates = standing(get, {x=w.x, y=w.y, z=pin.z, ze=pin.ze+w.span}, dest, false)
	if n ~= 1 and why ~= "floors" then return false end
	-- At a tile corner the ray can also cross either of the other two tiles.
	if src[2] ~= (tile and tile.key or dest[2]) then
		get(T.TileAt(pin.x, w.y))
		get(T.TileAt(w.x, pin.y))
	end
	local at = {c=c, a=src[2], p=src[1], dataset=T.Dataset(c)}
	local clear, _, a, p = T.Sight(c, at, pin.x, pin.y, w.x, w.y)
	if w.node then
		if clear then return pin end
		return
	end
	if n == 1 and clear then
		if a == dest[2] and p == dest[1] then return pin end
		return
	end
	if n == 1 then tile, candidates = get(dest[2]), {dest[1]} end
	if clear and a ~= tile.key then return end
	local floor = localFloor(J, get, pin, at, tile, candidates, clear and p)
	if not floor then return end
	if clear then
		if floor == p then return pin end
		return
	end
	return {c=c,x=w.x,y=w.y,a=tile.key,p=floor,dataset=at.dataset,interaction=true,
		key=table.concat({pin.key,"window",tile.key,floor,("%.17g"):format(w.x),("%.17g"):format(w.y)}, "/")}
end
function T.Approach(places, flights, memo, policy)
	local J = job(function(J)
		local hold = {}
		local pin, start = places[2], places[1]
		-- the components place p stands on: { [comp] = true }, and its map
		local function surface(p)
			if p.castOnly then return {},T.Maps[p.c],"nowhere" end
			local d = T.WalkMaps(p.c)
			while d == true do J.pace() d = T.WalkMaps(p.c) end
			if not d then return {} end
			local packed = packedComps(d, p)
			if packed then return packed, d end
			local out = {}
			local m, why, tile, candidates = standing(contacts(J, p.c, d, hold, true), p, out, transit(p))
			local set = {}
			for i = 0, (m or 0) - 1 do
				local A = hold[p.c * 4096 + out[4 * i + 2]]
				set[A.pc[out[4 * i + 1]]] = true
			end
			return set, d, why, tile, candidates
		end
		local src, startMap, why = surface(start)
		if why == "unreadable" then return nil, "walking map unreadable here" end
		if not next(src) then
			local cast
			for i=3,#places do if places[i].jump then cast=true break end end
			if not cast then return nil, startMap and T.NO_FOOTING or T.NO_WALK_MAP end
		end
		local target, d, issue, tile, candidates = surface(pin)
		if not d then return nil, "no destination walking map" end
		if pin.window then
			if issue then return nil, T.UNKNOWN_FLOOR end
			local resolved = approachContact(J, d, hold, pin)
			if not resolved then return nil, T.UNKNOWN_FLOOR end
			if resolved ~= pin then
				pin = resolved
				target, d, issue = surface(pin)
			end
		end
		local function resolve(point)
			if issue ~= "floors" or point.z or point.interaction then return point end
			local p = pinContact(J, places, src, surface, d, tile, candidates, point)
			if not p then return point end
			target[tile.pc[p]], issue = true, nil
			return {c=point.c,x=point.x,y=point.y,visit=point.visit,radius=point.radius,
				a=tile.key,p=p,dataset=T.Dataset(point.c),key=point.key .. "/" .. tile.key .. "/" .. p}
		end
		pin = resolve(pin)
		-- Keep every qualified report until reachability identifies a witness.
		local visits
		if (issue == "floors" or issue == "nowhere") and pin.visits and not (pin.z or pin.interaction or pin.a) then
			local original,prior,found=issue,target,{}
			for _, v in ipairs(pin.visits) do
				if v.c == pin.c and (v.x-pin.x)^2+(v.y-pin.y)^2 <= v.span^2 then
					local q = {c=v.c,x=v.x,y=v.y,visit=true,
						key=pin.key .. ("/visit/%.17g/%.17g"):format(v.x,v.y)}
					target, d, issue, tile, candidates = surface(q)
					q = resolve(q)
					if issue=="unreadable" then return nil,"destination walking map unreadable" end
					if not issue then
						for comp in pairs(target) do
							if not found[comp] or q.key<found[comp].key then found[comp]=q end
						end
					end
				end
			end
			if next(found) then target,visits,issue=found,found,nil
			else issue,target=original,prior end
		end
		if issue == "floors" then return nil, T.UNKNOWN_FLOOR end
		if issue == "unreadable" then return nil, "destination walking map unreadable" end
		if issue and issue ~= "nowhere" then return nil, issue end
		if issue and (pin.z or pin.interaction) then return nil, "no mapped destination surface" end
		local function touches(a, b)
			for c in pairs(a) do if b[c] then return true end end
		end
		local function arrival(set)
			if not visits then return touches(target,set) and pin end
			local best
			for comp,q in pairs(visits) do
				if set[comp] and (not best or q.key<best.key) then best=q end
			end
			return best
		end
		local direct=start.c==pin.c and arrival(src)
		if direct then return direct end

		local ids = {}
		for c in pairs(src) do ids[#ids + 1] = c end
		table.sort(ids)
		local sig = { policy or "fastest", start.c, table.concat(ids, ","), pin.key }
		for i = 3, #places do sig[#sig + 1] = places[i].key end
		local key = table.concat(sig, ":")
		if memo.key == key and memo.map == d and memo.start == startMap then return memo.result or nil end
		local function finish(p) memo.key, memo.map, memo.start, memo.result = key, d, startMap, p return p end

		-- the nearest point of a polygon whose component is allowed (any, without), ADTs nearest first: a place on that
		-- polygon (its height there, and the polygon itself: a point on its edge may be held by a polygon over or under it)
		local function nearest(allowed)
			local best, found
			local ptx, pty = 31 - floor(pin.y / TILE), 31 - floor(pin.x / TILE)
			for ring = 0, 63 do
				if best and (ring - 1) * TILE > sqrt(best) then break end
				for tx = ptx - ring, ptx + ring do
					for ty = pty - ring, pty + ring do
						if (abs(tx - ptx) == ring or abs(ty - pty) == ring) and tx >= 0 and tx <= 63 and ty >= 0 and ty <= 63
							and byte(d.partOf, ty * 64 + tx + 1) > 0 then
							local ax0, ay0 = (31 - ty) * TILE, (31 - tx) * TILE
							local adx = ax0 > pin.x and ax0 - pin.x or (pin.x > ax0 + TILE and pin.x - ax0 - TILE or 0)
							local ady = ay0 > pin.y and ay0 - pin.y or (pin.y > ay0 + TILE and pin.y - ay0 - TILE or 0)
							local A = (not best or adx * adx + ady * ady <= best) and need(J, pin.c, d, ty * 64 + tx, hold, true)
							if A == nil then return nil, "destination walking map unreadable" end
							if A then
								local px, pz = (pin.y - A.y0) / CS, (pin.x - A.x0) / CS
								for p = 1, A.np do
									local c = A.pc[p]
									if not allowed or allowed[c] then
										local sx, sz, dd, h = nearestOn(A, p, px, pz)
										dd = dd * CS
										if not best or dd*dd < best then best,found = dd*dd,{} end
										if dd*dd == best then
											local old = found[c]
											if not old or A.key < old.a or A.key == old.a and p < old.p then
												local x,y = A.x0+sz*CS,A.y0+sx*CS
												found[c] = {c=pin.c,x=x,y=y,z=h*CH,a=A.key,p=p,dataset=T.Dataset(pin.c),
													boundary=true,key=("s%d/%d/%d/%.17g/%.17g"):format(pin.c,A.key,p,x,y)}
											end
										end
									end
									if p % 64 == 0 then J.pace() end
								end
							end
						end
					end
				end
			end
			return found
		end
		local function witness(points,got,closest)
			local best
			for c,p in pairs(points or {}) do
				if got[c] and (not best or p.a<best.a or p.a==best.a and p.p<best.p) then best=p end
			end
			if best then best.closest=closest end
			return best
		end
		local comps
		if not next(target) then
			local why
			comps,why = nearest()
			if not comps then return nil,why end
			if start.c == pin.c and touches(src,comps) then return finish(witness(comps,src,true)) end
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
		for i=3,#places do if places[i].jump then at[i] = true end end
		-- One change at a time, the pin asked after each: a place read (its ADT loaded and read) is the work, so a place
		-- is read only when nothing cheaper is left: boarding a place read already, then the drops from what is reached
		-- (walked on from where they stopped, so walking them a seed at a time costs no more than at once), then the
		-- place come to by air or water nearest the pin, then the place on a map walked nearest the start. The order
		-- changes only how much is read before the answer: the closure, and so the answer, is the same in any order.
		local function far(p, q) return p.c == q.c and (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 or math.huge end
		local function step()
			for i = 3, #places do
				local p = places[i]
				local r = reaches[p.c]
				if sets[i] and not boarded[i] and (at[i] or r and touches(sets[i], r.got)) then
					boarded[i] = true
					local fl = p.node and flights(i)
					for j = 3, #places do
						local q = places[j]
						if i ~= j and not at[j] and (fl and q.node and fl[q.node] and fl[q.node].seconds
							or p.transport and p.transport == q.transport or p.lift and p.lift == q.lift
							or p.passage and p.passage == q.passage) then
							at[j] = true
						end
					end
					return true
				end
			end
			for inst, walk in pairs(reaches) do
				if policy~="level" and walk.queue[walk.head] then
					while not reachSome(maps[inst], walk, {}, J.more) do coroutine.yield() end
					return true
				end
			end
			local best, bd
			for i = 3, #places do
				if at[i] == true then
					local d = far(places[i], pin)
					if not best or d < bd then best, bd = i, d end
				end
			end
			if best then
				local p = places[best]
				if not sets[best] then sets[best], maps[p.c] = surface(p) end
				seed(p, sets[best], maps[p.c])
				at[best] = 2
				return true
			end
			for i = 3, #places do
				if not sets[i] and reaches[places[i].c] then
					local d = far(places[i], start)
					if not best or d < bd then best, bd = i, d end
				end
			end
			if best then
				local p = places[best]
				sets[best], maps[p.c] = surface(p)
				return true
			end
			return false
		end
		repeat
			local r = reaches[pin.c]
			local reached=r and arrival(r.got)
			if reached then return finish(reached) end
			if r and comps and touches(r.got, comps) then return finish(witness(comps,r.got,true)) end
			J.pace()
		until not step()
		local r = reaches[pin.c]
		if policy=="level" then return nil,"requires descent" end
		if visits or pin.interaction or pin.a or pin.z then return nil, "no route to destination surface" end
		if not r then return end
		local points,why = nearest(r.got)
		if not points then return nil,why end
		return finish(witness(points,r.got))
	end)
	return function(more) return J.resume(more) end
end
