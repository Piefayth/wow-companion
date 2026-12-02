-- Conversation tabs, looks round 1 (docs/looks.md): every look of ConvLooks.lua
-- side by side, beside the Companion window at its scale, each on a piece of
-- the window's own stone over the top of a chat well, with the real
-- conversations: L2 open, R1 under the mouse, the rest resting. Opened from
-- the Settings page's "Conversation tab looks" row, out of a fight. Removed
-- with its row once the player picks.
local C = WC.ConvLooks
local W, H = 534, C.HEIGHT -- the medium window's strip
local LABEL_W, ABOVE, BELOW, GAP, EDGE = 92, 7, 18, 10, 18
local OPEN, HOVER = "l2", "r1"
local preview

local function sample(parent, look, y)
	local s = CreateFrame("Frame", nil, parent)
	s:SetSize(W, ABOVE + H + BELOW)
	s:SetPoint("TOPLEFT", EDGE + LABEL_W, -y)
	local body = s:CreateTexture(nil, "BACKGROUND", nil, -2)
	WC.Style.Stone(body, "you", 0.72)
	body:SetAllPoints()
	-- the top of a chat well under the strip, as in the window
	local well = CreateFrame("Frame", nil, s, "InsetFrameTemplate")
	WC.Window.Dress(well, "Inset", 4, 4)
	well:SetPoint("TOPLEFT", 0, -(ABOVE + H))
	well:SetPoint("BOTTOMRIGHT", 0, -4)
	local floor = well:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(floor, "you")
	floor:SetPoint("TOPLEFT", WC.Style.FLOOR, -WC.Style.FLOOR)
	floor:SetPoint("BOTTOMRIGHT", -WC.Style.FLOOR, WC.Style.FLOOR)
	local strip = CreateFrame("Frame", nil, s)
	strip:SetPoint("TOPLEFT", 0, -ABOVE)
	strip:SetSize(W, H)
	strip:SetFrameLevel(well:GetFrameLevel() + 1)
	local lay = C.Lay(W, H, OPEN, HOVER, look)
	C.Paint(strip, strip, {}, lay.pieces)
	for i, c in ipairs(lay.caps) do
		local g = strip:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		g:SetText(WowCompanion_Glyph(i == 1 and "PADDLEFT" or "PADDRIGHT"))
		g:SetPoint("CENTER", strip, "TOPLEFT", c[1] + c[3] / 2, -(c[2] + c[4] / 2))
	end
	local words = CreateFrame("Frame", nil, strip)
	words:SetAllPoints()
	words:SetFrameLevel(strip:GetFrameLevel() + 2)
	for _, key in ipairs(WC.Conversations.list) do
		local r = lay.rows[key]
		r.anchor = strip
		local name = words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		name:SetText(WC.Conversations.Label(key))
		local chord = words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		chord:SetText(C.ChordText(key))
		local state = words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		C.Words(name, chord, state, r, key == OPEN, key == HOVER)
	end
	local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	label:SetTextColor(unpack(WC.Style.HEAD))
	label:SetJustifyH("LEFT")
	label:SetPoint("LEFT", parent, "TOPLEFT", EDGE, -(y + ABOVE + H / 2))
	label:SetText((look == "Now" and "" or look .. "  ") .. C.NAMES[look])
end

local function build()
	local f = CreateFrame("Frame", "WowCompanionConvTrial", UIParent)
	WC.Style.Dialog(f)
	-- a solid base under the stone: nothing behind the preview shows through it
	local base = f:CreateTexture(nil, "BACKGROUND", nil, -4)
	base:SetColorTexture(0.05, 0.04, 0.03, 0.97)
	base:SetPoint("TOPLEFT", 8, -8)
	base:SetPoint("BOTTOMRIGHT", -8, 8)
	local bg = f:CreateTexture(nil, "BACKGROUND", nil, -3)
	WC.Style.Stone(bg, "you", 0.5)
	bg:SetPoint("TOPLEFT", 8, -8)
	bg:SetPoint("BOTTOMRIGHT", -8, 8)
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", EDGE, -EDGE)
	title:SetText("Conversation tabs: L2 open, R1 under the mouse")
	local y = EDGE + 24
	for _, look in ipairs(C.ORDER) do
		sample(f, look, y)
		y = y + ABOVE + H + BELOW + GAP
	end
	f:SetSize(EDGE + LABEL_W + W + EDGE, y - GAP + EDGE)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:Hide()
	return f
end

local function toggle()
	if InCombatLockdown() then return end
	local window = WC.Companion.built()
	if not window then return end
	preview = preview or build()
	if preview:IsShown() then
		preview:Hide()
	else
		-- beside the window on the side with more room, never over it: at the window's
		-- scale when it fits there, else as large as fits (the window filled the right
		-- and the screen's clamp pushed the preview over it, 2026-12-02)
		local k = window:GetEffectiveScale() / UIParent:GetEffectiveScale()
		local left = window:GetLeft() * k
		local right = UIParent:GetWidth() - window:GetRight() * k
		local room = math.max(left, right) - 16
		local fit = math.min(k, room / preview:GetWidth(), (UIParent:GetHeight() - 16) / preview:GetHeight())
		preview:SetScale(math.max(0.3, fit))
		preview:ClearAllPoints()
		if right >= left then
			preview:SetPoint("TOPLEFT", UIParent, "TOPLEFT", (window:GetRight() * k + 8) / preview:GetScale(), -8 / preview:GetScale())
		else
			preview:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", (left - 8) / preview:GetScale(), -8 / preview:GetScale())
		end
		preview:Show()
		if not preview.follows then
			preview.follows = true
			window:HookScript("OnHide", function() preview:Hide() end)
		end
	end
	WC.SettingsPage.Refresh()
end

WC.SettingsPage.Add({ kind = "button", section = "Companion window", order = 20, label = "Conversation tab looks",
	button = function() return preview and preview:IsShown() and "Hide" or "Show" end,
	text = "Every look drawn for the conversations' tabs, side by side beside this window, to pick one.",
	onClick = toggle })
