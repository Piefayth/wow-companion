-- WowCompanion_Window: the neutral Companion window shell and its dynamic tab strip.
-- Addons register tabs with WC.Window.AddTab(name, fill, opts); Settings is always last,
-- showing Core's SettingsPage with neutral Status facts. One shape for every tab: the header
-- in the slate band the chosen tab joins (each page's header in p.host.head), the page's room
-- under it, and under the room the foot with the shared controller legend (WindowKeys.lua).

-- The window and its registered tabs survive dev-load.
local K = WC.Kept("Window")
K.added = K.added or {} -- { name, fill, opts } from other addons until the window is built

WC.Window = WC.Window or {}

-- Tabs on the top edge, slate plaques rising from under the window's top rim
-- (plain WC.ChildFrame buttons registered in frame.Tabs + PanelTemplates_SetNumTabs).
-- L1 and R1 change them (WindowKeys.lua). Settings is always last; addons add their tabs
-- via WC.Window.AddTab(name, fill, opts), where opts may specify:
--   first = true         insert as tab 1 (Chat)
--   combat = true        tab stays available in combat
--   isChat = true        marks the tab that owns combat panel/conversation attributes
--   footHeight(mouse)    returns custom foot height (defaults to mouse and MOUSE_FOOT or FOOT)
--   onLayout(frame, pub, active)  called from WC.Window.LayoutRoom
--   onTabMouseDown(tab, button), onTabClick(tab)
-- Adding a name again (dev-load) replaces that tab's page and hides the old one.
function WC.Window.AddTab(name, fill, opts)
	if K.addTab then return K.addTab(name, fill, opts) end
	for _, t in ipairs(K.added) do
		if t.name == name then t.fill, t.opts = fill, opts return end
	end
	K.added[#K.added + 1] = { name = name, fill = fill, opts = opts }
end

-- Neutral Status facts in Settings (order 1000+): other addons (e.g. WowCompanion_Agent)
-- add their own Status facts with interleaved order numbers. Added once a session.
if not K.facts then
	K.facts = true
	local S = WC.Style
	local function fact(order, label, text, value, key)
		WC.SettingsPage.Add({ kind = "fact", section = "Status", order = order, key = key, label = label, text = text, value = value })
	end
	fact(1003, "Map pins", "The pins on the map and minimap (WoW Companion: Pins).", function()
		local pins = WCPins and #WCPins.List() or 0
		return pins == 0 and S.GREY .. "none|r" or tostring(pins)
	end)
	local function wheels()
		local list = {}
		if WCWheel then
			WCWheel.Each(function(key, wheel)
				list[#list + 1] = (wheel.label or key) .. " " .. S.GREY .. "(" .. #(wheel.slots or {}) .. ")|r"
			end)
		end
		table.sort(list)
		return #list > 0 and table.concat(list, ", ") or S.GREY .. "none|r"
	end
	fact(1004, "Wheels", function() return "The wheels (Simple Controller: Wheels), each with its slices: " .. wheels() end, wheels)
	local function links()
		local list = {}
		for _, p in ipairs(WC.ProviderProblems and WC.ProviderProblems() or {}) do
			list[#list + 1] = ("%s/%s: %s"):format(p.cap, p.provider, p.why)
		end
		return #list == 0 and S.GOOD .. "all working|r" or S.BAD .. table.concat(list, "; ") .. "|r"
	end
	fact(1007, "Addon links", function() return "Other addons ours read (prices, the arrow, pins): " .. links() end, links)
	fact(1009, "Combat", "In a fight, changes wait until it ends.", function()
		return InCombatLockdown() and S.BAD .. "yes|r " .. S.GREY .. "(changes wait until it ends)|r" or "no"
	end)
	-- under it a row a problem, newest first, each made as the list grows (it never
	-- shrinks: WC.Problem keeps the newest 30), out of a fight: a row is made with a parent
	local made = 0
	local function problemRows()
		while made < #WC.Problems() and not InCombatLockdown() do
			made = made + 1
			local i = made
			local function at() local p = WC.Problems()[i] return p and date("%H:%M", p.at) or "" end
			local function said() local p = WC.Problems()[i] return p and S.BAD .. p.text .. "|r" or "" end
			fact(1010 + i, at, said, said, "problem_" .. i)
		end
	end
	fact(1010, "Problems", "The problems said in chat (each once), newest first, kept through reloads; each is a row below.", function()
		problemRows()
		local n = #WC.Problems()
		return n == 0 and S.GOOD .. "none|r" or tostring(n)
	end)
end

-- The window's layout, every margin decided here (the art carries none), one shape for every tab:
-- the rim stands on the frame's own bounds; inside its top the slate band the chosen tab joins
-- holds the page's header (WC.Style.HEAD_H tall; the close button at its right end) over its gold
-- rule. The foot is the band turned over: the same gold rule over the band's slate, which holds
-- the legend (WindowKeys.lua; in mouse mode tabs without a custom foot shrink to MOUSE_FOOT).
-- Between the two rules sits the page's room, from rim to rim, each rule casting the same shadow.
-- tools/art/make_frame_art.py draws the window at these numbers to check them.
local LEVEL = 20 -- the window's own frame level in its strata (over Blizzard's timer bars)
local RIM = 6 -- the rim's width
local BAND = 34 -- the band's foot, where the art's rule begins (28 inside the rim)
local RULE_FOOT, FOOT = 37, 32
local RULE_H, MOUSE_FOOT = RULE_FOOT - BAND, 7
local FOOT_TOP = RIM + FOOT + RULE_H

function WC.Window.LayoutRoom(frame, publication)
	WC.WindowKeys.RefreshPage(frame)
	local tab = frame.currentTab or 1
	local activePage = frame.pages and frame.pages[tab]
	for i, opts in pairs(frame.tabOpts or {}) do
		if opts.onLayout then
			opts.onLayout(frame, publication, frame.pages and frame.pages[i] == activePage)
		end
	end
end

-- The tabs (tools/art/make_tab_art.py), each on a plaque drawn PLAQUE_W wide and
-- stretched to its tab's width and TAB_GAP, its top PLAQUE_UP above the window's
-- top; the tab itself spans it but TAB_GAP / 2 at each side. An idle tab is a plaque behind the rim,
-- its head IDLE_HEAD down the piece, its foot under the rim. The chosen tab is the rim itself
-- rising RISE over the window's top round the header band. FocusArt.lua is drawn for these numbers.
local TAB_ART = [[Interface\AddOns\WowCompanion_Window\Art\Tab-%s-7]]
local PLAQUE_W, PLAQUE_H, PLAQUE_UP = 80, 34, 30
local IDLE_HEAD = 7
local RISE, JOIN_SIDE, JOIN_INNER = 26, 8, 12.5
local JOIN_H = RISE + 1 + RULE_FOOT
local CHOSEN = {}
for _, part in ipairs({ "Left", "Run", "Right" }) do CHOSEN[#CHOSEN + 1] = TAB_ART:format("Chosen-" .. part) end
local TABS_X = 32
local TAB_GAP, TAB_PAD, TAB_MAX = 3, 8, 140
local TAB_H = PLAQUE_UP - IDLE_HEAD
local function tabLay(windowW, textWs, p)
	p = (p and p > 0) and p or 1
	local function snap(v) return math.floor(v / p + 0.5) * p end
	local n = math.max(1, #textWs)
	local gap = math.max(p, snap(TAB_GAP))
	local half = snap(gap / 2)
	local w = math.max(p, math.min(snap(TAB_MAX), math.floor((windowW - 2 * TABS_X - (n - 1) * gap) / n / p) * p))
	local plaque = w + gap
	local side, edge = snap(3 - JOIN_SIDE), snap(JOIN_SIDE + JOIN_INNER)
	local total = snap(plaque - 6 + 2 * JOIN_SIDE)
	local out = { x = snap(TABS_X) + half, gap = gap, half = half, plaque = plaque,
		joins = { { side, edge }, { side + edge, total - 2 * edge }, { side + total - edge, edge } }, tabs = {} }
	for i, tw in ipairs(textWs) do
		local room = w - 2 * TAB_PAD
		out.tabs[i] = { w = w, scale = (tw <= room or tw <= 0) and 1 or room / tw }
	end
	return out
end
-- one physical pixel in f's units
local function pixel(f)
	local scale = f and f:GetEffectiveScale()
	local factor = PixelUtil and PixelUtil.GetPixelToUIUnitFactor and PixelUtil.GetPixelToUIUnitFactor() or 1
	return (scale and scale > 0) and factor / scale or 1
end
local KEY_GAP = 3 -- L1's and R1's glyphs, outside the end tabs
-- the names: washed bronze, brighter under the cursor, lit when chosen
local NAME, NAME_HL, NAME_LIT = WC.Style.NAME, WC.Style.NAME_HL, WC.Style.NAME_LIT
local function nameFont(name, colour)
	local f = _G[name] or CreateFont(name)
	f:CopyFontObject(_G[WC.Style.FONT.row])
	f:SetTextColor(unpack(colour))
	return f
end
local TAB_FONT = nameFont("WowCompanionTabFont", NAME)
local TAB_FONT_HL = nameFont("WowCompanionTabFontHighlight", NAME_HL)
local TAB_FONT_LIT = nameFont("WowCompanionTabFontChosen", NAME_LIT)
local CLOSE, CLOSE_PAD = 14, 3 -- the close button, inside the band, CLOSE_PAD from the rim

-- Our own frame art (tools/art/make_frame_art.py) on the window's NineSlice pieces, on its bounds:
-- every piece RIM wide, the top corners and edge RULE_FOOT tall (the band and its rule), so a
-- corner and the edge beside it share their pixels on screen.
local ART = [[Interface\AddOns\WowCompanion_Window\Art\%s-%s-26]]
local function dress(owner)
	local slice = owner.NineSlice
	if not slice then return end
	local p = {}
	for _, name in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
		"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do
		local t = slice[name]
		if not t then return end
		t:SetTexture(ART:format("Frame", name))
		t:SetTexCoord(0, 1, 0, 1)
		t:SetHorizTile(false)
		t:SetVertTile(false)
		t:ClearAllPoints()
		p[name] = t
	end
	p.TopLeftCorner:SetPoint("TOPLEFT", owner)
	p.TopRightCorner:SetPoint("TOPRIGHT", owner)
	p.BottomLeftCorner:SetPoint("BOTTOMLEFT", owner)
	p.BottomRightCorner:SetPoint("BOTTOMRIGHT", owner)
	p.TopLeftCorner:SetSize(RIM, RULE_FOOT)
	p.TopRightCorner:SetSize(RIM, RULE_FOOT)
	p.BottomLeftCorner:SetSize(RIM, RIM)
	p.BottomRightCorner:SetSize(RIM, RIM)
	p.TopEdge:SetPoint("TOPLEFT", p.TopLeftCorner, "TOPRIGHT")
	p.TopEdge:SetPoint("BOTTOMRIGHT", p.TopRightCorner, "BOTTOMLEFT")
	p.BottomEdge:SetPoint("TOPLEFT", p.BottomLeftCorner, "TOPRIGHT")
	p.BottomEdge:SetPoint("BOTTOMRIGHT", p.BottomRightCorner, "BOTTOMLEFT")
	p.LeftEdge:SetPoint("TOPLEFT", p.TopLeftCorner, "BOTTOMLEFT")
	p.LeftEdge:SetPoint("BOTTOMRIGHT", p.BottomLeftCorner, "TOPRIGHT")
	p.RightEdge:SetPoint("TOPLEFT", p.TopRightCorner, "BOTTOMLEFT")
	p.RightEdge:SetPoint("BOTTOMRIGHT", p.BottomRightCorner, "TOPRIGHT")
end

local function buildTabs(frame)
	local pages, tabOpts = {}, {}
	frame.tabOpts = tabOpts
	-- the header band: the slate band inside the rim's top, from the rim to the close button
	local band = CreateFrame("Frame", nil, frame)
	frame.headerBand = band
	band:SetPoint("TOPLEFT", RIM, -RIM)
	band:SetPoint("TOPRIGHT", -(RIM + 2 * CLOSE_PAD + CLOSE), -RIM)
	band:SetHeight(WC.Style.HEAD_H)
	-- the band's art is the border's (the NineSlice, a level over the window): the header's words
	-- stand a level over that, or the slate covers them
	local over = (frame.NineSlice or frame):GetFrameLevel() + 1
	band:SetFrameLevel(over)
	local stopOwner
	local cursorAnchor = frame.cursorAnchor
	local function placeAnchor(x, to)
		if not cursorAnchor then return end
		cursorAnchor:ClearAllPoints()
		if to then
			cursorAnchor:SetPoint("LEFT", to, "LEFT", x or 0, 0)
		else
			cursorAnchor:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT")
		end
	end
	local function page()
		local p = WC.ChildFrame("Frame", frame, true)
		p:Hide()
		WC.MarkIgnored(p)
		p.host = {
			head = WC.ChildFrame("Frame", p, true),
			stop = frame.windowStop,
			setAnchor = function(x, to)
				stopOwner = p
				placeAnchor(x, to)
			end,
			clearAnchor = function()
				if stopOwner == p then
					stopOwner = nil
					placeAnchor(0, nil)
				end
			end,
		}
		WC.MarkIgnored(p.host.head)
		p.host.head:SetAllPoints(band)
		p.host.head:SetFrameLevel(over)
		return p
	end

	-- The foot: the header band turned over, its gold rule over the band's slate, under every frame
	-- in it (the legend's too).
	local function bandArt(v0, v1)
		local t = frame:CreateTexture(nil, "BORDER")
		t:SetTexture(ART:format("Frame", "TopEdge"))
		t:SetTexCoord(0.25, 0.75, v0 / RULE_FOOT, v1 / RULE_FOOT)
		return t
	end
	local foot = bandArt(14, 26)
	foot:SetPoint("BOTTOMLEFT", RIM, RIM)
	foot:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	foot:SetHeight(FOOT)
	local footRule = bandArt(BAND, RULE_FOOT)
	footRule:SetPoint("BOTTOMLEFT", foot, "TOPLEFT")
	footRule:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
	footRule:SetHeight(RULE_H)
	frame.footRule = footRule

	-- The page's room: from the header's rule to the foot's, border to border. Every tab's page
	-- lives here (never clipped: SetClipsChildren here hid pages, docs/game-code-rules.md).
	local room = CreateFrame("Frame", nil, frame)
	room:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	room:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	frame.room = room
	local function place(p)
		p:SetParent(room)
		p.host.head:SetFrameLevel(over)
		p:ClearAllPoints()
		p:SetAllPoints()
	end

	-- Settings page (always last tab).
	local settingsPage = page()
	pages[1] = settingsPage
	tabOpts[1] = {}
	place(settingsPage)
	local settingsHead = settingsPage.host.head
	local settingsTitle = WC.Style.Font(settingsHead, WC.Style.FONT.title)
	settingsTitle:SetWordWrap(false)
	local settingsState = WC.Style.Font(settingsHead, WC.Style.FONT.row)
	settingsState:SetJustifyH("RIGHT")
	settingsState:SetWordWrap(false)
	settingsState:SetPoint("RIGHT", settingsHead, "RIGHT", -WC.Style.HEAD_END, WC.Style.HeadLine(WC.Style.SIZE.row))
	local settingsInd
	local function laySettingsHead()
		local indRoom = settingsInd and settingsInd:Draw() or 0
		local startX = WC.Style.HEAD_PAD + indRoom
		settingsTitle:ClearAllPoints()
		settingsTitle:SetPoint("LEFT", settingsHead, "LEFT", startX, WC.Style.HeadLine())
		local stateW = settingsState:GetStringWidth()
		local taken = stateW + (stateW > 0 and 12 or 0)
		local w = settingsHead:GetWidth() or 0
		if w > 0 then
			settingsTitle:SetWidth(math.max(20, w - startX - WC.Style.HEAD_END - taken))
		end
	end
	settingsInd = WC.Style.HeadIndicators(settingsHead, laySettingsHead)
	settingsPage.headIndicators, settingsPage.headTitle, settingsPage.headState = settingsInd, settingsTitle, settingsState
	WC.Module("SettingsHead"):On("SETTINGS_WHERE", function(section)
		settingsTitle:SetText(section or "Settings")
		laySettingsHead()
	end)
	settingsHead:HookScript("OnSizeChanged", laySettingsHead)
	settingsHead:HookScript("OnShow", laySettingsHead)
	local stateSince = 1
	settingsHead:SetScript("OnUpdate", function(_, dt)
		stateSince = stateSince + dt
		if stateSince < 1 then return end
		stateSince = 0
		local text = WC.WindowStore.SettingsStatus() or ""
		if settingsState:GetText() ~= text then
			settingsState:SetText(text)
			laySettingsHead()
		end
	end)
	laySettingsHead()

	settingsPage:SetScript("OnShow", function(self) WC.SettingsPage.ShowIn(self, self.host) end)
	settingsPage:SetScript("OnHide", function(self)
		if not self:IsShown() then
			WC.SettingsPage.PadBlur()
			self.host.clearAnchor()
		end
	end)
	settingsPage.pad = {
		isSettings = true,
		first = function() return frame.windowStop end,
		move = function(dx, dy) WC.SettingsPage.PadMove(dx, dy, settingsPage.host) end,
		crossDown = function() return WC.SettingsPage.PadCrossDown() end,
		prompts = function() return WC.SettingsPage.PadPrompts() end,
	}
	WC.SettingsPage.Add({ kind = "dropdown", section = "Companion window", order = 10, label = "Window size",
		text = "The size the Companion window opens at. Its corner grip changes it just for now.",
		options = function() return frame.SIZE_NAMES or { "Small", "Medium", "Large" } end,
		get = function() return (frame.SIZE_NAMES or {})[WC.WindowStore.Get("windowSize") or 2] end,
		set = function(name)
			for i, n in ipairs(frame.SIZE_NAMES or {}) do
				if n == name and frame.SetDefaultSize then frame.SetDefaultSize(i) end
			end
		end })
	WC.SettingsPage.Add({ kind = "slider", section = "Companion window", order = 15, label = "Window scale",
		text = "The Companion window and everything in it, apart from the rest of the interface.",
		min = 80, max = 200, steps = 12,
		get = function() return math.floor((WC.WindowStore.Get("windowScale") or 1) * 100 + 0.5) end,
		set = function(value) frame.SetWindowScale(math.floor(value + 0.5) / 100) end,
		format = function(value) return ("%d%%"):format(math.floor(value + 0.5)) end })

	function frame.placeRoom(publication)
		local mouse = WC.Mouse()
		local opts = tabOpts[frame.currentTab or 1]
		local footH = opts and opts.footHeight and opts.footHeight(mouse) or (mouse and MOUSE_FOOT or FOOT)
		foot:SetHeight(footH)
		WC.Window.LayoutRoom(frame, publication)
	end

	-- Each rule's shadow into the room: over the content, under the pages' vines (WC.Style.OVER_SHADE).
	local SHADE, SHADE_A = 12, 0.7
	local shadows = CreateFrame("Frame", nil, frame)
	shadows:SetAllPoints()
	shadows:SetFrameLevel(room:GetFrameLevel() + 20)
	local underHead = shadows:CreateTexture(nil, "OVERLAY")
	underHead:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	underHead:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	underHead:SetPoint("TOPRIGHT", -RIM, -RULE_FOOT)
	local overFoot = shadows:CreateTexture(nil, "OVERLAY")
	overFoot:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	overFoot:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
	overFoot:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	for _, t in ipairs({ underHead, overFoot }) do
		t:SetHeight(SHADE)
		t:SetAlpha(SHADE_A)
	end

	-- Tabs: idle slate plaques behind the window's top rim, chosen tab rising over the rim.
	local names, tabCombat = {}, {}
	local DIM_TAB = WC.Style.DIM_ALPHA or 0.45
	function frame.TabAvailable(id) return not WC.InCombat() or tabCombat[id] == true end
	function frame.NextAvailableTab(from, dir)
		local n = #names
		if n == 0 then return 1 end
		dir = dir < 0 and -1 or 1
		for step = 1, n do
			local idx = ((from - 1 + step * dir) % n) + 1
			if frame.TabAvailable(idx) then return idx end
		end
		return 1
	end
	function frame.UpdateTabCombat()
		for i, tab in ipairs(frame.Tabs or {}) do
			local avail = frame.TabAvailable(i)
			local chosen = i == frame.currentTab
			tab:SetAlpha(avail and 1 or DIM_TAB)
			if tab.Text then tab.Text:SetAlpha(avail and 1 or DIM_TAB) end
			WC.Style.Inert(tab, chosen or not avail)
		end
	end
	local words = CreateFrame("Frame", nil, frame)
	words:SetAllPoints()
	words:SetFrameLevel((frame.NineSlice or frame):GetFrameLevel() + 1)
	local function makeTab(name, combat)
		local i = #names + 1
		local tab = WC.ChildFrame("Button", frame, true)
		frame.Tabs = frame.Tabs or {}
		frame.Tabs[i] = tab
		tab.plaque = tab:CreateTexture(nil, "BACKGROUND")
		tab.plaque:SetTexture(TAB_ART:format("Idle"))
		-- placed and sized by layTabs, never re-anchored on SelectTab (SelectTab runs in combat)
		tab.joined = {}
		for _, c in ipairs(CHOSEN) do
			local t = (frame.NineSlice or frame):CreateTexture(nil, "OVERLAY")
			t:SetTexture(c)
			t:SetHeight(JOIN_H)
			tab.joined[#tab.joined + 1] = t
		end
		WC.Style.Hover(tab, tab.plaque, TAB_ART:format("Idle"), 0.4)
		tab.Text = words:CreateFontString(nil, "OVERLAY")
		tab.Text:SetFontObject(TAB_FONT)
		tab.Text:SetPoint("CENTER", tab, "CENTER", 0, WC.Style.Line(WC.Style.SIZE.row))
		tab.Text:SetText(name)
		tab:HookScript("OnEnter", function(self)
			if self:GetID() ~= frame.currentTab and frame.TabAvailable(self:GetID()) then
				self.Text:SetFontObject(TAB_FONT_HL)
			end
		end)
		tab:HookScript("OnLeave", function(self)
			if self:GetID() ~= frame.currentTab then
				self.Text:SetFontObject(TAB_FONT)
			end
		end)
		tab:SetSize(PLAQUE_W - TAB_GAP, TAB_H)
		names[i] = name
		tabCombat[i] = combat == true
		tab:SetID(i)
		-- L1 outside the first tab, R1 outside whichever is last (SelectTab)
		if i == 1 then WC.WindowKeys.KeyGlyph(tab, "PADLSHOULDER"):SetPoint("RIGHT", tab, "LEFT", -KEY_GAP, 0) end
		tab.keyNext = WC.WindowKeys.KeyGlyph(tab, "PADRSHOULDER")
		tab.keyNext:SetPoint("LEFT", tab, "RIGHT", KEY_GAP, 0)
		tab:HookScript("OnMouseDown", function(self, button)
			local opts = tabOpts[self:GetID()]
			if opts and opts.onTabMouseDown then opts.onTabMouseDown(self, button) end
		end)
		tab:SetScript("OnClick", function(self)
			local id = self:GetID()
			local opts = tabOpts[id]
			if frame.TabAvailable(id) then
				frame.SelectTab(id)
				if opts and opts.onTabClick then opts.onTabClick(self) end
			elseif opts and opts.onTabClick then
				opts.onTabClick(self, true)
			end
		end)
		tab:SetFrameLevel(frame:GetFrameLevel())
		WC.MarkIgnored(tab)
		PanelTemplates_SetNumTabs(frame, i)
		return i
	end
	local function layTabs()
		if InCombatLockdown() then return WC.AfterCombat(layTabs) end
		local tabs = frame.Tabs or {}
		local widths = {}
		for i, tab in ipairs(tabs) do
			if tab.Text.SetTextScale then tab.Text:SetTextScale(1) end
			widths[i] = tab.Text:GetStringWidth() or 0
		end
		local lay = tabLay(frame:GetWidth(), widths, pixel(frame))
		local scale = 1
		for i in ipairs(tabs) do scale = math.min(scale, lay.tabs[i].scale) end
		if scale < 1 then scale = math.min(scale, WC.Style.SIZE.caption / WC.Style.SIZE.row) end
		for i, tab in ipairs(tabs) do
			local fit = lay.tabs[i]
			tab:SetSize(fit.w, TAB_H)
			tab:ClearAllPoints()
			if i == 1 then tab:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", lay.x, 0)
			else tab:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", lay.gap, 0) end
			tab.plaque:ClearAllPoints()
			tab.plaque:SetPoint("TOPLEFT", tab, "BOTTOMLEFT", -lay.half, PLAQUE_UP)
			tab.plaque:SetSize(lay.plaque, PLAQUE_H)
			for k, j in ipairs(lay.joins) do
				local t = tab.joined[k]
				t:ClearAllPoints()
				t:SetWidth(j[2])
				if k == 1 then t:SetPoint("TOPLEFT", tab.plaque, "TOPLEFT", j[1], -(PLAQUE_UP - RISE - 1))
				else t:SetPoint("TOPLEFT", tab.joined[k - 1], "TOPRIGHT", 0, 0) end
			end
			if tab.Text.SetTextScale then tab.Text:SetTextScale(scale) end
		end
	end
	-- every tab's label from names, the one ordered truth for labels, pages and the lit index
	local function relabel()
		for i, tab in ipairs(frame.Tabs or {}) do tab.Text:SetText(names[i]) end
	end
	frame:HookScript("OnSizeChanged", function()
		layTabs()
		if frame:IsShown() then frame.placeRoom() end
	end)
	makeTab("Settings", false)
	K.addTab = function(name, fill, opts)
		if InCombatLockdown() then
			for _, t in ipairs(K.added) do
				if t.name == name then t.fill, t.opts = fill, opts return end
			end
			K.added[#K.added + 1] = { name = name, fill = fill, opts = opts }
			WC.AfterCombat(function()
				local pending = K.added
				K.added = {}
				for _, t in ipairs(pending) do K.addTab(t.name, t.fill, t.opts) end
			end)
			return
		end
		opts = opts or {}
		local combat = opts.combat == true
		local i
		for at, n in ipairs(names) do if n == name then i = at end end
		if i then
			pages[i]:Hide()
			tabCombat[i] = combat
			tabOpts[i] = opts
		else
			i = makeTab(name, combat)
			if not i then return end
			if opts.first then
				for k = i, 2, -1 do
					pages[k], names[k], tabCombat[k], tabOpts[k] = pages[k - 1], names[k - 1], tabCombat[k - 1], tabOpts[k - 1]
				end
				names[1], tabCombat[1], tabOpts[1] = name, combat, opts
				relabel()
				if frame.currentTab then frame.currentTab = frame.currentTab + 1 end
				i = 1
			else
				-- Settings stays last: the new name and page go before it, the buttons stay,
				-- and every label is written again from names
				local s = i - 1
				pages[i], names[i], tabCombat[i], tabOpts[i] = pages[s], names[s], tabCombat[s], tabOpts[s]
				names[s], tabCombat[s], tabOpts[s] = name, combat, opts
				relabel()
				if frame.currentTab == s then frame.currentTab = i end
				i = s
			end
		end
		pages[i] = page()
		place(pages[i])
		local ok, err = pcall(fill, pages[i], frame)
		if not ok then pages[i].failed = tostring(err) end
		layTabs()
		if frame.currentTab then frame.SelectTab(frame.currentTab) end
		WC.RereadCursor(frame)
	end
	for _, t in ipairs(K.added) do K.addTab(t.name, t.fill, t.opts) end
	K.added = {}

	function frame.SelectTab(id)
		id = ((id - 1) % #names) + 1
		if not frame.TabAvailable(id) then id = frame.NextAvailableTab(id, 1) end
		frame.currentTab = id
		frame.selectedTab = id
		for i, tab in ipairs(frame.Tabs) do
			local chosen = i == id
			local avail = frame.TabAvailable(i)
			tab:SetButtonState("NORMAL")
			WC.Style.Inert(tab, chosen or not avail)
			tab:SetAlpha(avail and 1 or DIM_TAB)
			tab.plaque:SetShown(not chosen)
			for _, t in ipairs(tab.joined) do t:SetShown(chosen) end
			tab.Text:SetFontObject(chosen and TAB_FONT_LIT or TAB_FONT)
			tab.Text:SetAlpha(avail and 1 or DIM_TAB)
			tab.Text:SetPoint("CENTER", tab, "CENTER", 0, WC.Style.Line(WC.Style.SIZE.row))
			tab.keyNext:SetShown(i == #frame.Tabs)
		end
		WC.FocusArt.Dress(frame, frame.Tabs[id].plaque)
		for i, p in pairs(pages) do p:SetShown(i == id) end
		local opts = tabOpts[id]
		if opts and opts.onSelect then opts.onSelect(frame, pages[id]) end
		frame.placeRoom()
		if not InCombatLockdown() and frame.SetAttribute then
			local combatTabs, combatIdx, panelTab = 0, 1, 0
			for i = 1, #names do
				if tabCombat[i] then
					combatTabs = combatTabs + 1
					if i == id then combatIdx = combatTabs end
					if tabOpts[i] and tabOpts[i].isChat then panelTab = combatTabs end
				end
			end
			frame:SetAttribute("combatTabs", combatTabs)
			frame:SetAttribute("combatIdx", combatIdx)
			frame:SetAttribute("panelTab", panelTab)
			frame:SetAttribute("onChat", opts and opts.isChat == true or false)
		end
		WC.WindowKeys.AimPage(frame)
	end
	frame.pages = pages
	-- Container-level invariant: every direct non-stop child of frame is MarkIgnored so
	-- WCWindowStop is the sole focusable descendant of WowCompanionLog by construction.
	WC.MarkIgnored(band)
	WC.MarkIgnored(room)
	for _, child in ipairs({ frame:GetChildren() }) do
		if child ~= frame.windowStop and child ~= frame.FrameGlow then
			WC.MarkIgnored(child)
		end
	end
	layTabs()
	WC.Pages.SetCanShowTab(function(name)
		for i, n in ipairs(names) do
			if n == name then return frame.TabAvailable(i) end
		end
		return false
	end)
	WC.Pages.SetShowTab(function(name)
		for i, n in ipairs(names) do
			if n == name and frame.TabAvailable(i) then
				frame.SelectTab(i)
				return true
			end
		end
		return false
	end)
	frame.SelectTab(1)
end

-- Deliberately not registered in UISpecialFrames: Escape handling is where the
-- gamepad taint lives, and this frame has a close button instead.
local function buildLog()
	local made, frame = pcall(CreateFrame, "Frame", "WowCompanionLog", UIParent,
		"ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
	if not made or not frame then frame = CreateFrame("Frame", "WowCompanionLog", UIParent) end
	frame:SetSize(560, 340)
	frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	frame:SetFrameStrata("DIALOG")
	frame:SetFrameLevel(LEVEL)
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, 0, RISE, 0)
	frame:Hide()
	WC.Style.NoPortrait(frame)
	if frame.Inset then frame.Inset:Hide() end
	if frame.SetTitle then frame:SetTitle("") end
	dress(frame)
	if frame.Bg then
		WC.Style.Stone(frame.Bg, "you", 0.72)
		frame.Bg:ClearAllPoints()
		frame.Bg:SetPoint("TOPLEFT", RIM, -RIM)
		frame.Bg:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	end
	local bar = frame.TitleContainer
	if bar then
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", frame, "TOPLEFT", RIM, -RIM)
		bar:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -(RIM + 2 * CLOSE_PAD + CLOSE), -BAND)
		bar:SetFrameLevel((frame.NineSlice or frame):GetFrameLevel())
	end
	local least, own
	-- Single permanent protected 1x1 focus stop for the entire Companion window across every
	-- tab. Anchored once at build time to an unprotected marker frame so every tab moves the
	-- cursor anchor freely in combat too.
	local stopMade, windowStop = pcall(CreateFrame, "Button", "WCWindowStop", frame, "SecureFrameTemplate")
	if not stopMade or not windowStop then windowStop = CreateFrame("Button", "WCWindowStop", frame) end
	windowStop:SetSize(1, 1)
	windowStop:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT")
	windowStop:EnableMouse(false)
	WC.MarkFocusable(windowStop)
	WC.HoldCursor(windowStop)
	local cursorAnchor = CreateFrame("Frame", nil, frame)
	cursorAnchor:SetSize(1, 1)
	cursorAnchor:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT")
	cursorAnchor:EnableMouse(false)
	WC.MarkIgnored(cursorAnchor)
	frame.windowStop = windowStop
	frame.cursorAnchor = cursorAnchor

	if frame.CloseButton then
		local close = frame.CloseButton
		close:SetSize(CLOSE, CLOSE)
		close:ClearAllPoints()
		close:SetPoint("TOPRIGHT", -(RIM + CLOSE_PAD), -(RIM + BAND - CLOSE) / 2)
		close:EnableMouse(false)
		close:SetAlpha(0)
		WC.MarkIgnored(close)
		WC.AfterCombat(function()
			local mouseClose = _G.WCWindowMouseClose
			if not mouseClose then
				local cMade, created = pcall(WC.ChildFrame, "Button", frame, true, "WCWindowMouseClose",
					"SecureHandlerClickTemplate")
				if cMade then mouseClose = created end
			end
			if mouseClose then
				mouseClose:SetParent(frame)
				mouseClose:SetSize(CLOSE, CLOSE)
				mouseClose:ClearAllPoints()
				mouseClose:SetPoint("TOPRIGHT", -(RIM + CLOSE_PAD), -(RIM + BAND - CLOSE) / 2)
				mouseClose:SetFrameLevel(close:GetFrameLevel() + 2)
				mouseClose:SetNormalTexture(ART:format("Close", "Normal"))
				mouseClose:SetPushedTexture(ART:format("Close", "Pushed"))
				mouseClose:SetHighlightTexture(ART:format("Close", "Highlight"), "ADD")
				mouseClose:SetAttribute("_onclick", [[ self:GetParent():Hide() ]])
				mouseClose:Show()
				WC.MarkIgnored(mouseClose)
				frame.mouseClose = mouseClose
			end
		end)
	end
	-- the title bar is the drag handle
	local dragging, sizing = false, false
	local pendingStop, pendingSnap, pendingCover = false, false, false
	local sizeBefore, cover
	local function finishMoveOrSize()
		if not (dragging or sizing or pendingStop) then return end
		if dragging then pendingSnap = true end
		if sizing then pendingCover = true end
		if InCombatLockdown() then
			pendingStop = true
			WC.AfterCombat(finishMoveOrSize)
			return
		end
		local doSnap, doCover = pendingSnap, pendingCover
		dragging, sizing, sizeBefore = false, false, nil
		pendingStop, pendingSnap, pendingCover = false, false, false
		frame:StopMovingOrSizing()
		if doSnap then
			local left, top, p = frame:GetLeft(), frame:GetTop(), pixel(frame)
			if left and top then
				frame:ClearAllPoints()
				frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.floor(left / p + 0.5) * p, math.floor(top / p + 0.5) * p)
			end
		end
		if doCover and cover then cover() end
	end
	frame:SetMovable(true)
	if bar then
		bar:EnableMouse(true)
		bar:RegisterForDrag("LeftButton")
		bar:SetScript("OnDragStart", function()
			if not WC.InCombat() and not InCombatLockdown() and not least then
				dragging = true
				frame:StartMoving()
			end
		end)
		bar:SetScript("OnDragStop", function()
			if not dragging then return end
			pendingSnap = true
			finishMoveOrSize()
		end)
	end

	frame.opening = 0
	frame:HookScript("OnShow", function()
		if frame.GetAttribute and frame:GetAttribute("refocusing") then return end
		frame.opening = frame.opening + 1
		local p = frame.pages and frame.pages[frame.currentTab or 1]
		if p and p.pad and p.pad.isSettings and not WC.Mouse() then
			WC.SettingsPage.PadFocus(p.host)
		end
		frame.placeRoom()
	end)
	WC.MarkFocusable(frame)
	if UIPanelWindows then
		UIPanelWindows["WowCompanionLog"] = {
			area = "left",
			pushable = 1,
			whileDead = 1,
			allowOtherPanels = 1,
		}
	end
	frame:SetResizable(true)
	if frame.SetResizeBounds then
		frame:SetResizeBounds(320, 180)
	end
	local grip = CreateFrame("Button", nil, frame)
	frame.grip = grip
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	local LIP, LIP_LIT = { 0.6, 0.57, 0.5, 0.28 }, { 0.85, 0.8, 0.65, 0.55 }
	local lips = {}
	for i = 1, 3 do
		local d = i * 4
		for _, part in ipairs({ { 0, 0, 0, 0.6, 0 }, { LIP[1], LIP[2], LIP[3], LIP[4], 1 } }) do
			local l = grip:CreateLine(nil, "OVERLAY")
			l:SetThickness(1)
			l:SetColorTexture(part[1], part[2], part[3], part[4])
			l:SetStartPoint("BOTTOMRIGHT", -d - 1 + part[5], 2 - part[5])
			l:SetEndPoint("BOTTOMRIGHT", -2 + part[5], d + 1 - part[5])
			if part[5] == 1 then lips[#lips + 1] = l end
		end
	end
	grip:SetScript("OnEnter", function() for _, l in ipairs(lips) do l:SetColorTexture(unpack(LIP_LIT)) end end)
	grip:SetScript("OnLeave", function() for _, l in ipairs(lips) do l:SetColorTexture(unpack(LIP)) end end)
	local SIZES = { { 560, 340 }, { 760, 520 }, { 980, 700 } }
	cover = function()
		if not least or InCombatLockdown() then return end
		local k = frame:GetScale()
		local minW, minH = math.max(320, math.ceil(least[1] / k)), math.max(180, math.ceil(least[2] / k))
		if frame.SetResizeBounds then frame:SetResizeBounds(minW, minH) end
		local w, h = frame:GetWidth(), frame:GetHeight()
		local nw, nh = math.max(w, minW), math.max(h, minH)
		if nw == w and nh == h then return end
		own = own or { w, h }
		frame:SetSize(nw, nh)
	end
	grip:SetScript("OnMouseDown", function()
		if WC.InCombat() or InCombatLockdown() then return end
		sizing = true
		sizeBefore = frame:GetWidth() .. "x" .. frame:GetHeight()
		frame:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function()
		if not sizing then return end
		pendingCover = true
		finishMoveOrSize()
	end)
	grip:SetScript("OnClick", function()
		if WC.InCombat() or InCombatLockdown() then
			sizeBefore = nil
			return
		end
		if sizeBefore and sizeBefore ~= frame:GetWidth() .. "x" .. frame:GetHeight() then
			sizeBefore = nil
			return
		end
		sizeBefore = nil
		frame.CycleSize()
	end)
	WC.Module("WindowDrag"):On("COMBAT_CHANGED", function(inCombat)
		if inCombat then finishMoveOrSize() end
	end)
	-- At least this large while something asks (StandIn.lua): frame.AtLeast(w, h) in UIParent's units.
	function frame.AtLeast(w, h)
		if InCombatLockdown() then return end
		least = w and { w, h } or nil
		if least then return cover() end
		if frame.SetResizeBounds then frame:SetResizeBounds(320, 180) end
		if own then frame:SetSize(own[1], own[2]) end
		own = nil
	end
	local function applySize(index)
		if InCombatLockdown() then return end
		own = nil
		local pick = SIZES[index] or SIZES[2]
		local left, top = frame:GetLeft(), frame:GetTop()
		local room = top or (UIParent:GetHeight() - 116)
		frame:SetSize(pick[1], math.min(pick[2], math.max(240, room)))
		if left and top then
			local p = pixel(frame)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.floor(left / p + 0.5) * p, math.floor(top / p + 0.5) * p)
		end
		cover()
	end
	function frame.CycleSize()
		local width = frame:GetWidth()
		local index = 1
		for i, size in ipairs(SIZES) do
			if size[1] > width + 10 then
				index = i
				break
			end
		end
		applySize(index)
	end
	frame.SIZE_NAMES = { "Small", "Medium", "Large" }
	function frame.SetWindowScale(k)
		if InCombatLockdown() then return end
		WC.WindowStore.Set("windowScale", k ~= 1 and k or nil)
		frame:SetScale(k)
		cover()
		frame.placeRoom()
	end
	frame:SetScale(WC.WindowStore.Get("windowScale") or 1)
	function frame.SetDefaultSize(index)
		WC.WindowStore.Set("windowSize", index)
		applySize(index)
	end
	applySize(WC.WindowStore.Get("windowSize") or 2)

	buildTabs(frame)
	WC.WindowKeys.MountLegend(frame, RIM + FOOT / 2, RIM + 6)
	WC.WindowKeys.FightReady(frame)
	return frame
end

local function ensureWindow()
	local w = WC.WindowStore.Built()
	if not w then
		if WC.CursorLocked() then return nil end
		w = buildLog()
		WC.WindowStore.SetBuilt(w)
		WC.Send("WINDOW_BUILT", w)
	end
	return w
end

function WowCompanion_HideWindow()
	local win = WC.WindowStore.Built()
	if win then WC.HidePanel(win) end
end

local function windowOpen()
	local win = WC.WindowStore.Built()
	return win and WC.PanelShown(win)
end

local function showWindow(frame)
	frame = frame or ensureWindow()
	if not frame then return end
	if WC.Board and WC.Board.toastBoard then WC.Board.toastBoard(nil) end
	WC.ShowPanel(frame)
	return frame
end

local function toggleWindow(context)
	local frame = ensureWindow()
	if not frame then return end
	if windowOpen() then
		WowCompanion_HideWindow()
	else
		local book = context and WC.Use("compendium")
		local key = book and book.context and book.context()
		showWindow(frame)
		if WC.AgentsOff then WC.Pages.ShowTab("Compendium") end
		if key and WC.Pages.CanOpen("thing", key) then WC.Pages.Open("thing", key) end
	end
end

local events = K.events or CreateFrame("Frame")
K.events = events
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function() WC.AfterCursor(ensureWindow) end)

WC.Module("WindowMode"):On("INPUT_MODE", function()
	local w = WC.WindowStore.Built()
	if w and w.placeRoom then w.placeRoom() end
end)

WC.WindowStore.SetWindowBuilder(ensureWindow)
if WC.Tap then WC.Tap.handler = function() toggleWindow(true) end end

WC.Window.Get = ensureWindow
WC.Window.Built = WC.WindowStore.Built
WC.Window.Toggle = toggleWindow
WC.Window.Show = showWindow
WC.Window.Hide = WowCompanion_HideWindow
WC.Window.MatchScale = WC.WindowStore.MatchScale
WC.Window.MatchLayer = WC.WindowStore.MatchLayer
WC.Window.buildLog = buildLog
WC.Window.RIM = RIM
WC.Window.RULE_FOOT = RULE_FOOT
WC.Window.FOOT = FOOT
WC.Window.FOOT_TOP = FOOT_TOP
WC.Window.FOOT_MID = RIM + FOOT / 2
WC.Window.FOOT_PAD = RIM + 6
