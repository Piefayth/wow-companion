-- Reusable zone map preview (WC.MapView): shared by Errands' route map and the Chat side panel.
-- Draws shaded Blizzard map art via Core's `mapArt` capability (Harvest_Checklist/Provide.lua) in a
-- thin bronze frame, with route stops (Style.Joint + gold legs), pins with soft shadow and gold
-- selection ring (MiniMap-TrackingBorder), shaded areas in MapArt.LOOK's palette, and the player's
-- live arrow. Every lazily created child frame goes through WC.ChildFrame.
--
-- WC.MapView(parent) -> mv:
--   mv.frame: the clipped map frame (anchor TOPLEFT/TOPRIGHT as needed)
--   mv:Draw(spec, width, maxHeight) -> shown (bool), height
--     spec = {
--       map = uiMapID,
--       stops = { { n, x, y, done, next, chosen, key }, ... },      -- 0-100 coords; route joints + gold legs
--       marks = { { x, y, atlas, file, lit, other, key, label }, ... }, -- 0-100 coords; pins + selection ring
--       areas = { { x, y, radius, x0, y0, x1, y1, fill, outline, mw, mh, tone = "area"|"roam"|"weak",
--                   fillColor, edgeColor, noEdge }, ... },          -- 0-100 boxes or Compendium yard shapes
--       loading = { words = "...", done = n, total = n } | string,  -- optional Style.Progress bar at map foot
--       onPick = function(entry) ... end, -- mouse click on a mark or stop
--     }
--   mv:Hide()
local S = WC.Style

local MAP_SHAPE = 120 / 190
local MANY, BEAD = 9, 9
local PIN, DIM_PIN, ARROW = 16, 13, 22
local LAY_BUDGET_MS = 2.0
local LAY_CHECK_EVERY = 64

local DEFAULT_LOOK = {
	area = { 0.8, 0.6, 0.32, 0.38 },
	areaEdge = { 0.96, 0.78, 0.46, 1 },
	roam = { 0.84, 0.94, 1, 0.28 },
	roamEdge = { 0.75, 0.9, 1, 1 },
	weak = { 0.84, 0.94, 1, 0.16 },
	fusedLow = { 0.08, 0.56, 0.54, 0.24 },
	fusedMid = { 0.16, 0.78, 0.68, 0.46 },
	fusedHigh = { 0.98, 0.80, 0.24, 0.76 },
	fusedEdge = { 0.14, 0.72, 0.66, 0.78 },
	edge = 1.5,
	dimSize = 13,
	arrow = 22,
}

local function sameColor(a, b)
	if a == b then return true end
	if not (a and b) then return false end
	return a[1] == b[1] and a[2] == b[2] and a[3] == b[3] and (a[4] or 1) == (b[4] or 1)
end

local function fallbackFusedColor(look, q, maxQ, dim)
	local t = (maxQ and maxQ > 1) and (q - 1) / (maxQ - 1) or 1
	if t < 0 then t = 0 elseif t > 1 then t = 1 end
	local a, b, u
	if t <= 0.5 then
		a = look.fusedLow or DEFAULT_LOOK.fusedLow
		b = look.fusedMid or DEFAULT_LOOK.fusedMid
		u = t * 2
	else
		a = look.fusedMid or DEFAULT_LOOK.fusedMid
		b = look.fusedHigh or DEFAULT_LOOK.fusedHigh
		u = (t - 0.5) * 2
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

local function mapArtCap()
	return WC.Has and WC.Has("mapArt", "new") and WC.Use("mapArt") or nil
end

WC.MapViewProto = WC.MapViewProto or {}
local MV = WC.MapViewProto
MV.__index = MV

function MV:StopLay()
	self.layCo = nil
	if self.layFrame then self.layFrame:SetScript("OnUpdate", nil) end
end

function MV:StepLay()
	local co = self.layCo
	if not co then
		self:StopLay()
		return true
	end
	local nowFn = debugprofilestop
	self.layStop = nowFn and (nowFn() + LAY_BUDGET_MS) or nil
	local ok, err = coroutine.resume(co)
	if not ok then
		self:StopLay()
		if geterrorhandler then geterrorhandler()(err) else error(err) end
		return true
	end
	if coroutine.status(co) == "dead" then
		self:StopLay()
		return true
	end
	return false
end

function MV:Hide()
	self:StopLay()
	if self.loading then self.loading:Hide() end
	self.wasLoadingMap = nil
	self.frame:Hide()
end

function MV:EnsureArt()
	if self.art then return self.art end
	local cap = mapArtCap()
	if cap and cap.new then
		self.art = cap.new(self.canvas)
	end
	return self.art
end

function MV:Draw(spec, width, maxHeight)
	local f = self.frame
	local ov = self.overlay or f
	local canvas = self.canvas
	local map = spec and spec.map
	if not map then
		self:StopLay()
		f:Hide()
		return false, 0
	end
	f:Show()
	local w = math.max(40, width or (f:GetParent() and f:GetParent():GetWidth()) or 200)
	local h = math.floor(w * MAP_SHAPE + 0.5)
	if maxHeight and maxHeight > 60 then h = math.min(h, math.floor(maxHeight)) end
	f:SetHeight(h)

	local art = self:EnsureArt()
	local layer = art and art:Draw(map)
	local aw = layer and layer.layerWidth or 1002
	local ah = layer and layer.layerHeight or 668
	local scale = math.max(w / aw, h / ah)
	if art then
		art:Layout(scale)
		art:Shade()
	end
	local ox, oy = (w - aw * scale) / 2, (h - ah * scale) / 2
	canvas:ClearAllPoints()
	canvas:SetPoint("TOPLEFT", f, "TOPLEFT", ox, -oy)
	canvas:SetSize(aw * scale, ah * scale)
	canvas:SetFrameLevel(f:GetFrameLevel() + 1)
	if self.overlay then
		self.overlay:SetFrameLevel(f:GetFrameLevel() + 2)
	end
	local function at(x, y)
		return ox + x / 100 * aw * scale, -(oy + y / 100 * ah * scale)
	end

	local cap = mapArtCap()
	local look = (cap and cap.look and cap.look()) or DEFAULT_LOOK
	local dimSize = look.dimSize or DIM_PIN
	local arrowSize = look.arrow or ARROW
	self.arrow:SetSize(arrowSize, arrowSize)

	-- Shaded areas (0-100 boxes/radii and true Compendium yard shapes with trapezoids + outlines)
	self.shapeFills = self.shapeFills or {}
	self.shapeLines = self.shapeLines or {}
	local shapeFills, shapeLines = self.shapeFills, self.shapeLines
	local areaN = 0
	local shapeEntries = {}
	local mapSize
	for _, a in ipairs(spec.areas or {}) do
		if a.fill or a.outline or a.fused then
			local mw, mh = a.mw, a.mh
			if not (mw and mh) then
				if mapSize == nil then mapSize = (cap and cap.size and cap.size(map)) or false end
				if mapSize then mw, mh = mapSize.w, mapSize.h end
			end
			if mw and mh and mw > 0 and mh > 0 then
				local fc = a.fillColor
					or (a.tone == "weak" and (look.weak or DEFAULT_LOOK.weak))
					or (a.tone == "roam" and (look.roam or DEFAULT_LOOK.roam))
					or (look.area or DEFAULT_LOOK.area)
				local ec
				if not a.noEdge then
					ec = a.edgeColor
						or (a.fused and (look.fusedEdge or DEFAULT_LOOK.fusedEdge))
						or (a.tone == "roam" and (look.roamEdge or DEFAULT_LOOK.roamEdge))
						or (a.tone ~= "weak" and (look.areaEdge or DEFAULT_LOOK.areaEdge))
						or nil
				end
				shapeEntries[#shapeEntries + 1] = {
					fill = a.fill, outline = a.outline, fused = a.fused, fusedDim = a.fusedDim or false,
					mw = mw, mh = mh, fc = fc, ec = ec,
				}
			end
		else
			local x0, y0, x1, y1
			if a.x0 and a.y0 and a.x1 and a.y1 then
				x0, y0, x1, y1 = a.x0, a.y0, a.x1, a.y1
			elseif a.x and a.y then
				local r = a.radius or 5
				x0, y0, x1, y1 = a.x - r, a.y - r, a.x + r, a.y + r
			end
			if x0 then
				areaN = areaN + 1
				local box = self.areas[areaN]
				if not box then
					box = { fill = ov:CreateTexture(nil, "ARTWORK", nil, 0), edges = {} }
					for e = 1, 4 do box.edges[e] = ov:CreateTexture(nil, "ARTWORK", nil, 1) end
					self.areas[areaN] = box
				end
				local px0, py0 = at(math.max(0, x0), math.max(0, y0))
				local px1, py1 = at(math.min(100, x1), math.min(100, y1))
				local bw = math.max(4, px1 - px0)
				local bh = math.max(4, py0 - py1)
				local fillCol = a.fillColor or (a.tone == "roam" and look.roam) or (a.tone == "weak" and (look.weak or DEFAULT_LOOK.weak)) or look.area
				local edgeCol = a.edgeColor or (a.tone == "roam" and look.roamEdge) or look.areaEdge
				box.fill:ClearAllPoints()
				box.fill:SetPoint("TOPLEFT", ov, "TOPLEFT", px0, py0)
				box.fill:SetSize(bw, bh)
				box.fill:SetColorTexture(fillCol[1], fillCol[2], fillCol[3], fillCol[4])
				box.fill:Show()
				local thick = look.edge or 1.5
				local coords = {
					{ px0, py0, bw, thick },
					{ px0, py1 + thick, bw, thick },
					{ px0, py0, thick, bh },
					{ px1 - thick, py0, thick, bh },
				}
				for e = 1, 4 do
					local t = box.edges[e]
					if a.noEdge or not edgeCol then
						t:Hide()
					else
						t:ClearAllPoints()
						t:SetPoint("TOPLEFT", ov, "TOPLEFT", coords[e][1], coords[e][2])
						t:SetSize(coords[e][3], coords[e][4])
						t:SetColorTexture(edgeCol[1], edgeCol[2], edgeCol[3], edgeCol[4])
						t:Show()
					end
				end
			end
		end
	end
	for i = areaN + 1, #self.areas do
		self.areas[i].fill:Hide()
		for e = 1, 4 do self.areas[i].edges[e]:Hide() end
	end

	-- True polygon/trapezoid shapes (cached by geometry identity + viewport transform)
	local prev = self.shapeSig
	local sameShapes = prev and prev.map == map and prev.ox == ox and prev.oy == oy and prev.aw == aw and prev.ah == ah
		and prev.scale == scale and #prev.entries == #shapeEntries
	if sameShapes then
		for i, cur in ipairs(shapeEntries) do
			local old = prev.entries[i]
			if old.fill ~= cur.fill or old.outline ~= cur.outline or old.fused ~= cur.fused
				or old.fusedDim ~= cur.fusedDim or old.mw ~= cur.mw or old.mh ~= cur.mh
				or not sameColor(old.fc, cur.fc) or not sameColor(old.ec, cur.ec) then
				sameShapes = false
				break
			end
		end
	end
	if not sameShapes then
		self:StopLay()
		-- Clear stale geometry immediately when switching maps or emptying shapes
		if #shapeEntries == 0 or not (prev and prev.map == map) then
			for i = 1, #shapeFills do shapeFills[i]:Hide() end
			for i = 1, #shapeLines do shapeLines[i]:Hide() end
			self.shapeFillCount, self.shapeLineCount = 0, 0
		end
		self.shapeSig = { map = map, ox = ox, oy = oy, aw = aw, ah = ah, scale = scale, entries = shapeEntries }
		if #shapeEntries > 0 then
			local thick = look.edge or 1.5
			local sxBase, syBase = aw * scale, ah * scale
			local capColor = cap and cap.fusedColor
			local mv = self
			local fillN, lineN = 0, 0
			local function maybeYield(ops)
				if ops % LAY_CHECK_EVERY == 0 and mv.layStop and debugprofilestop and debugprofilestop() >= mv.layStop then
					mv.shapeFillCount, mv.shapeLineCount = fillN, lineN
					coroutine.yield()
				end
			end
			self.layCo = coroutine.create(function()
				local ops = 0
				for _, se in ipairs(shapeEntries) do
					local sx, sy = sxBase / se.mw, syBase / se.mh
					local fc, ec = se.fc, se.ec
					if se.fused and se.fused.rows then
						local step, maxQ, dim = se.fused.step or 4, se.fused.maxQ or 15, se.fusedDim
						for j, row in pairs(se.fused.rows) do
							local py0 = -(oy + j * step * sy)
							local th = step * sy
							for q = 1, #row, 3 do
								local px0 = ox + row[q] * step * sx
								local tw = (row[q + 1] - row[q] + 1) * step * sx
								if tw > 0 and th > 0 then
									fillN = fillN + 1
									local t = shapeFills[fillN]
									if not t then
										t = ov:CreateTexture(nil, "ARTWORK", nil, 0)
										shapeFills[fillN] = t
									end
									local r, g, b, al
									if capColor then
										r, g, b, al = capColor(row[q + 2], maxQ, dim)
									else
										r, g, b, al = fallbackFusedColor(look, row[q + 2], maxQ, dim)
									end
									t:SetColorTexture(r, g, b, al)
									t:ClearAllPoints()
									t:SetPoint("TOPLEFT", ov, "TOPLEFT", px0, py0)
									t:SetSize(tw, th)
									if t.SetVertexOffset then
										t:SetVertexOffset(1, 0, 0)
										t:SetVertexOffset(2, 0, 0)
										t:SetVertexOffset(3, 0, 0)
										t:SetVertexOffset(4, 0, 0)
									end
									t:Show()
									ops = ops + 1
									maybeYield(ops)
								end
							end
						end
					end
					for _, z in ipairs(se.fill or {}) do
						local pa0, pa1 = ox + z[3] * sx, ox + z[4] * sx
						local pb0, pb1 = ox + z[5] * sx, ox + z[6] * sx
						local py0, py1 = -(oy + z[1] * sy), -(oy + z[2] * sy)
						local px0, px1 = math.min(pa0, pa1), math.max(pb0, pb1)
						local tw, th = px1 - px0, py0 - py1
						if tw > 0 and th > 0 then
							fillN = fillN + 1
							local t = shapeFills[fillN]
							if not t then
								t = ov:CreateTexture(nil, "ARTWORK", nil, 0)
								shapeFills[fillN] = t
							end
							t:SetColorTexture(fc[1], fc[2], fc[3], fc[4] or 1)
							t:ClearAllPoints()
							t:SetPoint("TOPLEFT", ov, "TOPLEFT", px0, py0)
							t:SetSize(tw, th)
							if t.SetVertexOffset then
								t:SetVertexOffset(1, pa0 - px0, 0)
								t:SetVertexOffset(2, pa1 - px0, 0)
								t:SetVertexOffset(3, pb0 - px1, 0)
								t:SetVertexOffset(4, pb1 - px1, 0)
							end
							t:Show()
							ops = ops + 1
							maybeYield(ops)
						end
					end
					if ec and se.outline then
						for _, loop in ipairs(se.outline) do
							local n = math.floor(#loop / 2)
							for q = 1, n do
								local r = q % n + 1
								local ax, ay = ox + loop[2 * q - 1] * sx, -(oy + loop[2 * q] * sy)
								local bx, by = ox + loop[2 * r - 1] * sx, -(oy + loop[2 * r] * sy)
								lineN = lineN + 1
								local ln = shapeLines[lineN]
								if not ln then
									ln = ov:CreateLine(nil, "ARTWORK", nil, 1)
									shapeLines[lineN] = ln
								end
								ln:SetColorTexture(ec[1], ec[2], ec[3], ec[4] or 1)
								ln:SetThickness(thick)
								ln:SetStartPoint("TOPLEFT", ov, ax, ay)
								ln:SetEndPoint("TOPLEFT", ov, bx, by)
								ln:Show()
								ops = ops + 1
								maybeYield(ops)
							end
						end
					end
				end
				for i = fillN + 1, #shapeFills do shapeFills[i]:Hide() end
				for i = lineN + 1, #shapeLines do shapeLines[i]:Hide() end
				mv.shapeFillCount, mv.shapeLineCount = fillN, lineN
			end)
			if not self:StepLay() then
				if not self.layFrame then self.layFrame = WC.ChildFrame("Frame", f, true) end
				self.layFrame:SetScript("OnUpdate", function() mv:StepLay() end)
			end
		end
	end

	-- Route stops (numbered Style.Joint + gold CreateLine legs)
	local stops = spec.stops or {}
	local beads = #stops > MANY
	local stopN, prev = 0, nil
	local hitN = 0
	local onPick = spec.onPick
	local function placeHit(px, py, size, entry)
		if not (onPick and WC.Mouse()) then return end
		hitN = hitN + 1
		local b = self.hits[hitN]
		if not b then
			b = WC.ChildFrame("Button", ov, true)
			WC.MarkIgnored(b)
			b:SetFrameLevel(ov:GetFrameLevel() + 4)
			b:SetScript("OnClick", function(btn)
				if btn.pick and btn.entry then btn.pick(btn.entry) end
			end)
			b:SetScript("OnEnter", function(btn)
				if btn.entry and btn.entry.label then
					GameTooltip:SetOwner(btn, "ANCHOR_TOP")
					GameTooltip:SetText(btn.entry.label, 1, 0.82, 0)
					GameTooltip:Show()
				end
			end)
			b:SetScript("OnLeave", function() GameTooltip:Hide() end)
			self.hits[hitN] = b
		end
		b.pick, b.entry = onPick, entry
		b:ClearAllPoints()
		b:SetPoint("CENTER", ov, "TOPLEFT", px, py)
		b:SetSize(math.max(18, size), math.max(18, size))
		b:Show()
	end

	for _, s in ipairs(stops) do
		if s.x and s.y then
			stopN = stopN + 1
			self.joints[stopN] = self.joints[stopN] or S.Joint(ov)
			local px, py = at(s.x, s.y)
			local state = s.chosen and "next" or s.done and "done" or s.next and "next" or nil
			local size = (beads and not s.chosen) and BEAD or nil
			self.joints[stopN]:Set(ov, px, py, s.n or stopN, state, size)
			placeHit(px, py, size or S.JOINT, s)
			if prev then
				local leg = self.legs[stopN - 1]
				if not leg then
					leg = ov:CreateLine(nil, "ARTWORK")
					leg:SetThickness(2)
					self.legs[stopN - 1] = leg
				end
				leg:SetColorTexture(S.GOLD[1], S.GOLD[2], S.GOLD[3], 0.85)
				leg:SetStartPoint("TOPLEFT", ov, prev[1], prev[2])
				leg:SetEndPoint("TOPLEFT", ov, px, py)
				leg:Show()
			end
			prev = { px, py }
		end
	end
	for i = stopN + 1, #self.joints do self.joints[i]:Hide() end
	for i = math.max(stopN, 1), #self.legs do self.legs[i]:Hide() end

	-- Point marks (pins with soft shadow + Blizzard gold ring on lit pin)
	local markN, ringed = 0, nil
	for _, k in ipairs(spec.marks or {}) do
		if k.x and k.y then
			markN = markN + 1
			local sh = self.shadows[markN]
			if not sh then
				sh = ov:CreateTexture(nil, "ARTWORK", nil, 1)
				self.shadows[markN] = sh
			end
			local t = self.pins[markN]
			if not t then
				t = ov:CreateTexture(nil, "ARTWORK", nil, 2)
				self.pins[markN] = t
			end
			local size = k.lit and (PIN * 1.3) or dimSize
			t:SetDrawLayer(k.lit and "OVERLAY" or "ARTWORK", 2)
			for _, tex in ipairs({ sh, t }) do
				if k.atlas and WC.HasAtlas(k.atlas) then
					tex:SetAtlas(k.atlas)
				elseif k.file then
					tex:SetTexture(k.file)
				else
					tex:SetAtlas("Waypoint-MapPin-Untracked")
				end
				tex:SetSize(size, size)
			end
			t:SetVertexColor(1, 1, 1)
			t:SetAlpha(k.other and 0.5 or 1)
			sh:SetVertexColor(0, 0, 0)
			sh:SetAlpha(0.6)
			local px, py = at(k.x, k.y)
			t:ClearAllPoints()
			t:SetPoint("CENTER", ov, "TOPLEFT", px, py)
			sh:ClearAllPoints()
			sh:SetPoint("CENTER", t, "CENTER", 1, -1)
			t:Show()
			sh:Show()
			if k.lit and not ringed then ringed = { x = px, y = py, size = size } end
			placeHit(px, py, size, k)
		end
	end
	for i = markN + 1, #self.pins do
		self.pins[i]:Hide()
		self.shadows[i]:Hide()
	end
	for i = hitN + 1, #self.hits do self.hits[i]:Hide() end

	if ringed then
		local rs = ringed.size * 2.1
		self.ring:SetSize(rs, rs)
		self.ring:ClearAllPoints()
		self.ring:SetPoint("CENTER", ov, "TOPLEFT", ringed.x + rs * 12 / 64, ringed.y - rs * 13 / 64)
		self.ring:Show()
	else
		self.ring:Hide()
	end

	-- Player arrow
	local pos = C_Map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
	if pos then
		local px, py = at(pos.x * 100, pos.y * 100)
		self.arrow:ClearAllPoints()
		self.arrow:SetPoint("CENTER", ov, "TOPLEFT", px, py)
		self.arrow:SetRotation(GetPlayerFacing and GetPlayerFacing() or 0)
		self.arrow:Show()
	else
		self.arrow:Hide()
	end

	-- Shared Style.Progress loading bar at map foot (matches Compendium preview's UI.working)
	if self.loading then
		local ld = spec.loading
		if ld then
			local words = type(ld) == "table" and (ld.words or "") or tostring(ld)
			local done = type(ld) == "table" and tonumber(ld.done) or 0
			local total = type(ld) == "table" and tonumber(ld.total) or 1
			self.loading:Set(done, total, words)
			self.loading:Show()
			self.wasLoadingMap = map
		else
			if self.wasLoadingMap == map and self.loading:IsShown() and not self.loading.ending and self.loading.End then
				self.loading:End()
			elseif self.wasLoadingMap ~= map then
				self.loading:Hide()
			end
			self.wasLoadingMap = nil
		end
	end

	return true, h
end

function WC.MapView(parent)
	local f = WC.ChildFrame("Frame", parent, true)
	f:SetHeight(120)
	f:SetClipsChildren(true)

	local canvas = WC.ChildFrame("Frame", f, true)
	canvas:SetAllPoints()

	local overlay = WC.ChildFrame("Frame", f, true)
	overlay:SetAllPoints()
	overlay:SetFrameLevel(f:GetFrameLevel() + 2)

	-- thin bronze frame closing the map, matching ErrandsRoute and Chart
	for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local r = overlay:CreateTexture(nil, "OVERLAY", nil, 3)
		r:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.8)
		r:SetPoint(edge[1])
		r:SetPoint(edge[2])
		if i <= 2 then r:SetHeight(1) else r:SetWidth(1) end
	end

	local ring = overlay:CreateTexture(nil, "OVERLAY", nil, 1)
	ring:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
	ring:SetVertexColor(S.GOLD[1], S.GOLD[2], S.GOLD[3], 1)
	ring:Hide()

	local arrow = overlay:CreateTexture(nil, "OVERLAY", nil, 2)
	arrow:SetTexture([[Interface\Minimap\MinimapArrow]])
	arrow:SetSize(ARROW, ARROW)
	arrow:Hide()

	local loading
	if S and S.Progress then
		loading = S.Progress(overlay)
		loading:SetPoint("BOTTOMLEFT", overlay, "BOTTOMLEFT", 6, 6)
		loading:SetPoint("BOTTOMRIGHT", overlay, "BOTTOMRIGHT", -6, 6)
		loading:SetFrameLevel(overlay:GetFrameLevel() + 5)
		loading:Hide()
	end

	return setmetatable({
		frame = f,
		canvas = canvas,
		overlay = overlay,
		ring = ring,
		arrow = arrow,
		loading = loading,
		pins = {},
		shadows = {},
		joints = {},
		legs = {},
		areas = {},
		shapeFills = {},
		shapeLines = {},
		shapeFillCount = 0,
		shapeLineCount = 0,
		hits = {},
	}, MV)
end
