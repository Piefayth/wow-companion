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

function WC.MapView(parent)
	local f = WC.ChildFrame("Frame", parent, true)
	f:SetHeight(120)
	f:SetClipsChildren(true)

	-- thin bronze frame closing the map, matching ErrandsRoute and Chart
	for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local r = f:CreateTexture(nil, "OVERLAY", nil, 3)
		r:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.8)
		r:SetPoint(edge[1])
		r:SetPoint(edge[2])
		if i <= 2 then r:SetHeight(1) else r:SetWidth(1) end
	end

	local canvas = WC.ChildFrame("Frame", f, true)
	canvas:SetAllPoints()

	local ring = f:CreateTexture(nil, "OVERLAY", nil, 1)
	ring:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
	ring:SetVertexColor(S.GOLD[1], S.GOLD[2], S.GOLD[3], 1)
	ring:Hide()

	local arrow = f:CreateTexture(nil, "OVERLAY", nil, 2)
	arrow:SetTexture([[Interface\Minimap\MinimapArrow]])
	arrow:SetSize(ARROW, ARROW)
	arrow:Hide()

	local mv = {
		frame = f,
		canvas = canvas,
		ring = ring,
		arrow = arrow,
		pins = {},
		shadows = {},
		joints = {},
		legs = {},
		areas = {},
		hits = {},
	}

	local function ensureArt()
		if mv.art then return mv.art end
		local cap = mapArtCap()
		if cap and cap.new then
			mv.art = cap.new(canvas)
		end
		return mv.art
	end

	function mv:Hide()
		f:Hide()
	end

	function mv:Draw(spec, width, maxHeight)
		local map = spec and spec.map
		if not map then
			f:Hide()
			return false, 0
		end
		f:Show()
		local w = math.max(40, width or parent:GetWidth() or 200)
		local h = math.floor(w * MAP_SHAPE + 0.5)
		if maxHeight and maxHeight > 60 then h = math.min(h, math.floor(maxHeight)) end
		f:SetHeight(h)

		local art = ensureArt()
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
		local function at(x, y)
			return ox + x / 100 * aw * scale, -(oy + y / 100 * ah * scale)
		end

		local cap = mapArtCap()
		local look = (cap and cap.look and cap.look()) or DEFAULT_LOOK
		local dimSize = look.dimSize or DIM_PIN
		local arrowSize = look.arrow or ARROW
		arrow:SetSize(arrowSize, arrowSize)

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
				local box = mv.areas[areaN]
				if not box then
					box = { fill = f:CreateTexture(nil, "ARTWORK", nil, 0), edges = {} }
					for e = 1, 4 do box.edges[e] = f:CreateTexture(nil, "ARTWORK", nil, 1) end
					mv.areas[areaN] = box
				end
				local px0, py0 = at(math.max(0, x0), math.max(0, y0))
				local px1, py1 = at(math.min(100, x1), math.min(100, y1))
				local bw = math.max(4, px1 - px0)
				local bh = math.max(4, py0 - py1)
				local fillCol = a.tone == "roam" and look.roam or look.area
				local edgeCol = a.tone == "roam" and look.roamEdge or look.areaEdge
				box.fill:ClearAllPoints()
				box.fill:SetPoint("TOPLEFT", f, "TOPLEFT", px0, py0)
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
					t:SetPoint("TOPLEFT", f, "TOPLEFT", coords[e][1], coords[e][2])
					t:SetSize(coords[e][3], coords[e][4])
					t:SetColorTexture(edgeCol[1], edgeCol[2], edgeCol[3], edgeCol[4])
					t:Show()
				end
			end
		end
		for i = areaN + 1, #mv.areas do
			mv.areas[i].fill:Hide()
			for e = 1, 4 do mv.areas[i].edges[e]:Hide() end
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
			local b = mv.hits[hitN]
			if not b then
				b = WC.ChildFrame("Button", f, true)
				WC.MarkIgnored(b)
				b:SetFrameLevel(f:GetFrameLevel() + 6)
				b:SetScript("OnClick", function(self)
					if self.pick and self.entry then self.pick(self.entry) end
				end)
				b:SetScript("OnEnter", function(self)
					if self.entry and self.entry.label then
						GameTooltip:SetOwner(self, "ANCHOR_TOP")
						GameTooltip:SetText(self.entry.label, 1, 0.82, 0)
						GameTooltip:Show()
					end
				end)
				b:SetScript("OnLeave", function() GameTooltip:Hide() end)
				mv.hits[hitN] = b
			end
			b.pick, b.entry = onPick, entry
			b:ClearAllPoints()
			b:SetPoint("CENTER", f, "TOPLEFT", px, py)
			b:SetSize(math.max(18, size), math.max(18, size))
			b:Show()
		end

		for _, s in ipairs(stops) do
			if s.x and s.y then
				stopN = stopN + 1
				mv.joints[stopN] = mv.joints[stopN] or S.Joint(f)
				local px, py = at(s.x, s.y)
				local state = s.chosen and "next" or s.done and "done" or s.next and "next" or nil
				local size = (beads and not s.chosen) and BEAD or nil
				mv.joints[stopN]:Set(f, px, py, s.n or stopN, state, size)
				placeHit(px, py, size or S.JOINT, s)
				if prev then
					local leg = mv.legs[stopN - 1]
					if not leg then
						leg = f:CreateLine(nil, "ARTWORK")
						leg:SetThickness(2)
						mv.legs[stopN - 1] = leg
					end
					leg:SetColorTexture(S.GOLD[1], S.GOLD[2], S.GOLD[3], 0.85)
					leg:SetStartPoint("TOPLEFT", f, prev[1], prev[2])
					leg:SetEndPoint("TOPLEFT", f, px, py)
					leg:Show()
				end
				prev = { px, py }
			end
		end
		for i = stopN + 1, #mv.joints do mv.joints[i]:Hide() end
		for i = math.max(stopN, 1), #mv.legs do mv.legs[i]:Hide() end

		-- Point marks (pins with soft shadow + Blizzard gold ring on lit pin)
		local markN, ringed = 0, nil
		for _, k in ipairs(spec.marks or {}) do
			if k.x and k.y then
				markN = markN + 1
				local sh = mv.shadows[markN]
				if not sh then
					sh = f:CreateTexture(nil, "ARTWORK", nil, 1)
					mv.shadows[markN] = sh
				end
				local t = mv.pins[markN]
				if not t then
					t = f:CreateTexture(nil, "ARTWORK", nil, 2)
					mv.pins[markN] = t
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
				t:SetPoint("CENTER", f, "TOPLEFT", px, py)
				sh:ClearAllPoints()
				sh:SetPoint("CENTER", t, "CENTER", 1, -1)
				t:Show()
				sh:Show()
				if k.lit and not ringed then ringed = { x = px, y = py, size = size } end
				placeHit(px, py, size, k)
			end
		end
		for i = markN + 1, #mv.pins do
			mv.pins[i]:Hide()
			mv.shadows[i]:Hide()
		end
		for i = hitN + 1, #mv.hits do mv.hits[i]:Hide() end

		if ringed then
			local rs = ringed.size * 2.1
			ring:SetSize(rs, rs)
			ring:ClearAllPoints()
			ring:SetPoint("CENTER", f, "TOPLEFT", ringed.x + rs * 12 / 64, ringed.y - rs * 13 / 64)
			ring:Show()
		else
			ring:Hide()
		end

		-- Player arrow
		local pos = C_Map and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(map, "player")
		if pos then
			local px, py = at(pos.x * 100, pos.y * 100)
			arrow:ClearAllPoints()
			arrow:SetPoint("CENTER", f, "TOPLEFT", px, py)
			arrow:SetRotation(GetPlayerFacing and GetPlayerFacing() or 0)
			arrow:Show()
		else
			arrow:Hide()
		end

		return true, h
	end

	return mv
end
