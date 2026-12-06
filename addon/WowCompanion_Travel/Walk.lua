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
--   T.Walk(from, to, speeds) -> a job: job.Step(more) works while more() and is true when done; then
--                          job.seconds (nil: no way) and job.path ({ { x, y }, ... }: from, each corner, to,
--                          world yards). from and to are places ({ c, x, y, z }: c the instance map, x north and
--                          y west, z the height when known); speeds { run, swim }, yards a second (GetUnitSpeed's).
--     The way is over the maps' cells (4.17 yd): a search for the fewest cells over the surfaces and their
--     steps and drops (A*, the cells along u and v as its cost and their count to the goal's cell as its
--     estimate, which never overstates), then straightened: from each corner the next is a node of the way
--     in sight of it (sight: a straight line crossing each cell boundary by a step of the maps, at a corner
--     through either cell beside it; never across a drop), the furthest when sight along the way runs
--     unbroken, found by halving; done from both ends, the shorter kept. Its seconds are the straight stretches'
--     at run speed over ground and swim speed over water, and each drop's stretch (between the path's two
--     points, as the legs') at run speed: the path's own length on the flat, so never under the straight
--     line's (the planner's bound); heights are not counted (a slope's stretch is its flat length, a fall
--     takes no time), and the path is the fewest cells straightened, not the fewest seconds (it does not
--     weigh water against ground). A place stands on the surface of its cell nearest its height,
--     on any of them without one (so a way from a cell of several floors may begin on one the player is not
--     on); a place on no surface, or one no walk and drop from the start reaches (the maps' components), has
--     no way. Tiles are loaded and unpacked as the search reaches them, in slices, the 16 used last kept.
--     job.cells and job.expanded: the search's cells and the surfaces it settled (what the tests measure);
--     each point of the path names its surface (o, its ordinal in its cell), and a corner reached by a drop
--     is marked drop (the way's end too).
--   T.Sight(a, b, more)    whether a body walks straight from place a (standing as T.Walk's from does) to
--                          point b on a's map ({ x, y, o }: on surface o of its cell, any of them without
--                          one) over the maps: true or false (and "nowhere" when a's cell holds no surface);
--                          nil while a tile is being loaded (ask again)
--   T.Furthest(a, p, q, more)  the furthest point of the path's leg from p to q (points of a path, on a's
--                          map) a body walks straight to from place a: t (0 at p, 1 at q), and where the line
--                          of sight is held back from going further, the corner of the maps' cells it turns
--                          about (x, y: world yards; none at 0 and at 1); false when no point of the leg is
--                          in sight ("nowhere" as T.Sight's);
--                          nil while a tile is being loaded. A point of the leg is in sight when the line to
--                          it reaches a surface the leg itself walks there. Found from q backwards: a line
--                          that cannot pass is turned back to the nearer end of the cell edge that stopped
--                          it, which hides everything between, until one passes; so the point is the
--                          furthest in sight wherever what stops a line stops every line across that edge
--                          (cells of one surface each); where surfaces lie over each other it is a point in
--                          sight, and one further along may be too. Where the leg itself passes through
--                          that corner, the point is the corner, in sight when the line reaches it in a
--                          cell the leg is in there or one a step of the maps from it.
--   T.CELL                 the maps' cell, yards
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
-- Cells are global here: gx = floor(x / CS), gy = floor(y / CS) (x north, y west in yards; CS the cell,
-- 4.17 yd), so a tile is ty = 31 - floor(gx / 128), tx = 31 - floor(gy / 128) and its cell (gx % 128) * 128
-- + gy % 128 (pack.py's I * 128 + J). A surface is a cell and its ordinal among the cell's surfaces.
local floor, sqrt, abs, huge = math.floor, math.sqrt, math.abs, math.huge
local CS = (1600 / 3) / 128
local GROUND = 1

-- the tiles unpacked for walking, the KEEP used last, each in slices: its surfaces' first index in each cell
-- (first[c], 1-based; first[16384] = n + 1), height and their steps' offsets
local KEEP = 16
local unpacked, held, tick = {}, 0, 0
local EMPTY = { empty = true }

local function begin(src)
	local u = T.UnpackTile(src)
	if not u then return { empty = true } end
	local b, n = u.b, u.n
	local m = byte(b, 16388 + 5 * n + 1) + byte(b, 16388 + 5 * n + 2) * 256
	local at0 = 16388 + 5 * n + 2 + 4 * m
	return { b = b, n = n, comps = u.comps, first = {}, z = {}, ou = {}, ov = {}, of = {},
		kat = 16388 + 2 * n, cat = 16388 + 3 * n, cu = at0, cv = at0 + n, cf = at0 + 2 * n, o = at0 + 3 * n,
		phase = 1, at = 0, run = 1, q = 0, wu = 0, wv = 0, f = 0 }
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
	local z, ou, ov, of = t.z, t.ou, t.ov, t.of
	local q, wu, wv, f = t.q, t.wu, t.wv, t.f
	local cu, cv, cf = t.cu, t.cv, t.cf
	for s = t.at, n do
		q = (q + byte(b, 16388 + s) + byte(b, 16388 + n + s) * 256) % 65536
		z[s] = (q >= 32768 and q - 65536 or q) / 4
		ou[s], ov[s], of[s] = wu, wv, f
		wu, wv, f = wu + byte(b, cu + s), wv + byte(b, cv + s), f + byte(b, cf + s)
		if s % 1024 == 0 and s < n and not more() then
			t.at, t.q, t.wu, t.wv, t.f = s + 1, q, wu, wv, f
			return false
		end
	end
	-- the ordinals' places: u's, then v's, then the drops' ways and their ordinals
	t.ov0, t.fw, t.fo = t.o + wu, t.o + wu + wv, t.o + wu + wv + f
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
local function count(t, c) return t.empty and 0 or t.first[c + 1] - t.first[c] end

-- the ordinals a surface (ord in t's cell c) steps to along +u (way 1) or +v (way 2)
local function forward(t, c, ord, way, out)
	local s = t.first[c] + ord
	local b = t.b
	if way == 1 then
		for i = 1, byte(b, t.cu + s) do out[#out + 1] = byte(b, t.o + t.ou[s] + i) end
	else
		for i = 1, byte(b, t.cv + s) do out[#out + 1] = byte(b, t.ov0 + t.ov[s] + i) end
	end
end
-- the ordinals of cell c' (in t') that step along +u (way 1) or +v (way 2) to ordinal ord of the cell after
local function backward(t2, c2, ord, way, out)
	if t2.empty then return end
	local b, s0 = t2.b, t2.first[c2]
	for o2 = 0, t2.first[c2 + 1] - s0 - 1 do
		local s = s0 + o2
		local cnt, base
		if way == 1 then cnt, base = byte(b, t2.cu + s), t2.o + t2.ou[s] else cnt, base = byte(b, t2.cv + s), t2.ov0 + t2.ov[s] end
		for i = 1, cnt do
			if byte(b, base + i) == ord then
				out[#out + 1] = o2
				break
			end
		end
	end
end

local WAYS = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } } -- a drop's way: u+, v+, u-, v-

-- the surfaces of the cell next along (dx, dy) (one of them 0) that the set (ordinals of cell gx, gy) steps
-- to; nil while a tile is being loaded
local function stepSet(inst, d, gx, gy, set, dx, dy, more)
	local out, seen = {}, {}
	local tmp = {}
	if dx == 1 or dy == 1 then
		local t = tileAt(inst, d, gx, gy, more)
		if not t then return nil end
		if t.empty then return out end
		for _, o in ipairs(set) do forward(t, cellOf(gx, gy), o, dx == 1 and 1 or 2, tmp) end
	else
		local t2 = tileAt(inst, d, gx + dx, gy + dy, more)
		if not t2 then return nil end
		local c2 = cellOf(gx + dx, gy + dy)
		for _, o in ipairs(set) do backward(t2, c2, o, dx == -1 and 1 or 2, tmp) end
	end
	for _, o in ipairs(tmp) do
		if not seen[o] then
			seen[o] = true
			out[#out + 1] = o
		end
	end
	return out
end

-- whether a body walks straight from point (X0, Y0) (cells: x / CS, y / CS), on any surface of set of its
-- cell, to point (X1, Y1) on one of the surfaces ends of its cell (any of them: ends nil), crossing each cell
-- boundary by a step of the maps (at a corner, through either cell beside it): the seconds it takes (each
-- cell's stretch at run speed where the surfaces it may be on hold ground, else swim speed) and the surfaces
-- it ends on; nil while a tile loads; false when it does not, and then the two ends (cells' corners) of the
-- cell edge that stopped it (stopped at a corner: of each way round it, the far end of the edge that stopped
-- that way), none when it reached the cell on no surface of ends. beside: (X1, Y1) is a cells' corner, which
-- is in no one cell: the line ends in the cell it reaches the corner by, named after the surfaces (gx, gy)
local function sight(inst, d, X0, Y0, set, X1, Y1, ends, speeds, more, beside)
	local gx, gy = floor(X0), floor(Y0)
	local ex, ey = floor(X1), floor(Y1)
	local dx, dy = X1 - X0, Y1 - Y0
	local len = sqrt(dx * dx + dy * dy) * CS
	local sx, sy = dx > 0 and 1 or -1, dy > 0 and 1 or -1
	local tx = dx ~= 0 and ((dx > 0 and gx + 1 - X0 or X0 - gx) / abs(dx)) or huge
	local ty = dy ~= 0 and ((dy > 0 and gy + 1 - Y0 or Y0 - gy) / abs(dy)) or huge
	local ddx, ddy = dx ~= 0 and 1 / abs(dx) or huge, dy ~= 0 and 1 / abs(dy) or huge
	local seconds, prev = 0, 0
	local function pace(cset, cx, cy)
		local t = tileAt(inst, d, cx, cy, more)
		if not t then return nil end
		if t.empty then return speeds.swim end
		local s0 = t.first[cellOf(cx, cy)]
		for _, o in ipairs(cset) do
			if byte(t.b, t.kat + s0 + o) == GROUND then return speeds.run end
		end
		return speeds.swim
	end
	for _ = 1, abs(ex - gx) + abs(ey - gy) + 1 do
		if beside then
			if math.min(tx, ty) >= 1 - 1e-9 then break end
		else
			if gx == ex and gy == ey then break end
			-- an axis at its end steps no more (a point on a cell's edge is in the cell its floor names)
			if gx == ex then tx = huge elseif gy == ey then ty = huge end
		end
		local t = math.min(tx, ty, 1)
		local v = pace(set, gx, gy)
		if not v then return nil end
		seconds = seconds + (t - prev) * len / v
		prev = t
		local nset
		-- the corner of the cell the line leaves by
		local cx, cy = sx > 0 and gx + 1 or gx, sy > 0 and gy + 1 or gy
		if abs(tx - ty) < 1e-9 then
			local a = stepSet(inst, d, gx, gy, set, sx, 0, more)
			local a2 = a and stepSet(inst, d, gx + sx, gy, a, 0, sy, more)
			if not a2 then return nil end
			local b = stepSet(inst, d, gx, gy, set, 0, sy, more)
			local b2 = b and stepSet(inst, d, gx, gy + sy, b, sx, 0, more)
			if not b2 then return nil end
			if #a2 == 0 and #b2 == 0 then
				-- round it by u first: stopped at the cell's own edge (from the corner back along v) or the
				-- next cell's (on along u); by v first: the cell's own (back along u) or the next's (on along v)
				local ax, ay, bx, by = cx, cy - sy, cx - sx, cy
				if #a > 0 then ax, ay = cx + sx, cy end
				if #b > 0 then bx, by = cx, cy + sy end
				return false, ax, ay, bx, by
			end
			local seen = {}
			nset = {}
			for _, o in ipairs(a2) do seen[o] = true nset[#nset + 1] = o end
			for _, o in ipairs(b2) do if not seen[o] then nset[#nset + 1] = o end end
			gx, gy, tx, ty = gx + sx, gy + sy, tx + ddx, ty + ddy
		elseif tx < ty then
			nset = stepSet(inst, d, gx, gy, set, sx, 0, more)
			if nset and #nset == 0 then return false, cx, gy, cx, gy + 1 end
			gx, tx = gx + sx, tx + ddx
		else
			nset = stepSet(inst, d, gx, gy, set, 0, sy, more)
			if nset and #nset == 0 then return false, gx, cy, gx + 1, cy end
			gy, ty = gy + sy, ty + ddy
		end
		if not nset then return nil end
		set = nset
	end
	if not beside and (gx ~= ex or gy ~= ey) then return false end
	if ends then
		local on = {}
		for _, o in ipairs(set) do
			for _, e in ipairs(ends) do if o == e then on[#on + 1] = o end end
		end
		set = on
	end
	if #set == 0 then return false end
	local v = pace(set, gx, gy)
	if not v then return nil end
	return seconds + (1 - prev) * len / v, set, gx, gy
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

-- the ordinals of the cell a place stands in it may be on: the surface nearest its height, every one
-- without a height
local function standing(t, c, z)
	local out = {}
	if t.empty then return out end
	local s0, n = t.first[c], count(t, c)
	if z then
		local best
		for o = 0, n - 1 do
			if not best or abs(t.z[s0 + o] - z) < abs(t.z[s0 + best] - z) then best = o end
		end
		if best then out[1] = best end
	else
		for o = 0, n - 1 do out[#out + 1] = o end
	end
	return out
end

local function comp(t, s) return t.comps[byte(t.b, t.cat + s) + byte(t.b, t.cat + t.n + s) * 256 + 1] end

function T.Walk(from, to, speeds)
	local job = { expanded = 0 }
	local inst = from.c
	local X0, Y0, X1, Y1 = from.x / CS, from.y / CS, to.x / CS, to.y / CS
	local sgx, sgy, egx, egy = floor(X0), floor(Y0), floor(X1), floor(Y1)
	local d, starts, ends, goals, reach
	local heap, hf, hg, g, parent, fell, closed = {}, {}, {}, {}, {}, {}, {}
	local stage = "maps"
	local path, pull, pulls

	local function push(id, f, gg)
		local i = #heap + 1
		heap[i], hf[i], hg[i] = id, f, gg
		while i > 1 do
			local p = floor(i / 2)
			if hf[p] < hf[i] or (hf[p] == hf[i] and hg[p] >= hg[i]) then break end
			heap[p], heap[i], hf[p], hf[i], hg[p], hg[i] = heap[i], heap[p], hf[i], hf[p], hg[i], hg[p]
			i = p
		end
	end
	local function pop()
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
	local function h(gx, gy) return abs(gx - egx) + abs(gy - egy) end
	local function relax(id, nb, cost, isFall)
		if closed[nb] then return end
		local ng = g[id] + cost
		if not g[nb] or ng < g[nb] then
			g[nb], parent[nb], fell[nb] = ng, id, isFall
			local gx, gy = unnode(nb)
			push(nb, ng + h(gx, gy), ng)
		end
	end

	-- the search's next node expanded; nil while a tile is being loaded
	local function expand(more)
		local id = heap[1]
		local gx, gy, ord = unnode(id)
		local t = tileAt(inst, d, gx, gy, more)
		local tu = t and tileAt(inst, d, gx - 1, gy, more)
		local tv = tu and tileAt(inst, d, gx, gy - 1, more)
		if not tv then return nil end
		pop()
		if closed[id] then return true end
		closed[id] = true
		job.expanded = job.expanded + 1
		if gx == egx and gy == egy and goals[ord] then return id end
		if t.empty then return true end
		local c = cellOf(gx, gy)
		local list = {}
		forward(t, c, ord, 1, list)
		for _, o in ipairs(list) do relax(id, node(gx + 1, gy, o), 1) end
		list = {}
		forward(t, c, ord, 2, list)
		for _, o in ipairs(list) do relax(id, node(gx, gy + 1, o), 1) end
		list = {}
		backward(tu, cellOf(gx - 1, gy), ord, 1, list)
		for _, o in ipairs(list) do relax(id, node(gx - 1, gy, o), 1) end
		list = {}
		backward(tv, cellOf(gx, gy - 1), ord, 2, list)
		for _, o in ipairs(list) do relax(id, node(gx, gy - 1, o), 1) end
		local s, b = t.first[c] + ord, t.b
		for i = 1, byte(b, t.cf + s) do
			local w = byte(b, t.fw + t.of[s] + i)
			local way, k = WAYS[floor(w / 16) + 1], w % 16
			relax(id, node(gx + way[1] * k, gy + way[2] * k, byte(b, t.fo + t.of[s] + i)), k, true)
		end
		return true
	end

	-- the corners, a stretch between drops at a time: from each corner the next is the furthest node in sight
	-- (a binary search over the stretch's nodes); done from each end of the way, the shorter kept. A pull is
	-- along seq (the path's indices in either order), drop[k] whether seq[k] to seq[k + 1] is a drop.
	local function point(i)
		if i == 1 then return X0, Y0 end
		if i == #path then return X1, Y1 end
		local gx, gy = unnode(path[i])
		return gx + 0.5, gy + 0.5
	end
	local function look(a, j, more)
		local ax, ay = point(a)
		local bx, by = point(j)
		local _, _, oa = unnode(path[a])
		local _, _, ob = unnode(path[j])
		return (sight(inst, d, ax, ay, { oa }, bx, by, { ob }, speeds, more))
	end
	local function newPull(seq, drop) return { seq = seq, drop = drop, k = 1, seconds = 0, corners = { seq[1] } } end
	local function pullSome(p, more)
		local seq, drop = p.seq, p.drop
		while p.k < #seq do
			if not more() then return false end
			local k = p.k
			if drop[k] then
				local ax, ay = point(seq[k])
				local bx, by = point(seq[k + 1])
				p.seconds = p.seconds + sqrt((bx - ax) ^ 2 + (by - ay) ^ 2) * CS / speeds.run
				p.corners[#p.corners + 1] = seq[k + 1]
				p.k = k + 1
			elseif not p.lo then
				local last = k + 1
				while last < #seq and not drop[last] do last = last + 1 end
				local s = look(seq[k], seq[k + 1], more)
				if s == nil then return false end
				p.lo, p.loS, p.hi = k + 1, s, last
			elseif p.hi > p.lo then
				local j = p.tried and floor((p.lo + p.hi + 1) / 2) or p.hi
				local s = look(seq[k], seq[j], more)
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
				d, stage = m, "ends"
			elseif stage == "ends" then
				local ts = tileAt(inst, d, sgx, sgy, more)
				local te = ts and tileAt(inst, d, egx, egy, more)
				if not te then return false end
				starts, ends = standing(ts, cellOf(sgx, sgy), from.z), {}
				local comps = {}
				for _, o in ipairs(starts) do comps[comp(ts, ts.first[cellOf(sgx, sgy)] + o)] = true end
				for _, o in ipairs(standing(te, cellOf(egx, egy), to.z)) do ends[o] = comp(te, te.first[cellOf(egx, egy)] + o) end
				reach, stage = reaching(comps), "reach"
			elseif stage == "reach" then
				local want = {}
				for _, c in pairs(ends) do want[c] = true end
				if not reachSome(d, reach, want, more) then return false end
				goals = {}
				local any = false
				for o, c in pairs(ends) do
					if reach.got[c] then goals[o], any = true, true end
				end
				reach = nil
				if not any then
					stage = "done"
					return true
				end
				for _, o in ipairs(starts) do
					local id = node(sgx, sgy, o)
					g[id] = 0
					push(id, h(sgx, sgy), 0)
				end
				stage = "search"
			elseif stage == "search" then
				if not more() then return false end
				if #heap == 0 then
					stage = "done"
					return true
				end
				local got = expand(more)
				if got == nil then return false end
				if got ~= true then
					local back, id = {}, got
					while id do
						back[#back + 1] = id
						id = parent[id]
					end
					path = {}
					for i = #back, 1, -1 do path[#path + 1] = back[i] end
					job.cells = g[got]
					heap, hf, hg, g, closed, parent = nil, nil, nil, nil, nil, nil
					if #path == 1 then
						stage = "one"
					else
						local fwd, back, fd, bd = {}, {}, {}, {}
						for i = 1, #path do
							fwd[i], back[i] = i, #path + 1 - i
							if i < #path then fd[i], bd[i] = fell[path[i + 1]] == true, fell[path[#path + 1 - i]] == true end
						end
						pulls = { newPull(fwd, fd), newPull(back, bd) }
						stage = "pull"
					end
				end
			elseif stage == "one" then
				-- within one cell: straight
				local o = select(3, unnode(path[1]))
				local sec = sight(inst, d, X0, Y0, { o }, X1, Y1, { o }, speeds, more)
				if sec == nil then return false end
				pull, stage = { seconds = sec or 0, corners = { 1, 1 } }, "pulled"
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
					local px, py = point(i)
					local prev = pull.corners[k - 1]
					job.path[#job.path + 1] = { x = px * CS, y = py * CS, o = select(3, unnode(path[i])),
						drop = prev and i == prev + 1 and fell[path[i]] or nil }
				end
				-- the ends where the places are, to the last digit (the corners' are cells' middles)
				local first, last = job.path[1], job.path[#job.path]
				first.x, first.y, last.x, last.y = from.x, from.y, to.x, to.y
				stage = "done"
				return true
			else
				return true
			end
		end
	end
	return job
end

local SIGHTED = { run = 1, swim = 1 }
T.CELL = CS
-- place a's map, its point in cells and the surfaces it may stand on: d (nil: no maps; true: loading), X0,
-- Y0, set (nil while its tile loads)
local function stands(a, more)
	local d = T.WalkMaps(a.c)
	if d == nil or d == true then return d end
	local X0, Y0 = a.x / CS, a.y / CS
	local gx, gy = floor(X0), floor(Y0)
	local t = tileAt(a.c, d, gx, gy, more)
	return d, X0, Y0, t and standing(t, cellOf(gx, gy), a.z)
end

function T.Sight(a, b, more)
	local d, X0, Y0, set = stands(a, more)
	if d == nil then return false end
	if d == true or not set then return nil end
	if #set == 0 then return false, "nowhere" end
	local s = sight(a.c, d, X0, Y0, set, b.x / CS, b.y / CS, b.o and { b.o }, SIGHTED, more)
	if s == nil then return nil end
	return s ~= false
end

function T.Furthest(a, p, q, more)
	local d, X0, Y0, set = stands(a, more)
	if d == nil then return false end
	if d == true or not set then return nil end
	if #set == 0 then return false, "nowhere" end
	local px, py = p.x / CS, p.y / CS
	local ex, ey = q.x / CS - px, q.y / CS - py
	-- whether the leg's point at t is in sight (on a surface the leg walks there): true, nil while a tile
	-- loads, or false and the ends of the edge that stopped the line
	local function sees(t)
		local hx, hy = px + ex * t, py + ey * t
		local on = t == 1 and q.o and { q.o } or nil
		if t == 0 then
			on = p.o and { p.o }
		elseif t < 1 and p.o then
			local s, walked = sight(a.c, d, px, py, { p.o }, hx, hy, nil, SIGHTED, more)
			if not s then return s end
			on = walked
		end
		return sight(a.c, d, X0, Y0, set, hx, hy, on, SIGHTED, more)
	end
	-- the surfaces a point of the path is on: its own, any of its cell's when it names none; nil while a tile loads
	local function own(pt)
		if pt.o then return { pt.o } end
		local gx, gy = floor(pt.x / CS), floor(pt.y / CS)
		local tile = tileAt(a.c, d, gx, gy, more)
		return tile and standing(tile, cellOf(gx, gy))
	end
	-- the same for the cells' corner (cx, cy) the leg passes through: the line from a reaches it in a cell the
	-- leg comes to it by (from p, or from q), or one a step from such a cell onto the leg's surfaces there
	local function turns(cx, cy)
		local s, sr, rx, ry, by = sight(a.c, d, X0, Y0, set, cx, cy, nil, SIGHTED, more, true)
		if not s then return s, sr, rx, ry, by end
		for i = 1, 2 do
			local on = own(i == 1 and p or q)
			if not on then return nil end
			local ok, sk, kx, ky = sight(a.c, d, i == 1 and px or px + ex, i == 1 and py or py + ey, on, cx, cy, nil, SIGHTED, more, true)
			if ok == nil then return nil end
			if ok then
				local apart, reach = abs(kx - rx) + abs(ky - ry), sr
				if apart == 1 then
					reach = stepSet(a.c, d, rx, ry, sr, kx - rx, ky - ry, more)
					if not reach then return nil end
				end
				for _, o in ipairs(apart <= 1 and reach or {}) do
					for _, e in ipairs(sk) do if o == e then return true end end
				end
			end
		end
		return false
	end
	local t, vx, vy, through = 1, nil, nil, nil
	while true do
		local s, ax, ay, bx, by
		if through then s, ax, ay, bx, by = turns(vx, vy) else s, ax, ay, bx, by = sees(t) end
		if s == nil then return nil end
		if s then return t, vx and vx * CS, vy and vy * CS end
		-- turned back to the nearer end of the edge that stopped it: where the line from a through that end
		-- meets the leg (a + s r = p + u e), the furthest such short of t
		local best
		for i = 1, ax and 2 or 0 do
			local cx, cy = i == 1 and ax or bx, i == 1 and ay or by
			local rx, ry = cx - X0, cy - Y0
			local det = rx * ey - ry * ex
			if det ~= 0 then
				local wx, wy = px - X0, py - Y0
				local along, u = (wx * ey - wy * ex) / det, (wx * ry - wy * rx) / det
				if along > 0 and u > 0 and u < t and (not best or u > best) then
					best, vx, vy = u, cx, cy
					through = (cx - px) * ey - (cy - py) * ex == 0
				end
			end
		end
		if not best then break end
		t = best
	end
	local s = sees(0)
	if s == nil then return nil end
	if not s then return false end
	return 0
end
