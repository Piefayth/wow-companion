-- A tool's page (Auction's, Errands'): the window's grammar the tools share with the Compendium
-- (the trail, the back prompt that names where circle goes, cross in and circle out, square as "Guide
-- me there", headings as labels that are never stops, nothing that opens or closes, a wait that says how
-- far along it is). Its header is in the window's header band (p.host.head, Window.lua: at the
-- band's left the shared service indicators Style.HeadIndicators, then inside a place a back
-- chevron, the earlier crumbs small, the place's title large, no picture; at the band's right the
-- place's state, its age and picture before it), the body fills the window's well as the place draws it ("full":
-- rows across the whole page, what they say written under them; "split": the rows 55%, a thin vine, then
-- the picture and the reason for them 45%), and its keys are said by the window's one legend
-- (pad.prompts). The scroll bar shows only when the rows overflow. tools/test_auction_counter.py and
-- test_errands_route.py hold every text to its room at the window's three sizes. A place's rows are whole however many
-- (a shelf of thousands): laid as numbers, frames only for those in view (Style.List).
-- The page is one stop for Blizzard's cursor (held there, WC.HoldCursor, so it never wanders up onto
-- the window's tabs) and walks its own: d-pad up and down along the rows, left and right the row's own
-- sideways value (Sell's price), cross the row's one thing, circle out. One cursor: the chosen row is
-- the one every press reads; a row that leaves gives the choice to the row now at its place
-- (Style.List:Pick), so a press never acts on a row other than the one lit. With the mouse the page
-- is ToolMouse.lua's contract: a click selects a thing or goes through a door, the panel follows the
-- selection, the selected thing's verbs are named buttons at the panel's foot and the page's in the
-- header band: no click on a row spends, posts, cancels or buys.
--
-- WC.ToolPage(p, home, name, messages, events) -> tool. p: the tab's page; home: the bottom place; name:
-- the tab's (its secure button, WCToolCross<name>, for presses the game takes only from a hardware
-- press: posting, bidding, cancelling, buying; its macro is /run WCToolPress("<name>")); messages: the
-- bus messages its data's owners send as it changes (ERRANDS_CHANGED, AH_BUY...), events: the game's
-- events that change it (OWNED_AUCTIONS_UPDATED...). Every one of them draws the place shown again in
-- the next frame, however many came (tool:Later), so what a page shows never waits for it to be left.
-- A place: { id, title (its crumb and its title), items = fn(tool) -> { item, ... }, layout ("full" or
-- "split", the default), panel = fn(tool, item) (the reason: tool:Lines, tool.chart, a picture of its
-- own above tool.linesTop), head = fn(tool) -> the band's right words, an age (Small, left of them), a picture (between them: a house's banner), icon = fn(tool) -> icon, atlas
-- (the resting slab's, when the place has no rows), progress = fn(tool) -> done, total, words, stage, stages (a bar
-- in the band, left of the state, while something the place waits on is read; nil once nothing is: see tool.wait),
-- enter = fn(tool)
-- (pushed), leave = fn(tool) (popped or left), tip = fn(tool) -> the place's own item (a link, or
-- "item:<id>": the page of one item, whose rows are its values; shown as a row's tip is, under the
-- panel's lines, while the row shown has none of its own), views = fn(tool) -> { chips = { { key, name, dim } }, reversed (the
-- chosen chip marked: the list turned round),
-- chosen, pick = fn(key) } (a list's ways of reading it, Style.Chips along the well's top: left and
-- right step them where the row has no sideways value of its own), empty = words when it has no rows, clear = fn(tool) ->
-- { words, fn } (circle clears something of the place's first: Buying's search words) }. A place may also
-- have indent (room left of the rows: a spine) and decorate = fn(tool) (its own drawing over the rows,
-- after they are laid: list.tops, list.labelTops; undecorate = fn(tool) when another place is shown),
-- verbs = fn(tool) -> { verb, ... } (its own buttons in the header band with the mouse: ToolMouse.lua),
-- commands = fn(tool) -> { item, ... } (the rows that are the page's commands, the Counter's Scan: the
-- controller's are among its items, the mouse's buttons in the header band, never in its items),
-- and closed = fn() -> whether it cannot be stood in now (its service left: the page goes back under it).
-- An item: { key, name, detail, right, icon, atlas (icon is an atlas), label (a run's label over it),
-- dim, tip (an item's link, or "item:<id>": while the row is lit (with the mouse, on a page with no panel, hovered), the item as the game shows
-- it, Style.ItemTip's block, under the panel's lines in what they and the chart leave, scrolled within
-- its own area when longer (tool:Lines); on a place with no panel (layout "full") the
-- game's own tooltip beside the window),
-- inline (its detail on its name's line), slab (a slab, Style.lua's row:SetSlab: a plan and its
-- route), bar (a share: a bar behind it), mark (a colour: a bar
-- down its left), field (a box to type in: true, or "search" with the magnifier), area (the field several
-- lines tall, Style.AREA_LINES: typed with WC.ToolType's area box), go = place (cross pushes it; a chevron at its right),
-- press = { words, fn, secure, macro (the press is that macro's text: an errand step's own button),
-- before (fn(item), run as the secure button is clicked, just before its macro: an errand naming itself),
-- expect (what a held press will do, a value: a bid's sum; the release does nothing when the row's
-- press no longer says the same), hold (seconds the press must be held, a fn's or a macro's: it acts on the release, its row charging
-- meanwhile and snapping to gold when it may be let go (Style.Charge), the legend's glyph
-- Blizzard's press-and-hold ring filling meanwhile; let go early, nothing; with the mouse one click on its named button),
-- ready (fn() -> whether what a hold acts on takes it now: held its time, it may be let go only once
-- it does; Sell's post waits so on the house's throttle, under a second, where a row that followed
-- the throttle would blink) },
-- cant (a word: the row's press cannot act now. The one rule of every tool page, the player's,
-- 2026-12-06, "dim means can't act now", the same everywhere: a row that cannot act and does not
-- open a place to read (`go`) is dim whole-row (Style.lua: disabled look in GRAY_FONT_COLOR), has
-- no press, is not a cursor stop (up/down skip it, and a row that becomes dim moves the cursor to
-- the nearest usable row; a page with no usable row keeps Blizzard's cursor on `scroll`, shown at
-- every place), and with the mouse has no hover light and no press. A door or row that still opens
-- something to read (`go`) is usable (a stop, not dim), even when its service is away; so, with the
-- mouse, is a thing (ToolMouse.lua), whose selection opens its panel to read. The row
-- keeps its own value: the word at its right would take Sell's and Posts' prices away from the
-- house and turn every value on a page to "Busy" for the moment a purchase is out. The page asks
-- the press's own question for the word (WC.Trade.CanBuy, WC.Mail.CanTake...), the one the press
-- asks first, so the row and the press cannot disagree. A dim row never presses, nor one whose own
-- press is out (wait); a row that can act is never dim. A press that is a macro cannot act in a
-- fight, which the page says itself: "Fight". A row with a state is the exception, below), state =
-- { words, tone, count, away } (a thing with a state, Style.StateRow's row: an errand. The player,
-- 2026-12-09: "the EXECUTION of errands should grey but the ERRAND ITSELF should basically never": it is
-- always a stop and never dim, whatever its state; its cant greys its press alone, the word the legend
-- and the mouse's disabled button say), hint (a field's words are its hint: nothing typed yet), late (fn(item), called once, as the
-- row is first drawn or first read for a key: sets what is costly to know of it, its press, cant and
-- wait, so a list of a hundred rows asks only for those it shows),
-- wait (the press's answer has not come: a glint along the row), landed (it has come: what tells this
-- landing from the last, a time; one flash), both the page's to say while it knows them,
-- slots = { items, active, onCell } (its value a grid of item slots, Style.SlotGrid, in place of its words),
-- grid = fn(dx, dy) -> moved (the d-pad's four ways walk the row's own stops first: its slots; false
-- at an edge, and the rows take the move), square = { words, fn }, step = fn(dir) (left and right), stepWords,
-- menu = { { name, fn, hold (seconds: the controller holds it; the mouse confirms it by name), page (the
-- page's, not the row's: never one of the row's verbs with the mouse, its place's verbs name it) }, ... }, thing (a thing the mouse selects to
-- read; with go, go is its inside: Open), and with the mouse alone: click = fn(item) (a form's control: its
-- click sets a value of the form, Sell's comparison price), choices = { names, chosen, pick = fn(i) } (a
-- value chosen from a dropdown at the row: Sell's length),
-- more = { words, fn } (triangle: the row's own second thing, a row whose cross
-- is taken: Sell's row posts, its Sell page is its more), number = { text, onClick, onWheel } (its
-- value a number in a field cell, Style.NumberField, before its right word), money = { copper, active, onCell,
-- onWheel } (its value as a money field, Style.MoneyField, while it is being set), edit = { move =
-- fn(dx, dy), leftRight, upDown (the legend's words) } (a row with more than one value to set: while
-- tool.editing is its key, set by tool:Edit(key) from its press, all four ways of the d-pad are
-- its own and circle is done) }.
-- tool.indicators: the shared header indicators (Style.HeadIndicators) at the band's left end.
-- tool.PressOf(item) -> its press while it can act (the one every key reads), tool.CantOf(item) -> why it cannot, in a word.
-- tool:Push(place), tool:Pop(), tool:Draw() (again after anything it shows changed), tool:Chosen(),
-- tool:Linked(came, place) a link from another tab: place pushed with that tab's place beneath it,
-- tool:Top() the place shown, tool:TrailWords() the stack's titles joined, tool:Lines(lines) the
-- reason's lines (a table's line `wrap`: words that wrap, with nothing beside them; a plain line's `wrap` false: one line, cut): { cols (a table: { { title, side ("left": set from the table's left), dim }, ... }, a line's `cells` its values by column (a cell may be { words, colour }), a head's `cols` naming them on a line under it, every line one line), striped (a table: every other line of a run banded, Style.Band; a line's own `band` says for it, its `rule` puts a hairline over it,; a counted line's value is a third column), { text, value, count, kind, icon, bar, lit, mark } } (kind "head" a run's label, "title" the
-- Body face in gold, "dim" a caption, "good"/"bad" coloured; value in a column at the block's right; count
-- a ladder's line: its price, its count in a column, its bar on a track), from tool.linesTop down in the
-- picture column (under a picture of the panel's own, Errands' route); tool.chart (WC.Chart at the picture
-- column's top, over the lines, as tall as they and the item leave; tool:ShowChart(on)).
local S = WC.Style
local gatePress = WC.Press -- Core's gate, taken at load (Engine.lua)
local PROGRESS = 18 -- the bar's height, in the header band at its right end
local PROGRESS_W = 240 -- its width there
local PAD, END = S.HEAD_PAD, S.HEAD_END -- the header's title from the band's left end, its state from the right
local SPLIT = 0.55 -- the rows' share of a split page
local CHART_LEAST = 110 -- the least a panel's chart is worth drawing at
local LINE_PITCH = 24 -- a panel's line and the room under it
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
	if it.press and it.press.macro and InCombatLockdown() then return "Fight" end
end
-- a row's press, while it can act: the one every key, prompt and click reads
local function pressOf(it)
	settled(it)
	if it.dim or it.wait or cantOf(it) then return nil end
	return it.press
end
-- whether a row is drawn dim (cannot act now, the player's rule): explicitly dim, or its press
-- cannot act and it does not open a place to read
local function cannotAct(it)
	if not it then return false end
	-- a thing with a state (an errand) is always selectable and never dim: only its verb greys
	if it.state then return false end
	if it.dim then return true end
	if cantOf(it) == nil then return false end
	return it.go == nil
end
-- whether a row is no stop: dim, except a thing, read whether or not its press can act now, with the
-- mouse and the controller alike (drawn dim all the same; its verb or the legend says why not; the
-- player, 2026-12-08: greyed in the inbox says you can't take it, "but you could see what was there")
local function isDim(it)
	if it and it.thing and not it.dim then return false end
	return cannotAct(it)
end
local held = S.Held -- a hold held its time, what it acts on ready
-- seconds cross is held for a press that spends or undoes at the house: a buy, an errand's buy, a
-- cancel (the player: the cancel 2026-12-05, every buy 2026-12-06: never a tap)
WC.HOLD = 0.8

-- a line of the reason: its words at the left, its value in a column, a lit wash; a ladder's line
-- (count): its price, its count in a column of its own, then its bar on a track of its own
local LIGHT = S.HEAD_IND_SIZE -- a place's picture in the header band (house banner)
local COL_GAP, TABLE_PAD = 18, 8 -- a table's columns apart; its words in from its container's edge
-- A table with columns has more air than a panel's plain lines (at their pitch its rows read
-- "a little cramped", the player's first look, 2026-12-06): TABLE_AIR over and under a row's words
-- (its band that tall), and TABLE_GAP of room over a line with a rule (a header after the first, a
-- total), the rule in the middle of it.
local TABLE_AIR, TABLE_GAP = 5, 10
local TABLE_PITCH = 16 + 2 * TABLE_AIR + 2
local function lineParts(parent)
	local f = { left = S.Font(parent, S.FONT.row), right = S.Font(parent, S.FONT.row) }
	f.left:SetJustifyH("LEFT")
	f.right:SetJustifyH("RIGHT")
	f.bar = parent:CreateTexture(nil, "BACKGROUND", nil, 3)
	f.bar:SetColorTexture(1, 1, 1, 1)
	f.wash = parent:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.wash:SetColorTexture(1, 1, 1, 1)
	f.stripe = S.Band(parent)
	f.sum = S.Font(parent, S.FONT.row)
	f.sum:SetJustifyH("RIGHT")
	f.cells = {} -- a table line's cells, made as a table asks for them
	f.rule = S.Hairline(parent, "BACKGROUND", 2)
	f.rule:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
	f.mark = parent:CreateTexture(nil, "ARTWORK")
	f.mark:SetColorTexture(1, 1, 1, 1)
	f.mark:SetWidth(2)
	f.icon = parent:CreateTexture(nil, "ARTWORK")
	f.owner = parent
	f.vine = WC.ChildFrame("Frame", parent, true)
	f.vine:SetHeight(16)
	S.VineLine(f.vine, "Thin", false, true, true)
	return f
end
local LINE_PARTS = { "left", "right", "sum", "bar", "wash", "stripe", "mark", "vine", "rule" }
local function hideLine(f)
	for _, k in ipairs(LINE_PARTS) do f[k]:Hide() end
	for _, c in pairs(f.cells) do c:Hide() end -- a line makes only the cells it has: the list has gaps
	S.Icon(f.owner, f.icon)
end

function WC.ToolPage(p, home, name, messages, events)
	local tool = { nav = WC.Nav.New(home), name = name, items = {}, PressOf = pressOf, CantOf = cantOf, IsDim = isDim }
	tools[name] = tool
	local BX, BY = S.BLEED_X, S.BLEED_Y

	-- the ground: one stone
	S.PageRock(p)
	local stone = S.Well(p, "claude", nil, false, { "Top" })
	stone:SetPoint("TOPLEFT", -BX, BY)
	stone:SetPoint("BOTTOMRIGHT", BX, -BY)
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
	local crumbs = S.Trail(head, function(c) if c.at then tool:PopTo(c.at) end end)
	local state = S.Font(head, S.FONT.row)
	state:SetJustifyH("RIGHT")
	state:SetPoint("RIGHT", head, "RIGHT", -END, S.HeadLine(S.SIZE.row))
	state:SetWordWrap(false)
	-- an age is Small wherever it stands (on a label, in the band): left of the state, on its baseline
	local age = S.Font(head, S.FONT.caption)
	age:SetJustifyH("RIGHT")
	age:SetWordWrap(false)
	local mark = head:CreateTexture(nil, "ARTWORK")
	local indicators = S.HeadIndicators(head, function() if tool.drawn then tool:Later() end end)
	tool.crumbs, tool.state, tool.age, tool.mark, tool.back, tool.indicators = crumbs, state, age, mark, back, indicators

	-- the well's first line: a list's views (place.views)
	local chips = S.Chips(p)
	tool.chips = chips
	chips:SetPoint("TOPLEFT")
	chips:SetPoint("TOPRIGHT")
	chips:Hide()
	-- a read's bar stands in the header band, left of the state (gold) and the picture (the house's
	-- banner), in place of the age it renews (the player, 2026-12-08: gold and banner stay shown),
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

	-- the picture column: an optional chart on top, then lines
	tool.chart = WC.Chart(detail)
	tool.chart:SetPoint("TOPLEFT", 0, 0)
	tool.chart:SetPoint("TOPRIGHT", -6, 0)
	tool.chart:Hide()
	local pool = {} -- the picture column's lines
	function tool:ShowChart(on) self.chart:SetShown(on and true or false) end
	local probe = S.Font(detail, S.FONT.row)
	local probeSmall = S.Font(detail, S.FONT.caption)
	probeSmall:Hide()
	local function wideSmall(text)
		probeSmall:SetText(text or "")
		return probeSmall:GetStringWidth()
	end
	local tableBoxes = {} -- a table's containers, one a run
	probe:Hide()
	local function wide(text)
		probe:SetText(text or "")
		return probe:GetStringWidth()
	end
	local layLines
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
		local width = self.detailWidth - 6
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
	function tool:LinesFit() return math.floor(detail:GetHeight() / LINE_PITCH) end
	-- the same for a table's rows, what a ruled line's room costs of one, and what a line with a
	-- picture is of one (its picture is taller than its words)
	function tool:TableFit()
		return detail:GetHeight() / TABLE_PITCH, TABLE_GAP / TABLE_PITCH, (20 + 2 * TABLE_AIR + 2) / TABLE_PITCH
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
			local whole = S.TipHeight(self.itemLines, self.detailWidth - 6)
			local gap = (#list > 0 or charted) and ITEM_GAP or 0
			high = math.min(whole, spare - gap)
			if high < S.TipLeast(self.itemLines, self.detailWidth - 6) then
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
	function layLines(self, list)
		local parent, x0 = detail, 0
		-- the lines hang from the pane's edges (its chart's)
		local width = tool.detailWidth - 6
		local y = self.linesTop or (self.chart:IsShown() and -(self.chart:GetHeight() + 12) or 0)
		local block = width
		-- a ladder's columns: the widest price, the widest count
		local priceW, countW = 0, 0
		for _, l in ipairs(list) do
			if l.count then priceW, countW = math.max(priceW, wide(l.text)), math.max(countW, wide(l.count)) end
		end
		local countEnd = x0 + 10 + priceW + 16 + countW
		-- a table (list.cols): each column as wide as its widest cell or its title, set from the
		-- block's right; a line's words take what is left of them
		-- A table (striped, or with columns) stands in a container, as a list's rows do (Style.lua's
		-- rule for lists and tables), its words in from the frame, its bands inside it.
		local cols = list.cols
		local tabled = cols ~= nil or list.striped == true
		local pad = tabled and TABLE_PAD or 0
		-- each column as wide as its widest cell or its title, its figures on its right edge: a
		-- column of the left side (units) set from the table's left, the others (money) from its
		-- right, so the two kinds of figure stand apart with the room between them
		local colEnd, nameEnd, wides = {}, nil, {}
		if cols then
			for j, c in ipairs(cols) do
				local w = wideSmall(c.title)
				for _, l in ipairs(list) do
					local said = l.cells and l.cells[j]
					if said then w = math.max(w, wide(type(said) == "table" and said[1] or said)) end
					-- a label's own titles for the lines under it (two tables in one panel)
					if type(l.cols) == "table" and l.cols[j] then w = math.max(w, wideSmall(l.cols[j])) end
				end
				wides[j] = w
			end
			local x = x0 + pad
			for j, c in ipairs(cols) do
				if c.side == "left" then
					colEnd[j] = x + wides[j]
					x = colEnd[j] + COL_GAP
				end
			end
			x = x0 + block - pad
			for j = #cols, 1, -1 do
				if cols[j].side ~= "left" then
					colEnd[j] = x
					x = x - wides[j] - COL_GAP
				end
			end
			nameEnd = x -- where a line's own words end when it has cells beside them
		end
		local function cell(f, j, said, y, c, small)
			local fs = f.cells[j]
			if not fs then
				fs = S.Font(parent, S.FONT.row)
				f.cells[j] = fs
			end
			fs:SetFontObject(small and S.FONT.caption or S.FONT.row)
			fs:ClearAllPoints()
			-- figures on their column's right edge; a column of words (align "left") on its left
			local left = cols[j].align == "left"
			fs:SetJustifyH(left and "LEFT" or "RIGHT")
			fs:SetPoint(left and "TOPLEFT" or "TOPRIGHT", parent, "TOPLEFT", left and colEnd[j] - wides[j] or colEnd[j],
				y - (small and S.Baseline(S.SIZE.row, S.SIZE.caption) or 0))
			fs:SetText(said)
			fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
			fs:Show()
		end
		local boxes, boxTop = 0, nil
		local function closeBox(bottom)
			if not boxTop then return end
			boxes = boxes + 1
			tableBoxes[boxes] = tableBoxes[boxes] or S.Container(parent)
			tableBoxes[boxes]:Set(x0, boxTop, block, boxTop - bottom)
			boxTop = nil
		end
		local nth = 0 -- the line's group's place in its run, for a striped table
		for i, l in ipairs(list) do
			local f = pool[i]
			if not f then
				f = lineParts(parent)
				pool[i] = f
			end
			hideLine(f)
			local kind = l.kind
			local h
			if kind == "head" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				-- a run's label: small gold capitals on a thin vine; the first level with the rows' first
				if i > 1 then y = y - 8 end
				f.left:SetFontObject(S.FONT.caps)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.left:SetWidth(0)
				f.left:SetText(l.text or "")
				f.left:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3])
				f.left:Show()
				-- a head's own value (an age) small at its right end, the vine between
				local said = l.value or ""
				f.right:SetFontObject(S.FONT.caption)
				f.right:ClearAllPoints()
				f.right:SetText(said)
				f.right:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				f.right:SetShown(said ~= "")
				-- beside its label with a vine between; where the pane has no room for that, under it
				-- (at Small "ON THE HOUSE" ran into its age)
				local under = said ~= "" and f.left:GetStringWidth() + f.right:GetStringWidth() + 40 > width
				f.right:SetPoint("RIGHT", parent, "TOPLEFT", x0 + width, y - 8 - (under and 18 or 0))
				f.vine:ClearAllPoints()
				f.vine:SetPoint("LEFT", f.left, "RIGHT", 8, 0)
				f.vine:SetPoint("RIGHT", parent, "LEFT", (said ~= "" and not under) and (x0 + width - f.right:GetStringWidth() - 8) or (x0 + width), 0)
				f.vine:Show()
				h = under and 34 or 16
				-- a table's label is followed by a line naming its columns, each title over its figures
				if cols and l.cols then
					for j, c in ipairs(cols) do cell(f, j, type(l.cols) == "table" and (l.cols[j] or "") or c.title, y - 20, S.CAPTION, true) end
					h = h + 20
				end
				if tabled then h = h + 6 end
			else
				-- a panel's heading ("title") is the Body face in gold: Title is the band's alone
				local font = kind == "dim" and S.FONT.caption or S.FONT.row
				f.left:SetFontObject(font)
				local lead = x0 + pad + (l.count and 10 or 0)
				local air = cols and TABLE_AIR or 3
				local ruled = l.rule or (cols and kind == "title")
				if ruled then y = y - TABLE_GAP end
				if tabled and not boxTop then boxTop = y + air + 3 end
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("CENTER", parent, "TOPLEFT", lead + 9, y - 9)
					S.Icon(parent, f.icon, l.icon, false, 18)
					lead = lead + 24
				end
				f.right:SetFontObject(S.FONT.row)
				f.right:ClearAllPoints()
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", l.count and countEnd or (x0 + block - pad), y)
				-- a counted line's own value past its columns, at the block's right
				if l.count and l.value then
					f.sum:ClearAllPoints()
					f.sum:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y)
					f.sum:SetText(l.value)
					f.sum:Show()
				end
				f.right:SetText(l.count or l.value or "")
				local rw = l.count and (x0 + block - lead - priceW - 2)
					or (l.value and l.value ~= "") and (f.right:GetStringWidth() + 14) or 0
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y)
				f.left:SetWidth(math.max(40, (l.cells and (l.text or "") ~= "") and (nameEnd - lead)
					or ((rw > 0 and block or width) - (lead - x0) - rw - pad)))
				-- a table's line is one line (a name wrapped beside its columns put every value after
				-- it on the wrong row) unless it asks to wrap (`wrap`: a mail's subject, its letter);
				-- every line elsewhere wraps
				local wraps = l.wrap ~= false and (not cols or l.wrap == true)
				f.left:SetWordWrap(wraps)
				f.left:SetMaxLines(wraps and 0 or 1)
				f.left:SetText(l.text or "")
				local c = kind == "bad" and { 1, 0.5, 0.42 } or kind == "good" and { 0.55, 0.92, 0.55 }
					or kind == "title" and S.GOLD or nil
				local v = (kind == "bad" or kind == "good") and c or S.PARCHMENT
				f.right:SetTextColor(v[1], v[2], v[3])
				f.sum:SetTextColor(v[1], v[2], v[3])
				if c then f.left:SetTextColor(c[1], c[2], c[3])
				elseif kind == "dim" then f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				else f.left:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3]) end
				f.left:Show()
				f.right:SetShown(rw > 0)
				-- a table line's cells: a column's figures in the row face, quieter where the column
				-- is `dim`; a cell given as { words, colour } in its own colour
				if l.cells then
					for j, c in ipairs(cols) do
						local said = l.cells[j]
						if type(said) == "table" then cell(f, j, said[1], y, said[2])
						elseif said then cell(f, j, said, y, c.dim and S.CAPTION or S.PARCHMENT) end
					end
				end
				h = math.max(l.icon and 20 or 16, f.left:GetStringHeight())
				local top, bottom = y + air, y - h - air
				-- a striped table's every other line is banded inside the container's frame; a line
				-- may say for itself (its `band`: a table whose rows stand under headers of their
				-- own bands each header's rows afresh); a total never: a rule over it, as over a
				-- line that asks one (`rule`: a header after the table's first)
				if kind ~= "title" then nth = nth + 1 end
				local banded = l.band
				if banded == nil then banded = list.striped == true and nth % 2 == 0 end
				if banded and kind ~= "title" then
					local hair = S.Snap(parent, S.HAIR)
					f.stripe:ClearAllPoints()
					f.stripe:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + hair, top)
					f.stripe:SetSize(block - 2 * hair, top - bottom)
					f.stripe:Show()
				end
				if ruled then
					f.rule:ClearAllPoints()
					f.rule:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + pad, top + TABLE_GAP / 2)
					f.rule:SetWidth(block - 2 * pad)
					f.rule:Fit()
					f.rule:Show()
				end
				if l.bar then
					f.bar:ClearAllPoints()
					f.bar:SetPoint("TOPLEFT", parent, "TOPLEFT", countEnd + 12, top - 3)
					f.bar:SetSize(math.max(2, (x0 + block - countEnd - 12) * math.min(1, l.bar)), top - bottom - 6)
					f.bar:SetVertexColor(S.VOLUME[1], S.VOLUME[2], S.VOLUME[3], 0.28)
					f.bar:Show()
				end
				if l.lit then
					f.wash:ClearAllPoints()
					f.wash:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, top)
					f.wash:SetSize(block, top - bottom)
					f.wash:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.16)
					f.wash:Show()
					f.left:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3])
				end
				if l.mark then
					f.mark:ClearAllPoints()
					f.mark:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, top)
					f.mark:SetHeight(top - bottom)
					f.mark:SetVertexColor(l.mark[1], l.mark[2], l.mark[3], 1)
					f.mark:Show()
				end
			end
			y = y - h - (kind == "title" and 12 or (cols and kind ~= "head") and (2 * TABLE_AIR + 2) or LINE_PITCH - 16)
		end
		closeBox(y + 2)
		for j = boxes + 1, #tableBoxes do tableBoxes[j]:Hide() end
		-- the lines the last lay used past this one's, hidden (the rest are already)
		for i = #list + 1, pool.used or #pool do hideLine(pool[i]) end
		pool.used = #list
		return y
	end

	-- With the mouse (ToolMouse.lua) a row is a field (its own control), a door (item.go, not a
	-- thing) or a thing; a click selects a thing, lit with the lamp while the pointer is anywhere, the
	-- row under the pointer only faintly (Style.RowHover: the lamp under the pointer read as a yellow
	-- hover, the player, 2026-12-08). A thing's inside (item.thing and item.go) is its Open, or a
	-- double-click; a page with no panel (layout "full") opens it on the click.
	local function isField(it)
		return (it.field or it.area or it.money or it.number or it.slots or it.choices or it.click) and true or false
	end
	local function isThing(it)
		if isDim(it) or isField(it) then return false end
		if it.go then return it.thing and tool.layout ~= "full" or false end
		return (it.thing or it.press or it.square or it.more or it.menu or it.wait or it.cant) and true or false
	end
	tool.IsThing = isThing
	local list
	local function choose(item)
		if isDim(item) then return end
		if WC.Mouse() then
			if not isThing(item) then return end
			-- each click a selection anew (tool.selection): a panel that holds what it was given at the
			-- click (a letter's envelope) takes it again
			tool.selection = (tool.selection or 0) + 1
		end
		tool.chosen = item.key
		tool:Draw()
	end
	local function open(item)
		if WC.Mouse() then
			if isThing(item) then return end
			if isField(item) then
				if item.click then
					item.click(item)
					return tool:Draw()
				end
				if item.choices then
					local c, page, key = item.choices, tool:Top(), item.key
					return MenuUtil.CreateContextMenu(list:RowOf(key), function(_, m)
						for j, words in ipairs(c.names) do
							m:CreateRadio(words, function() return c.chosen == j end, function()
								if tool:Top() == page and WC.Mouse() then
									c.pick(j)
									tool:Draw()
								end
							end)
						end
					end)
				end
				local press = pressOf(item)
				if press and press.fn and not (press.secure or press.hold or press.macro) then tool:Press(item) end
				return
			end
		end
		if item.go and not pressOf(item) then tool:Push(item.go) end
	end
	list = S.List(content, choose, open, function(item)
		if WC.Mouse() then return tool:VerbMenu(item, list:RowOf(item.key)) end
		WC.Send("PAGE_MENU")
	end)
	-- a double-click opens the thing its first click selected (never a door's: its first click already
	-- went in, and the second fell on a row of the place it opened)
	list.onDouble = function(item)
		if WC.Mouse() and item.key == tool.chosen and isThing(item) and item.go then tool:Push(item.go) end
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
		if WC.Mouse() and isThing(it) then return false end
		return it.go ~= nil and not pressOf(it) and not it.slab
	end
	-- a row that does something: a press, a place, a value to step, square's, triangle's, a menu; with
	-- the mouse a door, a field or a thing to select
	local function live(it)
		if it.state then return true end -- a thing with a state is always selected to manage it
		if WC.Mouse() then return it.go ~= nil or isField(it) or isThing(it) end
		return (pressOf(it) or it.go or it.step or it.edit or it.square or it.more or it.menu) ~= nil
	end
	-- A row's lamp: the controller's cursor, or the mouse's selection. A grid of slots or a field is
	-- lit by its own parts: no lamp, and no hover light either.
	local function lampRow(row, it, i)
		local dim = isDim(it)
		local field = (it.slots or it.money or it.number) and true or false
		row:SetChosen(not dim and not field and i == tool.chosenAt)
		-- the light as the row now stands, at every paint (cheap; a row made before a change of input
		-- is right at its next paint whatever told it)
		row.noHover = field
		S.HoverRefresh(row)
	end
	-- a row given the content of item i as it comes into view (Style.List paints only those)
	local function fillRow(row, it, i)
		settled(it)
		row:SetLines(it.name or "", it.detail)
		row:SetIcon(it.icon, it.atlas and true or nil, it.iconSize, it.tint)
		row:SetRight(it.right)
		row:SetState(it.state)
		row:SetMoney(it.money)
		row:SetNumber(it.number)
		row:SetChevron(chevron(it))
		row:SetField(it.field)
		row:SetArea(it.area)
		row:SetSlots(it.slots, i == tool.chosenAt)
		row:SetSlab(it.slab)
		row:SetBar(it.bar)
		local dim = cannotAct(it)
		-- the mark is the row's own (bought through, yours); the selection is lit, never marked
		row:SetMark(it.mark)
		-- (a thing the mouse selects is drawn dim while it cannot act now, and still takes its click)
		row:SetDim(dim, dim and not isDim(it))
		row:SetHint(it.hint)
		lampRow(row, it, i)
		-- the hold on it (Style.Charge), its answer awaited (it.wait) or come (it.landed: what tells
		-- one landing from the next, its instant noted as it is first drawn)
		local seen = tool.landed
		if it.landed then
			local id = it.key .. ":" .. tostring(it.landed)
			if not (seen and seen.id == id) then
				seen = { id = id, key = it.key, at = GetTime() }
				tool.landed = seen
			end
		end
		row:SetHold(tool.hold and tool.hold.key == it.key and tool.hold or nil, it.wait, it.landed and seen.at or nil)
		row:SetInert(isDim(it) or not live(it))
		tip(row)
		row.inline = it.inline
		if not row.tipHooked then
			row.tipHooked = true
			row:HookScript("OnEnter", tip)
			row:HookScript("OnLeave", function(r) if WC.Mouse() and GameTooltip:IsOwned(r) then GameTooltip:Hide() end end)
		end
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
		local row = tool.chosen and list:RowOf(tool.chosen)
		local on = row and row:IsShown() and row or nil
		local grid = on and on.slots
		if grid and grid:IsShown() and grid.active and grid.cells[grid.active] then on = grid.cells[grid.active] end
		local l, b, w, h = (on or scroll):GetRect()
		local sl, sb, sw, sh = scroll:GetRect()
		spot:ClearAllPoints()
		if not (on and l and sl) then return spot:SetAllPoints(scroll) end
		local x, y = l + w / 2, b + h / 2
		if x < sl or x > sl + sw or y < sb or y > sb + sh then return spot:SetAllPoints(scroll) end
		spot:SetPoint("BOTTOMLEFT", scroll, "BOTTOMLEFT", l - sl, b - sb)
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
	local function trail()
		local names = {}
		for i = 1, tool.nav:Depth() do names[i] = tool.nav:Entry(i).place.title end
		return names
	end
	function tool:TrailWords() return table.concat(trail(), "  >  ") end
	function tool:Push(place)
		self:LetGo(nil)
		local top = self.nav:Top()
		top.cursor = self.chosen
		if WC.Mouse() then top.scroll = scroll:GetVerticalScroll() end
		self.nav:Push(place)
		self.chosen, self.confirming = nil, nil
		list:Reset()
		if place.enter then place.enter(self) end
		self:Draw()
		if WC.Mouse() then scroll:SetVerticalScroll(0) end
	end
	-- back to the place at stack index i (an earlier crumb), each place out of the way left as Pop leaves
	-- it (its leave; a link's place from another tab goes back to that tab)
	function tool:PopTo(i)
		while self.nav:Depth() > i do
			if not self:Pop() then break end
		end
	end
	-- out one place; a place another tab linked from (place.foreign: WC.Companion.Open's from) is
	-- left for that tab: the link's back puts the player where they came from
	function tool:Pop()
		self:LetGo(nil)
		local top = self:Top()
		if not self.nav:Pop() then return false end
		if top.leave then top.leave(self) end
		local under = self:Top()
		if under.foreign then
			self.nav:Pop()
			if under.foreign.back then under.foreign.back() end
		end
		self.chosen, self.confirming = self.nav:Top().cursor, nil
		self:Draw()
		if WC.Mouse() then scroll:SetVerticalScroll(self.nav:Top().scroll or 0) end
		return true
	end
	-- a link from another tab: the place pushed with that tab's place beneath it, named in the trail
	-- and by circle
	function tool:Linked(came, place)
		self:Home()
		if came then
			self:Push({ id = "from:" .. tostring(came.key), title = came.trail and came.trail[#came.trail] or came.tab or "Back",
				foreign = came, items = function() return {} end })
		end
		self:Push(place)
	end
	-- a row with more than one value to set (item.edit) takes the d-pad until circle
	function tool:Edit(key)
		self.editing = key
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
		while self.nav:Depth() > 1 do self:Pop() end
	end
	-- the row's one thing: its press, else the place it goes into
	function tool:Press(item)
		item = item or self:Chosen()
		if not item then return end
		local press = pressOf(item)
		if press and press.fn then
			press.fn(item)
			C_Timer.After(0.2, function() if scroll:IsVisible() then tool:Draw() end end)
		elseif item.go then
			self:Push(item.go)
		end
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
		local n = #self.items
		if n == 0 or dy == 0 then return end
		local step = dy > 0 and 1 or -1
		local at = self.chosen ~= nil and list:Find(self.items, self.chosen) or nil
		-- the row dy on (the list's end at most), or the nearest usable one: back toward where the cursor
		-- was first, then on. Only the rows between are asked whether they can act (a jump to a long
		-- shelf's end asked every row on the way: 6.3 ms for 3.6)
		local from = at or (step > 0 and 0 or n + 1)
		local to = math.max(1, math.min(n, from + dy))
		local best
		local i = to
		while i ~= from and i >= 1 and i <= n do
			if not isDim(self.items[i]) then best = i break end
			i = i - step
		end
		i = to + step
		while not best and i >= 1 and i <= n do
			if not isDim(self.items[i]) then best = i end
			i = i + step
		end
		if best then
			self.chosen = self.items[best].key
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
		-- the band's pictures (the indicators, the back chevron, the place's picture) stand on the
		-- band's middle, the words' capitals with them (Style.HeadLine)
		local words, old, picture
		if place.head then words, old, picture = place.head(tool) end
		-- a read under way: its bar where the age stands (what it renews); the state and picture stay
		if reading then old = nil end
		state:SetText(words or "")
		age:SetText(old or "")
		-- the page's verbs (ToolMouse.lua) at the band's right end, the state left of them
		local actionW = tool.headVerbsW or 0
		state:ClearAllPoints()
		state:SetPoint("RIGHT", head, "RIGHT", -(END + actionW), S.HeadLine(S.SIZE.row))
		local stateW = state:GetStringWidth()
		local taken = actionW + stateW + (stateW > 0 and 12 or 0)
		-- the place's picture (a house's banner) left of the state, the age left of that
		mark:ClearAllPoints()
		mark:SetPoint("CENTER", head, "RIGHT", -(END + taken + LIGHT / 2), 0)
		S.Icon(head, mark, picture, false, LIGHT)
		if picture then taken = taken + LIGHT + 10 end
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
		local key = table.concat(names, "\1") .. "\2" .. x .. "\2" .. room
		if key == tool.headKey then return end
		tool.headKey = key
		-- folded as the Compendium's (WC.Nav.Fold); no picture in the band on any page
		crumbs:Lay(WC.Nav.Fold(names, function(texts) return crumbs:Fits(texts, room) end), x, room)
	end

	-- the page's keys for the window's legend (the controller's; the mouse's are ToolMouse.lua's verbs):
	-- cross and circle, then the d-pad's (square's and triangle's are the window's to say, from
	-- squareLabel and menu)
	local function prompts()
		local out, it, place = {}, tool:Chosen(), tool:Top()
		-- a hold held its time says so where its key is said (the player, live: "no indication on
		-- the charging row or input prompt that it's release time"): Release, lit; let go, its
		-- word again, dim, until the page's answer comes
		local h = tool.hold
		local mine = h and it and h.key == it.key
		local press = it and pressOf(it)
		if press and press.words then
			local full = press.hold and mine and not h.upAt and held(h, GetTime())
			out[#out + 1] = { "PAD1", full and S.RELEASE or press.words, press.hold and true or nil, lit = full or nil,
				rest = full and press.words or nil }
		elseif it and it.wait and mine and h.done and h.words then
			out[#out + 1] = { "PAD1", h.words, dim = true }
		elseif it and it.go then out[#out + 1] = { "PAD1", it.go.title }
		-- a press that cannot act now: why, where its word would stand (cant: no key, no button)
		elseif it and cantOf(it) then out[#out + 1] = { "PAD1", cantOf(it), dim = true, cant = true } end
		local under = tool.nav:Under()
		local clear = place.clear and place.clear(tool)
		if it and it.edit and tool.editing == it.key then
			out[#out + 1] = { "PAD2", "Done" }
			out[#out + 1] = { "DIRPADHORIZONTAL", it.edit.leftRight }
			out[#out + 1] = { "DIRPADVERTICAL", it.edit.upDown }
			return out
		end
		out[#out + 1] = { "PAD2", clear and clear.words or under and under.place.title or "Close" }
		if it and it.step then out[#out + 1] = { "DIRPADHORIZONTAL", it.stepWords or "Change" }
		elseif place.views then out[#out + 1] = { "DIRPADHORIZONTAL", "View" } end
		if it and it.more then out[#out + 1] = { "PAD4", it.more.words } end
		return out
	end
	tool.Prompts = prompts

	-- the body's columns, by the place's layout
	local function layoutBody(full, top)
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", 0, -top)
		body:SetPoint("BOTTOMRIGHT")
		-- widths from the page's own (the body spans it), never a frame's anchors resolved later
		local w = p:GetWidth()
		local split = full and w or math.floor(w * SPLIT)
		tool.detailWidth = full and 0 or (w - split - 24)
		rows:SetWidth(math.max(1, split))
		divider:ClearAllPoints()
		divider:SetPoint("TOP", body, "TOPLEFT", split + 8, 4)
		divider:SetPoint("BOTTOM", body, "BOTTOMLEFT", split + 8, -4)
		divider:SetShown(not full)
		detail:ClearAllPoints()
		detail:SetPoint("TOPLEFT", body, "TOPLEFT", split + 24, 0)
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
		header(place, barred)
		local top = 0
		local views = place.views and place.views(self)
		chips:SetShown(views ~= nil)
		if views then
			top = top + chips:Set(views.chips, views.chosen, function(key) tool:View(key) end, views.reversed) + 4
		end

		layoutBody(full, top + 6)
		content:SetWidth(math.max(1, rows:GetWidth() - (barWell:IsShown() and WC.ScrollBar.ROOM or 0)))
		-- the rows as given: a draw's work is what it shows, never a walk of a long list's rows (typing over
		-- a whole read's 7,000 matches walked them twice a letter: 8.7 to 10.2 ms, 2026-12-09)
		local items = place.items(self) or {}
		local mouse = WC.Mouse()
		local verbsW = self:HeadVerbs(place)
		if verbsW ~= (self.headVerbsW or 0) then
			self.headVerbsW = verbsW
			header(place, barred)
		end
		self.items = items
		-- a place entered afresh opens on its first usable row with work behind it (a press, a door,
		-- or a choice the d-pad changes), else its first usable row; never a dim row. A row under the
		-- cursor that becomes dim moves the cursor to the nearest usable row; with none, chosen is nil
		-- and Blizzard's controller cursor stays safely on `scroll`.
		local function usable(i) return not isDim(items[i]) end
		local at
		if mouse then
			-- the mouse's selection is the thing clicked, while it is there: never one picked for it,
			-- never its neighbour when it leaves (an action then acts on nothing, not on another row)
			local i = self.chosen ~= nil and list:Find(items, self.chosen)
			if i and isThing(items[i]) then at = i end
			if at then list.pickAt = at else self.chosen = nil end
		else
			-- the cursor starts on the first row that can act; a dim thing (a stop, to read) only when none can
			if self.chosen == nil and list.pickAt == nil then
				for i, it in ipairs(items) do
					if usable(i) and not cannotAct(it) and (pressOf(it) or it.go or it.step or it.edit or it.square) then
						self.chosen = it.key
						break
					end
				end
				-- none acts: the first stop not drawn dim, else the list's own first stop
				if self.chosen == nil then
					for i, it in ipairs(items) do
						if usable(i) and not cannotAct(it) then
							self.chosen = it.key
							break
						end
					end
				end
			end
			at = list:Pick(items, self.chosen, usable)
			self.chosen = at and items[at].key or nil
		end
		-- a row being set keeps the d-pad only while it is the one chosen
		if self.editing and self.editing ~= self.chosen then self.editing = nil end
		self.chosenAt = at
		-- whether any row has a chevron (every row's value then keeps its column): worked out as the rows
		-- change (a list other than the last, as Style.List's Lay tells one), the input mode or the layout,
		-- never at a draw (with the mouse a shelf's thousands of things have none, and every draw walked
		-- them all looking for one, 2026-12-09)
		local of = self.chevronsOf
		if not (of and of.items == items and of.n == #items and of.mouse == mouse and of.layout == self.layout) then
			local chevrons = false
			for _, it in ipairs(items) do if chevron(it) then chevrons = true break end end
			self.chevrons, self.chevronsOf = chevrons, { items = items, n = #items, mouse = mouse, layout = self.layout }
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
		-- the reason for the chosen row: the cursor's, or the mouse's selection
		local shown = at and items[at] or nil
		-- its item: the row's, else the place's own; its lines read once, before the panel is laid
		local item = shown and shown.tip or place.tip and place.tip(self) or nil
		self.itemTip = self.layout ~= "full" and item or nil
		local tipLines = self.itemTip and S.ItemTip(self.itemTip)
		self.itemLines = tipLines and #tipLines > 0 and tipLines or nil
		self:BeginPanel(shown)
		if place.panel then place.panel(self, shown) else self:Lines({}) end
		self:EndPanel()
		overflow()
		if at and not mouse then inView(at) end
		viewed()
	end

	-- the secure button cross presses for what the game takes only from a hardware press
	local button = "WCToolCross" .. name
	local b = CreateFrame("Button", button, UIParent, "SecureActionButtonTemplate")
	b:RegisterForClicks("AnyDown")
	b:SetAttribute("type", "macro")
	b:SetAttribute("macrotext", ("/run WCToolPress(%q)"):format(name))
	b:HookScript("PreClick", function()
		local it = tool:Chosen()
		local press = it and pressOf(it)
		if press and press.before then press.before(it) end
	end)
	-- and the one for a press that must be held (press.hold, seconds: Posts' cancel, every buy). The game takes
	-- such a call only inside a hardware event, and a hold has two: the press and the release. So it
	-- acts on the release: with useOnKeyDown off the macro runs on the up edge alone (the offer's
	-- button, Offer.lua), the down edge only notes the time and starts the legend's ring (the bus's
	-- LEGEND_HOLD), and the release does the row's thing when the hold lasted, else nothing. A press
	-- that is a macro (an errand's own) is that macro on the release when the hold lasted, else the
	-- release's nothing: its text set as the release is clicked, before the click reads it (out of a
	-- fight: a macro's attribute is set only then).
	-- tool.hold is the one hold's record, { key, at, need } from its press, upAt and done from its
	-- release (done: it had lasted, on the row it began on): what its row draws (Style.Charge) and the
	-- legend's ring (the bus's LEGEND_HOLD: seconds at the press, nil at the release); ready, its
	-- press's own: what it acts on takes it now
	function tool:ShowHold()
		local h = self.hold
		local row = h and list:RowOf(h.key)
		if row then row:SetHold(h, row.entry.wait, nil) end
	end
	-- the hold let go on item it: true when it had lasted there, once (a release with no press, or a
	-- second one, is nothing)
	function tool:LetGo(it)
		local h = self.hold
		if not h or h.upAt then return false end
		h.upAt = GetTime()
		local p = it and pressOf(it)
		h.done = p ~= nil and it.key == h.key and p.hold == h.need and p.words == h.words
			and p.macro == h.macro and p.expect == h.expect and held(h, h.upAt)
		WC.Send("LEGEND_HOLD", nil)
		self:ShowHold()
		return h.done
	end
	-- a hold whose release never reaches its button is let go, not done, where it can no longer be
	-- finished: the place changed (Push, Pop), the page hidden, a fight begun (it stood "full" for
	-- good otherwise, its light running on)
	-- and what a fight changes of the rows (a macro's press) is drawn as it begins and ends
	local fights = CreateFrame("Frame")
	fights:RegisterEvent("PLAYER_REGEN_DISABLED")
	fights:RegisterEvent("PLAYER_REGEN_ENABLED")
	fights:SetScript("OnEvent", function(_, event)
		if event == "PLAYER_REGEN_DISABLED" then tool:LetGo(nil) end
		tool:Later()
	end)
	local holdButton = "WCToolHold" .. name
	local hb = CreateFrame("Button", holdButton, UIParent, "SecureActionButtonTemplate")
	local releaseText = ("/run WCToolRelease(%q)"):format(name)
	hb:SetAttribute("type", "macro")
	hb:SetAttribute("useOnKeyDown", false)
	hb:RegisterForClicks("AnyDown", "AnyUp")
	hb:SetAttribute("macrotext", releaseText)
	hb:SetScript("PreClick", function(self, _, down)
		local it = tool:Chosen()
		if down then
			-- a row that cannot act now begins no hold: nothing fills for nothing
			local press = it and pressOf(it)
			local need = press and press.hold
			tool.hold = need and { key = it.key, at = GetTime(), need = need, words = press.words, ready = press.ready, expect = press.expect, macro = press.macro } or nil
			if need then
				WC.Send("LEGEND_HOLD", need)
				tool:ShowHold()
			end
			if not InCombatLockdown() and self:GetAttribute("macrotext") ~= releaseText then self:SetAttribute("macrotext", releaseText) end
			return
		end
		local press = it and pressOf(it)
		local macro = press and press.macro
		if not macro then return end
		local lasted = tool:LetGo(it)
		if lasted and press.before then press.before(it) end
		self:SetAttribute("macrotext", lasted and macro or "")
	end)
	-- the release done, the button back to the release's text: never left armed with a row's macro
	hb:SetScript("PostClick", function(self)
		if not InCombatLockdown() and self:GetAttribute("macrotext") ~= releaseText then self:SetAttribute("macrotext", releaseText) end
	end)

	WC.MarkFocusable(scroll)
	WC.HoldCursor(scroll)
	WC.SetCursorAnchor(scroll, 10, spot)
	WC.MarkIgnored(content)
	p:HookScript("OnShow", function() tool:Draw() end)
	p:HookScript("OnSizeChanged", function() if tool.drawn then tool:Draw() end end)
	p:HookScript("OnHide", function()
		tool:LetGo(nil)
		if tipRow() then GameTooltip:Hide() end
		local place = tool:Top()
		if place.hidden then place.hidden(tool) end
	end)
	p.pad = {

		move = function(dx, dy)
			-- up is -1, down 1 (WindowKeys' move keys)
			local it = tool:Chosen()
			-- a row of slots walks its own first (item.grid: false at its edge, and the rows take over)
			if it and it.grid and it.grid(dx, dy) then return tool:Draw() end
			-- a row being set has all four ways until circle
			if it and it.edit and tool.editing == it.key then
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
		first = function() return scroll end,
		crossButton = function()
			local it = tool:Chosen()
			-- a press that must be held is the hold button's, whatever it does (a fn's or a macro's)
			local press = it and pressOf(it)
			if not (press and (press.secure or press.hold)) then return nil end
			if press.hold then return holdButton end
			-- the button's macro: the step's own, else the tab's press; set only out of a fight
			local text = press.macro or ("/run WCToolPress(%q)"):format(name)
			if b:GetAttribute("macrotext") ~= text then
				if InCombatLockdown() then return nil end
				b:SetAttribute("macrotext", text)
			end
			return button
		end,
		cross = function()
			local it = tool:Chosen()
			local press = it and pressOf(it)
			if it and not (press and (press.secure or press.hold)) then tool:Press(it) end
		end,
		square = function()
			local it = tool:Chosen()
			local sq = (it and it.square) or tool:Top().square
			if sq then
				sq.fn(it)
				tool:Draw()
			end
		end,
		squareLabel = function()
			local it = tool:Chosen()
			local sq = (it and it.square) or tool:Top().square
			return sq and sq.words or nil
		end,
		menu = function()
			local it = tool:Chosen()
			return it and it.menu or nil
		end,
		prompts = prompts,
	}
	-- circle: the place's own clearing first (place.clear(tool) -> { words, fn }: Buying's search
	-- words), else out while there is a place under this one; at the bottom, Blizzard's close
	local pad = p.pad
	setmetatable(pad, { __index = function(_, k)
		-- triangle: the chosen row's own second thing (more), while it has one
		if k == "triangle" then
			local it = tool:Chosen()
			return it and it.more and function() it.more.fn(it) end or nil
		end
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
		if tool.nav:Depth() > 1 then return function() tool:Pop() end end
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
	-- information" in its tooltip) shown again as it arrives (WC.Item's notice): the place drawn again,
	-- the tooltip set again
	bus:On("ITEM_ARRIVED", function(id, ok)
		if not (ok and scroll:IsVisible()) then return end
		tool:Later()
		local row = tipRow()
		if row and row.tipShown and tonumber(row.tipShown:match("item:(%d+)")) == id then
			row.tipShown = nil
			tip(row)
		end
	end)
	bus:On("INPUT_MODE", function()
		tool:LetGo(nil)
		if not scroll:IsVisible() then return end
		if redrawMode then tool:Later() end
		for i, row in pairs(list.painted) do
			lampRow(row, row.entry, i)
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

-- the hold button's release: the chosen row's thing when it was held its time, else nothing
function WCToolRelease(name)
	local tool = tools[name]
	if not tool then return end
	local it = tool:Chosen()
	local press = it and pressOf(it)
	-- LetGo checks the same identity and terms for a function as for a literal macro.
	if tool:LetGo(it) and press.hold then
		-- the player's press (Core's gate): what the row does acts only inside it
		gatePress("a row's press", press.fn, it)
		C_Timer.After(0.2, function() if tool.page.scroll:IsVisible() then tool:Draw() end end)
	end
end
-- the secure button's press: the chosen row's, on the tab named
function WCToolPress(name)
	local tool = tools[name]
	local it = tool and tool:Chosen()
	-- a press that must be held is the hold button's alone (WCToolRelease), never this one's
	local press = it and pressOf(it)
	if press and press.secure and press.fn and not press.hold then
		gatePress("a row's press", press.fn, it)
		C_Timer.After(0.2, function() if tool.page.scroll:IsVisible() then tool:Draw() end end)
	end
end
