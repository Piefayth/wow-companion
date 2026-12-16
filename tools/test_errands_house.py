"""The Errands tab at the auction house (python -I tools/guard.py tools/test_errands_house.py; needs lupa).

This exercises the Errands tab's shared rows and Errands.lua's offers on the Counter's
stand-in of the house (tools/wowsim/market.py: Market's reads, the real PurchaseModel and PostModel,
Core's real gate), the tab's standing errands a list buy, a one-item buy, a post that failed, a visit and
a cancel, and walks each act as the player does it:
  - with the controller: selecting a buy reads its listings (its row glints), a tap spends nothing, a
    hold buys the remaining units once as its errand's press; a book changed between the press and the
    release spends nothing; a post and a cancel each one held press, named as their errand's;
  - the buy's own terms (E.State): the remaining quantity across price levels, a cap as the mean, a
    partial fill under it, a stale quantity and a retargeted listing refused; a held bid that turns into a buyout requires a new press;
  - a verb that cannot act (away, short of gold, a fight) greys with its word, the row still a stop;
  - with the mouse: a click selects and spends nothing; the named Buy, Post and Cancel buttons press
    once, as their errand's; a deposit changed between press and release posts nothing.
Every act stands inside a press of the player's (Core's gate).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.market import CORE, ROOT, load_counter as load  # noqa: E402

# what the tab asks of Errands beyond the harness's errands (the offers block is Errands.lua's own)
ERRANDS = r"""
C_Map = { GetBestMapForUnit = function() return nil end }
local E = WC.Errands
E.Plan = function() return {} end
E.Following = function() return nil end
E.TrackerHidden = function() return false end
E.SetTracker = function() end
E.Measured = function() return nil end
E.CurrentStep = function() return nil end
E.Aim = function(e) AIMED = e.id return true end
E.Remove = function() end
-- a cancel among the standing errands: the next listing of the two it names still up
CANCEL = { id = 6, text = "take down the leather", done = { cancelled = { item = 2318, auctions = { 77, 78 }, got = { [77] = true } } } }
local list = E.List
E.List = function()
	local out = {}
	for i, e in ipairs(list()) do out[i] = e end
	out[#out + 1] = CANCEL
	return out
end
local get = E.Get
E.Get = function(id) if id == CANCEL.id then return CANCEL end return get(id) end
"""

WALK = r"""
local function crossDown() return PAGE.pad.crossDown() end
local function crossUp()
	local res = PAGE.pad.crossUp()
	if res and res.press then WC.Press(res.label, res.press) end
	if res and res.after then res.after() end
	return res
end
local function hold(seconds)
	if crossDown() ~= "armed" then return end
	BASE = BASE + seconds
	crossUp()
end
local make = WC.ToolPage
WC.ToolPage = function(...) TOOL = make(...) return TOOL end
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local tool = TOOL
local out = {}
local function row(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
OPEN = "Horde"
tool:Home()
tool:Draw()
tool:Draw() -- the next frame's (the read the first row's selection asked: AH_LOOK)
-- the standing errands, each its one state and count, never dim; the one selected read
local rows = {}
for _, it in ipairs(tool.items) do
	rows[#rows + 1] = ("%s[%s~%s~%s]"):format(it.key, tostring(it.state and it.state.words), tostring(it.state and it.state.count),
		tostring(tool.list:RowOf(it.key).dim))
end
out.rows = table.concat(rows, ",")
-- a buy: the remaining quantity crosses price levels. Selecting reads; a tap spends nothing
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 100, units = 1 }, { each = 105, units = 4 } } }
tool.chosen = "errand:2"
tool:Draw()
tool:Draw()
out.reading = tostring(tool:Chosen().action.wait) .. "|" .. tostring(tool:Chosen().state.words)
ANSWER_ITEM(4234)
tool:Draw()
out.buy_words = tostring(WC.Row.Action(tool:Chosen()) and WC.Row.Action(tool:Chosen()).words)
local before = #PRESSED
hold(0.1)
out.tap_spent = #PRESSED - before
-- the book changed between the press and the release: nothing bought on the old terms
crossDown() BASE = BASE + 1
LOOK.rows[1].each = 101
crossUp()
assert(#PRESSED == before, "a changed book spent on the old hold")
tool:Draw()
hold(1)
out.bought = ("%s|%s|%s"):format(tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
assert(#PRESSED == before + 1, "no held purchase")
-- The second missing item can be bought while the first has no listings.
do
	local e = WC.Errands.Get(1)
	e.done.bought.got = {}
	local fresh, books = WC.Trade.FreshItem, {}
	WC.Trade.FreshItem = function(id) return books[id] end
	WC.Errands.Select(e)
	books[2318] = { id = 2318, commodity = true, full = true, rows = {} }
	ANSWER_ITEM(2318)
	books[2319] = { id = 2319, commodity = true, full = true, rows = { { each = 34, units = 1 } } }
	ANSWER_ITEM(2319)
	local getCount, calls = C_Item.GetItemCount, {}
	C_Item.GetItemCount = function(id, ...)
		calls[id] = (calls[id] or 0) + 1
		return getCount(id, ...)
	end
	local p = WC.Errands.State(e).press
	C_Item.GetItemCount = getCount
	assert(calls[2318] == 1 and calls[2319] == 1, "a buy row recounted its missing items")
	assert(p and p.expect:find(":2319:1:34:"), "the later available item has no buy press")
	e.done.bought.got[2318] = true
	WC.Trade.FreshItem = fresh
end
-- the buy's own terms, as its press is made (E.State)
do
	local E, e = WC.Errands, WC.Errands.Get(2)
	e.done.bought.limit = 105
	local function now() local st = E.State(e) return st.press, st.words end
	local p, terms = now()
	assert(p and terms == ("3 for %s"):format(WC.Style.Money(311)) and p.expect:find(":3:311:105:"), "exact remaining book and cap")
	-- the cap is the mean (PurchaseModel): a dearer unit comes along while the whole stays under it
	LOOK.rows[2].each = 106
	local p_mean = now()
	assert(p_mean and p_mean.expect:find(":3:313:105:"), "a dearer unit under the mean cap not taken along")
	-- past the mean, only what keeps it under: a partial fill
	LOOK.rows[2].each = 110
	local p_part, t_part = now()
	assert(p_part and t_part:find("^1 for ") and p_part.expect:find(":1:101:105:"), "partial under-cap depth not offered")
	LOOK.rows[1].each = 106; assert(not now() and select(2, now()) == "None under cap", "over-cap depth enabled")
	LOOK.rows[1].each = 101; LOOK.rows[2].each = 105
	PENDING = { id = 4234, n = 3, state = "priced", total = 319 }; assert(not now(), "a higher quote of the house's ignored the cap")
	PENDING = { id = 4234, n = 3, state = "asking" }; assert(not now() and E.State(e).wait, "an outstanding request armed twice"); PENDING = nil
	local old = #PRESSED
	e.done.bought.got = 3; p.fn(); assert(#PRESSED == old, "a stale quantity submitted")
	-- a hold that cannot act says why and reads the listings again for the next (2026-12-11: it was silent)
	assert(SAID and SAID:find("changed") and E.State(e).wait, "a stale hold ended in silence, unread")
	ANSWER_ITEM(4234)
	e.done.bought.got = 2
	LOOK = { id = 4234, commodity = false, full = true, rows = { { each = 1, auctionID = 10, mine = true }, { each = 99, auctionID = 20, link = "specific version" } } }
	p = now(); assert(p and p.expect:find(":20$"), "the wrong listing")
	LOOK.rows[2].auctionID = 21; p.fn(); assert(#PRESSED == old, "a retargeted listing bought")
	ANSWER_ITEM(4234)
	e.done.bought.limit = nil
end
-- The errand reads the named auction and rechecks its bid or buyout on release.
do
	local E, e, trade = WC.Errands, WC.Errands.Get(2), WC.Trade
	local done, oldBid, oldBook = e.done, trade.Bid, LOOK
	e.done = { bid = { auction = 77, item = 4234, amount = 150 } }
	local listing = { auctionID = 77, minBid = 50 }
	LOOK = { id = 4234, full = true, rows = { listing } }
	local sent
	trade.Bid = function(a, n, id)
		assert(WC.Pressing() and PRESSING == e.id and a == 77 and n == 150 and id == 4234)
		sent = true
	end
	tool:Draw()
	crossDown() BASE = BASE + 1
	listing.each = 120
	crossUp()
	assert(not sent, "a bid turned into a buyout during the hold")
	tool:Draw()
	assert(WC.Row.Action(tool:Chosen()).words == "Buy for " .. WC.Style.Money(120))
	LOOK.rows = {}
	hold(1)
	assert(not sent, "the listing disappeared")
	LOOK.rows = { listing }
	tool:Draw()
	hold(1)
	assert(sent, "the held buyout did not reach its errand")
	trade.Bid, e.done, LOOK = oldBid, done, oldBook
end
LOOK = {id=2318, full=true, rows={}}
-- a post: its listings read as it is selected, then one held press, as its errand's
local itemCount = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return id == 2318 and 10 or 0 end
tool.chosen = "errand:4"
tool:Draw()
while LOOK_ANSWER do LOOK_ANSWER() tool:Draw() end
out.post_words = tostring(WC.Row.Action(tool:Chosen()) and WC.Row.Action(tool:Chosen()).words)
before = #PRESSED
hold(0.1)
assert(#PRESSED == before, "a tap posted")
hold(1)
out.posted = ("%s|%s|%s"):format(tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
POSTS.Event("AUCTION_HOUSE_AUCTION_CREATED", 1) -- the house's answer: the post no longer out
do
	local e = WC.Errands.Get(4)
	local c = e.done.posted
	c.bid = 50
	assert(WC.Errands.State(e).cant == "No bid", "offered a starting bid on a commodity")
	KIND[2318] = false
	assert(WC.Errands.State(e).cant == "One at a time")
	c.count = 2
	local st = WC.Errands.State(e)
	local facts = {}
	for _, f in ipairs(st.facts) do facts[f.text] = f.value end
	assert(facts.Bid == WC.Style.Money(50) and facts.Length == WC.Trade.Lengths()[2])
	local held = assert(st.press)
	c.bid = 51
	assert(WC.Errands.State(e).press.expect ~= held.expect)
	held.fn()
	assert(not POSTS.post, "a changed bid was submitted")
	c.bid = 50
	WC.Errands.State(e).press.fn()
	local confirm = assert(WC.Errands.State(e).press, "matching warning lost its confirmation")
	assert(confirm.words:find("^Post anyway"))
	confirm.fn()
	assert(CONFIRMED[2] == 2 and CONFIRMED[3] == 1 and CONFIRMED[4] == 50 and CONFIRMED[5] == 100)
	local sent = assert(POSTS.post)
	OPEN = nil
	POSTS.Event("AUCTION_HOUSE_CLOSED")
	Market.queue.Event("AUCTION_HOUSE_CLOSED")
	assert(POSTS.post == sent and sent.state == "confirmed" and Market.queue.Out("press") == sent)
	POSTS.Event("AUCTION_HOUSE_AUCTION_CREATED", 2)
	assert(not POSTS.post and POSTS.last == sent and sent.how == "created" and not Market.queue.Busy())
	OPEN = "Horde"
	c.count = 4
	c.bid, KIND[2318] = nil, nil
end
-- a cancel: its next listing still up, for the house's fee, one held press as its errand's
LISTINGS = { { auction = 78, id = 2318, units = 3, each = 100, total = 300, status = "active" } }
tool.chosen = "errand:6"
tool:Draw()
out.cancel_words = tostring(WC.Row.Action(tool:Chosen()) and WC.Row.Action(tool:Chosen()).words)
before = #PRESSED
hold(0.1)
assert(#PRESSED == before, "a tap cancelled")
hold(1)
out.cancelled = ("%s|%s|%s"):format(tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
-- a verb that cannot act: the row a live stop, never dim, no press, its word why where cross is said
local faults = {}
local function cant(name, key, plant, word, unplant)
	plant()
	tool.chosen = key
	tool:Draw()
	local it, r = row(key), tool.list:RowOf(key)
	if not it then faults[#faults + 1] = name .. ": no row" else
		if r.dim or r.inert then faults[#faults + 1] = name .. ": its row is dim" end
		if WC.Row.Action(it) then faults[#faults + 1] = name .. ": a press" end
		if WC.Row.Cant(it) ~= word then faults[#faults + 1] = ("%s: cant %s, wanted %s"):format(name, tostring(WC.Row.Cant(it)), word) end
		if tool.chosen ~= key then faults[#faults + 1] = name .. ": no stop" end
	end
	unplant()
	tool:Draw()
	if not WC.Row.Action(row(key)) then faults[#faults + 1] = name .. ": unplanted, no press again" end
end
cant("a post, away", "errand:4", function() OPEN = nil end, "Not here", function() OPEN = "Horde" end)
cant("a post, short of gold for its deposit", "errand:4", function() GOLD = 1 end, "Gold", function() GOLD = 100000 end)
cant("a cancel, in a fight", "errand:6", function() FIGHT = true end, "Fight", function() FIGHT = false end)
out.cant = table.concat(faults, "; ")
C_Item.GetItemCount = itemCount
LISTINGS = nil
tool:Home()
return out
"""

MOUSE = r"""
local tool = TOOL
WC.Mouse = function() return true end
CLOCK = 100
GetTime = function() return CLOCK end
OPEN = "Horde"
local fire = MOUSE_EVENT
local out = {}
local function verb(label)
	for _, b in ipairs(REGIONS) do
		if b.kind == "Button" and type(b.action) == "table" and b.action.label == label and b:IsVisible() then return b end
	end
end
local function verbs()
	local t = {}
	for _, v in ipairs(tool.verbs or {}) do t[#t + 1] = v.label end
	return table.concat(t, "|")
end
local function act(b)
	assert(b and b.action and not b.action.disabled and b:IsVisible(), "no available verb")
	fire(b, "OnMouseDown")
	fire(b, "OnClick")
	tool:Draw()
end
local function click(key)
	local r = assert(tool.list:RowOf(key), "no row " .. key .. " painted")
	r.scripts.OnMouseDown(r, "LeftButton")
	r.scripts.OnClick(r, "LeftButton")
end
-- a new visit: nothing read in it yet (the house opened again)
WC.Errands.Visit()
tool:Home()
tool:Draw()
-- a buy: a click selects it, reads it and spends nothing; its named Buy buys once, as its errand's
PRESSING = nil
local b4 = #PRESSED
click("errand:2")
assert(#PRESSED == b4 and tool:Top().id == "plans", "selecting an errand navigated or spent")
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 } } }
ANSWER_ITEM(4234)
tool:Draw()
act(assert(verb("Buy 3 for " .. WC.Style.Money(537)), "no errand Buy: " .. verbs()))
out.bought = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
-- a post: a cold one reads first; a deposit changed between press and release posts nothing; its named
-- Post posts once, as its errand's
LOOK, NOLOOKS, LOOKING = nil, true, nil
b4 = #PRESSED
local itemCount = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return id == 2318 and 10 or 0 end
click("errand:4")
assert(LOOKING and #PRESSED == b4, "a cold post must read, not post")
NOLOOKS = nil
LOOK = {id=2318, full=true, rows={}}
LOOK_ANSWER()
tool:Draw()
local post = assert(verb("Post 3 for " .. WC.Style.Money(300)), "no errand Post: " .. verbs())
fire(post, "OnMouseDown"); POST_FEE = 24; fire(post, "OnClick")
assert(#PRESSED == b4, "a changed deposit posted")
tool:Draw()
act(verb("Post 3 for " .. WC.Style.Money(300)))
out.posted = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
POST_FEE = nil
C_Item.GetItemCount = itemCount
-- a cancel: its named Cancel cancels its next listing once, as its errand's; its cancel out glints; the
-- listing gone greys its verb, the errand still a stop
LISTINGS = { { auction = 78, id = 2318, units = 3, each = 100, total = 300, status = "active" } }
PRESSING, b4 = nil, #PRESSED
click("errand:6")
tool:Draw()
local st = WC.Errands.State(CANCEL)
assert(st.words == "3 × 100c" and st.count == "1/2" and st.tone == "gold", "a cancel's terms: " .. st.words)
assert(#st.facts == 1 and st.facts[1].text == "Fee" and st.facts[1].value == "12c", "a cancel's fee is its own fact")
act(assert(verb("Cancel 3 for 12c"), "no errand Cancel: " .. verbs()))
out.cancelled = ("%d|%s|%s|%s"):format(#PRESSED - b4, tostring(PRESSED[#PRESSED]), tostring(PRESSING), tostring(PRESSED_IN[#PRESSED_IN]))
CANCELLING = { auction = 78, id = 2318, by = 6 }
st = WC.Errands.State(CANCEL)
assert(st.words == "Cancelling" and st.wait and not st.press, "its cancel out: " .. st.words)
CANCELLING, LISTINGS = nil, {}
tool:Draw()
st = WC.Errands.State(CANCEL)
out.gone = ("%s|%s|%s"):format(tostring(st.cant), tostring(st.verb), tostring(tool.list:RowOf("errand:6") ~= nil))
LISTINGS = nil
WC.Mouse = function() return false end
return out
"""


def main():
    lua = load()
    lua.execute(open(os.path.join(CORE, "LiveValue.lua"), encoding="utf-8").read())
    lua.execute("NUM_BAG_SLOTS = 0 GetInventoryItemID = function() end WC.LiveValue.bankAt = time()")
    lua.execute(ERRANDS)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsRoute.lua"), encoding="utf-8").read())
    o = lua.execute(WALK)
    # the window's keys and foot (WindowKeys.lua): the mouse's named buttons
    lua.execute("WC.Window = {} "
                "WC.FocusArt = { Sync = function() end } "
                "ClearOverrideBindings = ClearOverrideBindings or function() end "
                "SetOverrideBindingClick = SetOverrideBindingClick or function() end "
                "GetBindingAction = GetBindingAction or function() return '' end "
                "SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or function() end "
                "SecureHandlerWrapScript = SecureHandlerWrapScript or function() end "
                "WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE } "
                "WC.WindowStore = { Window = function() return WINDOW end, Built = function() return WINDOW end, Panel = function() return nil end, PanelProvider = function() return nil end } "
                "WC.Drawer = { Open = function() return false end, Close = function() end, CancelHold = function() end } "
                "WC.Companion.window = function() return WINDOW end "
                "WC.Companion.built = function() return WINDOW end "
                "WC.Perf = { Wrap = function(_, fn) return fn end }")
    for rel in ("WowCompanion/Tap.lua", "WowCompanion_Window/WindowKeys.lua"):
        lua.execute(open(os.path.join(ROOT, "addon", rel), encoding="utf-8").read())
    mo = lua.execute(MOUSE)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (name, got, expect))

    want("the standing errands, each its state and count, never dim; the first selected read", o["rows"],
         "errand:1[Reading listings~1/2~false],errand:2[Not read~2/5~false],errand:4[Not in bags~1/4~false],"
         "errand:3[Talk to them~nil~false],errand:6[Gone~1/2~false]")
    want("selecting a buy reads its listings, the glint on its row", o["reading"], "true|Reading listings")
    want("cross on a buy says its terms", o["buy_words"], "Buy 3 for 310c")
    want("a tap spends nothing", o["tap_spent"], 0)
    want("a held buy: once, as its errand's, inside a press", o["bought"], "price 4234 3 311|2|true")
    want("cross on a post says its terms", o["post_words"], "Post 3 for 300c")
    want("a held post: once, as its errand's, inside a press", o["posted"], "L2318:3:100:2|4|true")
    want("cross on a cancel says its terms", o["cancel_words"], "Cancel 3 for 12c")
    want("a held cancel: its next listing, as its errand's, inside a press", o["cancelled"], "cancel 78|6|true")
    want("a verb that cannot act: greyed with its word, the row a stop", o["cant"], "")
    want("the mouse's Buy: once, as its errand's", mo["bought"], "1|price 4234 3 537|2|true")
    want("the mouse's Post: once, as its errand's", mo["posted"], "1|L2318:3:100:2|4|true")
    want("the mouse's Cancel: once, as its errand's", mo["cancelled"], "1|cancel 78|6|true")
    want("a listing gone: its verb greyed, the errand still a stop", mo["gone"], "Gone|Cancel|true")
    if problems:
        print("FAIL the Errands tab at the house:\n  " + "\n  ".join(problems))
        return 1
    print("errands at the house: bid and buyout terms rechecked on release; buys, posts and cancellations held on controller and clicked with mouse")
    return 0


if __name__ == "__main__":
    sys.exit(main())
