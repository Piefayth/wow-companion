-- WowCompanion_Agent: full-size in-game image viewer (ShotView).
-- Opens any chat shot (`![caption](shot:name:WxH)`) at 1:1 physical pixel size (or fit-to-screen
-- with a 1:1 toggle and drag/wheel pan when larger than the viewport), using the Companion
-- window's own forged bronze rim, marbled slate bands, and standard Style parts.
-- Reached by left-clicking any image in Chat (mouse) or via Triangle -> More -> View image (controller).

local K = WC.Kept("Agent/ShotView")

local ART = [[Interface\AddOns\WowCompanion_Agent\Art\%s-%s-26]]
local RIM, BAND, RULE_FOOT = 6, 34, 37
local RULE_H = RULE_FOOT - BAND
local FOOT = 44 -- holds Style.Button (28 tall) with clean margin top & bottom
local FOOT_TOP = RIM + FOOT + RULE_H
local CLOSE, CLOSE_PAD = 14, 3
local PAD = 12
local SHADE, SHADE_A = 12, 0.7

local function pow2(n)
	local p = 1
	while p < n do p = p * 2 end
	return p
end

local function niceCaption(shot)
	if not shot then return "Image" end
	local c = shot.caption
	if type(c) == "string" and c ~= "" and c ~= shot.name then return c end
	return (tostring(shot.name or "Image"):gsub("_", " "))
end

local function dressFrame(frame)
	local S = WC.Style
	local function piece(name, layer, sub)
		local t = S.Unsnapped(frame:CreateTexture(nil, layer or "BORDER", nil, sub or 0))
		t:SetTexture(ART:format("Frame", name))
		t:SetTexCoord(0, 1, 0, 1)
		return t
	end
	local tl = piece("TopLeftCorner")
	local tr = piece("TopRightCorner")
	local bl = piece("BottomLeftCorner")
	local br = piece("BottomRightCorner")
	local te = piece("TopEdge")
	local be = piece("BottomEdge")
	local le = piece("LeftEdge")
	local re = piece("RightEdge")
	tl:SetPoint("TOPLEFT", frame)
	tr:SetPoint("TOPRIGHT", frame)
	bl:SetPoint("BOTTOMLEFT", frame)
	br:SetPoint("BOTTOMRIGHT", frame)
	tl:SetSize(RIM, RULE_FOOT)
	tr:SetSize(RIM, RULE_FOOT)
	bl:SetSize(RIM, RIM)
	br:SetSize(RIM, RIM)
	te:SetPoint("TOPLEFT", tl, "TOPRIGHT")
	te:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
	be:SetPoint("TOPLEFT", bl, "TOPRIGHT")
	be:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
	le:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
	le:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
	re:SetPoint("TOPLEFT", tr, "BOTTOMLEFT")
	re:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")

	local body = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
	S.Stone(body, "claude")
	body:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	body:SetPoint("BOTTOMRIGHT", -RIM, FOOT_TOP)

	local foot = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
	S.Stone(foot, "you")
	foot:SetPoint("BOTTOMLEFT", RIM, RIM)
	foot:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	foot:SetHeight(FOOT)

	local footRule = S.Unsnapped(frame:CreateTexture(nil, "BORDER", nil, 1))
	footRule:SetTexture(ART:format("Frame", "TopEdge"))
	footRule:SetTexCoord(0, 1, BAND / RULE_FOOT, 1)
	footRule:SetPoint("BOTTOMLEFT", foot, "TOPLEFT")
	footRule:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
	footRule:SetHeight(RULE_H)

	local topShade = S.Unsnapped(frame:CreateTexture(nil, "OVERLAY", nil, 1))
	topShade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	topShade:SetAlpha(SHADE_A)
	topShade:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	topShade:SetPoint("TOPRIGHT", -RIM, -RULE_FOOT)
	topShade:SetHeight(SHADE)

	local botShade = S.Unsnapped(frame:CreateTexture(nil, "OVERLAY", nil, 1))
	botShade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	botShade:SetTexCoord(0, 1, 1, 0)
	botShade:SetAlpha(SHADE_A)
	botShade:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
	botShade:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	botShade:SetHeight(SHADE)
end

local function buildViewer()
	if K.frame then return K.frame end
	if WC.CursorLocked() then return nil end
	local S = WC.Style
	local made, frame = pcall(CreateFrame, "Frame", "WowCompanionShotView", UIParent,
		"FocusFramesInterfaceTemplate, GamepadBaseDialogTemplate")
	if not made or not frame then
		frame = CreateFrame("Frame", "WowCompanionShotView", UIParent)
	end
	frame:SetSize(720, 560)
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	frame:SetFrameStrata("FULLSCREEN_DIALOG")
	frame:SetFrameLevel(40)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:Hide()
	dressFrame(frame)
	if WC.FocusArt and WC.FocusArt.Dress then WC.FocusArt.Dress(frame) end

	local title = S.Font(frame, S.FONT.title)
	title:SetPoint("LEFT", frame, "TOPLEFT", RIM + S.HEAD_PAD, -(RIM + BAND / 2) + S.HeadLine())
	title:SetJustifyH("LEFT")
	title:SetWordWrap(false)
	frame.title = title

	local close = CreateFrame("Button", nil, frame)
	close:SetSize(CLOSE, CLOSE)
	close:SetPoint("TOPRIGHT", -(RIM + CLOSE_PAD), -(RIM + BAND - CLOSE) / 2)
	close:SetNormalTexture(ART:format("Close", "Normal"))
	close:SetPushedTexture(ART:format("Close", "Pushed"))
	close:SetHighlightTexture(ART:format("Close", "Highlight"), "ADD")
	close:SetScript("OnClick", function() WC.HidePanel(frame) end)
	WC.MarkIgnored(close)
	frame.CloseButton = close -- Circle closes cleanly via SmartNavigation

	local meta = S.Font(frame, S.FONT.caption, S.CAPTION)
	meta:SetPoint("RIGHT", close, "LEFT", -12, S.HeadLine(S.SIZE.caption))
	meta:SetJustifyH("RIGHT")
	meta:SetWordWrap(false)
	frame.meta = meta

	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", RIM + PAD, -(RULE_FOOT + PAD))
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(RIM + PAD), FOOT_TOP + PAD)
	scroll:EnableMouse(true)
	scroll:EnableMouseWheel(true)
	local canvas = CreateFrame("Frame", nil, scroll)
	canvas:SetSize(1, 1)
	scroll:SetScrollChild(canvas)
	local img = S.Unsnapped(canvas:CreateTexture(nil, "ARTWORK"))
	img:SetPoint("CENTER", canvas, "CENTER", 0, 0)
	frame.scroll, frame.canvas, frame.img = scroll, canvas, img

	-- Mouse wheel and click-drag pan when zoomed larger than viewport.
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local step = IsShiftKeyDown() and 180 or 72
		if IsControlKeyDown() then
			local maxX = math.max(0, self:GetHorizontalScrollRange())
			self:SetHorizontalScroll(math.max(0, math.min(maxX, self:GetHorizontalScroll() - delta * step)))
		else
			local maxY = math.max(0, self:GetVerticalScrollRange())
			self:SetVerticalScroll(math.max(0, math.min(maxY, self:GetVerticalScroll() - delta * step)))
		end
	end)
	local drag
	scroll:SetScript("OnMouseDown", function(self, button)
		if button == "RightButton" then return WC.HidePanel(frame) end
		if button ~= "LeftButton" then return end
		local cx, cy = GetCursorPosition()
		local sc = self:GetEffectiveScale()
		drag = {
			x = cx / sc, y = cy / sc,
			sx = self:GetHorizontalScroll(), sy = self:GetVerticalScroll(),
		}
		self:SetScript("OnUpdate", function(me)
			if not drag or not IsMouseButtonDown("LeftButton") then
				drag = nil
				return me:SetScript("OnUpdate", nil)
			end
			local nx, ny = GetCursorPosition()
			local esc = me:GetEffectiveScale()
			local dx = nx / esc - drag.x
			local dy = ny / esc - drag.y
			local maxX = math.max(0, me:GetHorizontalScrollRange())
			local maxY = math.max(0, me:GetVerticalScrollRange())
			me:SetHorizontalScroll(math.max(0, math.min(maxX, drag.sx - dx)))
			me:SetVerticalScroll(math.max(0, math.min(maxY, drag.sy + dy)))
		end)
	end)
	scroll:SetScript("OnMouseUp", function(self)
		drag = nil
		self:SetScript("OnUpdate", nil)
	end)

	local function makeBtn(label, also, onClick)
		local b = S.Button(frame)
		b:SetLabel(label, also)
		b:SetScript("OnClick", onClick)
		WC.MarkFocusable(b)
		return b
	end
	local footMidY = RIM + FOOT / 2
	frame.closeBtn = makeBtn("Close", nil, function() WC.HidePanel(frame) end)
	frame.closeBtn:SetPoint("RIGHT", frame, "BOTTOMRIGHT", -(RIM + PAD), footMidY)
	frame.zoomBtn = makeBtn("1:1 Size", "Fit Screen", function()
		K.fullSize = not K.fullSize
		K.paint()
	end)
	frame.zoomBtn:SetPoint("RIGHT", frame.closeBtn, "LEFT", -12, 0)
	frame.nextBtn = makeBtn("Next", nil, function()
		if K.shots and #K.shots > 1 then
			K.index = (K.index % #K.shots) + 1
			K.paint()
		end
	end)
	frame.nextBtn:SetPoint("RIGHT", frame.zoomBtn, "LEFT", -12, 0)
	frame.prevBtn = makeBtn("Previous", nil, function()
		if K.shots and #K.shots > 1 then
			K.index = ((K.index - 2) % #K.shots) + 1
			K.paint()
		end
	end)
	frame.prevBtn:SetPoint("RIGHT", frame.nextBtn, "LEFT", -12, 0)

	WC.MarkFocusable(frame)
	if UIPanelWindows then
		UIPanelWindows["WowCompanionShotView"] = { area = "center", pushable = 0, whileDead = 1, allowOtherPanels = 1 }
	end
	frame:SetScript("OnHide", function(self)
		drag = nil
		scroll:SetScript("OnUpdate", nil)
		WC.FrameHidden(self)
	end)
	K.frame = frame
	return frame
end

local function paint()
	local frame = K.frame
	local shots = K.shots
	if not (frame and shots and #shots > 0) then return end
	local idx = math.max(1, math.min(K.index or 1, #shots))
	K.index = idx
	local shot = shots[idx]
	local pw, ph = math.max(1, tonumber(shot.pw) or 1), math.max(1, tonumber(shot.ph) or 1)
	local px = WC.Style.Pixel(frame)
	local natW, natH = pw * px, ph * px

	local screenW = UIParent and UIParent:GetWidth() or 1280
	local screenH = UIParent and UIParent:GetHeight() or 800
	local maxViewW = math.max(320, math.floor(screenW * 0.92) - 2 * (RIM + PAD))
	local maxViewH = math.max(240, math.floor(screenH * 0.90) - RULE_FOOT - FOOT_TOP - 2 * PAD)
	local fitsNative = natW <= maxViewW and natH <= maxViewH
	local scale = 1
	if not fitsNative and not K.fullSize then
		scale = math.min(maxViewW / natW, maxViewH / natH)
	end
	local drawW = math.max(1, math.floor(natW * scale + 0.5))
	local drawH = math.max(1, math.floor(natH * scale + 0.5))
	local viewW = math.max(480, math.min(maxViewW, drawW))
	local viewH = math.max(220, math.min(maxViewH, drawH))
	local winW = viewW + 2 * (RIM + PAD)
	local winH = viewH + RULE_FOOT + FOOT_TOP + 2 * PAD
	frame:SetSize(winW, winH)
	frame:ClearAllPoints()
	frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)

	frame.img:SetTexture([[Interface\AddOns\WowCompanion_Agent\Shots\]] .. shot.name, "CLAMP", "CLAMP")
	frame.img:SetTexCoord(0, pw / pow2(pw), 0, ph / pow2(ph))
	frame.img:SetSize(drawW, drawH)
	frame.canvas:SetSize(math.max(viewW, drawW), math.max(viewH, drawH))
	frame.scroll:UpdateScrollChildRect()
	frame.scroll:SetHorizontalScroll(0)
	frame.scroll:SetVerticalScroll(0)

	local pct = math.floor(scale * 100 + 0.5)
	local parts = {}
	if #shots > 1 then parts[#parts + 1] = ("%d of %d"):format(idx, #shots) end
	parts[#parts + 1] = ("%dx%d"):format(pw, ph)
	parts[#parts + 1] = fitsNative and "100%" or (K.fullSize and "100% (pan)" or (pct .. "% (fit)"))
	frame.meta:SetText(table.concat(parts, "  -  "))
	local metaW = math.ceil(frame.meta:GetStringWidth())
	frame.title:SetWidth(math.max(80, winW - 2 * RIM - WC.Style.HEAD_PAD - CLOSE - CLOSE_PAD - metaW - 28))
	frame.title:SetText(niceCaption(shot))

	local multi = #shots > 1
	frame.prevBtn:SetShown(multi)
	frame.nextBtn:SetShown(multi)
	frame.zoomBtn:SetShown(not fitsNative)
	if not fitsNative then
		frame.zoomBtn:SetLabel(K.fullSize and "Fit Screen" or "1:1 Size", K.fullSize and "1:1 Size" or "Fit Screen")
	end
	-- Pack visible buttons neatly from right to left.
	local anchor = frame.closeBtn
	for _, b in ipairs({ frame.zoomBtn, frame.nextBtn, frame.prevBtn }) do
		if b:IsShown() then
			b:ClearAllPoints()
			b:SetPoint("RIGHT", anchor, "LEFT", -12, 0)
			anchor = b
		end
	end
end
K.paint = paint

local function showShots(shots, index)
	if WC.InCombat() then
		WC.Problem("Cannot open the image viewer in combat.")
		return false
	end
	if type(shots) ~= "table" or #shots == 0 then return false end
	local frame = buildViewer()
	if not frame then return false end
	K.shots = shots
	K.index = math.max(1, math.min(tonumber(index) or #shots, #shots))
	K.fullSize = false
	paint()
	WC.ShowPanel(frame)
	return true
end

function WowCompanion_ShowShot(name, pw, ph, caption)
	if type(name) ~= "string" or name == "" then return false end
	return showShots({ { name = name, pw = tonumber(pw) or 512, ph = tonumber(ph) or 512, caption = caption } }, 1)
end

WC.Module("ShotView"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat and K.frame and K.frame:IsShown() then WC.HidePanel(K.frame) end
end)

WC.ShotView = {
	Ready = function() return K.frame ~= nil end,
	Prepare = function()
		if not K.frame and not InCombatLockdown() then buildViewer() end
		return K.frame ~= nil
	end,
	Show = showShots,
	Close = function() if K.frame and K.frame:IsShown() then WC.HidePanel(K.frame) end end,
	Frame = function() return K.frame end,
}
