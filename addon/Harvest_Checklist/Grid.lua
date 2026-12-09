-- The checklist's ground, with no game calls (property-tested: python -I tools/test_checklist.py).
-- Each map is cut into square cells, counted row * cols + col from 0 at its top left. A
-- point of the player's path sees each cell lying wholly within REACH of it; which creatures
-- stand in a cell nothing has seen whole is an open question (player/research/data-harvest/plan.md 6.1).
-- REACH is 25.6 yd, the nearest a plate was ever measured to come in, and a cell REACH / sqrt(2) a side;
-- G.Trusted is the one test of the plate settings that "walked" and Places.lua's readings both use.
-- Also the places' shapes on 4 yd squares (G.Shape, G.Cells, G.Union, G.Discs; G.InShape,
-- G.ShapeNear, G.ShapeFar), their edge round every square, never through one (G.Outline), and the
-- inside exactly what the edge holds (G.Fill's trapezoids); the fog's pieces (G.Fog), the stacked
-- levels a path point with a height sees (G.Lifted) and the path less the client's culling (G.Path).
local G = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Grid = G

-- What a walk can honestly say it saw: every creature within REACH yards of a point of the
-- path got a nameplate there (under the settings G.Trusted asks). Measured, not set: the nearest
-- a plate was ever seen to come in, 25.6 yd, over 346 plates coming against windows' spots on the
-- real journal (`harvest.py edges`, 2026-12-04; mean 39.6, sd 6.8). In the open plates came at
-- 41.2 and went at 40.3; in Orgrimmar at 36.8 (sd 5.4) and 37.3 (sd 7.2)
-- (player/research/plate-triangulation-results.md). The nearest is the bound: a plate first showing
-- at 25.6 yd means a creature further than that may have had none, in a city and in the open alike,
-- so one bound serves both (a looser one for the open would call city cells seen that were not).
G.REACH = 25.6
-- the nameplateMaxDistance those plates were measured under (the player's, 45): a session
-- reaching less is short of it (FAR), its walk proving nothing
G.SETTING = 45
-- a cell's side: from anywhere in a cell, all of it lies within REACH
G.CELL = G.REACH / math.sqrt(2)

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

-- fn(cell, arg) for each cell of map m the point x, y (thousandths of the map, as Harvest's
-- "at" records) sees: lying wholly within radius (default REACH). The point is the
-- player's place rounded to a thousandth, so up to half a thousandth each way off: the
-- reach is the radius less that.
function G.Seen(m, x, y, fn, radius, arg)
	local s = G.CELL
	local w, h = m.w, m.h
	local reach = (radius or G.REACH) - math.sqrt(w * w + h * h) / 2000
	if reach <= 0 then return end
	local px, py = x * w / 1000, y * h / 1000
	for row = math.max(0, math.floor((py - reach) / s)), math.min(m.rows - 1, math.floor((py + reach) / s)) do
		local farY = math.max(math.abs(row * s - py), math.abs(math.min((row + 1) * s, h) - py))
		for col = math.max(0, math.floor((px - reach) / s)), math.min(m.cols - 1, math.floor((px + reach) / s)) do
			local farX = math.max(math.abs(col * s - px), math.abs(math.min((col + 1) * s, w) - px))
			if farX * farX + farY * farY <= reach * reach then fn(row * m.cols + col, arg) end
		end
	end
end

-- What a walk recorded, by the nameplate settings it was walked with (Harvest's session
-- header, the strings the game gives): which units get a plate is nameplateShowFriendlyNpcs
-- (friendly NPCs), nameplateShowEnemies (enemies), nameplateShowEnemyMinus (the minor ones,
-- critters: classification "minus", which ShowEnemies alone leaves out), nameplateShowAll
-- (plates out of a fight too: off, they show only in one), nameplateShowOffscreen (off, a plate
-- shows only while its unit is on the screen: plates followed the camera, not the distance, 87% of
-- goings within an interaction distance, `harvest.py edges` 2026-12-03) and how far,
-- nameplateMaxDistance (Blizzard's settings, Blizzard_SettingsDefinitions_Frame/Nameplates.lua);
-- with the schema, 13 or later (the first that recorded a plate's going, which REACH was measured
-- on). A cell is seen whole once a point saw it under every one of them, the measurements' own
-- conditions (G.Trusted): every creature within REACH got a plate. Otherwise the visit is missing
-- what they lacked: FRIENDLY, ENEMIES, MINOR, ALL, OFFSCREEN (each such setting off, or not in the
-- header: a session before Harvest recorded it is never taken to have had it; OFFSCREEN too for a
-- schema before 13), FAR (the plates' distance short of SETTING); added, 0 for none. A walk that
-- lacked any of them proves nothing whole (the player, 2026-12-04: old readings under other
-- settings blown away).
G.FRIENDLY, G.ENEMIES, G.FAR, G.MINOR, G.ALL, G.OFFSCREEN = 1, 2, 4, 8, 16, 32
local PARTS = 6 -- the flags above
function G.Plates(header)
	header = header or {}
	return { friendly = header.nameplateShowFriendlyNpcs == "1", enemies = header.nameplateShowEnemies == "1",
		minor = header.nameplateShowEnemyMinus == "1", all = header.nameplateShowAll == "1",
		offscreen = header.nameplateShowOffscreen == "1" and (tonumber(header.schema) or 0) >= 13,
		reach = tonumber(header.nameplateMaxDistance) or 0 }
end
-- whether plates show every unit wherever it stands (FAR aside)
function G.Every(plates) return plates.friendly and plates.enemies and plates.minor and plates.all and plates.offscreen end
-- whether plates are the measurements' own: every unit's, off the screen too, reaching SETTING (the
-- one test "walked" and Places.lua's readings of a plate's showing both use)
function G.Trusted(plates) return G.Every(plates) and plates.reach >= G.SETTING end
-- fn(cell, missing) for each cell of map m the point x, y sees (G.Seen) under plates
function G.Visit(m, x, y, plates, fn)
	local flags = (plates.friendly and 0 or G.FRIENDLY) + (plates.enemies and 0 or G.ENEMIES)
		+ (plates.minor and 0 or G.MINOR) + (plates.all and 0 or G.ALL) + (plates.offscreen and 0 or G.OFFSCREEN)
		+ (plates.reach >= G.SETTING and 0 or G.FAR)
	G.Seen(m, x, y, fn, nil, flags) -- (no closure a point: one a path point was a share of the read)
end

-- The client's culling: plates going and coming in bursts (BURST or more edges within BURST_MS,
-- measured, player/research/plate-triangulation-results.md) while their creatures stayed in
-- reach; a point of the path then saw less than its plates' reach, so it proves nothing whole.
-- The path's points and the edges are stamped in the server's whole seconds, so a point within
-- one second of a burst is left out (WINDOW); the edges' own clock (ms, GetTime's) finds the burst.
-- G.Path(see): edge(time, ms) for each plate edge, point(time, p) for each point of the path,
-- flush(now) hands see(p) every point older than now - WINDOW no burst came near (nil: all,
-- the stream's end); dropped counts the points left out, seen those see said changed something.
G.BURST, G.BURST_MS, G.WINDOW = 5, 150, 1
function G.Path(see)
	-- due: the time after which its oldest held point may be seen (math.huge: none held)
	local P = { dropped = 0, seen = 0, due = math.huge }
	local ring, bursts, held = {}, {}, {}
	function P.edge(time, ms)
		if not (time and ms) then return end
		ring[#ring + 1] = ms
		if #ring > G.BURST then table.remove(ring, 1) end
		if #ring == G.BURST and ms - ring[1] <= G.BURST_MS then bursts[#bursts + 1] = time end
	end
	local function near(time)
		for _, b in ipairs(bursts) do
			if math.abs(b - time) <= G.WINDOW then return true end
		end
		return false
	end
	function P.point(time, p)
		held[#held + 1] = { time = time or 0, p = p }
		if #held == 1 then P.due = (time or 0) + G.WINDOW end
	end
	function P.held() return #held end
	function P.flush(now)
		-- held in time order: nothing old enough yet, nothing to do (P.due says when; asked at every
		-- record of a stream, a list made each time was a tenth of the journal's read, 2026-12-05)
		if now and not (now > P.due) then return end
		local keep = {}
		for _, h in ipairs(held) do
			if now and h.time >= now - G.WINDOW then
				keep[#keep + 1] = h
			elseif near(h.time) then
				P.dropped = P.dropped + 1
			elseif see(h.p) then
				P.seen = P.seen + 1
			end
		end
		held = keep
		P.due = held[1] and held[1].time + G.WINDOW or math.huge
		-- a burst can still matter to a held point, or to one yet to come (no older than now)
		local floor = math.min(held[1] and held[1].time or math.huge, now or math.huge) - G.WINDOW
		while #bursts > 0 and bursts[1] < floor do table.remove(bursts, 1) end
	end
	return P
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
-- solve asked them all at every square, 120 ms on Orgrimmar's journal, 2026-12-04); pace, when
-- given, every PACE bounds asked (a life of thousands of bounds asked at its first square took 5 ms)
local function test(cons, x, y, s, pace)
	local half = s / 2
	local mx, my, reach = x + half, y + half, half * math.sqrt(2)
	local part = {}
	for i, c in ipairs(cons) do
		if pace and i % PACE == 0 then pace() end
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
		local t, part = test(cs, sx, sy, ss, pace)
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
-- the smallest circle round points (a flat list: x1, y1, x2, y2...): its centre's x, y and radius
G.Enclose = enclose
function G.Region(cons, pace)
	local tight
	for _, c in ipairs(cons) do
		if not tight or c.hi < tight.hi then tight = c end
	end
	if not tight then return nil end
	local x, y, s = tight.x - tight.hi, tight.y - tight.hi, 2 * tight.hi
	-- the bounds that bind in the tightest one's square: each side's search starts from them
	local t
	t, cons = test(cons, x, y, s, pace)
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
	t, cons = test(cons, x0, y0, bs, pace)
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
-- A place's true shape: every point its bounds allow, as squares of SHAPE yards on one grid for
-- the whole map (square i, j spans i * SHAPE to (i + 1) * SHAPE east and j * SHAPE to (j + 1) *
-- SHAPE south). A circle round the allowed points claimed ground they rule out: one creature's ten
-- circles about 110 yd across were one thin crescent (the player, 2026-12-04: "I doubt circle is
-- even the right shape"). A square is in the shape unless some bound rules all of it out, so no
-- allowed point is ever left outside, and a square in it lies at most its diagonal from one.
-- { step, rows = { [j] = { c0, c1, c0, c1, ... } } (runs of squares, apart and in order), j0, j1, n
-- (squares) }; nil when no square is left. A square's side: 4 yd (2 doubled what a list sorted by
-- distance spends at every row as the player walks, 6-7 ms a redraw on Orgrimmar's journal against
-- 4.5, book_replay, 2026-12-04; the edge drawn over it is rounded, so the squares never show).
G.SHAPE = 4
-- the runs of a row's spans { { a, b }, ... }, joined where they touch, in order
local function runs(spans)
	table.sort(spans, function(p, q) return p[1] < q[1] end)
	local out = {}
	for _, s in ipairs(spans) do
		local n = #out
		if n > 0 and s[1] <= out[n] + 1 then
			if s[2] > out[n] then out[n] = s[2] end
		else
			out[n + 1], out[n + 2] = s[1], s[2]
		end
	end
	return out
end
-- the shape of a set of squares ({ [j * nx + i] = true }, nx squares a row), nil with none; pace,
-- when given, called after each row (a roaming creature's 822 squares took 4 ms at once)
function G.Cells(set, nx, pace)
	local by = {}
	for q in pairs(set) do
		local j = math.floor(q / nx)
		local row = by[j]
		if not row then
			row = {}
			by[j] = row
		end
		row[#row + 1] = q - j * nx
	end
	local rows, lo, hi, count = {}, nil, nil, 0
	for j, row in pairs(by) do
		table.sort(row)
		local r = {}
		for _, i in ipairs(row) do
			local n = #r
			if n > 0 and i == r[n] + 1 then
				r[n] = i
			else
				r[n + 1], r[n + 2] = i, i
			end
		end
		rows[j] = r
		count = count + #row
		if not lo or j < lo then lo = j end
		if not hi or j > hi then hi = j end
		if pace then pace() end
	end
	if count == 0 then return nil end
	return { step = G.SHAPE, rows = rows, j0 = lo, j1 = hi, n = count }
end
-- the shape of the points cons all allow (each { x, y, lo, hi }, as G.Region's), within the circle
-- x, y, r that holds them (G.Region's answer); pace as G.Region's
function G.Shape(cons, x, y, r, pace)
	-- paced as it begins too: many small shapes, each under PACE squares, ran on unpaced in a row
	if pace then pace() end
	local S = G.SHAPE
	local i0, j0 = math.floor((x - r) / S), math.floor((y - r) / S)
	local need = math.max(math.floor((x + r) / S) - i0, math.floor((y + r) / S) - j0) + 1
	local size = 1
	while size < need do size = size * 2 end
	-- Children visit the left half before the right half of each row.
	-- Emit final runs directly; these spans are already ordered and disjoint.
	local rows, lo, hi, count, n = {}, nil, nil, 0, 0
	local function add(j, a, b)
		local row = rows[j]
		if not row then
			rows[j] = { a, b }
			if not lo or j < lo then lo = j end
			if not hi or j > hi then hi = j end
		elseif row[#row] + 1 == a then
			row[#row] = b
		else
			row[#row + 1], row[#row + 2] = a, b
		end
		count = count + b - a + 1
	end
	local function go(ci, cj, cs, part)
		if pace then
			-- a quarter of PACE here: each square asked also splits and adds runs (a guard's shape
			-- went 5 ms between two at PACE)
			n = n + 4 * #part
			if n >= PACE then
				n = 0
				pace()
			end
		end
		local t, inner = test(part, ci * S, cj * S, cs * S, pace)
		if t == "out" then return end
		if t == "whole" or cs == 1 then
			for j = cj, cj + cs - 1 do add(j, ci, ci + cs - 1) end
			return
		end
		local h = cs / 2
		go(ci, cj, h, inner)
		go(ci + h, cj, h, inner)
		go(ci, cj + h, h, inner)
		go(ci + h, cj + h, h, inner)
	end
	go(i0, j0, size, cons)
	if count == 0 then return nil end
	return { step = S, rows = rows, j0 = lo, j1 = hi, n = count }
end
-- the shape of the box x0, y0 to x1, y1 (yards): its squares, each wholly or partly in it
function G.BoxShape(x0, y0, x1, y1)
	local S = G.SHAPE
	local c0, c1 = math.floor(x0 / S), math.ceil(x1 / S) - 1
	local j0, j1 = math.floor(y0 / S), math.ceil(y1 / S) - 1
	local rows = {}
	for j = j0, j1 do rows[j] = { c0, c1 } end
	return { step = S, rows = rows, j0 = j0, j1 = j1, n = (c1 - c0 + 1) * (j1 - j0 + 1) }
end
-- The shape of the points within r yards of any of points ({ { x, y }, ... }, yards): every square
-- one of them reaches (each disc's widest reach across a row's band, so no point within r is left
-- out), the discs' rows merged as G.Shape's are; nil with no point. One pass a disc and a row: the
-- places other players' kills put a creature (BookTab's FX.claimPlace), hundreds of points in all.
function G.Discs(points, r)
	local S = G.SHAPE
	local spans = {}
	for _, p in ipairs(points) do
		for j = math.floor((p.y - r) / S), math.floor((p.y + r) / S) do
			local top, bottom = j * S, (j + 1) * S
			local dy = (p.y >= top and p.y <= bottom) and 0 or math.min(math.abs(top - p.y), math.abs(bottom - p.y))
			if dy <= r then
				local half = math.sqrt(r * r - dy * dy)
				local row = spans[j] or {}
				spans[j] = row
				row[#row + 1] = { math.floor((p.x - half) / S), math.floor((p.x + half) / S) }
			end
		end
	end
	local rows, lo, hi, count = {}, nil, nil, 0
	for j, row in pairs(spans) do
		local out = runs(row)
		rows[j] = out
		for k = 1, #out, 2 do count = count + out[k + 1] - out[k] + 1 end
		if not lo or j < lo then lo = j end
		if not hi or j > hi then hi = j end
	end
	if count == 0 then return nil end
	return { step = S, rows = rows, j0 = lo, j1 = hi, n = count }
end
-- whether the point x, y (yards) lies in shape s
function G.InShape(s, x, y)
	local S = s.step
	local row = s.rows[math.floor(y / S)]
	if not row then return false end
	local i = math.floor(x / S)
	for k = 1, #row, 2 do
		if i < row[k] then return false end
		if i <= row[k + 1] then return true end
	end
	return false
end
-- the rows of shape s in order, made once and kept with it
local function order(s)
	if s.order then return s.order end
	local o = {}
	for j in pairs(s.rows) do o[#o + 1] = j end
	table.sort(o)
	s.order = o
	return o
end
-- how far the point x, y (yards) is from shape s: its nearest point's distance (0 inside) and that
-- point. The rows are searched outward from the point's, stopping once no row left could be nearer
-- (a list sorted by a creature's distance asks this of every row it holds)
function G.ShapeNear(s, x, y)
	local S, rows = s.step, s.rows
	local o = order(s)
	local n = #o
	local best, nx, ny = math.huge, nil, nil -- the nearest's distance squared, and where
	-- the first row at or below the point's
	local lo, hi = 1, n
	while lo <= hi do
		local mid = math.floor((lo + hi) / 2)
		if (o[mid] + 1) * S <= y then lo = mid + 1 else hi = mid - 1 end
	end
	local up, down = lo - 1, lo
	while true do
		local gu, gd = math.huge, math.huge
		if up >= 1 then
			gu = y - (o[up] + 1) * S
			if gu < 0 then gu = 0 end
		end
		if down <= n then
			gd = o[down] * S - y
			if gd < 0 then gd = 0 end
		end
		local j, g
		if gu <= gd then
			if gu == math.huge then break end
			j, g, up = o[up], gu, up - 1
		else
			j, g, down = o[down], gd, down + 1
		end
		if g * g >= best then break end
		local cy = y
		if cy < j * S then cy = j * S elseif cy > (j + 1) * S then cy = (j + 1) * S end
		local dy2 = (cy - y) * (cy - y)
		local r = rows[j]
		for k = 1, #r, 2 do
			local a, b = r[k] * S, (r[k + 1] + 1) * S
			local cx = x
			if cx < a then cx = a elseif cx > b then cx = b end
			local d = (cx - x) * (cx - x) + dy2
			if d < best then best, nx, ny = d, cx, cy end
		end
	end
	return math.sqrt(best), nx, ny
end
-- how far the farthest point of shape s is from the point x, y (yards): the farthest point of a
-- set of squares is a corner on its convex hull, made once and kept with the shape
local function cross(ax, ay, bx, by, cx, cy) return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax) end
local function hull(s)
	if s.hull then return s.hull end
	local S, pts = s.step, {}
	for j, r in pairs(s.rows) do
		local a, b = r[1] * S, (r[#r] + 1) * S
		for _, p in ipairs({ { a, j * S }, { a, (j + 1) * S }, { b, j * S }, { b, (j + 1) * S } }) do pts[#pts + 1] = p end
	end
	table.sort(pts, function(p, q) return p[1] < q[1] or (p[1] == q[1] and p[2] < q[2]) end)
	local h = {}
	for pass = 1, 2 do
		local start = #h
		for i = (pass == 1 and 1 or #pts), (pass == 1 and #pts or 1), (pass == 1 and 1 or -1) do
			local p = pts[i]
			while #h >= start + 2 and cross(h[#h - 1][1], h[#h - 1][2], h[#h][1], h[#h][2], p[1], p[2]) <= 0 do h[#h] = nil end
			h[#h + 1] = p
		end
		h[#h] = nil
	end
	s.hull = h
	return h
end
function G.ShapeFar(s, x, y)
	local far = 0
	for _, p in ipairs(hull(s)) do
		local d = (p[1] - x) * (p[1] - x) + (p[2] - y) * (p[2] - y)
		if d > far then far = d end
	end
	return math.sqrt(far)
end
-- the yards box { x0, y0, x1, y1 } round shape s
function G.ShapeBox(s)
	if s.box then return s.box end
	local S, x0, x1 = s.step, nil, nil
	for _, row in pairs(s.rows) do
		if not x0 or row[1] < x0 then x0 = row[1] end
		if not x1 or row[#row] > x1 then x1 = row[#row] end
	end
	s.box = { x0 * S, s.j0 * S, (x1 + 1) * S, (s.j1 + 1) * S }
	return s.box
end
-- whether every square of shape a is one of shape b's
function G.ShapeWithin(a, b)
	for j, row in pairs(a.rows) do
		local other = b.rows[j]
		if not other then return false end
		local k = 1
		for q = 1, #row, 2 do
			while k <= #other and other[k + 1] < row[q] do k = k + 2 end
			if k > #other or other[k] > row[q] or other[k + 1] < row[q + 1] then return false end
		end
	end
	return true
end
-- How many of the shapes hold each square: { step, rows = { [j] = { c0, c1, n, ... } }
-- (runs of one count, apart and in order), top (the most) }; nil with none. pace, when given, is
-- called every PACE runs counted or sorted (a roaming guard's hundreds of patches took 7 to 16 ms
-- at once in the Compendium's solver slice, its rows of hundreds of runs sorted, 2026-12-04)
function G.Heat(shapes, pace)
	local events, S = {}, nil
	local n = 0
	local function paced(k)
		n = n + k
		if pace and n >= PACE then
			n = 0
			pace()
		end
	end
	for _, s in ipairs(shapes) do
		paced(1)
		S = S or s.step
		for j, row in pairs(s.rows) do
			paced(#row)
			local e = events[j]
			if not e then
				e = {}
				events[j] = e
			end
			for k = 1, #row, 2 do
				e[#e + 1] = { row[k], 1 }
				e[#e + 1] = { row[k + 1] + 1, -1 }
			end
		end
	end
	if not S then return nil end
	local rows, top = {}, 0
	for j, e in pairs(events) do
		paced(#e)
		table.sort(e, function(p, q) return p[1] < q[1] end)
		local out, count, k = {}, 0, 1
		while k <= #e do
			local at = e[k][1]
			while k <= #e and e[k][1] == at do
				count = count + e[k][2]
				k = k + 1
			end
			local nextAt = e[k] and e[k][1]
			if count > 0 and nextAt then
				local n = #out
				if n > 0 and out[n] == count and out[n - 1] == at - 1 then
					out[n - 1] = nextAt - 1
				else
					out[n + 1], out[n + 2], out[n + 3] = at, nextAt - 1, count
				end
				if count > top then top = count end
			end
		end
		rows[j] = out
	end
	return { step = S, rows = rows, top = top }
end
-- The squares any of the shapes holds, as one shape (nil with none): a roaming creature's hundreds
-- of patches drawn, measured and walked as the one place they make
function G.Union(shapes, pace)
	local spans, step, lo, hi = {}, nil, nil, nil
	local ops = 0
	for _, s in ipairs(shapes or {}) do
		if s and s.rows then
			step = step or s.step
			for j, row in pairs(s.rows) do
				local list = spans[j]
				if not list then list = {}; spans[j] = list end
				for k = 1, #row, 2 do
					list[#list + 1] = { row[k], row[k + 1] }
					ops = ops + 1
					if pace and ops % 256 == 0 then pace() end
				end
			end
		end
	end
	if not step then return nil end
	local rows, count = {}, 0
	for j, list in pairs(spans) do
		local out = runs(list)
		if #out > 0 then
			rows[j] = out
			for k = 1, #out, 2 do count = count + out[k + 1] - out[k] + 1 end
			if not lo or j < lo then lo = j end
			if not hi or j > hi then hi = j end
		end
		ops = ops + 1
		if pace and ops % 256 == 0 then pace() end
	end
	if count == 0 then return nil end
	return { step = step, rows = rows, j0 = lo, j1 = hi, n = count }
end
-- The edge of shape s as closed lines { { x1, y1, x2, y2, ... }, ... } (yards), round every square
-- of it, never through one (the player, 2026-12-04: the inside and the heat map spilled past an
-- edge drawn through the edge squares' middles): marching squares over the squares' corners, a
-- corner in when a square of s touches it (the edge then runs half a square out along a side, and
-- a corner is cut on the diagonal, not a staircase, a quarter of a square's diagonal (0.35 of a
-- side) clear of the square's own corner), thinned to the points that bend it by more than SIMPLE of a square (Douglas-Peucker: a
-- long curved edge of a thousand steps is a few dozen lines), then rounded once, each corner cut
-- at a quarter of its sides but never more than CUT of a square (Chaikin's corner cutting): each
-- step moves the edge in by at most its own amount, and SIMPLE + CUT is under 0.35, so no square of s
-- is ever cut. Only squares beside a run's end can hold an edge, so the cost is the edge's length,
-- not the shape's area.
local SIMPLE, OUT, CUT, HOLLOW = 0.18, 0.75, 0.15, 0.25
-- the closed line pts (flat x, y, yards) with its corners cut (Chaikin's): a corner that bends the
-- edge outward (convex: the cut moves the edge in) at a quarter of each side but never more than CUT
-- of a square S; one that bends it inward (concave: the cut only moves the edge out, over ground
-- outside the shape) at a quarter of each side but never more than HOLLOW of a square, so a notch
-- or a staircase's step is rounded too (the critic, 2026-12-05: a right-angled notch, stair-steps
-- on diagonals) and every point stays within a square of the shape;
-- concaveOnly: the convex corners left as they are (a second pass, which would cut into a square)
local function rounded(pts, orient, S, concaveOnly)
	local k = #pts / 2
	local function cut(p, len)
		local a, c = (p - 2) % k + 1, p % k + 1
		local ax, ay, cx, cy = pts[2 * a - 1], pts[2 * a], pts[2 * c - 1], pts[2 * c]
		local v = ((cx - ax) * (pts[2 * p] - ay) - (cy - ay) * (pts[2 * p - 1] - ax)) * orient
		if v < 0 then return len > 0 and math.min(0.25, HOLLOW * S / len) or 0.25 end
		if concaveOnly or v == 0 then return 0 end
		return len > 0 and math.min(0.25, CUT * S / len) or 0.25
	end
	local out = {}
	local function put(x, y)
		local n = #out
		if n == 0 or out[n - 1] ~= x or out[n] ~= y then out[n + 1], out[n + 2] = x, y end
	end
	for p = 1, k do
		local q = p % k + 1
		local ax, ay, bx, by = pts[2 * p - 1], pts[2 * p], pts[2 * q - 1], pts[2 * q]
		local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
		local ta, tb = cut(p, len), cut(q, len)
		put(ax + (bx - ax) * ta, ay + (by - ay) * ta)
		put(bx + (ax - bx) * tb, by + (ay - by) * tb)
	end
	if #out >= 4 and out[1] == out[#out - 1] and out[2] == out[#out] then out[#out], out[#out - 1] = nil, nil end
	return out
end
-- the points of pts (flat x, y) from i to j kept by Douglas-Peucker within tol, into keep
local function thin(pts, i, j, keep, orient)
	local ax, ay, bx, by = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
	local dx, dy = bx - ax, by - ay
	local len = math.sqrt(dx * dx + dy * dy)
	local worst, at = 0, nil
	for k = i + 1, j - 1 do
		local px, py = pts[2 * k - 1], pts[2 * k]
		local over
		if len > 0 then
			-- the side of the chord the dropped point lies on: past it outward (the chord then
			-- runs inside the edge) only SIMPLE, inward OUT
			local c = (dx * (py - ay) - dy * (px - ax)) / len
			local v = c * orient
			over = v > 0 and v - OUT * 2 or -v - SIMPLE * 2
		else
			over = math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2) - SIMPLE * 2
		end
		if over > worst then worst, at = over, k end
	end
	if at then
		thin(pts, i, at, keep, orient)
		keep[at] = true
		thin(pts, at, j, keep, orient)
	end
end
local CASES = { -- corners TL 8, TR 4, BR 2, BL 1; edges T, R, B, L
	[1] = { "L", "B" }, [2] = { "B", "R" }, [3] = { "L", "R" }, [4] = { "T", "R" },
	[5] = { "T", "R", "L", "B" }, [6] = { "T", "B" }, [7] = { "T", "L" }, [8] = { "L", "T" },
	[9] = { "T", "B" }, [10] = { "L", "T", "B", "R" }, [11] = { "T", "R" }, [12] = { "L", "R" },
	[13] = { "B", "R" }, [14] = { "L", "B" },
}
-- each edge's middle, in half squares from the square i, j's top left middle
local EDGE = { T = { 2, 1 }, R = { 3, 2 }, B = { 2, 3 }, L = { 1, 2 } }
local function inRow(row, i)
	if not row then return false end
	for k = 1, #row, 2 do
		if i < row[k] then return false end
		if i <= row[k + 1] then return true end
	end
	return false
end
-- a point's key: its half squares, both whole numbers well inside KEY of each other
local KEY = 2 ^ 21
function G.Outline(s, pace)
	if s.outline then return s.outline end
	local S = s.step
	local segs, at = {}, {}
	-- the corners of s's squares (corner i, j at the top left of square i, j): in when one of the
	-- four squares round it is s's. The marching below reads them as it reads squares, its
	-- sample i at half square 2i + 1: a corner is at 2i, so its points sit a half square back
	local corners = {}
	for j, row in pairs(s.rows) do
		for k = 1, #row, 2 do
			for _, cj in ipairs({ j, j + 1 }) do
				local list = corners[cj] or {}
				corners[cj] = list
				list[#list + 1] = { row[k], row[k + 1] + 1 }
			end
		end
	end
	for j, list in pairs(corners) do corners[j] = runs(list) end
	local function point(i, j, e)
		local d = EDGE[e]
		return 2 * i + d[1] - 1, 2 * j + d[2] - 1
	end
	local function hold(k, n)
		local l = at[k]
		if not l then
			at[k] = n
		elseif type(l) == "number" then
			at[k] = { l, n }
		else
			l[#l + 1] = n
		end
	end
	local function link(ax, ay, bx, by)
		local n = #segs + 1
		segs[n] = { ax, ay, bx, by }
		hold(ax * KEY + ay, n)
		hold(bx * KEY + by, n)
	end
	for j = s.j0 - 1, s.j1 + 1 do
		if pace and (j - s.j0) % 16 == 0 then pace() end
		local top, bottom = corners[j], corners[j + 1]
		-- the squares an edge can cross: beside a run's end (an edge across), and over a stretch
		-- where one row is in and the other out (an edge along)
		local cols, ev = {}, {}
		for _, row in ipairs({ top or {}, bottom or {} }) do
			for k = 1, #row, 2 do
				cols[row[k] - 1], cols[row[k + 1]] = true, true
				ev[#ev + 1], ev[#ev + 2] = row[k], row[k + 1] + 1
			end
		end
		table.sort(ev)
		-- the columns covered by exactly one of the two rows
		local k = 1
		while k <= #ev do
			local x = ev[k]
			while k <= #ev and ev[k] == x do k = k + 1 end
			-- from x to the next end, the columns are covered alike: by how many rows, read at x
			local depth = (inRow(top, x) and 1 or 0) + (inRow(bottom, x) and 1 or 0)
			if depth == 1 then
				for i = x - 1, (ev[k] or x + 1) - 1 do cols[i] = true end
			end
		end
		for i in pairs(cols) do
			local c = (inRow(top, i) and 8 or 0) + (inRow(top, i + 1) and 4 or 0)
				+ (inRow(bottom, i + 1) and 2 or 0) + (inRow(bottom, i) and 1 or 0)
			local e = CASES[c]
			if e then
				for q = 1, #e, 2 do
					local ax, ay = point(i, j, e[q])
					local bx, by = point(i, j, e[q + 1])
					link(ax, ay, bx, by)
				end
			end
		end
	end
	-- chain the segments into closed loops
	local used, loops = {}, {}
	for first = 1, #segs do
		if not used[first] then
			used[first] = true
			local sg = segs[first]
			local pts = { sg[1], sg[2], sg[3], sg[4] }
			local cx, cy = sg[3], sg[4]
			while true do
				if pace and #pts % 512 == 0 then pace() end
				local nextSeg
				local l = at[cx * KEY + cy]
				if type(l) == "number" then
					if not used[l] then nextSeg = l end
				elseif l then
					for _, n in ipairs(l) do
						if not used[n] then nextSeg = n break end
					end
				end
				if not nextSeg then break end
				used[nextSeg] = true
				local q = segs[nextSeg]
				if q[1] == cx and q[2] == cy then cx, cy = q[3], q[4] else cx, cy = q[1], q[2] end
				pts[#pts + 1], pts[#pts + 2] = cx, cy
			end
			local m = #pts / 2
			if m > 1 and pts[2 * m - 1] == pts[1] and pts[2 * m] == pts[2] then
				pts[2 * m - 1], pts[2 * m] = nil, nil
			end
			loops[#loops + 1] = pts
		end
	end
	-- which way the shape lies of each loop: a loop round a hole (inside an odd number of the
	-- others) has the shape outside it; with the loop's turn (its signed area), the side of a chord
	-- that is the shape's
	local function within(px, py, pts)
		local n, m = false, #pts / 2
		for q = 1, m do
			local r = q % m + 1
			local ax, ay, bx, by = pts[2 * q - 1], pts[2 * q], pts[2 * r - 1], pts[2 * r]
			if (ay > py) ~= (by > py) and px < ax + (bx - ax) * (py - ay) / (by - ay) then n = not n end
		end
		return n
	end
	local lines = {}
	for li, pts in ipairs(loops) do
		if pace then pace() end
		local m = #pts / 2
		local area = 0
		for q = 1, m do
			local r = q % m + 1
			area = area + pts[2 * q - 1] * pts[2 * r] - pts[2 * r - 1] * pts[2 * q]
		end
		-- a point off the lattice's lines, so never on another loop
		local px, py = pts[1] + 0.25, pts[2] + 0.125
		local hole = false
		for lj, other in ipairs(loops) do
			if lj ~= li and within(px, py, other) then hole = not hole end
			if pace and #other > 512 then pace() end
		end
		local orient = (area > 0 and 1 or -1) * (hole and -1 or 1)
		-- split at the first point and the point farthest from it, each half thinned
		local half, far = 1, -1
		for p = 2, m do
			local d = (pts[2 * p - 1] - pts[1]) ^ 2 + (pts[2 * p] - pts[2]) ^ 2
			if d > far then far, half = d, p end
		end
		local keep = { [1] = true, [half] = true }
		pts[2 * m + 1], pts[2 * m + 2] = pts[1], pts[2]
		thin(pts, 1, half, keep, orient)
		thin(pts, half, m + 1, keep, orient)
		local kept = {}
		for p = 1, m do
			if keep[p] then kept[#kept + 1], kept[#kept + 2] = pts[2 * p - 1] * S / 2, pts[2 * p] * S / 2 end
		end
		if #kept < 6 then
			kept = {}
			for p = 1, 2 * m do kept[p] = pts[p] * S / 2 end
		end
		lines[#lines + 1] = rounded(rounded(kept, orient, S), orient, S, true)
	end
	s.outline = lines
	return lines
end
-- The inside of shape s's edge (G.Outline) as trapezoids { y0, y1, a0, a1, b0, b1 } (yards: from
-- y0 down to y1, the left side from a0 to a1, the right side from b0 to b1), even-odd over every
-- line of it (a line round a hole leaves the hole empty): exactly what the edge holds, each drawn
-- as one texture with its corners moved (SetVertexOffset). Cut at every point's height; a
-- trapezoid whose two sides run on along the same lines past a cut stays one. Made once and kept;
-- pace, when given, called after each line, every 256 of its points and each cut, and through its edge's
-- making (G.Outline: its loops chained, each line made, each hole asked; a roaming creature's took 6 ms
-- at once, and a Silithus creature's 6.2 ms between paces, tools/load_all.py, 2026-12-09).
function G.Fill(s, pace)
	if s.fill then return s.fill end
	local edges, ys = {}, {}
	for _, line in ipairs(G.Outline(s, pace)) do
		if pace then pace() end
		local n = #line / 2
		for q = 1, n do
			if pace and q % 256 == 0 then pace() end
			local r = q % n + 1
			local ax, ay, bx, by = line[2 * q - 1], line[2 * q], line[2 * r - 1], line[2 * r]
			ys[#ys + 1] = ay
			if ay ~= by then
				if ay > by then ax, ay, bx, by = bx, by, ax, ay end
				edges[#edges + 1] = { ax, ay, bx, by }
			end
		end
	end
	table.sort(ys)
	-- the edges by where they begin, swept down: only those spanning a cut's height are looked at
	table.sort(edges, function(p, q) return p[2] < q[2] end)
	local function at(e, y)
		local g = edges[e]
		return g[1] + (g[3] - g[1]) * (y - g[2]) / (g[4] - g[2])
	end
	local out, open, act, live, nextEdge = {}, {}, {}, {}, 1
	for k = 1, #ys - 1 do
		if pace then pace() end
		local y0, y1 = ys[k], ys[k + 1]
		if y1 > y0 then
			while nextEdge <= #edges and edges[nextEdge][2] <= y0 do
				live[#live + 1] = nextEdge
				nextEdge = nextEdge + 1
			end
			local ym, n, kept = (y0 + y1) / 2, 0, 0
			for q = 1, #live do
				local e = live[q]
				if edges[e][4] > y0 then
					kept = kept + 1
					live[kept] = e
					n = n + 1
					act[n] = act[n] or {}
					act[n].e, act[n].x = e, at(e, ym)
				end
			end
			for q = kept + 1, #live do live[q] = nil end
			for q = n + 1, #act do act[q] = nil end
			table.sort(act, function(p, q) return p.x < q.x end)
			local now = {}
			for q = 1, n - 1, 2 do
				local L, R = act[q].e, act[q + 1].e
				local key = L * 65536 + R
				local t = open[key]
				if t then
					t[2], t[4], t[6] = y1, at(L, y1), at(R, y1)
				else
					t = { y0, y1, at(L, y0), at(L, y1), at(R, y0), at(R, y1) }
					out[#out + 1] = t
				end
				now[key] = t
			end
			open = now
		end
	end
	s.fill = out
	return out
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

-- Fold every overlapping tile sample into the displayed cell: best local class (1 ground,
-- 2 water, 3 unreachable), otherwise its first foreign owner (false = no map). Only a
-- local sample can improve the rank, establish stacked levels, or contribute floor patches.
-- Ask for its owner once, at the first overlap where either answer could change the result.
local SAMPLES = "()[\1\2\3]"
function G.Ground(m, top, left, s, x0, y0, cs, C, spread, level, into, floors, own, pause)
	local first, last, east = {}, {}, {}
	for j = 1, C do
		local u = left - y0 - (j - 1) * cs
		first[j], last[j] = span(u - cs, u, m.w)
		east[j] = left - y0 - (j - 0.5) * cs
	end
	local width, best, elsewhere, levels = m.cols, into.best, into.elsewhere, into.levels
	local base, r0, r1, south = -C
	for p in s:gmatch(SAMPLES) do
		if p > base + C then
			pause()
			local i = math.floor((p - 1) / C)
			base = i * C
			local v = top - x0 - i * cs
			r0, r1 = span(v - cs, v, m.h)
			if r0 then r0, r1 = r0 * width, r1 * width end
			south = top - x0 - (i + 0.5) * cs
		end
		local j = p - base
		if r0 and first[j] then
			local v = s:byte(p)
			local high = v ~= 3 and spread:byte(p) > level
			local heights = high and floors and floors[p]
			local known, away = not own
			for row = r0, r1, width do
				for cell = row + first[j], row + last[j] do
					local rank = best[cell]
					if not rank or v < rank or (high and not levels[cell]) or (heights and heights[1]) then
						if not known then away = own(east[j], south); known = true end
						if away == nil then
							if not rank or v < rank then best[cell], elsewhere[cell] = v, nil end
							if high then levels[cell] = true end
						elseif not rank and elsewhere[cell] == nil then
							elsewhere[cell] = away
						end
					end
				end
			end
			if known and away == nil and heights then
				for _, z in ipairs(heights) do
					local patch = { e = east[j], s = south, z = z, r = cs / math.sqrt(2) }
					into.floors = into.floors or {}
					for row = r0, r1, width do
						for cell = row + first[j], row + last[j] do
							local list = into.floors[cell] or {}
							into.floors[cell] = list
							list[#list + 1] = patch
						end
					end
				end
			end
		end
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
local KINDS = { "ground", "water", "unreachable" }
function G.Kind(into, cell)
	return KINDS[into.best[cell]] or (into.elsewhere[cell] ~= nil and "elsewhere") or "none"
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

-- (kept in this file so a /reload loads it: a new file in the .toc needs the game restarted)
do
	-- One shape for "where is it" on the Compendium's creature map (the player, 2026-12-09: the map must
	-- answer where it is and where most of it is, not lay out our evidence; the heat map answers the second).
	-- Made from the place's own drawn ground (B.Drawn: its areas apart and where it may be while it moves,
	-- Places' T.Tiers), never smaller than it: the patrol measures (Sure + Weakly) cannot fall, the shape
	-- only adds its spots' discs, the holes it encloses and, by choice, a closing or others' records.
	-- On row runs (Grid shapes); every step paced. The map's trial looks pick among them (BookMap UI.WHERE).
	-- X.Holes(s, pace): s with every hole (ground outside it wholly enclosed by it) filled, on row runs.
	-- X.Close(s, r, pace): morphological closing by a disc of r squares (gaps under 2r bridged).
	-- X.Extent(placed, others, pace): Union(drawn, spot discs, others' discs), holes filled.
	local G = HarvestChecklist.Grid
	local X = {}
	HarvestChecklist.Extent = X
	local function merge(list)
		table.sort(list, function(a, b) return a[1] < b[1] end)
		local out = {}
		for _, r in ipairs(list) do
			local n = #out
			if n > 0 and r[1] <= out[n] + 1 then
				if r[2] > out[n] then out[n] = r[2] end
			else out[n + 1], out[n + 2] = r[1], r[2] end
		end
		return out
	end
	local function shapeOf(rows, step)
		local lo, hi, n = nil, nil, 0
		for j, row in pairs(rows) do
			if #row == 0 then rows[j] = nil else
				for k = 1, #row, 2 do n = n + row[k + 1] - row[k] + 1 end
				if not lo or j < lo then lo = j end
				if not hi or j > hi then hi = j end
			end
		end
		return n > 0 and { step = step, rows = rows, j0 = lo, j1 = hi, n = n } or nil
	end
	function X.Holes(s, pace)
		-- the gaps between a row's runs; a gap touching the outside (no row above/below overlapping it as
		-- ground, i.e. connected through gaps to a row's outer side or a missing row) is not a hole
		local j0, j1 = s.j0, s.j1
		if not j0 then for j in pairs(s.rows) do j0 = math.min(j0 or j, j); j1 = math.max(j1 or j, j) end end
		local gaps, parent = {}, {}
		local function find(a) while parent[a] ~= a do parent[a] = parent[parent[a]]; a = parent[a] end return a end
		local OUT = "out"; parent[OUT] = OUT
		local function union(a, b) a, b = find(a), find(b); if a ~= b then parent[a] = b end end
		local id = 0
		for j = j0, j1 do
			local row, g = s.rows[j], {}
			if row then
				for k = 2, #row - 1, 2 do
					if row[k + 1] > row[k] + 1 then
						id = id + 1; parent[id] = id
						g[#g + 1] = { row[k] + 1, row[k + 1] - 1, id }
					end
				end
			end
			gaps[j] = g
			-- a row without ground is all outside: any gap next to it is outside (rows j0-1, j1+1 too)
			local up = gaps[j - 1]
			for _, a in ipairs(g) do
				if j == j0 or j == j1 or not s.rows[j - 1] or not s.rows[j + 1] then union(a[3], OUT) end
				if up then
					for _, b in ipairs(up) do if b[1] <= a[2] and a[1] <= b[2] then union(a[3], b[3]) end end
				end
				-- the row above's outside (left of its first run, right of its last) touches this gap
				local ur = s.rows[j - 1]
				if ur and (a[1] < ur[1] or a[2] > ur[#ur]) then union(a[3], OUT) end
				local dr = s.rows[j + 1]
				if dr and (a[1] < dr[1] or a[2] > dr[#dr]) then union(a[3], OUT) end
			end
			if pace then pace() end
		end
		local rows = {}
		for j, row in pairs(s.rows) do
			local list = {}
			for k = 1, #row, 2 do list[#list + 1] = { row[k], row[k + 1] } end
			for _, a in ipairs(gaps[j] or {}) do if find(a[3]) ~= find(OUT) then list[#list + 1] = { a[1], a[2] } end end
			rows[j] = merge(list)
		end
		return shapeOf(rows, s.step)
	end
	local function dilate(rows, r, pace)
		local spans = {}
		local ops = 0
		for j, row in pairs(rows) do
			for dj = -r, r do
				local h = math.floor(math.sqrt(r * r - dj * dj))
				local l = spans[j + dj] or {}; spans[j + dj] = l
				for k = 1, #row, 2 do l[#l + 1] = { row[k] - h, row[k + 1] + h } end
			end
			ops = ops + 1; if pace and ops % 64 == 0 then pace() end
		end
		local out = {}
		for j, l in pairs(spans) do out[j] = merge(l) end
		return out
	end
	function X.Close(s, r, pace)
		local d = dilate(s.rows, r, pace)
		-- erode d by r: the complement of the dilation of d's complement within a padded box
		local lo, hi, a, b
		for j, row in pairs(d) do lo = math.min(lo or j, j); hi = math.max(hi or j, j); a = math.min(a or row[1], row[1]); b = math.max(b or row[#row], row[#row]) end
		lo, hi, a, b = lo - r - 1, hi + r + 1, a - r - 1, b + r + 1
		local comp = {}
		for j = lo, hi do
			local row, c, at = d[j], {}, a
			if row then
				for k = 1, #row, 2 do
					if row[k] > at then c[#c + 1], c[#c + 2] = at, row[k] - 1 end
					at = row[k + 1] + 1
				end
			end
			if at <= b then c[#c + 1], c[#c + 2] = at, b end
			comp[j] = c
		end
		local cd = dilate(comp, r, pace)
		local rows = {}
		for j, row in pairs(d) do
			local cut, out, k = cd[j] or {}, {}, 1
			-- row minus cut
			for q = 1, #row, 2 do
				local x0, x1 = row[q], row[q + 1]
				while k <= #cut and cut[k + 1] < x0 do k = k + 2 end
				local m = k
				while x0 <= x1 do
					if m > #cut or cut[m] > x1 then out[#out + 1], out[#out + 2] = x0, x1; break end
					if cut[m] > x0 then out[#out + 1], out[#out + 2] = x0, cut[m] - 1 end
					x0 = cut[m + 1] + 1; m = m + 2
				end
			end
			rows[j] = out
		end
		-- closing keeps every square of s (the erosion of the dilation holds s; union for safety at the box)
		local u = G.Union({ shapeOf(rows, s.step), s }, pace)
		return u
	end
	function X.Extent(drawn, spots, others, pace)
		local parts = { drawn }
		local sp = {}
		for _, p in ipairs(spots or {}) do parts[#parts + 1] = G.Discs({ p }, math.max(p.r or 0, 6)) end
		if others and #others > 0 then parts[#parts + 1] = G.Discs(others, 35) end
		local u = G.Union(parts, pace)
		return u and X.Holes(u, pace)
	end
	-- each island of s (squares joined edge to edge, run to run) of at least minN squares: the middle of its
	-- top run, { x, y } yards, where the thing's one icon goes
	function X.Tops(s, minN, pace)
		local parent, top, size = {}, {}, {}
		local function find(a) while parent[a] ~= a do parent[a] = parent[parent[a]]; a = parent[a] end return a end
		local prev, id = nil, 0
		for j = s.j0, s.j1 do
			local row, cur = s.rows[j], {}
			if row then
				for k = 1, #row, 2 do
					id = id + 1
					parent[id], size[id], top[id] = id, row[k + 1] - row[k] + 1, { j = j, a = row[k], b = row[k + 1] }
					cur[#cur + 1] = { row[k], row[k + 1], id }
					for _, p in ipairs(prev or {}) do
						if p[1] <= row[k + 1] and row[k] <= p[2] then
							local x, y = find(id), find(p[3])
							if x ~= y then
								-- the root keeps the higher top (the smaller j)
								if top[x].j < top[y].j then x, y = y, x end
								parent[x] = y
								size[y] = size[y] + size[x]
							end
						end
					end
				end
			end
			prev = row and cur or nil
			if pace then pace() end
		end
		local out = {}
		for i = 1, id do
			if parent[i] == i and size[i] >= minN then
				local t = top[i]
				out[#out + 1] = { x = (t.a + t.b + 1) * s.step / 2, y = t.j * s.step }
			end
		end
		return out
	end
end

return G
