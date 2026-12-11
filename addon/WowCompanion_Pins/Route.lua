-- The way on the minimap and the world map: the arrow's planned route (WowCompanion_Nav sets it through
-- the pins capability's route), drawn as lines of our own over each map, never written into Blizzard's
-- (as Pins.lua's pins: one frame of ours over the minimap, one on the world map's canvas).
--   WCPins.Route(lines, marks)  lines { { c (continent), kind ("walk", "flight", "ride", "bearing"), later (a leg after
--     the one under way), from (it begins where the player stands), pts { { x, y }, ... } } } in world yards
--     (x north, y west, as UnitPosition), marks { { c, x, y } } where the way changes (a flight master, a
--     boat's stop); nil lines: none. The first point of a line from the player may be moved by its owner
--     (the point of the way in sight, sliding along it): both maps read it as it is
--   WCPins.RouteStyle(name)     the walks drawn as name (one of WCPins.ROUTE_STYLES: "Line", "Dots", "Dashes",
--     "Glow"), kept in WowCompanionPinsDB.routeStyle; -> the style now
--   WCPins.RouteDot(name)       the dots' size (one of WCPins.ROUTE_DOTS: "Small", "Medium", "Large"; a trial, the
--     player's pick), kept in WowCompanionPinsDB.routeDot; -> the size now
-- Nothing is drawn with a hard edge (the player, 2026-12-10: "I kinda hate the aliasing on all of the options"): a
-- line is a textured Line, as Blizzard's flight paths are (FM_FlightPathDataProvider.xml's _UI-Taxi-Line), its
-- texture's cross-section falling off to nothing over a pixel at each side (RouteLine), drawn that much wider; a dot
-- or mark is a texture with a soft rim (RouteDot), at most four times the size it is drawn (the client makes no
-- mipmaps for our files, so a texture much larger than its place shimmers); none snapped to the pixel grid
-- (SetSnapToPixelGrid, SetTexelSnappingBias, as Blizzard's smooth bars), so a dot flowing along moves smoothly.
-- Each segment is a dark outline under a coloured core: walks gold, flights sky blue, boats and zeppelins
-- sea green, unmapped bearings grey, the legs after the one under way fainter. A walk is drawn in the style
-- chosen: a line; dots, a dark rim under a gold core, evenly spaced along it; dashes; or glowing dots, a soft
-- light added under a small core. Dots and dashes are counted back from the walk's end (so they keep their
-- place as the player walks it) and flow toward the goal at FLOW spacings a second (as Polestar's breadcrumbs do:
-- its RouteStrokes, read 2026-12-10: 4 px dots, 9 apart, a 1 px rim, flowing at the pace of its sparkles); none
-- is drawn within PLAYER_GAP px of the minimap's middle, where the game draws the player. On the minimap (one
-- frame of ours over it, its level + 4, under Pins.lua's pins) a segment is cut at its round edge and drawn
-- only on the player's continent, on every frame anything drawn changes or moves, turned with a rotating
-- minimap as the pins are (WCPins.OnMinimap); on the world map (a frame on its canvas, just under its points
-- of interest) each point is placed on the map shown (C_Map.GetMapPosFromWorldPos) once a map and a way, a
-- segment drawn when both its ends are on it, its width kept on screen as the canvas zooms, drawn again only
-- when the map, the way, the canvas or the player's place on it changes (every frame while it morphs or
-- flows). A draw that throws (a place the game hides) hides the way on that map until one does not.
-- A new way morphs from the one drawn, over MORPH seconds (smoothstep): each line is matched to the one drawn
-- at its place (the same continent, kind and start), both read by their length from their start (the player,
-- for a line from them) as a fraction of the whole, every point of either at its fraction on both, and the
-- two blended; it begins exactly as the last was drawn and ends exactly on the new. Only the drawing moves:
-- the way itself is the arrow's. Nothing a frame draws allocates (the buffers grow only for a longer line).
-- Run a second time (wow-companion dev-load), the way, the layers, their pieces and the frames listening are kept
-- (WC.Kept("Route")), the pieces dressed again and every script set again from the new code.
local COLOURS = { bearing = { 0.75, 0.70, 0.63 }, walk = { 1, 0.82, 0 }, flight = { 0.55, 0.78, 1 }, ride = { 0.45, 0.85, 0.7 } }
local LATER = 0.45 -- the alpha of the legs after the one under way
local MORPH = 0.3 -- seconds a change of the way takes to morph, proposed (2026-12-10): the needle's spring, Arrow.lua's
                  -- SPRING_W 24, settles a turn in about as long
WCPins.ROUTE_STYLES = { "Line", "Dots", "Dashes", "Glow" }
local ART = [[Interface\AddOns\WowCompanion_Pins\Art\]]
local DOT_ART, GLOW_ART, LINE_ART = ART .. "RouteDot-2", ART .. "RouteGlow-2", ART .. "RouteLine-2" -- make_route_art.py's
local SOFT = 1 -- px: the soft edge each side of a line, outside its width
-- the styles' sizes in screen pixels (the world map's kept on screen as its canvas zooms): the dots' size and spacing
-- (DOTS, the player's pick of the trial; Polestar's are 4 and 9), their RIM, dashes DASH on and GAP off, the glow's halo
-- GLOW across round a CORE, all flowing FLOW spacings a second
WCPins.ROUTE_DOTS = { "Small", "Medium", "Large" }
local DOTS = { Small = { 6, 14 }, Medium = { 8, 18 }, Large = { 10, 22 } }
local DOT, SPACING, RIM = 8, 18, 1
local dotName = "Medium"
local DASH, GAP = 7, 5
local GLOW, CORE, GLOW_SPACING = 14, 3, 11
local FLOW = 0.67
local PLAYER_GAP = 9
local K = WC.Kept("Route")
K.route = K.route or { lines = nil, marks = nil, version = 0, morphAt = nil }
local route = K.route
local style = "Line"
local secret = issecretvalue or function() return false end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v == nil or secret(v) then return false end
	end
	return true
end
local function clock() return GetTime and GetTime() or 0 end
-- how far the morph has gone, eased: 1 when none is running
local function eased()
	if not route.morphAt then return 1 end
	local t = (clock() - route.morphAt) / MORPH
	if t >= 1 then return 1 end
	if t <= 0 then return 0 end
	return t * t * (3 - 2 * t)
end

-- Polylines: { x = {}, y = {}, n }, reused; a line's buffers grow, never shrink
local function poly() return { x = {}, y = {}, n = 0 } end
local FA, FB = {}, {}
-- the fractions of a polyline's length at its points into f: -> its length
local function fractions(p, f)
	local x, y, sum = p.x, p.y, 0
	f[1] = 0
	for i = 2, p.n do
		sum = sum + math.sqrt((x[i] - x[i - 1]) ^ 2 + (y[i] - y[i - 1]) ^ 2)
		f[i] = sum
	end
	for i = 2, p.n do f[i] = sum > 0 and f[i] / sum or (i - 1) / (p.n - 1) end
	return sum
end
-- polyline p at fraction t (its fractions f), from point k on (the one at or before t): -> x, y, k
local function at(p, f, t, k)
	while k < p.n and f[k + 1] < t do k = k + 1 end
	if k >= p.n then return p.x[p.n], p.y[p.n], p.n end
	local span = f[k + 1] - f[k]
	local u = span > 0 and (t - f[k]) / span or 0
	return p.x[k] + (p.x[k + 1] - p.x[k]) * u, p.y[k] + (p.y[k + 1] - p.y[k]) * u, k
end
-- a and b blended by e into out: every point of either at its fraction of the length on both
local function blend(a, b, e, out)
	fractions(a, FA)
	fractions(b, FB)
	local i, j, ka, kb, n = 1, 1, 1, 1, 0
	local ox, oy = out.x, out.y
	while i <= a.n or j <= b.n do
		local t
		if j > b.n or i <= a.n and FA[i] <= FB[j] then
			t = FA[i]
			if j <= b.n and FB[j] == t then j = j + 1 end
			i = i + 1
		else
			t = FB[j]
			j = j + 1
		end
		local ax, ay, bx, by
		ax, ay, ka = at(a, FA, t, ka)
		bx, by, kb = at(b, FB, t, kb)
		n = n + 1
		ox[n], oy[n] = ax + (bx - ax) * e, ay + (by - ay) * e
	end
	out.n = n
end
local function copy(from, to)
	for i = 1, from.n do to.x[i], to.y[i] = from.x[i], from.y[i] end
	to.n = from.n
end

-- a surface's lines as drawn: by line, the points drawn (the player's own left out for a line from them), and what
-- the morph began from
local function surface()
	return { shown = {}, old = {}, oldKey = {}, key = {}, tgt = poly(), disp = poly(), a = poly(), b = poly() }
end
-- what a line is matched by in a morph: its continent, kind and start (made once a line)
local keys = setmetatable({}, { __mode = "k" })
local function keyOf(line)
	local k = keys[line]
	if not k then
		k = line.c .. ":" .. line.kind .. ":" .. tostring(line.from or false) .. ":" .. tostring(line.later or false)
		keys[line] = k
	end
	return k
end
-- a new way: each surface's lines as drawn become what the morph begins from
local function morphFrom(s)
	for i, old in pairs(s.old) do old.n, s.oldKey[i] = 0, nil end
	for i, sh in pairs(s.shown) do
		s.old[i], s.shown[i] = sh, s.old[i] or poly()
		s.oldKey[i], s.key[i] = s.key[i], nil
		s.shown[i].n = 0
	end
end
-- line i's points on a surface (tgt: the new way's there, the player's left out), the player's place first when it is
-- from them (px, py), morphed from what was drawn while the morph runs -> the polyline to draw
local function display(s, i, key, e, from, px, py)
	local tgt, disp = s.tgt, s.disp
	local old = s.old[i]
	local o = 0
	if from then disp.x[1], disp.y[1], o = px, py, 1 end
	if e < 1 and old and old.n > 0 and s.oldKey[i] == key then
		-- both from the same start: the old drawn points after it, then the new
		local a, b = s.a, s.b
		a.n = 0
		if from then a.x[1], a.y[1], a.n = px, py, 1 end
		for k = 1, old.n do a.n = a.n + 1 a.x[a.n], a.y[a.n] = old.x[k], old.y[k] end
		b.n = 0
		if from then b.x[1], b.y[1], b.n = px, py, 1 end
		for k = 1, tgt.n do b.n = b.n + 1 b.x[b.n], b.y[b.n] = tgt.x[k], tgt.y[k] end
		blend(a, b, e, disp)
	else
		for k = 1, tgt.n do disp.x[o + k], disp.y[o + k] = tgt.x[k], tgt.y[k] end
		disp.n = o + tgt.n
	end
	-- what was drawn, kept for the next morph (the player's own point left out)
	local sh = s.shown[i]
	if not sh then sh = poly() s.shown[i] = sh end
	local n = 0
	for k = o + 1, disp.n do n = n + 1 sh.x[n], sh.y[n] = disp.x[k], disp.y[k] end
	sh.n = n
	s.key[i] = key
	return disp
end

-- a texture or line of ours: its art, placed off the pixel grid
local function dress(t, art)
	t:SetTexture(art)
	t:SetSnapToPixelGrid(false)
	t:SetTexelSnappingBias(0)
end
-- a pool of segments (outline and core), dots (rim, or glow, under a core) and marks on a frame; given the pool kept
-- from this file's last run, its pieces dressed again
local function pool(frame, p)
	p = p or { frame = frame, segs = {}, marks = {}, dots = {} }
	local function dressSeg(s)
		dress(s.edge, LINE_ART)
		dress(s.core, LINE_ART)
		s.edge:SetVertexColor(0, 0, 0, 0.75)
	end
	local function dressDot(d)
		dress(d.under, DOT_ART)
		dress(d.core, DOT_ART)
	end
	local function dressMark(m)
		dress(m.edge, DOT_ART)
		dress(m.dot, DOT_ART)
		m.edge:SetVertexColor(0, 0, 0, 0.8)
	end
	for _, s in ipairs(p.segs) do dressSeg(s) end
	for _, d in ipairs(p.dots) do dressDot(d) end
	for _, m in ipairs(p.marks) do dressMark(m) end
	function p.seg(i)
		local s = p.segs[i]
		if not s then
			s = { edge = frame:CreateLine(nil, "ARTWORK", nil, 0), core = frame:CreateLine(nil, "ARTWORK", nil, 1) }
			dressSeg(s)
			p.segs[i] = s
		end
		return s
	end
	function p.dot(i)
		local d = p.dots[i]
		if not d then
			d = { under = frame:CreateTexture(nil, "ARTWORK", nil, 2), core = frame:CreateTexture(nil, "ARTWORK", nil, 3) }
			dressDot(d)
			p.dots[i] = d
		end
		return d
	end
	function p.mark(i)
		local m = p.marks[i]
		if not m then
			m = { edge = frame:CreateTexture(nil, "OVERLAY", nil, 0), dot = frame:CreateTexture(nil, "OVERLAY", nil, 1) }
			dressMark(m)
			p.marks[i] = m
		end
		return m
	end
	function p.hideFrom(n, k, d)
		for i = n, #p.segs do p.segs[i].edge:Hide() p.segs[i].core:Hide() end
		for i = k, #p.marks do p.marks[i].edge:Hide() p.marks[i].dot:Hide() end
		for i = d or 1, #p.dots do p.dots[i].under:Hide() p.dots[i].core:Hide() end
	end
	return p
end

local function drawSeg(p, i, line, x0, y0, x1, y1, point, width)
	local s = p.seg(i)
	local c = COLOURS[line.kind] or COLOURS.walk
	s.core:SetVertexColor(c[1], c[2], c[3], line.later and LATER or 1)
	s.edge:SetAlpha(line.later and LATER or 1)
	s.edge:SetStartPoint(point, p.frame, x0, y0)
	s.edge:SetEndPoint(point, p.frame, x1, y1)
	s.core:SetStartPoint(point, p.frame, x0, y0)
	s.core:SetEndPoint(point, p.frame, x1, y1)
	-- (each a pixel wider each side, where its texture falls off to nothing)
	s.edge:SetThickness(width + 2 + 2 * SOFT)
	s.core:SetThickness(width + 2 * SOFT)
	s.edge:Show()
	s.core:Show()
end

-- a dot of the style at x, y: a dark rim under a gold core, or a soft light added under a small one
local function drawDot(p, i, line, x, y, point, k)
	local d = p.dot(i)
	local c = COLOURS[line.kind] or COLOURS.walk
	local a = line.later and LATER or 1
	local glow = style == "Glow"
	d.under:SetTexture(glow and GLOW_ART or DOT_ART)
	d.under:SetBlendMode(glow and "ADD" or "BLEND")
	if glow then d.under:SetVertexColor(c[1], c[2], c[3], 0.8 * a) else d.under:SetVertexColor(0, 0, 0, 0.75 * a) end
	local under, core = (glow and GLOW or DOT + 2 * RIM) * k + 2 * SOFT, (glow and CORE or DOT) * k + 2 * SOFT
	d.under:SetSize(under, under)
	d.under:ClearAllPoints()
	d.under:SetPoint("CENTER", p.frame, point, x, y)
	d.core:SetVertexColor(c[1], c[2], c[3], a)
	d.core:SetSize(core, core)
	d.core:ClearAllPoints()
	d.core:SetPoint("CENTER", p.frame, point, x, y)
	d.under:Show()
	d.core:Show()
end

local function drawMark(p, k, point, x, y, size)
	local m = p.mark(k)
	m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", p.frame, point, x, y)
	m.edge:ClearAllPoints(); m.edge:SetPoint("CENTER", m.dot, "CENTER")
	m.dot:SetSize(size + 2 * SOFT, size + 2 * SOFT)
	m.edge:SetSize(size + 4 + 2 * SOFT, size + 4 + 2 * SOFT)
	m.dot:SetVertexColor(1, 1, 1, 1)
	m.dot:Show()
	m.edge:Show()
end

-- the part of segment (ax, ay)-(bx, by) inside the circle of radius r round 0: its ends, or nil
function WCPins.Clip(ax, ay, bx, by, r)
	local dx, dy = bx - ax, by - ay
	local a = dx * dx + dy * dy
	local c = ax * ax + ay * ay - r * r
	if a == 0 then
		if c <= 0 then return ax, ay, bx, by end
		return nil
	end
	local b = 2 * (ax * dx + ay * dy)
	local disc = b * b - 4 * a * c
	if disc < 0 then return nil end
	local q = math.sqrt(disc)
	local t0, t1 = math.max(0, (-b - q) / (2 * a)), math.min(1, (-b + q) / (2 * a))
	if t0 >= t1 then return nil end
	return ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy
end

-- A polyline drawn in screen pixels (q: x, y as the surface draws, y up), the style's for a walk: each segment kept
-- where keep(x0, y0, x1, y1) returns its part (the minimap's edge), each dot where inside(x, y); k scales the
-- style's sizes (the world map's zoom), width the line's. -> the segments and dots drawn, counted on from n and d
local FLOWING = { Dots = true, Dashes = true, Glow = true }
local function drawLine(p, line, q, point, width, k, keep, inside, n, d)
	local walk = line.kind == "walk" and FLOWING[style]
	if not walk then
		for j = 2, q.n do
			local x0, y0, x1, y1 = keep(q.x[j - 1], q.y[j - 1], q.x[j], q.y[j])
			if x0 then
				n = n + 1
				drawSeg(p, n, line, x0, y0, x1, y1, point, width)
			end
		end
		return n, d
	end
	-- counted back from the end, flowing toward it: the first mark's distance from the end, then every spacing
	local spacing = (style == "Glow" and GLOW_SPACING or style == "Dashes" and DASH + GAP or SPACING) * k
	local length = 0
	for j = 2, q.n do length = length + math.sqrt((q.x[j] - q.x[j - 1]) ^ 2 + (q.y[j] - q.y[j - 1]) ^ 2) end
	local phase = (clock() * FLOW * spacing) % spacing
	local j, left = q.n, 0 -- walking back: the segment ending at point j, and the length from the end to point j
	local back = spacing - phase
	while back <= length and j > 1 do
		local sx, sy = q.x[j] - q.x[j - 1], q.y[j] - q.y[j - 1]
		local seg = math.sqrt(sx * sx + sy * sy)
		while j > 1 and back > left + seg do
			left = left + seg
			j = j - 1
			if j > 1 then
				sx, sy = q.x[j] - q.x[j - 1], q.y[j] - q.y[j - 1]
				seg = math.sqrt(sx * sx + sy * sy)
			end
		end
		if j <= 1 then break end
		local u = seg > 0 and (back - left) / seg or 0
		local x, y = q.x[j] - sx * u, q.y[j] - sy * u
		if style == "Dashes" then
			-- a dash from here back DASH more, a piece on each segment it lies over (round a corner too)
			local from, to = back, back + DASH * k
			local jj, lj, dx, dy, dl = j, left, sx, sy, seg
			while jj > 1 and from < to do
				local a0, a1 = from - lj, math.min(to - lj, dl)
				if a1 > a0 and dl > 0 then
					local x0, y0, x1, y1 = keep(q.x[jj] - dx * a0 / dl, q.y[jj] - dy * a0 / dl, q.x[jj] - dx * a1 / dl, q.y[jj] - dy * a1 / dl)
					if x0 then
						n = n + 1
						drawSeg(p, n, line, x0, y0, x1, y1, point, width)
					end
				end
				from, lj, jj = lj + dl, lj + dl, jj - 1
				if jj > 1 then
					dx, dy = q.x[jj] - q.x[jj - 1], q.y[jj] - q.y[jj - 1]
					dl = math.sqrt(dx * dx + dy * dy)
				end
			end
		elseif inside(x, y) then
			d = d + 1
			drawDot(p, d, line, x, y, point, k)
		end
		back = back + spacing
	end
	return n, d
end
-- whether a style moves by itself (drawn every frame)
local function flowing() return FLOWING[style] end

-- The minimap
do
	local layer, p, drawn = K.miniLayer, K.miniLayer and pool(K.miniLayer, K.miniPool), nil
	local NOMARKS = {}
	local s = surface()
	local q = poly()
	local half, rr = 0, 0
	local function keep(ax, ay, bx, by) return WCPins.Clip(ax, ay, bx, by, rr) end
	local function inside(x, y)
		local d2 = x * x + y * y
		return d2 <= (rr - DOT) * (rr - DOT) and d2 >= PLAYER_GAP * PLAYER_GAP
	end
	local function draw()
		local lines = route.lines
		if not lines then p.hideFrom(1, 1); drawn = nil; return end
		if Minimap.IsVisible and not Minimap:IsVisible() then drawn = nil; return end
		local pn, pw, _, hc = UnitPosition("player")
		local yards = C_Minimap and C_Minimap.GetViewRadius and C_Minimap.GetViewRadius()
		half = Minimap:GetWidth() / 2
		if not (known(pn, pw, hc) and yards and yards > 0 and half > 0) then p.hideFrom(1, 1); drawn = nil; return end
		local scale = half / yards
		-- (a turning minimap with no facing to turn by shows no way, never one unturned)
		local rotate = GetCVar("rotateMinimap") == "1"
		local facing = 0
		if rotate then
			facing = GetPlayerFacing()
			if not known(facing) then p.hideFrom(1, 1); drawn = nil; return end
		end
		local e = eased()
		local l1 = lines[1]
		local l1from = l1 and l1.from or false
		local p1 = l1 and l1.pts and l1.pts[1]
		local fx, fy = p1 and p1.x, p1 and p1.y
		if e >= 1 and not flowing() and drawn and drawn.e == 1 and drawn.version == route.version and drawn.pn == pn and drawn.pw == pw
			and drawn.hc == hc and drawn.yards == yards and drawn.half == half and drawn.rotate == rotate
			and drawn.facing == facing and drawn.fx == fx and drawn.fy == fy and drawn.l1from == l1from then return end
		drawn = drawn or {}
		drawn.version, drawn.pn, drawn.pw, drawn.hc = route.version, pn, pw, hc
		drawn.yards, drawn.half, drawn.rotate, drawn.facing = yards, half, rotate, facing
		drawn.fx, drawn.fy, drawn.l1from, drawn.e = fx, fy, l1from, e
		local on = WCPins.OnMinimap
		rr = half - 2
		local n, k, d = 0, 0, 0
		for i, line in ipairs(lines) do
			if line.c == hc then
				-- the line's points, in world yards (the player's own first when from them), as the morph has them
				local tgt = s.tgt
				for j, pt in ipairs(line.pts) do tgt.x[j], tgt.y[j] = pt.x, pt.y end
				tgt.n = #line.pts
				local w = display(s, i, keyOf(line), e, line.from, pn, pw)
				for j = 1, w.n do q.x[j], q.y[j] = on(w.x[j], w.y[j], pn, pw, scale, rotate, facing) end
				q.n = w.n
				n, d = drawLine(p, line, q, "CENTER", 3, 0.8, keep, inside, n, d)
			end
		end
		for _, m in ipairs(route.marks or NOMARKS) do
			if m.c == hc then
				local x, y = on(m.x, m.y, pn, pw, scale, rotate, facing)
				if x * x + y * y <= (rr - 4) * (rr - 4) then
					k = k + 1
					drawMark(p, k, "CENTER", x, y, 7)
				end
			end
		end
		p.hideFrom(n + 1, k + 1, d + 1)
	end
	local function tick()
		local ok, err = pcall(draw)
		WCPins.routeError = not ok and tostring(err) or nil
		if not ok then p.hideFrom(1, 1); drawn = nil end
	end
	-- a new way (or none) drawn at once, then on dirty frames while there is one
	function route.minimap(fresh)
		drawn = nil
		if fresh then morphFrom(s) end
		if not layer then return end
		if not route.lines then
			layer:SetScript("OnUpdate", nil)
			p.hideFrom(1, 1)
			return
		end
		tick()
		layer:SetScript("OnUpdate", tick)
	end
	-- the layer made once, at login, with no parent and parented after (WC.ChildFrame: a frame made with
	-- one runs SmartNavigation's hook)
	local function login()
		if not layer then
			if not Minimap then return end
			layer = WC.ChildFrame("Frame", Minimap, true)
			layer:SetAllPoints(Minimap)
			layer:SetFrameLevel(Minimap:GetFrameLevel() + 4)
			p = pool(layer)
			K.miniLayer, K.miniPool = layer, p
		end
		WCPins.RouteDot(WowCompanionPinsDB and WowCompanionPinsDB.routeDot or dotName)
		WCPins.RouteStyle(WowCompanionPinsDB and WowCompanionPinsDB.routeStyle or style)
		route.minimap()
	end
	K.miniEvents = K.miniEvents or CreateFrame("Frame")
	K.miniEvents:RegisterEvent("PLAYER_LOGIN")
	K.miniEvents:SetScript("OnEvent", login)
	-- (run again: the kept layer's script and style from this run's code)
	if layer then login() end
end

-- The world map
do
	local layer, p, placed = K.worldLayer, K.worldLayer and pool(K.worldLayer, K.worldPool), nil
	local s = surface()
	local q = poly()
	local W, H = 0, 0
	local function place(cont, x, y, shown)
		local ok, mapID, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(x, y), shown)
		if not (ok and pos and mapID == shown) then return nil end
		return pos:GetXY()
	end
	local function keep(ax, ay, bx, by) return ax, ay, bx, by end
	local function inside() return true end
	local drawn -- what the segments were drawn for: { placed, w, h, scale, player's place }
	local here -- the player's place on the map shown, placed once a place and a map: { n, w, c, map, x, y }
	local function draw()
		local map = WorldMapFrame
		local lines = route.lines
		if not (map and map:IsShown() and lines) then
			p.hideFrom(1, 1)
			drawn = nil
			return
		end
		local shown = map:GetMapID()
		-- each point placed once a map and a way; unchanged later legs and marks keep their map projections
		if not placed or placed.map ~= shown or placed.version ~= route.version then
			local prevLines = placed and placed.map == shown and placed.byLine or nil
			local prevMarks = placed and placed.map == shown and placed.byMarks or nil
			placed = { map = shown, version = route.version, lines = {}, marks = {}, byLine = {}, byMarks = {} }
			for i, line in ipairs(lines) do
				local list = line.later and prevLines and prevLines[line]
				if not list then
					list = {}
					for j, pt in ipairs(line.pts) do
						local x, y = place(line.c, pt.x, pt.y, shown)
						list[j] = x and { x, y } or false
					end
					if line.pts[1] then list.x, list.y = line.pts[1].x, line.pts[1].y end
				end
				list.from = line.from or false
				if line.later then placed.byLine[line] = list end
				placed.lines[i] = list
			end
			if route.marks and prevMarks and prevMarks[route.marks] then
				placed.marks = prevMarks[route.marks]
				placed.byMarks[route.marks] = placed.marks
			else
				for i, m in ipairs(route.marks or {}) do
					local x, y = place(m.c, m.x, m.y, shown)
					placed.marks[i] = x and { x, y } or false
				end
				if route.marks then placed.byMarks[route.marks] = placed.marks end
			end
		end
		-- a line from the player: its first point where its owner has it now, and whether it is attached
		for i, line in ipairs(lines) do
			local list = placed.lines[i]
			local fromNow = line.from or false
			if list.from ~= fromNow then
				list.from = fromNow
				drawn = nil
			end
			local pt = line.from and line.pts[1]
			if pt and (list.x ~= pt.x or list.y ~= pt.y) then
				list.x, list.y = pt.x, pt.y
				local x, y = place(line.c, pt.x, pt.y, shown)
				list[1] = x and { x, y } or false
				drawn = nil
			end
		end
		local canvas = map:GetCanvas()
		local w, h = canvas:GetWidth(), canvas:GetHeight()
		local scale = map.GetCanvasScale and map:GetCanvasScale() or 1
		if not scale or scale <= 0 then scale = 1 end
		-- the player's place, where a line from them begins
		local pn, pw, _, hc = UnitPosition("player")
		if not known(pn, pw, hc) then pn, pw, hc = nil, nil, nil end
		here = here or {}
		if here.n ~= pn or here.w ~= pw or here.c ~= hc or here.map ~= shown then
			here.n, here.w, here.c, here.map, here.x, here.y = pn, pw, hc, shown, nil, nil
			if pn then here.x, here.y = place(hc, pn, pw, shown) end
		end
		local px, py = here.x, here.y
		local e = eased()
		if e >= 1 and not flowing() and drawn and drawn.e == 1 and drawn.placed == placed and drawn.w == w and drawn.h == h
			and drawn.scale == scale and drawn.px == px and drawn.py == py then return end
		drawn = drawn or {}
		drawn.placed, drawn.w, drawn.h, drawn.scale, drawn.px, drawn.py, drawn.e = placed, w, h, scale, px, py, e
		W, H = w, h
		local n, k, d = 0, 0, 0
		for i, line in ipairs(lines) do
			local list = placed.lines[i]
			local from = line.from and px and line.c == hc and list[1]
			-- the line's points on the map (a run cut where one is off it), the player's place first when from them
			local tgt, whole = s.tgt, true
			for j = 1, #list do
				if list[j] then tgt.x[j], tgt.y[j] = list[j][1], list[j][2] else whole = false break end
			end
			if whole then
				tgt.n = #list
				local disp = display(s, i, keyOf(line), e, from, px, py)
				for j = 1, disp.n do q.x[j], q.y[j] = disp.x[j] * w, -disp.y[j] * h end
				q.n = disp.n
				n, d = drawLine(p, line, q, "TOPLEFT", 4 / scale, 1 / scale, keep, inside, n, d)
			else
				-- (part of it off the map shown: drawn where both ends of a segment are on it, as it is)
				s.shown[i], s.key[i] = nil, nil
				if from then
					n = n + 1
					drawSeg(p, n, line, px * w, -py * h, list[1][1] * w, -list[1][2] * h, "TOPLEFT", 4 / scale)
				end
				for j = 2, #list do
					local a, b = list[j - 1], list[j]
					if a and b then
						n = n + 1
						drawSeg(p, n, line, a[1] * w, -a[2] * h, b[1] * w, -b[2] * h, "TOPLEFT", 4 / scale)
					end
				end
			end
		end
		for _, m in ipairs(placed.marks) do
			if m then
				k = k + 1
				drawMark(p, k, "TOPLEFT", m[1] * w, -m[2] * h, 9 / scale)
			end
		end
		p.hideFrom(n + 1, k + 1, d + 1)
	end
	local function attach()
		if not layer then
			if not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
			local canvas = WorldMapFrame:GetCanvas()
			layer = WC.ChildFrame("Frame", canvas, true)
			layer:SetAllPoints(canvas)
			p = pool(layer)
			K.worldLayer, K.worldPool = layer, p
		end
		local elapsed = 0
		-- the map opened, or a new way: drawn at the next frame, not a tenth of a second on (and every frame while the
		-- way morphs or its style flows)
		function route.world(fresh)
			if fresh then morphFrom(s) end
			elapsed = 0.1
		end
		layer:SetScript("OnShow", route.world)
		layer:SetScript("OnUpdate", function(_, dt)
			elapsed = elapsed + dt
			if elapsed < 0.1 and not (drawn and drawn.e < 1 or flowing() and route.lines) then return end
			elapsed = 0
			-- above the map's art and fog, below its points of interest (as Pins.lua's pins)
			local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
			local start = levels and levels:GetFrameLevelStart("PIN_FRAME_LEVEL_AREA_POI")
			if start and layer:GetFrameLevel() ~= start - 1 then layer:SetFrameLevel(start - 1) end
			local ok, err = pcall(draw)
			WCPins.routeMapError = not ok and tostring(err) or nil
			if not ok then
				p.hideFrom(1, 1)
				drawn = nil
			end
		end)
	end
	K.worldEvents = K.worldEvents or CreateFrame("Frame")
	K.worldEvents:RegisterEvent("PLAYER_LOGIN")
	K.worldEvents:RegisterEvent("ADDON_LOADED")
	K.worldEvents:SetScript("OnEvent", function(_, event, name)
		if event == "PLAYER_LOGIN" or name == "Blizzard_WorldMap" then attach() end
	end)
	-- (run again: the kept layer's scripts from this run's code)
	if layer then attach() end
end

function WCPins.Route(lines, marks)
	local had = route.lines
	route.lines = lines and #lines > 0 and lines or nil
	route.marks = route.lines and marks or nil
	route.version = route.version + 1
	-- a way drawn and another to draw: the new morphs from it
	local fresh = had and route.lines and true or false
	route.morphAt = fresh and clock() or nil
	route.minimap(fresh)
	if route.world then route.world(fresh) end
	return true
end

function WCPins.RouteDot(name)
	local size = DOTS[name]
	if size then
		dotName, DOT, SPACING = name, size[1], size[2]
		if WowCompanionPinsDB then WowCompanionPinsDB.routeDot = name end
		if route.lines then
			route.minimap()
			if route.world then route.world() end
		end
	end
	return dotName
end

function WCPins.RouteStyle(name)
	for _, s in ipairs(WCPins.ROUTE_STYLES) do
		if s == name then
			style = name
			if WowCompanionPinsDB then WowCompanionPinsDB.routeStyle = name end
			if route.lines then
				route.minimap()
				if route.world then route.world() end
			end
		end
	end
	return style
end
