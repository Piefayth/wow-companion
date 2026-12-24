-- Counter and Errands use one list, one selected row per place (its identity, Style.Ident) and one
-- visible stop for Blizzard's cursor. Every row declares its kind: a door enters, a thing selects, a field edits and
-- a command acts; a row without one is a fact. A thing stays readable while its action is unavailable.
-- With the mouse only a thing is selected (a click, and it stays lit); a door or a command is lit
-- while the pointer is on it, the pane showing what it holds, and one click goes in or acts.
-- WC.ToolPage(page, home, name, messages, events) builds the tab. A place supplies items,
-- a panel and optional verbs. Use t.Ago(timestamp) for every relative age it displays.
-- OnShow reuses the drawing while the place, size, input mode, selection, hover and
-- tracked ages are unchanged. Optional place.stale(t) can update rows in place or
-- return true to redraw. A place.hidden(t) hook always forces a redraw on return.
-- Optional place.under(t, item) hears which row the cursor is on (t:Under) whenever that may have
-- changed: after a draw, a move, a scroll, and as the pointer comes onto a row or leaves it.
-- t:Later() invalidates even while hidden and coalesces visible draws until next frame.
-- All pages handle INPUT_MODE automatically. Only list place-specific messages.
-- Style.List paints visible rows and ToolMouse lays out mouse controls. Controller
-- cross follows the selected row. Protected presses use a bound secure button.
-- A hold commits on release at the same terms.
-- Push and Pop save the selection and its position. A departing row gives its place to the
-- next usable row. The trail and circle both follow that stack.
local S = WC.Style
local TIP_GAP = 24 -- a row's item tooltip from the header band's right end: clear of the window's border
local CHART_MIN = 110 -- minimum readable price plot with its axes
local ITEM_GAP = 12
local R = WC.Row

function WC.ToolPage(p, home, name, messages, events)
	local tool = { nav = WC.Nav.New(home), name = name, items = {} }
	WC.RowOwner(name, tool)
	function tool:PadActive()
		return not WC.Mouse() and WC.IsFocused(p)
	end

	-- the ground: one stone, the page's whole
	S.Well(p, "claude"):SetAllPoints()
	local head = p.host.head
	tool.head = head
	local drawn, width, height, drawnMouse
	-- An in-place update (Scan's countdown) can share a timestamp with
	-- another label. Keep the first rendering until the whole page redraws.
	local ages = {}
	function tool.Ago(at)
		local words = S.Ago(at)
		ages[at] = ages[at] or words
		return words
	end
	local function aged()
		for at, words in pairs(ages) do
			if S.Ago(at) ~= words then return true end
		end
	end

	local headerBand = WC.PageHeader(head, {
		owner = tool, inset = S.HEAD_PAD, edge = S.HEAD_END,
		back = function() tool:Pop() end,
		pick = function(c) if c.back then tool:BackToCaller() elseif c.at then tool:PopTo(c.at) end end,
		indicators = function() tool:Later() end,
	})
	tool.header = headerBand
	local progress = headerBand.progress

	-- the page's first line: a list's views (place.views), Style.PANEL_PAD in from the page's edges
	local WELL_PAD = S.PANEL_PAD
	local chips = S.Chips(p)
	tool.chips = chips
	chips:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
	chips:SetPoint("TOPRIGHT", -WELL_PAD, -WELL_PAD)
	chips:Hide()
	-- One monotonic multi-stage progress bar (PageChrome.lua's WC.PageWait).
	local header, scroll
	local pageWait = WC.PageWait(progress, function()
		if scroll:IsVisible() then header(tool:Top(), tool.wait ~= nil) else drawn = nil end
	end)
	local function showWait(place, drawn)
		local done, total, words, stage, stages
		if place.progress then done, total, words, stage, stages = place.progress(tool) end
		local on = pageWait:Update(place, done, total, words, stage, stages, drawn)
		tool.wait = pageWait.current
		return on
	end

	-- the body: the rows' column, a thin vine, the picture column
	local body = CreateFrame("Frame", nil, p)
	body:SetPoint("BOTTOMRIGHT")
	local rows = CreateFrame("Frame", nil, body)
	rows:SetPoint("TOPLEFT")
	rows:SetPoint("BOTTOMLEFT")
	local host = WC.ScrollHost(rows, { step = 30 })
	scroll = host.scroll
	local content = host.content
	local divider = CreateFrame("Frame", nil, body)
	divider:SetWidth(16)
	S.VineLine(divider, "Thin", true, true, true)
	local detail = CreateFrame("Frame", nil, body)
	detail:SetPoint("TOPRIGHT")
	detail:SetPoint("BOTTOMRIGHT")
	-- what the panel holds never runs on past the well (at Small a ladder's lines stood over the
	-- legend and under the window)
	detail:SetClipsChildren(true)
	tool.body, tool.detail, tool.divider = body, detail, divider
	tool.page = { scroll = scroll, content = content, detail = detail, rows = rows }

	-- the picture column: an optional chart on top, then lines (Core's WC.Lines)
	tool.chart = WC.Chart(detail)
	tool.chart:SetPoint("TOPLEFT", 0, 0)
	tool.chart:SetPoint("TOPRIGHT")
	tool.chart:Hide()
	local facts = WC.ScrollHost(detail)
	facts.scroll:ClearAllPoints()
	tool.facts = facts
	local linesView = WC.Lines(facts.content)
	tool.linesView = linesView
	local function chartHeight() return math.max(CHART_MIN, math.floor(body:GetHeight() * 0.34)) end
	function tool:ShowChart(on)
		self.chart:SetShown(on and true or false)
		if on then self.chart:SetHeight(chartHeight()) end
	end
	-- Item details scroll in the room below the chart and facts.
	local itemHost = WC.ScrollHost(detail, { step = 2 * S.TIP_LINE })
	local itemArea, itemPage = itemHost.scroll, itemHost.content
	itemArea:ClearAllPoints()
	itemArea:Hide()
	local tipBlock = S.TipBlock(itemPage)
	tool.itemBlock, tool.itemArea, tool.itemMore = tipBlock, itemArea, itemHost.fade
	local itemLaid -- the item its area last showed: another begins at its top
	-- the item's area from y down, high tall (nil: none)
	local function layItem(self, y, high)
		local lines = high and self.itemLines
		if not lines then
			itemLaid = nil
			tipBlock:Hide()
			itemArea:Hide()
			return
		end
		local width = itemHost:Width(self.detailWidth)
		itemArea:ClearAllPoints()
		itemArea:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, y)
		itemArea:SetSize(self.detailWidth, high)
		itemArea:Show()
		itemPage:SetHeight(tipBlock:Set(lines, 0, 0, width))
		if itemLaid ~= self.itemTip then itemArea:SetVerticalScroll(0) end
		itemHost:Overflow()
		itemLaid = self.itemTip
	end
	-- how many lines the panel holds at a line's pitch (a place cuts what matters least to fit:
	-- Sell's ladder its far rungs, so what the post pays never falls off the panel)
	function tool:LinesFit() return math.floor(detail:GetHeight() / linesView.LINE_PITCH) end
	-- the same for a table's rows, what a ruled line's room costs of one, and what a line with a
	-- picture is of one (its picture is taller than its words)
	function tool:TableFit()
		return detail:GetHeight() / linesView.TABLE_PITCH, linesView.TABLE_GAP / linesView.TABLE_PITCH, (20 + 2 * linesView.TABLE_AIR + 2) / linesView.TABLE_PITCH
	end
	-- how many labels (heads, each with its value, no line under any) the panel holds one under
	-- another: a label is 16 high, the next 32 under its top
	function tool:HeadsFit() return math.max(0, math.floor((detail:GetHeight() - S.CLEAR - 16) / 32) + 1) end
	local fitForm
	function tool:Lines(list)
		local charted = not self.linesTop and self.chart:IsShown()
		local top = self.linesTop or (charted and -(self.chart:GetHeight() + ITEM_GAP) or 0)
		if self.hasForm then fitForm(top) end
		local height = math.max(1, -linesView:Lay(list, facts:Width(self.detailWidth), 0))
		facts.content:SetHeight(height)
		facts.scroll:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, top)
		facts.scroll:SetWidth(self.detailWidth)
		facts.scroll:SetHeight(math.max(1, math.min(height, detail:GetHeight() + top)))
		facts.scroll:SetShown(#list > 0)
		facts:Overflow()
		if not self.itemLines then return layItem(self) end
		-- Lines ends at the last row's ink. Finish its pitch before the next block.
		local foot = top - height
		if #list > 0 then foot = foot - (linesView.LINE_PITCH - S.SIZE.row) - ITEM_GAP end
		local whole, least = S.TipHeight(self.itemLines, itemHost:Width(self.detailWidth), itemPage)
		local high = math.min(whole, detail:GetHeight() + foot - S.CLEAR)
		layItem(self, foot, high >= least and high or nil)
	end

	local list, formList, formScroll, selectRow
	local function choose(item)
		if not R.IsStop(item) then return end
		if WC.Mouse() then
			if item.kind ~= "thing" then return end -- a field is clicked in its control, a door or command acts
			-- each click a selection anew (tool.selection): a panel that holds what it was given at the
			-- click (a letter's envelope) takes it again
			tool.selection = (tool.selection or 0) + 1
		end
		selectRow(item.index)
	end
	local function choices(item, row)
		local c, page, subject = item.choices, tool:Top(), tool.formSubject
		local function apply(i)
			if tool:Top() == page and tool.formSubject == subject and row:IsVisible() and row.entry
				and row.entry.ident == item.ident and row.entry.mouseToken == item.mouseToken and WC.Mouse() then
				c.pick(i)
				tool:Draw()
			end
		end
		if WC.InCombat() and WC.ShowMenu then
			local entries = {}
			for i, name in ipairs(c.names) do
				entries[#entries + 1] = { name, function() apply(i) end }
			end
			return WC.ShowMenu(entries, row)
		end
		MenuUtil.CreateContextMenu(row, function(_, menu)
			for i, name in ipairs(c.names) do
				menu:CreateRadio(name, function() return c.chosen == i end, function() apply(i) end)
			end
		end)
	end
	local function open(item, row)
		if WC.Mouse() then
			if item.kind == "thing" then return end
			if item.kind == "command" then return tool:Press(item) end
			if item.kind == "field" then
				if item.choices and not item.field then return choices(item, row or list:RowOf(item.ident)) end
				return tool:Press(item)
			end
		end
		if item.dest and not R.Action(item) then tool:Push(item.dest.place) end
	end
	list = S.List(content, choose, open, function(item, row)
		if WC.Mouse() then choose(item, row); return tool:VerbMenu(item, list:RowOf(item.ident)) end
		WC.Send("PAGE_MENU")
	end)
	-- a double-click opens the thing its first click selected (never a door's: its first click already
	-- went in, and the second fell on a row of the place it opened)
	list.onDouble = function(item)
		if WC.Mouse() and item.ident == tool.chosen and item.kind == "thing" and item.dest then tool:Push(item.dest.place) end
	end
	-- a click acts only on the row and place its press began on (Style.List)
	list.clickContext = function() return tool.nav:Top(), tool.formSubject end
	tool.list = list
	WC.ToolMouse(tool, p)
	-- a row's item (it.tip, its link) on a place with no panel: the game's own tooltip for it, on the
	-- row the cursor lights or, with the mouse, the row under the pointer; beside the window at the
	-- row's top, and owned by the row, so it goes as the row does (with a panel, the panel holds it)
	local function tip(row)
		local it = row.entry
		local mouse = WC.Mouse()
		if not (it and it.tip and tool.layout == "full" and list:Seen(row) and (mouse and row:IsMouseOver() or not mouse and row.chosen)) then
			if GameTooltip:IsOwned(row) then GameTooltip:Hide() end
			return
		end
		if not (GameTooltip:IsOwned(row) and GameTooltip:IsShown() and row.tipShown == it.tip) then
			GameTooltip:SetOwner(row, "ANCHOR_NONE")
			GameTooltip:SetHyperlink(it.tip)
			row.tipShown = it.tip
			-- one the game has not sent ("Retrieving item information") waits on its arrival's notice
			local id = tonumber(it.tip:match("item:(%d+)"))
			if id and not C_Item.IsItemDataCachedByID(id) then WC.ItemAsk(it.tip) end
		end
		-- the band's end past the row's, in the tooltip's units (a rect not yet laid reads nil: none)
		local bandEnd, rowEnd = head:GetRight(), row:GetRight()
		local dx = bandEnd and rowEnd and (bandEnd - rowEnd) * row:GetEffectiveScale() / GameTooltip:GetEffectiveScale() or 0
		GameTooltip:ClearAllPoints()
		GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", dx + TIP_GAP, 0)
		GameTooltip:Show()
	end
	-- the row of ours that holds the tooltip, if one does
	local function tipRow()
		for _, row in ipairs(list.rows) do
			if GameTooltip:IsOwned(row) then return row end
		end
	end
	-- the door or command under the pointer (tool.hover, its row), with the mouse
	local function pointed()
		local row = tool.hover
		local it = row and row.entry
		return it and WC.Mouse() and R.PointerLit(it) and R.IsStop(it) and row:IsVisible() and it or nil
	end
	-- the key of the list's door or command under the pointer (a form's rows are lit, never shown)
	function tool:Pointed()
		local it = pointed()
		return it and list:RowOf(it.ident) == self.hover and it.ident or nil
	end
	-- the item of the list the cursor is on: with the mouse the row under the pointer, whether or not
	-- it is selected; else, and for the controller, the selection
	function tool:Under()
		local row = WC.Mouse() and self.hover
		local it = row and row.entry
		if it and R.IsStop(it) and row:IsVisible() and list:RowOf(it.ident) == row then return it end
		return self:Chosen()
	end
	local function under()
		local place = tool:Top()
		if place.under then place.under(tool, tool:Under()) end
	end
	-- the pointer come onto a row or gone from it: a door or command it lights or leaves drawn anew
	function tool:Hover(row, on)
		local was = pointed()
		if on then self.hover = row elseif self.hover == row then self.hover = nil end
		if pointed() ~= was then self:Later() end
		under()
	end
	local resolved
	local function resolve(it, chosen)
		if it.resolve and resolved[it] ~= chosen then
			it.resolve(it, chosen)
			resolved[it] = chosen
		end
	end
	local function paintRow(row, it, i, selected, viewport)
		if viewport == scroll then resolve(it, it.ident == tool.chosen) end
		row:SetMoney(it.money)
		row:SetNumber(it.number)
		row:SetField(it.field)
		if it.field and it.choices and WC.Mouse() then
			if not row.picker then
				row.picker = S.Button(row.face)
				row.picker:SetPoint("RIGHT", -8, 0)
				WC.MarkIgnored(row.picker)
				row.picker:SetScript("OnClick", function()
					if WC.Mouse() and row.entry and row.entry.choices then choices(row.entry, row) end
				end)
			end
			row.picker:SetLabel(it.choices.label)
			row.picker:Show()
		elseif row.picker then row.picker:Hide() end
		row:SetArea(it.area)
		row:SetSlots(it.slots, i == selected)
		row:SetSlab(it.slab)
		local landed, seen = it.action and it.action.landed, tool.landed
		if landed then
			local id = it.ident .. ":" .. tostring(landed)
			if not (seen and seen.id == id) then
				seen = { id = id, at = GetTime() }
				tool.landed = seen
			end
		end
		local widget = it.slots or it.money or it.number
		local lit = i == selected and not (widget and WC.Mouse()) or WC.Mouse() and row == tool.hover and R.PointerLit(it)
		WC.PaintListRow(row, it, { owner = tool, viewport = viewport, lit = lit, widget = widget ~= nil,
			hold = tool.hold, landed = landed and seen.at })
		tip(row)
		row.inline = it.inline
		if not row.tipHooked then
			row.tipHooked = true
			row:HookScript("OnEnter", function(r)
				tip(r)
				tool:Hover(r, true)
			end)
			row:HookScript("OnLeave", function(r)
				if WC.Mouse() and GameTooltip:IsOwned(r) then GameTooltip:Hide() end
				tool:Hover(r, false)
			end)
		end
	end
	local function fillRow(row, it, i)
		paintRow(row, it, i, not tool.formFocus and tool.chosenAt, scroll)
	end

	-- A form stays beside its subject. Its fields and final command use the same row
	-- widgets and secure surfaces as the main list. Only one list takes the pad.
	local formHost = WC.ScrollHost(body, { step = 30 })
	formScroll = formHost.scroll
	local formContent = formHost.content
	formScroll:Hide()
	formList = S.List(formContent, nil, open)
	formList.clickContext = list.clickContext
	formScroll:SetScript("OnVerticalScroll", function(self)
		formList:View(self:GetVerticalScroll(), self:GetHeight())
	end)
	tool.formList = formList

	-- the form of the chosen row: subject its identity (entry.ident), entered while it is chosen
	function tool:Form(subject, title, fields)
		self.hasForm = true
		if subject ~= self.formSubject then
			if self.formFocus then self:LetGo(nil) end
			self.formChosen, self.formFocus, self.editing = nil, nil, nil
			formList:Reset()
			formScroll:SetVerticalScroll(0)
		end
		-- A terminal command already anchored in the dock is drawn there once.
		local last = fields[#fields]
		if last and last.kind == "command" and last.action then
			for _, verb in ipairs(self.verbs or {}) do
				if verb.press == last.action then
					local visible = {}
					for i = 1, #fields - 1 do visible[i] = fields[i] end
					fields = visible
					break
				end
			end
		end
		fields = R.Displays(fields)
		self.formSubject, self.formTitle, self.fields = subject, title, fields
		local at = formList:Pick(fields, self.formChosen, function(i) return R.IsStop(fields[i]) end)
		self.formChosen, self.formAt = at and fields[at].ident, at
		if not at then self.formFocus = nil end
		formHost:Width(self.detailWidth)
		formList.at, formList.h = formScroll:GetVerticalScroll(), body:GetHeight()
		formList:Lay(fields, 0, 0, nil, true, function(row, it, i)
			paintRow(row, it, i, self.formFocus and self.formAt, formScroll)
		end)
		formList:Through()
		formContent:SetHeight(math.max(1, -formList.y + 8))
	end
	fitForm = function(top)
		local self = tool
		-- Keep the upper plot and one readable line clear even at the smallest window.
		local available = body:GetHeight() - (self.verbHeight or 0) + top - linesView.LINE_PITCH - 6
		local high = math.min(formContent:GetHeight(), math.max(1, math.min(body:GetHeight() * 0.55, available)))
		formScroll:ClearAllPoints()
		local foot = self.verbHeight or 0
		formScroll:SetPoint("BOTTOMLEFT", body, "BOTTOMRIGHT", -self.detailWidth, foot)
		formScroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, foot)
		detail:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, foot + high + 6)
		formScroll:SetHeight(high)
		formScroll:Show()
		formHost:Overflow()
		if self.formFocus and self.formAt then
			formHost:InView(formList.tops, formList.labelTops, self.formAt)
		end
	end
	function tool:EnterForm()
		if self.formSubject ~= self.chosen or not self.formChosen then return end
		if WC.Mouse() then
			formScroll:SetVerticalScroll(0)
			local first = self.fields[1]
			if not first then return end
			if first.money and first.money.onCell then return first.money.onCell(1) end
			if first.number and first.number.onClick then return first.number.onClick() end
			return
		end
		self:LetGo(nil)
		self.formFocus = true
		self:Draw()
	end
	function tool:InputRow()
		if self.formFocus then return self.fields and self.fields[self.formAt] end
		return self:Chosen()
	end
	function tool:FieldRow(key)
		if self.hasForm then
			local row = formList:RowOf(key)
			if row then return row end
		end
		return list:RowOf(key)
	end
	-- the rows in view painted for the scroll as it stands (whatever moved it: the cursor, the wheel,
	-- the bar); a row the view no longer holds takes its tooltip with it
	-- Blizzard's cursor stays on the page (scroll, its one stop), and where it stands the game draws an
	-- item held on it (picked up from bags): its anchor is our spot, set on the lit row, or on the row's
	-- lit slot, as Blizzard's cursor stands on a bag slot (SmartNavigation's UpdateCursorPosition: its
	-- right at the button's left, 10 in). The spot stays in the view (a cursor anchor out of it makes the
	-- page no stop: IsButtonValid), else it is the whole view. Never drawn: the lit row is the cursor.
	local spot = CreateFrame("Frame", nil, scroll)
	tool.spot = spot
	spot:SetAllPoints(scroll)
	local function aim()
		local row = tool.formFocus and formList:RowOf(tool.formChosen) or tool.chosen and list:RowOf(tool.chosen)
		local on = row and row:IsShown() and row or nil
		local grid = on and on.slots
		if grid and grid:IsShown() and grid.active and grid.cells[grid.active] then on = grid.cells[grid.active] end
		local l, b, w, h = (on or scroll):GetRect()
		local view = tool.formFocus and formScroll or scroll
		local sl, sb, sw, sh = view:GetRect()
		spot:ClearAllPoints()
		if not (on and l and sl) then return spot:SetAllPoints(scroll) end
		local x, y = l + w / 2, b + h / 2
		if x < sl or x > sl + sw or y < sb or y > sb + sh then return spot:SetAllPoints(scroll) end
		spot:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", l - sl, b - sb)
		spot:SetSize(w, h)
	end
	local function viewed()
		list:View(scroll:GetVerticalScroll(), scroll:GetHeight())
		-- the floating tooltip is its row's while any of the row is in sight (a row scrolled just out of
		-- the view is still painted, and kept it), and its row's again as it comes back
		if tool.layout == "full" then
			for _, row in pairs(list.painted) do
				if row.entry and row.entry.tip then tip(row) end
			end
		end
		-- and gone with a row no longer painted at all, whatever the place now shown (a place with a
		-- panel and fewer rows, shown after a full one's, left its tooltip up: the row that owned it was
		-- never painted again, so nothing asked it, 2026-12-06)
		local owner = tipRow()
		if owner and not list:Seen(owner) then GameTooltip:Hide() end
		-- the scroll moved another row under a still pointer: the pane shows that one's
		if tool:Pointed() ~= tool.hovered then tool:Later() end
		aim()
		under()
	end
	local overflow
	scroll:HookScript("OnVerticalScroll", viewed)
	scroll:HookScript("OnSizeChanged", viewed)
	-- a place with no rows: a resting slab saying so (its icon, its words), never a blank well
	local empty = CreateFrame("Frame", nil, content)
	empty:SetPoint("TOPLEFT", 10, -10)
	empty:SetPoint("RIGHT", -6, 0)
	empty:SetHeight(S.SLAB)
	for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local t = empty:CreateTexture(nil, "BORDER")
		t:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.35)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if i <= 2 then t:SetHeight(1) else t:SetWidth(1) end
	end
	empty.icon = empty:CreateTexture(nil, "ARTWORK")
	empty.icon:SetPoint("CENTER", empty, "LEFT", 30, 0)
	empty.words = S.Font(empty, S.FONT.row, S.NAME)
	empty.words:SetWordWrap(false)


	function tool:Top() return self.nav:Top().place end
	-- A link can request a new identity before the next draw.
	function tool:Chosen()
		local i = self.chosen ~= nil and list:Find(self.items, self.chosen)
		return i and self.items[i] or nil
	end
	local function title(place) return place.title end
	local function trail()
		local crumbs = WC.Nav.Crumbs(tool.nav, title)
		if tool.formFocus then crumbs[#crumbs + 1] = { text = tool.formTitle } end
		return crumbs
	end
	function tool:TrailWords(crumbs)
		local names = {}
		for i, crumb in ipairs(crumbs or trail()) do names[i] = crumb.text end
		return table.concat(names, "  >  ")
	end
	function tool:Push(place, from)
		self:LetGo(nil)
		local top = self.nav:Top()
		top.cursor, top.position, top.scroll = self.chosen, list.pickAt, scroll:GetVerticalScroll()
		self.nav:Push(place)
		if from then self.nav:Link(from) end
		self.chosen, self.confirming, self.formFocus = nil, nil, nil
		list:Reset()
		if place.enter then place.enter(self) end
		-- the row the controller's cursor starts on (place.cursor); the mouse selects nothing until a click
		if place.cursor and not WC.Mouse() then self.chosen = place.cursor(self) end
		self:Draw()
		if WC.Mouse() then scroll:SetVerticalScroll(0) end
	end
	function tool:PopTo(i)
		if self.formFocus then self:Pop() end
		while self.nav:Depth() > math.max(1, i) do self:LeavePlace() end
	end
	function tool:BackToCaller()
		local from = self.nav.from
		self:Home()
		from.back()
	end
	function tool:Pop()
		if not self.formFocus and self.nav:ReturnTo() then
			self:BackToCaller()
			return true
		end
		return self:LeavePlace()
	end
	function tool:LeavePlace()
		self:LetGo(nil)
		if self.formFocus then
			self.formFocus, self.editing = nil, nil
			self:Draw()
			return true
		end
		local top = self:Top()
		if not self.nav:Pop() then return false end
		if top.leave then top.leave(self) end
		local entry = self.nav:Top()
		self.chosen, list.pickAt, self.confirming = entry.cursor, entry.position, nil
		self:Draw()
		if WC.Mouse() then scroll:SetVerticalScroll(self.nav:Top().scroll or 0) end
		return true
	end
	function tool:Linked(came, place)
		self:Home()
		self:Push(place or home, came)
	end
	-- a row with more than one value to set (item.edit) takes the d-pad until circle
	function tool:Edit(ident)
		self.editing = ident
		self:Draw()
	end
	-- a list's view chosen (place.views: { chips, chosen, pick(key) }): its rows anew, from the top
	function tool:View(key)
		local views = self:Top().views and self:Top().views(self)
		if not views then return end
		if key == views.chosen then return end
		views.pick(key)
		self.chosen = nil
		list:Reset()
		scroll:SetVerticalScroll(0)
		self:Draw()
	end
	function tool:Home()
		self:PopTo(1)
		if self.nav.from then self.nav:Link(nil) self:Draw() end
	end
	-- the row's one thing that needs no secure button: its press, else the place it goes into
	function tool:Press(item)
		item = item or self:Chosen()
		if item then tool.cross.Plain(item) end
	end
	-- the row in view: scroll so the chosen row stands inside the cut (laid first, if the list is still
	-- being laid below it)
	local function inView(i)
		if i > list.laid then
			list:Through(i)
			content:SetHeight(math.max(1, -list.y + 8))
		end
		host:InView(list.tops, list.labelTops, i)
	end
	local function panel(place)
		tool:ShowChart(false)
		tool.linesTop = nil
		tool.hovered = tool:Pointed()
		local at = tool.hovered and list:Find(tool.items, tool.hovered) or tool.chosenAt
		local shown = tool.items[at]
		local item = shown and shown.tip or place.tip and place.tip(tool) or nil
		tool.itemTip = tool.layout ~= "full" and item or nil
		local tipLines = tool.itemTip and S.ItemTip(tool.itemTip)
		tool.itemLines = tipLines and #tipLines > 0 and tipLines or nil
		tool.hasForm = nil
		tool:BeginPanel(shown)
		if place.panel then place.panel(tool, shown) else tool:Lines({}) end
		if not tool.hasForm then
			tool.formFocus, tool.formSubject, tool.fields = nil, nil, nil
			formScroll:Hide()
		end
	end

	local function light(at, on)
		local it = tool.items[at]
		if not it then return end
		resolve(it, on)
		local row = list:Light(at, on)
		if not row then return end
		if it.resolve then
			local hold = tool.hold
			row:SetHold(hold and hold.ident == it.ident and hold, it.action and it.action.wait)
		end
		tip(row)
	end
	function selectRow(at)
		local prev, item, place = tool.chosenAt, tool.items[at], tool:Top()
		tool.chosen, tool.chosenAt = item.ident, list:Keep(tool.items, item.ident)
		light(at, true)
		if prev ~= at then light(prev, false) end
		panel(place)
		if WC.Mouse() then
			if not prev and place.verbs then
				tool.pageVerbs = place.verbs(tool) or {}
				header(place, progress:IsShown())
			end
		else
			inView(at)
		end
		aim()
		under()
	end
	function tool:Move(dy)
		local items = self.formFocus and self.fields or self.items
		local n = #items
		if n == 0 or dy == 0 then return end
		local step = dy > 0 and 1 or -1
		local at = self.formFocus and self.formAt or self.chosenAt
		-- the row dy on (the list's end at most), or the nearest usable one: back toward where the cursor
		-- was first, then on. Only the rows between are asked whether they can act (a jump to a long
		-- shelf's end asked every row on the way: 6.3 ms for 3.6)
		local from = at or (step > 0 and 0 or n + 1)
		local to = math.max(1, math.min(n, from + dy))
		local best
		local i = to
		while i ~= from and i >= 1 and i <= n do
			if R.IsStop(items[i]) then best = i break end
			i = i - step
		end
		i = to + step
		while not best and i >= 1 and i <= n do
			if R.IsStop(items[i]) then best = i end
			i = i + step
		end
		if not best then return end
		if not self.formFocus then return selectRow(best) end
		self.formChosen = items[best].ident
		self.formAt = formList:Keep(items, self.formChosen)
		formList:Light(at, false)
		formList:Light(best, true)
		formHost:InView(formList.tops, formList.labelTops, best)
		aim()
	end

	function header(place, reading)
		local words, age
		if place.head then words, age = place.head(tool) end
		local backText = WC.Nav.BackLeaves(tool.nav) and title(tool.nav:Under().place) or nil
		headerBand:Draw(trail(), words, not reading and age or nil, place.head ~= nil or place.progress ~= nil, tool.pageVerbs, backText)
	end

	-- the page's keys for the window's legend (the controller's; the mouse's are ToolMouse.lua's verbs):
	-- cross and circle, then the d-pad's (square's and triangle's are the window's to say, from
	-- squareLabel and menu)
	local function prompts()
		local out, it, place = {}, tool:InputRow(), tool:Top()
		-- cross's words from the decision cross acts on (WC.RowCross): a hold held its time says so where
		-- its key is said (the player, live: "no indication on the charging row or input prompt that
		-- it's release time")
		out[#out + 1] = tool.cross.Prompt(it)
		local under = tool.nav:BackName(title)
		local clear = place.clear and place.clear(tool)
		if it and it.edit and tool.editing == it.ident then
			out[#out + 1] = { "PAD2", "Done" }
			out[#out + 1] = { "DIRPADHORIZONTAL", it.edit.leftRight }
			out[#out + 1] = { "DIRPADVERTICAL", it.edit.upDown }
			return out
		end
		local backWord = tool.formFocus and place.title or clear and clear.words or under
		if backWord then out[#out + 1] = { "PAD2", backWord }
		elseif not WC.InCombat() then out[#out + 1] = { "PAD2", "Close" } end
		if it and it.step then out[#out + 1] = { "DIRPADHORIZONTAL", it.stepWords or "Change" }
		elseif place.views then out[#out + 1] = { "DIRPADHORIZONTAL", "View" } end
		return out
	end
	tool.Prompts = prompts

	-- the body's columns, by the place's layout: the body Style.PANEL_PAD in from the page's edges
	-- (top under the views), the rows, the vine PANEL_PAD past them, the pane PANEL_PAD past the vine
	local function layoutBody(full, top)
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", WELL_PAD, -(WELL_PAD + top))
		body:SetPoint("BOTTOMRIGHT", -WELL_PAD, WELL_PAD)
		local w = width - 2 * WELL_PAD
		local split = full and w or math.floor(w * S.SPLIT)
		local vine = divider:GetWidth()
		tool.detailWidth = full and 0 or (w - split - 2 * WELL_PAD - vine)
		rows:SetWidth(math.max(1, split))
		divider:ClearAllPoints()
		divider:SetPoint("TOP", body, "TOPLEFT", split + WELL_PAD + vine / 2, 4)
		divider:SetPoint("BOTTOM", body, "BOTTOMLEFT", split + WELL_PAD + vine / 2, -4)
		divider:SetShown(not full)
		detail:ClearAllPoints()
		detail:SetPoint("TOPLEFT", body, "TOPLEFT", split + 2 * WELL_PAD + vine, 0)
		detail:SetPoint("BOTTOMRIGHT")
		detail:SetShown(not full)
	end

	function overflow()
		local over = host:Overflow()
		divider:SetShown(tool.layout ~= "full" and not over)
	end
	-- a long list laid on over the next frames: the content grows under the rows already laid
	list.onGrow = function(y)
		tool.rowsBottom = y
		content:SetHeight(math.max(1, -y + 8))
		overflow()
		viewed()
	end

	function tool:Draw()
		drawn = nil
		if not scroll:IsVisible() then return end
		-- a place that cannot be stood in now (place.closed(): the house or the mailbox left) is left, with
		-- every place over it, as circle leaves them (Pop draws the place come back to)
		for i = 2, self.nav:Depth() do
			local closed = self.nav:Entry(i).place.closed
			if closed and closed() then return self:PopTo(i - 1) end
		end
		local place = self:Top()
		local mouse = WC.Mouse()
		drawn, width, height, drawnMouse = place, p:GetWidth(), p:GetHeight(), mouse
		wipe(ages)
		self.layout = place.layout or "split"
		local full = self.layout == "full"
		-- the header with the wait's bar in it, then the views at the well's top
		local waiting = showWait(place, true)
		-- the band keeps the bar's place while it shows its end
		local barred = waiting or progress:IsShown()
		if mouse then self.formFocus = nil end
		local top = 0
		local views = place.views and place.views(self)
		chips:SetShown(views ~= nil)
		if views then
			top = top + chips:Set(views.chips, views.chosen, function(key) tool:View(key) end, views.reversed) + WELL_PAD
		end

		layoutBody(full, top)
		host:Width(rows:GetWidth())
		-- the rows as given: a draw's work is what it shows, never a walk of a long list's rows (typing over
		-- a whole read's 7,000 matches walked them twice a letter: 8.7 to 10.2 ms, 2026-12-09)
		resolved = {}
		local items = R.Displays(place.items(self) or {})
		self.items = items
		-- the controller's cursor: a place entered afresh opens on its first usable row with work behind
		-- it (a press, a door, or a choice the d-pad changes), else its first usable row; never a dim
		-- row. A row under the cursor that leaves or becomes dim passes it to the nearest usable row
		-- (a run of posts by hold); with none, chosen is nil and Blizzard's controller cursor stays
		-- safely on `scroll`. The mouse's selection is the thing clicked or nothing: one that leaves
		-- is no selection, nor is a door or command, so a named button never stands on a thing the
		-- player did not click (a cancelled auction's Cancel landed on the next one's).
		local function usable(i) return R.IsStop(items[i]) and not (mouse and R.PointerLit(items[i])) end
		local at
		if mouse then at = list:Keep(items, self.chosen, usable) else at = list:Pick(items, self.chosen, usable) end
		self.chosen = at and items[at].ident or nil
		-- a row being set keeps the d-pad only while it is the one chosen
		if self.editing and self.editing ~= (self.formFocus and self.formChosen or self.chosen) then self.editing = nil end
		self.chosenAt = at
		if at then resolve(items[at], true) end
		self.pageVerbs = place.verbs and place.verbs(self) or {}

		list.at, list.h = scroll:GetVerticalScroll(), scroll:GetHeight()
		local bottom = list:Lay(items, 0, 0, place.indent, full, fillRow, items.chevrons)
		self.rowsBottom = bottom
		content:SetHeight(math.max(1, -bottom + 8))
		-- nothing yet while the bar says how far along it is: the bar alone, never "None" under it
		empty:SetShown(#items == 0 and not waiting)
		if #items == 0 then
			local ic, atlas
			local icon = place.icon
			if icon then ic, atlas = icon(self) end
			S.Icon(empty, empty.icon, ic, atlas, 28)
			S.IconAlpha(empty.icon, 0.6)
			empty.words:ClearAllPoints()
			empty.words:SetPoint("LEFT", ic and 54 or 16, 0)
			empty.words:SetPoint("RIGHT", -12, 0)
			empty.words:SetText(place.empty or "None")
		end
		if self.decorated and self.decorated ~= place and self.decorated.undecorate then self.decorated.undecorate(self) end
		self.decorated = place.decorate and place or nil
		-- a drawing over the rows reads where every row lies: laid whole first (a short list, a plan)
		if place.decorate then
			list:Through()
			self.rowsBottom = list.y
			content:SetHeight(math.max(1, -list.y + 8))
			place.decorate(self)
		end
		local wasInForm = self.formFocus
		panel(place)
		if wasInForm and not self.formFocus then light(at, true) end
		header(place, barred)
		overflow()
		if at and not mouse and not self.formFocus then inView(at) end
		viewed()
	end

	-- Controller Cross actions (holds and macros) run through the single window-owned
	-- WCWinCross button via p.pad.crossDown/crossUp/cancelHold.
	-- tool.hold is the one hold's record, { ident, at, need } from its press, upAt and done from its
	-- release (done: it had lasted, on the row it began on): what its row draws (Style.Charge) and the
	-- legend's ring (the bus's LEGEND_HOLD: seconds at the press, nil at the release); ready, its
	-- press's own: what it acts on takes it now
	tool.cross = WC.RowCross(tool, {
		row = function() return tool:InputRow() end,
		active = function() return tool:PadActive() end,
		open = function(it) return it.dest and { words = it.dest.title or it.dest.place.title, fn = function() tool:Push(it.dest.place) end } or nil end,
		draw = function() tool:Draw() end,
		later = function() C_Timer.After(0.2, function() tool:Draw() end) end,
		rowOf = function(ident) return (tool.formFocus and formList or list):RowOf(ident) end,
	})
	function tool:ShowHold() self.cross.ShowHold() end
	-- the hold let go on item it: true when it had lasted there, once
	function tool:LetGo(it) return self.cross.LetGo(it) end

	local stop = p.host and p.host.stop
	if stop then
		WC.MarkIgnored(scroll)
	else
		WC.MarkFocusable(scroll)
		WC.HoldCursor(scroll)
	end
	WC.MarkIgnored(content)
	local function resized() return width ~= p:GetWidth() or height ~= p:GetHeight() end
	p:HookScript("OnShow", function()
		if p.host and p.host.setAnchor then p.host.setAnchor(10, spot) end
		local selected = tool.items[tool.chosenAt]
		if drawn ~= tool:Top() or resized() or drawnMouse ~= WC.Mouse() or tool.chosen ~= (selected and selected.ident)
			or tool:Pointed() ~= tool.hovered or aged() or drawn.stale and drawn.stale(tool) then
			return tool:Draw()
		end
		viewed()
	end)
	p:HookScript("OnSizeChanged", function()
		if drawn and scroll:IsVisible() and resized() then tool:Draw() end
	end)
	p:HookScript("OnHide", function()
		if not p:IsShown() and p.host and p.host.clearAnchor then p.host.clearAnchor() end
		tool:LetGo(nil)
		tool.armedTap = nil
		tool.hover = nil
		if tipRow() then GameTooltip:Hide() end
		local place = tool:Top()
		if place.hidden then
			drawn = nil
			place.hidden(tool)
		end
	end)
	p.pad = {
		move = function(dx, dy)
			-- up is -1, down 1 (WindowKeys' move keys)
			local it = tool:InputRow()
			-- a row of slots walks its own first (item.grid: false at its edge, and the rows take over)
			if it and it.grid and it.grid(dx, dy) then return tool:Draw() end
			-- a row being set has all four ways until circle
			if it and it.edit and tool.editing == it.ident then
				it.edit.move(dx, dy)
				return tool:Draw()
			end
			if dy ~= 0 then return tool:Move(dy) end
			if it and it.step then
				it.step(dx)
				tool:Draw()
				return
			end
			-- left and right on a list with views: the next view
			local views = tool:Top().views and tool:Top().views(tool)
			if views then tool:View(chips:Turn(views.chips, views.chosen, dx)) end
		end,
		first = function() return stop or scroll end,
		crossDown = function() return tool.cross.Down() end,
		crossUp = function() return tool.cross.Up() end,
		cancelHold = function() tool.cross.Cancel() end,
		square = function()
			local it = tool:InputRow()
			local sq = it and it.secondary
			if sq then
				sq.fn(it)
				tool:Draw()
			end
		end,
		squareLabel = function()
			local it = tool:InputRow()
			local sq = it and it.secondary
			return sq and sq.words or nil
		end,
		menu = function()
			local it = tool:InputRow()
			local entries, page, ident = {}, tool:Top(), it and it.ident
			for i, v in ipairs(tool:More(it)) do
				entries[i] = { v.label, function()
					tool:Draw()
					local selected = tool:InputRow()
					if tool:Top() ~= page or (selected and selected.ident) ~= ident then return end
					local now = tool:More(selected)[i]
					if not WC.Mouse() and scroll:IsVisible() and S.Same(v, now) and not now.disabled and not R.Fight(now) then
						now.run()
						tool:Draw()
					end
				end, hold = v.hold, secure = v.secure, noCombat = v.noCombat, off = function() return R.Fight(v) or v.disabled end }
			end
			return entries
		end,
		prompts = prompts,
	}
	-- circle: the place's own clearing first (place.clear(tool) -> { words, fn }: Buying's search
	-- words), else out while there is a place under this one; at the bottom, Blizzard's close
	local pad = p.pad
	setmetatable(pad, { __index = function(_, k)
		if k ~= "circle" then return end
		-- a row being set: circle is done with it, the row's own keys back
		if tool.editing then
			return function()
				tool.editing = nil
				tool:Draw()
			end
		end
		local place = tool:Top()
		local clear = place.clear and place.clear(tool)
		if clear then return clear.fn end
		if tool.formFocus or tool.nav:ReturnTo() or tool.nav:Depth() > 1 then return function() tool:Pop() end end
	end })
	-- Invalidate at the request, even while hidden. A show or press that draws
	-- before the next frame also satisfies the queued request.
	local function drawLater() if not drawn then tool:Draw() end end
	function tool:Later()
		drawn = nil
		if scroll:IsVisible() then WC.First(drawLater, name) end
	end
	local ticker = CreateFrame("Frame")
	local bus = WC.Module("ToolPage" .. name)
	for _, msg in ipairs(messages or {}) do bus:On(msg, tool.Later) end
	-- an item the game had not sent when it was shown (its name WC.ITEM_WAIT, "Retrieving item
	-- information" in its tooltip) shown again as it arrives (ItemNames' notice, once a frame): the
	-- place drawn again, the tooltip set again
	bus:On("ITEM_ARRIVED", function(ids)
		local came
		for _, ok in pairs(ids) do came = came or ok end
		if not came then return end
		tool:Later()
		if not scroll:IsVisible() then return end
		local row = tipRow()
		if row and row.tipShown and ids[tonumber(row.tipShown:match("item:(%d+)"))] then
			row.tipShown = nil
			tip(row)
		end
	end)
	bus:On("COMBAT_CHANGED", function(inCombat)
		if inCombat then
			tool:LetGo(nil)
			tool.armedTap = nil
		end
		tool:Later()
	end)
	bus:On("INPUT_MODE", function()
		tool:LetGo(nil)
		tool.armedTap = nil
		tool:Later()
		if scroll:IsVisible() then list:Paint() end
	end)
	for _, ev in ipairs(events or {}) do ticker:RegisterEvent(ev) end
	ticker:SetScript("OnEvent", tool.Later)
	ticker:SetScript("OnUpdate", function()
		if not scroll:IsVisible() then return end
		if not tool.wait then return end
		-- the wait over: the page drawn in the next frame's one budget (a draw here stacked on a slice),
		-- the bar standing until then
		if not showWait(tool:Top()) then return tool:Later() end
	end)
	return tool
end

-- A sum of money to set, a field (Sell's price, a bid, a letter's money): its value on the row
-- (opts.right, else the sum), left and right its own step when it has one (opts.step, opts.stepWords);
-- cross Sets it, its three coins side by side (Style.MoneyField) and the d-pad its own until circle:
-- left and right the coin, up and down one fewer or more of it, cross types the coin's number. With
-- the mouse its coins always stand on the row, each clicked to type or wheeled. WC.MoneyRow(tool, key,
-- name, have, set, coin, opts) -> the row; set(copper) at a change; coin a table { i } the place keeps,
-- the coin chosen
local WORTH = { 10000, 100, 1 } -- a gold, a silver, a copper
function WC.MoneyRow(tool_, key, name, have, set, coin, opts)
	opts = opts or {}
	local direct = WC.Mouse()
	local row = WC.Row.Field { key = key, name = name, right = opts.right or S.Money(have), inline = true }
	local function part(i) return i == 1 and math.floor(have / 10000) or math.floor(have / WORTH[i]) % 100 end
	local function setCoin(i, n)
		local to = n and have + (n - part(i)) * WORTH[i]
		if opts.validate and not opts.validate(i, n, to) then return end
		if to and to >= (opts.zero and 0 or 1) then set(to) end
	end
	local typeCoin
	-- Tab from a coin typed directly (the mouse's): the next coin, as Blizzard's money input
	local function tab(dir)
		coin[1] = (coin[1] - 1 + dir) % 3 + 1
		tool_:Draw()
		typeCoin()
	end
	typeCoin = function()
		local i = coin[1]
		WC.ToolType(tool_, key, direct and tostring(part(i)) or "", function(text)
			if direct then setCoin(i, text:match("^%d+$") and tonumber(text))
			else
				local n = tonumber(text)
				if n and n >= 0 and n == math.floor(n) then setCoin(i, n) end
			end
		end, function(r) return r.money and r.money.cells[i] end, opts.done and function() opts.done(i) end or nil, nil, direct and tab or nil)
	end
	if direct or tool_.editing == key then
		row.widget = { type = "money", copper = have, active = coin[1],
			onCell = function(i)
				coin[1] = i
				tool_:Draw()
				typeCoin()
			end,
			onWheel = function(i, dir)
				coin[1] = i
				local n = part(i) + dir
				if n < 0 or (i > 1 and n > 99) then return end
				local to = have + (n - part(i)) * WORTH[i]
				if to < (opts.zero and 0 or 1) or (opts.below and to >= opts.below) then return end
				setCoin(i, n)
				tool_:Draw()
			end }
		if direct then return row end
		row.edit = { leftRight = "Coin", upDown = "Fewer / more", move = function(dx, dy)
			if dx ~= 0 then
				coin[1] = math.max(1, math.min(3, coin[1] + dx))
			else
				local to = math.max(opts.zero and 0 or 1, have - dy * WORTH[coin[1]])
				if opts.below then to = math.min(to, opts.below - 1) end
				set(to)
			end
		end }
		if WC.CanType() then row.action = { words = "Type", fn = typeCoin } end
	else
		row.step, row.stepWords = opts.step, opts.stepWords
		row.action = { words = "Set", fn = function(it)
			-- the coin the sum is counted in: its largest
			coin[1] = have >= 10000 and 1 or have >= 100 and 2 or 3
			tool_:Edit(it.ident)
		end }
	end
	return row
end
