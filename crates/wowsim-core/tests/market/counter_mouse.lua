local tool = WC.AuctionBuying.Tool()
local pad = PAGE.pad
local out = {}
WC.Mouse = function() return true end
local sent = {}
WC.Send = function(msg, ...)
	sent[#sent + 1] = msg
	for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
end
local realTime = GetTime
CLOCK = 100
GetTime = function() return CLOCK end
OPEN = "Horde"
-- With the mouse no pad key is said or turned into a button: the page's verbs are its own (ToolMouse.lua)
local function parts() return WC.WindowKeys.KeyPrompts(WINDOW) end
-- a verb's button: its own handlers, as the game calls them on a press and a release
local fire = MOUSE_EVENT
local function verb(label)
	for _, b in ipairs(REGIONS) do
		if b.kind == "Button" and type(b.action) == "table" and b.action.label == label and b:IsVisible() then return b end
	end
end
-- the selected thing's verbs, the panel's dock, in order
local function verbs()
	local t = {}
	for _, v in ipairs(tool.verbs or {}) do t[#t + 1] = v.label end
	return table.concat(t, "|")
end
-- the page's verbs, in the header band
local function heads()
	local t = {}
	for _, b in ipairs(REGIONS) do
		if b.parent == tool.head and type(b.action) == "table" and b:IsVisible() then t[#t + 1] = b:GetText() end
	end
	return table.concat(t, "|")
end
-- a press and a release on a verb's button (dragged off between them: nothing); the next frame drawn
local function act(b, dragOff)
	assert(b and b.action and not b.action.disabled and b:IsVisible(), "no available verb")
	fire(b, "OnMouseDown")
	if dragOff then fire(b, "OnLeave") end
	fire(b, "OnClick")
	tool:Draw()
end
local function click(key, button)
	local row = tool.list:RowOf(key)
	assert(row, "no row " .. key .. " painted")
	row.scripts.OnMouseDown(row, button or "LeftButton")
	row.scripts.OnClick(row, button or "LeftButton")
end
-- A hover is visual, including after refresh. It cannot select, navigate, or submit. A thing under
-- the pointer takes only the faint light (Style.RowHover), never the lamp (the player, 2026-12-08); a
-- door or a command takes the lamp and the pane is its own, never the faint light: it is a button, not
-- a thing to select (the player, 2026-12-09)
local function probe(key)
	tool:Draw()
	local r = assert(tool.list:RowOf(key), key)
	local chosen, place, n = tool.chosen, tool:Top(), #PRESSED
	local button = r.entry.kind == "door" or r.entry.kind == "command"
	HOVER_ROW(tool, r, true)
	for _, v in pairs(tool.list.painted) do
		assert(v.hoverLight and (not v.chosen or v.entry.key == chosen or button and v == r), "wrong lamp: " .. key)
	end
	assert(r.hoverLight:IsShown() == not button, "hover light: " .. key)
	assert(r.chosen == (button or chosen == key), "lamp: " .. key)
	assert(tool.hovered == (button and key or nil), "pane: " .. key)
	HOVER_ROW(tool, r, false)
	assert(chosen == tool.chosen and place == tool:Top() and n == #PRESSED, key)
	assert(r.chosen == (chosen == key), "lamp left: " .. key)
end
-- every row of the place clicked: what it pressed (a door is entered and left again)
local function clickEvery()
	local n0, top = #PRESSED, tool:Top()
	local keys = {}
	for _, it in ipairs(tool.items) do keys[#keys + 1] = it.key end
	for _, key in ipairs(keys) do
		if tool.list:RowOf(key) then click(key) end
		if tool:Top() ~= top then tool:Pop() end
	end
	return #PRESSED - n0
end
local function node()
	local m = { names = {} }
	function m:CreateTitle(title) self.title = title end
	function m:CreateButton(word, fn) self.names[#self.names + 1] = word; self[word] = fn end
	return m
end
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "2318", id = 2318, link = "|Hitem:2318:0|h[Light Leather]|h", name = "Light Leather", q = 10, p = 110, post = true, deposit = 6 },
	{ key = "3820", id = 3820, link = "L3820", name = "Stranglekelp", q = 3, p = 100, post = true, deposit = 2 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
-- a door clicked is entered
tool:Home()
assert(#parts() == 0, "pad keys said with the mouse")
for _, key in ipairs({ "scan", "selling", "yours", "bids", "buying", "inbox" }) do probe(key) end
OPEN_BIDS = { { auction = 888, id = 4234, total = 15, at = NOW, house = "Horde" } }
click("bids"); probe("bid:888"); tool:Pop(); OPEN_BIDS = nil
click("selling")
out.door = tool:Top().id
-- a kind is a thing: a click selects it and its post is set in the panel beside it, no Open (the
-- player, 2026-12-08); no click on a row posts
local function field(key) return assert(tool.formList:RowOf(key)).entry end
local function edit(key, value, coin)
	local f = field(key)
	if coin then f.money.onCell(coin) else f.number.onClick() end
	local box = WowCompanionToolBox
	assert(box:IsShown(), key)
	box:SetText(value)
	box:GetScript("OnTextChanged")(box)
	box:GetScript("OnEnterPressed")(box)
end
local function postButton()
	local first = tool.verbs and tool.verbs[1]
	return first and verb(first.label)
end
NOLOOKS, ANSWERED, ASKED_LOOKS = true, {}, {}
tool:Draw()
out.sell_clicks = clickEvery()
assert(#ASKED_LOOKS == 0, "a click asked before the pointer rested")
click("sell:2318")
local stock = tool.list:RowOf("sell:2318")
assert(stock.chosen and not stock.chevron:IsShown(), "a selected kind is not lit, or shows a door's chevron")
stock.scripts.OnDoubleClick(stock, "LeftButton")
out.sell_double = tool:Top().id
local function postOK()
	local b = postButton()
	return b and not b.action.disabled and b.action.expect ~= nil
end
assert(not postOK(), "unread row allowed the last price")
for _ = 1, 3 do
	RUN_SELECTION()
	if not LOOK_ANSWER then break end
	LOOK_ANSWER()
	tool:Draw()
end
-- the post's terms in the panel: quantity, unit price, duration, deposit and total; the listings under them
assert(field("units").number and field("price").money and field("length").choices)
out.sell_chosen = ("%s %s %s"):format(tool:Top().id, tostring(tool.chosen), verbs())
assert(postOK(), "prepared sale has no Post: " .. verbs())
local post = postButton()
local before = #PRESSED
fire(post, "OnMouseDown")
PLAN[2].deposit = 9
fire(post, "OnClick")
assert(#PRESSED == before and postButton().changed, "changed deposit accepted, or not said")
post = postButton()
fire(post, "OnMouseDown"); fire(post, "OnLeave"); fire(post, "OnClick")
assert(#PRESSED == before, "release outside accepted")
act(post); out.sell_posted = PRESSED[#PRESSED]
assert(#PRESSED == before + 1 and PRESSED_IN[#PRESSED_IN], "one click one gated post")
assert(tool:Top().id == "selling", "posting left Sell")
POSTING = { link = PLAN[2].link, state = "sent" }; tool:Draw()
post = postButton()
assert(post.action.disabled, "a sale out offered Post again")
fire(post, "OnMouseDown"); fire(post, "OnClick")
assert(#PRESSED == before + 1, "pending sale posted twice")
POSTING = { link = PLAN[2].link, state = "warned" }; tool:Draw()
assert(postButton():GetText():find("anyway") and not postButton().action.disabled, "missing separate house warning")
POSTING = nil; tool:Draw()
-- the price typed coin by coin
local was = WC.AuctionAsking("2318")
edit("price", tostring(field("price").money.copper % 100 + 1), 3); tool:Draw()
out.price_stepped = WC.AuctionAsking("2318") ~= was
-- the quantity typed: what is not a quantity of the bags' never posts
for _, bad in ipairs({ "", "abc", "1.5", "0", "999" }) do
	edit("units", bad)
	if postButton() then fire(postButton(), "OnMouseDown"); fire(postButton(), "OnClick") end
	assert(#PRESSED == before + 1, "invalid edit submitted before redraw: " .. bad)
	tool:Draw()
	assert(not postOK() and postButton().action.disabled == "Check quantity", "invalid quantity enabled post: " .. bad)
end
PLAN[2].max = 5
edit("units", "8"); tool:Draw(); assert(not postOK() and field("units").number.text == "8", "stale editor accepted 8 of 5")
PLAN[2].max = 1; tool:Draw()
assert(field("units") and not postOK(), "invalid quantity lost its correction path at one")
edit("units", "1"); tool:Draw(); assert(postOK(), "correct single unit didn't enable post")
PLAN[2].max = 10
edit("units", "2"); tool:Draw(); assert(postOK() and field("units").number.text == "2")
edit("price", "109", 2); tool:Draw()
assert(not postOK() and postButton().action.disabled == "Check price", "invalid silver enabled post")
edit("price", "7", 2); tool:Draw(); assert(postOK())
-- the duration: the house's choices as a dropdown
local dur = field("length")
assert(#dur.choices.names == 3)
dur.choices.pick(2); assert(LASTS["2318"] == 2)
-- the trail's crumbs are links: Counter > Buy > an item's page, the first crumb clicked goes home, each
-- place on the way left as Pop leaves it; the current one is words alone
do
	local function crumb(words)
		for _, b in ipairs(tool.header.trail.buttons) do if b.shown and b.text.text == words then return b end end
	end
	tool:Home(); click("buying"); tool:Push(WC.AuctionBuying.BuyPlace(4234))
	local here = crumb(tool:Top().title)
	assert(here and not here.crumb, "the current place's crumb is a link")
	local left = 0
	local page = tool:Top()
	local leave = page.leave
	page.leave = function(...) left = left + 1 if leave then return leave(...) end end
	local home = assert(crumb("Counter"), "no Counter crumb: " .. tool:TrailWords())
	home.scripts.OnClick(home, "LeftButton")
	page.leave = leave
	out.crumb_home = ("%s %d %d"):format(tool:Top().id, tool.nav:Depth(), left)
	click("buying"); tool:Push(WC.AuctionBuying.BuyPlace(4234))
	local buy = assert(crumb("Buy"))
	buy.scripts.OnClick(buy, "LeftButton")
	out.crumb_buy = tool:Top().id
	tool:Home(); click("selling"); click("sell:2318")
end
-- the panel is the selection's: hovering another row leaves it be, and the selection stays lit
local panel = tool:Top().panel
local read
tool:Top().panel = function(t, it) read = it and it.key return panel(t, it) end
local hover = tool.list:RowOf("sell:3820")
HOVER = hover
tool:Draw()
local selected = tool.list:RowOf("sell:2318")
assert(not hover.chosen and selected.chosen and hover.hoverLight:IsShown(), "Sell's pointed row takes the faint hover light, the selection keeps the lamp")
WC.Mouse = function() return false end
for _, fn in ipairs(BUS.INPUT_MODE) do fn(false) end
assert(selected.chosen and not hover.chosen, "controller cursor was not restored")
WC.Mouse = function() return true end
for i = #BUS.INPUT_MODE, 1, -1 do BUS.INPUT_MODE[i](true) end
assert(selected.chosen and not hover.chosen and hover.hoverLight:IsShown(), "input switch brought back a second light")
out.hover_panel = read .. " " .. tool.chosen
HOVER = nil
if hover.scripts.OnLeave then hover.scripts.OnLeave(hover) end
tool:Draw()
out.left_panel = read
-- rows dealt anew under a still pointer (a scroll): the panel is still the selection's
HOVER = tool.list:RowOf("sell:3820")
for _, h in ipairs(tool.page.scroll.hooks.OnVerticalScroll or {}) do h(tool.page.scroll, 0) end
tool:Draw()
out.rehover = tostring(read)
HOVER = nil
tool:Top().panel = panel
-- the pointer is the mouse's cursor: resting on a row asks for that row, the selection as it was;
-- passing over it asks nothing
do
	local resting, asked = tool.list:RowOf("sell:3820"), #ASKED_LOOKS
	HOVER_ROW(tool, resting, true); HOVER_ROW(tool, resting, false)
	RUN_SELECTION()
	assert(#ASKED_LOOKS == asked, "a row passed over was asked for")
	HOVER_ROW(tool, resting, true)
	assert(#ASKED_LOOKS == asked)
	RUN_SELECTION()
	assert(#ASKED_LOOKS == asked + 1 and ASKED_LOOKS[asked + 1] == 3820 and tool.chosen == "sell:2318")
	LOOK_ANSWER(); tool:Draw()
	assert(tool.list:RowOf("sell:3820").entry.detail == "Live")
	HOVER_ROW(tool, resting, false)
end
-- Holding back is a named verb of the kind's, and in its right click's menu
click("sell:4234")
assert(not postOK(), "a new selection requires its own price")
RUN_SELECTION()
for _ = 1, 3 do if LOOK_ANSWER then LOOK_ANSWER(); tool:Draw() end end
out.menu_opened = ("%s %s"):format(tool:Top().id, verbs())
local menu
MenuUtil = { CreateContextMenu = function(owner, fn) menu = node(); fn(owner, menu) end }
click("sell:4234", "RightButton")
out.stock_menu = table.concat(menu.names, "|")
MenuUtil = oldMenu
act(verb("Hold back"))
out.held_back_up = MARKS["4234"]
act(verb("Put back")); assert(MARKS["4234"] == "post", "Put back didn't restore the order")
MARKS["4234"] = nil
NOLOOKS, ANSWERED = nil, nil
-- shift held, a click puts the row's link in the chat box the player has open (Engine's WC.ChatLink,
-- loaded here) and chooses nothing; with no box open, or no shift, nothing goes in
local linkWas = WC.ChatLink
WC.ChatLink = CHATLINK
local chat = { focus = true, shown = true, said = {} }
function chat:HasFocus() return self.focus end
function chat:IsVisible() return self.shown end
function chat:Insert(t) self.said[#self.said + 1] = t end
ChatFrameUtil = { GetActiveWindow = function() return chat end }
C_Item.GetItemInfo = (function(real) return function(id, ...)
	if type(id) == "number" and id == 2318 then return "Light Leather", "|Hitem:2318|h[Light Leather]|h" end
	if id == "item:2318" then return "Light Leather", "|Hitem:2318|h[Light Leather]|h" end
	if id == "item:9999::::::::::::1:1003" then return "Bandit Cinch", "|Hitem:9999::1003|h[Bandit Cinch]|h" end
	return real(id, ...)
end end)(C_Item.GetItemInfo)
SHIFT = true
IsModifiedClick = function(what) return what == "CHATLINK" and SHIFT end
click("sell:2318")
out.shift_click = (chat.said[1] or "nothing") .. " " .. tool.chosen
chat.focus = false
click("sell:2318")
out.shift_no_box = #chat.said .. " " .. tool.chosen
chat.focus, SHIFT = true, false
out.plain_link = tostring(WC.ChatLink("item:2318")) .. " " .. #chat.said
SHIFT = true
WC.ChatLink("item:2318")
out.item_link = tostring(chat.said[2])
WC.ChatLink("item:9999::::::::::::1:1003")
out.version_link = tostring(chat.said[3])
SHIFT = false
WC.ChatLink = linkWas
-- Copy the chosen version's price while remaining in the same order; no post.
do
	local keep = PLAN
	PLAN = { { key = "9999:1003", id = 9999, link = "item:9999::::::::::::1:1003", name = "Bandit Cinch", q = 1, p = 500, post = true, commodity = false, deposit = 7 } }
	tool:Home(); click("selling"); click("sell:9999:1003")
	local use = assert(tool.formList:RowOf("version:1002"))
	assert(tool.formList:RowOf("version:1001") and use.entry.right == "Scan: 120c")
	local n = #PRESSED
	use:GetScript("OnMouseDown")(use, "LeftButton")
	use:GetScript("OnClick")(use, "LeftButton")
	assert(not WC.AuctionAsking("9999:1003") and tool:Top().id == "selling" and #PRESSED == n)
	tool:Home(); PLAN = keep
end
-- Inspecting, hovering, and a stale fee cannot cancel. One named click cancels only the selected auction.
LISTINGS = { { auction = 7, id = 4234, units = 20, each = 185, deposit = 6, status = "active", left = 7000 },
	{ auction = 8, id = 4234, units = 20, each = 185, status = "active", left = 7000 } }
tool:Home(); click("yours")
local n0 = #PRESSED
probe("auction:7")
out.yours_clicks = clickEvery()
click("auction:7")
out.yours_head = heads()
do
	local b = assert(verb("Cancel for 12c"))
	assert(verbs() == "Cancel for 12c" and #parts() == 0)
	local get = C_AuctionHouse.GetCancelCost
	fire(b, "OnMouseDown")
	C_AuctionHouse.GetCancelCost = function() return 21 end
	fire(b, "OnClick")
	assert(#PRESSED == n0, "stale cancellation fee accepted")
	C_AuctionHouse.GetCancelCost = get; tool:Draw()
	b = verb("Cancel for 12c")
	fire(b, "OnMouseDown"); fire(b, "OnLeave"); fire(b, "OnClick")
	assert(#PRESSED == n0, "dragging off cancelled a post")
	HOVER = tool.list:RowOf("auction:8"); tool:Draw()
	HOVER = nil
	b = verb("Cancel for 12c")
	act(b)
	assert(#PRESSED == n0 + 1 and PRESSED[#PRESSED] == "cancel 7" and PRESSED_IN[#PRESSED_IN], "cancel retargeted or not a player press")
	b = verb("Cancel for 12c")
	fire(b, "OnMouseDown")
	table.remove(LISTINGS, 1)
	fire(b, "OnClick")
	assert(#PRESSED == n0 + 1, "disappeared auction cancelled")
	-- the auction gone, nothing is selected: its Cancel never stands on the next one unclicked (a quick
	-- second click there cancelled it, 2026-12-09)
	tool:Draw()
	assert(tool.chosen == nil and not verb("Cancel for 12c"), "the next auction inherited the selection and its Cancel")
	click("auction:8")
	act(verb("Cancel for 12c"))
	assert(#PRESSED == n0 + 2 and PRESSED[#PRESSED] == "cancel 8" and PRESSED_IN[#PRESSED_IN], "a fresh click must act on the one clicked")
end
LISTINGS = nil
-- Inspection never buys. Only the button on the selected listing commits,
-- on an ordinary mouse click (and not on a release dragged off the target).
LOOK = { id = 9999, commodity = false, full = true, rows = { { each = 95, units = 1, auctionID = 501, link = "cinch-monkey", left = 2 },
	{ each = 110, units = 1, auctionID = 502, link = "cinch-bear", left = 2 }, { each = 130, units = 1, auctionID = 503, link = "cinch-owl", left = 2, mine = true } } }
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(9999))
ANSWER_ITEM(9999); tool:Draw()
probe("listing:502"); probe("listing:503")
local beforeGear = #PRESSED
click("listing:501")
click("listing:502")
out.gear_clicks = #PRESSED - beforeGear
n0 = #PRESSED
local named = verb("Buy for 110c")
fire(named, "OnMouseDown"); fire(named, "OnLeave"); fire(named, "OnClick")
out.gear_dragged = #PRESSED - n0
act(named)
out.gear_bought = PRESSED[#PRESSED]
local mine = tool.list:RowOf("listing:503")
out.mine_inert = ("%s %s"):format(tostring(mine.inert), tostring(mine.hoverLight:IsShown()))
do
	LOOK.rows[1].minBid = 42
	click("listing:501")
	local function command() return assert(tool.formList:RowOf("place")) end
	assert(field("amount").money.copper==42)
	local b4 = #PRESSED
	edit("amount", "125", 3); tool:Draw()
	assert(command().dim and not WC.Row.Action(command().entry) and #PRESSED==b4)
	edit("amount", "65", 3); tool:Draw()
	assert(#PRESSED==b4 and command().entry.name=="Bid 65c")
	act(command())
	assert(#PRESSED==b4+1 and PRESSED[#PRESSED]:find("501") and PRESSED_IN[#PRESSED_IN])
	edit("amount","1",2); tool:Draw()
	assert(command().entry.name=="Buy for 95c")
	IsShiftKeyDown = function() return false end
	field("amount").money.onCell(1)
	WowCompanionToolBox.scripts.OnTabPressed(WowCompanionToolBox)
	assert(field("amount").money.active==2, "Tab did not move to silver")
end
-- Editing quantity and inspecting the total do not submit a commodity order.
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
tool:Home()
tool:Push(WC.AuctionBuying.BuyPlace(4234))
ANSWER_ITEM(4234); tool:Draw()
local beforeBuy = #PRESSED
click("units")
out.buy_clicks = #PRESSED - beforeBuy
tool:Draw()
n0 = #PRESSED
local order = assert(tool.list:RowOf("buy"))
assert(order.entry.name == "Buy 1 for 179c" and order.surface and #tool.verbs == 0)
fire(order, "OnMouseDown"); fire(order, "OnLeave"); fire(order, "OnClick")
out.buy_dragged = #PRESSED - n0
act(order)
out.buy_bought = PRESSED[#PRESSED]
LOOK = nil
-- Scan has one named command row. A recycled row cannot act on release.
tool:Home()
local b4 = #PRESSED
local scan = assert(tool.list:RowOf("scan"))
do
	local r = tool.list:RowOf("selling")
	local was = r.entry
	r.scripts.OnMouseDown(r, "LeftButton")
	r.entry = tool.list:RowOf("yours").entry
	r.scripts.OnClick(r, "LeftButton")
	r.entry = was
	assert(#PRESSED == b4 and tool:Top().id == "counter", "a recycled row acted on its release")
end
out.front_head = heads()
local batches, bids = ASKED_OWNED or 0, ASKED_BIDS or 0
act(verb("Refresh"))
assert(ASKED_OWNED == batches + 1 and ASKED_BIDS == bids + 1)
local menu = PAGE.pad.menu()
assert(#menu == 1 and menu[1][1] == "Refresh" and not PAGE.pad.squareLabel())
act(scan)
assert(#PRESSED == b4 + 1 and PRESSED_IN[#PRESSED_IN] and #parts() == 0, "one click on Scan must scan")
GetTime = realTime
WC.Mouse = function() return false end
tool:Home()
return out
