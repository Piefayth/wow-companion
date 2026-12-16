-- Our walking mesh's reader and the walk on it (WowCompanion_Walk<instance map>, load on demand, baked by tools/nav/
-- with Recast from the game client's own terrain, buildings and models and written by tools/nav/pack.py, which
-- says the bytes; docs/proposals/navmesh.md is the design). Each map is one addon, WowCompanion_Walk<inst> (its
-- components' reach, the drops between them, which part holds each ADT), and its ADTs a few more,
-- WowCompanion_Walk<inst>_<part>. The first read loads the map and each ADT's first read loads its part,
-- in a fight too. Checking availability loads neither. The bytes are this file's alone: the Compendium (Harvest_Checklist's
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
--   T.Game                 the game as the reader asks it: CanLoad(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not);
--                          tools/test_walkmaps.py stands in for it
--   T.HasWalkMaps(inst)    whether the map is loaded or loadable on demand for this character, even if corrupt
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
--                          where T.Locate's contact rules put it (below), seeding their components when they are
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
--   T.WalkFrom(from, speeds, closures, policy, hold) -> S.To(to) returns a walk job.
--                          Supply hold to prepare and retain corridors for steering.
--                          S.To(to, true, price) refines a lower bound up to the quoted price.
--                          Sequential targets reuse the source's labels and open frontier.
--                          S.Close() releases the search state.
--   T.Split(from, tos, speeds, drops, hold) -> a walk job like T.Walk's along the stretch every way from to each of
--                          tos shares, ending where they part (one search's labels are a tree); reason "parted" when
--                          they part at the start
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
--   T.Locate(c, x, y, z, was, ze)  A new measurement always resolves afresh against local contact heights:
--                          a polygon's height at x, y (its fan; the ADT's terrain triangle where that is its layer; any
--                          triangulation of a warped polygon) within climb and ze of z. Where the bake omits terrain
--                          and none fits, a measured interval inside one polygon's vertex range and no other's binds
--                          that polygon at z (the walking map has no surface height for buildings' polygons).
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
	CanLoad = function(name) return C_AddOns.IsAddOnLoadable(name, UnitGUID("player"), true) end,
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

-- A load or an inflate, counted into the running job's trace (when passed to Step): n and ms of each kind ("load",
-- "inflate")
local function counted(kind, fn, arg)
	markWorked()
	local tr = running and running.tracing
	if not tr then return fn(arg) end
	local t0 = tr.clock()
	local got = fn(arg)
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
-- "corrupt" (loaded without registering) or "none" (refused). Readers share one load per Background frame.
local packages, loadedFrame = {}
local function answer(id)
	if not packages[id] then packages[id] = T.Game.CanLoad(id) and "available" or "none" end
	return packages[id]
end
local function load(inst, part, key)
	local id = name(inst, part)
	local function registered()
		local d = T.Maps[inst]
		return d and (not part or d.tiles[key])
	end
	fresh()
	if registered() then return true end
	local state, frame = answer(id), sliceStart()
	if state == "loading" or state == "available" and frame and frame == loadedFrame then
		if running then coroutine.yield() end
		return true
	end
	if state ~= "available" then return nil end
	loadedFrame, packages[id] = frame, "loading"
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
local CROSS = 8
local OFF = 3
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

local function seamEnds(A, s)
	local ax,ay,bx,by = seamSpan(A,s.dir,s.lo,s.hi)
	return ax,ay,s.za0*CH,bx,by,s.za1*CH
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
local function u16(b, pos) return byte(b, pos) + byte(b, pos + 1) * 256 end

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
		A.vx, A.vz, A.vh, A.pn, A.pw, A.pc, A.pv, A.out, A.nxt = {}, {}, {}, {}, {}, {}, {}, {}, {}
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
		A.org = A.occ + 4 * A.nc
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
		A.stage, A.at, A.components = "components", 1, {}
		return true
	end
	if A.stage == "components" then
		local nc, cc, size = A.nc, A.components, #A.map.fixed
		stop = min(stop, nc)
		for i = at, stop do
			local c = planes(b, A.occ, nc, i)
			if c >= size then return nil end
			cc[i] = c
		end
		if stop < nc then A.at = stop + 1 return true end
		A.stage, A.at, A.f, A.k = "polys", 1, 1, 0
		return true
	end
	if A.stage == "polys" then
		-- pack.order rotates each polygon to its least vertex. Other indices
		-- are nonnegative offsets. Prepend edges as we read their vertices.
		local np, nv, pn, pw, pv, pc = A.np, A.nv, A.pn, A.pw, A.pv, A.pc
		local out, nxt, cc, f, k = A.out, A.nxt, A.components, A.f, A.k
		local kat, fat, oat, cat = A.ok, A.of, A.oo, A.oc
		local fh, oh, ch = fat+np, oat+A.others, cat+np
		stop = min(at+127, np)
		for p = at, stop do
			local kind = byte(b, kat+p)
			local n = kind % 4 + 3
			f = f + byte(b,fat+p) + byte(b,fh+p)*256
			local component = cc[1 + byte(b,cat+p) + byte(b,ch+p)*256]
			if not component or f > nv then return nil end
			pn[p], pw[p], pc[p] = n, kind >= 4, component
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
		A.components, A.surfaced = nil, true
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
		A.stage, A.at, A.seam, A.pts = "seams", 1, {}, 0
		return true
	end
	if A.stage == "drops" and not A.r0 then
		A.r0, A.r1, A.poly = { {}, {}, {} }, { {}, {}, {} }, 0
		A.tx, A.tz, A.lx, A.lz, A.lk, A.lq, A.dj = {}, {}, {}, {}, {}, {}, {}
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
			local a, c = A.pv[e + j], A.pv[e + j % A.pn[p] + 1]
			local along = dir <= 2 and A.vz or A.vx
			local ca, cc, ha, hc = along[a], along[c], A.vh[a], A.vh[c]
			if ca > cc then ca, cc, ha, hc = cc, ca, hc, ha end
			local span = cc - ca
			local slope = (hc - ha) / span
			local ok = beyondKey(A, dir)
			if not ok then return nil end
			local m = seamPoints(hi - lo)
			local s = { lo = lo, hi = hi, za0 = ha + slope * (lo - ca), za1 = ha + slope * (hi - ca), dir = dir,
				a = A.key, oa = ok, op = q, m = m }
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
	if stop == A.np then A.loc, A.buckets = loc, nil end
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
		local part = d.partOf and byte(d.partOf,key+1)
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
	if A.surfaced and surface ~= "mesh" and not A.loc then indexSurface(A) else ok = decode(A) end
	if tr then tr.trace.decodeMs = (tr.trace.decodeMs or 0) + tr.clock() - t0 end
	if not ok then A.stage, A.surfaced, A.b, A.src = "fail", nil, nil, nil return "fail" end
	return nil
end

-- Point location -------------------------------------------------------------------------------------------------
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

local function extent(A, p)
	local e, pv, vh = (p - 1) * NVP, A.pv, A.vh
	local lo, hi = math.huge, -math.huge
	for j = 1, A.pn[p] do
		local h = vh[pv[e + j]]
		lo, hi = min(lo, h), max(hi, h)
	end
	return lo, hi
end

local function nearPolyZ(A, p, g, fh)
	local dz = abs(g - fh) * CH
	if dz <= 6.5 then return true end
	if dz > 20.0 then return false end
	local lo, hi = extent(A, p)
	return g >= lo - CLIMB and g <= hi + CLIMB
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
	-- A fan diagonal is arbitrary on a warped contour. Check all
	-- triangulations before concluding that the mesh lacks a local height.
	if m == 0 and z then
		local layer, ground
		for _, p in ipairs(list) do
			local inside, fan = holds(A, p, px, pz)
			if inside and p ~= measured then
				if not A.pw[p] and ground == nil then ground = contactHeight(A, p, px, pz) or false end
				local h
				if not A.pw[p] and ground and compatible(ground,z,ze) and abs(ground - fan) * CH <= 6.5 then
					h = ground
				else
					if A.pn[p] >= 4 then
						local lo, hi = hullBand(A, p, px, pz)
						if lo then h = max(lo, min(hi, z / CH)) end
					end
					-- Where the bake omits local ground, a measurement
					-- supplies Z at this XY only. Require its full interval
					-- inside one layer and disjoint from every other layer.
					if ze and not ground and not A.pw[p] then
						local low, high = (z - ze) / CH, (z + ze) / CH
						local lo, hi = extent(A, p)
						if low <= hi and high >= lo then
							if layer ~= nil or low < lo or high > hi then layer = false else layer = p end
						end
					end
				end
				if h and (not only or only == p) and compatible(h,z,ze) then
					m = m + 1
					out[m] = p
					if level == nil then level = h elseif level ~= h then level = false end
				end
			end
		end
		if m == 0 and layer and (not only or layer == only) then
			out[1] = layer
			return 1, z / CH
		end
	end
	return m, level
end
function T.TileAt(x, y)
	local tx, ty = 31 - floor(y / TILE), 31 - floor(x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return nil end
	return ty * 64 + tx, (31 - ty) * TILE, (31 - tx) * TILE
end

local surveys = {}
for _,survey in ipairs(T.Data and T.Data.surveys or {}) do
	local p = survey.stops[1]
	local key = T.TileAt(p.x,p.y)
	local list = surveys[key] or {}
	surveys[key],list[#list+1] = list,survey.stops
end
local function holding(A, x, y, out, z, ze, only)
	local px,pz = (y-A.y0)/CS, (x-A.x0)/CS
	local list = z and surveys[A.key]
	if list then
		for _,stops in ipairs(list) do
			local a,b = stops[1],stops[2]
			local h = x==a.x and y==a.y and a.z or x==b.x and y==b.y and b.z
			if a.c==A.inst and h then
				local control = {}
				local u,v = (a.y-A.y0)/CS,(a.x-A.x0)/CS
				local n = contactsAt(A,u,v,control)
				if n>1 then n=contactsAt(A,u,v,control,a.z) end
				if n==1 then return contactsAt(A,px,pz,out,z,ze,only,control[1],h/CH) end
			end
		end
	end
	return contactsAt(A,px,pz,out,z,ze,only)
end
-- the nearest point of polygon p of A's edges to (px, pz), its distance (cells) and its height there (voxels)
local function nearestOn(A, p, px, pz, z, ze)
	local e, n, pv, vx, vz, vh = (p - 1) * NVP, A.pn[p], A.pv, A.vx, A.vz, A.vh
	local best, bx, bz, bh
	for j = 1, n do
		local a, c = pv[e + j], pv[e + j % n + 1]
		local ex, ez = vx[c] - vx[a], vz[c] - vz[a]
		-- Project onto the part of each edge inside the contact band.
		-- Its unconstrained nearest point can be above a ramp landing.
		local lo,hi,dh = 0,1,vh[c]-vh[a]
		if z then
			if dh==0 then
				if not compatible(vh[a],z,ze) then hi=-1 end
			else
				local mid = (z/CH-vh[a])/dh
				local half = (CLIMB+(ze or 0)/CH)/abs(dh)
				lo,hi = max(0,mid-half),min(1,mid+half)
			end
		end
		if lo<=hi then
			local L = ex * ex + ez * ez
			local t = L == 0 and lo or max(lo, min(hi, ((px - vx[a]) * ex + (pz - vz[a]) * ez) / L))
			local qx, qz = vx[a] + t * ex, vz[a] + t * ez
			local dx, dz = qx - px, qz - pz
			local dd = dx * dx + dz * dz
			if not best or dd < best then best, bx, bz, bh = dd, qx, qz, vh[a] + t * dh end
		end
	end
	if best then return bx, bz, sqrt(best), bh end
end
-- the point px, pz (cells) of an ADT in the cells of the one dx, dz over from it (dx along vx), where it is within OFF
-- yards of that one: the ADTs a place off the mesh is looked for in (standing, T.Load)
local function within(px, pz, dx, dz)
	local r = OFF / CS
	local qx, qz = px - dx * CELLS, pz - dz * CELLS
	if qx >= -r and qx <= CELLS + r and qz >= -r and qz <= CELLS + r then return qx, qz end
end
local function transit(p) return p.node or p.transport or p.transfer or p.passage end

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
		if point.floors then
			for i,q in ipairs(point.floors) do
				if not A.pn[q] or not holds(A,q,(y-A.y0)/CS,(x-A.x0)/CS) then return nil,"invalid surface" end
				local j=(i-1)*4
				out[j+1],out[j+2],out[j+3],out[j+4]=q,a,x,y
			end
			return #point.floors
		end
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
						local sx, sz, dd, h = nearestOn(B, q, qx, qz, z, ze)
						if dd and dd <= r and (not rejectedGround or abs(h - rejectedGround) * CH > 6.5) then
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
-- Rays and portal walks must agree at a shared vertex. Allow the same
-- world-to-cell roundoff (1e-6 cells, squared) on each edge.
local ON2 = 1e-12
local function exitEdge(A,p,sx,sz,fx,fz)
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
local locOut, locPt, locCand = {}, {}, {}

function T.Locate(c, x, y, z, was, ze)
	local d = T.Maps[c]
	local state = not d and answer(name(c))
	if state == "none" then return nil, "no map" end
	if d and d.corrupt or state == "corrupt" then return nil, "unreadable" end
	if not d or not d.partOf then return nil, "unread" end
	local dataset = T.Dataset(c)
	local synthZ, wasComp = false, nil
	if not z and was and not was.off and was.c == c and was.dataset == dataset then
		local A = adt(c, d, was.a, nil, true)
		if A and A ~= "fail" then
			wasComp = A.pc[was.p]
			local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
			-- (kept, its point the one last located on it: the next move begins there)
			if holds(A, was.p, px, pz) then
				if was.x~=x or was.y~=y then was.contacts=nil end
				was.x, was.y = x, y
				return was
			end
			local nextAt = T.Advance(was,x,y)
			if nextAt then return nextAt end
			-- left by an edge no portal crosses, with no height given: at was's height where it left it (taken as the only
			-- polygon holding the point, the ground under the Orgrimmar gate's deck stood the player there whenever they
			-- brushed its parapet, and the arrow sent them along the ground, 2026-12-10)
			local _, _, _, h = nearestOn(A, was.p, px, pz)
			z, synthZ = h * CH, true
		end
	elseif not z and was and was.off and was.c == c and was.dataset == dataset then
		local A = adt(c,d,was.a,nil,true)
		if A and A~="fail" then
			wasComp = A.pc[was.p]
			local _,_,_,h = nearestOn(A,was.p,(was.y-A.y0)/CS,(was.x-A.x0)/CS)
			z, synthZ = h*CH,true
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
	local off = x ~= locOut[3] or y ~= locOut[4]
	if was and m == 1 and not was.contacts and was.c == c and was.dataset == dataset
		and was.a == locOut[2] and was.p == locOut[1] and was.x == locOut[3] and was.y == locOut[4]
		and was.off == off then
		return was
	end
	local at={c=c,dataset=dataset,a=locOut[2],p=locOut[1],x=locOut[3],y=locOut[4],off=off}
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
	function task.resume(more, tracing)
		task.more, task.tracing = more or always, tracing
		task.worked = false
		local was = running
		running = task
		local ok, a, b, c = coroutine.resume(co)
		running = was
		if not ok then error(a, 0) end
		if coroutine.status(co) == "dead" then return true, a, b, c end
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

local function descend(W,A,p,n,via)
	if not (A.r0[1][p] or A.r0[2][p] or A.r0[3][p]) then return end
	if not dropsOf(A,p) then error("invalid drop",0) end
	for list = 1,3 do
		local k0,k1 = A.r0[list][p],A.r1[list][p]
		if k0 then
			for k = k0,k1 do
				local lk = A.lk[k]
				local cx,cz = floor(A.lx[k])%CELLS,floor(A.lz[k])%CELLS
				local land = lk*65536+A.lq[k]
				local id = (land*CELLS+cx)*CELLS+cz
				local v = W.landings[id]
				if not v then
					local x = (31-floor(lk/64))*TILE+(cz+0.5)*CS
					local y = (31-lk%64)*TILE+(cx+0.5)*CS
					v = point(W,x,y,land)
					W.landings[id] = v
				end
				if v[9] ~= 0 then
					local tx,ty = A.x0+A.tz[k]*CS,A.y0+A.tx[k]*CS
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
			local aux, ax, ay, az, bx, by, bz = n[5]
			if type(aux) == "table" then
				ax, ay, az, bx, by, bz = seamEnds(W.adtOf(aux.a), aux)
			else
				local A = W.adtOf(floor(n[3]/65536))
				local a, c = A.pv[aux], A.pv[aux%NVP==0 and aux-NVP+1 or aux+1]
				ax, ay, az, bx, by, bz = wx(A, a), wy(A, a), A.vh[a] * CH, wx(A, c), wy(A, c), A.vh[c] * CH
			end
			local fr, to = via, vias[idx+1]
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
				local t0 = L2 > 0 and max(0, min(1, ((n[1] - left[1]) * lx + (n[2] - left[2]) * ly) / L2)) or 0.5
				if sf ~= st then items[#items + 1] = { "S", left, right, sf, st, t0, fr, to }
				else items[#items + 1] = { "P", left, right, sp, fr, to } end
			end
		elseif idx < #chain then
			-- Only the sampled midpoint has a verified landing.
			local A, p, k = W.adtOf(floor(via / 65536)), via % 65536, n[5]
			local e = (p - 1) * NVP
			local a, c = A.pv[e + A.dj[k]], A.pv[e + A.dj[k] % A.pn[p] + 1]
			local ex, ez, eh = A.vx[c] - A.vx[a], A.vz[c] - A.vz[a], A.vh[c] - A.vh[a]
			local L2 = ex * ex + ez * ez
			local t = ((A.tx[k] - A.vx[a]) * ex + (A.tz[k] - A.vz[a]) * ez) / L2
			local takeoff = { A.x0 + A.tz[k]*CS, A.y0 + A.tx[k]*CS, (A.vh[a]+t*eh)*CH }
			local nx, ny = n[1], n[2]
			local land, q = W.adtOf(floor(n[3]/65536)), n[3]%65536
			local px,pz = (ny-land.y0)/CS, (nx-land.x0)/CS
			local _, h = holds(land,q,px,pz)
			if not h then h = select(4, nearestOn(land,q,px,pz)) end
			local nz = h * CH
			items[#items + 1] = { "P", takeoff, takeoff, sp, via, false, drop = true }
			items[#items + 1] = { "F", nx, ny, nz, true, run, node = idx }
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
-- written offline by pack.py); verified against coordinates so stale or synthetic places fall back to standing().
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
-- T.Sight(c, at, x, y, tx, ty, res) -> whether the straight line from world point x, y on place at (T.Locate's) to tx,
-- ty lies on the mesh: polygon after polygon, each the one across the edge the line leaves the last by (an edge two
-- share, or a seam's overlap holding the crossing), all ground or all water as at's is (one speed, so the line is the
-- fastest between its ends); when clear, returns true, 1 and the final tile and polygon;
-- when not, false and the fraction of the line before what stops it. Detour's
-- dtNavMeshQuery::raycast: with res (a list, empty), the polygons the line crosses into it (keys ADT * 65536 +
-- polygon, at's first), at most RES of them, as raycast's path. Only ADTs read already (a frame's read): one not read
-- is no sight. Nothing is made.
local seen = {} -- the polygons of a run of crossings that made no way along the line (through a vertex several share)
local RES = 32 -- polygons a ray's path holds (Detour's optimizePathVisibility and optimizePathTopology: MAX_RES)
function T.Sight(c, at, x, y, tx, ty, res)
	if at.c ~= c or at.dataset ~= T.Dataset(c) then return false, 0 end
	local d = T.Maps[c]
	local A = d and adt(c, d, at.a, nil, "mesh")
	if type(A) ~= "table" then return false, 0 end
	local p, t, run = at.p, 0, 0
	if res then res[1] = at.a * 65536 + p end
	local water = A.pw[p]
	while true do
		local sx, sz = (y - A.y0) / CS, (x - A.x0) / CS
		local fx, fz = (ty - A.y0) / CS, (tx - A.x0) / CS
		local e = (p - 1) * NVP
		local jo,out = exitEdge(A,p,sx,sz,fx,fz)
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
					local O = adt(c, d, sm.oa, nil, "mesh")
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
	while CORNERS[1] and CORNERS[1][1] == x and CORNERS[1][2] == y do table.remove(CORNERS, 1) end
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
	if z then return compatible(floorZ/CH,z,ze),floorZ,t end
	if crossing then return true,floorZ,t end
	if not at or not at.a or not at.p or at.c ~= a.c or at.dataset ~= T.Dataset(a.c) then return false end
	local A, p = polyAt(at.c, at.a*65536+at.p)
	if not A then return false end
	return holding(A,at.x,at.y,locCand,floorZ,nil,p)>0,floorZ,t
end

-- A clear ray establishes the exact polygon at a shared vertex. Between
-- sparse observations, follow connected portals around any intervening bend.
function T.Advance(start,x,y)
	local c = start.c
	if start.off or start.dataset ~= T.Dataset(c) then return end
	local open,_,a,p = T.Sight(c,start,start.x,start.y,x,y)
	if not open then
		local from = start.a*65536+start.p
		local n = moveAlong(c,from,start.x,start.y,x,y) or moveAlong(c,from,start.x,start.y,x,y,nil,0.5)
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

-- the reader's own, for tools/test_walkmaps.py: an ADT read (adt(inst, d, key, hold)), a polygon's neighbours and
-- its drops worked out
T.Mesh = { adt = adt, neighbours = neighbours, dropsOf = dropsOf }

-- Prefer contacts accessible without dropping. A start or jump can also
-- put the player on a component outside the fixed travel network.
local function pinContact(places, src, surface, d, A, cand, pin)
	local extra = {}
	if places[1].c == pin.c then for c in pairs(src) do extra[c] = true end end
	for i = 3, #places do
		local place = places[i]
		if place.jump and place.c == pin.c then
			local set = surface(place)
			for c in pairs(set) do extra[c] = true end
		end
	end
	local floors, level, stacked = {}
	for _,p in ipairs(cand) do
		local c = A.pc[p]
		if extra[c] or byte(d.fixed, c + 1) == 2 then
			local _, h = holds(A, p, (pin.y - A.y0) / CS, (pin.x - A.x0) / CS)
			if floors[1] and (level ~= h or A.pc[floors[1]] ~= c) then stacked = true end
			floors[#floors+1],level = p,h
		end
	end
	return floors,stacked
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
-- a deck of a destination: the point on polygon p of A, its height there (yards)
local function deck(point, A, p)
	local _, h = holds(A, p, (point.y - A.y0) / CS, (point.x - A.x0) / CS)
	return {c=point.c,x=point.x,y=point.y,a=A.key,p=p,dataset=T.Dataset(point.c),radius=point.radius,
		visit=point.visit,h=h*CH,key=point.key .. "/deck/" .. A.key .. "/" .. p}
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
		-- An anonymous XY pin has no required deck. Service reports do:
		-- travel time cannot distinguish the shop from its roof, so each
		-- deck the report stands over is a candidate (T.Plan's decks).
		local mapPin = (pin.visits or pin.locationKind) and not (pin.z or pin.a or pin.interaction or pin.window)
		local decks
		local function resolve(point)
			if issue ~= "floors" or point.z or point.interaction or point.a then return point end
			local floors,stacked = pinContact(places, src, surface, d, tile, candidates, point)
			if not floors[1] then
				if mapPin then issue="nowhere" end
				return point
			end
			if stacked and (point.locationKind ~= "pin" or point.visits) then
				-- (one deck per component and height: polygons meeting under the point are one floor)
				if point == pin then
					local seen = {}
					decks = {}
					for _,p in ipairs(floors) do
						local q = deck(point, tile, p)
						local id = tile.pc[p] .. "/" .. q.h
						if not seen[id] then seen[id], decks[#decks+1] = true, q end
					end
				end
				return point
			end
			for _,p in ipairs(floors) do target[tile.pc[p]]=true end
			issue=nil
			return {c=point.c,x=point.x,y=point.y,visit=point.visit,visits=point.visits,radius=point.radius,
				a=tile.key,p=floors[1],floors=stacked and floors,dataset=T.Dataset(point.c),
				key=point.key .. "/" .. tile.key .. "/" .. table.concat(floors,",")}
		end
		pin = resolve(pin)
		-- A recorded visit on a single floor settles an ambiguous centre. Visits
		-- in different components are each a candidate deck, never priced apart.
		local visits
		if mapPin and (issue == "nowhere" or issue == "floors") and pin.visits then
			local found,count,prior,original={},0,target,issue
			for _, v in ipairs(pin.visits) do
				if v.c == pin.c and (v.x-pin.x)^2+(v.y-pin.y)^2 <= v.span^2 then
					local q = {c=v.c,x=v.x,y=v.y,visit=true,
						key=pin.key .. ("/visit/%.17g/%.17g"):format(v.x,v.y)}
					target, d, issue, tile, candidates = surface(q)
					q = resolve(q)
					if issue=="unreadable" then return nil,"destination walking map unreadable" end
					if not issue then
						for comp in pairs(target) do
							if not found[comp] then count = count + 1 end
							if not found[comp] or q.key<found[comp].key then found[comp]=q end
						end
					end
				end
			end
			if count > 1 then
				decks = {}
				for _,q in pairs(found) do
					local out = {}
					standing(contacts(J, q.c, d, hold, true), q, out, false)
					decks[#decks+1] = deck(q, hold[q.c * 4096 + out[2]], out[1])
				end
			elseif count == 1 then target,visits,issue=found,found,nil
			else issue,target=original,prior end
		end
		if decks and issue then
			table.sort(decks, function(a, b) return a.h < b.h or a.h == b.h and a.key < b.key end)
			return nil, T.UNKNOWN_FLOOR, decks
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
