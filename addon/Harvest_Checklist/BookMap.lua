-- Compendium map canvas: camera easing (E), pin/shape/heat geometry (laid),
-- fog-of-war renderer (FOG_FILE), and pointer hover/click/zoom/pan (MP).
local C = HarvestChecklist
local B, T, R, S = C.Book, C.Places, C.Game, WC.Style
local Store, Fmt, P = C.BookStore, C.BookFormat, C.BookPlaces
local keyOf, nameOf, entryAtlas = Fmt.keyOf, Fmt.nameOf, Fmt.entryAtlas
local player, ART = Fmt.player, Fmt.ART
local spent, pace, prepare, heatOf = Store.spent, Store.pace, Store.prepare, Store.heatOf
local Map = WC.Kept("HarvestChecklist/BookMap")
C.BookMap = Map
local host = Map.host
Map.pinShown = Map.pinShown or {}
Map.fogShown = Map.fogShown or 0
Map.fogLaid = Map.fogLaid or {}
local function top() return host and host.top() end
function Map.bind(callbacks)
	host = callbacks
	Map.host = callbacks
end

local MARGIN = 0.2      -- the preview's map frames its thing and the player with a fifth of margin
local PIN, DIM_PIN = 16, C.MapArt.LOOK.dimSize

local LOOK = C.MapArt.LOOK -- the maps' one palette: a place's inside and edge, the heat map
local ARROW = LOOK.arrow
local G = C.Grid

local E = Map.E or { marks = {} }
local pins, shadows = Map.pins or {}, Map.shadows or {}
local function texture(pool, i, layer, sub)
	local t = pool[i]
	if not t then
		t = Map.marks:CreateTexture(nil, layer or "ARTWORK", nil, sub)
		pool[i] = t
	end
	t:Show()
	return t
end
local function trimPins(n)
	for i = #Map.pinShown, n + 1, -1 do
		if Map.pinShown[i] then pins[i]:Hide(); shadows[i]:Hide() end
		Map.pinShown[i] = nil
	end
end

local function drawArrow()
	local on = Map.shownOn
	local pmap, ppx, ppy = player()
	if not (on and pmap == on.map and ppx) then return Map.arrow:Hide() end
	Map.arrow:ClearAllPoints()
	Map.arrow:SetPoint("CENTER", Map.canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	Map.arrow:SetRotation(R.Facing() or 0)
	Map.arrow:Show()
end

local function noMap()
	Store.asking("map",nil)
	if E.motion then E.motion:Release(Map.canvas) end
	E.binding, E.layersChanged, E.cur = nil, nil, nil
	Map.mini:Hide()
	Map.shownOn, E.target, E.scale, E.easing, E.sub = nil, nil, nil, false, nil
	E.marks = {}
	trimPins(0)
	E.laid = nil
	E.shapes = {}
	E.heatKey, E.drawn, E.weak = nil, nil, nil
	E.fused, E.fusedDim, E.fusedEdge = nil, nil, nil
	Map.layShapes()
	if Map.ring then Map.ring:Hide() end
	Map.arrow:Hide()
end

-- Move the canvas, not its viewport. Keep the displayed geometry for
-- pointer hits and marks without allocating a new table every frame.
function E.apply(s)
	local m, layer, VW, VH = s.m, s.layer, s.VW, s.VH
	local scale = s.px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	if scale ~= E.scale then
		E.scale = scale
		Map.canvas:SetSize(CW, CH)
		Map.art:Layout(scale)
	end
	local ox, oy = VW / 2 - s.cx / m.w * CW, VH / 2 - s.cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	Map.canvas:ClearAllPoints()
	Map.canvas:SetPoint("TOPLEFT", Map.view, "TOPLEFT", ox, -oy)
	Map.ox, Map.oy = ox, oy
	Map.art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	local on = Map.shownOn or {}
	on.map, on.m, on.CW, on.CH = s.map, m, CW, CH
	Map.shownOn = on
end
local placeMarks
-- The three coordinates share one half-pixel arrival boundary. Until
-- then, scale the existing fog and shapes instead of laying them out.
function E.arrived()
	local s = E.cur
	if not s then return true end
	local px = E.zoom:Get()
	return math.abs(E.x:Target()-E.x:Get())*px < .5
		and math.abs(E.y:Target()-E.y:Get())*px < .5
		and math.abs(E.zoom:Target()/px-1)*math.max(s.VW,s.VH) < .5
end
function E.paint(group)
	local s = E.cur
	if not s or not group:CanMove(Map.canvas) then return end
	local moving = not (E.x:Settled() and E.y:Settled() and E.zoom:Settled())
	local arrived = E.easing and not moving
	E.easing = moving
	s.cx, s.cy, s.px = E.x:Get(), E.y:Get(), E.zoom:Get()
	E.apply(s)
	if E.layersChanged then
		E.layersChanged = nil
		Map.layShapes()
	elseif Map.fogMap then Map.drawFog() end
	placeMarks()
	drawArrow()
	if arrived and Map.mini:IsVisible() and not WC.Motion.Reduced and Map.ring and Map.ring:IsShown() and Map.ring.pulse then
		Map.ring.pulse:Play()
	end
end
local function cameraTo(cx, cy, px, now)
	if not E.motion then
		E.motion = WC.Motion.Group(Map.mini, {
			arrived = function() return E.arrived() end,
			onCommit = function(g) E.paint(g) end,
		})
	end
	local binding = E.motion:Bind(Map.canvas, E.cur.map)
	if E.binding ~= binding then
		E.binding = binding
		local pan = {curve="exp", tau=.09, binding=binding}
		E.x, E.y = E.motion:Track(pan), E.motion:Track(pan)
		E.zoom = E.motion:Track({curve="exp", tau=.09, log=true, value=1, binding=binding})
		now = true
	end
	E.x:To(cx, now)
	E.y:To(cy, now)
	E.zoom:To(px, now)
end

-- the view of map framing box (yards: x0, y0, x1, y1, or nil for the whole map): the box with a
-- fifth of margin, never closer than the art's own pixels, never wider than the whole map; eased to
-- from the framing shown on the same map and size, else shown at once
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
	local VW, VH = Map.mini:GetWidth(), Map.mini:GetHeight()
	if not m or VW < 10 or VH < 10 then return nil end
	local sameMap = E.cur and E.cur.map == map
	local layer = sameMap and Map.art.layer or Map.art:Draw(map)
	if not layer then return nil end
	if not sameMap then
		E.scale = nil
		Map.art:Shade()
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
	local ent = top()
	local taller = VH > VW * layer.layerHeight / layer.layerWidth
	local floorScale = (ent.place.kind ~= "map" and box ~= nil and taller) and E.cover(m, layer, VW, VH) or whole
	local px = math.max(floorScale, VW / span)
	local camera = ent.place.kind == "map" and ent.camera
	if camera then cx, cy, px = camera.x, camera.y, math.max(whole, camera.px) end
	cx, cy = E.bound(cx, cy, px, m, layer, VW, VH)
	local glide = not camera and sameMap and E.cur.hadBox and E.cur.VW == VW and E.cur.layer == layer
	if not sameMap then
		E.cur, E.target = {map=map, m=m}, {}
		E.easing = false
	end
	E.cur.layer, E.cur.VW, E.cur.VH, E.cur.hadBox = layer, VW, VH, box ~= nil
	E.target.cx, E.target.cy, E.target.px = cx, cy, px
	cameraTo(cx, cy, px, not glide)
	return true
end

-- the marks at the framing shown: each pin its icon over its own soft shadow (no plate behind it,
-- the player, 2026-12-04); the chosen one larger with a gold ring. A set of marks is laid once (its
-- icons, sizes, colours: E.laid) and each frame of the camera's ease only moves them (the Map's
-- hundred pins were laid anew every frame of an ease, 2026-12-04); one out of view is hidden.
placeMarks = function()
	local f = Map.shownOn
	if not f then return end
	if E.laid == E.marks and E.paintW == f.CW and E.paintH == f.CH and E.paintMap == f.map
		and E.paintX == Map.ox and E.paintY == Map.oy and E.paintVW == E.cur.VW and E.paintVH == E.cur.VH then return end
	E.paintW, E.paintH, E.paintMap = f.CW, f.CH, f.map
	E.paintX, E.paintY, E.paintVW, E.paintVH = Map.ox, Map.oy, E.cur.VW, E.cur.VH
	local m = f.m
	Map.scaleShapes(f.CW / m.w)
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
			Map.pinShown[i] = true
			sh:ClearAllPoints()
			sh:SetPoint("CENTER", t, "CENTER", 1, -1)
			if t.look ~= look then
				t.look = look
				t:SetDrawLayer(k.lit and "OVERLAY" or "ARTWORK", 2)
				-- a mark of ours drawn as the game atlas it names, with its tint (Style.Mark)
				local atlas, tint = S.Mark(k.atlas)
				for _, tex in ipairs({ sh, t }) do
					if k.locationKind == "reference" then tex:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
					elseif atlas and WC.HasAtlas(atlas) then tex:SetAtlas(atlas)
					elseif k.file then tex:SetTexture(k.file)
					else tex:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
					tex:SetSize(size, size)
				end
				t:SetDesaturated(tint ~= nil or k.locationKind == "reference")
				t:SetVertexColor(tint and tint[1] or 1, tint and tint[2] or 1, tint and tint[3] or 1)
				t:SetAlpha(k.other and 0.5 or 1)
				sh:SetVertexColor(0, 0, 0)
				sh:SetAlpha(0.6)
			end
		end
		trimPins(#marks)
	end
	local ringed
	-- only what lies in view (a pin's width round it) is shown: the Map holds every thing of its set
	local x0, y0 = -(Map.ox or 0) - PIN, -(Map.oy or 0) - PIN
	local x1, y1 = x0 + Map.mini:GetWidth() + 2 * PIN, y0 + Map.mini:GetHeight() + 2 * PIN
	local shown = Map.pinShown
	for i, k in ipairs(marks) do
		local x, y = k.x / m.w * f.CW, k.y / m.h * f.CH
		local inView = not (x < x0 or x > x1 or y < y0 or y > y1)
		if inView then
			-- a pin holds its CENTER point alone: set again, it moves (no ClearAllPoints)
			pins[i]:SetPoint("CENTER", Map.canvas, "TOPLEFT", x, -y)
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
		Map.ring:SetSize(s, s)
		Map.ring:ClearAllPoints()
		Map.ring:SetPoint("CENTER", Map.canvas, "TOPLEFT", ringed.x + s * 12 / 64, -ringed.y - s * 13 / 64)
		Map.ring:Show()
	else
		Map.ring:Hide()
	end
end

-- The chosen thing's true shapes (E.shapes: { shape, fill, edge }), the open edge of where it moves
-- (the Map only) and, while it is on, its heat map, on Map.shapes: a frame over the art and the fog
-- and under the pins, scaled to the canvas's pixels a yard (Map.scaleShapes, the camera's one call a
-- frame of its ease). Each is a layer: laid once, in yards, into a frame of its own when it is first
-- shown, a slice a frame in the page's slice (Map.layWork), and after that only shown or hidden (a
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
local laid = Map.laid or { pool = {}, want = {}, slots = {}, SPAN = 1.4, use = 0, RANK = { fill = 1, fused = 1, heat = 2, edge = 3, open = 4 } }
laid.RANK.fused = 1
laid.FUSED_SEEN = laid.FUSED_SEEN or { dim = false }
laid.FUSED_DIM = laid.FUSED_DIM or { dim = true }
function laid.texAt(l, i)
	l.tex.used = math.max(i, l.tex.used or 0)
	local t = l.tex[i]
	if not t then
		t = l.frame:CreateTexture(nil, "ARTWORK")
		l.tex[i] = t
	end
	if l.kind~="fused" then t:Show() end
	return t
end
function laid.lineAt(l, i)
	l.lines.used = math.max(i, l.lines.used or 0)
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
-- The saved layer and its occupancy must describe the same walk and season.
function Map.heatView(hk, a, d, placed)
	local k = d or false
	local key = hk.npc .. ":" .. hk.map
	local kept = a and a.views and a.views[k]
	if kept ~= nil then
		Store.setHeat(key,placed,kept)
		return kept or nil
	end
	if a then
		Store.want("map", "view:" .. key, Store.RANK.view, function()
			local v = Store.occView(a, d, pace) or false
			return function()
				Store.setHeat(key,placed,v)
				Store.keep(key,"heat")
			end
		end, a, k, function() return C.Places.OccupancyKept(C.Facts(),hk.map,hk.npc) == a and E.drawn == d and E.sub and E.sub.placed == placed end)
	end
	return Store.heatView(key,placed) or nil
end
-- The open edge uses the same occupancy as the layer it borders.
function Map.openFor(hk, a, d)
	if not (a and d) then return nil end
	local kept = a.open and a.open[d]
	if kept ~= nil then return kept or nil end
	Store.want("map","open:"..hk.npc..":"..hk.map,Store.RANK.open,function()
		Store.openEdge(a,d,hk.map,pace)
	end,a,d,function() return C.Places.OccupancyKept(C.Facts(),hk.map,hk.npc)==a end)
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
		C.MapArt.PaintDensity(l.key, l.look.dim, l.frame, 0, 0, 1, 1, function()
			nt = nt + 1
			return laid.texAt(l, nt)
		end, pace)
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
	S.HideUnused(l.tex, nt, pace)
	S.HideUnused(l.lines, nl, pace)
	l.nt, l.nl, l.done = nt, nl, true
end
-- Swap the complete layer set at once, including a switch from shapes to fused art.
function laid.show()
	if laid.shown == laid.subject and (#laid.jobs > 0 or E.waiting and #laid.want == 0) then return end
	local on, counts = {}, { fills = 0, lines = 0, heats = 0, opens = 0, fused = 0 }
	laid.shown = laid.subject
	for _, w in ipairs(laid.want) do
		if w.layer.done then on[w.layer] = true end
	end
	local name = { fill = "fills", fused = "fused", edge = "lines", open = "opens", heat = "heats" }
	for _, l in ipairs(laid.pool) do
		if l.on ~= on[l] then l.on = on[l]; l.frame:SetShown(l.on == true) end
		if l.on then
			local c = name[l.kind]
			counts[c] = counts[c] + ((l.kind == "edge" or l.kind == "open") and l.nl or l.nt)
		end
	end
	laid.counts = counts
end
-- the layers waiting, laid in the page's slice, first in it (what is shown); true when it laid
function Map.layWork()
	if not (laid.jobs and laid.jobs[1]) then return false end
	local done = false
	while laid.jobs[1] and not spent() do
		local l = laid.jobs[1]
		local ok, err = coroutine.resume(l.co)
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
local raster = {key="map layers",combat=true}
function raster.step(stop,n)
	if not (host and host.isPageVisible() and Map.mini and Map.mini:IsShown()) then return true end
	Store.setSliceEnd(stop)
	Map.layWork()
	n.frame = WC.WorkStats.frames
	return not laid.jobs[1]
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
function Map.layShapes(live)
	local f = Map.shownOn
	-- the heat map: its occupancy, held to the ground drawn (occView), and where it moves the edge
	-- open on ground never looked at (Store.openEdge), the heat map on or off
	local occ = E.heatKey and f and heatOf(E.heatKey)
	local heat = Map.heat and E.heatKey and f and Map.heatView(E.heatKey, occ, E.drawn, E.sub and E.sub.placed) or nil
	local open = occ and E.weak and Map.openFor(E.heatKey, occ, E.weak) or nil
	laid.shapes, laid.heat, laid.drawn = {}, heat, E.drawn
	local want = {}
	if f then
		if E.fused then
			want[#want + 1] = { kind = "fused", key = E.fused.paint or E.fused, look = E.fusedDim and laid.FUSED_DIM or laid.FUSED_SEEN, slot = 0 }
			if E.fused.outline then
				laid.shapes[1] = E.fused.outline
				want[#want + 1] = { kind = "edge", key = E.fused.outline, look = E.fusedEdge or LOOK.fusedEdge, slot = 0 }
			end
		end
		for i, sp in ipairs(E.shapes or {}) do
			laid.shapes[#laid.shapes + 1] = sp.shape
			want[#want + 1] = { kind = "fill", key = sp.shape, look = sp.fill, slot = i }
			if sp.edge then want[#want + 1] = { kind = "edge", key = sp.shape, look = sp.edge, slot = i } end
		end
		-- the open edge only on the Map: at the preview's scale its dashes read as noise (the critic, 2026-12-05)
		local ent = top()
		if open and ent and ent.place.kind == "map" then want[#want + 1] = { kind = "open", key = open, look = LOOK.roamEdge, slot = 0 } end
		if heat then want[#want + 1] = { kind = "heat", key = heat, slot = 0 } end
	end
	-- each wanted layer: the one laid of it, else a layer neither wanted nor standing in for one (the
	-- longest unshown first), else a new one, laid in the page's slice
	local thing = E.thing or ""
	laid.subject = thing .. ":" .. tostring(f and f.map)
	local taken = {}
	for _, l in ipairs(laid.pool) do
		if l.on and laid.shown == laid.subject then taken[l] = true end
	end
	for _, w in ipairs(want) do
		w.slot = thing .. ":" .. w.kind .. ":" .. w.slot
		for _, l in ipairs(laid.pool) do
			if l.kind == w.kind and l.key == w.key and sameLook(l.look, w.look) and l.slot == w.slot then w.layer = l break end
		end
		if w.layer then taken[w.layer] = true end
	end
	local k = f and f.CW / f.m.w
	for _, w in ipairs(want) do
		if not w.layer then
			local l
			for _, o in ipairs(laid.pool) do
				if not taken[o] and (not l or o.used < l.used) then l = o end
			end
			if not l then
				l = { frame = WC.ChildFrame("Frame", Map.shapes, true), tex = {}, lines = {}, used = 0 }
				l.frame:Hide()
				l.frame:SetPoint("TOPLEFT")
				l.frame:SetSize(1, 1)
				laid.pool[#laid.pool + 1] = l
			end
			taken[l] = true
			l.kind, l.key, l.look, l.slot, l.done, l.k = w.kind, w.key, w.look, w.slot, false, k
			l.frame:SetFrameLevel(Map.shapes:GetFrameLevel() + laid.RANK[w.kind])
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
	if Map.marks and Map.shapes then
		local needLevel = Map.shapes:GetFrameLevel() + laid.RANK.open + 1
		if Map.marks:GetFrameLevel() < needLevel then Map.marks:SetFrameLevel(needLevel) end
	end
	if k then Map.scaleShapes(k) end
	raster.live = live
	WC.Schedule(raster,laid.jobs[1] and 0 or nil)
end
-- the canvas at k pixels a yard: the layers scaled to it; their lines set again once the camera
-- has settled past laid.SPAN from the scale they were set at
function Map.scaleShapes(k)
	Map.shapes:SetScale(k)
	if E.easing then return end
	for _, l in ipairs(laid.pool) do
		if l.on and l.nl and l.nl > 0 and (k / l.k > laid.SPAN or l.k / k > laid.SPAN) then laid.thicken(l, k) end
	end
end
-- the heat map on or off (More or the map's Heat button)
function Map.toggleHeat()
	Map.heat = not Map.heat
	if host then host.onRedraw() end
end
-- Initial map work (shape, walks, heat) not yet drawn reports into Compendium's
-- single header progress bar via Store.loading.R ("map"). Live re-solves of an
-- already-drawn layer are strictly filtered out by `missing[p]`.
local MAP_WORDS = { shape = "Working out where it is", walks = "Working out where it walks", heat = "Working out the heat" }
local MAP_ORDER = { "shape", "walks", "heat" }
local PART = { extent = "shape", fill = "shape", fused = "shape", outline = "shape", edge = "shape", tiers = "walks" }
function Map.waitState()
	local ent = top()
	local onMap = ent and ent.place.kind == "map"
	if E.reference then return nil end
	local placed = E.sub and E.sub.e and E.sub.placed
	if not (Map.mini and Map.mini:IsShown() and (placed or E.fused)) then return nil end
	local drawn = {}
	for _, l in ipairs(laid.pool) do
		if l.on then drawn[l.kind] = true end
	end
	local missing = {
		shape = not (drawn.fill or drawn.fused),
		walks = placed and Store.walksUnknown(placed) or false,
		heat = Map.heat and not drawn.heat or false,
	}
	local function part(kind)
		local p
		if kind == "occupancy" then p = Map.heat and "heat" or onMap and "walks" or nil
		elseif kind == "open" then p = onMap and "walks" or nil
		elseif kind == "view" or kind == "heat" then p = Map.heat and "heat" or nil
		else p = PART[kind] end
		return p and missing[p] and p or nil
	end
	-- Layers swap together. Report completed layers until the first view is visible.
	for _, l in ipairs(laid.jobs or {}) do
		local p = part(l.kind)
		if p then return MAP_WORDS[p], #laid.want - #laid.jobs, #laid.want end
	end
	local seen, done, total, counted, any = {}, 0, 0, true, false
	Store.eachJob("map", function(slot, size)
		local p = part(slot:match("^(%a+):"))
		if p then
			any, seen[p] = true, true
			if size and size[2] and size[2] > 0 then
				done = done + math.min(size[1] or 0, size[2])
				total = total + size[2]
			else
				counted = false
			end
		end
	end)
	if not any then return nil end
	local words
	for _, kind in ipairs(MAP_ORDER) do
		if seen[kind] then words = MAP_WORDS[kind] break end
	end
	if counted and total > 0 then return words, done, total end
	return words, 0, 0
end
Store.loading.reader("map", {
	words = function() return (Map.waitState()) or MAP_WORDS.shape end,
	forPlace = function(ent)
		local k = ent.place.kind
		return k == "map" or k == "thing" or k == "home" or ent.place.set == "nearby" or ent.place.set == "zone"
	end,
	pending = function() return Map.waitState() ~= nil end,
	progress = function()
		local _, d, t = Map.waitState()
		return d or 0, t or 0
	end,
})

-- One published view per requesting surface (Book map or side panel). Surfaces showing
-- the same subject share the record and the worker slot.
Map.views = Map.views or {}
local views = Map.views
local function cached(e, map)
	local pack, key, source = C.Fused.Lookup(e.npc, map)
	if not pack then return end
	local facts = C.Facts and C.Facts()
	for _, rec in pairs(views) do
		if rec.pack == pack and rec.key == key and rec.facts == facts then return rec, pack, key, source, facts end
	end
	return nil, pack, key, source, facts
end

function Map.peekFused(e, map)
	local rec = cached(e, map)
	return rec and rec.view
end

function Map.resolveFused(e, map, asker)
	local rec, pack, key, source, facts = cached(e, map)
	if not pack then return end
	local npc = e.npc
	-- Appends extend the next pass. Only a source replacement retires a worker.
	local rev = T.EvidenceRev(facts,npc,map)
	local samples = facts and facts.passCount[map]
	local dim = source == "shipped" and not T.HasLiveEvidence(facts, map, npc) and (e.unseen or not (e.maps and e.maps[map]))
	if rec and rec.rev == rev and (not samples or not rec.view or rec.view.cursor == samples) then
		if asker then views[asker] = rec end
		return rec.view, dim, false
	end
	if asker then
		local slot = "fused:" .. key
		local j = Store.want(asker,slot,0,function()
			local fp = rec and rec.entry or C.Fused.Get(npc,map,pace)
			local old = rec and rec.view
			local prior = old or fp and Store.checkpoint.resume(key,fp,facts,samples)
			local view = fp and C.Fused.MergeLive(fp,facts,map,C.Map(map),pace,prior)
			local changed = not old or not view or view.paint~=old.paint or view.outline~=old.outline
			if changed and view then
				if view.shape then G.ShapeBox(view.shape) end
				if view.outline and (not old or view.outline~=old.outline) then
					G.ShapeBox(view.outline)
					G.Outline(view.outline,pace)
				end
			end
			pace()
			local published = {pack=pack,key=key,facts=facts,rev=view and view.rev or rev,entry=fp,view=view}
			return function(askers)
				local nextPass = published.rev~=T.EvidenceRev(facts,npc,map) or view and view.cursor<(facts.passCount[map] or 0)
				local accepted = old or T.EvidenceRev(facts,npc,map)==rev
				if accepted then
					for surface in pairs(askers) do views[surface] = published end
					if view and (not prior or prior.cursor~=view.cursor) then
						Store.checkpoint.passesFor(key,fp,view,facts,map)
					end
					if changed then Store.countPatch() end
				end
				if askers.map then
					if nextPass or not accepted then Map.refresh = true end
					if old and view and E.fused==old then
						E.fused,E.drawn = view,view.outline or view.shape
						if changed then Map.layShapes(true) end
						return false
					end
				end
				return changed and accepted
			end
		end,facts,pack,function() return C.Facts()==facts and C.Fused.Lookup(npc,map)==pack end)
		j.live = rec~=nil
	end
	return rec and rec.view, dim, true
end

-- A patrol can have stationary siblings. The personal solve supplies
-- those pins while the packed reducer owns the moving ground.
function Map.usesFused(sub)
	local p = sub and sub.placed
	return p and (p.packed or p.moved and sub.e and C.Fused.Header(sub.e.npc,sub.map))
end
function Map.refreshLive()
	if not Map.refresh then return end
	Map.refresh = nil
	local sub = E.sub
	if Map.usesFused(sub) then Map.resolveFused(sub.e,sub.map,"map") end
end

local function boxOf(sub)
	local map, placed = sub.map, sub.placed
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
	if placed then
		for _, p in ipairs(placed.spots) do take(p.x, p.y, 10) end
		for _, p in ipairs(B.Apart(placed)) do shaped(p) end
		if placed.weak then shaped({ shape = placed.weak }) end
	end
	if not x0 then return nil end
	return { x0, y0, x1, y1 }
end
-- each frame while a framing holds the player: the camera's target follows the player's place as
-- it changes (the page's own redraws come at most every half second, and only when words change:
-- a target moved only then stepped, the camera's ease chasing each step, the player, 2026-12-04);
-- nothing laid again but the framing, nothing done while the player stands still
function E.follow()
	local sub = E.sub
	local ent = top()
	if not (sub and not sub.whole and Map.mini:IsShown()) or (ent and ent.camera) then return end
	local pmap, px, py = player()
	if pmap ~= sub.map or not px or (px == E.atX and py == E.atY) then return end
	E.atX, E.atY = px, py
	if frame(sub.map, boxOf(sub)) and E.zoom:Settled() and E.x:Settled() and E.y:Settled() then
		E.motion:Flush()
	end
end
-- Compare the actual pin stream. Rows and their enclosing lists may be new on every draw.
local function pin(layers, p, e, atlas, lit, other)
	local kind = layers.reference and "reference" or "spot"
	if layers == E then
		E.pinCount = E.pinCount + 1
		local old = E.marks[E.pinCount]
		if old and old.x == p.x and old.y == p.y and old.e == e and old.atlas == atlas and old.lit == lit and old.other == other and old.locationKind == kind then return end
		E.laid = nil
		E.marks[E.pinCount] = { x=p.x, y=p.y, e=e, atlas=atlas, lit=lit, other=other, locationKind=kind }
	else
		layers.marks[#layers.marks + 1] = { x=p.x, y=p.y, e=e, atlas=atlas, lit=lit, other=other, locationKind=kind }
	end
end
-- The panel and Book share the same marks and layers.
function Map.placeLayers(sub, layers, asker, heat)
	local placed = sub.placed
	layers.shapes, layers.heatKey, layers.drawn, layers.weak, layers.one, layers.waiting = {}, nil, nil, nil, nil, nil
	layers.fused, layers.fusedDim, layers.fusedEdge = nil, nil, nil
	layers.reference = placed and placed.reference or nil
	layers.thing = not layers.reference and sub.e and keyOf(sub.e) .. ":" .. sub.map or nil
	if asker then Store.asking(asker,layers.thing) end
	if layers.reference then
		layers.thing = nil
		for _, p in ipairs(placed.spots) do pin(layers, p, nil, nil, true, true) end
		return
	end
	if placed and placed.observations then
		layers.drawn = placed.drawn
		layers.shapes[1] = {shape=placed.drawn, fill=LOOK.area, edge=LOOK.areaEdge}
		return
	end
	if Map.usesFused(sub) then
		for _,p in ipairs(placed.spots) do pin(layers,p,sub.e,entryAtlas(sub.e),true,placed.claimed) end
		local view, dim, merging = Map.resolveFused(sub.e, sub.map, asker)
		layers.waiting = merging or nil
		if view then
			layers.fused, layers.fusedDim = view, dim
			layers.fusedEdge = C.MapArt.FusedEdgeColor(dim)
			layers.drawn = view.outline or view.shape
		end
		return
	end
	if placed and sub.e and #placed.spots > 0 and not placed.moved and #placed.areas == 0 then
		for _, p in ipairs(placed.spots) do pin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
		return
	end
	if placed then
		if placed.drawn == nil then prepare(placed) end -- one not from the solver (the Map's ground)
		layers.drawn = B.Drawn(placed)
		local one = sub.e and Store.extentFor(sub, placed, asker)
		layers.waiting = Store.walksUnknown(placed) or (sub.e and placed.extent == nil)
		Store.tiersFor(sub.e, sub.map, placed, asker)
		layers.one = one or nil
		if placed.weak then layers.weak = placed.weak end
		if one then
			local f, ed = LOOK.area, LOOK.areaEdge
			local half = placed.claimed and 0.5 or 1
			-- the heat carries the inside when on: the fill steps back so its amber and red read
			local fa = (f[4] or 1) * half * (heat and 1 / 3 or 1)
			layers.shapes[#layers.shapes + 1] = { shape = one.shape, fill = { f[1], f[2], f[3], fa }, edge = { ed[1], ed[2], ed[3], (ed[4] or 1) * half } }
		elseif not sub.e and placed.apart then
			layers.shapes[1] = { shape = placed.apart, fill = LOOK.area, edge = LOOK.areaEdge }
		end
	end
	if placed and not sub.e then
		for _, p in ipairs(placed.spots) do pin(layers, p, nil, sub.atlas or ART.quest, true) end
	end
	if placed and sub.e then
		for _, p in ipairs(placed.spots) do pin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
	end
	if placed and sub.e and sub.e.npc then layers.heatKey = { npc = sub.e.npc, map = sub.map } end
	for i, layer in ipairs(layers.shapes) do
		local shape = layer.shape
		if not shape.fill then
			layers.waiting = true
			Store.want(asker, "fill:" .. tostring(layers.thing) .. ":" .. i, Store.RANK.extent,
				function() G.Fill(shape, pace) end, shape)
		end
	end
end

local function drawMap(sub)
	local ent = top()
	if not (sub and sub.map and C.Map(sub.map)) then
		if host and host.isWaiting() and E.page == ent then return end
		return noMap()
	end
	E.page = ent
	Map.mini:Show()
	local box = not sub.whole and boxOf(sub) or nil
	if not frame(sub.map, box) then return noMap() end
	E.sub = sub
	E.atX, E.atY = select(2, player())
	local selectedKey = sub.e and keyOf(sub.e)
	E.pinCount = 0
	for _, it in ipairs(sub.set or {}) do
		if it.e and it.map == sub.map and it.placed and not it.placed.reference and (not selectedKey or keyOf(it.e) ~= selectedKey) then
			for _, p in ipairs(it.placed.spots) do pin(E, p, it.e, entryAtlas(it.e), nil, it.placed.claimed) end
		end
	end
	Map.placeLayers(sub, E, "map", Map.heat)
	for i = #E.marks, E.pinCount + 1, -1 do E.marks[i], E.laid = nil, nil end
	if E.laid ~= E.marks then E.pinRevision = (E.pinRevision or 0) + 1 end
	E.layersChanged = true
	E.motion:Flush()
end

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
local fogs = Map.fogs or {}
-- how many of fogs may be shown: the pieces past those laid now are hidden up to it, never the
-- whole pool again (every draw of a list, the fog off, walked the thousands of a map laid once)
-- a thing of the set's place on map: { x, y } yards (its first spot, else area, else patch)
local function centreOf(it, map)
	local p = it.map == map and it.placed
	return p and Store.anchor(p,map) or nil
end
function Map.mapStops(ent)
	local out = {}
	for _, it in ipairs(host and host.getItems() or {}) do
		if (it.e or it.travel) and centreOf(it, ent.place.map) then out[#out + 1] = it end
	end
	return out
end
-- the fog over the map's unwalked cells, at the framing shown (drawn again when its scale changed)
-- The fog is laid at one scale over the cells in view and a third of a view round them, and while its
-- map's ground walked is as laid (C.ClearStamp), the camera within Map.FOG_SPAN of that scale and the
-- view inside what was laid, it is only scaled (Map.fog:SetScale), never laid again (each frame of a
-- zoom, and each step on the Map, laid it anew, 2026-12-04). Laying it is spread: the view's rows
-- from its middle out, then the margin round them, a few milliseconds a frame (Map.fogMore; the whole
-- at once made the Map's push 8 to 10 ms on the real journal, 5 of them the fog).
Map.FOG_SPAN = 1.4
-- one row's pieces from column c0 to c1, after the n laid (Map.fogCtx: the map and the scale laid at)
function Map.fogRow(row, c0, c1)
	local x = Map.fogCtx
	G.Fog(x.m, x.clear, row, c0, c1, function(half, a, b, kind, right)
		local n = x.n + 1
		x.n = n
		local t = fogs[n]
		if not t then
			t = Map.fog:CreateTexture(nil, "ARTWORK")
			fogs[n] = t
		end
		t:Show()
		if n > Map.fogShown then Map.fogShown = n end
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
		local topY = row * x.ch + half * x.ch / 2
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", Map.fog, "TOPLEFT", a * x.cw / 2, -topY)
		t:SetPoint("BOTTOMRIGHT", Map.fog, "TOPLEFT", math.min((b + 1) * x.cw / 2, x.CW), -math.min(topY + x.ch / 2, x.CH))
	end)
end
-- Paint the visible rows first, under the same deadline as the rest of the page.
function Map.fogMore()
	local x = Map.fogCtx
	if not (x and x.left) then return end
	while x.at <= #x.left and not spent() do
		local seg = x.left[x.at]
		x.at = x.at + 1
		Map.fogRow(seg[1], seg[2], seg[3])
	end
	if x.at > #x.left then
		x.left = nil
		for i = x.n + 1, Map.fogShown do fogs[i]:Hide() end
		Map.fogShown = x.n
	end
end
function Map.drawFog()
	local f, map = Map.shownOn, Map.fogMap
	local m = map and C.Map(map)
	if f and m and f.map == map then
		local s = G.CELL
		local cw, ch = s / m.w * f.CW, s / m.h * f.CH
		-- the cells in view (the canvas's part the view shows)
		local vx, vy, vw, vh = -(Map.ox or 0), -(Map.oy or 0), Map.mini:GetWidth(), Map.mini:GetHeight()
		local c0, c1 = math.max(0, math.floor(vx / cw)), math.min(m.cols - 1, math.floor((vx + vw) / cw))
		local r0, r1 = math.max(0, math.floor(vy / ch)), math.min(m.rows - 1, math.floor((vy + vh) / ch))
		local L = Map.fogLaid
		local kb = f.CW / m.w
		local stamp = C.ClearStamp(map)
		if L.map == map and L.stamp == stamp and L.kb and (E.easing or kb / L.kb < Map.FOG_SPAN and L.kb / kb < Map.FOG_SPAN)
			and c0 >= L.c0 and c1 <= L.c1 and r0 >= L.r0 and r1 <= L.r1 then
			Map.fog:SetScale(kb / L.kb)
			return
		end
		Map.fog:SetScale(1)
		local mc, mr = math.ceil(vw / cw / 3), math.ceil(vh / ch / 3)
		local C0, C1 = math.max(0, c0 - mc), math.min(m.cols - 1, c1 + mc)
		local R0, R1 = math.max(0, r0 - mr), math.min(m.rows - 1, r1 + mr)
		-- what is laid: the view's cells now, its margin in the frames after (Map.fogMore), counted laid
		-- from now (the camera's first moves inside it only scale it: laying the whole again for a
		-- margin a frame away made each frame of an ease cost the push again)
		L.map, L.stamp, L.kb, L.c0, L.c1, L.r0, L.r1 = map, stamp, kb, C0, C1, R0, R1
		local x = { m = m, clear = C.Clear(map), cw = cw, ch = ch, CW = f.CW, CH = f.CH, n = 0, left = {}, at = 1 }
		Map.fogCtx = x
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
	else
		Map.fogCtx, Map.fogLaid.map = nil, nil
		for i = 1, Map.fogShown do fogs[i]:Hide() end
		Map.fogShown = 0
	end
end
-- the Map drawn: the chosen thing (or ground) framed with the player, every thing of the set a pin,
-- the chosen lit, the fog, the footer chrome via host.onMapPlace
function Map.drawMapPlace(ent)
	local map = ent.place.map
	C.Walk(map)
	local stops = Map.mapStops(ent)
	local subject = ent.place.subject
	if subject and (subject.e or subject.travel) then
		local found
		for _, it in ipairs(stops) do
			if (subject.travel and subject.key == it.key) or (subject.e and it.e and keyOf(it.e) == keyOf(subject.e)) then found = it break end
		end
		if not found then stops[#stops + 1] = subject; found = subject end
		if not ent.cursor then ent.cursor = found.key end
	end
	Map.mapSet = stops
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
	Map.mapChosen, Map.mapGround = chosen, ground
	Map.fogMap = C.Map(map) and map or nil
	local sub = chosen and { e = chosen.e, map = map, placed = chosen.placed, atlas = chosen.atlas, set = stops }
		or { map = map, set = stops, placed = ground and { spots = {}, areas = { { x = ground.x, y = ground.y,
			shape = G.BoxShape(ground.x - G.CELL / 2, ground.y - G.CELL / 2, ground.x + G.CELL / 2, ground.y + G.CELL / 2) } } } or nil }
	if not chosen and not ground and subject then sub.placed = subject.placed end
	drawMap(sub)
	Map.drawFog()
	if WC.Mouse() and Map.mini:IsMouseOver() and not Map.mini:GetScript("OnUpdate") then
		Map.mini:GetScript("OnEnter")(Map.mini)
	end
	if host and host.onMapPlace then host.onMapPlace(ent, sub, chosen, ground, E.reference) end
end
-- the d-pad on the Map: the nearest thing of the set in that direction (within 60 degrees of it)
function Map.mapMove(dx, dy)
	local ent = top()
	local map = ent.place.map
	local from = Map.mapChosen and centreOf(Map.mapChosen, map) or Map.mapGround
	if not from then
		local _, px, py = player()
		from = px and { x = px, y = py }
	end
	if not from then return end
	local best, bd
	for _, it in ipairs(Map.mapSet or {}) do
		local c = centreOf(it, map)
		if c and it ~= Map.mapChosen then
			local vx, vy = c.x - from.x, c.y - from.y
			local d = math.sqrt(vx * vx + vy * vy)
			if d > 0 and (vx * dx + vy * dy) / d >= 0.5 and (not bd or d < bd) then best, bd = it, d end
		end
	end
	if best then
		ent.camera = nil
		ent.cursor = best.key
		if ent.place.from then ent.place.from.cursor = best.key end
		Map.drawMapPlace(ent)
	end
end
-- Unwalked, in the Map's More: the nearest unwalked ground from the player (else the chosen thing)
function Map.mapUnwalked()
	local ent = top()
	local map = ent.place.map
	local m = C.Map(map)
	if not (m and C.Ready()) then return end
	local _, px, py = player()
	local from = px and { x = px, y = py } or (Map.mapChosen and centreOf(Map.mapChosen, map))
	if not from then return end
	local e = G.Nearest(m, C.Clear(map), from.x, from.y, 1)[1]
	if not e then return end
	ent.camera = nil
	ent.cursor = "ground:" .. (e.row * m.cols + e.col)
	Map.drawMapPlace(ent)
end
-- Mouse coordinates and hit rectangles use the same clipped viewport and art scale as placeMarks.
local MP = Map.MP or {}
function MP.point()
	local v = Map.view
	local l, t = v:GetLeft(), v:GetTop()
	if not (l and t) then return end
	local x, y = GetCursorPosition()
	local scale = v:GetEffectiveScale()
	return x / scale - l, t - y / scale
end
function MP.hits(x, y)
	local f, hits, at = Map.shownOn, {}, {}
	if not (f and x and x >= 0 and y >= 0 and x <= Map.mini:GetWidth() and y <= Map.mini:GetHeight()) then return hits end
	for i, k in ipairs(E.marks) do
		if k.e and k.size and Map.pinShown[i] and math.abs(x - Map.ox - k.x * f.CW / f.m.w) <= k.size / 2
			and math.abs(y - Map.oy - k.y * f.CH / f.m.h) <= k.size / 2 then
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
	MP.over, MP.x, MP.view = nil, nil, nil
	if GameTooltip:IsOwned(Map.mini) then GameTooltip:Hide() end
end
function MP.hover(x, y)
	local f = Map.shownOn
	if not f then return MP.clear() end
	if MP.x == x and MP.y == y and MP.ox == Map.ox and MP.oy == Map.oy and MP.cw == f.CW and MP.marks == E.pinRevision and MP.view == E.fused then return end
	MP.clear()
	MP.x, MP.y, MP.ox, MP.oy, MP.cw, MP.marks = x, y, Map.ox, Map.oy, f.CW, E.pinRevision
	local hits = MP.hits(x, y)
	MP.over, MP.view = hits, E.fused
	if MP.down and not MP.same(MP.down, hits) then MP.down = nil end
	local coverage, detail
	if E.fused and x >= 0 and y >= 0 and x <= Map.mini:GetWidth() and y <= Map.mini:GetHeight() then
		local a,b = MP.world(x,y)
		if a >= 0 and a < f.m.w and b >= 0 and b < f.m.h then
			coverage, detail = C.Fused.Coverage(E.fused,a,b)
		end
	end
	if #hits == 0 and not coverage then return end
	GameTooltip:SetOwner(Map.mini, "ANCHOR_CURSOR")
	for _, h in ipairs(hits) do
		for _, i in ipairs(h.pins) do
			pins[i]:SetBlendMode(MP.down and "BLEND" or "ADD")
			local light = MP.down and 0.65 or 1
			pins[i]:SetVertexColor(light, light, light)
		end
		GameTooltip:AddLine(h.name)
	end
	if coverage then GameTooltip:AddLine(coverage) end
	if detail then GameTooltip:AddLine(detail) end
	GameTooltip:Show()
end
function MP.select(ent, id)
	if top() ~= ent then return end
	for _, it in ipairs(Map.mapSet or {}) do
		if it.e and keyOf(it.e) == id then
			ent.cursor = it.key
			if ent.place.from then ent.place.from.cursor = it.key end
			Map.drawMapPlace(ent)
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
			return WC.ShowMenu(list, Map.mini)
		end
		MenuUtil.CreateContextMenu(Map.mini, function(_, root)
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
	local s, ent = E.cur, top()
	if not (s and ent and ent.place.kind == "map") then return end
	local rw, rh = s.VW / px, s.VH / (px * s.m.w * s.layer.layerHeight / s.layer.layerWidth / s.m.h)
	s.cx, s.cy = E.bound(wx + (0.5 - x / s.VW) * rw, wy + (0.5 - y / s.VH) * rh, px, s.m, s.layer, s.VW, s.VH)
	s.px = px
	ent.camera = { x = s.cx, y = s.cy, px = px }
	E.target.cx, E.target.cy, E.target.px, E.easing = s.cx, s.cy, s.px, false
	cameraTo(s.cx, s.cy, px, true)
	E.motion:Flush()
end
function MP.world(x, y)
	local f = Map.shownOn
	return (x - Map.ox) / f.CW * f.m.w, (y - Map.oy) / f.CH * f.m.h
end
function MP.update()
	local x, y = MP.point()
	local ent = top()
	if not x or not ent or ent.place.kind ~= "map" then return end
	if MP.drag then
		if MP.drag.ent == ent and E.cur and (x ~= MP.drag.x or y ~= MP.drag.y) then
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
local function bindScripts()
	local mini = Map.mini
	mini:SetScript("OnEnter", function(self)
		local ent = top()
		if WC.Mouse() and ent and ent.place.kind == "map" then self:SetScript("OnUpdate", MP.update); MP.update() end
	end)
	mini:SetScript("OnLeave", function(self)
		MP.down = nil
		MP.clear()
		if not MP.drag then self:SetScript("OnUpdate", nil) end
	end)
	mini:SetScript("OnHide", MP.stop)
	mini:SetScript("OnMouseWheel", function(_, delta)
		local s = E.cur
		local x, y = MP.point()
		local ent = top()
		if not (WC.Mouse() and Map.shownOn and x and s and ent and ent.place.kind == "map") or MP.drag then return end
		local wx, wy = MP.world(x, y)
		local fit = E.fit(s.m, s.layer, s.VW, s.VH)
		local px = math.max(fit, math.min(math.max(fit, 16 * s.layer.layerWidth / s.m.w), s.px * 2 ^ (delta / 3)))
		MP.camera(x, y, wx, wy, px)
	end)
	mini:SetScript("OnMouseDown", function(_, button)
		local ent = top()
		if button ~= "LeftButton" or not ent or ent.place.kind ~= "map" then return end
		local x, y = MP.point()
		MP.down, MP.ent, MP.x = MP.hits(x, y), ent, nil
		MP.hover(x, y)
	end)
	mini:SetScript("OnDragStart", function(self)
		local x, y = MP.point()
		local ent = top()
		if not (x and Map.shownOn and ent and ent.place.kind == "map") then return end
		MP.clear()
		MP.down = nil
		local wx, wy = MP.world(x, y)
		MP.drag = { ent = ent, wx = wx, wy = wy }
		self:SetScript("OnUpdate", MP.update)
	end)
	mini:SetScript("OnDragStop", function(self)
		if MP.drag then MP.update(); MP.stop(self) end
		if self:IsMouseOver() then self:SetScript("OnUpdate", MP.update) end
	end)
	mini:SetScript("OnDoubleClick", function(_, button)
		local ent = top()
		if button ~= "LeftButton" or not WC.Mouse() or not ent or ent.place.kind ~= "map" then return end
		local hits = MP.hits(MP.point())
		if #hits == 1 and ent.cursor == hits[1].id and host then host.onOpen(P.thing(hits[1].id)) end
	end)
	mini:SetScript("OnMouseUp", function(self, button)
		local ent = top()
		if not WC.Mouse() or not ent or ent.place.kind ~= "map" then return end
		if button == "RightButton" then return host and host.onMore(self) end
		if button ~= "LeftButton" then return end
		local down, downEnt = MP.down, MP.ent
		MP.down, MP.x = nil, nil
		if not down or MP.drag or downEnt ~= ent then return end
		local hits = MP.hits(MP.point())
		if MP.same(down, hits) then MP.click(downEnt, hits) end
	end)
end
function Map.build(parent, inset)
	inset = inset or 2
	Map.mini = CreateFrame("Button", nil, parent)
	Map.mini:SetPoint("TOPLEFT", inset, -inset)
	Map.mini:Hide()
	Map.view = CreateFrame("Frame", nil, Map.mini)
	Map.view:SetAllPoints()
	Map.view:SetClipsChildren(true)
	Map.canvas = CreateFrame("Frame", nil, Map.view)
	Map.canvas:SetSize(1, 1)
	local artFrame = CreateFrame("Frame", nil, Map.canvas)
	artFrame:SetAllPoints()
	Map.art = C.MapArt.New(artFrame)
	Map.fog = CreateFrame("Frame", nil, Map.canvas)
	Map.fog:SetAllPoints()
	Map.fog:SetFrameLevel(artFrame:GetFrameLevel() + 1)
	Map.shapes = CreateFrame("Frame", nil, Map.canvas)
	Map.shapes:SetPoint("TOPLEFT")
	Map.shapes:SetSize(1, 1)
	Map.shapes:SetFrameLevel(artFrame:GetFrameLevel() + 2)
	Map.marks = CreateFrame("Frame", nil, Map.canvas)
	Map.marks:SetAllPoints()
	-- Strictly above Map.shapes + max shape rank (open = 4) so outlines never paint over stationary pins
	Map.marks:SetFrameLevel(Map.shapes:GetFrameLevel() + 5)
	Map.arrow = Map.marks:CreateTexture(nil, "OVERLAY", nil, 7)
	if R.Atlas("UI-WorldMapArrow") then Map.arrow:SetAtlas("UI-WorldMapArrow") else Map.arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	Map.arrow:SetSize(ARROW, ARROW)
	Map.ring = Map.marks:CreateTexture(nil, "OVERLAY", nil, 3)
	Map.ring:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
	Map.ring:Hide()
	local pulse = Map.ring:CreateAnimationGroup()
	local a1 = pulse:CreateAnimation("Alpha")
	a1:SetFromAlpha(1)
	a1:SetToAlpha(0.35)
	a1:SetDuration(0.12)
	a1:SetOrder(1)
	local a2 = pulse:CreateAnimation("Alpha")
	a2:SetFromAlpha(0.35)
	a2:SetToAlpha(1)
	a2:SetDuration(0.18)
	a2:SetOrder(2)
	Map.ring.pulse = pulse
	local rim = CreateFrame("Frame", nil, Map.mini)
	rim:SetAllPoints()
	rim:SetFrameLevel(Map.marks:GetFrameLevel() + 2)
	S.BarkRim(rim, -3, -3, -3, -3)
	WC.MarkIgnored(Map.mini)
	Map.mini:EnableMouse(true)
	Map.mini:EnableMouseWheel(true)
	Map.mini:RegisterForDrag("LeftButton")
	bindScripts()
end
function Map.frame() return Map.mini end
function Map.isShown() return Map.mini and Map.mini:IsShown() or false end
function Map.width() return Map.mini:GetWidth() end
function Map.height() return Map.mini:GetHeight() end
function Map.setSize(w, h) Map.mini:SetSize(w, h) end
function Map.setHeight(h) Map.mini:SetHeight(h) end
function Map.isHeat() return Map.heat and true or false end
function Map.setHeat(on) Map.heat = on and true or false end
function Map.heatKey() return E.heatKey end
function Map.subject() return E.sub end
function Map.drawnFor(e, map) return E.sub and E.sub.e == e and E.sub.map == map and E.drawn or nil end
function Map.stops() return Map.mapSet end
function Map.chosen() return Map.mapChosen end
function Map.ground() return Map.mapGround end
function Map.markRefresh() Map.refresh = true end
function Map.clearFog() Map.fogMap = nil; Map.drawFog() end
function Map.stopPointer() if Map.mini then MP.stop(Map.mini) end end
function Map.follow() E.follow() end
-- the map a place's Map shows: a zone's list its zone, a thing's page where it was seen (here
-- first), else the player's
function Map.mapOf(ent)
	local p = ent.place
	if p.set == "zone" and type(p.arg) == "number" then return p.arg end
	if p.kind == "thing" then
		local e = P.thingOf(p.key)
		if e then return Store.lastMap(e) end
	end
	return player()
end

Map.E, Map.laid, Map.MP = E, laid, MP
Map.pins, Map.shadows, Map.fogs = pins, shadows, fogs
Map.drawArrow, Map.noMap = drawArrow, noMap
if Map.mini then bindScripts() end
local W = WC.Perf.Wrap
Map.drawMap = W("Compendium preview map", drawMap)
Map.layShapes, Map.drawMapPlace, Map.drawFog = W("Compendium shapes", Map.layShapes), W("Compendium map place", Map.drawMapPlace), W("Compendium fog", Map.drawFog)
