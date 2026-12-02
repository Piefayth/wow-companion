-- Conversation tabs, looks round 4 (docs/looks.md): each look of ConvLooks.lua
-- as the Companion window's real top at the window's own width, drawn with the
-- window's own parts: the main tabs as Window.lua draws them (Chat chosen),
-- the title band, the conversations' strip (L2 open, R1 under the mouse) and
-- the first lines of the chat well, cut off below; its letter and a line
-- under each. Two pages (ConvLooks' PAGES), beside the window on the
-- side with room, scaled to fit, never over it. The Settings page's
-- "Conversation tab looks" row shows page 1, then page 2, then hides it, out
-- of a fight. Removed with its row once the player picks.
local C = WC.ConvLooks
local OPEN, HOVER = "l2", "r1"
local DEPTH = 84 -- the chat well shown under the strip
local GAP, EDGE = 14, 18 -- between looks; the preview's margin
local SLICE = { "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
	"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }
local CHAT = {
	{ "you", "What did Linen Cloth go for on the last scan?" },
	{ "claude", "**Linen Cloth** sold at 12s a stack on the Alliance house and 9s on the Horde's; 40 stacks left between the last two scans." },
}
local previews = {} -- by the window's width: { frame, pages }
local shown -- the page in view

-- The window's own tabs as Window.lua draws them, in the window's units from
-- its top left: the idle plaques (under the window), the chosen tab's art
-- (over its rim), each name's centre, and the shoulder glyphs' anchors (L1's
-- right end, R1's left end)
local function mainTabs(n, chosen, L)
	local under, over, names = {}, {}, {}
	for i = 1, n do
		local x = L.TABS_X + (i - 1) * L.STEP
		if i == chosen then
			for _, c in ipairs(L.CHOSEN) do
				over[#over + 1] = { tex = c[1], x = x + c[2], y = -(L.RISE + 1), w = c[3], h = L.JOIN_H, layer = "BORDER", sub = 1 }
			end
			names[i] = { x + L.PLAQUE_W / 2, -(L.RISE - L.RIM) / 2 }
		else
			under[#under + 1] = { tex = L.TAB_ART:format("Idle"), x = x, y = -L.PLAQUE_UP, w = L.PLAQUE_W, h = L.PLAQUE_H,
				layer = "BACKGROUND", sub = 0 }
			names[i] = { x + L.PLAQUE_W / 2, -L.TAB_H / 2 }
		end
	end
	local inset = (L.PLAQUE_W - L.TAB_W) / 2
	return { under = under, over = over, names = names, keys = {
		{ L.TABS_X + inset - L.KEY_GAP, -L.TAB_H / 2 },
		{ L.TABS_X + (n - 1) * L.STEP + inset + L.TAB_W + L.KEY_GAP, -L.TAB_H / 2 } } }
end

-- one look as the window's top, its top y down parent's; returns its height
local function sample(parent, key, y, W, tabNames)
	local L = WC.Window.LAYOUT
	local look = C.LOOKS[key]
	local H, UP = look.height, L.PLAQUE_UP
	local s = CreateFrame("Frame", nil, parent)
	s:SetClipsChildren(true)
	s:SetSize(W, UP + L.WELL_TOP + H + DEPTH)
	s:SetPoint("TOPLEFT", EDGE, -y)
	-- the main tabs, their feet under the window's rim
	local tabs = CreateFrame("Frame", nil, s)
	tabs:SetAllPoints()
	-- the window, running on past the cut
	local win = CreateFrame("Frame", nil, s)
	win:SetPoint("TOPLEFT", 0, -UP)
	win:SetSize(W, L.WELL_TOP + H + DEPTH + 60)
	win:SetFrameLevel(tabs:GetFrameLevel() + 1)
	win.NineSlice = {}
	for _, name in ipairs(SLICE) do win.NineSlice[name] = win:CreateTexture(nil, "BORDER") end
	WC.Window.Dress(win, "Frame", L.RIM, L.TOP)
	local body = win:CreateTexture(nil, "BACKGROUND")
	WC.Style.Stone(body, "you", 0.72)
	body:SetPoint("TOPLEFT", L.RIM, -L.RIM)
	body:SetPoint("BOTTOMRIGHT", -L.RIM, L.RIM)
	local title = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetTextColor(unpack(L.TITLE))
	title:SetPoint("TOPLEFT", L.RIM + L.CLOSE_PAD + L.CLOSE, -L.RIM)
	title:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", -(L.RIM + L.CLOSE_PAD + L.CLOSE), -L.BAND)
	title:SetText("Companion")
	local close = win:CreateTexture(nil, "ARTWORK")
	close:SetTexture(L.CLOSE_ART)
	close:SetSize(L.CLOSE, L.CLOSE)
	close:SetPoint("TOPRIGHT", -(L.RIM + L.CLOSE_PAD), -(L.RIM + L.BAND - L.CLOSE) / 2)
	local t = mainTabs(#tabNames, 1, L)
	C.Paint(tabs, win, {}, t.under)
	-- the chosen tab over the window's rim, and the names
	local front = CreateFrame("Frame", nil, s)
	front:SetAllPoints()
	front:SetFrameLevel(win:GetFrameLevel() + 1)
	C.Paint(front, win, {}, t.over)
	for i, name in ipairs(tabNames) do
		local fs = front:CreateFontString(nil, "OVERLAY", i == 1 and "WowCompanionTabFontChosen" or "WowCompanionTabFont")
		fs:SetText(name)
		fs:SetPoint("CENTER", win, "TOPLEFT", t.names[i][1], -t.names[i][2])
	end
	WC.Window.KeyGlyph(tabs, "PADLSHOULDER"):SetPoint("RIGHT", win, "TOPLEFT", t.keys[1][1], -t.keys[1][2])
	WC.Window.KeyGlyph(tabs, "PADRSHOULDER"):SetPoint("LEFT", win, "TOPLEFT", t.keys[2][1], -t.keys[2][2])

	-- the strip and the chat well under it, as Window.lua places them
	local strip = CreateFrame("Frame", nil, win)
	strip:SetPoint("TOPLEFT", L.RIM + L.GAP, -L.WELL_TOP)
	strip:SetPoint("TOPRIGHT", -(L.RIM + L.GAP), -L.WELL_TOP)
	strip:SetHeight(H)
	local chat = WC.Window.Inset(win)
	chat:SetPoint("TOPLEFT", strip, "BOTTOMLEFT")
	chat:SetPoint("BOTTOMRIGHT", -(L.RIM + L.GAP), L.RIM + L.FOOT)
	local messages = WC.Transcript.newTranscript(win)
	local _, _, _, lip = WC.Window.ChatInsides(chat, messages)
	for _, line in ipairs(CHAT) do messages:Add(line[1], line[2], false, time() - 120) end
	local layer = CreateFrame("Frame", nil, strip)
	layer:SetAllPoints()
	layer:SetFrameLevel(strip:GetFrameLevel() + C.OVER)
	local words = CreateFrame("Frame", nil, layer)
	words:SetAllPoints()
	words:SetFrameLevel(layer:GetFrameLevel() + 2)
	local texts, widths = {}, {}
	for _, k in ipairs(WC.Conversations.list) do
		local name = words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		name:SetText(WC.Conversations.Label(k))
		local chord = words:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		chord:SetText(C.ChordText(k))
		texts[k] = { name, chord, words:CreateFontString(nil, "OVERLAY", "GameFontNormal") }
		widths[k] = name:GetStringWidth()
	end
	local Ws = W - 2 * (L.RIM + L.GAP)
	local lay = C.Lay(Ws, H, OPEN, HOVER, widths, key)
	C.Paint(layer, strip, {}, lay.pieces)
	lip:SetPoint("TOPLEFT", strip, "TOPLEFT", lay.lip[1], -lay.lip[2])
	for i, c in ipairs(lay.caps) do
		local g = WC.Window.KeyGlyph(words, i == 1 and "PADDLEFT" or "PADDRIGHT")
		g:SetPoint("CENTER", strip, "TOPLEFT", c[1] + c[3] / 2, -(c[2] + c[4] / 2))
	end
	for k, f in pairs(texts) do
		local r = lay.rows[k]
		r.anchor = strip
		C.Words(f[1], f[2], f[3], r, k == OPEN, k == HOVER)
	end

	-- its letter and line under it
	local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	label:SetJustifyH("LEFT")
	label:SetWidth(W)
	label:SetPoint("TOPLEFT", EDGE, -(y + s:GetHeight() + 4))
	label:SetTextColor(unpack(WC.Style.NAME))
	label:SetText(("|cffeed9ad%s|r   %s"):format(key, look.desc))
	return s:GetHeight() + 4 + label:GetStringHeight()
end

local function build(W, window)
	local f = CreateFrame("Frame", nil, UIParent)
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
	local tabNames = {}
	for i, tab in ipairs(window.Tabs or {}) do tabNames[i] = tab:GetText() end
	local pages, tallest = {}, 0
	for n, keys in ipairs(C.PAGES) do
		local page = CreateFrame("Frame", nil, f)
		page:SetAllPoints()
		local title = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		title:SetPoint("TOPLEFT", EDGE, -EDGE)
		title:SetText(("Conversation tabs, round 4, page %d of %d: L2 open, R1 under the mouse"):format(n, #C.PAGES))
		-- the main tabs stand PLAQUE_UP over each look's window
		local y = EDGE + 24
		for _, key in ipairs(keys) do y = y + sample(page, key, y, W, tabNames) + GAP end
		tallest = math.max(tallest, y - GAP + EDGE)
		page:Hide()
		pages[n] = page
	end
	f:SetSize(EDGE + W + EDGE, tallest)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:Hide()
	window:HookScript("OnHide", function()
		f:Hide()
		shown = nil
	end)
	return { frame = f, pages = pages }
end

-- beside the window on the side with more room, never over it: at the window's
-- scale when it fits there, else as large as fits (the window filled the right
-- and the screen's clamp pushed the preview over it, 2026-12-02)
local function place(preview, window)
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
end

-- page 1, page 2, then hidden
local function step()
	if InCombatLockdown() then return end
	local window = WC.Companion.built()
	if not window then return end
	local W = math.floor(window:GetWidth() + 0.5)
	previews[W] = previews[W] or build(W, window)
	local p = previews[W]
	for _, other in pairs(previews) do
		if other ~= p then other.frame:Hide() end
	end
	shown = p.frame:IsShown() and shown and shown + 1 or 1
	if shown > #p.pages then
		shown = nil
		p.frame:Hide()
	else
		for n, page in ipairs(p.pages) do page:SetShown(n == shown) end
		place(p.frame, window)
		p.frame:Show()
	end
	WC.SettingsPage.Refresh()
end

WC.SettingsPage.Add({ kind = "button", section = "Companion window", order = 20, label = "Conversation tab looks",
	button = function() return not shown and "Show" or shown < #C.PAGES and "Page " .. (shown + 1) or "Hide" end,
	text = "Each look drawn for the conversations' tabs as this window's top, beside it, to pick one: two pages, this button turns them.",
	onClick = step })
