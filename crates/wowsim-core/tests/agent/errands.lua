-- the errands of the player's photo (2026-12-10, "Penny tonight"), each kind, each after another, as
-- Errands.lua holds them; their state is Errands.lua's own (its offers block), away from the house
local E = WC.Errands
local LIST = {
	{ id = 1, text = "Cancel both Light Feather lots", place = { nearest = "auction" }, added = 0,
		done = { cancelled = { item = 17056, auctions = { 11, 12 }, got = {} } } },
	{ id = 2, text = "Collect the 400 Light Feathers", needs = { 1 }, place = { nearest = "mailbox" }, added = 0,
		done = { have = { item = 17056, count = 400, mail = "auction" } } },
	{ id = 3, text = "Post 400 Light Feathers at 1s 96c", needs = { 2 }, place = { nearest = "auction" }, added = 0,
		done = { posted = { item = 17056, count = 400, each = 196, length = 2 } } },
	{ id = 4, text = "Buy 200 Raw Sunscale Salmon at most 143c", place = { nearest = "auction" }, added = 0,
		done = { bought = { item = 13756, count = 200, limit = 143 } } },
	{ id = 5, text = "Post 200 Raw Sunscale Salmon at 1s 89c", needs = { 4 }, place = { nearest = "auction" }, added = 0,
		done = { posted = { item = 13756, count = 200, each = 189, length = 3 } } },
	{ id = 6, text = "Buy 170 Tender Crab Meat at most 425c", place = { nearest = "auction" }, added = 0,
		done = { bought = { item = 12206, count = 170, limit = 425 } } },
}
E.List = function() return LIST end
E.Get = function(id) for _, e in ipairs(LIST) do if e.id == id then return e end end end
E.Remove = function() end
E.Pressing = function(e) PRESSING = e.id end
local MAIL_OPEN = false
WC.Mail.Open = function() return MAIL_OPEN end
local entries = {}
for i, e in ipairs(LIST) do entries[i] = { to = "errand:" .. e.id, label = "an agent's words" } end
PANEL({ title = "Penny tonight", sections = { { kind = "list", label = "Errands", entries = entries } } })
local K = WC.Kept("Panels/Panel")
local list = K.list
local problems = {}
local function bad(fmt, ...) problems[#problems + 1] = fmt:format(...) end

-- a row's words inside it: the name never under its value's width; a value beside the name only with the
-- name's room left, else its own line as wide as the words; a state row's columns fixed
local function fits(row, key)
	local lead = 12 + (row.iconed and row.iconSize + 8 or 0)
	local words = list.width - lead - list.tail
	if row.state then
		local z = WC.Style.StateRow.Sizes()
		if row.text.w + z.count > words then bad("%s: its name and count overflow (%d of %d)", key, row.text.w + z.count, words) end
		if row.stateWords.w + 8 + z.away > words then bad("%s: its state's words overflow", key) end
		if row.right.shown then bad("%s: a state row shows a value column", key) end
		return
	end
	if not (row.right.shown and (row.right.text or "") ~= "") then return end
	local vw = row.right:GetStringWidth()
	local point = row.right.points[1] and row.right.points[1][1]
	if point == "RIGHT" then
		if row.text.w + vw + 12 > words then bad("%s: name and value overflow beside each other", key) end
		if row.text.w < vw then bad("%s: the value squeezes the name (%d under %d)", key, row.text.w, vw) end
	elseif row.right.w > words then
		bad("%s: a value under the name overflows the row", key)
	end
end

-- each row: the Errands tab's own row for the errand (WC.Errands.Row as the tab's front draws it), painted
-- with its name and its ring, its state's words, count and distance
for i, e in ipairs(LIST) do
	if e.done.posted then assert(WC.Trade.Lengths()[e.done.posted.length], "invalid posted duration") end
	local tab = WC.Row.Display(E.Row(e, E.Away(e), "errand:"), {}, i)
	local it = K.built.items[i]
	for _, f in ipairs({ "kind", "name", "icon", "atlas", "iconSize" }) do
		if it[f] ~= tab[f] then bad("errand %d: %s is %s, the tab's %s", e.id, f, tostring(it[f]), tostring(tab[f])) end
	end
	for _, f in ipairs({ "words", "tone", "count", "away" }) do
		if not (it.state and it.state[f] == tab.state[f]) then
			bad("errand %d: its state's %s is %s, the tab's %s", e.id, f, tostring(it.state and it.state[f]), tostring(tab.state[f]))
		end
	end
	if (it.action and it.action.words) ~= (tab.action and tab.action.words) or WC.Row.Cant(it) ~= WC.Row.Cant(tab) then bad("errand %d: its verb differs from the tab's", e.id) end
	if tostring(it.tint and table.concat(it.tint, ",")) ~= tostring(tab.tint and table.concat(tab.tint, ",")) then bad("errand %d: its tint differs", e.id) end
	local row = list.painted[i]
	if not row then bad("errand %d: not painted", e.id)
	else
		if row.text.text ~= e.text then bad("errand %d: painted name %s", e.id, tostring(row.text.text)) end
		if not (row.icon and row.icon.shown and row.icon.atlas == tab.icon) then bad("errand %d: no ring painted", e.id) end
		if row.stateWords.text ~= tab.state.words or row.count.text ~= (tab.state.count or "") or row.distance.text ~= tab.state.away then
			bad("errand %d: painted state %s|%s|%s", e.id, tostring(row.stateWords.text), tostring(row.count.text), tostring(row.distance.text))
		end
		fits(row, "errand " .. e.id)
	end
end
-- the waits and the order say themselves as the tab says them: the step it is after, the place
if K.built.items[2].state.words ~= "After: Cancel both Light Feather lots" then bad("a wait: %s", K.built.items[2].state.words) end
if K.built.items[4].state.words ~= "Auction house" then bad("a buy away: %s", K.built.items[4].state.words) end

local post = WC.Pages.Resolve("errand:3", {})
local subject = false
for _, it in ipairs(post.items) do if WC.Row.Address(it) == "item:17056" then subject = true end end
assert(subject, "post missing from Related")
-- A saved macro cannot replace the errand's press, even after its errand is removed.
for _, target in ipairs({ "errand:1", "errand:9000", "item:8170" }) do
	local entry = { to = target, macro = "/run unrelated()", label = "Custom" }
	for _, section in ipairs({ { kind = "plan", steps = { entry } }, { kind = "list", entries = { entry } } }) do
		local row = WC.PanelBuild.Build({ sections = { section } }).items[1]
		assert(not (row.action and row.action.macro), "macro replaced an addressed row")
		if target == "errand:1" then
			assert(row.name == LIST[1].text and row.e == LIST[1] and not row.dest)
		else
			assert(row.dest.to == target)
		end
	end
end
-- Choosing a buy in the panel starts its quote. Redrawing that selection shares the read.
do
	local reads, open = {}, WC.Market.Open
	WC.Market.Open = function() return "Horde" end
	WC.Trade.LookItem = function(id) reads[#reads + 1] = id end
	WC.Trade.CanCancel = function() return false, "Reading" end
	WC.Trade.Cancelling = function() end
	PANEL({ title = "Buy", sections = {
		{ kind = "plan", steps = { { to = "errand:4" }, { to = "errand:6" } } } } })
	FOCUS_PANEL()
	assert(#reads == 1 and reads[1] == 13756, "entering on a buy did not request its listings")
	select(2, WC.Panel.Page()).move(0, 1)
	assert(#reads == 2 and reads[2] == 12206, "moving to a buy did not request its listings")
	WC.Panel.OnChoose(WC.Panel.Chosen())
	assert(#reads == 2)
	WC.Market.Open = open
	WC.Panel.Close()
end
-- nothing anywhere joined with " · "
for _, r in ipairs(REGIONS) do
	if r.kind == "FontString" and type(r.text) == "string" and r.text:find(" · ", 1, true) then bad("a ' · ' join: %s", r.text) end
end

-- the list part itself, any value: a long one stands under the name, a short one beside it, neither overflows
local content = CreateFrame("Frame", nil, UIParent)
content:SetWidth(360)
local plain = WC.Style.List(content)
local rows = {
	{ key = "a", kind = "thing", name = "Collect the 400 Light Feathers", right = "After: Cancel both Light Feather lots and wait" },
	{ key = "b", kind = "thing", name = "Post 400 Light Feathers", right = "12" },
	{ key = "c", kind = "door", name = "Coll", right = "After: Buy 200 Raw Sunscale Salmon at most 143c", detail = "A detail" },
	{ key = "d", kind = "thing", name = "Inline", detail = "dt", inline = true, right = "After: Buy 170 Tender Crab Meat at most 425c" },
}
plain.at, plain.h = 0, 1000
plain:Lay(rows, 0, 2, 0, false, function(row, e) row:SetLines(e.name, e.detail) row:SetRight(e.right) end)
plain:View(0, 1000)
for i, e in ipairs(rows) do
	local row = plain.painted[i]
	local saved = list
	list = plain
	fits(row, "list row " .. e.key)
	list = saved
	local point = row.right.points[1] and row.right.points[1][1]
	if (e.key == "b") ~= (point == "RIGHT") then bad("list row %s: its value beside the name is %s", e.key, tostring(point)) end
	if e.key ~= "b" and plain.tops[i].h < 2 * 12 then bad("list row %s: no room laid for its value's line", e.key) end
end
return table.concat(problems, "\n")
