-- WowCompanion_Agent: the Companion window and its tabs: Chat, then the tools' tabs (other
-- addons add theirs with WC.Companion.AddTab), Settings last showing Core's page, Status its
-- last section. One shape for every tab (below): the header in the slate band the chosen tab
-- joins (no window title; the Chat tab's conversations in it, ConvList.lua; each other page's
-- own words in its p.host.head), the one well under it, and under the well the one legend
-- every tab's keys go to (Jobs.lua, in one order). With the keyboard and mouse, the request
-- box under the chat: Enter draws `ask <conversation> <words>` on the strip, which the
-- companion begins as it does a heard clip's words.
-- What this file needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Window.

-- The faded window (WindowKeys.lua fade) is one layer of stone: the stones stacked over the backing (WC.FadeStacked registers them), hidden while faded
local stacked, flat = {}, false
function WC.FadeStacked(tex)
	stacked[#stacked + 1] = tex
	tex:SetAlpha(flat and 0 or 1)
	return tex
end
function WC.WindowFlat(on)
	if on == flat then return end
	flat = on
	for _, tex in ipairs(stacked) do tex:SetAlpha(on and 0 or 1) end
end

local effectiveModules = WC.Companion.modules
local function newTranscript(...) return WC.Transcript.newTranscript(...) end

-- Tabs on the top edge, slate plaques rising from under the window's top rim
-- (PanelTopTabButtonTemplate, PanelTemplates_SetTab, as the macro frame's).
-- L1 and R1 change them (WindowKeys.lua). The tabs: Chat, one per loaded addon that adds its page
-- (WC.Companion.AddTab), so a disabled addon has no tab, and Settings always last (the visual critique,
-- 2026-12-04: the tools between the conversation and the settings).
local TAB_NAMES = { "Chat", "Settings" }
local added = {} -- { name, fill } from other addons, in the order they came
local addTab -- set once the window is built
-- name: the tab's label; fill(page): called once with the page's frame
function WC.Companion.AddTab(name, fill)
	if addTab then return addTab(name, fill) end
	added[#added + 1] = { name = name, fill = fill }
end
-- The window's tabs by name, and links between them (the window design, section 1: a tool's row
-- naming a thing opens the thing's Compendium page with the tool beneath it). A tab that shows pages
-- registers what it opens: WC.Companion.Opens(kind, fn(arg, from), can(arg) -> whether it can open
-- now: a place that cannot be stood in now, as the Counter's Buy away from the house, is never a door
-- elsewhere: pressed, it opened and left at once, the link "did nothing", 2026-12-09);
-- WC.Companion.Open(kind, arg, from) asks it (nil when it cannot open now or nothing opens that kind:
-- the addon is not loaded); WC.Companion.CanOpen(kind, arg).
-- from = { key, tab, trail = { crumbs }, back = fn }: the place the link came from, back puts it again.
-- WC.Companion.ShowTab(name) chooses a tab by its name (out of a fight: tabs change only then).
local openers = {}
function WC.Companion.Opens(kind, fn, can) openers[kind] = { fn = fn, can = can } end
function WC.Companion.CanOpen(kind, arg)
	local o = openers[kind]
	return o ~= nil and (o.can == nil or o.can(arg) == true)
end
function WC.Companion.Open(kind, arg, from)
	if WC.Companion.CanOpen(kind, arg) then return openers[kind].fn(arg, from) end
end
local showTab -- set once the window is built
function WC.Companion.ShowTab(name)
	if showTab and not InCombatLockdown() then return showTab(name) end
end
-- Status, the settings page's last section: what is running and the problems, as facts
-- read fresh while the page is shown (SettingsPage.lua), a short colour-blind-safe word
-- for good or bad and grey detail (WC.Style.GOOD...)
do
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
-- own words in its p.host.head; the close button at its right end), under the band's rule the one
-- well, GAP inside the rim's inner edge, its foot leaving room for the legend's strip (FOOT,
-- Jobs.lua: every page's keys; with the mouse only the Chat tab's, its meters).
-- tools/make_frame_art.py draws the window at these numbers to check them.
local LEVEL = 20 -- the window's own frame level in its strata (over Blizzard's timer bars: below)
local RIM, TOP = 6, 39.4 -- the rim's width; the top pieces' height (the band and its rule)
local BAND = 34 -- the band's foot, where the art's rule begins (28 inside the rim: a title's
-- ascenders and descenders Style.CLEAR from its edges)
local GAP = 7
-- RULE_FOOT: the band's rule's foot; FOOT: the legend's strip under the well, a prompt's glyph as
-- drawn (Style.LEGEND's 18) and its Body words with at least Style.CLEAR over and under them (at 20
-- with 24 glyphs every tab's stood over the well's border and the rim; at 40 the strip was fat; at
-- 28 with Small words it looked odd beside everything TV-sized, the player, 2026-12-05;
-- tools/test_tabs.py holds the clearance)
local RULE_FOOT, FOOT = 37, 32
local WELL_TOP = RULE_FOOT + GAP
-- how tall the foot's gold rule stands over it in the page frame's look (Window's buildTabs): the
-- header's rule turned over in the band's looks, none as built, where the foot's light draws its edge,
-- or under the old foot
local NO_FOOT_RULE = { ["As now"] = true, ["Band, raised foot, no rule"] = true, ["Band, old foot"] = true }
local function footRuleH()
	return NO_FOOT_RULE[WC.Style.FRAME_LOOKS[WC.Style.FrameLook()]] and 0 or RULE_FOOT - BAND
end

-- The window's foot, with the keyboard and mouse: what the window offers to
-- press (the companion's offered press, WindowKeys.lua's foot) hangs below its bottom rim
-- on a drawer of the window's own make (tools/make_foot_art.py, Foot-*): the
-- rim runs on straight across it, the drawer's own rim bends up into it at
-- each side, inside it the header band's dark slate. Shown only while there is
-- something to press. Three pieces, each anchored to the next (placed apart, a
-- pixel column fell between): the joins reach FOOT_SIDE outside the drawer's
-- sides and FOOT_INNER inside them, and each runs from the rim's inner edge
-- (RIM over the window's bottom) to the drawer's foot, FOOT_DEPTH under it.
local FOOT_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Foot-%s-4]]
local FOOT_DEPTH, FOOT_SIDE, FOOT_INNER = 44, 9, 11
local FOOT_H = RIM + FOOT_DEPTH + 0.5 -- the art's height
-- the drawer's right side FOOT_RIGHT in from the window's, its buttons (ours: Style.ButtonLook,
-- 28 tall in a band of 38: 5 clear over and under, the room its glow under the pointer takes) FOOT_MARGIN in from its sides, FOOT_GAP apart
local FOOT_RIGHT, FOOT_MARGIN, FOOT_GAP = 30, RIM + 8, 10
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
	local f = CreateFont(name)
	-- the window's first navigation: the Body face
	f:CopyFontObject(_G[WC.Style.FONT.row])
	f:SetTextColor(unpack(colour))
	return f
end
local TAB_FONT = nameFont("WowCompanionTabFont", NAME)
local TAB_FONT_HL = nameFont("WowCompanionTabFontHighlight", NAME_HL)
local TAB_FONT_LIT = nameFont("WowCompanionTabFontChosen", NAME_LIT)
local INSET = 4 -- the wells' border, as wide as its art
-- every well's floor (its stone) starts WC.Style.FLOOR in; started at INSET,
-- the border's fade lay on the dark panel and drew a dark line along the
-- wells' inner edge (measured, 2026-11-12)
local FLOOR = WC.Style.FLOOR
local CLOSE, CLOSE_PAD = 14, 3 -- the close button, inside the band, CLOSE_PAD from the rim

-- Our own frame art (tools/make_frame_art.py) on an owner's NineSlice pieces,
-- on the owner's bounds: every piece rim wide, the top corners and edge top
-- tall, so a corner and the edge beside it share their pixels on screen.
local ART = [[Interface\AddOns\WowCompanion_Agent\Art\%s-%s-25]]
local function dress(owner, art, rim, top)
	local slice = owner.NineSlice
	if not slice then return end
	local p = {}
	for _, name in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
		"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do
		local t = slice[name]
		if not t then return end
		t:SetTexture(ART:format(art, name))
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
	p.TopLeftCorner:SetSize(rim, top)
	p.TopRightCorner:SetSize(rim, top)
	p.BottomLeftCorner:SetSize(rim, rim)
	p.BottomRightCorner:SetSize(rim, rim)
	p.TopEdge:SetPoint("TOPLEFT", p.TopLeftCorner, "TOPRIGHT")
	p.TopEdge:SetPoint("BOTTOMRIGHT", p.TopRightCorner, "BOTTOMLEFT")
	p.BottomEdge:SetPoint("TOPLEFT", p.BottomLeftCorner, "TOPRIGHT")
	p.BottomEdge:SetPoint("BOTTOMRIGHT", p.BottomRightCorner, "BOTTOMLEFT")
	p.LeftEdge:SetPoint("TOPLEFT", p.TopLeftCorner, "BOTTOMLEFT")
	p.LeftEdge:SetPoint("BOTTOMRIGHT", p.BottomLeftCorner, "TOPRIGHT")
	p.RightEdge:SetPoint("TOPLEFT", p.TopRightCorner, "BOTTOMLEFT")
	p.RightEdge:SetPoint("BOTTOMRIGHT", p.BottomRightCorner, "TOPRIGHT")
end

-- A well: Blizzard's inset in our art. CreateFrame throws on a template this
-- build lacks, and a bare frame beats a window that fails to build.
local function inset(parent)
	local made, well = pcall(CreateFrame, "Frame", nil, parent, "InsetFrameTemplate")
	if not made or not well then well = CreateFrame("Frame", nil, parent) end
	dress(well, "Inset", INSET, INSET)
	return well
end

-- The chat well's insides (docs/ui-layout.md): inside the inset's border
-- (EDGE, its whole carved wall: the text clips there and never scrolls across
-- the wall) the transcript fills the well, and the scroll bar (Core's
-- ScrollBar.lua) stands over its right end, so each turn's stone runs on behind
-- the bar to the edge. Returns the bar's column, its arrows, the top shadow, the floor and the
-- shadow's textures (the page frame's looks lay the floor and hide the shadow).
local function chatInsides(chatWell, messages)
	local EDGE = INSET
	local level = chatWell:GetFrameLevel()
	-- the floor under the wall's foot, where the turns' stone (from EDGE) does
	-- not reach: the darker slate, as the player's turns are
	local floor = chatWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(floor, "you")
	WC.FadeStacked(floor)
	floor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	floor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	messages.scroll:ClearAllPoints()
	messages.scroll:SetPoint("TOPLEFT", chatWell, "TOPLEFT", EDGE, -EDGE)
	messages.scroll:SetPoint("BOTTOMRIGHT", chatWell, "BOTTOMRIGHT", -EDGE, EDGE)
	messages.scroll:SetFrameLevel(level + 1)
	messages.content:SetFrameLevel(level + 2)
	local column, up, down = WC.ScrollBar.Build(chatWell, messages.scroll, EDGE, level)
	-- A shadow cast down from the chat well's top edge, under the band's rule, so the
	-- well reads as sunk into the panel: Blizzard's own ShadowOverlay-Top
	-- (SharedUIPanelTemplates.xml:195), above the scrolling text and its
	-- dividers so they slide under it. It covers the turns only, fading out
	-- sideways as it nears the bar, so the bar stands above the chat, unshaded,
	-- with no edge where the shadow stops.
	local FADE = 48
	local lip = CreateFrame("Frame", nil, chatWell)
	lip:SetPoint("TOPLEFT", chatWell, "TOPLEFT", INSET, -INSET)
	lip:SetPoint("TOPRIGHT", column, "TOPLEFT", -6, 0)
	lip:SetHeight(24)
	lip:SetFrameLevel(level + 5)
	local shade = lip:CreateTexture(nil, "OVERLAY")
	shade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	shade:SetPoint("TOPLEFT")
	shade:SetPoint("BOTTOMRIGHT", -FADE, 0)
	local fade = lip:CreateTexture(nil, "OVERLAY")
	fade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	fade:SetPoint("TOPLEFT", shade, "TOPRIGHT")
	fade:SetPoint("BOTTOMRIGHT")
	fade:SetGradient("HORIZONTAL", CreateColor(1, 1, 1, 1), CreateColor(1, 1, 1, 0))
	return column, up, down, lip, floor, { shade, fade }
end

local function buildTabs(frame, messages)
	local pages = {}
	-- the header band: the slate band inside the rim's top, from the rim to the close button
	local band = CreateFrame("Frame", nil, frame)
	-- (the slate itself, the rim's foot to the rule: on a capture at the player's scale its 60 px,
	-- so this frame's middle is the band's, the close button's too)
	band:SetPoint("TOPLEFT", RIM, -RIM)
	band:SetPoint("TOPRIGHT", -(RIM + 2 * CLOSE_PAD + CLOSE), -RIM)
	band:SetHeight(WC.Style.HEAD_H)
	-- the band's art is the border's (the NineSlice, a level over the window): the header's words
	-- stand a level over that, or the slate covers them
	local over = (frame.NineSlice or frame):GetFrameLevel() + 1
	band:SetFrameLevel(over)
	-- every page but Chat stands in the page well (placed below, once the wells exist), its
	-- header's words in a frame of its own over the band: p.host.head
	local function page()
		local p = CreateFrame("Frame", nil, frame)
		p:Hide()
		p.host = { head = CreateFrame("Frame", nil, p) }
		p.host.head:SetAllPoints(band)
		p.host.head:SetFrameLevel(over)
		return p
	end
	pages[2] = page()
	-- Settings' header: the shared service indicators at the left, then the section the cursor is in
	-- (SettingsPage.lua says it), "Settings" at rest (the player, 2026-12-05: fine there), where a
	-- tool's page names its place; at its right, as a tool's state, whether the companion is heard from
	local settingsHead = pages[2].host.head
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
	pages[2].headIndicators, pages[2].headTitle, pages[2].headState = settingsInd, settingsTitle, settingsState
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

	-- Settings: Core's page (SettingsPage.lua), shown in this tab; the
	-- window's own rows are added here. It is the last tab: a tab added takes its place and it moves on
	pages[2]:SetScript("OnShow", function(self) WC.SettingsPage.ShowIn(self) end)
	-- its keys in the window's legend, as every page's: circle closes (the window's close button
	-- with the mouse; a row's own left and right are said there while the cursor is on it, WC.RowPrompt)
	pages[2].pad = { prompts = function() return { { "PAD2", "Close" } } end }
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
	WC.SettingsPage.Add({ kind = "button", section = "Clean up", order = 90, label = "Clear chat", button = "Clear",
		text = "Empty the chat of the conversation in view. The agent remembers it all, and the other conversations' chats stay.",
		onClick = function() WC.Companion.clear() end })

	-- The conversations, the Chat tab's header: a strip in the band (ConvList.lua).
	local well = CreateFrame("Frame", nil, band)
	well:SetAllPoints()
	frame.chatParts = frame.chatParts or {}
	table.insert(frame.chatParts, well)
	-- Equal rails make percentages comparable; 3 * 84 + 2 * 8 fits the footer.
	local meters = CreateFrame("Frame", nil, frame)
	meters:SetPoint("LEFT", frame, "BOTTOMLEFT", WC.Style.HEAD_PAD + 6,
		WC.Window.FOOT_MID + WC.Style.Line(WC.Style.SIZE.row))
	meters:SetSize(1, 20)
	table.insert(frame.chatParts, meters)
	frame.usageMeters = meters
	local bars = {}
	local width, gap = 84, 8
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
	for i, label in ipairs({ "Ctx", "5h", "Week" }) do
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
	function meters:Paint(context, five, week, tokens, window, fiveReset, weekReset, estimated)
		if self.context == context and self.five == five and self.week == week and self.tokens == tokens
			and self.window == window and bars[2].reset == fiveReset and bars[3].reset == weekReset and self.estimated == estimated then return end
		self.tokens, self.window, bars[2].reset, bars[3].reset, self.estimated = tokens, window, fiveReset, weekReset, estimated
		self.context, self.five, self.week = context, five, week
		local x = 0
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
		self:SetWidth(math.max(1, x - gap))
	end
	-- The transcript sits in a well of its own under them, with its scroll
	-- arrows inside it; the raised frame around them keeps only the waiting line.
	local chatWell = inset(frame)
	table.insert(frame.chatParts, chatWell)
	-- with the mouse, a right click on the chat opens its menu, as triangle does
	-- (the window under it takes the mouse already, so this takes nothing new)
	chatWell:EnableMouse(true)
	chatWell:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then WC.Window.Menu() end end)
	-- One Ask well; each conversation owns its native draft, caret and history.
	local ASK_H = 28
	local askWell = inset(frame)
	askWell:SetHeight(ASK_H)
	local askFloor = askWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(askFloor, "you")
	WC.FadeStacked(askFloor)
	askFloor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	askFloor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	local editors, box = {}, nil
	local function editor(slot)
		local box = WC.ChildFrame("EditBox", askWell, true)
		box:SetPoint("TOPLEFT", INSET + 6, -INSET)
		box:SetPoint("BOTTOMRIGHT", -(INSET + 6), INSET)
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
		local sending = {}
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
			self:AddHistoryLine(text)
			WowCompanion_Strip.Command(request, function(read)
				sending[request] = nil
				if read then
					if revision == sentRevision and strtrim(self:GetText()) == text then self:SetText("") end
					return
				end
				WC.Problem(("%s: the companion did not take your line: is it running on the PC? Check the draft in this conversation.")
					:format(WC.Conversations.Label(slot)))
			end)
		end)
		return box
	end
	-- A deliberate click in the conversation resumes typing on release, after
	-- other mouse handlers; leaving the box is never undone by a redraw.
	local function writingSurface(hit)
		if not hit then return end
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
		return inCombat or frame.inCombat or (InCombatLockdown and InCombatLockdown())
			or (UnitAffectingCombat and UnitAffectingCombat("player"))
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
	-- the chat well and, with the mouse, the Ask well under it, by the page frame's look (below): as built,
	-- wells GAP inside the rim and the band's rule, GAP apart; in the band's looks no wells, the transcript
	-- from the header's rule to the rim's gold border on both sides, down to the Ask line or the foot's
	-- rule, the Ask line straight under it, a hairline between (frame.chatLook paints their parts)
	local askLine = WC.Style.Hairline(askWell, "ARTWORK")
	askLine:SetColorTexture(WC.Style.BRONZE[1], WC.Style.BRONZE[2], WC.Style.BRONZE[3], WC.Style.CONTAINER_LINE)
	askLine:SetPoint("TOPLEFT")
	askLine:SetPoint("TOPRIGHT")
	function frame.placeAsk()
		WC.AfterCombat(function()
			local mouse = WC.Mouse()
			local well = WC.Style.FrameLook() == 1
			local side = well and RIM + GAP or RIM
			local foot = RIM + FOOT + footRuleH()
			askWell:SetShown(mouse and (frame.currentTab or 1) == 1)
			askWell:ClearAllPoints()
			askWell:SetPoint("BOTTOMLEFT", side, foot)
			askWell:SetPoint("BOTTOMRIGHT", -side, foot)
			askLine:SetShown(not well)
			askLine:Fit()
			chatWell:ClearAllPoints()
			chatWell:SetPoint("TOPLEFT", side, -(well and WELL_TOP or RULE_FOOT))
			chatWell:SetPoint("BOTTOMRIGHT", -side, foot + (mouse and ASK_H + (well and GAP or 0) or 0))
		end)
	end
	local requestBox = WC.Module("RequestBox")
	requestBox:On("INPUT_MODE", function()
		-- the keyboard given back at once as the mouse goes (a mouse preview ending, Engine.lua),
		-- whether or not the Ask well's hiding must wait out a fight
		if not WC.Mouse() and box and box:HasFocus() then box:ClearFocus() end
		frame.placeAsk()
	end)
	requestBox:On("COMPANION_HEARD", function()
		for _, each in pairs(editors) do each.paintHint() end
	end)
	local column, up, down, lip, chatFloor, lipShades = chatInsides(chatWell, messages)
	for _, part in ipairs({ column, up, down, lip }) do table.insert(frame.chatParts, part) end
	frame.placeAsk()
	-- the chat's parts by the page frame's look: as built its wells' walls, the floors FLOOR inside
	-- them and the top shadow; in the band's looks no wall and no shadow, the floors to their edges
	local chatWalls = {}
	for _, w in ipairs({ chatWell, askWell }) do
		if w.Bg then chatWalls[#chatWalls + 1] = w.Bg end
		for _, piece in pairs(w.NineSlice or {}) do
			if type(piece) == "table" and piece.GetObjectType and piece:GetObjectType() == "Texture" then chatWalls[#chatWalls + 1] = piece end
		end
	end
	-- as built the transcript and its bar stand EDGE inside the well's wall; with no wall, at its edges
	-- (EDGE of the floor round the turns was a frame of its own round the conversation)
	function frame.chatLook(well)
		local edge = well and INSET or 0
		messages.scroll:ClearAllPoints()
		messages.scroll:SetPoint("TOPLEFT", chatWell, "TOPLEFT", edge, -edge)
		messages.scroll:SetPoint("BOTTOMRIGHT", chatWell, "BOTTOMRIGHT", -edge, edge)
		column:ClearAllPoints()
		column:SetPoint("TOPRIGHT", -edge, -9)
		column:SetPoint("BOTTOMRIGHT", -edge, 12)
		for _, t in ipairs(chatWalls) do t:SetShown(well) end
		for _, t in ipairs(lipShades) do t:SetShown(well) end
		local inside = well and FLOOR or 0
		for _, f in ipairs({ chatFloor, askFloor }) do
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", inside, -inside)
			f:SetPoint("BOTTOMRIGHT", -inside, inside)
		end
		frame.placeAsk()
	end
	-- the d-pad scrolls the chat (WindowKeys.lua): the arrows are the mouse's
	WC.MarkIgnored(up)
	WC.MarkIgnored(down)
	-- the conversations in the band (ConvList.lua)
	WC.Companion.ConvList(frame, well)

	-- each message's own panel (Jobs.lua) docks at the bottom of the chat well
	frame.chatWell = chatWell

	-- The page frame's look, a trial the player picks from (WC.Style.FRAME_LOOKS, docs/looks.md
	-- 2026-12-09), on Settings' row below. 1 the page well as built: a well GAP inside the rim and under
	-- the band's rule, its carved wall, its stone, its top shadow, each page PAGE_X, PAGE_Y inside it.
	-- 2 no well (the player: "the footer to be the smooth we use for the header"; then "skip running
	-- flat along the sides, just have the gold border directly; and at the footer, have the gold bar we
	-- use below the header above it"): the page's panels run from the header's rule to the rim's gold
	-- border on both sides, and down to a foot that is the header turned over: the header's gold rule
	-- (Frame-TopEdge's rule rows, FOOT_RULE) along its top, the header band's own slate (its flat rows,
	-- BAND_SLATE) under it holding the legend. Each page that room, its grounds reaching no further
	-- (Style.Bleed; Style.PanelReach for a page whose panels stop short of its top), never clipped
	-- (SetClipsChildren on this well hid every page in it: docs/game-code-rules.md). 3 that, the panels
	-- flat: no shadows, rims or casts (Style.SetFrameLook).
	local look = 1
	local BAND_SLATE = { 0.25, 0.75, 14 / TOP, 26 / TOP } -- the band's middle, clear of the rim's and the rule's shadows
	local RULE_H = RULE_FOOT - BAND
	local FOOT_RULE = { 0.25, 0.75, BAND / TOP, RULE_FOOT / TOP }
	local ring = {}
	local function header(coords)
		local t = frame:CreateTexture(nil, "BORDER")
		t:SetTexture(ART:format("Frame", "TopEdge"))
		t:SetTexCoord(unpack(coords))
		t:Hide()
		ring[#ring + 1] = t
		return t
	end
	-- on the window's body, under every frame in it (the legend's too)
	local foot = header(BAND_SLATE)
	foot:SetPoint("BOTTOMLEFT", RIM, RIM)
	foot:SetPoint("BOTTOMRIGHT", -RIM, RIM)
	local footRule = header(FOOT_RULE)
	footRule:SetPoint("BOTTOMLEFT", foot, "TOPLEFT")
	footRule:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
	footRule:SetHeight(RULE_H)
	-- the foot's depth, two candidates (the player: "the bottom has no depth compared to the top even
	-- though that's the only difference"; a shadow there is not it). Lit from above, a sunk floor shows
	-- the rim's shadow under its top edge (the header rule's, SHADOW_H tall) and at its foot the lower
	-- wall, which faces the light, lit: Band, lit lip lays that light over the content's foot, as tall as
	-- the top's shadow, brightest on the foot's rule and gone at its top. Band, raised foot lights the
	-- foot instead, as a lip standing up into the light: its slate brightest under its rule, falling
	-- off as far; Band, raised foot, no rule the same with no rule over the foot, its light the edge
	-- (footRuleH), the content down to the foot. Light added (ADD), no art.
	local SHADOW_H, LIT = TOP - RULE_FOOT, 0.18
	local lipFrame = CreateFrame("Frame", nil, frame) -- over the content (the pages' and the chat's)
	lipFrame:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
	lipFrame:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
	lipFrame:SetHeight(SHADOW_H)
	local lipLight = lipFrame:CreateTexture(nil, "OVERLAY")
	lipLight:SetAllPoints()
	lipLight:SetColorTexture(1, 1, 1, 1)
	lipLight:SetBlendMode("ADD")
	lipLight:SetGradient("VERTICAL", CreateColor(1, 1, 1, LIT), CreateColor(1, 1, 1, 0))
	local footLight = frame:CreateTexture(nil, "ARTWORK")
	footLight:SetPoint("TOPLEFT", foot, "TOPLEFT")
	footLight:SetPoint("TOPRIGHT", foot, "TOPRIGHT")
	footLight:SetHeight(SHADOW_H)
	footLight:SetColorTexture(1, 1, 1, 1)
	footLight:SetBlendMode("ADD")
	footLight:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, LIT))
	-- Band, old foot (the player: the legend strip as it was "was better than any footer tried since"):
	-- no band under the page, the window's body (the darker textured slate) the foot as As now has it,
	-- and over the content's foot the edge a well's foot had there, its wall's bottom edge (Inset-*)
	local oldEdge = lipFrame:CreateTexture(nil, "OVERLAY")
	oldEdge:SetTexture(ART:format("Inset", "BottomEdge"))
	oldEdge:SetPoint("BOTTOMLEFT", foot, "TOPLEFT")
	oldEdge:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
	oldEdge:SetHeight(INSET)
	-- Even (the player: the raised foot "makes the header look sunken by comparison"; header and foot at
	-- one depth, their gold rules what marks each band from the content; "Band, flat is almost there"):
	-- Band, flat with no cue at either rule, the header's own shadow under its rule (its art's rows under
	-- RULE_FOOT) cut off (evenTop); Even, mirrored the same cue at both rules into the content, the
	-- sunk wells' shadow (ShadowOverlay, SHADE tall, Style.Well's strength) under the header's rule and,
	-- turned over, over the foot's; Even, mirrored, short the header art's own shadow rows under its rule
	-- and turned over over the foot's. Both over the content (lipFrame), the same strength and height.
	local SHADE, SHADE_A = 12, 0.7
	local function shadeAt(art, coords, h, a)
		local head, below = lipFrame:CreateTexture(nil, "OVERLAY"), lipFrame:CreateTexture(nil, "OVERLAY")
		head:SetPoint("TOPLEFT", frame, "TOPLEFT", RIM, -RULE_FOOT)
		head:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -RIM, -RULE_FOOT)
		below:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
		below:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
		for i, t in ipairs({ head, below }) do
			t:SetTexture(art[i])
			if coords then t:SetTexCoord(unpack(coords[i])) end
			t:SetHeight(h)
			t:SetAlpha(a)
			t:Hide()
		end
		return { head, below }
	end
	local mirrored = shadeAt({ [[Interface\Common\ShadowOverlay-Top]], [[Interface\Common\ShadowOverlay-Bottom]] }, nil, SHADE, SHADE_A)
	local edgeArt = ART:format("Frame", "TopEdge")
	local short = shadeAt({ edgeArt, edgeArt }, { { 0.25, 0.75, RULE_FOOT / TOP, 1 }, { 0.25, 0.75, 1, RULE_FOOT / TOP } }, TOP - RULE_FOOT, 1)
	-- the frame's top pieces down to the rule's foot (no shadow under it) or whole
	local function evenTop(cut)
		local slice = frame.NineSlice
		if not (slice and slice.TopLeftCorner and slice.TopRightCorner and slice.TopEdge) then return end
		local h = cut and RULE_FOOT or TOP
		for _, t in ipairs({ slice.TopLeftCorner, slice.TopRightCorner, slice.TopEdge }) do t:SetTexCoord(0, 1, 0, h / TOP) end
		slice.TopLeftCorner:SetHeight(h)
		slice.TopRightCorner:SetHeight(h)
	end

	-- the page well, where the chat's is, for the other tabs; its foot down to the rim's gap with the
	-- mouse, which has no legend under it (the Chat tab keeps the strip: its meters stand there)
	local pageWell = inset(frame)
	pageWell:Hide()
	local function place(p)
		p:SetParent(pageWell)
		-- a new parent gives its children their levels again
		p.host.head:SetFrameLevel(over)
		p:ClearAllPoints()
		-- as built PAGE_X, PAGE_Y inside the well; in the band's looks the page is the room, its wells
		-- reaching no further (Style.Bleed), so its panels' own padding is every margin
		local well = look == 1
		local x = well and WC.Style.PAGE_X or 0
		local y = well and WC.Style.PAGE_Y or 0
		p:SetPoint("TOPLEFT", x, -y)
		p:SetPoint("BOTTOMRIGHT", -x, y)
	end
	local function placeWell()
		WC.AfterCombat(function()
			local well = look == 1
			local under = WC.Mouse() and GAP or FOOT
			pageWell:ClearAllPoints()
			local side = well and RIM + GAP or RIM
			pageWell:SetPoint("TOPLEFT", side, -(well and WELL_TOP or RULE_FOOT))
			pageWell:SetPoint("BOTTOMRIGHT", -side, RIM + under + footRuleH())
			foot:SetHeight(under)
			for _, p in pairs(pages) do place(p) end
		end)
	end
	WC.Module("PageWell"):On("INPUT_MODE", placeWell)
	-- the foot (its rule and slate) on every tab, the Chat tab's too, in the band's looks
	local function showRing()
		local name = WC.Style.FRAME_LOOKS[look]
		for _, t in ipairs(ring) do t:SetShown(look ~= 1 and name ~= "Band, old foot") end
		footRule:SetShown(footRuleH() > 0)
		oldEdge:SetShown(name == "Band, old foot")
		local even = name:find("^Even") ~= nil
		evenTop(even)
		for _, t in ipairs(mirrored) do t:SetShown(name == "Even, mirrored") end
		for _, t in ipairs(short) do t:SetShown(name == "Even, mirrored, short") end
		lipFrame:SetFrameLevel(math.max(pageWell:GetFrameLevel(), chatWell:GetFrameLevel()) + 20)
		lipLight:SetShown(WC.Style.FRAME_LOOKS[look] == "Band, lit lip")
		footLight:SetShown(WC.Style.FRAME_LOOKS[look]:find("^Band, raised foot") ~= nil)
	end
	-- One stone over the whole page well, edge to edge inside its border, for
	-- every tab but Chat: one texture, divided by the pages' dividers (the
	-- well's own backing peeked out around a smaller card).
	local stone = pageWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(stone, "claude")
	WC.FadeStacked(stone)
	stone:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	stone:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	-- the same shadow as the chat well's, on every other tab, from the wall's foot
	local pageLip = CreateFrame("Frame", nil, pageWell)
	pageLip:SetPoint("TOPLEFT", INSET, -INSET)
	pageLip:SetPoint("TOPRIGHT", -INSET, -INSET)
	pageLip:SetHeight(24)
	pageLip:SetFrameLevel(pageWell:GetFrameLevel() + 20)
	-- over a page's raised well (p.raised, its stone, set as the page is
	-- shown) the window's top shadow is cut
	function frame.placeLip()
		local p = pages[frame.currentTab or 1]
		local raised = p and p.raised
		pageLip:ClearAllPoints()
		pageLip:SetPoint("TOPRIGHT", -INSET, -INSET)
		pageLip:SetHeight(24)
		if not raised then
			pageLip:SetPoint("TOPLEFT", INSET, -INSET)
			return
		end
		pageLip:SetPoint("TOPLEFT", raised, "TOPRIGHT", 0, FLOOR - INSET)
	end
	local pageShade = pageLip:CreateTexture(nil, "OVERLAY")
	pageShade:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	pageShade:SetAllPoints()
	-- the well's own parts, shown in look 1 alone
	local wellParts = { pageWell.Bg, stone, pageShade }
	for _, piece in pairs(pageWell.NineSlice or {}) do
		if type(piece) == "table" and piece.GetObjectType and piece:GetObjectType() == "Texture" then wellParts[#wellParts + 1] = piece end
	end
	local function frameLook(n)
		WC.Style.SetFrameLook(n)
		look = WC.Style.FrameLook()
		WowCompanionAgentDB.frameLook = look
		for _, t in ipairs(wellParts) do t:SetShown(look == 1) end
		showRing()
		placeWell()
		frame.chatLook(look == 1)
	end
	frameLook(WowCompanionAgentDB.frameLook or 1)
	WC.SettingsPage.Add({ kind = "dropdown", section = "Companion window", order = 20, label = "Page frame",
		text = "A trial: how each tab sits in the window.",
		options = function() return WC.Style.FRAME_LOOKS end,
		get = function() return WC.Style.FRAME_LOOKS[WC.Style.FrameLook()] end,
		set = function(name)
			for i, n in ipairs(WC.Style.FRAME_LOOKS) do if n == name then frameLook(i) end end
		end })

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
	local names = {}
	-- the tabs' names, a level over the NineSlice: the chosen tab's art there
	-- covered its name (2026-12-02)
	local words = CreateFrame("Frame", nil, frame)
	words:SetAllPoints()
	words:SetFrameLevel((frame.NineSlice or frame):GetFrameLevel() + 1)
	local function makeTab(name)
		local i = #names + 1
		-- protected, so secure code can bind the window's fight keys on it (WindowKeys.lua)
		local made, tab = pcall(CreateFrame, "Button", nil, frame, "PanelTopTabButtonTemplate, SecureFrameTemplate")
		if not made or not tab then return end
		-- the template's art goes; ours is the plaque
		for _, t in ipairs(tab.TabTextures or {}) do t:SetTexture(nil) end
		tab.plaque = tab:CreateTexture(nil, "BACKGROUND")
		tab.plaque:SetTexture(TAB_ART:format("Idle"))
		-- placed and sized by layTabs, as is its chosen art below: shown when chosen, never
		-- re-anchored then (SelectTab runs as a fight begins)
		tab.joined = {}
		for _, c in ipairs(CHOSEN) do
			local t = (frame.NineSlice or frame):CreateTexture(nil, "OVERLAY")
			t:SetTexture(c)
			t:SetHeight(JOIN_H)
			tab.joined[#tab.joined + 1] = t
		end
		-- under the mouse, the idle plaque added over itself, as Blizzard's tabs
		-- light (the chosen tab is disabled, so never lit)
		WC.Style.Hover(tab, tab.plaque, TAB_ART:format("Idle"), 0.4)
		tab:SetNormalFontObject(TAB_FONT)
		tab:SetHighlightFontObject(TAB_FONT_HL)
		-- every tab is sized by layTabs, out of a fight: the template's resize on show and on a
		-- display change goes, since sizing a protected tab is refused in a fight (the window
		-- shown by secure code there, 2026-11-27)
		tab:SetScript("OnShow", nil)
		tab:SetScript("OnEvent", nil)
		tab:UnregisterAllEvents()
		tab:SetSize(PLAQUE_W - TAB_GAP, TAB_H)
		names[i] = name
		tab:SetID(i)
		tab:SetText(name)
		-- the name's font string moves up a level; from here on it is the tab's one label, written
		-- only by relabel (a tab:SetText after this makes the button a second font string of its
		-- own, drawn over the moved one: two names on one tab, 2026-12-04)
		tab.Text:SetParent(words)
		-- L1 outside the first tab, R1 outside whichever is last (SelectTab)
		if i == 1 then WC.Window.KeyGlyph(tab, "PADLSHOULDER"):SetPoint("RIGHT", tab, "LEFT", -KEY_GAP, 0) end
		tab.keyNext = WC.Window.KeyGlyph(tab, "PADRSHOULDER")
		tab.keyNext:SetPoint("LEFT", tab, "RIGHT", KEY_GAP, 0)
		-- in a fight the window is the Chat tab alone
		if i == 1 then
			tab:HookScript("OnMouseDown", function(self, button)
				self.askFrom = nil
				if button == "LeftButton" and WC.Mouse() and not IsModifierKeyDown() and not WC.ConvMenu.Open() then
					self.askFrom = GetCurrentKeyBoardFocus()
				end
			end)
		end
		tab:SetScript("OnClick", function(self)
			if not InCombatLockdown() then
				frame.SelectTab(self:GetID())
				if self:GetID() == 1 then focusAsk(self.askFrom) end
			end
			self.askFrom = nil
		end)
		tab:SetFrameLevel(frame:GetFrameLevel())
		WC.MarkFocusable(tab)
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
	for _, name in ipairs(TAB_NAMES) do makeTab(name) end
	addTab = function(name, fill)
		local i = makeTab(name)
		if not i then return end
		-- Settings stays last: the new name and page go before it, the buttons (alike, protected and
		-- placed in order) stay, and every label is written again from names
		local s = i - 1
		pages[i] = pages[s]
		names[i], names[s] = names[s], name
		relabel()
		if frame.currentTab == s then frame.currentTab = i end
		i = s
		pages[i] = page()
		place(pages[i])
		local ok, err = pcall(fill, pages[i])
		if not ok then pages[i].failed = tostring(err) end
		layTabs()
		-- the new tab drawn as chosen or not
		if frame.currentTab then frame.SelectTab(frame.currentTab) end
	end
	for _, t in ipairs(added) do addTab(t.name, t.fill) end
	added = {}

	function frame.SelectTab(id)
		id = ((id - 1) % #names) + 1
		frame.currentTab = id
		PanelTemplates_SetTab(frame, id)
		for i, tab in ipairs(frame.Tabs) do
			local chosen = i == id
			tab:SetButtonState("NORMAL")
			WC.Style.Inert(tab, chosen)
			tab.plaque:SetShown(not chosen)
			for _, t in ipairs(tab.joined) do t:SetShown(chosen) end
			-- after PanelTemplates_SelectTab's own font and place: the name
			-- centred in the face over the rim (the chosen tab's inside its rim)
			tab:SetDisabledFontObject(TAB_FONT_LIT)
			-- every tab's name on one line, the chosen one's too (its face is taller: its name
			-- stays on the row's baseline)
			tab.Text:SetPoint("CENTER", tab, "CENTER", 0, WC.Style.Line(WC.Style.SIZE.row))
			tab.keyNext:SetShown(i == #frame.Tabs)
		end
		WC.FocusArt.Dress(frame, frame.Tabs[id].plaque)
		local chat = id == 1
		messages.scroll:SetShown(chat)
		for _, part in ipairs(frame.chatParts or {}) do part:SetShown(chat) end
		frame.placeAsk()
		pageWell:SetShown(not chat)
		for i, p in pairs(pages) do p:SetShown(i == id) end
		frame.placeLip()
		-- Blizzard's cursor never stays on a button the switch just hid: with a hidden current
		-- button, any QUEST_LOG_UPDATE focuses the world map, unopened or not (QuestMapFrame.lua's
		-- full update), a Lua error and the controller's cursor suspended (2026-12-05)
		WC.Window.AimPage(frame)
	end
	frame.pages = pages
	layTabs()
	showTab = function(name)
		for i, n in ipairs(names) do
			if n == name then
				frame.SelectTab(i)
				return true
			end
		end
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
	-- the window's rim is the template's 500, so the bar showed over our wells and under our band,
	-- cut in two; the player, 2026-12-05). Whole, it is under the window where they overlap.
	frame:SetFrameLevel(LEVEL)
	-- on screen with its tabs, the chosen one standing this far over the top,
	-- and its foot, hanging this far under the bottom
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, 0, RISE, -FOOT_DEPTH)
	frame:Hide()
	WC.Style.NoPortrait(frame)
	-- our wells take the template's inset's place
	if frame.Inset then frame.Inset:Hide() end
	-- no title: the band says each page's own header
	if frame.SetTitle then frame:SetTitle("") end
	-- our border and band over the template's, on the frame's bounds
	dress(frame, "Frame", RIM, TOP)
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
	-- our close button inside the header band's right end, centred in it; the
	-- controller's back button (circle) closes a focused window by clicking its
	-- frame.CloseButton (SmartNavigation:AttemptClose), out of a fight (in one,
	-- WindowKeys binds circle). The gamepad template hides it whenever the pad
	-- comes on; the mouse still wants it, so it comes back.
	if frame.CloseButton then
		local close = frame.CloseButton
		close:SetSize(CLOSE, CLOSE)
		close:ClearAllPoints()
		close:SetPoint("TOPRIGHT", -(RIM + CLOSE_PAD), -(RIM + BAND - CLOSE) / 2)
		close:SetNormalTexture(ART:format("Close", "Normal"))
		close:SetPushedTexture(ART:format("Close", "Pushed"))
		close:SetDisabledTexture(ART:format("Close", "Disabled"))
		close:SetHighlightTexture(ART:format("Close", "Highlight"), "ADD")
		close:SetScript("OnClick", function() WC.HidePanel(frame) end)
		hooksecurefunc(close, "Hide", function(self) if not InCombatLockdown() then self:Show() end end)
	end
	-- the title bar is the drag handle, so a drag inside the transcript stays free
	frame:SetMovable(true)
	if bar then
		bar:EnableMouse(true)
		bar:RegisterForDrag("LeftButton")
		bar:SetScript("OnDragStart", function() if not InCombatLockdown() and not least then frame:StartMoving() end end)
		bar:SetScript("OnDragStop", function()
			frame:StopMovingOrSizing()
			-- dropped on whole pixels, as the tabs are laid (a half-pixel window seams their art)
			local left, top, p = frame:GetLeft(), frame:GetTop(), pixel(frame)
			if left and top and not InCombatLockdown() then
				frame:ClearAllPoints()
				frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.floor(left / p + 0.5) * p, math.floor(top / p + 0.5) * p)
			end
		end)
	end

	local messages = newTranscript(frame)
	frame.messages = messages

	-- 1.60.1 added a SmartNavigation API for exactly this: an addon can mark its own
	-- frames focusable by the gamepad cursor, so the window is reachable on a
	-- controller instead of needing a mouse.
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
	-- protected, so secure code can bind the window's fight keys on it (WindowKeys.lua)
	local made, grip = pcall(CreateFrame, "Button", nil, frame, "SecureFrameTemplate")
	if not made or not grip then grip = CreateFrame("Button", nil, frame) end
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
	local sizeBefore
	local function cover()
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
		if InCombatLockdown() then return end
		sizeBefore = frame:GetWidth() .. "x" .. frame:GetHeight()
		frame:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function()
		frame:StopMovingOrSizing()
		cover()
	end)
	grip:SetScript("OnClick", function()
		if sizeBefore and sizeBefore ~= frame:GetWidth() .. "x" .. frame:GetHeight() then
			sizeBefore = nil
			return
		end
		sizeBefore = nil
		frame.CycleSize()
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
	end
	frame:SetScale(WowCompanionAgentDB.windowScale or 1)
	function frame.SetDefaultSize(index)
		WowCompanionAgentDB.windowSize = index
		applySize(index)
	end
	applySize(WowCompanionAgentDB.windowSize or 2)

	buildTabs(frame, messages)
	WC.Window.FightReady(frame)
	return frame
end


WC.Window = WC.Window or {}
-- The foot under window holding buttons (FootButtons, right to left), or
-- nothing: hidden. Out of combat only (its presses are secure).
function WC.Window.Foot(window, buttons)
	local foot = window.foot
	if not foot then
		local holder = window.NineSlice or window
		foot = { pieces = {} }
		for i, name in ipairs({ "Right", "Run", "Left" }) do
			local t = WC.Style.Unsnapped(holder:CreateTexture(nil, "OVERLAY"))
			t:SetTexture(FOOT_ART:format(name))
			t:SetHeight(FOOT_H)
			if i == 1 then
				t:SetPoint("TOPRIGHT", window, "BOTTOMRIGHT", -FOOT_RIGHT + FOOT_SIDE, RIM)
			else
				t:SetPoint("TOPRIGHT", foot.pieces[i - 1], "TOPLEFT")
			end
			foot.pieces[i] = t
		end
		foot.pieces[1]:SetWidth(FOOT_INNER + FOOT_SIDE)
		foot.pieces[3]:SetWidth(FOOT_SIDE + FOOT_INNER)
		window.foot = foot
	end
	-- laid out again only when what it holds changes
	local labels = {}
	for i, b in ipairs(buttons) do labels[i] = tostring(b) .. (b:GetText() or "") end
	local held = table.concat(labels, "\n")
	if held == foot.held then return end
	foot.held = held
	local x = FOOT_RIGHT + FOOT_MARGIN
	for i, b in ipairs(buttons) do
		b:SetFrameLevel((window.NineSlice or window):GetFrameLevel() + 2)
		b:ClearAllPoints()
		b:SetPoint("RIGHT", window, "BOTTOMRIGHT", -x, -(FOOT_DEPTH - RIM) / 2)
		x = x + b:GetWidth() + (i < #buttons and FOOT_GAP or 0)
	end
	local inner = x - FOOT_RIGHT + FOOT_MARGIN
	foot.pieces[2]:SetWidth(math.max(1, inner - 2 * FOOT_INNER))
	for _, t in ipairs(foot.pieces) do t:SetShown(#buttons > 0) end
end

WC.Window.buildLog = buildLog
-- the middle of the strip under the wells, for the legend (Jobs.lua)
WC.Window.FOOT_MID = RIM + FOOT / 2
