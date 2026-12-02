-- The checklist's tab in the Companion window (plan.md 6.2): a map of its own, never drawn
-- on Blizzard's world map or minimap (the player, 2026-12-02: "a dedicated duplicate map
-- that drills into the checklist"). The map's art as Blizzard's map canvas tiles it
-- (Blizzard_MapCanvasDetailLayer.lua, with the explored overlays of
-- MapExplorationDataProvider.lua), the player's arrow on it, and over a map with a grid its
-- cells: walked ones clear, the rest under a fog. It opens on where the player stands, the
-- cursor and the chosen cell the nearest unwalked; the chosen cell's details beside it.
-- Controller: the d-pad moves the cursor a cell (the page's pad.move), cross chooses the
-- cell under it; on a map with no grid (a continent) the cursor lights a zone, as the world
-- map does, and cross opens its map. Mouse: the pointer is the cursor, a click chooses or
-- opens. Triangle (a right click) is the menu: the nearest unwalked, out to the parent map,
-- into a child, back to where the player is. Square (the page's button) aims at the chosen
-- cell: Polestar's arrow and map pin when Polestar is loaded, WoW Companion: Pins' minimap
-- mark when that is. No key of its own (the Companion button opens everything). A walked
-- cell clears at once, and an aim at it is let go.
local C = HarvestChecklist
local G = C.Grid
local S = WC.Style

local DETAIL, HEAD, FOOT, EDGE = 250, 30, 22, 12 -- the details' width; the map well's heading band, cursor line, sides
local FOG = { 0.02, 0.03, 0.06, 0.55 } -- over unwalked ground: dimmed, its art still read through it
local ARROW = 18
local PIN_LAYER = "checklist"
local hidden = issecretvalue or function() return false end

local holder, map, art, fog, marks, detail, heading, under
local view, grid, layer -- the uiMapID shown, its grid (C.Map) or false, its art layer (C_Map.GetMapArtLayers)
local cursor            -- { x, y }, 0-1 on view; on a grid, a cell's centre
local chosen, aimed     -- { map, cell, col, row }
local dirty             -- the fog to draw again: a cell turned seen
local tiles, overlays, fogs = {}, {}, {}
local box, pick, glow, arrow

local DIRECTIONS = { "east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east" }
-- the compass word for a step east and south (the map's y runs south)
local function direction(east, south)
	local turn = math.atan2(south, east) / (2 * math.pi) * 8
	return DIRECTIONS[(math.floor(turn + 0.5) % 8) + 1]
end

-- a cell's centre in the 0-100 map coordinates players quote
local function spot(e)
	local s, m = G.CELL, C.Map(e.map)
	return (e.col + 0.5) * s / m.w * 100, (e.row + 0.5) * s / m.h * 100
end
local function cell(map, col, row)
	return { map = map, col = col, row = row, cell = row * C.Map(map).cols + col }
end
local function walked(e) return C.Seen(e.map)[e.cell] end

-- yards and the compass from the player to cell e, when they stand on its map
local function away(e)
	local map, px, py = C.Here()
	if map ~= e.map or not px then return nil end
	local s = G.CELL
	local east, south = (e.col + 0.5) * s - px, (e.row + 0.5) * s - py
	return ("%d yd %s"):format(math.floor(math.sqrt(east * east + south * south) + 0.5), direction(east, south))
end

-- the cell of the grid under the point x, y (0-1)
local function cellAt(x, y)
	local s = G.CELL
	return math.max(0, math.min(grid.cols - 1, math.floor(x * grid.w / s))),
		math.max(0, math.min(grid.rows - 1, math.floor(y * grid.h / s)))
end
-- the child map at the point x, y of the map shown, when it has art of its own
local function childAt(x, y)
	local info = C_Map.GetMapInfoAtPosition(view, x, y)
	if info and info.mapID ~= view and C_Map.GetMapArtLayers(info.mapID) then return info end
end

-- WoW Companion: Pins keeps one list, the agents' too: ours is the one marked ours
local function minimapPin(p)
	if not (WCPins and WCPins.List and WCPins.Set) then return end
	local keep = {}
	for _, q in ipairs(WCPins.List()) do
		if not q.checklist then keep[#keep + 1] = q end
	end
	keep[#keep + 1] = p
	WCPins.Set(keep)
end

local function letGo()
	if not aimed then return end
	aimed = nil
	if WC.Has("nav", "release") then WC.Use("nav").release() end
	if WC.Has("pins", "clear") then WC.Use("pins").clear(PIN_LAYER) end
	minimapPin(nil)
end

local function aim(e)
	local x, y = spot(e)
	local label = "Walk here (checklist)"
	aimed = e
	if WC.Has("nav", "aim") then WC.Use("nav").aim(e.map, x, y, label) end
	if WC.Has("pins", "set") then WC.Use("pins").set(PIN_LAYER, { { map = e.map, x = x, y = y, label = label } }) end
	minimapPin({ map = e.map, x = x, y = y, r = G.CELL / 2, label = label, checklist = true })
end

local function aimWords()
	local how = WC.Mouse() and "The button below" or WowCompanion_Glyph("PAD3")
	if WC.Has("nav", "aim") then return how .. " aims Polestar's arrow here." end
	if WC.Has("pins", "set") or WCPins then return how .. " pins it on the map." end
	return "Polestar's arrow or WoW Companion: Pins would point the way here."
end

-- a ring in parent, width wide, gap outside l, t, r, b (pixels from its top left), edged
-- dark a pixel each side so it reads on walked and unwalked ground alike: a cell is a few
-- pixels, so a mark round it stands clear of it
local function outline(parent, colour, width, gap, sub)
	local o = {}
	for i = 1, 8 do
		o[i] = parent:CreateTexture(nil, "OVERLAY", nil, i <= 4 and sub - 1 or sub)
		if i <= 4 then o[i]:SetColorTexture(0, 0, 0, 0.7) else o[i]:SetColorTexture(unpack(colour)) end
	end
	local function sides(l, t, r, b, w)
		return { { l - w, t - w, r + w, t }, { l - w, b, r + w, b + w }, { l - w, t, l, b }, { r, t, r + w, b } }
	end
	function o:Box(l, t, r, b)
		l, t, r, b = l - gap, t - gap, r + gap, b + gap
		local dark, lit = sides(l + 1, t + 1, r - 1, b - 1, width + 2), sides(l, t, r, b, width)
		for i = 1, 8 do
			local d = i <= 4 and dark[i] or lit[i - 4]
			self[i]:SetPoint("TOPLEFT", parent, "TOPLEFT", d[1], -d[2])
			self[i]:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", d[3], -d[4])
			self[i]:Show()
		end
	end
	function o:Hide() for i = 1, 8 do self[i]:Hide() end end
	return o
end

local function texture(pool, i, parent, layerName, sub)
	local t = pool[i]
	if not t then
		t = parent:CreateTexture(nil, layerName, nil, sub)
		pool[i] = t
	end
	t:Show()
	return t
end
local function hideFrom(pool, n) for i = n + 1, #pool do pool[i]:Hide() end end

-- the map's art in art pixels (tiles), and its explored overlays as the world map shows
-- them (not the ones shown only under the mouse)
local function drawArt()
	local layers = C_Map.GetMapArtLayers(view)
	layer = layers and layers[1]
	local n, k = 0, 0
	if layer then
		local tw, th = layer.tileWidth, layer.tileHeight
		local cols, rows = math.ceil(layer.layerWidth / tw), math.ceil(layer.layerHeight / th)
		local files = C_Map.GetMapArtLayerTextures(view, 1) or {}
		for row = 0, rows - 1 do
			for col = 0, cols - 1 do
				n = n + 1
				local t = texture(tiles, n, art, "BACKGROUND", -8)
				t:SetTexture(files[row * cols + col + 1], nil, nil, "TRILINEAR")
				t.rect = { col * tw, row * th, tw, th }
			end
		end
		for _, o in ipairs(C_MapExplorationInfo.GetExploredMapTextures(view) or {}) do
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
						local t = texture(overlays, k, art, "BACKGROUND", o.isDrawOnTopLayer and -6 or -7)
						t:SetTexture(o.fileDataIDs[(j - 1) * wide + i], nil, nil, "TRILINEAR")
						t:SetTexCoord(0, pw / fw, 0, ph / fh)
						t.rect = { o.offsetX + tw * (i - 1), o.offsetY + th * (j - 1), pw, ph }
					end
				end
			end
		end
	end
	hideFrom(tiles, n)
	hideFrom(overlays, k)
end
drawArt = WC.Perf.Wrap("Explore art", drawArt)

-- the fog over the grid's unseen cells, one texture a run of them along a row
local function drawFog()
	dirty = false
	local n = 0
	if grid and layer then
		local set = C.Seen(view)
		local W, H = map:GetWidth(), map:GetHeight()
		local cw, ch = G.CELL / grid.w * W, G.CELL / grid.h * H
		for row = 0, grid.rows - 1 do
			local top, foot = row * ch, math.min((row + 1) * ch, H)
			G.Runs(grid, set, row, function(a, b)
				n = n + 1
				local t = fogs[n]
				if not t then
					t = fog:CreateTexture(nil, "ARTWORK")
					t:SetColorTexture(unpack(FOG))
					fogs[n] = t
				end
				t:Show()
				t:SetPoint("TOPLEFT", fog, "TOPLEFT", a * cw, -top)
				t:SetPoint("BOTTOMRIGHT", fog, "TOPLEFT", math.min((b + 1) * cw, W), -foot)
			end)
		end
	end
	hideFrom(fogs, n)
end
drawFog = WC.Perf.Wrap("Explore fog", drawFog)

-- a cell's box in the map's pixels
local function cellBox(col, row)
	local W, H = map:GetWidth(), map:GetHeight()
	local cw, ch = G.CELL / grid.w * W, G.CELL / grid.h * H
	return col * cw, row * ch, math.min((col + 1) * cw, W), math.min((row + 1) * ch, H)
end

-- the zone under the cursor lit with Blizzard's own highlight art for it
-- (MapHighlightDataProvider.lua), on a map with no grid
local function drawGlow()
	glow:Hide()
	if grid or not cursor then return end
	local file, atlas, px, py, tx, ty, cx, cy = C_Map.GetMapHighlightInfoAtPosition(view, cursor.x, cursor.y)
	local W, H = map:GetWidth(), map:GetHeight()
	if atlas then
		local info = C_Texture.GetAtlasInfo(atlas)
		if not info then return end
		glow:SetAtlas(atlas)
		glow:SetSize(info.width * W / layer.layerWidth, info.height * H / layer.layerHeight)
		glow:ClearAllPoints()
		glow:SetPoint("CENTER", map, "TOPLEFT", (cx + 0.5 * tx) * W, -(cy + 0.5 * ty) * H)
		glow:Show()
	elseif file and file > 0 and tx > 0 and ty > 0 then
		glow:SetTexture(file, nil, nil, "TRILINEAR")
		glow:SetTexCoord(0, px, 0, py)
		glow:SetSize(tx * W, ty * H)
		glow:ClearAllPoints()
		glow:SetPoint("TOPLEFT", map, "TOPLEFT", cx * W, -cy * H)
		glow:Show()
	end
end

-- the line under the map: what the cursor is on
local function drawUnder()
	if not cursor then return under:SetText("") end
	if grid then
		local e = cell(view, cellAt(cursor.x, cursor.y))
		local x, y = spot(e)
		local where = away(e)
		under:SetText(("%.1f, %.1f   %s%s"):format(x, y, walked(e) and "walked" or "not walked", where and ("   " .. where) or ""))
		return
	end
	local child = childAt(cursor.x, cursor.y)
	under:SetText(child and child.name or "")
end

-- the cursor and the chosen cell
local function drawMarks()
	box:Hide()
	pick:Hide()
	if grid and cursor then box:Box(cellBox(cellAt(cursor.x, cursor.y))) end
	-- on a map of zones the controller's cursor is a point (the mouse's is the pointer)
	if not grid and cursor and not WC.Mouse() then
		local x, y = cursor.x * map:GetWidth(), cursor.y * map:GetHeight()
		box:Box(x - 1, y - 1, x + 1, y + 1)
	end
	if grid and chosen and chosen.map == view then pick:Box(cellBox(chosen.col, chosen.row)) end
	drawGlow()
	drawUnder()
end

-- the player's arrow, where the game puts them on the map shown
local function drawArrow()
	local pos = view and C_Map.GetPlayerMapPosition(view, "player")
	local facing = GetPlayerFacing()
	if not pos or hidden(pos.x) or hidden(pos.y) or pos.x < 0 or pos.x > 1 or pos.y < 0 or pos.y > 1 then return arrow:Hide() end
	arrow:ClearAllPoints()
	arrow:SetPoint("CENTER", map, "TOPLEFT", pos.x * map:GetWidth(), -pos.y * map:GetHeight())
	arrow:SetRotation(facing and not hidden(facing) and facing or 0)
	arrow:Show()
end

local function drawHeading()
	local info = C_Map.GetMapInfo(view)
	local name = info and info.name or ""
	if not C.Ready() then
		heading:SetText(("%s  %sreading the path you have walked...|r"):format(name, S.GREY))
	elseif grid then
		local _, n = C.Seen(view)
		heading:SetText(("%s  %s%d of %d seen|r"):format(name, S.GREY, n, grid.cols * grid.rows))
	else
		heading:SetText(("%s  %sno cells: a zone's map has them|r"):format(name, S.GREY))
	end
end

local function drawDetail()
	detail:HideFacts()
	detail.foot:SetShown(HarvestDB and HarvestDB.on == false)
	if not grid then
		local child = cursor and childAt(cursor.x, cursor.y)
		if not child then
			detail:ShowHead(false)
			detail.empty:SetText(WC.Mouse() and "Point at a zone to see its cells walked." or "Move the cursor onto a zone.")
			return
		end
		detail:ShowHead(true)
		detail.title:SetText(child.name)
		local m = C.Map(child.mapID)
		local _, n = C.Seen(child.mapID)
		detail.state:SetText(m and ("%d of %d cells seen"):format(n, m.cols * m.rows) or "No cells on this map.")
		detail:Fact(1, "Open", (WC.Mouse() and "A click" or WowCompanion_Glyph("PAD1")) .. " opens its map.")
		return
	end
	local e = chosen and chosen.map == view and chosen
	if not e then
		detail:ShowHead(false)
		detail.empty:SetText(WC.Mouse() and "Click a cell to choose it." or ("Move the cursor to a cell; " .. WowCompanion_Glyph("PAD1") .. " chooses it."))
		return
	end
	detail:ShowHead(true)
	local seen = walked(e)
	local x, y = spot(e)
	detail.title:SetText(seen and "Walked" or "Walk here")
	detail.state:SetText(seen and "You have been within reach of all of it." or away(e) or "You are not on this map.")
	detail:Fact(1, "Where", ("%.1f, %.1f"):format(x, y))
	-- a walked cell needs no reason; an unwalked one says why it is listed
	detail:Fact(2, seen and "Seen" or "Why", seen
		and ("Your path passed within %.0f yd of all of it: whatever stands there was sent to you."):format(G.RADIUS)
		or ("No path of yours has passed within %.0f yd of all of it, the reach in which the server sends what stands there (measured by nameplates)."):format(G.RADIUS))
	detail:Fact(3, "Aim", aimed and aimed.cell == e.cell and aimed.map == e.map and "Aimed at." or aimWords())
end

-- everything placed again at the map's size: the art fitted into the holder, whole
local function place()
	if not (layer and holder) then return end
	local W, H = holder:GetWidth(), holder:GetHeight()
	if W < 10 or H < 10 then return end
	local scale = math.min(W / layer.layerWidth, H / layer.layerHeight)
	map:SetSize(layer.layerWidth * scale, layer.layerHeight * scale)
	for _, pool in ipairs({ tiles, overlays }) do
		for _, t in ipairs(pool) do
			if t:IsShown() then
				local r = t.rect
				t:SetSize(r[3] * scale, r[4] * scale)
				t:SetPoint("TOPLEFT", art, "TOPLEFT", r[1] * scale, -r[2] * scale)
			end
		end
	end
	drawFog()
	drawMarks()
	drawArrow()
end

local function choose(col, row)
	chosen = cell(view, col, row)
	drawMarks()
	drawDetail()
end

local function moveTo(x, y)
	cursor = { x = math.max(0, math.min(1, x)), y = math.max(0, math.min(1, y)) }
	if grid then
		local col, row = cellAt(cursor.x, cursor.y)
		cursor.x, cursor.y = (col + 0.5) * G.CELL / grid.w, (row + 0.5) * G.CELL / grid.h
	end
	drawMarks()
	if not grid then drawDetail() end
end

-- the unwalked cell nearest the player when they stand on the map shown, else the cursor
local function nearest()
	if not (grid and C.Ready()) then return end
	local map, px, py = C.Here()
	if map ~= view or not px then
		if not cursor then return end
		px, py = cursor.x * grid.w, cursor.y * grid.h
	end
	local e = G.Nearest(grid, C.Seen(view), px, py, 1)[1]
	if not e then return end
	moveTo((e.col + 0.5) * G.CELL / grid.w, (e.row + 0.5) * G.CELL / grid.h)
	choose(e.col, e.row)
end

-- the map mapID shown, the cursor at x, y (0-1; else where the player stands on it, else
-- its middle), the chosen cell the nearest unwalked when the player stands there
local function go(mapID, x, y)
	view, grid = mapID, C.Map(mapID)
	drawArt()
	local pos = C_Map.GetPlayerMapPosition(view, "player")
	if not x and pos and not hidden(pos.x) and not hidden(pos.y) then x, y = pos.x, pos.y end
	place()
	drawHeading()
	moveTo(x or 0.5, y or 0.5)
	if grid and not (chosen and chosen.map == view) and pos then nearest() end
	drawDetail()
end

local function here()
	local map = C_Map.GetBestMapForUnit("player")
	if map and not hidden(map) and C_Map.GetMapArtLayers(map) then return map end
end

-- out to the map holding this one, the cursor on where this one lies in it
local function parentOf(mapID)
	local info = C_Map.GetMapInfo(mapID)
	local parent = info and info.parentMapID
	if parent and parent > 0 and C_Map.GetMapArtLayers(parent) then return parent end
end
local function out()
	local parent = parentOf(view)
	if not parent then return end
	local x0, x1, y0, y1 = C_Map.GetMapRectOnMap(view, parent)
	if x0 then go(parent, (x0 + x1) / 2, (y0 + y1) / 2) else go(parent) end
end

-- the cursor's press: a cell chosen, or the zone under it opened
local function press()
	if not cursor then return end
	if grid then return choose(cellAt(cursor.x, cursor.y)) end
	local child = childAt(cursor.x, cursor.y)
	if child then go(child.mapID) end
end

local function menu()
	local list = {}
	if grid then list[#list + 1] = { "Nearest unwalked", nearest } end
	local parent = parentOf(view)
	if parent then
		local info = C_Map.GetMapInfo(parent)
		list[#list + 1] = { "Out to " .. (info and info.name or "the map round it"), out }
	end
	if grid then
		for _, child in ipairs(C_Map.GetMapChildrenInfo(view) or {}) do
			if C_Map.GetMapArtLayers(child.mapID) then
				list[#list + 1] = { "Into " .. child.name, function() go(child.mapID) end }
			end
		end
	end
	local at = here()
	if at and at ~= view then list[#list + 1] = { "Where you are", function() go(at) end } end
	return list
end

-- whether the point x, y (0-1) is on what the cursor is on already
local function onCursor(x, y)
	if not cursor then return false end
	if not grid then return math.abs(x - cursor.x) + math.abs(y - cursor.y) < 0.002 end
	local c0, r0 = cellAt(x, y)
	local c1, r1 = cellAt(cursor.x, cursor.y)
	return c0 == c1 and r0 == r1
end

-- the pointer's place on the map (0-1), while it is over it
local function pointer()
	if not map:IsMouseOver() then return end
	local x, y = GetCursorPosition()
	local s = map:GetEffectiveScale()
	local l, t, w, h = map:GetLeft(), map:GetTop(), map:GetWidth(), map:GetHeight()
	if not l or w <= 0 or h <= 0 then return end
	return (x / s - l) / w, (t - y / s) / h
end

-- a cell walked clears; an aim at it is let go
C.OnSeen(function()
	if aimed and walked(aimed) then letGo() end
	dirty = true
end)

local function build(p)
	local BX, BY, SEAM = S.BLEED_X, S.BLEED_Y, S.SEAM
	-- the wells, to the page well's floor, as a list page's (WC.Style.ListPage) with the
	-- sides changed: the map in the raised dark well, the details on the light stone at
	-- the right, taking its shadow down their left edge, the thick vine down the seam
	S.PageRock(p)
	local dark = S.Well(p, "you", S.DEEPER, true)
	dark:SetPoint("TOPLEFT", -BX, BY)
	dark:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -DETAIL, -BY)
	local light = S.Well(p, "claude", nil, false, { "Top" })
	light:SetPoint("TOPLEFT", p, "TOPRIGHT", -DETAIL + SEAM, BY)
	light:SetPoint("BOTTOMRIGHT", BX, -BY)
	p.raised = dark
	local cast = CreateFrame("Frame", nil, p)
	cast:SetAllPoints()
	S.CastOn(cast, light, "LEFT")
	local seam = CreateFrame("Frame", nil, p)
	seam:SetAllPoints()
	S.OverShade(p, { cast, seam, S.SpineCovers(seam, S.Spine(seam, p, -DETAIL + SEAM / 2, true)) })

	-- the map well: its name and count over the map, what the cursor is on under it
	local left = CreateFrame("Frame", nil, p)
	left:SetPoint("TOPLEFT", -BX, 0)
	left:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -DETAIL, -BY)
	heading = S.Heading(left)
	under = S.Font(left, "GameFontHighlightSmall", S.DIM)
	under:SetJustifyH("CENTER")
	holder = CreateFrame("Frame", nil, left)
	holder:SetPoint("TOPLEFT", EDGE, -HEAD)
	holder:SetPoint("BOTTOMRIGHT", -EDGE, FOOT)
	holder:SetScript("OnSizeChanged", place)

	-- the map: one stop for the controller's cursor, the art clipped to it, the fog
	-- over the art, the marks over the fog; sunk in a bark rim, as the lists' cuts are
	map = CreateFrame("Button", nil, holder)
	map:SetPoint("CENTER")
	map:SetSize(1, 1)
	map:SetClipsChildren(true)
	-- the words hug the map, whatever room is left round it
	heading:SetPoint("BOTTOM", map, "TOP", 0, 10)
	under:SetPoint("TOP", map, "BOTTOM", 0, -8)
	map:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	art = CreateFrame("Frame", nil, map)
	art:SetAllPoints()
	fog = CreateFrame("Frame", nil, map)
	fog:SetAllPoints()
	fog:SetFrameLevel(art:GetFrameLevel() + 1)
	marks = CreateFrame("Frame", nil, map)
	marks:SetAllPoints()
	marks:SetFrameLevel(art:GetFrameLevel() + 2)
	for _, side in ipairs({ "Top", "Left" }) do
		local s = marks:CreateTexture(nil, "BACKGROUND")
		s:SetTexture([[Interface\Common\ShadowOverlay-]] .. side)
		s:SetAlpha(0.7)
		s:SetPoint("TOPLEFT")
		s:SetPoint(side == "Top" and "TOPRIGHT" or "BOTTOMLEFT")
		if side == "Top" then s:SetHeight(12) else s:SetWidth(12) end
	end
	glow = marks:CreateTexture(nil, "ARTWORK")
	glow:SetBlendMode("ADD")
	-- the chosen cell ringed in bronze, the cursor's in white round that, both over the arrow
	pick = outline(marks, { S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 1 }, 2, 1, 3)
	box = outline(marks, { 1, 1, 1, 0.95 }, 2, 5, 5)
	arrow = marks:CreateTexture(nil, "OVERLAY", nil, 1)
	if C_Texture.GetAtlasInfo("UI-WorldMapArrow") then arrow:SetAtlas("UI-WorldMapArrow") else arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	arrow:SetSize(ARROW, ARROW)
	local rim = CreateFrame("Frame", nil, holder)
	rim:SetAllPoints(map)
	rim:SetFrameLevel(map:GetFrameLevel() + 10)
	S.BarkRim(rim, -3, -3, -3, -3)
	map:SetScript("OnClick", function(_, button)
		if button == "RightButton" then return WC.Window.Menu() end
		press()
	end)
	map:SetScript("OnLeave", function() if WC.Mouse() then box:Hide() glow:Hide() under:SetText("") end end)
	WC.MarkFocusable(map)

	detail = CreateFrame("Frame", nil, p)
	detail:SetPoint("TOPLEFT", p, "TOPRIGHT", -DETAIL + SEAM + 12, 0)
	detail:SetPoint("BOTTOMRIGHT")
	S.DetailHead(detail)
	detail.empty:SetWidth(DETAIL - 40)
	-- each fact under the one before, as many lines as its words take
	local above
	S.DetailFacts(detail, 3, function(label, _, value)
		label:SetWidth(56)
		label:SetPoint("LEFT", detail, "LEFT")
		if above then label:SetPoint("TOP", above, "BOTTOM", 0, -8) else label:SetPoint("TOP", detail.state, "BOTTOM", 0, -14) end
		above = value
	end)
	detail.foot = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.foot:SetPoint("BOTTOMLEFT", 0, 40)
	detail.foot:SetPoint("RIGHT", -4, 0)
	detail.foot:SetText("Harvest's Record is off (Options > AddOns > Harvest): what is walked now counts until the next reload only.")

	-- while shown: the arrow as the player moves and turns, the pointer as the cursor with
	-- the mouse, and twice a second the fog (when a cell turned seen) and the distances
	local since = 0
	p:SetScript("OnUpdate", function(_, elapsed)
		if not view then return end
		drawArrow()
		if WC.Mouse() then
			local x, y = pointer()
			if x and not onCursor(x, y) then moveTo(x, y) end
		end
		since = since + elapsed
		if since < 0.5 then return end
		since = 0
		if dirty then
			drawFog()
			drawHeading()
			if grid and not (chosen and chosen.map == view) then nearest() end
		end
		drawUnder()
		drawDetail()
	end)
	p:HookScript("OnShow", function()
		C.Read()
		chosen = nil
		local at = here() or view
		if at then return go(at) end
		heading:SetText("No map here")
		detail:ShowHead(false)
		detail.empty:SetText("The game gives no map where you stand.")
	end)
	-- the window's pad (WindowKeys.lua): the d-pad moves the map's cursor, cross presses
	-- the map, square (the page's button) aims at the chosen cell, triangle the menu
	p.pad = {
		spot = detail,
		move = function(dx, dy)
			if not cursor then return end
			if grid then
				local col, row = cellAt(cursor.x, cursor.y)
				moveTo((col + dx + 0.5) * G.CELL / grid.w, (row + dy + 0.5) * G.CELL / grid.h)
			else
				moveTo(cursor.x + dx / 40, cursor.y + dy / 40)
			end
		end,
		square = function() if chosen and chosen.map == view then aim(chosen) drawDetail() end end,
		squareLabel = function() return grid and chosen and chosen.map == view and "Aim here" or nil end,
		menu = menu,
		first = function() return map end,
	}
end

WC.Companion.AddTab("Explore", build)
