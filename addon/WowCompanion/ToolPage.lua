-- Counter and Errands use one list, one selected row per place (its identity, Style.Ident) and one
-- visible stop for Blizzard's cursor. Every row declares its kind: a door enters, a thing selects, a field edits and
-- a command acts; a row without one is a fact. A thing stays readable while its action is unavailable.
-- With the mouse only a thing is selected (a click, and it stays lit); a door or a command is lit
-- while the pointer is on it, the pane showing what it holds, and one click goes in or acts.
-- WC.ToolPage(page, home, name, messages, events) builds the tab. Each place supplies items,
-- a panel and optional page verbs. Style.List paints the visible rows. ToolMouse lays the
-- mouse controls. Controller cross reads the selected row's press or destination. Protected
-- presses use a bound secure button, and a hold commits on release at the same terms.
-- Push and Pop save the selection and its position. A departing row gives its place to the
-- next usable row. The trail and circle both follow that stack.
local S = WC.Style
local gatePress = WC.Press -- Core's gate, taken at load (Engine.lua)
local PROGRESS = 18 -- the bar's height, in the header band at its right end
local PROGRESS_W = 240 -- its width there
local PAD, END = S.HEAD_PAD, S.HEAD_END -- the header's title from the band's left end, its state from the right
local SPLIT = S.SPLIT -- the rows' share of a split page
local CHART_LEAST = 110 -- the least a panel's chart is worth drawing at
local TIP_GAP = 24 -- a row's item tooltip from the header band's right end: clear of the window's border
local ITEM_GAP = 12 -- the panel's item block under its lines
local tools = {}
-- what a row left to be asked late (item.late) is asked now, once
local function settled(it)
	local late = it.late
	if late then
		it.late = nil
		late(it)
	end
end
-- why a row's press cannot act now, in a word: the page's own (item.cant), or a macro's in a fight
-- (its text is set on the secure button only out of one)
local function cantOf(it)
	settled(it)
	if it.wait then return nil end -- its own press is out: the wait light says so, never the dim
	if it.cant then return it.cant end
	return WC.CombatOff(it)
end
-- a row's press, while it can act: the one every key, prompt and click reads
local function pressOf(it)
	settled(it)
	if it.dim or it.wait or cantOf(it) then return nil end
	return it.press
end
-- A thing is always a stop. Its verb owns any refusal. Facts have no input kind.
local function isDim(it)
	return it.kind ~= "thing" and (it.dim or cantOf(it) ~= nil or (it.kind == "command" and (it.wait or not it.press))) or false
end
local function noStop(it) return not it.kind or isDim(it) end
-- the rows the mouse lights while the pointer is on them, never selected: a door, a command
local function pointerLit(it) return it.kind == "door" or it.kind == "command" end
local held = S.Held -- a hold held its time, what it acts on ready
-- the rows' rules, for every page of rows (a tool page's, the agent's panel: WC.RowCross, ToolMouse's)
WC.RowRules = { PressOf = pressOf, CantOf = cantOf, IsDim = isDim, NoStop = noStop, PointerLit = pointerLit }

-- The controller's cross on a page of rows (a tool page, the agent's panel): one decision for what cross
-- does on the row it acts on and what the legend says for it, and the press it arms, holds and runs.
-- Cross is the row's press (its words; a hold for a press that spends or undoes), else its way in, else
-- why its verb cannot act, greyed. A macro or a secure act is armed on the down edge and run on the up
-- edge through the window's secure cross button (WindowKeys.lua: its macro, or the act inside the
-- player's press), its terms read again there; a hold acts on its release once it has lasted, on the row
-- it began on with the same terms. on: the table the hold and the armed tap are kept on (on.hold,
-- on.armedTap: what its rows draw). host: row() the row cross acts on, active() whether the pad has
-- the page, open(it) -> { words, fn } the row's way in (nil: none), draw() at once, later() after a
-- press has acted, rowOf(ident) the row painted for it.
function WC.RowCross(on, host)
	local c = {}
	-- what cross does on it: { words, press } | { words, fn } (its way in) | { words, dim, cant } | nil
	function c.Of(it)
		if not it then return nil end
		local press = pressOf(it)
		if press then return { words = press.words, press = press } end
		local h = on.hold
		if it.wait and h and h.ident == it.ident and h.done and h.words then return { words = h.words, dim = true } end
		local open = host.open(it)
		if open then return open end
		local cant = cantOf(it)
		if cant then return { words = cant, dim = true, cant = true } end
	end
	-- the legend's cross for it, said from the same decision (a hold held its time: Release, lit; let go,
	-- its word again, dim, until the page's answer comes)
	function c.Prompt(it)
		local d = c.Of(it)
		if not (d and d.words) then return nil end
		local press = d.press
		if press then
			local h = on.hold
			local full = press.hold and h and h.ident == it.ident and not h.upAt and held(h, GetTime())
			return { "PAD1", full and S.RELEASE or d.words, press.hold and true or nil, lit = full or nil, rest = full and d.words or nil }
		end
		return { "PAD1", d.words, dim = d.dim, cant = d.cant }
	end
	function c.ShowHold()
		local h = on.hold
		local row = h and host.rowOf(h.ident)
		if row then row:SetHold(h, row.entry.wait, nil) end
	end
	-- the hold let go on it: true when it had lasted there, once (a release with no press, or a second
	-- one, is nothing)
	function c.LetGo(it)
		local h = on.hold
		if not h or h.upAt then return false end
		h.upAt = GetTime()
		local p = it and pressOf(it)
		h.done = p ~= nil and it.ident == h.ident and p.hold == h.need and p.words == h.words
			and p.macro == h.macro and p.expect == h.expect and held(h, h.upAt)
		WC.Send("LEGEND_HOLD", nil)
		c.ShowHold()
		return h.done
	end
	function c.Cancel()
		c.LetGo(nil)
		on.armedTap = nil
	end
	-- the row's act that needs no secure button: a press's own, else its way in
	function c.Plain(it)
		local d = c.Of(it)
		if not d then return end
		local press = d.press
		if press then
			if press.secure or press.macro or press.hold or not press.fn then return end
			press.fn(it)
			host.later()
		elseif d.fn then
			d.fn()
		end
	end
	-- the press run at its release: its macro, its secure act inside the player's press, or its own act
	local function release(it, press)
		if press.macro or press.secure then
			if WC.InCombat() or InCombatLockdown() then return nil end
			if press.before then press.before(it) end
			if press.macro then return { macro = press.macro } end
			if not press.fn then return nil end
			return { label = press.words or "a row's press", press = function()
				press.fn(it)
				host.later()
			end }
		end
		if not press.fn or WC.InCombat() and press.noCombat then return nil end
		press.fn(it)
		host.later()
		return nil
	end
	function c.Down()
		if not host.active() then return c.Cancel() end
		local it = host.row()
		if not it or WC.CombatOff(it) then return nil end
		local d = c.Of(it)
		if not d or d.cant or d.dim then return nil end
		local press = d.press
		if press and press.hold then
			if WC.InCombat() and (press.secure or press.macro or press.noCombat) then return nil end
			on.armedTap = nil
			on.hold = { ident = it.ident, at = GetTime(), need = press.hold,
				words = press.words, ready = press.ready, expect = press.expect, macro = press.macro }
			WC.Send("LEGEND_HOLD", press.hold)
			c.ShowHold()
			return "armed"
		end
		if press and (press.macro or press.secure) then
			if WC.InCombat() or InCombatLockdown() then return nil end
			c.LetGo(nil)
			on.armedTap = { ident = it.ident, words = press.words, macro = press.macro, secure = press.secure, expect = press.expect }
			return "armed"
		end
		c.Plain(it)
		return "plain"
	end
	function c.Up()
		if not host.active() then return c.Cancel() end
		-- a hold being held (one let go stays on, upAt, for its row to show its answer: it never takes
		-- the release of a tap after it)
		if on.hold and not on.hold.upAt then
			host.draw()
			local it = host.row()
			local press = it and pressOf(it)
			if not (c.LetGo(it) and press) then return nil end
			return release(it, press)
		end
		local armed = on.armedTap
		on.armedTap = nil
		if not armed then return nil end
		host.draw()
		local it = host.row()
		local press = it and pressOf(it)
		if not (press and it.ident == armed.ident and press.words == armed.words and press.macro == armed.macro
			and press.secure == armed.secure and press.expect == armed.expect) then
			return nil
		end
		return release(it, press)
	end
	return c
end
-- seconds cross is held for a press that spends or undoes at the house: a buy, an errand's buy, a
-- cancel (the player: the cancel 2026-12-05, every buy 2026-12-06: never a tap)
WC.HOLD = 0.8

function WC.ToolPage(p, home, name, messages, events)
	local tool = { nav = WC.Nav.New(home), name = name, items = {}, PressOf = pressOf, CantOf = cantOf, IsDim = noStop }
	tools[name] = tool
	function tool:PadActive()
		return not WC.Mouse() and WC.IsFocused(p)
	end

	-- the ground: one stone, the page's whole
	S.Well(p, "claude"):SetAllPoints()
	local head = p.host.head
	tool.head = head

	-- the header: shared service indicators, back chevron, crumbs and title; the state at the right
	local back = CreateFrame("Button", nil, head)
	back:SetSize(24, 24)
	back.art = back:CreateTexture(nil, "ARTWORK")
	back.art:SetAllPoints()
	back.art:SetAtlas("common-icon-backarrow")
	back.art:SetVertexColor(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3])
	back:SetScript("OnClick", function() tool:Pop() end)
	-- the trail (Style.Trail, the Compendium's part): an earlier crumb goes back to its place
	local crumbs = S.Trail(head, function(c) if c.back then tool:BackToCaller() elseif c.at then tool:PopTo(c.at) end end)
	local state = S.Font(head, S.FONT.row)
	state:SetJustifyH("RIGHT")
	state:SetPoint("RIGHT", head, "RIGHT", -END, S.HeadLine(S.SIZE.row))
	state:SetWordWrap(false)
	-- an age is Small wherever it stands (on a label, in the band): left of the state, on its baseline
	local age = S.Font(head, S.FONT.caption)
	age:SetJustifyH("RIGHT")
	age:SetWordWrap(false)
	local indicators = S.HeadIndicators(head, function() if tool.drawn then tool:Later() end end)
	tool.crumbs, tool.state, tool.age, tool.back, tool.indicators = crumbs, state, age, back, indicators

	-- the page's first line: a list's views (place.views), Style.PANEL_PAD in from the page's edges
	local WELL_PAD = S.PANEL_PAD
	local chips = S.Chips(p)
	tool.chips = chips
	chips:SetPoint("TOPLEFT", WELL_PAD, -WELL_PAD)
	chips:SetPoint("TOPRIGHT", -WELL_PAD, -WELL_PAD)
	chips:Hide()
	-- a read's bar stands in the header band, left of the state (gold), in place of the age it renews
	-- (the player, 2026-12-08: the gold stays shown),
	-- never in the well: a bar there took the well's top while a scan read and pushed every row down,
	-- then back up when it ended (the player, 2026-12-08: "the layout must not move"; the header picked)
	local progress = S.Progress(head)
	progress:SetHeight(PROGRESS)
	progress:SetWidth(PROGRESS_W)
	progress:Hide()
	tool.progress = progress
	-- The bar is the page's one wait (the player, 2026-12-09: "double loading bars that wait on multiple
	-- states"): a place waiting on work done in stages (a read built, then sorted, then its rows made)
	-- says which stage of how many (stage, stages: 1, 1 unless given), and the bar spans every stage left
	-- from the one it was first shown at this visit, each an equal share, done of total within it. So a
	-- chain of waits is one bar that only moves forward and ends full as the last stage does, never a
	-- second bar starting again from nothing. Words given are said on it (a wait that cannot be measured:
	-- "Scan asked"), else how far along it is. tool.wait = { place, from, f, words } while the bar shows.
	-- A wait that ends goes with the draw that shows what it waited for (drawn: the Draw's call), never a
	-- frame before it: a bar gone with the rows not yet drawn was a blank page for a frame or two. Its
	-- bar then shows its end (progress:End) and leaves the band to the age; a place left mid-wait takes
	-- its bar with it, never shown full.
	local waitKey, ended -- ended: the place whose bar is showing its end
	local header, scroll
	local function showWait(place, drawn)
		local done, total, words, stage, stages
		if place.progress then done, total, words, stage, stages = place.progress(tool) end
		if done == nil then
			local w = tool.wait
			if drawn and w then
				tool.wait, waitKey = nil, nil
				if w.place == place then
					ended = place
					progress:End(function()
						ended = nil
						if scroll:IsVisible() then header(tool:Top(), tool.wait ~= nil) end
					end)
				else
					progress:Hide()
				end
			elseif drawn and ended and ended ~= place then
				ended = nil
				progress:Hide()
			end
			return false
		end
		stage, stages, total = stage or 1, stages or 1, math.max(1, total or 1)
		local w = tool.wait
		if not (w and w.place == place) then
			w = { place = place, from = stage }
			tool.wait, ended = w, nil
		end
		w.f = (stage - w.from + math.min(done, total) / total) / (stages - w.from + 1)
		w.words = words or ("%d%%"):format(math.floor(100 * w.f))
		local key = w.f .. "" .. w.words
		if key ~= waitKey then
			waitKey = key
			progress:Set(w.f, 1, w.words)
		end
		progress:Show()
		return true
	end

	-- the body: the rows' column, a thin vine, the picture column
	local body = CreateFrame("Frame", nil, p)
	body:SetPoint("BOTTOMRIGHT")
	local rows = CreateFrame("Frame", nil, body)
	rows:SetPoint("TOPLEFT")
	rows:SetPoint("BOTTOMLEFT")
	scroll = CreateFrame("ScrollFrame", nil, rows)
	local barWell = CreateFrame("Frame", nil, rows)
	barWell:SetPoint("TOPRIGHT", 0, 6)
	barWell:SetPoint("BOTTOMRIGHT", 0, -8)
	barWell:SetWidth(40)
	WC.MarkIgnored((WC.ScrollBar.Build(barWell, scroll, 0, rows:GetFrameLevel())))
	scroll:SetPoint("TOPLEFT")
	scroll:SetPoint("BOTTOMRIGHT")
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(1, 1)
	scroll:SetScrollChild(content)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local most = math.max(0, content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.min(most, math.max(0, self:GetVerticalScroll() - delta * 30)))
	end)
	-- the rows running on under the well's foot fade into it (a row cut through its words read as broken)
	local fade = CreateFrame("Frame", nil, rows)
	fade:SetPoint("BOTTOMLEFT")
	fade:SetPoint("BOTTOMRIGHT")
	fade:SetHeight(24)
	fade:SetFrameLevel(rows:GetFrameLevel() + 10)
	local fadeArt = fade:CreateTexture(nil, "OVERLAY")
	fadeArt:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	fadeArt:SetAllPoints()
	fade:Hide()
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
	local linesView = WC.Lines(detail)
	tool.linesView = linesView
	function tool:ShowChart(on) self.chart:SetShown(on and true or false) end
	local function layLines(self, list)
		local y = self.linesTop or (self.chart:IsShown() and -(self.chart:GetHeight() + 12) or 0)
		return linesView:Lay(list, self.detailWidth, y)
	end
	-- The panel's item (the row's lit, else the place's own: its tip), Core's block in an
	-- area of its own under the lines. The panel's parts by what they measure, in this order: its
	-- lines keep their room, then the chart its least; the item has what they leave, whole where
	-- that holds it (the chart then takes the rest), else that much of it, the rest scrolled to
	-- within its area (the wheel; a shade at its foot while more is under it), and none where that
	-- is under the block's least (Style.TipLeast). A long tooltip takes no line from the panel and
	-- never the chart's least (the player's photo of a pattern on Sell, 2026-12-06: "big tooltips
	-- explode your layout").
	local itemArea = CreateFrame("ScrollFrame", nil, detail)
	local itemPage = CreateFrame("Frame", nil, itemArea)
	itemPage:SetSize(1, 1)
	itemArea:SetScrollChild(itemPage)
	itemArea:Hide()
	-- the shade over the item's last lines: a frame over the area's page (a texture of the panel's
	-- own would lie under the page's words)
	local itemShade = CreateFrame("Frame", nil, detail)
	itemShade:SetFrameLevel(itemArea:GetFrameLevel() + 5)
	local itemMore = itemShade:CreateTexture(nil, "OVERLAY")
	itemMore:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	itemMore:SetPoint("BOTTOMLEFT", itemArea, "BOTTOMLEFT")
	itemMore:SetPoint("BOTTOMRIGHT", itemArea, "BOTTOMRIGHT")
	itemMore:SetHeight(24)
	itemMore:Hide()
	local tipBlock = S.TipBlock(itemPage)
	tool.itemBlock, tool.itemArea, tool.itemMore = tipBlock, itemArea, itemMore
	local function itemScroll(to)
		local most = math.max(0, itemPage:GetHeight() - itemArea:GetHeight())
		to = math.min(most, math.max(0, to))
		itemArea:SetVerticalScroll(to)
		itemMore:SetShown(to < most)
	end
	itemArea:EnableMouseWheel(true)
	itemArea:SetScript("OnMouseWheel", function(self, delta) itemScroll(self:GetVerticalScroll() - delta * 2 * S.TIP_LINE) end)
	local itemLaid -- the item its area last showed: another begins at its top
	-- the item's area from y down, high tall (nil: none)
	local function layItem(self, y, high)
		local lines = high and self.itemLines
		if not lines then
			itemLaid = nil
			tipBlock:Hide()
			itemArea:Hide()
			itemMore:Hide()
			return
		end
		local width = self.detailWidth
		itemArea:ClearAllPoints()
		itemArea:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, y)
		itemArea:SetSize(width, high)
		itemPage:SetSize(width, S.TipHeight(lines, width))
		itemArea:Show()
		tipBlock:Set(lines, 0, 0, width)
		itemScroll(itemLaid == self.itemTip and itemArea:GetVerticalScroll() or 0)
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
	function tool:Lines(list)
		-- the chart over the lines takes the height they and the item leave (a third of the panel, it
		-- left the panel's lower half empty): the lines laid, then the chart sized and the lines laid
		-- under it; where the lines leave it less than CHART_LEAST it gives way to them (at Medium
		-- Sell's facts ran on out of the panel under a chart that kept its third)
		local charted = not self.linesTop and self.chart:IsShown()
		if charted then self.chart:SetHeight(CHART_LEAST) end
		local foot = layLines(self, list)
		local spare = detail:GetHeight() + foot - S.CLEAR
		if charted and spare < 0 then
			self.chart:Hide()
			charted = false
			foot = layLines(self, list)
			spare = detail:GetHeight() + foot - S.CLEAR
		end
		local high
		if self.itemLines then
			local whole = S.TipHeight(self.itemLines, self.detailWidth)
			local gap = (#list > 0 or charted) and ITEM_GAP or 0
			high = math.min(whole, spare - gap)
			if high < S.TipLeast(self.itemLines, self.detailWidth) then
				high = nil
			else
				foot, spare = foot - gap, spare - gap - high
			end
		end
		if charted and spare > 1 then
			self.chart:SetHeight(CHART_LEAST + spare)
			layLines(self, list)
			foot = foot - spare
		end
		layItem(self, foot, high)
	end

	-- Selection only updates the pane. The row's kind determines what its release can do.
	local list, formList, formScroll
	local function choose(item)
		if noStop(item) then return end
		if WC.Mouse() then
			if item.kind ~= "thing" then return end -- a field is clicked in its control, a door or command acts
			-- each click a selection anew (tool.selection): a panel that holds what it was given at the
			-- click (a letter's envelope) takes it again
			tool.selection = (tool.selection or 0) + 1
		end
		tool.formFocus = nil
		tool.chosen = item.ident
		tool:Draw()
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
				if item.click then
					item.click(item)
					return tool:Draw()
				end
				if item.choices and not item.field then return choices(item, row or list:RowOf(item.ident)) end
				return tool:Press(item)
			end
		end
		if item.go and not pressOf(item) then tool:Push(item.go) end
	end
	list = S.List(content, choose, open, function(item)
		if WC.Mouse() then return tool:VerbMenu(item, list:RowOf(item.ident)) end
		WC.Send("PAGE_MENU")
	end)
	-- a double-click opens the thing its first click selected (never a door's: its first click already
	-- went in, and the second fell on a row of the place it opened)
	list.onDouble = function(item)
		if WC.Mouse() and item.ident == tool.chosen and item.kind == "thing" and item.go then tool:Push(item.go) end
	end
	-- a click acts only on the row and place its press began on (Style.List)
	list.clickContext = function() return tool.nav:Top() end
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
	-- a row opening a place has a chevron (with the mouse a door's alone: a thing's inside is its Open)
	local function chevron(it)
		return it.kind == "door" and not it.slab
	end
	-- the door or command under the pointer (tool.hover, its row), with the mouse
	local function pointed()
		local row = tool.hover
		local it = row and row.entry
		return it and WC.Mouse() and pointerLit(it) and not noStop(it) and row:IsVisible() and it or nil
	end
	-- the key of the list's door or command under the pointer (a form's rows are lit, never shown)
	function tool:Pointed()
		local it = pointed()
		return it and list:RowOf(it.ident) == self.hover and it.ident or nil
	end
	-- the pointer come onto a row or gone from it: a door or command it lights or leaves drawn anew
	function tool:Hover(row, on)
		local was = pointed()
		if on then self.hover = row elseif self.hover == row then self.hover = nil end
		if pointed() ~= was then self:Later() end
	end
	-- A row's lamp: the controller's cursor; with the mouse, the selected thing's, or the door or
	-- command under the pointer (the lamp, never the faint hover: a door is no thing to select). A grid
	-- of slots or a field is lit by its own parts: no lamp, and no hover light either.
	local function lampRow(row, it, i, selected)
		local dim = isDim(it)
		local mouse = WC.Mouse()
		local field = (it.slots or it.money or it.number) and true or false
		local lit = i == selected and not (field and mouse) or mouse and row == tool.hover and pointerLit(it)
		row:SetChosen(not dim and lit)
		-- the light as the row now stands, at every paint (cheap; a row made before a change of input
		-- is right at its next paint whatever told it)
		row.noHover = field or pointerLit(it)
		S.HoverRefresh(row)
	end
	-- a row given the content of item i as it comes into view (Style.List paints only those)
	local function paintRow(row, it, i, selected, viewport)
		settled(it)
		row:SetLines(it.name or "", it.detail)
		row:SetIcon(it.icon, it.atlas and true or nil, it.iconSize, it.tint)
		row:SetRight(it.right)
		row:SetState(it.state)
		row:SetMoney(it.money)
		row:SetNumber(it.number)
		row:SetChevron(chevron(it))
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
		row:SetBar(it.bar)
		local dim = isDim(it)
		-- the mark is the row's own (bought through, yours); the selection is lit, never marked
		row:SetMark(it.mark)
		row:SetDim(dim)
		row:SetHint(it.hint)
		lampRow(row, it, i, selected)
		-- the hold on it (Style.Charge), its answer awaited (it.wait) or come (it.landed: what tells
		-- one landing from the next, its instant noted as it is first drawn)
		local seen = tool.landed
		if it.landed then
			local id = it.ident .. ":" .. tostring(it.landed)
			if not (seen and seen.id == id) then
				seen = { id = id, at = GetTime() }
				tool.landed = seen
			end
		end
		row:SetHold(tool.hold and tool.hold.ident == it.ident and tool.hold or nil, it.wait, it.landed and seen.at or nil)
		row:SetInert(noStop(it))
		tool:CommandSurface(row, it, viewport)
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
	formScroll = CreateFrame("ScrollFrame", nil, body)
	local formContent = CreateFrame("Frame", nil, formScroll)
	formContent:SetSize(1, 1)
	formScroll:SetScrollChild(formContent)
	formScroll:SetClipsChildren(true)
	formScroll:EnableMouseWheel(true)
	formScroll:SetScript("OnMouseWheel", function(self, delta)
		self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - delta * 30)))
	end)
	formScroll:Hide()
	formList = S.List(formContent, function() end, function(it) open(it, formList:RowOf(it.ident)) end)
	formList.clickContext = function() return tool.formSubject end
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
		if last and last.kind == "command" and last.press then
			for _, verb in ipairs(self.verbs or {}) do
				if verb.press == last.press then
					local visible = {}
					for i = 1, #fields - 1 do visible[i] = fields[i] end
					fields = visible
					break
				end
			end
		end
		self.formSubject, self.formTitle, self.fields = subject, title, fields
		local at = formList:Pick(fields, self.formChosen, function(i) return not noStop(fields[i]) end)
		self.formChosen, self.formAt = at and fields[at].ident, at
		if not at then self.formFocus = nil end
		local width = math.max(1, self.detailWidth)
		formContent:SetWidth(width)
		formList.at, formList.h = formScroll:GetVerticalScroll(), body:GetHeight()
		formList:Lay(fields, 0, 0, nil, true, function(row, it, i)
			paintRow(row, it, i, self.formFocus and at, formScroll)
		end)
		formList:Through()
		local h = math.max(1, -formList.y + 8)
		formContent:SetHeight(h)
		local high = math.min(h, math.max(1, body:GetHeight() * 0.55))
		formScroll:ClearAllPoints()
		local foot = self.verbHeight or 0
		formScroll:SetPoint("BOTTOMLEFT", body, "BOTTOMRIGHT", -self.detailWidth, foot)
		formScroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, foot)
		self.formHeight = high + 6
		detail:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, foot + self.formHeight)
		formScroll:SetHeight(high)
		formScroll:Show()
		if self.formFocus and at then
			local top = formList.tops[at]
			local pos = formScroll:GetVerticalScroll()
			if -top.y < pos then formScroll:SetVerticalScroll(-top.y)
			elseif -top.y + top.h > pos + high then formScroll:SetVerticalScroll(-top.y + top.h - high) end
		end
		return high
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
	-- the chosen row, found outward from where the list last picked (a walk from the top read a long
	-- shelf's thousands at every draw at its end)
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
		local top = list.tops[i]
		if not top then return end
		local h, at = scroll:GetHeight(), scroll:GetVerticalScroll()
		local y0 = -top.y - (list.labelTops[i] and list.labelTops[i].h or 0)
		local y1 = -top.y + top.h
		if y0 < at then scroll:SetVerticalScroll(math.max(0, y0))
		elseif y1 > at + h then scroll:SetVerticalScroll(math.max(0, y1 - h)) end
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
			if not noStop(items[i]) then best = i break end
			i = i - step
		end
		i = to + step
		while not best and i >= 1 and i <= n do
			if not noStop(items[i]) then best = i end
			i = i + step
		end
		if best then
			if self.formFocus then
				self.formChosen = S.Ident(items, best)
			else
				self.chosen = S.Ident(items, best)
			end
			self:Draw()
		end
	end

	-- the header band's words: inside, the chevron, the trail's crumbs (Style.Trail: links back, folded as the
	-- Compendium's, WC.Nav.Fold), the title its last; the front, its title alone
	function header(place, reading)
		local names = trail()
		local n = #names
		local inside = n > 1
		back:SetShown(inside)
		-- the band's pictures (the indicators, the back chevron) stand on the band's middle, the words'
		-- capitals with them (Style.HeadLine); the house a page is about is the house indicator's
		-- picture (Market's), never a picture of the place's own
		local words, old
		if place.head then words, old = place.head(tool) end
		-- a read under way: its bar where the age stands (what it renews); the state stays
		if reading then old = nil end
		state:SetText(words or "")
		age:SetText(old or "")
		-- the page's verbs (ToolMouse.lua) at the band's right end, the state left of them
		local actionW = tool.headVerbsW or 0
		state:ClearAllPoints()
		state:SetPoint("RIGHT", head, "RIGHT", -(END + actionW), S.HeadLine(S.SIZE.row))
		local stateW = state:GetStringWidth()
		local taken = actionW + stateW + (stateW > 0 and 12 or 0)
		progress:ClearAllPoints()
		if reading then
			progress:SetPoint("RIGHT", head, "RIGHT", -(END + taken), 0)
			taken = taken + PROGRESS_W + 12
		end
		age:ClearAllPoints()
		age:SetPoint("RIGHT", head, "RIGHT", -(END + taken), S.HeadLine(S.SIZE.caption))
		taken = taken + (old and age:GetStringWidth() or 0)
		-- the shared service indicators first at the band's left end, identical on every tab;
		-- the back chevron, crumbs and title start after them
		local x = PAD + indicators:Draw()
		back:ClearAllPoints()
		back:SetPoint("LEFT", head, "LEFT", x - 6, 0)
		if inside then x = x + 24 end
		local room = head:GetWidth() - x - (taken + END + 18)
		-- the crumbs and the title are laid out when their words, their start or their room change, not at
		-- every draw (a cursor's move draws the page: folding the crumbs again each time cost a long
		-- shelf's cursor 1.7 ms of its 8)
		local key = tool:TrailWords(names) .. "\2" .. x .. "\2" .. room
		if key == tool.headKey then return end
		tool.headKey = key
		-- folded as the Compendium's (WC.Nav.Fold); no picture in the band on any page
		crumbs:Lay(WC.Nav.Fold(names, function(texts) return crumbs:Fits(texts, room) end), x, room)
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
		-- widths from the page's own, never a frame's anchors resolved later
		local w = p:GetWidth() - 2 * WELL_PAD
		local split = full and w or math.floor(w * SPLIT)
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

	-- the bar beside the rows only when they overflow
	function overflow()
		local place = tool:Top()
		local full = tool.layout == "full"
		local over = content:GetHeight() > scroll:GetHeight() + 1
		fade:SetShown(over)
		divider:SetShown(not full and not over)
		if barWell:IsShown() ~= over then
			barWell:SetShown(over)
			content:SetWidth(math.max(1, rows:GetWidth() - (over and WC.ScrollBar.ROOM or 0)))
			-- narrower rows may wrap taller: the content measured again, or the last row is cut off
			list:Lay(tool.items, 0, 0, place.indent, full, fillRow, tool.chevrons)
			if place.decorate then list:Through() end
			tool.rowsBottom = list.y
			content:SetHeight(math.max(1, -list.y + 8))
			if place.decorate then place.decorate(tool) end
		end
	end
	-- a long list laid on over the next frames: the content grows under the rows already laid
	list.onGrow = function(y)
		tool.rowsBottom = y
		content:SetHeight(math.max(1, -y + 8))
		overflow()
		viewed()
	end

	function tool:Draw()
		if not scroll:IsVisible() then return end
		-- a place that cannot be stood in now (place.closed(): the house or the mailbox left) is left, with
		-- every place over it, as circle leaves them (Pop draws the place come back to)
		for i = 2, self.nav:Depth() do
			local closed = self.nav:Entry(i).place.closed
			if closed and closed() then return self:PopTo(i - 1) end
		end
		self.drawn = true
		local place = self:Top()
		self.layout = place.layout or "split"
		local full = self.layout == "full"
		-- the header with the wait's bar in it, then the views at the well's top
		local waiting = showWait(place, true)
		-- the band keeps the bar's place while it shows its end
		local barred = waiting or progress:IsShown()
		local mouse = WC.Mouse()
		if mouse then self.formFocus = nil end
		local top = 0
		local views = place.views and place.views(self)
		chips:SetShown(views ~= nil)
		if views then
			top = top + chips:Set(views.chips, views.chosen, function(key) tool:View(key) end, views.reversed) + WELL_PAD
		end

		layoutBody(full, top)
		content:SetWidth(math.max(1, rows:GetWidth() - (barWell:IsShown() and WC.ScrollBar.ROOM or 0)))
		-- the rows as given: a draw's work is what it shows, never a walk of a long list's rows (typing over
		-- a whole read's 7,000 matches walked them twice a letter: 8.7 to 10.2 ms, 2026-12-09)
		local items = place.items(self) or {}
		self.items = items
		-- the controller's cursor: a place entered afresh opens on its first usable row with work behind
		-- it (a press, a door, or a choice the d-pad changes), else its first usable row; never a dim
		-- row. A row under the cursor that leaves or becomes dim passes it to the nearest usable row
		-- (a run of posts by hold); with none, chosen is nil and Blizzard's controller cursor stays
		-- safely on `scroll`. The mouse's selection is the thing clicked or nothing: one that leaves
		-- is no selection, nor is a door or command, so a named button never stands on a thing the
		-- player did not click (a cancelled auction's Cancel landed on the next one's).
		local function usable(i) return not noStop(items[i]) and not (mouse and pointerLit(items[i])) end
		local at
		if mouse then at = list:Keep(items, self.chosen, usable) else at = list:Pick(items, self.chosen, usable) end
		self.chosen = at and items[at].ident or nil
		-- a row being set keeps the d-pad only while it is the one chosen
		if self.editing and self.editing ~= (self.formFocus and self.formChosen or self.chosen) then self.editing = nil end
		self.chosenAt = at
		self.pageVerbs = place.verbs and place.verbs(self) or {}
		self.headVerbsW = self:HeadVerbs()
		local of = self.chevronsOf
		if not (of and of.items == items and of.n == #items) then
			local chevrons = false
			for _, it in ipairs(items) do if chevron(it) then chevrons = true break end end
			self.chevrons, self.chevronsOf = chevrons, { items = items, n = #items }
		end
		list.at, list.h = scroll:GetVerticalScroll(), scroll:GetHeight()
		local bottom = list:Lay(items, 0, 0, place.indent, full, fillRow, self.chevrons)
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
		self:ShowChart(false)
		self.linesTop = nil
		-- the reason for the chosen row: the cursor's; with the mouse, the door or command under the
		-- pointer, else the selected thing
		self.hovered = self:Pointed()
		local overAt = self.hovered and list:Find(items, self.hovered)
		local shown = overAt and items[overAt] or at and items[at] or nil
		-- its item: the row's, else the place's own; its lines read once, before the panel is laid
		local item = shown and shown.tip or place.tip and place.tip(self) or nil
		self.itemTip = self.layout ~= "full" and item or nil
		local tipLines = self.itemTip and S.ItemTip(self.itemTip)
		self.itemLines = tipLines and #tipLines > 0 and tipLines or nil
		self.hasForm, self.formHeight = nil, nil
		if shown then settled(shown) end
		self:BeginPanel(shown)
		if place.panel then place.panel(self, shown) else self:Lines({}) end
		if not self.hasForm then
			self.formFocus, self.formSubject, self.fields = nil, nil, nil
			formScroll:Hide()
		end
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
		open = function(it) return it.go and { words = it.go.title, fn = function() tool:Push(it.go) end } or nil end,
		draw = function() tool:Draw() end,
		later = function() C_Timer.After(0.2, function() if scroll:IsVisible() then tool:Draw() end end) end,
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
		WC.SetCursorAnchor(scroll, 10, spot)
	end
	WC.MarkIgnored(content)
	p:HookScript("OnShow", function()
		if p.host and p.host.setAnchor then p.host.setAnchor(10, spot) end
		tool:Draw()
	end)
	p:HookScript("OnSizeChanged", function() if tool.drawn then tool:Draw() end end)
	p:HookScript("OnHide", function()
		if not p:IsShown() and p.host and p.host.clearAnchor then p.host.clearAnchor() end
		tool:LetGo(nil)
		tool.armedTap = nil
		if tipRow() then GameTooltip:Hide() end
		local place = tool:Top()
		if place.hidden then place.hidden(tool) end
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
			local sq = it and it.square
			if sq then
				sq.fn(it)
				tool:Draw()
			end
		end,
		squareLabel = function()
			local it = tool:InputRow()
			local sq = it and it.square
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
					if not WC.Mouse() and scroll:IsVisible() and now and now.label == v.label and now.confirm == v.confirm and now.token == v.token and not now.disabled then
						now.run()
						tool:Draw()
					end
				end, hold = v.hold, secure = v.secure, noCombat = v.noCombat, off = function() return WC.CombatOff(v) or v.disabled end }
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
	-- What changes outside a press (the page's messages and events, a look answered) asks
	-- tool:Later(): one Draw at the start of the next frame however many asked (a scan's reading fired
	-- the house's events hundreds of times a frame, each a whole Draw: 6 to 8 s frames until the game
	-- stopped the script, 2026-12-04), in the frame's one budget (WC.First: the background's slice gets
	-- what the draw left). While the place shown has a bar, the bar alone follows it each frame, the
	-- rows untouched.
	local ticker = CreateFrame("Frame")
	local function drawLater() if scroll:IsVisible() then tool:Draw() end end
	local bus = WC.Module("ToolPage" .. name)
	local redrawMode
	for _, msg in ipairs(messages or {}) do
		if msg == "INPUT_MODE" then redrawMode = true else bus:On(msg, function() tool:Later() end) end
	end
	-- an item the game had not sent when it was shown (its name WC.ITEM_WAIT, "Retrieving item
	-- information" in its tooltip) shown again as it arrives (ItemNames' notice, once a frame): the
	-- place drawn again, the tooltip set again
	bus:On("ITEM_ARRIVED", function(ids)
		if not scroll:IsVisible() then return end
		local came
		for _, ok in pairs(ids) do came = came or ok end
		if not came then return end
		tool:Later()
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
		if not scroll:IsVisible() then return end
		if redrawMode then tool:Later() end
		for i, row in pairs(list.painted) do
			lampRow(row, row.entry, i, not tool.formFocus and tool.chosenAt)
			if row.entry.slots or row.entry.money or row.entry.number then row:Paint() end
		end
	end)
	for _, ev in ipairs(events or {}) do ticker:RegisterEvent(ev) end
	ticker:SetScript("OnEvent", function() tool:Later() end)
	ticker:SetScript("OnUpdate", function()
		if not scroll:IsVisible() then return end
		if not tool.wait then return end
		-- the wait over: the page drawn in the next frame's one budget (a draw here stacked on a slice),
		-- the bar standing until then
		if not showWait(tool:Top()) then return tool:Later() end
	end)
	function tool:Later() WC.First(drawLater) end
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
	local row = { kind = "field", key = key, name = name, right = opts.right or S.Money(have), inline = true }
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
		row.money = { copper = have, active = coin[1],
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
		if WC.CanType() then row.press = { words = "Type", fn = typeCoin } end
	else
		row.step, row.stepWords = opts.step, opts.stepWords
		row.press = { words = "Set", fn = function(it)
			-- the coin the sum is counted in: its largest
			coin[1] = have >= 10000 and 1 or have >= 100 and 2 or 3
			tool_:Edit(it.ident)
		end }
	end
	return row
end

-- A page that presses through WC.RowPressSurface without being a tool page (the agent's panel), named for
-- WCToolClick
function WC.RowOwner(name, owner) tools[name] = owner end
-- A mouse command is armed in the named row's secure PreClick and consumed once by its macro.
function WCToolClick(name)
	local tool = tools[name]
	local click = tool and tool.clicked
	if click then
		tool.clicked = nil
		if WC.Mouse() and not InCombatLockdown() then gatePress(click.label, click.run) end
	end
end
