-- The way on the minimap and the world map: the arrow's planned route (WowCompanion_Nav sets it through
-- the pins capability's route), drawn as lines of our own over each map, never written into Blizzard's
-- (as Pins.lua's pins: one frame of ours over the minimap, one on the world map's canvas).
--   WCPins.Route(lines, marks)  lines { { c (continent), kind ("walk", "flight", "ride", "bearing"), later (a leg after
--     the one under way), from (it begins where the player stands), pts { { x, y }, ... } } } in world yards
--     (x north, y west, as UnitPosition), marks { { c, x, y } } where the way changes (a flight master, a
--     boat's stop); nil lines: none. The first point of a line from the player may be moved by its owner
--     (the point of the way in sight, sliding along it): both maps read it as it is
-- Each segment is a dark outline under a coloured core: walks gold, flights sky blue, boats and zeppelins
-- sea green, unmapped bearings grey, the legs after the one under way fainter. On the minimap (one frame of ours over it, its
-- level + 4, under Pins.lua's pins) a segment is cut at its round edge and drawn only on the player's
-- continent, twenty times a second while there is a way, turned with a rotating minimap as the pins are
-- (WCPins.OnMinimap); on the world map (a frame on its canvas, just under its points of interest) each
-- point is placed on the map shown (C_Map.GetMapPosFromWorldPos) once a map and a way, a segment drawn when
-- both its ends are on it, its width kept on screen as the canvas zooms, drawn again only when the map,
-- the way, the canvas or the player's place on it changes. A draw that throws (a place the game hides) hides
-- the way on that map until one does not.
local COLOURS = { bearing = { 0.75, 0.70, 0.63 }, walk = { 1, 0.82, 0 }, flight = { 0.55, 0.78, 1 }, ride = { 0.45, 0.85, 0.7 } }
local LATER = 0.45 -- the alpha of the legs after the one under way
local route = { lines = nil, marks = nil, version = 0 }
local secret = issecretvalue or function() return false end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v == nil or secret(v) then return false end
	end
	return true
end

-- a pool of segments (outline and core) and marks on a frame
local function pool(frame)
	local p = { frame = frame, segs = {}, marks = {} }
	function p.seg(i)
		local s = p.segs[i]
		if not s then
			s = { edge = frame:CreateLine(nil, "ARTWORK", nil, 0), core = frame:CreateLine(nil, "ARTWORK", nil, 1) }
			s.edge:SetColorTexture(0, 0, 0, 0.75)
			p.segs[i] = s
		end
		return s
	end
	function p.mark(i)
		local m = p.marks[i]
		if not m then
			m = { edge = frame:CreateTexture(nil, "OVERLAY", nil, 0), dot = frame:CreateTexture(nil, "OVERLAY", nil, 1) }
			for _, t in ipairs({ m.edge, m.dot }) do
				t:SetColorTexture(1, 1, 1, 1)
				local mask = frame:CreateMaskTexture()
				mask:SetAtlas("CircleMask")
				mask:SetAllPoints(t)
				t:AddMaskTexture(mask)
			end
			m.edge:SetVertexColor(0, 0, 0, 0.8)
			p.marks[i] = m
		end
		return m
	end
	function p.hideFrom(n, k)
		for i = n, #p.segs do p.segs[i].edge:Hide() p.segs[i].core:Hide() end
		for i = k, #p.marks do p.marks[i].edge:Hide() p.marks[i].dot:Hide() end
	end
	return p
end

local function drawSeg(p, i, line, x0, y0, x1, y1, point, width)
	local s = p.seg(i)
	local c = COLOURS[line.kind] or COLOURS.walk
	s.core:SetColorTexture(c[1], c[2], c[3], line.later and LATER or 1)
	s.edge:SetAlpha(line.later and LATER or 1)
	s.edge:SetStartPoint(point, p.frame, x0, y0)
	s.edge:SetEndPoint(point, p.frame, x1, y1)
	s.core:SetStartPoint(point, p.frame, x0, y0)
	s.core:SetEndPoint(point, p.frame, x1, y1)
	s.edge:SetThickness(width + 2)
	s.core:SetThickness(width)
	s.edge:Show()
	s.core:Show()
end

local function drawMark(p, k, point, x, y, size)
	local m = p.mark(k)
	m.dot:ClearAllPoints(); m.dot:SetPoint("CENTER", p.frame, point, x, y)
	m.edge:ClearAllPoints(); m.edge:SetPoint("CENTER", m.dot, "CENTER")
	m.dot:SetSize(size, size)
	m.edge:SetSize(size + 4, size + 4)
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

-- The minimap
do
	local layer, p, drawn
	local NOMARKS = {}
	local function draw()
		local lines = route.lines
		if not lines then p.hideFrom(1, 1); drawn = nil; return end
		if Minimap.IsVisible and not Minimap:IsVisible() then drawn = nil; return end
		local pn, pw, _, hc = UnitPosition("player")
		local yards = C_Minimap and C_Minimap.GetViewRadius and C_Minimap.GetViewRadius()
		local half = Minimap:GetWidth() / 2
		if not (known(pn, pw, hc) and yards and yards > 0 and half > 0) then p.hideFrom(1, 1); drawn = nil; return end
		local scale = half / yards
		-- (a turning minimap with no facing to turn by shows no way, never one unturned)
		local rotate = GetCVar("rotateMinimap") == "1"
		local facing = 0
		if rotate then
			facing = GetPlayerFacing()
			if not known(facing) then p.hideFrom(1, 1); drawn = nil; return end
		end
		local l1 = lines[1]
		local l1from = l1 and l1.from or false
		local p1 = l1 and l1.pts and l1.pts[1]
		local fx, fy = p1 and p1.x, p1 and p1.y
		if drawn and drawn.version == route.version and drawn.pn == pn and drawn.pw == pw and drawn.hc == hc
			and drawn.yards == yards and drawn.half == half and drawn.rotate == rotate and drawn.facing == facing
			and drawn.fx == fx and drawn.fy == fy and drawn.l1from == l1from then return end
		drawn = drawn or {}
		drawn.version, drawn.pn, drawn.pw, drawn.hc = route.version, pn, pw, hc
		drawn.yards, drawn.half, drawn.rotate, drawn.facing = yards, half, rotate, facing
		drawn.fx, drawn.fy, drawn.l1from = fx, fy, l1from
		local on = WCPins.OnMinimap
		local r = half - 2
		local n, k = 0, 0
		for _, line in ipairs(lines) do
			if line.c == hc then
				local pts = line.pts
				local px, py
				if line.from then px, py = 0, 0 end
				for i = 1, #pts do
					local qx, qy = on(pts[i].x, pts[i].y, pn, pw, scale, rotate, facing)
					if px then
						local x0, y0, x1, y1 = WCPins.Clip(px, py, qx, qy, r)
						if x0 then
							n = n + 1
							drawSeg(p, n, line, x0, y0, x1, y1, "CENTER", 3)
						end
					end
					px, py = qx, qy
				end
			end
		end
		for _, m in ipairs(route.marks or NOMARKS) do
			if m.c == hc then
				local x, y = on(m.x, m.y, pn, pw, scale, rotate, facing)
				if x * x + y * y <= (r - 4) * (r - 4) then
					k = k + 1
					drawMark(p, k, "CENTER", x, y, 7)
				end
			end
		end
		p.hideFrom(n + 1, k + 1)
	end
	local function tick()
		local ok, err = pcall(draw)
		WCPins.routeError = not ok and tostring(err) or nil
		if not ok then p.hideFrom(1, 1); drawn = nil end
	end
	-- a new way (or none) drawn at once, then on dirty frames while there is one
	function route.minimap()
		drawn = nil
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
	local f = CreateFrame("Frame")
	f:RegisterEvent("PLAYER_LOGIN")
	f:SetScript("OnEvent", function()
		if layer or not Minimap then return end
		layer = WC.ChildFrame("Frame", Minimap, true)
		layer:SetAllPoints(Minimap)
		layer:SetFrameLevel(Minimap:GetFrameLevel() + 4)
		p = pool(layer)
		route.minimap()
	end)
end

-- The world map
do
	local layer, p, placed
	local function place(cont, x, y, shown)
		local ok, mapID, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(x, y), shown)
		if not (ok and pos and mapID == shown) then return nil end
		return pos:GetXY()
	end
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
		if drawn and drawn.placed == placed and drawn.w == w and drawn.h == h and drawn.scale == scale
			and drawn.px == px and drawn.py == py then return end
		drawn = drawn or {}
		drawn.placed, drawn.w, drawn.h, drawn.scale, drawn.px, drawn.py = placed, w, h, scale, px, py
		local n, k = 0, 0
		for i, line in ipairs(lines) do
			local list = placed.lines[i]
			if line.from and px and line.c == hc and list[1] then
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
		for _, m in ipairs(placed.marks) do
			if m then
				k = k + 1
				drawMark(p, k, "TOPLEFT", m[1] * w, -m[2] * h, 9 / scale)
			end
		end
		p.hideFrom(n + 1, k + 1)
	end
	local function attach()
		if layer or not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
		local canvas = WorldMapFrame:GetCanvas()
		layer = WC.ChildFrame("Frame", canvas, true)
		layer:SetAllPoints(canvas)
		p = pool(layer)
		local elapsed = 0
		-- the map opened, or a new way: drawn at the next frame, not a tenth of a second on
		function route.world() elapsed = 0.1 end
		layer:SetScript("OnShow", route.world)
		layer:SetScript("OnUpdate", function(_, dt)
			elapsed = elapsed + dt
			if elapsed < 0.1 then return end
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
	local f = CreateFrame("Frame")
	f:RegisterEvent("PLAYER_LOGIN")
	f:RegisterEvent("ADDON_LOADED")
	f:SetScript("OnEvent", function(_, event, name)
		if event == "PLAYER_LOGIN" or name == "Blizzard_WorldMap" then attach() end
	end)
end

function WCPins.Route(lines, marks)
	route.lines = lines and #lines > 0 and lines or nil
	route.marks = route.lines and marks or nil
	route.version = route.version + 1
	route.minimap()
	if route.world then route.world() end
	return true
end
