-- WowCompanion_Agent: the Companion window and its tabs: Chat, then the tools' tabs (other
-- addons add theirs with WC.Companion.AddTab), Settings last showing Core's page, Status its
-- last section. One shape for every tab (below): the header in the slate band the chosen tab
-- joins (no window title; the Chat tab's conversations in it, ConvList.lua; each other page's
-- own words in its p.host.head), the page's room under it, and under the room the foot with the
-- one legend every tab's keys go to (Jobs.lua, in one order). With the keyboard and mouse, the request
-- box under the chat: Enter draws `ask <conversation> <words>` on the strip, which the
-- companion begins as it does a heard clip's words.
-- What this file needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Window.

-- What the window holds is kept across this file's second run (WC.Kept: the window is built once,
-- by Agent.lua at login, and its tabs, openers and fade outlive the file run again): the functions
-- below are the new code's, what they read is the window as built.
local K = WC.Kept("Window")
K.stacked = K.stacked or {}
K.added = K.added or {} -- { name, fill } from other addons, in the order they came, until it is built
K.openers = K.openers or {}

-- The faded window (WindowKeys.lua fade) is one layer of stone: the stones stacked over the backing (WC.FadeStacked registers them), hidden while faded
function WC.FadeStacked(tex)
	K.stacked[#K.stacked + 1] = tex
	tex:SetAlpha(K.flat and 0 or 1)
	return tex
end
function WC.WindowFlat(on)
	if on == (K.flat or false) then return end
	K.flat = on
	for _, tex in ipairs(K.stacked) do tex:SetAlpha(on and 0 or 1) end
end

local effectiveModules = WC.Companion.modules
local function newTranscript(...) return WC.Transcript.newTranscript(...) end

-- Tabs on the top edge, slate plaques rising from under the window's top rim
-- (plain WC.ChildFrame buttons registered in frame.Tabs + PanelTemplates_SetNumTabs).
-- L1 and R1 change them (WindowKeys.lua). The tabs: Chat, one per loaded addon that adds its page
-- (WC.Companion.AddTab), so a disabled addon has no tab, and Settings always last (the visual critique,
-- 2026-12-04: the tools between the conversation and the settings).
local TAB_NAMES = { "Chat", "Settings" }
-- name: the tab's label; fill(page): called once with the page's frame; opts: optional
-- { combat = true } declaring that the tab stays available in combat. A name added again (its
-- file run again: wow-companion dev-load) is the same tab with a new page, filled anew; the old page
-- is hidden for good (frames cannot be destroyed)
function WC.Companion.AddTab(name, fill, opts)
	if K.addTab then return K.addTab(name, fill, opts) end
	K.added[#K.added + 1] = { name = name, fill = fill, opts = opts }
end
-- The window's tabs by name, and links between them (the window design, section 1: a tool's row
-- naming a thing opens the thing's Compendium page with the tool beneath it). A tab that shows pages
-- registers what it opens: WC.Companion.Opens(kind, fn(arg, from), can(arg) -> whether it can open
-- now: a place that cannot be stood in now, as the Counter's Buy away from the house, is never a door
-- elsewhere: pressed, it opened and left at once, the link "did nothing", 2026-12-09);
-- WC.Companion.Open(kind, arg, from) asks it (nil when it cannot open now or nothing opens that kind:
-- the addon is not loaded); WC.Companion.CanOpen(kind, arg).
-- from = { key, tab, trail = { crumbs }, back = fn }: the place the link came from, back puts it again.
-- WC.Companion.ShowTab(name) chooses an available tab by its name (refuses combat-off tabs in a fight).
function WC.Companion.Opens(kind, fn, can) K.openers[kind] = { fn = fn, can = can } end
function WC.Companion.CanOpen(kind, arg)
	local o = K.openers[kind]
	return o ~= nil and (o.can == nil or o.can(arg) == true)
end
function WC.Companion.Open(kind, arg, from)
	if WC.Companion.CanOpen(kind, arg) then return K.openers[kind].fn(arg, from) end
end
-- (K.showTab, K.canShowTab and K.addTab: set once the window is built)
function WC.Companion.ShowTab(name)
	if K.canShowTab and not K.canShowTab(name) then return false end
	if K.showTab then return K.showTab(name) end
	return false
end
if WC.Pages and WC.Pages.SetCanShowTab then
	WC.Pages.SetCanShowTab(function(name)
		if K.canShowTab then return K.canShowTab(name) end
		return not WC.InCombat()
	end)
end
if WC.Pages and WC.Pages.SetShowTab then
	WC.Pages.SetShowTab(function(name)
		if K.canShowTab and not K.canShowTab(name) then return false end
		if K.showTab then
			return K.showTab(name) == true
		end
		return false
	end)
end
-- Status, the settings page's last section: what is running and the problems, as facts
-- read fresh while the page is shown (SettingsPage.lua), a short colour-blind-safe word
-- for good or bad and grey detail (WC.Style.GOOD...). Added once a session: the settings page keeps
-- its rows (a change to these shows after a reload).
if not K.facts then
	K.facts = true
	local S = WC.Style
	local order = 1000
	local function fact(label, text, value)
		order = order + 1
		WC.SettingsPage.Add({ kind = "fact", section = "Status", order = order, label = label, text = text, value = value })
	end
	fact("Companion app", "Whether the companion on the PC is heard from: its heartbeat, the minimap button in colour.", function()
		if not WC.Link.Unheard() then return S.GOOD .. "connected|r" end
		return S.BAD .. "not heard from|r " .. S.GREY .. "(is it running on the PC?)|r"
	end)
	fact("Messages", "The companion's messages this session, of the slots the game gives them; a reload resets it.", function()
		local taken, slots = 0, 0
		if WC.Link and WC.Link.Slots then taken, slots = WC.Link.Slots() end
		return ("%d of %d"):format(taken, slots)
	end)
	fact("Map pins", "The pins on the map and minimap (WoW Companion: Pins).", function()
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
	fact("Wheels", function() return "The wheels (Simple Controller: Wheels), each with its slices: " .. wheels() end, wheels)
	local function modules()
		local list = {}
		for name in pairs(effectiveModules()) do list[#list + 1] = name end
		table.sort(list)
		return #list > 0 and table.concat(list, ", ") or S.GREY .. "none|r"
	end
	fact("My modules", function() return "The agents' modules running in game: " .. modules() end, modules)
	local function blocked()
		local list = WowCompanionAgentDB.blocked or {}
		local b = list[#list]
		return b and S.BAD .. ("%d kinds|r %slast %s: %s x%d|r"):format(#list, S.GREY,
			date("%H:%M", b.at or 0), b.what, b.count or 1) or S.GOOD .. "none|r"
	end
	fact("Blocked actions", function() return "Actions the game refused to our code, with the last: " .. blocked() end, blocked)
	local function links()
		local list = {}
		for _, p in ipairs(WC.ProviderProblems and WC.ProviderProblems() or {}) do
			list[#list + 1] = ("%s/%s: %s"):format(p.cap, p.provider, p.why)
		end
		return #list == 0 and S.GOOD .. "all working|r" or S.BAD .. table.concat(list, "; ") .. "|r"
	end
	fact("Addon links", function() return "Other addons ours read (prices, the arrow, pins): " .. links() end, links)
	-- the export's sections that failed when it was last written (Export.lua)
	local function export()
		local failed = WowCompanionAgentDB.exportFailures
		return failed and S.BAD .. ("%d part%s failed|r %s%s|r"):format(#failed,
			#failed == 1 and "" or "s", S.GREY, failed[1]) or S.GOOD .. "whole|r"
	end
	fact("Export", function() return "What the agents read of the game, as last written at a reload: " .. export() end, export)
	fact("Combat", "In a fight, changes wait until it ends.", function()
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
			fact(at, said, said)
		end
	end
	fact("Problems", "The problems said in chat (each once), newest first, kept through reloads; each is a row below.", function()
		problemRows()
		local n = #WC.Problems()
		return n == 0 and S.GOOD .. "none|r" or tostring(n)
	end)
end

-- The window's layout, every margin decided here (the art carries none), one shape for every tab:
-- the rim stands on the frame's own bounds; inside its top the slate band the chosen tab joins
-- holds the page's header (WC.Style.HEAD_H tall: the Chat tab's conversations, each other page's
-- own words in its p.host.head; the close button at its right end) over its gold rule. The foot is
-- the band turned over: the same gold rule over the band's slate, which holds the legend (Jobs.lua:
-- every page's keys; with the mouse only the Chat tab's, its badge and meters: the other tabs' foot is then
-- MOUSE_FOOT tall). Between the two rules the page's room, from the rim's gold border to the other,
-- each rule casting the same shadow into it (the page frame's pick, docs/looks.md 2026-12-10).
-- tools/make_frame_art.py draws the window at these numbers to check them.
local LEVEL = 20 -- the window's own frame level in its strata (over Blizzard's timer bars: below)
local RIM = 6 -- the rim's width
local BAND = 34 -- the band's foot, where the art's rule begins (28 inside the rim: a title's
-- ascenders and descenders Style.CLEAR from its edges)
-- RULE_FOOT: the band's rule's foot, the top pieces' height; FOOT: the legend's slate, a prompt's
-- glyph as drawn (Style.LEGEND's 18) and its Body words with at least Style.CLEAR over and under
-- them (at 20 with 24 glyphs every tab's stood over the rim; at 40 the strip was fat; at 28 with
-- Small words it looked odd beside everything TV-sized, the player, 2026-12-05; tools/test_tabs.py
-- holds the clearance)
local RULE_FOOT, FOOT = 37, 32
local RULE_H, MOUSE_FOOT = RULE_FOOT - BAND, 7

-- The tabs (tools/make_tab_art.py), each on a plaque drawn PLAQUE_W wide and
-- stretched to its tab's width and TAB_GAP, its top PLAQUE_UP above the window's
-- top; the tab itself spans it but TAB_GAP / 2 at each side. An idle tab is a plaque behind the rim, its head IDLE_HEAD down the
-- piece, its foot under the rim. The chosen tab is the rim itself rising RISE
-- over the window's top round the header band (Tab-Chosen-*: its joins reach
-- JOIN_SIDE outside its sides and JOIN_INNER inside them, its middle
-- stretched; JOIN_H tall, down to the band's rule's foot). The first piece is
-- TABS_X in; each next its width and TAB_GAP on. The focus glow (FocusArt.lua) is drawn for
-- these numbers.
local TAB_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Tab-%s-7]]
local PLAQUE_W, PLAQUE_H, PLAQUE_UP = 80, 34, 30
local IDLE_HEAD = 7
local RISE, JOIN_SIDE, JOIN_INNER = 26, 8, 12.5
local JOIN_H = RISE + 1 + RULE_FOOT
-- the chosen tab's three columns' art (left join, the stretched run, right join), each from RISE + 1
-- over the window's top, JOIN_H tall; placed and sized by tabLay below
local CHOSEN = {}
for _, part in ipairs({ "Left", "Run", "Right" }) do CHOSEN[#CHOSEN + 1] = TAB_ART:format("Chosen-" .. part) end
local TABS_X = 32
-- a tab button: the plaque's idle height over the rim, centred on it. The tabs share the window's
-- width (the player, 2026-12-04: "Compendium" did not fit a fixed tab): each TAB_GAP from the next,
-- the plaque TAB_GAP wider than its tab, none wider than TAB_MAX; a name still wider than its tab
-- less TAB_PAD each side is drawn smaller until it fits, never cut off (Blizzard's tab text
-- truncates). Every place and width is whole physical pixels (p, one pixel in the window's units),
-- and the chosen art's three columns meet edge to edge: JOIN_INNER's half unit and TAB_GAP's half
-- left the Counter tab's chosen art a column apart on a half pixel, a thin bright seam (the player,
-- 2026-12-04). tabLay(windowW, textWs, p) -> { x (the first tab's left), gap, half (the plaque's
-- overhang each side), plaque (its width), joins = { { x, w } x3 from the plaque's left }, tabs =
-- { { w, scale } } }, pure (tools/test_tabs.py), the names as measured at full size.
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
	-- (the font a run before this one made, its colour set again: every tab holds it)
	local f = _G[name] or CreateFont(name)
	-- the window's first navigation: the Body face
	f:CopyFontObject(_G[WC.Style.FONT.row])
	f:SetTextColor(unpack(colour))
	return f
end
local TAB_FONT = nameFont("WowCompanionTabFont", NAME)
local TAB_FONT_HL = nameFont("WowCompanionTabFontHighlight", NAME_HL)
local TAB_FONT_LIT = nameFont("WowCompanionTabFontChosen", NAME_LIT)
local CLOSE, CLOSE_PAD = 14, 3 -- the close button, inside the band, CLOSE_PAD from the rim

-- Our own frame art (tools/make_frame_art.py) on the window's NineSlice pieces, on its bounds:
-- every piece RIM wide, the top corners and edge RULE_FOOT tall (the band and its rule), so a
-- corner and the edge beside it share their pixels on screen.
local ART = [[Interface\AddOns\WowCompanion_Agent\Art\%s-%s-26]]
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

-- The chat's insides (docs/ui-layout.md): the transcript fills the chat, its turns' stone on the
-- window's own body, and the scroll bar (Core's ScrollBar.lua) stands over its right end, so each
-- turn's stone runs on behind the bar to the edge. Returns the bar's column and its arrows.
local function chatInsides(chat, messages)
	local level = chat:GetFrameLevel()
	messages.scroll:ClearAllPoints()
	messages.scroll:SetAllPoints(chat)
	messages.scroll:SetFrameLevel(level + 1)
	messages.content:SetFrameLevel(level + 2)
	return WC.ScrollBar.Build(chat, messages.scroll, 0, level)
end

-- A cropped spell icon in the game's action-slot trim. Its hit box belongs
-- only to the mouse. The controller reaches the same picker through Triangle.
local function modelBadge(meters)
	local b = CreateFrame("Button", nil, meters)
	b:SetSize(26, 26)
	b:SetPoint("LEFT", meters, "LEFT", 0, -WC.Style.Line(WC.Style.SIZE.row))
	WC.MarkIgnored(b)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(21, 21)
	icon:SetPoint("CENTER")
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local trim = b:CreateTexture(nil, "OVERLAY")
	trim:SetTexture([[Interface\Buttons\UI-Quickslot2]])
	trim:SetVertexColor(1, 0.81, 0.47)
	trim:SetSize(32, 32)
	trim:SetPoint("CENTER")
	local pips = {}
	for i = 1, 3 do
		local pip = b:CreateTexture(nil, "OVERLAY", nil, 1)
		pip:SetColorTexture(1, 0.83, 0.36)
		pip:SetSize(4, 2)
		pip:SetPoint("BOTTOM", b, "BOTTOM", (i - 2) * 6, 1)
		pip:Hide()
		pips[i] = pip
	end
	local function tip()
		local a = b.agent
		if not a then return end
		GameTooltip:SetOwner(b, "ANCHOR_TOPRIGHT")
		GameTooltip:SetText(WC.Conversations.ModelTitle(a))
		if a.effort then
			GameTooltip:AddLine("Effort: " .. WC.Conversations.Effort(a.effort), 1, 1, 1)
		end
		GameTooltip:AddLine("Click to change model", 0.8, 0.73, 0.58)
		GameTooltip:Show()
	end
	local function dismiss()
		if GameTooltip:IsOwned(b) then GameTooltip:Hide() end
	end
	b:SetScript("OnEnter", tip)
	b:SetScript("OnLeave", dismiss)
	b:SetScript("OnHide", dismiss)
	b:SetScript("OnClick", function()
		dismiss()
		WC.ConvMenu.Models(WowCompanion_ViewSlot())
	end)
	b:Hide()
	function b:Paint(agent)
		if agent == self.agent then return end
		self.agent = agent
		self:SetShown(agent ~= nil)
		if not agent then return end
		local name = agent.icon or "INV_Misc_QuestionMark"
		local custom = name:sub(1, 6) == "Model-"
		icon:SetTexCoord(custom and 0 or 0.07, custom and 1 or 0.93, custom and 0 or 0.07, custom and 1 or 0.93)
		icon:SetTexture((custom and [[Interface\AddOns\WowCompanion_Agent\Art\]] or [[Interface\Icons\]]) .. name)
		for i, pip in ipairs(pips) do pip:SetShown(i <= (agent.rank or 0)) end
		if GameTooltip:IsOwned(self) then tip() end
	end
	return b
end

local function buildTabs(frame, messages)
	local pages = {}
	-- the header band: the slate band inside the rim's top, from the rim to the close button
	local band = CreateFrame("Frame", nil, frame)
	frame.headerBand = band
	-- (the slate itself, the rim's foot to the rule: on a capture at the player's scale its 60 px,
	-- so this frame's middle is the band's, the close button's too)
	band:SetPoint("TOPLEFT", RIM, -RIM)
	band:SetPoint("TOPRIGHT", -(RIM + 2 * CLOSE_PAD + CLOSE), -RIM)
	band:SetHeight(WC.Style.HEAD_H)
	-- the band's art is the border's (the NineSlice, a level over the window): the header's words
	-- stand a level over that, or the slate covers them
	local over = (frame.NineSlice or frame):GetFrameLevel() + 1
	band:SetFrameLevel(over)
	-- every page but Chat stands in the page's room (placed below, once the room exists), its
	-- header's words in a frame of its own over the band: p.host.head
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
	local settingsPage = page()
	pages[2] = settingsPage
	-- Settings' header: the shared service indicators at the left, then the section the cursor is in
	-- (SettingsPage.lua says it), "Settings" at rest (the player, 2026-12-05: fine there), where a
	-- tool's page names its place; at its right, as a tool's state, whether the companion is heard from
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
		local up = not WC.Link.Unheard()
		settingsState:SetText(up and WC.Style.GOOD .. "connected|r" or WC.Style.BAD .. "not heard from|r")
		laySettingsHead()
	end)
	laySettingsHead()

	-- Settings: Core's page (SettingsPage.lua), shown in this tab; dispatches through
	-- WC.SettingsPage methods (never captured page locals) for dev-load re-run safety.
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
		get = function() return (frame.SIZE_NAMES or {})[WowCompanionAgentDB.windowSize or 2] end,
		set = function(name)
			for i, n in ipairs(frame.SIZE_NAMES or {}) do
				if n == name and frame.SetDefaultSize then frame.SetDefaultSize(i) end
			end
		end })
	WC.SettingsPage.Add({ kind = "slider", section = "Companion window", order = 15, label = "Window scale",
		text = "The Companion window and everything in it, apart from the rest of the interface.",
		min = 80, max = 200, steps = 12,
		get = function() return math.floor((WowCompanionAgentDB.windowScale or 1) * 100 + 0.5) end,
		set = function(value) frame.SetWindowScale(math.floor(value + 0.5) / 100) end,
		format = function(value) return ("%d%%"):format(math.floor(value + 0.5)) end })

	-- The conversations, the Chat tab's header: a strip in the band (ConvList.lua).
	local well = CreateFrame("Frame", nil, band)
	well:SetAllPoints()
	frame.chatParts = frame.chatParts or {}
	frame.convWell = well
	-- Jobs reserves this whole group before fitting the controller legend.
	local meters = CreateFrame("Frame", nil, frame)
	meters:SetPoint("LEFT", frame, "BOTTOMLEFT", WC.Window.FOOT_PAD,
		WC.Window.FOOT_MID + WC.Style.Line(WC.Style.SIZE.row))
	meters:SetHeight(20)
	local badge = modelBadge(meters)
	meters:SetWidth(badge:GetWidth())
	frame.modelBadge = badge
	table.insert(frame.chatParts, meters)
	frame.usageMeters = meters
	local bars = {}
	-- At 320 wide, leave the grip 37 and the legend a 4-unit gap.
	local width, gap = 72, 8
	local titles = { "Conversation context", "Five-hour usage", "Weekly usage" }
	local function tip(bar)
		GameTooltip:SetOwner(bar, "ANCHOR_TOPLEFT")
		GameTooltip:SetText(titles[bar.metric])
		if bar.metric == 1 then
			if meters.tokens and meters.window then
				local prefix = meters.estimated and "About " or ""
				GameTooltip:AddLine(("%s%s of %s tokens used"):format(prefix, BreakUpLargeNumbers(meters.tokens), BreakUpLargeNumbers(meters.window)), 1, 1, 1)
				GameTooltip:AddLine(("%s%s tokens available"):format(prefix, BreakUpLargeNumbers(math.max(0, meters.window - meters.tokens))))
			else
				GameTooltip:AddLine("Token counts not reported.")
			end
		else
			local reset = bar.reset
			local line = "Reset time not reported."
			if reset then
				line = (time() >= reset and "Last reported reset: " or "Resets: ") .. date("%a, %b %d at %H:%M", reset) .. " (local)"
			end
			GameTooltip:AddLine(line, 1, 1, 1)
		end
		GameTooltip:Show()
	end
	local function dismiss(bar)
		if GameTooltip:IsOwned(bar) then GameTooltip:Hide() end
	end
	for i, label in ipairs({ "Ctx", "5h", "7d" }) do
		local bar = WC.Style.Bar(meters, 5)
		bar:SetWidth(width)
		bar.fill:SetStatusBarColor(0.46, 0.36, 0.21)
		local name = WC.Style.Font(bar, WC.Style.FONT.caption, { 0.93, 0.85, 0.69 })
		name:SetPoint("LEFT", bar, "TOPLEFT", 3, 7.5)
		name:SetText(label)
		bar.percent = WC.Style.Font(bar, WC.Style.FONT.caption, { 1, 0.94, 0.84 })
		bar.percent:SetPoint("RIGHT", bar, "TOPRIGHT", -3, 7.5)
		bar.metric = i
		bar:SetHitRectInsets(0, 0, -15, 0)
		bar:SetScript("OnEnter", tip)
		bar:SetScript("OnLeave", dismiss)
		bar:SetScript("OnHide", dismiss)
		bar:SetMouseMotionEnabled(true)
		bar:SetMouseClickEnabled(false)
		WC.MarkIgnored(bar)
		bar:Hide()
		bars[i] = bar
	end
	function meters:Paint(context, five, week, tokens, window, fiveReset, weekReset, estimated, agent)
		badge:Paint(agent)
		if self.context == context and self.five == five and self.week == week and self.tokens == tokens
			and self.window == window and bars[2].reset == fiveReset and bars[3].reset == weekReset and self.estimated == estimated then return end
		self.tokens, self.window, bars[2].reset, bars[3].reset, self.estimated = tokens, window, fiveReset, weekReset, estimated
		self.context, self.five, self.week = context, five, week
		local x = badge:GetWidth() + gap
		for i, bar in ipairs(bars) do
			local value = select(i, context, five, week)
			bar:SetShown(value ~= nil)
			if value then
				bar:ClearAllPoints()
				bar:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", x, 0)
				local used = 100 - value
				bar:Value(used, 100)
				bar.percent:SetText(("%d%%"):format(used))
				if GameTooltip:IsOwned(bar) then tip(bar) end
				x = x + width + gap
			end
		end
		self:SetWidth(x - gap)
	end
	-- The foot: the header band turned over, its gold rule (the art's rule rows) over the band's
	-- slate (its middle rows, clear of the rim's and the rule's shadows), on the window's body under
	-- every frame in it (the legend's too); what stands over the foot stands on its rule (placeRoom)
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
	-- The transcript, from the header's rule to the foot's, border to border, its scroll arrows in it
	local chatWell = CreateFrame("Frame", nil, frame)
	chatWell:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	table.insert(frame.chatParts, chatWell)
	-- with the mouse, a right click on the chat opens its menu, as triangle does
	-- (the window under it takes the mouse already, so this takes nothing new)
	chatWell:EnableMouse(true)
	chatWell:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then WC.Window.Menu() end end)
	-- One Ask line, with the mouse, straight under the transcript on the foot's rule, a container's
	-- hairline between; each conversation owns its native draft, caret and history.
	local ASK_H = 28
	local askWell = CreateFrame("Frame", nil, frame)
	askWell:SetHeight(ASK_H)
	askWell:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
	askWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	local askLine = WC.Style.Hairline(askWell, "ARTWORK")
	askLine:SetColorTexture(WC.Style.BRONZE[1], WC.Style.BRONZE[2], WC.Style.BRONZE[3], WC.Style.CONTAINER_LINE)
	askLine:SetPoint("TOPLEFT")
	askLine:SetPoint("TOPRIGHT")

	local editors, box = {}, nil
	local function editor(slot)
		local box = WC.ChildFrame("EditBox", askWell, true)
		-- its words on the transcript's line, as far in from the right, Style.CLEAR over and under
		box:SetPoint("TOPLEFT", WC.Transcript.PAD_X, -WC.Style.CLEAR)
		box:SetPoint("BOTTOMRIGHT", -WC.Transcript.PAD_X, WC.Style.CLEAR)
		box:SetFontObject(_G[WC.Style.FONT.row])
		box:SetTextColor(unpack(WC.Style.BRONZE))
		box:SetAutoFocus(false)
		box:SetHistoryLines(32)
		local hint = box:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
		hint:SetPoint("LEFT")
		hint:SetPoint("RIGHT")
		hint:SetJustifyH("LEFT")
		hint:SetWordWrap(false)
		hint:SetTextColor(unpack(WC.Style.DIM))
		-- "Ask", or while the companion is not heard the words saying so (WC.Link.Unheard)
		local function paintHint()
			hint:SetText(WC.Link.Unheard() or "Ask")
			hint:SetShown(box:GetText() == "" and not box:HasFocus())
		end
		box.paintHint = paintHint
		paintHint()
		box:SetScript("OnEditFocusGained", paintHint)
		box:SetScript("OnEditFocusLost", paintHint)
		local revision = 0
		box:SetScript("OnTextChanged", function() revision = revision + 1; paintHint() end)
		box:SetScript("OnEscapePressed", box.ClearFocus)
		box:SetScript("OnTabPressed", function() WC.Window.StepConversation(IsShiftKeyDown() and -1 or 1) end)
		local sending, history = {}, nil
		box:SetScript("OnEnterPressed", function(self)
			local sentRevision = revision
			local text = strtrim(self:GetText())
			if text == "" then return end
			local unheard = WC.Link.Unheard()
			if unheard then
				return WC.Problem(("%s: not sent, %s; the draft is kept"):format(WC.Conversations.Label(slot), unheard))
			end
			local request = ("ask %s %s"):format(WC.Conversations.Wire(slot), text)
			if sending[request] then return end
			sending[request] = true
			if history ~= revision then self:AddHistoryLine(text) history = revision end
			WowCompanion_Strip.Command(request, function(accepted, receipt)
				sending[request] = nil
				if accepted then
					if revision == sentRevision and strtrim(self:GetText()) == text then self:SetText("") end
					return
				end
				if revision == sentRevision and not (receipt and receipt.rejected) then
					WC.Problem(("%s: acceptance unconfirmed. Press Enter to retry your draft."):format(WC.Conversations.Label(slot)))
				end
			end)
		end)
		return box
	end
	-- A deliberate click in the conversation resumes typing on release, after
	-- other mouse handlers; leaving the box is never undone by a redraw.
	local function writingSurface(hit)
		if not hit then return end
		if WC.Panel and WC.Panel.Contains and WC.Panel.Contains(hit) then return end
		if hit == frame or hit == chatWell or hit == askWell or hit == well or hit == frame.convTitle
			or (frame.Tabs and hit == frame.Tabs[1]) then return true end
		for _, tab in pairs(frame.convButtons or {}) do if hit == tab then return true end end
		while hit and not hit:IsForbidden() do
			if hit == messages.scroll or hit == messages.content then return true end
			if hit:IsObjectType("Button") or hit:IsObjectType("EditBox") then return end
			hit = hit:GetParent()
		end
	end
	local inCombat = false
	local function fighting()
		return inCombat or WC.InCombat() or (UnitAffectingCombat and UnitAffectingCombat("player"))
	end
	local function focusAsk(previous)
		if fighting() or not (WC.Mouse() and box:IsVisible()) or IsModifierKeyDown() or WC.ConvMenu.Open() then return end
		local focus = GetCurrentKeyBoardFocus()
		if focus ~= box and (not focus or focus == previous) then box:SetFocus() end
	end
	function frame.selectAsk(slot)
		if box and box == editors[slot] then return end
		local typing = box and box:HasFocus()
		if typing then box:ClearFocus() end
		if box then box:Hide() end
		box = editors[slot] or editor(slot)
		editors[slot] = box
		box:Show()
		if typing and not fighting() and box:IsVisible() and not GetCurrentKeyBoardFocus() then box:SetFocus() end
	end
	frame.selectAsk(WowCompanion_ViewSlot())
	local down, before
	askWell:SetScript("OnShow", function(self)
		self:RegisterEvent("GLOBAL_MOUSE_DOWN")
		self:RegisterEvent("GLOBAL_MOUSE_UP")
		focusAsk()
	end)
	askWell:SetScript("OnHide", function(self)
		down, before = nil, nil
		self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
		self:UnregisterEvent("GLOBAL_MOUSE_UP")
		if box:HasFocus() then box:ClearFocus() end
	end)
	askWell:SetScript("OnEvent", function(self, event, button)
		if event == "PLAYER_REGEN_DISABLED" then
			inCombat = true
			down, before = nil, nil
			if box and box:HasFocus() then box:ClearFocus() end
			return
		elseif event == "PLAYER_REGEN_ENABLED" then
			inCombat = false
			return
		end
		if button ~= "LeftButton" then return end
		local hit = WC.Mouse() and GetMouseFoci()[1]
		if event == "GLOBAL_MOUSE_DOWN" then
			down = not IsModifierKeyDown() and not WC.ConvMenu.Open() and writingSurface(hit) and hit or nil
			before = down and GetCurrentKeyBoardFocus()
			if not down and hit ~= box and box:HasFocus() and not IsModifierKeyDown() then box:ClearFocus() end
		else
			if down and down == hit then focusAsk(before) end
			down, before = nil, nil
		end
	end)
	askWell:RegisterEvent("PLAYER_REGEN_DISABLED")
	askWell:RegisterEvent("PLAYER_REGEN_ENABLED")
	-- the foot as tall as what it holds: the legend, or with the mouse the Chat tab's badge and meters (the
	-- other tabs' foot MOUSE_FOOT tall); the transcript down to it, or to the Ask line over it.
	-- foot is a texture and askWell/chatWell are unprotected frames, so this runs in combat too.
	function frame.placeRoom()
		local mouse, chat = WC.Mouse(), (frame.currentTab or 1) == 1
		badge:EnableMouse(mouse)
		foot:SetHeight(mouse and not chat and MOUSE_FOOT or FOOT)
		askWell:SetShown(mouse and chat)
		askLine:Fit()
		-- Lay out at the final width only. A temporary full-width transcript
		-- can shrink its scroll range past the line the reader is on.
		if frame.chatWell and WC.Panel then
			WC.Panel.PlaceRoom(frame)
		else
			chatWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", 0, mouse and ASK_H or 0)
		end
	end

	local requestBox = WC.Module("RequestBox")
	requestBox:On("INPUT_MODE", function()
		-- the keyboard given back at once as the mouse goes (a mouse preview ending, Engine.lua),
		-- whether or not the Ask line's hiding must wait out a fight
		if not WC.Mouse() and box and box:HasFocus() then box:ClearFocus() end
		frame.placeRoom()
	end)
	requestBox:On("COMPANION_HEARD", function()
		for _, each in pairs(editors) do each.paintHint() end
	end)
	local column, up, down = chatInsides(chatWell, messages)
	for _, part in ipairs({ column, up, down }) do table.insert(frame.chatParts, part) end
	frame.placeRoom()

	-- the d-pad scrolls the chat (WindowKeys.lua): the arrows are the mouse's
	WC.MarkIgnored(up)
	WC.MarkIgnored(down)
	WC.Companion.ConvList(frame, well, WowCompanion_ViewSlot())

	-- each message's own panel (Jobs.lua) docks at the bottom of the chat
	frame.chatWell = chatWell
	frame.footRule = footRule
	frame.askWell = askWell

	-- The page's room, where the chat is, for the other tabs: from the header's rule to the foot's,
	-- border to border. Each page is the room (never clipped: SetClipsChildren here hid every page,
	-- docs/game-code-rules.md), so its panels' own padding is every margin.
	local room = CreateFrame("Frame", nil, frame)
	room:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
	room:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	room:Hide()
	local function place(p)
		p:SetParent(room)
		-- a new parent gives its children their levels again
		p.host.head:SetFrameLevel(over)
		p:ClearAllPoints()
		p:SetAllPoints()
	end
	place(pages[2])
	-- Each rule's shadow into the room (the player: header and foot at one depth, their gold rules what
	-- marks each band from the content), the same at both: Blizzard's ShadowOverlay, SHADE tall at
	-- SHADE_A, under the header's rule and, turned over, over the foot's; over the content (the pages'
	-- and the chat's), under the pages' vines (WC.Style.OVER_SHADE)
	local SHADE, SHADE_A = 12, 0.7
	local shadows = CreateFrame("Frame", nil, frame)
	shadows:SetAllPoints()
	shadows:SetFrameLevel(math.max(room:GetFrameLevel(), chatWell:GetFrameLevel()) + 20)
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


	-- The tabs: the idle ones slate plaques behind the window's top rim, apart
	-- from the chat (its stone is shaded to sit back and scrolls, so no tab
	-- can join it); the chosen one the rim itself
	-- rising round the header band, its name lit. Each tab is at the window's own level, so its
	-- border (the NineSlice, a level up) covers the plaques' feet; the chosen
	-- tab's art is on the NineSlice, over its rim, and every name over that. PanelTemplates_SetNumTabs
	-- then sets the controller's focus glow a level under the first tab
	-- (SharedUIPanelTemplates.lua), as on Blizzard's tabbed windows: the glow
	-- runs round the rim and the chosen tab as one outline (FocusArt.lua), and
	-- the plaques stand in front of it. It draws nothing inside that outline,
	-- so lying under the window hides none of it.
	local names, tabCombat = {}, {}
	local DIM_TAB = WC.Style.DIM_ALPHA or 0.45
	function frame.TabCombat(id) return tabCombat[id] == true end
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
	-- the tabs' names, a level over the NineSlice: the chosen tab's art there
	-- covered its name (2026-12-02)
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
		-- placed and sized by layTabs, as is its chosen art below: shown when chosen, never
		-- re-anchored then (SelectTab runs in combat too)
		tab.joined = {}
		for _, c in ipairs(CHOSEN) do
			local t = (frame.NineSlice or frame):CreateTexture(nil, "OVERLAY")
			t:SetTexture(c)
			t:SetHeight(JOIN_H)
			tab.joined[#tab.joined + 1] = t
		end
		-- under the mouse, the idle plaque added over itself and its name lit, as Blizzard's tabs
		-- light (the chosen tab and combat-blocked tabs are inert, so never lit)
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
		if i == 1 then WC.Window.KeyGlyph(tab, "PADLSHOULDER"):SetPoint("RIGHT", tab, "LEFT", -KEY_GAP, 0) end
		tab.keyNext = WC.Window.KeyGlyph(tab, "PADRSHOULDER")
		tab.keyNext:SetPoint("LEFT", tab, "RIGHT", KEY_GAP, 0)
		if i == 1 then
			tab:HookScript("OnMouseDown", function(self, button)
				self.askFrom = nil
				if button == "LeftButton" and WC.Mouse() and not IsModifierKeyDown() and not WC.ConvMenu.Open() then
					self.askFrom = GetCurrentKeyBoardFocus()
				end
			end)
		end
		tab:SetScript("OnClick", function(self)
			local id = self:GetID()
			if frame.TabAvailable(id) then
				frame.SelectTab(id)
				if id == 1 then focusAsk(self.askFrom) end
			end
			self.askFrom = nil
		end)
		tab:SetFrameLevel(frame:GetFrameLevel())
		WC.MarkIgnored(tab)
		PanelTemplates_SetNumTabs(frame, i)
		return i
	end
	-- each tab's width and its plaque's and chosen art's (the run between the chosen joins
	-- stretched), the names drawn smaller where one would not fit: out of a fight, at each tab added
	-- and each change of the window's width
	local function layTabs()
		if InCombatLockdown() then return WC.AfterCombat(layTabs) end
		local tabs = frame.Tabs or {}
		local widths = {}
		for i, tab in ipairs(tabs) do
			if tab.Text.SetTextScale then tab.Text:SetTextScale(1) end
			widths[i] = tab.Text:GetStringWidth() or 0
		end
		local lay = tabLay(frame:GetWidth(), widths, pixel(frame))
		-- one size for every name: where any would not fit at Body, all are Small (or as much
		-- smaller as the longest needs); one name drawn smaller than its neighbours was a size of its own
		local scale = 1
		for i in ipairs(tabs) do scale = math.min(scale, lay.tabs[i].scale) end
		if scale < 1 then scale = math.min(scale, WC.Style.SIZE.caption / WC.Style.SIZE.row) end
		for i, tab in ipairs(tabs) do
			local fit = lay.tabs[i]
			tab:SetSize(fit.w, TAB_H)
			-- every tab placed here, a whole gap from the last (PanelTemplates_AnchorTabs' 3 is not
			-- whole pixels at every scale)
			tab:ClearAllPoints()
			if i == 1 then tab:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", lay.x, 0)
			else tab:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", lay.gap, 0) end
			tab.plaque:ClearAllPoints()
			tab.plaque:SetPoint("TOPLEFT", tab, "BOTTOMLEFT", -lay.half, PLAQUE_UP)
			tab.plaque:SetSize(lay.plaque, PLAQUE_H)
			-- the chosen art's columns, each on the one before's right edge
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
	frame.LayTabs = layTabs
	-- every tab's label from names, the one ordered truth for labels, pages and the lit index
	local function relabel()
		for i, tab in ipairs(frame.Tabs or {}) do tab.Text:SetText(names[i]) end
	end
	frame:HookScript("OnSizeChanged", function() layTabs() end)
	for idx, name in ipairs(TAB_NAMES) do makeTab(name, idx == 1) end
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
		local combat = opts and opts.combat == true or false
		local i
		for at, n in ipairs(names) do if n == name then i = at end end
		if i then
			pages[i]:Hide()
			tabCombat[i] = combat
		else
			i = makeTab(name, combat)
			if not i then return end
			-- Settings stays last: the new name and page go before it, the buttons (alike and
			-- placed in order) stay, and every label is written again from names
			local s = i - 1
			pages[i] = pages[s]
			names[i], names[s] = names[s], name
			tabCombat[i], tabCombat[s] = tabCombat[s], combat
			relabel()
			if frame.currentTab == s then frame.currentTab = i end
			i = s
		end
		pages[i] = page()
		place(pages[i])
		local ok, err = pcall(fill, pages[i])
		if not ok then pages[i].failed = tostring(err) end
		layTabs()
		-- the new tab drawn as chosen or not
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
			-- every tab's name on one line, the chosen one's too (its face is taller: its name
			-- stays on the row's baseline)
			tab.Text:SetPoint("CENTER", tab, "CENTER", 0, WC.Style.Line(WC.Style.SIZE.row))
			tab.keyNext:SetShown(i == #frame.Tabs)
		end
		WC.FocusArt.Dress(frame, frame.Tabs[id].plaque)
		local chat = id == 1
		if chat then
			messages.scroll:SetShown(true)
			for _, part in ipairs(frame.chatParts or {}) do part:SetShown(true) end
			for i, p in pairs(pages) do
				if i ~= id then p:SetShown(false) end
			end
			room:SetShown(false)
		else
			room:SetShown(true)
			if pages[id] then pages[id]:SetShown(true) end
			messages.scroll:SetShown(false)
			for _, part in ipairs(frame.chatParts or {}) do part:SetShown(false) end
			for i, p in pairs(pages) do
				if i ~= id then p:SetShown(false) end
			end
		end
		frame.placeRoom()
		if not InCombatLockdown() and frame.SetAttribute then
			local combatTabs, combatIdx = 0, 1
			for i = 1, #names do
				if tabCombat[i] then
					combatTabs = combatTabs + 1
					if i == id then combatIdx = combatTabs end
				end
			end
			frame:SetAttribute("combatTabs", combatTabs)
			frame:SetAttribute("combatIdx", combatIdx)
			frame:SetAttribute("onChat", chat)
		end
		if WC.Panel and WC.Panel.OnTab then WC.Panel.OnTab(frame, id) end
		WC.Window.RefreshPage(frame)
		WC.Window.AimPage(frame)
	end
	frame.pages = pages
	-- Container-level invariant: every direct non-stop child of frame is MarkIgnored so
	-- WCWindowStop is the sole focusable descendant of WowCompanionLog by construction.
	WC.MarkIgnored(band)
	WC.MarkIgnored(chatWell)
	WC.MarkIgnored(askWell)
	WC.MarkIgnored(room)
	for _, child in ipairs({ frame:GetChildren() }) do
		if child ~= frame.windowStop and child ~= frame.FrameGlow then
			WC.MarkIgnored(child)
		end
	end
	layTabs()
	K.canShowTab = function(name)
		for i, n in ipairs(names) do
			if n == name then return frame.TabAvailable(i) end
		end
		return false
	end
	K.showTab = function(name)
		for i, n in ipairs(names) do
			if n == name and frame.TabAvailable(i) then
				frame.SelectTab(i)
				return true
			end
		end
		return false
	end
	frame.SelectTab(1)
end

-- The conversation window. Chat lines scroll away and cannot be scrolled back
-- through, so replies live in their own frame and in SavedVariables, which is what
-- makes history survive a /reload.
--
-- Deliberately not registered in UISpecialFrames: Escape handling is where the
-- gamepad taint lives, and this frame has a close button instead.
local function buildLog()
	-- One panel, Blizzard's ButtonFrameTemplate, as the macro frame is built
	-- (its background, title and close button; the border, title bar and the
	-- close button's art are ours, dress below), with the tabs rising from
	-- under its top rim (docs/proposals/companion-tabs.md).
	-- Protected, on Blizzard's gamepad dialog, so the controller keeps it in a
	-- fight: secure code shows and hides it then (WindowKeys.lua), and the
	-- template tells the controls manager on every show and hide (measured
	-- 2026-11-26, docs/history.md). CreateFrame throws on a template this build
	-- lacks, and an ugly window beats an addon that fails to load.
	local made, frame = pcall(CreateFrame, "Frame", "WowCompanionLog", UIParent,
		"ButtonFrameTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
	if not made or not frame then frame = CreateFrame("Frame", "WowCompanionLog", UIParent) end
	frame:SetSize(560, 340)
	-- top left, where Blizzard docks its own left panels (the character sheet,
	-- the spellbook); the panel manager places it there on every open
	frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	frame:SetFrameStrata("DIALOG")
	-- every layer of ours over Blizzard's timer bars, which share this strata at levels 1 and 2
	-- (TimerTracker, a battleground's countdown at the screen's top: measured, ours began at 1 and
	-- the window's rim is the template's 500, so the bar showed over our pages and under our band,
	-- cut in two; the player, 2026-12-05). Whole, it is under the window where they overlap.
	frame:SetFrameLevel(LEVEL)
	-- on screen with its tabs, the chosen one standing this far over the top
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, 0, RISE, 0)
	frame:Hide()
	WC.Style.NoPortrait(frame)
	-- our room takes the template's inset's place
	if frame.Inset then frame.Inset:Hide() end
	-- no title: the band says each page's own header
	if frame.SetTitle then frame:SetTitle("") end
	-- our border and band over the template's, on the frame's bounds
	dress(frame)
	-- The panel's body: the chat's slate, darker, so the window is one stone
	-- trimmed in bronze; to the rim's inner edge on every side (the template
	-- set it 7 in on the left for Blizzard's wider border, which left a strip
	-- of the world showing between our rim and the panel).
	if frame.Bg then
		WC.Style.Stone(frame.Bg, "you", 0.72)
		frame.Bg:ClearAllPoints()
		frame.Bg:SetPoint("TOPLEFT", RIM, -RIM)
		frame.Bg:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	end
	-- the template's title bar across the band, under the header's words: the drag handle
	local bar = frame.TitleContainer
	if bar then
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", frame, "TOPLEFT", RIM, -RIM)
		bar:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -(RIM + 2 * CLOSE_PAD + CLOSE), -BAND)
		-- under them in level too: the template keeps it high over the window (529 for the header's 521,
		-- read live), and it took every click meant for a header's back arrow and crumbs (the player, with
		-- the mouse, 2026-12-06)
		bar:SetFrameLevel((frame.NineSlice or frame):GetFrameLevel())
	end
	local least, own
	-- Single permanent protected 1x1 focus stop for the entire Companion window across every
	-- tab (Chat, Panel, Compendium, Errands, Counter, Settings). Anchored once at build time to
	-- an unprotected marker frame so every tab moves the cursor anchor freely in combat too.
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
	WC.SetCursorAnchor(windowStop, 0, cursorAnchor)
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
		-- Single always-shown secure close button: hides the window cleanly both out of combat
		-- (WC.HidePanel already calls plain frame:Hide()) and during combat lockdown, without
		-- a [combat] visibility driver or a CloseButton Hide-hook workaround.
		WC.AfterCombat(function()
			local mouseClose = _G.WCWindowMouseClose
			if not mouseClose then
				local cMade, made = pcall(WC.ChildFrame, "Button", frame, true, "WCWindowMouseClose",
					"SecureHandlerClickTemplate")
				if cMade then mouseClose = made end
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
	-- the title bar is the drag handle, so a drag inside the transcript stays free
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
			-- dropped on whole pixels, as the tabs are laid (a half-pixel window seams their art)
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

	local messages = newTranscript(frame)
	frame.messages = messages

	-- 1.60.1 added a SmartNavigation API for exactly this: an addon can mark its own
	-- frames focusable by the gamepad cursor, so the window is reachable on a
	-- controller instead of needing a mouse.
	frame.opening = 0
	frame:HookScript("OnShow", function()
		if frame.GetAttribute and frame:GetAttribute("refocusing") then return end
		frame.opening = frame.opening + 1
		local p = frame.pages and frame.pages[frame.currentTab or 1]
		if p and p.pad and p.pad.isSettings and not WC.Mouse() then
			WC.SettingsPage.PadFocus(p.host)
		end
		if WC.Panel and WC.Panel.OnWindowShow then WC.Panel.OnWindowShow(frame) end
	end)
	WC.MarkFocusable(frame)
	-- A real UI panel, so the controller's focus-cycle button reaches it like any
	-- of the game's own windows: that cycle walks the panels FrameControlsManager
	-- was told about, and ShowUIPanel is what tells it.
	-- However it goes away, the gamepad template's OnHide tells the manager
	-- (FrameHidden), or its catcher bindings would keep the bars dead.
	if UIPanelWindows then
		UIPanelWindows["WowCompanionLog"] = {
			area = "left",
			pushable = 1, -- another left panel opening pushes it right, as Blizzard's do
			whileDead = 1,
			allowOtherPanels = 1,
		}
	end
	-- The transcript is text, no buttons: without this flag a right-stick
	-- scroll goes looking for a button inside it, finds none, and leaves the
	-- cursor drawn on the close button while nothing was selected
	-- (UpdateScrollSelection). Set once; a tick later, once buildTabs below has
	-- set frame.messages. (Not handed to SmartNavigation as a scroll frame: that
	-- gives it the right stick and takes the camera away.)
	C_Timer.After(0, function()
		if frame.messages then WC.MarkTextScroll(frame.messages.scroll) end
	end)
	frame:SetResizable(true)
	if frame.SetResizeBounds then
		frame:SetResizeBounds(320, 180)
	end
	local grip = CreateFrame("Button", nil, frame)
	frame.grip = grip
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	-- Blizzard's only corner grip is the chat frame's 16px file, blurry when
	-- scaled; this draws its three diagonal ridges as lines (crisp at any scale),
	-- cut into the panel: each groove is a dark line with a faint light lip on its
	-- lower-right side, as if lit from the top left. A touch lighter on hover.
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
	-- A mouse drags it; the controller can only click it, so a
	-- click that did not resize steps through three sizes. A drag
	-- also ends in a click, which is why the size at mouse-down is compared.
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
	-- The corner grip steps the size for now; the Settings row sets the
	-- default the window opens at, kept in WowCompanionAgentDB.windowSize
	-- (medium unless the player picks otherwise).
	-- a protected window: moved and sized out of a fight only
	-- At least this large while something asks (the auction house, the mailbox: ours lies over Blizzard's unseen
	-- frame, so the mouse never reaches it; WowCompanion_Bags' StandIn.lua): frame.AtLeast(w, h)
	-- in UIParent's units, frame.AtLeast() gives the player's own size back. A size the player picks
	-- meanwhile is theirs to go back to.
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
		-- grow from the top-left corner, so the window stays where it is
		local left, top = frame:GetLeft(), frame:GetTop()
		-- never taller than the screen below its top (the large size runs off the bottom)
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
	-- The whole window, text and all, at its own scale (readable on a TV); the rest of the interface keeps its own.
	function frame.SetWindowScale(k)
		if InCombatLockdown() then return end
		WowCompanionAgentDB.windowScale = k ~= 1 and k or nil
		frame:SetScale(k)
		cover()
		if WC.Panel and WC.Panel.PlaceRoom then WC.Panel.PlaceRoom(frame) end
	end
	frame:SetScale(WowCompanionAgentDB.windowScale or 1)
	function frame.SetDefaultSize(index)
		WowCompanionAgentDB.windowSize = index
		applySize(index)
	end
	applySize(WowCompanionAgentDB.windowSize or 2)

	buildTabs(frame, messages)
	WC.Window.FightReady(frame)
	if WC.Panel and WC.Panel.Prepare then WC.Panel.Prepare(frame) end
	return frame
end


WC.Window = WC.Window or {}
WC.Window.buildLog = buildLog
-- the middle of the foot's slate, for the legend (Jobs.lua)
WC.Window.FOOT_MID = RIM + FOOT / 2
WC.Window.FOOT_PAD = RIM + 6
