-- A trial (2026-11-28): six looks for the bags' item menu side by side, at true size,
-- from Blizzard's art (the bags' own dialog border). WCMenuLooks(true) shows, (false) hides.
-- Removed once the player picks.
local M = WC.Module('MenuLooks')

local ROW_H = 22
local ENTRIES = { "Bind to action bar", "Split stack", "Lock", "Destroy" }
local CHOSEN = 2
local ITEM = 6948 -- the Hearthstone, as the sample item

local function dialog(f, edge)
	f:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		edgeSize = edge, insets = { left = edge / 3, right = edge / 3, top = edge / 3, bottom = edge / 3 },
	})
end
local function tooltip(f)
	f:SetBackdrop({
		bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 },
	})
	f:SetBackdropColor(0.06, 0.06, 0.1, 0.95)
	f:SetBackdropBorderColor(0.75, 0.62, 0.36)
end

local function header(f, y, icon)
	local name, _, quality, _, _, _, _, _, _, tex = C_Item.GetItemInfo(ITEM)
	name = name or "Hearthstone"
	local c = ITEM_QUALITY_COLORS[quality or 1]
	local x = 16
	if icon then
		local t = f:CreateTexture(nil, "ARTWORK")
		t:SetSize(24, 24)
		t:SetPoint("TOPLEFT", x, y)
		t:SetTexture(tex or C_Item.GetItemIconByID(ITEM))
		x = x + 30
	end
	local s = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	s:SetPoint("LEFT", f, "TOPLEFT", x, y - 12)
	s:SetText(name)
	if c then s:SetTextColor(c.r, c.g, c.b) end
	return y - 30
end
local function divider(f, y)
	local d = f:CreateTexture(nil, "ARTWORK")
	d:SetTexture("Interface\\Common\\UI-TooltipDivider-Transparent")
	d:SetHeight(8)
	d:SetPoint("TOPLEFT", 10, y)
	d:SetPoint("TOPRIGHT", -10, y)
	return y - 8
end
local function legend(f, y)
	local x = 16
	for _, p in ipairs({ { "PAD1", "Choose" }, { "PAD2", "Back" } }) do
		local pr = CreateFrame("Frame", nil, f, "InputPromptOneIconWithTextTemplate")
		pr:SetPromptInputIconKey(1, p[1])
		pr:SetPromptText(p[2])
		pr:RefreshInputPromptSize()
		pr:SetHeight(22)
		pr:SetPoint("TOPLEFT", x, y)
		x = x + 82
	end
	return y - 26
end

-- hl: how the chosen row is lit; opts: icons, glyph, red, split (Destroy apart)
local ICONS = {
	"Interface\\Icons\\INV_Misc_Gear_01", "Interface\\Icons\\INV_Misc_Bag_10",
	"Interface\\Icons\\INV_Misc_Key_03", "Interface\\Icons\\Spell_Fire_Fire",
}
local function rows(f, y, hl, o)
	for i, words in ipairs(ENTRIES) do
		if o.split and i == #ENTRIES then y = divider(f, y - 2) end
		local r = CreateFrame("Frame", nil, f)
		r:SetHeight(ROW_H)
		r:SetPoint("TOPLEFT", 12, y)
		r:SetPoint("RIGHT", -12, 0)
		if i == CHOSEN then hl(r) end
		local x = 6
		if o.icons then
			local t = r:CreateTexture(nil, "ARTWORK")
			t:SetSize(16, 16)
			t:SetPoint("LEFT", x, 0)
			t:SetTexture(ICONS[i])
			x = x + 22
		end
		local s = r:CreateFontString(nil, "OVERLAY", i == CHOSEN and "GameFontHighlight" or "GameFontNormal")
		s:SetPoint("LEFT", x, 0)
		s:SetText(words)
		if o.white then s:SetFontObject("GameFontHighlight") end
		if o.red and words == "Destroy" then s:SetTextColor(1, 0.25, 0.2) end
		if o.glyph and i == CHOSEN then
			local g = CreateFrame("Frame", nil, r, "InputPromptOneIconWithTextTemplate")
			g:SetPromptInputIconKey(1, "PAD1")
			g:SetPromptText("")
			g:RefreshInputPromptSize()
			g:SetHeight(ROW_H)
			g:SetPoint("RIGHT", -2, 0)
		end
		y = y - ROW_H
	end
	return y
end

local function quest(r)
	local t = r:CreateTexture(nil, "BACKGROUND")
	t:SetAllPoints()
	t:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
	t:SetBlendMode("ADD")
end
local function goldline(r)
	local m = r:CreateTexture(nil, "BACKGROUND")
	m:SetAtlas("charactercreate-customize-dropdown-linemouseover-middle")
	local a = r:CreateTexture(nil, "BACKGROUND")
	a:SetAtlas("charactercreate-customize-dropdown-linemouseover-side")
	local b = r:CreateTexture(nil, "BACKGROUND")
	b:SetAtlas("charactercreate-customize-dropdown-linemouseover-side")
	b:SetTexCoord(1, 0, 0, 1)
	a:SetPoint("TOPLEFT") a:SetPoint("BOTTOMLEFT") a:SetWidth(24)
	b:SetPoint("TOPRIGHT") b:SetPoint("BOTTOMRIGHT") b:SetWidth(24)
	m:SetPoint("TOPLEFT", a, "TOPRIGHT") m:SetPoint("BOTTOMRIGHT", b, "BOTTOMLEFT")
	for _, t in ipairs({ m, a, b }) do t:SetBlendMode("ADD") t:SetVertexColor(1, 0.75, 0.3) t:SetAlpha(0.35) end
end
local function dropdown(r)
	local t = r:CreateTexture(nil, "BACKGROUND")
	t:SetAtlas("common-dropdown-customize-mouseover")
	t:SetPoint("TOPLEFT", -4, 2)
	t:SetPoint("BOTTOMRIGHT", 4, -2)
	t:SetBlendMode("ADD")
	t:SetVertexColor(1, 0.75, 0.3) t:SetAlpha(0.35)
end
local function check(r)
	local t = r:CreateTexture(nil, "BACKGROUND")
	t:SetAllPoints()
	t:SetTexture("Interface\\Buttons\\UI-Listbox-Highlight2")
	t:SetBlendMode("ADD")
	t:SetVertexColor(1, 0.82, 0.3, 0.6)
end

local LOOKS = {
	{ "1  Now", function(f)
		local bg = f:CreateTexture(nil, "BACKGROUND")
		bg:SetAtlas("common-dropdown-bg")
		bg:SetPoint("TOPLEFT", -10, 3) bg:SetPoint("BOTTOMRIGHT", 10, -3)
		bg:SetAlpha(0.925)
		return rows(f, -10, quest, { white = true }) - 10
	end },
	{ "2  Bags' border", function(f)
		dialog(f, 24)
		local y = divider(f, header(f, -12, true))
		return rows(f, y, quest, {}) - 12
	end },
	{ "3  Tooltip", function(f)
		tooltip(f)
		local y = divider(f, header(f, -8, false))
		return rows(f, y, goldline, { red = true }) - 8
	end },
	{ "4  Border, legend", function(f)
		dialog(f, 24)
		local y = divider(f, header(f, -12, true))
		y = divider(f, rows(f, y, quest, { glyph = true }) - 2)
		return legend(f, y) - 10
	end },
	{ "5  Destroy apart", function(f)
		dialog(f, 24)
		local y = divider(f, header(f, -12, true))
		return rows(f, y, dropdown, { red = true, split = true }) - 12
	end },
	{ "6  Icons", function(f)
		tooltip(f)
		local y = divider(f, header(f, -8, true))
		return rows(f, y, check, { icons = true, red = true, split = true }) - 8
	end },
}

local board
-- two rows of three, right of the Companion window
local function build()
	if WCMenuLooksBoard then WCMenuLooksBoard:Hide() end
	board = CreateFrame("Frame", "WCMenuLooksBoard", UIParent)
	board:SetFrameStrata("TOOLTIP")
	board:SetSize(1, 1)
	board:SetPoint("TOPLEFT", UIParent:GetWidth() * 0.555, -UIParent:GetHeight() * 0.2)
	local W, GAP, ROW = 200, 16, 230
	for i, look in ipairs(LOOKS) do
		local f = CreateFrame("Frame", nil, board, "BackdropTemplate")
		f:SetWidth(W)
		f:SetPoint("TOPLEFT", ((i - 1) % 3) * (W + GAP), -math.floor((i - 1) / 3) * ROW - 30)
		f:SetHeight(-look[2](f))
		local t = board:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
		t:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 4, 8)
		t:SetText(look[1])
	end
	board:Hide()
end

function WCMenuLooks(on)
	if not board then build() end
	board:SetShown(on ~= false)
end

function M:Enable() end
function M:Disable() if board then board:Hide() end end
