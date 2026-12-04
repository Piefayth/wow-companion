-- A map's art as Blizzard's map canvas tiles it (Blizzard_MapCanvasDetailLayer.lua), with the
-- explored overlays the world map shows (MapExplorationDataProvider.lua; not the ones shown only
-- under the mouse), on a frame of ours: Explore's map (Window.lua) and the Compendium's
-- (BookTab.lua). A.New(parent) -> art; art:Draw(uiMapID) lays the map's pieces (its art layer,
-- or nil when it has none), art:Layout(scale) sizes and places them at scale (the frame's units
-- an art pixel), art:Cull(x0, y0, x1, y1) shows only those overlapping that part of the map (0-1).
local A = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.MapArt = A

-- What the maps draw over the art, one palette for Explore's map and the Compendium's (the player,
-- 2026-12-04: "the contrast of most iconography and area highlighting ... is so low that it's often
-- hard to see what is trying to be expressed"; tools/test_checklist_window.py holds each to a floor
-- so it cannot drift faint again). Colours are r, g, b, a.
A.LOOK = {
	fog = { 0.02, 0.03, 0.06, 0.6 },       -- over unwalked ground
	area = { 1, 0.82, 0.3, 0.38 },          -- where a creature may stand (its row lit)
	faint = { 1, 0.82, 0.3, 0.18 },         -- the list's other things known only to an area
	roam = { 0.45, 0.7, 1, 0.32 },          -- where a creature roams: its patches
	roamEdge = { 0.75, 0.9, 1, 1 },         -- and their dashed edge
	halo = { 0, 0, 0, 0.7 },                -- a dark disc under every pin and the player's arrow
	haloScale = 1.7,                        -- its width, the icon's times this
	dimAlpha = 0.9,                         -- a pin not chosen
	dimSize = 13,                           -- its side (the chosen: the page's PIN)
	arrow = 22,                             -- the player's arrow's side
}
A.DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]] -- a white disc (Blizzard's portrait mask)

-- the dark disc of pool's i-th under an icon of side size at x, y of parent's TOPLEFT (layer
-- BORDER's top sublevel: over the areas' discs, under the icons)
function A.Halo(pool, i, parent, x, y, size)
	local t = pool[i]
	if not t then
		t = parent:CreateTexture(nil, "BORDER", nil, 7)
		t:SetTexture(A.DISC)
		pool[i] = t
	end
	t:SetVertexColor(unpack(A.LOOK.halo))
	local s = size * A.LOOK.haloScale
	t:SetSize(s, s)
	t:ClearAllPoints()
	t:SetPoint("CENTER", parent, "TOPLEFT", x, -y)
	t:Show()
	return t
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
	local layers = C_Map.GetMapArtLayers(map)
	local layer = layers and layers[1]
	self.layer = layer
	local n, k = 0, 0
	if layer then
		local tw, th = layer.tileWidth, layer.tileHeight
		local cols, rows = math.ceil(layer.layerWidth / tw), math.ceil(layer.layerHeight / th)
		local files = C_Map.GetMapArtLayerTextures(map, 1) or {}
		for row = 0, rows - 1 do
			for col = 0, cols - 1 do
				n = n + 1
				local t = texture(self.tiles, n, self.parent, -8)
				t:SetTexture(files[row * cols + col + 1], nil, nil, "TRILINEAR")
				t.rect = { col * tw, row * th, tw, th }
			end
		end
		for _, o in ipairs(C_MapExplorationInfo.GetExploredMapTextures(map) or {}) do
			if not o.isShownByMouseOver then
				local wide, tall = math.ceil(o.textureWidth / tw), math.ceil(o.textureHeight / th)
				for j = 1, tall do
					for i = 1, wide do
						-- a last piece is narrower than a tile, in a file the next power of two up
						local pw = i < wide and tw or (o.textureWidth % tw == 0 and tw or o.textureWidth % tw)
						local ph = j < tall and th or (o.textureHeight % th == 0 and th or o.textureHeight % th)
						local fw, fh = tw, th
						if i == wide then fw = 16 while fw < pw do fw = fw * 2 end end
						if j == tall then fh = 16 while fh < ph do fh = fh * 2 end end
						k = k + 1
						local t = texture(self.overlays, k, self.parent, o.isDrawOnTopLayer and -6 or -7)
						t:SetTexture(o.fileDataIDs[(j - 1) * wide + i], nil, nil, "TRILINEAR")
						t:SetTexCoord(0, pw / fw, 0, ph / fh)
						t.rect = { o.offsetX + tw * (i - 1), o.offsetY + th * (j - 1), pw, ph }
					end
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
