"""The Errands tab, from its design (python -I tools/guard.py tools/test_errands_route.py; needs lupa).

player/research/window-information-design-2026-12-04.md (section 4): loads the real Style.lua,
ScrollBar.lua, Chart.lua, Nav.lua and ToolPage.lua (Core) and ErrandsRoute.lua on the Auction test's
stand-in of the game's frames (tools/test_auction_counter.py's GAME), with a stand-in of WC.Errands
holding one plan, "Town run", of six steps at five stops (two done; Trak'gen on another map) and one
standing errand with a button of its own, and walks it with the pad:
  - the plans: the plan followed under FOLLOWING, its stops done of all at its right ("2 of 5 stops") and
    where the next is under its name; the standing errand under STANDING; labels never stops;
  - follow a plan: cross on it goes in, the trail names it, circle names "Plans";
  - the itinerary: one row a step, set in right of the vine, a label at each stop naming it, a
    joint on the vine at each stop, numbered when not done (3, 4, 5), ticked when done, the stop
    headed to lit; a done step ticked;
  - the route: with the cursor on the Mailbox's step, the stops on its map as the same joints with a
    leg between each two, three legs for four stops;
  - cross collects auction mail once through the step's secure button. A failed buy says why on its row;
  - square is Guide me, and nothing shows a raw ID;
  - the errands changing while the tab is open (ERRANDS_CHANGED on the bus, as Errands.lua's E.Changed
    sends it): an errand added shows among the plans' rows in the next frame, a step removed leaves the
    plan's rows with the cursor on the row now at its position, all without leaving the place.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame
from wowsim.market import CORE, ROOT, load_errands, load_errands_route as load

WALK = r"""
TAB(PAGE)
local pad = PAGE.pad
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local tool
for _, r in ipairs(REGIONS) do if r.entry then tool = tool end end
local out = {}
local function items(t)
	local k, labels = {}, {}
	for _, it in ipairs(t.items) do
		k[#k + 1] = it.key
		local l = it.label
		if type(l) == "table" then l = (l.big and "big:" or "") .. l.text end
		if l then labels[#labels + 1] = l end
	end
	return table.concat(k, ","), table.concat(labels, "|")
end
-- the tool behind the page: the one ToolPage made for "Errands"
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
return function(t)
	out.front, out.front_labels = items(t)
	out.front_back = prompt("PAD2")
	out.plan_right = t.items[1].right
	out.plan_detail = t.items[1].slab.next .. "|" .. t.items[1].slab.away
	out.plan_route = table.concat((function() local o = {} for i, st in ipairs(t.items[1].slab.stops) do o[i] = tostring(st) end return o end)(), ",")
	out.plan_square = t.items[1].secondary and t.items[1].secondary.words
	t.chosen = "errand:9"
	t:Draw()
	local removed
	WC.Errands.Remove = function(id) removed = id end
	local entries = pad.menu()
	assert(#entries == 2 and entries[2][1] == "Hide tracker")
	local action = entries[1]
	assert(action[1] == "Remove errand")
	assert(action.hold == WC.HOLD and not removed and t:Top().id == "plans")
	action[2]()
	assert(removed == STANDING.id and t:Top().id == "plans")
	out.standing_square = prompt("PAD3") or (t:Chosen().secondary and t:Chosen().secondary.words)
	t.chosen = "plan:Town run"
	t:Draw()
	pad.crossDown()
	out.trail = t:TrailWords()
	out.back = prompt("PAD2")
	out.steps, out.stops = items(t)
	-- entering a plan lands on the step headed to (step:3), done steps before it
	out.plan_first_chosen = t.chosen
	-- every errand is a stop and never dim (the player, 2026-12-09: "the ERRAND ITSELF should basically
	-- never" grey): the cursor walks every step, done ones too
	do
		local visited, bad = {}, {}
		t:Move(-10)
		local function rec()
			local it = t:Chosen()
			local row = t.chosen and t.list:RowOf(t.chosen)
			if it and (not WC.Row.IsStop(it) or (row and (row.dim or row.inert))) then bad[#bad + 1] = t.chosen end
			if t.chosen then visited[t.chosen] = true end
		end
		rec()
		for _ = 1, 10 do pad.move(0, 1) rec() end
		for _ = 1, 10 do pad.move(0, -1) rec() end
		out.plan_walk_bad = table.concat(bad, ",")
		local all = true
		for i = 1, 6 do all = all and visited["step:" .. i] == true end
		out.plan_walk_all = all
		-- a done step: ticked, its words "Done" in grey, the row itself live and lit like any
		local r1 = t.list:RowOf("step:1")
		local gr, gg, gb = GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b
		local wc = r1.stateWords.textColor
		out.done_look = not r1.dim and not r1.inert and r1.icon.atlas == "common-icon-checkmark"
			and r1.stateWords:GetText() == "Done" and wc ~= nil and math.abs(wc[1] - gr) < 0.01 and math.abs(wc[3] - gb) < 0.01
	end
	-- away from the mailbox and the house: each errand still a live stop saying where it is done; its
	-- verb greyed with its one word (cross's in the legend, the mouse's button), square Guide me live
	do
		local wasOpen, wasMail = WC.Market.Open, WC.Mail
		WC.Market.Open = function() return nil end
		WC.Mail = { Open = function() return false end }
		STEPS[4].place.nearest = "mailbox"
		local extra = { id = 99, step = 7, plan = "Town run", text = "Nowhere buy", place = {}, done = { bought = { item=3730,count=1 } },
			added = 0 }
		STEPS[7] = extra
		t:Draw()
		local r4, r99 = t.list:RowOf("step:4"), t.list:RowOf("step:99")
		out.away_mail_step = ("%s|%s|%s|%s"):format(tostring(r4.dim), r4.stateWords:GetText(), tostring(WC.Row.Cant(r4.entry)),
			tostring(r4.entry.secondary and r4.entry.secondary.words))
		out.away_buy_step = ("%s|%s|%s"):format(tostring(r99.dim), tostring(r99.stateWords:GetText() == "Auction house"), tostring(WC.Row.Cant(r99.entry)))
		t.chosen = "step:99"
		t:Draw()
		out.away_buy_chosen = t.chosen == "step:99" and WC.Row.Action(t:Chosen()) == nil and prompt("PAD1")
		STEPS[7] = nil
		STEPS[4].place.nearest = nil
		WC.Market.Open, WC.Mail = wasOpen, wasMail
		t:Draw()
	end
	-- the cursor on the Mailbox's first step
	t.chosen = "step:3"
	t:Draw()
	out.square = t:Chosen().secondary and t:Chosen().secondary.words
	pad.square()
	out.aimed = AIMED
	t.chosen = "step:4"
	t:Draw()
	out.cross_words = prompt("PAD1")
	-- cross releases the errand's auction collection inside the secure press
	out.cross_armed = pad.crossDown()
	local function release()
		local up = pad.crossUp()
		if up and up.press then WC.Press(up.label, up.press) end
	end
	release()
	out.collected = COLLECTED
	-- the step whose last press failed: why, on its row
	t.chosen = "step:5"
	t:Draw()
	ANSWER_ITEM(3730)
	WC.Errands.Failed(STEPS[5], STEPS[5].failed.why)
	t:Draw()
	local row = t.list:RowOf("step:5")
	out.failed_words = row and row.stateWords:GetText()
	t.chosen = "step:3"
	t:Draw()
	-- Selecting the actual route step is the read; no preliminary key edge.
	do
		local e = STEPS[3]
		e.done.posted = {item=2318,count=3,got=1,each=100,length=2}
		local warm, reads, sent = false, 0, 0
		local trade = WC.Trade
		local quote, post, postLook, itemCount = trade.PostQuote, trade.Post, trade.PostLook, C_Item.GetItemCount
		C_Item.GetItemCount = function(id) return id == 2318 and 5 or 0 end
		trade.PostQuote = function()
			if warm then return "Ready", 23, "L2318" end
			return "Reading"
		end
		trade.Post = function(link,n,each,len)
			assert(PRESSING==3 and link=="L2318" and n==2 and each==100 and len==2)
			sent=sent+1
		end
		-- the house asked once a selection: draws never ask it again, answered or not (an unanswered
		-- look was asked again at every draw, spending the house's throttle, 2026-12-09)
		local answer, fresh
		trade.PostLook = function(id, done)
			assert(id == 2318)
			if fresh then return false end
			reads = reads + 1
			answer = done
			return true
		end
		t:Draw()
		assert(reads==1 and not WC.Row.Action(t:InputRow()) and sent==0)
		t:Draw() t:Draw()
		assert(reads==1, "a draw asked the house again while its look was out: " .. reads)
		answer(true)
		t:Draw() t:Draw()
		assert(reads==1, "a draw asked the house again after a look with no answer: " .. reads)
		t.chosen = "step:4" t:Draw()
		t.chosen = "step:3" t:Draw() t:Draw()
		assert(reads==2, "a selection anew did not ask again after no answer: " .. reads)
		answer(false)
		fresh = true
		t.chosen = "step:4" t:Draw()
		t.chosen = "step:3" t:Draw() t:Draw()
		assert(reads==2, "a fresh read was asked again: " .. reads)
		warm=true
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).hold == WC.HOLD)
		local function gesture(seconds)
			assert(pad.crossDown() == "armed")
			BASE=BASE+seconds
			local res = pad.crossUp()
			if res and res.press then WC.Press(res.label, res.press) end
		end
		gesture(.1); assert(sent==0)
		gesture(1); assert(sent==1)
		trade.PostQuote,trade.Post,trade.PostLook,C_Item.GetItemCount=quote,post,postLook,itemCount
		e.done.posted, e.done.sent = nil, {to="Bank",money=100,got={}}
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).words=="Prepare mail to Bank")
		e.done.sent=nil
		-- a cancel step: its own press, held, cancels its next listing for the house's fee, its errand named
		e.done.cancelled = { item = 2318, auctions = { 77 }, got = {} }
		local listings, cancel, cancelled = LISTINGS, trade.Cancel, nil
		LISTINGS = { { auction = 77, id = 2318, units = 3, each = 100, total = 300, status = "active" } }
		trade.Cancel = function(a) cancelled = PRESSING == 3 and a end
		PRESSING = nil
		t:Draw()
		assert(WC.Row.Action(t:InputRow()).hold == WC.HOLD and WC.Errands.State(e).press.words=="Cancel 3 for " .. WC.Style.Money(12))
		gesture(.1); assert(not cancelled)
		gesture(1); assert(cancelled == 77, "the held cancel step cancelled nothing, or not as its errand's")
		e.done.cancelled, LISTINGS, trade.Cancel = nil, listings, cancel
		t:Draw()
	end
	-- the rows' indent
	local xs = {}
	for i = 1, #t.items do
		local row = t.list.painted[i]
		for _, p in ipairs(row.points) do if p[1] == "TOPLEFT" then xs[p[4]] = true end end
	end
	local xl = {}
	for x in pairs(xs) do xl[#xl + 1] = tostring(x) end
	out.indent = table.concat(xl, ",")
	-- every text fits at each window size: the plans, a plan
	local misfits = {}
	for _, w in ipairs(PAGE_WIDTHS) do
		t:Home()
		for _, b in ipairs(FIT(t, w)) do misfits[#misfits + 1] = b end
		t:Push(t.items[1].dest.place)
		for _, b in ipairs(FIT(t, w)) do misfits[#misfits + 1] = b end
	end
	out.misfits = table.concat(misfits, "\n")
	return out
end
"""

# a stop's distance measured after the panel is drawn: its lines laid as they will be, the distance's
# line there from the first draw (it came late and moved the lines under it, 2026-12-09)
AWAY = r"""
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local said
local lines = t.Lines
t.Lines = function(self, list)
	local k = {}
	for i, l in ipairs(list) do k[i] = l.text end
	said = table.concat(k, "|")
	return lines(self, list)
end
local measured = WC.Errands.Measured
local out = {}
for _, where in ipairs({ "front", "plan" }) do
	WC.Errands.Measured = function() return nil end
	if where == "plan" then t.chosen = "plan:Town run" t:Draw() t:Press() t.chosen = "step:3" end
	t:Draw()
	local before = said
	WC.Errands.Measured = measured
	WC.Send("ERRANDS_MEASURED")
	frame()
	out[where] = before == said and "the same lines" or (before .. " then " .. said)
end
return out
"""

# one errand, one shape (the player, 2026-12-09: standing errands laid out unlike the others, the panels
# misaligned as the data differed): a standing errand's row as a plan's step's, and the panel beside
# either the same lines in the same order, a fact's line laid whether its value is known or not
SHAPE = r"""
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local said
local lines = t.Lines
t.Lines = function(self, list)
	local k = {}
	for i, l in ipairs(list) do k[i] = l.kind == "title" and "<place>" or (i == 2 and "<state>") or l.text end
	said = table.concat(k, "|")
	return lines(self, list)
end
local function rowOf(key) for _, it in ipairs(t.items) do if it.key == key then return it end end end
local function shape(it) return ("%s %s %s"):format(tostring(it.icon), tostring(it.iconSize), tostring(it.state ~= nil)) end
local out = {}
t.chosen = "errand:9" t:Draw()
out.standing_row, out.standing_panel = shape(rowOf("errand:9")), said
t.chosen = "plan:Town run" t:Draw() t:Press() t.chosen = "step:3" t:Draw()
out.step_row, out.step_panel = shape(rowOf("step:3")), said
return out
"""

# the errands changed while the tab is open: told on the bus, drawn in the next frame, never by leaving
CHANGES = r"""
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
-- the rows drawn: the painted rows' entries in order, and the words on them
local function drawn()
	local k, words = {}, {}
	for i = 1, #t.items do
		local row = t.list.painted[i]
		if row and row.entry then
			k[#k + 1] = row.entry.key
			words[#words + 1] = row.text:GetText()
		end
	end
	return table.concat(k, ","), table.concat(words, "|")
end
local out = {}
frame()
-- an errand added while the plans show
STANDING2 = { id = 10, text = "Repair the axe", place = { nearest = "repair" }, at = { name = "Smith", map = 1454, x = 40, y = 50 }, done = {}, added = 2 }
local list = WC.Errands.List
WC.Errands.List = function() local o = list() o[#o + 1] = STANDING2 return o end
WC.Send("ERRANDS_CHANGED")
frame()
out.added, out.added_words = drawn()
out.added_trail = t:TrailWords()
-- a step removed under the cursor while its plan shows
t.chosen = "plan:Town run"
t:Draw()
PAGE.pad.crossDown()
t.chosen = "step:3"
t:Draw()
table.remove(STEPS, 3)
WC.Send("ERRANDS_CHANGED")
frame()
out.removed = drawn()
out.removed_trail = t:TrailWords()
out.chosen = t.chosen
local lit = {}
for i, row in pairs(t.list.painted) do if i == t.chosenAt then lit[#lit + 1] = row.entry.key end end
out.lit = table.concat(lit, ",")
return out
"""

# the distance's column is fixed: a distance from "98 yd" to "1,204 yd" changes no row's height and lays
# no list anew, on the plans and in a plan
DISTANCE = r"""
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local relays = 0
local relay = t.list.Relay
t.list.Relay = function(...) relays = relays + 1 return relay(...) end
local yards = 98
WC.Errands.Measured = function() return { yards = yards } end
local out = {}
local function heights()
	local h = {}
	-- each row's place and height, and the room its name wraps in (the distance took it: 2026-12-09)
	for i = 1, #t.items do
		local row = t.list.painted[i]
		h[i] = (t.list.tops[i] and (t.list.tops[i].y .. ":" .. t.list.tops[i].h) or "-") .. ":" .. tostring(row and row.text:GetWidth())
	end
	return table.concat(h, ",")
end
for _, where in ipairs({ "plans", "plan" }) do
	if where == "plan" then t.chosen = "plan:Town run" t:Draw() t:Press() end
	yards = 98
	WC.Send("ERRANDS_MEASURED") frame()
	-- a measure that changes nothing lays the list as every draw does (its rows are made anew): the
	-- distance changing lays it no more than that, and no row stands anywhere else
	local before, n, said = heights(), relays, {}
	WC.Send("ERRANDS_MEASURED") frame()
	local same = relays - n
	for _, row in pairs(t.list.painted) do if row.distance then said[#said + 1] = row.distance:GetText() end end
	n = relays
	yards = 1204
	WC.Send("ERRANDS_MEASURED") frame()
	for _, row in pairs(t.list.painted) do if row.distance then said[#said + 1] = row.distance:GetText() end end
	out[where] = (before == heights() and "same heights" or (before .. " then " .. heights())) .. "|" .. (relays - n - same) .. " more relays"
	out[where .. "_said"] = table.concat(said, ",")
end
return out
"""

# the house read for an errand only as it is selected (and after its buy lands or fails): never by a
# draw, the tab's measure, or a frame; a read holds for the visit; one with no answer is asked again by a
# new selection; and every need's words, tone and verb
READS = r"""
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local E = WC.Errands
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local function churn()
	for _ = 1, 5 do t:Draw() end
	for _ = 1, 30 do WC.Send("ERRANDS_MEASURED") WC.Send("ERRANDS_CHANGED") frame() end
end
OPEN = "Horde"
STANDING.done = { bought = { item = 3730, count = 5, got = 0, limit = 120 } }
local out, asked = {}, function() return #ASKED_LOOKS end
t.chosen = "plan:Town run" t:Draw()
local n = asked()
churn()
out.drawn = asked() - n
t.chosen = "errand:9" t:Draw()
out.selected = asked() - n
churn()
out.selected_drawn = asked() - n
LOOK = { id = 3730, commodity = true, full = true, rows = { { each = 100, units = 10 } } }
ANSWER_ITEM(3730)
t:Draw()
local st = E.State(STANDING)
out.answered = tostring(st.need) .. "|" .. tostring(st.words == ("5 for %s"):format(WC.Style.Money(500))) .. "|" .. tostring(st.tone) .. "|" .. tostring(WC.Row.Action(t:Chosen()) and WC.Row.Action(t:Chosen()).words == "Buy 5 for " .. WC.Style.Money(500))
t.chosen = "plan:Town run" t:Draw()
t.chosen = "errand:9" t:Draw()
out.reselected = asked() - n
-- a new visit, its read with no answer: No answer until a new selection asks again
E.Visit()
LOOK = nil
t:Draw()
out.new_visit = asked() - n
ANSWER_ITEM(3730)
churn()
st = E.State(STANDING)
out.no_answer = st.need .. "|" .. st.words .. "|" .. st.tone .. "|" .. tostring(WC.Row.Cant(t:Chosen())) .. "|" .. (asked() - n)
t.chosen = "plan:Town run" t:Draw()
t.chosen = "errand:9" t:Draw()
out.asked_again = asked() - n
ANSWER_ITEM(3730)
-- each need: its words, tone, verb and why not
local function say(e)
	local s = E.State(e)
	return ("%s|%s|%s|%s|%s"):format(s.need, s.words, s.tone, tostring(s.verb or nil), tostring(s.cant))
end
local buy = { id = 50, text = "Buy meat", done = { bought = { item = 4000, count = 5, got = 2, limit = 120 } }, added = 0 }
STEPS[#STEPS + 1] = buy
out.done = say({ id = 51, text = "x", done = {}, doneAt = 1, added = 0 })
out.wait = say({ id = 52, text = "x", done = {}, needs = { 3 }, added = 0 })
-- an order's terms: each its own fact, never joined into the state's words
local function facts(e)
	local o = {}
	for i, f in ipairs(E.State(e).facts) do o[i] = f.text .. "=" .. f.value end
	return (table.concat(o, ","):gsub(WC.Style.Money(120):gsub("%p", "%%%0"), "CAP"))
end
OPEN = nil
out.go = say(buy)
out.go_facts = facts(buy)
OPEN = "Horde"
out.unread = say(buy)
out.unread_facts = facts(buy)
E.Select(buy)
out.read = say(buy) .. "|" .. tostring(E.State(buy).wait)
LOOK = { id = 4000, commodity = true, full = true, rows = { { each = 100, units = 10 } } }
ANSWER_ITEM(4000)
out["do"] = say(buy):gsub(WC.Style.Money(300):gsub("%p", "%%%0"), "TOTAL")
GOLD = 1
out.blocked = say(buy)
GOLD = 100000
local fight = InCombatLockdown
InCombatLockdown = function() return true end
out.fight = say(buy)
InCombatLockdown = fight
LOOK = { id = 4000, commodity = true, full = true, rows = { { each = 200, units = 10 } } }
out.over_cap = say(buy)
LOOK = nil
STEPS[#STEPS] = nil
return out
"""


def shown_up(r):
    while r is not None:
        if not r["shown"]:
            return False
        r = r["parent"]
    return True


def destinations():
    lua = load()
    lua.execute("""
    local E=WC.Errands
    local which, held, nav, rec
    local first={map=1,x=1.001,y=3,service="repair",surfaces={{c=1,x=7,y=8,z=18,ze=.5}}}
    local vendor={map=1,x=1.001,y=3,service="vendor",surfaces={{c=1,x=7,y=8,z=35}}}
    local far={map=2,x=5,y=3,service="mail"}
    STEPS={
        {id=1,text="Objective",plan="Town run",place=first,doneAt=1,done={quest={id=10,state="complete"}}},
        {id=2,text="Repair",plan="Town run",place=first,needs={1}},
        {id=3,text="Turn in",plan="Town run",place=vendor,needs={2},done={quest={id=10,state="turnedin"}}},
        {id=4,text="Mail",plan="Town run",place=far,needs={3}},
        {id=5,text="Return",plan="Town run",place={map=1,x=1.002,y=3,service="repair"},needs={4}},
    }
    WC.Module=function() ROUTING={Event=function(_,_,fn) FLIGHTS=fn end,On=function() end} return ROUTING end
    WC.Aim={
        RestoreWith=function() end, Can=function() return true end, Holds=function(_,id) return id==AIMED end,
        Key=function() return AIMED end,
        Arrived=function(owner,id) return owner=="errands" and id==HERE end,
        Watch=function() local token=held return function() return token==held end end,
        Release=function() held,AIMED=nil,nil end,
        Set=function(_,id,pins) if REJECT then return "rejected" end AIMED=id PINS=pins held={} return "accepted" end,
    }
    E.RouteRecord=function() return RESULT end
    E.Routed=function() return true end
    E.SaveRoute=function(_,r) RESULT=r end
    E.MinutesText=tostring
    E.MarkRouted=function() end
    E.Changed=function() end
    WC.Say=function() end
    WC.Problem=function(why) PROBLEM=why end
    C_Map.GetBestMapForUnit=function() return 1 end
    ESTIMATE=10
    function debugprofilestop() return 0 end
    WC.Arrow={Trip=function()
        return {start={map=1,x=0,y=0},jumps=JUMPS or {},valid=function() return true end,quote=function(a,b)
            assert((a.map or a.c) and b.map and b.stop)
            if b.service=="vendor" then assert(b.surfaces[1].z==35) end
            if QUOTE then return QUOTE(a,b) end
            coroutine.yield()
            if ESTIMATE then return {seconds=ESTIMATE,endpoint=b} end
            return nil,WHY
        end}
    end}
    WC.Use=function(cap) if cap=="nav" then return nav end end
    WC.Background=function(fn)
        local f=CreateFrame("Frame")
        POLL=f
        f:Show()
        f:SetScript("OnUpdate",function() if fn(100) then f:Hide() end end)
    end
    """)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Route.lua"), encoding="utf-8").read())
    lua.execute("""
    ROUTING:Enable()
    local E=WC.Errands
    local function poll()
        for i=1,100 do
            if not POLL:IsShown() then return end
            POLL.scripts.OnUpdate()
        end
        error("still polling")
    end
    local use=WC.Use
    WC.Use=function(cap)
        if cap~="itemSource" then return use(cap) end
        return {npc=function(id,service)
            assert(id==3407 and service=="repair")
            return {spawns={{map=1,x=2,y=2,surfaces={}}, {map=1,x=3,y=2,locationKind="reference"},
                {map=1,x=4,y=2,locationKind="spot",surfaces={{z=18}}}}}
        end}
    end
    local choices=E.Spots({place={npc=3407,service="repair"}})
    assert(#choices==1 and choices[1].x==4 and choices[1].surfaces[1].z==18)
    WC.Use=use
    local replies, refusal = {}, nil
    local request = {refusal=function() return refusal end,finish=function(why) replies[#replies+1]=why or RESULT end}
    assert(E.Route("Town run",true,request))
    refusal="Launch expired"
    poll()
    assert(replies[1]==refusal and not RESULT and not AIMED)
    refusal=nil
    assert(E.Route("Town run",true,request))
    poll()
    assert(#replies==2 and replies[2]==RESULT and #RESULT.legs==4)
    assert(E.Route("Town run",true,request))
    POLL.scripts.OnUpdate()
    ESTIMATE=5
    FLIGHTS()
    poll()
    assert(#replies==3 and replies[3]=="Route replaced")
    assert(RESULT and RESULT.total==20 and #RESULT.legs==4, PROBLEM)
    assert(AIMED==2 and #PINS==4 and PINS[1].surfaces[1].ze==.5 and PINS[3].map==2 and PINS[4].map==1)
    assert(PINS[3].label=="Mail" and PINS[4].label=="Return")
    assert(#E.Stops("Town run")==5)
    assert(E.Away(STEPS[2])~="Arrived")
    HERE=2
    assert(E.Away(STEPS[2])=="Arrived" and not STEPS[2].doneAt)
    assert(E.CurrentStep("Town run")==STEPS[2])
    STEPS[2].doneAt=1
    assert(E.CurrentStep("Town run")==STEPS[3] and not STEPS[3].doneAt)
    ESTIMATE=nil WHY="Destination floor unknown"
    assert(E.Route("Town run"))
    poll()
    assert(not RESULT and PROBLEM:find(WHY,1,true))
    assert(E.Route("Town run"))
    STEPS[3].place.surfaces={}
    assert(E.Route("Town run"))
    poll()
    assert(not RESULT and PROBLEM:find(WHY,1,true))
    local function step(id,x,need)
        return {id=id,plan="Town run",text=tostring(id),place=x and {map=1,x=x,y=1},needs=need and {need}}
    end
    local function route()
        PROBLEM=nil
        assert(E.Route("Town run"))
        poll()
        assert(not PROBLEM,PROBLEM)
        return table.concat(RESULT.sequence,",")
    end
    ESTIMATE=10 WHY=nil
    STEPS={step(4,2,1),step(3,1,2),step(2,2),step(1,1)}
    assert(route()=="1,2,4,3" and RESULT.total==30 and #RESULT.legs==3)
    STEPS={step(1,1,2),step(2,1,1)}
    local ok,why=E.Route("Town run")
    assert(not ok and why:find("circle"))
    STEPS={step(1,nil,2),step(2,nil,1),step(3,3)}
    ok,why=E.Route("Town run")
    assert(not ok and why:find("circle"))
    STEPS={step(1,1,2),step(2,nil,3),step(3,nil,4),step(4,1)}
    assert(route()=="4,3,2,1" and RESULT.total==10 and AIMED==4)
    STEPS[4].doneAt=1
    assert(route()=="3,2,1" and not AIMED)
    STEPS[1].doneAt=1
    assert(not E.Route("Town run") and not AIMED and not RESULT)

    STEPS={step(1,1),step(2,2,1)}
    assert(E.Route("Town run"))
    POLL.scripts.OnUpdate()
    STEPS[2].place.x=4
    STEPS[3]=step(3,5,2)
    poll()
    assert(RESULT.total==30 and not STEPS[2].at and E.Where(STEPS[2]).x==4 and PINS[3].x==5)
    STEPS[2].place.x=6
    E.RouteChanged("Town run")
    poll()
    assert(E.Where(STEPS[2]).x==6 and PINS[2].x==6)
    local prior=RESULT
    REJECT=true
    STEPS[2].place.x=31
    assert(E.Route("Town run"))
    poll()
    assert(RESULT==prior and not STEPS[2].at and PINS[2].x==6 and PROBLEM:find("unavailable"))
    REJECT=nil
    STEPS={step(1,1),step(2,2,1)}
    STEPS[1].place.surfaces={{c=1,x=1,y=1,z=7},{c=1,x=1,y=1,z=4}}
    QUOTE=function(a,b)
        if b.x==1 then
            local s=b.surfaces[1]
            assert(#b.surfaces==1)
            return {seconds=s.z,endpoint=s}
        end
        return {seconds=a.z==7 and 2 or 20,endpoint=b}
    end
    assert(route()=="1,2" and RESULT.total==9 and PINS[1].surfaces[1].z==7)
    JUMPS={{name="jump",map=1,x=5,y=1,cast=1,ready=3,cooldown=0}}
    STEPS={step(1,1)}
    QUOTE=function(a,b)
        return {seconds=a.x==5 and 1 or 9,endpoint=b}
    end
    assert(route()=="1" and RESULT.total==5 and RESULT.legs[1].jump=="jump")
    JUMPS=nil
    QUOTE=function(_,b) return {seconds=1,endpoint=b} end
    STEPS={}
    for i=1,31 do STEPS[i]=step(i,i,i>1 and i-1) end
    route()
    assert(#RESULT.sequence==31 and RESULT.total==31)
    for i=32,33 do
        STEPS[i]=step(i,i,i-1)
        ok,why=E.Route("Town run")
        assert(not ok and why:find("31"))
    end
    STEPS={}
    for i=1,12 do STEPS[i]=step(i,i) end
    assert(route()=="1,2,3,4,5,6,7,8,9,10,11,12")
    STEPS[13]=step(13,13)
    assert(E.Route("Town run"))
    poll()
    assert(PROBLEM:find("4096"))
    """)


def ownership():
    lua = load_errands()
    lua.execute("""
    local E, A, nav = WC.Errands, WC.Aim, WC.Use("nav")
    local jobs, trips, ready = {}, 0, false
    WC.Background=function(fn) jobs[#jobs+1]=fn end
    function debugprofilestop() return 0 end
    WC.Safely=function(_,fn,...) return fn(...) end
    WC.Send=function(msg,...) if HEARS[msg] then HEARS[msg](...) end end
    WC.Use=function(k) if k=="nav" then return nav end end
    WC.Has=function(k,f) return (WC.Use(k) or {})[f] end
    nav.aim=function() return "accepted" end
    nav.travel=function(_,_,_,_,x) return x end
    nav.spotApproach=function() if not ready then return false end return {{z=2}} end
    WC.Arrow={Trip=function()
        trips=trips+1
        return {start={x=0},jumps={},valid=function() return true end,quote=function(a,b)
            coroutine.yield()
            return {seconds=math.abs(b.x-a.x),endpoint=b}
        end}
    end}
    for _,m in ipairs(MODULES) do if m.Enable then m:Enable() end end
    local function add(x,step,level)
        return E.Get(assert(E.Add{text=tostring(x),plan="P",step=step,everyone=true,
            place={map=1,x=x,y=1},done={level=level or 50}}))
    end
    local far,near=add(50,1),add(10,2)
    near.place.surfaces={{x=10,y=1,z=2},{x=10,y=1,z=1}}
    E.Resolve(near)
    assert(E.Route("P") and not jobs[1](100))
    E.SetTracker(false)
    SCRIPTS.OnEvent(nil,"BAG_UPDATE_DELAYED")
    WC.Send("MAIL_CHANGED")
    SCRIPTS.OnUpdate(nil,10)
    for i=1,20 do if jobs[1](100) then break end end
    assert(trips==1 and E.Plan("P")[1]==near and E.List()[1]==near)
    assert(E.Where(near).surfaces[1].z==1 and not near.at and not far.at and far.step==1 and near.step==2)
    local original=UnitFullName
    UnitFullName=function() return "B","Realm" end
    assert(E.Plan("P")[1]==far and not E.RouteRecord("P") and E.Where(near).surfaces[1].z==2)
    UnitFullName=original
    assert(E.Measured(far.id).eta==50)
    assert(E.Edit(far.id,{place={map=1,x=3,y=1}}))
    assert(not E.Measured(far.id) and not E.RouteRecord("P"))
    SCRIPTS.OnUpdate(nil,10)
    assert(E.Measured(far.id).eta==3)
    for i=1,20 do if jobs[2](100) then break end end
    assert(trips==2 and E.Plan("P")[1]==far)
    assert(A.Set("panel","npc:7",{{npc=7,map=1,x=8,y=1}})=="deferred")
    assert(E.Remove(far.id) and not E.Measured(far.id) and not E.Where(far))
    ready=true
    assert(jobs[#jobs](100) and A.Holds("panel","npc:7"))
    local done=add(20,2,11)
    SCRIPTS.OnUpdate(nil,10)
    assert(E.Measured(done.id))
    LEVEL=11
    SCRIPTS.OnEvent(nil,"PLAYER_LEVEL_UP")
    assert(done.doneAt and not E.Measured(done.id) and not E.Where(done))
    assert(E.Plan("P")[1]==done and E.Plan("P")[2]==near)
    -- A save written by an older solver (the player's, 2026-12-13: stops as text, no sequence) is
    -- never served as a route: it is dropped as the save is met, the plan solved again.
    local name, realm = UnitFullName("player")
    local mine = WowCompanionErrandsDB[name .. "-" .. realm]
    mine.routes = { Legacy = { at = 1, total = 6, stops = { "1454 57.5,53.9 Old stop" },
        legs = { { text = "Old stop", where = "Voggah Deathgrip", seconds = 6 } } } }
    for _, m in ipairs(MODULES) do if m.name == "ErrandsRoutes" then m:Enable() end end
    assert(#E.List() >= 1 and not E.RouteRecord("Legacy") and next(mine.routes) == nil)
    E.SaveRoute("Priced", { at = 1, legs = { { text = "Stop", seconds = 60 } }, sequence = {}, stops = {}, total = 60 })
    assert(E.RouteText("Priced"):find("Stop", 1, true))
    """)


def main():
    ownership()
    destinations()
    lua = load()
    lua.execute(open(os.path.join(CORE, "LiveValue.lua"), encoding="utf-8").read())
    lua.execute("NUM_BAG_SLOTS = 0 GetInventoryItemID = function() end")
    walk = lua.execute(WALK)
    o = walk(lua.eval("TOOL"))
    # Actual triangle drawer input: hold in place, abort on moving off, never commit twice.
    lua.execute("WC.Saved = WC.Saved or function() end")
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Window", "WindowStore.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Window", "Drawer.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "AgentStore.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ConvMenu.lua"), encoding="utf-8").read())
    lua.execute("""
        GetCursorPosition = function() return 0, 0 end
        SetOverrideBindingClick, ClearOverrideBindings = function() end, function() end
        WC.FocusArt = { Sync = function() end }
        WC.Keys = function() end
        WC.WindowStore.SetBuilt(PAGE)
        WC.Companion.built = function() return PAGE end
        local n = 0
        local list = {{"Remove",function() n=n+1 end,hold=WC.HOLD},{"Guide",function() end}}
        local function show(mouse)
            WC.Mouse=function() return mouse end
            WC.ConvMenu.Show(list,PAGE)
        end
        show(false)
        local function pick(down)
            if down then
                return WC.ConvMenu.CrossDown()
            end
            local res = WC.ConvMenu.CrossUp()
            if res and res.press then WC.Press(res.label, res.press) end
        end
        pick(true); BASE=BASE+.1; pick(false); assert(n==0)
        pick(true); BASE=BASE+1; WC.ConvMenu.Step(1); WC.ConvMenu.Step(-1)
        pick(false); assert(n==0)
        pick(true); BASE=BASE+1; pick(false); pick(false); assert(n==1)
        show(true)
        local b = WCConvMenu.hits[1]
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnLeave(b)
        b.scripts.OnClick(b,"LeftButton"); assert(n==1)
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnClick(b,"LeftButton"); assert(n==2)
        list[1]={ "Return letter", function() assert(WC.Pressing()); n=n+1 end, hold=WC.HOLD, secure=true }
        show(false); pick(false); assert(n==2)
        pick(true); BASE=BASE+.1; pick(false); assert(n==2)
        pick(true); BASE=BASE+1; pick(false); assert(n==3)
        pick(false); assert(n==3)
        show(false); pick(true); BASE=BASE+1; WC.ConvMenu.Close(); pick(false); assert(n==3)

    """)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s: %r, wanted %r" % (name, got, expect))

    for m in str(o["misfits"] or "").splitlines():
        problems.append("fit: " + m)
    want("the plans' rows", o["front"], "plan:Town run,errand:9")
    want("the plans' labels", o["front_labels"], "FOLLOWING|STANDING")
    want("circle on the plans closes the window", o["front_back"], "Close")
    want("a plan says its stops done of all", o["plan_right"], "2 of 5")
    want("a plan says where the next stop is, its distance in its column", o["plan_detail"], "Mailbox|105 yd")
    want("a plan's slab draws its route: two done, the next, two to come", o["plan_route"], "done,done,next,false,false")
    want("the current plan guides to its next stop", o["plan_square"], "Guide me")
    want("a standing errand's square", o["standing_square"], "Guide me")
    want("the trail in a plan", o["trail"], "Plans  >  Town run")
    want("circle in a plan names the plans", o["back"], "Plans")
    want("a row a step", o["steps"], "step:1,step:2,step:3,step:4,step:5,step:6")
    want("entering a plan starts on the step headed to", o["plan_first_chosen"], "step:3")
    want("no errand row is dim or inert", o["plan_walk_bad"], "")
    want("the cursor walks every step, done ones too", o["plan_walk_all"], True)
    want("a done step: ticked, 'Done' in grey, the row live", o["done_look"], True)
    want("away from the mailbox: live, says Mailbox, its verb greyed 'Not here', Guide me", o["away_mail_step"], "false|Mailbox|Not here|Guide me")
    want("away from the house: a buy live, the place, its verb greyed", o["away_buy_step"], "false|true|Not here")
    want("a blocked verb: a stop, no press, the legend's cross says why", o["away_buy_chosen"], "Not here")
    stops = str(o["stops"]).split("|")
    if len(stops) != 5 or not all(x.startswith("big:") for x in stops) or not stops[2].startswith("big:Mailbox"):
        problems.append("a label at each of the five stops, naming it in the title face: %r" % o["stops"])
    want("square on a step is Guide me", o["square"], "Guide me")
    want("Guide me aims at that step", o["aimed"], 3)
    want("a step's own button: cross arms the collection", o["cross_armed"], "armed")
    want("cross says the step's button", o["cross_words"], "Collect auction mail")
    want("cross collects once", o["collected"], 1)
    if "Failed: 200 quoted at 1s77c each, limit 1s49c" not in str(o["failed_words"]):
        problems.append("a step whose press failed does not say why on its row: %r" % o["failed_words"])
    want("the steps set in right of the vine, under their stop's label", o["indent"], "34")
    regions = list(lua.eval("REGIONS").values())
    texts = [str(r["text"]) for r in regions if r["kind"] == "FontString" and shown_up(r) and r["text"]]
    numbers = sorted(t for t in texts if t in ("1", "2", "3", "4", "5"))
    # on the vine: 3, 4, 5 (two done stops ticked); on the route's map of 1454: 3 and 4 (Trak'gen elsewhere); and the
    # chosen stop's To do, 2
    want("numbers on the vine and the route", numbers, ["2", "3", "3", "4", "4", "5"])
    ticks = [r for r in regions if r["kind"] == "Texture" and r["atlas"] == "common-icon-checkmark" and shown_up(r)]
    # two done stops' joints on the vine and on the route, and the two done steps' own ticks
    want("ticks: two done stops, on the vine and on the route, and their steps", len(ticks), 6)
    rings = [r for r in regions if r["kind"] == "Texture" and str(r["atlas"]).startswith("talents-node-circle") and shown_up(r)]
    lit = [r for r in rings if r["atlas"] == "talents-node-circle-yellow"]
    want("the stop headed to lit, on the vine and on the route", len(lit), 2)
    runs = [r for r in regions if r["kind"] == "Texture" and r["colour"] and r["w"] == 2 and shown_up(r)]
    # the plan's spine: a run under each of the five stops' joints (the last down past its steps)
    want("the spine's runs, one from each stop", len(runs), 5)
    legs = [r for r in regions if r["kind"] == "Line" and shown_up(r)]
    want("legs between the four stops on the Mailbox's map", len(legs), 3)
    raw = [t for t in texts if re.search(r"\b(quest|item|NPC) \d+", t)]
    if raw:
        problems.append("a raw ID shown: %s" % raw[:3])
    a = load().execute(AWAY)
    want("the plans' panel: a distance measured late moves no line", a["front"], "the same lines")
    want("a plan's panel: a distance measured late moves no line", a["plan"], "the same lines")
    s = load().execute(SHAPE)
    want("a standing errand's row is a step's: its ring, its size, its state", s["standing_row"], s["step_row"])
    want("a standing errand's panel: the place, its state, then each fact in order", s["standing_panel"], "<place>|<state>|Progress|Away")
    want("a step's panel: the same lines, its stop's steps left after them", s["step_panel"], "<place>|<state>|Progress|Away|To do")
    c = load().execute(CHANGES)
    want("an errand added while the plans show is drawn among them", c["added"], "plan:Town run,errand:9,errand:10")
    if "Repair the axe" not in str(c["added_words"]).split("|"):
        problems.append("the errand added has no row saying its words: %r" % c["added_words"])
    want("the plans stay shown as an errand is added", c["added_trail"], "Plans")
    want("a step removed leaves the plan's drawn rows", c["removed"], "step:1,step:2,step:4,step:5,step:6")
    want("the plan stays shown as its step is removed", c["removed_trail"], "Plans  >  Town run")
    want("the cursor on the removed step goes to the row now at its place", c["chosen"], "step:4")
    want("that row is the one lit", c["lit"], "step:4")
    d = load().execute(DISTANCE)
    want("the plans: a distance from 98 yd to 1,204 yd moves no row and lays nothing anew", d["plans"], "same heights|0 more relays")
    want("a plan: a distance from 98 yd to 1,204 yd moves no row and lays nothing anew", d["plan"], "same heights|0 more relays")
    if "1,204 yd" not in str(d["plans_said"]) and "1204 yd" not in str(d["plans_said"]):
        problems.append("the distance's column does not say the new distance: %r" % d["plans_said"])
    r = load().execute(READS)
    want("no read from draws, the measure or frames", r["drawn"], 0)
    want("selecting the errand reads it, once", r["selected"], 1)
    want("its draws after read nothing more", r["selected_drawn"], 1)
    want("answered: Do, its terms, gold, Buy", r["answered"], "Do|true|gold|true")
    want("selected again in the visit: the read holds", r["reselected"], 1)
    want("a new visit: the selection read again", r["new_visit"], 2)
    want("no answer: Blocked, its word, amber, its verb greyed; nothing asked again by draws", r["no_answer"],
         "Blocked|No answer|amber|No answer|2")
    want("selected anew after no answer: asked again", r["asked_again"], 3)
    want("Done", r["done"], "Done|Done|grey|nil|nil")
    want("Wait", r["wait"], "Wait|After: Step 3 at Mailbox|grey|nil|nil")
    want("Go", r["go"], "Go|Auction house|normal|Buy|Not here")
    want("Go: the order's terms its own facts", r["go_facts"], "Max average=CAP")
    want("Unread", r["unread"], "Unread|Not read|normal|Buy|Not read")
    want("Unread: the order's terms its own facts", r["unread_facts"], "Max average=CAP")
    want("Read", r["read"], "Read|Reading listings|normal|Buy|nil|true")
    want("Do", r["do"], "Do|3 for TOTAL|gold|Buy 3 for TOTAL|nil")
    want("Blocked: gold", r["blocked"], "Blocked|Gold|amber|Buy|Gold")
    want("Blocked: a fight", r["fight"], "Blocked|Fight|amber|Buy|Fight")
    want("Blocked: none under the cap", r["over_cap"], "Blocked|None under cap|amber|Buy|None under cap")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("errands route: plans, the itinerary's vine and numbers, the route's pins and legs, a step's own button, a change drawn while open held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
