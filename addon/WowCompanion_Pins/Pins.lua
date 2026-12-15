-- Agent pins: places the agent talks about ("they're around 72, 69"), drawn on
-- the minimap as a dot, with a shaded disc for an area. The agent sets them from
-- a lua step; they live in WowCompanionPinsDB.pins, so they survive a reload.
--   WCPins.Set({ { map = 1440, x = 72.5, y = 69.5, r = 40, label = "Outrunners" }, ... })
--   WCPins.Add({ ... })    WCPins.Clear()
-- map is a uiMapID, x and y are the 0-100 map coordinates players quote, r is a
-- radius in yards (0 or nil for a dot alone), color an optional { r, g, b }. On the minimap, drawn only
-- while the player is on the pin's continent.
WCPins = WCPins or {}
WC.Pins = WCPins
-- where a world point (north, west yards) lies on the minimap from the player at (pn, pw): its offset from
-- the minimap's centre in pixels, scale pixels a yard; on a rotating minimap (rotateMinimap) turned so the
-- way the player faces (facing: 0 north, growing toward the west) is up
function WCPins.OnMinimap(north, west, pn, pw, scale, rotate, facing)
	local ox, oy = -(west - pw) * scale, (north - pn) * scale
	if rotate then
		local sin, cos = math.sin(facing), math.cos(facing)
		ox, oy = ox * cos + oy * sin, -ox * sin + oy * cos
	end
	return ox, oy
end
local secret = issecretvalue or function() return false end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if secret(v) or v == nil then return false end
	end
	return true
end
-- A blocked read hides the route. Redacted coordinates still allow independent world map legs.
function WCPins.Position()
	local ok, n, w, _, c = pcall(UnitPosition, "player")
	if ok and known(n, w, c) then return true, n, w, c end
	return ok
end
function WCPins.MinimapView()
	local _, n, w, c = WCPins.Position()
	local yards = C_Minimap and C_Minimap.GetViewRadius and C_Minimap.GetViewRadius()
	local half = Minimap:GetWidth() / 2
	if not (n and known(yards) and yards > 0 and half > 0) then return end
	local rotate = GetCVar("rotateMinimap") == "1"
	local facing = 0
	if rotate then
		facing = GetPlayerFacing()
		if not known(facing) then return end
	end
	return n, w, c, yards, half, rotate, facing
end
-- Keep the current fault visible to diagnostics and report its onset even
-- if the next frame recovers.
function WCPins.Paint(field, draw)
	local ok, err = pcall(draw)
	local message = not ok and tostring(err) or nil
	if WCPins[field] ~= message then
		WCPins[field] = message
		if message then geterrorhandler()("Pins " .. field .. ": " .. message) end
	end
	return ok
end
WC.Saved("WowCompanion_Pins", "WowCompanionPinsDB")
-- What outlives this file's second run (wow-companion dev-load; Engine.lua's header): the layers and their pieces, the
-- minimap's ticker and the frames listening for login and the world map (WC.Kept)
local K = WC.Kept("Pins")
local GOLD = { 1, 0.82, 0 }
local function trim(pool, n)
	for i = n + 1, pool.used or 0 do
		local p = pool[i]
		p.area:Hide(); p.dot:Hide(); p.edge:Hide()
	end
	pool.used = n
end
local function newPiece(layer)
	local function disc(level, sub)
		local t = layer:CreateTexture(nil, level, nil, sub)
		t:SetColorTexture(1, 1, 1, 1)
		local m = layer:CreateMaskTexture()
		m:SetAtlas("CircleMask")
		m:SetAllPoints(t)
		t:AddMaskTexture(m)
		return t
	end
	local p = { area = disc("ARTWORK", 0), edge = disc("OVERLAY", 0), dot = disc("OVERLAY", 1) }
	p.edge:SetVertexColor(0, 0, 0, 0.8)
	p.edge:SetPoint("CENTER", p.dot, "CENTER")
	if layer.mask then
		p.area:AddMaskTexture(layer.mask)
		p.dot:SetSize(9, 9)
		p.edge:SetSize(12, 12)
	end
	return p
end
local function piece(pool, layer, i)
	if not pool[i] then pool[i] = newPiece(layer) end
	if i > (pool.used or 0) then pool.used = i end
	return pool[i]
end
local function world(pin, nav)
	local p = pin.world
	if p then return p.c, p.x, p.y end
	if nav and nav.world and pin.map and pin.x and pin.y then return nav.world(pin.map, pin.x, pin.y) end
end
do
	-- How it works and what went wrong: docs/api-useful.md, "Minimap pins".
	K.miniPool = K.miniPool or {}
	local layer, pool = K.miniLayer, K.miniPool
	local function makeLayer()
		if layer or not Minimap then return layer end
		layer = WC.ChildFrame("Frame", Minimap, true) -- (made with no parent: Engine.lua says why)
		K.miniLayer = layer
		layer:SetAllPoints(Minimap)
		layer:SetFrameLevel(Minimap:GetFrameLevel() + 5)
		-- the minimap is round: anything past its edge is masked away
		-- the CircleMask atlas, not the portrait file: a texture or mask made from
		-- that file drew nothing on the minimap, while plain colour did
		-- (measured: a red square showed, every disc did not)
		layer.mask = layer:CreateMaskTexture()
		layer.mask:SetAtlas("CircleMask")
		layer.mask:SetAllPoints(Minimap)
		return layer
	end
	local function draw()
		local pins = WowCompanionPinsDB and WowCompanionPinsDB.pins
		if not (layer and pins and #pins > 0) then trim(pool, 0) return end
		local pn, pw, hc, yards, half, rotate, facing = WCPins.MinimapView()
		if not pn then trim(pool, 0) return end
		local scale, shown, nav = half / yards, 0, WC.Use("nav")
		for _, pin in ipairs(pins) do
			local c, n, wv = world(pin, nav)
			if c and c == hc then
				local ox, oy = WCPins.OnMinimap(n, wv, pn, pw, scale, rotate, facing)
				shown = shown + 1
				local p = piece(pool, layer, shown)
				local col = pin.color or GOLD
				local dist = math.sqrt(ox * ox + oy * oy)
				-- a texture keeps only one working mask here, so the minimap's
				-- round edge never clipped the area: keep it inside by size
				-- instead. Off the map there is no area, only the rim dot.
				local r = math.min((pin.r or 0) * scale, half - 2 - dist)
				if r > 2 then
					p.area:ClearAllPoints()
					p.area:SetPoint("CENTER", layer, "CENTER", ox, oy)
					p.area:SetSize(r * 2, r * 2)
					p.area:SetVertexColor(col[1], col[2], col[3], 0.28)
					p.area:Show()
				elseif p.area:IsShown() then
					p.area:Hide()
				end
				-- past the edge the dot sits on the rim, pointing the way
				local limit = half - 6
				local dx, dy = ox, oy
				if dist > limit then dx, dy = ox / dist * limit, oy / dist * limit end
				p.dot:ClearAllPoints(); p.dot:SetPoint("CENTER", layer, "CENTER", dx, dy)
				p.dot:SetVertexColor(col[1], col[2], col[3], 1)
				p.dot:Show(); p.edge:Show()
			end
		end
		trim(pool, shown)
	end
	function K.draw()
		if not WCPins.Paint("lastError", draw) then trim(pool, 0) end
	end
	-- Keep one ticker for as long as there are pins. Each tick uses the current painter.
	local function follow()
		local pins = WowCompanionPinsDB.pins
		if not (pins and #pins > 0) then
			if K.ticker then K.ticker:Cancel() K.ticker = nil end
			trim(pool, 0)
		elseif not K.ticker and makeLayer() then
			K.ticker = C_Timer.NewTicker(0.05, function() K.draw() end)
		end
	end
	function WCPins.Set(list)
		WowCompanionPinsDB.pins = list or {}
		follow()
		return #WowCompanionPinsDB.pins
	end
	function WCPins.Add(pin)
		WowCompanionPinsDB.pins = WowCompanionPinsDB.pins or {}
		table.insert(WowCompanionPinsDB.pins, pin)
		follow()
		return #WowCompanionPinsDB.pins
	end
	function WCPins.List() return WowCompanionPinsDB and WowCompanionPinsDB.pins or {} end
	function WCPins.Clear()
		WowCompanionPinsDB.pins = {}
		follow()
	end
	if not K.boot then
		WC.SettingsPage.Remove("Map", "Route style")
		WC.SettingsPage.Remove("Map", "Route dot size")
		WC.SettingsPage.Add({ kind = "button", section = "Clean up", order = 80, label = "Clear map pins", button = "Clear",
			text = "Remove every pin on your minimap and world map.", onClick = function() WCPins.Clear() end })
		K.boot = CreateFrame("Frame")
	end
	K.boot:RegisterEvent("PLAYER_LOGIN")
	K.boot:SetScript("OnEvent", follow)
	if K.miniLayer then follow() end
end

-- The same pins on the world map. Not a data provider: AcquirePin and
-- AddDataProvider reach into Blizzard's map tables, and writing into those from
-- insecure code is the kind of thing that taints. Instead one frame of ours rides
-- on the map's canvas (WorldMapFrame:GetCanvas(), the ScrollContainer child that
-- pans and zooms), and each pin is placed by its position on whatever map is shown.
-- A pin given on a zone map is carried to the shown map through world yards:
-- the nav capability's world, then GetMapPosFromWorldPos(continent, pos, shownMap).
do
	K.mapPool = K.mapPool or {}
	local layer, pool = K.mapLayer, K.mapPool
	local function onMap(pin, shown)
		local cont, n, w = world(pin, WC.Use("nav"))
		if not cont then return end
		local okPos, mapID, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(n, w), shown)
		if not (okPos and pos and mapID == shown) then return end
		local x, y = pos:GetXY()
		local rx
		if (pin.r or 0) > 0 then
			-- the radius in map units: a point r yards north, measured on this map
			local okR, _, edge = pcall(C_Map.GetMapPosFromWorldPos, cont, CreateVector2D(n + pin.r, w), shown)
			if okR and edge then
				local ex, ey = edge:GetXY()
				rx = math.sqrt((ex - x) ^ 2 + (ey - y) ^ 2)
			end
		end
		return x, y, rx
	end
	local function draw()
		local map = WorldMapFrame
		local pins = WowCompanionPinsDB and WowCompanionPinsDB.pins
		if not (map and map:IsShown() and pins and #pins > 0) then trim(pool, 0) return end
		local shown = map:GetMapID()
		local canvas = map:GetCanvas()
		local w, h = canvas:GetWidth(), canvas:GetHeight()
		-- dots keep their size on screen while the canvas zooms
		local scale = map.GetCanvasScale and map:GetCanvasScale() or 1
		if not scale or scale <= 0 then scale = 1 end
		local n = 0
		for _, pin in ipairs(pins) do
			local x, y, rx = onMap(pin, shown)
			if x then
				n = n + 1
				local p = piece(pool, layer, n)
				local c = pin.color or GOLD
				local px, py = x * w, -y * h
				if rx and rx * w > 4 / scale then
					p.area:ClearAllPoints()
					p.area:SetPoint("CENTER", layer, "TOPLEFT", px, py)
					p.area:SetSize(rx * w * 2, rx * w * 2)
					p.area:SetVertexColor(c[1], c[2], c[3], 0.3)
					p.area:Show()
				elseif p.area:IsShown() then
					p.area:Hide()
				end
				p.dot:ClearAllPoints(); p.dot:SetPoint("CENTER", layer, "TOPLEFT", px, py)
				p.dot:SetSize(12 / scale, 12 / scale)
				p.dot:SetVertexColor(c[1], c[2], c[3], 1)
				p.edge:SetSize(16 / scale, 16 / scale)
				p.dot:Show(); p.edge:Show()
			end
		end
		trim(pool, n)
	end
	local function attach()
		if not layer then
			if not (WorldMapFrame and WorldMapFrame.GetCanvas) then return end
			local canvas = WorldMapFrame:GetCanvas()
			if not canvas then return end
			layer = WC.ChildFrame("Frame", canvas, true)
			layer:SetAllPoints(canvas)
			K.mapLayer = layer
		end
		local elapsed = 0
		layer:SetScript("OnUpdate", function(_, dt)
			elapsed = elapsed + dt
			if elapsed < 0.1 then return end
			elapsed = 0
			-- the map's art and fog are pins of Blizzard's at levels in the
			-- thousands (a fixed canvas + 20 drew every dot under them, measured
			-- 2026-11-28): sit where its points of interest start, above the art
			-- and below the quest pins
			local levels = WorldMapFrame.GetPinFrameLevelsManager and WorldMapFrame:GetPinFrameLevelsManager()
			local start = levels and levels:GetFrameLevelStart("PIN_FRAME_LEVEL_AREA_POI")
			if start and layer:GetFrameLevel() ~= start then layer:SetFrameLevel(start) end
			if not WCPins.Paint("mapError", draw) then trim(pool, 0) end
		end)
	end
	K.mapEvents = K.mapEvents or CreateFrame("Frame")
	K.mapEvents:RegisterEvent("PLAYER_LOGIN")
	K.mapEvents:RegisterEvent("ADDON_LOADED")
	local function cleanSave()
		WowCompanionPinsDB.routeStyle, WowCompanionPinsDB.routeDot = nil, nil
	end
	K.mapEvents:SetScript("OnEvent", function(_, event, name)
		if name == "WowCompanion_Pins" then cleanSave() end
		if event == "PLAYER_LOGIN" or name == "Blizzard_WorldMap" then attach() end
	end)
	if WowCompanionPinsDB then cleanSave() end
	-- (run again: the layer's script from this run's code)
	if layer then attach() end
end
