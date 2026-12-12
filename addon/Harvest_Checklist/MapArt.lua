-- A map's art as Blizzard's map canvas tiles it (Blizzard_MapCanvasDetailLayer.lua), with every
-- overlay its art has, tiled as MapExplorationDataProvider.lua tiles the explored ones but whatever
-- the character explored (the client's tables, MapOverlays.lua: an alt that has been nowhere sees
-- whole maps; the player, 2026-12-09), on a frame of ours: the Compendium's preview and Map
-- (BookTab.lua), the Errands' route. The overlays lie on one sublevel in the tables' order: which of
-- their flags is the game's isDrawOnTopLayer is unmeasured (tools/make_map_overlays.py).
-- A.New(parent) -> art; art:Draw(uiMapID) lays the map's pieces (its art layer, or nil when it has
-- none), art:Layout(scale) sizes and places them at scale (the frame's units an art pixel),
-- art:Cull(x0, y0, x1, y1) shows only those overlapping that part of the map (0-1), art:Shade()
-- draws them dimmer and greyer, the ground pins stand out against (the Compendium's).
-- A.LOOK is the maps' one palette, each colour held to a floor by tools/test_checklist_window.py.
local A = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.MapArt = A
local R = HarvestChecklist.Game -- every read of the game's (Game.lua)
local OVERLAYS = HarvestChecklist.MapOverlays -- by map art, its overlays (tools/make_map_overlays.py)

-- What the maps draw over the art, one palette (the player,
-- 2026-12-04: "the contrast of most iconography and area highlighting ... is so low that it's often
-- hard to see what is trying to be expressed"; tools/test_checklist_window.py holds each to a floor
-- so it cannot drift faint again). Colours are r, g, b, a. No dark disc under the icons: tried and
-- removed (the player, 2026-12-04: "black circles for contrast was lazy, looks like shit - I would've
-- rather had low contrast than circles around icons").
A.LOOK = {
	fog = { 0.02, 0.03, 0.06, 0.6 },       -- over unwalked ground
	-- a place is its true shape, an opaque edge round a translucent inside (the player, 2026-12-04:
	-- "a true shape with optional heat map and borders opaque but inner translucent"), in the
	-- companion's bronze, never a bright yellow, and never the circle round it
	area = { 0.8, 0.6, 0.32, 0.38 },        -- where a creature may stand (its row lit): inside
	areaEdge = { 0.96, 0.78, 0.46, 1 },     -- and its edge
	-- where a creature that moves is Sure to be (Places' T.Tiers), inside: a pale ice, lighter than any
	-- water on the maps (a deeper blue read as an arm of Orgrimmar's pond, the critic, 2026-12-05), at
	-- the player's floor (the window test's FLOORS); its edge carries the tier
	roam = { 0.84, 0.94, 1, 0.28 },
	roamEdge = { 0.75, 0.9, 1, 1 },         -- and its edge, the one edge of where it moves
	weak = { 0.84, 0.94, 1, 0.16 },         -- where it Weakly may be: the same ice, fainter, no edge (its fill fades with its extent, BookTab)
	edge = 1.5,                             -- an edge's width, pixels
	-- the heat map: how often a creature was there when its ground was looked at (Places.lua's
	-- T.Occupancy), from rarely to always, blended between these; ground looked at often and never
	-- held it faintly grey. Amber to red, so it reads over the tan parchment and the orange ground
	-- (2026-12-09: amber-orange at 9-19% vanished there and only the 22% grey showed); heatFloor is the
	-- share of its alpha a square keeps at the fewest looks, so a square held is never fainter than grey
	heatLow = { 1, 0.72, 0.18, 0.5 },
	heatHigh = { 0.86, 0.08, 0.04, 0.85 },
	heatEmpty = { 0.55, 0.58, 0.62, 0.1 },
	heatFloor = 0.45,
	-- Unified continuous density ramp (Teal + Gold, approved Round 5): deep teal outer habitat ->
	-- vibrant mid teal -> warm bright gold peak density, with a subtle teal outer habitat contour.
	fusedLow = { 0.08, 0.56, 0.54, 0.24 },
	fusedMid = { 0.16, 0.78, 0.68, 0.46 },
	fusedHigh = { 0.98, 0.80, 0.24, 0.76 },
	fusedEdge = { 0.14, 0.72, 0.66, 0.78 },
	dimAlpha = 0.9,                         -- a pin not chosen
	dimSize = 13,                           -- its side (the chosen: the page's PIN)
	arrow = 22,                             -- the player's arrow's side
}

-- BookMap and MapView share the square-root ramp so low densities stay distinct.
-- Unseen shipped entries (dim = true) use pure Rec.601 luminance desaturation at half alpha.
-- Runs use inclusive cell ends. Both canvases paint the same rectangles, in their own transforms.
function A.PaintDensity(view, dim, frame, ox, oy, sx, sy, texture, pace)
	local step, maxQ = view.step or 4, view.maxQ or 15
	local w, h = step * sx, step * sy
	for j, row in pairs(view.rows) do
		for q = 1, #row, 3 do
			local t = texture()
			t:SetColorTexture(A.FusedColor(row[q + 2], maxQ, dim))
			t:ClearAllPoints()
			t:SetPoint("TOPLEFT", frame, "TOPLEFT", ox + row[q] * w, -(oy + j * h))
			t:SetSize((row[q + 1] - row[q] + 1) * w, h)
			if t.SetVertexOffset then
				for i = 1, 4 do t:SetVertexOffset(i, 0, 0) end
			end
			t:Show()
			pace()
		end
	end
end

function A.FusedColor(q, maxQ, dim)
	local look = A.LOOK
	local t = (maxQ and maxQ > 1) and (q - 1) / (maxQ - 1) or 1
	t = math.sqrt(math.max(0, math.min(t, 1)))
	local a, b, u
	if t <= 0.5 then
		a, b, u = look.fusedLow, look.fusedMid, t * 2
	else
		a, b, u = look.fusedMid, look.fusedHigh, (t - 0.5) * 2
	end
	local r = a[1] + (b[1] - a[1]) * u
	local g = a[2] + (b[2] - a[2]) * u
	local bl = a[3] + (b[3] - a[3]) * u
	local al = a[4] + (b[4] - a[4]) * u
	if dim then
		local lum = 0.299 * r + 0.587 * g + 0.114 * bl
		return lum, lum, lum, al * 0.5
	end
	return r, g, bl, al
end

function A.FusedEdgeColor(dim)
	local ed = A.LOOK.fusedEdge
	if dim then
		local lum = 0.299 * ed[1] + 0.587 * ed[2] + 0.114 * ed[3]
		return { lum, lum, lum, (ed[4] or 1) * 0.5 }
	end
	return ed
end

local Art = {}
Art.__index = Art

function A.New(parent)
	return setmetatable({ parent = parent, tiles = {}, overlays = {}, shown = { 0, 0 } }, Art)
end

local function texture(pool, i, parent, sub)
	local t = pool[i]
	if not t then
		t = parent:CreateTexture(nil, "BACKGROUND", nil, sub)
		pool[i] = t
	end
	t:Show()
	return t
end

function Art:Draw(map)
	local layers = R.ArtLayers(map)
	local layer = layers and layers[1]
	self.layer = layer
	local n, k = 0, 0
	if layer then
		local tw, th = layer.tileWidth, layer.tileHeight
		local cols, rows = math.ceil(layer.layerWidth / tw), math.ceil(layer.layerHeight / th)
		local files = R.ArtTiles(map, 1)
		for row = 0, rows - 1 do
			for col = 0, cols - 1 do
				n = n + 1
				local t = texture(self.tiles, n, self.parent, -8)
				t:SetTexture(files[row * cols + col + 1], nil, nil, "TRILINEAR")
				t.rect = { col * tw, row * th, tw, th }
			end
		end
		-- each overlay { width, height, x, y, then its files row by row }
		for _, o in ipairs(OVERLAYS[R.MapArtID(map)] or {}) do
			local w, h = o[1], o[2]
			local wide, tall = math.ceil(w / tw), math.ceil(h / th)
			for j = 1, tall do
				for i = 1, wide do
					-- a last piece is narrower than a tile, in a file the next power of two up
					local pw = i < wide and tw or (w % tw == 0 and tw or w % tw)
					local ph = j < tall and th or (h % th == 0 and th or h % th)
					local fw, fh = tw, th
					if i == wide then fw = 16 while fw < pw do fw = fw * 2 end end
					if j == tall then fh = 16 while fh < ph do fh = fh * 2 end end
					k = k + 1
					local t = texture(self.overlays, k, self.parent, -7)
					t:SetTexture(o[4 + (j - 1) * wide + i], nil, nil, "TRILINEAR")
					t:SetTexCoord(0, pw / fw, 0, ph / fh)
					t.rect = { o[3] + tw * (i - 1), o[4] + th * (j - 1), pw, ph }
				end
			end
		end
	end
	for i = n + 1, #self.tiles do self.tiles[i]:Hide() end
	for i = k + 1, #self.overlays do self.overlays[i]:Hide() end
	self.shown[1], self.shown[2] = n, k
	return layer
end

function Art:Layout(scale)
	for p, pool in ipairs({ self.tiles, self.overlays }) do
		for i = 1, self.shown[p] do
			local t, r = pool[i], pool[i].rect
			t:SetSize(r[3] * scale, r[4] * scale)
			t:SetPoint("TOPLEFT", self.parent, "TOPLEFT", r[1] * scale, -r[2] * scale)
		end
	end
end

-- the art under the pins drawn dimmer and a little greyer (the design, section 7: contrast comes
-- from the ground, never a plate behind each icon)
local SHADE, GREY = 0.8, 0.25
function Art:Shade()
	for p, pool in ipairs({ self.tiles, self.overlays }) do
		for i = 1, self.shown[p] do
			pool[i]:SetVertexColor(SHADE, SHADE, SHADE)
			pool[i]:SetDesaturation(GREY)
		end
	end
end

function Art:Cull(x0, y0, x1, y1)
	local layer = self.layer
	if not layer then return end
	for p, pool in ipairs({ self.tiles, self.overlays }) do
		for i = 1, self.shown[p] do
			local r = pool[i].rect
			local a, b = r[1] / layer.layerWidth, r[2] / layer.layerHeight
			local c, d = (r[1] + r[3]) / layer.layerWidth, (r[2] + r[4]) / layer.layerHeight
			pool[i]:SetShown(a < x1 and c > x0 and b < y1 and d > y0)
		end
	end
end

return A
