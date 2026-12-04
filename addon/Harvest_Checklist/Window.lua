-- The checklist's tab in the Companion window (plan.md 6.2): a map of its own, never drawn
-- on Blizzard's world map or minimap (the player, 2026-12-02: "a dedicated duplicate map
-- that drills into the checklist"). The map's art as Blizzard's map canvas tiles it
-- (Blizzard_MapCanvasDetailLayer.lua, with the explored overlays of
-- MapExplorationDataProvider.lua), the player's arrow on it, and over a map with a grid the
-- unwalked ground under a translucent fog that fades out over the half cell next to walked
-- ground (G.Fog, tools/make_fog_art.py), and each thing Harvest saw with open questions where it
-- stands (C.Things: a creature where its records prove, QuestionRules.lua; an object in the cell
-- it was opened from; the database never puts an unseen thing on the map): a creature's spot (a
-- place known to a window's reach) or an object is a pin, in the map's own icons (PINS), those
-- near another sharing one (PIN); where a creature roams (it moved while watched) its patches
-- shaded with a dashed edge (ROAM), its icon on the first one's top; where one may stand, not yet
-- known to a spot (an area), is drawn only while its row of the list is lit (AREA), never a pin
-- at its middle, where nothing need stand. Answered things
-- get no pin: the map shows where to go, and a thing with nothing open needs no visit (the
-- cell's list still names it). A cell is never finished: it has questions, open or answered,
-- and facts (walked, its ground seen whole, or not; no ground; unreachable; another map's ground). It opens on where the player stands, the
-- cursor on the nearest unwalked. The map across the page's width; under it a band, always the
-- cursor's cell (the cursor is the one cell looked at: the player, 2026-12-03, "the list just
-- changes as i navigate"): its place and fact, its questions (a row each, an icon and a name, the
-- row with the cursor or the aim showing one short line under it; the answered folded into
-- one row that opens them; a thing the database lacks marked new; why each is asked in its
-- tooltip), and at the right the map's name,
-- how much of it is walked and the aim's button.
-- A zone's map zooms smoothly from whole to a cell CELL_PX of the screen's pixels wide, the
-- view kept on the map. Controller: the page is one stop for Blizzard's cursor and walks its own
-- (below, sel): the d-pad moves it a cell, the view and the band following it, cross goes down
-- into the cell's list (its first row), the d-pad then walks the rows (circle back to the map, the
-- cursor where it was), where cross aims at one or opens the answered; the foot names what cross and
-- circle do where it is (pad.prompts); R3 (or
-- the menu) is the zoom mode, the sticks panning and zooming (below), its keys in the
-- window's foot; on a map with no grid (a continent) the cursor lights a zone, as the world
-- map does, and cross opens its map. Mouse: a click puts the cursor on the cell (on a continent
-- the pointer is the cursor and a click opens the zone); the pointer over the map only lights the
-- cell under it, so crossing the map to the band moves nothing; the wheel zooms about the
-- pointer, the left button held and moved pans; a question's row is hovered and clicked.
-- Triangle (a right click) is the menu: the zoom mode, the nearest
-- unwalked, the nearest open question, out to the parent map, into a child, where the player
-- is (those centre the view). Square (the page's button) aims at the cursor's cell's ground while
-- it is not walked, a question's row at what it asks about (where it stands): the nav provider's arrow and the pins
-- provider's map pin, WoW Companion: Pins' minimap mark. No key of its own (the Companion
-- button opens everything).
-- The map changes as soon as Harvest records an answer, and an aim is let go once its
-- question is answered (a cell's ground: walked).
local C = HarvestChecklist
local G = C.Grid
local S = WC.Style

-- the band's right column; the words' inset in it; its lines' tops; the map's margin in its well
local RIGHT, PAD, LINE2, EDGE = 230, 8, 32, 10
local LINE = 16 -- a small line's height in the right column
local ROW, SUB, ROWS = 20, 14, 5 -- a question's row, the short line under one, how many rows the band shows
local ICON = 16 -- a row's icon
local FOG = { 0.02, 0.03, 0.06, 0.45 } -- over unwalked ground: dimmed, its art read through it
local FOG_VERSION = 1 -- tools/make_fog_art.py's VERSION
local FOG_ART = [[Interface\AddOns\Harvest_Checklist\Art\Fog-]]
local FOG_FILE = { edgeX = "Edge", edgeY = "Edge", mitre = "Mitre", round = "Round" }
-- A pin's side, in the UI's units whatever the zoom. A pin stands exactly where its thing
-- stands. Pins never pile up: at each zoom the things with open questions are taken in a fixed
-- order (those Harvest saw first, then C.Things' order, by key), and each joins the first pin already standing within a pin's width of it,
-- else stands as a pin of its own, with how many joined it on a badge at its corner. A pin is
-- so always on a real thing's spot (a centroid could stand where nothing is, a wall between two
-- houses) and never moves as others join it; no two pins stand closer than a pin's width; and
-- the pins depend on the zoom alone, never on where the view is, so panning moves none.
local PIN = 16
local ARROW = 18
local AREA = { 0.95, 0.8, 0.45, 0.22 } -- where a creature may stand (its row lit): its disc's colour
local ROAM = { 0.55, 0.75, 1, 0.16 } -- where a creature roams: its patches' shade
local ROAM_EDGE = { 0.7, 0.85, 1, 0.8 } -- and their dashed edge
local DASH = 6 -- a dash of that edge, and the gap after it, in pixels about
local DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]] -- a white disc (Blizzard's portrait mask)
local PIN_LAYER = "checklist"
local CELL_PX = 80 -- a cell's side at the deepest zoom, in the screen's own pixels
local WHEEL = 2 ^ (1 / 3) -- the zoom's factor a notch of the mouse's wheel
local ZOOM_RATE, PAN_RATE = 2, 1 -- the sticks pushed full: doublings of the zoom, and views panned, a second
local hidden = issecretvalue or function() return false end

-- The map's own icons for what a question is about (Blizzard's minimap and map objects, and the
-- cursor the game shows over a merchant or trainer), by the question's kind; a thing's pin is
-- its first kind's in the questions' own order (QuestionRules' T.ORDER)
local PINS = {
	ground = "xmarksthespot", levels = "xmarksthespot",
	sells = "crosshair_buy_32", teaches = "crosshair_trainer_32",
	offers = "questnormal", now = "questnormal", quest = "questnormal", handin = "questturnin",
	window = "chatballon", object = "vignetteloot", drops = "vignettekill", moves = "vignettekill",
}
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore", [356] = "professions_tracking_fish" }
local function atlasOf(q)
	if q.kind == "node" then return NODES[q.gather] or PINS.object end
	return PINS[q.kind]
end
-- a thing's lead question: the one whose kind comes first
local ORDER = C.QuestionRules.ORDER
local function rank(q) return ORDER[q.kind] end
local function lead(t)
	local best
	for _, q in ipairs(t.questions) do
		if not best or rank(q) < rank(best) then best = q end
	end
	return best
end
-- a thing Harvest saw that the database (once read) lacks
local function new(q)
	if C.Sources.State() ~= "ready" then return false end
	if q.npc then return C.Sources.Npc(q.npc) == nil end
	return q.object ~= nil and C.Sources.Object(q.object) == nil
end
-- an icon on texture t, a bronze dot where the game lacks the atlas
local function icon(t, atlas)
	if atlas and WC.HasAtlas(atlas) then
		t:SetAtlas(atlas)
	else
		t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95)
	end
end

local band, holder, map, canvas, art, fog, marks, pinned, detail, heading, tally, aimSpot, hint
local list, rows = nil, {} -- the question list's scroll frame (its content list.content), its rows
local things = {}          -- the map shown's things (C.Things)
local page                 -- the tab's page
local view, grid, layer -- the uiMapID shown, its grid (C.Map) or false, its art layer (C_Map.GetMapArtLayers)
local cursor            -- { x, y }, 0-1 on view; on a grid, a cell's centre
local atCell            -- the cursor's cell on a grid, { map, cell, col, row }: what the band shows; nil on a map of zones
local aimed             -- { map, cell, col, row } aimed at, its question aimed.question
local seek              -- the cursor still to go to the nearest unwalked once the journal is read (the tab's opening)
local dirty             -- the fog and pins to draw again: what is known changed
local tiles, overlays, fogs, pins, counts, discs = {}, {}, {}, {}, {}, {}
local areas, edges = {}, {} -- the lit row's creature's areas (discs); the roaming patches' dashes (lines)
local stands, standsAt -- the pins at the zoom standsAt: { x, y (the canvas's pixels), n, q (its icon's question) },
                       -- and .roams, the roaming creatures': { patches = { { x, y, r (pixels) } }, dashes, q }
local shown = { [tiles] = 0, [overlays] = 0 } -- how many of each pool the map's art uses
local box, hover, glow, arrow
-- The zoom: the map frame is the view, the canvas (art, fog and marks) the whole map at
-- zoomed times the frame's size, moved under it and clipped to it; zoomed runs from the
-- whole map (1) to deepest, a cell CELL_PX wide (1 on a map with no grid).
local zoomed, deepest = 1, 1
local vx, vy = 0, 0     -- the view's top left, 0-1 on view
local MW, MH, CW, CH    -- the map frame's size and the canvas's
local drawn             -- the fog's cells drawn: "col0 col1 row0 row1 zoom", nil to draw again
local dragging, dragged -- the mouse's drag: { x, y, vx, vy } at its start; whether the press was one
local function zoom() return zoomed end
local zoomTo            -- the zoom mode on or off (below)
local zoomMode          -- the controller's zoom mode: the sticks pan and zoom the map

-- a cell's centre in the 0-100 map coordinates players quote
local function spot(e)
	local s, m = G.CELL, C.Map(e.map)
	return (e.col + 0.5) * s / m.w * 100, (e.row + 0.5) * s / m.h * 100
end
local function cell(map, col, row)
	return { map = map, col = col, row = row, cell = row * C.Map(map).cols + col }
end
local function walked(e) return C.Whole(e.map)[e.cell] end
local function off(e) return C.Off(e.map)[e.cell] end
-- what is true of a cell besides its questions, in a word or two
local FACT_WORDS = { none = "no ground", unreachable = "unreachable" }
local function fact(e)
	local kind = off(e)
	if kind == "elsewhere" then
		local id = C.Elsewhere(e.map)[e.cell]
		local info = id and C_Map.GetMapInfo(id)
		return info and info.name and info.name .. "'s ground" or "no map's ground"
	end
	return FACT_WORDS[kind or ""] or (walked(e) and "walked") or "not walked"
end
-- where thing t stands on the map shown, 0-1: a creature's place's middle (C.Things'), an
-- object's cell's middle
local function where(t)
	if t.x then return t.x / grid.w, t.y / grid.h end
	local col, row = t.cell % grid.cols, math.floor(t.cell / grid.cols)
	return (col + 0.5) * G.CELL / grid.w, (row + 0.5) * G.CELL / grid.h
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
-- the name of the place cell e lies in: the map the game puts at its middle (a town's, a
-- child zone's), else the map's own
local function placeName(e)
	local m = C.Map(e.map)
	local info = C_Map.GetMapInfoAtPosition(e.map, (e.col + 0.5) * G.CELL / m.w, (e.row + 0.5) * G.CELL / m.h)
	if not (info and info.name and info.name ~= "") then info = C_Map.GetMapInfo(e.map) end
	return info and info.name or ""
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

-- aim at cell e, label the aim's words: at x, y (0-100) when given (where a question's thing stands), else its centre
local function aim(e, x, y, label)
	if not x then x, y = spot(e) end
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

-- a fog piece of G.Fog's: a solid run, or a fade (its art mirrored to the quarter's corner)
local function fogPiece(t, kind, right, low)
	if kind == "solid" then
		t:SetColorTexture(1, 1, 1, 1)
		t:SetTexCoord(0, 1, 0, 1)
	else
		t:SetTexture(FOG_ART .. FOG_FILE[kind] .. "-" .. FOG_VERSION, "CLAMP", "CLAMP", "LINEAR")
		local t0 = low and 1 or 0
		if kind == "edgeY" then
			-- the art's fade runs along its x: turned to run down (or up) the quarter
			t:SetTexCoord(t0, 0, 1 - t0, 0, t0, 1, 1 - t0, 1)
		else
			local l = right and 1 or 0
			t:SetTexCoord(l, 1 - l, t0, 1 - t0)
		end
	end
	t:SetVertexColor(unpack(FOG))
end

-- The fog over the grid's unwalked cells in view (G.Fog's pieces). Drawn again only when what
-- is known changed, the cells in view did, or the zoom.
local function drawFog()
	local made = { [fogs] = 0 }
	if grid and layer then
		local z, s = zoom(), G.CELL
		local c0, c1 = math.floor(vx * grid.w / s), math.min(grid.cols - 1, math.floor((vx + 1 / z) * grid.w / s))
		local r0, r1 = math.floor(vy * grid.h / s), math.min(grid.rows - 1, math.floor((vy + 1 / z) * grid.h / s))
		local span = ("%d %d %d %d %s"):format(c0, c1, r0, r1, z)
		if span == drawn and not dirty then return end
		drawn = span
		local cw, ch = s / grid.w * CW, s / grid.h * CH
		local clear = C.Clear(view)
		for row = r0, r1 do
			G.Fog(grid, clear, row, c0, c1, function(half, a, b, kind, right)
				made[fogs] = made[fogs] + 1
				local t = texture(fogs, made[fogs], fog, "ARTWORK")
				fogPiece(t, kind, right, half == 1)
				local top = row * ch + half * ch / 2
				t:SetPoint("TOPLEFT", fog, "TOPLEFT", a * cw / 2, -top)
				t:SetPoint("BOTTOMRIGHT", fog, "TOPLEFT", math.min((b + 1) * cw / 2, CW), -math.min(top + ch / 2, CH))
			end)
		end
	end
	dirty = false
	hideFrom(fogs, made[fogs])
end
drawFog = WC.Perf.Wrap("Explore fog", drawFog)

-- the dashes round one patch of a roaming creature's (pixels): every other one of the arcs of
-- about DASH pixels round its rim, those whose middle lies inside another of its patches left
-- out, so the dashes trace the whole patch's edge; each { x0, y0, x1, y1 }
local function dashes(p, all, into)
	local n = math.max(8, math.min(64, math.floor(2 * math.pi * p.r / DASH)))
	n = n + n % 2
	for i = 0, n - 1, 2 do
		local a0, a1 = 2 * math.pi * i / n, 2 * math.pi * (i + 1) / n
		local am = (a0 + a1) / 2
		local mx, my = p.x + p.r * math.cos(am), p.y + p.r * math.sin(am)
		local inner = false
		for _, o in ipairs(all) do
			if o ~= p and (mx - o.x) ^ 2 + (my - o.y) ^ 2 < (o.r - 0.5) ^ 2 then inner = true break end
		end
		if not inner then
			into[#into + 1] = { p.x + p.r * math.cos(a0), p.y + p.r * math.sin(a0), p.x + p.r * math.cos(a1), p.y + p.r * math.sin(a1) }
		end
	end
end

-- the pins at this zoom (above): each spot and object with open questions, in C.Things' order,
-- joins the first pin within a pin's width, found among the pins standing in the squares of a
-- pin's side round it; a roaming creature's patches (pixels) and their dashes in .roams, its
-- icon on its first patch's top; an area is no pin (drawFocus shows it)
local function stand()
	local out, near = { roams = {} }, {}
	for _, t in ipairs(things) do
		if t.open > 0 and t.kind == "roams" then
			local ps = {}
			for i, p in ipairs(t.patches) do
				ps[i] = { x = p.x / grid.w * CW, y = p.y / grid.h * CH, r = math.max(p.r / grid.w * CW, 1) }
			end
			local d = {}
			for _, p in ipairs(ps) do dashes(p, ps, d) end
			table.insert(out.roams, { patches = ps, dashes = d, q = lead(t) })
		elseif t.open > 0 and t.kind ~= "area" then
			local u, v = where(t)
			local x, y = u * CW, v * CH
			local gx, gy = math.floor(x / PIN), math.floor(y / PIN)
			local best
			for i = gx - 1, gx + 1 do
				for j = gy - 1, gy + 1 do
					for _, p in ipairs(near[i .. " " .. j] or {}) do
						local dx, dy = p.x - x, p.y - y
						if dx * dx + dy * dy < PIN * PIN and (not best or p.i < best.i) then best = p end
					end
				end
			end
			local q = lead(t)
			if best then
				best.n = best.n + 1
				if rank(q) < rank(best.q) then best.q = q end
			else
				local p = { i = #out + 1, x = x, y = y, n = 1, q = q }
				out[p.i] = p
				local key = gx .. " " .. gy
				near[key] = near[key] or {}
				table.insert(near[key], p)
			end
		end
	end
	return out
end

-- pin n's badge (t its icon): how many joined it, beside its top right corner, clear of the icon
local function badge(n, t, text)
	local c = counts[n]
	if not c then
		c = S.Font(pinned, "GameFontHighlightSmall")
		c:SetShadowColor(0, 0, 0, 1)
		c:SetShadowOffset(1, -1)
		counts[n] = c
	end
	c:SetPoint("BOTTOMLEFT", t, "TOPRIGHT", -3, -5)
	c:SetText(text)
	c:Show()
end

-- a disc of pool's i-th on the canvas (clipped to the view as the art is), r pixels round x, y
local function disc(pool, i, x, y, r, colour)
	local d = texture(pool, i, marks, "ARTWORK")
	d:SetTexture(DISC)
	d:SetVertexColor(unpack(colour))
	d:SetSize(2 * r, 2 * r)
	d:SetPoint("CENTER", marks, "TOPLEFT", x, -y)
	return d
end

-- The areas of the creature the lit row of the list asks about (focus: its question), in the
-- cursor's cell: where it may stand, shown only while its row is lit (a disc each, AREA)
local focus
local function drawFocus(q)
	focus = q
	local n = 0
	if q and q.npc and grid and layer and atCell then
		local m = C.Map(atCell.map)
		local col, row = atCell.cell % m.cols, math.floor(atCell.cell / m.cols)
		local cx, cy = (col + 0.5) * G.CELL, (row + 0.5) * G.CELL
		local half = G.CELL / 2 * math.sqrt(2)
		for _, t in ipairs(things) do
			if t.npc == q.npc and t.kind == "area" and (t.x - cx) ^ 2 + (t.y - cy) ^ 2 <= (t.r + half) ^ 2 then
				n = n + 1
				disc(areas, n, t.x / grid.w * CW, t.y / grid.h * CH, t.r / grid.w * CW, AREA)
			end
		end
	end
	hideFrom(areas, n)
end

-- the pins whose spot is in the view, drawn whole: their layer follows the canvas but is not
-- clipped to the view, so a pin by its edge reaches over the rim rather than being cut
local function drawPins()
	local n = 0
	local d, k = 0, 0
	if grid and layer then
		local z = zoom()
		if standsAt ~= z then stands, standsAt = stand(), z end
		local x0, x1, y0, y1 = vx * CW, (vx + 1 / z) * CW, vy * CH, (vy + 1 / z) * CH
		-- where a creature roams: its patches shaded and their dashed edge on the canvas, clipped
		-- to the view as the art is; its icon on its first patch's top with the pins
		for _, ro in ipairs(stands.roams) do
			for i, p in ipairs(ro.patches) do
				if p.x + p.r >= x0 and p.x - p.r <= x1 and p.y + p.r >= y0 and p.y - p.r <= y1 then
					d = d + 1
					disc(discs, d, p.x, p.y, p.r, ROAM)
					if i == 1 and p.y - p.r >= y0 and p.x >= x0 and p.x <= x1 then
						n = n + 1
						local t = texture(pins, n, pinned, "ARTWORK")
						icon(t, atlasOf(ro.q))
						t:SetSize(PIN, PIN)
						t:SetPoint("CENTER", pinned, "TOPLEFT", p.x, -(p.y - p.r))
						badge(n, t, "")
					end
				end
			end
			for _, e in ipairs(ro.dashes) do
				local mx, my = (e[1] + e[3]) / 2, (e[2] + e[4]) / 2
				if mx >= x0 and mx <= x1 and my >= y0 and my <= y1 then
					k = k + 1
					local l = edges[k]
					if not l then
						l = marks:CreateLine(nil, "ARTWORK", nil, 1)
						l:SetThickness(2)
						edges[k] = l
					end
					l:SetColorTexture(unpack(ROAM_EDGE))
					l:SetStartPoint("TOPLEFT", marks, e[1], -e[2])
					l:SetEndPoint("TOPLEFT", marks, e[3], -e[4])
					l:Show()
				end
			end
		end
		for _, p in ipairs(stands) do
			if p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1 then
				n = n + 1
				local t = texture(pins, n, pinned, "ARTWORK")
				icon(t, atlasOf(p.q))
				t:SetSize(PIN, PIN)
				t:SetPoint("CENTER", pinned, "TOPLEFT", p.x, -p.y)
				badge(n, t, p.n > 1 and p.n or "")
			end
		end
	end
	hideFrom(discs, d)
	hideFrom(edges, k)
	hideFrom(pins, n)
	hideFrom(counts, n)
	drawFocus(focus)
end
drawPins = WC.Perf.Wrap("Explore pins", drawPins)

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

-- the band's header cut to the room it has: the fact after the place's name
local function fit()
	local room = detail:GetWidth() - 2 * PAD
	detail.state:SetWidth(math.max(1, room - detail.title:GetStringWidth() - 10))
	heading:SetWidth(RIGHT - PAD)
	tally:SetWidth(RIGHT - PAD)
end

-- the cursor: its cell ringed, on a map of zones its point
local function drawMarks()
	box:Hide()
	if atCell then box:Box(cellBox(atCell.col, atCell.row)) end
	-- on a map of zones the controller's cursor is a point (the mouse's is the pointer)
	if not grid and cursor and not WC.Mouse() then
		local x, y = cursor.x * CW, cursor.y * CH
		box:Box(x - 1, y - 1, x + 1, y + 1)
	end
	drawGlow()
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

-- how much of map is walked, and whether the database is still being read
local READING = { waiting = true, reading = true }
local function walkedWords(map)
	local c = C.Counts(map)
	if not c then return "", false end
	return ("%d of %d walkable cells walked"):format(c.walked, c.total), READING[c.sources] or false
end

local function drawHeading()
	local info = C_Map.GetMapInfo(view)
	heading:SetText(info and info.name or "")
	if not C.Ready() then
		tally:SetText("reading your path")
	elseif grid then
		local words, reading = walkedWords(view)
		tally:SetText(reading and words .. "\nreading the database" or words)
	else
		tally:SetText("")
	end
end

local NO_AIM = "No arrow or map pin addon to aim with"
local RECORD_OFF = "Harvest's Record is off (Options > AddOns > Harvest)"

-- The band's height, the same whatever the cell: the header and ROWS rows, one with its
-- short line (and the Record notice when shown), or the right column's heading, tally (two
-- lines) and the button, whichever is taller
local function placeBand()
	if detail:GetWidth() < 10 then return end
	local left = LINE2 + ROWS * ROW + SUB + PAD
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
local NODE_WORDS = { [182] = "Herb", [186] = "Ore", [356] = "Fishing pool" }
-- what a question is about: its creature's name, else its object's kind, else the ground
local function about(q)
	if q.npc then return npcName(q.npc) end
	if q.kind == "node" then return NODE_WORDS[q.gather] or "Node" end
	if q.object then return "Treasure" end
	return q.kind == "levels" and "Other levels" or "The ground"
end

-- A question's one short line: what is missing while open, else what was recorded and its day
local SHORT_OPEN = {
	ground = function(q) return q.why == "never walked" and "not walked" or "visited without every nameplate" end,
	levels = "other levels not recorded", sells = "wares not read",
	teaches = "lessons not read", offers = "quests not read", now = "may offer more now",
	handin = "hand-in not read", window = "not spoken to", object = "not opened here",
	node = "not gathered here", drops = function(q) return ("%d of %d corpses"):format(q.have, q.want) end,
}
local SHORT_ANSWERED = {
	ground = "seen with every nameplate", now = "read since", handin = "hand-in read",
	quest = "list and database differ", window = "has a window", object = "opened here",
	node = "gathered here", drops = "drops known",
	moves = function(q) return ("wanders, at least %d seen at once"):format(q.atLeast) end,
}
local function short(q)
	local w = (q.open and SHORT_OPEN or SHORT_ANSWERED)[q.kind]
	if type(w) == "function" then w = w(q) end
	w = w or q.answer or ""
	if not q.open and q.when then
		w = ("%s · %s %d"):format(w, date("%b", q.when), tonumber(date("%d", q.when)))
	end
	return w
end

-- why a question is asked, and what would answer it or what did, in the tooltip of its row
local function explain(owner, q)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(about(q))
	if new(q) then GameTooltip:AddLine("Not in the database: seen only by you", 1, 1, 1, true) end
	GameTooltip:AddLine((q.ask:gsub("^%l", string.upper)) .. "?", 1, 1, 1, true)
	if q.why then GameTooltip:AddLine(q.why, S.DIM[1], S.DIM[2], S.DIM[3], true) end
	if q.open and q.how then GameTooltip:AddLine("Answered by " .. q.how, S.DIM[1], S.DIM[2], S.DIM[3], true) end
	if not q.open and q.answer then GameTooltip:AddLine(q.answer, S.DIM[1], S.DIM[2], S.DIM[3], true) end
	-- a giver's lists read, newest first: what each listed and the character's state then
	local v = q.visits or {}
	for i = #v, 1, -1 do
		local x = v[i]
		local state = x.level and ("level %d, %d quests turned in"):format(x.level, x.turned) or "its quests not on record"
		GameTooltip:AddLine(("%s%s: listed %s; %s%s"):format(date("%m-%d", x.when), x.mine and "" or " (another character)",
			x.listed ~= "" and x.listed or "nothing", state, x.possible and ("; possible then by the database: %s"):format(
			x.possible ~= "" and x.possible or "none") or ""), S.DIM[1], S.DIM[2], S.DIM[3], true)
	end
	GameTooltip:Show()
end

-- aim at question q of cell e: the spot of its creature overlapping the cell nearest its middle
-- (C.Things'), else the cell's middle (an area or a roaming creature has no spot: the cell is
-- what is known)
local function aimQuestion(e, q)
	local x, y
	if q.npc and grid then
		local cx, cy = (e.col + 0.5) * G.CELL, (e.row + 0.5) * G.CELL
		local reach, best = G.CELL / 2 * math.sqrt(2), nil
		for _, t in ipairs(things) do
			if t.npc == q.npc and t.kind == "spot" then
				local d = math.sqrt((t.x - cx) ^ 2 + (t.y - cy) ^ 2)
				if d <= t.r + reach and (not best or d < best) then best, x, y = d, t.x / grid.w * 100, t.y / grid.h * 100 end
			end
		end
	end
	aim(e, x, y, q.kind == "ground" and "Walk here (checklist)" or about(q) .. " (checklist)")
	aimed.question = q
end
-- cell e's ground question while it is not walked: what square aims at on the map
local function unwalked(e)
	for _, q in ipairs(C.CellQuestions(e.map, e.cell) or {}) do
		if q.kind == "ground" then return q.open and q or nil end
	end
end
local function aimedAt(q)
	return aimed and aimed.question and atCell and aimed.map == atCell.map and aimed.cell == atCell.cell and aimed.question.key == q.key
end

-- The cursor's cell's list: its open questions, then one row for the answered, which opens them
-- (opened, closed again as the cursor leaves the cell)
local entries = {} -- { question } or { answered = n }, as the rows show them
local opened       -- the answered are shown
local onRow        -- the entry whose row has the pointer (the mouse's)
-- The controller: the page has one cursor of its own, and one state for it: sel, 0 on the map
-- (its cell, cursor above), else on row sel of the list. Every key the page holds and every word
-- of the foot follow from that state (and the zoom mode) alone, never from where Blizzard's cursor
-- is: the map is the page's one stop for Blizzard's cursor (the band is ignored by it), and while
-- the window has the controller on this page it holds the d-pad (a cell, or a row), cross (into
-- the cell's list, or press the row) and, in the list, circle (back to the map); on the map circle
-- is the window's close, and the tabs are L1/R1.
-- So nothing on the page walks Blizzard's cursor anywhere. Three rounds of steering it over the
-- map and the rows left two cursors that disagreed: it reached the tabs from the list, where cross
-- changed the tab, while circle still went back to the map (the player, 2026-12-02).
local sel = 0
local padMove, padCross, leaveZoom, toMap
-- the cursor's state set, and what circle does with it
local function setSel(i)
	sel = i
	page.pad.circle = zoomMode and leaveZoom or sel > 0 and toMap or nil
end
local drawList, drawQuestions
-- the list scrolled as little as shows row r
local function inView(r)
	local top, bottom = r.top, r.top + r:GetHeight()
	local at = list:GetVerticalScroll()
	if top < at then list:SetVerticalScroll(top)
	elseif bottom > at + list:GetHeight() then list:SetVerticalScroll(bottom - list:GetHeight()) end
	return r
end
-- a row pressed (a click, or cross on the page's cursor): the answered opened or closed, else
-- its question aimed at
local function activate(en)
	if not en then return end
	if en.answered then
		opened = not opened
		return drawQuestions()
	end
	if en.question and atCell then aimQuestion(atCell, en.question) end
	drawList()
end
local function rowAt(i)
	if rows[i] then return rows[i] end
	-- made the first time it is wanted (WC.ChildFrame: never a frame made with a parent once
	-- the window is built)
	local r = WC.ChildFrame("Button", list.content)
	r:SetHeight(ROW)
	r:SetPoint("RIGHT", list.content, "RIGHT")
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetSize(ICON, ICON)
	r.icon:SetPoint("TOPLEFT", 2, -(ROW - ICON) / 2)
	r.text = S.Font(r, "GameFontHighlight")
	r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
	r.text:SetPoint("RIGHT", -2, 0)
	r.text:SetWordWrap(false)
	r.sub = S.Font(r, "GameFontHighlightSmall", S.DIM)
	r.sub:SetPoint("TOPLEFT", r.text, "BOTTOMLEFT", 0, -2)
	r.sub:SetPoint("RIGHT", -2, 0)
	r.sub:SetWordWrap(false)
	S.Hover(r)
	-- the page's cursor on it: lit as the pointer lights a row
	r.lit = r:CreateTexture(nil, "BACKGROUND")
	r.lit:SetTexture([[Interface\QuestFrame\UI-QuestTitleHighlight]])
	r.lit:SetBlendMode("ADD")
	r.lit:SetAlpha(0.5)
	r.lit:SetAllPoints()
	r.lit:Hide()
	r:RegisterForClicks("LeftButtonUp")
	r:SetScript("OnEnter", function(b)
		onRow = b.entry
		if b.question then explain(b, b.question) end
		drawList()
	end)
	r:SetScript("OnLeave", function()
		onRow = nil
		GameTooltip:Hide()
		drawList()
	end)
	r:SetScript("OnClick", function(b) activate(b.entry) end)
	rows[i] = r
	return r
end

-- the rows of entries, each a row high, the one with the pointer or the page's cursor (else the
-- aimed one) a short line taller
drawList = function()
	if sel > #entries then setSel(#entries) end
	local lit = WC.Mouse() and onRow or entries[sel]
	if not lit then
		for _, en in ipairs(entries) do
			if en.question and aimedAt(en.question) then lit = en end
		end
	end
	local y = 0
	for i, en in ipairs(entries) do
		local r = rowAt(i)
		r.entry, r.question, r.toggle = en, en.question or false, en.answered ~= nil
		local q = en.question
		if q then
			icon(r.icon, atlasOf(q))
			r.icon:SetAlpha(q.open and 1 or 0.45)
			local colour = aimedAt(q) and S.BRONZE_LIT or q.open and S.NAME_HL or S.DIM
			r.text:SetTextColor(unpack(colour))
			r.text:SetText(new(q) and about(q) .. "  " .. S.GREY .. "new|r" or about(q))
		else
			icon(r.icon, opened and "QuestCollapse-Hide-Up" or "QuestCollapse-Show-Up")
			r.icon:SetAlpha(1)
			r.text:SetTextColor(unpack(S.DIM))
			r.text:SetText(("%d answered"):format(en.answered))
		end
		local tall = q and en == lit
		r.sub:SetText(tall and short(q) or "")
		r.sub:SetShown(tall)
		r:SetHeight(tall and ROW + SUB or ROW)
		r.lit:SetShown(i == sel)
		r.top = y
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", 0, -y)
		r:SetPoint("RIGHT", list.content, "RIGHT")
		r:Show()
		y = y + r:GetHeight()
	end
	for i = #entries + 1, #rows do
		rows[i]:Hide()
		rows[i].entry, rows[i].question, rows[i].toggle = false, false, false
	end
	list.content:SetHeight(math.max(1, y))
	list:SetVerticalScroll(math.min(list:GetVerticalScroll(), math.max(0, y - list:GetHeight())))
	if sel > 0 then inView(rows[sel]) end
	drawFocus(lit and lit.question or nil)
end

-- the page's cursor onto row i of the list (0: the map), its tooltip with it
local function selectRow(i)
	setSel(math.max(0, math.min(i, #entries)))
	GameTooltip:Hide()
	drawList()
	local en = entries[sel]
	if en and en.question then explain(rows[sel], en.question) end
end
toMap = function() selectRow(0) end

-- the cursor's cell's questions as entries, drawn again when the cell or what is known changes
drawQuestions = function()
	local e = atCell
	local done = {}
	entries = {}
	for _, q in ipairs(e and C.CellQuestions(e.map, e.cell) or {}) do
		if not q.open then
			done[#done + 1] = q
		else
			entries[#entries + 1] = { question = q }
		end
	end
	if #done > 0 then
		entries[#entries + 1] = { answered = #done }
		if opened then
			for _, q in ipairs(done) do entries[#entries + 1] = { question = q } end
		end
	end
	if onRow then
		-- the entry under the cursor, kept by its question across the redraw
		local key = onRow.question and onRow.question.key
		onRow = nil
		for _, en in ipairs(entries) do
			if (en.question and en.question.key == key) or (en.answered and not key) then onRow = en end
		end
	end
	drawList()
end

local function drawDetail()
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
			detail.empty:SetText(WC.Mouse() and "Point at a zone" or "Move the cursor onto a zone")
			return
		end
		detail:ShowHead(true)
		detail.title:SetText(child.name)
		detail.state:SetText((walkedWords(child.mapID)))
		detail.note:SetText((WC.Mouse() and "Click" or WowCompanion_Glyph("PAD1")) .. " to open it")
		return fit()
	end
	local e = atCell
	if not e then
		detail:ShowHead(false)
		detail.empty:SetText("")
		return
	end
	detail:ShowHead(true)
	detail.title:SetText(placeName(e))
	detail.state:SetText(fact(e))
	hint:SetShown(not aimLabel())
	fit()
end

-- the canvas at the zoom: its size, the art's pieces on it
local function layout()
	local z = zoom()
	CW, CH = MW * z, MH * z
	canvas:SetSize(CW, CH)
	pinned:SetSize(CW, CH)
	standsAt = nil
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

-- the view moved to vx, vy, kept on the map: the canvas under it, the art, fog and pins in it
local function pan()
	if not layer then return end
	local z = zoom()
	vx, vy = math.max(0, math.min(1 - 1 / z, vx)), math.max(0, math.min(1 - 1 / z, vy))
	canvas:SetPoint("TOPLEFT", map, "TOPLEFT", -vx * CW, vy * CH)
	pinned:SetPoint("TOPLEFT", map, "TOPLEFT", -vx * CW, vy * CH)
	cull()
	drawFog()
	drawPins()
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

-- the cursor to x, y (0-1; on a grid its cell's centre); the band follows it, its list built
-- again only when the cell changes (the answered closed, the page's cursor on the map)
local function moveTo(x, y)
	cursor = { x = math.max(0, math.min(1, x)), y = math.max(0, math.min(1, y)) }
	local was = atCell
	atCell = nil
	if grid then
		local col, row = cellAt(cursor.x, cursor.y)
		cursor.x, cursor.y = (col + 0.5) * G.CELL / grid.w, (row + 0.5) * G.CELL / grid.h
		atCell = was and was.map == view and was.col == col and was.row == row and was or cell(view, col, row)
	end
	drawMarks()
	if atCell ~= was then
		opened = false
		setSel(0)
		drawQuestions()
	end
	if atCell ~= was or not grid then drawDetail() end
end

-- where the player stands on the map shown, in yards, else the cursor
local function from()
	local map, px, py = C.Here()
	if map == view and px then return px, py end
	if cursor then return cursor.x * grid.w, cursor.y * grid.h end
end

-- the unwalked cell nearest the player when they stand on the map shown, else the cursor
local function nearest()
	if not (grid and C.Ready()) then return end
	local px, py = from()
	if not px then return end
	local e = G.Nearest(grid, C.Clear(view), px, py, 1)[1]
	seek = nil
	if not e then return end
	moveTo((e.col + 0.5) * G.CELL / grid.w, (e.row + 0.5) * G.CELL / grid.h)
	centreOn(cursor.x, cursor.y)
end

-- the thing with open questions (a pin) nearest the player when they stand on the map shown,
-- else the cursor: the cursor on its cell
local function nearestOpen()
	if not grid then return end
	local px, py = from()
	if not px then return end
	local best, far
	for _, t in ipairs(things) do
		if t.open > 0 then
			local u, v = where(t)
			local east, south = u * grid.w - px, v * grid.h - py
			local d = east * east + south * south
			if not far or d < far then best, far = t, d end
		end
	end
	if not best then return end
	local col, row = best.cell % grid.cols, math.floor(best.cell / grid.cols)
	moveTo((col + 0.5) * G.CELL / grid.w, (row + 0.5) * G.CELL / grid.h)
	centreOn(cursor.x, cursor.y)
end
local function anyOpen()
	for _, t in ipairs(things) do
		if t.open > 0 then return true end
	end
end

-- the map mapID shown, the cursor at x, y (0-1; else where the player stands on it, else
-- its middle) and the view centred on it at the zoom kept; when the player stands there, the
-- cursor on the nearest unwalked (once the journal is read: seek); the page's cursor on the map
local function go(mapID, x, y)
	view, grid = mapID, C.Map(mapID)
	if not (grid and atCell and atCell.map == view) then atCell = nil end
	setSel(0)
	if grid then C.Walk(view) end
	things = grid and C.Things(view) or {}
	standsAt = nil
	drawArt()
	local pos = C_Map.GetPlayerMapPosition(view, "player")
	if not x and pos and not hidden(pos.x) and not hidden(pos.y) then x, y = pos.x, pos.y end
	place()
	drawHeading()
	moveTo(x or 0.5, y or 0.5)
	centreOn(cursor.x, cursor.y)
	seek = grid and pos and true or nil
	if seek then nearest() end
	drawQuestions()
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

-- on a map of zones, the zone under the cursor opened
local function openZone()
	local child = cursor and not grid and childAt(cursor.x, cursor.y)
	if child then go(child.mapID) end
end

local function menu()
	local list = {}
	if deepest > 1 and not zoomMode and not WC.Mouse() then list[#list + 1] = { "Zoom with the sticks", function() zoomTo(true) end } end
	if grid then list[#list + 1] = { "Nearest unwalked", nearest } end
	if anyOpen() then list[#list + 1] = { "Nearest open question", nearestOpen } end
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
-- with the mouse on a grid, the cell under the pointer at x, y (0-1; nil off the map) lit
-- faintly, unless it is the cursor's
local function drawHover(x, y)
	if not (grid and x) or onCursor(x, y) then return hover:Hide() end
	hover:Box(cellBox(cellAt(x, y)))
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
-- state, and circle (or R3 again) leaves; the window's foot names those keys (pad.prompts).
-- A plain frame taking stick events holds both sticks from the game while shown (Ring.lua's
-- blocker, measured 2026-11-14), so the character neither walks nor turns; it is shown only in
-- the mode, and hidden the moment the mode ends: left, the window losing the controller's focus
-- or closing, a fight.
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
	setSel(sel)
end
leaveZoom = function() zoomTo(false) end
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

-- what is known changed (a cell walked, a question answered): the fog and pins again; an aim
-- let go once its question is answered (a cell's ground: walked)
C.OnSeen(function()
	-- the things are read again only while the page shows (its showing reads them: go)
	if view and grid and page and page:IsVisible() then things = C.Things(view) or {} end
	dirty, standsAt = true, nil
	if not aimed then return end
	for _, q in ipairs(C.CellQuestions(aimed.map, aimed.cell) or {}) do
		if q.key == aimed.question.key and not q.open then return letGo() end
	end
end)

-- cross on the page's cursor: on the map down into the cell's list, its first row (on a map of
-- zones, the zone opened); in the list the row pressed
padCross = function()
	if sel > 0 then return activate(entries[sel]) end
	if not grid then return openZone() end
	if #entries > 0 then selectRow(1) end
end

-- the d-pad's step of the page's cursor: in the list a row, held between the first and the
-- last (only circle leaves the list: up out of it read as nonsense, the player, 2026-12-02);
-- on the map a cell, the view and the band following it
padMove = function(dx, dy)
	if sel > 0 then
		if dy ~= 0 then selectRow(math.max(1, sel + dy)) end
		return
	end
	if not cursor then return end
	seek = nil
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
	-- to it: the art, the fog over the art, the marks (pins, cursor, arrow) over the fog; the
	-- view's top shadow between fog and marks; sunk in a bark rim, as the lists' cuts are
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
	-- the cursor's cell ringed in white, the pointer's (the mouse's) faintly, both over the arrow
	hover = outline(marks, { 1, 1, 1, 0.4 }, 1, 5, 3)
	box = outline(marks, { 1, 1, 1, 0.95 }, 2, 5, 5)
	arrow = marks:CreateTexture(nil, "OVERLAY", nil, 1)
	if C_Texture.GetAtlasInfo("UI-WorldMapArrow") then arrow:SetAtlas("UI-WorldMapArrow") else arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	arrow:SetSize(ARROW, ARROW)
	local rim = CreateFrame("Frame", nil, holder)
	rim:SetAllPoints(map)
	rim:SetFrameLevel(map:GetFrameLevel() + 10)
	S.BarkRim(rim, -3, -3, -3, -3)
	-- the pins over the rim, following the canvas, never clipped (drawPins)
	pinned = CreateFrame("Frame", nil, holder)
	pinned:SetSize(1, 1)
	pinned:SetPoint("TOPLEFT", map, "TOPLEFT")
	pinned:SetFrameLevel(rim:GetFrameLevel() + 1)
end

local function wireMouse()
	-- the mouse: a click puts the cursor on the cell under the pointer (on a map of zones opens
	-- the zone); the wheel zooms about the pointer; the left button held and moved pans, and
	-- that press moves nothing
	map:SetScript("OnClick", function(_, button)
		if button == "RightButton" then return WC.Window.Menu() end
		if dragged then return end
		if not grid then return openZone() end
		local x, y = pointer()
		if not x then return end
		seek = nil
		moveTo(x, y)
		drawHover(x, y)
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
	map:SetScript("OnLeave", function()
		hover:Hide()
		if WC.Mouse() and not grid then glow:Hide() end
	end)
	WC.MarkFocusable(map)
end

local function buildBand()
	-- the band's left column: the cursor's cell's place and its fact on one line (or the zone
	-- under the cursor), its questions under them, the Record notice under that
	detail = CreateFrame("Frame", nil, band)
	detail:SetPoint("TOPLEFT")
	detail:SetPoint("BOTTOMRIGHT", -RIGHT, 0)
	S.DetailHead(detail)
	detail.title:ClearAllPoints()
	detail.title:SetPoint("TOPLEFT", PAD, -PAD)
	detail.title:SetMaxLines(1)
	detail.state:ClearAllPoints()
	detail.state:SetPoint("BOTTOMLEFT", detail.title, "BOTTOMRIGHT", 10, 1)
	detail.state:SetFontObject("GameFontHighlightSmall")
	detail.state:SetTextColor(unpack(S.DIM))
	detail.state:SetWordWrap(false)
	detail.empty:ClearAllPoints()
	detail.empty:SetPoint("LEFT", PAD, 0)
	detail.empty:SetPoint("RIGHT", -PAD, 0)
	-- the question list: ROWS rows in view, the rest scrolled to (the wheel; the controller's
	-- cursor scrolls it as it walks the rows)
	list = CreateFrame("ScrollFrame", nil, detail)
	list:SetPoint("TOPLEFT", PAD, -LINE2)
	list:SetPoint("RIGHT", -PAD, 0)
	list:SetHeight(ROWS * ROW + SUB)
	list.content = CreateFrame("Frame", nil, list)
	list.content:SetSize(1, 1)
	list:SetScrollChild(list.content)
	list:SetScript("OnSizeChanged", function(self, w) self.content:SetWidth(math.max(1, w)) end)
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(self, delta)
		local most = math.max(0, self.content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.max(0, math.min(most, self:GetVerticalScroll() - delta * ROW)))
	end)
	for i = 1, ROWS + 1 do rowAt(i):Hide() end
	-- a zone's line on a map of zones, where the list would be
	detail.note = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.note:SetPoint("TOPLEFT", list)
	detail.note:SetPoint("RIGHT", list)
	detail.foot = S.Font(detail, "GameFontHighlightSmall", S.DIM)
	detail.foot:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -6)
	detail.foot:SetPoint("RIGHT", -PAD, 0)
	detail.foot:SetText(RECORD_OFF)
	detail.foot:Hide()
	detail:SetScript("OnSizeChanged", placeBand)
	-- the list's rows are the page's own cursor's, never Blizzard's (above)
	WC.MarkIgnored(detail)
	-- the right column: the map's name, how much is walked, and the aim's button
	-- (WindowKeys.lua's, centred under aimSpot) or, with nothing to aim with, why not
	heading = S.Heading(band)
	heading:SetPoint("TOPRIGHT", -PAD, -PAD - 2)
	heading:SetJustifyH("RIGHT")
	heading:SetWordWrap(false)
	tally = S.Font(band, "GameFontHighlightSmall", S.DIM)
	tally:SetPoint("TOPRIGHT", -PAD, -LINE2)
	tally:SetJustifyH("RIGHT")
	tally:SetMaxLines(2)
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
	-- while shown: the arrow as the player moves and turns, with the mouse the cell under the
	-- pointer lit (on a map of zones the pointer is the cursor), and twice a second the fog and
	-- pins when what is known changed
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
			if not grid and x and not onCursor(x, y) then moveTo(x, y) end
			drawHover(x, y)
		end
		since = since + elapsed
		if since < 0.5 then return end
		since = 0
		if dirty then
			drawFog()
			drawPins()
			drawHeading()
			if seek then nearest() end
			drawQuestions()
		end
		drawDetail()
	end)
	p:HookScript("OnHide", function() zoomTo(false) end)
	p:HookScript("OnShow", function()
		C.Read()
		local at = here() or view
		if at then return go(at) end
		heading:SetText("No map here")
		detail:ShowHead(false)
		detail.empty:SetText("The game gives no map here")
	end)
	-- the window's pad (WindowKeys.lua): the d-pad and cross the page's cursor's, circle as setSel
	-- says, square (the page's button) aims at the cursor's cell while it is not walked, triangle the menu
	p.pad = {
		spot = aimSpot,
		spotCentre = true,
		move = padMove,
		cross = padCross,
		square = function()
			local q = atCell and unwalked(atCell)
			if q then aimQuestion(atCell, q) drawList() end
		end,
		squareLabel = function() return atCell and unwalked(atCell) and aimLabel() or nil end,
		menu = menu,
		first = function() return map end,
		-- R3 enters the zoom mode and leaves it
		stick = function() zoomTo(not zoomMode) end,
		-- the foot's words for cross and circle where the page's cursor is, and for the sticks
		-- (cross on a cell with no rows does nothing, and is not named)
		prompts = function()
			if zoomMode then return { { "PADLSTICKAXIS", "Pan" }, { "PADRSTICKAXIS", "Zoom" }, { "PAD2", "Leave" } } end
			if sel == 0 then
				if grid and #entries == 0 then return { { "PADRSTICK", "Zoom" } } end
				return { { "PAD1", grid and "List" or "Open" }, { "PADRSTICK", "Zoom" } }
			end
			return { { "PAD1", entries[sel].answered and (opened and "Hide answered" or "Show answered") or "Aim" },
				{ "PAD2", "Map" }, { "PADRSTICK", "Zoom" } }
		end,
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
