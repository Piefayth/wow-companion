-- Agent side panel in the Chat tab (WC.Panel): a sibling Blizzard-focusable frame
-- (WowCompanionPanel, parented to UIParent and anchored over the right 45% well of
-- WowCompanionLog on Style.SPLIT = 0.55 with Style.Spine down the seam). Runs the Companion
-- window's shared WC.Pages application language in context (Compendium, Errands, Counter,
-- Settings and composed sections) through Core's Style parts, WC.Nav, WC.Lines, WC.MapView,
-- WC.Chart, WC.LiveValue and WC.ConvMenu. Every control acts locally and immediately; nothing
-- in the panel messages the agent.
--
-- Input contract (docs/ui-style.md, docs/proposals/input-ux.md):
--   Controller (real Blizzard FrameControlsManager focus):
--     New panels arrive passively while Chat keeps focus (L2/R2 jumps natively between
--       WowCompanionLog and WowCompanionPanel, moving the bronze FrameGlow and Blizzard's
--       jump hints; both panes stay at full opacity while either holds focus, fading together
--       only when neither is focused).
--     Chat focused: no row lamp lit in panel; Cross is free on Chat, Circle closes window,
--       Hold Square and release to cancel, Triangle opens More, D-pad scrolls / changes conversation.
--     Panel focused (WC.Nav): panel glows, Style.Lamp lights the one cursor row;
--       drilled-in sub-places show Style.Trail inside the panel well; Up/Down walks Style.List
--       (or scrolls); Left/Right steps views (Style.Chips) at any stack depth; Cross is WC.RowCross;
--       Circle pops one level (or closes the Companion window at root out of combat, keeping the
--       panel open; L2 returns to Chat; More -> Close panel dismisses the panel); Square is Guide me;
--       Triangle is More.
--   Mouse:
--     Direct clicks inside panel at any time; Chat header band keeps conversations clickable,
--     drilled-in sub-places show Style.Trail at the top of the panel well. Doors and commands light
--     with Lamp on hover and act on one click (protected macros through WCToolClick inside the
--     player's press); things select on click, stay lit, open on double-click, and show named
--     Style.Button verbs anchored to the panel's bottom. Right-click opens More.
local S = WC.Style
local PB = WC.PanelBuild

WC.Panel = WC.Panel or {}
local P = WC.Panel

local K = WC.Kept("Agent/Panel")
K.historyLimit = 10
K.drafts = K.drafts or {}
-- slot -> true: a reload asked for this session (a look's, a `reload` step's, Link's running low),
-- the Reload UI action on top of that conversation's panel until the reload itself clears it
K.reload = K.reload or {}

local RIM, RULE_FOOT, FOOT_TOP, ASK_H = 6, 37, 41, 28
local CHART_LEAST = 110
local LIVE_TICK = 0.5

local function dbPanels()
	if type(WowCompanionAgentDB) ~= "table" then return {} end
	WowCompanionAgentDB.panels = WowCompanionAgentDB.panels or {}
	return WowCompanionAgentDB.panels
end

local function currentSlot()
	return WowCompanion_ViewSlot and WowCompanion_ViewSlot() or ""
end

local function slotState(slot)
	slot = slot or currentSlot()
	local all = dbPanels()
	local st = all[slot]
	if type(st) ~= "table" then
		st = { open = false, active = nil, view = nil, history = {} }
		all[slot] = st
	end
	st.history = type(st.history) == "table" and st.history or {}
	return st
end

-- the open panel's record; with none open, a reload asked for is a panel of its own
local RELOAD_ONLY = { spec = { title = "Reload" } }
local function activeRecord(slot)
	local draft = K.drafts[slot or currentSlot()]
	if draft and not draft.dismissed then return draft end
	local st = slotState(slot)
	if st.open and st.active then return st.history[st.active] end
	if K.reload[slot or currentSlot()] then return RELOAD_ONLY end
end

local function copyData(v)
	if type(v) ~= "table" then
		if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then return v end
		return nil
	end
	local out = {}
	for k, val in pairs(v) do
		local c = copyData(val)
		if c ~= nil then out[k] = c end
	end
	return out
end

local R = WC.Row

-- Forward declarations
local draw, layout, ensureUI, pushPlace, pushAddress, popPlace, popTo, openHistory, closePanel, selectHistory, openInTab

function P.Frame()
	return K.ui and K.ui.root or _G.WowCompanionPanel
end

-- Activity alone never changes panel geometry.
function P.SetRunCaption(slot, caption)
	local ui = K.ui
	if not ui or not ui.run or slot ~= currentSlot() or not ui.root:IsShown() or not P.IsOpen(slot) then return end
	local literal = (caption or ""):gsub("[\r\n]", " "):gsub("|", "||")
	ui.run:SetText(literal)
end

function P.Prepare(frame)
	return ensureUI(frame or (WC.Companion and WC.Companion.built and WC.Companion.built()))
end

function P.Focused()
	if WC.Mouse() then return false end
	local root = P.Frame()
	return root ~= nil and root:IsShown() and WC.IsFocused(root)
end

function P.Focus()
	local root = P.Frame()
	if not (root and root:IsShown()) or WC.Mouse() or InCombatLockdown() then return end
	if WC.ReturnFocus then WC.ReturnFocus(root) end
end

openInTab = function(addr)
	if not (addr and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(addr)) then return false end
	local slot = currentSlot()
	local title = P.Title(slot) or "Panel"
	local from = {
		key = "chat:panel:" .. slot,
		tab = "Chat",
		trail = { "Chat", title },
		back = function()
			if WC.Companion and WC.Companion.ShowTab then WC.Companion.ShowTab("Chat") end
			if not WC.Mouse() and P.IsOpen() then P.Focus() end
		end,
	}
	return WC.Pages.OpenInTab(addr, from)
end

-- The panel owns its row and dock surfaces through WC.RowPressSurface:
-- the place a verb was laid for, its draws, the pointer on a command, a right click's menu; named for
-- WCToolClick, which runs a clicked secure act inside the player's press
local owner = K.owner or { name = "Panel" }
K.owner = owner
function owner:Top() return K.nav and K.nav:Top().place end
function owner:Draw() draw() end
function owner:Later() C_Timer.After(0.1, draw) end
function owner:Hover(marker, on)
	local ident = marker.entry and marker.entry.ident
	if on then K.hovered = ident elseif K.hovered == ident then K.hovered = nil end
	draw()
end
function owner:VerbMenu(entry, marker)
	local menu = P.RowMenu(entry)
	if #menu > 0 then WC.ConvMenu.Show(menu, K.panel, P.Frame()) end
end
WC.RowOwner(owner.name, owner)

local address = WC.Row.Address
local function rowOpen(it)
	local addr = address(it)
	if addr then return { words = it.name, fn = function() pushAddress(addr, it.name) end } end
	local place = it.dest and it.dest.place
	if place then return { words = it.dest.title or place.title or it.name, fn = function() pushPlace(place) end } end
end

local cross = WC.RowCross(K, {
	row = function() return P.Chosen() end,
	active = function() return P.Focused() end,
	open = rowOpen,
	draw = function() draw() end,
	later = function() C_Timer.After(0.1, draw) end,
	rowOf = function(ident) return K.list and K.list:RowOf(ident) end,
})
local function cancelHold() cross.Cancel() end

-- Build or reuse WowCompanionPanel (UIParent sibling focus root) and its unprotected content
-- container (dev-load safe; never creates protected frames during combat lockdown).
ensureUI = function(frame)
	if not frame then return nil end
	if K.ui and K.ui.frame == frame then return K.ui end
	if InCombatLockdown() and not _G.WowCompanionPanel then
		WC.AfterCombat(function()
			layout()
			if P.IsOpen() then draw() end
		end)
		return nil
	end

	local ui = { frame = frame }
	local root = _G.WowCompanionPanel
	if not root then
		local made, created = pcall(CreateFrame, "Frame", "WowCompanionPanel", UIParent,
			"FocusFramesInterfaceTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
		root = made and created or CreateFrame("Frame", "WowCompanionPanel", UIParent)
		root:Hide()
	end
	root:SetFrameStrata(frame:GetFrameStrata() or "DIALOG")
	root:SetFrameLevel((frame:GetFrameLevel() or 20) + 5)
	if frame.GetScale and root.SetScale then root:SetScale(frame:GetScale() or 1) end
	root:EnableMouse(false)
	if WC.FocusArt and WC.FocusArt.Dress then WC.FocusArt.Dress(root) end
	-- Single permanent protected 1x1 focus stop for WowCompanionPanel (matches WCWindowStop)
	local stop = _G.WCPanelStop
	if not stop then
		local sm, s = pcall(CreateFrame, "Button", "WCPanelStop", root, "SecureFrameTemplate")
		stop = sm and s or CreateFrame("Button", "WCPanelStop", root)
		stop:SetSize(1, 1)
		stop:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT")
		stop:EnableMouse(false)
	end
	WC.MarkFocusable(stop)
	WC.HoldCursor(stop)
	root.panelStop = stop
	WC.MarkFocusable(root)
	if WC.Window and WC.Window.PanelFightReady then WC.Window.PanelFightReady(root, frame) end
	ui.root = root
	ui.rock = root

	local panel = WC.ChildFrame("Frame", root, true)
	ui.well = S.Well(panel, "claude")
	ui.well:SetAllPoints()
	panel:SetAllPoints()
	WC.MarkIgnored(panel)
	ui.panel = panel

	-- Spine + covers on the seam, standing over the window's top/bottom shadows (Style.OVER_SHADE).
	local spineHost = WC.ChildFrame("Frame", frame, true)
	WC.MarkIgnored(spineHost)
	spineHost:SetAllPoints()
	spineHost:SetFrameLevel(frame:GetFrameLevel() + S.OVER_SHADE)
	spineHost:Hide()
	ui.spineHost = spineHost
	ui.spine = WC.ChildFrame("Frame", spineHost, true)
	ui.spine:SetWidth(16)
	S.VineLine(ui.spine, "Thick", true, true, true)
	ui.covers = S.SpineCovers(spineHost, ui.spine)
	ui.covers:SetFrameLevel(spineHost:GetFrameLevel() + 2)

	-- Panel title (depth 1) and breadcrumb trail (depth > 1), inside the well in both input modes.
	ui.title = S.Font(panel, S.FONT.title)
	ui.title:SetJustifyH("LEFT")
	ui.title:SetWordWrap(false)
	ui.run = S.Font(panel, S.FONT.caption, S.DIM)
	ui.run:SetJustifyH("RIGHT")
	ui.run:SetWordWrap(false)
	ui.run:SetWidth(112)
	ui.status = S.Font(panel, S.FONT.caption, S.DIM)
	ui.status:SetJustifyH("RIGHT")
	ui.status:SetWordWrap(false)
	local subHead = WC.ChildFrame("Frame", panel, true)
	subHead:SetHeight(S.SIZE.title + S.CLEAR)
	ui.status:SetPoint("RIGHT", panel, "TOPRIGHT", -S.PANEL_PAD,
		-S.PANEL_PAD - subHead:GetHeight() / 2 + S.HeadLine(S.SIZE.caption))
	subHead:Hide()
	ui.subHead = subHead
	ui.subHeader = WC.PageHeader(subHead, { back = function() popPlace() end,
		pick = function(c) if c.at then popTo(c.at) end end })

	-- Unroll the inset below the title without resizing the actual map or plot.
	-- Its lower edge is also the top of the reading area.
	ui.inset = WC.ChildFrame("Frame", panel, true)
	ui.inset:SetPoint("TOPLEFT")
	ui.inset:SetPoint("TOPRIGHT")
	ui.inset:SetHeight(1)
	ui.chips = S.Chips(ui.inset)
	ui.chips:Hide()

	-- Upper visual components: MapView and Chart
	ui.mapView = WC.MapView(ui.inset)
	ui.mapView:Hide()
	ui.chart = WC.Chart(ui.inset)
	ui.chart:Hide()

	-- Right-click anywhere on the panel opens More (ConvMenu)
	panel:EnableMouse(true)
	panel:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" then
			local menu = P.RowMenu(P.Chosen())
			if #menu > 0 then WC.ConvMenu.Show(menu, panel, root) end
		end
	end)

	-- Scrollable content area (TipBlock + Lines + Compare tables + Style.List)
	local scrollHost = WC.ChildFrame("Frame", panel, true)
	ui.scrollHost = scrollHost
	ui.host = WC.ScrollHost(scrollHost)
	local content = ui.host.content
	ui.scroll, ui.content = ui.host.scroll, content
	local page = WC.ChildFrame("Frame", content, true)
	ui.page = page
	local group = WC.Motion.Group(content)
	ui.motion, ui.fades = group, group:Ink()
	local progress = group:Track({ curve = "carry", value = 1 })
	ui.progress = progress
	ui.scroller = group:Scroll(ui.scroll, content, function()
		ui.inset:SetHeight(progress:Blend(ui.fromTop, ui.top))
	end)
	ui.scroll:HookScript("OnScrollRangeChanged", function() ui.scroller:RangeChanged() end)
	-- Replacement rows already have their measured height. While the
	-- scroll child shrinks, keep the viewport inside that shorter page.
	local function view()
		local y, height = ui.scroll:GetVerticalScroll(), ui.scroll:GetHeight()
		local at = math.min(y, math.max(0, page:GetHeight() - height))
		page:SetPoint("TOPLEFT", content, "TOPLEFT", 0, at - y)
		ui.list:View(at, height)
	end
	group:OnCommit(function()
		if not ui.sizing and not ui.scroller:NeedsCommit() then return end
		if not group:CanMove(ui.inset) or not group:CanMove(page) then return end
		ui.sizing = not progress:Settled()
		ui.inset:SetClipsChildren(ui.sizing and ui.fromTop ~= ui.top)
		content:SetClipsChildren(ui.sizing and ui.fromBody < ui.body)
		ui.scroller:Commit(progress:Blend(ui.fromBody, ui.body))
		view()
		ui.host:Overflow()
	end)

	ui.tipBlock = S.TipBlock(page)
	ui.lines = WC.Lines(page)
	ui.tableLines = WC.Lines(page)
	ui.list = S.List(page,
		function(it) P.OnChoose(it) end,
		function(it) P.OnOpen(it) end,
		function(it, row)
			local menu = P.RowMenu(it)
			if #menu > 0 then WC.ConvMenu.Show(menu, row or panel, root) end
		end
	)
	-- Mouse verb dock anchored to bottom of panel (targets never shift while data loads).
	ui.verbs = WC.VerbDock(panel, owner, { wrap = true })
	ui.dock, ui.dockButtons = ui.verbs.frame, ui.verbs.buttons
	ui.dock:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", S.PANEL_PAD, S.PANEL_PAD)
	ui.dock:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -S.PANEL_PAD, S.PANEL_PAD)
	ui.dock:Hide()
	ui.scroll:HookScript("OnVerticalScroll", function(scroll)
		if not WC.Motion.Writing(scroll) then view() end
	end)

	K.ui, K.panel, K.list = ui, panel, ui.list
	WC.KeptHook(K, "size", frame, "OnSizeChanged", function()
		if P.IsOpen() then layout(frame); draw() end
	end)
	WC.KeptHook(K, "winHide", frame, "OnHide", function()
		if not InCombatLockdown() and not frame:IsShown() and root:IsShown() then
			root:Hide()
		end
	end)
	return ui
end

-- Navigation stack for the panel (depth 1 = active panel root; depth > 1 = linked page / sub-page / history).
local function ensureNav()
	local rec = activeRecord()
	if not rec then K.nav = nil; return nil end
	local rootId = rec.draft and "root:live" or rec == RELOAD_ONLY and "root:reload" or "root:" .. tostring(slotState().active)
	if not K.nav or K.nav:Entry(1).place.id ~= rootId then
		local title = (rec.spec and (rec.spec.title or rec.spec.to)) or "Panel"
		K.nav = WC.Nav.New({ id = rootId, title = title, spec = rec.spec })
		K.nav:Entry(1).filter = (rec.draft and rec or slotState()).view
	end
	return K.nav
end

local function setView(nav, key)
	nav:Top().filter = key
	if nav:Depth() == 1 then
		local rec = activeRecord()
		local st = rec.draft and rec or slotState()
		st.view = key
	end
	K.chosen = nil
	if K.ui then K.ui.motion:Reset(); K.ui.list:Reset(); K.ui.scroll:SetVerticalScroll(0) end
	draw()
end

local function currentPlace()
	local nav = ensureNav()
	return nav and nav:Top().place or nil
end

local function buildCurrent()
	local nav = ensureNav()
	local top = nav and nav:Top()
	local place = top and top.place
	if not place then return nil end
	if place.isHistory then
		local st = slotState()
		return PB.HistoryPlace(st.history, st.active, function(idx) selectHistory(idx) end)
	end
	local isRoot = nav:Depth() == 1
	local built
	if place.address then
		built = WC.Pages and WC.Pages.Resolve and WC.Pages.Resolve(place.address, { viewKey = top.filter, owner = top })
		if not built then
			built = {
				address = place.address,
				title = place.title or place.address,
				lines = { { kind = "head", text = "PAGE" }, { text = place.address, value = "Unavailable", kind = "dim" } },
				items = {},
				hasLive = false,
			}
		end
	else
		built = PB.Build(place.spec, top.filter, {
			draft = isRoot and place.id == "root:live",
			reload = isRoot and K.reload[currentSlot()],
			openInTab = openInTab,
		})
	end
	place.title = built.title or place.title
	if isRoot and built.title then
		local rec = activeRecord()
		if rec then rec.title = built.title end
	end
	return built
end

local function layoutRows(page)
	local built = setmetatable({ items = R.Displays(page.items) }, { __index = page })
	local rows = built.items
	if page.flow and #page.flow > 0 then
		rows = {}
		for _, part in ipairs(page.flow) do
			if part.lines then rows[#rows + 1] = R.Block { block = part.lines }
			else
				for i = part.items[1], part.items[2] do rows[#rows + 1] = built.items[i] end
			end
		end
	end
	built.laid = rows
	return built
end

function P.Chosen()
	if not (K.built and K.chosen and K.list) then return nil end
	local items = K.built.laid
	local i = K.list:Find(items, K.chosen)
	return i and items[i] or nil
end

local function activeLit()
	if WC.Mouse() then
		return K.hovered or K.chosen
	end
	return P.Focused() and K.chosen or nil
end

-- Sync map pin/stop highlight with the currently lit list row: a mark stands for a thing, the lit
-- row's key (a mark picked lights the thing's first row: its identity is its key)
local function syncMapSelection(built)
	if not (built and built.map) then return end
	local lit, items = activeLit(), built.laid
	local at = lit ~= nil and K.list and K.list:Find(items, lit)
	local key = at and items[at].key
	if not key then return end
	local matched = false
	for _, stage in ipairs(built.stages or { built.map }) do
		for _, s in ipairs(stage.stops or {}) do
			if s.key == key then built.map, matched = stage, true break end
		end
		if matched then break end
	end
	for _, m in ipairs(built.map.marks or {}) do
		if m.key == key then matched = true break end
	end
	if not matched then return end
	for _, s in ipairs(built.map.stops or {}) do s.chosen = (s.key == key) end
	for _, m in ipairs(built.map.marks or {}) do m.lit = (m.key == key) end
end

local function hideSurfaces()
	if InCombatLockdown() then return end
	if K.ui and K.ui.dockButtons then
		for _, b in ipairs(K.ui.dockButtons) do
			if b.surface then b.surface:Disarm(); b.surface:Hide() end
		end
	end
	if K.list and K.list.rows then
		for _, r in ipairs(K.list.rows) do
			if r.surface then r.surface:Disarm(); r.surface:Hide() end
		end
	end
end

-- Sync secure combat attributes (per-conversation panel presence, active index, and
-- panelWant) onto WowCompanionLog whenever unlocked, so WCTalkKey, L1/R1, and D-pad
-- Left/Right hide/show WowCompanionPanel cleanly during combat lockdown.
local function syncCombatAttrs(frame)
	frame = frame or (WC.Companion and WC.Companion.built and WC.Companion.built())
	if not frame or InCombatLockdown() or not frame.SetAttribute then return end
	local list = WC.Conversations and WC.Conversations.list or {}
	local view = currentSlot()
	local curIdx = 1
	for i, s in ipairs(list) do
		if s == view then curIdx = i end
		frame:SetAttribute("convPanel" .. i, P.IsOpen(s) and true or false)
	end
	frame:SetAttribute("convCount", #list)
	frame:SetAttribute("convIdx", curIdx)
	frame:SetAttribute("panelWant", P.IsOpen(view) and true or false)
end

-- Lay out Chat transcript + spine + WowCompanionPanel over the right 45% well.
layout = function(frame)
	frame = frame or (WC.Companion and WC.Companion.built and WC.Companion.built())
	if not frame then return end
	local ui = ensureUI(frame)
	if not ui then return end
	local chatTab = (frame.currentTab or 1) == 1
	local show = chatTab and P.IsOpen()
	local mouse = WC.Mouse()
	local cw = frame.chatWell
	local askWell, footRule = frame.askWell, frame.footRule
	local locked = InCombatLockdown()

	if not locked then syncCombatAttrs(frame) end

	local m = _G.GamepadMode and _G.GamepadMode.FrameControlsManager
	local wantRoot = frame:IsShown() and show
	local showRoot = wantRoot and (ui.root:IsShown() or mouse or not m or m.isUIFocused == true)
	if showRoot and not ui.root:IsShown() and activeRecord().draft then
		showRoot = (mouse or WC.IsFocused(frame)) and not (WC.ConvMenu and WC.ConvMenu.Open and WC.ConvMenu.Open())
	end

	local roomW = math.max(200, (frame:GetWidth() or 760) - 2 * RIM)
	local leftW = math.floor(roomW * S.SPLIT)
	local seam = S.SEAM
	local rightW = math.max(120, roomW - leftW - seam)
	ui.width = rightW

	if locked then
		if ui.root:IsShown() ~= showRoot then
			WC.AfterCombat(function()
				layout()
				if P.IsOpen() then draw() end
			end)
		end
		if mouse then ui.panel:SetShown(showRoot) end
	else
		ui.panel:Show()
		ui.root:SetFrameStrata(frame:GetFrameStrata() or "DIALOG")
		ui.root:SetFrameLevel((frame:GetFrameLevel() or 20) + 5)
		if frame.GetScale and ui.root.SetScale then ui.root:SetScale(frame:GetScale() or 1) end
		ui.root:ClearAllPoints()
		-- Anchor protected WowCompanionPanel directly to WowCompanionLog (never to footRule texture).
		-- Keep anchored even while hidden so secure combat Show() opens in the exact right rect.
		ui.root:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -RIM, -RULE_FOOT)
		ui.root:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", -(RIM + rightW), FOOT_TOP)
		if showRoot then
			WC.ShowPassive(ui.root)
		elseif ui.root:IsShown() then
			local wasPanel = not mouse and WC.IsFocused(ui.root)
			ui.root:Hide()
			if wasPanel and frame:IsShown() and WC.ReturnFocus and not WC.IsFocused(frame) then
				WC.ReturnFocus(frame)
			end
		end
		if frame.LeftJumpHint then
			frame.LeftJumpHint:SetAlpha(mouse and 0 or 1)
			frame.LeftJumpHint:ClearAllPoints()
			frame.LeftJumpHint:SetPoint("CENTER", frame, "BOTTOM", showRoot and -math.floor((rightW + seam) / 2) or 0, WC.Window.FOOT_MID)
		end
	end

	local visible = showRoot
	if locked and not mouse then visible = ui.root:IsShown() end
	-- A hidden Chat keeps its last width, not a temporary full-width layout.
	if cw and footRule and chatTab and frame:IsShown() then
		local inset = visible and -(rightW + seam + 6) or 0
		cw:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", inset, mouse and ASK_H or 0)
		if askWell then askWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", inset, 0) end
		if frame.messages and frame.messages.Layout then frame.messages:Layout() end
	end
	if not visible then
		ui.spineHost:Hide()
		WC.Window.RefreshPage(frame)
		hideSurfaces()
		return
	end

	local spineX = RIM + leftW + seam / 2
	ui.spineHost:SetFrameLevel(frame:GetFrameLevel() + S.OVER_SHADE)
	ui.spine:ClearAllPoints()
	ui.spine:SetPoint("TOP", frame, "TOPLEFT", spineX, -RULE_FOOT)
	if footRule then
		ui.spine:SetPoint("BOTTOM", footRule, "TOPLEFT", spineX - RIM, 0)
	else
		ui.spine:SetPoint("BOTTOM", frame, "BOTTOMLEFT", spineX, FOOT_TOP)
	end
	ui.spineHost:Show()
end

local function panelVerbs(built, it)
	if activeRecord().draft then return { { label = "Close", run = closePanel } } end
	local verbs = {}
	if it and it.kind == "thing" then
		local open = rowOpen(it)
		if open then verbs[#verbs + 1] = { label = "Open", run = open.fn } end
		local press = R.Action(it)
		if press and press.words then
			verbs[#verbs + 1] = WC.RowAction(it, press, it.ident)
		elseif R.Cant(it) then
			-- a press that cannot act now: why, where its button would stand (as a tool page's)
			verbs[#verbs + 1] = { label = R.Cant(it), disabled = true }
		end
		if it.secondary then
			verbs[#verbs + 1] = { label = it.secondary.words, run = it.secondary.fn }
		end
		local addr = address(it)
		if addr and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(addr) then
			verbs[#verbs + 1] = { label = WC.Pages.TabOf(addr) or "Open tab", run = function() openInTab(addr) end }
		end
	elseif built and built.placeSpot then
		local spot = built.placeSpot
		local guide = WC.Aim.Guide("Panel", spot)
		if guide then verbs[#verbs + 1] = { label = guide.words, run = guide.fn } end
	end
	local pageAddr = built and built.address
	if pageAddr and not (it and it.kind == "thing" and address(it)) and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(pageAddr) then
		verbs[#verbs + 1] = { label = built.tab or WC.Pages.TabOf(pageAddr) or "Open tab", run = function() openInTab(pageAddr) end }
	end
	local st = slotState()
	if #st.history > 1 or (not st.open and #st.history >= 1) then
		verbs[#verbs + 1] = { label = ("Panels (%d)"):format(#st.history), run = openHistory }
	end
	verbs[#verbs + 1] = { label = "Close", run = closePanel }

	return verbs
end
local function layDock(ui, width, built)
	if not WC.Mouse() then ui.dock:Hide() return 0 end
	local n = ui.verbs:Rows(panelVerbs(built), width)
	for _, row in ipairs(built.items) do
		if n == 2 then break end
		if row.kind == "thing" then n = math.max(n, ui.verbs:Rows(panelVerbs(built, row), width)) end
	end
	local it = P.Chosen()
	ui.verbs:Reserve(n)
	ui.verbs:Lay(panelVerbs(built, it), it and it.ident, width)
	return ui.verbs.height + S.PANEL_PAD
end

local function selectRow(row)
	local select = row and row.select
	if K.selectRow and K.selectRow ~= select then K.selectRow(nil) end
	K.selectRow = select
	if select then select(row) end
end

-- The inset and scroll child change the available scroll distance together.
-- A read-only promotion can finish the reveal. Actions must be ready now.
local function fit(ui, top, body, publication)
	local page, sc, progress = K.built, ui.scroller, ui.progress
	local same = ui.top == top and ui.body == body
	local moving = not progress:Settled()
	local preserve = same and moving and (page.draft or not page.map and #page.items == 0)
	local animate = publication and page.draft
	local instant = not (animate or preserve)
	if not same or animate and publication.first then
		ui.top, ui.body = top, body
		ui.fromTop, ui.fromBody = ui.inset:GetHeight(), ui.content:GetHeight()
		if animate and publication.first then ui.fromTop, ui.fromBody = publication.titleBottom, 1 end
		progress:Restart(top + body - ui.fromTop - ui.fromBody, instant)
	elseif instant then
		progress:Jump(1)
	end
	if publication and publication.follow then
		sc:PinBottom(instant, animate and same and not moving)
	elseif publication or not page.draft and not preserve then
		sc:Release()
	end
	ui.sizing = true
	ui.motion:Flush()
end

draw = function(publication)
	local frame = WC.Companion and WC.Companion.built and WC.Companion.built()
	if not frame then return end
	local ui = ensureUI(frame)
	if not ui then return end
	if not (P.IsOpen() and (frame.currentTab or 1) == 1) then
		selectRow(nil)
		WC.Window.RefreshPage(frame)
		return
	end
	if not ui.root:IsShown() and not InCombatLockdown() then layout(frame) end
	local built = buildCurrent()
	if built then built = layoutRows(built) end
	K.built = built
	if not built then return end

	local items = built.laid
	local mouse = WC.Mouse()
	local focused = P.Focused()
	local chosenAt
	if mouse then
		chosenAt = ui.list:Keep(items, K.chosen, function(i) return items[i].kind == "thing" end)
		K.chosen = chosenAt and items[chosenAt].ident or nil
	elseif focused then
		chosenAt = ui.list:Pick(items, K.chosen, function(i) return R.IsStop(items[i]) end)
		K.chosen = chosenAt and items[chosenAt].ident or nil
	else
		-- When Chat (or world) has focus in controller mode: no row lit in panel.
		chosenAt = nil
	end

	-- the row read for: the chosen one, and with the mouse the one under the pointer (an errand reads its
	-- listings as the pointer reaches it, as the Errands tab does)
	local readAt = chosenAt
	if mouse and K.hovered ~= nil then readAt = ui.list:Find(items, K.hovered) or chosenAt end
	selectRow(items[readAt])
	syncMapSelection(built)
	WC.Window.RefreshPage(frame)

	local pad = S.PANEL_PAD
	local innerW = math.max(120, (ui.width or ui.panel:GetWidth() or 300) - 2 * pad)
	local rawH = ui.panel:GetHeight() or 0
	local panelH = math.max(160, rawH > 40 and rawH or ((ui.frame:GetHeight() or 520) - RULE_FOOT - FOOT_TOP))
	local y = pad

	-- Both the title and the trail leave the same room for pending items and history.
	local st = slotState()
	local count = activeRecord().draft and "|cffcda86aLive|r" or #st.history > 1 and ("%d/%d"):format(st.active or 1, #st.history) or ""
	local waiting = WC.ITEM_WAIT .. (count ~= "" and "  " or "") .. count
	ui.status:SetText(waiting)
	local stateW = math.ceil(ui.status:GetStringWidth()) + pad
	if not built.waiting then ui.status:SetText(count) end
	local runW = ui.run:GetWidth()
	local room = innerW - stateW - runW - pad
	local names
	local fits = room >= ui.title:GetUnboundedStringWidthForText(built.title or "Panel")
	if K.nav and K.nav:Depth() > 1 then
		names = {}
		for i = 1, K.nav:Depth() do names[i] = K.nav:Entry(i).place.title or "Panel" end
		-- PageHeader reserves 24 for Back and a 6-unit gap before the trail.
		fits = ui.subHeader.trail:Fits(names, room - 30)
	end
	ui.run:SetShown(fits)
	ui.run:ClearAllPoints()
	ui.run:SetPoint("RIGHT", ui.panel, "TOPRIGHT", -pad - stateW, -pad - ui.subHead:GetHeight() / 2 + S.HeadLine(S.SIZE.caption))
	if fits then stateW = stateW + runW + pad end
	P.SetRunCaption(currentSlot(), WC.Jobs and WC.Jobs.RunCaption(currentSlot()))
	if names then
		ui.title:Hide()
		ui.subHead:ClearAllPoints()
		ui.subHead:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.subHead:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad - stateW, -y)
		ui.subHeader:Draw(names)
		ui.subHead:Show()
	else
		ui.subHead:Hide()
		ui.title:ClearAllPoints()
		ui.title:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.title:SetWidth(math.max(1, innerW - stateW))
		ui.title:SetText(built.title or "Panel")
		ui.title:Show()
	end
	y = y + ui.subHead:GetHeight() + S.CLEAR
	if publication then publication.titleBottom = y end

	-- Optional view chips (Style.Chips)
	if built.views and #built.views > 1 then
		ui.chips:ClearAllPoints()
		ui.chips:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.chips:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		ui.chips:SetWidth(innerW)
		local chH = ui.chips:Set(built.views, built.viewKey, function(key)
			local nav = ensureNav()
			if nav then setView(nav, key) end
		end)
		ui.chips:Show()
		y = y + (chH or S.CHIP_H) + pad
	else
		ui.chips:Hide()
	end

	local dockH = layDock(ui, innerW, built)

	-- Optional upper visual: MapView or Chart
	local availH = math.max(80, panelH - y - dockH - pad)
	if built.map then
		ui.chart:Hide()
		ui.mapView.frame:ClearAllPoints()
		ui.mapView.frame:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.mapView.frame:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		local map = setmetatable({}, { __index = built.map })
		map.onPick = not built.draft and function(entry)
			if entry and entry.key then
				K.chosen = entry.key
				draw()
			end
		end
		local mh = math.floor(availH * 0.44)
		local shown, used = ui.mapView:Draw(map, innerW, mh)
		if shown then y = y + used + pad end
	elseif built.chart then
		ui.mapView:Hide()
		local ch = math.max(CHART_LEAST, math.floor(availH * 0.36))
		ui.chart:ClearAllPoints()
		ui.chart:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.chart:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		ui.chart:SetHeight(ch)
		ui.chart:Words(built.chart.words or "none")
		ui.chart:Plot(built.chart.reads, built.chart.line, nil, built.chart.span, time(), false)
		ui.chart:Show()
		y = y + ch + pad
	else
		ui.mapView:Hide()
		ui.chart:Hide()
	end

	-- Scrollable content region
	ui.scrollHost:ClearAllPoints()
	ui.scrollHost:SetPoint("TOPLEFT", ui.inset, "BOTTOMLEFT", pad, 0)
	ui.scrollHost:SetPoint("BOTTOMRIGHT", ui.panel, "BOTTOMRIGHT", -pad, pad + dockH)

	local lit = activeLit()
	local function fillRow(row, it)
		WC.PaintListRow(row, it, { lit = lit ~= nil and it.ident == lit, owner = owner, viewport = ui.scroll, hold = K.hold })
		if not row.panelHoverHooked then
			row.panelHoverHooked = true
			row:HookScript("OnEnter", function(r)
				local e = r.entry
				if WC.Mouse() and e and R.PointerLit(e) and not R.IsDim(e) then
					K.hovered = e.ident
					draw()
				end
			end)
			row:HookScript("OnLeave", function(r)
				local e = r.entry
				if e and K.hovered == e.ident then
					K.hovered = nil
					draw()
				end
			end)
		end
	end

	local chevrons = false
	for _, it in ipairs(items) do
		if it.kind == "door" then chevrons = true break end
	end

	local function layContent(w)
		ui.page:SetWidth(w)
		local cy = 0
		if built.tip and built.tip.lines and #built.tip.lines > 0 then
			cy = cy - ui.tipBlock:Set(built.tip.lines, 0, cy, w) - 14
		else
			ui.tipBlock:Hide()
		end

		-- a page in the answer's order (built.flow) has its lines and tables in rooms among its rows;
		-- another (a Compendium page's) its lines, then its tables, then its rows
		local flowed = built.flow and #built.flow > 0
		if not flowed and built.lines and #built.lines > 0 then
			cy = ui.lines:Lay(built.lines, w, cy) - 6
		else
			ui.lines:Hide()
		end

		local tables = not flowed and built.tableLines or {}
		ui.tables = ui.tables or { ui.tableLines }
		for i, rows in ipairs(tables) do
			ui.tables[i] = ui.tables[i] or WC.Lines(ui.page)
			cy = ui.tables[i]:Lay(rows, w, cy) - 6
		end
		-- each room's lines measured at this width, then laid where the list put the room
		local rooms = {}
		for i, it in ipairs(items) do
			if it.block then
				local n = #rooms + 1
				ui.tables[n] = ui.tables[n] or WC.Lines(ui.page)
				items[i] = R.Block { block = it.block, room = 6 - ui.tables[n]:Lay(it.block, w, 0) }
				rooms[n] = i
			end
		end
		for i = math.max(#tables, #rooms) + 1, #ui.tables do ui.tables[i]:Hide() end

		if #items > 0 then
			ui.list:Lay(items, cy, 0, nil, false, fillRow, chevrons)
			ui.list:Through()
			cy = ui.list.y
			for n, i in ipairs(rooms) do ui.tables[n]:Lay(items[i].block, w, ui.list.tops[i].y) end
		else
			ui.list:Lay({}, cy, 0, nil, false, fillRow, false)
		end
		ui.page:SetHeight(math.max(1, -cy + 8))
		return ui.page:GetHeight()
	end

	fit(ui, y, layContent(ui.host:Width(innerW)), publication)
	if chosenAt and focused and not mouse then ui.host:InView(ui.list.tops, ui.list.labelTops, chosenAt) end
end

-- Navigation helpers ---------------------------------------------------------
pushPlace = function(place)
	local nav = ensureNav()
	if not nav then return end
	local top = nav:Top()
	top.cursor = K.chosen
	top.scroll = K.ui and K.ui.scroll and K.ui.scroll:GetVerticalScroll() or 0
	nav:Push(place)
	K.chosen = nil
	if K.ui then K.ui.list:Reset(); K.ui.scroll:SetVerticalScroll(0) end
	draw()
end

pushAddress = function(addr, fallbackTitle)
	if not addr or addr == "" then return end
	pushPlace({ id = "addr:" .. addr, title = fallbackTitle or addr, address = addr })
end

popPlace = function()
	local nav = ensureNav()
	if not nav or nav:Depth() <= 1 then return end
	local back = nav:Pop()
	K.chosen = back and back.cursor or nil
	if K.ui and back then K.ui.scroll:SetVerticalScroll(back.scroll or 0) end
	draw()
end

popTo = function(depth)
	local nav = ensureNav()
	if not nav then return end
	local back = nav:PopTo(depth)
	K.chosen = back and back.cursor or nil
	if K.ui and back then K.ui.scroll:SetVerticalScroll(back.scroll or 0) end
	draw()
end

openHistory = function()
	local st = slotState()
	if #st.history < 1 then return end
	pushPlace({ id = "panel:history", title = "Panels", isHistory = true })
end

selectHistory = function(idx)
	K.drafts[currentSlot()] = nil
	local st = slotState()
	if not st.history[idx] then return end
	st.active = idx
	st.view = nil
	st.open = true
	K.nav = nil
	K.chosen = nil
	if K.ui then K.ui.list:Reset(); K.ui.scroll:SetVerticalScroll(0) end
	draw()
end

closePanel = function(slot)
	slot = slot or currentSlot()
	local st = slotState(slot)
	local draft = K.drafts[slot]
	if draft then draft.dismissed = true end
	st.open = false
	K.reload[slot] = nil
	if slot == currentSlot() then
		cancelHold()
		selectRow(nil)
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		layout()
	else
		syncCombatAttrs()
	end
end

-- Row interaction (shared between controller and mouse) ----------------------
function P.OnChoose(it)
	if not R.IsStop(it) then return end
	if WC.Mouse() and it.kind ~= "thing" then return end
	K.chosen = it.ident
	draw()
end

function P.OnOpen(it)
	if not it or not R.IsStop(it) then return end
	if WC.Mouse() and it.kind == "thing" then
		-- Double-click on a thing opens its linked address or inline sub-page
		local open = rowOpen(it)
		if open then open.fn() end
		return
	end
	cross.Plain(it)
end

local function openTabOff(addr)
	return function()
		if not (WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(addr)) then
			return WC.InCombat() and "Fight" or "Unavailable"
		end
	end
end

function P.RowMenu(it)
	local out = {}
	if it then
		-- the thing's own verbs first (an errand's Remove errand: the Errands tab's menu), then its page
		-- where cross is its verb and not its way in
		for _, m in ipairs(it.menu or {}) do out[#out + 1] = m end
		local open = it.action and rowOpen(it)
		if open then
			out[#out + 1] = { "Open", open.fn }
		end
		if it.spot then
			local spot = it.spot
			local guide, pin = it.secondary or WC.Aim.Guide("Panel", spot), PB.Pin(spot, it.name)
			if guide then out[#out + 1] = { guide.words, guide.fn } end
			if pin then out[#out + 1] = { "Pin on map", pin.fn } end
		end
		local addr = address(it)
		if addr and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(addr) then
			local tab = WC.Pages.TabOf(addr) or "Tab"
			out[#out + 1] = { "Open in " .. tab, function() openInTab(addr) end, off = openTabOff(addr) }
		end
	end
	local pageAddr = K.built and K.built.address
	if pageAddr and not address(it) and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(pageAddr) then
		local tab = K.built.tab or WC.Pages.TabOf(pageAddr) or "Tab"
		out[#out + 1] = { "Open in " .. tab, function() openInTab(pageAddr) end, off = openTabOff(pageAddr) }
	end
	local st = slotState()
	if #st.history > 1 or (not st.open and #st.history >= 1) then
		out[#out + 1] = { ("Earlier panels (%d)"):format(#st.history), openHistory }
	end
	out[#out + 1] = { "Close panel", function() closePanel() end, noCombat = true }
	return out
end

-- Controller Pad contract (WindowKeys.lua) -----------------------------------
local function moveCursor(dy)
	if not K.built or dy == 0 then return end
	local items = K.built.laid
	local stops = 0
	for _, it in ipairs(items) do if R.IsStop(it) then stops = stops + 1 end end
	if stops == 0 then
		if K.ui and K.ui.scroll then
			local s = K.ui.scroll
			local most = math.max(0, K.ui.content:GetHeight() - s:GetHeight())
			s:SetVerticalScroll(math.min(most, math.max(0, s:GetVerticalScroll() + dy * 48)))
		end
		return
	end
	local cur = K.ui and K.ui.list and K.chosen and K.ui.list:Find(items, K.chosen) or (dy > 0 and 0 or #items + 1)
	local step = dy > 0 and 1 or -1
	local i = cur + step
	while i >= 1 and i <= #items do
		if R.IsStop(items[i]) then
			K.chosen = S.Ident(items, i)
			draw()
			return
		end
		i = i + step
	end
end

local function stepView(dx)
	if not (K.built and K.built.views and #K.built.views > 1 and dx ~= 0) then return end
	local views = K.built.views
	local n = #views
	local curIdx = 1
	for i, v in ipairs(views) do
		if v.key == K.built.viewKey then curIdx = i break end
	end
	local nxt = views[((curIdx - 1 + dx) % n) + 1]
	local nav = ensureNav()
	if nav then setView(nav, nxt.key) end
end

local function guideTarget()
	local it = P.Chosen()
	if it and it.secondary then return it.secondary end
	if K.built and K.built.placeSpot then
		local spot = K.built.placeSpot
		return WC.Aim.Guide("Panel", spot)
	end
	return nil
end

local pad = {
	move = function(dx, dy)
		if dy ~= 0 then moveCursor(dy)
		elseif dx ~= 0 then stepView(dx) end
	end,
	crossDown = function() return cross.Down() end,
	crossUp = function() return cross.Up() end,
	cancelHold = cancelHold,
	square = function()
		local g = guideTarget()
		if g and g.fn then g.fn() end
	end,
	squareLabel = function()
		local g = guideTarget()
		return g and g.words or nil
	end,
	menu = function() return P.RowMenu(P.Chosen()) end,
	prompts = function()
		local out = {}
		out[#out + 1] = cross.Prompt(P.Chosen())
		local under = K.nav and K.nav:Under()
		if under then
			out[#out + 1] = { "PAD2", under.place.title or "Panel" }
		elseif not WC.InCombat() and not InCombatLockdown() then
			out[#out + 1] = { "PAD2", "Close" }
		end
		if K.built and K.built.views and #K.built.views > 1 then
			out[#out + 1] = { "DIRPADHORIZONTAL", "View" }
		end
		return out
	end,
}
-- Matches ToolPage/BookTab: pad.circle is present only while drilled in (depth > 1);
-- at root it is nil so WindowKeys closes the Companion window out of combat (leaving the panel open).
setmetatable(pad, {
	__index = function(_, k)
		if k ~= "circle" then return end
		local nav = ensureNav()
		if nav and nav:Depth() > 1 then return popPlace end
	end,
})

-- Public API -----------------------------------------------------------------
function P.IsOpen(slot)
	return activeRecord(slot) ~= nil
end

function P.IsReloadOnly(slot)
	return activeRecord(slot) == RELOAD_ONLY
end

function P.Title(slot)
	local rec = activeRecord(slot)
	if not rec then return nil end
	return rec.title or (rec.spec and rec.spec.title) or (K.built and K.built.title) or (rec.spec and rec.spec.to) or "Panel"
end

function P.LastTitle(slot)
	local st = slotState(slot)
	local rec = (st.active and st.history[st.active]) or st.history[#st.history]
	if not rec then return nil end
	return rec.title or (rec.spec and (rec.spec.title or rec.spec.to)) or "Panel"
end

function P.HistoryCount(slot)
	return #(slotState(slot).history)
end

function P.Reopen(slot)
	slot = slot or currentSlot()
	local st = slotState(slot)
	if #st.history < 1 then return end
	st.active = (st.active and st.history[st.active]) and st.active or #st.history
	st.open = true
	if slot == currentSlot() then
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		layout()
		draw()
		if not WC.Mouse() then P.Focus() end
	else
		syncCombatAttrs()
	end
end

function P.Close(slot)
	closePanel(slot)
end

function P.CancelHold()
	cancelHold()
end

function P.OpenHistory()
	local st = slotState()
	if #st.history < 1 then return end
	if not P.IsOpen() then
		st.active = (st.active and st.history[st.active]) and st.active or #st.history
		st.open = true
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		layout()
	end
	openHistory()
	if not WC.Mouse() then P.Focus() end
end

function P.Page()
	return K.panel, pad
end

function P.Contains(hit)
	local root, panel = P.Frame(), K.panel
	if not (panel and panel:IsShown()) then return false end
	while hit and not hit:IsForbidden() do
		if hit == panel or hit == root then return true end
		hit = hit:GetParent()
	end
	return false
end

function P.Navigate(addr, title)
	if not P.IsOpen() then return end
	pushAddress(addr, title)
end

-- Compare actual painted strings across one publication. Both passes of
-- table measurement and any virtual row reuse are over before we fade.
local function panelText(ui, visit)
	visit(ui.title)
	ui.chips:EachText(visit)
	ui.tipBlock:EachText(visit)
	ui.lines:EachText(visit)
	for _, block in ipairs(ui.tables or {}) do block:EachText(visit) end
	for _, label in ipairs(ui.list.pool) do
		if label:IsShown() then
			visit(label.text)
			visit(label.right)
			for _, column in ipairs(label.cols or {}) do visit(column) end
		end
	end
	for _, row in pairs(ui.list.painted) do
		visit(row.text)
		visit(row.detail)
		visit(row.right)
		for _, cell in ipairs(row.cellFs or {}) do visit(cell) end
	end
end

-- Transient pages share the window and its row pool, never the saved stack.
local function present(slot, keep)
	if InCombatLockdown() then
		WC.AfterCombat(function() present(slot, keep) end)
		return
	end
	if slot ~= currentSlot() then return syncCombatAttrs() end
	local frame = WC.Companion and WC.Companion.built()
	local ui = K.ui
	local scroll = keep and ui and ui.root:IsShown() and ui.scroll:GetVerticalScroll()
	local before = {}
	-- A fresh page starts at the top. Only follow an already scrolled
	-- draft whose reader is at the end, never a selected action.
	local follow = scroll and ui.scroller:AtEnd()
		and (ui.scroller:Mode() == "bottom" or ui.scroll:GetVerticalScrollRange() > 0)
	if scroll then
		panelText(ui, function(fs)
			if fs:IsShown() then before[fs] = fs:GetText() end
		end)
	elseif ui then
		ui.motion:Reset()
		ui.list:Reset()
		ui.scroll:SetVerticalScroll(0)
	end
	cancelHold()
	K.nav, K.chosen, K.hovered, K.built = nil, nil, nil, nil
	if not frame or not frame:IsShown() or (frame.currentTab or 1) ~= 1 then return syncCombatAttrs() end
	if not keep or not ui or not ui.root:IsShown() then layout(frame) end
	if P.IsOpen() then draw({ first = not scroll, follow = follow }) end
	ui = K.ui
	if not ui or not ui.root:IsShown() then return end
	panelText(ui, function(fs)
		if fs:IsShown() then ui.fades:Reveal(fs, before[fs], false, fs:GetText()) end
	end)
end

function P.ShowDraft(slot, spec)
	local old = K.drafts[slot]
	if old and old.dismissed then return end
	K.drafts[slot] = { draft = true, spec = spec, view = old and old.view }
	present(slot, old ~= nil)
end

function P.ClearDraft(slot)
	if not K.drafts[slot] then return end
	K.drafts[slot] = nil
	present(slot, P.IsOpen(slot))
end

function P.Open(spec, slot)
	slot = slot or WC.Link.Current() or currentSlot()
	local draft = K.drafts[slot]
	K.drafts[slot] = nil
	local st = slotState(slot)
	if type(spec) ~= "table" or spec.close == true then
		closePanel(slot)
		return "panel closed"
	end
	local saved = copyData(spec)
	saved.kind = nil
	saved.slot = nil
	st.history[#st.history + 1] = { at = time(), spec = saved }
	while #st.history > K.historyLimit do table.remove(st.history, 1) end
	st.active = #st.history
	local keep = draft and not draft.dismissed
	st.view = keep and draft.view or nil
	st.open = true
	present(slot, keep)
	return ("panel opened: %s"):format(saved.title or saved.to or "Panel")
end

-- The same scroll frame serves every conversation. Keep its reading state
-- with the page, never apply an old cursor to a replacement answer.
local reading = {}
function P.OnConversation(slot, previous)
	cancelHold()
	local ui = K.ui
	if ui then
		if previous then
			local record = activeRecord(previous)
			reading[previous] = record and { record = record, nav = K.nav,
				chosen = K.chosen, y = ui.scroll:GetVerticalScroll() }
		end
		ui.motion:Reset()
		ui.list:Reset()
	end
	local at = reading[slot]
	reading[slot] = nil
	if at and at.record ~= activeRecord(slot) then at = nil end
	K.nav, K.chosen, K.hovered = at and at.nav, at and at.chosen, nil
	layout()
	draw()
	if K.ui and P.IsOpen() then
		K.ui.scroll:UpdateScrollChildRect()
		K.ui.scroll:SetVerticalScroll(at and at.y or 0)
	end
end

function P.OnTab(frame, tabId)
	if tabId ~= 1 then cancelHold() end
	layout(frame)
	if tabId == 1 and P.IsOpen() then draw() end
end

function P.OnWindowShow(frame)
	layout(frame)
	if P.IsOpen() and (frame.currentTab or 1) == 1 then draw() end
end

function P.OnFocusChanged()
	layout()
	if P.IsOpen() then draw() end
end

function P.PlaceRoom(frame)
	layout(frame)
	if P.IsOpen() and (frame.currentTab or 1) == 1 then draw() end
end

-- Step dispatch handler: `{ kind = "panel", ... }`
WC.Link.Handle("panel", function(inbox)
	for _, issue in ipairs(inbox.issues or {}) do WC.Sandbox.Record("panel", issue) end
	if inbox.issues and not (inbox.to or inbox.sections or inbox.views) then
		P.ClearDraft(inbox.slot or WC.Link.Current() or currentSlot())
		return "panel declined"
	end
	return P.Open(inbox, inbox.slot)
end)
-- `{ kind = "reload" }`: ReloadUI is protected, so a reload is the player's press of the panel's
-- Reload UI action (K.reload), the agent's own panel kept under it
WC.Link.Handle("reload", function(inbox)
	local slot = inbox and inbox.slot or WC.Link.Current() or currentSlot()
	K.reload[slot] = true
	if slot == currentSlot() then
		layout()
		draw()
	else
		syncCombatAttrs()
	end
	return "reload in the panel"
end)

-- Live value refresh ticker + game events (only while panel is visible on Chat tab).
if not K.events then
	K.events = WC.ChildFrame("Frame", UIParent, true)
	K.tick = 0
end
K.events:RegisterEvent("PLAYER_LOGIN")
K.events:RegisterEvent("BAG_UPDATE_DELAYED")
K.events:RegisterEvent("QUEST_LOG_UPDATE")
K.events:RegisterEvent("PLAYER_MONEY")
K.events:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		C_Timer.After(0, function()
			layout()
			if P.IsOpen() then draw() end
		end)
		return
	end
	if P.IsOpen() and K.ui and K.ui.panel:IsVisible() then
		draw()
	end
end)
K.events:SetScript("OnUpdate", function(_, dt)
	if not (K.built and K.built.hasLive and K.ui and K.ui.panel:IsVisible()) then return end
	K.tick = (K.tick or 0) + dt
	if K.tick < LIVE_TICK then return end
	K.tick = 0
	draw()
end)

local mod = WC.Module("AgentPanel")
mod:On("COMPANION_STATUS", function() syncCombatAttrs() end)
mod:On("INPUT_MODE", function()
	if WC.Mouse() then cancelHold() end
	layout()
	if P.IsOpen() then draw() end
end)
mod:On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		cancelHold()
		hideSurfaces()
	else
		syncCombatAttrs()
	end
	if P.IsOpen() then draw() end
end)
local function refresh()
	if P.IsOpen() and K.ui and K.ui.panel:IsVisible() then draw() end
end
for _, message in ipairs({ "ITEM_ARRIVED", "ERRANDS_CHANGED", "MAIL_CHANGED", "AH_OWNED", "AH_BIDS", "AH_LOOK" }) do
	mod:On(message, refresh)
end
