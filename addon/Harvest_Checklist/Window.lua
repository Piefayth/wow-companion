-- The checklist's tab in the Companion window (plan.md 6.2): a map of its own, never drawn
-- on Blizzard's world map or minimap (the player, 2026-12-02: "a dedicated duplicate map
-- that drills into the checklist"). The map's art as Blizzard's map canvas tiles it
-- (Blizzard_MapCanvasDetailLayer.lua, with the explored overlays of
-- MapExplorationDataProvider.lua), the player's arrow on it, and over a map with a grid its
-- cells: a complete one (every task on its list that blocks done, Tasks.lua) clear, one walked
-- with tasks still open under a thin veil, the unwalked under a fog, one that is no task (no
-- ground or water, or unreachable: Checklist.lua) clear, and a small mark on each
-- cell whose creatures or objects have open tasks. It opens on where the player stands, the
-- cursor and the chosen cell the nearest unwalked. The map across the page's width, as large
-- as its art's shape lets it; under it a band: the chosen cell's task list at the left (a
-- line a task: what it is, done or not, what finishes it; scrolled), the map's name and
-- count, what the cursor is on and the aim's button at the right.
-- A zone's map zooms smoothly from whole to a cell CELL_PX of the screen's pixels wide, the
-- view kept on the map. Controller: the d-pad moves the cursor a cell (the page's pad.move),
-- the view following it, cross chooses the cell under it and, again, takes the cursor into
-- its task list (d-pad up out of the list's top goes back), where cross aims at a task; R3 (or
-- the menu) is the zoom mode,
-- the sticks panning and zooming (below); on a map with no grid (a continent) the cursor
-- lights a zone, as the world map does, and cross opens its map. Mouse: the pointer is the
-- cursor, a click chooses or opens, the wheel zooms about the pointer, the left button held
-- and moved pans; a task's line is hovered and clicked. Triangle (a right click) is the menu:
-- the zoom mode, the nearest unwalked, the nearest open task, out to the parent map, into a
-- child, where the player is (those centre the view). Square (the page's button) aims at the
-- chosen cell, a task's line at the task (its spawn when the database places it, else its
-- cell): the nav provider's arrow and the pins provider's map pin, WoW Companion: Pins'
-- minimap mark. No key of its own (the Companion button opens everything). The map changes
-- as soon as Harvest records what changes a task, and an aim is let go once done.
local C = HarvestChecklist
local G = C.Grid
local S = WC.Style

-- the band's right column; the words' inset in it; its lines' tops; the map's margin in its well
local RIGHT, PAD, LINE2, EDGE = 230, 8, 32, 10
local LINE = 16 -- a small line's height in the right column
local ROW, ROWS = 18, 5 -- a task's line's height, and how many the band shows before it scrolls
local FOG = { 0.02, 0.03, 0.06, 0.55 } -- over unwalked ground: dimmed, its art still read through it
local VEIL = { 0.02, 0.03, 0.06, 0.25 } -- over walked ground with tasks open: the fog thinned; complete ground clear
local ARROW = 18
local PIN_LAYER = "checklist"
local CELL_PX = 80 -- a cell's side at the deepest zoom, in the screen's own pixels
local WHEEL = 2 ^ (1 / 3) -- the zoom's factor a notch of the mouse's wheel
local ZOOM_RATE, PAN_RATE = 2, 1 -- the sticks pushed full: doublings of the zoom, and views panned, a second
local hidden = issecretvalue or function() return false end

local band, holder, map, canvas, art, fog, marks, detail, heading, tally, under, aimSpot, hint
local list, rows = nil, {} -- the task list's scroll frame (its content list.content), its lines
local opens = {}           -- the map shown's cells with open tasks of their own (C.OpenCells)
local page, legend -- the tab's page; the zoom mode's words over the map
local view, grid, layer -- the uiMapID shown, its grid (C.Map) or false, its art layer (C_Map.GetMapArtLayers)
local cursor            -- { x, y }, 0-1 on view; on a grid, a cell's centre
local chosen, aimed     -- { map, cell, col, row }; an aim's task, aimed.task
local dirty             -- the fog to draw again: a cell turned seen
local tiles, overlays, fogs, veils, dots = {}, {}, {}, {}, {}
local shown = { [tiles] = 0, [overlays] = 0 } -- how many of each pool the map's art uses
local box, pick, glow, arrow
-- The zoom: the map frame is the view, the canvas (art, fog and marks) the whole map at
-- zoomed times the frame's size, moved under it and clipped to it; zoomed runs from the
-- whole map (1) to deepest, a cell CELL_PX wide (1 on a map with no grid).
local zoomed, deepest = 1, 1
local vx, vy = 0, 0     -- the view's top left, 0-1 on view
local MW, MH, CW, CH    -- the map frame's size and the canvas's
local drawn             -- the fog's cells drawn: "col0 col1 row0 row1", nil to draw again
local dragging, dragged -- the mouse's drag: { x, y, vx, vy } at its start; whether the press was one
local function zoom() return zoomed end
local zoomTo            -- the zoom mode on or off (below)
local zoomMode          -- the controller's zoom mode: the sticks pan and zoom the map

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
local function off(e) return C.Off(e.map)[e.cell] end
-- a cell's state: "none" (no ground or water), "unreachable" (only ground no walk from where
-- players are gets to), "complete" (every blocking task on its list done), "walked" (walked,
-- tasks still open: the ground's own or what stands there) or "unwalked"; for the map shown
-- (opens is its)
local function state(e)
	if off(e) then return off(e) end
	if C.Complete(e.map)[e.cell] and not opens[e.cell] then return "complete" end
	if walked(e) then return "walked" end
	return "unwalked"
end
local STATE_WORDS = { none = "no ground", unreachable = "unreachable", complete = "complete", walked = "walked, tasks open",
	unwalked = "not walked" }
-- the state's words, and what the walking maps say of the cell besides: water, levels
local function stateWords(e)
	local w = STATE_WORDS[state(e)]
	if C.Swim(e.map)[e.cell] then w = w .. ", water" end
	if C.Levels(e.map)[e.cell] then w = w .. ", levels unknown" end
	return w
end
-- "N complete of T, S of W in water, M tasks open", and whose tasks they are while no spawn
-- database is read (only what Harvest saw)
local SOURCES = { absent = ", seen only", unread = ", seen only", waiting = ", reading spawns", reading = ", reading spawns" }
local function counts(map)
	local c = C.TaskCounts(map)
	if not c then return "" end
	local water = c.water > 0 and (", %d of %d in water"):format(c.swum, c.water) or ""
	return ("%d complete of %d%s, %d tasks open%s"):format(c.complete, c.total, water, c.open, SOURCES[c.sources] or "")
end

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

-- aim at cell e: at x, y (0-100) when given (a task's spawn), else its centre
local function aim(e, x, y, label)
	if not x then x, y = spot(e) end
	label = label or "Walk here (checklist)"
	aimed = { map = e.map, cell = e.cell, col = e.col, row = e.row }
	if WC.Has("nav", "aim") then WC.Use("nav").aim(e.map, x, y, label) end
	if WC.Has("pins", "set") then WC.Use("pins").set(PIN_LAYER, { { map = e.map, x = x, y = y, label = label } }) end
	minimapPin({ map = e.map, x = x, y = y, r = G.CELL / 2, label = label, checklist = true })
end

-- the aim's button's words, by what aims (an arrow addon's arrow, else a pin); nil with neither
local function aimLabel()
	if WC.Has("nav", "aim") then return "Aim the arrow here" end
	if WC.Has("pins", "set") or WCPins then return "Pin it on the map" end
end
local function aimedAt(e) return aimed and aimed.cell == e.cell and aimed.map == e.map end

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
	shown[tiles], shown[overlays] = n, k
end
drawArt = WC.Perf.Wrap("Explore art", drawArt)

-- the art's pieces shown where they lie in the view, hidden where they do not
local function cull()
	local z = zoom()
	for _, pool in ipairs({ tiles, overlays }) do
		for i = 1, shown[pool] do
			local r = pool[i].rect
			local x0, y0 = r[1] / layer.layerWidth, r[2] / layer.layerHeight
			local x1, y1 = (r[1] + r[3]) / layer.layerWidth, (r[2] + r[4]) / layer.layerHeight
			pool[i]:SetShown(x0 < vx + 1 / z and x1 > vx and y0 < vy + 1 / z and y1 > vy)
		end
	end
end

-- the walked cells not complete: walked without every nameplate (the ground's task open), or
-- with tasks of their own open
local function veiled()
	local out = {}
	for c in pairs(C.Visited(view)) do out[c] = true end
	local full = C.Complete(view)
	for c in pairs(opens) do
		if full[c] then out[c] = true end
	end
	return out
end

-- the fog over the grid's unwalked cells and the thin veil over its walked ones with tasks
-- open, one texture a run of them along a row, only over the cells in view; complete ground
-- and ground with none stay clear; a small bronze dot on each cell in view with open tasks
-- of its own. Drawn again only when what is known changed or the cells in view did.
local function drawFog()
	local made = { [fogs] = 0, [veils] = 0, [dots] = 0 }
	if grid and layer then
		local z, s = zoom(), G.CELL
		local c0, c1 = math.floor(vx * grid.w / s), math.min(grid.cols - 1, math.floor((vx + 1 / z) * grid.w / s))
		local r0, r1 = math.floor(vy * grid.h / s), math.min(grid.rows - 1, math.floor((vy + 1 / z) * grid.h / s))
		local span = ("%d %d %d %d"):format(c0, c1, r0, r1)
		if span == drawn and not dirty then return end
		drawn = span
		local cw, ch = s / grid.w * CW, s / grid.h * CH
		local function veil(pool, colour, set, inside)
			for row = r0, r1 do
				local top, foot = row * ch, math.min((row + 1) * ch, CH)
				G.Runs(grid, set, row, c0, c1, function(a, b)
					local n = made[pool] + 1
					made[pool] = n
					local t = pool[n]
					if not t then
						t = fog:CreateTexture(nil, "ARTWORK")
						t:SetColorTexture(unpack(colour))
						pool[n] = t
					end
					t:Show()
					t:SetPoint("TOPLEFT", fog, "TOPLEFT", a * cw, -top)
					t:SetPoint("BOTTOMRIGHT", fog, "TOPLEFT", math.min((b + 1) * cw, CW), -foot)
				end, inside)
			end
		end
		veil(fogs, FOG, C.Closed(view))
		veil(veils, VEIL, veiled(), true)
		local size = math.max(3, math.min(8, math.floor(math.min(cw, ch) * 0.3)))
		for c in pairs(opens) do
			local col, row = c % grid.cols, math.floor(c / grid.cols)
			if col >= c0 and col <= c1 and row >= r0 and row <= r1 then
				made[dots] = made[dots] + 1
				local t = texture(dots, made[dots], fog, "OVERLAY")
				t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95)
				t:SetSize(size, size)
				t:SetPoint("CENTER", fog, "TOPLEFT", (col + 0.5) * cw, -math.min((row + 0.5) * ch, CH))
			end
		end
	end
	dirty = false
	hideFrom(fogs, made[fogs])
	hideFrom(veils, made[veils])
	hideFrom(dots, made[dots])
end
drawFog = WC.Perf.Wrap("Explore fog", drawFog)

-- a cell's box in the canvas's pixels
local function cellBox(col, row)
	local cw, ch = G.CELL / grid.w * CW, G.CELL / grid.h * CH
	return col * cw, row * ch, math.min((col + 1) * cw, CW), math.min((row + 1) * ch, CH)
end

-- the zone under the cursor lit with Blizzard's own highlight art for it
-- (MapHighlightDataProvider.lua), on a map with no grid
local function drawGlow()
	glow:Hide()
	if grid or not cursor then return end
	local file, atlas, px, py, tx, ty, cx, cy = C_Map.GetMapHighlightInfoAtPosition(view, cursor.x, cursor.y)
	local W, H = CW, CH
	if atlas then
		local info = C_Texture.GetAtlasInfo(atlas)
		if not info then return end
		glow:SetAtlas(atlas)
		glow:SetSize(info.width * W / layer.layerWidth, info.height * H / layer.layerHeight)
		glow:ClearAllPoints()
		glow:SetPoint("CENTER", canvas, "TOPLEFT", (cx + 0.5 * tx) * W, -(cy + 0.5 * ty) * H)
		glow:Show()
	elseif file and file > 0 and tx > 0 and ty > 0 then
		glow:SetTexture(file, nil, nil, "TRILINEAR")
		glow:SetTexCoord(0, px, 0, py)
		glow:SetSize(tx * W, ty * H)
		glow:ClearAllPoints()
		glow:SetPoint("TOPLEFT", canvas, "TOPLEFT", cx * W, -cy * H)
		glow:Show()
	end
end

-- the band's one-line words cut to the room they have: the state after the title, the
-- heading in the right column
local function fit()
	local room = detail:GetWidth() - 2 * PAD
	detail.state:SetWidth(math.max(1, room - detail.title:GetStringWidth() - 10))
	heading:SetWidth(RIGHT - PAD)
	tally:SetWidth(RIGHT - PAD)
	under:SetWidth(RIGHT - PAD)
end

-- what the cursor is on, in the band's right column
local function drawUnder()
	if not cursor then return under:SetText("") end
	if grid then
		local e = cell(view, cellAt(cursor.x, cursor.y))
		local x, y = spot(e)
		local where = away(e)
		under:SetText(("%.1f, %.1f   %s%s"):format(x, y, stateWords(e), where and ("   " .. where) or ""))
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
		local x, y = cursor.x * CW, cursor.y * CH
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
	arrow:SetPoint("CENTER", canvas, "TOPLEFT", pos.x * CW, -pos.y * CH)
	arrow:SetRotation(facing and not hidden(facing) and facing or 0)
	arrow:Show()
end

local function drawHeading()
	local info = C_Map.GetMapInfo(view)
	heading:SetText(info and info.name or "")
	if not C.Ready() then
		tally:SetText("reading the path you have walked...")
	elseif grid then
		tally:SetText(counts(view))
	else
		tally:SetText("no cells: a zone's map has them")
	end
end

local OFF_NOTES = {
	none = "The walking map has no ground or water here (walls, slopes too steep to climb, the sea the game tires you in): not a task, and not counted.",
	unreachable = "No walk from where players are reaches the ground here (the walking map's ways from flight masters, inns, boats and the path you walked): not a task, and not counted.",
}
local NO_AIM = "An arrow addon or WoW Companion: Pins would point the way here."
local RECORD_OFF = "Harvest's Record is off (Options > AddOns > Harvest): what is walked now counts until the next reload only."

-- The band's height, the same whatever is chosen: the title line and ROWS task lines (and
-- the Record notice when shown), or the right column's heading, tally, cursor line and the
-- button, whichever is taller
local function placeBand()
	if detail:GetWidth() < 10 then return end
	local left = LINE2 + ROWS * ROW + PAD
	if detail.foot:IsShown() then left = left + 6 + detail.foot:GetStringHeight() end
	band:SetHeight(math.ceil(math.max(left, LINE2 + 2 * LINE + 30 + PAD)))
	fit()
end

-- A creature's name as the game's own cache has it (the tooltip of its unit link), else the
-- item source provider's, else its ID; a name found is kept
local names = {}
local function npcName(id)
	if names[id] then return names[id] end
	local ok, data = pcall(C_TooltipInfo.GetHyperlink, ("unit:Creature-0-0-0-0-%d-0000000000"):format(id))
	local line = ok and data and data.lines and data.lines[1]
	local name = line and line.leftText
	if not (type(name) == "string" and name ~= "") and WC.Has("itemSource", "npcName") then
		name = WC.Use("itemSource").npcName(id)
	end
	if type(name) == "string" and name ~= "" then
		names[id] = name
		return name
	end
	return "Creature " .. id
end
local OBJECT_WORDS = { treasure = "Treasure", loot = "Lootable object", quest = "Quest object", mailbox = "Mailbox" }
local function objectName(id)
	local info = C.Sources.Object(id)
	for _, k in ipairs({ "treasure", "loot", "quest", "mailbox" }) do
		if info and info[k] then return ("%s %d"):format(OBJECT_WORDS[k], id) end
	end
	return "Object " .. id
end
-- what a task asks of its creature or object, in a word or two
local ROLE_WORDS = { vendor = "vendor", trainer = "trainer", quest = "quests", unknown = "friendly, window unknown" }
local function taskWords(t)
	local name, what
	if t.kind == "walk" then
		name, what = "The ground", "nameplates"
	elseif t.object then
		name, what = objectName(t.object), "object"
	else
		name = npcName(t.npc)
		what = t.kind == "visit" and ROLE_WORDS[t.role] or t.kind == "return" and "stock, again"
			or ("drops %d of %d"):format(t.have or 0, t.want or 0)
	end
	if not t.blocks then what = what .. ", optional" end
	return name, what
end
local function sameTask(a, b)
	return a.kind == b.kind and a.role == b.role and a.npc == b.npc and a.object == b.object
end

-- aim at task t of cell e: its spawn when the database places it there, else the cell
local function aimTask(e, t)
	local x, y
	if t.placed == "spawn" and grid then
		local kind, id = t.npc and "npc" or "object", t.npc or t.object
		for _, sp in ipairs(C.Sources.Spawns(e.map, grid.w, grid.h)) do
			if sp.kind == kind and sp.id == id and G.Cell(grid, sp.x, sp.y) == e.cell then
				x, y = sp.x / grid.w * 100, sp.y / grid.h * 100
				break
			end
		end
	end
	aim(e, x, y, (taskWords(t)) .. " (checklist)")
	aimed.task = t
end

-- the task whose line has the cursor or the pointer: its why on the title's line
local onRow
local tasks = {} -- the chosen cell's tasks, as its lines show them

-- a line of the task list, made the first time it is wanted (WC.ChildFrame: never a frame
-- made with a parent once the window is built)
local drawDetail
local function rowAt(i)
	if rows[i] then return rows[i] end
	local r = WC.ChildFrame("Button", list.content)
	r:SetHeight(ROW)
	r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
	r:SetPoint("RIGHT", list.content, "RIGHT")
	r.text = S.Font(r, "GameFontHighlightSmall")
	r.text:SetPoint("LEFT", 2, 0)
	r.text:SetPoint("RIGHT", -2, 0)
	r.text:SetJustifyH("LEFT")
	r.text:SetWordWrap(false)
	S.Hover(r)
	r:RegisterForClicks("LeftButtonUp")
	r:SetScript("OnEnter", function(b)
		onRow = b.task
		-- the d-pad walks the lines (Blizzard's cursor) while one has it; up out of the top
		-- goes back to the map, whose OnEnter gives the d-pad back to its cursor
		if not WC.Mouse() then page.pad.move = nil end
		drawDetail()
	end)
	r:SetScript("OnLeave", function()
		onRow = nil
		drawDetail()
	end)
	r:SetScript("OnClick", function(b)
		if b.task and chosen then
			aimTask(chosen, b.task)
			drawDetail()
		end
	end)
	WC.MarkFocusable(r)
	rows[i] = r
	return r
end

-- the chosen cell's task list, a line each: its name, what it asks, and done or what
-- finishes it; drawn again when the cell or what is known changes
local function drawTasks()
	local e = grid and chosen and chosen.map == view and chosen
	tasks = e and C.CellTasks(e.map, e.cell) or {}
	for i, t in ipairs(tasks) do
		local r = rowAt(i)
		local name, what = taskWords(t)
		r.task = t
		local mark = aimed and aimed.task and aimed.map == e.map and aimed.cell == e.cell and sameTask(aimed.task, t) and "  (aimed at)" or ""
		if t.done then
			r.text:SetText(("%s%s   %s   done%s|r"):format(S.GREY, name, what, mark))
		else
			r.text:SetText(("%s   %s%s|r   %s%s"):format(name, S.GREY, what, t.finish or "", mark))
		end
		r:Show()
	end
	for i = #tasks + 1, #rows do
		rows[i]:Hide()
		rows[i].task = nil
	end
	list.content:SetHeight(math.max(1, #tasks * ROW))
	list:SetVerticalScroll(math.min(list:GetVerticalScroll(), math.max(0, #tasks * ROW - list:GetHeight())))
end

drawDetail = function()
	hint:Hide()
	detail.note:SetText("")
	local record = HarvestDB and HarvestDB.on == false
	if detail.foot:IsShown() ~= record then
		detail.foot:SetShown(record)
		placeBand()
	end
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
		detail.state:SetText(m and counts(child.mapID) or "No cells on this map.")
		detail.note:SetText((WC.Mouse() and "A click" or WowCompanion_Glyph("PAD1")) .. " opens its map.")
		return fit()
	end
	local e = chosen and chosen.map == view and chosen
	if not e then
		detail:ShowHead(false)
		detail.empty:SetText(WC.Mouse() and "Click a cell to choose it." or ("Move the cursor to a cell; " .. WowCompanion_Glyph("PAD1") .. " chooses it."))
		return
	end
	detail:ShowHead(true)
	local now = state(e)
	local x, y = spot(e)
	detail.title:SetText(({ none = "No ground", unreachable = "Unreachable", complete = "Complete", walked = "Tasks open",
		unwalked = "Walk here" })[now])
	if onRow then
		detail.state:SetText(S.GREY .. (onRow.why or "") .. "|r")
	else
		local done, all = 0, 0
		for _, t in ipairs(tasks) do
			if t.blocks then
				all = all + 1
				if t.done then done = done + 1 end
			end
		end
		local more = ""
		if not WC.Mouse() and #tasks > 0 then more = ("   %s again: its tasks"):format(WowCompanion_Glyph("PAD1")) end
		detail.state:SetText(("%s   %s%.1f, %.1f   %d of %d done%s|r%s"):format(away(e) or "You are not on this map.", S.GREY, x, y,
			done, all, aimedAt(e) and ", aimed at" or "", more))
	end
	if OFF_NOTES[now] and #tasks == 0 then
		detail.note:SetText(OFF_NOTES[now])
	else
		hint:SetShown(not aimLabel())
	end
	fit()
end

-- the canvas at the zoom: its size, the art's pieces on it
local function layout()
	local z = zoom()
	CW, CH = MW * z, MH * z
	canvas:SetSize(CW, CH)
	local scale = CW / layer.layerWidth
	for _, pool in ipairs({ tiles, overlays }) do
		for i = 1, shown[pool] do
			local t, r = pool[i], pool[i].rect
			t:SetSize(r[3] * scale, r[4] * scale)
			t:SetPoint("TOPLEFT", art, "TOPLEFT", r[1] * scale, -r[2] * scale)
		end
	end
	drawn = nil
end

-- the view moved to vx, vy, kept on the map: the canvas under it, the art and fog in it
local function pan()
	if not layer then return end
	local z = zoom()
	vx, vy = math.max(0, math.min(1 - 1 / z, vx)), math.max(0, math.min(1 - 1 / z, vy))
	canvas:SetPoint("TOPLEFT", map, "TOPLEFT", -vx * CW, vy * CH)
	cull()
	drawFog()
end
pan = WC.Perf.Wrap("Explore pan", pan)

-- the deepest zoom for the map shown at its size: a grid's cells CELL_PX of the screen's
-- pixels (the UI's 768 units are the screen's height); a map with no grid, whole
local function deepestFor()
	if not grid then return 1 end
	local _, tall = GetPhysicalScreenSize()
	return math.max(1, CELL_PX / (G.CELL / grid.w * MW * map:GetEffectiveScale() * tall / 768))
end

-- everything placed again at the map's size: the art fitted into the holder (whole at a
-- zoom of 1), the zoom kept as far as the map allows
local function place()
	if not (layer and holder) then return end
	local W, H = holder:GetWidth(), holder:GetHeight()
	if W < 10 or H < 10 then return end
	local scale = math.min(W / layer.layerWidth, H / layer.layerHeight)
	MW, MH = layer.layerWidth * scale, layer.layerHeight * scale
	map:SetSize(MW, MH)
	deepest = deepestFor()
	zoomed = math.min(zoomed, deepest)
	layout()
	pan()
	drawMarks()
	drawArrow()
end

-- the zoom `to` (kept within 1..deepest), the point u, v of the map (0-1) staying at fx, fy
-- of the view
local function zoomAt(to, u, v, fx, fy)
	to = math.max(1, math.min(deepest, to))
	if to == zoomed or not layer then return end
	zoomed = to
	layout()
	vx, vy = u - fx / zoom(), v - fy / zoom()
	pan()
	drawMarks()
	drawArrow()
end
zoomAt = WC.Perf.Wrap("Explore zoom", zoomAt)
-- the zoom times by about the cursor, where it is in the view
local function zoomBy(by)
	if not cursor then return end
	local z = zoom()
	zoomAt(z * by, cursor.x, cursor.y, math.max(0, math.min(1, (cursor.x - vx) * z)), math.max(0, math.min(1, (cursor.y - vy) * z)))
end

local function centreOn(u, v)
	local z = zoom()
	vx, vy = u - 0.5 / z, v - 0.5 / z
	pan()
end
-- the view panned as little as keeps the cursor's cell (its point, on a map with no grid) in it
local function follow()
	if not cursor then return end
	local z = zoom()
	local l, t, r, b = cursor.x, cursor.y, cursor.x, cursor.y
	if grid then
		local col, row = cellAt(cursor.x, cursor.y)
		local cw, ch = G.CELL / grid.w, G.CELL / grid.h
		l, t, r, b = col * cw, row * ch, math.min(1, (col + 1) * cw), math.min(1, (row + 1) * ch)
	end
	local x, y = vx, vy
	if l < x then x = l elseif r > x + 1 / z then x = r - 1 / z end
	if t < y then y = t elseif b > y + 1 / z then y = b - 1 / z end
	if x ~= vx or y ~= vy then
		vx, vy = x, y
		pan()
	end
end

local function choose(col, row)
	chosen = cell(view, col, row)
	drawMarks()
	drawTasks()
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
	local e = G.Nearest(grid, C.Closed(view), px, py, 1)[1]
	if not e then return end
	moveTo((e.col + 0.5) * G.CELL / grid.w, (e.row + 0.5) * G.CELL / grid.h)
	choose(e.col, e.row)
	centreOn(cursor.x, cursor.y)
end

-- the cell with open tasks of its own nearest the player when they stand on the map shown,
-- else the cursor
local function nearestOpen()
	if not grid then return end
	local map, px, py = C.Here()
	if map ~= view or not px then
		if not cursor then return end
		px, py = cursor.x * grid.w, cursor.y * grid.h
	end
	local best, far
	for c in pairs(opens) do
		local east, south = (c % grid.cols + 0.5) * G.CELL - px, (math.floor(c / grid.cols) + 0.5) * G.CELL - py
		local d = east * east + south * south
		if not far or d < far or (d == far and c < best) then best, far = c, d end
	end
	if not best then return end
	local col, row = best % grid.cols, math.floor(best / grid.cols)
	moveTo((col + 0.5) * G.CELL / grid.w, (row + 0.5) * G.CELL / grid.h)
	choose(col, row)
	centreOn(cursor.x, cursor.y)
end

-- the map mapID shown, the cursor at x, y (0-1; else where the player stands on it, else
-- its middle) and the view centred on it at the zoom kept, the chosen cell the
-- nearest unwalked when the player stands there
local function go(mapID, x, y)
	view, grid = mapID, C.Map(mapID)
	if grid then C.Walk(view) end
	opens = grid and C.OpenCells(view) or {}
	drawArt()
	local pos = C_Map.GetPlayerMapPosition(view, "player")
	if not x and pos and not hidden(pos.x) and not hidden(pos.y) then x, y = pos.x, pos.y end
	place()
	drawHeading()
	moveTo(x or 0.5, y or 0.5)
	centreOn(cursor.x, cursor.y)
	if grid and not (chosen and chosen.map == view) and pos then nearest() end
	drawTasks()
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
	if grid then
		local col, row = cellAt(cursor.x, cursor.y)
		if not WC.Mouse() and chosen and chosen.map == view and chosen.col == col and chosen.row == row and rows[1] and rows[1]:IsShown() then
			return WC.AimCursor(WC.Companion.window(), rows[1])
		end
		return choose(col, row)
	end
	local child = childAt(cursor.x, cursor.y)
	if child then go(child.mapID) end
end

local function menu()
	local list = {}
	if deepest > 1 and not zoomMode and not WC.Mouse() then list[#list + 1] = { "Zoom with the sticks", function() zoomTo(true) end } end
	if grid then list[#list + 1] = { "Nearest unwalked", nearest } end
	if next(opens) then list[#list + 1] = { "Nearest open task", nearestOpen } end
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
	if at then list[#list + 1] = { "Where you are", function() go(at) end } end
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

-- the pointer's place on the map (0-1), and in the view (0-1), while it is over it
local function pointer()
	if not map:IsMouseOver() then return end
	local x, y = GetCursorPosition()
	local s = map:GetEffectiveScale()
	local l, t, w, h = map:GetLeft(), map:GetTop(), map:GetWidth(), map:GetHeight()
	if not l or w <= 0 or h <= 0 then return end
	local fx, fy, z = (x / s - l) / w, (t - y / s) / h, zoom()
	return vx + fx / z, vy + fy / z, fx, fy
end

-- The zoom mode (the player asked for it, 2026-12-02: the one thing of ours that takes the
-- sticks): entered from the map with R3 or the menu, out of a fight; while it is on the left
-- stick pans and the right stick zooms about the cursor, read each frame from the pad's
-- state, and circle (or R3 again) leaves. A plain frame taking stick events holds both
-- sticks from the game while shown (Ring.lua's blocker, measured 2026-11-14), so the
-- character neither walks nor turns; it is shown only in the mode, and hidden the moment
-- the mode ends: left, the window losing the controller's focus or closing, a fight.
local sticks = CreateFrame("Frame")
sticks:SetFrameStrata("TOOLTIP")
sticks:Hide()
if sticks.EnableGamePadStick then
	sticks:SetPropagateKeyboardInput(false)
	sticks:EnableGamePadStick(true)
	sticks:SetScript("OnGamePadStick", function() end)
end
-- the left (walking) stick's x, y and the right (camera) stick's, 0 when centred
local function stickAxes()
	local ok, state = pcall(C_GamePad.GetDeviceMappedState, C_GamePad.GetActiveDeviceID())
	local lx, ly, rx, ry = 0, 0, 0, 0
	if not (ok and state and state.sticks) then return lx, ly, rx, ry end
	for i, stick in ipairs(state.sticks) do
		local name = C_GamePad.StickIndexToConfigName(i - 1)
		if name == "Movement" then lx, ly = stick.x, stick.y
		elseif name == "Camera" then rx, ry = stick.x, stick.y end
	end
	return lx, ly, rx, ry
end
-- the mode on or off
zoomTo = function(on)
	if on and (zoomMode or deepest <= 1 or InCombatLockdown()) then return end
	if not on and not zoomMode then return end
	zoomMode = on
	sticks:SetShown(on)
	legend:SetShown(on)
	page.pad.circle = on and function() zoomTo(false) end or nil
end
sticks:RegisterEvent("PLAYER_REGEN_DISABLED")
sticks:SetScript("OnEvent", function() zoomTo(false) end)
-- a frame of the mode: the view panned by the left stick, the cursor kept in it; zoomed
-- by the right stick about the cursor
local function zoomFrame(elapsed)
	local w = WC.Companion.window()
	if InCombatLockdown() or deepest <= 1 or not (w and WC.IsFocused(w)) then return zoomTo(false) end
	local lx, ly, _, ry = stickAxes()
	if ry ~= 0 then zoomBy(2 ^ (ry * ZOOM_RATE * elapsed)) end
	if (lx ~= 0 or ly ~= 0) and cursor then
		local z = zoom()
		vx, vy = vx + lx * PAN_RATE * elapsed / z, vy - ly * PAN_RATE * elapsed / z
		pan()
		local hw, hh = 0.5 * G.CELL / grid.w, 0.5 * G.CELL / grid.h
		local x = math.max(vx + hw, math.min(vx + 1 / z - hw, cursor.x))
		local y = math.max(vy + hh, math.min(vy + 1 / z - hh, cursor.y))
		if not onCursor(x, y) then moveTo(x, y) end
	end
end

-- a cell walked clears; an aim at it is let go
-- what is known changed (a cell walked, a task's fact recorded): the marks again; an aim let
-- go once its task is done (the ground's: walked)
C.OnSeen(function()
	if view and grid then opens = C.OpenCells(view) or {} end
	dirty = true
	if not aimed then return end
	if not aimed.task then
		if walked(aimed) then letGo() end
		return
	end
	for _, t in ipairs(C.CellTasks(aimed.map, aimed.cell) or {}) do
		if sameTask(t, aimed.task) and t.done then return letGo() end
	end
end)

-- the d-pad's step of the map's cursor: a cell, the view following it
local function padMove(dx, dy)
	if not cursor then return end
	if grid then
		local col, row = cellAt(cursor.x, cursor.y)
		moveTo((col + dx + 0.5) * G.CELL / grid.w, (row + dy + 0.5) * G.CELL / grid.h)
	else
		moveTo(cursor.x + dx / 40, cursor.y + dy / 40)
	end
	follow()
end

-- the wells and the holder the map sits in
local function buildWells(p)
	local BX, BY, SEAM = S.BLEED_X, S.BLEED_Y, S.SEAM
	-- the wells, to the page well's floor, as the Settings page's rows over its note: the
	-- map on the light stone, sunk under the window's top shadow; under it the band on
	-- the raised dark stone, the thick vine across the seam
	S.PageRock(p)
	band = CreateFrame("Frame", nil, p)
	band:SetPoint("BOTTOMLEFT")
	band:SetPoint("BOTTOMRIGHT")
	band:SetHeight(100)
	local light = S.Well(p, "claude", nil, false, { "Top" })
	light:SetPoint("TOPLEFT", -BX, BY)
	light:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", BX, SEAM)
	local dark = S.Well(p, "you", S.DEEPER, true)
	dark:SetPoint("TOPLEFT", band, "TOPLEFT", -BX, 0)
	dark:SetPoint("BOTTOMRIGHT", band, "BOTTOMRIGHT", BX, -BY)
	local across = CreateFrame("Frame", nil, p)
	across:SetHeight(16)
	across:SetPoint("LEFT", band, "TOPLEFT", -BX, SEAM / 2)
	across:SetPoint("RIGHT", band, "TOPRIGHT", BX, SEAM / 2)
	S.VineLine(across, "Thick", false, true, true)
	S.OverShade(p, { across })

	-- the map in the well over the band, clear of the vine
	holder = CreateFrame("Frame", nil, p)
	holder:SetPoint("TOPLEFT", 0, -2)
	holder:SetPoint("BOTTOMRIGHT", band, "TOPRIGHT", 0, SEAM + EDGE)
	holder:SetScript("OnSizeChanged", place)
end

local function buildMap()
	-- the map: one stop for the controller's cursor, the view; the canvas under it, clipped
	-- to it: the art, the fog over the art, the marks over the fog; the view's top shadow
	-- between fog and marks; sunk in a bark rim, as the lists' cuts are
	map = CreateFrame("Button", nil, holder)
	map:SetPoint("CENTER")
	map:SetSize(1, 1)
	map:SetClipsChildren(true)
	map:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	map:RegisterForDrag("LeftButton")
	map:EnableMouseWheel(true)
	canvas = CreateFrame("Frame", nil, map)
	canvas:SetSize(1, 1)
	canvas:SetPoint("TOPLEFT")
	art = CreateFrame("Frame", nil, canvas)
	art:SetAllPoints()
	fog = CreateFrame("Frame", nil, canvas)
	fog:SetAllPoints()
	fog:SetFrameLevel(art:GetFrameLevel() + 1)
	local edge = CreateFrame("Frame", nil, map)
	edge:SetAllPoints()
	edge:SetFrameLevel(art:GetFrameLevel() + 2)
	marks = CreateFrame("Frame", nil, canvas)
	marks:SetAllPoints()
	marks:SetFrameLevel(art:GetFrameLevel() + 3)
	for _, side in ipairs({ "Top", "Left" }) do
		local s = edge:CreateTexture(nil, "BACKGROUND")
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
	-- the zoom mode's words, along the map's top while it is on
	legend = CreateFrame("Frame", nil, rim)
	legend:SetPoint("TOPLEFT", map, "TOPLEFT", 0, 0)
	legend:SetPoint("TOPRIGHT", map, "TOPRIGHT", 0, 0)
	legend:SetHeight(28)
	local shade = legend:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.6)
	local words = S.Font(legend, "GameFontHighlight")
	words:SetPoint("CENTER")
	words:SetText(("Zoom:  %s pans   %s zooms   %s leaves"):format(WowCompanion_Glyph("PADLSTICK"),
		WowCompanion_Glyph("PADRSTICK"), WowCompanion_Glyph("PAD2")))
	legend:Hide()
end

local function wireMouse()
	-- the mouse: the wheel zooms about the pointer; the left button held and moved pans,
	-- and that press chooses nothing
	map:SetScript("OnClick", function(_, button)
		if button == "RightButton" then return WC.Window.Menu() end
		if dragged then return end
		press()
	end)
	map:SetScript("OnMouseDown", function() dragged = false end)
	map:SetScript("OnDragStart", function()
		if zoom() == 1 then return end
		local x, y = GetCursorPosition()
		dragging, dragged = { x, y, vx, vy }, true
	end)
	map:SetScript("OnDragStop", function() dragging = nil end)
	map:SetScript("OnMouseWheel", function(_, delta)
		local u, v, fx, fy = pointer()
		if u then zoomAt(zoomed * WHEEL ^ delta, u, v, fx, fy) end
	end)
	map:SetScript("OnLeave", function() if WC.Mouse() then box:Hide() glow:Hide() under:SetText("") end end)
	-- the cursor back on the map (up out of the task list): the d-pad is its cursor's again
	map:SetScript("OnEnter", function() page.pad.move = padMove end)
	WC.MarkFocusable(map)
end

local function buildBand()
	-- the band's left column: the chosen cell (or the zone under the cursor), its title
	-- and state on one line, its task list under them (or a note), the Record notice under
	-- that
	detail = CreateFrame("Frame", nil, band)
	detail:SetPoint("TOPLEFT")
	detail:SetPoint("BOTTOMRIGHT", -RIGHT, 0)
	S.DetailHead(detail)
	detail.title:ClearAllPoints()
	detail.title:SetPoint("TOPLEFT", PAD, -PAD)
	detail.title:SetMaxLines(1)
	detail.state:ClearAllPoints()
	detail.state:SetPoint("BOTTOMLEFT", detail.title, "BOTTOMRIGHT", 10, 1)
	detail.state:SetWordWrap(false)
	detail.empty:ClearAllPoints()
	detail.empty:SetPoint("LEFT", PAD, 0)
	detail.empty:SetPoint("RIGHT", -PAD, 0)
	-- the task list: ROWS lines in view, the rest scrolled to (the wheel; the controller's
	-- cursor scrolls it as it walks the lines)
	list = CreateFrame("ScrollFrame", nil, detail)
	list:SetPoint("TOPLEFT", PAD, -LINE2)
	list:SetPoint("RIGHT", -PAD, 0)
	list:SetHeight(ROWS * ROW)
	list.content = CreateFrame("Frame", nil, list)
	list.content:SetSize(1, 1)
	list:SetScrollChild(list.content)
	list:SetScript("OnSizeChanged", function(self, w) self.content:SetWidth(math.max(1, w)) end)
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(self, delta)
		local most = math.max(0, self.content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.max(0, math.min(most, self:GetVerticalScroll() - delta * ROW)))
	end)
	for i = 1, ROWS do rowAt(i):Hide() end
	-- a cell with nothing to list says why, where the list would be
	detail.note = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.note:SetPoint("TOPLEFT", list)
	detail.note:SetPoint("RIGHT", list)
	detail.note:SetJustifyH("LEFT")
	detail.foot = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.foot:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -6)
	detail.foot:SetPoint("RIGHT", -PAD, 0)
	detail.foot:SetText(RECORD_OFF)
	detail.foot:Hide()
	detail:SetScript("OnSizeChanged", placeBand)
	-- the right column: the map's name and count, what the cursor is on, and the aim's
	-- button (WindowKeys.lua's, centred under aimSpot) or, with nothing to aim with, why not
	heading = S.Heading(band)
	heading:SetPoint("TOPRIGHT", -PAD, -PAD - 2)
	heading:SetJustifyH("RIGHT")
	heading:SetWordWrap(false)
	tally = S.Font(band, "GameFontHighlightSmall", S.DIM)
	tally:SetPoint("TOPRIGHT", -PAD, -LINE2)
	tally:SetJustifyH("RIGHT")
	tally:SetWordWrap(false)
	under = S.Font(band, "GameFontHighlightSmall", S.DIM)
	under:SetPoint("TOPRIGHT", -PAD, -(LINE2 + LINE))
	under:SetJustifyH("RIGHT")
	under:SetWordWrap(false)
	aimSpot = CreateFrame("Frame", nil, band)
	aimSpot:SetSize(RIGHT - PAD, 30)
	aimSpot:SetPoint("TOPRIGHT", -PAD, -(LINE2 + 2 * LINE))
	hint = S.Font(band, "GameFontHighlightSmall", S.DIM)
	hint:SetPoint("TOPLEFT", aimSpot)
	hint:SetPoint("TOPRIGHT", aimSpot)
	hint:SetJustifyH("RIGHT")
	hint:SetText(NO_AIM)
	hint:Hide()
end

local function wirePage(p)
	-- while shown: the arrow as the player moves and turns, the pointer as the cursor with
	-- the mouse, and twice a second the fog (when a cell turned seen) and the distances
	local since = 0
	p:SetScript("OnUpdate", function(_, elapsed)
		if not view then return end
		drawArrow()
		if zoomMode then zoomFrame(elapsed) end
		if dragging then
			local x, y = GetCursorPosition()
			local s = map:GetEffectiveScale()
			vx, vy = dragging[3] - (x - dragging[1]) / s / CW, dragging[4] + (y - dragging[2]) / s / CH
			pan()
		elseif WC.Mouse() then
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
			drawTasks()
		end
		drawUnder()
		drawDetail()
	end)
	p:HookScript("OnHide", function() zoomTo(false) end)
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
		spot = aimSpot,
		spotCentre = true,
		move = padMove,
		square = function() if chosen and chosen.map == view then aim(chosen) drawDetail() end end,
		squareLabel = function() return grid and chosen and chosen.map == view and not off(chosen) and aimLabel() or nil end,
		menu = menu,
		first = function() return map end,
		-- R3 enters the zoom mode and leaves it; circle leaves it too (zoomTo sets pad.circle)
		stick = function() zoomTo(not zoomMode) end,
		stickLabel = "Zoom",
	}
end

-- each part on its own: one function holding them all would close over more than Lua 5.1's
-- 60 upvalues, and the file would not load
local function build(p)
	page = p
	buildWells(p)
	buildMap()
	wireMouse()
	buildBand()
	wirePage(p)
end

WC.Companion.AddTab("Explore", build)
