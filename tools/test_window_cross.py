"""Cross on every tool page, as the player presses it (python -I tools/guard.py tools/test_window_cross.py; needs lupa).

The real window keys (WindowKeys.lua) bind cross from the real page's pad, on a page placed in the
window's well with the window holding the controller's focus (the game's shape: a page asked its
focus through its parent alone was never focused, and every protected cross did nothing while the
legend promised it, 2026-12-09). tools/window_cross.py walks every place of the Counter (at the house
and at a mailbox) and of Errands, one row of each kind; the Compendium's creature page is walked stop
by stop. Everywhere: a protected press binds cross to its own secure button, and what the legend
promises for cross, cross does. Each walk must have stood on the protected kinds its page has (a walk
that reached none of them would prove nothing).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim import compendium as sim_compendium  # noqa: E402
from wowsim import market as sim_market  # noqa: E402
import window_cross  # noqa: E402

# the Counter at the house with something to post, bids, posts, an item's Buy page, and a mailbox
COUNTER = r"""
OPEN, MAILOPEN = "Horde", true
local holds, released = 0, 0
WC.Trade.Hold = function()
	assert(holds == released)
	holds = holds + 1
	return function() released = released + 1 end
end
PLAN = {
	{ key = "4234", id = 4234, link = "L4234", name = "Heavy Leather", q = 20, p = 185, post = true, deposit = 12 },
	{ key = "9", id = 9, name = "Old Boots", q = 1, p = 50, post = false, why = "keep: worn" },
}
LOOK = { id = 4234, commodity = true, full = true, rows = { { each = 179, units = 12 }, { each = 185, units = 20 } } }
LISTINGS = { { auction = 1, id = 4234, units = 10, each = 180, total = 1800, status = "active", left = 7000 },
	{ auction = 4, id = 4234, units = 2, each = 500, total = 1000, status = "sold", left = 1500 } }
BIDS_READ = { at = NOW - 120, rows = {
	{ auctionID = 503, id = 2318, bid = 90, minBid = 95, mine = false },
	{ auctionID = 501, id = 9999, link = "item:9999:cinch-owl", bid = 120, minBid = 125, buyout = 900, left = 2, mine = true } } }
OPEN_BIDS = { { auction = 501, id = 9999, total = 120, at = NOW - 300, house = "Horde" } }
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE }
TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
CROSS_WALK(WC.AuctionBuying.Tool(), PAGE, "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
-- an item's Buy page (its buy a held command), as the Compendium's link opens it
WC.AuctionBuying.Tool():Push(WC.AuctionBuying.BuyPlace(4234))
ANSWER_ITEM(4234) -- the held Buy action is enabled only after the item read settles
CROSS_WALK(WC.AuctionBuying.Tool(), PAGE, "Counter", MISSES, function() if LOOK_ANSWER then LOOK_ANSWER() end end)
assert(holds > 0 and holds == released, "a protected click left a house hold behind")
WC.AuctionBuying.Tool():Home()
do
	local back = 0
	local from = { tab = "Chat", back = function() back = back + 1 end }
	OPENS.counter({kind="front"}, from)
	assert(WC.AuctionBuying.Tool().nav:Depth() == 1, "linked root must be drawable")
	assert(PAGE.pad.circle, "linked root has no Circle action")
	PAGE.pad.circle()
	assert(back == 1, "Back from the linked root lost its caller")
end
return table.concat(MISSES, "\n")
"""

# the mailbox's places at a mailbox: the Inbox (letters to take) and Send
MAIL = r"""
MAILOPEN, GOLD = true, 100000
WC.Mail.draft.to = "Bank Alt"
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "MAIL_TAKE", "MAIL_SEND" }, {})
WC.AuctionBuying.Tool = function() return tool end
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE }
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
CROSS_WALK(tool, PAGE, "Counter", MISSES, RUN_TIMERS)
-- A letter's destructive command lives in its form, entered via Open in More.
for _, row in ipairs(tool.items) do
    if row.fields and WC.Row.IsStop(row) then
        tool.chosen = row.ident
        tool:Draw()
        tool:EnterForm()
        assert(tool.formFocus)
        CROSS_WALK(tool, PAGE, "Letter", MISSES, RUN_TIMERS)
        tool:Pop()
        break
    end
end
tool:Push(WC.MailPlaces.send)
CROSS_WALK(tool, PAGE, "Counter", MISSES, RUN_TIMERS)
return table.concat(MISSES, "\n")
"""

ERRANDS = r"""
WC.Mouse = function() return false end
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 3) WINDOW.pages = { [3] = PAGE }
TAB(PAGE)
TOOL.page.scroll:SetHeight(600)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local returns = 0
local from = {key="panel", trail={"Chat"}, back=function() returns=returns+1 end}
local place = {id="linked", title="Linked", items=function() return {} end}
TOOL:Linked(from, place); TOOL:Home()
assert(returns == 0, "reset invoked the foreign Back callback")
TOOL:Linked(from, place); TOOL:Pop(); assert(returns == 1)
CROSS_WALK(TOOL, PAGE, "Errands", MISSES)
do
	local back = 0
	local from = { tab = "Chat", back = function() back = back + 1 end }
	OPENS.errands({kind="errand", arg=9}, from)
	assert(TOOL.nav:Depth() == 1, "linked root must be drawable")
	assert(PAGE.pad.circle, "linked root has no Circle action")
	PAGE.pad.circle()
	assert(back == 1, "Back from the linked root lost its caller")
end
return table.concat(MISSES, "\n")
"""


# the Compendium on a creature's page (its Target and mark the player's press) and every stop of
# it through the shared RowCross binding and legend
COMPENDIUM = r"""
local C, p = HarvestChecklist, BOOKPAGE
local u, P, nav = WowCompanionCompendium.BookUI, C.BookPlaces, WowCompanionCompendium.BookNav
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = p }
function WINDOW:GetAlpha() return 1 end -- the window full, as it is while focused (WindowKeys' fade)
p:Show(); WowCompanionCompendium.BookMode(1)
local function frames(n)
	for _ = 1, n do
		TICK(0.6)
	end
end
frames(100)
local returns = 0
WowCompanionCompendium.OpenPlace({key="panel", tab="Chat", trail={"Chat"}, back=function() returns=returns+1 end}, P.home())
assert(nav:Top().place.kind == "home", "linked Compendium Home must be drawable")
frames(1); assert(p.pad.circle); p.pad.circle()
assert(returns == 1, "Circle from linked Home must return to Chat")
local misses, opened = {}, nil
local open = WC.Companion.Open
WC.Companion.Open = function(...) opened = true if open then return open(...) end end
u.push(P.thing("npc:4"))
frames(20)
local secure = false
for i = 1, #WowCompanionCompendium.BookList.stops() do
	WowCompanionCompendium.BookList.choose(i)
	frames(1)
	CROSS_TICK()
	local it = WowCompanionCompendium.BookList.padItem()
	local here = "Compendium > npc:4 > " .. tostring(it and (it.name or it.key))
	-- the list as drawn: its rows each their own identity, one of them lit (luagame.rows)
	local lit = 0
	for _, b in pairs(WowCompanionCompendium.BookList.painted()) do if b.isLit then lit = lit + 1 end end
	local bad = ROWS_ONE(WowCompanionCompendium.BookList.items(), here, lit)
	if bad then misses[#misses + 1] = bad end
	local want = "WCWinCross"
	if BOUND.PAD1 ~= want then misses[#misses + 1] = here .. ": cross bound to " .. tostring(BOUND.PAD1) .. ", wanted " .. want end
	local says
	for _, q in ipairs(p.pad.prompts()) do if q[1] == "PAD1" and not q.dim then says = q[2] end end
	if says and BOUND.PAD1 then
		local b = _G[BOUND.PAD1]
		local acted
		opened = nil
		local top = nav:Top()
		CROSS_SCRIPT(b, "PreClick", "LeftButton", true)
		CROSS_SCRIPT(b, "PostClick", "LeftButton", true)
		CROSS_SCRIPT(b, "PreClick", "LeftButton", false)
		if it and it.action and it.action.macro then
			acted = b:GetAttribute("macrotext") == it.action.macro
			secure = secure or acted
		else
			frames(2)
			acted = opened or nav:Top() ~= top
			if nav:Top() ~= top then u.pop() frames(2) end
		end
		CROSS_SCRIPT(b, "PostClick", "LeftButton", false)
		if not acted then misses[#misses + 1] = here .. ": the legend says cross is " .. tostring(says) .. ", and cross did nothing" end
	end
end
if not secure then misses[#misses + 1] = "Compendium > npc:4: no Target and mark pressed" end
return table.concat(misses, "\n")
"""


def main():
    # each walk, and the row shapes (WALKED: kind/press/door/field) it must have stood on
    walks = ((sim_market.load_counter, COUNTER, ("[command/secure//]", "[thing/hold//]", "[command/hold//]", "[thing/fn//]")),
             (sim_market.load_mail, MAIL, ("[thing/hold//]", "[command/hold//field]", "[command/fn//]")),
             (sim_market.load_errands_route, ERRANDS, ("[thing/secure//]",)),
             (lambda: sim_compendium.setup(17, plant=True)[0], COMPENDIUM, ()))
    misses = []
    for load, walk, shapes in walks:
        lua = load()
        # the window's keys are the Agent's, made at its load before any tab is built (the Compendium's
        # stand-in refuses a frame made with a parent after its tab is)
        lua.execute("KEYS_BUILT, BUILT = BUILT, false")
        window_cross.load(lua)
        lua.execute("BUILT = KEYS_BUILT")
        got = lua.execute(walk)
        misses += [line for line in str(got or "").splitlines() if line]
        walked = "\n".join(lua.eval("WALKED").values())
        misses += ["no row of the shape %s walked" % shape for shape in shapes if shape not in walked]
    if misses:
        print("FAIL cross on the tool pages:\n  " + "\n  ".join(misses))
        return 1
    print("window cross: every kind of row on the Counter, the mailbox, Errands and the Compendium binds cross "
          "and does what its legend says")
    return 0

if __name__ == "__main__":
    sys.exit(main())
