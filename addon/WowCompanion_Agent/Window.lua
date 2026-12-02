-- What this file needs from Agent.lua comes
-- through its named functions (WC.Companion.<verb>); what Agent.lua calls here is WC.Window.

local effectiveModules = WC.Companion.modules
local function newTranscript(...) return WC.Transcript.newTranscript(...) end

-- Tabs on the top edge, slate plaques rising from under the window's top rim
-- (PanelTopTabButtonTemplate, PanelTemplates_SetTab, as the macro frame's).
-- L1 and R1 change them (WindowKeys.lua). The tabs: the Agent's own three, then one per loaded addon that adds its
-- page (WC.Companion.AddTab), so a disabled addon has no tab.
local TAB_NAMES = { "Chat", "Settings", "Status" }
local added = {} -- { name, fill } from other addons, in the order they came
local addTab -- set once the window is built
-- name: the tab's label; fill(page): called once with the page's frame
function WC.Companion.AddTab(name, fill)
	if addTab then return addTab(name, fill) end
	added[#added + 1] = { name = name, fill = fill }
end
-- The window's layout, every margin decided here (the art carries none):
-- the rim stands on the frame's own bounds; every well is GAP inside the
-- rim's inner edge, GAP below the title rule's foot (three sides alike), and GAP
-- apart; their feet leave room for the legend's strip (FOOT, Jobs.lua).
-- tools/make_frame_art.py draws the window at these numbers to check them.
local RIM, TOP = 6, 28 -- the rim's width; the top pieces' height (title band and rule)
local BAND = 22.6 -- the title band's foot, where the art's rule begins
local GAP = 7
local RULE_FOOT, FOOT = 25.6, 20 -- RULE_FOOT: the title rule's foot
local WELL_TOP = RULE_FOOT + GAP

-- The window's foot, with the keyboard and mouse: what the window offers to
-- press (the agent's offer, Cancel newest; Jobs.lua) hangs below its bottom rim
-- on a drawer of the window's own make (tools/make_foot_art.py, Foot-*): the
-- rim runs on straight across it, the drawer's own rim bends up into it at
-- each side, inside it the title band's dark slate. Shown only while there is
-- something to press. Three pieces, each anchored to the next (placed apart, a
-- pixel column fell between): the joins reach FOOT_SIDE outside the drawer's
-- sides and FOOT_INNER inside them, and each runs from the rim's inner edge
-- (RIM over the window's bottom) to the drawer's foot, FOOT_DEPTH under it.
local FOOT_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Foot-%s-1]]
local FOOT_DEPTH, FOOT_SIDE, FOOT_INNER = 24, 9, 11
local FOOT_H = RIM + FOOT_DEPTH + 0.5 -- the art's height
-- the drawer's right side FOOT_RIGHT in from the window's, its buttons
-- FOOT_MARGIN in from its sides, each its words' width and FOOT_PAD each side,
-- FOOT_GAP apart with a divider (Foot-Divider, FOOT_DIVIDER wide and long)
-- hanging from the rim between each two
local FOOT_RIGHT, FOOT_MARGIN, FOOT_PAD, FOOT_GAP = 30, RIM + 5, 9, 10
local FOOT_DIVIDER = { 4, 14 }
-- The tabs (tools/make_tab_art.py), each on one PLAQUE-sized piece, its top
-- PLAQUE_UP above the window's top; the tab itself spans the piece from x 3 to
-- 77. An idle tab is a plaque behind the rim, its head IDLE_HEAD down the
-- piece, its foot under the rim. The chosen tab is the rim itself rising RISE
-- over the window's top round the title band (Tab-Chosen-*: its joins reach
-- JOIN_SIDE outside its sides and JOIN_INNER inside them, its middle
-- stretched; JOIN_H tall, down to the title rule's foot). The first piece is
-- TABS_X in; each next STEP on. The focus glow (FocusArt.lua) is drawn for
-- these numbers.
local TAB_ART = [[Interface\AddOns\WowCompanion_Agent\Art\Tab-%s-4]]
local PLAQUE_W, PLAQUE_H, PLAQUE_UP = 80, 34, 30
local IDLE_HEAD = 7
local RISE, JOIN_SIDE, JOIN_INNER = 26, 8, 12.5
local JOIN_H = RISE + 1 + RULE_FOOT
-- the chosen tab's three columns: { art, x from its plaque piece's left, width },
-- each from RISE + 1 over the window's top, JOIN_H tall
local CHOSEN = {}
do
	local x = 3 - JOIN_SIDE
	for _, p in ipairs({ { "Left", JOIN_SIDE + JOIN_INNER }, { "Run", PLAQUE_W - 6 - 2 * JOIN_INNER },
		{ "Right", JOIN_INNER + JOIN_SIDE } }) do
		CHOSEN[#CHOSEN + 1] = { TAB_ART:format("Chosen-" .. p[1]), x, p[2] }
		x = x + p[2]
	end
end
local TABS_X, STEP = 32, 80
-- a tab button: the plaque's idle height over the rim, centred on it, as wide
-- as leaves PanelTemplates_AnchorTabs' 3 between two a STEP apart
local TAB_W, TAB_H = STEP - 3, PLAQUE_UP - IDLE_HEAD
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
local TAB_FONT_LIT = nameFont("WowCompanionTabFontChosen", NAME_LIT)
local INSET = 4 -- the wells' border, as wide as its art
-- every well's floor (its stone) starts WC.Style.FLOOR in; started at INSET,
-- the border's fade lay on the dark panel and drew a dark line along the
-- wells' inner edge (measured, 2026-11-12)
local FLOOR = WC.Style.FLOOR
-- the title: a soft old gold, not Blizzard's bright yellow: the window's bronze lit
local TITLE = { 0.90, 0.79, 0.55 }
local CLOSE, CLOSE_PAD = 14, 3 -- the close button, inside the title band, CLOSE_PAD from the rim

-- Our own frame art (tools/make_frame_art.py) on an owner's NineSlice pieces,
-- on the owner's bounds: every piece rim wide, the top corners and edge top
-- tall, so a corner and the edge beside it share their pixels on screen.
local ART = [[Interface\AddOns\WowCompanion_Agent\Art\%s-%s-22]]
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
-- the bar to the edge. Returns the bar's column, its arrows and the top shadow.
local function chatInsides(chatWell, messages)
	local EDGE = INSET
	local level = chatWell:GetFrameLevel()
	-- the floor under the wall's foot, where the turns' stone (from EDGE) does
	-- not reach: the darker slate, as the player's turns are
	local floor = chatWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(floor, "you")
	floor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	floor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	messages.scroll:ClearAllPoints()
	messages.scroll:SetPoint("TOPLEFT", chatWell, "TOPLEFT", EDGE, -EDGE)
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
	return column, up, down, lip
end

local function buildTabs(frame, messages)
	local pages = {}
	-- every page but Chat stands in a page well of its own, an inset over
	-- both wells' area (anchored below, once the wells exist)
	local function page()
		local p = CreateFrame("Frame", nil, frame)
		p:Hide()
		return p
	end
	pages[2], pages[3] = page(), page()

	-- Settings: Core's page (SettingsPage.lua), shown in this tab; the
	-- window's own rows are added here
	pages[2]:SetScript("OnShow", function(self) WC.SettingsPage.ShowIn(self) end)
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

	-- Status: what is running, and the problems, read fresh while the tab is looked at. Laid out
	-- as the Settings page is (WC.Style's wells): the facts' names right-aligned
	-- in a well of dark stone down the left, their values on the light stone
	-- beside it, the thick vine down the seam and the chat's vine between rows,
	-- each grown out of the spine through a joint of the vine's own. A short,
	-- colour-blind-safe word for good or bad and grey detail (WC.Style.GOOD...).
	local SPINE, SEAM, NAME_W = 170, WC.Style.SEAM, 150
	local BX, BY = WC.Style.BLEED_X, WC.Style.BLEED_Y
	local status = pages[3]
	WC.Style.PageRock(status)
	-- the names' dark well raised, as Settings' is (WC.Style.Well): the values'
	-- well lies lower and takes its shadow down its left edge, over the rows'
	-- dividers and joints, under the spine
	local names = WC.Style.Well(status, "you", WC.Style.DEEPER, true)
	names:SetPoint("TOPLEFT", status, "TOPLEFT", -BX, BY)
	names:SetPoint("BOTTOMRIGHT", status, "BOTTOMLEFT", SPINE - 2 - SEAM, -BY)
	local values = WC.Style.Well(status, "claude", nil, false, { "Top" })
	values:SetPoint("TOPLEFT", status, "TOPLEFT", SPINE - 2, BY)
	values:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT", BX, -BY)
	status.raised = names
	local rules = CreateFrame("Frame", nil, status)
	rules:SetAllPoints()
	local cast = CreateFrame("Frame", nil, status)
	cast:SetAllPoints()
	WC.Style.CastOn(cast, values, "LEFT")
	local vines = CreateFrame("Frame", nil, status)
	vines:SetAllPoints()
	local spine = WC.Style.Spine(vines, status, SPINE - 2 - SEAM / 2)
	local covers = WC.Style.SpineCovers(vines, spine)
	local ROW = 30
	local rows = {}
	-- made as the facts and problems need them, in a fight too: WC.ChildFrame
	local function row(i)
		local r = rows[i]
		if r then return r end
		r = WC.ChildFrame("Frame", status, true)
		r:SetHeight(ROW)
		-- the row's band on the values' side, dark on every other row as the
		-- chat's replies alternate; under the well's shading
		r.band = status:CreateTexture(nil, "BACKGROUND", nil, 0)
		WC.Style.Stone(r.band, i % 2 == 0 and "you" or "claude")
		r.band:SetPoint("TOPLEFT", r, "TOPLEFT", SPINE - 2, 0)
		r.band:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", BX, 0)
		if i > 1 then
			r.divider = WC.ChildFrame("Frame", rules, true)
			r.divider:SetHeight(16)
			r.divider:SetPoint("LEFT", r, "TOPLEFT", SPINE - 2 - SEAM / 2, 0)
			r.divider:SetPoint("RIGHT", r, "TOPRIGHT", BX, 0)
			WC.Style.VineLine(r.divider, "", false, false, true)
			WC.Style.VineJoin(r.divider, "Thick", "TRightFromMediumPlain", "LEFT")
		end
		r.label = WC.Style.Heading(r)
		r.label:SetPoint("RIGHT", r, "LEFT", SPINE - 18, 0)
		r.label:SetWidth(NAME_W)
		r.label:SetJustifyH("RIGHT")
		r.value = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		r.value:SetPoint("LEFT", SPINE + 10, 0)
		r.value:SetPoint("RIGHT", -8, 0)
		r.value:SetJustifyH("LEFT")
		r.value:SetWordWrap(false)
		rows[i] = r
		return r
	end
	local function refreshStatus()
		local grey, good, bad = WC.Style.GREY, WC.Style.GOOD, WC.Style.BAD
		local n = 0
		local function add(label, value)
			n = n + 1
			local r = row(n)
			r.label:SetText(label)
			r.value:SetText(value)
			r:Show()
		end
		local up = WowCompanion_IsUp and WowCompanion_IsUp()
		add("Companion app", up and good .. "connected|r"
			or bad .. "not heard from|r " .. grey .. "(is it running on the PC?)|r")
		local taken, slots = 0, 0
		if WC.Link and WC.Link.Slots then taken, slots = WC.Link.Slots() end
		add("Messages", ("%d of %d %s(a reload resets it)|r"):format(taken, slots, grey))
		local pins = WCPins and #WCPins.List() or 0
		add("Map pins", pins == 0 and grey .. "none|r" or tostring(pins))
		if WCWheel then
			local wheels = {}
			WCWheel.Each(function(key, wheel)
				wheels[#wheels + 1] = (wheel.label or key) .. " " .. grey .. "(" .. #(wheel.slots or {}) .. ")|r"
			end)
			table.sort(wheels)
			add("Wheels", #wheels > 0 and table.concat(wheels, ", ") or grey .. "none|r")
		end
		local modules = {}
		for name in pairs(effectiveModules()) do modules[#modules + 1] = name end
		table.sort(modules)
		add("My modules", #modules > 0 and table.concat(modules, ", ") or grey .. "none|r")
		local blocked = WowCompanionAgentDB.blocked or {}
		local b = blocked[#blocked]
		add("Blocked actions", b and bad .. ("%d kinds|r %slast %s: %s x%d|r"):format(#blocked, grey,
			date("%H:%M", b.at or 0), b.what, b.count or 1) or good .. "none|r")
		local plist = {}
		for _, p in ipairs(WC.ProviderProblems and WC.ProviderProblems() or {}) do
			plist[#plist + 1] = ("%s/%s: %s"):format(p.cap, p.provider, p.why)
		end
		add("Addon links", #plist == 0 and good .. "all working|r" or bad .. table.concat(plist, "; ") .. "|r")
		-- the export's sections that failed when it was last written (Export.lua)
		local failed = WowCompanionAgentDB.exportFailures
		add("Export", failed and bad .. ("%d part%s failed|r %s%s|r"):format(#failed,
			#failed == 1 and "" or "s", grey, failed[1]) or good .. "whole|r")
		add("Combat", InCombatLockdown() and bad .. "yes|r " .. grey .. "(changes wait until it ends)|r" or "no")
		-- the problems said in chat (WC.Problem), newest first, as many as fit
		-- the page a row each
		local problems = WC.Problems()
		add("Problems", #problems == 0 and good .. "none|r" or ("%d %s(newest first; each said once in chat)|r"):format(#problems, grey))
		local room = math.floor((pages[3]:GetHeight() or 0) / ROW) - n
		for i = 1, math.min(#problems, room) do
			add(date("%H:%M", problems[i].at), bad .. problems[i].text .. "|r")
		end
		for i = n + 1, #rows do rows[i]:Hide() rows[i].band:Hide() if rows[i].divider then rows[i].divider:Hide() end end
		for i = 1, n do rows[i].band:Show() end
		for i = 2, n do rows[i].divider:Show() end
		-- the rows share the page's height, so the card is filled to its foot
		local h = math.max(ROW, math.floor((pages[3]:GetHeight() or 0) / n))
		for i = 1, n do
			rows[i]:ClearAllPoints()
			rows[i]:SetPoint("TOPLEFT", 0, -(i - 1) * h)
			rows[i]:SetPoint("TOPRIGHT", 0, -(i - 1) * h)
			rows[i]:SetHeight(h)
		end
	end
	local since = 0
	pages[3]:SetScript("OnShow", function() since = 0 refreshStatus() end)
	WC.Style.OverShade(pages[3], { rules, cast, vines, covers })
	pages[3]:SetScript("OnUpdate", function(_, dt)
		since = since + dt
		if since > 1 then since = 0 refreshStatus() end
	end)

	-- The conversations' tabs, a strip standing on the chat's border, no well
	-- of its own. Chat tab only.
	local well = CreateFrame("Frame", nil, frame)
	well:SetPoint("TOPLEFT", RIM + GAP, -WELL_TOP)
	well:SetPoint("TOPRIGHT", -(RIM + GAP), -WELL_TOP)
	well:SetHeight(WC.ConvLooks.HEIGHT)
	frame.chatParts = frame.chatParts or {}
	table.insert(frame.chatParts, well)
	-- The transcript sits in a well of its own under them, with its scroll
	-- arrows inside it; the raised frame around them keeps only the waiting line.
	local chatWell = inset(frame)
	chatWell:SetPoint("TOPLEFT", well, "BOTTOMLEFT")
	table.insert(frame.chatParts, chatWell)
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
	askWell:SetPoint("BOTTOMLEFT", RIM + GAP, RIM + FOOT)
	askWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), RIM + FOOT)
	askWell:SetHeight(ASK_H)
	local askFloor = askWell:CreateTexture(nil, "BACKGROUND", nil, 1)
	WC.Style.Stone(askFloor, "you")
	askFloor:SetPoint("TOPLEFT", FLOOR, -FLOOR)
	askFloor:SetPoint("BOTTOMRIGHT", -FLOOR, FLOOR)
	local box = CreateFrame("EditBox", "WowCompanionAskBox", askWell)
	box:SetPoint("TOPLEFT", INSET + 6, -INSET)
	box:SetPoint("BOTTOMRIGHT", -(INSET + 6), INSET)
	-- the typed line in the bronze of a control's value, not the chat font's white
	box:SetFontObject(ChatFontNormal)
	box:SetTextColor(unpack(WC.Style.BRONZE))
	box:SetAutoFocus(false)
	box:SetHistoryLines(32)
	local hint = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	hint:SetPoint("LEFT")
	hint:SetPoint("RIGHT")
	hint:SetJustifyH("LEFT")
	hint:SetWordWrap(false)
	hint:SetTextColor(unpack(WC.Style.DIM))
	local function paintHint()
		hint:SetText(("Ask %s: type, then Enter (Tab: another conversation)"):format(WC.Conversations.Label(WowCompanion_ViewSlot())))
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
			chatWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), RIM + FOOT + (mouse and ASK_H + GAP or 0))
		end)
	end
	chatWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), RIM + FOOT)
	WC.Module("RequestBox"):On("INPUT_MODE", frame.placeAsk)
	local column, up, down, lip = chatInsides(chatWell, messages)
	for _, part in ipairs({ column, up, down, lip }) do table.insert(frame.chatParts, part) end
	-- the d-pad scrolls the chat (WindowKeys.lua): the arrows are the mouse's
	WC.MarkIgnored(up)
	WC.MarkIgnored(down)
	-- the conversations in their well (ConvList.lua)
	WC.Companion.ConvList(frame, well)

	-- each message's own panel (Jobs.lua) docks at the bottom of the chat well
	frame.chatWell = chatWell

	-- the page well, over both wells' area, for the other tabs
	local pageWell = inset(frame)
	pageWell:SetPoint("TOPLEFT", well, "TOPLEFT")
	pageWell:SetPoint("BOTTOMRIGHT", -(RIM + GAP), RIM + FOOT)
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
		tab.plaque:SetSize(PLAQUE_W, PLAQUE_H)
		tab.plaque:SetPoint("TOPLEFT", tab, "BOTTOMLEFT", -(PLAQUE_W - TAB_W) / 2, PLAQUE_UP)
		-- and its chosen art, placed once and shown when chosen (no anchor
		-- changes then: SelectTab runs as a fight begins)
		tab.joined = {}
		for _, c in ipairs(CHOSEN) do
			local t = (frame.NineSlice or frame):CreateTexture(nil, "OVERLAY")
			t:SetTexture(c[1])
			t:SetSize(c[3], JOIN_H)
			t:SetPoint("TOPLEFT", tab.plaque, "TOPLEFT", c[2], -(PLAQUE_UP - RISE - 1))
			tab.joined[#tab.joined + 1] = t
		end
		-- under the mouse, the idle plaque added over itself, as Blizzard's tabs
		-- light (the chosen tab is disabled, so never lit)
		WC.Style.Hover(tab, tab.plaque, TAB_ART:format("Idle"), 0.4)
		tab:SetNormalFontObject(TAB_FONT)
		tab:SetHighlightFontObject(TAB_FONT_HL)
		-- every tab is TAB_W wide: the template's resize on show and on a display
		-- change goes, since sizing a protected tab is refused in a fight (the
		-- window shown by secure code there, 2026-11-27)
		tab:SetScript("OnShow", nil)
		tab:SetScript("OnEvent", nil)
		tab:UnregisterAllEvents()
		tab:SetSize(TAB_W, TAB_H)
		names[i] = name
		tab:SetID(i)
		tab:SetText(name)
		tab.Text:SetParent(words)
		-- L1 outside the first tab, R1 outside whichever is last (SelectTab)
		if i == 1 then WC.Window.KeyGlyph(tab, "PADLSHOULDER"):SetPoint("RIGHT", tab, "LEFT", -KEY_GAP, 0) end
		tab.keyNext = WC.Window.KeyGlyph(tab, "PADRSHOULDER")
		tab.keyNext:SetPoint("LEFT", tab, "RIGHT", KEY_GAP, 0)
		-- the rest follow the first, put by PanelTemplates_AnchorTabs
		if i == 1 then tab:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", TABS_X + (PLAQUE_W - TAB_W) / 2, 0) end
		-- in a fight the window is the Chat tab alone
		tab:SetScript("OnClick", function(self)
			if not InCombatLockdown() then frame.SelectTab(self:GetID()) end
		end)
		tab:SetFrameLevel(frame:GetFrameLevel())
		WC.MarkFocusable(tab)
		PanelTemplates_SetNumTabs(frame, i)
		return i
	end
	for _, name in ipairs(TAB_NAMES) do makeTab(name) end
	addTab = function(name, fill)
		local i = makeTab(name)
		if not i then return end
		pages[i] = page()
		place(pages[i])
		local ok, err = pcall(fill, pages[i])
		if not ok then pages[i].failed = tostring(err) end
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
		-- the page's name in the title, as Collections does
		if frame.SetTitle then frame:SetTitle(chat and "Companion" or names[id]) end
		messages.scroll:SetShown(chat)
		for _, part in ipairs(frame.chatParts or {}) do part:SetShown(chat) end
		frame.placeAsk()
		pageWell:SetShown(not chat)
		for i, p in pairs(pages) do p:SetShown(i == id) end
		frame.placeLip()
	end
	frame.pages = pages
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
	-- on screen with its tabs, the chosen one standing this far over the top,
	-- and its foot, hanging this far under the bottom
	frame:SetClampedToScreen(true)
	frame:SetClampRectInsets(0, 0, RISE, -FOOT_DEPTH)
	frame:Hide()
	WC.Style.NoPortrait(frame)
	-- our wells take the template's inset's place
	if frame.Inset then frame.Inset:Hide() end
	if frame.SetTitle then frame:SetTitle("Companion") end
	-- our border and title bar over the template's, on the frame's bounds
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
	-- the title centred in the band, between the close button and its mirror
	local bar = frame.TitleContainer
	if bar then
		bar:ClearAllPoints()
		bar:SetPoint("TOPLEFT", frame, "TOPLEFT", RIM + CLOSE_PAD + CLOSE, -RIM)
		bar:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -(RIM + CLOSE_PAD + CLOSE), -BAND)
		if bar.TitleText then
			bar.TitleText:ClearAllPoints()
			bar.TitleText:SetPoint("LEFT")
			bar.TitleText:SetPoint("RIGHT")
			bar.TitleText:SetTextColor(unpack(TITLE))
		end
	end
	-- our close button inside the title band's right end, centred in it; the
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
		bar:SetScript("OnDragStart", function() if not InCombatLockdown() then frame:StartMoving() end end)
		bar:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)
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
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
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
	function frame.SetWindowScale(k)
		if InCombatLockdown() then return end
		WowCompanionAgentDB.windowScale = k ~= 1 and k or nil
		frame:SetScale(k)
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
	local words = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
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
-- the middle of the strip under the wells, for the legend (Jobs.lua)
WC.Window.FOOT_MID = RIM + FOOT / 2
-- the chat well's left edge, the outside of its border
WC.Window.CHAT_LEFT = RIM + GAP
