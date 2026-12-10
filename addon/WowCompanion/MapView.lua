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
--       areas = { { x, y, radius, x0, y0, x1, y1, tone = "area"|"roam" }, ... }, -- 0-100 coords
--       onPick = function(entry) ... end, -- mouse click on a mark or stop
--     }
--   mv:Hide()
local S = WC.Style

local MAP_SHAPE = 120 / 190
local MANY, BEAD = 9, 9
local PIN, DIM_PIN, ARROW = 16, 13, 22

local DEFAULT_LOOK = {
	area = { 0.8, 0.6, 0.32, 0.38 },
	areaEdge = { 0.96, 0.78, 0.46, 1 },
	roam = { 0.84, 0.94, 1, 0.28 },
	roamEdge = { 0.75, 0.9, 1, 1 },
	edge = 1.5,
	dimSize = 13,
	arrow = 22,
}

local function mapArtCap()
	return WC.Has and WC.Has("mapArt", "new") and WC.Use("mapArt") or nil
end

WC.MapViewProto = WC.MapViewProto or {}
local MV = WC.MapViewProto
MV.__index = MV

function MV:Hide()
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

	-- Compendium shaped areas (trapezoid fills + outline segments in yard coords, scaled to pixels/yard)
	local mapInfo = cap and cap.size and cap.size(map)
	local k = mapInfo and mapInfo.w and mapInfo.w > 0 and ((aw * scale) / mapInfo.w) or nil
	if k and spec.shapes and #spec.shapes > 0 then
		local sf = self.shapeFrame
		sf:ClearAllPoints()
		sf:SetPoint("TOPLEFT", ov, "TOPLEFT", ox / k, -oy / k)
		sf:SetScale(k)
		sf:Show()
		local sig = tostring(map) .. ":" .. tostring(#spec.shapes)
		for _, sp in ipairs(spec.shapes) do sig = sig .. ":" .. tostring(sp.shape or sp.traps) end
		if self.shapeSig ~= sig or self.shapeK ~= k then
			self.shapeSig, self.shapeK = sig, k
			local nt, nl = 0, 0
			local edgeW = (look.edge or 1.5) / k
			for _, sp in ipairs(spec.shapes) do
				if sp.fill and sp.traps then
					local c = sp.fill
					for _, z in ipairs(sp.traps) do
						local y0, y1, a0, a1, b0, b1 = z[1], z[2], z[3], z[4], z[5], z[6]
						local x0, x1 = math.min(a0, a1), math.max(b0, b1)
						nt = nt + 1
						local t = self.shapeTex[nt]
						if not t then
							t = sf:CreateTexture(nil, "ARTWORK", nil, 0)
							self.shapeTex[nt] = t
						end
						t:SetColorTexture(c[1], c[2], c[3], c[4])
						t:ClearAllPoints()
						t:SetPoint("TOPLEFT", sf, "TOPLEFT", x0, -y0)
						t:SetSize(x1 - x0, y1 - y0)
						t:SetVertexOffset(1, a0 - x0, 0)
						t:SetVertexOffset(2, a1 - x0, 0)
						t:SetVertexOffset(3, b0 - x1, 0)
						t:SetVertexOffset(4, b1 - x1, 0)
						t:Show()
					end
				end
				if sp.edge and sp.outlines then
					local c = sp.edge
					for _, line in ipairs(sp.outlines) do
						local n = #line / 2
						for q = 1, n do
							local r = q % n + 1
							nl = nl + 1
							local ln = self.shapeLines[nl]
							if not ln then
								ln = sf:CreateLine(nil, "ARTWORK", nil, 1)
								self.shapeLines[nl] = ln
							end
							ln:SetColorTexture(c[1], c[2], c[3], c[4])
							ln:SetThickness(edgeW)
							ln:SetStartPoint("TOPLEFT", sf, line[2 * q - 1], -line[2 * q])
							ln:SetEndPoint("TOPLEFT", sf, line[2 * r - 1], -line[2 * r])
							ln:Show()
						end
					end
				end
			end
			for i = nt + 1, #self.shapeTex do self.shapeTex[i]:Hide() end
			for i = nl + 1, #self.shapeLines do self.shapeLines[i]:Hide() end
		end
	else
		self.shapeFrame:Hide()
		self.shapeSig = nil
	end

	-- Shaded areas (boxes or centre+radius in 0-100 map coordinates)
	local areaN = 0
	for _, a in ipairs(spec.areas or {}) do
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
			local fillCol = a.tone == "roam" and look.roam or look.area
			local edgeCol = a.tone == "roam" and look.roamEdge or look.areaEdge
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
				t:ClearAllPoints()
				t:SetPoint("TOPLEFT", ov, "TOPLEFT", coords[e][1], coords[e][2])
				t:SetSize(coords[e][3], coords[e][4])
				t:SetColorTexture(edgeCol[1], edgeCol[2], edgeCol[3], edgeCol[4])
				t:Show()
			end
		end
	end
	for i = areaN + 1, #self.areas do
		self.areas[i].fill:Hide()
		for e = 1, 4 do self.areas[i].edges[e]:Hide() end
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

	local shapeFrame = WC.ChildFrame("Frame", overlay, true)
	shapeFrame:SetSize(1, 1)
	shapeFrame:Hide()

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

	return setmetatable({
		frame = f,
		canvas = canvas,
		overlay = overlay,
		shapeFrame = shapeFrame,
		shapeTex = {},
		shapeLines = {},
		ring = ring,
		arrow = arrow,
		pins = {},
		shadows = {},
		joints = {},
		legs = {},
		areas = {},
		hits = {},
	}, MV)
end
