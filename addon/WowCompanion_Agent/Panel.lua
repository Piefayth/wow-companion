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
--       (or scrolls); Left/Right steps views (Style.ViewSwitcher) at any stack depth; Cross is WC.RowCross;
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
K.streamRev = K.streamRev or {}
K.dirty = K.dirty or {}
K.widgets = K.widgets or {}
-- slot -> true: a reload asked for this session (a look's, a `reload` step's, Link's running low),
-- the Reload UI action on top of that conversation's panel until the reload itself clears it
K.reload = K.reload or {}

local CHART_LEAST = 110
local LIVE_TICK = 0.5
local PANEL_PAD = 16
local STAGE_PAD = 14
local SECTION_GAP = 18
local STAGE_DIV_ABOVE = 11
local STAGE_DIV_BELOW = 12
local CROWN_H = 42
local CROWN_SHELF_BASE = 47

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

local R = WC.Row

-- Forward declarations
local draw, ensureUI, pushPlace, pushAddress, popPlace, popTo, openHistory, closePanel, selectHistory, openInTab
local releaseAllWidgets, releaseWidgetsByName, panelUsesWidget, findSubPage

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
	if InCombatLockdown() then return end

	local ui = { frame = frame }
	local root = _G.WowCompanionPanel
	if not root then
		local made, created = pcall(CreateFrame, "Frame", "WowCompanionPanel", UIParent,
			"FocusFramesInterfaceTemplate, GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
		root = made and created or CreateFrame("Frame", "WowCompanionPanel", UIParent)
		root:Hide()
	end
	root:EnableMouse(false)
	if WC.FocusArt and WC.FocusArt.Dress then WC.FocusArt.Dress(root) end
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

	-- Scrollable content area (TipBlock + Lines + Block containers + Widget hosts + Style.List + Lead Stages)
	local scrollHost = WC.ChildFrame("Frame", panel, true)
	ui.scrollHost = scrollHost
	ui.host = WC.ScrollHost(scrollHost)
	local content = ui.host.content
	ui.scroll, ui.content = ui.host.scroll, content
	local page = WC.ChildFrame("Frame", content, true)
	ui.page = page

	-- Fixed forged crown + optional upper visual inset (map/chart), sitting above scrollHost.
	ui.inset = WC.ChildFrame("Frame", panel, true)
	ui.inset:SetFrameLevel(panel:GetFrameLevel() + 5)
	ui.inset:SetPoint("TOPLEFT")
	ui.inset:SetPoint("TOPRIGHT")
	ui.inset:SetHeight(CROWN_H)

	local crown = WC.ChildFrame("Frame", ui.inset, true)
	crown:SetPoint("TOPLEFT", ui.inset, "TOPLEFT", 0, 0)
	crown:SetPoint("TOPRIGHT", ui.inset, "TOPRIGHT", 0, 0)
	crown:SetHeight(CROWN_H)
	local crownStone = crown:CreateTexture(nil, "BACKGROUND", nil, 0)
	S.Stone(crownStone, "you")
	crownStone:SetAllPoints()
	local seamTop = S.Unsnapped(crown:CreateTexture(nil, "ARTWORK", nil, 6))
	seamTop:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.56)
	seamTop:SetPoint("BOTTOMLEFT", crown, "BOTTOMLEFT", 0, 1)
	seamTop:SetPoint("BOTTOMRIGHT", crown, "BOTTOMRIGHT", 0, 1)
	seamTop:SetHeight(1)
	local seamBot = S.Unsnapped(crown:CreateTexture(nil, "ARTWORK", nil, 6))
	seamBot:SetColorTexture(0, 0, 0, 0.80)
	seamBot:SetPoint("BOTTOMLEFT", crown, "BOTTOMLEFT", 0, 0)
	seamBot:SetPoint("BOTTOMRIGHT", crown, "BOTTOMRIGHT", 0, 0)
	seamBot:SetHeight(1)
	ui.crown = crown

	-- Crown drop shadow sits on panel above scrollHost so inset clipping never cuts it off.
	local shadowHost = WC.ChildFrame("Frame", panel, true)
	WC.MarkIgnored(shadowHost)
	shadowHost:EnableMouse(false)
	shadowHost:SetFrameLevel(panel:GetFrameLevel() + 8)
	shadowHost:SetPoint("TOPLEFT", crown, "BOTTOMLEFT", 0, 0)
	shadowHost:SetPoint("TOPRIGHT", crown, "BOTTOMRIGHT", 0, 0)
	shadowHost:SetHeight(12)
	local crownShadow = S.Unsnapped(shadowHost:CreateTexture(nil, "OVERLAY"))
	crownShadow:SetTexture([[Interface\Common\ShadowOverlay-Top]])
	crownShadow:SetAlpha(0.70)
	crownShadow:SetAllPoints()
	ui.shadowHost = shadowHost

	-- Panel title (depth 1) and breadcrumb trail (depth > 1), inside the forged crown.
	ui.title = S.Font(crown, S.PanelFont(15), S.PANEL_INK.title)
	ui.title:SetJustifyH("LEFT")
	ui.title:SetWordWrap(false)
	ui.run = S.Font(crown, S.PanelFont(10), S.PANEL_INK.mute)
	ui.run:SetJustifyH("RIGHT")
	ui.run:SetWordWrap(false)
	ui.run:SetWidth(112)

	-- Compact 20px status pill (WAITING / LIVE / HISTORY a/b, optional view fraction + divider).
	local pill = WC.ChildFrame("Frame", crown, true)
	pill:SetHeight(20)
	local pillBg = S.Unsnapped(pill:CreateTexture(nil, "BACKGROUND", nil, 2))
	pillBg:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.09)
	pillBg:SetAllPoints()
	pill.hair = S.Hairframe(pill, pillBg, { S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.48 })
	ui.statusView = S.Font(pill, S.PanelFont(11), S.PANEL_INK.paper)
	ui.statusView:SetJustifyH("CENTER")
	ui.statusView:SetJustifyV("MIDDLE")
	ui.statusView:SetWordWrap(false)
	ui.statusDiv = S.Unsnapped(pill:CreateTexture(nil, "ARTWORK", nil, 6))
	ui.statusDiv:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.42)
	ui.statusDiv:Hide()
	ui.status = S.Font(pill, S.PanelFont(10), S.PANEL_INK.title)
	ui.status:SetJustifyH("CENTER")
	ui.status:SetJustifyV("MIDDLE")
	ui.status:SetWordWrap(false)
	pill:Hide()
	ui.statusPill = pill

	local subHead = WC.ChildFrame("Frame", crown, true)
	subHead:SetHeight(24)
	subHead:Hide()
	ui.subHead = subHead
	ui.subHeader = WC.PageHeader(subHead, {
		back = function() popPlace() end,
		pick = function(c) if c.at then popTo(c.at) end end,
		backOffset = -5,
		backGap = 23,
		trail = {
			leafFont = S.PanelFont(15),
			crumbFont = S.PanelFont(12),
			leafSize = 15,
			crumbSize = 12,
			leafColor = S.PANEL_INK.title,
			crumbColor = S.BRONZE,
			sepColor = S.PANEL_INK.mute,
			sep = 20,
			rowH = 24,
		},
	})

	ui.chips = S.ViewSwitcher(crown)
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

	local group = WC.Motion.Group(content)
	ui.motion, ui.fades = group, group:Ink()
	local progress = group:Track({ curve = "carry", value = 1 })
	ui.progress = progress
	ui.blockTargets = {}
	ui.lineBlocks = {}
	ui.lineSpare = {}
	ui.widgetHosts = {}
	ui.widgetHostPool = {}
	ui.stages = {}
	ui.scroller = group:Scroll(ui.scroll, content, function()
		ui.inset:SetHeight(progress:Blend(ui.fromTop, ui.top))
	end)
	ui.scroll:HookScript("OnScrollRangeChanged", function() ui.scroller:RangeChanged() end)
	local function applyBlockOffsets()
		local settled = progress:Settled()
		for _, tr in pairs(ui.blockTargets or {}) do
			local cy = progress:Blend(tr.fromY, tr.toY)
			local ch = progress:Blend(tr.fromH, tr.toH)
			tr.curY, tr.curH = cy, ch
			if tr.kind == "stage" and tr.stage then
				tr.stage:Set(tr.x or 0, cy, tr.w, ch, tr.dividers)
			elseif tr.frame and group:CanMove(tr.frame) then
				tr.frame:ClearAllPoints()
				tr.frame:SetPoint("TOPLEFT", page, "TOPLEFT", tr.x or 0, cy)
			elseif tr.kind == "list" then
				local dy = cy - tr.toY
				if dy ~= 0 or tr.shifted then
					tr.shifted = dy ~= 0
					for i = tr.firstIdx, tr.lastIdx do
						local row = ui.list.painted[i]
						local top = ui.list.tops[i]
						if row and top and group:CanMove(row) then
							local ry = top.y + dy
							local ix = row.entry and row.entry.insetX or 0
							row:ClearAllPoints()
							row:SetPoint("TOPLEFT", page, "TOPLEFT", ix, ry)
							row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -ix, ry)
						end
					end
					for _, lbl in ipairs(tr.labels or {}) do
						if lbl.frame and lbl.frame:IsShown() and group:CanMove(lbl.frame) then
							lbl.frame:ClearAllPoints()
							lbl.frame:SetPoint("TOPLEFT", page, "TOPLEFT", lbl.x, lbl.baseY + dy)
							lbl.frame:SetPoint("RIGHT", page, "RIGHT", -lbl.tail, 0)
						end
					end
					for _, bx in ipairs(tr.boxes or {}) do
						if bx.box then
							bx.box:Set(bx.x, bx.baseY + dy, bx.w, bx.h)
						end
					end
				end
			end
			if settled then
				tr.fromY, tr.curY, tr.fromH, tr.curH = tr.toY, tr.toY, tr.toH, tr.toH
			end
		end
	end
	-- Replacement rows already have their measured height. While the
	-- scroll child shrinks, keep the viewport inside that shorter page.
	local function view()
		local y, height = ui.scroll:GetVerticalScroll(), ui.scroll:GetHeight()
		local at = math.min(y, math.max(0, page:GetHeight() - height))
		page:SetPoint("TOPLEFT", content, "TOPLEFT", 0, at - y)
		ui.list:View(at, height)
		if ui.sizing then applyBlockOffsets() end
	end
	group:OnCommit(function()
		if not ui.sizing and not ui.scroller:NeedsCommit() then return end
		if not group:CanMove(ui.inset) or not group:CanMove(page) then return end
		ui.sizing = not progress:Settled()
		ui.inset:SetClipsChildren(ui.sizing and ui.fromTop ~= ui.top)
		content:SetClipsChildren(ui.sizing and ui.fromBody < ui.body)
		ui.scroller:Commit(progress:Blend(ui.fromBody, ui.body))
		view()
		applyBlockOffsets()
		ui.host:Overflow()
	end)

	ui.tipBlock = S.TipBlock(page)
	ui.lines = WC.Lines(page, { panel = true })
	ui.list = S.List(page,
		function(it) P.OnChoose(it) end,
		function(it) P.OnOpen(it) end,
		function(it, row)
			local menu = P.RowMenu(it)
			if #menu > 0 then WC.ConvMenu.Show(menu, row or panel, root) end
		end
	)
	ui.list.open = true
	ui.list.clickContext = function() return K.nav and K.nav:Top(), currentSlot() end
	ui.list.onDouble = function(it)
		if it.kind == "thing" and it.ident == K.chosen then P.OnOpen(it) end
	end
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
	return ui
end

-- Navigation stack for the panel (depth 1 = active panel root; depth > 1 = linked page / sub-page / history).
local function ensureNav()
	local rec = activeRecord()
	if not rec then K.nav = nil; return nil end
	local rootId = rec == RELOAD_ONLY and "root:reload" or "root:" .. tostring(slotState().active)
	if not K.nav or K.nav:Entry(1).place.spec ~= rec.spec then
		local title = (rec.spec and (rec.spec.title or rec.spec.to)) or "Panel"
		K.nav = WC.Nav.New({ id = rootId, title = title, spec = rec.spec })
		K.nav:Entry(1).filter = slotState().view
	end
	return K.nav
end

local function setView(nav, key)
	nav:Top().filter = key
	if nav:Depth() == 1 then
		slotState().view = key
	end
	K.chosen = nil
	K.freeScroll = nil
	if K.ui then
		K.ui.blockTargets = {}
		K.ui.motion:Reset()
		K.ui.list:Reset()
		K.ui.scroll:SetVerticalScroll(0)
	end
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
	local listRanges, leadRuns = {}, {}
	if page.flow and #page.flow > 0 then
		rows = {}
		local parts = {}
		for idx, part in ipairs(page.flow) do
			local bid = part.id or ("flow:" .. idx)
			local firstIdx = #rows + 1
			if part.lines and #part.lines > 0 then
				rows[#rows + 1] = R.Block { block = part.lines, blockId = bid, weight = part.weight, leadGroup = part.leadGroup }
			elseif part.widget then
				rows[#rows + 1] = R.Block { panelWidget = part.widget, blockId = bid, weight = part.weight, leadGroup = part.leadGroup }
			elseif part.items then
				for i = part.items[1], part.items[2] do rows[#rows + 1] = built.items[i] end
				if #rows >= firstIdx then
					listRanges[#listRanges + 1] = { id = bid, firstIdx = firstIdx, lastIdx = #rows }
				end
			end
			if #rows >= firstIdx then
				parts[#parts + 1] = {
					id = bid,
					weight = part.weight,
					leadGroup = part.leadGroup,
					firstIdx = firstIdx,
					lastIdx = #rows,
				}
			end
		end
		-- Assign stage insets and section/member vertical rhythm from non-empty flow parts,
		-- and collect contiguous runs sharing one authored leadGroup into shared Style.Stage specs.
		local curRun
		for k, pt in ipairs(parts) do
			local prev, nxt = parts[k - 1], parts[k + 1]
			local isLead = pt.leadGroup ~= nil
			local samePrev = isLead and prev ~= nil and prev.leadGroup == pt.leadGroup
			local sameNext = isLead and nxt ~= nil and nxt.leadGroup == pt.leadGroup
			local padBefore
			if k == 1 then
				padBefore = isLead and STAGE_PAD or 0
			elseif samePrev then
				padBefore = STAGE_DIV_ABOVE + STAGE_DIV_BELOW
			else
				padBefore = SECTION_GAP + (isLead and STAGE_PAD or 0)
			end
			local padAfter = (isLead and not sameNext) and STAGE_PAD or 0
			local insetX = isLead and STAGE_PAD or 0
			for r = pt.firstIdx, pt.lastIdx do
				rows[r].padBefore = r == pt.firstIdx and padBefore or 0
				rows[r].padAfter = r == pt.lastIdx and padAfter or 0
				rows[r].insetX = insetX
			end
			if isLead then
				if curRun and curRun.leadGroup == pt.leadGroup then
					curRun.members[#curRun.members + 1] = pt
				else
					curRun = { id = "_stage:" .. pt.id, leadGroup = pt.leadGroup, members = { pt } }
					leadRuns[#leadRuns + 1] = curRun
				end
			else
				curRun = nil
			end
		end
	elseif #rows > 0 then
		listRanges[1] = { id = "_items", firstIdx = 1, lastIdx = #rows }
	end
	built.laid = rows
	built.listRanges = listRanges
	built.leadRuns = leadRuns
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

local function selectRow(row)
	local select = row and row.select
	if K.selectRow and K.selectRow ~= select then K.selectRow(nil) end
	K.selectRow = select
	if select then select(row) end
end

function P.Deactivate()
	cancelHold()
	hideSurfaces()
	selectRow(nil)
end

function P.IsLive()
	local record = activeRecord()
	return record and record.live
end

local function layout(publication)
	local frame = WC.Companion.built()
	if frame then frame.placeRoom(publication) end
end

local function panelVerbs(built, it)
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

-- Registered Widget Host (dev-load safe via K.widgets) -----------------------
local function releaseWidgetSlot(ui, blockId)
	local slot = ui and ui.widgetHosts and ui.widgetHosts[blockId]
	if not slot then return end
	if slot.created and slot.def then
		local cleanup = slot.def.release or slot.def.destroy
		if type(cleanup) == "function" then pcall(cleanup, slot.state, slot.inner) end
	end
	if slot.inner then slot.inner:Hide() end
	if slot.head then slot.head:Hide() end
	if slot.fallbackLines then slot.fallbackLines:Hide() end
	if slot.host then
		slot.host:Hide()
		slot.host:ClearAllPoints()
		slot.host:SetPoint("TOPLEFT", ui.page, "TOPLEFT", 0, 0)
		slot.host:SetSize(1, 1)
	end
	slot.created, slot.state, slot.def, slot.name, slot.inner = nil, nil, nil, nil, nil
	ui.widgetHosts[blockId] = nil
	ui.widgetHostPool = ui.widgetHostPool or {}
	if slot.host then ui.widgetHostPool[#ui.widgetHostPool + 1] = slot end
end

releaseAllWidgets = function(ui)
	if not (ui and ui.widgetHosts) then return end
	local ids = {}
	for bid in pairs(ui.widgetHosts) do ids[#ids + 1] = bid end
	for _, bid in ipairs(ids) do releaseWidgetSlot(ui, bid) end
end

releaseWidgetsByName = function(name)
	local ui = K.ui
	if not (ui and ui.widgetHosts) then return end
	local ids = {}
	for bid, slot in pairs(ui.widgetHosts) do
		if slot.name == name then ids[#ids + 1] = bid end
	end
	for _, bid in ipairs(ids) do releaseWidgetSlot(ui, bid) end
end

panelUsesWidget = function(name)
	local built = K.built
	if built and built.flow then
		for _, part in ipairs(built.flow) do
			if part.widget and part.widget.name == name then return true end
		end
	end
	if K.ui and K.ui.widgetHosts then
		for _, slot in pairs(K.ui.widgetHosts) do
			if slot.name == name then return true end
		end
	end
	return false
end

function P.RegisterWidget(name, def)
	if type(name) ~= "string" or name == "" then
		error("WC.Panel.RegisterWidget: name must be a non-empty string", 2)
	end
	if type(def) ~= "table" or type(def.create) ~= "function" or type(def.layout) ~= "function" then
		error("WC.Panel.RegisterWidget: def must provide create and layout functions", 2)
	end
	if K.widgets[name] then releaseWidgetsByName(name) end
	K.widgets[name] = def
	if P.IsOpen() and panelUsesWidget(name) then draw() end
end

function P.UnregisterWidget(name)
	if type(name) ~= "string" or name == "" then return end
	local used = panelUsesWidget(name)
	releaseWidgetsByName(name)
	K.widgets[name] = nil
	if used and P.IsOpen() then draw() end
end

local function mountWidget(ui, widget, w, built)
	local bid = widget.id
	local name = widget.name
	local def = type(name) == "string" and K.widgets[name] or nil
	ui.widgetHosts = ui.widgetHosts or {}
	local slot = ui.widgetHosts[bid]
	if not slot then
		ui.widgetHostPool = ui.widgetHostPool or {}
		slot = table.remove(ui.widgetHostPool)
		if not slot then
			local host = WC.ChildFrame("Frame", ui.page, true)
			slot = { host = host }
		end
		ui.widgetHosts[bid] = slot
	end
	local function showFallback(msg, kind)
		if slot.inner then slot.inner:Hide() end
		if slot.head then slot.head:Hide() end
		slot.fallbackLines = slot.fallbackLines or WC.Lines(slot.host, { panel = true })
		local lines = {}
		if widget.label and widget.label ~= "" then
			lines[#lines + 1] = { kind = "head", text = widget.label:upper(), weight = widget.weight }
		end
		lines[#lines + 1] = { text = msg, kind = kind, weight = widget.weight }
		local h = math.max(1, -slot.fallbackLines:Lay(lines, w, 0))
		slot.host:SetSize(w, h)
		slot.host:Show()
		return slot.host, h
	end
	if not def then
		if slot.created then
			local cleanup = slot.def and (slot.def.release or slot.def.destroy)
			if type(cleanup) == "function" then pcall(cleanup, slot.state, slot.inner) end
			if slot.inner then slot.inner:Hide() end
			slot.created, slot.state, slot.def, slot.name, slot.inner = nil, nil, nil, nil, nil
		end
		local msg = (type(widget.fallback) == "string" and widget.fallback ~= "") and widget.fallback
			or ("Widget unavailable: " .. tostring(name or ""))
		return showFallback(msg, "dim")
	end
	if def.live == true then built.hasLive = true end
	local ctx = {
		style = WC.Style,
		motion = ui.motion,
		inCombat = WC.InCombat,
		open = pushAddress,
		requestLayout = function() draw() end,
	}
	if not slot.created or slot.name ~= name or slot.def ~= def then
		if slot.created and slot.def then
			local cleanup = slot.def.release or slot.def.destroy
			if type(cleanup) == "function" then pcall(cleanup, slot.state, slot.inner) end
		end
		if slot.inner then slot.inner:Hide() end
		slot.created, slot.state, slot.def, slot.name = nil, nil, nil, nil
		slot.inner = WC.ChildFrame("Frame", slot.host, true)
		slot.inner:SetWidth(w)
		local ok, state = pcall(def.create, slot.inner, ctx)
		if not ok then
			slot.inner:Hide()
			slot.inner = nil
			return showFallback("Widget error: " .. name, "bad")
		end
		slot.created, slot.state, slot.def, slot.name = true, state, def, name
	end
	if slot.fallbackLines then slot.fallbackLines:Hide() end
	local headH = 0
	if widget.label and widget.label ~= "" then
		slot.head = slot.head or WC.Lines(slot.host, { panel = true })
		headH = math.max(0, -slot.head:Lay({ { kind = "head", text = widget.label:upper(), weight = widget.weight } }, w, 0))
	elseif slot.head then
		slot.head:Hide()
	end
	slot.inner:ClearAllPoints()
	slot.inner:SetPoint("TOPLEFT", slot.host, "TOPLEFT", 0, -headH)
	slot.inner:SetWidth(w)
	local ok, wh = pcall(def.layout, slot.state, widget.data, w, ctx)
	if not ok or type(wh) ~= "number" or wh < 0 or wh ~= wh then
		slot.inner:Hide()
		return showFallback("Widget error: " .. name, "bad")
	end
	slot.inner:SetHeight(math.max(1, wh))
	slot.inner:Show()
	local totalH = math.max(1, headH + wh)
	slot.host:SetSize(w, totalH)
	slot.host:Show()
	return slot.host, totalH
end

local function acquireLineBlock(ui, blockId)
	ui.lineBlocks = ui.lineBlocks or {}
	ui.lineSpare = ui.lineSpare or {}
	local view = ui.lineBlocks[blockId]
	if not view then
		view = table.remove(ui.lineSpare)
		if not view then
			local host = WC.ChildFrame("Frame", ui.page, true)
			view = WC.Lines(host, { panel = true })
			view.host = host
		end
		ui.lineBlocks[blockId] = view
	end
	return view
end

-- The inset, scroll child, and keyed block offsets share one clock.
local function fit(ui, top, body, publication)
	local page, sc, progress = K.built, ui.scroller, ui.progress
	local same = ui.top == top and ui.body == body and not ui.blocksMoved
	local moving = not progress:Settled()
	local live = activeRecord() and activeRecord().live
	local preserve = same and moving and (live or not page.map and #page.items == 0)
	local animate = publication and publication.live
	local instant = not (animate or preserve)
	if not same or animate and publication.first then
		ui.top, ui.body = top, body
		ui.fromTop, ui.fromBody = ui.inset:GetHeight(), ui.content:GetHeight()
		if animate and publication.first then ui.fromTop, ui.fromBody = publication.titleBottom, 1 end
		local travel = top + body - ui.fromTop - ui.fromBody
		if travel == 0 and ui.blocksMoved then
			for _, tr in pairs(ui.blockTargets or {}) do
				local d = tr.toY - tr.fromY
				if math.abs(d) > math.abs(travel) then travel = d end
			end
		end
		progress:Restart(travel, instant)
	elseif instant then
		progress:Jump(1)
	end
	if publication and publication.follow then
		sc:PinBottom(instant, animate and same and not moving)
	elseif publication or not live and not preserve then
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
	if not P.IsOpen() or frame.currentTab ~= 1 then return end
	ui.record, ui.slot = activeRecord(), currentSlot()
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
		if K.chosen and not ui.list:Find(items, K.chosen) then K.chosen = nil end
	end

	-- the row read for: the chosen one, and with the mouse the one under the pointer (an errand reads its
	-- listings as the pointer reaches it, as the Errands tab does)
	local readAt = chosenAt
	if mouse and K.hovered ~= nil then readAt = ui.list:Find(items, K.hovered) or chosenAt end
	selectRow(items[readAt])
	syncMapSelection(built)

	local pad = PANEL_PAD
	local fullW = math.max(160, ui.width or ui.panel:GetWidth() or 300)
	local innerW = math.max(120, fullW - 2 * pad)
	local rawH = ui.panel:GetHeight() or 0
	local panelH = math.max(160, rawH > 40 and rawH or ui.height)

	-- Sculpted view switcher shelf inside crown when multiple views exist.
	local views = built.views
	local hasShelf = views and #views > 1
	local viewIdx = 1
	if hasShelf then
		for i, v in ipairs(views) do
			if v.key == built.viewKey then viewIdx = i break end
		end
		ui.chips:ClearAllPoints()
		ui.chips:SetPoint("TOPLEFT", ui.crown, "TOPLEFT", pad, -37)
		ui.chips:SetWidth(innerW)
		local chH = ui.chips:Set(views, built.viewKey, function(key)
			local nav = ensureNav()
			if nav then setView(nav, key) end
		end)
		ui.chips:Show()
		ui.crownH = CROWN_SHELF_BASE + (chH or S.VIEW_H)
	else
		ui.chips:Hide()
		ui.crownH = CROWN_H
	end
	ui.crown:SetHeight(ui.crownH)
	local cy = hasShelf and 19 or 21

	-- Compact 20px right-aligned status pill (WAITING / LIVE / HISTORY a/b + optional view fraction).
	local st = slotState()
	local rec = activeRecord()
	local isLive = rec and rec.live
	local isHistory = not isLive and #st.history > 1
	local settledWord = isLive and "LIVE"
		or isHistory and ("HISTORY %d/%d"):format(st.active or 1, #st.history)
		or nil
	local statusWord = built.waiting and "WAITING" or settledWord
	local viewCount = hasShelf and ("%d/%d"):format(viewIdx, #views) or nil
	local function measurePill(word, vc)
		if not word and not vc then return 0, 0, 0 end
		local rightText = word or vc
		local rightFont = word and S.PanelFont(10) or S.PanelFont(11)
		ui.status:SetFontObject(rightFont)
		ui.status:SetWidth(0)
		ui.status:SetText(rightText)
		local sw = math.ceil(ui.status:GetUnboundedStringWidth())
		local nw = 0
		if word and vc then
			ui.statusView:SetFontObject(S.PanelFont(11))
			ui.statusView:SetWidth(0)
			ui.statusView:SetText(vc)
			nw = math.ceil(ui.statusView:GetUnboundedStringWidth())
		end
		return sw + 18 + (nw > 0 and (nw + 17) or 0), sw, nw
	end
	local waitingW = (built.waiting or built.hasLive) and select(1, measurePill("WAITING", viewCount)) or 0
	local settledW = settledWord and select(1, measurePill(settledWord, viewCount)) or 0
	local pillW, sw, nw = measurePill(statusWord, viewCount)
	if pillW > 0 then
		ui.statusPill:ClearAllPoints()
		ui.statusPill:SetPoint("TOPRIGHT", ui.crown, "TOPRIGHT", -pad, -(cy - 10))
		ui.statusPill:SetSize(pillW, 20)
		ui.statusPill.hair:SetShown(true)
		local sc = (statusWord and not isHistory) and S.PANEL_INK.title
			or statusWord and S.PANEL_INK.body
			or S.PANEL_INK.paper
		ui.status:SetTextColor(sc[1], sc[2], sc[3], 1)
		ui.status:ClearAllPoints()
		ui.status:SetPoint("CENTER", ui.statusPill, "RIGHT", -9 - sw / 2, 0)
		ui.status:Show()
		if statusWord and viewCount then
			ui.statusView:SetTextColor(S.PANEL_INK.paper[1], S.PANEL_INK.paper[2], S.PANEL_INK.paper[3], 1)
			ui.statusView:ClearAllPoints()
			ui.statusView:SetPoint("CENTER", ui.statusPill, "LEFT", 9 + nw / 2, 0)
			ui.statusView:Show()
			ui.statusDiv:ClearAllPoints()
			ui.statusDiv:SetPoint("LEFT", ui.statusPill, "LEFT", 17 + nw, 0)
			ui.statusDiv:SetSize(S.Snap(ui.statusPill, S.HAIR), 12)
			ui.statusDiv:Show()
		else
			ui.statusView:Hide()
			ui.statusDiv:Hide()
		end
		ui.statusPill:Show()
	else
		ui.status:SetText("")
		ui.statusView:Hide()
		ui.statusDiv:Hide()
		ui.statusPill:Hide()
	end

	-- Reserve steady width for pill (+12 gap); hide optional job caption first under pressure.
	local pillReserve = math.max(pillW, waitingW, settledW)
	local stateW = pillReserve > 0 and (pillReserve + 12) or 0
	local runW = ui.run:GetWidth()
	local room = innerW - stateW - runW - 10
	local names
	local fits = room >= ui.title:GetUnboundedStringWidthForText(built.title or "Panel")
	if K.nav and K.nav:Depth() > 1 then
		names = {}
		for i = 1, K.nav:Depth() do names[i] = K.nav:Entry(i).place.title or "Panel" end
		fits = ui.subHeader.trail:Fits(names, room - 23)
	end
	ui.run:SetShown(fits)
	ui.run:ClearAllPoints()
	ui.run:SetPoint("RIGHT", ui.crown, "TOPRIGHT", -pad - stateW, -cy)
	if fits then stateW = stateW + runW + 10 end
	P.SetRunCaption(currentSlot(), WC.Jobs and WC.Jobs.RunCaption(currentSlot()))
	if names then
		ui.title:Hide()
		ui.subHead:ClearAllPoints()
		ui.subHead:SetPoint("TOPLEFT", ui.crown, "TOPLEFT", pad, -(cy - 12))
		ui.subHead:SetPoint("TOPRIGHT", ui.crown, "TOPRIGHT", -pad - stateW, -(cy - 12))
		ui.subHeader:Draw(names)
		ui.subHead:Show()
	else
		ui.subHead:Hide()
		ui.title:ClearAllPoints()
		ui.title:SetPoint("TOPLEFT", ui.crown, "TOPLEFT", pad, -(cy - 8))
		ui.title:SetWidth(math.max(1, innerW - stateW))
		ui.title:SetText(built.title or "Panel")
		ui.title:Show()
	end

	local y = ui.crownH
	if publication then publication.titleBottom = CROWN_H end

	local dockH = layDock(ui, innerW, built)

	-- Optional upper visual: MapView or Chart (below the forged crown inside ui.inset)
	local availH = math.max(80, panelH - y - dockH - S.PANEL_PAD)
	if built.map then
		ui.chart:Hide()
		ui.mapView.frame:ClearAllPoints()
		ui.mapView.frame:SetPoint("TOPLEFT", ui.inset, "TOPLEFT", pad, -(y + 4))
		ui.mapView.frame:SetPoint("TOPRIGHT", ui.inset, "TOPRIGHT", -pad, -(y + 4))
		local map = setmetatable({}, { __index = built.map })
		map.onPick = function(entry)
			if entry and entry.key then
				K.chosen = entry.key
				K.freeScroll = nil
				draw()
			end
		end
		local mh = math.floor(availH * 0.44)
		local shown, used = ui.mapView:Draw(map, innerW, mh)
		if shown then y = y + used + S.PANEL_PAD end
	elseif built.chart then
		ui.mapView:Hide()
		local ch = math.max(CHART_LEAST, math.floor(availH * 0.36))
		ui.chart:ClearAllPoints()
		ui.chart:SetPoint("TOPLEFT", ui.inset, "TOPLEFT", pad, -(y + 4))
		ui.chart:SetPoint("TOPRIGHT", ui.inset, "TOPRIGHT", -pad, -(y + 4))
		ui.chart:SetHeight(ch)
		ui.chart:Words(built.chart.words or "none")
		ui.chart:Plot(built.chart.reads, built.chart.line, nil, built.chart.span, time(), false)
		ui.chart:Show()
		y = y + ch + S.PANEL_PAD
	else
		ui.mapView:Hide()
		ui.chart:Hide()
	end

	-- Scrollable content region starts cleanly below the crown/inset; only the body scrolls.
	ui.scrollHost:ClearAllPoints()
	ui.scrollHost:SetPoint("TOPLEFT", ui.inset, "BOTTOMLEFT", pad, 0)
	ui.scrollHost:SetPoint("BOTTOMRIGHT", ui.panel, "BOTTOMRIGHT", -pad, dockH > 0 and (S.PANEL_PAD + dockH) or 0)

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
		if it.kind == "door" and not it.leadAction then chevrons = true break end
	end

	local function layContent(w)
		ui.page:SetWidth(w)
		local cy = -PANEL_PAD
		if built.tip and built.tip.lines and #built.tip.lines > 0 then
			cy = cy - ui.tipBlock:Set(built.tip.lines, 0, cy, w) - 14
		else
			ui.tipBlock:Hide()
		end

		local prevTargets = ui.blockTargets or {}
		local nextTargets, blocksMoved = {}, false
		local function bindTarget(id, target)
			local prev = prevTargets[id]
			if prev and prev.toY == target.toY and prev.toH == target.toH then
				target.fromY = prev.fromY
				target.fromH = prev.fromH
				target.curY = prev.curY or target.toY
				target.curH = prev.curH or target.toH
			elseif prev then
				target.fromY = prev.curY or prev.toY
				target.fromH = prev.curH or prev.toH
				target.curY = target.fromY
				target.curH = target.fromH
				if target.fromY ~= target.toY then blocksMoved = true end
			else
				target.fromY = target.toY
				target.fromH = target.toH
				target.curY = target.toY
				target.curH = target.toH
			end
			nextTargets[id] = target
		end

		-- a page in the answer's order (built.flow) has its lines, tables, and widgets in keyed rooms
		-- among its rows; another (a Compendium page's) its lines, then its tables, then its rows
		local flowed = built.flow and #built.flow > 0
		if not flowed and built.lines and #built.lines > 0 then
			cy = ui.lines:Lay(built.lines, w, cy) - SECTION_GAP
		else
			ui.lines:Hide()
		end

		local usedLineBlocks, usedWidgets = {}, {}
		ui.tables = {}
		local tables = not flowed and built.tableLines or {}
		for i, rows in ipairs(tables) do
			local bid = "_tbl:" .. i
			local view = acquireLineBlock(ui, bid)
			usedLineBlocks[bid] = true
			ui.tables[#ui.tables + 1] = view
			local bh = math.max(1, -view:Lay(rows, w, 0))
			view.host:SetSize(w, bh)
			view.host:Show()
			bindTarget(bid, { kind = "lines", frame = view.host, x = 0, toY = cy, toH = bh })
			cy = cy - bh - SECTION_GAP
		end

		-- Measure each flowed lines/widget block at its stage-adjusted width into its own host frame,
		-- then lay where the list puts the room so OnCommit can glide every block smoothly on ui.progress.
		local rooms = {}
		for i, it in ipairs(items) do
			if it.block then
				local bid = it.blockId or ("_room:" .. i)
				local insetX = it.insetX or 0
				local bw = math.max(40, w - 2 * insetX)
				local view = acquireLineBlock(ui, bid)
				usedLineBlocks[bid] = true
				ui.tables[#ui.tables + 1] = view
				local bh = math.max(1, -view:Lay(it.block, bw, 0))
				view.host:SetSize(bw, bh)
				view.host:Show()
				items[i] = R.Block {
					block = it.block, blockId = bid, room = bh,
					padBefore = it.padBefore, padAfter = it.padAfter, insetX = insetX,
					weight = it.weight, leadGroup = it.leadGroup,
				}
				rooms[#rooms + 1] = { index = i, id = bid, kind = "lines", frame = view.host, x = insetX, h = bh }
			elseif it.panelWidget then
				local bid = it.blockId or it.panelWidget.id or ("_widget:" .. i)
				local insetX = it.insetX or 0
				local bw = math.max(40, w - 2 * insetX)
				usedWidgets[bid] = true
				local host, bh = mountWidget(ui, it.panelWidget, bw, built)
				items[i] = R.Block {
					panelWidget = it.panelWidget, blockId = bid, room = bh,
					padBefore = it.padBefore, padAfter = it.padAfter, insetX = insetX,
					weight = it.weight, leadGroup = it.leadGroup,
				}
				rooms[#rooms + 1] = { index = i, id = bid, kind = "widget", frame = host, x = insetX, h = bh }
			end
		end

		-- Retire unused line blocks and widget hosts cleanly (park at 0,0 1x1)
		local dropLines = {}
		for bid in pairs(ui.lineBlocks or {}) do
			if not usedLineBlocks[bid] then dropLines[#dropLines + 1] = bid end
		end
		for _, bid in ipairs(dropLines) do
			local view = ui.lineBlocks[bid]
			view:Hide()
			view.host:Hide()
			view.host:ClearAllPoints()
			view.host:SetPoint("TOPLEFT", ui.page, "TOPLEFT", 0, 0)
			view.host:SetSize(1, 1)
			ui.lineBlocks[bid] = nil
			ui.lineSpare[#ui.lineSpare + 1] = view
		end
		local dropWidgets = {}
		for bid in pairs(ui.widgetHosts or {}) do
			if not usedWidgets[bid] then dropWidgets[#dropWidgets + 1] = bid end
		end
		for _, bid in ipairs(dropWidgets) do releaseWidgetSlot(ui, bid) end

		local stageCount = 0
		ui.stages = ui.stages or {}
		if #items > 0 then
			ui.list:Lay(items, cy, 0, nil, false, fillRow, chevrons)
			ui.list:Through()
			cy = ui.list.y
			for _, rm in ipairs(rooms) do
				local top = ui.list.tops[rm.index]
				bindTarget(rm.id, { kind = rm.kind, frame = rm.frame, x = rm.x, toY = top.y, toH = rm.h })
			end
			-- Draw one shared Style.Stage per contiguous authored weight=="lead" run
			for _, run in ipairs(built.leadRuns or {}) do
				local mFirst, mLast = run.members[1], run.members[#run.members]
				local tFirst = mFirst and ui.list.tops[mFirst.firstIdx]
				local ltFirst = mFirst and ui.list.labelTops[mFirst.firstIdx]
				local tLast = mLast and ui.list.tops[mLast.lastIdx]
				if tFirst and tLast then
					local firstTopY = ltFirst and ltFirst.y or tFirst.y
					local lastBotY = tLast.y - tLast.h
					local stageTop = firstTopY + STAGE_PAD
					local stageBot = lastBotY - STAGE_PAD
					local stageH = math.max(4, stageTop - stageBot)
					local dividers = {}
					for k = 1, #run.members - 1 do
						local mk = run.members[k]
						local tk = ui.list.tops[mk.lastIdx]
						if tk then
							local divY = (tk.y - tk.h) - STAGE_DIV_ABOVE
							dividers[#dividers + 1] = stageTop - divY
						end
					end
					stageCount = stageCount + 1
					ui.stages[stageCount] = ui.stages[stageCount] or S.Stage(ui.page)
					local stg = ui.stages[stageCount]
					stg:Set(0, stageTop, w, stageH, dividers)
					bindTarget(run.id, {
						kind = "stage",
						stage = stg,
						x = 0,
						w = w,
						dividers = dividers,
						toY = stageTop,
						toH = stageH,
					})
				end
			end
			-- Map painted labels to their list block so lower lists slide smoothly too
			local labelByIndex = {}
			local tops, laid = ui.list.tops, ui.list.laid or 0
			local lo, hi = ui.list.lo or 0, ui.list.hi or 0
			local a, z = 1, laid
			while a < z do
				local m = math.floor((a + z) / 2)
				if -tops[m].y + tops[m].h < lo then a = m + 1 else z = m end
			end
			local nl = 0
			for i = a, laid do
				local s = tops[i]
				local lt = ui.list.labelTops[i]
				if -(lt and lt.y or s.y) > hi then break end
				if lt then
					nl = nl + 1
					local l = ui.list.pool[nl]
					if l then
						local insetX = items[i] and items[i].insetX or 0
						labelByIndex[i] = {
							frame = l,
							x = (ui.list.indent or 0) + insetX,
							baseY = lt.y - (lt.room or 0),
							tail = insetX,
						}
					end
				end
			end
			for _, rng in ipairs(built.listRanges or {}) do
				local firstTop = ui.list.tops[rng.firstIdx]
				local lastTop = ui.list.tops[rng.lastIdx]
				if firstTop and lastTop then
					local lt = ui.list.labelTops[rng.firstIdx]
					local toY = lt and lt.y or firstTop.y
					local toH = toY - (lastTop.y - lastTop.h)
					local labels = {}
					for i = rng.firstIdx, rng.lastIdx do
						if labelByIndex[i] then labels[#labels + 1] = labelByIndex[i] end
					end
					bindTarget(rng.id, {
						kind = "list",
						firstIdx = rng.firstIdx,
						lastIdx = rng.lastIdx,
						labels = labels,
						toY = toY,
						toH = toH,
					})
				end
			end
		else
			ui.list:Lay({}, cy, 0, nil, false, fillRow, false)
		end
		for k = stageCount + 1, #ui.stages do ui.stages[k]:Hide() end

		ui.blockTargets = nextTargets
		ui.blocksMoved = blocksMoved
		ui.page:SetHeight(math.max(1, -cy + PANEL_PAD))
		return ui.page:GetHeight()
	end

	fit(ui, y, layContent(ui.host:Width(innerW)), publication)
	if chosenAt and focused and not mouse and not K.freeScroll then ui.host:InView(ui.list.tops, ui.list.labelTops, chosenAt) end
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
	K.freeScroll = nil
	if K.ui then
		K.ui.blockTargets = {}
		K.ui.list:Reset()
		K.ui.scroll:SetVerticalScroll(0)
	end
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
	K.freeScroll = nil
	if K.ui then
		K.ui.blockTargets = {}
		if back then K.ui.scroll:SetVerticalScroll(back.scroll or 0) end
	end
	draw()
end

popTo = function(depth)
	local nav = ensureNav()
	if not nav then return end
	local back = nav:PopTo(depth)
	K.chosen = back and back.cursor or nil
	K.freeScroll = nil
	if K.ui then
		K.ui.blockTargets = {}
		if back then K.ui.scroll:SetVerticalScroll(back.scroll or 0) end
	end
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
	K.freeScroll = nil
	if K.ui then
		K.ui.blockTargets = {}
		K.ui.list:Reset()
		K.ui.scroll:SetVerticalScroll(0)
	end
	draw()
end

closePanel = function(slot)
	slot = slot or currentSlot()
	local st = slotState(slot)
	st.open = false
	K.reload[slot] = nil
	if InCombatLockdown() then
		K.dirty[slot] = true
		return
	end
	if slot == currentSlot() then
		K.nav = nil
		K.chosen = nil
		K.hovered = nil
		K.freeScroll = nil
		if K.ui then
			K.ui.blockTargets = {}
			releaseAllWidgets(K.ui)
		end
		layout()
	else
		WC.Window.PublishSlots(WC.Companion.built())
	end
end

-- Row interaction (shared between controller and mouse) ----------------------
function P.OnChoose(it)
	if not R.IsStop(it) then return end
	if WC.Mouse() and it.kind ~= "thing" then return end
	K.chosen = it.ident
	K.freeScroll = nil
	draw()
end

function P.OnOpen(it)
	if not it or not R.IsStop(it) then return end
	if WC.Mouse() and it.kind == "thing" then
		-- Double-click on a thing opens its linked address or inline sub-page (never on a hold-action row)
		if it.action and it.action.hold then return end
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
		local open = it.action and not it.action.hold and rowOpen(it)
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
local SCROLL_STEP = 64
local function moveCursor(dy)
	if not K.built or dy == 0 then return end
	local ui = K.ui
	local items = K.built.laid
	local stops = 0
	for _, it in ipairs(items) do if R.IsStop(it) then stops = stops + 1 end end
	local s = ui and ui.scroll
	local scroll = s and s:GetVerticalScroll() or 0
	local viewH = s and math.max(1, s:GetHeight() or 0) or 1
	local most = s and math.max(0, (ui.content:GetHeight() or 0) - viewH) or 0
	local function scrollTo(y)
		if not s then return end
		s:SetVerticalScroll(math.min(most, math.max(0, y)))
		if ui.host and ui.host.Overflow then ui.host:Overflow() end
	end
	if stops == 0 then
		scrollTo(scroll + dy * SCROLL_STEP)
		return
	end
	local tops = ui and ui.list and ui.list.tops or {}
	local labelTops = ui and ui.list and ui.list.labelTops or {}
	local function stopBounds(idx)
		local t = tops[idx]
		if not t then return nil, nil end
		local top = -t.y - (labelTops[idx] and labelTops[idx].h or 0)
		local bot = -t.y + t.h
		return top, bot
	end
	local cur = ui and ui.list and K.chosen and ui.list:Find(items, K.chosen) or nil
	local function findStop(from, dir)
		local i = from + dir
		while i >= 1 and i <= #items do
			if R.IsStop(items[i]) then return i end
			i = i + dir
		end
	end
	local step = dy > 0 and 1 or -1
	if cur and K.freeScroll then
		local curTop, curBot = stopBounds(cur)
		if curTop and curBot then
			if dy > 0 and curBot > scroll + viewH then
				local target = math.max(0, math.min(curTop, curBot - viewH))
				local nextY = math.min(most, scroll + SCROLL_STEP)
				if nextY >= target or curTop < nextY + viewH then
					scrollTo(math.min(nextY, curTop))
					K.freeScroll = nil
					draw()
				else
					scrollTo(nextY)
				end
				return
			elseif dy < 0 and curTop < scroll then
				local target = math.max(0, curTop)
				local nextY = math.max(0, scroll - SCROLL_STEP)
				if nextY <= target or curBot > nextY then
					scrollTo(math.max(nextY, target))
					K.freeScroll = nil
					draw()
				else
					scrollTo(nextY)
				end
				return
			end
		end
	end
	local nxt = findStop(cur or (dy > 0 and 0 or #items + 1), step)
	if not nxt then
		if dy < 0 and scroll > 0 then
			K.freeScroll = true
			scrollTo(scroll - SCROLL_STEP)
		elseif dy > 0 and scroll < most then
			K.freeScroll = true
			scrollTo(scroll + SCROLL_STEP)
		end
		return
	end
	local nxtTop, nxtBot = stopBounds(nxt)
	if nxtTop and nxtBot then
		local gapLimit = math.max(SCROLL_STEP, viewH * 0.85)
		if dy < 0 and scroll - nxtBot > gapLimit and scroll > 0 then
			K.freeScroll = true
			scrollTo(scroll - SCROLL_STEP)
			return
		elseif dy > 0 and nxtTop - (scroll + viewH) > gapLimit and scroll < most then
			K.freeScroll = true
			scrollTo(scroll + SCROLL_STEP)
			return
		end
	end
	K.freeScroll = nil
	K.chosen = S.Ident(items, nxt)
	draw()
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
		if not WC.Mouse() then P.Focus() end
	else
		WC.Window.PublishSlots(WC.Companion.built())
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

-- Compare actual painted strings by semantic key across one publication so
-- unchanged blocks and rows never blink or re-fade when rows above shift.
local function panelText(ui, visit)
	visit(ui.title, "title")
	local chipIdx = 0
	local views = K.built and K.built.views
	ui.chips:EachText(function(fs)
		chipIdx = chipIdx + 1
		local v = views and views[chipIdx]
		local cid = v and (v.id or v.name) or chipIdx
		visit(fs, "chip:" .. tostring(cid))
	end)
	local tipIdx = 0
	ui.tipBlock:EachText(function(fs)
		tipIdx = tipIdx + 1
		visit(fs, "tip:" .. tipIdx)
	end)
	local lineIdx = 0
	ui.lines:EachText(function(fs)
		lineIdx = lineIdx + 1
		visit(fs, "lines:" .. lineIdx)
	end)
	for bid, block in pairs(ui.lineBlocks or {}) do
		local slotIdx = 0
		block:EachText(function(fs)
			slotIdx = slotIdx + 1
			visit(fs, "block:" .. tostring(bid) .. ":" .. slotIdx)
		end)
	end
	for bid, slot in pairs(ui.widgetHosts or {}) do
		if slot.head then
			local hIdx = 0
			slot.head:EachText(function(fs)
				hIdx = hIdx + 1
				visit(fs, "widget:" .. tostring(bid) .. ":head:" .. hIdx)
			end)
		end
		if slot.fallbackLines then
			local fIdx = 0
			slot.fallbackLines:EachText(function(fs)
				fIdx = fIdx + 1
				visit(fs, "widget:" .. tostring(bid) .. ":fb:" .. fIdx)
			end)
		end
	end
	for i, label in ipairs(ui.list.pool) do
		if label:IsShown() then
			local lkey = "label:" .. tostring(label.text:GetText() or i)
			visit(label.text, lkey .. ":text")
			visit(label.right, lkey .. ":right")
			for j, column in ipairs(label.cols or {}) do
				visit(column, lkey .. ":col:" .. j)
			end
		end
	end
	for _, row in pairs(ui.list.painted) do
		local rkey = "row:" .. tostring(row.ident)
		visit(row.text, rkey .. ":text")
		visit(row.detail, rkey .. ":detail")
		visit(row.right, rkey .. ":right")
		if row.stateWords then visit(row.stateWords, rkey .. ":state") end
		if row.count then visit(row.count, rkey .. ":count") end
		if row.distance then visit(row.distance, rkey .. ":away") end
		if row.body then visit(row.body, rkey .. ":body") end
		if row.spineArt and row.spineArt.joint and row.spineArt.joint.num then
			visit(row.spineArt.joint.num, rkey .. ":joint")
		end
		if row.leadBtn and row.leadBtn:IsShown() and row.leadBtn:GetFontString() then
			visit(row.leadBtn:GetFontString(), rkey .. ":leadBtn")
		end
		for j, cell in ipairs(row.cellFs or {}) do
			visit(cell, rkey .. ":cell:" .. j)
		end
	end
end

local function resolveViewKey(oldSpec, prevKey, newSpec)
	if not (newSpec and newSpec.views and #newSpec.views > 0) then return nil end
	local prevId
	if oldSpec and oldSpec.views and #oldSpec.views > 0 then
		if type(prevKey) == "string" then
			prevId = prevKey
		else
			local idx = tonumber(prevKey) or 1
			local v = oldSpec.views[idx]
			prevId = v and v.id
		end
	end
	if prevId then
		for i, v in ipairs(newSpec.views) do
			if v.id == prevId then return i end
		end
	end
	local idx = tonumber(prevKey)
	if idx and idx >= 1 and idx <= #newSpec.views then return idx end
	return nil
end

local function findSubPageInSections(sections, subId)
	for _, sec in ipairs(sections or {}) do
		if sec.kind == "list" then
			for _, e in ipairs(sec.entries or {}) do
				if type(e.page) == "table" then
					if e.id == subId then return e.page, e.page.title or e.label end
					local nested, nt = findSubPage(e.page, subId)
					if nested then return nested, nt end
				end
			end
		elseif sec.kind == "plan" then
			for _, st in ipairs(sec.steps or {}) do
				if type(st.page) == "table" then
					if st.id == subId then return st.page, st.page.title or st.label end
					local nested, nt = findSubPage(st.page, subId)
					if nested then return nested, nt end
				end
			end
		elseif sec.kind == "table" then
			for _, r in ipairs(sec.rows or {}) do
				if type(r.page) == "table" then
					if r.id == subId then return r.page, r.page.title or r.label end
					local nested, nt = findSubPage(r.page, subId)
					if nested then return nested, nt end
				end
			end
		end
	end
end

findSubPage = function(spec, subId)
	if type(spec) ~= "table" or not subId then return nil end
	local found, title = findSubPageInSections(spec.sections, subId)
	if found then return found, title end
	for _, v in ipairs(spec.views or {}) do
		found, title = findSubPageInSections(v.sections, subId)
		if found then return found, title end
	end
	return nil
end

local function present(slot, keepLive)
	if InCombatLockdown() then
		K.dirty[slot] = true
		return
	end
	K.dirty[slot] = nil
	local frame = WC.Companion.built()
	if slot ~= currentSlot() then return WC.Window.PublishSlots(frame) end
	local ui = K.ui
	local prior, record = ui and ui.record, activeRecord()
	local keep = keepLive and prior and record and ui.slot == slot
	local scroll = keep and ui.root:IsShown() and ui.scroll:GetVerticalScroll()
	local before = {}
	-- A fresh page starts at the top. Only follow an already scrolled
	-- live panel whose reader is at the end.
	local follow = scroll and ui.scroller:AtEnd()
		and (ui.scroller:Mode() == "bottom" or ui.scroll:GetVerticalScrollRange() > 0)
	if scroll then
		panelText(ui, function(fs, key)
			if fs and fs:IsShown() then before[key] = fs:GetText() end
		end)
	elseif ui then
		ui.blockTargets = {}
		ui.motion:Reset()
		ui.list:Reset()
		ui.scroll:SetVerticalScroll(0)
	end
	cancelHold()
	if keep and K.nav then
		local rootEntry = K.nav:Entry(1)
		local oldRootSpec = rootEntry.place.spec
		local newRootSpec = record.spec
		local newViewKey = resolveViewKey(oldRootSpec, rootEntry.filter or slotState(slot).view, newRootSpec)
		rootEntry.filter = newViewKey
		slotState(slot).view = newViewKey
		rootEntry.place.spec = newRootSpec
		rootEntry.place.title = (newRootSpec and (newRootSpec.title or newRootSpec.to)) or rootEntry.place.title or "Panel"

		local parentSpec = newRootSpec
		for i = 2, K.nav:Depth() do
			local entry = K.nav:Entry(i)
			local place = entry and entry.place
			if not place then break end
			if place.address or place.isHistory then
				parentSpec = nil
			elseif place.subId then
				local subSpec, subTitle = findSubPage(parentSpec, place.subId)
				if not subSpec and parentSpec ~= newRootSpec then
					subSpec, subTitle = findSubPage(newRootSpec, place.subId)
				end
				if subSpec then
					entry.filter = resolveViewKey(place.spec, entry.filter, subSpec)
					place.spec = subSpec
					if subTitle then place.title = subTitle end
					parentSpec = subSpec
				else
					local back = K.nav:PopTo(i - 1)
					K.chosen = back and back.cursor or nil
					if ui then
						ui.blockTargets = {}
						if back then ui.scroll:SetVerticalScroll(back.scroll or 0) end
					end
					break
				end
			else
				local back = K.nav:PopTo(i - 1)
				K.chosen = back and back.cursor or nil
				if ui then
					ui.blockTargets = {}
					if back then ui.scroll:SetVerticalScroll(back.scroll or 0) end
				end
				break
			end
		end
		K.hovered = nil
		K.built = nil
	else
		if keep then
			slotState(slot).view = resolveViewKey(prior.spec, slotState(slot).view, record.spec)
		end
		K.nav, K.chosen, K.hovered, K.built, K.freeScroll = nil, nil, nil, nil, nil
	end
	if not frame or not frame:IsShown() or frame.currentTab ~= 1 then return WC.Window.PublishSlots(frame) end
	layout({ first = not scroll, follow = follow, live = record and record.live })
	ui = K.ui
	if not ui or not ui.root:IsShown() then return end
	panelText(ui, function(fs, key)
		if fs and fs:IsShown() then
			ui.fades:Reveal(fs, before[key], false, key .. "\0" .. (fs:GetText() or ""))
		end
	end)
end

-- Live streamed panel update: persisted directly in WowCompanionAgentDB.panels[slot].
-- Updating an open live panel refreshes the top entry in place without flooding history.
function P.ApplyStream(slot, spec)
	slot = slot or currentSlot()
	if type(spec) ~= "table" then
		closePanel(slot)
		return
	end
	local st = slotState(slot)
	local saved = copyData(spec)
	saved.kind = nil
	saved.slot = nil
	local top = st.open and st.active == #st.history and st.history[st.active]
	if top and top.live then
		top.at = time()
		top.spec = saved
		present(slot, true)
	else
		st.history[#st.history + 1] = { at = time(), spec = saved, live = true }
		while #st.history > K.historyLimit do table.remove(st.history, 1) end
		st.active = #st.history
		st.view = nil
		st.open = true
		present(slot, false)
	end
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
	local top = st.open and st.active == #st.history and st.history[st.active]
	local wasLive = top and top.live
	if wasLive then
		top.at = time()
		top.spec = saved
		top.live = nil
	else
		st.history[#st.history + 1] = { at = time(), spec = saved }
		while #st.history > K.historyLimit do table.remove(st.history, 1) end
		st.active = #st.history
		st.view = nil
		st.open = true
	end
	present(slot, wasLive)
	return ("panel opened: %s"):format(saved.title or saved.to or "Panel")
end

-- The same scroll frame serves every conversation. Keep its reading state
-- with the page, never apply an old cursor to a replacement answer.
local reading = {}
function P.OnConversation(slot, previous)
	cancelHold()
	local ui = K.ui
	if ui then
		if previous and ui.slot == previous then
			local record = ui.record
			reading[previous] = record and { record = record, nav = K.nav,
				chosen = K.chosen, y = ui.scroll:GetVerticalScroll() }
		end
		ui.blockTargets = {}
		ui.motion:Reset()
		ui.list:Reset()
	end
	local at = reading[slot]
	reading[slot] = nil
	if at and at.record ~= activeRecord(slot) then at = nil end
	K.nav, K.chosen, K.hovered, K.freeScroll = at and at.nav, at and at.chosen, nil, nil
	layout()
	if K.ui and P.IsOpen() then
		K.ui.scroll:UpdateScrollChildRect()
		K.ui.scroll:SetVerticalScroll(at and at.y or 0)
	end
end

P.Draw = draw

-- Step dispatch handler: `{ kind = "panel", ... }`
WC.Link.Handle("panel", function(inbox)
	for _, issue in ipairs(inbox.issues or {}) do WC.Sandbox.Record("panel", issue) end
	if inbox.issues and not (inbox.to or inbox.sections or inbox.views) then
		return "panel declined"
	end
	return P.Open(inbox, inbox.slot)
end)
-- `{ kind = "reload" }`: ReloadUI is protected, so a reload is the player's press of the panel's
-- Reload UI action (K.reload), the agent's own panel kept under it
WC.Link.Handle("reload", function(inbox)
	local slot = inbox and inbox.slot or WC.Link.Current() or currentSlot()
	K.reload[slot] = true
	present(slot)
	return "reload in the panel"
end)

-- Live value refresh ticker + game events (only while panel is visible on Chat tab).
if not K.events then
	K.events = WC.ChildFrame("Frame", UIParent, true)
	K.tick = 0
end
K.events:RegisterEvent("BAG_UPDATE_DELAYED")
K.events:RegisterEvent("QUEST_LOG_UPDATE")
K.events:RegisterEvent("PLAYER_MONEY")
K.events:SetScript("OnEvent", function()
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
mod:On("STREAM_VIEW", function(view)
	if not view or view.kind ~= 2 then return end
	if view.gen and view.gen ~= K.streamGen then
		K.streamGen = view.gen
		K.streamRev = {}
	end
	local slot = view.slot or ""
	if view.revision <= (K.streamRev[slot] or 0) then return end
	K.streamRev[slot] = view.revision
	P.ApplyStream(slot, view.clear and nil or view.spec)
end)
mod:On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		cancelHold()
		hideSurfaces()
	elseif K.dirty[currentSlot()] or (K.ui and K.ui.slot == currentSlot() and K.ui.record ~= activeRecord()) then
		return present(currentSlot(), true)
	end
	layout()
end)
local function refresh()
	if P.IsOpen() and K.ui and K.ui.panel:IsVisible() then draw() end
end
for _, message in ipairs({ "ITEM_ARRIVED", "ERRANDS_CHANGED", "MAIL_CHANGED", "AH_OWNED", "AH_BIDS", "AH_LOOK" }) do
	mod:On(message, refresh)
end
