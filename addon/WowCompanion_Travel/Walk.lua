-- Our walking maps' reader (WowCompanion_Walk<instance map>, load on demand, built by tools/nav/ from the
-- game client's own terrain, buildings and models and written by tools/nav/pack.py, which says the bytes).
-- Each map is one addon, WowCompanion_Walk<inst> (its components' reach, the drops between them, which part
-- holds each tile), and its tiles a few more, WowCompanion_Walk<inst>_<part>, about 2 MB each: a map's addon
-- is loaded when the map is first asked about and a part when a tile in it is, one load a call (the caller
-- asks again) and never in a fight. The Compendium reads them through these (Harvest_Checklist's Sources.lua).
--   T.Maps                 { [inst] = { reach, drops, parts, tiles } }: what the maps' addons fill
--   T.Game                 the game as the reader asks it: AddOnExists(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not), Fight();
--                          tools/test_walkmaps.py stands in for it
--   T.HasWalkMaps(inst)    whether the walking maps of inst are installed
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked
--                          to from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; partOf: a
--                          byte a tile); true while it is being loaded (ask again: a load or an unpack a
--                          call); nil where none is installed or it would not load
--   T.WalkTile(d, inst, key)  tile key's (ty * 64 + tx) string: false where the map holds nothing, true while
--                          its part is loaded (ask again), nil when its part would not load
--   T.UnpackTile(src)      { b (its bytes), n (surfaces), comps (the map's component of each local index) }
--   T.U32(s, o, count, k)  the uint32 at index k (1-based) of a list of count laid as four byte planes from o
-- What walks is read at the maps' own resolution, the samples (T.SAMPLE: 1.04 yd, 4 a cell's side): a surface
-- holds a sample at most once (its node there), and a body walks from a node to the node of the sample next
-- along x or y exactly where the maps keep a step between the two (a surface's own, between two surfaces of a
-- cell, or over a cell's edge). The tile's bytes are read in place; nothing is made per sample crossed.
--   Straight: a body walks straight from a point to a point when its line crosses each edge between samples by
--     a step of the surfaces it may be on; a line through a samples' corner passes by either sample beside it.
--     Which edge a line leaves a sample by is asked of the sample's corner that way: the sign of one cross
--     product of the line and the corner, the same numbers whenever that line meets that corner (no running
--     sum, no tolerance); 0, through the corner, is what a line aimed at a corner gets there. Never across a drop.
--   T.Walk(from, to, speeds) -> a job: job.Step(more) works while more() and is true when done; then
--                          job.seconds (nil: no way) and job.path ({ { x, y, u, v, o, drop }, ... }: from, each
--                          corner, to; x, y world yards; u, v the same in samples (x / T.SAMPLE), exact halves
--                          at the corners, which are samples' middles; o the surface it is on, its ordinal in
--                          its cell; drop: reached by a drop from the point before, the way's end too). from
--                          and to are places ({ c, x, y, z }: c the instance map, x north and y west, z the
--                          height when known); speeds { run, swim }, yards a second (GetUnitSpeed's).
--     The way: a search for the fewest cells over the surfaces and their steps and drops (A*, the cells along x
--     and y as its cost, none for a step between two surfaces of one cell, and their count to the goal's cell as
--     its estimate, which never overstates); then through the samples of those surfaces in their order, the
--     fewest samples (each surface's own steps, then the steps or the drops that join it to the next: every
--     point a node, each next to the last by a step or a drop of the maps); then straightened: from each corner
--     the next is a point of that way in sight of it, the furthest when sight along the way runs unbroken, found
--     by halving; done from both ends, the shorter kept. Its seconds are the straight stretches' at run speed
--     over ground and swim speed over water (a surface with any ground node is ground), and each drop's stretch
--     (between its two points) at run speed: the path's own length on the flat, so never under the straight
--     line's (the planner's bound); heights are not counted (a slope's stretch is its flat length, a fall takes
--     no time), and the path is the fewest cells straightened, not the fewest seconds (it does not weigh water
--     against ground). A place stands on the surfaces that hold its sample: of them the one nearest its height
--     (a surface's height is its nodes' mean), every one without a height: the maps cannot say which floor a
--     place with no height is on, so a way from a sample of several floors may begin on one the player is not
--     on. A place whose sample no surface holds, or one no walk and drop from the start reaches (the maps'
--     components), has no way. Tiles are loaded and unpacked as the search reaches them, in slices, the 16
--     used last kept. job.cells and job.expanded: the search's cells and the surfaces it settled (what the
--     tests measure).
--   T.Sight(a, b, more)    whether a body walks straight from place a (standing as T.Walk's from does) to
--                          point b on a's map ({ x, y, o }, or a path's point with its u, v: on surface o of its
--                          cell, any that holds its sample without one): true or false (and "nowhere" when no
--                          surface holds a's sample); nil to be gone on with: the same call again goes on
--                          from where it stopped (more() ran out, asked every 16 samples crossed, or a tile
--                          is being loaded)
--   T.Furthest(a, p, q, more)  the furthest point of the path's leg from p to q (points of a path, on a's
--                          map) a body walks straight to from place a: t (0 at p, 1 at q), and where the line
--                          of sight is held back from going further, the corner of the maps' samples it turns
--                          about (x, y: world yards; none where it is not held back by a corner); false when no
--                          point of the leg is in sight ("nowhere" as T.Sight's); nil to be gone on with, as
--                          T.Sight (one leg is looked along at a time: another's call begins anew).
--                          The leg is walked first, a sample at a time, from p's surface: its samples, the
--                          surfaces it is on in each, and how far along it leaves each (so the surface a point
--                          of the leg is on is the leg's own, and the sample a line to it ends in is one of
--                          the leg's). A point of the leg is in sight when the line to it comes to its sample
--                          on a surface the leg walks there. Found from q backwards: a line stopped at an
--                          edge is turned back to the nearer end of that edge, the line from a through that
--                          corner (aimed at the corner, so through it by construction) to where it meets the
--                          leg; one stopped with no such end short of where it was (it came to the leg's
--                          sample on another surface, or was stopped past the leg) goes back to where the leg
--                          comes into that sample; an edge that hides the leg back past p leaves p itself to
--                          try. Each line is O(its samples); a turn-back along a wall of N samples' corners
--                          is N lines, O(N * N) samples, each call bounded by more() all the same (looks
--                          from near the ways of walks at random on the real maps, more() asked every 16
--                          samples: 164 looks in Stormwind asked it 5 times on average and 16 at most; 516 in
--                          Orgrimmar 14 on average and 480 at most, a leg of 102 yd with no point in sight,
--                          2026-12-06).
--                          So the point is the furthest in sight wherever what stops a line stops every
--                          line across that edge (samples of one surface each); where surfaces lie over each
--                          other it is a point in sight, and one further along may be too.
--   T.CELL, T.SAMPLE       the maps' cell and its sample, yards
local T = WC.Travel
local byte = string.byte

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
		T.Game.LoadAddOn(name(inst))
		if not T.Maps[inst] then
			none[inst] = true
			return nil
		end
		return true
	end
	if not d.fixed then
		local fixed, drops, parts = T.Game.Inflate(d.reach), T.Game.Inflate(d.drops), T.Game.Inflate(d.parts)
		if not (fixed and drops and parts) then
			T.Maps[inst], none[inst] = nil, true
			return nil
		end
		d.fixed, d.dropBytes, d.dropCount, d.partOf, d.tried = fixed, drops, #drops / 8, parts, {}
		-- a call of its own: unpacked with a part's load after it, one call took 15 ms in game (2026-12-05)
		return true
	end
	return d
end

function T.WalkTile(d, inst, key)
	local part = byte(d.partOf, key + 1)
	if part == 0 then return false end
	local src = d.tiles[key]
	if src then return src end
	if d.tried[part] then return nil end
	if T.Game.Fight() then return true end
	d.tried[part] = true
	T.Game.LoadAddOn(name(inst, part))
	return true
end

function T.UnpackTile(src)
	local b = T.Game.Inflate(src)
	if not b then return nil end
	local b1, b2, b3, b4 = byte(b, 1, 4)
	local n = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	local at = 16388 + 5 * n
	local m = byte(b, at + 1) + byte(b, at + 2) * 256
	local comps = {}
	for k = 1, m do
		local o = at + 2 + k
		comps[k] = byte(b, o) + byte(b, o + m) * 256 + byte(b, o + 2 * m) * 65536 + byte(b, o + 3 * m) * 16777216
	end
	return { b = b, n = n, comps = comps }
end

function T.U32(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end

-- The walk -------------------------------------------------------------------------------------------
-- Samples are global here: a place is (x / SS, y / SS) in samples (x north, y west in yards; SS the sample, a
-- quarter of the cell CS), its sample (ix, iy) their floors; the sample's cell is gx = floor(ix / 4), gy =
-- floor(iy / 4), its place in the cell k = (ix % 4) * 4 + iy % 4 (pack.py's sample k); a tile is ty = 31 -
-- floor(gx / 128), tx = 31 - floor(gy / 128) and its cell (gx % 128) * 128 + gy % 128 (pack.py's I * 128 + J).
-- A surface is a cell and its ordinal among the cell's surfaces; it holds a sample at most once, so a node (a
-- place a body stands) is a sample and a surface's ordinal in the sample's cell.
local floor, sqrt, abs = math.floor, math.sqrt, math.abs
local CS = (1600 / 3) / 128
local SS = CS / 4
local GROUND = 1
local P2 = { [0] = 1, 2, 4, 8, 16, 32, 64, 128 }

-- the tiles unpacked for walking, the KEEP used last, each in slices: its surfaces' first index in each cell
-- (first[c], 1-based; first[16384] = n + 1), their heights and where each one's lists of steps begin (ou, ov,
-- of: along u, along v, drops; oi: inside its cell, kept only for the few surfaces that have such steps)
local KEEP = 16
local unpacked, held, tick = {}, 0, 0
local EMPTY = { empty = true }

local function begin(src)
	local u = T.UnpackTile(src)
	if not u then return { empty = true } end
	local n = u.n
	local at = 16388 + 5 * n + 2 + 4 * #u.comps
	return { b = u.b, n = n, comps = u.comps, first = {}, z = {}, ou = {}, ov = {}, oi = {}, of = {},
		kat = 16388 + 2 * n, cat = 16388 + 3 * n, hat = at, pu = at + 2 * n, pv = at + 4 * n,
		cu = at + 6 * n, cv = at + 7 * n, ci = at + 8 * n, cf = at + 9 * n, o = at + 10 * n,
		phase = 1, at = 0, run = 1, q = 0, wu = 0, wv = 0, wi = 0, f = 0 }
end

-- a step of unpacking while more(): true when the tile is whole
local function unpackSome(t, more)
	local b, n = t.b, t.n
	if t.phase == 1 then
		local first, run = t.first, t.run
		for c = t.at, 16383 do
			first[c] = run
			run = run + byte(b, 5 + c)
			if c % 2048 == 2047 and c < 16383 and not more() then
				t.at, t.run = c + 1, run
				return false
			end
		end
		first[16384] = run
		t.phase, t.at = 2, 1
	end
	local z, ou, ov, oi, of = t.z, t.ou, t.ov, t.oi, t.of
	local q, wu, wv, wi, f = t.q, t.wu, t.wv, t.wi, t.f
	local cu, cv, ci, cf = t.cu, t.cv, t.ci, t.cf
	for s = t.at, n do
		q = (q + byte(b, 16388 + s) + byte(b, 16388 + n + s) * 256) % 65536
		z[s] = (q >= 32768 and q - 65536 or q) / 4
		ou[s], ov[s], of[s] = wu, wv, f
		local inside = byte(b, ci + s)
		if inside > 0 then oi[s] = wi end
		wu, wv, wi, f = wu + byte(b, cu + s), wv + byte(b, cv + s), wi + inside, f + byte(b, cf + s)
		if s % 1024 == 0 and s < n and not more() then
			t.at, t.q, t.wu, t.wv, t.wi, t.f = s + 1, q, wu, wv, wi, f
			return false
		end
	end
	-- the lists' places: along u the ordinals (o) then their bits (ub), along v the same (vo, vb), inside the
	-- cells the ordinals (io) and their bits along u and along v (iu, iv: two planes of wi each), the drops'
	-- ways, samples and ordinals (fw, fs, fo)
	t.ub, t.vo = t.o + wu, t.o + 2 * wu
	t.vb, t.io = t.vo + wv, t.vo + 2 * wv
	t.iu, t.iv, t.wi = t.io + wi, t.io + 3 * wi, wi
	t.fw = t.io + 5 * wi
	t.fs, t.fo = t.fw + f, t.fw + 2 * f
	t.phase, t.ready = 3, true
	return true
end

-- the tile holding global cell gx, gy of inst: its arrays, EMPTY where the map holds nothing there, nil
-- while it is being loaded or unpacked (ask again)
local function tileAt(inst, d, gx, gy, more)
	local ty, tx = 31 - floor(gx / 128), 31 - floor(gy / 128)
	if ty < 0 or ty > 63 or tx < 0 or tx > 63 then return EMPTY end
	local key = ty * 64 + tx
	local id = inst * 4096 + key
	local t = unpacked[id]
	if not t then
		local src = T.WalkTile(d, inst, key)
		if src == true then return nil end
		t = src and begin(src) or { empty = true } -- (its own table: kept, and stamped with its last use)
		unpacked[id], held = t, held + 1
		while held > KEEP do
			local old, least
			for k, v in pairs(unpacked) do
				if v ~= t and (not least or v.tick < least) then old, least = k, v.tick end
			end
			unpacked[old], held = nil, held - 1
		end
	end
	tick = tick + 1
	t.tick = tick
	if t.empty or t.ready then return t end
	if not unpackSome(t, more) then return nil end
	return t
end

local function cellOf(gx, gy) return (gx % 128) * 128 + gy % 128 end
-- a surface's place as one number, and back (a map's cells run from -4096 to 4095 each way)
local OFF = 4096
local function node(gx, gy, ord) return ((gx + OFF) * 16384 + gy + OFF) * 256 + ord end
local function unnode(id)
	local ord = id % 256
	local r = (id - ord) / 256
	local gy = r % 16384
	return (r - gy) / 16384 - OFF, gy - OFF, ord
end

-- bit k of the 16 kept as two planes of count bytes: its low byte at lo
local function bit16(b, lo, count, k)
	if k < 8 then return floor(byte(b, lo) / P2[k]) % 2 == 1 end
	return floor(byte(b, lo + count) / P2[k - 8]) % 2 == 1
end
-- whether surface s of t holds sample k
local function holds(t, s, k) return bit16(t.b, t.hat + s, t.n, k) end
-- whether surface s's own nodes at sample k and at the next along (way 1: u, k + 4; way 2: v, k + 1) step to
-- each other: it holds both and nothing parts them
local function own(t, s, k, way)
	local b, n = t.b, t.n
	if way == 1 then return bit16(b, t.hat + s, n, k) and bit16(b, t.hat + s, n, k + 4) and not bit16(b, t.pu + s, n, k) end
	return bit16(b, t.hat + s, n, k) and bit16(b, t.hat + s, n, k + 1) and not bit16(b, t.pv + s, n, k)
end

-- sets of surfaces are arrays kept by their users and a count: nothing is made per sample crossed
local function add(out, n, o)
	for i = 1, n do if out[i] == o then return n end end
	out[n + 1] = o
	return n + 1
end
local function among(set, n, o)
	for i = 1, n do if set[i] == o then return true end end
	return false
end

local WAYS = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } } -- a drop's way: u+, v+, u-, v-

-- The surfaces of the sample next along (dx, dy) (one of them 0, the other 1 or -1) that the n surfaces in set
-- (ordinals of sample (ix, iy)'s cell) step to, into out (ordinals of that sample's cell): how many; nil while a
-- tile is being loaded. Inside a cell: a surface's own two nodes, and the cell's steps between two surfaces
-- (kept by the surface of the lower sample); over a cell's edge: the steps kept by the cell further back.
local function over(inst, d, ix, iy, set, n, dx, dy, out, more)
	if n == 0 then return 0 end
	local gx, gy = floor(ix / 4), floor(iy / 4)
	local t = tileAt(inst, d, gx, gy, more)
	if not t then return nil end
	local i, j = ix % 4, iy % 4
	local way, fwd = dx ~= 0 and 1 or 2, dx + dy > 0
	local at = way == 1 and i or j   -- how far along the cell the sample is
	local b, m = t.b, 0
	local s0 = t.first[cellOf(gx, gy)]
	if fwd and at < 3 or not fwd and at > 0 then
		local k = i * 4 + j   -- the lower sample of the two
		if not fwd then k = way == 1 and k - 4 or k - 1 end
		for x = 1, n do
			if own(t, s0 + set[x], k, way) then m = add(out, m, set[x]) end
		end
		local wi = t.wi
		if wi == 0 then return m end
		local plane = way == 1 and t.iu or t.iv
		if fwd then
			for x = 1, n do
				local s = s0 + set[x]
				local r0 = t.oi[s]
				if r0 then
					for r = r0 + 1, r0 + byte(b, t.ci + s) do
						if bit16(b, plane + r, wi, k) then m = add(out, m, byte(b, t.io + r)) end
					end
				end
			end
		else
			for o2 = 0, t.first[cellOf(gx, gy) + 1] - s0 - 1 do
				local s = s0 + o2
				local r0 = t.oi[s]
				if r0 then
					for r = r0 + 1, r0 + byte(b, t.ci + s) do
						if bit16(b, plane + r, wi, k) and among(set, n, byte(b, t.io + r)) then m = add(out, m, o2) end
					end
				end
			end
		end
		return m
	end
	local k = way == 1 and j or i   -- which of the edge's four samples
	if fwd then
		for x = 1, n do
			local s = s0 + set[x]
			local r0, cnt, ords, bits
			if way == 1 then r0, cnt, ords, bits = t.ou[s], byte(b, t.cu + s), t.o, t.ub else r0, cnt, ords, bits = t.ov[s], byte(b, t.cv + s), t.vo, t.vb end
			for r = r0 + 1, r0 + cnt do
				if floor(byte(b, bits + r) / P2[k]) % 2 == 1 then m = add(out, m, byte(b, ords + r)) end
			end
		end
		return m
	end
	local g2x, g2y = floor((ix + dx) / 4), floor((iy + dy) / 4)
	local t2 = tileAt(inst, d, g2x, g2y, more)
	if not t2 then return nil end
	if t2.empty then return 0 end
	b = t2.b
	local c2 = cellOf(g2x, g2y)
	s0 = t2.first[c2]
	for o2 = 0, t2.first[c2 + 1] - s0 - 1 do
		local s = s0 + o2
		local r0, cnt, ords, bits
		if way == 1 then r0, cnt, ords, bits = t2.ou[s], byte(b, t2.cu + s), t2.o, t2.ub else r0, cnt, ords, bits = t2.ov[s], byte(b, t2.cv + s), t2.vo, t2.vb end
		for r = r0 + 1, r0 + cnt do
			if floor(byte(b, bits + r) / P2[k]) % 2 == 1 and among(set, n, byte(b, ords + r)) then
				m = add(out, m, o2)
				break
			end
		end
	end
	return m
end

-- A ray: a body walking straight over the samples from a point, on any of a set of surfaces. Its state is one
-- table, used again for the next ray: its surfaces now (set, n), spare sets (each with room for the floors of a
-- sample from the start, so none grows as the ray goes but over a sample of more than eight), and where it is.
local function room() return { 0, 0, 0, 0, 0, 0, 0, 0 } end
local function ray() return { set = room(), alt = room(), s1 = room(), s2 = room(), s3 = room(), w = room(), n = 0, wn = 0 } end

-- R sent from the point (px, py) of sample (ix, iy) along the line to (qx, qy), to end in sample (ex, ey), on the
-- surfaces the caller put in R.set (R.n of them); to end on one of R.w (R.wn of them; none: on any). speeds:
-- its seconds counted too.
local function send(R, inst, d, px, py, ix, iy, qx, qy, ex, ey, speeds)
	R.inst, R.d, R.px, R.py, R.dx, R.dy = inst, d, px, py, qx - px, qy - py
	R.ix, R.iy, R.ex, R.ey = ix, iy, ex, ey
	-- (it goes toward its end's sample: the line's own way wherever that sample is on the line)
	R.sx = ex > ix and 1 or ex < ix and -1 or qx > px and 1 or -1
	R.sy = ey > iy and 1 or ey < iy and -1 or qy > py and 1 or -1
	R.speeds, R.seconds, R.prev, R.tt, R.done, R.ax = speeds, 0, 0, 0, nil, nil
	R.len = sqrt(R.dx * R.dx + R.dy * R.dy) * SS
end

-- the speed over the ray's surfaces now: run where one of them is ground; nil while a tile is being loaded
local function pace(R, more)
	local gx, gy = floor(R.ix / 4), floor(R.iy / 4)
	local t = tileAt(R.inst, R.d, gx, gy, more)
	if not t then return nil end
	if t.empty then return R.speeds.swim end
	local s0 = t.first[cellOf(gx, gy)]
	for x = 1, R.n do
		if byte(t.b, t.kat + s0 + R.set[x]) == GROUND then return R.speeds.run end
	end
	return R.speeds.swim
end

-- The ray walked on, while more() (asked every EVERY samples) and for at most limit samples: true at its end (its
-- surfaces there in R.set, R.n; R.seconds), false when stopped (R.ax, R.ay, R.bx, R.by: the two ends, corners of
-- the samples, of the samples' edge no step of its surfaces crosses; stopped at a corner: of each way round it,
-- the far end of the edge that stopped that way; no R.ax: it came to its end's sample on no surface wanted),
-- "on" after limit samples, nil to be gone on with (the same call again). Which side of a sample the line leaves
-- by is asked of the sample's corner that way: the sign of the corner's cross product with the line, the same
-- numbers whenever the same line meets the same corner, so a line through a corner (0 exactly when the line was
-- aimed at that corner) goes through it, by either sample beside it. An axis come to its end's sample steps no
-- more. R.tt: how far along the line (0 to 1) it leaves the sample it is in.
local EVERY = 16
local function march(R, more, limit)
	if R.done ~= nil then return R.done end
	local inst, d = R.inst, R.d
	local px, py, dx, dy, sx, sy, ex, ey = R.px, R.py, R.dx, R.dy, R.sx, R.sy, R.ex, R.ey
	local count = 0
	while R.ix ~= ex or R.iy ~= ey do
		count = count + 1
		if count % EVERY == 0 and not more() then return nil end
		local ix, iy = R.ix, R.iy
		local cx, cy = sx > 0 and ix + 1 or ix, sy > 0 and iy + 1 or iy
		local way
		if ix == ex then
			way = 2
		elseif iy == ey then
			way = 1
		else
			local c = ((cx - px) * dy - (cy - py) * dx) * sx * sy
			way = c < 0 and 1 or c > 0 and 2 or 3
		end
		local tt
		if way == 2 then tt = dy ~= 0 and (cy - py) / dy or 1 else tt = dx ~= 0 and (cx - px) / dx or 1 end
		tt = tt > 1 and 1 or tt < R.prev and R.prev or tt
		R.tt = tt
		local v
		if R.speeds then
			v = pace(R, more)
			if not v then return nil end
		end
		local set, n, out = R.set, R.n, R.alt
		local m
		if way == 1 then
			m = over(inst, d, ix, iy, set, n, sx, 0, out, more)
			if not m then return nil end
			if m == 0 then
				R.ax, R.ay, R.bx, R.by, R.done = cx, iy, cx, iy + 1, false
				return false
			end
			R.ix = ix + sx
		elseif way == 2 then
			m = over(inst, d, ix, iy, set, n, 0, sy, out, more)
			if not m then return nil end
			if m == 0 then
				R.ax, R.ay, R.bx, R.by, R.done = ix, cy, ix + 1, cy, false
				return false
			end
			R.iy = iy + sy
		else
			local a = over(inst, d, ix, iy, set, n, sx, 0, R.s1, more)
			m = a and over(inst, d, ix + sx, iy, R.s1, a, 0, sy, out, more)
			if not m then return nil end
			local b = over(inst, d, ix, iy, set, n, 0, sy, R.s2, more)
			local b2 = b and over(inst, d, ix, iy + sy, R.s2, b, sx, 0, R.s3, more)
			if not b2 then return nil end
			for x = 1, b2 do m = add(out, m, R.s3[x]) end
			if m == 0 then
				-- round it by u first: stopped at the sample's own edge (from the corner back along v) or the
				-- next sample's (on along u); by v first: its own (back along u) or the next's (on along v)
				R.ax, R.ay, R.bx, R.by = cx, cy - sy, cx - sx, cy
				if a > 0 then R.ax, R.ay = cx + sx, cy end
				if b > 0 then R.bx, R.by = cx, cy + sy end
				R.done = false
				return false
			end
			R.ix, R.iy = ix + sx, iy + sy
		end
		if v then R.seconds = R.seconds + (tt - R.prev) * R.len / v end
		R.prev, R.set, R.alt, R.n = tt, out, set, m
		if count == limit then return "on" end
	end
	if R.wn > 0 then
		local set, n, m = R.set, R.n, 0
		for x = 1, n do
			if among(R.w, R.wn, set[x]) then
				m = m + 1
				set[m] = set[x]
			end
		end
		R.n = m
	end
	if R.n == 0 then
		R.done = false
		return false
	end
	if R.speeds then
		local v = pace(R, more)
		if not v then return nil end
		R.seconds = R.seconds + (1 - R.prev) * R.len / v
	end
	R.tt, R.done = 1, true
	return true
end

-- the components a walk from the components of from reaches (walking, and the map's drops from each), one
-- component a call while more(), until every one of want is reached or none is left: true when done
local function reaching(from)
	local r = { got = {}, queue = {}, head = 1 }
	for c in pairs(from) do
		r.got[c] = true
		r.queue[#r.queue + 1] = c
	end
	return r
end
local function reachSome(d, r, want, more)
	local got, queue = r.got, r.queue
	local drops, cnt = d.dropBytes, d.dropCount
	while true do
		local all = true
		for c in pairs(want) do if not got[c] then all = false end end
		if all or r.head > #queue then return true end
		if not more() then return false end
		local c = queue[r.head]
		r.head = r.head + 1
		local lo, hi = 1, cnt + 1
		while lo < hi do
			local mid = floor((lo + hi) / 2)
			if T.U32(drops, 0, cnt, mid) < c then lo = mid + 1 else hi = mid end
		end
		while lo <= cnt and T.U32(drops, 0, cnt, lo) == c do
			local to = T.U32(drops, 4 * cnt, cnt, lo)
			if not got[to] then
				got[to] = true
				queue[#queue + 1] = to
			end
			lo = lo + 1
		end
	end
end

-- the ordinals of cell c a place at its sample k may be on, into out: how many. The surfaces that hold the
-- sample; of them the one nearest the place's height (the surfaces' heights are their nodes' mean), every one
-- without a height
local function standing(t, c, k, z, out)
	if t.empty then return 0 end
	local s0 = t.first[c]
	local m, best = 0, nil
	for o = 0, t.first[c + 1] - s0 - 1 do
		if holds(t, s0 + o, k) then
			if not z then
				m = m + 1
				out[m] = o
			elseif not best or abs(t.z[s0 + o] - z) < abs(t.z[s0 + best] - z) then
				best = o
			end
		end
	end
	if best then out[1], m = best, 1 end
	return m
end

local function comp(t, s) return t.comps[byte(t.b, t.cat + s) + byte(t.b, t.cat + t.n + s) * 256 + 1] end

-- a binary heap of ids by f, the greater g first among equals
local function push(H, id, f, gg)
	local heap, hf, hg = H.id, H.f, H.g
	local i = #heap + 1
	heap[i], hf[i], hg[i] = id, f, gg
	while i > 1 do
		local p = floor(i / 2)
		if hf[p] < hf[i] or (hf[p] == hf[i] and hg[p] >= hg[i]) then break end
		heap[p], heap[i], hf[p], hf[i], hg[p], hg[i] = heap[i], heap[p], hf[i], hf[p], hg[i], hg[p]
		i = p
	end
end
local function pop(H)
	local heap, hf, hg = H.id, H.f, H.g
	local n = #heap
	heap[1], hf[1], hg[1] = heap[n], hf[n], hg[n]
	heap[n], hf[n], hg[n] = nil, nil, nil
	n = n - 1
	local i = 1
	while true do
		local l, r, m = 2 * i, 2 * i + 1, i
		if l <= n and (hf[l] < hf[m] or (hf[l] == hf[m] and hg[l] > hg[m])) then m = l end
		if r <= n and (hf[r] < hf[m] or (hf[r] == hf[m] and hg[r] > hg[m])) then m = r end
		if m == i then break end
		heap[m], heap[i], hf[m], hf[i], hg[m], hg[i] = heap[i], heap[m], hf[i], hf[m], hg[i], hg[m]
		i = m
	end
end

-- The search over the cells' surfaces: W's next node expanded (W: the walk's state); nil while a tile is being
-- loaded, the goal's id when it is the node, else true
local function expand(W, more)
	local inst, d, H = W.inst, W.d, W.heap
	local id = H.id[1]
	local gx, gy, ord = unnode(id)
	local t = tileAt(inst, d, gx, gy, more)
	local tu = t and tileAt(inst, d, gx - 1, gy, more)
	local tv = tu and tileAt(inst, d, gx, gy - 1, more)
	if not tv then return nil end
	pop(H)
	local g, closed, parent, fell = W.g, W.closed, W.parent, W.fell
	if closed[id] then return true end
	closed[id] = true
	W.job.expanded = W.job.expanded + 1
	if gx == W.egx and gy == W.egy and W.goals[ord] then return id end
	if t.empty then return true end
	local function relax(nb, cost, isFall)
		if closed[nb] then return end
		local ng = g[id] + cost
		if not g[nb] or ng < g[nb] then
			g[nb], parent[nb], fell[nb] = ng, id, isFall
			local nx, ny = unnode(nb)
			push(H, nb, ng + abs(nx - W.egx) + abs(ny - W.egy), ng)
		end
	end
	local c = cellOf(gx, gy)
	local s0, b = t.first[c], t.b
	local s = s0 + ord
	for r = t.ou[s] + 1, t.ou[s] + byte(b, t.cu + s) do relax(node(gx + 1, gy, byte(b, t.o + r)), 1) end
	for r = t.ov[s] + 1, t.ov[s] + byte(b, t.cv + s) do relax(node(gx, gy + 1, byte(b, t.vo + r)), 1) end
	-- the surfaces of the cells before that step to this one
	for way = 1, 2 do
		local t2 = way == 1 and tu or tv
		if not t2.empty then
			local px, py = way == 1 and gx - 1 or gx, way == 1 and gy or gy - 1
			local c2 = cellOf(px, py)
			local b2, f2 = t2.b, t2.first[c2]
			local offs, cnts, ords = way == 1 and t2.ou or t2.ov, way == 1 and t2.cu or t2.cv, way == 1 and t2.o or t2.vo
			for o2 = 0, t2.first[c2 + 1] - f2 - 1 do
				local s2 = f2 + o2
				for r = offs[s2] + 1, offs[s2] + byte(b2, cnts + s2) do
					if byte(b2, ords + r) == ord then
						relax(node(px, py, o2), 1)
						break
					end
				end
			end
		end
	end
	-- the cell's own steps between its surfaces: no cell further
	if t.wi > 0 then
		for o2 = 0, t.first[c + 1] - s0 - 1 do
			local r0 = t.oi[s0 + o2]
			if r0 then
				for r = r0 + 1, r0 + byte(b, t.ci + s0 + o2) do
					local o3 = byte(b, t.io + r)
					if o2 == ord then relax(node(gx, gy, o3), 0) elseif o3 == ord then relax(node(gx, gy, o2), 0) end
				end
			end
		end
	end
	for r = t.of[s] + 1, t.of[s] + byte(b, t.cf + s) do
		local w, k = byte(b, t.fw + r), byte(b, t.fs + r)
		local way, far = WAYS[floor(w / 16) + 1], w % 16 + 1
		local lx, ly = floor((gx * 4 + floor(k / 4) + way[1] * far) / 4), floor((gy * 4 + k % 4 + way[2] * far) / 4)
		relax(node(lx, ly, byte(b, t.fo + r)), abs(lx - gx) + abs(ly - gy), true)
	end
	return true
end

-- The way through the samples of the surfaces the search found (W.path, cell by cell): layer i is surface i's
-- samples, each with the fewest samples walked to it from the start's (dist) and the sample it was come to from
-- (from: in its own layer, or -1 - the sample of the layer before); a layer is settled over its surface's own
-- steps, then carried on to the next by the steps (or drops) that join the two. One layer a call: nil while a
-- tile is being loaded, true when the last is settled.
local function better(dist, from, k, dk, f)
	if not dist[k] or dk < dist[k] then
		dist[k], from[k] = dk, f
		return true
	end
end
local function settle(W, more)
	local inst, d, path, i = W.inst, W.d, W.path, W.layer
	local gx, gy, ord = unnode(path[i])
	local t = tileAt(inst, d, gx, gy, more)
	if not t then return nil end
	local c = cellOf(gx, gy)
	local s = t.first[c] + ord
	local dist, from = W.dist[i], W.from[i]
	if not W.settled then
		local changed = true
		while changed do
			changed = false
			for k = 0, 15 do
				local dk = dist[k]
				if dk then
					if k < 12 and own(t, s, k, 1) and better(dist, from, k + 4, dk + 1, k) then changed = true end
					if k >= 4 and own(t, s, k - 4, 1) and better(dist, from, k - 4, dk + 1, k) then changed = true end
					if k % 4 < 3 and own(t, s, k, 2) and better(dist, from, k + 1, dk + 1, k) then changed = true end
					if k % 4 > 0 and own(t, s, k - 1, 2) and better(dist, from, k - 1, dk + 1, k) then changed = true end
				end
			end
		end
		W.settled = true
	end
	if i == #path then return true end
	local nx, ny, nord = unnode(path[i + 1])
	local nd, nf = {}, {}
	local b = t.b
	if W.fell[path[i + 1]] then
		for r = t.of[s] + 1, t.of[s] + byte(b, t.cf + s) do
			local w, k = byte(b, t.fw + r), byte(b, t.fs + r)
			if dist[k] and byte(b, t.fo + r) == nord then
				local way, far = WAYS[floor(w / 16) + 1], w % 16 + 1
				local lx, ly = gx * 4 + floor(k / 4) + way[1] * far, gy * 4 + k % 4 + way[2] * far
				if floor(lx / 4) == nx and floor(ly / 4) == ny then better(nd, nf, (lx % 4) * 4 + ly % 4, dist[k] + far, -1 - k) end
			end
		end
	elseif nx == gx and ny == gy then
		-- the cell's own steps between the two, kept by the one of the lower sample
		local wi = t.wi
		for turn = 1, 2 do
			local a, other = turn == 1 and s or t.first[c] + nord, turn == 1 and nord or ord
			local r0 = t.oi[a]
			for r = (r0 or 0) + 1, r0 and r0 + byte(b, t.ci + a) or 0 do
				if byte(b, t.io + r) == other then
					for k = 0, 15 do
						for way = 1, 2 do
							if bit16(b, (way == 1 and t.iu or t.iv) + r, wi, k) then
								local k2 = way == 1 and k + 4 or k + 1
								-- (this surface's node at k to the next's at k2, or the next's at k from this one's at k2)
								if turn == 1 then
									if dist[k] then better(nd, nf, k2, dist[k] + 1, -1 - k) end
								elseif dist[k2] then
									better(nd, nf, k, dist[k2] + 1, -1 - k2)
								end
							end
						end
					end
				end
			end
		end
	else
		local way = nx ~= gx and 1 or 2
		local fwd = nx + ny > gx + gy
		local t2, a, other = t, s, nord
		if not fwd then
			t2 = tileAt(inst, d, nx, ny, more)
			if not t2 then return nil end
			a, other = t2.first[cellOf(nx, ny)] + nord, ord
		end
		local b2 = t2.b
		local r0, cnt, ords, bits
		if way == 1 then r0, cnt, ords, bits = t2.ou[a], byte(b2, t2.cu + a), t2.o, t2.ub else r0, cnt, ords, bits = t2.ov[a], byte(b2, t2.cv + a), t2.vo, t2.vb end
		for r = r0 + 1, r0 + cnt do
			if byte(b2, ords + r) == other then
				for e = 0, 3 do
					if floor(byte(b2, bits + r) / P2[e]) % 2 == 1 then
						-- the far edge's sample e of the cell further back, the near edge's of the one further on
						local far, near = way == 1 and 12 + e or e * 4 + 3, way == 1 and e or e * 4
						if fwd then
							if dist[far] then better(nd, nf, near, dist[far] + 1, -1 - far) end
						elseif dist[near] then
							better(nd, nf, far, dist[near] + 1, -1 - near)
						end
					end
				end
			end
		end
	end
	W.dist[i + 1], W.from[i + 1], W.layer, W.settled = nd, nf, i + 1, false
	return "on"
end

function T.Walk(from, to, speeds)
	local job = { expanded = 0 }
	local inst = from.c
	local X0, Y0, X1, Y1 = from.x / SS, from.y / SS, to.x / SS, to.y / SS
	local six, siy, eix, eiy = floor(X0), floor(Y0), floor(X1), floor(Y1)
	local sgx, sgy = floor(six / 4), floor(siy / 4)
	local sk, ek = (six % 4) * 4 + siy % 4, (eix % 4) * 4 + eiy % 4
	local W = { job = job, inst = inst, egx = floor(eix / 4), egy = floor(eiy / 4), heap = { id = {}, f = {}, g = {} },
		g = {}, parent = {}, fell = {}, closed = {} }
	local starts, nstarts, ends, reach
	local stage = "maps"
	local pts, pull, pulls

	-- the corners, a stretch between drops at a time: from each corner the next is the furthest point of the way
	-- in sight (a binary search over the stretch's points); done from each end of the way, the shorter kept. A
	-- pull is along seq (the points' indices in either order), drop[k] whether seq[k] to seq[k + 1] is a drop.
	local function point(i)
		if i == 1 then return X0, Y0 end
		if i == #pts then return X1, Y1 end
		return pts[i].ix + 0.5, pts[i].iy + 0.5
	end
	-- the seconds of the straight walk from point a to point j, false when there is none, nil to be gone on with
	local function look(p, a, j, more)
		local R = p.ray
		if not p.sent then
			local ax, ay = point(a)
			local bx, by = point(j)
			R.set[1], R.n, R.w[1], R.wn = pts[a].o, 1, pts[j].o, 1
			send(R, inst, W.d, ax, ay, pts[a].ix, pts[a].iy, bx, by, pts[j].ix, pts[j].iy, speeds)
			p.sent = true
		end
		local s = march(R, more)
		if s == nil then return nil end
		p.sent = false
		return s and R.seconds
	end
	local function newPull(seq, drop) return { seq = seq, drop = drop, k = 1, seconds = 0, corners = { seq[1] }, ray = ray() } end
	local function pullSome(p, more)
		local seq, drop = p.seq, p.drop
		while p.k < #seq do
			if not more() then return false end
			local k = p.k
			if drop[k] then
				local ax, ay = point(seq[k])
				local bx, by = point(seq[k + 1])
				p.seconds = p.seconds + sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) * SS / speeds.run
				p.corners[#p.corners + 1] = seq[k + 1]
				p.k = k + 1
			elseif not p.lo then
				local last = k + 1
				while last < #seq and not drop[last] do last = last + 1 end
				-- (the next point of the way is a step away: in sight)
				local s = look(p, seq[k], seq[k + 1], more)
				if s == nil then return false end
				p.lo, p.loS, p.hi = k + 1, s, last
			elseif p.hi > p.lo then
				local j = p.tried and floor((p.lo + p.hi + 1) / 2) or p.hi
				local s = look(p, seq[k], seq[j], more)
				if s == nil then return false end
				if s then p.lo, p.loS = j, s else p.hi = j - 1 end
				p.tried = true
			else
				p.seconds = p.seconds + p.loS
				p.corners[#p.corners + 1] = seq[p.lo]
				p.k, p.lo, p.hi, p.tried = p.lo, nil, nil, nil
			end
		end
		return true
	end

	function job.Step(more)
		while true do
			if stage == "maps" then
				local m = T.WalkMaps(inst)
				if m == nil or from.c ~= to.c then
					stage = "done"
					return true
				end
				if m == true then return false end
				W.d, stage = m, "ends"
			elseif stage == "ends" then
				local ts = tileAt(inst, W.d, sgx, sgy, more)
				local te = ts and tileAt(inst, W.d, W.egx, W.egy, more)
				if not te then return false end
				starts, ends = {}, {}
				nstarts = standing(ts, cellOf(sgx, sgy), sk, from.z, starts)
				local comps, on = {}, {}
				for x = 1, nstarts do comps[comp(ts, ts.first[cellOf(sgx, sgy)] + starts[x])] = true end
				for x = 1, standing(te, cellOf(W.egx, W.egy), ek, to.z, on) do ends[on[x]] = comp(te, te.first[cellOf(W.egx, W.egy)] + on[x]) end
				reach, stage = reaching(comps), "reach"
			elseif stage == "reach" then
				local want = {}
				for _, c in pairs(ends) do want[c] = true end
				if not reachSome(W.d, reach, want, more) then return false end
				W.goals = {}
				local any = false
				for o, c in pairs(ends) do
					if reach.got[c] then W.goals[o], any = true, true end
				end
				reach = nil
				if not any then
					stage = "done"
					return true
				end
				for x = 1, nstarts do
					local id = node(sgx, sgy, starts[x])
					W.g[id] = 0
					push(W.heap, id, abs(sgx - W.egx) + abs(sgy - W.egy), 0)
				end
				stage = "search"
			elseif stage == "search" then
				if not more() then return false end
				if #W.heap.id == 0 then
					stage = "done"
					return true
				end
				local got = expand(W, more)
				if got == nil then return false end
				if got ~= true then
					local back, id = {}, got
					while id do
						back[#back + 1] = id
						id = W.parent[id]
					end
					W.path = {}
					for i = #back, 1, -1 do W.path[#W.path + 1] = back[i] end
					job.cells = W.g[got]
					W.heap, W.g, W.closed, W.parent = nil, nil, nil, nil
					W.dist, W.from, W.layer, W.settled = { { [sk] = 0 } }, { {} }, 1, false
					stage = "samples"
				end
			elseif stage == "samples" then
				if not more() then return false end
				local got = settle(W, more)
				if got == nil then return false end
				if got == true then
					-- back from the goal's sample: the way's points, each a sample of a surface
					local back, i, k = {}, #W.path, ek
					while k do
						local gx, gy, ord = unnode(W.path[i])
						local f = W.from[i][k]
						back[#back + 1] = { ix = gx * 4 + floor(k / 4), iy = gy * 4 + k % 4, o = ord,
							drop = f and f < 0 and W.fell[W.path[i]] == true or nil }
						if f and f < 0 then i, k = i - 1, -1 - f else k = f end
					end
					pts = {}
					for x = #back, 1, -1 do pts[#pts + 1] = back[x] end
					W.dist, W.from = nil, nil
					if #pts == 1 then
						pull, stage = { seconds = 0, corners = { 1, 1 }, ray = ray() }, "one"
					else
						local fwd, rev, fd, bd = {}, {}, {}, {}
						for x = 1, #pts do
							fwd[x], rev[x] = x, #pts + 1 - x
							if x < #pts then fd[x], bd[x] = pts[x + 1].drop == true, pts[#pts + 1 - x].drop == true end
						end
						pulls = { newPull(fwd, fd), newPull(rev, bd) }
						stage = "pull"
					end
				end
			elseif stage == "one" then
				-- within one sample: straight
				local R = pull.ray
				if not pull.sent then
					R.set[1], R.n, R.wn = pts[1].o, 1, 0
					send(R, inst, W.d, X0, Y0, six, siy, X1, Y1, eix, eiy, speeds)
					pull.sent = true
				end
				local s = march(R, more)
				if s == nil then return false end
				pull.seconds, stage = R.seconds, "pulled"
			elseif stage == "pull" then
				if not pullSome(pulls[1], more) or not pullSome(pulls[2], more) then return false end
				local f, b = pulls[1], pulls[2]
				if b.seconds < f.seconds then
					local corners = {}
					for i = #b.corners, 1, -1 do corners[#corners + 1] = b.corners[i] end
					b.corners = corners
					f = b
				end
				pull, stage = f, "pulled"
			elseif stage == "pulled" then
				job.seconds, job.path = pull.seconds, {}
				for k, i in ipairs(pull.corners) do
					local u, v = point(i)
					local prev = pull.corners[k - 1]
					job.path[#job.path + 1] = { x = u * SS, y = v * SS, u = u, v = v, o = pts[i].o,
						drop = prev and i == prev + 1 and pts[i].drop or nil }
				end
				-- the ends where the places are, to the last digit (the corners' are samples' middles)
				local first, last = job.path[1], job.path[#job.path]
				first.x, first.y, first.u, first.v, last.x, last.y, last.u, last.v = from.x, from.y, X0, Y0, to.x, to.y, X1, Y1
				stage = "done"
				return true
			else
				return true
			end
		end
	end
	return job
end

T.CELL, T.SAMPLE = CS, SS
-- place a's map and the surfaces it may stand on, into out: d (nil: no maps; true: loading), how many (nil while
-- its tile loads), its point in samples and its sample
local function stands(a, out, more)
	local d = T.WalkMaps(a.c)
	if d == nil or d == true then return d end
	local X, Y = a.x / SS, a.y / SS
	local ix, iy = floor(X), floor(Y)
	local gx, gy = floor(ix / 4), floor(iy / 4)
	local t = tileAt(a.c, d, gx, gy, more)
	if not t then return d end
	return d, standing(t, cellOf(gx, gy), (ix % 4) * 4 + iy % 4, a.z, out), X, Y, ix, iy
end

-- the one sight and the one furthest point being looked for: asked again of the same places, gone on with
local S = { ray = ray() }
function T.Sight(a, b, more)
	if not (S.sent and S.c == a.c and S.ax == a.x and S.ay == a.y and S.az == a.z and S.bx == b.x and S.by == b.y and S.bo == b.o) then
		S.c, S.ax, S.ay, S.az, S.bx, S.by, S.bo, S.sent = a.c, a.x, a.y, a.z, b.x, b.y, b.o, false
	end
	local R = S.ray
	if not S.sent then
		local d, n, X, Y, ix, iy = stands(a, R.set, more)
		if d == nil then return false end
		if d == true or not n then return nil end
		if n == 0 then return false, "nowhere" end
		local u, v = b.u or b.x / SS, b.v or b.y / SS
		R.n, R.w[1], R.wn = n, b.o, b.o and 1 or 0
		send(R, a.c, d, X, Y, ix, iy, u, v, floor(u), floor(v))
		S.sent = true
	end
	local s = march(R, more)
	if s == nil then return nil end
	S.sent = false
	return s
end

local F = { ray = ray(), leg = ray(), set = {}, lx = {}, ly = {}, lt = {}, la = {}, ln = {}, ls = {} }
-- the leg's sample k written down: where it is and the surfaces the leg walks there
local function note(k, L)
	F.lx[k], F.ly[k] = L.ix, L.iy
	local at = k > 0 and F.la[k - 1] + F.ln[k - 1] or 0
	F.la[k], F.ln[k] = at, L.n
	for x = 1, L.n do F.ls[at + x] = L.set[x] end
end
function T.Furthest(a, p, q, more)
	if not (F.phase and F.p == p and F.q == q and F.c == a.c and F.ax == a.x and F.ay == a.y and F.az == a.z) then
		F.p, F.q, F.c, F.ax, F.ay, F.az, F.phase = p, q, a.c, a.x, a.y, a.z, "stand"
	end
	local L, R = F.leg, F.ray
	while true do
		local phase = F.phase
		if phase == "stand" then
			local d, n, X, Y, ix, iy = stands(a, F.set, more)
			if d == nil then
				F.phase = nil
				return false
			end
			if d == true or not n then return nil end
			if n == 0 then
				F.phase = nil
				return false, "nowhere"
			end
			F.d, F.n, F.X, F.Y, F.ix, F.iy, F.phase = d, n, X, Y, ix, iy, "from"
		elseif phase == "from" then
			-- the leg, from p on its surface (any of its sample's when it names none) to q on its own
			local pu, pv, qu, qv = p.u or p.x / SS, p.v or p.y / SS, q.u or q.x / SS, q.v or q.y / SS
			local ix, iy = floor(pu), floor(pv)
			if p.o then
				L.set[1], L.n = p.o, 1
			else
				local t = tileAt(a.c, F.d, floor(ix / 4), floor(iy / 4), more)
				if not t then return nil end
				L.n = standing(t, cellOf(floor(ix / 4), floor(iy / 4)), (ix % 4) * 4 + iy % 4, nil, L.set)
			end
			L.w[1], L.wn = q.o, q.o and 1 or 0
			send(L, a.c, F.d, pu, pv, ix, iy, qu, qv, floor(qu), floor(qv))
			F.pu, F.pv, F.eu, F.ev, F.k, F.phase = pu, pv, qu - pu, qv - pv, 0, "leg"
		elseif phase == "leg" then
			-- walked a sample at a time: each sample's surfaces written down, and how far along the leg it is left
			-- (lt). A leg these maps do not walk to its end (nor the search found so) is the part they do
			local k = F.k
			note(k, L)
			local s = march(L, more, 1)
			if s == nil then return nil end
			if s == "on" then
				F.lt[k], F.k = L.prev, k + 1
			else
				if s then note(k, L) end
				F.lt[k] = L.tt
				F.t, F.vx, F.vy, F.phase = L.tt, nil, nil, "aim"
			end
		elseif phase == "aim" then
			-- the line from a to the leg's point at t, in the leg's sample k, on the leg's surfaces there; turned
			-- about the corner (vx, vy), the line is the one from a through that corner, by construction
			local k, t = F.k, F.t
			for x = 1, F.n do R.set[x] = F.set[x] end
			R.n, R.wn = F.n, F.ln[k]
			for x = 1, R.wn do R.w[x] = F.ls[F.la[k] + x] end
			local hx, hy = F.vx, F.vy
			if not hx then hx, hy = F.pu + F.eu * t, F.pv + F.ev * t end
			send(R, a.c, F.d, F.X, F.Y, F.ix, F.iy, hx, hy, F.lx[k], F.ly[k])
			F.phase = "look"
		else
			local s = march(R, more)
			if s == nil then return nil end
			if s then
				F.phase = nil
				return F.t, F.vx and F.vx * SS, F.vy and F.vy * SS
			end
			-- turned back to the nearer end of the edge that stopped it: where the line from a through that end
			-- meets the leg (a + s r = p + u e), the furthest such short of t
			local best, vx, vy, behind
			local t, eu, ev = F.t, F.eu, F.ev
			for i = 1, R.ax and 2 or 0 do
				local cx, cy = i == 1 and R.ax or R.bx, i == 1 and R.ay or R.by
				local rx, ry = cx - F.X, cy - F.Y
				local det = rx * ev - ry * eu
				if det ~= 0 then
					local wx, wy = F.pu - F.X, F.pv - F.Y
					local along, u = (wx * ev - wy * eu) / det, (wx * ry - wy * rx) / det
					if along > 0 and u > 0 and u < t and (not best or u > best) then best, vx, vy = u, cx, cy end
					if along > 0 and u <= 0 then behind = true end
				end
			end
			local k = F.k
			if best then
				-- (the leg's sample that point is in: the first left no sooner)
				while k > 0 and F.lt[k - 1] >= best do k = k - 1 end
				F.t, F.vx, F.vy, F.k = best, vx, vy, k
			elseif t == 0 then
				F.phase = nil
				return false
			elseif behind or k == 0 then
				-- the edge hides the leg back to its start, or the leg's first sample is all that is left: p itself
				F.t, F.vx, F.vy, F.k = 0, nil, nil, 0
			else
				-- no end of an edge to turn about short of here (the line came to the leg's sample on none of the
				-- leg's surfaces, or was stopped past the leg): back to where the leg comes into this sample
				F.t, F.vx, F.vy, F.k = F.lt[k - 1], nil, nil, k - 1
			end
			F.phase = "aim"
		end
	end
end
