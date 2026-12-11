-- Compendium map canvas: camera easing (E), pin/shape/heat geometry (laid),
-- fog-of-war renderer (FOG_FILE), and pointer hover/click/zoom/pan (MP).
local C = HarvestChecklist
local Src = C.Sources
if not (Src.Companion() and Src.Companion().AddTab) then return end

local bs = C.BookState
local B, T, G, R = C.Book, C.Places, C.Grid, C.Game
local S = WC.Style
local FX, P, L, M, UI, nav = bs.FX, bs.P, bs.L, bs.M, bs.UI, bs.nav
local ART, heats = bs.ART, bs.heats
local keyOf, spent, pace, prepare, heatOf = bs.keyOf, bs.spent, bs.pace, bs.prepare, bs.heatOf
local best, nameOf, zoneName, lastMap, player, yards, join = bs.best, bs.nameOf, bs.zoneName, bs.lastMap, bs.player, bs.yards, bs.join
local entryAtlas = bs.entryAtlas

local MARGIN = 0.2      -- the preview's map frames its thing and the player with a fifth of margin
local PIN, DIM_PIN, ARROW = 16, C.MapArt.LOOK.dimSize, C.MapArt.LOOK.arrow -- the maps' one palette (MapArt.lua)

local LOOK = C.MapArt.LOOK -- the maps' one palette: a place's inside and edge, the heat map
local G = C.Grid
-- each kind's pin, the map's own icons (Blizzard's atlases)


local E = bs.E or { EASE = 0.09, FADE = 0.15, frame = CreateFrame("Frame"), marks = {} }
local pins, shadows = bs.pins or {}, bs.shadows or {}
local function texture(pool, i, layer, sub)
	local t = pool[i]
	if not t then
		t = UI.marks:CreateTexture(nil, layer or "ARTWORK", nil, sub)
		pool[i] = t
	end
	t:Show()
	return t
end
local function hideFrom(pool, n) for i = n + 1, #pool do pool[i]:Hide() end end
-- which pins are shown now (a pin and its shadow show and hide together): a frame of the camera's
-- ease only moves each pin in view, its shadow anchored to it once when laid, and shows or hides
-- only those crossing the view's edge (each pin and shadow anchored again and shown every frame
-- was most of an ease frame's 18 ms on the Map, book_replay, 2026-12-05)
UI.pinShown = UI.pinShown or {}

local function drawArrow()
	local on = UI.shownOn
	local pmap, ppx, ppy = player()
	if not (on and pmap == on.map and ppx) then return UI.arrow:Hide() end
	UI.arrow:ClearAllPoints()
	UI.arrow:SetPoint("CENTER", UI.canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	UI.arrow:SetRotation(R.Facing() or 0)
	UI.arrow:Show()
end

local function noMap()
	UI.mini:Hide()
	UI.shownOn, E.cur, E.target, E.scale, E.easing, E.sub = nil, nil, nil, nil, false, nil
	E.frame:SetScript("OnUpdate", nil)
	E.marks = {}
	hideFrom(pins, 0)
	hideFrom(shadows, 0)
	UI.pinShown = {}
	E.shapes = {}
	E.heatKey, E.drawn, E.weak = nil, nil, nil
	E.fused, E.fusedDim, E.fusedEdge = nil, nil, nil
	UI.layShapes()
	if UI.ring then UI.ring:Hide() end
	UI.arrow:Hide()
end

-- the canvas and the art at framing s; true when its scale changed (the marks are then placed again)
function E.apply(s)
	local m, layer, VW, VH = s.m, s.layer, s.VW, s.VH
	local scale = s.px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	local rescaled = scale ~= E.scale
	if rescaled then
		E.scale = scale
		UI.canvas:SetSize(CW, CH)
		UI.art:Layout(scale)
	end
	local ox, oy = VW / 2 - s.cx / m.w * CW, VH / 2 - s.cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	UI.canvas:ClearAllPoints()
	UI.canvas:SetPoint("TOPLEFT", UI.view, "TOPLEFT", ox, -oy)
	UI.ox, UI.oy = ox, oy
	UI.art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	UI.shownOn = { map = s.map, m = m, CW = CW, CH = CH }
	return rescaled
end
local placeMarks
function E.step(_, dt)
	if E.fading then
		E.fading = E.fading + math.max(dt, 0)
		UI.canvas:SetAlpha(math.min(1, E.fading / E.FADE))
		if E.fading >= E.FADE then E.fading = nil end
	end
	if not (E.cur and E.target) then
		if not E.fading then E.frame:SetScript("OnUpdate", nil) end
		return
	end
	local k = 1 - math.exp(-math.max(dt, 0) / E.EASE)
	E.cur.cx = E.cur.cx + (E.target.cx - E.cur.cx) * k
	E.cur.cy = E.cur.cy + (E.target.cy - E.cur.cy) * k
	E.cur.px = E.cur.px * (E.target.px / E.cur.px) ^ k
	local settled = math.abs(E.target.cx - E.cur.cx) * E.cur.px < 0.5 and math.abs(E.target.cy - E.cur.cy) * E.cur.px < 0.5
		and math.abs(E.target.px / E.cur.px - 1) * math.max(E.cur.VW, E.cur.VH) < 0.5
	if settled then
		E.cur.cx, E.cur.cy, E.cur.px = E.target.cx, E.target.cy, E.target.px
		if not E.fading then E.frame:SetScript("OnUpdate", nil) end
	end
	-- mid-ease the fog and the shapes are only scaled, at any scale; laid again as it settles
	E.easing = not settled
	E.apply(E.cur)
	if UI.fogMap then UI.drawFog() end
	placeMarks()
	drawArrow()
	-- the chosen pin's ring pulses once as the camera arrives
	if settled and UI.ring and UI.ring:IsShown() and UI.ring.pulse then UI.ring.pulse:Play() end
end
C.BookEase = { frame = E.frame, framing = function() return E.cur, E.target end, sub = function() return E.sub end } -- the window test steps it and reads what it frames

-- the view of map framing box (yards: x0, y0, x1, y1, or nil for the whole map): the box with a
-- fifth of margin, never closer than the art's own pixels, never wider than the whole map; eased to
-- from the framing shown on the same map and size, else shown at once (the art fading in)
function E.fit(m, layer, w, h)
	return math.min(w / m.w, h / (m.w * layer.layerHeight / layer.layerWidth))
end
-- Scale that covers the viewport completely (no bare-stone letterboxing and no distortion)
function E.cover(m, layer, w, h)
	return math.max(w / m.w, h / (m.w * layer.layerHeight / layer.layerWidth))
end
function E.bound(cx, cy, px, m, layer, w, h)
	local function keep(c, span, extent)
		local half = span / 2
		return span >= extent and extent / 2 or math.max(half, math.min(extent - half, c))
	end
	return keep(cx, w / px, m.w), keep(cy, h / px * m.h * layer.layerWidth / (m.w * layer.layerHeight), m.h)
end
local function frame(map, box)
	local m = C.Map(map)
	local VW, VH = UI.mini:GetWidth(), UI.mini:GetHeight()
	if not m or VW < 10 or VH < 10 then return nil end
	local sameMap = E.cur and E.cur.map == map
	local layer = sameMap and UI.art.layer or UI.art:Draw(map)
	if not layer then return nil end
	if not sameMap then
		E.scale = nil
		UI.art:Shade()
	end
	local least = VW * m.w / layer.layerWidth
	local whole = E.fit(m, layer, VW, VH)
	local cx, cy, span
	if box then
		local bw, bh = box[3] - box[1], box[4] - box[2]
		cx, cy = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
		span = math.max(least, bw * (1 + 2 * MARGIN), bh * (1 + 2 * MARGIN) * VW / VH)
	else
		cx, cy, span = m.w / 2, m.h / 2, m.w
	end
	local ent = nav:Top()
	local taller = VH > VW * layer.layerHeight / layer.layerWidth
	local floorScale = (ent.place.kind ~= "map" and box ~= nil and taller) and E.cover(m, layer, VW, VH) or whole
	local px = math.max(floorScale, VW / span)
	local camera = ent.place.kind == "map" and ent.camera
	if camera then cx, cy, px = camera.x, camera.y, math.max(whole, camera.px) end
	cx, cy = E.bound(cx, cy, px, m, layer, VW, VH)
	E.target = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = px }
	if camera and E.cur and sameMap then
		E.cur = E.target
	elseif E.cur and sameMap and E.cur.VW == VW and E.cur.layer == layer then
		E.cur.VH = VH
		E.frame:SetScript("OnUpdate", E.step)
	else
		E.cur = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = E.target.px }
		if not sameMap then
			E.fading = 0
			UI.canvas:SetAlpha(0)
			E.frame:SetScript("OnUpdate", E.step)
		end
	end
	E.easing = E.cur.cx ~= E.target.cx or E.cur.cy ~= E.target.cy or E.cur.px ~= E.target.px
	E.apply(E.cur)
	return UI.shownOn
end

-- the marks at the framing shown: each pin its icon over its own soft shadow (no plate behind it,
-- the player, 2026-12-04); the chosen one larger with a gold ring. A set of marks is laid once (its
-- icons, sizes, colours: E.laid) and each frame of the camera's ease only moves them (the Map's
-- hundred pins were laid anew every frame of an ease, 2026-12-04); one out of view is hidden.
placeMarks = function()
	local f = UI.shownOn
	if not f then return end
	local m = f.m
	UI.scaleShapes(f.CW / m.w)
	local marks = E.marks
	if E.laid ~= marks then
		E.laid = marks
		-- each pin set only where its look differs from the one laid at its place last (the cursor
		-- moving down a list changes the lit pins at the end, never the set's)
		for i, k in ipairs(marks) do
			local size = k.lit and PIN * 1.3 or DIM_PIN
			k.size = size
			local look = ("%s|%s|%s|%s"):format(tostring(k.atlas), tostring(k.file), tostring(k.lit), tostring(k.other))
			local sh = texture(shadows, i, "ARTWORK", 1)
			local t = texture(pins, i, "ARTWORK", 2)
			UI.pinShown[i] = true
			sh:ClearAllPoints()
			sh:SetPoint("CENTER", t, "CENTER", 1, -1)
			if t.look ~= look then
				t.look = look
				t:SetDrawLayer(k.lit and "OVERLAY" or "ARTWORK", 2)
				for _, tex in ipairs({ sh, t }) do
					if k.atlas and WC.HasAtlas(k.atlas) then tex:SetAtlas(k.atlas)
					elseif k.file then tex:SetTexture(k.file)
					else tex:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
					tex:SetSize(size, size)
				end
				t:SetVertexColor(1, 1, 1)
				t:SetAlpha(k.other and 0.5 or 1)
				sh:SetVertexColor(0, 0, 0)
				sh:SetAlpha(0.6)
			end
		end
		hideFrom(pins, #marks)
		hideFrom(shadows, #marks)
		for i = #marks + 1, #pins do UI.pinShown[i] = nil end
	end
	local ringed
	-- only what lies in view (a pin's width round it) is shown: the Map holds every thing of its set
	local x0, y0 = -(UI.ox or 0) - PIN, -(UI.oy or 0) - PIN
	local x1, y1 = x0 + UI.mini:GetWidth() + 2 * PIN, y0 + UI.mini:GetHeight() + 2 * PIN
	local shown = UI.pinShown
	for i, k in ipairs(marks) do
		local x, y = k.x / m.w * f.CW, k.y / m.h * f.CH
		local inView = not (x < x0 or x > x1 or y < y0 or y > y1)
		if inView then
			-- a pin holds its CENTER point alone: set again, it moves (no ClearAllPoints)
			pins[i]:SetPoint("CENTER", UI.canvas, "TOPLEFT", x, -y)
			if k.lit and not ringed then ringed = { x = x, y = y, size = k.size } end
		end
		if shown[i] ~= inView then
			shown[i] = inView
			pins[i]:SetShown(inView)
			shadows[i]:SetShown(inView)
		end
	end
	if ringed then
		-- Blizzard's gold ring (MiniMap-TrackingBorder: its circle sits off its file's centre, as
		-- Blizzard's HelpPlate places it)
		local s = ringed.size * 2.1
		UI.ring:SetSize(s, s)
		UI.ring:ClearAllPoints()
		UI.ring:SetPoint("CENTER", UI.canvas, "TOPLEFT", ringed.x + s * 12 / 64, -ringed.y - s * 13 / 64)
		UI.ring:Show()
	else
		UI.ring:Hide()
	end
end

-- The chosen thing's true shapes (E.shapes: { shape, fill, edge }), the open edge of where it moves
-- (the Map only) and, while it is on, its heat map, on UI.shapes: a frame over the art and the fog
-- and under the pins, scaled to the canvas's pixels a yard (UI.scaleShapes, the camera's one call a
-- frame of its ease). Each is a layer: laid once, in yards, into a frame of its own when it is first
-- shown, a slice a frame in the page's slice (UI.layWork), and after that only shown or hidden (a
-- moving creature's Weakly ground, edges and open edge laid again whole at each step and as the
-- camera settled took Map frames of 10 to 14 ms, book_replay, 2026-12-05). A layer being laid leaves
-- the one it replaces of the same thing shown (an occupancy made again as the player walks, a place
-- solved again: never a blank between); a layer's lines alone are set again, their thickness, when
-- the scale settles past laid.SPAN from the one they were set at (a frame's scale widens its
-- lines). An edge is one line a side of its outline (G.Outline: round every square of the shape, the
-- corners cut, never a staircase), the inside exactly what the edge holds, one texture a trapezoid
-- of it with its corners moved (G.Fill, SetVertexOffset), and the heat one texture a run of one
-- count, its squares the shape's own and so inside the edge, blended from heatLow (held by one
-- place) to heatHigh (by the most). Insides under the heat map, edges over it.
-- laid.pool: every layer { kind, key (what it draws), look, slot, frame, tex, lines, nt, nl, done,
-- co, k (the scale its lines were set at), used }; laid.want: { layer, slot } shown now, in order
local laid = bs.laid or { pool = {}, want = {}, slots = {}, SPAN = 1.4, use = 0, RANK = { fill = 1, fused = 1, heat = 2, edge = 3, open = 4 } }
laid.RANK.fused = 1
laid.FUSED_SEEN = laid.FUSED_SEEN or { dim = false }
laid.FUSED_DIM = laid.FUSED_DIM or { dim = true }
laid.blendFused = C.MapArt.FusedColor
function laid.texAt(l, i)
	local t = l.tex[i]
	if not t then
		t = l.frame:CreateTexture(nil, "ARTWORK")
		l.tex[i] = t
	end
	t:Show()
	return t
end
function laid.lineAt(l, i)
	local t = l.lines[i]
	if not t then
		t = l.frame:CreateLine(nil, "OVERLAY")
		l.lines[i] = t
	end
	t:Show()
	return t
end
local function blend(n, top)
	if n == 0 then return unpack(LOOK.heatEmpty) end
	local t = top > 1 and (n - 1) / (top - 1) or 1
	local a, b = LOOK.heatLow, LOOK.heatHigh
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, a[4] + (b[4] - a[4]) * t
end
-- The occupancy drawn (T.Occupancy's counts, never a share without its sample): a square where it was
-- there at some looks by its share of them, in OCC_BINS steps from rarely to always, held to the
-- ground drawn when there is one (the player, 2026-12-04: "sometimes the heat map is outside of the
-- shape"); a square looked at OCC_EMPTY times or more and never holding it faintly grey ("empty",
-- the preview names the count; information only: a plate missing rules nothing out, Places.lua), round the ground drawn (two plates' reach past it: where it is
-- not, beside where it is); one looked at fewer times says nothing and is not drawn. A share is only
-- as sure as its sample: each square where it was is drawn at the weight its looks earn, n / (n +
-- OCC_EMPTY) (half at the player's line for "looked enough", OCC_EMPTY; a 1 of 1 a twelfth of the
-- way, 42 of 72 seven eighths), in the same OCC_BINS steps as the share, so a 1 of 1 never reads as
-- sure as 42 of 72. { step, rows = { [j] = { c0, c1, key, ... } } (key = bin * (top + 1) + weight:
-- bin 0 empty, its weight 0), top = OCC_BINS, most = { there, looks }, empty (its squares), looked
-- (squares looked at) }, kept per answer and ground drawn.
UI.OCC_BINS = 4 -- (UI's field: the main chunk is at Lua's 200 locals)
-- the looks a square needs before its counts are shown (grey) or the guide aims at it
UI.OCC_EMPTY = 10
-- The views and open edges made from an occupancy (a.views, a.open) are kept on the last few answers
-- drawn from (the creature shown, the guide's, the one just left), each of the rest let go: kept on
-- every answer, the creatures browsed in a session held them all (most of 13 MB in the replay, 2026-12-05)
UI.VIEWS_KEPT = 4
UI.viewsOn = UI.viewsOn or {}
function UI.holdViews(a)
	local on = UI.viewsOn
	for i = #on, 1, -1 do
		if on[i] == a then table.remove(on, i) end
	end
	table.insert(on, 1, a)
	while #on > UI.VIEWS_KEPT do
		local gone = table.remove(on)
		gone.views, gone.open = nil, nil
	end
end
function UI.occView(a, d, pace)
	local OCC_BINS, OCC_EMPTY = UI.OCC_BINS, UI.OCC_EMPTY
	UI.holdViews(a)
	a.views = a.views or {}
	local views = a.views -- (a slice later, the answer may have let its views go: this one is still filled)
	local k = d or false
	if views[k] ~= nil then return views[k] or nil end
	local S = a.step
	local margin = 2 * G.REACH
	local box
	if d then
		local b = G.ShapeBox(d)
		box = { b[1] - margin, b[2] - margin, b[3] + margin, b[4] + margin }
	end
	local rows, most, empty, looked, there = {}, nil, 0, 0, 0
	for j, row in pairs(a.looks) do
		local is = {}
		for i in pairs(row) do
			if T.OccAt(a, i, j) > 0 then is[#is + 1] = i end
		end
		table.sort(is)
		local out = {}
		for _, i in ipairs(is) do
			local c1, c2 = T.OccAt(a, i, j)
			local x, y = (i + 0.5) * S, (j + 0.5) * S
			looked = looked + 1
			local bin
			if c2 > 0 then
				if not d or G.InShape(d, x, y) then
					bin = math.max(1, math.ceil(c2 / c1 * OCC_BINS)) * (OCC_BINS + 1)
						+ math.max(1, math.ceil(c1 / (c1 + OCC_EMPTY) * OCC_BINS))
					there = there + 1
					if not most or c2 * most[2] > most[1] * c1 or (c2 * most[2] == most[1] * c1 and c1 > most[2]) then most = { c2, c1 } end
				end
			elseif c1 >= OCC_EMPTY and box and x >= box[1] and x <= box[3] and y >= box[2] and y <= box[4] then
				bin = 0
				empty = empty + 1
			end
			if bin then
				local n = #out
				if n > 0 and out[n] == bin and out[n - 1] == i - 1 then
					out[n - 1] = i
				else
					out[n + 1], out[n + 2], out[n + 3] = i, i, bin
				end
			end
		end
		if #out > 0 then rows[j] = out end
		if pace then pace() end
	end
	local v = (there > 0 or empty > 0) and { step = S, rows = rows, top = OCC_BINS, most = most, empty = empty, there = there, looked = looked } or false
	views[k] = v
	return v or nil
end
-- Where a moving creature's drawn ground may go on unseen (the player, 2026-12-05: the journal is
-- biased to where the player walks, so a shape stopping at the edge of their habits read as "it never
-- goes there"): each side of a square of where it Weakly may be (placed.weak, Places' T.Tiers) whose
-- neighbour across it is ground the journal cannot speak for, looked at fewer than UI.OCC_EMPTY times
-- (the player's line for saying "never"), and ground one can walk (the walking maps' 4 yd cells,
-- C.Ground). Only where it moves: a spot or an area is where its own readings all hold, and they rule
-- out the ground outside it. Drawn as a dotted line half a square outside that
-- side, quieter than its edge (UI.layShapes): the edge is open there, never a filled area (a fill of
-- the never-looked ground beside it, d32a8fb, made the orphan's 3,856 squares read as 6,214, 60% of
-- its sampled squares on walls and cliffs, needed a chosen extent and blinked off at each new
-- occupancy; an open edge has no extent to choose). a: its occupancy; pace as T.Occupancy's, and
-- given (a walking-map tile still being read is asked again after it: unpaced, a tile held by a fight
-- was asked 1,000 times at 50 ms within one frame). { step, sides = { i, j, side, ... }
-- (side 1 west, 2 east, 3 north, 4 south), n, cells = { [fog cell] = true }: the cells of the ground
-- across them, where the guide goes }, nil with none; kept on a per shape.
UI.OPEN = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } } -- the four sides, west east north south
function UI.openEdge(a, d, map, pace)
	assert(pace, "UI.openEdge asks the walking maps: it needs a pace")
	UI.holdViews(a)
	a.open = a.open or {}
	local open = a.open -- (as occView's views)
	if open[d] ~= nil then return open[d] or nil end
	local m = C.Map(map)
	if not m then return nil end
	local S, enough, W = a.step, UI.OCC_EMPTY, math.ceil(m.w / a.step)
	local ground = {}
	local function walkable(i, j)
		local k = j * W + i
		local g = ground[k]
		while g == nil do
			g = C.Ground(map, (i + 0.5) * S, (j + 0.5) * S, 2)
			if g == nil then pace() end
		end
		ground[k] = g
		return g
	end
	local sides, cells, n = {}, {}, 0
	for j, run in pairs(d.rows) do
		for q = 1, #run, 2 do
			for i = run[q], run[q + 1] do
				for side, dv in ipairs(UI.OPEN) do
					local ni, nj = i + dv[1], j + dv[2]
					local x, y = (ni + 0.5) * S, (nj + 0.5) * S
					if ni >= 0 and nj >= 0 and x < m.w and y < m.h and not G.InShape(d, x, y) then
						if T.OccAt(a, ni, nj) < enough and walkable(ni, nj) then
							sides[#sides + 1], sides[#sides + 2], sides[#sides + 3] = i, j, side
							n = n + 1
							cells[math.floor(y / G.CELL) * m.cols + math.floor(x / G.CELL)] = true
						end
					end
				end
			end
		end
		pace()
	end
	open[d] = n > 0 and { step = S, sides = sides, n = n, cells = cells } or false
	return open[d] or nil
end
C.BookOpenEdge = UI.openEdge -- the replay holds it
-- the heat map's view of occupancy a held to ground d (UI.occView) of place placed, made in the heat
-- map's slice after the occupancy (made at once, a large map's took a frame of 10 ms, 2026-12-05); nil
-- until made. The view made is kept on its place (placed.heat, kept with it: bs.keep), so a place
-- restored after a reload draws its heat at once, as its shape (the occupancy and its view made again
-- took 3 s of frames after every reload, 2026-12-09). While a new occupancy's view is made (the records
-- grow as the player farms, each growth a new occupancy), the place's last stays drawn, else the last
-- shown for the same creature: returning nil meanwhile blinked the heat map off and on (the player,
-- 2026-12-09), as the open edge once did. a nil while the occupancy is made
function UI.heatView(hk, a, d, placed)
	local k = d or false
	local key = hk.npc .. ":" .. hk.map
	local kept = a and a.views and a.views[k]
	if kept ~= nil then
		if placed then placed.heat = kept end
		UI.heatShown = { key = key, v = kept or nil }
		return kept or nil
	end
	if a then
		bs.want("map", "view:" .. key, bs.RANK.view, function()
			local v = UI.occView(a, d, pace) or false
			if placed then placed.heat = v end
			bs.keep(key)
		end, a, k)
	end
	if placed and placed.heat ~= nil then return placed.heat or nil end
	-- the same creature's last, whatever ground it was held to (each re-solve draws a new ground)
	local last = UI.heatShown
	return last and last.key == key and last.v or nil
end
-- Where the creature shown may be while it moves (Places' T.Tiers), made only for it (asker's: the
-- preview's, the Map's or the guide's subject), its tiers kept on its place until a re-solve (its records
-- grew) makes a new place; its shapes' edges and fills made in the same job. A mover's first costs up to
-- 4.9 s of slices (the Stonelash Flayer's 5,706 sightings in Silithus, the real journal, 2026-12-10: half
-- of it the walking maps' tiles read once a session), again after a new sighting up to 0.4 s (T.Tiers'
-- memo), so made in every solve they starved the page's reader in a city (9a88965, reverted, 2026-12-05). A newer place asked
-- while its creature's are made waits as the job's next (bs.want): their answer is shown on it too until
-- its own are made. True once made (placed.sure and placed.weak then answer), nil while making.
function UI.tiersFor(e, map, placed, asker)
	-- (a place restored without its lives, bs.keep, makes none: its re-solve brings them)
	if not (placed and placed.moved and placed.movers and e and e.npc) then return true end
	if placed.tiers ~= nil then return true end
	local slot = "tiers:" .. e.npc .. ":" .. map
	local function put(p, t)
		p.sure, p.weak = t and t.sure, t and t.weak
		p.drawn, p.placeAt = nil, nil -- its ground drawn and its words, again with them
		p.extent, p.heat = nil, nil -- its one shape (UI.extentFor) and its heat map's view, again with them
	end
	bs.want(asker, slot, bs.RANK.tiers, function()
		local m = C.Map(map)
		-- its parts done of its parts (the map's bar: UI.mapParts): T.Tiers', and two more, its shapes filled
		local job = bs.jobs[slot]
		local t = m and T.Tiers(C.Facts(), map, m, e.npc, placed.movers, pace, function(done, total) job.parts = { done, total + 2 } end)
		for k, s in ipairs({ t and t.sure or false, t and t.weak or false }) do
			if s then G.Fill(s, pace) end
			if job.parts then job.parts[1] = job.parts[2] - 2 + k end
		end
		put(placed, t)
		placed.tiers = t ~= nil -- made (its tiers are placed.sure and placed.weak)
		-- the newer place asked meanwhile: shown with these until its own are made (tiers nil)
		local latest = bs.wantedNext(slot)
		if latest and latest.tiers == nil then put(latest, t) end
		bs.keep(e.npc .. ":" .. map)
	end, placed)
	-- known as it is asked, so the bar counts them from the start (made known only as it ran, the bar
	-- stood at three quarters through all of it, 2026-12-10)
	local job = bs.jobs[slot]
	if not job.parts then job.parts = { 0, T.TiersParts(C.Facts(), map, placed.movers) + 2 } end
	return nil
end
-- "Where is it" as one shape (Extent.lua; the player, 2026-12-09: the map answers where it is and, with
-- the heat map, where most of it is, never a layout of our evidence). A trial of looks the player picks
-- among in game (C.WhereNext, a press): 1 as before (areas, the two blue tiers, every star), else one
-- shape over the place's drawn ground. Only the drawing changes: the solve, the tiers and the heat's
-- ground are untouched, and the shape holds all of them (Extent's X.Extent never drops a square).
UI.WHERE = {
	{ name = "As before" },
	{ name = "One shape" },
	{ name = "Outline only", outline = true },
	{ name = "Smoothed", close = 6 }, -- closed by a 24 yd disc (6 squares of 4 yd)
	{ name = "With other players' records", others = 35 },
	{ name = "Fused", fused = true },
}
if not UI.where then
	UI.where = (C.Fused and C.Fused.HasAny()) and #UI.WHERE or 4
end
function UI.isFusedEntry(e, map)
	local w = UI.WHERE[UI.where]
	return (w and w.fused and e and e.npc and map and C.Fused and C.Fused.Get(e.npc, map) ~= nil) or false
end
function C.WhereNext()
	UI.where = UI.where % #UI.WHERE + 1
	WC.Say(("Compendium map: %s (%d of %d)"):format(UI.WHERE[UI.where].name, UI.where, #UI.WHERE))
	if UI.drawShown then UI.drawShown() end
end
-- the shape of look w for the thing shown (sub) on its place: { shape } once made, false when there
-- is none; meanwhile the last made for the same thing and look, else nil (the map then draws no shape
-- and says it works it out). Made first of the map's jobs (a few frames): a mover's first from where it
-- stands, made again once its tiers land (put() drops it); kept on the place until a re-solve, and with
-- it across reloads (bs.keep)
function UI.extentFor(sub, placed, w, asker)
	placed.extent = placed.extent or {}
	local kept = placed.extent[w.name]
	local key = "extent:" .. keyOf(sub.e) .. ":" .. sub.map .. ":" .. w.name
	if kept ~= nil then
		UI.extentShown = { key = key, v = kept }
		return kept
	end
	-- meanwhile the last made for the same thing and look stays drawn (each re-solve while farming
	-- made a new place, and its shape blanked for up to 10 s, 2026-12-09)
	local last = UI.extentShown
	last = last and last.key == key and last.v or nil
	local X = C.Extent
	bs.want(asker, key, bs.RANK.extent, function()
		local drawn = B.Drawn(placed, pace)
		local others = w.others and not placed.claimed and FX.othersAt(sub.e, sub.map) or nil
		local s = drawn and X.Extent(drawn, placed.spots, others and #others > 0 and others or nil, pace) or nil
		if s and w.close then s = X.Close(s, w.close, pace) end
		if s then G.Fill(s, pace) end
		placed.extent[w.name] = s and { shape = s } or false
		if sub.e.npc then bs.keep(sub.e.npc .. ":" .. sub.map) end
	end, placed)
	return last
end
-- the open edge of hk's creature's Weakly ground d (UI.openEdge) from its occupancy a, made in the heat map's
-- slice after it; while a new occupancy's is made, the last made for the same shape stays shown (one
-- made only after each new occupancy blinked off and on as the player walked, d32a8fb); nil until made.
-- The last shown is the shown creature's alone (one a creature, every creature's was kept)
function UI.openFor(hk, a, d)
	if not (a and d) then return nil end
	local key = hk.npc .. ":" .. hk.map
	local kept = a.open and a.open[d]
	if kept ~= nil then
		UI.openShown = { key = key, d = d, v = kept or nil }
		return kept or nil
	end
	bs.want("map", "open:" .. key, bs.RANK.open, function() UI.openEdge(a, d, hk.map, pace) end, a, d)
	local last = UI.openShown
	return last and last.key == key and last.v or nil
end
-- the layer's lines at k pixels a yard: their thickness, which the frame's scale k widens, set back
function laid.thicken(l, k)
	l.k = k
	local w = (l.kind == "open" and LOOK.edge * 0.75 or LOOK.edge) / k
	for i = 1, l.nl or 0 do l.lines[i]:SetThickness(w) end
end
-- layer l laid (a coroutine's body, pace between its textures): what its kind draws of its key
function laid.lay(l)
	local nt, nl, k = 0, 0, l.k
	if l.kind == "fill" then
		local c = l.look
		for _, z in ipairs(G.Fill(l.key, pace)) do
			local y0, y1, a0, a1, b0, b1 = z[1], z[2], z[3], z[4], z[5], z[6]
			local x0, x1 = math.min(a0, a1), math.max(b0, b1)
			nt = nt + 1
			local t = laid.texAt(l, nt)
			t:SetColorTexture(c[1], c[2], c[3], c[4])
			t:ClearAllPoints()
			t:SetPoint("TOPLEFT", l.frame, "TOPLEFT", x0, -y0)
			t:SetSize(x1 - x0, y1 - y0)
			-- the box's corners moved onto the trapezoid's: 1 top left, 2 bottom left, 3 top right, 4
			-- bottom right
			t:SetVertexOffset(1, a0 - x0, 0)
			t:SetVertexOffset(2, a1 - x0, 0)
			t:SetVertexOffset(3, b0 - x1, 0)
			t:SetVertexOffset(4, b1 - x1, 0)
			pace()
		end
	elseif l.kind == "edge" then
		local c, w = l.look, LOOK.edge / k
		for _, line in ipairs(G.Outline(l.key, pace)) do
			local n = #line / 2
			for q = 1, n do
				local r = q % n + 1
				nl = nl + 1
				local t = laid.lineAt(l, nl)
				t:SetColorTexture(c[1], c[2], c[3], c[4])
				t:SetThickness(w)
				t:SetStartPoint("TOPLEFT", l.frame, line[2 * q - 1], -line[2 * q])
				t:SetEndPoint("TOPLEFT", l.frame, line[2 * r - 1], -line[2 * r])
				pace()
			end
		end
	elseif l.kind == "open" then
		-- a dash half a side long, half a square outside each open side, the roam's edge at half its
		-- strength and thinner
		local S, sd, c, w = l.key.step, l.key.sides, l.look, LOOK.edge * 0.75 / k
		for q = 1, #sd, 3 do
			local i, j, side = sd[q], sd[q + 1], sd[q + 2]
			local x0, y0, x1, y1
			if side <= 2 then
				x0 = side == 1 and (i - 0.5) * S or (i + 1.5) * S
				x1, y0, y1 = x0, (j + 0.25) * S, (j + 0.75) * S
			else
				y0 = side == 3 and (j - 0.5) * S or (j + 1.5) * S
				y1, x0, x1 = y0, (i + 0.25) * S, (i + 0.75) * S
			end
			nl = nl + 1
			local t = laid.lineAt(l, nl)
			t:SetColorTexture(c[1], c[2], c[3], c[4] / 2)
			t:SetThickness(w)
			t:SetStartPoint("TOPLEFT", l.frame, x0, -y0)
			t:SetEndPoint("TOPLEFT", l.frame, x1, -y1)
			pace()
		end
	elseif l.kind == "fused" then
		local view = l.key
		local S, maxQ, dim = view.step or 4, view.maxQ or 15, l.look and l.look.dim
		for j, row in pairs(view.rows) do
			for q = 1, #row, 3 do
				nt = nt + 1
				local t = laid.texAt(l, nt)
				local r, g, b, al = laid.blendFused(row[q + 2], maxQ, dim)
				t:SetColorTexture(r, g, b, al)
				t:ClearAllPoints()
				t:SetPoint("TOPLEFT", l.frame, "TOPLEFT", row[q] * S, -j * S)
				t:SetSize((row[q + 1] - row[q] + 1) * S, S)
				if t.SetVertexOffset then
					t:SetVertexOffset(1, 0, 0)
					t:SetVertexOffset(2, 0, 0)
					t:SetVertexOffset(3, 0, 0)
					t:SetVertexOffset(4, 0, 0)
				end
				pace()
			end
		end
	else
		local heat = l.key
		local S = heat.step
		for j, row in pairs(heat.rows) do
			for q = 1, #row, 3 do
				nt = nt + 1
				local t = laid.texAt(l, nt)
				-- the key's share (its bin) and its sample's weight (occView)
				local key = row[q + 2]
				local r, g, b, al = blend(math.floor(key / (heat.top + 1)), heat.top)
				local w = key % (heat.top + 1)
				t:SetColorTexture(r, g, b, w > 0 and al * (LOOK.heatFloor + (1 - LOOK.heatFloor) * w / heat.top) or al)
				t:ClearAllPoints()
				t:SetPoint("TOPLEFT", l.frame, "TOPLEFT", row[q] * S, -j * S)
				t:SetSize((row[q + 1] - row[q] + 1) * S, S)
				if t.SetVertexOffset then
					t:SetVertexOffset(1, 0, 0)
					t:SetVertexOffset(2, 0, 0)
					t:SetVertexOffset(3, 0, 0)
					t:SetVertexOffset(4, 0, 0)
				end
				pace()
			end
		end
	end
	for i = nt + 1, #l.tex do l.tex[i]:Hide() end
	for i = nl + 1, #l.lines do l.lines[i]:Hide() end
	l.nt, l.nl, l.done = nt, nl, true
end
-- what is shown: each wanted layer once laid, else the last laid in its slot (the same thing's), and
-- the counts the window test reads
function laid.show()
	local on, counts = {}, { fills = 0, lines = 0, heats = 0, opens = 0, fused = 0 }
	for _, w in ipairs(laid.want) do
		local l = w.layer
		if l.done then
			laid.slots[w.slot] = l
		else
			l = laid.slots[w.slot]
			if not (l and l.done and l.slot == w.slot) then l = nil end
		end
		if l then on[l] = true end
	end
	local name = { fill = "fills", fused = "fused", edge = "lines", open = "opens", heat = "heats" }
	for _, l in ipairs(laid.pool) do
		l.frame:SetShown(on[l] == true)
		l.on = on[l] == true
		if l.on then
			local c = name[l.kind]
			counts[c] = counts[c] + ((l.kind == "edge" or l.kind == "open") and l.nl or l.nt)
		end
	end
	laid.counts = counts
end
-- the layers waiting, laid in the page's slice, first in it (what is shown); true when it laid
function UI.layWork()
	if not (laid.jobs and laid.jobs[1]) then return false end
	local done = false
	while laid.jobs[1] and not spent() do
		local l = laid.jobs[1]
		local t0 = debugprofilestop()
		local ok, err = coroutine.resume(l.co)
		HW = HW or {}
		HW["lay:" .. l.kind] = (HW["lay:" .. l.kind] or 0) + debugprofilestop() - t0
		if not ok then
			l.co, l.key, l.slot = nil, nil, nil
			table.remove(laid.jobs, 1)
			geterrorhandler()(err)
		elseif coroutine.status(l.co) == "dead" then
			l.co = nil
			table.remove(laid.jobs, 1)
			done = true
		end
	end
	if done then laid.show() end
	return true
end
local function sameLook(a, b)
	if a == b then return true end
	if not (a and b) then return false end
	if a.dim ~= b.dim then return false end
	for i = 1, 4 do
		if a[i] ~= b[i] then return false end
	end
	return true
end
function UI.layShapes()
	local f = UI.shownOn
	-- the heat map: its occupancy, held to the ground drawn (occView), and where it moves the edge
	-- open on ground never looked at (UI.openEdge), the heat map on or off
	local occ = E.heatKey and f and heatOf(E.heatKey)
	local heat = UI.heat and E.heatKey and f and UI.heatView(E.heatKey, occ, E.drawn, E.sub and E.sub.placed) or nil
	local open = occ and E.weak and UI.openFor(E.heatKey, occ, E.weak) or nil
	laid.shapes, laid.heat, laid.drawn = {}, heat, E.drawn
	local want = {}
	if f then
		if E.fused then
			want[#want + 1] = { kind = "fused", key = E.fused, look = E.fusedDim and laid.FUSED_DIM or laid.FUSED_SEEN, slot = 0 }
			if E.fused.shape then
				laid.shapes[1] = E.fused.shape
				want[#want + 1] = { kind = "edge", key = E.fused.shape, look = E.fusedEdge or LOOK.fusedEdge, slot = 0 }
			end
		end
		for i, sp in ipairs(E.shapes or {}) do
			laid.shapes[#laid.shapes + 1] = sp.shape
			want[#want + 1] = { kind = "fill", key = sp.shape, look = sp.fill, slot = i }
			if sp.edge then want[#want + 1] = { kind = "edge", key = sp.shape, look = sp.edge, slot = i } end
		end
		-- the open edge only on the Map: at the preview's scale its dashes read as noise (the critic, 2026-12-05)
		if open and nav:Top().place.kind == "map" then want[#want + 1] = { kind = "open", key = open, look = LOOK.roamEdge, slot = 0 } end
		if heat then want[#want + 1] = { kind = "heat", key = heat, slot = 0 } end
	end
	-- each wanted layer: the one laid of it, else a layer neither wanted nor standing in for one (the
	-- longest unshown first), else a new one, laid in the page's slice
	local thing = E.thing or ""
	local taken = {}
	for _, w in ipairs(want) do
		w.slot = thing .. ":" .. w.kind .. ":" .. w.slot
		for _, l in ipairs(laid.pool) do
			if l.kind == w.kind and l.key == w.key and sameLook(l.look, w.look) and l.slot == w.slot then w.layer = l break end
		end
		if w.layer then taken[w.layer] = true end
		local old = laid.slots[w.slot]
		if old and old.slot == w.slot then taken[old] = true end
	end
	local k = f and f.CW / f.m.w
	for _, w in ipairs(want) do
		if not w.layer then
			local l
			for _, o in ipairs(laid.pool) do
				if not taken[o] and (not l or o.used < l.used) then l = o end
			end
			if not l then
				l = { frame = WC.ChildFrame("Frame", UI.shapes, true), tex = {}, lines = {}, used = 0 }
				l.frame:SetPoint("TOPLEFT")
				l.frame:SetSize(1, 1)
				laid.pool[#laid.pool + 1] = l
			end
			taken[l] = true
			l.kind, l.key, l.look, l.slot, l.done, l.k = w.kind, w.key, w.look, w.slot, false, k
			l.frame:SetFrameLevel(UI.shapes:GetFrameLevel() + laid.RANK[w.kind])
			l.co = coroutine.create(function() return laid.lay(l) end)
			w.layer = l
		end
		laid.use = laid.use + 1
		w.layer.used = laid.use
	end
	laid.want = want
	-- layers being laid that nothing wants now are dropped
	laid.jobs = {}
	for _, w in ipairs(want) do
		if w.layer.co then laid.jobs[#laid.jobs + 1] = w.layer end
	end
	for _, l in ipairs(laid.pool) do
		if l.co and not l.done and not taken[l] then l.co, l.key, l.slot = nil, nil, nil end
	end
	laid.show()
	if UI.marks and UI.shapes then
		local needLevel = UI.shapes:GetFrameLevel() + laid.RANK.open + 1
		if UI.marks:GetFrameLevel() < needLevel then UI.marks:SetFrameLevel(needLevel) end
	end
	if k then UI.scaleShapes(k) end
end
-- the canvas at k pixels a yard: the layers scaled to it; their lines set again once the camera
-- has settled past laid.SPAN from the scale they were set at
function UI.scaleShapes(k)
	UI.shapes:SetScale(k)
	if E.easing then return end
	for _, l in ipairs(laid.pool) do
		if l.on and l.nl and l.nl > 0 and (k / l.k > laid.SPAN or l.k / k > laid.SPAN) then laid.thicken(l, k) end
	end
end
-- the heat map on or off (More or the map's Heat button)
function UI.toggleHeat()
	UI.heat = not UI.heat
	UI.drawShown()
end
-- What the map still works out for the thing shown, said in its own space (UI.working, at its foot;
-- the player, 2026-12-09: the shape and the heat map "take ages ... no indication it is loading"): of
-- what is not drawn yet (its shape; where a mover walks; the heat map while it is on), the map's jobs
-- making it (bs.jobs, the map's asking: the one truth of what is being made) and its layers being laid,
-- each a part of the wait; a job that tells its own parts (the tiers: T.Tiers' told) counts as those. What is drawn and being made again (a re-solve's, the last drawn standing
-- in) is no wait. One bar a wait (a thing shown): its share the parts done of those it has waited on,
-- never back; its words the first part still made; ended when none is. Drawn each frame the page is
-- (cheap: the few jobs and layers).
UI.WORKING = { shape = "Working out where it is", walks = "Working out where it walks", heat = "Working out the heat" }
UI.WORKING_ORDER = { "shape", "walks", "heat" }
local PART = { extent = "shape", fill = "shape", fused = "shape", outline = "shape", edge = "shape", tiers = "walks" }
function UI.mapParts()
	local parts, onMap = {}, nav:Top().place.kind == "map"
	local placed = E.sub and E.sub.e and E.sub.placed
	if not ((placed or E.fused) and UI.mini:IsShown()) then return parts end
	local drawn = {}
	for _, l in ipairs(laid.pool) do
		if l.on then drawn[l.kind] = true end
	end
	local missing = { shape = not (drawn.fill or drawn.fused), walks = placed and bs.walksUnknown(placed) or false, heat = not drawn.heat }
	local function part(kind)
		-- the occupancy serves the heat map when it is on, else the Map's open edge; the open edge is the Map's
		local p
		if kind == "occupancy" then p = UI.heat and "heat" or onMap and "walks" or nil
		elseif kind == "open" then p = onMap and "walks" or nil
		elseif kind == "view" or kind == "heat" then p = UI.heat and "heat" or nil
		else p = PART[kind] end
		return p and missing[p] and p or nil
	end
	local sizes = {}
	for slot, j in pairs(bs.jobs) do
		local p = j.askers.map and part(slot:match("^(%a+):"))
		if p then
			parts["job:" .. slot] = p
			sizes["job:" .. slot] = j.parts
		end
	end
	for _, l in ipairs(laid.jobs or {}) do
		local p = part(l.kind)
		if p then parts["lay:" .. tostring(l.slot)] = p end
	end
	return parts, sizes
end
function UI.drawWorking()
	local bar = UI.working
	local parts, sizes = UI.mapParts()
	local w = E.work
	if not (w and w.thing == E.thing) then
		w = { thing = E.thing, seen = {}, n = 0, shown = 0 }
		E.work = w
	end
	local left, said = 0, {}
	for name, kind in pairs(parts) do
		-- a part of parts of its own (the tiers' sightings) counts each of them
		local s = sizes[name]
		local size, done = s and math.max(1, s[2]) or 1, s and s[1] or 0
		local was = w.seen[name] or 0
		if size > was then w.seen[name], w.n = size, w.n + size - was end
		left = left + math.max(0, size - done)
		said[kind] = true
	end
	if left == 0 then
		if bar:IsShown() and not bar.ending then bar:End() end
		E.work = nil
		return
	end
	local words
	for _, kind in ipairs(UI.WORKING_ORDER) do
		if said[kind] then words = UI.WORKING[kind] break end
	end
	local f = math.max(w.shown, (w.n - left) / w.n)
	w.shown = f
	w.words = ("%s  %d%%"):format(words, math.floor(f * 100))
	bar:Set(math.floor(f * 1000), 1000, w.words)
	bar:Show()
end
C.BookShapes = laid -- the window test counts what is drawn
C.BookOccView = function(a, d) return UI.occView(a, d) end -- the replay holds it to the ground drawn

-- Bounded per-(npc, map) cache of completed paced Baked + Live merged fused views,
-- published atomically by monotonic evidence revision so fresh observations never block a frame.
UI.FUSED_KEPT = 8
UI.fusedViews = UI.fusedViews or {}
UI.fusedOrder = UI.fusedOrder or {}
local function storeFusedView(key, rec)
	UI.fusedViews[key] = rec
	local ord = UI.fusedOrder
	for i = #ord, 1, -1 do
		if ord[i] == key then table.remove(ord, i) end
	end
	table.insert(ord, 1, key)
	while #ord > UI.FUSED_KEPT do
		local gone = table.remove(ord)
		UI.fusedViews[gone] = nil
	end
end

-- Return the latest resolved fused view for (e, map) without scheduling work (for framing / camera).
function UI.peekFused(e, map)
	local w = UI.WHERE[UI.where]
	if not (w and w.fused and e and e.npc and map and C.Fused) then return nil end
	local fp = C.Fused.Get(e.npc, map)
	if not fp then return nil end
	local facts = C.Facts and C.Facts()
	local after = C.Fused.EffectiveCutoff(fp)
	local hasFresh = facts and T and T.HasLiveEvidence and T.HasLiveEvidence(facts, map, e.npc, after) or false
	if not hasFresh then return fp end
	local rec = UI.fusedViews[e.npc .. ":" .. map]
	if rec and rec.entry == fp and rec.after == after then return rec.view end
	return fp
end

-- Resolve (e, map) in Fused look: reads personal C.Facts() directly by (npc, map) regardless of legacy
-- placed / claimed state, schedules a paced bs.want merge job when live evidence is newer than cached
-- revision, and returns (view, unseenShipped, waiting).
function UI.resolveFused(e, map, asker)
	local w = UI.WHERE[UI.where]
	if not (w and w.fused and e and e.npc and map and C.Fused) then return nil, false, false end
	local fp = C.Fused.Get(e.npc, map)
	if not fp then return nil, false, false end
	local facts = C.Facts and C.Facts()
	local hasLocal = facts and T and T.HasLiveEvidence and T.HasLiveEvidence(facts, map, e.npc, 0) or false
	local lastSeen = (not e.unseen and e.maps) and e.maps[map] or nil
	local unseenShipped = fp.source == "shipped" and not hasLocal and (e.unseen or not lastSeen)
	local after = C.Fused.EffectiveCutoff(fp)
	local hasFresh = facts and T and T.HasLiveEvidence and T.HasLiveEvidence(facts, map, e.npc, after) or false
	if not hasFresh then
		return fp, unseenShipped, false
	end
	local rev = T.EvidenceRev and T.EvidenceRev(facts, e.npc, map) or 0
	local key = e.npc .. ":" .. map
	local rec = UI.fusedViews[key]
	if rec and rec.entry == fp and rec.after == after and rec.rev == rev then
		local view = rec.view
		return view, (not view.merged) and unseenShipped or false, false
	end
	local fallback = (rec and rec.entry == fp and rec.after == after and rec.view) or fp
	if asker then
		local npc = e.npc
		bs.want(asker, "fused:" .. key, bs.RANK.extent, function()
			local m = C.Map(map)
			local ev = m and T.LiveEvidence(facts, map, m, npc, after, pace)
			local merged = (ev and m) and C.Fused.MergeLive(fp, ev, m, pace) or fp
			if merged and merged.shape and not merged.shape.outline then
				G.Outline(merged.shape, pace)
			end
			storeFusedView(key, { entry = fp, after = after, rev = rev, view = merged or fp })
		end, fp, rev)
	end
	return fallback, (not fallback.merged) and unseenShipped or false, true
end

-- the yards box round the player (when on map) and the resolved fused view (shape + pins), or for
-- legacy looks a place's spots, areas apart from its spots and where it may be while it moves (Weakly)
local function boxOf(map, placed, e, resolvedFused)
	local pmap, px, py = player()
	local x0, y0, x1, y1
	local function take(x, y, r)
		x0, y0 = math.min(x0 or x - r, x - r), math.min(y0 or y - r, y - r)
		x1, y1 = math.max(x1 or x + r, x + r), math.max(y1 or y + r, y + r)
	end
	if pmap == map and px then take(px, py, 10) end
	local function shaped(p)
		local b = G.ShapeBox(p.shape)
		take(b[1], b[2], 0)
		take(b[3], b[4], 0)
	end
	local view = resolvedFused or UI.peekFused(e, map)
	if view then
		if view.shape then shaped({ shape = view.shape }) end
		local m = C.Map(map)
		for _, p in ipairs(C.Fused.PinsInYards(view, m)) do take(p.x, p.y, 10) end
		if not x0 then return nil end
		return { x0, y0, x1, y1 }
	end
	if placed then
		for _, p in ipairs(placed.spots) do take(p.x, p.y, 10) end
		for _, p in ipairs(B.Apart(placed)) do shaped(p) end
		if placed.weak then shaped({ shape = placed.weak }) end
	end
	if not x0 then return nil end
	return { x0, y0, x1, y1 }
end
-- Preview map height ceiling: whole-zone/overview views keep the art's natural ratio so the whole
-- zone fits without cropping or bare-stone letterboxing; a framed subject (creature, object, pin)
-- grows into room above the summary as far as its framed width fits without clipping or letterboxing.
function E.maxHeight(sub, w, room)
	local ratio = 2 / 3
	if sub and sub.map then
		local layers = R.ArtLayers(sub.map)
		local layer = layers and layers[1]
		if layer and layer.layerWidth and layer.layerHeight and layer.layerWidth > 0 then
			ratio = layer.layerHeight / layer.layerWidth
		end
	end
	local natural = math.max(1, math.floor(w * ratio))
	if not (sub and sub.map and not sub.whole and not sub.overview) or room <= natural then
		return natural
	end
	local m = C.Map(sub.map)
	local box = m and boxOf(sub.map, sub.placed, sub.e)
	if not box then return natural end
	local needW = (box[3] - box[1]) * (1 + 2 * MARGIN)
	if needW <= 0 then return math.max(natural, math.floor(room)) end
	return math.max(natural, math.min(math.floor(room), math.floor(natural * m.w / needW)))
end

-- each frame while a framing holds the player: the camera's target follows the player's place as
-- it changes (the page's own redraws come at most every half second, and only when words change:
-- a target moved only then stepped, the camera's ease chasing each step, the player, 2026-12-04);
-- nothing laid again but the framing, nothing done while the player stands still
function E.follow()
	local sub = E.sub
	if not (sub and not sub.whole and UI.mini:IsShown()) or nav:Top().camera then return end
	local pmap, px, py = player()
	if pmap ~= sub.map or not px or (px == E.atX and py == E.atY) then return end
	E.atX, E.atY = px, py
	frame(sub.map, not sub.whole and boxOf(sub.map, sub.placed, sub.e) or nil)
end
-- The chosen thing's layers, the Compendium's map's and the panel's (Provide's thingMap) alike: the same
-- evidence, look and scheduled geometry. Its pins lit (B.Pins: a thing that moves none); where it may stand
-- apart from them its true shape, an opaque edge round a translucent inside; where it may be while it moves
-- (Places' T.Tiers) the same in blue, Weakly faint and Sure over it at full strength (never a pin at an
-- area's middle, where nothing need stand) (its areas apart from its spots drawn as the one place they
-- make: a creature of a hundred lives is one edge, not a hundred)
function UI.placeLayers(sub, layers, asker, heat)
	local placed = sub.placed
	layers.shapes, layers.heatKey, layers.drawn, layers.weak, layers.one, layers.oneLook = {}, nil, nil, nil, nil, nil
	layers.fused, layers.fusedDim, layers.fusedEdge = nil, nil, nil
	layers.thing = sub.e and keyOf(sub.e) .. ":" .. sub.map
	local w = UI.WHERE[UI.where]
	if asker == "map" then bs.asking(asker, layers.thing and (layers.thing .. ":" .. (w and w.name or "")) or nil) end
	local view, unseenShipped, merging = UI.resolveFused(sub.e, sub.map, asker)
	if view then
		-- Unified continuous density layer (Teal + Gold ramp, subtle outer habitat contour, stationary pins).
		-- Personal Harvest lives merge asynchronously via a paced bs.want job publishing by evidence revision
		-- (never running synchronous T.Places / legacy trapezoid fill / unpaced merge on a draw frame).
		local m = C.Map(sub.map)
		layers.fused = view
		layers.fusedDim = unseenShipped or false
		layers.fusedEdge = C.MapArt.FusedEdgeColor(unseenShipped)
		layers.drawn = view.shape
		layers.oneLook = true
		layers.waiting = merging or nil
		-- Continuous density ramp IS the heat map: leave heatKey nil so Show heat stays hidden and legacy T.Occupancy does not run.
		layers.heatKey = nil
		for _, p in ipairs(C.Fused.PinsInYards(view, m)) do
			layers.marks[#layers.marks + 1] = { x = p.x, y = p.y, e = sub.e, atlas = entryAtlas(sub.e), lit = true, other = unseenShipped or nil }
		end
		if view.shape and not view.shape.outline then
			layers.waiting = true
			bs.want(asker, "outline:" .. tostring(layers.thing), bs.RANK.extent,
				function() G.Outline(view.shape, pace) end, view.shape)
		end
		return
	end
	if w and w.fused then w = UI.WHERE[4] end
	if placed then
		if placed.drawn == nil then prepare(placed) end -- one not from the solver (the Map's ground)
		layers.drawn = B.Drawn(placed)
		-- the look picked (UI.WHERE): one shape for where it is, the heat map over it for where most of it
		-- is; asked before a mover's tiers, so its first shape (where it stands) is drawn in a few frames
		-- and made again with where it walks once the tiers land (their put() drops it). In a one-shape
		-- look nothing of another look stands in while its shape is made (no areas, tiers or stars: the
		-- player, 2026-12-09, saw the old layout and the stars first after every reload): the map draws
		-- what it has of this look and says what it still works out (UI.drawWorking)
		local oneLook = sub.e and w ~= UI.WHERE[1]
		local one
		if oneLook then one = UI.extentFor(sub, placed, w, asker) end
		layers.waiting = bs.walksUnknown(placed) or (oneLook and placed.extent[w.name] == nil)
		UI.tiersFor(sub.e, sub.map, placed, asker)
		layers.one = one or nil
		if placed.weak then layers.weak = placed.weak end
		if one then
			local f, ed = LOOK.area, LOOK.areaEdge
			local half = placed.claimed and 0.5 or 1
			-- the heat carries the inside when on: the fill steps back so its amber and red read
			local fa = (f[4] or 1) * half * (heat and 1 / 3 or 1)
			if w.outline then fa = heat and 0 or fa / 3 end
			layers.shapes[#layers.shapes + 1] = { shape = one.shape, fill = { f[1], f[2], f[3], fa }, edge = { ed[1], ed[2], ed[3], (ed[4] or 1) * half } }
		elseif not oneLook then
			if placed.apart then
				-- ground other players' records put it on: the same edge and inside at half their strength
				local fill, edge = LOOK.area, LOOK.areaEdge
				if placed.claimed then
					fill = { fill[1], fill[2], fill[3], (fill[4] or 1) / 2 }
					edge = { edge[1], edge[2], edge[3], (edge[4] or 1) / 2 }
				end
				layers.shapes[#layers.shapes + 1] = { shape = placed.apart, fill = fill, edge = edge }
			end
			-- where it may be while it moves: Weakly faint, Sure over it at full strength, two tiers,
			-- never one outline (the player's approval of the tiers, 2026-12-05)
			if placed.weak then
				-- a Weakly ground wider than one plate's circle (508 squares: the most one reading bounds)
				-- fades by the square root of how much wider, so a district-sized one never carries the eye
				-- (the critic, 2026-12-05: Kolark's filled most of the Valley of Honor) yet is found without
				-- hunting (the next critic: the orphan's read as a near-invisible haze); no edge of its own
				local wk = LOOK.weak
				local fade = math.min(1, math.floor(math.pi * ((G.SETTING + T.PLATE) / G.SHAPE) ^ 2) / placed.weak.n) ^ 0.5
				layers.shapes[#layers.shapes + 1] = { shape = placed.weak, fill = { wk[1], wk[2], wk[3], wk[4] * fade } }
			end
			if placed.sure then layers.shapes[#layers.shapes + 1] = { shape = placed.sure, fill = LOOK.roam, edge = LOOK.roamEdge } end
		end
		layers.oneLook = oneLook
	end
	if placed and not sub.e then
		for _, p in ipairs(placed.spots) do layers.marks[#layers.marks + 1] = { x = p.x, y = p.y, atlas = sub.atlas or ART.quest, lit = true } end
	end
	-- its pins lit (B.Pins: a thing that moves none, in every look: its ground and heat say where it is)
	if placed and sub.e then
		for _, p in ipairs(B.Pins(placed)) do layers.marks[#layers.marks + 1] = { x = p.x, y = p.y, e = sub.e, atlas = entryAtlas(sub.e), lit = true, other = placed.claimed } end
	end
	-- the first look's stars of a thing that stands: where it died, and where other players saw it (a thing
	-- placed by us), faint (their records, never its place); one shape's look has none (its records are in
	-- its details), nor a thing that moves in any look
	if placed and sub.e and not layers.oneLook and not placed.moved then
		local killed = placed.killed
		for i = 1, killed and #killed.x or 0 do layers.marks[#layers.marks + 1] = { x = killed.x[i], y = killed.y[i], e = sub.e, atlas = entryAtlas(sub.e), other = true } end
		if not placed.claimed then
			for _, p in ipairs(FX.othersAt(sub.e, sub.map)) do layers.marks[#layers.marks + 1] = { x = p.x, y = p.y, e = sub.e, atlas = entryAtlas(sub.e), other = true } end
		end
	end
	if placed and sub.e and sub.e.npc then layers.heatKey = { npc = sub.e.npc, map = sub.map } end
	for i, layer in ipairs(layers.shapes) do
		local shape = layer.shape
		if not shape.fill then
			layers.waiting = true
			bs.want(asker, "fill:" .. tostring(layers.thing) .. ":" .. i, bs.RANK.extent,
				function() G.Fill(shape, pace) end, shape)
		end
	end
end

local function drawMap(sub)
	if not (sub and sub.map and C.Map(sub.map)) then return noMap() end
	UI.mini:Show()
	local fusedView = (sub.e and sub.e.npc) and UI.peekFused(sub.e, sub.map) or nil
	local box = not sub.whole and boxOf(sub.map, sub.placed, sub.e, fusedView) or nil
	if not frame(sub.map, box) then return noMap() end
	E.sub = sub
	E.atX, E.atY = select(2, player())
	-- the set's pins (each thing's B.Pins: none for one that moves), skipping the selected creature when
	-- rendered via a fused view so the resolved fused view is the sole source of the selected creature's marks
	local selectedKey = (fusedView and sub.e) and keyOf(sub.e) or nil
	E.marks = {}
	for _, it in ipairs(sub.set or {}) do
		if it.e and it.map == sub.map and it.placed and (not selectedKey or keyOf(it.e) ~= selectedKey) then
			for _, p in ipairs(B.Pins(it.placed)) do E.marks[#E.marks + 1] = { x = p.x, y = p.y, e = it.e, atlas = entryAtlas(it.e), other = it.placed.claimed } end
		end
	end
	UI.placeLayers(sub, E, "map", UI.heat)
	UI.layShapes()
	placeMarks()
	drawArrow()
end

-- the preview's lines: what the subject is, where it stands, what is still unknown ("?"); never its
-- name (the row under the cursor, or the band, says it: under the map it was said again)

-- The Map (the design, 9.5): the set of the place it was opened from, drawn on the ground across
-- the page, a two-line band at its foot about the thing chosen; the same cursor (by identity, the
-- place it came from left on what was chosen here); the unwalked ground under its fog (Grid's
-- G.Fog over Checklist's cells: walked is seen whole, C.Whole; no ground none, C.Off). The d-pad
-- steps to the nearest thing in that direction, cross opens its page, triangle goes to the nearest
-- unwalked ground (its band says so, square aims there, let go once it is walked); the mouse's
-- wheel zooms at the pointer; dragging moves the canvas; clicking a drawn pin opens its record.
local FOG_VERSION = 1 -- tools/make_fog_art.py's VERSION
local FOG_ART = [[Interface\AddOns\Harvest_Checklist\Art\Fog-]]
local FOG_FILE = { edgeX = "Edge", edgeY = "Edge", mitre = "Mitre", round = "Round" }
local fogs = bs.fogs or {}
-- how many of fogs may be shown: the pieces past those laid now are hidden up to it, never the
-- whole pool again (every draw of a list, the fog off, walked the thousands of a map laid once)
UI.fogShown = UI.fogShown or 0
-- a thing of the set's place on map: { x, y } yards (its first spot, else area, else patch)
local function centreOf(it, map)
	local p = it.map == map and it.placed
	return p and B.Middle(p) or nil
end
function UI.mapStops(ent)
	local out = {}
	for _, it in ipairs(UI.items) do
		if (it.e or it.travel) and centreOf(it, ent.place.map) then out[#out + 1] = it end
	end
	return out
end
-- the fog over the map's unwalked cells, at the framing shown (drawn again when its scale changed)
-- The fog is laid at one scale over the cells in view and a third of a view round them, and while its
-- map's ground walked is as laid (C.ClearStamp), the camera within UI.FOG_SPAN of that scale and the
-- view inside what was laid, it is only scaled (UI.fog:SetScale), never laid again (each frame of a
-- zoom, and each step on the Map, laid it anew, 2026-12-04). Laying it is spread: the view's rows
-- from its middle out, then the margin round them, a few milliseconds a frame (UI.fogMore; the whole
-- at once made the Map's push 8 to 10 ms on the real journal, 5 of them the fog).
UI.FOG_SPAN = 1.4
UI.FOG_VIEW_MS = 3 -- the view's share of the frame that pushes the Map
UI.fogLaid = UI.fogLaid or {}
-- one row's pieces from column c0 to c1, after the n laid (UI.fogCtx: the map and the scale laid at)
function UI.fogRow(row, c0, c1)
	local x = UI.fogCtx
	G.Fog(x.m, x.clear, row, c0, c1, function(half, a, b, kind, right)
		local n = x.n + 1
		x.n = n
		local t = fogs[n]
		if not t then
			t = UI.fog:CreateTexture(nil, "ARTWORK")
			fogs[n] = t
		end
		t:Show()
		if n > UI.fogShown then UI.fogShown = n end
		-- its art, corners and colour set only when they differ from what it holds (the fog is
		-- laid again as the camera moves on: most pieces keep their look)
		local look = kind .. (half == 1 and "1" or "0") .. (right and "r" or "l")
		if t.look ~= look then
			t.look = look
			if kind == "solid" then
				t:SetColorTexture(1, 1, 1, 1)
				t:SetTexCoord(0, 1, 0, 1)
			else
				t:SetTexture(FOG_ART .. FOG_FILE[kind] .. "-" .. FOG_VERSION, "CLAMP", "CLAMP", "LINEAR")
				local t0 = half == 1 and 1 or 0
				if kind == "edgeY" then t:SetTexCoord(t0, 0, 1 - t0, 0, t0, 1, 1 - t0, 1)
				else
					local l = right and 1 or 0
					t:SetTexCoord(l, 1 - l, t0, 1 - t0)
				end
			end
			t:SetVertexColor(unpack(C.MapArt.LOOK.fog))
		end
		local top = row * x.ch + half * x.ch / 2
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", UI.fog, "TOPLEFT", a * x.cw / 2, -top)
		t:SetPoint("BOTTOMRIGHT", UI.fog, "TOPLEFT", math.min((b + 1) * x.cw / 2, x.CW), -math.min(top + x.ch / 2, x.CH))
	end)
end
-- the rows still to lay (UI.fogCtx.left: { row, c0, c1 } each), ms of them at once (the view's), else
-- in the background's slice; the laid bounds grown to the whole once none is left
function UI.fogMore(ms)
	local x = UI.fogCtx
	if not (x and x.left) then return end
	local t0 = debugprofilestop()
	while x.at <= #x.left and (ms and debugprofilestop() - t0 < ms or not ms and not spent()) do
		local seg = x.left[x.at]
		x.at = x.at + 1
		UI.fogRow(seg[1], seg[2], seg[3])
	end
	if x.at > #x.left then x.left = nil end
end
function UI.drawFog()
	local f, map = UI.shownOn, UI.fogMap
	local m = map and C.Map(map)
	local n = 0
	if f and m and f.map == map then
		local s = G.CELL
		local cw, ch = s / m.w * f.CW, s / m.h * f.CH
		-- the cells in view (the canvas's part the view shows)
		local vx, vy, vw, vh = -(UI.ox or 0), -(UI.oy or 0), UI.mini:GetWidth(), UI.mini:GetHeight()
		local c0, c1 = math.max(0, math.floor(vx / cw)), math.min(m.cols - 1, math.floor((vx + vw) / cw))
		local r0, r1 = math.max(0, math.floor(vy / ch)), math.min(m.rows - 1, math.floor((vy + vh) / ch))
		local L = UI.fogLaid
		local kb = f.CW / m.w
		local stamp = C.ClearStamp(map)
		if L.map == map and L.stamp == stamp and L.kb and (E.easing or kb / L.kb < UI.FOG_SPAN and L.kb / kb < UI.FOG_SPAN)
			and c0 >= L.c0 and c1 <= L.c1 and r0 >= L.r0 and r1 <= L.r1 then
			UI.fog:SetScale(kb / L.kb)
			return
		end
		UI.fog:SetScale(1)
		local mc, mr = math.ceil(vw / cw / 3), math.ceil(vh / ch / 3)
		local C0, C1 = math.max(0, c0 - mc), math.min(m.cols - 1, c1 + mc)
		local R0, R1 = math.max(0, r0 - mr), math.min(m.rows - 1, r1 + mr)
		-- what is laid: the view's cells now, its margin in the frames after (UI.fogMore), counted laid
		-- from now (the camera's first moves inside it only scale it: laying the whole again for a
		-- margin a frame away made each frame of an ease cost the push again)
		L.map, L.stamp, L.kb, L.c0, L.c1, L.r0, L.r1 = map, stamp, kb, C0, C1, R0, R1
		local x = { m = m, clear = C.Clear(map), cw = cw, ch = ch, CW = f.CW, CH = f.CH, n = 0, left = {}, at = 1 }
		UI.fogCtx = x
		-- the view's rows first, from its middle out, then the margin: as many as UI.FOG_VIEW_MS of this
		-- frame holds now, the rest in the background's slice after (cells of REACH / sqrt 2, three times the
		-- old count, made laying the whole view 8 ms of the Map's push on the real journal)
		local mid = math.floor((r0 + r1) / 2)
		for k = 0, 2 * (r1 - r0) do
			local row = k % 2 == 0 and mid + k / 2 or mid - (k + 1) / 2
			if row >= r0 and row <= r1 then x.left[#x.left + 1] = { row, c0, c1 } end
		end
		for row = R0, R1 do
			if row < r0 or row > r1 then x.left[#x.left + 1] = { row, C0, C1 }
			else
				if C0 < c0 then x.left[#x.left + 1] = { row, C0, c0 - 1 } end
				if C1 > c1 then x.left[#x.left + 1] = { row, c1 + 1, C1 } end
			end
		end
		UI.fogMore(UI.FOG_VIEW_MS)
		n = x.n
	else
		UI.fogCtx = nil
	end
	for i = n + 1, UI.fogShown do fogs[i]:Hide() end
	UI.fogShown = n
	if n == 0 and not (UI.fogCtx and UI.fogCtx.left and #UI.fogCtx.left > 0) then UI.fogLaid.map = nil end
end
-- the Map drawn: the chosen thing (or ground) framed with the player, every thing of the set a pin,
-- the chosen lit, the fog, the band
function UI.drawMapPlace(ent)
	local map = ent.place.map
	C.Walk(map)
	local stops = UI.mapStops(ent)
	local subject = ent.place.subject
	if subject and (subject.e or subject.travel) then
		local found
		for _, it in ipairs(stops) do
			if (subject.travel and subject.key == it.key) or (subject.e and it.e and keyOf(it.e) == keyOf(subject.e)) then found = it break end
		end
		if not found then stops[#stops + 1] = subject; found = subject end
		if not ent.cursor then ent.cursor = found.key end
	end
	UI.mapSet = stops
	local chosen, ground
	if ent.cursor and ent.cursor:find("^ground:") then
		local cell = tonumber(ent.cursor:match("^ground:(%d+)$"))
		local m = C.Map(map)
		if cell and m then ground = { cell = cell, x = (cell % m.cols + 0.5) * G.CELL, y = (math.floor(cell / m.cols) + 0.5) * G.CELL } end
	end
	if not ground then
		for _, it in ipairs(stops) do if it.key == ent.cursor then chosen = it end end
		if not ent.place.fromPointer then chosen = chosen or stops[1] end
		ent.cursor = chosen and chosen.key or nil
		if ent.place.from and chosen then ent.place.from.cursor = chosen.key end
	end
	UI.mapChosen, UI.mapGround = chosen, ground
	UI.fogMap = C.Map(map) and map or nil
	local sub = chosen and { e = chosen.e, map = map, placed = chosen.placed, atlas = chosen.atlas, set = stops }
		or { map = map, set = stops, placed = ground and { spots = {}, areas = { { x = ground.x, y = ground.y,
			shape = G.BoxShape(ground.x - G.CELL / 2, ground.y - G.CELL / 2, ground.x + G.CELL / 2, ground.y + G.CELL / 2) } } } or nil }
	if not chosen and not ground and subject then sub.placed = subject.placed end
	drawMap(sub)
	UI.drawFog()
	UI.mapTools:SetShown(WC.Mouse())
	if WC.Mouse() and UI.mini:IsMouseOver() and not UI.mini:GetScript("OnUpdate") then
		UI.mini:GetScript("OnEnter")(UI.mini)
	end
	UI.updateMapGuide()
	UI.mapHeat:SetShown(E.heatKey ~= nil)
	UI.mapHeat:SetLabel(UI.heat and "Hide heat" or "Show heat", "Show heat")
	local lines
	if ground then
		local _, px, py = player()
		local d = px and math.sqrt((px - ground.x) ^ 2 + (py - ground.y) ^ 2)
		lines = { "|cffffd100Ground never walked|r", d and ("%s from you; walk it with Harvest mode on (every nameplate, off the screen too)"):format(yards(d)) or "Walk it with Harvest mode on (every nameplate, off the screen too)" }
	elseif chosen and chosen.travel then
		lines = { chosen.name, table.concat(chosen.cols or {}, "  ") }
	elseif chosen then
		local all = bs.factLines(chosen, sub.placed)
		lines = { join({ all[1], all[2] }, "  "), join({ all[3], all[#all] ~= all[3] and all[#all] or nil }, "  ") }
	else
		lines = { ent.place.fromPointer and (zoneName(map) or "Map") or "None here" }
	end
	for i = 1, 8 do
		local f = UI.facts[i]
		if lines[i] then
			-- the thing's name, in gold, is the preview's heading: Body; its lines Small
			f:SetFontObject(lines[i]:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetText(lines[i])
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", UI.mini, "BOTTOMLEFT", 4, -4 - (i - 1) * 16)
			f:SetWidth(UI.mini:GetWidth() - 8)
			f:Show()
		else
			f:Hide()
		end
	end
end
-- the d-pad on the Map: the nearest thing of the set in that direction (within 60 degrees of it)
function UI.mapMove(dx, dy)
	local ent = nav:Top()
	local map = ent.place.map
	local from = UI.mapChosen and centreOf(UI.mapChosen, map) or UI.mapGround
	if not from then
		local _, px, py = player()
		from = px and { x = px, y = py }
	end
	if not from then return end
	local best, bd
	for _, it in ipairs(UI.mapSet or {}) do
		local c = centreOf(it, map)
		if c and it ~= UI.mapChosen then
			local vx, vy = c.x - from.x, c.y - from.y
			local d = math.sqrt(vx * vx + vy * vy)
			if d > 0 and (vx * dx + vy * dy) / d >= 0.5 and (not bd or d < bd) then best, bd = it, d end
		end
	end
	if best then
		ent.camera = nil
		ent.cursor = best.key
		if ent.place.from then ent.place.from.cursor = best.key end
		UI.drawMapPlace(ent)
	end
end
-- Unwalked, in the Map's More: the nearest unwalked ground from the player (else the chosen thing)
function UI.mapUnwalked()
	local ent = nav:Top()
	local map = ent.place.map
	local m = C.Map(map)
	if not (m and C.Ready()) then return end
	local _, px, py = player()
	local from = px and { x = px, y = py } or (UI.mapChosen and centreOf(UI.mapChosen, map))
	if not from then return end
	local e = G.Nearest(m, C.Clear(map), from.x, from.y, 1)[1]
	if not e then return end
	ent.camera = nil
	ent.cursor = "ground:" .. (e.row * m.cols + e.col)
	UI.drawMapPlace(ent)
end
-- Mouse coordinates and hit rectangles use the same clipped viewport and art scale as placeMarks.
local MP = bs.MP or {}
function MP.point()
	local v = UI.view
	local l, t = v:GetLeft(), v:GetTop()
	if not (l and t) then return end
	local x, y = GetCursorPosition()
	local scale = v:GetEffectiveScale()
	return x / scale - l, t - y / scale
end
function MP.hits(x, y)
	local f, hits, at = UI.shownOn, {}, {}
	if not (f and x and x >= 0 and y >= 0 and x <= UI.mini:GetWidth() and y <= UI.mini:GetHeight()) then return hits end
	for i, k in ipairs(E.marks) do
		if k.e and k.size and UI.pinShown[i] and math.abs(x - UI.ox - k.x * f.CW / f.m.w) <= k.size / 2
			and math.abs(y - UI.oy - k.y * f.CH / f.m.h) <= k.size / 2 then
			local id = keyOf(k.e)
			if not at[id] then
				at[id] = { id = id, name = nameOf(k.e), pins = {} }
				hits[#hits + 1] = at[id]
			end
			table.insert(at[id].pins, i)
		end
	end
	table.sort(hits, function(a, b) return a.id < b.id end)
	return hits
end
function MP.same(a, b)
	if not a or not b or #a ~= #b then return false end
	for i = 1, #a do if a[i].id ~= b[i].id then return false end end
	return true
end
function MP.clear()
	for _, h in ipairs(MP.over or {}) do
		for _, i in ipairs(h.pins) do pins[i]:SetBlendMode("BLEND"); pins[i]:SetVertexColor(1, 1, 1) end
	end
	MP.over, MP.x = nil, nil
	if GameTooltip:IsOwned(UI.mini) then GameTooltip:Hide() end
end
function MP.hover(x, y)
	local f = UI.shownOn
	if not f then return MP.clear() end
	if MP.x == x and MP.y == y and MP.ox == UI.ox and MP.oy == UI.oy and MP.cw == f.CW and MP.marks == E.marks then return end
	MP.clear()
	MP.x, MP.y, MP.ox, MP.oy, MP.cw, MP.marks = x, y, UI.ox, UI.oy, f.CW, E.marks
	local hits = MP.hits(x, y)
	MP.over = hits
	if MP.down and not MP.same(MP.down, hits) then MP.down = nil end
	if #hits == 0 then return end
	GameTooltip:SetOwner(UI.mini, "ANCHOR_CURSOR")
	for _, h in ipairs(hits) do
		for _, i in ipairs(h.pins) do
			pins[i]:SetBlendMode(MP.down and "BLEND" or "ADD")
			local light = MP.down and 0.65 or 1
			pins[i]:SetVertexColor(light, light, light)
		end
		GameTooltip:AddLine(h.name)
	end
	GameTooltip:Show()
end
function MP.select(ent, id)
	if nav:Top() ~= ent then return end
	for _, it in ipairs(UI.mapSet or {}) do
		if it.e and keyOf(it.e) == id then
			ent.cursor = it.key
			if ent.place.from then ent.place.from.cursor = it.key end
			UI.drawMapPlace(ent)
			return
		end
	end
end
function MP.click(ent, hits)
	if #hits == 1 then return MP.select(ent, hits[1].id) end
	if #hits > 1 then
		local counts = {}
		for _, h in ipairs(hits) do counts[h.name] = (counts[h.name] or 0) + 1 end
		if WC.InCombat() then
			local list = {}
			for _, h in ipairs(hits) do
				local label = counts[h.name] > 1 and ("%s (%s)"):format(h.name, h.id) or h.name
				list[#list + 1] = { label, function() MP.select(ent, h.id) end }
			end
			return WC.ShowMenu(list, UI.mini)
		end
		MenuUtil.CreateContextMenu(UI.mini, function(_, root)
			for _, h in ipairs(hits) do
				local label = h.name
				if counts[label] > 1 then label = ("%s (%s)"):format(label, h.id) end
				root:CreateButton(label, function() MP.select(ent, h.id) end)
			end
		end)
	end
end
-- Keep the world point (wx, wy) under the viewport point (x, y); only map edges constrain it.
-- Move the existing canvas and marks, not the page model or its expensive place/heat data.
function MP.camera(x, y, wx, wy, px)
	local s, ent = E.cur, nav:Top()
	if not (s and ent.place.kind == "map") then return end
	local rw, rh = s.VW / px, s.VH / (px * s.m.w * s.layer.layerHeight / s.layer.layerWidth / s.m.h)
	s.cx, s.cy = E.bound(wx + (0.5 - x / s.VW) * rw, wy + (0.5 - y / s.VH) * rh, px, s.m, s.layer, s.VW, s.VH)
	s.px = px
	ent.camera = { x = s.cx, y = s.cy, px = px }
	E.target, E.easing = s, false
	E.apply(s)
	UI.drawFog()
	placeMarks()
	drawArrow()
end
function MP.world(x, y)
	local f = UI.shownOn
	return (x - UI.ox) / f.CW * f.m.w, (y - UI.oy) / f.CH * f.m.h
end
function MP.update()
	local x, y = MP.point()
	if not x or nav:Top().place.kind ~= "map" then return end
	if MP.drag then
		if MP.drag.ent == nav:Top() and E.cur and (x ~= MP.drag.x or y ~= MP.drag.y) then
			MP.drag.x, MP.drag.y = x, y
			MP.camera(x, y, MP.drag.wx, MP.drag.wy, E.cur.px)
		end
	else MP.hover(x, y) end
end
function MP.stop(self)
	MP.clear()
	MP.down, MP.drag = nil, nil
	self:SetScript("OnUpdate", nil)
end
-- the map a place's Map shows: a zone's list its zone, a thing's page where it was seen (here
-- first), else the player's
function UI.mapOf(ent)
	local p = ent.place
	if p.set == "zone" and type(p.arg) == "number" then return p.arg end
	if p.kind == "thing" then
		local e = M.thingOf(p.key)
		local pmap = player()
		if e then return (pmap and e.maps[pmap]) and pmap or lastMap(e) end
	end
	return player()
end

bs.E, bs.laid, bs.MP = E, laid, MP
bs.pins, bs.shadows, bs.fogs = pins, shadows, fogs
bs.drawArrow, bs.noMap = drawArrow, noMap
local W = WC.Perf.Wrap
bs.frame, bs.drawMap = W("Compendium frame", frame), W("Compendium preview map", drawMap)
UI.layShapes, UI.drawMapPlace, UI.drawFog = W("Compendium shapes", UI.layShapes), W("Compendium map place", UI.drawMapPlace), W("Compendium fog", UI.drawFog)
