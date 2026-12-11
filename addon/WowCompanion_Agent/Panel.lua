-- Agent side panel in the Chat tab (WC.Panel): opens beside the conversation transcript on
-- Style.SPLIT (55/45) with Style.Spine down the seam, running the Companion window's shared
-- WC.Pages application language in context (Compendium, Errands, Counter, Settings and composed
-- sections) through Core's Style parts, WC.Nav, WC.Lines, WC.MapView, WC.Chart, WC.LiveValue and
-- WC.ConvMenu. Every control acts locally and immediately; nothing in the panel messages the agent.
--
-- Input contract (docs/ui-style.md, docs/proposals/input-ux.md):
--   Controller:
--     Chat level (panel open): no lamp lit in panel; Cross enters panel (legend names its title),
--       Circle closes window, Square cancels live job, Triangle opens More, D-pad scrolls / changes
--       conversation.
--     Inside panel (WC.Nav): window header band shows Style.Trail (Main > Panel > ...); Style.Lamp
--       lights the one cursor row; Up/Down walks Style.List (or scrolls); Left/Right steps views
--       (Style.Chips) at any stack depth; Cross is the lit row's one act, and the legend names that act
--       from the same decision (crossOf): a door goes in, a thing's or command's verb acts (macros and
--       secure acts through WCWinCross on the up edge, holds for a cost, the Reload UI action a reload
--       asks for), a greyed verb says why and does nothing;
--       Circle pops one level (legend names destination, "Chat" at panel root); Square is Guide me;
--       Triangle is More (row verbs + Open in <Tab> + Earlier panels + Close panel).
--   Mouse:
--     Direct clicks inside panel at any time; Chat header band keeps conversations clickable,
--     drilled-in sub-places show Style.Trail at the top of the panel well. Doors and commands light
--     with Lamp on hover and act on one click (a macro or secure act through a clipped secure overlay,
--     WCPanelPress inside the player's press); things
--     select on click, stay lit, open on double-click, and show named Style.Button verbs anchored to
--     the panel's bottom (including Open in <Tab>, Panels, Close). Right-click opens More.
local S = WC.Style
local PB = WC.PanelBuild

WC.Panel = WC.Panel or {}
local P = WC.Panel

local K = WC.Kept("Agent/Panel")
K.historyLimit = 10
K.entered = K.entered or false
-- slot -> true: a reload asked for this session (a look's, a `reload` step's, Link's running low),
-- the Reload UI action on top of that conversation's panel until the reload itself clears it
K.reload = K.reload or {}

local RIM, RULE_FOOT, ASK_H = 6, 37, 28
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

local function cantOf(it)
	if not it then return nil end
	if it.wait then return nil end
	if it.cant then return it.cant end
	return WC.CombatOff(it)
end

local function pressOf(it)
	if not it or it.dim or it.wait or cantOf(it) then return nil end
	return it.press
end

-- a press that must run as the player's (a macro, a secure act, a hold): with the pad armed on cross's down
-- edge and run on its up edge, with the mouse clicked through a secure surface; either way through a
-- secure button, its terms read again as it runs
local function guarded(press)
	return press.macro or press.secure or press.hold
end

local function isDim(it)
	if not it then return true end
	return it.kind ~= "thing" and (it.dim or cantOf(it) ~= nil or (it.kind == "command" and (it.wait or not it.press))) or false
end

local function noStop(it)
	return not it or not it.kind or isDim(it)
end

local function pointerLit(it)
	return it and (it.kind == "door" or it.kind == "command")
end

-- Forward declarations
local draw, layout, exitPanel, pushPlace, pushAddress, popPlace, popTo, openHistory, closePanel, selectHistory, openInTab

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
			if not WC.Mouse() and P.IsOpen() then P.Enter() end
		end,
	}
	return WC.Pages.OpenInTab(addr, from)
end

-- Clipped mouse secure overlay for pressing command rows and dock buttons (ToolMouse.lua pattern).
local function ensureMouseSurface(marker, viewport)
	if InCombatLockdown() then return end
	local surface = marker.surface
	if not surface then
		local clip = WC.ChildFrame("Frame", UIParent, true)
		clip:SetClipsChildren(true)
		clip:EnableMouse(false)
		local b = WC.ChildFrame("Button", clip, true, nil, "SecureActionButtonTemplate,SecureHandlerStateTemplate")
		if marker.entry then
			S.RowPressed(b)
			b:HookScript("OnEnter", function()
				K.hovered = marker.entry and marker.entry.ident
				draw()
			end)
			b:HookScript("OnLeave", function()
				if K.hovered == (marker.entry and marker.entry.ident) then K.hovered = nil; draw() end
			end)
			b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
			b:EnableMouseWheel(true)
			b:SetScript("OnMouseWheel", function(_, delta)
				local fn = viewport:GetScript("OnMouseWheel")
				if fn then fn(viewport, delta) end
			end)
		else
			S.ButtonLook(b)
			b:RegisterForClicks("LeftButtonUp")
		end
		WC.MarkIgnored(b)
		b:SetAttribute("type1", "macro")
		b:SetAttribute("useOnKeyDown", false)
		b:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1", nil); self:Hide() end]])
		RegisterStateDriver(b, "fight", "[combat] combat; free")
		b:Hide()
		marker.surface, surface = b, b
		local function valid()
			return marker:IsVisible() and marker.panelMacro and not InCombatLockdown() and WC.Mouse() and P.IsOpen()
		end
		function b:Disarm() self.down, self.downButton = nil, nil end
		b:HookScript("OnMouseDown", function(self, button)
			self.down = valid() and marker.panelToken or nil
			self.downButton = button
		end)
		b:HookScript("OnLeave", b.Disarm)
		b:HookScript("OnHide", b.Disarm)
		b:SetScript("PreClick", function(self, button)
			self:Position()
			local down = self.downButton == button and self.down
			self:Disarm()
			if InCombatLockdown() then return end
			self:SetAttribute("macrotext1", nil)
			if down and self:IsVisible() and valid() and marker.panelToken == down then
				if button == "RightButton" and marker.entry then
					local menu = P.RowMenu(marker.entry)
					if #menu > 0 then WC.ConvMenu.Show(menu, K.panel) end
					return
				end
				if button == "LeftButton" then
					if marker.panelBefore then marker.panelBefore() end
					K.panelPress = marker.panelPress
					self:SetAttribute("macrotext1", marker.panelMacro)
				end
			end
		end)
		b:SetScript("PostClick", function(self)
			self.down = nil
			K.panelPress = nil
			if not InCombatLockdown() then self:SetAttribute("macrotext1", nil) end
			C_Timer.After(0.1, draw)
		end)
		function b:Position()
			if InCombatLockdown() then return end
			if not valid() then return self:Hide() end
			local x, y, w, h = viewport:GetRect()
			local l, v, bw, bh = marker:GetRect()
			if not x or not l or v + bh <= y or v >= y + h then return self:Hide() end
			local k = viewport:GetEffectiveScale() / UIParent:GetEffectiveScale()
			local level, layer = marker:GetFrameLevel() + 4, viewport:GetFrameStrata()
			local at = table.concat({ x, y, w, h, l, v, bw, bh, k, level, layer }, ":")
			if at ~= self.at then
				self.down, self.at = nil, at
				clip:SetScale(k)
				clip:SetFrameStrata(layer)
				clip:SetFrameLevel(level)
				clip:ClearAllPoints()
				clip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
				clip:SetSize(w, h)
				self:ClearAllPoints()
				self:SetPoint("BOTTOMLEFT", clip, "BOTTOMLEFT", l - x, v - y)
				self:SetSize(bw, bh)
			end
			self:Show()
		end
		marker:HookScript("OnHide", function()
			b:Disarm()
			if not InCombatLockdown() then b:Hide() end
		end)
		marker:HookScript("OnUpdate", function() b:Position() end)
	end
	if not marker.entry and marker.panelLabel and surface:GetText() ~= marker.panelLabel then
		surface:SetLabel(marker.panelLabel)
		surface.at = nil
	end
	surface:Position()
end

-- A press clicked with the mouse through a marker's secure surface: its macro, or its secure act run
-- inside the player's press (WCPanelPress, as the surface's macro); nil press: the marker presses nothing
local PANEL_PRESS = "/run WCPanelPress()"
function WCPanelPress()
	local p = K.panelPress
	K.panelPress = nil
	if not p or InCombatLockdown() then return end
	WC.Press(p.label, p.fn)
end
local function pressSurface(marker, it, press, viewport)
	if not press then
		marker.panelMacro, marker.panelPress, marker.panelBefore = nil, nil, nil
		if marker.surface and not InCombatLockdown() then
			marker.surface:Disarm()
			marker.surface:Hide()
		end
		return
	end
	marker.panelMacro = press.macro or PANEL_PRESS
	marker.panelPress = not press.macro and { label = press.words, fn = function() press.fn(it) end } or nil
	marker.panelBefore = press.before and function() press.before(it) end or nil
	marker.panelLabel = press.words
	marker.panelToken = table.concat({ it.ident, press.words or "", press.macro or "", tostring(press.expect or "") }, "|")
	ensureMouseSurface(marker, viewport)
end

local function cancelHold()
	if K.hold then
		if K.holdRow and K.holdRow.charge then K.holdRow.charge:Set(nil) end
		K.hold, K.holdRow = nil, nil
		WC.Send("LEGEND_HOLD", nil)
	end
	K.armed = nil
end

local function findAskAndFoot(frame)
	if frame.askWell and frame.footRule then return frame.askWell, frame.footRule end
	local cw = frame.chatWell
	if cw then
		local _, rel = cw:GetPoint(2)
		if rel then frame.footRule = rel end
	end
	return frame.askWell, frame.footRule
end

-- Build or reuse all panel frames attached to the Companion window (100% WC.ChildFrame, dev-load safe).
local function ensureUI(frame)
	if not frame then return nil end
	if K.ui and K.ui.frame == frame then
		if K.ui.mapView and not K.ui.mapView.overlay then
			K.ui.mapView:Hide()
			K.ui.mapView = WC.MapView(K.ui.panel)
			K.ui.mapView:Hide()
		end
		return K.ui
	end

	local ui = { frame = frame }
	local rock = WC.ChildFrame("Frame", frame, true)
	S.PageRock(rock)
	rock:Hide()
	WC.MarkIgnored(rock)
	ui.rock = rock

	local panel = WC.ChildFrame("Frame", rock, true)
	ui.well = WC.FadeStacked(S.Well(panel, "claude"))
	ui.well:SetAllPoints()
	panel:SetAllPoints()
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

	-- Controller header band trail (placed in window's real header band while entered).
	local band = frame.headerBand
	if band then
		local head = WC.ChildFrame("Frame", band, true)
		head:SetAllPoints()
		head:Hide()
		local back = WC.ChildFrame("Button", head, true)
		back:SetSize(24, 24)
		back.art = back:CreateTexture(nil, "ARTWORK")
		back.art:SetAllPoints()
		back.art:SetAtlas("common-icon-backarrow")
		back.art:SetVertexColor(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3])
		back:SetScript("OnClick", function() popPlace() end)
		WC.MarkIgnored(back)
		local ind = S.HeadIndicators(head, function() draw() end)
		local trail = S.Trail(head, function(c)
			if c.at == 1 then exitPanel()
			elseif c.at and c.at > 1 then popTo(c.at - 1) end
		end)
		local state = S.Font(head, S.FONT.caption)
		state:SetJustifyH("RIGHT")
		state:SetWordWrap(false)
		state:SetPoint("RIGHT", head, "RIGHT", -S.HEAD_END, S.HeadLine(S.SIZE.caption))
		ui.head, ui.headBack, ui.headInd, ui.headTrail, ui.headState = head, back, ind, trail, state
	end

	-- Panel title (depth 1) and mouse sub-trail (depth > 1), plain typography inside well (no chrome bar).
	ui.title = S.Font(panel, S.FONT.title)
	ui.title:SetJustifyH("LEFT")
	ui.title:SetWordWrap(false)

	local subHead = WC.ChildFrame("Frame", panel, true)
	subHead:SetHeight(24)
	subHead:Hide()
	local subBack = WC.ChildFrame("Button", subHead, true)
	subBack:SetSize(20, 20)
	subBack:SetPoint("LEFT", 0, 0)
	subBack.art = subBack:CreateTexture(nil, "ARTWORK")
	subBack.art:SetAllPoints()
	subBack.art:SetAtlas("common-icon-backarrow")
	subBack.art:SetVertexColor(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3])
	subBack:SetScript("OnClick", function() popPlace() end)
	WC.MarkIgnored(subBack)
	local subTrail = S.Trail(subHead, function(c) if c.at then popTo(c.at) end end)
	ui.subHead, ui.subBack, ui.subTrail = subHead, subBack, subTrail

	-- View chips (Style.Chips)
	ui.chips = S.Chips(panel)
	ui.chips:Hide()

	-- Upper visual components: MapView and Chart
	ui.mapView = WC.MapView(panel)
	ui.mapView:Hide()
	ui.chart = WC.Chart(panel)
	ui.chart:Hide()

	-- Right-click anywhere on the panel opens More (ConvMenu)
	panel:EnableMouse(true)
	panel:SetScript("OnMouseUp", function(_, button)
		if button == "RightButton" then
			local menu = P.RowMenu(P.Chosen())
			if #menu > 0 then WC.ConvMenu.Show(menu, panel) end
		end
	end)

	-- Scrollable content area (TipBlock + Lines + Compare tables + Style.List)
	local scrollHost = WC.ChildFrame("Frame", panel, true)
	ui.scrollHost = scrollHost
	local scroll = WC.ChildFrame("ScrollFrame", scrollHost, true)
	scroll:SetPoint("TOPLEFT")
	scroll:SetPoint("BOTTOMRIGHT")
	local content = WC.ChildFrame("Frame", scroll, true)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	local barWell = WC.ChildFrame("Frame", scrollHost, true)
	barWell:SetPoint("TOPRIGHT", 0, 0)
	barWell:SetPoint("BOTTOMRIGHT", 0, 0)
	barWell:SetWidth(40)
	WC.MarkIgnored((WC.ScrollBar.Build(barWell, scroll, 0, scrollHost:GetFrameLevel())))
	barWell:Hide()
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local most = math.max(0, content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.min(most, math.max(0, self:GetVerticalScroll() - delta * 36)))
		if ui.list then ui.list:View(self:GetVerticalScroll(), self:GetHeight()) end
	end)
	local fade = WC.ChildFrame("Frame", scrollHost, true)
	fade:SetPoint("BOTTOMLEFT")
	fade:SetPoint("BOTTOMRIGHT")
	fade:SetHeight(24)
	fade:SetFrameLevel(scrollHost:GetFrameLevel() + 10)
	local fadeArt = fade:CreateTexture(nil, "OVERLAY")
	fadeArt:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	fadeArt:SetAllPoints()
	fade:Hide()
	ui.scroll, ui.content, ui.barWell, ui.fade = scroll, content, barWell, fade

	ui.tipBlock = S.TipBlock(content)
	ui.lines = WC.Lines(content)
	ui.tableLines = WC.Lines(content)
	ui.list = S.List(content,
		function(it) P.OnChoose(it) end,
		function(it) P.OnOpen(it) end,
		function(it, row)
			local menu = P.RowMenu(it)
			if #menu > 0 then WC.ConvMenu.Show(menu, row or panel) end
		end
	)
	-- Mouse verb dock anchored to bottom of panel (targets never shift while data loads).
	local dock = WC.ChildFrame("Frame", panel, true)
	dock:Hide()
	ui.dock = dock
	ui.dockButtons = {}

	K.ui, K.panel, K.list = ui, panel, ui.list
	WC.KeptHook(K, "size", frame, "OnSizeChanged", function()
		if P.IsOpen() then layout(frame); draw() end
	end)
	return ui
end

-- Navigation stack for the panel (depth 1 = active panel root; depth > 1 = linked page / sub-page / history).
local function ensureNav()
	local rec = activeRecord()
	if not rec then K.nav = nil; return nil end
	local rootId = rec == RELOAD_ONLY and "root:reload" or "root:" .. tostring(slotState().active)
	if not K.nav or K.nav:Entry(1).place.id ~= rootId then
		local title = (rec.spec and (rec.spec.title or rec.spec.to)) or "Panel"
		K.nav = WC.Nav.New({ id = rootId, title = title, spec = rec.spec })
		K.nav:Entry(1).filter = slotState().view
	end
	return K.nav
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
		built = WC.Pages and WC.Pages.Resolve and WC.Pages.Resolve(place.address, { viewKey = top.filter, owner = nav })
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

-- the list a built page lays: its rows, and where it says its parts' order (built.flow: PanelBuild's,
-- the answer's sections in order) a room among them for each part of lines or a table (Style.List's
-- room), so they stand where the answer put them; made once a build
local function rowsOf(built)
	if not (built.flow and #built.flow > 0) then return built.items or {} end
	if built.laid then return built.laid end
	local laid = {}
	for _, part in ipairs(built.flow) do
		if part.lines then
			laid[#laid + 1] = { room = 0, block = part.lines }
		else
			for k = part.items[1], part.items[2] do laid[#laid + 1] = built.items[k] end
		end
	end
	built.laid = laid
	return laid
end

function P.Chosen()
	if not (K.built and K.chosen and K.list) then return nil end
	local items = rowsOf(K.built)
	local i = K.list:Find(items, K.chosen)
	return i and items[i] or nil
end

local function activeLit()
	if WC.Mouse() then
		return K.hovered or K.chosen
	end
	return K.entered and K.chosen or nil
end

-- Sync map pin/stop highlight with the currently lit list row: a mark stands for a thing, the lit
-- row's key (a mark picked lights the thing's first row: its identity is its key)
local function syncMapSelection(built)
	if not (built and built.map) then return end
	local lit, items = activeLit(), rowsOf(built)
	local at = lit ~= nil and K.list and K.list:Find(items, lit)
	local key = at and items[at].key
	if not key then return end
	local matched = false
	for _, s in ipairs(built.map.stops or {}) do
		if s.key == key then matched = true break end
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

-- Lay out Chat transcript + spine + side panel inside the Companion window room.
layout = function(frame)
	frame = frame or (WC.Companion and WC.Companion.built and WC.Companion.built())
	if not frame then return end
	local ui = ensureUI(frame)
	if not ui then return end
	local chatTab = (frame.currentTab or 1) == 1
	local show = chatTab and P.IsOpen()
	local mouse = WC.Mouse()
	local cw = frame.chatWell
	local askWell, footRule = findAskAndFoot(frame)

	if not show then
		ui.rock:Hide()
		ui.spineHost:Hide()
		WC.Window.RefreshPage(frame)
		hideSurfaces()
		if cw and footRule then
			cw:ClearAllPoints()
			cw:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
			cw:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", 0, mouse and ASK_H or 0)
			if askWell then
				askWell:ClearAllPoints()
				askWell:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
				askWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT")
			end
			if frame.messages and frame.messages.Layout then frame.messages:Layout() end
		end
		return
	end

	local roomW = math.max(200, (frame:GetWidth() or 760) - 2 * RIM)
	local leftW = math.floor(roomW * S.SPLIT)
	local seam = S.SEAM
	local rightW = math.max(120, roomW - leftW - seam)
	ui.width = rightW

	if cw and footRule then
		cw:ClearAllPoints()
		cw:SetPoint("TOPLEFT", RIM, -RULE_FOOT)
		cw:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", -(rightW + seam + 6), mouse and ASK_H or 0)
		if askWell then
			askWell:ClearAllPoints()
			askWell:SetPoint("BOTTOMLEFT", footRule, "TOPLEFT")
			askWell:SetPoint("BOTTOMRIGHT", footRule, "TOPRIGHT", -(rightW + seam + 6), 0)
		end
		if frame.messages and frame.messages.Layout then frame.messages:Layout() end
	end

	ui.rock:ClearAllPoints()
	ui.rock:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -RIM, -RULE_FOOT)
	if footRule then
		ui.rock:SetPoint("BOTTOMLEFT", footRule, "TOPRIGHT", -rightW, 0)
	else
		ui.rock:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", -(RIM + rightW), 38)
	end
	ui.rock:Show()

	local spineX = RIM + leftW + seam / 2
	ui.spineHost:SetFrameLevel(frame:GetFrameLevel() + S.OVER_SHADE)
	ui.spine:ClearAllPoints()
	ui.spine:SetPoint("TOP", frame, "TOPLEFT", spineX, -RULE_FOOT)
	if footRule then
		ui.spine:SetPoint("BOTTOM", footRule, "TOPLEFT", spineX - RIM, 0)
	else
		ui.spine:SetPoint("BOTTOM", frame, "BOTTOMLEFT", spineX, 38)
	end
	ui.spineHost:Show()
end

-- Render mouse verb dock anchored to the bottom of the panel well.
local function layDock(ui, innerW, built)
	if not WC.Mouse() then
		ui.dock:Hide()
		for _, b in ipairs(ui.dockButtons) do
			b:Hide()
			if b.surface and not InCombatLockdown() then b.surface:Hide() end
		end
		return 0
	end
	local verbs = {}
	local it = P.Chosen()
	if it and it.kind == "thing" then
		if it.to then
			local addr, title = it.to, it.name
			verbs[#verbs + 1] = { label = "Open", run = function() pushAddress(addr, title) end }
		elseif it.go then
			local inside = it.go
			verbs[#verbs + 1] = { label = "Open", run = function() pushPlace(inside) end }
		end
		local press = pressOf(it)
		if press and press.words then
			verbs[#verbs + 1] = { label = press.words, press = guarded(press) and press or nil, of = it,
				run = press.fn and function() press.fn(it) end }
		elseif it.press and cantOf(it) then
			verbs[#verbs + 1] = { label = it.press.words or cantOf(it), disabled = cantOf(it) }
		end
		if it.square then
			verbs[#verbs + 1] = { label = it.square.words, run = it.square.fn }
		end
		if it.to and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(it.to) then
			local addr = it.to
			verbs[#verbs + 1] = { label = WC.Pages.TabOf(addr) or "Open tab", run = function() openInTab(addr) end }
		end
	elseif built and built.placeSpot then
		local spot = built.placeSpot
		local guide = WC.Aim.Guide("Panel", spot)
		if guide then verbs[#verbs + 1] = { label = guide.words, run = guide.fn } end
	end
	local pageAddr = built and built.address
	if pageAddr and not (it and it.kind == "thing" and it.to) and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(pageAddr) then
		verbs[#verbs + 1] = { label = built.tab or WC.Pages.TabOf(pageAddr) or "Open tab", run = function() openInTab(pageAddr) end }
	end
	local st = slotState()
	if #st.history > 1 then
		verbs[#verbs + 1] = { label = ("Panels (%d)"):format(#st.history), run = openHistory }
	end
	verbs[#verbs + 1] = { label = "Close", run = closePanel }

	local gap, x, rowY = 6, 0, 0
	local rowH = 26
	for i, v in ipairs(verbs) do
		local b = ui.dockButtons[i]
		if not b then
			b = S.Button(ui.dock)
			WC.MarkIgnored(b)
			b:SetScript("OnClick", function(self)
				if self.action and not self.action.disabled and not self.action.press and self.action.run then
					self.action.run()
					draw()
				end
			end)
			ui.dockButtons[i] = b
		end
		b.action = v
		b:SetLabel(v.label)
		local bw = math.min(innerW, b:GetWidth())
		b:SetWidth(bw)
		b:SetEnabled(not v.disabled and not WC.CombatOff(v))
		if x > 0 and x + bw > innerW then
			x = 0
			rowY = rowY + rowH + gap
		end
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", ui.dock, "TOPLEFT", x, -rowY)
		b:Show()
		pressSurface(b, v.of, not v.disabled and v.press or nil, ui.dock)
		x = x + bw + gap
	end
	for i = #verbs + 1, #ui.dockButtons do
		ui.dockButtons[i]:Hide()
		if ui.dockButtons[i].surface and not InCombatLockdown() then ui.dockButtons[i].surface:Hide() end
	end
	local totalH = #verbs > 0 and (rowY + rowH + 4) or 0
	ui.dock:ClearAllPoints()
	ui.dock:SetPoint("BOTTOMLEFT", ui.panel, "BOTTOMLEFT", S.PANEL_PAD, S.PANEL_PAD)
	ui.dock:SetPoint("BOTTOMRIGHT", ui.panel, "BOTTOMRIGHT", -S.PANEL_PAD, S.PANEL_PAD)
	ui.dock:SetHeight(math.max(1, totalH))
	ui.dock:SetShown(totalH > 0)
	return totalH > 0 and (totalH + S.PANEL_PAD) or 0
end

local function updateHeader(ui)
	WC.Window.RefreshPage(ui.frame)
	if not (ui.head and ui.head:IsShown()) then return end
	local names = { WC.Conversations.Label(currentSlot()) }
	if K.nav then
		for i = 1, K.nav:Depth() do
			names[#names + 1] = K.nav:Entry(i).place.title or "Panel"
		end
	end
	local indRoom = ui.headInd and ui.headInd:Draw() or 0
	local x = S.HEAD_PAD + indRoom
	ui.headBack:ClearAllPoints()
	ui.headBack:SetPoint("LEFT", ui.head, "LEFT", x - 6, 0)
	ui.headBack:Show()
	x = x + 24
	local st = slotState()
	local stateText = #st.history > 1 and ("%d/%d"):format(st.active or 1, #st.history) or ""
	ui.headState:SetText(stateText)
	local stateW = stateText ~= "" and (ui.headState:GetStringWidth() + 12) or 0
	local room = math.max(60, (ui.head:GetWidth() or 400) - x - S.HEAD_END - stateW - 8)
	ui.headTrail:Lay(WC.Nav.Fold(names, function(texts) return ui.headTrail:Fits(texts, room) end), x, room)
end

local function inView(ui, idx)
	if not (ui and ui.list and idx) then return end
	if idx > (ui.list.laid or 0) then
		ui.list:Through(idx)
	end
	local top = ui.list.tops[idx]
	if not top then return end
	local h = ui.scroll:GetHeight()
	local at = ui.scroll:GetVerticalScroll()
	local y0 = -top.y - (ui.list.labelTops[idx] and ui.list.labelTops[idx].h or 0)
	local y1 = -top.y + top.h
	if y0 < at then ui.scroll:SetVerticalScroll(math.max(0, y0))
	elseif y1 > at + h then ui.scroll:SetVerticalScroll(math.max(0, y1 - h)) end
end

draw = function()
	local frame = WC.Companion and WC.Companion.built and WC.Companion.built()
	if not frame then return end
	local ui = ensureUI(frame)
	if not ui then return end
	if not (P.IsOpen() and (frame.currentTab or 1) == 1) then
		updateHeader(ui)
		return
	end
	if not ui.rock:IsShown() then layout(frame) end
	local built = buildCurrent()
	K.built = built
	if not built then return end

	local items = rowsOf(built)
	local mouse = WC.Mouse()
	local chosenAt
	if mouse then
		chosenAt = ui.list:Keep(items, K.chosen, function(i) return items[i].kind == "thing" end)
		K.chosen = chosenAt and items[chosenAt].ident or nil
	elseif K.entered then
		chosenAt = ui.list:Pick(items, K.chosen, function(i) return not noStop(items[i]) end)
		K.chosen = chosenAt and items[chosenAt].ident or nil
	else
		-- At Chat level in controller mode: no row lit in panel (one cursor rule!).
		chosenAt = nil
	end

	syncMapSelection(built)
	updateHeader(ui)

	local pad = S.PANEL_PAD
	local innerW = math.max(120, (ui.width or ui.panel:GetWidth() or 300) - 2 * pad)
	local rawH = ui.panel:GetHeight() or 0
	local panelH = math.max(160, rawH > 40 and rawH or ((ui.frame:GetHeight() or 520) - RULE_FOOT - 38))
	local y = pad

	-- Top title (depth 1) or mouse sub-trail (depth > 1)
	local mouseSub = mouse and K.nav and K.nav:Depth() > 1
	if mouseSub then
		ui.title:Hide()
		ui.subHead:ClearAllPoints()
		ui.subHead:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.subHead:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		local names = {}
		for i = 1, K.nav:Depth() do names[i] = K.nav:Entry(i).place.title or "Panel" end
		local room = math.max(60, innerW - 24)
		ui.subTrail:Lay(WC.Nav.Fold(names, function(texts) return ui.subTrail:Fits(texts, room) end), 24, room)
		ui.subHead:Show()
		y = y + 24 + 4
	else
		ui.subHead:Hide()
		ui.title:ClearAllPoints()
		ui.title:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.title:SetWidth(innerW)
		ui.title:SetText(built.title or "Panel")
		ui.title:Show()
		y = y + 24 + 4
	end

	-- Optional view chips (Style.Chips)
	if built.views and #built.views > 1 then
		ui.chips:ClearAllPoints()
		ui.chips:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.chips:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		ui.chips:SetWidth(innerW)
		local chH = ui.chips:Set(built.views, built.viewKey, function(key)
			local nav = ensureNav()
			if nav then
				nav:Top().filter = key
				if nav:Depth() == 1 then slotState().view = key end
			end
			K.chosen = nil
			ui.list:Reset()
			ui.scroll:SetVerticalScroll(0)
			draw()
		end)
		ui.chips:Show()
		y = y + (chH or S.CHIP_H) + pad
	else
		ui.chips:Hide()
	end

	-- Bottom dock (mouse mode only)
	local dockH = layDock(ui, innerW, built)

	-- Optional upper visual: MapView or Chart
	local availH = math.max(80, panelH - y - dockH - pad)
	if built.map then
		ui.chart:Hide()
		ui.mapView.frame:ClearAllPoints()
		ui.mapView.frame:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
		ui.mapView.frame:SetPoint("TOPRIGHT", ui.panel, "TOPRIGHT", -pad, -y)
		built.map.onPick = function(entry)
			if entry and entry.key then
				K.chosen = entry.key
				draw()
			end
		end
		local shown, mh = ui.mapView:Draw(built.map, innerW, math.floor(availH * 0.44))
		if shown and mh > 0 then y = y + mh + pad end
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
	ui.scrollHost:SetPoint("TOPLEFT", ui.panel, "TOPLEFT", pad, -y)
	ui.scrollHost:SetPoint("BOTTOMRIGHT", ui.panel, "BOTTOMRIGHT", -pad, pad + dockH)

	local lit = activeLit()
	local function fillRow(row, it)
		local dim = isDim(it)
		local isLit = (lit ~= nil and it.ident == lit)
		row:SetLines(it.name or "", it.detail)
		row:SetIcon(it.icon, it.atlas and true or nil, it.iconSize, it.tint)
		row:SetRight(it.right)
		row:SetState(it.state)
		row:SetChevron(it.chevron and true or false)
		row:SetBar(it.bar)
		row:SetMark(type(it.mark) == "table" and it.mark or (it.mark and S.GOLD or nil))
		row:SetHint(it.hint)
		row:SetDim(dim)
		row:SetChosen(not dim and isLit)
		row.noHover = pointerLit(it)
		S.HoverRefresh(row)
		row:SetHold(K.hold and K.hold.ident == it.ident and K.hold or nil, it.wait, nil)
		row:SetInert(noStop(it))
		if not row.panelHoverHooked then
			row.panelHoverHooked = true
			row:HookScript("OnEnter", function(r)
				local e = r.entry
				if WC.Mouse() and e and pointerLit(e) and not isDim(e) then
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
		local press = mouse and it.kind == "command" and pressOf(it)
		pressSurface(row, it, press and guarded(press) and press or nil, ui.scroll)
	end

	local chevrons = false
	for _, it in ipairs(items) do
		if it.kind == "door" then chevrons = true; it.chevron = true end
	end

	local function layContent(w)
		ui.content:SetWidth(w)
		local cy = 0
		if built.tip and built.tip.lines and #built.tip.lines > 0 then
			ui.tipBlock:Set(built.tip.lines, 0, cy, w)
			cy = cy - S.TipHeight(built.tip.lines, w) - 14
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
			ui.tables[i] = ui.tables[i] or WC.Lines(ui.content)
			cy = ui.tables[i]:Lay(rows, w, cy) - 6
		end
		-- each room's lines measured at this width, then laid where the list put the room
		local rooms = {}
		for i, it in ipairs(items) do
			if it.block then
				local n = #rooms + 1
				ui.tables[n] = ui.tables[n] or WC.Lines(ui.content)
				it.room = 6 - ui.tables[n]:Lay(it.block, w, 0)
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
		return math.max(1, -cy + 8)
	end

	local scrollH = math.max(1, ui.scroll:GetHeight() or 200)
	local totalH = layContent(innerW)
	local over = totalH > scrollH + 1
	if over then
		totalH = layContent(math.max(80, innerW - WC.ScrollBar.ROOM))
	end
	ui.content:SetHeight(totalH)
	ui.fade:SetShown(over)
	ui.barWell:SetShown(over)
	if chosenAt and K.entered and not mouse then inView(ui, chosenAt) end
	ui.list:View(ui.scroll:GetVerticalScroll(), scrollH)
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
	if not nav then exitPanel(); return end
	if nav:Depth() <= 1 then
		exitPanel()
		return
	end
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

exitPanel = function()
	cancelHold()
	K.entered = false
	K.hovered = nil
	draw()
end

closePanel = function(slot)
	slot = slot or currentSlot()
	local st = slotState(slot)
	st.open = false
	K.reload[slot] = nil
	if slot == currentSlot() then
		cancelHold()
		K.entered = false
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		layout()
	end
end

-- Row interaction (shared between controller and mouse) ----------------------
function P.OnChoose(it)
	if noStop(it) then return end
	if WC.Mouse() and it.kind ~= "thing" then return end
	K.chosen = it.ident
	draw()
end

function P.OnOpen(it)
	if not it or noStop(it) then return end
	if WC.Mouse() and it.kind == "thing" then
		-- Double-click on a thing opens its linked address or inline sub-page
		if it.to then pushAddress(it.to, it.name)
		elseif it.go then pushPlace(it.go) end
		return
	end
	local press = pressOf(it)
	if press and guarded(press) then return end
	if press and press.fn then
		press.fn(it)
		draw()
	elseif it.to then
		pushAddress(it.to, it.name)
	elseif it.go then
		pushPlace(it.go)
	end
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
		if it.press and it.to then
			local addr, title = it.to, it.name
			out[#out + 1] = { "Open", function() pushAddress(addr, title) end }
		end
		if it.spot then
			local spot = it.spot
			local guide, pin = it.square or WC.Aim.Guide("Panel", spot), PB.Pin(spot, it.name)
			if guide then out[#out + 1] = { guide.words, guide.fn } end
			if pin then out[#out + 1] = { "Pin on map", pin.fn } end
		end
		if it.to and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(it.to) then
			local addr = it.to
			local tab = WC.Pages.TabOf(addr) or "Tab"
			out[#out + 1] = { "Open in " .. tab, function() openInTab(addr) end, off = openTabOff(addr) }
		end
	end
	local pageAddr = K.built and K.built.address
	if pageAddr and not (it and it.to) and WC.Pages and WC.Pages.CanOpenTab and WC.Pages.CanOpenTab(pageAddr) then
		local tab = K.built.tab or WC.Pages.TabOf(pageAddr) or "Tab"
		out[#out + 1] = { "Open in " .. tab, function() openInTab(pageAddr) end, off = openTabOff(pageAddr) }
	end
	local st = slotState()
	if #st.history > 1 then
		out[#out + 1] = { ("Earlier panels (%d)"):format(#st.history), openHistory }
	end
	out[#out + 1] = { "Close panel", function() closePanel() end }
	return out
end

-- Controller Pad contract (WindowKeys.lua) -----------------------------------
local function moveCursor(dy)
	if not K.built or dy == 0 then return end
	local items = rowsOf(K.built)
	local stops = 0
	for _, it in ipairs(items) do if not noStop(it) then stops = stops + 1 end end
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
		if not noStop(items[i]) then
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
	if nav then
		nav:Top().filter = nxt.key
		if nav:Depth() == 1 then slotState().view = nxt.key end
	end
	K.chosen = nil
	if K.ui then K.ui.list:Reset(); K.ui.scroll:SetVerticalScroll(0) end
	draw()
end

local function guideTarget()
	local it = P.Chosen()
	if it and it.square then return it.square end
	if K.built and K.built.placeSpot then
		local spot = K.built.placeSpot
		return WC.Aim.Guide("Panel", spot)
	end
	return nil
end

-- What cross does on the lit row, and the words the legend says for it: one decision, read by both, so
-- the prompt and the act never disagree (ui-style.md section 4: a door goes in, a thing's or a command's
-- verb acts, a verb greyed says why and does nothing). { words, press } | { words, open } |
-- { words, cant = true } | nil (a press out: its row's glint says so)
local function crossOf(it)
	if not it then return nil end
	if it.press then
		local press = pressOf(it)
		if press then return { words = press.words, press = press } end
		local cant = cantOf(it)
		return cant and { words = cant, cant = true } or nil
	end
	if it.to then return { words = it.name, open = function() pushAddress(it.to, it.name) end } end
	if it.go then return { words = it.go.title or it.name, open = function() pushPlace(it.go) end } end
	local cant = cantOf(it)
	return cant and { words = cant, cant = true } or nil
end
P.CrossOf = crossOf

-- the press as the up edge hands it to the window's cross button (WindowKeys.lua): its macro, or its act
-- inside the player's press (WC.Press, WCWinPress)
local function released(it, press)
	if press.before then press.before(it) end
	C_Timer.After(0.1, draw)
	if press.macro then return { macro = press.macro } end
	if press.secure then
		return { label = press.words, press = function() press.fn(it) end }
	end
	press.fn(it)
	return nil
end
local function same(a, it, press)
	return it.ident == a.ident and press.words == a.words and press.macro == a.macro and press.expect == a.expect
end

local pad = {
	move = function(dx, dy)
		if dy ~= 0 then moveCursor(dy)
		elseif dx ~= 0 then stepView(dx) end
	end,
	crossDown = function()
		cancelHold()
		if WC.Mouse() or not K.entered then return nil end
		local it = P.Chosen()
		local c = crossOf(it)
		if not c or c.cant then return nil end
		if c.open then
			c.open()
			return "plain"
		end
		local press = c.press
		if not guarded(press) then
			press.fn(it)
			draw()
			return "plain"
		end
		if WC.InCombat() or InCombatLockdown() then return nil end
		local armed = { ident = it.ident, words = press.words, macro = press.macro, expect = press.expect, at = GetTime(), need = press.hold }
		if press.hold then
			K.hold = armed
			local row = K.list and K.list:RowOf(it.ident)
			if row then
				row.charge = row.charge or S.Charge(row)
				row.charge:Set(K.hold)
				K.holdRow = row
			end
			WC.Send("LEGEND_HOLD", press.hold)
		else
			K.armed = armed
		end
		return "armed"
	end,
	crossUp = function()
		if WC.Mouse() or not K.entered or WC.InCombat() or InCombatLockdown() then
			cancelHold()
			return nil
		end
		local it = P.Chosen()
		local c = crossOf(it)
		local press = c and c.press
		local a = K.hold or K.armed
		local held = K.hold == nil or S.Held(K.hold, GetTime())
		cancelHold()
		if not (a and press and same(a, it, press) and held) then return nil end
		if press.ready and not press.ready() then return nil end
		return released(it, press)
	end,
	cancelHold = cancelHold,
	circle = function() popPlace() end,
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
		local it = P.Chosen()
		local c = crossOf(it)
		local press = c and c.press
		if c and c.cant then
			out[#out + 1] = { "PAD1", c.words, dim = true, cant = true }
		elseif press and press.hold then
			local full = K.hold and K.hold.ident == it.ident and S.Held(K.hold, GetTime())
			out[#out + 1] = { "PAD1", full and S.RELEASE or c.words, true, lit = full or nil }
		elseif c then
			out[#out + 1] = { "PAD1", c.words }
		end
		local under = K.nav and K.nav:Under()
		out[#out + 1] = { "PAD2", under and (under.place.title or "Panel") or "Chat" }
		if K.built and K.built.views and #K.built.views > 1 then
			out[#out + 1] = { "DIRPADHORIZONTAL", "View" }
		end
		return out
	end,
}

-- Public API -----------------------------------------------------------------
function P.IsOpen(slot)
	return activeRecord(slot) ~= nil
end

function P.Entered()
	return K.entered and P.IsOpen() and not WC.Mouse()
end

function P.Title(slot)
	local rec = activeRecord(slot)
	if not rec then return nil end
	return rec.title or (rec.spec and rec.spec.title) or (K.built and K.built.title) or (rec.spec and rec.spec.to) or "Panel"
end

function P.HistoryCount(slot)
	return #(slotState(slot).history)
end

function P.Enter()
	if not P.IsOpen() or WC.Mouse() then return end
	K.entered = true
	draw()
end

function P.Exit()
	exitPanel()
end

function P.Close(slot)
	closePanel(slot)
end

function P.OpenHistory()
	if not P.IsOpen() then return end
	K.entered = not WC.Mouse()
	openHistory()
end

function P.Page()
	return K.panel, pad, K.ui.head
end

function P.Contains(hit)
	local panel = K.panel
	if not (panel and panel:IsShown()) then return false end
	while hit and not hit:IsForbidden() do
		if hit == panel then return true end
		hit = hit:GetParent()
	end
	return false
end

function P.Navigate(addr, title)
	if not P.IsOpen() then return end
	pushAddress(addr, title)
end

function P.Open(spec, slot)
	slot = slot or WC.Link.Current() or currentSlot()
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
	st.view = nil
	st.open = true
	if slot == currentSlot() then
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		layout()
		draw()
	end
	return ("panel opened: %s"):format(saved.title or saved.to or "Panel")
end

function P.OnConversation(slot)
	cancelHold()
	K.entered = false
	K.nav = nil
	K.chosen = nil
	K.hovered = nil
	layout()
	draw()
end

function P.OnTab(frame, tabId)
	if tabId ~= 1 then
		cancelHold()
		K.entered = false
	end
	layout(frame)
	if tabId == 1 and P.IsOpen() then draw() end
end

function P.PlaceRoom(frame)
	layout(frame)
	if P.IsOpen() and (frame.currentTab or 1) == 1 then draw() end
end

-- Step dispatch handler: `{ kind = "panel", ... }`
WC.Link.Handle("panel", function(inbox)
	for _, issue in ipairs(inbox.issues or {}) do WC.Sandbox.Record("panel", issue) end
	if inbox.issues and not (inbox.to or inbox.sections or inbox.views) then return "panel declined" end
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
mod:On("INPUT_MODE", function()
	if WC.Mouse() then
		cancelHold()
		K.entered = false
	end
	layout()
	if P.IsOpen() then draw() end
end)
mod:On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		cancelHold()
		hideSurfaces()
	end
	if P.IsOpen() then draw() end
end)
mod:On("ERRANDS_CHANGED", function()
	if P.IsOpen() and K.ui and K.ui.panel:IsVisible() then draw() end
end)
