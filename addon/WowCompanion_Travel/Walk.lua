-- Our walking maps' reader (WowCompanion_Walk<instance map>, load on demand, built by tools/nav/ from the
-- game client's own terrain, buildings and models and written by tools/nav/pack.py, which says the bytes).
-- Each map is one addon, WowCompanion_Walk<inst> (its components' reach, the drops between them, which part
-- holds each tile), and its tiles a few more, WowCompanion_Walk<inst>_<part>, about 2 MB each: a map's addon
-- is loaded when the map is first asked about and a part when a tile in it is, one load or one string inflated
-- a call (the caller asks again) and never a load in a fight. The Compendium reads them through these
-- (Harvest_Checklist's Sources.lua).
--   T.Maps                 { [inst] = { reach, drops, parts, tiles } }: what the maps' addons fill
--   T.Game                 the game as the reader asks it: AddOnExists(name), LoadAddOn(name), Inflate(s)
--                          (the bytes a string of zlib in base64 holds, nil when it does not), Fight();
--                          tools/test_walkmaps.py stands in for it
--   T.HasWalkMaps(inst)    whether the walking maps of inst are installed
--   T.WalkMaps(inst)       the map's table, its map-wide part unpacked (fixed: a byte a component, 2 walked
--                          to from a fixed place, 1 by a drop only, 0 not; dropBytes, dropCount; partOf: a
--                          byte a tile); true while it is being loaded (ask again: its load, then each of
--                          its three strings inflated, a call each; Kalimdor's drops, 2.2 MB, the longest);
--                          nil where none is installed or it would not load
--   T.WalkTile(d, inst, key)  tile key's (ty * 64 + tx) string: false where the map holds nothing, true while
--                          its part is loaded (ask again), nil when its part would not load
--   T.UnpackTile(src)      { b (its bytes), n (surfaces), comps (the map's component of each local index) }:
--                          a tile whole for the Compendium's reads (the walk unpacks its own, in slices)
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
--                          corner, to; swim the yards swum from the previous point, omitted on dry stretches;
--                          x, y world yards; u, v the same in samples (x / T.SAMPLE), exact halves
--                          at the corners, which are samples' middles; o the surface it is on, its ordinal in
--                          its cell; drop: reached by a drop from the point before, the way's end too). from
--                          and to are places ({ c, x, y, z }: c the instance map, x north and y west, z the
--                          height when known); speeds { run, swim }, yards a second (GetUnitSpeed's).
--     The way is found in three steps, each the fastest of what it is given, and no more is claimed of it:
--     1. A search (A*) over the cells' surfaces. Its nodes are the surfaces; its edges the maps' steps between two
--        surfaces of cells side by side along x or y (half a cell at each one's speed: run on ground, swim on
--        water, a surface with any ground node being ground), the steps between two surfaces of one cell
--        (nothing) and the drops (the cells between their two cells, run). Its estimate is the cells left along
--        x and y at the faster speed: no edge comes a cell nearer for less, so it never overstates and is
--        consistent, and the surfaces found are the fastest sequence over that graph (tools/test_walk.py holds
--        its seconds to Dijkstra's). That graph walks along x and y only, so a straight walk at an angle counts
--        up to 1.41 times its length in it: water is weighed against ground, and a wall's one end against its
--        other, by those counts, and of sequences that count alike (every staircase between two places on open
--        ground) it finds whichever it comes to first (deterministic for a given pair of places). The fastest way at any angle over ground of two speeds
--        (the weighted region problem) has no exact method known, and this is not it.
--     2. Through the samples of those surfaces in their order, the fastest (a sample run or swum as its surface
--        is, half a sample of each over a step between two surfaces, a drop's samples run): every point a node,
--        each next to the last by a step or a drop of the maps.
--     3. Straightened: from each corner the next is a point of that way whose straight line a body walks and
--        takes no longer than the way's own stretch to it, the furthest such when they run unbroken along the
--        way (found by halving); done from both ends, the faster kept. So the way takes no longer than step 2's,
--        and never swims a line the way round runs faster. It is not the fastest of all straightenings: a
--        corner is a point of step 2's way, never one beside it, and where what may be taken does not run
--        unbroken the halving can stop short of the furthest (two corners on one line then).
--     Its seconds are the straight stretches' at run speed over ground and swim speed over water, sample by
--     sample (where floors lie over each other a line may be on several surfaces at once, and such a sample is
--     run when any of them is ground), and each drop's stretch (between its two points) at run speed: the path's
--     own length on the flat, so never under its places' straight line at the faster speed (the planner's bound;
--     held on maps of ponds, walls and drops at random). Heights are not counted: a slope's stretch is its flat
--     length (the maps keep each surface's height, but whether the game's run speed is along the ground or
--     along the flat is not measured), a fall takes no time.
--     A place stands on the surfaces that hold its sample: of them the one nearest its height
--     (a surface's height is its nodes' mean), every one without a height: the maps cannot say which floor a
--     place with no height is on, so a way from a sample of several floors may begin on one the player is not
--     on. A place whose sample no surface holds, or one no walk and drop from the start reaches (the maps'
--     components), has no way. Tiles are loaded and unpacked as the walk reaches them and are its own until
--     it is done (the tiles, below). Every stage goes on from where it stopped, and between two askings of
--     more() (or a call's start or end and the nearest) does one unit of work at most: a load; a string
--     inflated; a slice of a tile's unpacking; 64 of the map's drops; a node expanded; a layer of the way's
--     samples; 64 of its points; 16 samples of a line. On the real maps, over 40 walks between flight masters
--     and one of Kalimdor's length, that was 36,100 of the Lua VM's instructions at most (1,394,600 when one
--     component's drops were gone through whole; 2026-12-06), and tools/test_walk.py holds a walk to 100,000.
--     What more() does not bound is Lua's collector, whose own steps are the longer the more a search holds:
--     in walks that expanded half a million nodes, stretches of 12 ms between two askings with it running
--     where 4.5 ms with it stopped (the wall clock, outside the game).
--     job.searched and job.expanded: the search's seconds over its graph (from the start's cell's middle to
--     the goal's) and the nodes it expanded (what the tests measure).
--   T.Sight(a, b, more)    whether a body walks straight from place a (standing as T.Walk's from does) to
--                          point b on a's map ({ x, y, o }, or a path's point with its u, v: on surface o of its
--                          cell, any that holds its sample without one): true or false (and "nowhere" when no
--                          surface holds a's sample); on success the second result is yards swum. nil to
--                          be gone on with: the same call again goes on
--                          from where it stopped (more() ran out, asked every 16 samples crossed, or a tile
--                          is being loaded)
--   T.Furthest(a, p, q, more)  the furthest point of the path's leg from p to q (points of a path, on a's
--                          map) a body walks straight to from place a: t (0 at p, 1 at q), and where the line
--                          of sight is held back from going further, the corner of the maps' samples it turns
--                          about (x, y: world yards; none where it is not held back by a corner); false when no
--                          point of the leg is in sight ("nowhere" as T.Sight's); nil to be gone on with, as
--                          T.Sight (one leg is looked along at a time: another's call begins anew).
--                          On success the fourth result is the yards swum to the point and on to q.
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
--                          is N lines, O(N * N) samples, each call bounded by more() all the same (asked every
--                          16 samples of the leg march, before each ray / turn-back ray, and every 16 samples
--                          of a ray's march; looks from near the ways of walks at random on the real maps: 164
--                          looks in Stormwind asked it 5 times on average and 16 at most; 516 in Orgrimmar 14
--                          on average and 480 at most, a leg of 102 yd with no point in sight, 2026-12-06).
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
	if not d.partOf then
		-- one of its three strings a call (the three and a part's load after them, in one call, took 15 ms in
		-- game, 2026-12-05); partOf last, so the map is whole once it is there
		local got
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
local GROUND, WATER = 1, 2
local P2 = { [0] = 1, 2, 4, 8, 16, 32, 64, 128 }

-- The tiles unpacked for walking. A tile is its bytes and, beside them, what finding a surface's lists in them
-- needs, as two strings (as numbers in tables, each surface's height among them, the 16 tiles kept after 40
-- walks on the real maps were 35.2 MB; so, 10.5 MB; 2026-12-06): cells, five bytes a cell (the index of its first surface, from 1, in three; the
-- heights' running sum before it, as the bytes keep it, in two), and offs, twelve a surface (where its lists
-- of steps along u, along v and of drops begin, four each: what the format allows is past three); oi, a table,
-- where its steps inside its cell begin, only for the few surfaces that have such. Heights and components are
-- read from the bytes where a walk's ends ask.
-- A tile lives while something holds it (tiles: every one alive, held weakly): the KEEP used last (kept; a
-- tile where the map holds nothing is no more than a mark, and takes none of their places), and
-- whatever reads across calls holds its own while it works (hold: a walk every tile it has read until it is
-- done, a look or a sight those of its lines), so nothing unpacks a tile twice while it works, however many
-- it reads (a walk of Kalimdor's length, Orgrimmar to Gadgetzan, 784,000 nodes over 83 tiles, unpacked tiles
-- 15,342 times when only the 16 used last were kept, 146 s of work outside the game; 83 times so, 8 s). KEEP
-- is a budget, not a need: what stays for the next walk or look to begin from (a plan's walks begin from the
-- same places, a look from where the last did), those 10.5 MB.
-- One call's work at most: a part's load (T.WalkTile), or a tile's bytes inflated, or a slice of unpacking
-- (128 surfaces and the rest of the last one's cell, or 512 cells with fewer).
local KEEP = 16
local tiles = setmetatable({}, { __mode = "v" })
local kept, tick = {}, 0
local EMPTY = { empty = true }
local char, unpack, concat = string.char, unpack, table.concat

-- t among the KEEP used last, the one used longest ago let go
local function keep(t)
	t.kept = true
	local n = #kept + 1
	kept[n] = t
	if n > KEEP then
		local old = 1
		for i = 2, n do
			if kept[i].tick < kept[old].tick then old = i end
		end
		kept[old].kept = false
		kept[old], kept[n] = kept[n], nil
	end
end

-- a step of unpacking, while more() past the first: true when the tile is whole (or holds nothing: its string
-- would not inflate)
local function unpackSome(t, more)
	if not t.b then
		local b = T.Game.Inflate(t.src)
		t.src = nil
		if not b then
			t.empty = true
			return true
		end
		local b1, b2, b3, b4 = byte(b, 1, 4)
		local n = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
		local m = byte(b, 16389 + 5 * n) + byte(b, 16390 + 5 * n) * 256
		local at = 16388 + 5 * n + 2 + 4 * m
		t.b, t.n, t.m, t.oi = b, n, m, {}
		t.kat, t.cat, t.mat, t.hat, t.pu, t.pv = 16388 + 2 * n, 16388 + 3 * n, 16388 + 5 * n + 2, at, at + 2 * n, at + 4 * n
		t.cu, t.cv, t.ci, t.cf, t.o = at + 6 * n, at + 7 * n, at + 8 * n, at + 9 * n, at + 10 * n
		t.c, t.s, t.q, t.wu, t.wv, t.wi, t.f = 0, 0, 0, 0, 0, 0, 0
		t.cb, t.ob, t.cp, t.op, t.cn, t.on = {}, {}, {}, {}, 0, 0
		return false
	end
	-- the two strings' bytes gathered in cb and ob (cn and on of them so far), a string made of each 4,095 and
	-- 4,092 (cp, op), joined at the end
	local b, n, oi = t.b, t.n, t.oi
	local c, s, q, wu, wv, wi, f = t.c, t.s, t.q, t.wu, t.wv, t.wi, t.f
	local cb, ob, cp, op, cn, on = t.cb, t.ob, t.cp, t.op, t.cn, t.on
	local cu, cv, ci, cf = t.cu, t.cv, t.ci, t.cf
	local c0, s0 = c, s
	while c < 16384 do
		cb[cn + 1], cb[cn + 2], cb[cn + 3] = (s + 1) % 256, floor((s + 1) / 256) % 256, floor((s + 1) / 65536)
		cb[cn + 4], cb[cn + 5] = q % 256, floor(q / 256)
		cn = cn + 5
		for _ = 1, byte(b, 5 + c) do
			s = s + 1
			q = (q + byte(b, 16388 + s) + byte(b, 16388 + n + s) * 256) % 65536
			ob[on + 1], ob[on + 2], ob[on + 3], ob[on + 4] = wu % 256, floor(wu / 256) % 256, floor(wu / 65536) % 256, floor(wu / 16777216)
			ob[on + 5], ob[on + 6], ob[on + 7], ob[on + 8] = wv % 256, floor(wv / 256) % 256, floor(wv / 65536) % 256, floor(wv / 16777216)
			ob[on + 9], ob[on + 10], ob[on + 11], ob[on + 12] = f % 256, floor(f / 256) % 256, floor(f / 65536) % 256, floor(f / 16777216)
			on = on + 12
			if on == 4092 then
				op[#op + 1] = char(unpack(ob, 1, on))
				on = 0
			end
			local inside = byte(b, ci + s)
			if inside > 0 then oi[s] = wi end
			wu, wv, wi, f = wu + byte(b, cu + s), wv + byte(b, cv + s), wi + inside, f + byte(b, cf + s)
		end
		c = c + 1
		if cn == 4095 then
			cp[#cp + 1] = char(unpack(cb, 1, cn))
			cn = 0
		end
		if (s - s0 >= 128 or c - c0 >= 512) and c < 16384 then
			c0, s0 = c, s
			if not more() then
				t.c, t.s, t.q, t.wu, t.wv, t.wi, t.f, t.cn, t.on = c, s, q, wu, wv, wi, f, cn, on
				return false
			end
		end
	end
	if cn > 0 then cp[#cp + 1] = char(unpack(cb, 1, cn)) end
	if on > 0 then op[#op + 1] = char(unpack(ob, 1, on)) end
	t.cells, t.offs = concat(cp), concat(op)
	t.cb, t.ob, t.cp, t.op, t.cn, t.on = nil, nil, nil, nil, nil, nil
	-- the lists' places: along u the ordinals (o) then their bits (ub), along v the same (vo, vb), inside the
	-- cells the ordinals (io) and their bits along u and along v (iu, iv: two planes of wi each), the drops'
	-- ways, samples and ordinals (fw, fs, fo)
	t.ub, t.vo = t.o + wu, t.o + 2 * wu
	t.vb, t.io = t.vo + wv, t.vo + 2 * wv
	t.iu, t.iv, t.wi = t.io + wi, t.io + 3 * wi, wi
	t.fw = t.io + 5 * wi
	t.fs, t.fo = t.fw + f, t.fw + 2 * f
	t.ready = true
	return true
end

-- the tile holding global cell gx, gy of inst, EMPTY where the map holds nothing there, nil while it is being
-- loaded or unpacked (ask again: one load, inflate or slice a call); hold: the caller's own tiles, held while
-- it works
local function tileAt(inst, d, gx, gy, more, hold)
	local ty, tx = 31 - floor(gx / 128), 31 - floor(gy / 128)
	if ty < 0 or ty > 63 or tx < 0 or tx > 63 then return EMPTY end
	local key = ty * 64 + tx
	local id = inst * 4096 + key
	local t = hold[id]
	if not t then
		t = tiles[id]
		if not t then
			local src = T.WalkTile(d, inst, key)
			if src == true then return nil end
			t = src and { src = src } or { empty = true }
			tiles[id] = t
		end
		hold[id] = t
	end
	if t.empty then return t end
	tick = tick + 1
	t.tick = tick
	if not t.kept then keep(t) end
	if t.ready then return t end
	if not unpackSome(t, more) then return nil end
	return t
end
local function wipe(t) for k in pairs(t) do t[k] = nil end end

-- the index of cell c's first surface in t (from 1: its surfaces are that and the next byte(t.b, 5 + c) - 1)
local function first(t, c)
	local b1, b2, b3 = byte(t.cells, 5 * c + 1, 5 * c + 3)
	return b1 + b2 * 256 + b3 * 65536
end
-- where surface s's list begins in t: its steps along u (which 1), along v (2), its drops (3)
local function listAt(t, s, which)
	local o = 12 * s + 4 * which - 15
	local b1, b2, b3, b4 = byte(t.offs, o, o + 3)
	return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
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
local function over(inst, d, ix, iy, set, n, dx, dy, out, more, hold)
	if n == 0 then return 0 end
	local gx, gy = floor(ix / 4), floor(iy / 4)
	local t = tileAt(inst, d, gx, gy, more, hold)
	if not t then return nil end
	local i, j = ix % 4, iy % 4
	local way, fwd = dx ~= 0 and 1 or 2, dx + dy > 0
	local at = way == 1 and i or j   -- how far along the cell the sample is
	local b, m = t.b, 0
	local c = cellOf(gx, gy)
	local s0 = first(t, c)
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
			for o2 = 0, byte(b, 5 + c) - 1 do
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
		local cnts, ords, bits = t.cu, t.o, t.ub
		if way == 2 then cnts, ords, bits = t.cv, t.vo, t.vb end
		for x = 1, n do
			local s = s0 + set[x]
			local r0 = listAt(t, s, way)
			for r = r0 + 1, r0 + byte(b, cnts + s) do
				if floor(byte(b, bits + r) / P2[k]) % 2 == 1 then m = add(out, m, byte(b, ords + r)) end
			end
		end
		return m
	end
	local g2x, g2y = floor((ix + dx) / 4), floor((iy + dy) / 4)
	local t2 = tileAt(inst, d, g2x, g2y, more, hold)
	if not t2 then return nil end
	if t2.empty then return 0 end
	b = t2.b
	local c2 = cellOf(g2x, g2y)
	s0 = first(t2, c2)
	local cnts, ords, bits = t2.cu, t2.o, t2.ub
	if way == 2 then cnts, ords, bits = t2.cv, t2.vo, t2.vb end
	for o2 = 0, byte(b, 5 + c2) - 1 do
		local s = s0 + o2
		local r0 = listAt(t2, s, way)
		for r = r0 + 1, r0 + byte(b, cnts + s) do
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
-- sample from the start, so none grows as the ray goes but over a sample of more than eight), where it is, and
-- the tiles its user holds (hold).
-- Every field is there from the start and none is ever nil (false: none): a table with keys set to nil and back
-- lays itself out again at the next key it has no room for (Lua 5.1's rehash), and a look makes no table.
local function room() return { 0, 0, 0, 0, 0, 0, 0, 0 } end
local function ray(hold)
	return { set = room(), alt = room(), s1 = room(), s2 = room(), s3 = room(), w = room(), n = 0, wn = 0, hold = hold,
		inst = 0, d = false, px = 0, py = 0, dx = 0, dy = 0, qx = 0, qy = 0, ix = 0, iy = 0, ex = 0, ey = 0, sx = 0, sy = 0,
		timed = false, run = 0, swim = 0, hx = 0, hy = 0, prev = 0, tt = 0, ended = false, done = false,
		ax = false, ay = 0, bx = 0, by = 0 }
end

-- R sent from the point (px, py) of sample (ix, iy) along the line to (qx, qy), to end in sample (ex, ey), on the
-- surfaces the caller put in R.set (R.n of them); to end on one of R.w (R.wn of them; none: on any). timed:
-- its length measured too, in samples, apart over ground (R.run) and over water (R.swim).
local function send(R, inst, d, px, py, ix, iy, qx, qy, ex, ey, timed)
	R.inst, R.d, R.px, R.py, R.dx, R.dy, R.qx, R.qy = inst, d, px, py, qx - px, qy - py, qx, qy
	R.ix, R.iy, R.ex, R.ey = ix, iy, ex, ey
	-- (it goes toward its end's sample: the line's own way wherever that sample is on the line)
	R.sx = ex > ix and 1 or ex < ix and -1 or qx > px and 1 or -1
	R.sy = ey > iy and 1 or ey < iy and -1 or qy > py and 1 or -1
	R.timed, R.run, R.swim, R.hx, R.hy = timed or false, 0, 0, px, py
	R.prev, R.tt, R.ended, R.ax = 0, 0, false, false
end

-- what the ray's surfaces now are walked as: GROUND where one of them is ground (so where floors lie over each
-- other and the ray may be on several, a swim under ground is measured as a run), else WATER; nil while a tile
-- is being loaded
local function pace(R, more)
	local gx, gy = floor(R.ix / 4), floor(R.iy / 4)
	local t = tileAt(R.inst, R.d, gx, gy, more, R.hold)
	if not t then return nil end
	if t.empty then return WATER end
	local s0 = first(t, cellOf(gx, gy))
	for x = 1, R.n do
		if byte(t.b, t.kat + s0 + R.set[x]) == GROUND then return GROUND end
	end
	return WATER
end
-- the ray's stretch from where it came into its sample to (x, y), where it leaves it, added to what it ran or
-- swam. Each stretch is its two ends' distance, so a line along the samples' own rows measures whole and half
-- samples exactly, as the way's own steps do (T.Walk's straightening compares the two).
local function stretch(R, kind, x, y)
	local ux, uy = x - R.hx, y - R.hy
	local l = sqrt(ux * ux + uy * uy)
	if kind == GROUND then R.run = R.run + l else R.swim = R.swim + l end
	R.hx, R.hy = x, y
end

-- The ray walked on, while more() (asked every EVERY samples) and for at most limit samples: true at its end (its
-- surfaces there in R.set, R.n), false when stopped (R.ax, R.ay, R.bx, R.by: the two ends, corners of
-- the samples, of the samples' edge no step of its surfaces crosses; stopped at a corner: of each way round it,
-- the far end of the edge that stopped that way; no R.ax: it came to its end's sample on no surface wanted),
-- "on" after limit samples, nil to be gone on with (the same call again). Which side of a sample the line leaves
-- by is asked of the sample's corner that way: the sign of the corner's cross product with the line, the same
-- numbers whenever the same line meets the same corner, so a line through a corner (0 exactly when the line was
-- aimed at that corner) goes through it, by either sample beside it. An axis come to its end's sample steps no
-- more. R.tt: how far along the line (0 to 1) it leaves the sample it is in. A timed ray's R.run and R.swim:
-- the samples' lengths of it over ground and over water so far.
local EVERY = 16
local function march(R, more, limit)
	if R.ended then return R.done end
	local inst, d, hold = R.inst, R.d, R.hold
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
		local kind
		if R.timed then
			kind = pace(R, more)
			if not kind then return nil end
		end
		local set, n, out = R.set, R.n, R.alt
		local m
		if way == 1 then
			m = over(inst, d, ix, iy, set, n, sx, 0, out, more, hold)
			if not m then return nil end
			if m == 0 then
				R.ax, R.ay, R.bx, R.by, R.done, R.ended = cx, iy, cx, iy + 1, false, true
				return false
			end
			R.ix = ix + sx
		elseif way == 2 then
			m = over(inst, d, ix, iy, set, n, 0, sy, out, more, hold)
			if not m then return nil end
			if m == 0 then
				R.ax, R.ay, R.bx, R.by, R.done, R.ended = ix, cy, ix + 1, cy, false, true
				return false
			end
			R.iy = iy + sy
		else
			local a = over(inst, d, ix, iy, set, n, sx, 0, R.s1, more, hold)
			m = a and over(inst, d, ix + sx, iy, R.s1, a, 0, sy, out, more, hold)
			if not m then return nil end
			local b = over(inst, d, ix, iy, set, n, 0, sy, R.s2, more, hold)
			local b2 = b and over(inst, d, ix, iy + sy, R.s2, b, sx, 0, R.s3, more, hold)
			if not b2 then return nil end
			for x = 1, b2 do m = add(out, m, R.s3[x]) end
			if m == 0 then
				-- round it by u first: stopped at the sample's own edge (from the corner back along v) or the
				-- next sample's (on along u); by v first: its own (back along u) or the next's (on along v)
				R.ax, R.ay, R.bx, R.by = cx, cy - sy, cx - sx, cy
				if a > 0 then R.ax, R.ay = cx + sx, cy end
				if b > 0 then R.bx, R.by = cx, cy + sy end
				R.done, R.ended = false, true
				return false
			end
			R.ix, R.iy = ix + sx, iy + sy
		end
		if kind then
			-- where the line leaves the sample: on the edge it crosses, or the corner
			if way == 1 then
				stretch(R, kind, cx, py + (cx - px) * dy / dx)
			elseif way == 2 then
				stretch(R, kind, px + (cy - py) * dx / dy, cy)
			else
				stretch(R, kind, cx, cy)
			end
		end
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
		R.done, R.ended = false, true
		return false
	end
	if R.timed then
		local kind = pace(R, more)
		if not kind then return nil end
		stretch(R, kind, R.qx, R.qy)
	end
	R.tt, R.done, R.ended = 1, true, true
	return true
end

-- Whether a walk from the components of from reaches any of want (walking, and the map's drops from each): r.any
-- once done. The components reached are gone through one at a time, the drops that leave each (the map's
-- drops are sorted by the component left) 64 at most between two askings of more(); it stops at the first
-- wanted (the search then finds which surface: all that it needs to know is that one can be come to), and
-- goes through every component a drop leads to only when none is, which is what says there is no way.
local function reaching(from, want)
	local r = { got = {}, queue = {}, head = 1, any = false, at = false }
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
			-- the first of its drops
			local hi
			lo, hi = 1, cnt + 1
			while lo < hi do
				local mid = floor((lo + hi) / 2)
				if T.U32(drops, 0, cnt, mid) < c then lo = mid + 1 else hi = mid end
			end
		end
		local stop = lo + 64
		while lo < stop and lo <= cnt and T.U32(drops, 0, cnt, lo) == c do
			local to = T.U32(drops, 4 * cnt, cnt, lo)
			if not got[to] then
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

-- the ordinals of cell c a place at its sample k may be on, into out: how many. The surfaces that hold the
-- sample; of them the one nearest the place's height (a surface's height is its nodes' mean: quarter yards,
-- each kept as its difference from the surface before it, summed here from the cell's first), every one
-- without a height
local function standing(t, c, k, z, out)
	if t.empty then return 0 end
	local f1, f2, f3, q1, q2 = byte(t.cells, 5 * c + 1, 5 * c + 5)
	local s0, q = f1 + f2 * 256 + f3 * 65536, q1 + q2 * 256
	local b, n = t.b, t.n
	local m, best, least = 0, nil, nil
	for o = 0, byte(b, 5 + c) - 1 do
		local s = s0 + o
		q = (q + byte(b, 16388 + s) + byte(b, 16388 + n + s) * 256) % 65536
		if holds(t, s, k) then
			if not z then
				m = m + 1
				out[m] = o
			else
				local off = abs((q >= 32768 and q - 65536 or q) / 4 - z)
				if not best or off < least then best, least = o, off end
			end
		end
	end
	if best then out[1], m = best, 1 end
	return m
end

-- the map's component of surface s of t
local function comp(t, s) return T.U32(t.b, t.mat, t.m, byte(t.b, t.cat + s) + byte(t.b, t.cat + t.n + s) * 256 + 1) end

-- The nodes open: a binary heap by f, the greater g first among equals, each entry four numbers (the node's id,
-- f, g, and its counts: the half cells run and swum to it, as one number). H.n entries, kept 1,024 to a table
-- (H[row], rows from 0; entry i's four at ((i - 1) % 1024) * 4 + 1 of row floor((i - 1) / 1024)): arrays of
-- them all are copied whole each time they double, 3.75 ms for the one push that takes four arrays past 131,072
-- (measured under Lua 5.1, 2026-12-06), where a row's growing is the work of its own 4,096 numbers.
local function push(H, id, f, gg, c)
	local i = H.n + 1
	H.n = i
	-- the entries over it that come after it, each moved down into the place under it
	while i > 1 do
		local p = floor(i / 2)
		local row = H[floor((p - 1) / 1024)]
		local at = (p - 1) % 1024 * 4
		local pf, pg = row[at + 2], row[at + 3]
		if pf < f or (pf == f and pg >= gg) then break end
		local to = H[floor((i - 1) / 1024)]
		if not to then
			to = {}
			H[floor((i - 1) / 1024)] = to
		end
		local ta = (i - 1) % 1024 * 4
		to[ta + 1], to[ta + 2], to[ta + 3], to[ta + 4] = row[at + 1], pf, pg, row[at + 4]
		i = p
	end
	local to = H[floor((i - 1) / 1024)]
	if not to then
		to = {}
		H[floor((i - 1) / 1024)] = to
	end
	local ta = (i - 1) % 1024 * 4
	to[ta + 1], to[ta + 2], to[ta + 3], to[ta + 4] = id, f, gg, c
end
-- the first entry (H[0]'s first four) taken out: the last one put where it belongs from the top down
local function pop(H)
	local n = H.n
	local last = H[floor((n - 1) / 1024)]
	local la = (n - 1) % 1024 * 4
	local id, f, gg, c = last[la + 1], last[la + 2], last[la + 3], last[la + 4]
	n = n - 1
	H.n = n
	if n == 0 then return end
	local i = 1
	while true do
		local l = 2 * i
		if l > n then break end
		-- the child that comes first of the two
		local m, row = l, H[floor((l - 1) / 1024)]
		local at = (l - 1) % 1024 * 4
		local mf, mg = row[at + 2], row[at + 3]
		if l < n then
			local r2 = H[floor(l / 1024)]
			local a2 = l % 1024 * 4
			local rf, rg = r2[a2 + 2], r2[a2 + 3]
			if rf < mf or (rf == mf and rg > mg) then m, row, at, mf, mg = l + 1, r2, a2, rf, rg end
		end
		if f < mf or (f == mf and gg >= mg) then break end
		local to = H[floor((i - 1) / 1024)]
		local ta = (i - 1) % 1024 * 4
		to[ta + 1], to[ta + 2], to[ta + 3], to[ta + 4] = row[at + 1], mf, mg, row[at + 4]
		i = m
	end
	local to = H[floor((i - 1) / 1024)]
	local ta = (i - 1) % 1024 * 4
	to[ta + 1], to[ta + 2], to[ta + 3], to[ta + 4] = id, f, gg, c
end

-- The search over the cells' surfaces (T.Walk's header: the graph and what a step costs). What a way costs is
-- counted in half cells run and half cells swum, whole numbers (kept as one: run * HALVES + swum), and its
-- seconds are worked out from the two counts alone: ways of the same counts have the same seconds to the last
-- bit, whatever order their steps came in, so the search's ties are exact (seconds summed step by step differ
-- in their last bits between equal ways, and the search then opens every one of them: the whole rectangle
-- between two places on open ground). W.hr, W.hs: a half cell's seconds run and swum; W.mr, W.ms: which of the
-- two the estimate counts in (1 and 0: the faster).
local HALVES = 2 ^ 26
-- What the search knows of its nodes (W.g: the seconds of the fastest way found to each; W.parent: the node it
-- was come to from, less than 0 by a drop) is kept a row of 1,024 cells along y to a table (rows[floor(id /
-- ROW)][id % ROW]): one table of them all lays itself out again as it grows, all at once, 21 ms for the node
-- that doubles a table of half a million (measured under Lua 5.1, 2026-12-06: two such tables, 43 ms between
-- two askings of more()), where a row's is the work of its own few thousand.
local ROW = 2 ^ 18
local function nodeOf(rows, id)
	local row = rows[floor(id / ROW)]
	return row and row[id % ROW]
end
-- a way of run and swum half cells to surface ord of cell (x, y), from the node being expanded (fall: by a
-- drop): kept, and opened, when it is the fastest to it yet
local function relax(W, x, y, ord, run, swum, fall)
	local id = node(x, y, ord)
	local row, at = floor(id / ROW), id % ROW
	local g = W.g[row]
	if not g then
		g = {}
		W.g[row], W.parent[row] = g, {}
	end
	local ng = run * W.hr + swum * W.hs
	local old = g[at]
	if old and old <= ng then return end
	g[at], W.parent[row][at] = ng, fall and -W.id or W.id
	local m = 2 * (abs(x - W.egx) + abs(y - W.egy))
	push(W.heap, id, (run + m * W.mr) * W.hr + (swum + m * W.ms) * W.hs, ng, run * HALVES + swum)
end
-- the half cells run of a cell's half on surface ord of cell (x, y), in tile t: 1 on ground, 0 swum
local function runs(t, x, y, ord) return byte(t.b, t.kat + first(t, cellOf(x, y)) + ord) == GROUND and 1 or 0 end

-- W's next node expanded (W: the walk's state); nil while a tile is being loaded or unpacked (one tile's
-- slice a call), the goal's id when it is the node, else true. A node is expanded with the fastest way to it:
-- one opened with a slower way since found faster is let go (the estimate is consistent, so no node is found
-- faster after it is expanded, and none is kept apart as closed).
local function expand(W, more)
	local inst, d, H, hold = W.inst, W.d, W.heap, W.tiles
	local top = H[0]
	local id, gs, counts = top[1], top[3], top[4]
	if nodeOf(W.g, id) ~= gs then
		pop(H)
		return true
	end
	local gx, gy, ord = unnode(id)
	-- its tile, and those of the cells beside it where they are other tiles'
	local t = tileAt(inst, d, gx, gy, more, hold)
	if not t then return nil end
	local i, j = gx % 128, gy % 128
	local tu, tv, nu, nv = t, t, t, t   -- the tiles of the cells before along u and v, and after
	if i == 0 then tu = tileAt(inst, d, gx - 1, gy, more, hold) elseif i == 127 then nu = tileAt(inst, d, gx + 1, gy, more, hold) end
	if not (tu and nu) then return nil end
	if j == 0 then tv = tileAt(inst, d, gx, gy - 1, more, hold) elseif j == 127 then nv = tileAt(inst, d, gx, gy + 1, more, hold) end
	if not (tv and nv) then return nil end
	pop(H)
	W.job.expanded = W.job.expanded + 1
	if gx == W.egx and gy == W.egy and W.goals[ord] then return id end
	if t.empty then return true end
	W.id = id
	local run0 = floor(counts / HALVES)
	local swum0 = counts - run0 * HALVES
	local c = cellOf(gx, gy)
	local s0, b = first(t, c), t.b
	local s = s0 + ord
	local lu, lv = listAt(t, s, 1), listAt(t, s, 2)
	-- to a cell beside it: its own half cell, then the other's
	local own = byte(b, t.kat + s) == GROUND and 1 or 0
	local run, swum = run0 + own, swum0 + 1 - own
	if not nu.empty then
		for r = lu + 1, lu + byte(b, t.cu + s) do
			local o = byte(b, t.o + r)
			local on = runs(nu, gx + 1, gy, o)
			relax(W, gx + 1, gy, o, run + on, swum + 1 - on)
		end
	end
	if not nv.empty then
		for r = lv + 1, lv + byte(b, t.cv + s) do
			local o = byte(b, t.vo + r)
			local on = runs(nv, gx, gy + 1, o)
			relax(W, gx, gy + 1, o, run + on, swum + 1 - on)
		end
	end
	-- the surfaces of the cells before that step to this one
	for way = 1, 2 do
		local t2 = way == 1 and tu or tv
		if not t2.empty then
			local px, py = way == 1 and gx - 1 or gx, way == 1 and gy or gy - 1
			local c2 = cellOf(px, py)
			local b2, f2 = t2.b, first(t2, c2)
			local cnts, ords = way == 1 and t2.cu or t2.cv, way == 1 and t2.o or t2.vo
			for o2 = 0, byte(b2, 5 + c2) - 1 do
				local s2 = f2 + o2
				local r0 = listAt(t2, s2, way)
				for r = r0 + 1, r0 + byte(b2, cnts + s2) do
					if byte(b2, ords + r) == ord then
						local on = byte(b2, t2.kat + s2) == GROUND and 1 or 0
						relax(W, px, py, o2, run + on, swum + 1 - on)
						break
					end
				end
			end
		end
	end
	-- the cell's own steps between its surfaces: no cell further
	if t.wi > 0 then
		for o2 = 0, byte(b, 5 + c) - 1 do
			local r0 = t.oi[s0 + o2]
			if r0 then
				for r = r0 + 1, r0 + byte(b, t.ci + s0 + o2) do
					local o3 = byte(b, t.io + r)
					if o2 == ord then relax(W, gx, gy, o3, run0, swum0) elseif o3 == ord then relax(W, gx, gy, o2, run0, swum0) end
				end
			end
		end
	end
	-- its drops: the cells between its top's and its landing's, run
	local lf = listAt(t, s, 3)
	for r = lf + 1, lf + byte(b, t.cf + s) do
		local w, k = byte(b, t.fw + r), byte(b, t.fs + r)
		local way, far = WAYS[floor(w / 16) + 1], w % 16 + 1
		local lx, ly = floor((gx * 4 + floor(k / 4) + way[1] * far) / 4), floor((gy * 4 + k % 4 + way[2] * far) / 4)
		relax(W, lx, ly, byte(b, t.fo + r), run0 + 2 * (abs(lx - gx) + abs(ly - gy)), swum0, true)
	end
	return true
end

-- The way through the samples of the surfaces the search found (W.path, cell by cell, from the way's end back to
-- its start, as the search's own trace gives it: the surface after surface i is i - 1; W.fall[i]: surface i is
-- come to by a drop): layer i is surface i's samples, each with the least a body takes to it from the start's
-- sample (dist: samples by the seconds a yard, so a sample run is W.sr and one swum W.ss; a step between two
-- surfaces half a sample of each; a drop its samples run) and the sample it was come to from (from: in its own
-- layer, or -1 - the sample of the layer before); a layer is settled over its surface's own steps, then
-- carried on to the next by the steps (or drops) that join the two. W.ground[i]: whether surface i is ground.
-- One layer a call: nil while a tile is being loaded, true when the last is settled.
local function better(dist, from, k, dk, f)
	if not dist[k] or dk < dist[k] then
		dist[k], from[k] = dk, f
		return true
	end
end
local function settle(W, more)
	local inst, d, path, i = W.inst, W.d, W.path, W.layer
	local gx, gy, ord = unnode(path[i])
	local t = tileAt(inst, d, gx, gy, more, W.tiles)
	if not t then return nil end
	local c = cellOf(gx, gy)
	local s = first(t, c) + ord
	local dist, from = W.dist[i], W.from[i]
	local ground = byte(t.b, t.kat + s) == GROUND
	local cost = ground and W.sr or W.ss
	W.ground[i] = ground
	if not W.settled then
		local changed = true
		while changed do
			changed = false
			for k = 0, 15 do
				local dk = dist[k]
				if dk then
					if k < 12 and own(t, s, k, 1) and better(dist, from, k + 4, dk + cost, k) then changed = true end
					if k >= 4 and own(t, s, k - 4, 1) and better(dist, from, k - 4, dk + cost, k) then changed = true end
					if k % 4 < 3 and own(t, s, k, 2) and better(dist, from, k + 1, dk + cost, k) then changed = true end
					if k % 4 > 0 and own(t, s, k - 1, 2) and better(dist, from, k - 1, dk + cost, k) then changed = true end
				end
			end
		end
		W.settled = true
	end
	if i == 1 then return true end
	local nx, ny, nord = unnode(path[i - 1])
	local t2 = tileAt(inst, d, nx, ny, more, W.tiles)
	if not t2 then return nil end
	local a2 = first(t2, cellOf(nx, ny)) + nord
	-- over to the next surface: half a sample of each
	local over = (cost + (byte(t2.b, t2.kat + a2) == GROUND and W.sr or W.ss)) / 2
	local nd, nf = {}, {}
	local b = t.b
	if W.fall[i - 1] then
		local lf = listAt(t, s, 3)
		for r = lf + 1, lf + byte(b, t.cf + s) do
			local w, k = byte(b, t.fw + r), byte(b, t.fs + r)
			if dist[k] and byte(b, t.fo + r) == nord then
				local way, far = WAYS[floor(w / 16) + 1], w % 16 + 1
				local lx, ly = gx * 4 + floor(k / 4) + way[1] * far, gy * 4 + k % 4 + way[2] * far
				if floor(lx / 4) == nx and floor(ly / 4) == ny then better(nd, nf, (lx % 4) * 4 + ly % 4, dist[k] + far * W.sr, -1 - k) end
			end
		end
	elseif nx == gx and ny == gy then
		-- the cell's own steps between the two, kept by the one of the lower sample
		local wi = t.wi
		for turn = 1, 2 do
			local a, other = turn == 1 and s or first(t, c) + nord, turn == 1 and nord or ord
			local r0 = t.oi[a]
			for r = (r0 or 0) + 1, r0 and r0 + byte(b, t.ci + a) or 0 do
				if byte(b, t.io + r) == other then
					for k = 0, 15 do
						for way = 1, 2 do
							if bit16(b, (way == 1 and t.iu or t.iv) + r, wi, k) then
								local k2 = way == 1 and k + 4 or k + 1
								-- (this surface's node at k to the next's at k2, or the next's at k from this one's at k2)
								if turn == 1 then
									if dist[k] then better(nd, nf, k2, dist[k] + over, -1 - k) end
								elseif dist[k2] then
									better(nd, nf, k, dist[k2] + over, -1 - k2)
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
		-- (kept by the cell further back: this one's going on, the next's coming back)
		local tk, a, other = t, s, nord
		if not fwd then tk, a, other = t2, a2, ord end
		local b2 = tk.b
		local r0, cnt, ords, bits = listAt(tk, a, way), byte(b2, tk.cu + a), tk.o, tk.ub
		if way == 2 then cnt, ords, bits = byte(b2, tk.cv + a), tk.vo, tk.vb end
		for r = r0 + 1, r0 + cnt do
			if byte(b2, ords + r) == other then
				for e = 0, 3 do
					if floor(byte(b2, bits + r) / P2[e]) % 2 == 1 then
						-- the far edge's sample e of the cell further back, the near edge's of the one further on
						local far, near = way == 1 and 12 + e or e * 4 + 3, way == 1 and e or e * 4
						if fwd then
							if dist[far] then better(nd, nf, near, dist[far] + over, -1 - far) end
						elseif dist[near] then
							better(nd, nf, far, dist[near] + over, -1 - near)
						end
					end
				end
			end
		end
	end
	W.dist[i - 1], W.from[i - 1], W.layer, W.settled = nd, nf, i - 1, false
	return "on"
end

-- The straightening. W.pts: the way's points from its end back to its start (as they are traced), each { ix,
-- iy (its sample), u, v (where it is, in samples: the sample's middle, the places themselves at the two ends),
-- o (its surface), ground, drop (come to by a drop from the point before it in the way, the next here) };
-- W.cuts: the indices of those come to by a drop, ascending; W.ran, W.swam: the way's own length from each point
-- to its end, in samples, apart over ground and over water (a step from a point to the next crosses the edge
-- between their two samples, each part on its own point's surface, measured as a ray's stretches are; a drop
-- adds nothing: no stretch straightened spans one).
-- A pull goes along the points one way (dir: 1 from the way's end, -1 from its start), a stretch between drops
-- at a time: from each corner the next is the furthest point of the stretch whose straight line a body walks
-- and takes no longer than the way's own stretch to it, found by halving (lo, hi: how many points on).
local function look(W, p, a, j, more)
	local R = p.ray
	if not p.sent then
		local A, B = W.pts[a], W.pts[j]
		R.set[1], R.n, R.w[1], R.wn = A.o, 1, B.o, 1
		send(R, W.inst, W.d, A.u, A.v, A.ix, A.iy, B.u, B.v, B.ix, B.iy, true)
		p.sent = true
	end
	local s = march(R, more)
	if s == nil then return nil end
	p.sent = false
	return s
end
local function newPull(W, at, last, dir, cut) return { at = at, last = last, dir = dir, c = cut, seconds = 0, corners = { at }, water = {}, ray = ray(W.tiles) } end
-- the way's own stretch between points k and j, run and swum
local function between(W, k, j) return abs(W.ran[j] - W.ran[k]), abs(W.swam[j] - W.swam[k]) end
local function pullSome(W, p, more)
	local pts, dir = W.pts, p.dir
	while p.at ~= p.last do
		if not more() then return false end
		local k, cut = p.at, W.cuts[p.c]
		if cut and (dir > 0 and k or k - 1) == cut then
			-- a drop: its stretch, run
			local A, B = pts[k], pts[k + dir]
			local ux, uy = B.u - A.u, B.v - A.v
			p.seconds = p.seconds + sqrt(ux * ux + uy * uy) * SS * W.sr
			p.corners[#p.corners + 1] = k + dir
			p.at, p.c = k + dir, p.c + dir
		elseif not p.lo then
			-- the stretch's far end: the next drop's point, else the pull's last; the next point is the way's own
			local far = dir > 0 and (cut or p.last) or (cut and cut + 1 or p.last)
			p.lo, p.hi, p.tried = 1, (far - k) * dir, false
			p.run, p.swim = between(W, k, k + dir)
		elseif p.hi > p.lo then
			local n = p.tried and floor((p.lo + p.hi + 1) / 2) or p.hi
			local j = k + dir * n
			local s = look(W, p, k, j, more)
			if s == nil then return false end
			local R = p.ray
			local run, swum = between(W, k, j)
			if s and R.run * W.sr + R.swim * W.ss <= run * W.sr + swum * W.ss then
				p.lo, p.run, p.swim = n, R.run, R.swim
			else
				p.hi = n - 1
			end
			p.tried = true
		else
			p.seconds = p.seconds + (p.run * W.sr + p.swim * W.ss) * SS
			p.at = k + dir * p.lo
			if p.swim > 0 then p.water[math.min(k, p.at)] = p.swim * SS end
			p.corners[#p.corners + 1] = p.at
			p.lo, p.hi = nil, nil
		end
	end
	return true
end

-- A walk's work while more(): true when it is done. Each stage goes on from where it stopped, none longer
-- between two askings of more() than its own unit (T.Walk's header names them).
local function step(W, more)
	local job, inst = W.job, W.inst
	while true do
		local stage = W.stage
		if stage == "maps" then
			local m = T.WalkMaps(inst)
			if m == nil or W.start.c ~= W.goal.c then
				W.stage = "done"
				return true
			end
			if m == true then return false end
			W.d, W.stage = m, "ends"
		elseif stage == "ends" then
			local ts = tileAt(inst, W.d, W.sgx, W.sgy, more, W.tiles)
			if not ts then return false end
			local te = tileAt(inst, W.d, W.egx, W.egy, more, W.tiles)
			if not te then return false end
			-- the surfaces the two places may be on (the goal's: W.goals), and their components
			local starts, on, comps, goals, want = {}, {}, {}, {}, {}
			local cs, ce = cellOf(W.sgx, W.sgy), cellOf(W.egx, W.egy)
			W.nstarts = standing(ts, cs, W.sk, W.start.z, starts)
			for x = 1, W.nstarts do comps[comp(ts, first(ts, cs) + starts[x])] = true end
			for x = 1, standing(te, ce, W.ek, W.goal.z, on) do
				goals[on[x]], want[comp(te, first(te, ce) + on[x])] = true, true
			end
			W.starts, W.goals, W.want, W.reach, W.stage = starts, goals, want, reaching(comps, want), "reach"
		elseif stage == "reach" then
			if not reachSome(W.d, W.reach, W.want, more) then return false end
			local any = W.reach.any
			W.reach, W.want = nil, nil
			if not any then
				W.stage, W.tiles = "done", nil
				return true
			end
			local m = 2 * (abs(W.sgx - W.egx) + abs(W.sgy - W.egy))
			for x = 1, W.nstarts do
				local id = node(W.sgx, W.sgy, W.starts[x])
				local row = floor(id / ROW)
				if not W.g[row] then W.g[row], W.parent[row] = {}, {} end
				W.g[row][id % ROW] = 0
				push(W.heap, id, m * (W.mr * W.hr + W.ms * W.hs), 0, 0)
			end
			W.stage = "search"
		elseif stage == "search" then
			if not more() then return false end
			if W.heap.n == 0 then
				W.stage, W.tiles = "done", nil
				return true
			end
			local got = expand(W, more)
			if got == nil then return false end
			if got ~= true then
				job.searched = nodeOf(W.g, got)
				W.path, W.fall, W.heap, W.g, W.stage = { got }, {}, nil, nil, "trace"
			end
		elseif stage == "trace" then
			-- back from the goal's surface along what each was come to from (a drop's: less than 0)
			local path, fall, parent = W.path, W.fall, W.parent
			while true do
				local n = #path
				local from = nodeOf(parent, path[n])
				if not from then break end
				fall[n] = from < 0
				path[n + 1] = from < 0 and -from or from
				if n % 256 == 0 and not more() then return false end
			end
			local n = #path
			W.parent = nil
			W.dist, W.from, W.ground, W.layer, W.settled = { [n] = { [W.sk] = 0 } }, { [n] = {} }, {}, n, false
			W.stage = "samples"
		elseif stage == "samples" then
			if not more() then return false end
			local got = settle(W, more)
			if got == nil then return false end
			if got == true then
				W.pts, W.cuts, W.ran, W.swam, W.layer, W.k, W.stage = {}, {}, { 0 }, { 0 }, 1, W.ek, "points"
			end
		elseif stage == "points" then
			-- back from the goal's sample: the way's points, each a sample of a surface, and the way's own
			-- length from each to its end
			local pts, cuts, ran, swam, path = W.pts, W.cuts, W.ran, W.swam, W.path
			local i, k = W.layer, W.k
			while k do
				local n = #pts + 1
				local gx, gy, ord = unnode(path[i])
				local f = W.from[i][k]
				local p = { ix = gx * 4 + floor(k / 4), iy = gy * 4 + k % 4, o = ord, ground = W.ground[i] }
				p.u, p.v = p.ix + 0.5, p.iy + 0.5
				if n == 1 then p.u, p.v = W.X1, W.Y1 end
				if not f then p.u, p.v = W.X0, W.Y0 end
				pts[n] = p
				local q = pts[n - 1]
				if q then
					local r, w = ran[n - 1], swam[n - 1]
					if not q.drop then
						-- where the line from this point to the next leaves this one's sample: the edge between the two
						local ex, ey
						if q.ix ~= p.ix then
							ex = q.ix > p.ix and q.ix or p.ix
							ey = p.v + (ex - p.u) * (q.v - p.v) / (q.u - p.u)
						else
							ey = q.iy > p.iy and q.iy or p.iy
							ex = p.u + (ey - p.v) * (q.u - p.u) / (q.v - p.v)
						end
						local l1 = sqrt((ex - p.u) * (ex - p.u) + (ey - p.v) * (ey - p.v))
						local l2 = sqrt((q.u - ex) * (q.u - ex) + (q.v - ey) * (q.v - ey))
						if p.ground then r = r + l1 else w = w + l1 end
						if q.ground then r = r + l2 else w = w + l2 end
					end
					ran[n], swam[n] = r, w
				end
				if f and f < 0 then
					if W.fall[i] then
						p.drop = true
						cuts[#cuts + 1] = n
					end
					i, k = i + 1, -1 - f
				else
					k = f
				end
				if n % 64 == 0 and k and not more() then
					W.layer, W.k = i, k
					return false
				end
			end
			W.dist, W.from, W.ground, W.path, W.fall = nil, nil, nil, nil, nil
			local n = #pts
			W.pulls = { newPull(W, n, 1, -1, #cuts), newPull(W, 1, n, 1, 1) }
			W.stage = "pull"
		elseif stage == "pull" then
			if not pullSome(W, W.pulls[1], more) or not pullSome(W, W.pulls[2], more) then return false end
			-- the faster of the two; its corners in the way's order
			local f, b = W.pulls[1], W.pulls[2]
			W.pull = b.seconds < f.seconds and b or f
			W.at, W.out, W.pulls, W.stage = 0, {}, nil, "path"
		elseif stage == "path" then
			local pts, pull, out = W.pts, W.pull, W.out
			local corners = pull.corners
			local m = #corners
			if m == 1 then
				-- both places in one sample of one surface: straight
				local p = pts[1]
				local ux, uy = W.X1 - W.X0, W.Y1 - W.Y0
				job.seconds = sqrt(ux * ux + uy * uy) * SS * (p.ground and W.sr or W.ss)
				out[1], out[2] = { o = p.o }, { o = p.o }
				if not p.ground then out[2].swim = sqrt(ux * ux + uy * uy) * SS end
			else
				for x = W.at + 1, m do
					local i = corners[pull.dir < 0 and x or m + 1 - x]
					local p = pts[i]
					out[x] = { x = p.u * SS, y = p.v * SS, u = p.u, v = p.v, o = p.o, drop = W.was == i + 1 and p.drop or nil }
					out[x].swim = W.was and pull.water[i]
					W.was, W.at = i, x
					if x % 64 == 0 and x < m and not more() then return false end
				end
				job.seconds = pull.seconds
			end
			-- the ends where the places are, to the last digit
			local first, last = out[1], out[#out]
			first.x, first.y, first.u, first.v = W.start.x, W.start.y, W.X0, W.Y0
			last.x, last.y, last.u, last.v = W.goal.x, W.goal.y, W.X1, W.Y1
			job.path, W.stage = out, "done"
			W.tiles, W.pull, W.pts, W.cuts, W.ran, W.swam, W.out = nil, nil, nil, nil, nil, nil, nil
			return true
		else
			return true
		end
	end
end

function T.Walk(from, to, speeds)
	local job = { expanded = 0 }
	local X0, Y0, X1, Y1 = from.x / SS, from.y / SS, to.x / SS, to.y / SS
	local six, siy, eix, eiy = floor(X0), floor(Y0), floor(X1), floor(Y1)
	local hr, hs = CS / 2 / speeds.run, CS / 2 / speeds.swim
	local W = { job = job, inst = from.c, start = from, goal = to, stage = "maps", X0 = X0, Y0 = Y0, X1 = X1, Y1 = Y1,
		sgx = floor(six / 4), sgy = floor(siy / 4), egx = floor(eix / 4), egy = floor(eiy / 4),
		sk = (six % 4) * 4 + siy % 4, ek = (eix % 4) * 4 + eiy % 4,
		sr = 1 / speeds.run, ss = 1 / speeds.swim, hr = hr, hs = hs, mr = hr <= hs and 1 or 0, ms = hr <= hs and 0 or 1,
		heap = { n = 0 }, g = {}, parent = {}, tiles = {} }
	function job.Step(more) return step(W, more) end
	return job
end

T.CELL, T.SAMPLE = CS, SS
-- place a's map and the surfaces it may stand on, into out: d (nil: no maps; true: loading), how many (nil while
-- its tile loads), its point in samples and its sample
local function stands(a, out, more, hold)
	local d = T.WalkMaps(a.c)
	if d == nil or d == true then return d end
	local X, Y = a.x / SS, a.y / SS
	local ix, iy = floor(X), floor(Y)
	local gx, gy = floor(ix / 4), floor(iy / 4)
	local t = tileAt(a.c, d, gx, gy, more, hold)
	if not t then return d end
	return d, standing(t, cellOf(gx, gy), (ix % 4) * 4 + iy % 4, a.z, out), X, Y, ix, iy
end

-- the one sight and the one furthest point being looked for: asked again of the same places, gone on with;
-- each holds the tiles its lines read (hold) until the next begins
-- (as a ray's, their fields are there from the start and never nil)
local S = { hold = {}, sent = false, c = false, ax = false, ay = false, az = false, bx = false, by = false, bo = false }
S.ray = ray(S.hold)
function T.Sight(a, b, more)
	local az, bo = a.z or false, b.o or false
	if not (S.sent and S.c == a.c and S.ax == a.x and S.ay == a.y and S.az == az and S.bx == b.x and S.by == b.y and S.bo == bo) then
		S.c, S.ax, S.ay, S.az, S.bx, S.by, S.bo, S.sent = a.c, a.x, a.y, az, b.x, b.y, bo, false
		wipe(S.hold)
	end
	local R = S.ray
	if not S.sent then
		local d, n, X, Y, ix, iy = stands(a, R.set, more, S.hold)
		if d == nil then return false end
		if d == true or not n then return nil end
		if n == 0 then return false, "nowhere" end
		local u, v = b.u or b.x / SS, b.v or b.y / SS
		R.n, R.w[1], R.wn = n, b.o, b.o and 1 or 0
		send(R, a.c, d, X, Y, ix, iy, u, v, floor(u), floor(v), true)
		S.sent = true
	end
	local s = march(R, more)
	if s == nil then return nil end
	S.sent = false
	return s, s and R.swim * SS or nil
end

local F = { hold = {}, set = {}, lx = {}, ly = {}, lt = {}, la = {}, ln = {}, ls = {}, water = {},
	phase = false, p = false, q = false, c = false, ax = false, ay = false, az = false, d = false, n = 0, X = 0, Y = 0,
	ix = 0, iy = 0, pu = 0, pv = 0, eu = 0, ev = 0, k = 0, last = 0, t = 0, vx = false, vy = false }
-- the leg's sample k written down: where it is and the surfaces the leg walks there
local function note(k, L)
	F.lx[k], F.ly[k] = L.ix, L.iy
	local at = k > 0 and F.la[k - 1] + F.ln[k - 1] or 0
	F.la[k], F.ln[k] = at, L.n
	for x = 1, L.n do F.ls[at + x] = L.set[x] end
end
F.ray, F.leg = ray(F.hold), ray(F.hold)
function T.Furthest(a, p, q, more)
	local az = a.z or false
	if not (F.phase and F.p == p and F.q == q and F.c == a.c and F.ax == a.x and F.ay == a.y and F.az == az) then
		F.p, F.q, F.c, F.ax, F.ay, F.az, F.phase = p, q, a.c, a.x, a.y, az, "stand"
		wipe(F.hold)
	end
	local L, R = F.leg, F.ray
	while true do
		local phase = F.phase
		if phase == "stand" then
			local d, n, X, Y, ix, iy = stands(a, F.set, more, F.hold)
			if d == nil then
				F.phase = false
				return false
			end
			if d == true or not n then return nil end
			if n == 0 then
				F.phase = false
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
				local t = tileAt(a.c, F.d, floor(ix / 4), floor(iy / 4), more, F.hold)
				if not t then return nil end
				L.n = standing(t, cellOf(floor(ix / 4), floor(iy / 4)), (ix % 4) * 4 + iy % 4, nil, L.set)
			end
			L.w[1], L.wn = q.o, q.o and 1 or 0
			send(L, a.c, F.d, pu, pv, ix, iy, qu, qv, floor(qu), floor(qv), true)
			F.pu, F.pv, F.eu, F.ev, F.k, F.phase = pu, pv, qu - pu, qv - pv, 0, "leg"
		elseif phase == "leg" then
			-- walked a sample at a time: each sample's surfaces written down, and how far along the leg it is left
			-- (lt). A leg these maps do not walk to its end (nor the search found so) is the part they do
			local k = F.k
			if k % EVERY == 0 and not more() then return nil end
			F.water[k] = L.swim
			note(k, L)
			local s = march(L, more, 1)
			if s == nil then return nil end
			if s == "on" then
				F.lt[k], F.k = L.prev, k + 1
			else
				if s then note(k, L) end
				F.lt[k], F.last = L.tt, k
				F.t, F.vx, F.vy, F.phase = L.tt, false, false, "aim"
			end
		elseif phase == "aim" then
			if not more() then return nil end
			-- the line from a to the leg's point at t, in the leg's sample k, on the leg's surfaces there; turned
			-- about the corner (vx, vy), the line is the one from a through that corner, by construction
			local k, t = F.k, F.t
			for x = 1, F.n do R.set[x] = F.set[x] end
			R.n, R.wn = F.n, F.ln[k]
			for x = 1, R.wn do R.w[x] = F.ls[F.la[k] + x] end
			local hx, hy = F.pu + F.eu * t, F.pv + F.ev * t
			send(R, a.c, F.d, F.X, F.Y, F.ix, F.iy, hx, hy, F.lx[k], F.ly[k], true)
			if F.vx then R.dx, R.dy = F.vx - F.X, F.vy - F.Y end
			F.phase = "look"
		else
			local s = march(R, more)
			if s == nil then return nil end
			if s then
				F.phase = false
				local k, t = F.k, F.t
				local untilHere = F.water[k]
				local start = k > 0 and F.lt[k - 1] or 0
				local after = k == F.last and L.swim or F.water[k + 1]
				if after and after > untilHere then
					untilHere = untilHere + (t - start) * sqrt(F.eu * F.eu + F.ev * F.ev)
				end
				local water = (R.swim + math.max(0, L.swim - untilHere)) * SS
				return t, F.vx and F.vx * SS or nil, F.vy and F.vy * SS or nil, water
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
				local lo, hi = 0, k
				while lo < hi do
					local mid = floor((lo + hi) / 2)
					if F.lt[mid] < best then lo = mid + 1 else hi = mid end
				end
				k = lo
				F.t, F.vx, F.vy, F.k = best, vx, vy, k
			elseif t == 0 then
				F.phase = false
				return false
			elseif behind or k == 0 then
				-- the edge hides the leg back to its start, or the leg's first sample is all that is left: p itself
				F.t, F.vx, F.vy, F.k = 0, false, false, 0
			else
				-- no end of an edge to turn about short of here (the line came to the leg's sample on none of the
				-- leg's surfaces, or was stopped past the leg): back to where the leg comes into this sample
				F.t, F.vx, F.vy, F.k = F.lt[k - 1], false, false, k - 1
			end
			F.phase = "aim"
		end
	end
end
