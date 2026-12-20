-- Our walking mesh's reader and the walk on it (WowCompanion_Walk<instance map>, load on demand, baked by crates/wc-nav
-- with Recast from the game client's own terrain, buildings and models and written by `wc-nav pack`, which
-- says the bytes; docs/proposals/navmesh.md is the design). Each map is one addon, WowCompanion_Walk<inst> (its
-- components' reach, the drops between them, which part holds each ADT), and its ADTs a few more,
-- WowCompanion_Walk<inst>_<part>. The first read loads the map and each ADT's first read loads its part,
-- in a fight too. Checking availability loads neither. The bytes are this file's alone: the Compendium (Harvest_Checklist's
-- Sources.lua) asks the ground through T.TileAt, T.Reach and T.GroundRead.
--
-- The mesh. An ADT (tx, ty; key ty * 64 + tx; its least corner x0 = (31 - ty) * TILE, y0 = (31 - tx) * TILE) is
-- 1024 cells of CS (0.52 yd) a side: convex polygons, each ground or water swum, over vertices (vx, vz cells
-- along world y and x from the least corner; a height in voxels of CH). A polygon's height at a point is heightAt's
-- (Detour's getPolyHeight), over its detail mesh (Recast's rcPolyMeshDetail, sampled every cell to within a voxel).
-- The detail meshes are bytes of their own in pieces of the map's parts, read with the locate grid. Two polygons of an ADT are joined across
-- an edge they share; across an ADT's border by a seam (crates/wc-nav's mesh.rs, packed on both sides); a drop
-- leads one way from a ground polygon's open edge to the polygon it lands on. Polygons joined by edges and seams
-- are a component; the map's part says which components a walk from a fixed place (the client's flight and
-- transport nodes) gets to, and which a drop leads to from which.
--   T.Maps                 { [inst] = { reach, drops, parts, marks (the bound's landmarks), places (packed
--                          standing components per fixed travel place id: { x, y, z or false, comp, ... }), tiles } }:
--                          what the maps' addons fill
--   T.Game                 the game as the reader asks it: CanLoad(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not);
--                          crates/wc-nav/tests/nav/walkmaps.rs stands in for it
--   T.HasWalkMaps(inst)    whether the map is loaded or loadable on demand for this character, even if corrupt
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked to
--                          from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; detailOf: each ADT's
--                          detail pieces' parts; partOf: a uint16 an ADT, its tile's part, partAt reads it); true
--                          while it is being loaded (ask again: its load, then each piece of its four blobs
--                          inflated, a call each); nil where none is installed or it would not load
--   T.TileAt(x, y)         the key of the ADT holding world point x, y (x north, y west) and its least corner x0,
--                          y0 (yards); nil off the maps. For the Compendium an ADT is T.CELLS cells of T.CELL a side:
--                          cell (I, J) is I cells along x from x0 and J along y from y0, I * T.CELLS + J + 1 in what
--                          T.GroundRead says of it
--   T.Reach(inst, points)  where walks get to on inst: from the fixed places and from the points ({ x, y, z }: world
--                          points a player walked, z the height where known). A point stands on the floor of the
--                          polygons holding it that T.Locate's rule takes (below), seeding its component. A handle: .got (the components reached that no walk from a fixed place gets to),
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
--                          the one under it). A bake's saved raster is shared across sessions.
--                          Each reach filters its component-dependent cells from the same samples.
--                          A cell holds a polygon where the polygon holds one of the cell's
--                          4 x 4 sample points (every 2 cells of the mesh, at their middles); the polygon's
--                          surface there is its height (heightAt's detail mesh) at those points, their mean
--   T.WalkFrom(from, speeds, closures, policy, hold) -> S.To(to) returns a walk job.
--                          Supply hold to prepare and retain corridors for steering.
--                          S.To(to, true, price) refines a lower bound up to the quoted price.
--                          Sequential targets reuse the source's labels and open frontier.
--                          S.Close() releases the search state.
--   T.Split(from, tos, speeds, drops, hold) -> a walk job like T.Walk's along the stretch every way from to each of
--                          tos shares, ending where they part (one search's labels are a tree); reason "parted" when
--                          they part at the start
--   T.Worked()             a unit of Travel's work done in this slice (Background's WC.Slice): a job's (its pace, a
--                          load, an inflate) or a plan's own; a load or an unchunked inflate begins only in a slice
--                          nothing of Travel's has worked in yet, whichever job did that work
--   T.Walk(from, to, speeds) -> a job: job.Step(more) works while more() and is true when done; then job.seconds
--                          (nil: no way) and job.path ({ { x, y, z, swim, drop }, ... }: from, each corner, to; z
--                          only where from or to gave one (a height on the mesh is heightAt's, read where a place is
--                          located); swim the yards swum from the point before, omitted on dry stretches; drop: reached by a drop
--                          from the point before), job.corridor (what the arrow follows: T.Steer) and job.reason
--                          when there is no way. from and to are places ({ c, x, y, z }: c the instance map, x north
--                          and y west, z the height when known); speeds { run, swim }, yards a second.
--     A position resolves only on a single local floor, or with a polygon of this dataset. The player
--     and fixed transit nodes can stand within REACH of a boundary. A destination requires actual support.
--     The search (A*) is over crossing points: a portal (an edge two polygons share, or a seam's overlap) has one
--     every CROSS yards, at the middles of its equal pieces; a drop's takeoff and landing are points too. From a
--     point, every point of each polygon it is in (for a portal, the side other than the one crossed to reach it: by
--     the triangle inequality on a convex uniform-speed polygon the incoming side was already relaxed directly from
--     the parent) costs the straight line over the polygon's speed (run on ground, swim on water); a takeoff leads
--     only to its landing. Level walks price regions backwards and crossings forwards.
--     Directed walks search from the source. job.searched is the optimum over sampled
--     crossings. Only a bound valid for the pulled path can price an itinerary.
--     The way found is straightened: cut at its fixed points (the places, each landing, each portal between ground
--     and water), each stretch pulled tight through its portals at the baked takeoff point, then each shore
--     crossing slid along its portal to where the two speeds' seconds are least (golden section), and the funnel
--     again, until nothing moves by MOVED yards or ROUNDS rounds. Its seconds are each leg's flat length over its
--     stretch's speed, a drop's leg run: never more than the search's.
--     Between two askings of more() a walk does one unit of work at most: a load, a piece (up to CHUNK raw bytes) of
--     an ADT inflated, a slice of its decoding (DECODE items), 64 of the map's component drops, a polygon expansion, a slice of the straightening.
--   T.Locate(c, x, y, z, was)  where the player stands. With a height z (yards, measured), afresh, by one rule, Detour's
--                          dtNavMeshQuery::findNearestPoly: of the polygons within REACH, the nearest: a polygon the
--                          point is over at the height between (heightAt's there) less a climb, at least 0; any
--                          other at the distance to its nearest point; none within REACH, the map's walkable
--                          point nearest at any distance (nearestAny). Polygons meeting at the point are one floor
--                          (holdingAt: the one owner of that); two floors as near are "floors". Without z,
--                          continuity: the polygon kept while it holds the point, else portals followed from was
--                          (moveAlongSurface), else the rule at was's height where it left (a body changes floors
--                          only by a portal or a fall); with nothing kept, the floor holding the point when there is
--                          one, "floors" when there are more.
--                          -> a place { c, a (ADT key), p (polygon), dataset, x, y, gap } or nil, and why: "floors"
--                          (more than one, no height to choose by), "nowhere" (no polygon on the map), "unread" (not read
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
--   T.Sight(c, at, x, y, tx, ty, res, to)  whether the straight line from x, y on place at to tx, ty lies on the mesh
--                          at one speed (Detour's raycast): its header, at the function
--   T.Fall(start, x, y)    track successive (x, y, falling) observations from the last grounded pose.
--                          Returns a place on landing over continuous ground or across a verified drop.
--   T.Mesh                 the reader's own (an ADT read, a polygon's neighbours and drops), for crates/wc-nav/tests/nav/walkmaps.rs
--   T.CELL, T.CELLS        the Compendium's cell (4.17 yd) and an ADT's cells a side (128)
local T = WC.Travel
local byte, char, concat = string.byte, string.char, table.concat
local floor, ceil, sqrt, abs, min, max = math.floor, math.ceil, math.sqrt, math.abs, math.min, math.max

-- filled once by each walking map addon's load, which never runs again in a UI session: kept across a second run
T.Maps = T.Maps or {}
WC.Saved("WowCompanion_Travel", "WowCompanionGroundDB")
T.Game = {
	CanLoad = function(name) return C_AddOns.IsAddOnLoadable(name, UnitGUID("player"), true) end,
	LoadAddOn = function(name) return C_AddOns.LoadAddOn(name) end,
	Inflate = function(s)
		local ok, b = pcall(C_EncodingUtil.DecodeBase64, s)
		if not ok or not b then return nil end
		local done, out = pcall(C_EncodingUtil.DecompressString, b, Enum.CompressionMethod.Zlib)
		return done and out or nil
	end,
	Pack = function(value)
		local bytes = C_EncodingUtil.SerializeCBOR(value)
		return C_EncodingUtil.EncodeBase64(C_EncodingUtil.CompressString(bytes, Enum.CompressionMethod.Zlib))
	end,
	Unpack = function(s)
		local bytes = T.Game.Inflate(s)
		if bytes then return C_EncodingUtil.DeserializeCBOR(bytes) end
	end,
}

local function name(inst, part) return "WowCompanion_Walk" .. inst .. (part and "_" .. part or "") end
-- the uint16 at pos (from 1) of b, low byte first
local function u16(b, pos) return byte(b, pos) + byte(b, pos + 1) * 256 end
-- the part holding ADT key's tile (0: the map holds none there; nil: not a key), from the map's partOf
local function partAt(d, key)
	local lo, hi = byte(d.partOf, 2 * key + 1, 2 * key + 2)
	return lo and lo + hi * 256
end

-- The job running (job() below), and the slice Travel last worked in. The slice is Background's (WC.Slice: its frame's
-- one deadline for every job it serves). A load (or an unchunked inflate) cannot be cut, so in a job it begins only in a
-- slice nothing of Travel's has worked in yet (fresh()), never on top of other work, any job's, under that deadline.
-- Outside a slice (a caller stepping a job itself) no deadline is shared: the caller's more() alone paces it.
local running, workedIn
local function fresh()
	if not running then return end
	while not running.more() or workedIn ~= nil and workedIn == WC.Slice() do coroutine.yield() end
end
function T.Worked() workedIn = WC.Slice() end

-- A load or an inflate, counted into the running job's trace (when passed to Step): n and ms of each kind ("load",
-- "inflate")
local function counted(kind, fn, arg)
	local tr = running and running.tracing
	local t0 = tr and tr.clock()
	local got = fn(arg)
	T.Worked()
	if not tr then return got end
	local ms = tr.clock() - t0
	tr = tr.trace
	tr[kind .. "s"], tr[kind .. "Ms"] = (tr[kind .. "s"] or 0) + 1, (tr[kind .. "Ms"] or 0) + ms
	return got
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

-- Check each package once per session. A load replaces that answer with "ready" (registered),
-- "corrupt" (loaded without registering) or "none" (refused).
local packages = {}
local function answer(id)
	if not packages[id] then packages[id] = T.Game.CanLoad(id) and "available" or "none" end
	return packages[id]
end
local function load(inst, part, has)
	local id = name(inst, part)
	local function registered()
		local d = T.Maps[inst]
		return d and (not has or has(d))
	end
	fresh()
	if registered() then return true end
	local state = answer(id)
	if state == "loading" then
		if running then coroutine.yield() end
		return true
	end
	if state ~= "available" then return nil end
	packages[id] = "loading"
	local ok = counted("load", T.Game.LoadAddOn, id)
	packages[id] = registered() and "ready" or ok and "corrupt" or "none"
	if running then coroutine.yield() end
	if packages[id] == "ready" then return true end
end

function T.HasWalkMaps(inst)
	return T.Maps[inst] ~= nil or answer(name(inst)) ~= "none"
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
		elseif not d.detailOf then
			-- each ADT's detail pieces' parts: uint16 key, uint16 pieces, a uint16 a piece (wc-nav's pack.rs)
			got = inflateStep(d, d.details)
			if got then
				local of, at = {}, 1
				while got and at <= #got do
					if at + 3 > #got then got = nil break end
					local key, n = u16(got, at), u16(got, at + 2)
					if at + 3 + 2 * n > #got then got = nil break end
					local parts = {}
					for i = 1, n do parts[i] = u16(got, at + 2 + 2 * i) end
					of[key], at = parts, at + 4 + 2 * n
				end
				if got then d.detailOf = of end
			end
		else
			got = inflateStep(d, d.parts)
			if got and #got ~= 8192 then got = nil end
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
	local part = partAt(d, key)
	if part == 0 then return false end
	if not part then return nil end
	if d.tiles[key] then return d.tiles[key] end
	return load(inst, part, function(m) return m.tiles[key] end)
end

-- the uint32 at index k (from 1) of a list of count laid as four byte planes from o
local function planes(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end
local function plane2(s, o, count, k) return byte(s, o + k) + byte(s, o + count + k) * 256 end
local function unzigzag(u) return u % 2 == 0 and u * 0.5 or -(u + 1) * 0.5 end

-- The mesh's constants: crates/wc-nav/src/bake.rs's
local TILE = 1600 / 3
local CELLS = 1024
local CS = TILE / CELLS -- yards a cell
local CH = 0.25 -- yards a voxel
local NVP = 6
local CLIMB = 6 -- voxels: Recast's whole voxels of STEP 1.6 yd
local SPACING = 10 -- cells: a drop's takeoffs are the middles of pieces of an open edge, ceil(its cells * 2 / SPACING)
local CROSS = 8
local RADIUS = 0.3056 -- yards: the body's (crates/wc-nav/src/bake.rs's RADIUS, CreatureModelData's CollisionWidth / 2)
local MAX_ERR = 1.3 -- cells: Recast's maxSimplificationError (bake.rs's MAX_ERR)
local SLOPE = 50 -- degrees: the steepest ground walked (bake.rs's SLOPE)
-- yards: the furthest a body standing on walkable ground is from the mesh, by the bake's construction (crates/wc-nav's
-- mesh::REACH, the same): a wall's face makes the cell it crosses unwalkable, so the walkable cells may end up to a
-- cell (CS) short of the face (no erosion: Recast's walkableRadius rounds the body's radius to 0 cells); the body's
-- centre stands its radius from the face; and the simplified contour lies within MAX_ERR cells of the cells' outline
-- (a ledge, with no face, is within MAX_ERR alone). Up and down: the walkable ground between rises at most at SLOPE
-- over that, and a polygon's height is its spans' tops (rounded up to a voxel) within its detail mesh's error (a
-- voxel). A body within it stands on the mesh, at its point nearest (and within RISE of its height, given one);
-- further out it is off the mesh, at the map's walkable point nearest it (nearestAny). Either way the place's gap is
-- the yards between, and a walk from the body runs them first.
local REACH = CS - RADIUS + MAX_ERR * CS
local RISE = REACH * math.tan(math.rad(SLOPE)) + 2 * CH
local MOVED, ROUNDS = 1e-4, 4
local DECODE = 256 -- items an ADT's decoding takes between two askings of more()
local LSUB = 16
local LSTEP = CELLS / LSUB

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
local function seamSpan(A, dir, lo, hi)
	if dir <= 2 then
		local y = A.y0 + (dir == 1 and 0 or CELLS) * CS
		return A.x0 + lo * CS, y, A.x0 + hi * CS, y
	end
	local x = A.x0 + (dir == 3 and 0 or CELLS) * CS
	return x, A.y0 + lo * CS, x, A.y0 + hi * CS
end


-- ADTs ----------------------------------------------------------------------------------------------------------
-- Decode geometry once. Only contact queries need the locate grid. Only directed
-- walks and steering need the drop index. Landmark planes stay in the blob.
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

local delta, sign = {}, {}
for i = 0, 255 do
	delta[i], sign[i] = unzigzag(i), i % 2 == 0 and 128 or -128
end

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
		if not b or #b < 30 then return nil end
		A.endMesh = #b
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
		A.vx, A.vz, A.vh, A.pn, A.pw, A.pc, A.ps, A.pv, A.out, A.nxt = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
		A.stage, A.at, A.x, A.z, A.y, A.others = "count", 1, 0, 0, 0, 0
		return true
	end
	local at, stop = A.at, A.at + DECODE - 1
	if A.stage == "count" then
		-- the polygons' vertices past their first: where the fields after them begin
		local np, kat, total = A.np, A.ok, A.others
		stop = min(at + 4 * DECODE - 1, np)
		for p = at, stop do total = total + byte(b, kat + p) % 4 + 2 end
		A.others = total
		if stop < np then A.at = stop + 1 return true end
		A.oc = A.oo + 2 * total
		A.occ = A.oc + 2 * np
		A.org = A.occ + 8 * A.nc
		A.ol = { A.org + 2 * np }
		A.ol[2] = A.ol[1] + 10 * A.nl[1]
		A.ol[3] = A.ol[2] + 10 * A.nl[2]
		A.oj = A.ol[3] + 10 * A.nl[3]
		A.os = A.oj + 6 * A.nj
		if A.os + 9 * A.ns > A.endMesh then return nil end
		A.stage, A.at = "verts", 1
		return true
	end
	if A.stage == "verts" then
		local nv, o = A.nv, A.ov
		stop = min(stop, nv)
		local vx, vz, vh, out, x, z, y = A.vx, A.vz, A.vh, A.out, A.x, A.z, A.y
		local base, lo, hi = A.base, delta, sign
		local a, c, d, e, f = o+nv, o+2*nv, o+3*nv, o+4*nv, o+5*nv
		for i = at, stop do
			local u, v, w = byte(b,o+i), byte(b,c+i), byte(b,e+i)
			x = x + lo[u] + hi[u]*byte(b,a+i)
			z = z + lo[v] + hi[v]*byte(b,d+i)
			y = (y + lo[w] + hi[w]*byte(b,f+i)) % 65536
			vx[i], vz[i], vh[i], out[i] = x, z, base+y, false
		end
		A.x, A.z, A.y = x, z, y
		if stop < nv then A.at = stop + 1 return true end
		A.stage, A.at, A.components, A.storeys = "components", 1, {}, {}
		return true
	end
	if A.stage == "components" then
		-- the ADT's (component, storey) pairs (crates/wc-nav's mesh::storeys)
		local nc, cc, cs, size = A.nc, A.components, A.storeys, #A.map.fixed
		stop = min(stop, nc)
		for i = at, stop do
			local c = planes(b, A.occ, nc, i)
			if c >= size then return nil end
			cc[i], cs[i] = c, planes(b, A.occ + 4 * nc, nc, i)
		end
		if stop < nc then A.at = stop + 1 return true end
		A.stage, A.at, A.f, A.k = "polys", 1, 1, 0
		return true
	end
	if A.stage == "polys" then
		-- pack.order rotates each polygon to its least vertex. Other indices
		-- are nonnegative offsets. Prepend edges as we read their vertices.
		local np, nv, pn, pw, pv, pc, ps = A.np, A.nv, A.pn, A.pw, A.pv, A.pc, A.ps
		local out, nxt, cc, cs, f, k = A.out, A.nxt, A.components, A.storeys, A.f, A.k
		local kat, fat, oat, cat = A.ok, A.of, A.oo, A.oc
		local fh, oh, ch = fat+np, oat+A.others, cat+np
		stop = min(at+127, np)
		for p = at, stop do
			local kind = byte(b, kat+p)
			local n = kind % 4 + 3
			f = f + byte(b,fat+p) + byte(b,fh+p)*256
			local pair = 1 + byte(b,cat+p) + byte(b,ch+p)*256
			local component = cc[pair]
			if not component or f > nv then return nil end
			pn[p], pw[p], pc[p], ps[p] = n, kind >= 4, component, cs[pair]
			local e = (p-1)*NVP
			pv[e+1], nxt[e+1], out[f] = f, out[f], e+1
			for j = e+2, e+n do
				k = k+1
				local v = f + byte(b,oat+k) + byte(b,oh+k)*256
				if v > nv then return nil end
				pv[j], nxt[j], out[v] = v, out[v], j
			end
			-- Close shorter rings in the unused slots so a reverse-edge
			-- lookup only wraps at the end of the fixed stride.
			for j = e+n+1, e+NVP do pv[j], nxt[j] = f, false end
		end
		A.f, A.k = f, k
		if stop < np then A.at = stop + 1 return true end
		A.components, A.storeys = nil, nil
		A.jn, A.nb, A.ne, A.paired = {}, {}, {}, {}
		A.stage, A.at = "joins", 1
		return true
	end
	if A.stage == "joins" then
		-- the edges joined otherwise than the rule: polygon * 8 + edge across, 0 none
		local o, k, np = A.oj, A.nj, A.np
		stop = min(stop, k)
		for i = at, stop do
			local q, j = plane2(b, o, k, i) + 1, byte(b, o + 2 * k + i) + 1
			local r, s = plane2(b, o + 3 * k, k, i), byte(b, o + 5 * k + i) + 1
			if q > np or j > A.pn[q] or r > np then return nil end
			A.jn[(q - 1) * NVP + j] = r * 8 + (r > 0 and s or 0)
		end
		if stop < k then A.at = stop + 1 return true end
		A.stage, A.at, A.seam, A.pts, A.joined = "seams", 1, {}, 0, true
		return true
	end
	if A.stage == "drops" and not A.r0 then
		A.r0, A.r1, A.poly = { {}, {}, {} }, { {}, {}, {} }, 0
		A.tx, A.tz, A.lx, A.lz, A.lk, A.lq = {}, {}, {}, {}, {}, {}
		return true
	end
	if A.stage == "drops" then
		-- each polygon's run in each list (r0, r1: its first and last drop)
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
		A.stage = "ready"
		return true
	end
	if A.stage == "seams" then
		local ns, o, pts = A.ns, A.os, A.pts
		stop = min(at + 63, ns)
		for i = at, stop do
			local dir = byte(b, o + i)
			local p, j = plane2(b, o + ns, ns, i) + 1, byte(b, o + 3 * ns + i) + 1
			local lo = plane2(b, o + 4 * ns, ns, i)
			local hi = lo + byte(b, o + 6 * ns + i)
			local q = plane2(b, o + 7 * ns, ns, i) + 1
			if p > A.np or j > A.pn[p] or dir < 1 or dir > 4 then return nil end
			local e = (p - 1) * NVP
			local ok = beyondKey(A, dir)
			if not ok then return nil end
			local m = seamPoints(hi - lo)
			local s = { lo = lo, hi = hi, dir = dir, a = A.key, oa = ok, op = q, m = m }
			local list = A.seam[e + j]
			if not list then list = {} A.seam[e + j] = list end
			list[#list + 1] = s
			pts = pts + m
		end
		A.pts = pts
		if stop < ns then A.at = stop + 1 return true end
		local K = A.K
		if o + 9*ns + 4*K*pts + (7+4*K)*A.ng + 2*(1+K)*A.ni ~= A.endMesh then return nil end
		A.stage, A.at = "drops", 1
		return true
	end
	return true
end

local function indexSurface(A)
	local loc, pv, vx, vz = A.buckets, A.pv, A.vx, A.vz
	if not loc then loc = {} A.buckets = loc end
	local at = A.indexAt or 1
	local stop = min(at+127, A.np)
	for p = at, stop do
		local e = (p-1)*NVP
		local v = pv[e+1]
		local x0, x1, z0, z1 = vx[v], vx[v], vz[v], vz[v]
		for j = e+2, e+A.pn[p] do
			local u = pv[j]
			local x, z = vx[u], vz[u]
			if x < x0 then x0 = x elseif x > x1 then x1 = x end
			if z < z0 then z0 = z elseif z > z1 then z1 = z end
		end
		for bx = floor(x0/LSTEP), min(LSUB-1,floor(x1/LSTEP)) do
			local row = bx*LSUB+1
			for bz = floor(z0/LSTEP), min(LSUB-1,floor(z1/LSTEP)) do
				local bucket = loc[row+bz]
				if not bucket then bucket = {} loc[row+bz] = bucket end
				bucket[#bucket+1] = p
			end
		end
	end
	A.indexAt = stop+1
	if stop == A.np then A.grid, A.buckets = loc, nil end
end

-- A's detail meshes read (pack.rs's detail_bytes: its pieces, D[piece * 4096 + key] of the parts the map's details
-- name, pack.rs's piece_id), a piece a call (its part loaded first), then each polygon's first detail vertex and
-- triangle, DECODE a call; true
-- when there is more, nil when it would not load or is not the shape its counts say. Read, the locate grid is A's.
local function detailStep(A)
	local d, key = A.map, A.key
	if not A.db then
		local parts = d.detailOf[key]
		if not parts then return nil end
		local i = (A.dat or 0) + 1
		local id = i * 4096 + key
		local src = d.detail[id]
		if not src then return load(A.inst, parts[i], function(m) return m.detail[id] end) end
		fresh()
		if A.db or (A.dat or 0) + 1 ~= i then return true end
		local b = counted("inflate", T.Game.Inflate, src)
		if not b then return nil end
		A.dpieces = A.dpieces or {}
		A.dpieces[i], A.dat = b, i
		if i < #parts then return true end
		A.db, A.dpieces, A.dvb, A.dtb, A.dn, A.dt, A.tc = concat(A.dpieces), nil, { 0 }, { 0 }, 0, 0, {}
		if #A.db < 2 * A.np then return nil end
		return true
	end
	local s, np, p = A.db, A.np, #A.dvb
	local stop = min(p + DECODE - 1, np)
	local dvb, dtb, n, t = A.dvb, A.dtb, A.dn, A.dt
	for q = p, stop do
		n, t = n + byte(s, q), t + byte(s, np + q)
		dvb[q + 1], dtb[q + 1] = n, t
	end
	A.dn, A.dt = n, t
	if stop < np then return true end
	A.dov, A.dot = 2 * np, 2 * np + 10 * n
	if #s ~= A.dot + 3 * t then return nil end
	A.loc, A.grid = A.grid, nil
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
			-- Lists run backwards. The last match is the first packed edge.
			local x = out[c]
			while x do
				if pv[x%NVP==0 and x-NVP+1 or x+1] == a then
					nb[e+j],ne[e+j] = floor((x-1)/NVP)+1,(x-1)%NVP+1
				end
				x = nxt[x]
			end
		end
	end
end

-- Each baked drop starts on one subdivision of an open polygon edge.
local function edgeSlots(ex, ez)
	return max(1, ceil(sqrt(ex * ex + ez * ez) * 2 / SPACING))
end

local function dropPiece(b, o, n, i)
	return byte(b, o + 2 * n + i) + 1, byte(b, o + 3 * n + i)
end

-- Decode the takeoff midpoint and landing cell, tile and polygon for each drop.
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
				local j, slot = dropPiece(b, o, n, i)
				dx = dx + unzigzag(plane2(b, o + 4 * n, n, i))
				dz = dz + unzigzag(plane2(b, o + 6 * n, n, i))
				lq = (lq + unzigzag(plane2(b, o + 8 * n, n, i))) % 65536
				if j > cnt then return nil end
				local a, c = pv[e + j], pv[e + j % cnt + 1]
				local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
				local slots = edgeSlots(ex, ez)
				if slot >= slots then return nil end
				local t = (slot + 0.5) / slots
				local tx, tz = vx[a] + t * ex, vz[a] + t * ez
				local lx, lz = floor(tx) + dx + 0.5, floor(tz) + dz + 0.5
				local lk = keyAt(A.txi - floor(lx / CELLS), A.ty - floor(lz / CELLS))
				if not lk then return nil end
				A.tx[k], A.tz[k], A.lx[k], A.lz[k], A.lk[k] = tx, tz, lx, lz, lk
				A.lq[k] = lq + 1
			end
		end
		base = base + n
	end
	return true
end

-- Readers request region IDs, portal geometry, point location, or full steering
-- data. A call with a hold advances one stage. A frame without one only looks.
local function ready(A, surface)
	if surface == "regions" then return A.os end
	if surface == "mesh" then return A.stage == "drops" or A.stage == "ready" end
	return A.loc and (surface or A.stage == "ready")
end

local function adt(inst, d, key, hold, surface)
	if key < 0 or key > 4095 then return false end
	local id = inst * 4096 + key
	local A = hold and hold[id] or adts[id]
	if A and A.map ~= d then A = nil end
	if A and A.stage == "fail" then return "fail" end
	if A and ready(A, surface) then
		tick = tick + 1
		A.tick = tick
		if hold then
			hold[id] = A
			if not A.kept then keep(A) end
		end
		return A
	end
	if not hold then
		local part = d.partOf and partAt(d, key)
		if part==0 then return false end
		if part and not d.tiles[key] then
			local state = answer(name(inst, part))
			if state ~= "available" and state ~= "loading" then return "fail" end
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
	local tr = A.stage ~= "src" and running and running.tracing
	local t0 = tr and tr.clock()
	local ok = true
	if A.joined and surface ~= "mesh" and not A.loc then
		if A.grid then ok = detailStep(A) else indexSurface(A) end
	else ok = decode(A) end
	if tr then tr.trace.decodeMs = (tr.trace.decodeMs or 0) + tr.clock() - t0 end
	if not ok then A.stage, A.joined, A.b, A.src, A.db = "fail", nil, nil, nil, nil return "fail" end
	return nil
end

-- Point location -------------------------------------------------------------------------------------------------
-- Which side of an edge a point is on, exactly: Shewchuk's orient2d ("Adaptive Precision Floating-Point Arithmetic and
-- Fast Robust Geometric Predicates", 1997) on the cells as computed, so rays, portal walks and point location agree at
-- every edge and shared vertex with no allowance. The determinant in floating point first; where its error bound
-- (ccwerrboundA, (3 + 16 eps) eps with eps = 2^-53, of the products' magnitudes) does not settle its sign, the
-- determinant summed exactly as an expansion of doubles (Dekker's products, split by 2^27 + 1, and Knuth's sums), its
-- sign its largest component's. A point made in world yards and read back in cells is where it was read: a place made
-- on the mesh keeps its polygon (T.Locate's, standing's), never re-derived from its yards.
local EPS = 2 ^ -53
local ERRA, SPLIT = (3 + 16 * EPS) * EPS, 2 ^ 27 + 1
local EXP = {}
local function grow(n, b) -- EXP[1 .. n] plus b, exactly (Shewchuk's grow_expansion_zeroelim) -> its length
	local m = 0
	for i = 1, n do
		local e = EXP[i]
		local x = b + e
		local bv = x - b
		local h = (b - (x - bv)) + (e - bv)
		b = x
		if h ~= 0 then m = m + 1 EXP[m] = h end
	end
	if b ~= 0 then m = m + 1 EXP[m] = b end
	return m
end
local function split(a) local c = SPLIT * a local hi = c - (c - a) return hi, a - hi end
local function product(n, a, b) -- EXP[1 .. n] plus a * b, exactly -> its length
	local x = a * b
	local ah, al = split(a)
	local bh, bl = split(b)
	return grow(grow(n, x), al * bl - (((x - ah * bh) - al * bh) - ah * bl))
end
local function diff(a, b) local x = a - b local bv = a - x return x, (a - (x + bv)) + (bv - b) end
-- -> the sign of (a - p) x (b - p) (cells), exactly (-1, 0, 1), and the determinant as computed
local function orient(Ax, Az, Bx, Bz, px, pz)
	local ax, az, bx, bz = Ax - px, Az - pz, Bx - px, Bz - pz
	local l, r = ax * bz, az * bx
	local det = l - r
	local bound = ERRA * (abs(l) + abs(r))
	if det > bound then return 1, det elseif -det > bound then return -1, det end
	local axh, axl = diff(Ax, px)
	local azh, azl = diff(Az, pz)
	local bxh, bxl = diff(Bx, px)
	local bzh, bzl = diff(Bz, pz)
	local n = product(0, axh, bzh)
	n = product(n, axh, bzl)
	n = product(n, axl, bzh)
	n = product(n, axl, bzl)
	n = product(n, -azh, bxh)
	n = product(n, -azh, bxl)
	n = product(n, -azl, bxh)
	n = product(n, -azl, bxl)
	return n == 0 and 0 or EXP[n] > 0 and 1 or -1, det
end
-- -> whether (px, pz: cells) is outside the edge from vertex a to vertex b of A (Recast winds its polygons so an inner
-- point's determinant with each edge is at most 0), and the determinant as computed (a crossing's fraction)
local function outside(vx, vz, a, b, px, pz)
	local s, det = orient(vx[a], vz[a], vx[b], vz[b], px, pz)
	return s > 0, det
end
-- whether polygon p of A holds the point (px, pz: cells), its edges and corners included: a point on a corner
-- polygons share is held by each of them (holdingAt makes them one floor, or floors a height chooses between)
local function holds(A, p, px, pz)
	local e, n, pv, vx, vz = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz
	for j = 1, n do
		if outside(vx, vz, pv[e + j], pv[e + j % n + 1], px, pz) then return false end
	end
	return true
end

-- the k-th (from 1) float32 of a list of count laid as four byte planes from o
local ldexp = math.ldexp
local function f32(s, o, count, k)
	local b2, b3 = byte(s, o + 2 * count + k), byte(s, o + 3 * count + k)
	local e = b3 % 128 * 2 + floor(b2 / 128)
	local m = b2 % 128 * 65536 + byte(s, o + count + k) * 256 + byte(s, o + k)
	local v = e == 0 and ldexp(m, -149) or ldexp(m + 8388608, e - 150)
	return b3 >= 128 and -v or v
end

-- detail vertex i (from 1) of A: vx, vz (cells), its height (voxels)
local function dvert(A, i)
	local s, n, o = A.db, A.dn, A.dov
	return f32(s, o, n, i), f32(s, o + 4 * n, n, i), A.base + plane2(s, o + 8 * n, n, i)
end

-- how many triangles polygon p's detail mesh has, the one source of its heights (crates/wc-nav's Adt::tri)
local function trisOf(A, p) return A.dtb[p + 1] - A.dtb[p] end

-- corner k (0 to 2) of triangle t (from 1) of polygon p's detail mesh: x, z (cells), height (voxels)
local function corner(A, p, t, k)
	return dvert(A, A.dvb[p] + 1 + byte(A.db, A.dot + k * A.dt + A.dtb[p] + t))
end

-- polygon p's detail triangles' corners as numbers, x, z (cells) and height (voxels) a corner, nine a triangle: read
-- from the bytes at its first height and kept with A (a height read every frame decodes nothing)
local function cornersOf(A, p)
	local c = A.tc[p]
	if c then return c end
	c = {}
	for t = 1, trisOf(A, p) do
		for k = 0, 2 do
			local i = (t - 1) * 9 + k * 3
			c[i + 1], c[i + 2], c[i + 3] = corner(A, p, t, k)
		end
	end
	A.tc[p] = c
	return c
end

-- Polygon p's height (voxels) at (px, pz: cells; Detour's dtNavMeshQuery::getPolyHeight): the triangle of its detail
-- mesh holding the point, else the nearest point of its triangles' edges (a point on an edge that rounding put
-- outside every triangle, or the sliver a weld added); nil when it has no triangle (Recast could not triangulate it)
local function heightAt(A, p, px, pz)
	local c = cornersOf(A, p)
	local n = #c
	for i = 1, n, 9 do
		local ax, az, ah, bx, bz, bh, cx, cz, hc = c[i], c[i + 1], c[i + 2], c[i + 3], c[i + 4], c[i + 5], c[i + 6], c[i + 7], c[i + 8]
		local den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
		if den ~= 0 then
			local l1 = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / den
			local l2 = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / den
			local l3 = 1 - l1 - l2
			if l1 >= 0 and l2 >= 0 and l3 >= 0 then return l1 * ah + l2 * bh + l3 * hc end
		end
	end
	local best, h
	for i = 1, n, 9 do
		for k = 0, 2 do
			local j, m = i + 3 * k, i + 3 * ((k + 1) % 3)
			local ax, az, ah, bx, bz, bh = c[j], c[j + 1], c[j + 2], c[m], c[m + 1], c[m + 2]
			local ex, ez = bx - ax, bz - az
			local L = ex * ex + ez * ez
			local f = L > 0 and max(0, min(1, ((px - ax) * ex + (pz - az) * ez) / L)) or 0
			local dx, dz = ax + f * ex - px, az + f * ez - pz
			local dd = dx * dx + dz * dz
			if not best or dd < best then best, h = dd, ah + f * (bh - ah) end
		end
	end
	return h
end

-- The polygons of A holding (px, pz), into out, and each one's floor into fl (polygons meeting at the point, joined
-- across an edge it lies on, are one floor; the floors numbered from 1) -> how many, how many floors. out and fl are
-- the caller's own; pace (a job's) is asked after each polygon's test and each first neighbour reading.
local function holdingAt(A, px, pz, out, fl, pace)
	local bx = max(0, min(LSUB - 1, floor(px / LSTEP)))
	local bz = max(0, min(LSUB - 1, floor(pz / LSTEP)))
	local list = A.loc[bx * LSUB + bz + 1]
	local m = 0
	for i = 1, list and #list or 0 do
		local p = list[i]
		if holds(A, p, px, pz) then m = m + 1 out[m], fl[m] = p, m end
		if pace then pace() end
	end
	for i = 1, m do
		local p = out[i]
		neighbours(A, p)
		if pace then pace() end
		local e = (p - 1) * NVP
		for j = 1, A.pn[p] do
			local q = A.nb[e + j]
			for k = 1, q and m or 0 do
				if out[k] == q and fl[k] ~= fl[i] then
					local from, to = max(fl[k], fl[i]), min(fl[k], fl[i])
					for r = 1, m do if fl[r] == from then fl[r] = to end end
				end
			end
		end
	end
	local floors, number = 0, {}
	for i = 1, m do
		if not number[fl[i]] then floors = floors + 1 number[fl[i]] = floors end
		fl[i] = number[fl[i]]
	end
	return m, floors
end

-- Of the polygons of A holding (px, pz) (holdingAt's out, fl, m), the floor nearest height z (yards; the point's
-- distance to a polygon over which it is is Detour's, dtNavMeshQuery::findNearestPoly's: the height between, less a
-- climb, at least 0) -> the floor, its distance (yards), whether another floor is as near; pace after each height
local function nearestFloor(A, px, pz, out, fl, m, z, pace)
	local best, bf, tie
	for i = 1, m do
		local h = heightAt(A, out[i], px, pz)
		if pace then pace() end
		local d = h and max(0, abs(h * CH - z) - CLIMB * CH)
		if not d then
		elseif not best or d < best then best, bf, tie = d, fl[i], false
		elseif d == best and fl[i] ~= bf then tie = true end
	end
	return bf, best, tie
end
function T.TileAt(x, y)
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil end
	return ty * 64 + tx, (31 - ty) * TILE, (31 - tx) * TILE
end

-- The floor of A's polygons holding (px, pz) a place stands on: the one nearest height z (nearestFloor), or with no
-- height the only one; its polygons first in out -> how many, its distance (yards; 0 with no height); or nil and why
-- ("floors": two as near, or with no height two holding the point, all of them left in out; "nowhere": none holds it).
-- out and fl are the caller's own scratch; pace as holdingAt's.
local function floorOf(A, px, pz, z, out, fl, pace)
	local m, floors = holdingAt(A, px, pz, out, fl, pace)
	if m == 0 then return nil, "nowhere" end
	local f, d, tie = 1, 0, floors > 1
	if z then f, d, tie = nearestFloor(A, px, pz, out, fl, m, z, pace) end
	if tie then return nil, "floors" end
	local n = 0
	for i = 1, m do
		if fl[i] == f then n = n + 1 out[n] = out[i] end
	end
	return n, d
end

-- the nearest point of polygon p of A to (px, pz) (cells), and its distance (cells)
local function nearestOn(A, p, px, pz)
	local e, n, pv, vx, vz = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz
	local best, bx, bz
	for j = 1, n do
		local a, c = pv[e + j], pv[e + j % n + 1]
		local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
		local L = ex * ex + ez * ez
		local t = L == 0 and 0 or max(0, min(1, ((px - vx[a]) * ex + (pz - vz[a]) * ez) / L))
		local qx, qz = vx[a] + t * ex, vz[a] + t * ez
		local dx, dz = qx - px, qz - pz
		local dd = dx * dx + dz * dz
		if not best or dd < best then best, bx, bz = dd, qx, qz end
	end
	if best then return bx, bz, sqrt(best) end
end
-- the point px, pz (cells) of an ADT in the cells of the one dx, dz over from it (dx along vx), where it is within
-- REACH of that one: the ADTs a place beside the mesh is looked for in (standing, T.Load)
local function within(px, pz, dx, dz)
	local r = REACH / CS
	local qx, qz = px - dx * CELLS, pz - dz * CELLS
	if qx >= -r and qx <= CELLS + r and qz >= -r and qz <= CELLS + r then return qx, qz end
end
local function transit(p) return p.node or p.transport or p.transfer or p.passage end

local function failedTile(A) return A == "fail" and "unreadable" or A == false and "nowhere" or "unread" end

-- The map's walkable point nearest world x, y at any distance (the player's rule, 2026-12-16: a player off the mesh is
-- routed from the nearest walkable spot): the locate buckets (LSTEP cells a side, every ADT's) in rings out from the
-- one holding the point, until a ring lies further than the nearest found -> its polygon, ADT key, x, y; or nil and
-- why ("nowhere": no polygon on the map; "unread"/"unreadable": an ADT it must read)
local BUCKET = LSTEP * CS -- yards a locate bucket
local function nearestAny(get, x, y, pace)
	local gi, gj = floor(x / BUCKET), floor(y / BUCKET)
	local edge = 32 * LSUB -- buckets from the map's middle to its edge
	local tiles, best, bq, bk, bx, by = {}, nil, nil, nil, nil, nil
	local function bucket(i, j)
		if i < -edge or i >= edge or j < -edge or j >= edge then return true end
		local k = keyAt(31 - floor(j / LSUB), 31 - floor(i / LSUB))
		if not k then return true end
		local B = tiles[k]
		if B == nil then B = get(k) tiles[k] = B end
		if B == nil or B == "fail" then return nil, failedTile(B) end
		if not B then return true end
		local list = B.loc[(j % LSUB) * LSUB + i % LSUB + 1]
		local px, pz = (y - B.y0) / CS, (x - B.x0) / CS
		for n = 1, list and #list or 0 do
			local q = list[n]
			local sx, sz, dd = nearestOn(B, q, px, pz)
			if not best or dd * CS < best then best, bq, bk, bx, by = dd * CS, q, B.key, B.x0 + sz * CS, B.y0 + sx * CS end
		end
		if pace then pace() end
		return true
	end
	for ring = 0, 2 * edge do
		if best and best <= (ring - 1) * BUCKET then break end
		for d = -ring, ring do
			local ok, why = bucket(gi + d, gj - ring)
			if ok and ring > 0 then ok, why = bucket(gi + d, gj + ring) end
			if ok and ring > 0 and d > -ring and d < ring then
				ok, why = bucket(gi - ring, gj + d)
				if ok then ok, why = bucket(gi + ring, gj + d) end
			end
			if not ok then return nil, why end
		end
	end
	if not bq then return nil, "nowhere" end
	return bq, bk, bx, by
end

-- Where a point stands: its polygons into out (four a polygon: polygon, ADT key, x, y) -> how many, or nil and why.
-- A place already located (a, p of this dataset) is checked: its polygon still holds it, and with a height is still on
-- the floor nearest it. Else T.Locate's one rule, Detour's dtNavMeshQuery::findNearestPoly: of the polygons within
-- REACH, the nearest; one the point is over at its distance there (nearestFloor's: the floor nearest the height),
-- any other (within RISE of the height, given one) at the distance to its nearest point (with no height, the polygons
-- holding the point are nearest, and the others only when none holds it, by their nearest points). A destination (not
-- allowEdge) stands only on a polygon holding it. cand and fl are the caller's scratch (a new one each when not given);
-- pace (a job's) is asked after each unit: a polygon's test, a first height read, a locate bucket.
local function standing(get, point, out, allowEdge, cand, fl, pace)
	local x, y, z = point.x, point.y, point.z
	local a, p = point.a, point.p
	cand, fl = cand or {}, fl or {}
	if a or p then
		if not (a and p and point.dataset and point.dataset == T.Dataset(point.c)) then return nil, "stale surface" end
		local A = get(a)
		if not A or A == "fail" then return nil, failedTile(A) end
		local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
		if point.floors then
			for i, q in ipairs(point.floors) do
				if not A.pn[q] or not holds(A, q, px, pz) then return nil, "invalid surface" end
				local j = (i - 1) * 4
				out[j + 1], out[j + 2], out[j + 3], out[j + 4] = q, a, x, y
			end
			return #point.floors
		end
		if not A.pn[p] then return nil, "invalid surface" end
		if point.contacts then
			local n = floorOf(A, px, pz, z, cand, fl, pace)
			if n ~= #point.contacts then return nil, "stale surface" end
			for i = 1, n do
				if cand[i] ~= point.contacts[i] then return nil, "invalid surface" end
				local j = (i - 1) * 4
				out[j + 1], out[j + 2], out[j + 3], out[j + 4] = cand[i], a, x, y
			end
			return n
		end
		-- (its polygon is its maker's, T.Locate's or a record's of this dataset; a point it does not hold, beside the
		-- mesh or read back from yards just outside an edge, stands at its point nearest on it: a walk's first leg, or
		-- its last, is the straight line between them)
		if holds(A, p, px, pz) then
			out[1], out[2], out[3], out[4] = p, a, x, y
		else
			local sx, sz = nearestOn(A, p, px, pz)
			out[1], out[2], out[3], out[4] = p, a, A.x0 + sz * CS, A.y0 + sx * CS
		end
		return 1
	end
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil, "nowhere" end
	local key = ty * 64 + tx
	local A = get(key)
	if A == false and not allowEdge then return nil, "no destination walking tile" end
	if A == nil or A == "fail" then return nil, failedTile(A) end
	local n, d
	local px, pz = A and (y - A.y0) / CS, A and (x - A.x0) / CS
	if A then
		n, d = floorOf(A, px, pz, z, cand, fl, pace)
		if not n and d == "floors" then return nil, "floors", A, cand end
	end
	if A and allowEdge and (z or not n) then
		local r = REACH / CS
		local best = n and d
		local bq, bk, bx, by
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
					local g = B.loc
					local bx0, bx1 = max(0, floor((qx - r) / LSTEP)), min(LSUB - 1, floor((qx + r) / LSTEP))
					local bz0, bz1 = max(0, floor((qz - r) / LSTEP)), min(LSUB - 1, floor((qz + r) / LSTEP))
					for gx = bx0, bx1 do
						for gz = bz0, bz1 do
							local list = g[gx * LSUB + gz + 1]
							for i = 1, list and #list or 0 do
								local q = list[i]
								local sx, sz, dd = nearestOn(B, q, qx, qz)
								if dd <= r and not holds(B, q, qx, qz) then
									local dist = dd * CS
									local h = z and heightAt(B, q, sx, sz)
									if z then dist = h and abs(h * CH - z) <= RISE and sqrt(dist * dist + (h * CH - z) ^ 2) end
									if dist and (not best or dist < best) then
										best, bq, bk, bx, by = dist, q, B.key, B.x0 + sz * CS, B.y0 + sx * CS
									end
								end
								if pace then pace() end
							end
						end
					end
				end
			end
		end
		if bq then
			out[1], out[2], out[3], out[4] = bq, bk, bx, by
			return 1
		end
	end
	-- (further than REACH from every polygon: off the mesh, at the map's walkable point nearest, any distance away)
	if not n and allowEdge then
		local q, k, qx, qy = nearestAny(get, x, y, pace)
		if not q then return nil, k end
		out[1], out[2], out[3], out[4] = q, k, qx, qy
		return 1
	end
	if not n then return nil, "nowhere" end
	for i = 0, n - 1 do out[4 * i + 1], out[4 * i + 2], out[4 * i + 3], out[4 * i + 4] = cand[i + 1], key, x, y end
	return n
end

-- Moving along the surface (Detour's dtNavMeshQuery::moveAlongSurface): T.Locate's move from the place it kept, and the
-- walk's corridor's (T.Steer)
local NODES, STACK = 64, 48 -- moveAlongSurface's: the tiny node pool's size and MAX_STACK
-- polygon key (ADT * 65536 + polygon) of map c, read already: its ADT and number
local function polyAt(c, key)
	local d = T.Maps[c]
	local A = d and adt(c, d, floor(key / 65536), nil, "mesh")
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
			if type(adt(c, d, s.oa, nil, "mesh")) == "table" then
				local ax, ay, bx, by = seamSpan(A,s.dir,s.lo,s.hi)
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
local function exitEdge(A,p,sx,sz,fx,fz)
	local e, n, pv, vx, vz = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz
	-- where the line leaves the polygon: of the edges its end is outside (holds' rule), the crossing nearest its
	-- start; none: it ends inside
	local out, jo = 1, nil
	for j = 1, n do
		local a, b = pv[e + j], pv[e + j % n + 1]
		local away, ne = outside(vx, vz, a, b, fx, fz)
		if away then
			local ex, ez = vx[b] - vx[a], vz[b] - vz[a]
			local ns = ex * (sz - vz[a]) - ez * (sx - vx[a])
			local f = ns < 0 and ns / (ns - ne) or 0
			if f < out then out, jo = f, j end
		end
	end
	return jo,out
end

-- Search portals intersecting the movement disk. VIS holds the path to
-- the requested polygon, or the first polygon containing the endpoint.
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
		if key == to then found = i break end
		if not to and A then
			local px,pz = (y-A.y0)/CS,(x-A.x0)/CS
			if not exitEdge(A,p,px,pz,px,pz) then found = i break end
		end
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
local function locGet(key) return adt(locC, locD, key, nil, true) end
-- the synchronous locate's scratch (T.Locate, T.Load, T.InPassage: none yields, so one at a time is ever in it)
local locOut, locPt, locCand, locFL = {}, {}, {}, {}

function T.Locate(c, x, y, z, was)
	local d = T.Maps[c]
	local state = not d and answer(name(c))
	if state == "none" then return nil, "no map" end
	if d and d.corrupt or state == "corrupt" then return nil, "unreadable" end
	if not d or not d.partOf then return nil, "unread" end
	local dataset = T.Dataset(c)
	if not z and was and was.c == c and was.dataset == dataset then
		local A = adt(c, d, was.a, nil, "mesh")
		if A and A ~= "fail" then
			local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
			-- (kept, its point the one last located on it: the next move begins there)
			if not was.gap and holds(A, was.p, px, pz) then
				if was.x~=x or was.y~=y then was.contacts=nil end
				was.x, was.y = x, y
				return was
			end
			-- (moved along the surface from was's point on its polygon, off the mesh its nearest point)
			local nextAt = T.Advance(was,x,y)
			if nextAt then return nextAt end
			-- left by an edge no portal crosses, with no height given: within REACH of was's polygon kept on it at its point
			-- nearest (Detour's moveAlongSurface keeps a move on the surface it is on; a body changes floors only by a
			-- portal or a fall). Taken as the polygon nearest at was's height, the ground under the Orgrimmar gate's deck
			-- stood the player there whenever they brushed its parapet (2026-12-10), and a player beside Ironforge's Great
			-- Forge went onto a component they never stood on (M9). Further out it has fallen: the floor nearest at was's
			-- height where it left it
			local bx, bz, dd = nearestOn(A, was.p, px, pz)
			if dd <= REACH / CS then
				local ax, ay = A.x0 + bz * CS, A.y0 + bx * CS
				if was.x == ax and was.y == ay and was.gap == dd * CS then return was end
				return {c=c,dataset=dataset,a=was.a,p=was.p,x=ax,y=ay,gap=dd * CS}
			end
			if not A.loc then return nil, "unread" end
			local h = heightAt(A, was.p, bx, bz)
			z = h and h * CH
		end
	end
	locC, locD = c, d
	locPt.x, locPt.y, locPt.z = x, y, z
	local m, why = standing(locGet, locPt, locOut, true, locCand, locFL)
	if not m then return nil, why end
	-- (the polygon holds the point (holds' one rule), or its point nearest within REACH is the place's point, the yards
	-- between its gap)
	local B = locGet(locOut[2])
	local gap = not holds(B, locOut[1], (y - B.y0) / CS, (x - B.x0) / CS) and sqrt((locOut[3] - x) ^ 2 + (locOut[4] - y) ^ 2) or nil
	if was and m == 1 and not was.contacts and was.c == c and was.dataset == dataset
		and was.a == locOut[2] and was.p == locOut[1] and was.x == locOut[3] and was.y == locOut[4]
		and was.gap == gap then
		return was
	end
	local at={c=c,dataset=dataset,a=locOut[2],p=locOut[1],x=locOut[3],y=locOut[4],gap=gap}
	if m>1 then
		at.contacts={}
		for i=1,m do at.contacts[i]=locOut[4*i-3] end
	end
	return at
end

-- one unit toward reading what T.Locate reads at world point x, y of map c (the ADT under it, those within REACH of
-- it, and off the mesh those nearestAny's rings reach), each kept in hold while the caller keeps hold (other readers'
-- reads never push it out): true once T.Locate there says something other than "unread"; false to ask again
function T.Load(c, x, y, hold)
	local d = T.WalkMaps(c)
	if d == true then return false end
	if not d then return true end
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	local key = keyAt(tx, ty)
	if not key then return true end
	local A = adt(c, d, key, hold)
	if A == nil then return false end
	if A == "fail" then return true end
	if A then
		local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
		for dx = -1, 1 do
			for dz = -1, 1 do
				local k = (dx ~= 0 or dz ~= 0) and within(px, pz, dx, dz) and keyAt(tx - dx, ty - dz)
				if k and adt(c, d, k, hold) == nil then return false end
			end
		end
	end
	locPt.x, locPt.y, locPt.z = x, y, nil
	local _, why = standing(function(k) return adt(c, d, k, hold) end, locPt, locOut, true, locCand, locFL)
	return why ~= "unread"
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
		T.Worked()
		if not task.more() then coroutine.yield() end
	end
	local co = coroutine.create(function() return body(task) end)
	function task.resume(more, tracing)
		task.more, task.tracing = more or always, tracing
		local was = running
		running = task
		local ok, a, b, c = coroutine.resume(co)
		running = was
		if not ok then error(WC.Stacked(co, a), 0) end
		if coroutine.status(co) == "dead" then return true, a, b, c end
		return false
	end
	return task
end
function T.Footing(hold, walk, position, prior)
	return job(function(J)
		while true do
			local x,y,_,c = position()
			if not c or T.Load(c,x,y,hold) and (not walk or T.Hold(walk,hold))
				and (not prior or T.Load(prior.c,prior.x,prior.y,hold)) then return end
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
		local hold, cand, fl = {}, {}, {}
		for _, p in ipairs(points) do
			local A = need(J, inst, d, select(1, T.TileAt(p.x, p.y)) or -1, hold, true)
			if A == nil then return nil end
			if A then
				local m = floorOf(A, (p.y - A.y0) / CS, (p.x - A.x0) / CS, p.z, cand, fl, J.pace)
				local one
				for i = 1, m or 0 do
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

-- The dataset digest covers the polygons. Which components are fixed also
-- affects the tags below and is supplied separately by the map header.
local function savedTiles(inst, d)
	if type(d.dataset) ~= "string" then return end
	if not d.savedTiles then
		local saved = WowCompanionGroundDB[inst]
		local fixed = T.Game.Pack(d.fixed)
		if type(saved) ~= "table" or saved.format ~= 1 or saved.dataset ~= d.dataset
			or saved.fixed ~= fixed or type(saved.tiles) ~= "table" then
			saved = {format=1, dataset=d.dataset, fixed=fixed, tiles={}}
			WowCompanionGroundDB[inst] = saved
		end
		d.savedTiles = saved.tiles
	end
	return d.savedTiles
end

local function sampleGround(inst, d, key)
	return groundJob(function(J, read)
		local saved = savedTiles(inst, d)
		if saved and saved[key] then
			local ok, tile = pcall(T.Game.Unpack, saved[key])
			if ok and type(tile) == "table" and tile.key == key and type(tile.kinds) == "string"
				and #tile.kinds == COMPENDIUM * COMPENDIUM and type(tile.spread) == "string"
				and #tile.spread == #tile.kinds and type(tile.floors) == "table" and type(tile.changes) == "table" then
				read.kinds, read.spread, read.floors, read.changes = tile.kinds, tile.spread, tile.floors, tile.changes
				return true
			end
			saved[key] = nil
		end
		local A = need(J, inst, d, key, {}, true)
		if not A then d.ground[key] = nil return nil end
		local surf = {}
		local changes, work = {}, 0
		for p = 1, A.np do
			local c = A.pc[p]
			local component = byte(d.fixed, c + 1) > 0 and 1 or c + 2
			local tag = A.pw[p] and -component or component
			local sums, counts = {}, {}
			-- the polygon's detail mesh (heightAt's)
			for t = 1, trisOf(A, p) do
				local ax, az, ha = corner(A, p, t, 0)
				local bx, bz, hb = corner(A, p, t, 1)
				local cx, cz, hc = corner(A, p, t, 2)
				local den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
				if den ~= 0 then
					local x0, x1 = min(ax, bx, cx), max(ax, bx, cx)
					local z0, z1 = min(az, bz, cz), max(az, bz, cz)
					-- the triangle's terms read once, not at every sample (the same sums in the same order:
					-- the same answers; each sample's table reads were most of an ADT's 0.36 s, 2026-12-10)
					local ax1, az1, ax2, az2 = bz - cz, cx - bx, cz - az, ax - cx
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
		local k, s = groundBytes(kinds, J.pace), groundBytes(spread, J.pace)
		if saved then
			saved[key] = T.Game.Pack({key=key, kinds=k, spread=s, floors=floors, changes=changes})
		end
		read.kinds, read.spread, read.floors, read.changes = k, s, floors, changes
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
		if partAt(d, key) == 0 then return false end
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
-- A crossing row stores x, y, both polygon keys, the edge or seam,
-- seconds, parent, incoming polygon, heap position, priority and region.
local huge = math.huge
local function push(H, n, f)
	local i = n[9]
	if not i then
		i = H.n+1
		H.n = i
	end
	while i > 1 do
		local j = floor((i+2)*0.25)
		local p = H[j]
		if p[10] <= f then break end
		H[i], p[9] = p, i
		i = j
	end
	H[i], n[9], n[10] = n, i, f
end

local function sink(H, i, n)
	local last = H.n
	local f = n[10]
	while true do
		local j = i*4-2
		if j > last then break end
		local m = j
		local p = H[j]
		for k = j+1,min(j+3,last) do
			local q = H[k]
			if q[10] < p[10] then m,p = k,q end
		end
		if f <= p[10] then break end
		H[i], p[9] = p, i
		i = m
	end
	H[i], n[9] = n, i
end

-- A search owns its buffers until Close. Recycling a page releases
-- a thousand rows at once, without a long cleanup slice.
local pointPages, polygonPages = {}, {}
local function nextPage(buffer)
	local pool = buffer.pool
	local page = pool[#pool] or {}
	if #pool > 0 then pool[#pool] = nil end
	buffer[#buffer+1],buffer.page = page,page
	return 1
end

local function release(buffer)
	local pool = buffer.pool
	for i = 1,min(#buffer,8-#pool) do pool[#pool+1] = buffer[i] end
end

local function point(W, x, y, a, b, aux, region)
	local buf = W.points
	local i = buf.at+1
	if i > 1024 then i = nextPage(buf) end
	buf.at = i
	local n = buf.page[i]
	if n then
		n[1], n[2], n[3], n[4], n[5] = x, y, a, b, aux
		n[6], n[7], n[9], n[11] = nil, nil, nil, region
	else
		n = {x,y,a,b,aux,nil,nil,nil,nil,nil,region}
		buf.page[i] = n
	end
	return n
end

-- Register the same samples on both sides as soon as either polygon
-- is expanded. A neighbouring tile need not have been decoded yet.
local function polygon(W,key,p)
	local tile = W.tiles[key]
	if not tile then tile = {} W.tiles[key] = tile end
	local list = tile[p]
	if list then return list end
	local buf = W.polygons
	local i = buf.at+1
	if i > 1024 then i = nextPage(buf) end
	buf.at = i
	list = buf.page[i]
	if list then
		list.region = false
		for j = 1,#list do list[j] = nil end
	else
		list = {region=false}
		buf.page[i] = list
	end
	tile[p] = list
	return list
end

local function cross(W,list,other,via,there,aux,x,y,dx,dy,m)
	for i = 1,m do
		local t = (i-0.5)/m
		local v = point(W,x+dx*t,y+dy*t,via,there,aux,list.region)
		list[#list+1],other[#other+1] = v,v
	end
end

local function portals(W,A,p,list)
	neighbours(A,p)
	local base, e, count = A.key*65536, (p-1)*NVP, A.pn[p]
	local via, pv, tile = base+p, A.pv, W.tiles[A.key]
	local vx,vz,x0,y0 = A.vx,A.vz,A.x0,A.y0
	list.region = base+plane2(A.b,A.org,A.np,p)
	for j = 1,count do
		local ej = e+j
		local q = A.nb[ej]
		if q then
			local other = tile[q] or polygon(W,A.key,q)
			if not other.region then
				local edge = p<q and ej or (q-1)*NVP+A.ne[ej]
				local a,b = pv[edge],pv[edge%NVP==0 and edge-NVP+1 or edge+1]
				local x,y = x0+vz[a]*CS,y0+vx[a]*CS
				local dx,dy = x0+vz[b]*CS-x,y0+vx[b]*CS-y
				cross(W,list,other,via,base+q,edge,x,y,dx,dy,max(1,ceil(sqrt(dx*dx+dy*dy)/CROSS)))
			end
		end
		local seams = A.seam[ej]
		if seams then
			for i = 1,#seams do
				local s = seams[i]
				local other = polygon(W,s.oa,s.op)
				if not other.region then
					local x,y,bx,by = seamSpan(A,s.dir,s.lo,s.hi)
					cross(W,list,other,via,s.oa*65536+s.op,s,x,y,bx-x,by-y,s.m)
				end
			end
		end
	end
end

local function cheaper(a,b) return a[6]<b[6] end
local function potential(W,v)
	local x,y = v[1],v[2]
	local dx,dy = W.gx-x,W.gy-y
	local h = sqrt(dx*dx+dy*dy)
	if W.drops then return h*W.fast end
	local id = v[11]
	local list = W.filters[id]
	if not list then
		list = {}
		for row in pairs(W.field.entries[id] or NONE) do list[#list+1] = row end
		table.sort(list,cheaper)
		W.filters[id]=list
	end
	local best = huge
	for i=1,#list do
		local row=list[i]
		local g=row[6]
		if g>=best then break end
		local a=row[1]
		local dx = x<a[1] and a[1]-x or x>a[3] and x-a[3] or 0
		local dy = y<a[2] and a[2]-y or y>a[4] and y-a[4] or 0
		local d = dx*dx+dy*dy
		local room = best-g
		if d<room*room then
			best = g+sqrt(d)
			if best<=h+W.offset then return h*W.fast end
		end
	end
	return max(h,best-W.offset)*W.fast
end

local function finishAt(W,n,via,g)
	local gp = W.goals[via]
	if not gp then return end
	local dx,dy = gp[1]-n[1],gp[2]-n[2]
	local cost = g+sqrt(dx*dx+dy*dy)*gp[4]+gp[3]
	if cost < W.best then
		W.best, W.meet, W.last = cost,n,via
	end
end

local function dropTakeoff(A,k)
	return A.x0 + A.tz[k]*CS, A.y0 + A.tx[k]*CS
end

local function landingCell(A,k)
	return floor(A.lx[k])%CELLS, floor(A.lz[k])%CELLS
end

local function dropLanding(lk,cx,cz)
	return (31-floor(lk/64))*TILE+(cz+0.5)*CS, (31-lk%64)*TILE+(cx+0.5)*CS
end

local function descend(W,A,p,n,via)
	if not (A.r0[1][p] or A.r0[2][p] or A.r0[3][p]) then return end
	if not dropsOf(A,p) then error("invalid drop",0) end
	for list = 1,3 do
		local k0,k1 = A.r0[list][p],A.r1[list][p]
		if k0 then
			for k = k0,k1 do
				local cx,cz = landingCell(A,k)
				local land = A.lk[k]*65536+A.lq[k]
				local id = (land*CELLS+cx)*CELLS+cz
				local v = W.landings[id]
				if not v then
					local x,y = dropLanding(A.lk[k],cx,cz)
					v = point(W,x,y,land)
					W.landings[id] = v
				end
				if v[9] ~= 0 then
					local tx,ty = dropTakeoff(A,k)
					local dx,dy = tx-n[1],ty-n[2]
					local ex,ey = v[1]-tx,v[2]-ty
					local g = n[6]+(sqrt(dx*dx+dy*dy)+sqrt(ex*ex+ey*ey))*W.sr
					if not v[6] or g < v[6] then
						v[5],v[6],v[7],v[8] = k,g,n,via
						push(W.open,v,g+potential(W,v))
					end
				end
				if k%32 == 0 then W.pace() end
			end
		end
	end
end

local function expand(W,n,via,H)
	local key,p = floor(via/65536),via%65536
	local tile = W.tiles[key]
	local list = tile and tile[p] or polygon(W,key,p)
	tile = W.tiles[key]
	local A = tile.A
	if not A then
		A = W.get(key)
		if not A then return false end
		tile.A = A
	end
	if not list.region then portals(W,A,p,list) end
	local inv = A.pw[p] and W.ss or W.sr
	local x,y,cost = n[1],n[2],n[6]
	for i = 1,#list do
		local v = list[i]
		local old = v[6]
		if not old or old > cost then
			local dx,dy = x-v[1],y-v[2]
			local g = cost+sqrt(dx*dx+dy*dy)*inv
			if not old or g < old then
				local f
				if old and v[9] ~= 0 then f = v[10]+(g-old)
				else
					if old and W.field and v[10] < W.best and v[10] > W.checked then
						-- A lower price reached a point already expanded. Bring
						-- the region search up to its old priority before retrying.
						W.checked = v[10]
						if not W.field.advance(W.checked) then return false end
					end
					v[9]=nil
					f = g+potential(W,v)
				end
				v[6],v[7],v[8] = g,n,via
				push(H,v,f)
			end
		end
	end
	if W.goals[via] then finishAt(W,n,via,cost) end
	if W.drops and not A.pw[p] then descend(W,A,p,n,via) end
	return true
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
-- it holds that is not the start itself. Nothing is made: the corners are the portals'
-- own ends.
-- -> the index in items of the last corner's portal (i0 - 1 - #pre: none), and stop's index when it stopped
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
			if s and (corner[1] ~= sx or corner[2] ~= sy) then return ai, s end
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
			fixed[#fixed + 1] = { i, l[1] + (r[1] - l[1]) * t, l[2] + (r[2] - l[2]) * t, nil, false, it[4] }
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
				pts[#pts + 1] = { x = c[1], y = c[2], speed = sp, item = a[1] + 0.5, ca = c.ca, cx = c.cx, cz = c.cz }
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
				pts[#pts + 1] = { x = l[1] + ux * f, y = l[2] + uy * f, speed = sp, item = a[1] + 0.5 }
			end
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = run, drop = true, item = b[1] }
		else
			pts[#pts + 1] = { x = b[2], y = b[3], z = b[4], speed = sp, item = b[1] }
		end
		if k % 8 == 0 then pace() end
	end
	return pts
end

local function straighten(W, chain, vias, pace)
	local run = W.run
	local items = {}
	local s = chain[1]
	local sx, sy, sz = s[1], s[2], W.from.z
	items[1] = { "F", W.from.x, W.from.y, sz, false, run }
	if sx ~= W.from.x or sy ~= W.from.y then items[2] = { "F", sx, sy, sz, false, run } end
	W.startItem = #items
	for idx = 2, #chain do
		local n = chain[idx]
		local via = vias[idx]
		local sp = W.speed(via)
		if n[4] then
			local aux, ax, ay, bx, by = n[5]
			local pa, pb
			if type(aux) == "table" then
				ax, ay, bx, by = seamSpan(W.adtOf(aux.a), aux.dir, aux.lo, aux.hi)
				pa, pb = { ax, ay }, { bx, by }
			else
				local A = W.adtOf(floor(n[3]/65536))
				local a, c = A.pv[aux], A.pv[aux%NVP==0 and aux-NVP+1 or aux+1]
				ax, ay, bx, by = wx(A, a), wy(A, a), wx(A, c), wy(A, c)
				-- (a portal's ends are vertices: a corner made of one keeps its cells, T.Sight's)
				pa = { ax, ay, ca = A.key, cx = A.vx[a], cz = A.vz[a] }
				pb = { bx, by, ca = A.key, cx = A.vx[c], cz = A.vz[c] }
			end
			local fr, to = via, vias[idx+1]
			if fr ~= to then
				local fa, fp = W.adtOf(floor(fr / 65536)), fr % 65536
				local ta, tp = W.adtOf(floor(to / 65536)), to % 65536
				local cfx, cfy = centroid(fa, fp)
				local ctx, cty = centroid(ta, tp)
				local dx, dy = ctx - cfx, cty - cfy
				local mx, my = (pa[1] + pb[1]) / 2, (pa[2] + pb[2]) / 2
				local left, right = pa, pb
				if dx * (pa[2] - my) - dy * (pa[1] - mx) <= 0 then left, right = pb, pa end
				local sf, st = W.speed(fr), W.speed(to)
				-- a shore portal begins where the search crossed it
				local lx, ly = right[1] - left[1], right[2] - left[2]
				local L2 = lx * lx + ly * ly
				local t0 = L2 > 0 and max(0, min(1, ((n[1] - left[1]) * lx + (n[2] - left[2]) * ly) / L2)) or 0.5
				if sf ~= st then items[#items + 1] = { "S", left, right, sf, st, t0, fr, to }
				else items[#items + 1] = { "P", left, right, sp, fr, to } end
			end
		elseif idx < #chain then
			-- Only the sampled midpoint has a verified landing.
			local A, k = W.adtOf(floor(via / 65536)), n[5]
			local takeoff = { dropTakeoff(A,k) }
			local nx, ny = n[1], n[2]
			items[#items + 1] = { "P", takeoff, takeoff, sp, via, false, drop = true }
			items[#items + 1] = { "F", nx, ny, nil, true, run, node = idx }
		else
			local gp = W.goals[via]
			local nz = W.to.z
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
-- written offline by wc-nav pack); verified against coordinates so stale or synthetic places fall back to standing().
local function packedComps(d, p)
	if not (p and transit(p) and p.id and d and d.places) then return nil end
	local e = d.places[p.id]
	if not (e and e[1] == p.x and e[2] == p.y and e[3] == (p.z or false)) then return nil end
	local set = {}
	for i = 4, #e do set[e[i]] = true end
	return set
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

-- Relax a tile region to free space. A crossing of a continuous seam
-- belongs to an interval, whose distance to any other interval is a
-- lower bound even after the funnel has moved the crossing.
local GATE_MAX = TILE / 16
local function exits(A,r)
	if not A.gates then
		local gates = {}
		local b,o,n = A.b,A.os,A.ns
		for i = 1,n do
			local dir = byte(b,o+i)
			local p = plane2(b,o+n,n,i)+1
			local q = plane2(b,o+7*n,n,i)+1
			local lo = plane2(b,o+4*n,n,i)
			local len = byte(b,o+6*n+i)
			if p > A.np or dir < 1 or dir > 4 then return nil end
			local region = plane2(b,A.org,A.np,p)
			local list = gates[region]
			if not list then list = {} gates[region] = list end
			local ax,ay,bx,by = seamSpan(A,dir,lo,lo+len)
			local key = beyondKey(A,dir)
			if not key then return nil end
			local prev = list[#list]
			if prev and prev[5]==key and prev[3]==ax and prev[4]==ay and bx-prev[1]+by-prev[2]<=GATE_MAX then
				prev[3],prev[4] = bx,by
				prev[#prev+1] = q
			else list[#list+1] = {ax,ay,bx,by,key,q} end
			if i%64 == 0 then running.pace() end
		end
		A.gates = gates
	end
	return A.gates[r] or NONE
end

local function gap(a,b)
	local x,y = max(0,a[1]-b[3],b[1]-a[3]),max(0,a[2]-b[4],b[2]-a[4])
	return sqrt(x*x+y*y)
end

local function outside(b,A,r)
	if not b.region then
		local region = plane2(A.b,A.org,A.np,b[6])
		for j=7,#b do
			if plane2(A.b,A.org,A.np,b[j]) ~= region then region = -1 break end
		end
		b.region = region
	end
	return b.region ~= r
end
-- Reverse search over region boundaries. Every path through a region
-- costs at least the length of its chord at the faster speed. Erasing
-- repeated visits to the same region can only shorten that relaxation.
--
-- A gate carries a constant lower bound [6] and an affine one with ends
-- [11,12]. Project a chord onto the line between gate centres. The
-- minimum over the input gate occurs at an end or the intersection of
-- the bounds. Propagate both ends, rounding down to eighths of a yard.
-- Take componentwise minima over arrivals. [13] bounds the envelope
-- from above, so a costlier arrival cannot improve it.
local function field(W)
	local H,seen,targets,entries = {n=0},{},{},{}
	local start = {W.gx,W.gy,W.gx,W.gy}
	local dest = {W.from.x,W.from.y,W.from.x,W.from.y}
	local best = huge
	local s = W.fromStands
	for i = 0,s.m-1 do
		local p,key = s.out[4*i+1],s.out[4*i+2]
		local A = W.adtOf(key)
		targets[key*65536+plane2(A.b,A.org,A.np,p)] = true
	end
	for via in pairs(W.goals) do
		local v = {W.gx,W.gy,W.gx,W.gy,floor(via/65536),via%65536}
		push(H,{v,[6]=0,[11]=0,[12]=0},gap(v,dest))
	end
	local result = {entries=entries,heap=H,x=W.gx,y=W.gy}
	local function visit(row, A, r)
		local key,a,g = A.key,row[1],row[6]
		local rid = key*65536+r
		local group = entries[rid]
		if not group then group = {} entries[rid] = group end
		group[row] = true
		if W.filters and W.filters[rid] then
			result.dirty = true
			if #W.filters[rid] == 0 then result.opened = true end
			W.filters[rid] = nil
		end
		if targets[rid] then best = min(best,g+gap(a,dest)) end
		local list = exits(A,r)
		if not list then return false end
		local back = row[2]
		local ax,ay,bx,by = a[1],a[2],a[3],a[4]
		for j = 1,#list do
			local b = list[j]
			local v = seen[b]
			if (not v or v[13] > g) and (b[5] ~= back or outside(b,row[3],row[4])) then
				local dx = b[1]>bx and b[1]-bx or ax>b[3] and ax-b[3] or 0
				local dy = b[2]>by and b[2]-by or ay>b[4] and ay-b[4] or 0
				local t = g+sqrt(dx*dx+dy*dy)
				if not v or v[13] > t then
					if not v then
						v = {b,key,A,r,gap(b,start),huge,gap(b,dest),nil,nil,nil,huge,huge,huge}
						seen[b] = v
					end
					if t < v[5] then t = v[5] end
					local ux,uy = b[1]+b[3]-ax-bx,b[2]+b[4]-ay-by
					local d = sqrt(ux*ux+uy*uy)
					if d>0 then ux,uy=ux/d,uy/d end
					local skew = ux*(bx-ax)+uy*(by-ay)
					local ga,gb = row[11],row[12]
					local low = min(max(ga,g),max(gb,g)-skew)
					if (ga-g)*(gb-g)<0 then low=min(low,g-skew*(g-ga)/(gb-ga)) end
					local u,z = low+ux*(b[1]-ax)+uy*(b[2]-ay),low+ux*(b[3]-ax)+uy*(b[4]-ay)
					if u<=t and z<=t then u,z=t,t end
					u,z=floor(u*8)*0.125,floor(z*8)*0.125
					local scalar = max(floor(t*8)*0.125,min(u,z))
					if u < v[11] or z < v[12] or scalar < v[6] then
						v[11],v[12] = min(v[11],u),min(v[12],z)
						v[6] = min(scalar,v[6])
						v[13] = max(v[6],v[11],v[12])
						push(H,v,v[6]+v[7])
					end
				end
			end
		end
		return true
	end

	function result.advance(untilCost,limit)
		local J = running
		result.opened = false
		while H.n > 0 do
			local row,tail = H[1],H[H.n]
			if untilCost then
				if (row[10]-W.offset)*W.fast > untilCost or untilCost == huge and result.opened then break end
			elseif row[10] >= best then break end
			local a = row[1]
			local key = a[5]
			if limit and not W.hold[W.inst4096+key] then
				local price = (row[10]-W.offset)*W.fast
				if price > limit then return price,true end
			end
			H[H.n],H.n,row[9] = nil,H.n-1,nil
			if H.n > 0 then sink(H,1,tail) end
			local A = need(J,W.inst,W.d,key,W.hold,"regions")
			if not A then return nil end
			local previous
			for k = 6,#a do
				if a[k] > A.np then return nil end
				local r = plane2(A.b,A.org,A.np,a[k])
				if r ~= previous then
					previous = r
					if not visit(row,A,r) then return nil end
					J.pace()
				end
			end
		end
		return max(0,best-W.offset)*W.fast
	end
	return result
end

-- A walk searched and straightened (T.Walk's header). With walk.crossings the search's chain of crossings and
-- the polygons they lead on in are answered instead; given them (T.Split's), only that chain is straightened.
local function stepWalk(W, to, walk, J, boundOnly, limit, chain, via)
	if not chain then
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
		local function get(key) return need(J, inst, d, key, hold, not W.drops and "mesh") end
		W.get = get
		local contact = contacts(J, inst, d, hold, true)
		if not W.fromComps then
			local out = {}
			local m, why = standing(contact, W.from, out, transit(W.from), nil, nil, J.pace)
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
		local gm, gwhy = standing(contact, to, gout, transit(to), nil, nil, J.pace)
		if not gm then
			walk.reason = gwhy == "nowhere" and T.NO_FOOTING or gwhy
			return
		end
		-- the goal's polygons: the point on each and the seconds from it to the goal (run, off the mesh)
		local goals, want = {}, {}
		for i = 0, gm - 1 do
			local p, key, x, y = gout[4 * i + 1], gout[4 * i + 2], gout[4 * i + 3], gout[4 * i + 4]
			local dx, dy = x - to.x, y - to.y
			goals[key * 65536 + p] = { x, y, sqrt(dx * dx + dy * dy) * W.sr, hold[inst * 4096 + key].pw[p] and W.ss or W.sr }
			want[hold[inst * 4096 + key].pc[p]] = true
		end
		-- the start's components lead to the goal's (the map's drops), or there is no way
		if not connected(W, W.fromComps, want, J) then walk.reason = "no way" return end
		W.to, W.gx, W.gy, W.goals = to, to.x, to.y, goals
		if not W.drops then
			W.filters = nil
			-- Each region allows a straight chord all the way to the requested
			-- coordinates, including any off-mesh leg. By the triangle inequality
			-- the field to one goal bounds another in the same region after
			-- subtracting their separation.
			local region
			for via in pairs(goals) do
				local A = W.adtOf(floor(via/65536))
				local id = A.key*65536+plane2(A.b,A.org,A.np,via%65536)
				if region and region~=id then region=to break end
				region=id
			end
			local cached = W.fields[region]
			if not cached then
				cached = field(W)
				if not cached then walk.reason = "unreadable" return end
				W.fields[region] = cached
			end
			W.field = cached
			local dx,dy = cached.x-W.gx,cached.y-W.gy
			W.offset = sqrt(dx*dx+dy*dy)
			walk.bound,walk.pending = W.field.advance(nil,boundOnly and limit)
			if not walk.bound then walk.reason = "unreadable" return end
			if walk.bound == huge then walk.reason = "no way" return end
		end
		if boundOnly then return end
		W.best, W.meet, W.last = huge, nil, nil
		W.checked = walk.bound or 0
		local open = W.open
		local function rekey()
			if W.field then W.field.dirty = false end
			for i = 1,open.n do
				local v = open[i]
				v[10] = v[6]+potential(W,v)
				if i%128 == 0 then J.pace() end
			end
			for i = floor((open.n+2)*0.25),1,-1 do
				sink(open,i,open[i])
				if i%64 == 0 then J.pace() end
			end
		end
		W.filters = {}
		rekey()
		local s = W.fromStands
		for i = 0,s.m-1 do
			local p,key,x,y = s.out[4*i+1],s.out[4*i+2],s.out[4*i+3],s.out[4*i+4]
			local via = key*65536+p
			local start = W.starts[i]
			if not start then
				-- (from a body beside the mesh, the yards to its point on it run, as the goal's yards off it are)
				local dx,dy = x-W.from.x,y-W.from.y
				start = {x,y,via,nil,nil,sqrt(dx*dx+dy*dy)*W.sr}
				W.starts[i] = start
				if not expand(W,start,via,open) then walk.reason = "unreadable" return end
			else finishAt(W,start,via,start[6]) end
			J.pace()
		end
		for gk in pairs(goals) do
			local tile = W.tiles[floor(gk/65536)]
			local list = tile and tile[gk%65536] or NONE
			for i = 1,#list do
				local v = list[i]
				if v[6] then finishAt(W,v,gk,v[6]) end
			end
			local landed = W.closedLandings[gk] or NONE
			for i = 1,#landed do finishAt(W,landed[i],gk,landed[i][6]) end
			J.pace()
		end
		while open.n > 0 do
			local n = open[1]
			if n[10] >= W.best then
				-- Every cheaper route has a reverse entry below the incumbent
				-- in each region it visits. Refresh affected priorities before
				-- accepting a route.
				if W.field and not W.field.advance(W.best) then walk.reason = "unreadable" return end
				if W.field and W.field.dirty then rekey() else break end
			else
				local last = open[open.n]
				open[open.n],open.n,n[9] = nil,open.n-1,0
				if open.n > 0 then sink(open,1,last) end
				local via = n[3]
				if n[4] then
					if via == n[8] then via = n[4] end
				else
					local landed = W.closedLandings[via]
					if not landed then landed = {} W.closedLandings[via] = landed end
					landed[#landed+1] = n
				end
				walk.expanded = walk.expanded+1
				if not expand(W,n,via,open) then walk.reason = "unreadable" return end
				J.pace()
			end
		end
		if not W.meet then walk.reason = "no way" return end
		walk.searched = W.best
		local back,n = {},W.meet
		while n do
			back[#back+1] = n
			n = n[7]
			if #back%256 == 0 then J.pace() end
		end
		chain,via = {},{}
		for j = #back,1,-1 do
			local v = back[j]
			chain[#chain+1],via[#chain+1] = v,v[8]
		end
		chain[#chain+1],via[#chain+1] = {},W.last
		if walk.crossings then return chain, via end
	end
	local d, inst = W.d, W.inst
	local pts, items = straighten(W, chain, via, J.pace)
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
	local cells, at = { { chain[1][3], W.startItem } }, {}
	for i, it in ipairs(items) do
		-- (a takeoff's portal enters no cell: the landing's is the landing's own, the next stretch's start)
		if (it[1] == "P" and not it.drop) or it[1] == "S" then cells[#cells + 1] = { it[#it], i }
		elseif it[1] == "F" and it[5] then
			local n = chain[it.node]
			cells[#cells + 1] = { n[3], i }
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
	local last = via[#chain]
	local first = chain[1]
	walk.seconds, walk.path = seconds, path
	walk.startpoint = { c=inst, dataset=T.Dataset(inst), a=floor(first[3]/65536), p=first[3]%65536, x=W.from.x, y=W.from.y }
	walk.endpoint = { c=inst, dataset=T.Dataset(inst), a=floor(last / 65536), p=last % 65536, x=to.x, y=to.y }
	walk.corridor = { cells = cells, items = items, at = at, cum = cum, corner = corner, inst = inst,
		run = W.run, swim = W.swim, adts = adts }
end

local function frontier(from, speeds, closures, drops)
	local fast = 1/max(speeds.run,speeds.swim)
	local W = { inst = from.c, from = from, drops = drops,
		run = speeds.run, swim = speeds.swim, sr = 1 / speeds.run, ss = 1 / speeds.swim,
		fast = fast, inst4096 = from.c*4096, hold = {}, closures = closures or {},
		open = {n=0}, tiles = {}, starts = {}, landings = {}, closedLandings = {},
		fields = {},
		points = {pool=pointPages,at=1024}, polygons = {pool=polygonPages,at=1024} }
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
function T.WalkFrom(from, speeds, closures, policy, hold)
	local S, sources = {}, {}
	local function search(mode,to,walk,J,boundOnly,limit)
		local W = sources[mode]
		if not W then
			W = frontier(from,speeds,closures,mode=="fastest")
			sources[mode] = W
		end
		W.pace = J.pace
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
			if hold then
				while not T.Hold(walk,hold) do J.pace() end
			end
			S.busy = false
		end)
		function walk.Step(more, tracing)
			if walk.done then return true end
			local done = J.resume(more, tracing)
			if done then walk.done, J = true, nil end
			return done
		end
		return walk
	end
	function S.Close()
		if sources then
			for _, W in pairs(sources) do
				release(W.points)
				release(W.polygons)
			end
			sources = nil
		end
	end
	return S
end

function T.Walk(from, to, speeds)
	return T.WalkFrom(from, speeds, nil, nil, {}).To(to)
end

-- The stretch every walk from one place to each of tos follows: one search's
-- labels form a tree, so their ways share crossings up to the last one common
-- to all, where they part. -> a job like T.Walk's, its walk ending at that
-- crossing (nil path and reason "parted" when they part at the start).
function T.Split(from, tos, speeds, drops, hold)
	local walk = { expanded = 0, drops = 0 }
	local W = frontier(from, speeds, nil, drops)
	local J = job(function(J)
		W.pace = J.pace
		local first, k
		for i, to in ipairs(tos) do
			walk.crossings = true
			local chain = stepWalk(W, to, walk, J)
			walk.crossings = nil
			if not chain then return end
			if not first then first, k = chain, #chain - 1
			else
				local j = 0
				while j < k and chain[j + 1] == first[j + 1] do j = j + 1 end
				k = j
			end
		end
		if k < 2 then walk.reason = "parted" return end
		local e = first[k]
		local via = {}
		for j = 1, k do via[j] = first[j][8] end
		local chain = { unpack(first, 1, k) }
		-- (past a crossing the way goes on in the polygon on its far side)
		chain[k + 1], via[k + 1] = {}, e[4] and (e[3] == e[8] and e[4] or e[3]) or e[3]
		W.to, W.goals = { c = W.inst, x = e[1], y = e[2] }, {}
		stepWalk(W, W.to, walk, J, nil, nil, chain, via)
		if hold then
			while not T.Hold(walk, hold) do J.pace() end
		end
	end)
	function walk.Step(more, tracing)
		if walk.done then return true end
		local done = J.resume(more, tracing)
		if done then
			walk.done, J = true, nil
			release(W.points)
			release(W.polygons)
		end
		return done
	end
	return walk
end

-- The arrow on a walk's corridor ---------------------------------------------------------------------------------
-- T.Sight(c, at, x, y, tx, ty, res, to) -> whether the straight line from world point x, y on place at (T.Locate's) to tx,
-- ty lies on the mesh: polygon after polygon, each the one across the edge the line leaves the last by (an edge two
-- share, or a seam's overlap holding the crossing), all ground or all water as at's is (one speed, so the line is the
-- fastest between its ends); when clear, returns true, 1 and the final tile and polygon;
-- when blocked, false and the fraction travelled. At an open edge also
-- return the exit tile, polygon and edge for landing resolution. Detour's
-- dtNavMeshQuery::raycast: with res (a list, empty), the polygons the line crosses into it (keys ADT * 65536 +
-- polygon, at's first), at most RES of them, as raycast's path. Only ADTs read already (a frame's read): one not read
-- is no sight. to: the place (its a, p) tx, ty was made on (T.Locate's nearest point, off the mesh): the line ends
-- there by that identity once it reaches that polygon (convex: the rest of the line is in it), never by reading back
-- in cells a point made in world yards. Nothing is made.
local seen = {} -- the polygons of a run of crossings that made no way along the line (through a vertex several share)
local RES = 32 -- polygons a ray's path holds (Detour's optimizePathVisibility and optimizePathTopology: MAX_RES)
-- the cells in B's frame of world point x, y made as q: when q is a vertex of the mesh (q.ca, q.cx, q.cz: its ADT and
-- cells there, a path corner's), its own cells, exact in every ADT; else x, y read back
local function cellsOf(B, q, x, y)
	if q and q.ca then return q.cx + (B.txi - q.ca % 64) * CELLS, q.cz + (B.ty - floor(q.ca / 64)) * CELLS end
	return (y - B.y0) / CS, (x - B.x0) / CS
end
-- A line to a vertex (to with ca, cx, cz: a path corner) ends in the first polygon it reaches that has the vertex
-- (convex: the rest of the line is in it), and a line from at, when at is a vertex, starts at its cells. A line through
-- a vertex leaves by either edge at it (exactly on the line: orient's 0), the one with a polygon across.
function T.Sight(c, at, x, y, tx, ty, res, to)
	if at.c ~= c or at.dataset ~= T.Dataset(c) then return false, 0 end
	local d = T.Maps[c]
	local A = d and adt(c, d, at.a, nil, "mesh")
	if type(A) ~= "table" then return false, 0 end
	local p, t, run = at.p, 0, 0
	if res then res[1] = at.a * 65536 + p end
	local water = A.pw[p]
	local from = at.ca and at.x == x and at.y == y and at or nil
	local corner = to and to.ca and to or nil
	while true do
		if to and p == to.p and A.key == to.a then return true, 1, A.key, p end
		local sx, sz = cellsOf(A, from, x, y)
		local fx, fz = cellsOf(A, corner, tx, ty)
		local e, pv, vx, vz = (p - 1) * NVP, A.pv, A.vx, A.vz
		if corner then
			for j = e + 1, e + A.pn[p] do
				if vx[pv[j]] == fx and vz[pv[j]] == fz then return true, 1, A.key, p end
			end
		end
		local jo,out = exitEdge(A,p,sx,sz,fx,fz)
		if not jo then return true, 1, A.key, p end
		local dx, dz = fx - sx, fz - sz
		neighbours(A, p)
		local B, q = A, A.nb[e + jo]
		if not q and not A.seam[e + jo] then
			local n = A.pn[p]
			local a, b, k = pv[e + jo], pv[e + jo % n + 1], nil
			if orient(sx, sz, fx, fz, vx[b], vz[b]) == 0 then k = jo % n + 1
			elseif orient(sx, sz, fx, fz, vx[a], vz[a]) == 0 then k = (jo - 2) % n + 1 end
			local u, w = k and pv[e + k], k and pv[e + k % n + 1]
			if k and A.nb[e + k] and orient(vx[u], vz[u], vx[w], vz[w], fx, fz) > 0 then jo, q = k, A.nb[e + k] end
		end
		if not q then
			local list = A.seam[e + jo]
			for i = 1, list and #list or 0 do
				local sm = list[i]
				local along = sm.dir <= 2 and sz + out * dz or sx + out * dx
				if along >= sm.lo and along <= sm.hi then
					local O = adt(c, d, sm.oa, nil, "mesh")
					if type(O) == "table" then B, q = O, sm.op end
					break
				end
			end
		end
		if not q then return false, out, A.key, p, jo end
		if B.pw[q] ~= water then return false, out end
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
--     for up to half a second each time a cut corner took them off the plan's polygons, wowsim arrow-follow --cut. Run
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
local RANGE = 30 * RADIUS -- yards: pathOptimizationRange as Detour sets it (RecastDemo's Tool_Crowd.cpp: radius * 30)
local ITER = 32 -- optimizePathTopology's MAX_ITER
local MIN_TARGET_DIST = 0.01 -- yards: dtPathCorridor::findCorners' (DetourPathCorridor.cpp)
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
	if not fp or fv <= 1 then return false end
	if fv == fp then
		local nf, same = #C.front, true
		for k = 1, fv - 1 do
			local cur = k <= nf and C.front[k] or C.cells[C.ci + k - nf - 1][1]
			if cur ~= v[k] then same = false break end
		end
		if same then return false end
	end
	local front = {}
	for k = 1, fv - 1 do front[#front + 1] = v[k] end
	rejoin(C, fp, front)
	return true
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
		-- (an edge two polygons of an ADT share: its ends are vertices, a corner made of one keeps its cells)
		if floor(to / 65536) == A.key then
			local e, n = (p - 1) * NVP, A.pn[p]
			for j = 1, n do
				if A.nb[e + j] == to % 65536 then
					local a, b = A.pv[e + j], A.pv[e + j % n + 1]
					pa.ca, pa.cx, pa.cz, pb.ca, pb.cx, pb.cz = A.key, A.vx[a], A.vz[a], A.key, A.vx[b], A.vz[b]
					break
				end
			end
		end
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
			if i == #items or #C.front > 0 or (px - x) ^ 2 + (py - y) ^ 2 > MIN_TARGET_DIST ^ 2 then break end
			i0 = i + 1
		end
		i = i + 1
	end
	if not fx then return nil end
	local pre = portalsOf(C)
	if not pre then return nil end
	clear(CORNERS)
	local _, pk = funnel(x, y, fx, fy, items, i0, j - 1, CORNERS, always, nil, pre, C.corner[j])
	-- (findCorners prunes the corners too near the start: within MIN_TARGET_DIST. A corner reached is a vertex, and the
	-- body there stands on it only as its world image reads back, not exactly)
	while CORNERS[1] and (CORNERS[1][1] - x) ^ 2 + (CORNERS[1][2] - y) ^ 2 <= MIN_TARGET_DIST ^ 2 do
		table.remove(CORNERS, 1)
	end
	return fx, fy, j, C.at[j], pk, i0
end

-- A crossing can outlast the mesh on both lips. Enter on a verified
-- floor; keep continuity only inside the surveyed strip. A fresh height
-- always wins, including over a projection to a lip on another level.
function T.InPassage(at, x, y, link, z, ze, crossing)
	local a,b = link.stops[1],link.stops[2]
	local d,t = segDist2(x,y,a.x,a.y,b.x,b.y)
	if d > link.halfWidth^2 then return false end
	local rise = t
	if link.riseFrom then
		local length = sqrt((b.x-a.x)^2+(b.y-a.y)^2)
		rise = max(0,t*length-link.riseFrom)/(length-link.riseFrom)
	end
	local floorZ = a.z+(b.z-a.z)*rise
	if z then return abs(floorZ - z) <= CLIMB * CH + (ze or 0),floorZ,t end
	if crossing then return true,floorZ,t end
	if not at or not at.a or not at.p or at.c ~= a.c or at.dataset ~= T.Dataset(a.c) then return false end
	local A, p = polyAt(at.c, at.a*65536+at.p)
	if not A or not A.db then return false end
	local n = floorOf(A, (at.y - A.y0) / CS, (at.x - A.x0) / CS, floorZ, locCand, locFL)
	for i = 1, n or 0 do if locCand[i] == p then return true,floorZ,t end end
	return false,floorZ,t
end

-- The ray crossed this edge between observations. Match its subdivision
-- and require a unique linked polygon containing the actual landing.
local function crossedDrop(at, edge, x, y)
	local d, p = T.Maps[at.c], at.p
	local A = adt(at.c, d, at.a)
	if type(A) ~= "table" or not dropsOf(A,p) then return end
	local e = (p - 1) * NVP
	local a, b = A.pv[e + edge], A.pv[e + edge % A.pn[p] + 1]
	local ax, az, bx, bz = A.vx[a], A.vz[a], A.vx[b], A.vz[b]
	local _, t = segDist2((at.y - A.y0) / CS, (at.x - A.x0) / CS, ax, az, bx, bz)
	local along = t * edgeSlots(bx - ax, bz - az)
	local base, tile, poly = 0
	for list = 1, 3 do
		local n = A.nl[list]
		for k = A.r0[list][p] or 1, A.r1[list][p] or 0 do
			local j, slot = dropPiece(A.b, A.ol[list], n, k - base)
			if j == edge and slot <= along and along <= slot + 1 then
				local B, q = adt(at.c, d, A.lk[k], nil, "mesh"), A.lq[k]
				if type(B) ~= "table" then return end
				if holds(B, q, (y - B.y0) / CS, (x - B.x0) / CS) then
					if tile and (tile ~= B.key or poly ~= q) then return end
					tile, poly = B.key, q
				end
			end
		end
		base = base + n
	end
	if tile then return {c=at.c,dataset=at.dataset,a=tile,p=poly,x=x,y=y} end
end

-- Trace the ground under the flight without moving the walk's front.
function T.Fall(start, sx, sy)
	local c, edge = start.c
	-- A position projected onto the mesh can start the ray on an unobserved edge.
	local at = start.x == sx and start.y == sy and start or nil
	return function(x, y, falling)
		if not at then return end
		if not edge and (x ~= at.x or y ~= at.y) then
			local open, t, a, p, j = T.Sight(c, at, at.x, at.y, x, y)
			if not open and not j then at = nil return end
			local tx, ty = x, y
			if j then
				edge = j
				tx, ty = at.x + t * (x - at.x), at.y + t * (y - at.y)
			end
			if at == start then at = {c=c, dataset=start.dataset} end
			at.a, at.p, at.x, at.y = a, p, tx, ty
		end
		if falling or at == start or start.dataset ~= T.Dataset(c) then return end
		if edge then return crossedDrop(at, edge, x, y) end
		-- A jump can put the player on a deck above the traced surface.
		local A = adt(c, T.Maps[c], at.a, nil, true)
		if not A or A == "fail" then return end
		local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
		local m, floors = holdingAt(A, px, pz, locCand, locFL)
		local level
		for i = 1, m do
			if locCand[i] == at.p then level = locFL[i] break end
		end
		if not level then return end
		if floors == 1 then return at end
		local h = heightAt(A, at.p, px, pz)
		if not h then return end
		for i = 1, m do
			if locFL[i] ~= level then
				local other = heightAt(A, locCand[i], px, pz)
				if not other or other >= h then return end
			end
		end
		return at
	end
end

-- A ground move can also follow portals around a bend between observations.
function T.Advance(start,x,y)
	local c = start.c
	if start.dataset ~= T.Dataset(c) then return end
	local open,_,a,p = T.Sight(c,start,start.x,start.y,x,y)
	if not open then
		local from = start.a*65536+start.p
		local n = moveAlong(c,from,start.x,start.y,x,y)
		if not n then return end
		a,p = floor(VIS[n]/65536),VIS[n]%65536
	end
	return {c=c,dataset=start.dataset,a=a,p=p,x=x,y=y}
end

-- A cached walk can serve several plans. Each follower owns its moving front.
function T.Follow(walk)
	local C = walk.corridor
	return {path=walk.path,endpoint=walk.endpoint,startpoint=walk.startpoint,drops=walk.drops,
		corridor={cells=C.cells,items=C.items,at=C.at,cum=C.cum,corner=C.corner,inst=C.inst,
			run=C.run,swim=C.swim,adts=C.adts}}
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
	-- polygon, or the move finds no way to them but one from that landing does. The corridor moves to the place's own
	-- point on the mesh (at.x, at.y: the player's, or its point nearest when they stand within REACH of the mesh), never
	-- to yards read back.
	local sx, sy = at.x or x, at.y or y
	local key = at.a * 65536 + at.p
	local c
	for _, l in ipairs(C.landings) do if l > C.ci then c = l break end end
	if c and cells[c][1] == key then
		C.front, C.ci, C.pre = {}, c, nil
	else
		local fromKey = C.front[1] or cells[C.ci][1]
		local n = moveAlong(C.inst, fromKey, C.x, C.y, sx, sy, key)
		if not n and c then
			local it = C.items[cells[c][2]]
			n = moveAlong(C.inst, cells[c][1], it[2], it[3], sx, sy, key)
			if n then C.front, C.ci, C.pre = {}, c, nil end
		end
		if n then
			if mergeMoved(C, VIS, n) then C.left = (C.left or 0) + 1 topology(C, sx, sy) end
		else
			-- Jumped or hopped onto a polygon of the corridor ahead without skipping a drop: rejoined there
			local fp = placeOf(C, key)
			local maxFp = c and (#C.front + c - C.ci) or nil
			if fp and (not maxFp or fp <= maxFp) then
				rejoin(C, fp, {})
			else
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
						for list = 1, 3 do
							local k0, k1 = A.r0[list][p], A.r1[list][p]
							if k0 then
								for dk = k0, k1 do
									local hit = placeOf(C, A.lk[dk] * 65536 + A.lq[dk])
									if hit and (not maxFp or hit <= maxFp) then
										local lx, ly = dropLanding(A.lk[dk], landingCell(A,dk))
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
	-- (Detour's dtPathCorridor::optimizePathVisibility, DetourPathCorridor.cpp: not within 0.01 of the corner; the
	-- shortcut taken when the ray crossed more than one polygon and went more than 0.99 of its way)
	local dist = sqrt((nx - sx) ^ 2 + (ny - sy) ^ 2)
	if dist >= 0.01 then
		local s = RANGE / dist
		clear(RAY)
		local clearLine, t = T.Sight(C.inst, at, sx, sy, sx + (nx - sx) * s, sy + (ny - sy) * s, RAY)
		if (clearLine or t > 0.99) and #RAY > 1 then
			local front, ci, pre = C.front, C.ci, C.pre
			local oldPolys, oldN = #front + #cells - ci, #CORNERS
			local oldDist, ox, oy = 0, sx, sy
			for m = 1, oldN do
				local c = CORNERS[m]
				oldDist = oldDist + sqrt((c[1] - ox) ^ 2 + (c[2] - oy) ^ 2)
				ox, oy = c[1], c[2]
			end
			if pk then oldDist = oldDist + C.cum[k] - C.cum[pk]
			else oldDist = oldDist + sqrt((fx - ox) ^ 2 + (fy - oy) ^ 2) end
			if mergeShortcut(C, RAY, #RAY) then
				local nfx, nfy, nj, nk, npk, ni0 = corners(C, sx, sy)
				local keep = false
				if nfx then
					-- Only commit a visibility shortcut when (funnel distance, corner count, polygon count) strictly improves,
					-- eliminating equal-length diagonal 2-cycles while still allowing shortcuts through finer triangles.
					local newPolys, newN = #C.front + #cells - C.ci, #CORNERS
					local newDist, ux, uy = 0, sx, sy
					for m = 1, newN do
						local c = CORNERS[m]
						newDist = newDist + sqrt((c[1] - ux) ^ 2 + (c[2] - uy) ^ 2)
						ux, uy = c[1], c[2]
					end
					if npk then newDist = newDist + C.cum[nk] - C.cum[npk]
					else newDist = newDist + sqrt((nfx - ux) ^ 2 + (nfy - uy) ^ 2) end
					keep = newDist < oldDist - 1e-4
						or (math.abs(newDist - oldDist) <= 1e-4 and (newN < oldN or (newN == oldN and newPolys < oldPolys)))
				end
				if keep then
					fx, fy, j, k, pk, i0 = nfx, nfy, nj, nk, npk, ni0
				else
					C.front, C.ci, C.pre = front, ci, pre
					fx, fy, j, k, pk, i0 = corners(C, sx, sy)
					if not fx then return nil end
				end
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

-- the reader's own, for crates/wc-nav/tests/nav/walkmaps.rs: an ADT read (adt(inst, d, key, hold)), a polygon's neighbours and
-- its drops worked out
T.Mesh = { adt = adt, neighbours = neighbours, dropsOf = dropsOf, heightAt = heightAt, holds = holds }

-- The floors under a destination's point that the start reaches without a drop (a start or a jump can also put the
-- player on a component outside the fixed travel network): of A's polygons holding the point, those of a reachable
-- component -> them, how many floors they are. A floor is a storey (the bake's, each polygon's: crates/wc-nav's
-- mesh::storeys): no two polygons of a storey stand over each other, so over a point each storey is one floor, and the
-- decks (T.Approach) are counted by the same key.
local function pinFloors(places, src, surface, d, A, pin, pace)
	local extra = {}
	if places[1].c == pin.c then for c in pairs(src) do extra[c] = true end end
	for i = 3, #places do
		local place = places[i]
		if place.jump and place.c == pin.c then
			local set = surface(place)
			for c in pairs(set) do extra[c] = true end
		end
	end
	local px, pz = (pin.y - A.y0) / CS, (pin.x - A.x0) / CS
	local held = {}
	local m = holdingAt(A, px, pz, held, {}, pace)
	local floors, seen, n = {}, {}, 0
	for i = 1, m do
		local p = held[i]
		if extra[A.pc[p]] or byte(d.fixed, A.pc[p] + 1) == 2 then
			floors[#floors + 1] = p
			if not seen[A.ps[p]] then seen[A.ps[p]], n = true, n + 1 end
		end
	end
	return floors, n
end
-- a deck of a destination: the point on polygon p of A, its height there (yards); nil where p has none (Recast could
-- not triangulate it)
local function deck(point, A, p)
	local h = heightAt(A, p, (point.y - A.y0) / CS, (point.x - A.x0) / CS)
	return h and {c=point.c,x=point.x,y=point.y,a=A.key,p=p,dataset=T.Dataset(point.c),radius=point.radius,
		visit=point.visit,h=h*CH,
		key=point.key .. "/deck/" .. A.key .. "/" .. p}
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
	for _, links in ipairs({T.Data.transfers or {}, T.Data.passages or {}}) do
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
				local x, y = dropTakeoff(A,k)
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
	if standing(get, pin, src, false, nil, nil, J.pace) ~= 1 then return false end
	if w.node then
		local node = T.Data.nodes[w.node]
		if not node or node.c ~= c or node.x ~= pin.x or node.y ~= pin.y or node.z ~= pin.z then return false end
	end
	-- A footstep at the window itself already fixes its unique surface.
	if pin.x == w.x and pin.y == w.y then return pin end
	-- The window's floors the interaction reached from the pin: those at most the span from its height by T.Locate's
	-- distance (the height between less a climb). One is the window's; several are "floors".
	local tile = get((T.TileAt(w.x, w.y)))
	if type(tile) ~= "table" then return false end
	local px, pz = (w.y - tile.y0) / CS, (w.x - tile.x0) / CS
	local fl = {}
	local m = holdingAt(tile, px, pz, dest, fl, J.pace)
	local candidates, reached, n = {}, {}, 0
	for i = 1, m do
		local h = heightAt(tile, dest[i], px, pz)
		if h and abs(h * CH - pin.z) - CLIMB * CH <= w.span then
			candidates[#candidates + 1] = dest[i]
			if not reached[fl[i]] then n, reached[fl[i]] = n + 1, true end
		end
	end
	if n == 0 then return false end
	-- At a tile corner the ray can also cross either of the other two tiles.
	if src[2] ~= tile.key then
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
		if a == tile.key then
			for _, q in ipairs(candidates) do if q == p then return pin end end
		end
		return
	end
	if clear and a ~= tile.key then return end
	if n == 1 then candidates = {candidates[1]} end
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
			local m, why, tile, candidates = standing(contacts(J, p.c, d, hold, true), p, out, transit(p), nil, nil, J.pace)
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
		-- An anonymous XY pin has no required deck: over several floors it is any of them. Any other place does: travel
		-- time cannot tell the shop from its roof, so the decks it may be on are a set, never priced apart (T.Plan's
		-- decks): from all its visits (its claim's reported positions) where its own point does not settle it, each
		-- visit's floor where one floor holds it and every reachable floor under it where several do; where no visit
		-- gives one, its own point's floors. A deck is a storey (pinFloors), and its places are every point naming it,
		-- each kept: T.Plan's way to a deck is the fastest to any of them.
		local mapPin = (pin.visits or pin.locationKind) and not (pin.z or pin.a or pin.interaction or pin.window)
		local stacked
		if issue == "floors" and not (pin.z or pin.interaction or pin.a) then
			local floors, n = pinFloors(places, src, surface, d, tile, pin, J.pace)
			if not floors[1] then
				if mapPin then issue = "nowhere" end
			elseif n == 1 or pin.locationKind == "pin" and not pin.visits then
				for _, p in ipairs(floors) do target[tile.pc[p]] = true end
				issue = nil
				pin = {c=pin.c,x=pin.x,y=pin.y,visit=pin.visit,visits=pin.visits,radius=pin.radius,
					a=tile.key,p=floors[1],floors=n > 1 and floors,dataset=T.Dataset(pin.c),
					key=pin.key .. "/" .. tile.key .. "/" .. table.concat(floors,",")}
			else
				stacked = true
			end
		end
		if stacked or mapPin and issue == "nowhere" then
			local decks, at = {}, {}
			local function add(q, A, p)
				if not q then return end
				local i = at[A.ps[p]]
				if not i then
					i = #decks + 1
					decks[i], at[A.ps[p]] = {}, i
				end
				decks[i][#decks[i] + 1] = q
			end
			-- every deck point may be on, into the set; nil when the map would not read
			local function decksOf(point)
				local out = {}
				local m, why, A = standing(contacts(J, point.c, d, hold, true), point, out, false, nil, nil, J.pace)
				if m then
					A = hold[point.c * 4096 + out[2]]
					add(deck(point, A, out[1]), A, out[1])
				elseif why == "floors" then
					for _, p in ipairs((pinFloors(places, src, surface, d, A, point, J.pace))) do add(deck(point, A, p), A, p) end
				elseif why == "unreadable" then
					return nil
				end
				return true
			end
			for _, v in ipairs(mapPin and pin.visits or NONE) do
				if v.c == pin.c and (v.x-pin.x)^2+(v.y-pin.y)^2 <= v.span^2
					and not decksOf({c=v.c,x=v.x,y=v.y,visit=true,key=pin.key .. ("/visit/%.17g/%.17g"):format(v.x,v.y)}) then
					return nil, "destination walking map unreadable"
				end
			end
			if not decks[1] and stacked and not decksOf(pin) then return nil, "destination walking map unreadable" end
			if decks[1] then
				-- lowest first: each deck's places by height, the decks by their lowest place's
				local function lower(a, b) return a.h < b.h or a.h == b.h and a.key < b.key end
				for _, places in ipairs(decks) do table.sort(places, lower) end
				table.sort(decks, function(a, b) return lower(a[1], b[1]) end)
				return nil, decks[2] and T.UNKNOWN_FLOOR, decks
			end
		end
		if issue == "floors" then return nil, T.UNKNOWN_FLOOR end
		if issue == "unreadable" then return nil, "destination walking map unreadable" end
		if issue and issue ~= "nowhere" then return nil, issue end
		if issue and (pin.z or pin.interaction) then return nil, "no mapped destination surface" end
		local function touches(a, b)
			for c in pairs(a) do if b[c] then return true end end
		end
		local function arrival(set) return touches(target,set) and pin end
		-- Exact portal components are also the level itinerary's walk edges.
		if policy=="level" then
			local sets = {src,target}
			for i=3,#places do
				local p = places[i]
				sets[i] = packedComps(T.Maps[p.c],p)
			end
			places.components = sets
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
							and partAt(d, ty * 64 + tx) > 0 then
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
										local sx, sz, dd = nearestOn(A, p, px, pz)
										dd = dd * CS
										if not best or dd*dd < best then best,found = dd*dd,{} end
										if dd*dd == best then
											local old = found[c]
											if not old or A.key < old.a or A.key == old.a and p < old.p then
												local x,y = A.x0+sz*CS,A.y0+sx*CS
												found[c] = {c=pin.c,x=x,y=y,z=heightAt(A,p,sx,sz) and heightAt(A,p,sx,sz)*CH,a=A.key,p=p,dataset=T.Dataset(pin.c),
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
		local function witness(points,got)
			local best
			for c,p in pairs(points or {}) do
				if got[c] and (not best or p.a<best.a or p.a==best.a and p.p<best.p) then best=p end
			end
			return best
		end
		local comps
		if not next(target) then
			local why
			comps,why = nearest()
			if not comps then return nil,why end
			if start.c == pin.c and touches(src,comps) then return finish(witness(comps,src)) end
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
							or p.transport and p.transport == q.transport or p.transfer and p.transfer == q.transfer
							or p.passage and p.passage == q.passage) then
							at[j] = true
						end
					end
					return true
				end
			end
			for inst, walk in pairs(reaches) do
				if not mapPin and policy~="level" and walk.queue[walk.head] then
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
			if r and comps and touches(r.got, comps) then return finish(witness(comps,r.got)) end
			J.pace()
		until not step()
		local r = reaches[pin.c]
		-- The closest edge for a map pin belongs to the same drop-free
		-- closure as its candidate floors. Never descend to a buried edge.
		if policy=="level" and not (mapPin and r) then return nil,"requires descent" end
		if not mapPin and (pin.interaction or pin.a or pin.z) then return nil, "no route to destination surface" end
		if not r then return end
		local points,why = nearest(r.got)
		if not points then return nil,why end
		return finish(witness(points,r.got))
	end)
	return J.resume
end
