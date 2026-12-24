-- the cursor rests: what was timed until now is due
local timed = {}
local function pause(_, fn) timed[#timed + 1] = fn end
C_Timer.After = pause
function RUN_SELECTION()
	local due = timed
	timed = {}
	for _, fn in ipairs(due) do fn() end
end
-- cross held on the chosen row for seconds, then let go: via pad.crossDown/crossUp
local function CROSS_DOWN()
	return PAGE.pad.crossDown()
end
local function CROSS_UP()
	local res = PAGE.pad.crossUp()
	if res and res.press then WC.Press(res.label, res.press) end
	if res and res.after then res.after() end
	return res
end
local function PRESS_KIND()
	local tool = WC.AuctionBuying.Tool()
	local it = tool and tool:InputRow()
	local p = it and WC.Row.Action(it)
	if not p then return nil end
	if p.hold then return "hold" end
	if p.secure or p.macro then return "secure" end
	return nil
end
function HOLD_CROSS(seconds)
	if CROSS_DOWN() ~= "armed" then return end
	BASE = BASE + seconds
	CROSS_UP()
end
TAB(PAGE)
local pad = PAGE.pad
local function show() for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end end
show()
local tool = WC.AuctionBuying.Tool()
-- the panel as tall as the window's Large size leaves it: every part of a panel has its room
tool.detail:SetHeight(560)
local out = {}
-- The one rule (ToolPage's cant + dim), held at every draw of every place this walk shows: a dim
-- row has no press, is never under the cursor or lit by the lamp, is inert to the mouse, and any
-- action row with cant and no `go` is dim; `scroll` stays shown as Blizzard's valid controller stop
out.rule = ""
local prodDraw = tool.Draw
local uniqueChecked = setmetatable({}, { __mode = "k" })
local function checkDrawRules(self)
	if not self.page.scroll:IsShown() then out.rule = out.rule .. self:Top().id .. ":scroll-hidden " end
	-- Two rows with the same key trap the cursor on the first. Check each list table once.
	if not uniqueChecked[self.items] then
		uniqueChecked[self.items] = true
		local keys = {}
		for _, it in ipairs(self.items) do
			if it.key ~= nil and keys[it.key] then out.rule = out.rule .. self:Top().id .. ":twice:" .. tostring(it.key) .. " " end
			if it.key ~= nil then keys[it.key] = true end
		end
	end
	for _, row in pairs(self.list.painted) do
		local it = row.entry
		if it and row.shown ~= false then
			local press, cant = WC.Row.Action(it), WC.Row.Cant(it)
			-- (with the mouse a thing is read whether or not it can act now: it is never dim for that)
			if it.dest and it.action and it.action.hold then
				out.rule = out.rule .. self:Top().id .. ":tap+hold:" .. tostring(it.key) .. " "
			end
			if (row.dim and press) or (cant and not it.dest and it.kind ~= "thing" and not row.dim)
				or (it.kind == "thing" and (row.dim or row.inert))
				or (row.dim and (self.chosen == it.key or row.chosen or row.lamp:IsShown() or not row.inert)) then
				out.rule = out.rule .. self:Top().id .. ":" .. tostring(it.key) .. " "
			end
		end
	end
end
do
	tool.Draw = function(self, ...)
		prodDraw(self, ...)
		checkDrawRules(self)
	end
end
local function rows()
	local t = {}
	for _, it in ipairs(tool.formFocus and tool.fields or tool.items) do t[#t + 1] = it.key end
	return table.concat(t, ",")
end
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
local function header() return tool:TrailWords() end
-- the Counter
out.counter = rows()
-- a chart's axis makes the room its widest label needs: prices in the thousands of gold widen the
-- gutter left of the plot (a label past its room ran out of the chart's frame)
do
	local chart = tool.chart
	chart:Plot({ { t = NOW - 7200, low = 131700000 }, { t = NOW - 3600, low = 99000000 }, { t = NOW - 60, low = 120000000 } }, nil, nil, 86400, NOW, false)
	out.gutter_wide = chart.gutter
	chart:Plot({ { t = NOW - 7200, low = 130 }, { t = NOW - 60, low = 90 } }, nil, nil, 86400, NOW, false)
	out.gutter_narrow = chart.gutter
end
-- every run's container is whole: inside the rows' content, its foot at its last row's foot (no row
-- across it), its four lines shown with a thickness
do
	local faults = {}
	local list = tool.list
	-- every entry laid and the whole list in view (the rest is laid on later frames)
	list:Through()
	list.lo = nil
	list:View(0, 2000)
	local shown = 0
	for _, box in ipairs(list.boxes or {}) do
		if box.stone.shown then
			shown = shown + 1
			local p = box.stone.points[1]
			local top, h = p[5], box.stone.h
			if -top < 0 or -top + h > -list.y then faults[#faults + 1] = "a container runs out of the rows laid" end
			for i = 1, 4 do
				local line = box.hair[i]
				if not line.shown or ((i <= 2 and line.h or line.w) or 0) <= 0 then faults[#faults + 1] = "a container's line " .. i .. " is not drawn" end
				-- a hairline is never snapped to the pixel grid (snapped, the game draws some not at all
				-- and some two pixels: wow-companion hairlines) and is one screen pixel thick
				if line.snapped ~= false or line.bias ~= 0 then faults[#faults + 1] = "a container's line " .. i .. " is snapped to the pixel grid" end
				if (i <= 2 and line.h or line.w) ~= WC.Style.Pixel(box.stone.parent) then faults[#faults + 1] = "a container's line " .. i .. " is not one pixel" end
			end
			local foot, ends = -top + h, false
			for _, row in pairs(list.painted) do
				local rp = row.points[1]
				local rt = -rp[#rp]
				if rt < foot and rt + row.h > foot then faults[#faults + 1] = "a row lies across a container's foot" end
				if rt + row.h == foot then ends = true end
			end
			if not ends then faults[#faults + 1] = "no row ends at a container's foot" end
		end
	end
	if shown ~= 2 then faults[#faults + 1] = "the Counter's two runs have " .. shown .. " containers" end
	-- the doors are buttons with a line under their name: none is banded (Style.Band)
	for i, row in pairs(list.painted) do
		if row.band.shown then faults[#faults + 1] = "door " .. i .. " is banded" end
	end
	out.containers = table.concat(faults, "; ")
end
local labels = {}
for _, it in ipairs(tool.items) do if it.label then labels[#labels + 1] = it.label end end
out.labels = table.concat(labels, ",")
out.held = HELD == tool.page.scroll
out.counter_back = prompt("PAD2")
-- the words shown on screen now, among those asked for (a label the draw's second Lay dropped is absent)
local function onScreen(...)
	local found = {}
	for _, want in ipairs({ ... }) do
		for _, r in ipairs(REGIONS) do
			if r.kind == "FontString" and r.text == want and r:IsVisible() then found[#found + 1] = want break end
		end
	end
	return table.concat(found, ",")
end
-- into Sell
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, p = 100, post = true, deposit = 2 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
tool:Draw()
pad.move(0, 1) -- down to Sell
out.selling_prompt = prompt("PAD1")
LOOK, NOLOOKS = nil, true
pad.crossDown()
out.sell_open_quiet = not LOOKING and not PRESS_KIND()
local function settleSell()
	for _ = 1, 3 do
		RUN_SELECTION()
		if not LOOK_ANSWER then return end
		LOOK_ANSWER()
		tool:Draw()
	end
	assert(not LOOK_ANSWER, "redrawing retriggered the selection")
end
LOOK = { id = 4234, full = true, rows = { {each=179,units=12}, {each=185,units=20}, {each=186,units=40} } }
settleSell()
NOLOOKS = nil
tool:Draw()
out.trail = header()
out.back = prompt("PAD2")
out.sell_rows = rows()
out.sell_labels_shown = onScreen("IN BAGS", "keep: worn")
out.sell_button = PRESS_KIND()
out.sell_words = prompt("PAD1")
-- a post is held, as a buy and a cancel are: a tap posts nothing
local p0 = #PRESSED
HOLD_CROSS(0.3)
out.post_tapped = #PRESSED - p0
HOLD_CROSS(1)
out.pressed1 = PRESSED[#PRESSED]
-- the price along the ladder: Heavy Leather at 185, others at 179, 185, 186: up is under 186, i.e. 185? the
-- place over 185 is 189? (the usual band's top 190): the next place up is 190 - no: under 186 is 185, the
-- asking 185 is that place; up from it is the band's top 190
pad.move(1, 0)
out.up = WC.AuctionAsking("4234")
pad.move(-1, 0)
pad.move(-1, 0)
out.down = WC.AuctionAsking("4234")
do
	local old, said = tool.Lines
	tool.Lines = function(self, lines) said = lines; return old(self, lines) end
	LOOK, NOLOOKS = nil, true
	tool.chosen = "sell:2318"; tool:Draw()
	out.sell_move_quiet = not LOOKING and not PRESS_KIND()
	RUN_SELECTION()
	assert(LOOKING == 2318)
	WC.AuctionAsking("4234", 184)
	tool.chosen = "sell:4234"; tool:Draw()
	assert(LOOKING == 2318 and not PRESS_KIND() and said[1].value == "not checked")
	for _, line in ipairs(said) do assert(not line.pick, "unread row leaked old listing") end
	LOOK_ANSWER(); tool:Draw()
	RUN_SELECTION()
	assert(LOOKING == 4234 and not PRESS_KIND())
	LOOK = {id=4234,full=true,rows={{each=213,units=4}}}
	settleSell()
	assert(said[1].value == "live" and said[3].text == "213c" and said[3].count == "x4")
	tool.Lines, LOOK, NOLOOKS = old, nil, nil
end
-- The next item takes the same slot even if it is still loading.
pad.move(0, 1)
RUN_SELECTION()
out.chosen_before = tool.chosen
do
	local soldTop = tool.list.tops[2].y
	table.remove(PLAN, 2)
	local nextItem = PLAN[2]
	PLAN[2] = { key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, checking = true }
	tool:Draw()
	assert(tool:InputRow().key == "sell:3820" and tool.list.tops[2].y == soldTop and not PRESS_KIND())
	PLAN[2] = nextItem
	tool:Draw()
	assert(tool.list.tops[2].y == soldTop)
end
out.chosen_after = tool.chosen
-- and it is the row lit, the only one, and a press is its own
local lit = {}
for _, r in pairs(tool.list.painted) do if r.chosen then lit[#lit + 1] = r.entry.key end end
out.lit_after = table.concat(lit, ",")
-- Hold back is in More. Cross on the held stock puts it back.
assert(not pad.squareLabel() and pad.menu()[2][1] == "Hold back")
pad.menu()[2][2]()
tool:Draw()
out.held_key = MARKS["3820"]
local heldRow
for _, it in ipairs(tool.items) do if it.key == "sell:3820" then heldRow = it end end
tool.chosen = "sell:3820"
tool:Draw()
out.held_button = PRESS_KIND()
local n = #PRESSED
pad.crossDown()
out.held_posted = #PRESSED ~= n
out.put_back = MARKS["3820"]
-- A post's states are the row's own (the press is a quiet one: nothing in chat). Only the row under
-- the cursor asks the house for its listings, and has no press until they are in
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "77", id = 77, link = "L77", name = "Odd Trinket", q = 1, deposit = 5, unpriced = true, why = "no price" },
	-- a gear version the read has none of (the bag's real link shape: one bonus, then a modifier)
	{ key = "9999:1003", id = 9999, link = "item:9999::::::::60:1484:::1:1003:1:28:7569:::::", name = "Bandit Cinch of the Owl",
		q = 1, unpriced = true, why = "no price" },
}
MARKS, ASK = {}, {}
local function rowOf(key) for _, it in ipairs(tool.formFocus and tool.fields or tool.items) do if it.key == key then return it end end end
NOLOOKS, ASKED_LOOKS = true, {}
-- this visit's posts: each named as a row to post is (its name, how many; its price at its right, or
-- refused); dim so the cursor never lands on it; hovering it with the mouse leaves the panel the selection's
WC.AuctionVisit = function() return { { link = "item:2318", q = 3, each = 40, ok = true }, { link = "item:4234", q = 1, each = 90, ok = false } } end
tool.chosen = "posted:1"
tool:Draw()
out.posted_skipped = tool.chosen ~= "posted:1" and tool.list:RowOf("posted:1").dim == true
out.posted = ("%s|%s|%s|%s"):format(rowOf("posted:1").name, tostring(rowOf("posted:1").detail), tostring(rowOf("posted:1").right ~= nil and rowOf("posted:1").right ~= "refused"), rowOf("posted:2").right)
do
	-- (nothing selected: a kind selected with the mouse asks the house for its listings)
	local wasMouse, chosen = WC.Mouse, tool.chosen
	WC.Mouse = function() return true end
	tool.chosen = nil
	tool:Draw()
	local shown = ITEM()
	HOVER = tool.list:RowOf("posted:1")
	tool:Draw()
	out.posted_item = ITEM() == shown
	HOVER = nil
	WC.Mouse, tool.chosen = wasMouse, chosen
	tool:Draw()
end
-- the item block laid again with other lines: nothing of the last lay stays (a right side made for a
-- line that had one, the next line none, stayed over the panel: the player's photo, 2026-12-06)
do
	local block = WC.Style.TipBlock(CreateFrame("Frame"))
	block:Set({ { left = "a", right = "r1" }, { left = "b" }, { left = "c", right = "r3" } }, 0, 0, 300)
	block:Set({ { left = "a" }, { left = "b" } }, 0, 0, 300)
	local stale = {}
	for _, set in ipairs({ block.left, block.right }) do
		for _, fs in pairs(set) do if fs.shown and fs.text ~= "a" and fs.text ~= "b" then stale[#stale + 1] = fs.text end end
	end
	out.tip_relaid = #stale == 0 and "clean" or table.concat(stale, ",")
end
out.posted_floats = GameTooltip.shown and "shown" or "hidden"
WC.AuctionVisit = function() return {} end
-- the row's bag item a version (its exact item key): its look is that key's (the buy search of that
-- version), kept as its own
-- (the read the selection above asked comes in first: one look of ours out at a time)
RUN_SELECTION()
if LOOK_ANSWER then LOOK_ANSWER() end
ASKED_LOOKS = {}
PLAN[1].bag, PLAN[1].slot = 0, 1
KEYS = { ["0:1"] = { itemID = 4234, itemLevel = 0, itemSuffix = 7 } }
tool.chosen = "sell:4234"
tool:Draw()
RUN_SELECTION()
tool:Draw()
out.reading_right = rowOf("sell:4234").right .. "=" .. rowOf("sell:4234").detail
out.reading_button = PRESS_KIND()
out.reading_other = rowOf("sell:2318").right
out.reading_asked = table.concat(ASKED_LOOKS, ",")
-- its look read nothing (the house never answered): said, never asked again at each draw; Refresh asks
FAILED = { ["4234:7"] = { why = "LOOK 4234:7: the house did not answer in 5 s." } }
LOOKING = nil
local asked1 = #ASKED_LOOKS
tool:Draw()
tool:Draw()
out.failed_right = rowOf("sell:4234").right .. "=" .. rowOf("sell:4234").detail
out.failed_reasked = #ASKED_LOOKS - asked1
FAILED = nil
NOLOOKS = nil
tool:Draw()
out.ready_words = prompt("PAD1")
POSTING = { link = "L4234", state = "sent" }
tool:Draw()
out.posting_right, out.posting_button = rowOf("sell:4234").right, PRESS_KIND()
tool.chosen = "sell:2318"
tool:Draw()
RUN_SELECTION()
if LOOK_ANSWER then LOOK_ANSWER() end -- its own read, asked as it was selected
tool:Draw()
out.waiting_right, out.waiting_button = rowOf("sell:2318").right, WC.Row.Action(rowOf("sell:2318"))
out.waiting_says = WC.Row.Cant(rowOf("sell:2318"))
out.waiting_readable = not tool.list:RowOf("sell:2318").dim and WC.Row.IsStop(tool.list:RowOf("sell:2318").entry)
tool.chosen = "sell:4234"
POSTING = { link = "L4234", state = "warned" }
tool:Draw()
out.warned_right, out.warned_words, out.warned_button = rowOf("sell:4234").right, prompt("PAD1"), PRESS_KIND()
RUN_SELECTION()
if LOOK_ANSWER then LOOK_ANSWER() end -- the read its selection asked
POSTING, THROTTLED = nil, true
tool:Draw()
out.busy_right, out.busy_button = rowOf("sell:4234").right, PRESS_KIND()
THROTTLED = nil
-- Sell stops inspecting on hide. On return its panel must re-evaluate both
-- deadlines even when no message arrived and the chosen stock stayed put.
do
	local function revisit()
		for _, h in ipairs(PAGE.hooks.OnHide) do h(PAGE) end
		NOW = NOW + 1
		show()
	end
	REFUSAL = { item = "L4234", text = "The deposit is more than you have", at = NOW - 29 }
	POSTED = { link = "L4234", how = "failed", said = "Post failed", ended = NOW - 58 }
	tool:Draw()
	out.refusal_shown = onScreen(REFUSAL.text) == REFUSAL.text
	revisit()
	assert(onScreen(REFUSAL.text, POSTED.said) == POSTED.said)
	revisit()
	assert(onScreen(POSTED.said) == "")
	NOW, REFUSAL, POSTED = NOW - 2, nil, nil
end
-- triangle on a row: its Sell page, the post's own values each a row
tool:Draw()
out.more_words = pad.menu()[1][1]
pad.menu()[1][2]()
out.sell_trail = header()
out.sell_page = rows()
out.sell_page_item = ITEM()
-- an item sold a listing at a time has a Starting bid on its Sell page: none unless set; right sets it
-- to the buyout, left none again; set coin by coin it is never over the buyout
do
	local kept = PLAN
	PLAN = { { key = "g1", id = 9999, link = "cinch-owl", name = "Bandit Cinch of the Owl", q = 1, p = 500, post = true, commodity = false } }
	tool:Home()
	tool:Push(tool.items[2].dest.place)
	tool.chosen = "sell:g1"
	tool:Draw(); settleSell()
	pad.menu()[1][2]()
	local keys = {}
	for _, it in ipairs(tool.fields) do keys[#keys + 1] = it.key end
	local function bidRow() for _, it in ipairs(tool.fields) do if it.key == "bid" then return it end end end
	local said = { table.concat(keys, ","), bidRow().right }
	tool.formChosen = "bid"
	tool:Draw()
	pad.move(1, 0)
	said[#said + 1] = tostring(BIDS.g1) .. "=" .. bidRow().right
	pad.crossDown()
	pad.move(0, 1)
	local fewer = tostring(BIDS.g1)
	pad.move(0, -1)
	pad.move(0, -1)
	said[#said + 1] = fewer .. ">" .. tostring(BIDS.g1)
	pad.circle()
	pad.move(-1, 0)
	said[#said + 1] = tostring(BIDS.g1) .. "=" .. bidRow().right
	out.sell_bid = table.concat(said, "|")
	BIDS = {}
	PLAN = kept
	tool:Home()
	tool:Push(tool.items[2].dest.place)
	tool.chosen = "sell:4234"
	tool:Draw(); settleSell()
	pad.menu()[1][2]()
end
out.sell_first = tool.formChosen
pad.move(1, 0) -- the price, a place up the ladder
out.page_up = WC.AuctionAsking("4234")
-- the price set coin by coin: cross on Price makes its value the money field and the d-pad the row's
-- own (the price 1s 90c: the silver is chosen, its largest coin; up a silver more, right to the
-- copper, down a copper fewer); circle is done, never out of the page; then the row's keys are back
out.set_words = prompt("PAD1")
pad.crossDown()
out.edit_keys = ("%s|%s|%s"):format(tostring(prompt("PAD2")), tostring(prompt("DIRPADHORIZONTAL")), tostring(prompt("DIRPADVERTICAL")))
local function field() return rowOf("price").money end
out.edit_field = field() and ("%d,%d"):format(field().copper, field().active)
pad.move(0, -1)
pad.move(1, 0)
pad.move(0, 1)
out.coin_steps = WC.AuctionAsking("4234")
out.edit_stays = tool.formChosen
local depth2 = tool.nav:Depth()
pad.circle()
out.edit_done = (tool.editing == nil) and tool.nav:Depth() == depth2 and rowOf("price").money == nil
out.edit_back = prompt("PAD2")
tool.formChosen = "units"
tool:Draw()
pad.move(-1, 0)
pad.move(-1, 0)
out.page_units = UNITS["4234"]
out.page_units_right = rowOf("units").number.text .. " " .. rowOf("units").right
pad.move(0, 1) -- Length
pad.move(1, 0)
out.page_length = LASTS["4234"]
out.page_length_right = rowOf("length").right
RUN_SELECTION()
while LOOK_ANSWER do LOOK_ANSWER() tool:Draw() end
pad.move(0, 1) -- Post is available once the selected stock has a fresh read.
out.page_post_button = PRESS_KIND()
out.page_post_words = prompt("PAD1")
HOLD_CROSS(1)
out.page_pressed = PRESSED[#PRESSED]
-- a typed coin: in the money field cross is the box over the chosen coin's cell, its number that
-- coin's (the price 2s 89c here: 20 typed on the silver is 20s 89c, then left to the gold, 1 typed:
-- 1g 20s 89c; words that are no number change nothing)
SimpleControllerKeyboard = { Edit = function() end }
local after2 = C_Timer.After
C_Timer.After = function(_, fn) fn() end
local pb = _G.WowCompanionToolBox
local function typeCoin(text)
	pad.crossDown()
	pb:SetText(text)
	pb.scripts.OnTextChanged(pb)
	pb.scripts.OnEnterPressed(pb)
	tool:Draw()
end
tool.formChosen = "price"
tool:Draw()
pad.crossDown() -- Set
out.type_words = prompt("PAD1")
pad.crossDown()
out.type_shown = pb.shown
pb.scripts.OnEnterPressed(pb)
tool:Draw()
typeCoin("20")
pad.move(-1, 0)
typeCoin("1")
out.typed = WC.AuctionAsking("4234")
typeCoin("x5")
out.typed_bad = WC.AuctionAsking("4234")
pad.circle()
tool:Pop()
-- With no price, cross focuses the form.
out.unpriced_value = rowOf("sell:77").right
out.unpriced_plain = tostring(rowOf("sell:77").detail)
out.version_row = tostring(rowOf("sell:9999:1003").right)
-- its Sell page: Other versions, a level; each version a row, cross prices this one at its cheapest
do
	local depth = tool.nav:Depth()
	tool.chosen = "sell:9999:1003"
	tool:Draw()
	pad.crossDown()
	local t = {}
	for _, it in ipairs(tool.fields) do
		if it.key:match("^version:") then t[#t + 1] = tostring(it.name) .. "=" .. tostring(it.right) end
	end
	out.version_panel = table.concat(t, "|")
	tool.formChosen = "version:1002"
	tool:Draw()
	pad.crossDown()
	out.version_priced = WC.AuctionAsking("9999:1003")
	out.version_back = tool.formSubject
	pad.circle()
	while tool.nav:Depth() > depth do tool:Pop() end
	PLAN[#PLAN] = nil -- the version priced now: out of the rest of the walk
end
-- a gear version's ladder is that version's alone: its price is that version's, other versions' rungs
-- beside it read as its competition (the player, 2026-12-06: Celestial Crown of the Owl at 16g beside
-- 2g79s of other versions)
do
	PLAN[#PLAN + 1] = { key = "9999:1001", id = 9999, link = "item:9999::::::::60:1484:::1:1001:1:28:7569:::::",
		name = "Bandit Cinch of the Monkey", q = 1, p = 95, post = true, deposit = 2 }
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	tool.chosen = "sell:9999:1001"
	LOOK = { id=9999,full=true,rows={{each=95,units=1},{each=110,units=1}} }
	tool:Draw(); settleSell()
	LOOK = nil
	tool.Lines = real
	local t = {}
	for _, l in ipairs(said or {}) do if l.count and l.count ~= "yours" then t[#t + 1] = l.text .. l.count end end
	out.version_ladder = table.concat(t, ",")
	PLAN[#PLAN] = nil
end
tool.chosen = "sell:77"
tool:Draw(); settleSell()
out.unpriced_button = PRESS_KIND()
pad.crossDown()
out.unpriced_trail = header()
tool.formChosen = "post"
tool:Draw()
out.unpriced_post = PRESS_KIND()
tool.formChosen = "price"
tool:Draw()
pad.crossDown() -- Set: with no price, the copper is chosen
typeCoin("85")
pad.circle()
out.unpriced_typed = WC.AuctionAsking("77")
tool.formChosen = "post"
tool:Draw()
out.priced_post, out.priced_words = PRESS_KIND(), prompt("PAD1")
SimpleControllerKeyboard = nil
C_Timer.After = after2
-- the frame after: the draw the typing asked for is made
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
-- Sell opens on the last prices known. Resting on a row asks for that one alone, and its answer
-- moves nothing: the row keeps its place and height.
do
	local kept, keptAsk, keptUnits, keptMarks = PLAN, ASK, UNITS, MARKS
	ASK, UNITS, MARKS = {}, {}, {}
	while LOOK_ANSWER do LOOK_ANSWER() end
	PLAN = {
		{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
		{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 10, post = true, deposit = 6 },
		{ key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, p = 100, post = true, deposit = 2 },
	}
	NOLOOKS, ASKED_LOOKS, ANSWERED, FAILED = true, {}, {}, { [3820] = { why = "timeout" } }
	tool:Home()
	out.sell_door_unread = rowOf("selling").detail
	tool:Push(rowOf("selling").dest.place)
	local function positions()
		local slots = {}
		for i, it in ipairs(tool.items) do
			local top = tool.list.tops[i]
			slots[i] = it.key .. ":" .. top.y .. ":" .. top.h
		end
		return table.concat(slots, ",")
	end
	local function said(key) return rowOf(key).right .. "=" .. rowOf(key).detail end
	local function head() return (select(2, tool:Top().head())) end
	local function asked() return table.concat(ASKED_LOOKS, ",") end
	local before = positions()
	out.sell_unread_head = head()
	out.sell_unread_rows = said("sell:4234") .. "|" .. said("sell:2318") .. "|" .. said("sell:3820")
	out.sell_unread_press = tostring(PRESS_KIND()) .. "|" .. tostring(prompt("PAD1"))
	HOLD_CROSS(1)
	-- opened, and crossed to the last row: nothing asked
	pad.move(0, 1)
	pad.move(0, 1)
	pad.move(0, -2)
	out.sell_crossed = "asked:" .. asked()
	RUN_SELECTION()
	out.sell_rested = asked()
	tool:Draw()
	out.sell_reading = said("sell:4234") .. "|" .. head()
	assert(positions() == before)
	LOOK_ANSWER()
	tool:Draw()
	out.sell_live = said("sell:4234") .. "|" .. head() .. "|" .. tostring(PRESS_KIND())
	assert(positions() == before and tool.chosen == "sell:4234")
	-- the live price is kept while it is fresh; once it is not, resting asks again
	pad.move(0, 1)
	pad.move(0, -1)
	RUN_SELECTION()
	out.sell_kept = asked()
	ANSWERED = {}
	tool:Draw()
	out.sell_aged = said("sell:4234")
	RUN_SELECTION()
	out.sell_again = asked()
	LOOK_ANSWER()
	-- a price typed stays the player's while its row has no live one, and is not posted until it has
	ASK["2318"] = 77
	pad.move(0, 1)
	tool:Draw()
	out.sell_typed = said("sell:2318") .. "|" .. head() .. "|" .. tostring(PRESS_KIND())
	RUN_SELECTION()
	LOOK_ANSWER()
	tool:Draw()
	out.sell_typed_live = said("sell:2318") .. "|" .. tostring(PRESS_KIND())
	assert(positions() == before)
	-- a row that got no answer offers the retry, which does not wait for the cursor to rest
	pad.move(0, 1)
	out.sell_failed_prompt = prompt("PAD1")
	local n = #ASKED_LOOKS
	RUN_SELECTION()
	LOOK_ANSWER()
	tool:Draw()
	RUN_SELECTION()
	out.sell_failed_reasked = #ASKED_LOOKS - n
	FAILED = nil
	pad.crossDown()
	RUN_SELECTION()
	out.sell_failed_retried = tostring(LOOKING)
	if LOOK_ANSWER then LOOK_ANSWER() end
	NOLOOKS, ANSWERED, FAILED, PLAN, ASK, UNITS, MARKS = nil, nil, nil, kept, keptAsk, keptUnits, keptMarks
end
-- Finish the selected stock's house read before visiting Buy.
tool:Home()
while LOOK_ANSWER do LOOK_ANSWER() end
tool.chosen = "buying"
tool:Draw()
pad.crossDown()
out.buy_trail = header()
assert(rows() == "find,shelves,under,sold")
pad.move(1, 0)
assert(tool:Top().views().chosen == "recent")
pad.move(1, 0)
assert(tool:Top().views().chosen == "bought")
pad.move(1, 0)
assert(tool:Top().views().chosen == "browse")
out.front_labels_shown = onScreen("RECENT", "THE HOUSE")
out.front_first = tool.items[1] and tool.items[1].key
-- A commodity's Buy page: a buy panel. Its stops are Quantity and Buy; the ladder is information
-- beside them. Quantity steps with left and right and is typed with cross; Buy is one press, the
-- secure one, asking the house for that many with the sum the page showed (the model buys when the
-- quote is identical)
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 }, { each = 186, units = 40 } } }
local function shown(want)
	for _, r in ipairs(REGIONS) do
		if r.kind == "FontString" and r.text == want and r:IsVisible() then return true end
	end
	return false
end
-- An item's Buy page, as the Compendium's link opens it: its stock checked, then read
do
	local fresh = LOOK
	LOOK = nil
	tool:Push(WC.AuctionBuying.BuyPlace(4234))
	tool:Draw()
	assert(tool:Top().id == "buy:4234")
	local function pose()
		local field = tool.list:RowOf("units").number
		local pt = field.points[#field.points]
		assert(pt[1] == "RIGHT" and pt[3] == "RIGHT" and -pt[4] >= 15)
		return field, pt[4]
	end
	local field, offset = pose()
	assert(rowOf("units").detail == "Checking stock" and WC.Row.Cant(rowOf("buy")))
	LOOK = fresh
	ANSWER_ITEM(4234)
	tool:Draw()
	local ready, x = pose()
	assert(ready == field and x == offset and rowOf("units").detail == "72 available")
	pad.move(1, 0)
	assert(rowOf("units").number.text == "2" and not WC.Row.Cant(rowOf("buy")))
	LOOK = nil
	tool:Draw()
	assert(rowOf("units").number.text == "2" and WC.Row.Cant(rowOf("buy")))
	FAILED = {[4234]={why="no answer"}}
	ANSWER_ITEM(4234)
	tool:Draw()
	local failed, fx = pose()
	assert(failed == field and fx == offset and rowOf("units").detail == "Read failed" and WC.Row.Cant(rowOf("buy")))
	FAILED, LOOK = nil, fresh
	tool:Draw()
	pad.move(-1, 0)
end
out.ladder = rows()
out.buy_page_item = ITEM()
-- its ladder in a panel with fewer lines than rungs: the far ones one counted line
do
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	local high = tool.detail:GetHeight()
	tool:Draw()
	local whole = #said
	tool.detail:SetHeight(72)
	tool:Draw()
	out.buy_ladder_low = ("%s of %d: %s"):format(tostring(#said < whole), #said, tostring(said[#said].text))
	tool.detail:SetHeight(high)
	tool.Lines = real
	tool:Draw()
end
out.buy_first = tool.chosen
out.qty_stock = rowOf("units").detail
out.qty_number = rowOf("units").number.text
pad.move(1, 0)
pad.move(1, 0)
out.qty_stepped = rowOf("units").number.text
SimpleControllerKeyboard = { Edit = function() end }
local after3 = C_Timer.After
C_Timer.After = function(_, fn) fn() end
tool:Draw()
out.qty_words = prompt("PAD1")
pad.crossDown()
local qb = _G.WowCompanionToolBox
qb:SetText("32")
qb.scripts.OnTextChanged(qb)
qb.scripts.OnEnterPressed(qb)
tool:Draw()
out.qty_typed = rowOf("units").number.text
qb:SetText("9999")
SimpleControllerKeyboard = nil
C_Timer.After = after3
-- the ladder beside the rows: the rungs 32 reach lit (179 x12 and 185 x20), the third not
out.ladder_shown = table.concat({ tostring(shown("179c")), tostring(shown("x12")), tostring(shown("186c")) }, ",")
tool.chosen = "buy"
tool:Draw()
out.buy_sum = rowOf("buy").right
out.price_words = prompt("PAD1")
out.price_button = PRESS_KIND()
-- held, never a tap: a tap buys nothing, a hold its time buys on the release
local n0 = #PRESSED
HOLD_CROSS(0.3)
out.price_tapped = #PRESSED - n0
HOLD_CROSS(1)
out.pressed_price = PRESSED[#PRESSED]
-- a tap never does a held row's thing
local t0 = #PRESSED
HOLD_CROSS(0)
out.price_tap_press = #PRESSED - t0
-- the house asked more than was shown: the row's sum is the house's, with the seconds it is held;
-- cross still buys (the next press)
C_AuctionHouse.GetQuoteDurationRemaining = function() return 12 end
PENDING = { id = 4234, n = 32, state = "priced", total = 5920 }
tool:Draw()
out.held_right = rowOf("buy").right
out.buy_words = prompt("PAD1")
out.quoted_button = PRESS_KIND()
-- sent: no press until the house answers
PENDING = { id = 4234, n = 32, state = "sent", total = 5920 }
tool:Draw()
out.sent_right, out.sent_button = rowOf("buy").right, PRESS_KIND()
out.sent_cursor, out.sent_dim = tool.chosen, tool.list:RowOf("buy").dim
out.sent_prompt = (function()
	for _, p in ipairs(pad.prompts()) do
		if p[1] == "PAD1" then return p[2] .. (p.dim and " dim" or "") end
	end
end)()
out.sent_light = tostring((tool.list:RowOf("buy").charge:State(GetTime() + 1))) -- a second on: past the release's own beat
-- bought: the row says so for a moment
PENDING = nil
RECORD = { { ev = "bought", id = 4234, units = 32, total = 5920, at = NOW } }
tool:Draw()
out.bought_right, out.bought_button = rowOf("buy").right, PRESS_KIND()
-- the answer come: one flash, over within a second, the row saying so still
local landed = tool.list:RowOf("buy")
out.bought_light = tostring((landed.charge:State(GetTime() + 0.5))) .. (landed.charge:Draw(GetTime() + 0.5) and " moving" or " still") .. (landed.charge:Draw(GetTime() + 2) and " moving" or " still")
RECORD = nil
-- short of gold: the Buy row dim, no press
GOLD = 100
tool:Draw()
out.poor_dim, out.poor_button = tool.list:RowOf("buy").dim, PRESS_KIND()
GOLD = 100000
PENDING = { id = 4234, n = 32, state = "priced", total = 5920 }
tool:Pop()
assert(tool:Top().id == "buying")
PENDING = nil
out.cancelled = CANCELLED
-- an item that is not a commodity: its actual listings, each a row with what is its own; one press
-- buys the one chosen
AUCTION_TIME_LEFT3 = "Long"
LOOK = { id = 9999, commodity = false, full = true, rows = { { each = 95, units = 3, auctionID = 501, link = "cinch-monkey", left = 2, owner = "Grukk", owners = 2 },
	{ each = 110, units = 1, auctionID = 502, link = "cinch-bear", left = 2 } },
	bids = { { auctionID = 601, minBid = 50, bid = 45, units = 1, left = 2, link = "cinch-owl" } } }
tool:Push(WC.AuctionBuying.BuyPlace(9999))
assert(#tool.items==0, "cached auctions leaked on entry")
ANSWER_ITEM(9999); tool:Draw()
out.gear_rows = rows()
out.gear_tip = ITEM()
-- one name: the panel's item block names the item, no line of the panel names it again (a shelf's
-- row, a listing, a Bid page)
function NAMED_AGAIN()
	local real, twice = tool.Lines, "no"
	tool.Lines = function(self, lines)
		for _, l in ipairs(lines) do
			if self.itemTip and l.text and (l.text == self.itemTip or l.text == C_Item.GetItemInfo(self.itemTip)) then twice = l.text end
		end
		return real(self, lines)
	end
	tool:Draw()
	tool.Lines = real
	return ("%s %s"):format(ITEM() ~= "hidden" and "named" or "unnamed", twice)
end
out.listing_named = NAMED_AGAIN()
-- another panel laid after the item's (the doors', Scan's READS): nothing of the item block stays
-- shown over it (its right sides, made only for lines that have one, stayed: the player's photos,
-- 2026-12-06, "Cloth" over READS' counts and a fact's "23 h")
do
	local was = tool:Top()
	tool:Home()
	tool:Draw()
	local stale = {}
	for _, set in ipairs({ tool.itemBlock.left, tool.itemBlock.right }) do
		for _, fs in pairs(set) do if fs.shown then stale[#stale + 1] = fs.text end end
	end
	out.tip_left_behind = #stale == 0 and "clean" or table.concat(stale, ",")
	tool:Push(was)
	ANSWER_ITEM(9999)
	tool.chosen = "listing:501"
	tool:Draw()
end
out.bid_row = ("%s|%s"):format(rowOf("bid:601").name, tostring(rowOf("bid:601").label))
out.gear_row = ("%s|%s|%s"):format(rowOf("listing:501").name, tostring(rowOf("listing:501").detail), tostring(rowOf("listing:501").right))
out.gear_buy_words = prompt("PAD1")
out.gear_button = PRESS_KIND()
do
	local function reverse()
		for _, v in ipairs(pad.menu()) do if v[1] == "Reverse order" then return v[2]() end end
		error("missing Reverse order")
	end
	reverse()
	assert(rows() == "listing:502,listing:501,bid:601" and tool.chosen == "listing:501" and rowOf("bid:601").label == "BID ONLY")
	reverse()
end
local g0 = #PRESSED
HOLD_CROSS(0.3)
out.listing_tapped = #PRESSED - g0
HOLD_CROSS(1)
out.pressed_listing = PRESSED[#PRESSED]
-- An item that is neither gear nor a commodity (a bag), bought from its listings by a held press: the
-- page is its listings whatever look it holds. The purchase drops the look (Trade's Stale) and the
-- page reads the house again; meanwhile, and whenever a look has aged out, it showed the commodity's
-- Quantity and Buy (the player, 2026-12-06: "sends me to a different menu while I release, and the
-- buy executes"): what an item is was guessed from the look in hand, and with none, from its class
do
	local look0 = LOOK
	LOOK = { id = 8888, commodity = false, full = true, rows = { { each = 70, units = 1, auctionID = 801, link = "knapsack", left = 2, owner = "Gretatty", owners = 4 },
		{ each = 75, units = 1, auctionID = 802, link = "knapsack", left = 2 } }, bids = {} }
	tool:Push(WC.AuctionBuying.BuyPlace(8888))
	ANSWER_ITEM(8888); tool:Draw()
	local place, before = tool:Top(), rows()
	tool.chosen = "listing:801"
	tool:Draw()
	CROSS_DOWN()
	BASE = BASE + 1
	tool:Draw()
	local held = rows()
	CROSS_UP()
	-- the house's answer: bought, the look dropped, the page drawn again while the house is read anew
	LOOK = nil
	RECORD = { { ev = "bought", id = 8888, units = 1, total = 70, at = NOW, auction = 801 } }
	tool:Draw()
	out.bag_bought = ("%s, %s then %s, the same place %s, then %s %s"):format(before, held, tostring(PRESSED[#PRESSED]),
		tostring(tool:Top() == place), rows(), tostring(select(2, place.head())))
	RECORD = nil
	-- the new look in: its listings again
	LOOK = { id = 8888, commodity = false, full = true, rows = { { each = 75, units = 1, auctionID = 802, link = "knapsack", left = 2 } }, bids = {} }
	ANSWER_ITEM(8888); tool:Draw()
	out.bag_read_again = rows()
	-- A seller with several alike up, one row of the house's: a press buys one at the price of one, and the
	-- next look's row is bought again, whether the house kept the row's auction ID or gave it another
	LOOK = nil
	tool:Draw()
	for _, left in ipairs({ { 811, 3 }, { 811, 2 }, { 812, 1 } }) do
		local auction, units = left[1], left[2]
		LOOK = { id = 8888, commodity = false, full = true, rows = { { each = 70, units = units, auctionID = auction, link = "knapsack", left = 2, owner = "Gretatty" } }, bids = {} }
		ANSWER_ITEM(8888); tool:Draw()
		tool.chosen = "listing:" .. auction
		tool:Draw()
		assert(tostring(rowOf(tool.chosen).detail) == (units > 1 and "x" .. units .. "  Gretatty" or "Gretatty"))
		local presses = #PRESSED
		HOLD_CROSS(1)
		assert(#PRESSED == presses + 1 and PRESSED[#PRESSED] == ("listing %d 70"):format(auction), "one of several alike not bought")
		LOOK = nil
		RECORD = { { ev = "bought", id = 8888, units = 1, total = 70, at = NOW, auction = auction } }
		tool:Draw()
	end
	RECORD = nil
	LOOK = { id = 8888, commodity = false, full = true, rows = { { each = 75, units = 1, auctionID = 802, link = "knapsack", left = 2 } }, bids = {} }
	ANSWER_ITEM(8888); tool:Draw()
	-- Expiry under a hold removes listings and disarms the press.
	tool.chosen = "listing:802"
	tool:Draw()
	local n = #PRESSED
	CROSS_DOWN()
	LOOK = nil
	tool:Draw()
	BASE = BASE + 1
	CROSS_UP()
	out.bag_aged = ("%s, %d purchases"):format(rows(), #PRESSED - n)
	FAILED = { [8888] = { why = "no answer" } }
	ANSWER_ITEM(8888); tool:Draw()
	assert(place.empty == "No answer")
	out.bag_aged = out.bag_aged .. ", no answer: " .. rows()
	FAILED = nil
	-- An unknown classification never falls back to the scan.
	KIND[8888] = "unknown"
	tool:Draw()
	out.bag_unknown = rows()
	ANSWER_ITEM(8888)
	KIND[8888] = false
	LOOK = look0
	tool:Pop()
end
-- a bid: a bid-only auction's row opens its Bid page: the bid from the least the house takes, set coin
-- by coin; the bid held as a buy is; a tap bids nothing
do
	local depth = tool.nav:Depth()
	tool.chosen = "bid:601"
	tool:Draw()
	pad.crossDown()
	local keys = {}
	for _, it in ipairs(tool.fields) do keys[#keys + 1] = it.key .. "=" .. (it.kind == "command" and it.name or tostring(it.right)) end
	out.bid_page = keys and table.concat(keys, ",")
	out.bid_page_item = ITEM()
	out.bid_named = NAMED_AGAIN()
	tool.formChosen = "place"
	tool:Draw()
	out.bid_button = PRESS_KIND()
	local b0 = #PRESSED
	HOLD_CROSS(0.3)
	out.bid_tapped = #PRESSED - b0
	HOLD_CROSS(1)
	out.bid_pressed = PRESSED[#PRESSED]
	-- up one silver: 50c + 1s
	tool.formChosen = "amount"
	tool:Draw()
	pad.crossDown()
	pad.move(-1, 0) -- to the silver
	pad.move(0, -1) -- one more
	pad.circle()
	tool.formChosen = "place"
	tool:Draw()
	HOLD_CROSS(1)
	out.bid_raised = PRESSED[#PRESSED]
	-- the least bid risen under the hold (another's bid read while the key is held): the release does
	-- nothing, never a bid of a sum the row did not show as the hold began; held again, it bids that sum.
	-- And the hold waits on the house taking a message (its press's ready)
	do
		local n = #PRESSED
		CROSS_DOWN()
		local ready = tool.hold and tool.hold.ready ~= nil
		LOOK.bids[1].minBid = 900
		tool:Draw()
		BASE = BASE + 1
		CROSS_UP()
		local under = #PRESSED - n
		HOLD_CROSS(1)
		out.bid_under_hold = ("%d then %s, waits on the house %s"):format(under, tostring(PRESSED[#PRESSED]), tostring(ready))
		LOOK.bids[1].minBid = 50
		tool:Draw()
	end
	-- an auction this visit's search has not read (the look kept from before the house was shut, or a
	-- reload): no bid on it, the house read again first
	do
		local looks0 = #ASKED_LOOKS
		NOT_LISTED = true
		tool:Draw()
		local row
		for _, it in ipairs(tool.fields) do if it.key == "place" then row = it end end
		local n = #PRESSED
		HOLD_CROSS(1)
		out.bid_unread = ("%s, %d pressed, asked again %s"):format(tostring(WC.Row.Cant(row)), #PRESSED - n, tostring(#ASKED_LOOKS > looks0 or LOOKED_ITEM == 9999))
		-- its look read nothing: said, and asked again by Refresh (square) alone, never at every draw
		ANSWER_ITEM(9999)
		FAILED = { [9999] = { why = "no answer" } }
		local looks1 = #ASKED_LOOKS
		tool:Draw()
		tool:Draw()
		assert(not tool.fields and #tool.items == 0 and not PRESS_KIND(), "failed refresh left a bid offer")
		local drawn, empty = #ASKED_LOOKS - looks1, tool:Top().empty
		local refresh = pad.menu()[1]
		refresh[2]()
		out.bid_unanswered = ("%s, %d asked by draws, %d by %s"):format(empty, drawn, #ASKED_LOOKS - looks1 - drawn, refresh[1])
		FAILED = nil
		NOT_LISTED = nil
		ANSWER_ITEM(9999)
		tool.chosen = "bid:601"; tool:Draw(); pad.crossDown()
		tool:Draw()
	end
	-- the high bid already yours, or a least bid of none: no bid (Blizzard's own rule)
	UnitGUID = function() return "Player-1" end
	LOOK.bids[1].bidder = "Player-1"
	tool:Draw()
	out.bid_highest = tostring(tool.formList:RowOf("place").dim) .. " " .. tostring(WC.Row.Action(rowOf("place")) ~= nil)
	LOOK.bids[1].bidder = nil
	LOOK.bids[1].minBid = 0
	tool:Draw()
	out.bid_none = tostring(tool.formList:RowOf("place").dim)
	LOOK.bids[1].minBid = 50
	-- An expired auction cannot keep a bid form open.
	local kept = LOOK
	LOOK = nil
	tool:Draw()
	assert(not tool.fields and #tool.items == 0 and not PRESS_KIND())
	LOOK = kept
	ANSWER_ITEM(9999)
	local bids = LOOK.bids
	LOOK.bids = {}
	tool:Draw()
	out.bid_gone = tool.formFocus and 1 or 0
	LOOK.bids = bids
	tool:Draw()
	while tool.nav:Depth() > depth do tool:Pop() end
	-- a listing that also takes bids: More offers Bid; one whose least bid is none, none
	LOOK.rows[2].minBid = 100
	tool:Draw()
	tool.chosen = "listing:502"
	tool:Draw()
	out.listing_more = tostring(pad.menu()[1] and pad.menu()[1][1])
	LOOK.rows[2].minBid = 0
	tool:Draw()
	out.listing_no_bid = pad.menu()[1][1]
	LOOK.rows[2].minBid = nil
end
-- Refresh in More clears listings until the new answer.
local refresh = pad.menu()[1]
out.refresh_words = refresh[1]
local looked = #ASKED_LOOKS
refresh[2]()
out.refreshed = tostring(#ASKED_LOOKS > looked and ASKED_LOOKS[#ASKED_LOOKS])
tool:Draw()
assert(#tool.items == 0 and not PRESS_KIND())
LOOKING = 9999
tool:Draw()
out.refresh_band = select(2, tool:Top().head(tool))
LOOKING = nil
ANSWER_ITEM(9999)
OPEN = nil
tool:Draw()
out.refresh_away = tool:Top().square == nil
OPEN = "Horde"
tool:Home()
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
-- the Counter's column beside Posts is a table: an item once with its listings under it and their
-- sums, the sum of all that is up, then what sold and what it pays, summed apart; Posts lists the
-- sold under their own label with no cancel
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 },
	{ auction = 2, id = 3820, units = 5, each = 40, total = 200, status = "active", left = 7000 },
	{ auction = 3, id = 4234, units = 4, each = 190, total = 760, status = "active", left = 7000 },
	{ auction = 4, id = 4234, units = 2, each = 500, total = 1000, status = "sold", left = 1500 } }
do
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	-- a panel tall enough for the whole table, then one too short for it
	local fit = tool.TableFit
	tool.TableFit = function() return 30, 0.36, 1.15 end
	tool:Home()
	tool.chosen = "yours"
	tool:Draw()
	local whole = said
	local latest, fresh = WC.Market.Latest, WC.Trade.Fresh
	WC.Market.Latest, WC.Trade.Fresh = function() end, function() end
	local depth = WC.AuctionBuying.PostDepth
	assert(depth(LISTINGS[1], tool.Ago) == "Unchecked")
	WC.Trade.Fresh = function() return { full=true, rows={ { each=120, units=7 }, { each=100, units=2, mine=true } } } end
	assert(depth(LISTINGS[1], tool.Ago) == "7")
	WC.Market.Latest, WC.Trade.Fresh = latest, fresh
	assert(table.concat(whole[#whole - 2].cols, ",") == "sold,each,gross,expected")
	tool.TableFit = function() return 12, 0.36, 1.15 end
	tool:Draw()
	local cut = {}
	for _, l in ipairs(said or {}) do if l.kind == "dim" or l.kind == "head" and l.value then cut[#cut + 1] = tostring(l.text) .. (l.value and "=" .. l.value or "") end end
	out.up_cut = table.concat(cut, "|")
	said = whole
	tool.TableFit = fit
	tool.Lines = real
	local t = {}
	local function said1(c) if type(c) == "table" then return c[1] .. "*" end return tostring(c) end
	for _, l in ipairs(said or {}) do
		t[#t + 1] = (l.rule and "_" or "") .. (l.band and "#" or "") .. tostring(l.text)
			.. (l.cells and ("[" .. said1(l.cells[1]) .. " " .. said1(l.cells[2]) .. " " .. said1(l.cells[3]) .. " " .. said1(l.cells[4]) .. "]") or "")
			.. (l.value and "=" .. l.value or "")
	end
	local sides = {}
	for _, c in ipairs(said and said.cols or {}) do sides[#sides + 1] = c.title .. (c.side == "left" and "<" or ">") end
	out.up_cols = table.concat(sides, " ")
	out.up_table = table.concat(t, "|")
	out.yours_door = rowOf("yours").detail
	-- every door has its line of state (one without stood shorter than the rest): Send's is its
	-- draft, none, or who it is to and what it carries; after our own Send succeeds (kept = true,
	-- recipient remembered for next mail's To field), the Send door reads "none"
	local mailWas = MAILOPEN
	MAILOPEN = true
	tool:Draw()
	out.send_door = rowOf("send").detail
	MAILOPEN = mailWas
	tool:Draw()
	-- away from a mailbox Send is a dim door saying where it opens
	out.send_away = MAILOPEN and "at a mailbox" or (rowOf("send").detail .. " " .. tostring(WC.Row.IsDim(rowOf("send"))))
	local was = MAILOPEN
	MAILOPEN, ATTACHED, WC.Mail.draft.to = true, { {}, {} }, "Ana"
	tool:Draw()
	out.send_draft = rowOf("send").detail
	ATTACHED, WC.Mail.draft.kept = {}, true
	tool:Draw()
	out.send_after_sent = rowOf("send").detail .. "|" .. WC.Mail.draft.to
	ATTACHED = { {} }
	tool:Draw()
	out.send_after_attach = rowOf("send").detail
	MAILOPEN, ATTACHED, WC.Mail.draft.to, WC.Mail.draft.kept = was, nil, "", nil
	tool:Draw()
	local bare = {}
	for _, it in ipairs(tool.items) do if not it.detail then bare[#bare + 1] = it.key end end
	out.doors_bare = table.concat(bare, ",")
	-- a row's divider is a hairline as a container's lines are: never snapped (snapped, the one
	-- under the first door was not drawn), a hairline wide
	local snapped = 0
	for _, row in pairs(tool.list.painted) do
		local r = row.rule
		if r.snapped ~= false or r.bias ~= 0 or math.abs(r:GetHeight() - WC.Style.Snap(row, WC.Style.HAIR)) > 1e-6 then snapped = snapped + 1 end
	end
	out.rules_snapped = snapped
	-- the lit row's light is our own art in four bands, never snapped: its two lines 2 units each
	-- and the wash under the foot line 2.5, each whole pixels (Style.Snap), the wash between them
	local lit
	for _, row in pairs(tool.list.painted) do if row.lamp:IsShown() then lit = row end end
	local bands = lit.lamp.bands
	local line, lift = WC.Style.Snap(lit, 2), WC.Style.Snap(lit, 2.5)
	local faults = {}
	for i, t in ipairs(bands) do
		if not tostring(t.texture):find("Lamp%-3$") then faults[#faults + 1] = "band " .. i .. " is " .. tostring(t.texture) end
		if t.snapped ~= false or t.bias ~= 0 then faults[#faults + 1] = "band " .. i .. " is snapped" end
		if not t:IsShown() then faults[#faults + 1] = "band " .. i .. " is hidden" end
	end
	if #bands ~= 4 then faults[#faults + 1] = #bands .. " bands" end
	if math.abs(bands[1]:GetHeight() - line) > 1e-6 or math.abs(bands[3]:GetHeight() - line) > 1e-6
		or math.abs(bands[4]:GetHeight() - lift) > 1e-6 then
		faults[#faults + 1] = ("the lines are %s and %s and the lift %s, not %s and %s"):format(bands[1]:GetHeight(),
			bands[3]:GetHeight(), bands[4]:GetHeight(), line, lift)
	end
	out.lamp_faults = table.concat(faults, "; ")
	pad.crossDown()
	tool:Draw()
	local labels = {}
	for _, it in ipairs(tool.items) do labels[#labels + 1] = (it.label or "") .. ":" .. it.name .. ":" .. tostring(it.right) .. ":" .. tostring(it.action and it.action.words) end
	out.yours_rows = table.concat(labels, "|")
	tool:Home()
	-- a panel's label stands over nothing too; Scan's panel is the house's reads, newest first; the
	-- band says the house by its banner and, away from it, its newest read's age; the tab's lights
	-- say where the player stands
	local function panelOf(key)
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool.chosen = key
		tool:Draw()
		tool.Lines = real
		local t = {}
		local function one(v) return type(v) == "table" and v[1] or v or "-" end
		local function four(c) return ("%s,%s,%s,%s"):format(one(c[1]), one(c[2]), one(c[3]), one(c[4])) end
		for _, l in ipairs(said or {}) do
			t[#t + 1] = tostring(l.text) .. (l.value and "=" .. l.value or "") .. (l.cells and "[" .. four(l.cells) .. "]" or "")
				.. (type(l.cols) == "table" and "{" .. four(l.cols) .. "}" or "")
		end
		local sides = {}
		for _, c in ipairs(said and said.cols or {}) do sides[#sides + 1] = (c.side == "left" and "<" or ">") .. (c.align == "left" and "words" or "figures") end
		return table.concat(t, "|"), table.concat(sides, " ")
	end
	-- every door's panel that lists items is the one table part: its columns named, each line an
	-- item with its picture, its units and its money as cells, banded, in a container
	local function tableOf(key)
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool.chosen = key
		tool:Draw()
		tool.Lines = real
		local t = { (said.striped and "striped" or "plain") .. " " .. (said.cols and (said.cols[1].title .. (said.cols[2] and ("," .. said.cols[2].title) or "")) or "no columns") }
		for _, l in ipairs(said) do
			t[#t + 1] = (l.icon and "@" or "") .. tostring(l.text) .. (l.cells and ("[" .. tostring(l.cells[1]) .. " " .. tostring(l.cells[2]) .. "]") or "")
				.. (l.value and "=" .. l.value or "")
		end
		return table.concat(t, "|")
	end
	local function opened()
		for _, r in ipairs(REGIONS) do
			if r.events and r.events.AUCTION_HOUSE_SHOW then r.scripts.OnEvent(r, "AUCTION_HOUSE_SHOW") end
		end
	end
	RECORD = { { ev = "bought", id = 2318, units = 1, total = 50, at = NOW } }
	local bought = WC.AuctionBuying.boughtThisVisit
	assert(#bought() == 0, "a previous session counted before the first visit")
	opened()
	RECORD[#RECORD + 1] = { ev = "bought", id = 2318, units = 2, total = 100, at = NOW }
	assert(#bought() == 1)
	opened()
	RECORD[#RECORD + 1] = { ev = "bought", id = 4234, units = 3, total = 540, at = NOW }
	RECORD[#RECORD + 1] = { ev = "posted", id = 2318, units = 1, total = 50, at = NOW }
	assert(#bought() == 1 and bought()[1].id == 4234, "two visits in one second shared purchases")
	out.sell_table, out.buy_table, out.collect_table = tableOf("selling"), tableOf("buying"), tableOf("inbox")
	for _, it in ipairs(tool.items) do if it.key == "buying" then out.buying_door_bought = it.detail end end
	RECORD = nil
	-- the Bids door: the house's list of the player's bids as last read (a row with no item named left out)
	do
		local function door() for _, it in ipairs(tool.items) do if it.key == "bids" then return it end end end
		tool:Draw()
		out.bids_none = ("%s|%s"):format(door().detail, tostring(door().right))
		AUCTION_TIME_LEFT3 = "Long"
		BIDS_READ = { at = NOW - 120, full = true, rows = {
			{ auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false },
			{ auctionID = 501, id = 9999, link = "item:9999:cinch-owl", bid = 120, minBid = 125, buyout = 900, left = 2, mine = true },
			{ auctionID = 504, bid = 5, mine = true },
			{ auctionID = 502, id = 4234, bid = 300, minBid = 305, mine = true } } }
		-- the record's open bids: one the list names (shown as the list says), one it does not (not
		-- seen), one over, one at another house
		OPEN_BIDS = { { leading = true, auction = 501, id = 9999, total = 120, at = NOW - 300, house = "Horde" },
			{ auction = 600, id = 2318, total = 70, at = NOW - 3600, house = "Horde" },
			{ auction = 601, id = 2318, total = 80, at = NOW - 99999, house = "Horde", over = true },
			{ auction = 602, id = 2318, total = 85, at = NOW - 300, house = "Neutral" } }
		tool:Draw()
		out.bids_door = ("%s|%s"):format(door().detail, tostring(door().right))
		out.bids_behind = tableOf("bids")
		tool:Push(door().dest.place)
		local rows = {}
		for _, it in ipairs(tool.items) do
			rows[#rows + 1] = ("%s%s %s %s"):format(it.key, it.label and ("[" .. it.label .. "]") or "", it.name, tostring(it.right))
		end
		out.bids_rows = table.concat(rows, ",") .. "|" .. tostring(select(2, tool:Top().head(tool)))
		local function beside(key)
			local real, said = tool.Lines, {}
			tool.Lines = function(self, lines)
				for _, l in ipairs(lines) do said[#said + 1] = tostring(l.text) .. (l.value and ("=" .. l.value) or "") end
				return real(self, lines)
			end
			tool.chosen = key
			tool:Draw()
			tool.Lines = real
			return table.concat(said, "|")
		end
		out.bids_panel = beside("bid:501") .. "|" .. tostring(ITEM())
		out.bids_panel_outbid = beside("bid:503")
		out.bids_panel_unseen = beside("bid:600")
		ASKED_BIDS = 0
		local refresh = pad.menu()[1]
		refresh[2]()
		out.bids_refresh = ("%s %d"):format(refresh[1], ASKED_BIDS)
		tool.chosen = "bid:503"
		tool:Draw()
		pad.crossDown()
		out.bids_go = tool.formFocus and tool.formSubject
		tool:Home()
		BIDS_READ, OPEN_BIDS = nil, nil
		tool:Draw()
	end
	-- a read moved a price under the rule: nothing is to post, and the door and its panel say what Sell
	-- holds and why (the door said "none" over two rows held back: the player, 2026-12-06, "sellable item
	-- in bags but nothing on Sell or To post").
	do
		local kept = PLAN
		PLAN = { { key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 1, p = 88, why = "under +25%" },
			{ key = "78", id = 77, link = "L78", name = "Odd Trinket", q = 1, unpriced = true, why = "no price" } }
		tool:Draw()
		local door
		for _, it in ipairs(tool.items) do if it.key == "selling" then door = it end end
		out.sell_door_held = door.detail
		out.sell_table_held = tableOf("selling")
		tool:Push(door.dest.place)
		local rows = {}
		for _, it in ipairs(tool.items) do rows[#rows + 1] = it.key .. "=" .. it.right .. "/" .. tostring(it.detail) end
		out.sell_rows_held = table.concat(rows, ",")
		tool:Pop()
		-- The selected item refreshes. Its blocked and unpriced neighbours stay put.
		PLAN = { { key = "a", id = 4234, link = "La", name = "A", q = 1, unpriced = true, why = "no price" },
			{ key = "b", id = 4234, link = "Lb", name = "B", q = 1, blocked = "no deposit named", why = "no deposit named" },
			{ key = "c", id = 4234, link = "Lc", name = "C", q = 1, unpriced = true, why = "no price" } }
		tool:Draw()
		tool:Push(door.dest.place)
		rows = {}
		for _, it in ipairs(tool.items) do rows[#rows + 1] = it.key .. "=" .. it.right .. "/" .. tostring(it.detail) end
		out.sell_blocked = table.concat(rows, ",")
		tool:Pop()
		-- many to post and many not, in a panel of every height from the Small window's up: what the
		-- panel shows (the words laid in it, never the lines handed to it) has both runs, nothing under
		-- its foot, and each run cut says how many more
		PLAN = {}
		for i = 1, 12 do
			PLAN[#PLAN + 1] = { key = "p" .. i, id = 4234, link = "Lp" .. i, name = "Post " .. i, q = 1, p = 100 + i, post = true }
			PLAN[#PLAN + 1] = { key = "h" .. i, id = 4234, link = "Lh" .. i, name = "Held " .. i, q = 1, p = 5, why = "under +25%" }
		end
		local detail, high0, faults = tool.detail, tool.detail:GetHeight(), {}
		local plan, built = WC.AuctionPlan, 0
		WC.AuctionPlan = function() built = built + 1 return plan() end
		-- from the panel the window's least size leaves (180 high: about 60) up
		for high = 60, 640, 20 do
			detail:SetHeight(high)
			tool.chosen = "selling"
			built = 0
			tool:Draw()
			if high == 240 then out.front_plans = built end
			local lowest, seen, shownPosts, shownHeld, mores = 0, {}, 0, 0, {}
			for _, r in ipairs(REGIONS) do
				if r.parent == tool.facts.content and r.kind == "FontString" and r:IsVisible() and r.points[1] and r.points[1][2] == r.parent and (r.text or "") ~= "" then
					local anchor, y = r.points[1][1], r.points[1][5] or 0
					local below = anchor == "RIGHT" and 8 or 16
					if y - below < -high then faults[#faults + 1] = ("%d: %s at %s %d extends %d below anchor (width %d)"):format(high, r.text, anchor, y, below, tool.facts.content:GetWidth()) end
					seen[r.text] = true
					if r.text:find("^%d+ more$") then mores[#mores + 1] = r.text end
					if r.text:find("^Post %d") then shownPosts = shownPosts + 1 end
					if r.text:find("^Held %d") then shownHeld = shownHeld + 1 end
				end
			end
			-- each run cut says its own count: a "more" a run (two of the same words when both leave as
			-- many out), or, in a panel too low for lines under labels, each label with how many it holds
			table.sort(mores)
			local want = {}
			if shownPosts < 12 then want[#want + 1] = (12 - shownPosts) .. " more" end
			if shownHeld < 12 then want[#want + 1] = (12 - shownHeld) .. " more" end
			table.sort(want)
			local folded = #mores == 0 and seen["TO POST (12)"] and seen["NOT TO POST (12)"]
			if not (folded or seen["TO POST"]) then faults[#faults + 1] = high .. ": TO POST not in sight" end
			if not (folded or seen["NOT TO POST"]) then faults[#faults + 1] = high .. ": NOT TO POST not in sight" end
			if not folded and table.concat(mores, ",") ~= table.concat(want, ",") then
				faults[#faults + 1] = ("%d: says %s, leaves out %s"):format(high, table.concat(mores, ","), table.concat(want, ","))
			end
			if folded and (shownPosts > 0 or shownHeld > 0) then faults[#faults + 1] = high .. ": counts on the labels and lines under them" end
			if high >= 400 and (shownPosts == 0 or shownHeld == 0) then faults[#faults + 1] = high .. ": a run with none shown in a tall panel" end
		end
		WC.AuctionPlan = plan
		out.sell_panel_seen = #faults == 0 and "held" or table.concat(faults, "; ", 1, math.min(6, #faults))
		-- the same part behind every door: long runs behind Buy and the Inbox, at every height, lay no
		-- word under the panel's foot, show each run's label, and say what a cut run leaves out
		local others = {}
		local letters, boughtThisVisit = WC.Mail.Letters, WC.AuctionBuying.boughtThisVisit
		local many = {}
		for i = 1, 24 do many[i] = { sender = "From", subject = "Letter " .. i } end
		WC.Mail.Letters = function() return many, 0 end
		local bought = {}
		for i = 1, 12 do bought[i] = { ev = "bought", id = 4234, units = i, total = 180 * i, at = NOW } end
		WRAPS = true
		WC.AuctionBuying.boughtThisVisit = function() return bought end
		-- Posts beside its door: two items up, twelve sold (seen live: the sold took UP's room, its
		-- label said "2 more" over no item and the sold ran on under the panel's foot)
		local listings = LISTINGS
		LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 },
			{ auction = 2, id = 3820, units = 5, each = 40, total = 200, status = "active", left = 7000 } }
		for i = 1, 12 do LISTINGS[#LISTINGS + 1] = { auction = 10 + i, id = 2318, units = i, each = 30, total = 30 * i, status = "sold", left = 1500 } end
		for _, door in ipairs({ { "buying", { "BOUGHT THIS VISIT" } }, { "inbox", { "INBOX" } }, { "yours", { "UP", "SOLD" } } }) do
			for high = 60, 640, 20 do
				detail:SetHeight(high)
				tool.chosen = door[1]
				tool:Draw()
				local seen, more, labels = {}, 0, {}
				for _, r in ipairs(REGIONS) do
					if r.parent == tool.facts.content and r.kind == "FontString" and r:IsVisible() and r.points[1] and r.points[1][2] == r.parent and (r.text or "") ~= "" then
						-- each word's own height as laid (wrapped words are taller than a line)
						if (r.points[1][5] or 0) - math.max(16, r:GetStringHeight()) < -high then
							others[#others + 1] = ("%s %d: %s under the foot"):format(door[1], high, r.text:sub(1, 20))
						end
						seen[r.text] = true
						labels[r.text] = (labels[r.text] or 0) + 1
						if r.text:find("^%d+ more$") then more = more + 1 end
					end
				end
				for _, label in ipairs(door[2]) do
					if high >= 240 and not seen[label] then others[#others + 1] = ("%s %d: %s not in sight"):format(door[1], high, label) end
					if (labels[label] or 0) > 1 then others[#others + 1] = ("%s %d: %s is %d runs"):format(door[1], high, label, labels[label]) end
				end
				-- the Inbox in a panel too low for lines: each kind its label and all it holds
				if door[1] == "inbox" and high == 60 and not (seen["INBOX (24)"] or seen["INBOX"] and seen["24 more"]) then
					others[#others + 1] = "inbox 60: did not account for all 24 letters"
				end
				if high == 240 and more == 0 then others[#others + 1] = door[1] .. ": a low panel cut nothing, or did not say so" end
				if door[1] == "yours" and high >= 400 and not seen["Heavy Leather"] then others[#others + 1] = ("yours %d: UP lists no item"):format(high) end
			end
		end
		WRAPS = nil
		WC.Mail.Letters, WC.AuctionBuying.boughtThisVisit, LISTINGS = letters, boughtThisVisit, listings
		out.door_panels_seen = #others == 0 and "held" or table.concat(others, "; ", 1, math.min(6, #others))
		detail:SetHeight(high0)
		PLAN = kept
		tool:Draw()
	end
	tool:Draw()
	for _, it in ipairs(tool.items) do if it.key == "buying" then out.buying_door = it.detail end end
	local kept = LISTINGS
	LISTINGS = {}
	out.up_empty = panelOf("yours")
	LISTINGS = kept
	out.scan_panel, out.scan_cols = panelOf("scan")
	-- an age is said to the nearest; a time of day as the game's clock is set
	out.clock12 = (function()
		local real = GetCVarBool
		GetCVarBool = function() return false end
		local said = WC.Style.Clock(NOW - 7200)
		GetCVarBool = real
		return said
	end)()
	local ages = {}
	for _, s in ipairs({ 89, 5399, 27360, 30240, 34200, 250560 }) do ages[#ages + 1] = WC.Style.Ago(time() - s) end
	out.ages = table.concat(ages, "|")
	-- a panel too short for every earlier day: the rest are one line, their reads summed
	local fit = tool.TableFit
	tool.TableFit = function() return 9.5, 0.3 end
	out.scan_short = panelOf("scan")
	-- and one today's reads have filled: no EARLIER begun with no room for a line of it
	tool.TableFit = function() return 5.5, 0.3 end
	out.scan_full = panelOf("scan")
	tool.TableFit = fit
	-- a line's cells go with it: the next panel shows none of this one's figures (a line with no
	-- first cell kept its later ones on screen under the next door's panel, seen live)
	panelOf("scan")
	local had = shown("7,000")
	panelOf("yours")
	out.scan_gone = tostring(had) .. " " .. tostring(shown("7,000") or shown("6,900"))
	local function band()
		tool:Draw()
		local _, age, picture = tool:Top().head(tool)
		local l = tool.header.indicators.items
		return tostring(age) .. " " .. tostring(picture) .. " " .. tostring(l[1].tex.texture) .. " " .. tostring(l[1].on) .. " " .. tostring(l[2].on)
	end
	local wasOpen, wasMail = OPEN, MAILOPEN
	OPEN, MAILOPEN = "Horde", false
	out.band_house = band()
	OPEN = "Neutral"
	out.band_neutral = band()
	OPEN, MAILOPEN = nil, true
	out.band_mail = band()
	OPEN, MAILOPEN = nil, false
	out.band_neither = band()
	OPEN, MAILOPEN = wasOpen, wasMail
	tool:Home()
end
-- Posts, a long list of several runs: down walks every row to the last and up back to the first. A
-- commodity sold in parts is a sold row of the house's list per part, all under one auctionID (five
-- of one Murloc Eye auction, 2026-12-09: the cursor stuck on the first of them), two parts alike too
do
	LISTINGS = {}
	for i = 1, 5 do LISTINGS[#LISTINGS + 1] = { auction = 30 + i, id = 4234, units = 20, each = 185 + i, total = 20 * (185 + i), status = "active", left = 7000 } end
	LISTINGS[#LISTINGS + 1] = { auction = 40, id = 2318, units = 24, each = 15, total = 360, status = "sold", left = 700 }
	for _, n in ipairs({ 6, 16, 28, 46, 60, 6 }) do
		LISTINGS[#LISTINGS + 1] = { auction = 41, id = 2318, units = n, each = 15, total = 15 * n, status = "sold", left = 600 }
	end
	LISTINGS[#LISTINGS + 1] = { auction = 41, id = 2318, units = 40, each = 15, total = 600, status = "active", left = 7000 }
	tool:Home()
	tool.chosen = "yours"
	tool:Draw()
	pad.crossDown()
	local rows = #tool.items
	local keys = {}
	for _, it in ipairs(tool.items) do keys[it.key] = true end
	local seenKeys, distinct, path = {}, 0, {}
	local function note()
		if tool.chosen and not seenKeys[tool.chosen] then seenKeys[tool.chosen], distinct = true, distinct + 1 end
	end
	note()
	for _ = 1, rows + 2 do pad.move(0, 1) tool:Draw() note() end
	local last = tool.items[rows] and tool.items[rows].key
	path[#path + 1] = tostring(tool.chosen == last)
	for _ = 1, rows + 2 do pad.move(0, -1) tool:Draw() end
	path[#path + 1] = tostring(tool.chosen == (tool.items[1] and tool.items[1].key))
	local unique = 0
	for _ in pairs(keys) do unique = unique + 1 end
	out.posts_walk = ("%d rows, %d keys, %d reached|%s"):format(rows, unique, distinct, table.concat(path, " "))
	tool:Home()
end
-- Posts: a cancel is held, never a tap. Cross is the hold button; the press notes the time, the
-- release cancels only when the hold lasted; the legend's prompt says it is a hold. With the mouse
-- the button is held on the row as long
LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, status = "active", left = 7000 } }
local realTime = GetTime
CLOCK = 100
GetTime = function() return CLOCK end
tool:Home()
tool.chosen = "yours"
tool:Draw()
pad.crossDown()
tool:Draw()
out.cancel_button = PRESS_KIND()
local holdPrompt
for _, p in ipairs(pad.prompts()) do if p[1] == "PAD1" then holdPrompt = p end end
out.cancel_prompt = holdPrompt and (holdPrompt[2] .. (holdPrompt[3] and " held" or "")) or nil
local n0 = #PRESSED
-- the hold shows on its row (Style.Charge), drawn from the hold's record and the clock: holding,
-- let go early it unwinds to rest; held its time it is full, let go then it is spent (the lamp off)
-- and at rest again a beat later
local held = tool.list:RowOf(tool:Chosen().key)
local function tick(dt)
	CLOCK = CLOCK + dt
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, dt) end end
	return tostring(held.held)
end
local seen = {}
CROSS_DOWN()
seen[#seen + 1] = tick(0.3)
CROSS_UP()
seen[#seen + 1] = tick(0.05)
seen[#seen + 1] = tick(0.2)
out.cancel_tapped = #PRESSED - n0
CROSS_DOWN()
seen[#seen + 1] = tick(1)
-- held its time: Release where the key is said (lit), never a word on the row (its value stays); let go, the key's word back
local function said()
	for _, p in ipairs(pad.prompts()) do
		if p[1] == "PAD1" then return p[2] .. (p.lit and " lit" or "") .. (p[3] and " held" or "") end
	end
end
local cue = { said(), tostring(held.release == nil), tostring(held.right:GetAlpha()) }
-- full is come to by a swell: the even tone from its steady strength up a third and back, in 0.4 s
local sw = held.charge
-- and it is the whole row, solid: a tone of the charge's covers the row from edge to edge at full
local solid = "none"
for _, r in ipairs(REGIONS) do
	local p = r.kind == "Texture" and r.parent == held and r:IsShown() and r.points
	if p and #p == 2 and p[1][1] == "TOPLEFT" and p[1][5] == 0 and p[2][1] == "BOTTOMRIGHT" and p[2][5] == 0 then solid = "whole" end
end
out.hold_solid = solid
-- and the lamp is its two lines alone then, each band its line's own pixels (Style.Snap of the line's
-- 2 units at this screen: the lamp keeps its proportion at any resolution), no wash beside them
local lb, lpx = held.lamp.bands, WC.Style.Pixel(held)
local line = WC.Style.Snap(held, 2) / lpx
out.hold_lamp = ("%s %.0f %.0f"):format(tostring(lb[2]:IsShown()), lb[1]:GetHeight() / lpx - line, lb[3]:GetHeight() / lpx - line)
out.hold_swell = ("%.2f %.2f %.2f %.2f"):format(sw:Swell(0), sw:Swell(0.12), sw:Swell(0.26), sw:Swell(0.4))
CROSS_UP()
seen[#seen + 1] = tick(0.01) .. (held.lamp:IsShown() and " lit" or " dark")
seen[#seen + 1] = tick(0.5) .. (held.lamp:IsShown() and " lit" or " dark")
cue[#cue + 1] = said()
out.hold_cue = table.concat(cue, ", ")
out.hold_seen = table.concat(seen, ", ")
-- a hold whose release never comes is let go where it cannot be finished: a fight begun, the page
-- hidden, the place left; each unwinds to rest, and a release after it cancels nothing
local lost, c0 = {}, #PRESSED
local function begun()
	CROSS_DOWN()
	return tick(1)
end
lost[#lost + 1] = begun()
for _, r in ipairs(REGIONS) do
	if r.events and r.events.PLAYER_REGEN_DISABLED and r.scripts.OnEvent then r.scripts.OnEvent(r, "PLAYER_REGEN_DISABLED") end
end
WC.Send("COMBAT_CHANGED", true)
lost[#lost + 1] = tick(0.05)
lost[#lost + 1] = tick(0.2)
CROSS_UP()
lost[#lost + 1] = begun()
for _, h in ipairs(PAGE.hooks.OnHide or {}) do h(PAGE) end
lost[#lost + 1] = tick(0.05) .. " " .. tick(0.2)
CROSS_UP()
lost[#lost + 1] = begun()
tool:Pop()
lost[#lost + 1] = tostring(tool.hold.upAt ~= nil and not tool.hold.done)
CROSS_UP()
lost[#lost + 1] = tostring(#PRESSED - c0)
out.hold_lost = table.concat(lost, ", ")
tool.chosen = "yours"
tool:Draw()
pad.crossDown()
tool:Draw()
out.cancel_held = PRESSED[#PRESSED]
CROSS_UP() -- a release with no press before it
out.cancel_once = #PRESSED - n0
GetTime = realTime
LISTINGS = nil
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
tool:Home()
-- Posts at the house: the listing beside the rows (lit, or under the pointer) has its item's exact
-- version looked at, one look at a time; the previous prices clear while reading
-- until the answer replaces it, never the band; a look that read nothing is asked again only by square;
-- away, none
do
	if LOOK_ANSWER then LOOK_ANSWER() end -- a look of the tests before still out: answered
	local kept = { LOOK = LOOK, NOLOOKS = NOLOOKS, mouse = WC.Mouse, open = OPEN }
	OPEN = "Horde"
	LISTINGS = { { auction = 7, id = 4234, key = { itemID = 4234, itemLevel = 0, itemSuffix = 7 }, units = 20, each = 185, status = "active", left = 7000 },
		{ auction = 8, id = 2318, key = { itemID = 2318, itemLevel = 0, itemSuffix = 0 }, units = 10, each = 110, status = "active", left = 7000 },
		{ auction = 9, id = 3820, key = { itemID = 3820, itemLevel = 0, itemSuffix = 0 }, units = 1, each = 90, status = "active", left = 7000 } }
	ASKED_LOOKS, LOOKING, FAILED, LOOK, NOLOOKS = {}, nil, nil, nil, true
	-- the panel's word on the house (its label's), and the band's (none), as a draw leaves them
	local function seen()
		local real, said = tool.Lines, nil
		tool.Lines = function(self, lines) said = lines return real(self, lines) end
		tool:Draw()
		tool.Lines = real
		local age
		for _, l in ipairs(said or {}) do if l.text == "ON THE HOUSE" then age = l.value end end
		local word = (age == "live" or age == "reading" or age == "no answer") and age or age and "aged"
		return ("%s|%s"):format(tostring(word), tostring((select(2, tool:Top().head(tool)))))
	end
	tool.chosen = "yours"
	tool:Draw()
	pad.crossDown()
	RUN_SELECTION()
	out.posts_entered = table.concat(ASKED_LOOKS, ",") -- the row the page opens on
	if LOOK_ANSWER then LOOK_ANSWER() end
	ASKED_LOOKS = {}
	tool.chosen = "auction:7"
	tool:Draw()
	RUN_SELECTION()
	local lit = seen()
	out.posts_lit = ("%s|%s"):format(table.concat(ASKED_LOOKS, ","), lit)
	-- another lit while it is out: nothing more asked
	tool.chosen = "auction:8"
	tool:Draw()
	tool.chosen = "auction:7"
	tool:Draw()
	out.posts_one_out = table.concat(ASKED_LOOKS, ",")
	LOOK = { id = "4234:7", full = true, rows = { { each = 180, units = 5 } } }
	if LOOK_ANSWER then LOOK_ANSWER() end
	out.posts_answered = ("%s|%d"):format(seen(), #ASKED_LOOKS)
	-- a look that read nothing: said in the band, not asked again by a draw; square asks
	tool.chosen = "auction:8"
	tool:Draw()
	RUN_SELECTION()
	FAILED = { [2318] = { why = "LOOK 2318: the house did not answer in 5 s." } }
	if LOOK_ANSWER then LOOK_ANSWER() end
	local n = #ASKED_LOOKS
	tool:Draw()
	assert(not pad.squareLabel())
	local refresh = pad.menu()[1]
	out.posts_failed = ("%s|%d|%s"):format(seen(), #ASKED_LOOKS - n, refresh[1])
	refresh[2]()
	RUN_SELECTION()
	out.posts_refresh = table.concat(ASKED_LOOKS, ",")
	FAILED = nil
	if LOOK_ANSWER then LOOK_ANSWER() end
	-- A hover with the mouse, nothing selected, is not a listing selection or query.
	WC.Mouse = function() return true end
	tool.chosen = nil
	tool:Draw()
	local beforeHover = #ASKED_LOOKS
	HOVER = tool.list:RowOf("auction:9")
	tool:Draw()
	out.posts_hover = #ASKED_LOOKS - beforeHover
	if LOOK_ANSWER then LOOK_ANSWER() end
	HOVER, WC.Mouse = nil, kept.mouse
	-- away: nothing asked
	OPEN = nil
	n = #ASKED_LOOKS
	tool.chosen = "auction:9"
	tool:Draw()
	out.posts_away = #ASKED_LOOKS - n
	OPEN = kept.open
	LOOK, NOLOOKS, LISTINGS = kept.LOOK, kept.NOLOOKS, nil
	tool:Home()
end
-- the shelves are levels: the classes, then a class's kinds where it has more than one (a level with
-- one group is passed over: Armor's one belt opens as its items), then the items by name; the house
-- not asked yet, the read's alone (away from the house Buy is a dim door: none of this is open)
local openWas = OPEN
OPEN = "Horde"
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.crossDown()
tool.chosen = "shelves"
tool:Draw()
pad.crossDown()
out.shelf_classes = rows()
tool.chosen = "shelves:7"
tool:Draw()
pad.crossDown()
out.shelf_kinds = rows()
out.shelf_trail = header()
tool.chosen = "shelves:7:6"
tool:Draw()
pad.crossDown()
out.shelf_items = rows()
out.shelf_tip = ITEM()
out.shelf_named = NAMED_AGAIN()
out.shelf_floats = GameTooltip.shown and "shown" or "hidden"
-- with the mouse: the panel is the selection's, never the row under the pointer's; an item on a shelf
-- is a thing: a click selects it and the panel shows its item, Open (its first verb) or a double-click
-- goes into its market
WC.Mouse = function() return true end
do
	local chosenTip = ITEM()
	local row = tool.list:RowOf("item:2318")
	HOVER = row
	tool:Draw()
	local hovered = ITEM()
	row.scripts.OnMouseDown(row, "LeftButton")
	row.scripts.OnClick(row, "LeftButton")
	local clicked = ITEM()
	local verbs = {}
	for _, v in ipairs(tool.verbs or {}) do verbs[#verbs + 1] = v.label end
	local depth = tool.nav:Depth()
	row.scripts.OnDoubleClick(row, "LeftButton")
	out.hover_tip = ("%s %s %s %s %s"):format(tostring(chosenTip == hovered), tostring(clicked), table.concat(verbs, "|"),
		tostring(tool.nav:Depth() == depth + 1), tostring(tool.chosen))
	tool:Pop()
	HOVER = nil
	tool:Draw()
	out.left_tip = ITEM()
	out.hover_area = tostring(rawget(tool, "hovered"))
end
WC.Mouse = function() return false end
tool:Pop()
tool:Pop()
tool.chosen = "shelves:4"
tool:Draw()
pad.crossDown()
out.shelf_one = rows()
-- a list's views: gear opens on Usable; left and right step them; each a whole way of reading the list
local function chipsSaid()
	local v = tool:Top().views(tool)
	local t = {}
	for _, c in ipairs(v.chips) do t[#t + 1] = (c.key == v.chosen and "*" or "") .. c.name .. (c.dim and "-" or "")
		.. (c.key == v.chosen and v.reversed and "^" or "") end
	return table.concat(t, ",")
end
out.views_chips = chipsSaid()
out.views_word = prompt("DIRPADHORIZONTAL")
pad.move(1, 0)
out.views_level = rows()
pad.move(1, 0)
out.views_cheap = rows()
pad.move(1, 0)
out.views_needs = rows()
pad.move(1, 0)
out.views_up = rows()
-- Reverse order turns the list round: every view's order backwards, the chips naming it
out.reverse_words = pad.menu()[1][1]
pad.menu()[1][2]()
out.views_up_back = rows()
out.views_back_chips = chipsSaid()
pad.menu()[1][2]()
out.views_up_again = rows()
-- Style.Chips never hides a chip, however narrow its row
do
	local bar = WC.Style.Chips(PAGE)
	bar.w = 120
	local chips = {}
	for i = 1, 7 do chips[i] = { key = i, name = "Chip " .. i } end
	chips[8] = { key = 8, name = "A chip whose word is wider than the whole row" }
	local h = bar:Set(chips, 3, function() end, true)
	local shown, past = 0, 0
	for _, r in ipairs(REGIONS) do
		if r.parent == bar and r.kind == "Button" and r.shown then
			shown = shown + 1
			local pt = r.points[#r.points]
			if pt[4] + r.w > bar.w then past = past + 1 end
		end
	end
	out.chips_shown = ("%d shown, %d past the row, %d lines"):format(shown, past, h / WC.Style.CHIP_H)
end
do
	local B = WC.AuctionBuy
	local function seq(ids, unknown)
		local at, t = B.Backwards(ids, unknown), {}
		for i = 1, #ids do t[i] = ids[at(i)] end
		return table.concat(t, ",")
	end
	local unknown = function(id) return id > 3 end
	out.backwards = seq({ 1, 2, 3, 4, 5 }, unknown) .. "|" .. seq({ 1, 2, 3 }, unknown) .. "|" .. seq({ 1, 2, 3, 4, 5 }, nil)
end
pad.move(1, 0)
pad.move(1, 0)
out.views_name = rows()
pad.move(1, 0)
out.views_round = chipsSaid()
-- at the house: Blizzard's classes and a class's kinds whatever the read held; a kind entered asks
-- the house for its items, and what the house answers joins the lists (an item the read never held,
-- an item's units and cheapest as listed now)
OPEN = openWas
local function frame()
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
end
local function settleBg(limit, what, step, complete)
	local runner = WC.Kept("Background").runner
	for _ = 1, limit do
		(step or frame)()
		if not runner:IsShown() and not tool.wait and (not complete or complete()) then return end
	end
	error(what .. " did not settle within " .. limit .. " frames")
end
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.crossDown()
tool.chosen = "shelves"
tool:Draw()
pad.crossDown()
-- a list made again (the house opened) is made behind the rows shown, on the frames after
settleBg(120, "house classes")
out.house_classes = rows()
local classAsked = #BROWSES
tool.chosen = "shelves:7"
tool:Draw()
pad.crossDown()
settleBg(120, "house kinds")
out.house_kinds = rows()
out.house_class_asked = #BROWSES - classAsked == 1 and ASKED(BROWSES[#BROWSES]) or "none"
local asked0 = #BROWSES
tool.chosen = "shelves:7:6"
tool:Draw()
pad.crossDown()
local q = BROWSES[#BROWSES]
out.house_asked = #BROWSES - asked0 == 1 and ASKED(q) or "none"
-- a slot's ask: its inventory type; a chest's takes the robe's too, and a robe is shelved as a chest
local B = WC.AuctionBuy
do
	local rungs, bids = B.FromScan("1,200,3,1;3,0,3,2;2,0,3,1", nil, "1")
	assert(#rungs == 1 and rungs[1].each == 200 and bids == 2)
end
out.slot_asked = ASKED({ filters = B.Filters({ class = 4, sub = 2, slot = "INVTYPE_FINGER" }, Enum.InventoryType) })
out.chest_asked = ASKED({ filters = B.Filters({ class = 4, sub = 2, slot = B.SlotKey("INVTYPE_ROBE") }, Enum.InventoryType) })
out.front_asked = tostring(B.Filters({}, Enum.InventoryType))
pad.move(-1, 0) -- the Name view
NAMES[5555] = "Thick Leather"
BROWSED[5555] = { up = 7, low = 42, at = 1 }
BROWSED[2318] = { up = 3, low = 99, at = 1 }
for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
settleBg(120, "house browsed")
tool:Draw()
out.house_items = rows()
local said
for _, it in ipairs(tool.items) do if it.key == "item:2318" then said = it.detail .. " " .. it.right end end
out.house_said = said
BROWSED[2318] = { up = 2, low = 98, at = 1 }
for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
assert(WC.AuctionBuying.cat.items[2318].low == 98, "second browse in the same second ignored")
BROWSED[5555], BROWSED[2318] = nil, nil
for _, event in ipairs({"AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW"}) do
	for _, r in ipairs(REGIONS) do
		if r.events and r.events[event] then r.scripts.OnEvent(r, event) end
	end
	local items = WC.AuctionBuying.cat.items
	assert(items[2318].low == 100 and not items[5555], "visit leaked into the snapshot")
end
tool:Home()
-- the mailbox's doors: away Inbox opens to read (normal stop), Send can do nothing (dim, no go);
-- at a mailbox both are normal stops
local function door(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
tool:Push({ id = "dummy", title = "x", items = function() return {} end })
tool:Home()
out.box_away = tostring(tool.list:RowOf("inbox").dim) .. "," .. tostring(tool.list:RowOf("send").dim) .. "," .. tostring(door("send").dest ~= nil)
out.box_label = door("inbox").label
tool.chosen = "inbox"
tool:Draw()
pad.crossDown()
out.inbox_away = tool:Top().id
MAILOPEN = true
tool:Home()
out.box_here = tostring(tool.list:RowOf("inbox").dim) .. "," .. tostring(tool.list:RowOf("send").dim)
tool.chosen = "send"
tool:Draw()
pad.crossDown()
out.send_here = tool:Top().id
MAILOPEN = false
tool:Home()
-- away from every service a fresh Counter rests on its first usable door (Sell), never dim Scan,
-- and walking up/down skips dim Scan and Send while stopping on every readable door
do
	local was = OPEN
	OPEN = nil
	tool:Home()
	tool.chosen = nil
	tool.list:Reset()
	tool:Draw()
	local it
	for _, x in ipairs(tool.items) do if x.key == tool.chosen then it = x end end
	out.away_cursor = tostring(tool.chosen) .. ":" .. tostring(it and it.dest ~= nil)
	OPEN = was
	tool:Home()
	tool:Draw()
end
-- the house's doors: at the house all normal; away only Scan is dim (Sell/Posts/Bids/Buy open to read)
do
	local function dims() local t = {} for _, k in ipairs({ "scan", "selling", "yours", "bids", "buying" }) do t[#t + 1] = tostring(tool.list:RowOf(k).dim) end return table.concat(t, ",") end
	out.house_here = dims()
	local was = OPEN
	OPEN = nil
	tool:Draw()
	out.house_away = dims()
	OPEN = was
	tool:Draw()
end
-- away from the house: no press anywhere (Sell and Buy dim doors; a Buy page goes back to the Counter)
OPEN = nil
tool.chosen = "selling"
tool:Draw()
pad.crossDown()
out.away_button = PRESS_KIND()
out.away_words = prompt("PAD1")
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(4234))
out.away_buy = prompt("PAD1")
out.away_buy_page = tool:Top().id
-- Only returned variants can be selected.
OPEN = "Horde"
LOOK = nil
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(9999))
assert(#tool.items == 0 and tool:Top().empty == "Reading listings")
ANSWER_ITEM(9999)
tool:Pop()
-- live: a look's listings grouped by their versions the same way, each version's listings its own
LOOK = { id = 9999, commodity = false, full = true, rows = {
	{ each = 95, units = 1, auctionID = 701, link = "item:9999::::::::60:1484:::1:1001:::::", left = 2 },
	{ each = 99, units = 1, auctionID = 702, link = "item:9999::::::::60:1484:::1:1002:::::", left = 2 },
	{ each = 130, units = 1, auctionID = 703, link = "item:9999::::::::60:1484:::1:1001:::::", left = 2 } }, bids = {} }
tool:Push(WC.AuctionBuying.BuyPlace(9999))
ANSWER_ITEM(9999); tool:Draw()
local lrows = {}
for _, it in ipairs(tool.items) do lrows[#lrows + 1] = it.key end
out.live_versions = table.concat(lrows, ",")
tool.chosen = "versions"
tool:Draw()
pad.move(1,0)
local lk = {}
for _, it in ipairs(tool.items) do lk[#lk + 1] = it.key end
out.live_version_rows = table.concat(lk, ",")
tool:Pop()
tool:Pop()
LOOK = nil
tool:Home()
local misfits = {}
local function fits(push)
	for _, w in ipairs(PAGE_WIDTHS) do
		tool:Home()
		if push then push() end
		for _, b in ipairs(FIT(tool, w)) do misfits[#misfits + 1] = b end
	end
end
fits(nil)
fits(function() tool:Push(tool.items[2].dest.place) end)
fits(function() tool:Push(WC.AuctionBuying.front) end)
fits(function() tool:Push(WC.AuctionBuying.BuyPlace(4234)) end)
-- a shelf of items, with its views
local function into(key)
	for _, it in ipairs(tool.items) do if it.key == key and it.dest then return tool:Push(it.dest.place) end end
end
fits(function()
	tool:Push(WC.AuctionBuying.front)
	into("shelves")
	into("shelves:4")
	VIEWS_SEEN = tool:Top().views and tool:Top().views(tool) ~= nil
end)
out.views_fitted = VIEWS_SEEN
out.misfits = table.concat(misfits, "\n")
local texts = {}
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and r.shown and r.text and r.text ~= "" then texts[#texts + 1] = r.text end
end
out.texts = table.concat(texts, "\n")
-- the Scan door's countdown: its words each second, no Draw for them; ready at zero (one Draw then,
-- for its press)
tool:Home()
local WAIT = 754
WC.Market.ScanWait = function() return WAIT end
tool:Draw()
local function scanSays()
	for i, it in ipairs(tool.items) do
		if it.key == "scan" then return tool.list.painted[i].detail.text, it.action ~= nil end
	end
end
local function second()
	for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 1.0) end end
end
out.count_first = scanSays()
-- (a redraw a read asked on an earlier page is drawn first, no time passing: only the countdown counts;
-- two frames, since a draw and background work queued together take turns at the frame)
if LOOK_ANSWER then LOOK_ANSWER() end
for _ = 1, 2 do for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0) end end end
local cdraws, cdraw = 0, tool.Draw
tool.Draw = function(self) cdraws = cdraws + 1 return cdraw(self) end
WAIT = 753
second()
out.count_next = scanSays()
out.count_draws = cdraws
WAIT = 0
second()
second()
local words, press = scanSays()
out.count_ready, out.count_press = words, press
tool.Draw = cdraw
WC.Market.ScanWait = function() return 0 end
-- Scan and the header can share one read. Updating the row in place must
-- not mark the older header current when the player returns.
do
	local was, now = OPEN, NOW
	OPEN, NOW = nil, SCAN.taken + 89
	tool:Draw()
	local before = tool.header.age:GetText()
	assert(before == WC.Style.Ago(SCAN.taken))
	NOW = NOW + 1
	local after = WC.Style.Ago(SCAN.taken)
	assert(before ~= after and not tool:Top().stale(tool) and scanSays() == after)
	for _, h in ipairs(PAGE.hooks.OnHide) do h(PAGE) end
	show()
	assert(tool.header.age:GetText() == after)
	OPEN, NOW = was, now
	tool:Draw()
end
-- a scan being read: the house's events and the bus fire hundreds of times a frame (6 to 8 s frames,
-- every one a whole Draw, 2026-12-04); every one of them asks for one Draw on the next frame
tool:Home()
local draws, draw = 0, tool.Draw
tool.Draw = function(self) draws = draws + 1 return draw(self) end
for _ = 1, 500 do
	-- (ITEM_ARRIVED always carries what arrived: none here)
	for msg, fns in pairs(BUS) do for _, fn in ipairs(fns) do fn(msg == "ITEM_ARRIVED" and {} or nil) end end
	for _, r in ipairs(REGIONS) do
		local on = r.scripts.OnEvent
		if on then on(r, "AUCTION_HOUSE_SHOW") on(r, "OWNED_AUCTIONS_UPDATED") end
	end
end
out.draws_before_frame = draws
for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end
out.draws_in_frame = draws
tool.Draw = draw
-- The search: Buy's first row a field; cross makes it a box of UIParent's in place (the keyboard
-- addon refuses a box inside the protected window) and focuses it, nothing more (our code never
-- calls the keyboard addon to open: a stand-in whose Edit is a problem); its words put their matches
-- under the field on the same page, no place pushed; letting it go keeps the words; circle clears
-- them and the front's own rows come back
local function settle() settleBg(120, "find settle") end
local after = C_Timer.After
C_Timer.After = function(_, fn) fn() end
SimpleControllerKeyboard = { Edit = function() EDITED = true end }
tool:Home()
tool.chosen = "buying"
tool:Draw()
pad.crossDown()
tool.chosen = "find"
tool:Draw()
local depth = tool.nav:Depth()
pad.crossDown()
local fb = _G.WowCompanionToolBox
out.kb_called = EDITED == true
out.kb_parent = fb.parent == UIParent
out.kb_shown = fb.shown
out.kb_pushed = tool.nav:Depth() ~= depth
fb:SetText("Heavy")
fb.scripts.OnTextChanged(fb)
out.kb_query = WC.AuctionBuying.query
settle()
local keys = {}
for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
out.kb_rows = table.concat(keys, ",")
-- a letter more: the game asked nothing; the uncached item's name arrives and Find holds it
local asks = ASKS or 0
fb:SetText("Heav")
fb.scripts.OnTextChanged(fb)
settle()
fb:SetText("Heavy")
fb.scripts.OnTextChanged(fb)
settle()
out.kb_asks_typing = (ASKS or 0) - asks
NAMES[7777] = "Heavy Hide"
for _, r in ipairs(REGIONS) do
	if r.scripts.OnEvent and r.events and r.events.ITEM_DATA_LOAD_RESULT then r.scripts.OnEvent(r, "ITEM_DATA_LOAD_RESULT", 7777, true) end
end
settle()
keys = {}
for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
out.kb_rows_named = table.concat(keys, ",")
-- a match opened before its look: its ladder opens on its cheapest rung, never on its last row
local open0 = OPEN
OPEN = "Horde"
do
	local X, old, instant, asked = WC.AuctionBuying, LOOK, C_Timer.After, #ASKED_LOOKS
	C_Timer.After = pause
	if WC.Trade.LookingItem(4234) then ANSWER_ITEM(4234) end -- the finds above rested on it
	tool.chosen = "item:4234"
	tool:Draw()
	local function quote() return tool.list:RowOf("item:4234").entry end
	local scanned = quote().right
	tool:Draw()
	assert(#ASKED_LOOKS == asked and scanned ~= "reading" and quote().right == scanned, "a match asked before the cursor rested")
	RUN_SELECTION(); tool:Draw()
	assert(#ASKED_LOOKS == asked + 1 and quote().right == "reading", "Find kept the scan during a search")
	LOOK = { id=4234, commodity=true, full=true, total=8, rows={{each=270,units=8}} }
	ANSWER_ITEM(4234); tool:Draw()
	assert(quote().right == "270c" and quote().detail == "8 up")
	local said, lines = nil, tool.Lines
	tool.Lines = function(_, shown) said = shown end
	X.Preview(tool, 4234)
	assert(said[1].value == "live" and said[2].text == "270c   x8")
	X.StopInspecting()
	X.Preview(tool, 4234); RUN_SELECTION()
	assert(said[1].value == "live" and #ASKED_LOOKS == asked + 1, "a fresh answer was asked for again")
	LOOK = nil
	X.Preview(tool, 4234)
	assert(said[1].value == "not checked" and not (said[2] and said[2].text:find("x8")))
	RUN_SELECTION()
	FAILED = { [4234]={why="no answer"} }
	ANSWER_ITEM(4234); X.Preview(tool, 4234); RUN_SELECTION(); X.Preview(tool, 4234)
	assert(said[1].value == "no answer")
	for _, line in ipairs(said) do assert(not line.text:find(" x"), "timeout displayed scan or old book") end
	tool.Lines, LOOK, FAILED = lines, old, nil
	tool.chosen = "find"; tool:Draw()
	tool.chosen = "item:4234"; tool:Draw(); RUN_SELECTION(); tool:Draw()
	assert(quote().right == "reading")
	C_Timer.After = instant
end
tool:Press()
out.kb_opened_on = tool.chosen
tool:Pop()
OPEN = open0
tool.chosen = "find"
tool:Draw()
-- the window closed with the box up: the box goes with its row
local shown = PAGE.shown
PAGE.shown = false
settle()
out.kb_gone_with_window = not fb.shown
PAGE.shown = shown
local b0 = #BROWSES
tool.chosen = "find"
tool:Draw()
pad.crossDown()
assert(fb.shown)
fb.scripts.OnEnterPressed(fb)
out.kb_hidden = not fb.shown
out.kb_asked = #BROWSES - b0 == 1 and tostring(BROWSES[#BROWSES].words) or "none"
out.kb_kept = WC.AuctionBuying.query
pad.crossDown()
assert(fb.shown)
fb.scripts.OnEnterPressed(fb)
assert(#BROWSES == b0 + 2 and BROWSES[#BROWSES].words == out.kb_kept, "repeat Find reused its old search")
local words
for _, p in ipairs(tool.Prompts()) do if p[1] == "PAD2" then words = p[2] end end
out.kb_circle_words = words
pad.circle()
out.kb_cleared = WC.AuctionBuying.query
local back
for _, it in ipairs(tool.items) do if it.key == "shelves" then back = true end end
out.kb_back = back or false
SimpleControllerKeyboard, EDITED = nil, nil
C_Timer.After = after
-- the catalogue is built ahead: a scan kept starts it with no page asking, a slice a frame, never in a
-- fight, behind the one shown, which it takes the place of once built
local cat = WC.AuctionBuying.cat
local building = WC.AuctionBuying.Building
SCAN = { taken = NOW - 30, items = SCAN.items }
FIGHT = true
for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
out.warm_started = building() ~= nil and building().at == SCAN.taken
frame()
out.warm_fight = building() and #building().order
FIGHT = false
settleBg(120, "warm catalogue")
out.warm_done = building() == nil and cat.at == SCAN.taken and cat.done
-- A whole house read and a full posting plan.
local function workOf(fn)
	local t0 = WORK_INSTRUCTIONS()
	fn()
	return WORK_INSTRUCTIONS() - t0
end
local function frameWork()
	return workOf(frame)
end
local big = { taken = NOW - 60, items = {} }
for id = 100000, 107000 do big.items[id] = "5,500,2;10,1100,2;20,2400,1" end
for id, v in pairs(SCAN.items) do big.items[id] = v end
SCAN = big
for i = 1, 120 do PLAN[#PLAN + 1] = { key = tostring(100000 + i), id = 100000 + i, name = "Thing " .. i, q = 5, p = 100, post = i % 3 > 0, deposit = 2 } end
local function measureDraw(push)
	tool:Home()
	if push then push() end
	prodDraw(tool)
	local w = workOf(function() prodDraw(tool) end)
	checkDrawRules(tool)
	return w
end
out.work_draw_counter = measureDraw(nil)
out.work_draw_sell = measureDraw(function() tool:Push(tool.items[2].dest.place) end)
out.work_draw_buy = measureDraw(function() tool:Push(WC.AuctionBuying.front) end)
out.work_draw_buy_page = measureDraw(function() tool:Push(WC.AuctionBuying.BuyPlace(4234)) end)
BIG = true
for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
local catPeak = 0
for _ = 1, 5000 do
	if not building() then break end
	catPeak = math.max(catPeak, frameWork())
end
out.work_cat_peak = catPeak
out.cat_done = cat.at == big.taken and cat.done
tool:Home()
tool:Push(WC.AuctionBuying.front)
-- A FOUND count must describe the current query, even while the next results are being built.
local claims, claimSeen = {}, {}
local function claimed(q)
	local l = tool.items[2] and tool.items[2].label
	local sig = q .. "\0" .. tostring(tool.items) .. "\0" .. tostring(l)
	if claimSeen[sig] then return end
	claimSeen[sig] = true
	local B = WC.AuctionBuy
	if type(l) == "string" and l:match("^[%d,]+ FOUND$") then
		local qwords = B.Words(q)
		for _, row in ipairs(tool.items) do
			if row.key ~= "find" and not (row.name and B.Match(B.Words(row.name), qwords)) then
				claims[#claims + 1] = ("%q under %q"):format(tostring(row.name), q)
				return
			end
		end
	end
end
-- Measure production Draw separately from rule/uniqueness checks across all typed letters,
-- verifying O(visible) scaling for 7,001 vs 100 matches in both pad and mouse modes.
local wasMouse, wrappedDraw = WC.Mouse, tool.Draw
local typingPeakDraw, typingPeakFrame = 0, 0
local LETTERS = { "b", "bo", "bol", "bolt", "bolt o", "bolt of", "bolt of c", "bolt of cloth 1000", "bolt of cloth 10000" }
for _, mouse in ipairs({ false, true }) do
	local most = {}
	WC.Mouse = function() return mouse end
	for _, q in ipairs(LETTERS) do
		WC.AuctionBuying.query = q
		local drew = false
		tool.Draw = function(self, ...)
			drew = true
			local t0 = WORK_INSTRUCTIONS()
			prodDraw(self, ...)
			local w = WORK_INSTRUCTIONS() - t0
			typingPeakDraw = math.max(typingPeakDraw, w)
			-- Compare settled-pool draws (after first letter populates visible row frames)
			-- for 7,001 ("bolt of c") vs 100 ("bolt of cloth 1000") matches.
			if q == "bolt of c" or q == "bolt of cloth 1000" then
				local n = #self.items
				most[n] = math.max(most[n] or 0, w)
			end
		end
		tool:Draw()
		checkDrawRules(tool)
		claimed(q)
		settleBg(120, "typing " .. q, function()
			drew = false
			local f0 = WORK_INSTRUCTIONS()
			frame()
			typingPeakFrame = math.max(typingPeakFrame, WORK_INSTRUCTIONS() - f0)
			if drew then checkDrawRules(tool) end
			claimed(q)
		end)
		if q == "bolt of c" then assert(#tool.items == 1 + 7001, "missing cloth results") end
		if q == "bolt of cloth 1000" then assert(#tool.items == 1 + 100, "missing matching bolts") end
	end
	local with = mouse and "mouse" or "pad"
	out["typing_work_whole_" .. with] = most[7002] or -1
	out["typing_work_hundred_" .. with] = most[101] or -1
end
tool.Draw, WC.Mouse = wrappedDraw, wasMouse
out.work_typing_peak_draw = typingPeakDraw
out.work_typing_peak_frame = typingPeakFrame
out.typing_claims = claims[1] or ""
local label
for _, it in ipairs(tool.items) do if it.label then label = it.label end end
out.typing_found = label
WC.AuctionBuying.query = ""
-- the sort a slice at a time (Core's): any list, any slice, sorted and stable
do
	local bad = {}
	for n = 0, 40 do
		local list = {}
		for i = 1, n do list[i] = { v = (i * 7919) % 13, i = i } end
		-- every other one merged through a spare longer than the list, holding what it held
		local spare
		if n % 2 == 1 then
			spare = {}
			for i = 1, 45 do spare[i] = { v = -1, i = -i } end
		end
		local job = WC.Sorting(list, function(a, b) return a.v < b.v end, spare)
		local guard = 0
		while not WC.SortSome(job, 1 + n % 5) do guard = guard + 1 if guard > 10000 then break end end
		for i = 2, #(job.out or {}) do
			local a, b = job.out[i - 1], job.out[i]
			if a.v > b.v or (a.v == b.v and a.i > b.i) then bad[#bad + 1] = n break end
		end
		if #(job.out or {}) ~= n then bad[#bad + 1] = n end
	end
	out.sort_bad = table.concat(bad, ",")
end
-- Walk through the categories to the last item of the full shelf.
tool:Home()
tool:Push(WC.AuctionBuying.front)
settleBg(600, "full shelf front")
local function into(key)
	tool.chosen = key
	tool:Press()
	settleBg(600, key)
end
into("shelves")
local classes = {}
for _, it in ipairs(tool.items) do classes[#classes + 1] = it.key end
out.whole_classes = table.concat(classes, ",")
into("shelves:7")
local kinds = {}
for _, it in ipairs(tool.items) do kinds[#kinds + 1] = it.key .. "=" .. tostring(it.right) end
out.whole_kinds = table.concat(kinds, ",")
into("shelves:7:0")
out.whole_rows = #tool.items
for _ = 1, 600 do
	if (tool.list.laid or 0) >= #tool.items then break end
	frame()
end
out.whole_laid = tool.list.laid
local last = tool.items[#tool.items].key
do
	local saved = tool.Draw
	tool.Draw = prodDraw
	out.work_shelf_end_move = workOf(function() tool:Move(#tool.items) end)
	tool.Draw = saved
	checkDrawRules(tool)
end
out.whole_end = tool.chosen == last and tool.list:RowOf(last) ~= nil
do
	-- StyleList:Paint() paints entries inside [at - h, at + 2*h] (a 3*h band), so row frames
	-- stay bounded by that band divided by the smallest row height rather than growing O(N).
	local minRowH = math.huge
	for i = 1, tool.list.laid or 0 do
		local rh = tool.list.tops[i] and tool.list.tops[i].h
		if rh and rh > 0 and rh < minRowH then minRowH = rh end
	end
	out.whole_frames_cap = math.ceil(3 * math.max(1, tool.list.h or 0) / minRowH) + 2
end
-- Production Draw at the shelf's end with controller vs mouse, measured separately from
-- test-wrapper scans: chevron presence is derived on items/mode change, never by walking
-- all 7,001 rows on every draw (2026-12-09).
do
	local chosen, endPeak = tool.chosen, 0
	for _, mouse in ipairs({ false, true }) do
		WC.Mouse = function() return mouse end
		prodDraw(tool)
		local most = 0
		for _ = 1, 10 do
			local w = workOf(function() prodDraw(tool) end)
			most = math.max(most, w)
			endPeak = math.max(endPeak, w)
		end
		checkDrawRules(tool)
		out["shelf_work_" .. (mouse and "mouse" or "pad")] = most
	end
	out.work_shelf_end_peak_draw = endPeak
	WC.Mouse, tool.chosen = wasMouse, chosen
	tool:Draw()
end
-- the panel's item on the controller's path: the lit row's at the shelf's end (an item the game has
-- not sent: none yet), shown as it arrives
-- (another's arrival draws nothing); a place with no items left
out.whole_tip = ITEM()
local arrivalsPeak = 0
local function measuredFrames(n)
	local peak = 0
	local saved = tool.Draw
	tool.Draw = prodDraw
	for _ = 1, n do
		peak = math.max(peak, frameWork())
	end
	tool.Draw = saved
	checkDrawRules(tool)
	return peak
end
local arrivals
for _, r in ipairs(REGIONS) do if r.events and r.events.GET_ITEM_INFO_RECEIVED and r.scripts.OnEvent then arrivals = r end end
local lastID = tonumber(last:match("%d+"))
if arrivals then
	local before = ITEM()
	NAMES[lastID] = "Late Ware"
	arrivals.scripts.OnEvent(arrivals, "GET_ITEM_INFO_RECEIVED", lastID + 1, true)
	arrivalsPeak = math.max(arrivalsPeak, measuredFrames(2))
	local other = ITEM()
	arrivals.scripts.OnEvent(arrivals, "GET_ITEM_INFO_RECEIVED", lastID, true)
	arrivalsPeak = math.max(arrivalsPeak, measuredFrames(2))
	out.arrived_tip = ("%s %s %s"):format(before, other, ITEM())
else
	out.arrived_tip = "nothing hears an item arrive"
end
tool:Pop()
out.left_place_tip = ITEM()
into("shelves:7:0")
tool:Move(1)
out.again_tip = ITEM() ~= "hidden"
tool:Home()
tool:Push(WC.AuctionBuying.front)
tool:View("recent")
local recentKey
for _, it in ipairs(tool.items) do if not recentKey and it.key:match("^recent:%d") then recentKey = it.key end end
tool.chosen = recentKey
tool:Draw()
out.front_tip = recentKey and TIP(tool.list:RowOf(recentKey)) or "no recent row"
do
	local sets = GameTooltip.sets
	tool:Draw()
	tool.list:Paint()
	tool:Draw()
	out.front_tip_again = ("%d %s"):format(GameTooltip.sets - sets, recentKey and TIP(tool.list:RowOf(recentKey)) or "none")
end
-- the floating tooltip goes as its row does: a scroll that takes the lit row from the view, the page hidden
do
	local sc = tool.page.scroll
	local function scrolled(to)
		sc.vs = to
		for _, h in ipairs(sc.hooks.OnVerticalScroll or {}) do h(sc, to) end
	end
	-- just past its row's foot: the row out of sight and still painted (a view's height each way is)
	local row, at = tool.list:RowOf(recentKey), nil
	for i, r in pairs(tool.list.painted) do if r == row then at = tool.list.tops[i] end end
	scrolled(-at.y + at.h + 1)
	out.scrolled_tip = ("%s, its row %s"):format(GameTooltip.shown and "shown" or "hidden", tool.list:RowOf(recentKey) == row and row.shown and "still painted" or "gone")
	scrolled(-at.y + at.h - 1)
	out.scrolled_back_tip = recentKey and TIP(tool.list:RowOf(recentKey)) or "no recent row"
	scrolled(100000)
	out.scrolled_far_tip = GameTooltip.shown and "shown" or "hidden"
	scrolled(0)
	tool:Draw()
	for _, h in ipairs(PAGE.hooks.OnHide or {}) do h(PAGE) end
	out.hidden_page_tip = GameTooltip.shown and "shown" or "hidden"
	show()
	tool:Draw()
	-- and a place with a panel and fewer rows shown over it (a full place left for one with a panel):
	-- the row that owned the tooltip is painted no more, and its tooltip goes with it
	local was = TIP(tool.list:RowOf(recentKey))
	tool:Push({ id = "short", title = "Short", items = function() return { { key = "one", name = "One" } } end })
	out.tip_under_place = ("%s then %s"):format(tostring(was ~= "hidden"), GameTooltip.shown and "shown" or "hidden")
	tool:Pop()
end
tool:View("browse")
tool.chosen = "shelves"
tool:Draw()
assert(tool:Chosen().key == "shelves" and not tool:Chosen().tip)
out.no_item_tip = GameTooltip.shown and "shown" or "hidden"
-- a list made again (the house's answers joined, names come) is made behind the rows shown: no bar,
-- never an empty page, once the list has rows (ten bars on one shelf, the player, 2026-12-06)
tool:Home()
tool:Push(WC.AuctionBuying.front)
into("shelves")
into("shelves:7")
into("shelves:7:0")
for _ = 1, 600 do
	if tool:Top().progress(tool) == nil and #tool.items > 0 then break end
	frame()
end
local ordered0 = cat.ordered
local refreshPeak = 0
for i = 1, 3 do
	BROWSED[tool.items[i].id] = { up = 5, low = 10, at = NOW + i }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	refreshPeak = math.max(refreshPeak, measuredFrames(2))
end
local bars, emptied = 0, 0
settleBg(600, "browsed remake", function()
	refreshPeak = math.max(refreshPeak, measuredFrames(1))
	if tool:Top().progress(tool) then bars = bars + 1 end
	if #tool.items == 0 then emptied = emptied + 1 end
end, function() return cat.ordered > ordered0 end)
out.remade = ("%d bars, %d empty, sorted again %s, rows %s"):format(bars, emptied, tostring(cat.ordered > ordered0), tostring(#tool.items > 0))
-- the house's answers joined while the orders are being sorted: the sort begun again on the items as
-- they are, never finished over items changed under it (an item's cheapest may now be none)
do
	local o0 = cat.ordered
	BROWSED[tool.items[1].id] = { up = 4, low = 11, at = NOW + 10 }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	refreshPeak = math.max(refreshPeak, measuredFrames(1))
	local under = cat.orders and cat.orders.live == cat.live and "finished in a frame" or "under way"
	BROWSED[tool.items[2].id] = { up = 4, at = NOW + 11 }
	for _, fn in ipairs(BUS.AH_BROWSED or {}) do fn() end
	for _ = 1, 600 do
		if cat.orders and cat.orders.live == cat.live then break end
		refreshPeak = math.max(refreshPeak, measuredFrames(1))
	end
	out.join_mid_sort = ("%s, sorted %d times"):format(under, cat.ordered - o0)
end
-- another view chosen the first time: the rows shown stand, never a bar that moves the page, until its
-- own are made (the player: "it needs to be very stable")
local viewBars, viewEmpty, firstRows = 0, 0, tool.items
PAGE.pad.move(1, 0)
local changed = false
settleBg(300, "view switch", function()
	if tool:Top().progress(tool) then viewBars = viewBars + 1 end
	if #tool.items == 0 then viewEmpty = viewEmpty + 1 end
	if tool.items ~= firstRows and #tool.items > 0 then changed = true end
	refreshPeak = math.max(refreshPeak, measuredFrames(1))
end, function() return changed end)
out.view_switch = ("%d bars, %d empty, %s"):format(viewBars, viewEmpty, changed and "the new view's rows came" or "the rows never changed")
-- a scan kept while a list shows its rows: the new read is built and sorted behind them (no bar, never
-- an empty page), then the list is the new read's (every list emptied for a bar while the new one was
-- built, 2026-12-09)
do
	local newer = { taken = SCAN.taken + 3600, items = {} }
	for id, v in pairs(SCAN.items) do newer.items[id] = v end
	SCAN = newer
	for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
	local bars, emptied = 0, 0
	for _ = 1, 3000 do
		refreshPeak = math.max(refreshPeak, measuredFrames(1))
		if tool.header.progress.shown then bars = bars + 1 end
		if #tool.items == 0 then emptied = emptied + 1 end
		if not WC.AuctionBuying.Building() and tool:Top().progress(tool) == nil and tool.items[1].it == cat.items[tool.items[1].id] then break end
	end
	local row = tool.items[1]
	out.kept_behind = ("%d bars, %d empty, %s"):format(bars, emptied,
		cat.at == newer.taken and row and row.it == cat.items[row.id] and "the new read's rows" or "the old read's rows")
end
out.work_refresh_peak = refreshPeak
-- a house with no catalogue shown (another house's stands for none of it): the list waits on one bar,
-- from the catalogue's stages through its own rows made, only forward, never gone and back, never a
-- blank page meanwhile (a bar for the catalogue, then one from nothing for the rows: "double loading
-- bars", the player, 2026-12-09; and a second walk for the views' counts ran the rows' bar to its end
-- and began it again)
do
	local function stage() return select(4, tool:Top().progress(tool)) end
	local was = OPEN
	OPEN = "Neutral"
	tool:Later()
	local back, again, blank, stages, last, ended = 0, 0, 0, "", nil, false
	for _ = 1, 3000 do
		frame()
		local w = tool.wait
		if w then
			if ended then again = again + 1 end
			if last and w.f < last then back = back + 1 end
			last = w.f
			local st = stage()
			if st and stages:sub(-1) ~= tostring(st) then stages = stages .. st end
		else
			if last then ended = true end
			if #tool.items == 0 then blank = blank + 1 end
		end
		if ended and #tool.items > 0 and not WC.AuctionBuying.Building() then break end
	end
	-- the stages in order from the items entered; the rows' own a third only when
	-- their making outlasts the draw that begins it
	out.first_wait = ("%d back, %d again, %d blank, stages %s, rows %s"):format(back, again, blank,
		(stages == "12" or stages == "123") and "in order" or stages, tostring(#tool.items > 0))
	OPEN = was
	tool:Later()
	for _ = 1, 3000 do
		frame()
		if not WC.AuctionBuying.Reading() and not WC.AuctionBuying.Building() and not tool.wait and #tool.items > 0 then break end
	end
end
-- a newer scan kept while a house's first catalogue is built: the bar goes on forward to the one
-- begun, shown, then the newer one is built behind its rows (the bar began again from nothing,
-- 2026-12-09)
do
	local was, older = OPEN, SCAN
	OPEN = "Neutral"
	tool:Later()
	local back, again, last, ended, newer = 0, 0, nil, false, nil
	for _ = 1, 3000 do
		frame()
		local w = tool.wait
		if w then
			if ended then again = again + 1 end
			if last and w.f < last then back = back + 1 end
			last = w.f
			if not newer and w.f > 0 then
				newer = { taken = SCAN.taken + 7200, items = {} }
				for id, v in pairs(SCAN.items) do newer.items[id] = v end
				SCAN = newer
				for _, fn in ipairs(BUS.MARKET_SCAN or {}) do fn() end
			end
		elseif last then
			ended = true
		end
		if ended and not WC.AuctionBuying.Building() and WC.AuctionBuying.cat.at == (newer and newer.taken) then break end
	end
	out.newer_first = ("%d back, %d again, %s"):format(back, again,
		not newer and "no wait seen" or WC.AuctionBuying.cat.at == newer.taken and "the newer read shown" or "the newer read never shown")
	OPEN = was
	tool:Later()
	for _ = 1, 3000 do
		frame()
		if not WC.AuctionBuying.Reading() and not WC.AuctionBuying.Building() and not tool.wait and #tool.items > 0 then break end
	end
end
BROWSED = {}
out.whole_frames_end = #tool.list.rows
tool:Home()
tool:Push(WC.AuctionBuying.front)
into("sold")
out.sold_rows = #tool.items
-- An item's name, WC.Item's (ItemNames.lua): the game's answer where it holds the item; else the packed
-- one (WowCompanion_Items), asking nothing on a client in English; an item it lacks asked of the game,
-- once; in another language the packed name at once and the game asked for its own, the page shown
-- drawn again with it as it arrives
WowCompanionItems = { Get = function(id)
	if id == 6666 then return "Packed Pelt", 3, 12 end
	if id == 4234 then return "Packed Leather", 1, 1 end
end }
out.packed_game_first = WC.ItemName(4234)
local asks0 = ASKS or 0
out.packed_name = WC.ItemName(6666)
out.packed_asks = (ASKS or 0) - asks0
out.packed_lacks = WC.ItemName(6665)
WC.ItemName(6665)
LOCALE = "deDE"
do
	local was = OPEN
	OPEN = "Horde"
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(6666))
	settleBg(120, "locale buy place")
	local before = tool:Top().title
	out.packed_asks_after = (ASKS or 0) - asks0
	NAMES[6666] = "Gepacktes Fell"
	for _, r in ipairs(REGIONS) do
		if r.scripts.OnEvent and r.events and r.events.ITEM_DATA_LOAD_RESULT then r.scripts.OnEvent(r, "ITEM_DATA_LOAD_RESULT", 6666, true) end
	end
	arrivalsPeak = math.max(arrivalsPeak, measuredFrames(2))
	out.work_arrivals_peak = arrivalsPeak
	out.packed_locale = before .. " > " .. tool:Top().title
	NAMES[6666] = nil
	tool:Home()
	OPEN = was
end
LOCALE, WowCompanionItems = nil, nil
-- bid only in the read: in the catalogue with no price, last by cheapest and said so; its Buy page away
-- a row counting them; its preview saying how many
do
	local X = WC.AuctionBuying
	local it = X.cat.items[9996]
	out.bid_cat = it and ("%d %s"):format(it.up, tostring(it.low)) or "not in the catalogue"
	local rows = X.viewRows("cheap", function(i) return i.class == 7 and i.sub == 0 end)
	local last = rows[#rows]
	out.bid_last = last and ("%s %s"):format(last.key, tostring(last.right)) or "none"
	-- away from the house its Buy page is not open: the page goes back to the Counter
	OPEN = nil
	tool:Home()
	tool:Push(X.BuyPlace(9996))
	out.bid_away = tool:Top().id
	local real, said = tool.Lines, nil
	tool.Lines = function(self, lines) said = lines return real(self, lines) end
	local track, tracked = tool.Ago
	tool.Ago = function(at) tracked = at return track(at) end
	local _, age = X.front.head(tool)
	assert(tracked == SCAN.taken and age == WC.Style.Ago(tracked))
	tracked = nil
	X.Preview(tool, 9996)
	assert(tracked == SCAN.taken and said[1].value == WC.Style.Ago(tracked))
	tracked = nil
	local _, note = X.PostDepth({ id = 9996, each = 1 }, tool.Ago)
	assert(tracked == SCAN.taken and note:find(WC.Style.Ago(tracked), 1, true))
	tool.Ago, tool.Lines = track, real
	local t = {}
	for _, l in ipairs(said or {}) do if l.text == "Bid only" then t[#t + 1] = l.value end end
	out.bid_preview = table.concat(t, ",")
	OPEN = "Horde"
end
-- The panel's parts by what they measure (the player's photo, 2026-12-06: a pattern's tooltip on Sell,
-- "big tooltips explode your layout"): with the longest tooltips the game has (a pattern: the recipe's
-- lines and its product's; a set piece: its set's pieces and bonuses; a long Use text) and with none,
-- at every height a panel has, the lines said and the chart are the same as with no item, nothing lies
-- under the panel's foot, and the item is whole or scrolled to its end within its own area.
do
	local function words(n) return ("word "):rep(n) end
	TOOLTIPS.pattern = { { leftText = "Pattern: Earthenweave Crown", type = 22 }, { leftText = "", type = 1 },
		{ leftText = "Earthenweave Crown" }, { leftText = "Binds when equipped" }, { leftText = "Head", rightText = "Cloth" },
		{ leftText = "64 Armor" }, { leftText = "+18 Spirit" },
		{ leftText = "Equip: Increases healing done by up to 40 and damage done by up to 14 for all magical spells and effects." },
		{ leftText = "Requires Level 56" }, { leftText = "You haven't collected this appearance" },
		{ leftText = "Use: Teaches you how to craft Earthenweave Crown." },
		{ leftText = "Bolt of Runecloth (6), Essence of Earth (3), Rune Thread" }, { leftText = "Requires Tailoring (260)" } }
	TOOLTIPS.setpiece = { { leftText = "Lawbringer Chestguard", type = 22 }, { leftText = "Binds when picked up" },
		{ leftText = "Chest", rightText = "Plate" }, { leftText = "749 Armor" }, { leftText = "+8 Strength" }, { leftText = "+26 Stamina" },
		{ leftText = "+21 Intellect" }, { leftText = "+13 Spirit" }, { leftText = "+7 Fire Resistance" }, { leftText = "Durability 165 / 165" },
		{ leftText = "Classes: Paladin" }, { leftText = "Requires Level 60" },
		{ leftText = "Equip: Increases damage and healing done by magical spells and effects by up to 9." },
		{ leftText = "Equip: Improves your chance to get a critical strike with spells by 1%." }, { leftText = "", type = 1 },
		{ leftText = "Lawbringer Armor (0/8)" }, { leftText = "Lawbringer Belt" }, { leftText = "Lawbringer Boots" },
		{ leftText = "Lawbringer Bracers" }, { leftText = "Lawbringer Chestguard" }, { leftText = "Lawbringer Gauntlets" },
		{ leftText = "Lawbringer Helm" }, { leftText = "Lawbringer Legplates" }, { leftText = "Lawbringer Spaulders" }, { leftText = "", type = 1 },
		{ leftText = "(3) Set: Increases the chance of triggering a Judgement of Light heal by 20%." },
		{ leftText = "(5) Set: Improves your chance to get a critical strike with spells by 1%." },
		{ leftText = "(8) Set: Gives the Paladin a chance on every melee hit to heal your party for 189 to 211." } }
	TOOLTIPS.longuse = { { leftText = "Tome of Many Words", type = 22 }, { leftText = "Unique" },
		{ leftText = "Use: " .. words(120) }, { leftText = "\"" .. words(60) .. "\"" } }
	TOOLTIPS.plain = { { leftText = "Heavy Leather", type = 22 } }
	local detail = tool.detail
	local was = detail:GetHeight()
	local kept = { PLAN = PLAN, LISTINGS = LISTINGS, visit = WC.AuctionVisit, hovered = tool.hovered }
	WC.AuctionVisit = function() return {} end
	WRAPS = true
	-- what the panel says and where: its lines' words in order, its chart, the lowest top of anything shown in it
	local function laid()
		local said, lowest = {}, 0
		local real = tool.Lines
		tool.Lines = function(self, lines)
			for _, l in ipairs(lines) do said[#said + 1] = tostring(l.text) .. "=" .. tostring(l.count or l.value) end
			return real(self, lines)
		end
		tool:Draw()
		tool.Lines = real
		for _, r in ipairs(REGIONS) do
			if r.parent == tool.facts.content and r.kind == "FontString" and r:IsVisible() and r.points[1] and r.points[1][2] == r.parent then
				lowest = math.min(lowest, (tool.facts.scroll.points[1][5] or 0) + (r.points[1][5] or 0))
			end
		end
		return table.concat(said, "|"), tool.chart:IsShown() and tool.chart:GetHeight() or nil, lowest
	end
	local faults, seen = {}, { whole = 0, scrolled = 0, none = 0 }
	local function fault(...) if #faults < 8 then faults[#faults + 1] = table.concat({ ... }, " ") end end
	local function walk(where, key, link)
		for high = 140, 640, 20 do
			detail:SetHeight(high)
			local at = ("%s %s %d:"):format(where, link, high)
			-- with no item: the panel's own parts
			local itemTip = WC.Style.ItemTip
			WC.Style.ItemTip = function() return {} end
			tool.chosen = key
			local bare, bareChart = laid()
			WC.Style.ItemTip = itemTip
			local said, chart, lowest = laid()
			if (chart ~= nil) ~= (bareChart ~= nil) then fault(at, "the chart", chart and "came" or "went", "with the item") end
			if chart and chart < 110 then fault(at, "the chart under its least") end
			local area, block = tool.itemArea, tool.itemBlock
			local whole = WC.Style.TipHeight(WC.Style.ItemTip(link), tool.detailWidth - WC.ScrollBar.ROOM)
			if area.shown then
				local top = area.points[1][5]
				if top - area.h < -high then fault(at, "the item's area runs under the panel's foot") end
				-- under the panel's last line (one line of words, 16 with the 8 under it) by the item's gap
				if top > lowest - 16 - 8 - 12 then fault(at, "the item's area over the panel's lines or against them") end
				if chart and top > -chart then fault(at, "the item's area over the chart") end
				if area.h == whole then
					seen.whole = seen.whole + 1
					if tool.itemMore.shown then fault(at, "whole, and shaded as if more were under it") end
				else
					seen.scrolled = seen.scrolled + 1
					if area.h > whole then fault(at, "the item's area taller than the item") end
					if not tool.itemMore.shown then fault(at, "more under it and no shade") end
					-- the wheel reaches its last line, and no further
					for _ = 1, 200 do area.scripts.OnMouseWheel(area, -1) end
					if area:GetVerticalScroll() ~= whole - area.h then fault(at, "the wheel ends", tostring(area:GetVerticalScroll()), "of", tostring(whole - area.h)) end
					if tool.itemMore.shown then fault(at, "at its end and still shaded") end
					-- the same item drawn again keeps its place; another begins at its top
					tool:Draw()
					if area:GetVerticalScroll() ~= whole - area.h then fault(at, "a draw lost its place") end
				end
				if not (block.left[1] and block.left[1].shown) then fault(at, "its area with no lines") end
			else
				seen.none = seen.none + 1
				if block.left[1] and block.left[1].shown then fault(at, "its lines with no area") end
				if chart ~= bareChart then fault(at, "no item, and the chart not as with none") end
			end
		end
	end
	tool:Home()
	OPEN = "Horde" -- Sell is the house's
	for _, link in ipairs({ "pattern", "setpiece", "longuse", "plain" }) do
		PLAN = { { key = "k", id = 4234, link = link, name = link, q = 20, p = 185, post = true, deposit = 12 } }
		LISTINGS = { { auction = 7, id = 4234, link = link, units = 20, each = 185, status = "active", left = 7000 } }
		tool:Home()
		tool:Draw()
		for _, it in ipairs(tool.items) do if it.key == "selling" then tool:Push(it.dest.place) end end
		walk("Sell", "sell:k", link)
		tool:Home()
		for _, it in ipairs(tool.items) do if it.key == "yours" then tool:Push(it.dest.place) end end
		walk("Posts", "auction:7", link)
	end
	-- another item begins at its top
	detail:SetHeight(560)
	PLAN = { { key = "a", id = 4234, link = "setpiece", name = "a", q = 1, p = 185, post = true }, { key = "b", id = 4234, link = "pattern", name = "b", q = 1, p = 185, post = true } }
	tool:Home()
	for _, it in ipairs(tool.items) do if it.key == "selling" then tool:Push(it.dest.place) end end
	tool.chosen = "sell:a"
	tool:Draw()
	tool.itemArea.scripts.OnMouseWheel(tool.itemArea, -1)
	local moved = tool.itemArea:GetVerticalScroll()
	tool.chosen = "sell:b"
	tool:Draw()
	out.item_scroll_next = ("%s then %s"):format(tostring(moved > 0), tostring(tool.itemArea:GetVerticalScroll()))
	out.panel_layout = #faults == 0 and "held" or table.concat(faults, "; ")
	out.panel_layout_seen = ("%s %s %s"):format(tostring(seen.whole > 0), tostring(seen.scrolled > 0), tostring(seen.none > 0))
	WRAPS = nil
	PLAN, LISTINGS, WC.AuctionVisit = kept.PLAN, kept.LISTINGS, kept.visit
	detail:SetHeight(was)
	tool:Home()
end
-- The one rule ("dim means can't act now", whole-row disabled look, dim rows are not cursor stops,
-- doors/rows that open to read are usable stops): for each press of the tab, each refusing state
-- planted: an action row without `go` is dim, inert, has no press, is skipped by cursor walk (cursor
-- moves off it to the nearest usable row, or nil with `scroll` shown if none), ignores mouse clicks
-- and shows no hover light; unplanted, it is usable again.
do
	local faults = {}
	local function itemBy(key)
		for _, it in ipairs(tool.items) do if it.key == key then return it end end
	end
	-- the cursor put on a row, the read its selection asked answered
	local function at(key)
		tool.chosen = key
		tool:Draw()
		settleSell()
		return itemBy(key), tool.list:RowOf(key)
	end
	-- walk every usable row top-to-bottom and back bottom-to-top: must never stop on a row that is no
	-- stop (a dim thing is one, to read: the player, 2026-12-08) and must visit every stop
	local function checkWalk(tag)
		local n = #tool.items
		local want, visited = {}, {}
		for _, it in ipairs(tool.items) do
			if WC.Row.IsStop(it) then want[#want + 1] = it.key end
		end
		tool:Move(-math.max(1, n))
		local function record()
			if tool.chosen then
				local it = tool:Chosen()
				if not WC.Row.IsStop(it) then
					faults[#faults + 1] = tag .. ": cursor landed on dim row " .. tostring(tool.chosen)
				end
				if not visited[tool.chosen] then CHECK_ROW_INPUT(tool, pad) end
				visited[tool.chosen] = true
			end
		end
		record()
		for _ = 1, n + 2 do pad.move(0, 1) record() end
		for _ = 1, n + 2 do pad.move(0, -1) record() end
		if #want == 0 then
			if tool.chosen ~= nil then faults[#faults + 1] = tag .. ": chose " .. tostring(tool.chosen) .. " with no usable row" end
			if not (pad.first() == tool.page.scroll and tool.page.scroll:IsShown()) then
				faults[#faults + 1] = tag .. ": no valid shown stop for Blizzard cursor"
			end
		else
			for _, k in ipairs(want) do
				if not visited[k] then faults[#faults + 1] = tag .. ": walk missed usable row " .. k end
			end
		end
	end
	local function holds(name, key, plant, word, unplant)
		plant()
		local it, row = at(key)
		if not it then faults[#faults + 1] = name .. ": no row " .. key return unplant() end
		if not row or row.dim ~= (it.kind ~= "thing") then faults[#faults + 1] = name .. ": wrong row appearance" end
		if WC.Row.Action(it) then faults[#faults + 1] = name .. ": its row still has a press" end
		if WC.Row.Cant(it) ~= word then faults[#faults + 1] = ("%s: cant is %s, wanted %s"):format(name, tostring(WC.Row.Cant(it)), word) end
		-- a thing is still a stop to read (the player, 2026-12-08: greyed "but you could see what was
		-- there"), its press none; any other row that cannot act is no stop and inert
		local thing = it.kind == "thing"
		if not thing and (tool.chosen == key or (row and (row.chosen or row.lamp:IsShown()))) then
			faults[#faults + 1] = name .. ": cursor stayed on dim row"
		end
		if not thing and row and not row.inert then faults[#faults + 1] = name .. ": dim row not inert" end
		-- with mouse: a row no stop has no hover light and ignores a click; a thing's click selects, never presses
		local wasMouse = WC.Mouse
		WC.Mouse = function() return true end
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(true) end
		if not thing and row and row.hoverLight and row.hoverLight:IsShown() then faults[#faults + 1] = name .. ": dim row has hover light" end
		local n0, before = #PRESSED, tool.chosen
		if row and row.scripts.OnClick then row.scripts.OnClick(row, "LeftButton") end
		if #PRESSED ~= n0 or (not thing and tool.chosen ~= before) then faults[#faults + 1] = name .. ": mouse click on dim row acted" end
		WC.Mouse = wasMouse
		for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(false) end
		checkWalk(name)
		unplant()
		it, row = at(key)
		if not (it and WC.Row.Action(it)) or (row and row.dim) or tool.chosen ~= key then
			faults[#faults + 1] = name .. ": unplanted, not usable again"
		end
	end
	local function plant(what, word) return function() CANT[what] = word end, word, function() CANT[what] = nil end end
	PLAN = { { key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 32, p = 185, post = true, deposit = 12 },
		{ key = "2318", id = 2318, link = "L2318", name = "Light Leather", q = 15, p = 110, post = true, deposit = 6 } }
	MARKS, ASK, UNITS, LASTS, NOLOOKS, FAILED, LOOKING, POSTING, PENDING, THROTTLED = {}, {}, {}, {}, nil, nil, nil, nil, nil, nil
	LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, total = 3700, status = "active", left = 7000 } }
	OPEN, GOLD = "Horde", 100000
	tool:Home()
	-- the Counter's Scan: away, a scan being read, the server's wait, and any word of Market's
	holds("scan, planted", "scan", plant("scan", "Busy"))
	holds("scan, away", "scan", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
	local reading, wait = WC.Market.Reading, WC.Market.ScanWait
	holds("scan, one being read", "scan", function() WC.Market.Reading = function() return 0 end end, "Reading", function() WC.Market.Reading = reading end)
	holds("scan, the server's wait", "scan", function() WC.Market.ScanWait = function() return 125 end end, "Wait 2:05", function() WC.Market.ScanWait = wait end)
	-- Counter front away from every service: readable doors stay stops, Scan and Send skipped
	do
		local wasOpen, wasMail = OPEN, MAILOPEN
		OPEN, MAILOPEN = nil, false
		tool:Draw()
		checkWalk("counter away")
		MAILOPEN = true
		tool:Draw()
		if tool.list:RowOf("send").dim then faults[#faults + 1] = "counter: send dim at mailbox" end
		checkWalk("counter at mailbox")
		OPEN, MAILOPEN = wasOpen, wasMail
		tool:Draw()
	end
	-- Sell: busy/planted at house are dim & skipped; away from the house Sell is not open
	local function into(key) tool:Home() tool.chosen = key tool:Draw() pad.crossDown() end
	into("selling")
	holds("sell, planted", "sell:4234", plant("post", "Busy"))
	holds("sell, a purchase out", "sell:4234", function() PENDING = { id = 1, n = 1, state = "sent" } end, "Busy", function() PENDING = nil end)
	holds("sell, another post out", "sell:4234", function() POSTING = { link = "L2318", state = "sent" } end, "Busy", function() POSTING = nil end)
	-- the house left: Sell is left for the Counter, where Sell and Buy are dim doors (no stop)
	OPEN = nil
	tool:Draw()
	local sellDoor, buyDoor = tool.list:RowOf("selling"), tool.list:RowOf("buying")
	if not (tool:Top().id == "counter" and sellDoor and sellDoor.dim and buyDoor and buyDoor.dim
		and tool.chosen ~= "selling" and tool.chosen ~= "buying" and sellDoor.entry.detail == "At the auction house") then
		faults[#faults + 1] = "sell, away: the page should go back to the Counter, Sell and Buy dim doors saying where they open"
	end
	checkWalk("counter away")
	OPEN = "Horde"
	into("selling")
	-- a row that is not the cursor's is dim with it (its question asked as it is drawn)
	-- (the reads the selections before asked come in first: a row being read waits, it is not refused)
	settleSell()
	CANT.post = "Busy"
	at("sell:4234")
	local refused = tool.list:RowOf("sell:2318")
	if refused.dim or WC.Row.Action(refused.entry) or WC.Row.Cant(refused.entry) ~= "Busy" then faults[#faults + 1] = "Busy must disable only Post" end
	CANT.post = nil
	at("sell:4234")
	if tool.list:RowOf("sell:2318").dim then faults[#faults + 1] = "sell: a row not under the cursor stayed dim" end
	-- a held-back row acts (Put back): never dim, its word "held"
	MARKS["2318"] = "hold"
	local held, heldRow = at("sell:2318")
	if heldRow.dim or not WC.Row.Action(held) or not held.detail:find("^held by you") then faults[#faults + 1] = "sell: a held-back row is dim, or has no Put back, or no word" end
	MARKS["2318"] = nil
	tool.chosen = "sell:4234"
	tool:Draw(); settleSell()
	pad.menu()[1][2]()
	CANT.post = "Gold"
	at("sell:4234")
	local post = assert(tool.formList:RowOf("post"))
	assert(post.dim and post.inert and WC.Row.Cant(post.entry) == "Gold" and not WC.Row.Action(post.entry))
	post:GetScript("OnClick")(post, "LeftButton")
	CANT.post = nil
	pad.circle()
	-- Posts: at house Cancel can be dim/skipped; away from house Posts rows are readable stops (no Cancel press)
	into("yours")
	holds("cancel, planted", "auction:7", plant("cancel", "Gold"))
	holds("cancel, a purchase out", "auction:7", function() PENDING = { id = 1, n = 1, state = "sent" } end, "Busy", function() PENDING = nil end)
	OPEN = nil
	local awayPost, awayPostRow = at("auction:7")
	if not (awayPost and not awayPostRow.dim and not WC.Row.Action(awayPost) and tool.chosen == "auction:7") then
		faults[#faults + 1] = "posts, away: active row should be a readable stop with no Cancel"
	end
	checkWalk("posts away")
	OPEN = "Horde"
	-- Buy: a commodity's Buy, a listing's, a bid; and non-commodity away (0 usable rows: valid scroll stop)
	LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(4234))
	ANSWER_ITEM(4234); tool:Draw()
	holds("buy, planted", "buy", plant("buy", "Busy"))
	holds("buy, short of gold", "buy", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
	holds("buy, a post out", "buy", function() POSTING = { link = "L2318", state = "sent" } end, "Busy", function() POSTING = nil end)
	holds("buy, none up", "buy", function() LOOK.rows = {} end, "None up", function() LOOK.rows = { { each = 179, units = 12 } } end)
	-- non-commodity before its look (the read's rows alone): all rows dim (0 usable rows), cursor nil,
	-- scroll shown & held
	LOOK = nil
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(8888))
	checkWalk("non-commodity buy before its look (all dim)")
	if not (HELD == tool.page.scroll and tool.page.content.ignored == true) then
		faults[#faults + 1] = "page one-stop: scroll must be held and content ignored"
	end
	OPEN = "Horde"
	LOOK = { id = 9999, commodity = false, full = true, rows = { { each = 95, units = 1, auctionID = 501, link = "cinch-monkey", left = 2, minBid = 40 },
		{ each = 120, units = 1, auctionID = 502, link = "cinch-monkey", left = 2 } },
		bids = { { minBid = 50, auctionID = 601, link = "cinch-monkey", left = 2, mine = true },
			{ minBid = 60, auctionID = 602, link = "cinch-monkey", left = 2 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(9999))
	ANSWER_ITEM(9999); tool:Draw()
	if tool.list:RowOf("bid:601").dim or tool.list:RowOf("bid:601").entry.dest or WC.Row.Cant(tool.list:RowOf("bid:601").entry) ~= "Yours" or not tool.list:RowOf("bid:602").entry.action then
		faults[#faults + 1] = "bid-only listing: own readable, other accepts a bid"
	end
	checkWalk("gear listings with own bid")
	holds("a listing, planted", "listing:501", plant("buy", "Busy"))
	holds("a listing, short of gold", "listing:501", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
	-- one listing being bought: every other is dim while it is out, its own row waits (never dim)
	PENDING = { id = 9999, n = 1, state = "sent", auctionID = 501 }
	at("listing:502")
	local other = tool.list:RowOf("listing:502")
	local mine = tool.list:RowOf("listing:501")
	if other.dim or mine.dim or WC.Row.Action(mine.entry) or WC.Row.Action(other.entry) or tool.chosen ~= "listing:502" then
		faults[#faults + 1] = "a purchase out: a listing lost selection or allowed another purchase"
	end
	PENDING = nil
	at("listing:501")
	pad.menu()[1][2]()
	for _, why in ipairs({"Busy","Gold"}) do
		CANT.buy = why
		tool:Draw()
		local row = tool.formList:RowOf("place")
		assert(row.dim and row.inert and WC.Row.Cant(row.entry)==why and not WC.Row.Action(row.entry))
	end
	CANT.buy = nil
	tool:Draw()
	assert(WC.Row.Action(tool.formList:RowOf("place").entry))
	-- Whole-row disabled look check (Style.List's applyRowDim): every element of a row greyed/desaturated
	-- when dim (never gold/bronze), and cleanly restored when dim is removed
	do
		local parent = CreateFrame("Frame")
		parent:SetSize(400, 300)
		local l = WC.Style.List(parent, function() end, function() end)
		local coins = STYLE_MONEY(10203)
		local entries = { { key = "a", name = "Item " .. coins, detail = "Detail " .. coins, right = coins,
			icon = 134400, chevron = true, bar = 0.5, mark = { 1, 0.82, 0 },
			money = { copper = 10203, active = 1 }, number = { text = "5" }, field = "search" } }
		local function fill(row, e)
			row:SetLines(e.name, e.detail)
			row:SetIcon(e.icon)
			row:SetRight(e.right)
			row:SetChevron(true)
			row:SetBar(e.bar)
			row:SetMark(e.mark)
			row:SetMoney(e.money)
			row:SetNumber(e.number)
			row:SetField(e.field)
			row:SetChosen(true)
			row:SetDim(e.dim)
		end
		local function eqRGB(c, r, g, b)
			return c and math.abs(c[1] - r) < 0.01 and math.abs(c[2] - g) < 0.01 and math.abs(c[3] - b) < 0.01
		end
		local gr, gg, gb = GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b
		entries[1].dim = true
		l:Lay(entries, 0, 0, 0, false, fill, true)
		l:View(0, 300)
		local r = l.painted[1]
		if not (r.icon.desat and r.icon:GetAlpha() < 0.7) then faults[#faults + 1] = "dim look: icon not desaturated and dimmed" end
		if not eqRGB(r.text.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: name not GRAY_FONT_COLOR" end
		if not eqRGB(r.detail.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: detail not GRAY_FONT_COLOR" end
		if not eqRGB(r.right.textColor, gr, gg, gb) then faults[#faults + 1] = "dim look: right not GRAY_FONT_COLOR" end
		if not (r.right.text:find(":128:128:128|t", 1, true) and r.text.text:find(":128:128:128|t", 1, true)) then
			faults[#faults + 1] = "dim look: inline coins not dimmed"
		end
		if not (r.chevron.desat and eqRGB(r.chevron.vertexColor, gr, gg, gb) and (r.chevron.vertexColor[4] or 1) < 0.7) then
			faults[#faults + 1] = "dim look: chevron not greyed and dimmed"
		end
		if r.lamp:IsShown() then faults[#faults + 1] = "dim look: lamp shown on dim row" end
		if not (eqRGB(r.rule.vertexColor, gr, gg, gb) and (r.rule.vertexColor[4] or 1) < 0.14) then
			faults[#faults + 1] = "dim look: hairline not quieter grey"
		end
		if r.band:GetAlpha() >= 1 then faults[#faults + 1] = "dim look: band not quieter" end
		if not (eqRGB(r.bar.vertexColor, gr, gg, gb) and (r.bar.vertexColor[4] or 1) < 0.28) then
			faults[#faults + 1] = "dim look: bar not quieter grey"
		end
		if not (eqRGB(r.mark.vertexColor, gr, gg, gb) and (r.mark.vertexColor[4] or 1) < 1) then
			faults[#faults + 1] = "dim look: mark not quieter grey"
		end
		for i, c in ipairs(r.money.cells) do
			if not (eqRGB(c.n.textColor, gr, gg, gb) and c.icon.desat and eqRGB(c.icon.vertexColor, gr, gg, gb)) then
				faults[#faults + 1] = "dim look: money cell " .. i .. " not greyed"
			end
		end
		if not (eqRGB(r.number.n.textColor, gr, gg, gb) and r.number.back:GetAlpha() < 1) then
			faults[#faults + 1] = "dim look: number cell not greyed"
		end
		if not r.inert then faults[#faults + 1] = "dim look: row not inert" end
		-- remove dim on the exact same pooled row: every element restores cleanly
		entries[1].dim = false
		r:SetDim(false)
		if r.icon.desat or r.icon:GetAlpha() ~= 1 then faults[#faults + 1] = "undim look: icon did not restore" end
		if eqRGB(r.text.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: name stayed grey" end
		if eqRGB(r.detail.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: detail stayed grey" end
		if eqRGB(r.right.textColor, gr, gg, gb) then faults[#faults + 1] = "undim look: right stayed grey" end
		if r.right.text ~= coins or r.text.text ~= entries[1].name then faults[#faults + 1] = "undim look: inline coins not restored" end
		if r.chevron.desat or eqRGB(r.chevron.vertexColor, gr, gg, gb) then faults[#faults + 1] = "undim look: chevron stayed grey" end
		if r.band:GetAlpha() ~= 1 then faults[#faults + 1] = "undim look: band did not restore" end
		for i, c in ipairs(r.money.cells) do
			if c.icon.desat or eqRGB(c.icon.vertexColor, gr, gg, gb) then faults[#faults + 1] = "undim look: money coin " .. i .. " stayed grey" end
		end
		if r.inert then faults[#faults + 1] = "undim look: row stayed inert" end
	end
	-- Refresh (square) is gone while a look is out
	LOOK = { id = 3820, commodity = true, full = true, rows = { { each = 179, units = 12 } } }
	tool:Home()
	tool:Push(WC.AuctionBuying.BuyPlace(3820))
	tool:Draw()
	local function refresh()
		local entry = pad.menu()[1]
		assert(entry[1]=="Refresh" and not pad.squareLabel())
		return entry
	end
	assert(refresh().off(), "no duplicate read during entry")
	ANSWER_ITEM(3820)
	tool:Draw()
	assert(not refresh().off())
	refresh()[2]()
	tool:Draw()
	assert(refresh().off(), "duplicate read offered")
	ANSWER_ITEM(3820)
	tool:Draw()
	assert(not refresh().off())
	-- a post's hold waits on the house's throttle: held its time it is not yet to be let go, and let
	-- go then it posts nothing; ready, it says Release and posts
	LOOK = nil
	into("selling")
	at("sell:4234")
	local n = #PRESSED
	THROTTLED = true
	CROSS_DOWN()
	BASE = BASE + 1
	local waiting = prompt("PAD1")
	THROTTLED = nil
	local ready = prompt("PAD1")
	THROTTLED = true
	CROSS_UP()
	THROTTLED = nil
	out.throttle_hold = ("%s|%s|%d"):format(tostring(waiting), tostring(ready), #PRESSED - n)
	out.rule_faults = table.concat(faults, "; ")
	tool:Home()
end
return out
