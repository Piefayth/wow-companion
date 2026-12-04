-- The checklist's ground, with no game calls (property-tested: python -I tools/test_checklist.py).
-- Each map is cut into square cells, counted row * cols + col from 0 at its top left. A
-- point of the player's path sees each cell lying wholly within RADIUS of it; which creatures
-- stand in a cell nothing has seen whole is an open question (player/research/data-harvest/plan.md 6.1).
local G = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Grid = G

-- The yards round the player in which the server sends what stands there (plan.md m10).
-- Measured only as a lower bound: a lone creature's nameplate first showed 40 to 51 yd
-- from where its dialog later opened (npcs 2137, 4731, 4773, 10468, 10837, 10839, 11057,
-- 11184, 12740, 256222, 276793 among 40, 2026-11-30 to 12-02), never further, and this
-- player's nameplateMaxDistance is 45: a plate shows the creature was sent and cannot show
-- one sent from further. Unmeasured above 45; a bound below the radius makes cells smaller
-- than they need be, never one called seen that was not. The player's number to set once
-- measured (plates reaching further, or the cache files' new rows after a walk).
G.RADIUS = 45
-- a cell's side: from anywhere in a cell, all of it lies within RADIUS
G.CELL = G.RADIUS / math.sqrt(2)

-- a map of w by h yards: { w, h, cols, rows }, the last column and row cut at its edge
function G.Map(w, h)
	return { w = w, h = h, cols = math.ceil(w / G.CELL), rows = math.ceil(h / G.CELL) }
end

-- the cell of map m holding the point east, south yards from its top left, nil off the map
function G.Cell(m, east, south)
	if not (east and south) or east < 0 or south < 0 or east > m.w or south > m.h then return nil end
	local col = math.min(m.cols - 1, math.floor(east / G.CELL))
	local row = math.min(m.rows - 1, math.floor(south / G.CELL))
	return row * m.cols + col
end

-- fn(cell) for each cell of map m the point x, y (thousandths of the map, as Harvest's
-- "at" records) sees: lying wholly within radius (default RADIUS). The point is the
-- player's place rounded to a thousandth, so up to half a thousandth each way off: the
-- reach is the radius less that.
function G.Seen(m, x, y, fn, radius)
	local s = G.CELL
	local w, h = m.w, m.h
	local reach = (radius or G.RADIUS) - math.sqrt(w * w + h * h) / 2000
	if reach <= 0 then return end
	local px, py = x * w / 1000, y * h / 1000
	for row = math.max(0, math.floor((py - reach) / s)), math.min(m.rows - 1, math.floor((py + reach) / s)) do
		local farY = math.max(math.abs(row * s - py), math.abs(math.min((row + 1) * s, h) - py))
		for col = math.max(0, math.floor((px - reach) / s)), math.min(m.cols - 1, math.floor((px + reach) / s)) do
			local farX = math.max(math.abs(col * s - px), math.abs(math.min((col + 1) * s, w) - px))
			if farX * farX + farY * farY <= reach * reach then fn(row * m.cols + col) end
		end
	end
end

-- What a walk recorded, by the nameplate settings it was walked with (Harvest's session
-- header, the strings the game gives): which units get a plate is nameplateShowFriendlyNpcs
-- (friendly NPCs), nameplateShowEnemies (enemies), nameplateShowEnemyMinus (the minor ones,
-- critters: classification "minus", which ShowEnemies alone leaves out), nameplateShowAll
-- (plates out of a fight too: off, they show only in one), and how far, nameplateMaxDistance
-- (Blizzard's settings, Blizzard_SettingsDefinitions_Frame/Nameplates.lua). A cell is seen whole
-- once a point saw it under every one of them on and reaching all of it: every creature in it
-- got a plate. Otherwise the visit is missing what those settings lacked: FRIENDLY, ENEMIES,
-- MINOR, ALL (each such setting off, or not in the header: a session before Harvest recorded it
-- is never taken to have had it), FAR (the plates' distance short of it); added, 0 for none.
-- nameplateShowOffscreen is recorded beside them and required of nothing: whether a unit off
-- the screen gets a plate at all is what the unit line's `behind` measures (the Fable audit, 4).
G.FRIENDLY, G.ENEMIES, G.FAR, G.MINOR, G.ALL = 1, 2, 4, 8, 16
local PARTS = 5 -- the flags above
function G.Plates(header)
	header = header or {}
	return { friendly = header.nameplateShowFriendlyNpcs == "1", enemies = header.nameplateShowEnemies == "1",
		minor = header.nameplateShowEnemyMinus == "1", all = header.nameplateShowAll == "1",
		reach = tonumber(header.nameplateMaxDistance) or 0 }
end
-- whether plates show every unit, near enough (FAR aside)
function G.Every(plates) return plates.friendly and plates.enemies and plates.minor and plates.all end
-- fn(cell, missing) for each cell of map m the point x, y sees (G.Seen) under plates
function G.Visit(m, x, y, plates, fn)
	local flags = (plates.friendly and 0 or G.FRIENDLY) + (plates.enemies and 0 or G.ENEMIES)
		+ (plates.minor and 0 or G.MINOR) + (plates.all and 0 or G.ALL)
	local near
	if plates.reach < G.RADIUS then
		near = {}
		G.Seen(m, x, y, function(cell) near[cell] = true end, plates.reach)
	end
	G.Seen(m, x, y, function(cell)
		fn(cell, flags + ((not near or near[cell]) and 0 or G.FAR))
	end)
end
-- what every one of two visits lacked: the parts of missing a and b both hold
function G.Both(a, b)
	local out, part = 0, 1
	for _ = 1, PARTS do
		if a % (2 * part) >= part and b % (2 * part) >= part then out = out + part end
		part = part * 2
	end
	return out
end

-- Where a creature can stand, from bounds on its distance from points: cons = { { x, y, lo, hi },
-- ... }, each saying the creature stood between lo and hi yards from the point x, y (yards east
-- and south of a map's top left). G.Inside says whether a point meets every bound; G.Region
-- gives { x, y, r }, a circle holding every point that does (the smallest round the polygon of
-- their extent in DIRS directions, or the tightest bound's own circle when that is smaller), nil
-- when none does (it did not stand still). Each direction's side is found by halving squares
-- from the tightest bound's, nearest that side first: a square some bound rules out wholly is
-- dropped, as is one that cannot reach past the side found so far; one every bound allows wholly,
-- or STEP yards a side, sets the side. So no point that meets them is ever left outside, and each
-- side is at most a STEP square too far out. pace, when given, is called every PACE bounds asked (the
-- Compendium yields there: one solve can take several milliseconds, more than a frame's slice).
G.STEP = 0.5
local PACE = 256
function G.Inside(cons, x, y)
	for _, c in ipairs(cons) do
		local d = math.sqrt((x - c.x) ^ 2 + (y - c.y) ^ 2)
		if d < c.lo or d > c.hi then return false end
	end
	return true
end
-- the square of side s at x, y: "out" (some bound rules all of it out), "whole" (every bound
-- allows all of it) or "part", with the bounds that allow only part of it (a bound that allows
-- the whole square allows the whole of each square halved from it, so only these are asked
-- again below it: a life's thousands of bounds cost the few that bind there; the guards' first
-- solve asked them all at every square, 120 ms on Orgrimmar's journal, 2026-12-04)
local function test(cons, x, y, s)
	local half = s / 2
	local mx, my, reach = x + half, y + half, half * math.sqrt(2)
	local part = {}
	for _, c in ipairs(cons) do
		local d = math.sqrt((mx - c.x) ^ 2 + (my - c.y) ^ 2)
		if d - reach > c.hi or d + reach < c.lo then return "out" end
		if d + reach > c.hi or d - reach < c.lo then part[#part + 1] = c end
	end
	return #part == 0 and "whole" or "part", part
end
-- the least key(x, y, s) of a square allowed, from the square of side s at x, y; nil when none is
local function least(cons, x, y, s, key, pace)
	local best, n = nil, 0
	local function go(sx, sy, ss, cs)
		if best and key(sx, sy, ss) >= best then return end
		if pace then
			n = n + #cs
			if n >= PACE then
				n = 0
				pace()
			end
		end
		local t, part = test(cs, sx, sy, ss)
		if t == "out" then return end
		if t == "whole" or ss <= G.STEP then
			best = key(sx, sy, ss)
			return
		end
		local h = ss / 2
		local kids = { { sx, sy }, { sx + h, sy }, { sx, sy + h }, { sx + h, sy + h } }
		table.sort(kids, function(a, b) return key(a[1], a[2], h) < key(b[1], b[2], h) end)
		for _, k in ipairs(kids) do go(k[1], k[2], h, part) end
	end
	go(x, y, s, cons)
	return best
end
-- DIRS directions round the circle, each a key for least: the least of u . p over a square's
-- points (u the direction), so least gives how far along u the allowed points begin
local DIRS = 8
local KEYS = {}
for i = 1, DIRS do
	local a = 2 * math.pi * (i - 1) / DIRS
	local c, s = math.cos(a), math.sin(a)
	local cs, ss = math.min(0, c), math.min(0, s)
	KEYS[i] = { c = c, s = s, key = function(x, y, side) return c * x + s * y + (cs + ss) * side end }
end
-- the convex polygon { x1, y1, x2, y2, ... } cut from poly by the half-plane c x + s y >= h
local function clip(poly, c, s, h)
	local out, n = {}, #poly / 2
	for i = 1, n do
		local ax, ay = poly[2 * i - 1], poly[2 * i]
		local j = i % n + 1
		local bx, by = poly[2 * j - 1], poly[2 * j]
		local da, db = c * ax + s * ay - h, c * bx + s * by - h
		if da >= 0 then out[#out + 1], out[#out + 2] = ax, ay end
		if (da >= 0) ~= (db >= 0) then
			local t = da / (da - db)
			out[#out + 1], out[#out + 2] = ax + t * (bx - ax), ay + t * (by - ay)
		end
	end
	return out
end
-- the smallest circle holding the points { x1, y1, ... } (Welzl's, iterative)
local function circle2(ax, ay, bx, by)
	local x, y = (ax + bx) / 2, (ay + by) / 2
	return x, y, math.sqrt((ax - x) ^ 2 + (ay - y) ^ 2)
end
local function circle3(ax, ay, bx, by, cx, cy)
	local d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
	if d == 0 then
		-- in a line: the two farthest apart
		local x, y, r = circle2(ax, ay, bx, by)
		local x2, y2, r2 = circle2(ax, ay, cx, cy)
		if r2 > r then x, y, r = x2, y2, r2 end
		x2, y2, r2 = circle2(bx, by, cx, cy)
		if r2 > r then x, y, r = x2, y2, r2 end
		return x, y, r
	end
	local a2, b2, c2 = ax * ax + ay * ay, bx * bx + by * by, cx * cx + cy * cy
	local x = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d
	local y = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d
	return x, y, math.sqrt((ax - x) ^ 2 + (ay - y) ^ 2)
end
local EPS = 1e-9
local function enclose(p)
	local n = #p / 2
	local x, y, r = p[1], p[2], 0
	local function out(i) return (p[2 * i - 1] - x) ^ 2 + (p[2 * i] - y) ^ 2 > (r + EPS) ^ 2 end
	for i = 2, n do
		if out(i) then
			x, y, r = p[2 * i - 1], p[2 * i], 0
			for j = 1, i - 1 do
				if out(j) then
					x, y, r = circle2(p[2 * i - 1], p[2 * i], p[2 * j - 1], p[2 * j])
					for k = 1, j - 1 do
						if out(k) then x, y, r = circle3(p[2 * i - 1], p[2 * i], p[2 * j - 1], p[2 * j], p[2 * k - 1], p[2 * k]) end
					end
				end
			end
		end
	end
	return x, y, r
end
function G.Region(cons, pace)
	local tight
	for _, c in ipairs(cons) do
		if not tight or c.hi < tight.hi then tight = c end
	end
	if not tight then return nil end
	local x, y, s = tight.x - tight.hi, tight.y - tight.hi, 2 * tight.hi
	-- the bounds that bind in the tightest one's square: each side's search starts from them
	local t
	t, cons = test(cons, x, y, s)
	if t == "out" then return nil end
	-- only the tightest binds there: the place is its own circle, exactly
	if #cons == 1 and cons[1] == tight then return { x = tight.x, y = tight.y, r = tight.hi } end
	-- the allowed points lie on the far side of a line in each of DIRS directions (each found by
	-- least, at most a STEP square too far out): within the polygon those lines cut, and so within
	-- the smallest circle round its corners (the circle round the extent's box was up to half again
	-- as wide: a box's corners lie outside a round place, seed 957793308). The four sides first,
	-- from the tightest bound's square; the others from that box, which holds every allowed point
	-- and is far smaller, with only the bounds binding in it (16 directions from the square cost
	-- four times the four; 8 from the box hold within 1 / cos(pi / 8) of the place at twice the
	-- four's cost, Orgrimmar's journal, 2026-12-04)
	local x0 = least(cons, x, y, s, KEYS[1].key, pace)
	if not x0 then return nil end
	local q = DIRS / 4
	local y0, x1, y1 = least(cons, x, y, s, KEYS[1 + q].key, pace), -least(cons, x, y, s, KEYS[1 + 2 * q].key, pace),
		-least(cons, x, y, s, KEYS[1 + 3 * q].key, pace)
	local poly = { x0, y0, x1, y0, x1, y1, x0, y1 }
	local bs = math.max(x1 - x0, y1 - y0, G.STEP)
	t, cons = test(cons, x0, y0, bs)
	if t == "out" then return nil end
	for i, k in ipairs(KEYS) do
		if (i - 1) % q ~= 0 then
			local h = least(cons, x0, y0, bs, k.key, pace)
			if not h then return nil end
			poly = clip(poly, k.c, k.s, h)
			if #poly == 0 then return nil end
		end
	end
	local cx, cy, r = enclose(poly)
	-- or the tightest bound's own circle when that is the smaller: both hold every allowed point
	if r >= tight.hi then return { x = tight.x, y = tight.y, r = tight.hi } end
	return { x = cx, y = cy, r = r }
end
-- fn(cell) for each cell of map m the circle of r yards round x, y (yards) overlaps
function G.Under(m, x, y, r, fn)
	local s = G.CELL
	for row = math.max(0, math.floor((y - r) / s)), math.min(m.rows - 1, math.floor((y + r) / s)) do
		local ny = math.max(row * s, math.min(y, math.min((row + 1) * s, m.h)))
		for col = math.max(0, math.floor((x - r) / s)), math.min(m.cols - 1, math.floor((x + r) / s)) do
			local nx = math.max(col * s, math.min(x, math.min((col + 1) * s, m.w)))
			if (nx - x) ^ 2 + (ny - y) ^ 2 <= r * r then fn(row * m.cols + col) end
		end
	end
end

-- Walkable ground, from the walking maps Sources.lua gives (Sources.Ground), in the world's
-- frame: x north, y west. A map's top left lies at world x top, y left, and its yards run
-- east as y falls and south as x falls. The walking maps' tiles are the world's ADT tiles,
-- TILE yards a side from the world's origin.
G.TILE = 1600 / 3

-- [rows' first, last] or [columns' first, last] that the run lo..hi of a map's yards
-- (south from its top, or east from its left; size of them in all) overlaps, nil when none
local function span(lo, hi, size)
	local s = G.CELL
	lo, hi = math.max(0, lo), math.min(size, hi)
	if lo < hi then return math.floor(lo / s), math.ceil(hi / s) - 1 end
end
-- fn(cell) for each cell of map m overlapping the yards east u0..u1 and south v0..v1
local function cellsIn(m, u0, u1, v0, v1, fn)
	local r0, r1 = span(v0, v1, m.h)
	local c0, c1 = span(u0, u1, m.w)
	if not (r0 and c0) then return end
	for row = r0, r1 do
		for col = c0, c1 do fn(row * m.cols + col) end
	end
end

-- fn(x, y, cells) for each tile map m overlaps, its top left at world top, left: x, y the
-- tile's middle, cells(each) calling each(cell) for every cell of m it overlaps
function G.Tiles(m, top, left, fn)
	local T = G.TILE
	for i = math.floor((top - m.h) / T), math.ceil(top / T) - 1 do
		for j = math.floor((left - m.w) / T), math.ceil(left / T) - 1 do
			fn((i + 0.5) * T, (j + 0.5) * T, function(each)
				cellsIn(m, left - (j + 1) * T, left - j * T, top - (i + 1) * T, top - i * T, each)
			end)
		end
	end
end

-- What one tile of the walking maps holds in map m's cells (its top left at world top, left):
-- s its C * C cells of cs yards, a byte each (Sources.Ground: 1 ground, 2 water swum, 3 none a
-- walk from where players are gets to), cell i along x and j along y from the tile's corner x0,
-- y0 at byte i * C + j + 1, and spread a byte each, the yards between its highest and lowest
-- surface. into.ground[cell], into.water[cell], into.missed[cell] = true for each cell of m a
-- tile cell of value 1, 2 or 3 overlaps, and into.levels[cell] = true for each one a ground or
-- water cell whose surfaces lie more than level yards apart overlaps. With floors ({ [byte] =
-- { z, ... } }: those surfaces' heights, when the walking maps give them), each such surface is
-- a level's patch in into.floors[cell] for each cell it overlaps: { e, s (its middle, yards east
-- and south of m's top left), z, r (half its diagonal) }, one table shared by those cells.
-- With own(east, south) (yards from m's top left; nil: the point is m's own ground, else the map
-- the game puts it on, C_Map.GetMapInfoAtPosition's, false for none), a tile cell whose middle
-- is another map's is none of m's: standing there the player is on that map, so m's path never
-- walks it. It puts into.elsewhere[cell] = that map (or false) in each cell it overlaps instead.
local VALUES = "[\1\2\3]"
function G.Ground(m, top, left, s, x0, y0, cs, C, spread, level, into, floors, own)
	local rows, cols = {}, {}
	for k = 0, C - 1 do
		local v1, u1 = top - x0 - k * cs, left - y0 - k * cs
		rows[2 * k + 1], rows[2 * k + 2] = span(v1 - cs, v1, m.h)
		cols[2 * k + 1], cols[2 * k + 2] = span(u1 - cs, u1, m.w)
	end
	local p = s:find(VALUES)
	while p do
		local i = math.floor((p - 1) / C)
		local j = p - 1 - i * C
		local r0, c0 = rows[2 * i + 1], cols[2 * j + 1]
		local away
		if r0 and c0 and own then away = own(left - y0 - (j + 0.5) * cs, top - x0 - (i + 0.5) * cs) end
		if away ~= nil then
			into.elsewhere = into.elsewhere or {}
			for row = r0, rows[2 * i + 2] do
				for col = c0, cols[2 * j + 2] do
					local cell = row * m.cols + col
					if into.elsewhere[cell] == nil then into.elsewhere[cell] = away end
				end
			end
		elseif r0 and c0 then
			local v = s:byte(p)
			local set = v == 1 and into.ground or v == 2 and into.water or into.missed
			local high = v ~= 3 and spread:byte(p) > level
			local patches = {}
			if high and floors and floors[p] then
				for _, z in ipairs(floors[p]) do
					patches[#patches + 1] = { e = left - y0 - (j + 0.5) * cs, s = top - x0 - (i + 0.5) * cs, z = z, r = cs / math.sqrt(2) }
				end
			end
			if #patches > 0 then into.floors = into.floors or {} end
			for row = r0, rows[2 * i + 2] do
				for col = c0, cols[2 * j + 2] do
					local cell = row * m.cols + col
					set[cell] = true
					if high then into.levels[cell] = true end
					for _, patch in ipairs(patches) do
						into.floors[cell] = into.floors[cell] or {}
						table.insert(into.floors[cell], patch)
					end
				end
			end
		end
		p = s:find(VALUES, p + 1)
	end
end
-- Whether the path's point x, y (thousandths of map m, as Harvest's "at" records) at height z
-- (ze its error) came within reach yards of all of a level's patch (G.Ground's floors), in 3D:
-- the reach less the point's rounding (as G.Seen), the patch's half diagonal, the height's error
-- and its rounding to a tenth.
function G.Lifted(m, x, y, z, ze, reach, patch)
	local w, h = m.w, m.h
	local d = math.sqrt((x * w / 1000 - patch.e) ^ 2 + (y * h / 1000 - patch.s) ^ 2 + (z - patch.z) ^ 2)
	return d + math.sqrt(w * w + h * h) / 2000 + patch.r + (ze or 0) + 0.05 <= reach
end
-- what cell is by what the tiles put in it (G.Ground's into): "ground" (any), else "water"
-- (swum), else "unreachable" (surfaces, none a walk gets to), else "elsewhere" (surfaces only
-- on another map), else "none"
function G.Kind(into, cell)
	if into.ground[cell] then return "ground" end
	if into.water[cell] then return "water" end
	if into.missed[cell] then return "unreachable" end
	if into.elsewhere and into.elsewhere[cell] ~= nil then return "elsewhere" end
	return "none"
end

-- The fog over row of map m's cells not in set, within its columns from..to: it fades out over
-- the half cell next to a cell in set (its alpha a smoothstep of the distance to the nearest
-- one, tools/make_fog_art.py), so each fog cell is drawn as four quarters, half a cell a side,
-- each by which of its three neighbours toward that corner are in set (a cell off the map is
-- fog): the side one and the one above or below "mitre", the side one "edgeX", the one above or
-- below "edgeY", only the corner one "round", none "solid". fn(half, first, last, kind, right)
-- for each piece, left to right: half 0 the row's top half, 1 its bottom; first..last the
-- quarters along it (column * 2, + 1 for a cell's right half); right whether the walked side
-- is the right (edgeX, mitre, round). Neighbouring solid quarters are one piece, and so are
-- neighbouring edgeY ones (the fade runs across the row): the part of the map in view drawn as
-- few pieces as its edges allow.
function G.Fog(m, set, row, from, to, fn)
	local function walked(col, r)
		return col >= 0 and col < m.cols and r >= 0 and r < m.rows and set[r * m.cols + col] and true or false
	end
	for half = 0, 1 do
		local dy = half == 0 and -1 or 1
		local first, kind
		local function flush(q)
			if first then fn(half, first, q - 1, kind, false) end
			first = nil
		end
		for col = from, to do
			if walked(col, row) then
				flush(2 * col)
			else
				for side = 0, 1 do
					local dx = side == 0 and -1 or 1
					local s, v = walked(col + dx, row), walked(col, row + dy)
					local k = s and v and "mitre" or s and "edgeX" or v and "edgeY"
						or walked(col + dx, row + dy) and "round" or "solid"
					local q = 2 * col + side
					if k == "solid" or k == "edgeY" then
						if first and kind ~= k then flush(q) end
						if not first then first, kind = q, k end
					else
						flush(q)
						fn(half, q, q, k, side == 1)
					end
				end
			end
		end
		flush(2 * to + 2)
	end
end

-- The n cells of map m nearest the point px, py (in yards), none in seen, nearest
-- first, ties by cell: { cell, col, row, d (yards to its centre), east, south (yards
-- from the point to its centre) }. Searched ring by ring outward from the point's
-- cell: ring k's cells lie at least (k - 1) cells away, so the search ends once that
-- is past the n-th found.
function G.Nearest(m, seen, px, py, n)
	local s = G.CELL
	local c0, r0 = math.floor(px / s), math.floor(py / s)
	local found = {}
	local function try(col, row)
		if col < 0 or row < 0 or col >= m.cols or row >= m.rows then return end
		local cell = row * m.cols + col
		if seen[cell] then return end
		local east, south = (col + 0.5) * s - px, (row + 0.5) * s - py
		found[#found + 1] = { cell = cell, col = col, row = row, d = math.sqrt(east * east + south * south), east = east, south = south }
	end
	local most = math.max(m.cols, m.rows) + math.abs(c0) + math.abs(r0)
	for k = 0, most do
		if #found >= n then
			table.sort(found, function(a, b)
				if a.d ~= b.d then return a.d < b.d end
				return a.cell < b.cell
			end)
			if (k - 1) * s > found[n].d then break end
		end
		if k == 0 then
			try(c0, r0)
		else
			for i = -k, k do
				try(c0 + i, r0 - k)
				try(c0 + i, r0 + k)
			end
			for i = -k + 1, k - 1 do
				try(c0 - k, r0 + i)
				try(c0 + k, r0 + i)
			end
		end
	end
	table.sort(found, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		return a.cell < b.cell
	end)
	for i = #found, n + 1, -1 do found[i] = nil end
	return found
end

return G
