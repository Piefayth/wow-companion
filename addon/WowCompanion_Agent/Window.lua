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
-- registers what it opens: WC.Companion.Opens(kind, fn(arg, from)); WC.Companion.Open(kind, arg,
-- from) asks it (nil when nothing opens that kind: the addon is not loaded); WC.Companion.CanOpen(kind).
-- from = { key, tab, trail = { crumbs }, back = fn }: the place the link came from, back puts it again.
-- WC.Companion.ShowTab(name) chooses a tab by its name (out of a fight: tabs change only then).
local openers = {}
function WC.Companion.Opens(kind, fn) openers[kind] = fn end
function WC.Companion.CanOpen(kind) return openers[kind] ~= nil end
function WC.Companion.Open(kind, arg, from)
	local fn = openers[kind]
	if fn then return fn(arg, from) end
end
local showTab -- set once the window is built
function WC.Companion.ShowTab(name)
	if showTab and not InCombatLockdown() then return showTab(name) end
end
-- A tab's count after its name ("Errands 2": what waits there), from whoever fills the tab:
-- WC.Companion.TabCount(name, fn() -> a number, or nil for none), read once a second while the
-- window is shown
local counts = {}
function WC.Companion.TabCount(name, fn) counts[name] = fn end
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
		if WowCompanion_IsUp and WowCompanion_IsUp() then return S.GOOD .. "connected|r" end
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

-- The window's layout, every margin decided here (the art carries none), one page for every tab
-- (player/research/companion-unity-concepts.md, A): the rim stands on the frame's own bounds; inside
-- its top the header band (HEAD tall, a bronze rule under it), where each page says where it is
-- (its own frame there, page.host.head); inside its bottom the legend band (FOOT tall, a rule over
-- it), where the one legend says what the pad does (Jobs.lua); every well is GAP inside the rim's
-- inner edge, GAP below the header's rule and GAP above the legend's, and GAP apart.
-- tools/make_frame_art.py draws the bands at these numbers.
local RIM, HEAD, FOOT = 6, 40, 36 -- the rim's width; the header band's and the legend band's heights
local RULE = 3 -- either band's rule
local TOP, BOTTOM = RIM + HEAD + 2 * RULE, RIM + FOOT + RULE -- the top pieces' height (to the rule's shadow); the bottom's
local GAP = 7
local RULE_FOOT = RIM + HEAD + RULE -- the header rule's foot
local WELL_TOP, WELL_FOOT = RULE_FOOT + GAP, BOTTOM + GAP
-- the page's left edge, from the frame's: the header's words, the legend and the page's own rows
-- all start here (page wells at RIM + GAP, a page Style.PAGE_X inside its well)
local LEFT = RIM + GAP + WC.Style.PAGE_X

-- The window's foot, with the keyboard and mouse: what the window offers to
-- press (the agent's offer, Cancel newest; Jobs.lua) hangs below its bottom rim
-- on a drawer of the window's own make (tools/make_foot_art.py, Foot-*): the
-- rim runs on straight across it, the drawer's own rim bends up into it at
-- each side, inside it the title band's dark slate. Shown only while there is
-- something to press. Three pieces, each anchored to the next (placed apart, a
-- pixel column fell between): the joins reach FOOT_SIDE outside the drawer's
-- sides and FOOT_INNER inside them, and each runs from the rim's inner edge
-- (RIM over the window's bottom) to the drawer's foot, FOOT_DEPTH under it.
local FOOT_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Foot-%s-3]]
local FOOT_DEPTH, FOOT_SIDE, FOOT_INNER = 24, 9, 11
local FOOT_H = RIM + FOOT_DEPTH + 0.5 -- the art's height
-- the drawer's right side FOOT_RIGHT in from the window's, its buttons
-- FOOT_MARGIN in from its sides, each its words' width and FOOT_PAD each side,
-- FOOT_GAP apart with a divider (Foot-Divider, FOOT_DIVIDER wide and long)
-- hanging from the rim between each two
local FOOT_RIGHT, FOOT_MARGIN, FOOT_PAD, FOOT_GAP = 30, RIM + 5, 9, 10
local FOOT_DIVIDER = { 4, 14 }
-- The tabs (tools/make_tab_art.py), each on a plaque drawn PLAQUE_W wide and
-- stretched to its tab's width and TAB_GAP, its top PLAQUE_UP above the window's
-- top; the tab itself spans it but TAB_GAP / 2 at each side. An idle tab is a plaque behind the rim, its head IDLE_HEAD down the
-- piece, its foot under the rim. The chosen tab is the rim itself rising RISE
-- over the window's top round the title band (Tab-Chosen-*: its joins reach
-- JOIN_SIDE outside its sides and JOIN_INNER inside them, its middle
-- stretched; JOIN_H tall, down to the title rule's foot). The first piece is
-- TABS_X in; each next its width and TAB_GAP on. The focus glow (FocusArt.lua) is drawn for
-- these numbers.
local TAB_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Tab-%s-6]]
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
-- left the Auction tab's chosen art a column apart on a half pixel, a thin bright seam (the player,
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
	f:CopyFontObject(GameFontNormal)
	f:SetTextColor(unpack(colour))
	return f
end
local TAB_FONT = nameFont("WowCompanionTabFont", NAME)
local TAB_FONT_HL = nameFont("WowCompanionTabFontHighlight", NAME_HL)
-- the chosen tab's name lit (NAME_LIT, never gold) and the idle plaques sunk: at a TV's distance the strip says where you
-- are (the unity concepts: the chosen tab barely differed)
local TAB_FONT_LIT = nameFont("WowCompanionTabFontChosen", WC.Style.NAME_LIT)
local IDLE_SHADE = 0.7
local INSET = 4 -- the wells' border, as wide as its art
-- every well's floor (its stone) starts WC.Style.FLOOR in; started at INSET,
-- the border's fade lay on the dark panel and drew a dark line along the
-- wells' inner edge (measured, 2026-11-12)
local FLOOR = WC.Style.FLOOR
local CLOSE, CLOSE_PAD = 14, 8 -- the close button, at the header band's right end, CLOSE_PAD from the rim

-- Our own frame art (tools/make_frame_art.py) on an owner's NineSlice pieces,
-- on the owner's bounds: every piece rim wide, the top corners and edge top
-- tall and the bottom ones bottom tall, so a corner and the edge beside it
-- share their pixels on screen.
local ART = [[Interface\AddOns\WowCompanion_Agent\Art\%s-%s-24]]
local function dress(owner, art, rim, top, bottom)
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
	p.BottomLeftCorner:SetSize(rim, bottom)
	p.BottomRightCorner:SetSize(rim, bottom)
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
	dress(well, "Inset", INSET, INSET, INSET)
	return well
end

-- The chat well's insides (docs/ui-layout.md): inside the inset's border
-- (EDGE, its whole carved wall: the text clips there and never scrolls across
-- the wall) the transcript fills the well, and the scroll bar (Core's
-- ScrollBar.lua) stands over its right end, so each turn's stone runs on behind
-- the bar to the edge. Returns the bar's column, its arrows and the top shadow.
local function chatInsides(chatWell, messages, top)
	local EDGE = INSET
	top = top or 0
	local level = chatWell:GetFrameLevel()
	-- the floor under the wall's foot, where the turns' stone (from EDGE) does
	-- not reach: the darker slate, as the player's turns are
	local floor = chatWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(floor, "you")
	WC.FadeStacked(floor)
	floor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	floor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	messages.scroll:ClearAllPoints()
	messages.scroll:SetPoint("TOPLEFT", chatWell, "TOPLEFT", EDGE, -(EDGE + top))
	messages.scroll:SetPoint("BOTTOMRIGHT", chatWell, "BOTTOMRIGHT", -EDGE, EDGE)
	messages.scroll:SetFrameLevel(level + 1)
	messages.content:SetFrameLevel(level + 2)
	local column, up, down = WC.ScrollBar.Build(chatWell, messages.scroll, EDGE, level)
	-- A shadow cast down from the chat well's top edge, under the title rule, so the
	-- well reads as sunk into the panel: Blizzard's own ShadowOverlay-Top
	-- (SharedUIPanelTemplates.xml:195), above the scrolling text and its
	-- dividers so they slide under it. It covers the turns only, fading out
	-- sideways as it nears the bar, so the bar stands above the chat, unshaded,
	-- with no edge where the shadow stops.
	local FADE = 48
	local lip = CreateFrame("Frame", nil, chatWell)
	lip:SetPoint("TOPLEFT", chatWell, "TOPLEFT", INSET, -(INSET + top))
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
	return column, up, down, lip
end

-- A page's header: its own frame in the window's header band, shown while its tab is chosen (p.host.head); a page
-- that says only a title and a fact has them made here (title, fact)
local function header(frame)
	local h = CreateFrame("Frame", nil, frame.head)
	h:SetAllPoints()
	h:Hide()
	h.title = WC.Style.Struck(WC.Style.Font(h, WC.Style.FONT.title, WC.Style.TITLE))
	h.title:SetPoint("LEFT", LEFT - RIM, 0)
	h.title:SetWordWrap(false)
	h.fact = WC.Style.Font(h, WC.Style.FONT.row)
	h.fact:SetPoint("RIGHT", -12, 0)
	h.fact:SetJustifyH("RIGHT")
	h.fact:SetWordWrap(false)
	h.title:SetPoint("RIGHT", h.fact, "LEFT", -12, 0)
	return h
end

local function buildTabs(frame, messages)
	local pages = {}
	-- every page but Chat stands in a page well of its own, an inset over
	-- both wells' area (anchored below, once the wells exist); its header in the
	-- header band (p.host: head, its frame there; left, the page's left edge in it)
	local function page()
		local p = CreateFrame("Frame", nil, frame)
		p:Hide()
		local head = header(frame)
		p.host = { head = head, left = LEFT - RIM }
		return p
	end
	pages[2] = page()

	-- Settings: Core's page (SettingsPage.lua), shown in this tab; the
	-- window's own rows are added here. It is the last tab: a tab added takes its place and it moves on.
	-- Its header names the place, never the tab's own word (tools/test_tabs.py), and says whether the
	-- companion on the PC is heard from
	pages[2].host.head.title:SetText("Setup")
	local function companionUp()
		local up = WowCompanion_IsUp and WowCompanion_IsUp()
		pages[2].host.head.fact:SetText(up and "companion connected" or WC.Style.BAD .. "companion not heard from|r")
	end
	pages[2]:HookScript("OnUpdate", function(self, elapsed)
		self.since = (self.since or 1) + elapsed
		if self.since < 1 then return end
		self.since = 0
		companionUp()
	end)
	pages[2]:HookScript("OnShow", function(self) WC.SettingsPage.ShowIn(self) end)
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

	-- The Chat page: its header (the conversation in view and its state) and its well, the same box
	-- as every tab's page well; inside it, first, the conversations as its views row
	-- (ConvList.lua: the tapered tabs) standing on a rail, the thick vine across the well into its
	-- border at both ends, and under the rail the transcript, so no tab touches the scrolling stone
	-- (the art direction, player/research/companion-art-direction.md, section 2).
	frame.chatParts = frame.chatParts or {}
	local chatHead = header(frame)
	table.insert(frame.chatParts, chatHead)
	local chatWell = inset(frame)
	chatWell:SetPoint("TOPLEFT", RIM + GAP, -WELL_TOP)
	table.insert(frame.chatParts, chatWell)
	local views = CreateFrame("Frame", nil, chatWell)
	views:SetPoint("TOPLEFT", INSET, -INSET)
	views:SetPoint("TOPRIGHT", -INSET, -INSET)
	views:SetHeight(WC.Companion.VIEWS_H)
	views:SetFrameLevel(chatWell:GetFrameLevel() + 6)
	local RAIL = 16 -- the vine's strip, centred on the tabs' feet
	local rail = CreateFrame("Frame", nil, chatWell)
	rail:SetHeight(RAIL)
	rail:SetPoint("LEFT", views, "BOTTOMLEFT", -INSET, 0)
	rail:SetPoint("RIGHT", views, "BOTTOMRIGHT", INSET, 0)
	rail:SetFrameLevel(views:GetFrameLevel() + WC.ConvLooks.OVER + 4)
	WC.Style.VineLine(rail, "Thick", false, false, false)
	-- with the mouse, a right click on the chat opens its menu, as triangle does
	-- (the window under it takes the mouse already, so this takes nothing new)
	chatWell:EnableMouse(true)
	chatWell:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then WC.Window.Menu() end end)
	-- The request box, with the keyboard and mouse only, between the chat well and
	-- the foot: a line typed there is a request to the conversation in view, Enter
	-- sending it on the strip (`ask`, src/requests.rs), where it becomes the same
	-- request a heard clip does. The box keeps the line until the companion has
	-- read it; one it never reads (no companion) stays, and a problem says so.
	local ASK_H = 28
	local askWell = inset(frame)
	askWell:SetPoint("BOTTOMLEFT", RIM + GAP, WELL_FOOT)
	askWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), WELL_FOOT)
	askWell:SetHeight(ASK_H)
	local askFloor = askWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(askFloor, "you")
	WC.FadeStacked(askFloor)
	askFloor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	askFloor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	local box = CreateFrame("EditBox", "WowCompanionAskBox", askWell)
	box:SetPoint("TOPLEFT", INSET + 6, -INSET)
	box:SetPoint("BOTTOMRIGHT", -(INSET + 6), INSET)
	-- the typed line in the bronze of a control's value, not the chat font's white; the row
	-- font at the Chat tab's size, a font of our own (an edit box has no text scale)
	local askFont = CreateFont("WowCompanionFontAsk")
	askFont:CopyFontObject(WC.Style.FONT.row)
	local face, size, flags = askFont:GetFont()
	askFont:SetFont(face, size * WC.Companion.CHAT_TEXT, flags)
	box:SetFontObject(askFont)
	box:SetTextColor(unpack(WC.Style.BRONZE))
	box:SetAutoFocus(false)
	box:SetHistoryLines(32)
	local hint = box:CreateFontString(nil, "OVERLAY", "WowCompanionFontAsk")
	hint:SetPoint("LEFT")
	hint:SetPoint("RIGHT")
	hint:SetJustifyH("LEFT")
	hint:SetWordWrap(false)
	hint:SetTextColor(unpack(WC.Style.DIM))
	local function paintHint()
		hint:SetText(("Ask %s"):format(WC.Conversations.Label(WowCompanion_ViewSlot())))
		hint:SetShown(box:GetText() == "" and not box:HasFocus())
	end
	box:SetScript("OnEditFocusGained", paintHint)
	box:SetScript("OnEditFocusLost", paintHint)
	box:SetScript("OnTextChanged", paintHint)
	box:SetScript("OnShow", paintHint)
	hooksecurefunc("WowCompanion_SetConversation", paintHint)
	WC.Module("RequestBox"):On("COMPANION_STATUS", paintHint)
	box:SetScript("OnEscapePressed", box.ClearFocus)
	-- Tab and Shift+Tab pick the conversation the line goes to, as Tab in
	-- Blizzard's chat box cycles who a line goes to: the box has the keyboard,
	-- so no key is taken from play
	box:SetScript("OnTabPressed", function() WC.Window.StepConversation(IsShiftKeyDown() and -1 or 1) end)
	box:SetScript("OnEnterPressed", function(self)
		local text = strtrim(self:GetText())
		self:ClearFocus()
		if text == "" then return end
		local slot = WowCompanion_ViewSlot()
		self:AddHistoryLine(text)
		WowCompanion_Strip.Command(("ask %s %s"):format(WC.Conversations.Wire(slot), text), function(read)
			if read then
				if strtrim(self:GetText()) == text then self:SetText("") end
				return
			end
			WC.Problem(("%s: the companion did not take your line: is it running on the PC? The line is still in the box.")
				:format(WC.Conversations.Label(slot)))
		end)
	end)
	function frame.placeAsk()
		local mouse = WC.Mouse()
		askWell:SetShown(mouse and (frame.currentTab or 1) == 1)
		WC.AfterCombat(function()
			chatWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), WELL_FOOT + (mouse and ASK_H + GAP or 0))
		end)
	end
	chatWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), WELL_FOOT)
	WC.Module("RequestBox"):On("INPUT_MODE", frame.placeAsk)
	local column, up, down, lip = chatInsides(chatWell, messages, WC.Companion.VIEWS_H + RAIL / 2)
	for _, part in ipairs({ column, up, down, lip }) do table.insert(frame.chatParts, part) end
	-- the d-pad scrolls the chat (WindowKeys.lua): the arrows are the mouse's
	WC.MarkIgnored(up)
	WC.MarkIgnored(down)
	-- the conversations in their row (ConvList.lua)
	WC.Companion.ConvList(frame, views, chatHead)

	-- each message's own panel (Jobs.lua) docks at the bottom of the chat well
	frame.chatWell = chatWell

	-- the page well, over both wells' area, for the other tabs
	local pageWell = inset(frame)
	pageWell:SetPoint("TOPLEFT", RIM + GAP, -WELL_TOP)
	pageWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), WELL_FOOT)
	pageWell:Hide()
	local function place(p)
		p:SetParent(pageWell)
		p:SetPoint("TOPLEFT", WC.Style.PAGE_X, -WC.Style.PAGE_Y)
		p:SetPoint("BOTTOMRIGHT", -WC.Style.PAGE_X, WC.Style.PAGE_Y)
	end
	for _, p in pairs(pages) do place(p) end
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
	-- over a page's raised stone (p.raised, set as the page is shown: Settings' names) the well's
	-- top shadow is cut, as the morning's was (81528d8)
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

	-- The tabs: the idle ones slate plaques behind the window's top rim, apart
	-- from the chat (its stone is shaded to sit back and scrolls, so no tab
	-- can join it); the chosen one the rim itself
	-- rising round the title band, its name lit. Each tab is at the window's own level, so its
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
		tab.plaque:SetVertexColor(IDLE_SHADE, IDLE_SHADE, IDLE_SHADE)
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
		tab:SetScript("OnClick", function(self)
			if not InCombatLockdown() then frame.SelectTab(self:GetID()) end
		end)
		tab:SetFrameLevel(frame:GetFrameLevel())
		WC.MarkFocusable(tab)
		PanelTemplates_SetNumTabs(frame, i)
		return i
	end
	-- each tab's width and its plaque's and chosen art's (the run between the chosen joins
	-- stretched), its name drawn smaller where it would not fit: out of a fight, at each tab added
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
			if tab.Text.SetTextScale then tab.Text:SetTextScale(fit.scale) end
		end
	end
	frame.LayTabs = layTabs
	-- every tab's label from names, the one ordered truth for labels, pages and the lit index, with
	-- its count after it; laid again when a label changed
	local said = {}
	local function relabel()
		local changed = false
		for i, tab in ipairs(frame.Tabs or {}) do
			local n
			if counts[names[i]] then
				local ok, got = pcall(counts[names[i]])
				n = ok and got or nil
			end
			local text = names[i] .. ((type(n) == "number" and n > 0) and ("  |cffb39b72%d|r"):format(n) or "")
			if said[i] ~= text then
				said[i] = text
				tab.Text:SetText(text)
				changed = true
			end
		end
		if changed then layTabs() end
	end
	local since = 0
	frame:HookScript("OnUpdate", function(_, elapsed)
		since = since + elapsed
		if since < 1 then return end
		since = 0
		relabel()
	end)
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
			tab.plaque:SetShown(not chosen)
			for _, t in ipairs(tab.joined) do t:SetShown(chosen) end
			-- after PanelTemplates_SelectTab's own font and place: the name
			-- centred in the face over the rim (the chosen tab's inside its rim)
			tab:SetDisabledFontObject(TAB_FONT_LIT)
			tab.Text:SetPoint("CENTER", tab, "CENTER", 0, chosen and (RISE - RIM - TAB_H) / 2 or 0)
			tab.keyNext:SetShown(i == #frame.Tabs)
		end
		WC.FocusArt.Dress(frame, frame.Tabs[id].plaque)
		local chat = id == 1
		messages.scroll:SetShown(chat)
		for _, part in ipairs(frame.chatParts or {}) do part:SetShown(chat) end
		frame.placeAsk()
		pageWell:SetShown(not chat)
		-- a page's header follows the choice itself, never its page's OnShow/OnHide: those never
		-- fire for a tab chosen while the window is closed, and a header left shown lay under the next
		for i, p in pairs(pages) do
			p:SetShown(i == id)
			p.host.head:SetShown(i == id)
		end
		frame.placeLip()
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
	-- the spellbook); the panel manager places it there on every open, lowered so its
	-- tabs stand clear of Blizzard's own controller legend (frame.Home, below)
	frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
	frame:SetFrameStrata("DIALOG")
	-- on screen with its tabs, the chosen one standing this far over the top,
	-- and its foot, hanging this far under the bottom
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, 0, RISE, -FOOT_DEPTH)
	frame:Hide()
	WC.Style.NoPortrait(frame)
	-- our wells take the template's inset's place
	if frame.Inset then frame.Inset:Hide() end
	-- no title bar: the header band says where the page is, the tabs which page (the unity concepts:
	-- "Companion" on every tab, a word the player already knows)
	if frame.TitleContainer then frame.TitleContainer:Hide() end
	-- our border, header band and legend band over the template's, on the frame's bounds
	dress(frame, "Frame", RIM, TOP, BOTTOM)
	-- the bands' frames, a level over the art: each page's header in the one (WC.Window.Host), the
	-- legend in the other (Jobs.lua)
	local over = (frame.NineSlice or frame):GetFrameLevel() + 1
	local head = CreateFrame("Frame", nil, frame)
	head:SetPoint("TOPLEFT", RIM, -RIM)
	head:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -(RIM + CLOSE_PAD + CLOSE + 6), -(RIM + HEAD))
	head:SetFrameLevel(over)
	frame.head = head
	local legendBand = CreateFrame("Frame", nil, frame)
	legendBand:SetPoint("BOTTOMLEFT", RIM, RIM)
	legendBand:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", -RIM, RIM + FOOT)
	legendBand:SetFrameLevel(over)
	frame.legendBand = legendBand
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
	-- our close button at the header band's right end, centred in it; the
	-- controller's back button (circle) closes a focused window by clicking its
	-- frame.CloseButton (SmartNavigation:AttemptClose), out of a fight (in one,
	-- WindowKeys binds circle). The gamepad template hides it whenever the pad
	-- comes on; the mouse still wants it, so it comes back.
	if frame.CloseButton then
		local close = frame.CloseButton
		close:SetSize(CLOSE, CLOSE)
		close:ClearAllPoints()
		close:SetPoint("TOPRIGHT", -(RIM + CLOSE_PAD), -(RIM + (HEAD - CLOSE) / 2))
		close:SetFrameLevel(over + 1)
		close:SetNormalTexture(ART:format("Close", "Normal"))
		close:SetPushedTexture(ART:format("Close", "Pushed"))
		close:SetDisabledTexture(ART:format("Close", "Disabled"))
		close:SetHighlightTexture(ART:format("Close", "Highlight"), "ADD")
		close:SetScript("OnClick", function() WC.HidePanel(frame) end)
		hooksecurefunc(close, "Hide", function(self) if not InCombatLockdown() then self:Show() end end)
	end
	-- the header band is the drag handle, so a drag inside the transcript stays free
	frame:SetMovable(true)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", function() if not InCombatLockdown() then frame:StartMoving() end end)
	head:SetScript("OnDragStop", function()
		frame:StopMovingOrSizing()
		-- dropped on whole pixels, as the tabs are laid (a half-pixel window seams their art)
		local left, top, p = frame:GetLeft(), frame:GetTop(), pixel(frame)
		if left and top and not InCombatLockdown() then
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.floor(left / p + 0.5) * p, math.floor(top / p + 0.5) * p)
		end
	end)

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
	local grip = CreateFrame("Button", nil, frame)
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
	grip:SetScript("OnMouseDown", function()
		if InCombatLockdown() then return end
		sizeBefore = frame:GetWidth() .. "x" .. frame:GetHeight()
		frame:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() end)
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
	local function applySize(index)
		if InCombatLockdown() then return end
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
	-- Blizzard's persistent controller legend (the game's option to show it; GamepadPersistentInputLegend)
	-- stands at the screen's top left, 5 down, its menu rows (Focus/Unfocus Interface, Previous and Next
	-- Frame) 106 tall (GamepadPersistentInputLegend.lua's GetBackgroundHeightForRows(3)); the panel
	-- manager puts a left panel's top at its TOP_OFFSET (-116, UIPanelLayoutFrame.lua) plus the panel's
	-- yoffset. Ours goes as far lower as its tabs rise, at its scale, so none of them lies under that
	-- legend (the player's screenshot, 2026-12-04: Next Frame over the L1 glyph). Out of a fight only.
	local LEGEND_FOOT, TOP_OFFSET = 5 + 106 + 4, -116
	function frame.Home(k)
		local y = -(LEGEND_FOOT + PLAQUE_UP * k)
		if UIPanelWindows and UIPanelWindows["WowCompanionLog"] then UIPanelWindows["WowCompanionLog"].yoffset = y - TOP_OFFSET end
		if frame:GetAttribute("UIPanelLayout-defined") then frame:SetAttribute("UIPanelLayout-yoffset", y - TOP_OFFSET) end
	end
	function frame.SetWindowScale(k)
		if InCombatLockdown() then return end
		WowCompanionAgentDB.windowScale = k ~= 1 and k or nil
		frame:SetScale(k)
		frame.Home(k)
	end
	frame:SetScale(WowCompanionAgentDB.windowScale or 1)
	frame.Home(WowCompanionAgentDB.windowScale or 1)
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
-- A button of the foot: its words struck into the band, as the close button's
-- cross is (no plate of its own); under the mouse the window's focus glow
-- behind them and the words lit; held down the band under them pressed in
-- (Foot-Press), the words sunk and dimmed. b: any button (the offer's is a
-- secure one, made before the window)
function WC.Window.FootButton(b)
	b:SetHeight(FOOT_DEPTH - RIM)
	local glow = b:CreateTexture(nil, "BACKGROUND")
	glow:SetTexture(FOOT_ART:format("Glow"))
	glow:SetBlendMode("ADD")
	glow:SetPoint("TOPLEFT", 0, -1)
	glow:SetPoint("BOTTOMRIGHT", 0, 1)
	local press = b:CreateTexture(nil, "BACKGROUND")
	press:SetTexture(FOOT_ART:format("Press"))
	press:SetAllPoints()
	local words = b:CreateFontString(nil, "OVERLAY", WC.Style.FONT.row)
	b:SetFontString(words)
	local over, held = false, false
	local function paint()
		glow:SetShown(over and not held)
		press:SetShown(held)
		words:SetTextColor(unpack(over and not held and NAME_LIT or NAME))
		words:SetAlpha(held and 0.8 or 1)
		words:ClearAllPoints()
		words:SetPoint("CENTER", 0, held and -1 or 0)
	end
	b:HookScript("OnEnter", function() over = true paint() end)
	b:HookScript("OnLeave", function() over, held = false, false paint() end)
	b:HookScript("OnMouseDown", function() held = true paint() end)
	b:HookScript("OnMouseUp", function() held = false paint() end)
	function b:SetLabel(text)
		self:SetText(text)
		self:SetWidth(words:GetStringWidth() + 2 * FOOT_PAD)
	end
	paint()
	return b
end

-- The foot under window holding buttons (FootButtons, right to left), or
-- nothing: hidden. Out of combat only (the offer's button is secure).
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
		foot.dividers = {}
		window.foot = foot
	end
	-- laid out again only when what it holds changes
	local labels = {}
	for i, b in ipairs(buttons) do labels[i] = b:GetText() or "" end
	local held = table.concat(labels, "\n")
	if held == foot.held then return end
	foot.held = held
	local x = FOOT_RIGHT + FOOT_MARGIN
	for i, b in ipairs(buttons) do
		b:SetFrameLevel((window.NineSlice or window):GetFrameLevel() + 2)
		b:ClearAllPoints()
		b:SetPoint("RIGHT", window, "BOTTOMRIGHT", -x, -(FOOT_DEPTH - RIM) / 2)
		x = x + b:GetWidth()
		if i < #buttons then
			local d = foot.dividers[i]
			if not d then
				d = WC.Style.Unsnapped((window.NineSlice or window):CreateTexture(nil, "OVERLAY", nil, 1))
				d:SetTexture(FOOT_ART:format("Divider"))
				d:SetSize(FOOT_DIVIDER[1], FOOT_DIVIDER[2])
				foot.dividers[i] = d
			end
			d:ClearAllPoints()
			d:SetPoint("TOP", window, "BOTTOMRIGHT", -(x + FOOT_GAP / 2), 0.5)
			x = x + FOOT_GAP
		end
	end
	for i, d in ipairs(foot.dividers) do d:SetShown(i < #buttons) end
	local inner = x - FOOT_RIGHT + FOOT_MARGIN
	foot.pieces[2]:SetWidth(math.max(1, inner - 2 * FOOT_INNER))
	for _, t in ipairs(foot.pieces) do t:SetShown(#buttons > 0) end
end

WC.Window.buildLog = buildLog
-- the page's left edge in the legend band (Jobs.lua's legend starts there)
WC.Window.LEGEND_X = LEFT - RIM
-- A page's quiet fact at the legend band's right end (Chat's context), clear of the corner grip
function WC.Window.FootFact(window)
	local fs = WC.Style.Font(window.legendBand, WC.Style.FONT.caption)
	fs:SetPoint("RIGHT", -24, 0)
	fs:SetJustifyH("RIGHT")
	return fs
end
