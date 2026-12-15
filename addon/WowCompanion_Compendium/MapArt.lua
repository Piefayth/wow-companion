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
-- Palette and fused color ramps live in HarvestChecklist.BookLayers (BookLayers.lua).
local A = {}
WowCompanionCompendium = WowCompanionCompendium or {}
WowCompanionCompendium.MapArt = A
local C = HarvestChecklist
local R = C.Game -- every read of the game's (Game.lua)
local Layers = C.BookLayers
local OVERLAYS = WowCompanionCompendium.MapOverlays -- by map art, its overlays (tools/make_map_overlays.py)

-- BookMap and MapView share the square-root ramp so low densities stay distinct.
-- Unseen shipped entries (dim = true) use pure Rec.601 luminance desaturation at half alpha.
-- Runs use inclusive cell ends. Both canvases paint the same rectangles, in their own transforms.
function A.PaintDensity(view, dim, frame, ox, oy, sx, sy, texture, pace)
	local step, maxQ = view.step or 4, view.maxQ or 15
	local w, h = step * sx, step * sy
	for j, row in pairs(view.rows) do
		for q = 1, #row, 4 do
			local t = texture()
			t:SetColorTexture(Layers.FusedColor(row[q + 2], maxQ, dim, row[q + 3]))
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
	for i = n + 1, self.shown[1] do self.tiles[i]:Hide() end
	for i = k + 1, self.shown[2] do self.overlays[i]:Hide() end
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

-- Shared map art capability for Core's WC.MapView (ErrandsRoute, Chat side panel).
if WC and WC.Provide then
	WC.Provide("mapArt", "Compendium", {
		new = function(parent) return A.New(parent) end,
		look = function() return Layers and Layers.LOOK or nil end,
		size = function(map) return C.Map and C.Map(map) or nil end,
		paintDensity = A.PaintDensity,
	}, { rank = 10 })
end

return A
