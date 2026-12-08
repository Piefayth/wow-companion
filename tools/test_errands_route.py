"""The Errands tab, from its design (python -I tools/test_errands_route.py; needs lupa).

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
  - a step's own button: cross is the secure button, its macro the errand's, the errand named as its
    presser as the button is clicked (E.Pressing); a press of it that failed says why on its row;
  - square is Guide here, and nothing shows a raw ID;
  - the errands changing while the tab is open (ERRANDS_CHANGED on the bus, as Errands.lua's E.Changed
    sends it): an errand added shows among the plans' rows in the next frame, a step removed leaves the
    plan's rows with the cursor on the row now at its position, all without leaving the place.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from test_auction_counter import GAME, page_widths  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")

ERRANDS = r"""
C_Map = { GetPlayerMapPosition = function() return { x = 0.5, y = 0.6 } end }
GetPlayerFacing = function() return 1 end
InCombatLockdown = function() return false end
HarvestChecklist = { MapArt = { New = function() return {
	Draw = function() return { layerWidth = 1002, layerHeight = 668 } end, Layout = function() end, Shade = function() end } end } }
local function place(name, map, x, y, npc) return { name = name, map = map, x = x, y = y, npc = npc } end
local A, B, C, D, F = place("Smith", 1454, 40, 50, 1), place("Innkeeper", 1454, 45, 55, 2), place("Mailbox", 1454, 52, 60, 3),
	place("Auction house", 1454, 60, 48, 4), place("Trak'gen", 1411, 30, 30, 5)
STEPS = {}
for i, s in ipairs({ { A, true }, { B, true }, { C }, { C }, { D }, { F } }) do
	STEPS[i] = { id = i, step = i, plan = "Town run", text = ("Step %d at %s"):format(i, s[1].name),
		place = { npc = s[1].npc }, at = s[1], done = {}, doneAt = s[2] and 1 or nil, added = 0 }
end
STEPS[4].press = { label = "Collect 3 sales", macro = "/run WCMailCollect()" }
STEPS[5].press = { label = "Buy 200 Big Bear Meat", macro = "/run WCAHBuy(3730, 200, 149)" }
STEPS[5].failed = { why = "200 quoted at 1s77c each, limit 1s49c", at = 0 }
STANDING = { id = 9, text = "Scan the Orgrimmar house", place = { nearest = "auction" }, at = D, done = {}, added = 1 }
AIMED = nil
function RegisterStateDriver(button, name, condition)
	assert(name=="fight" and condition=="[combat] combat; free")
	ERRAND_ACTION=button
end
-- the bus as Engine.lua's: a message to every listener
WC.Send = function(msg, ...) for _, fn in ipairs(BUS[msg] or {}) do fn(...) end end
WC.Errands = {
	Plan = function(name) return name == "Town run" and STEPS or {} end,
	List = function()
		local out = {}
		for _, e in ipairs(STEPS) do if not e.doneAt then out[#out + 1] = e end end
		out[#out + 1] = STANDING
		return out
	end,
	Where = function(e) return e.at end, Measured = function(id) return { yards = 35 * id } end,
	Store = function() return { following = "Town run" } end, Aim = function(e) AIMED = e.id return true end,
	Pressing = function(e) PRESSING = e.id end,
}
"""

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
	out.plan_detail = t.items[1].slab.next
	out.plan_route = table.concat((function() local o = {} for i, st in ipairs(t.items[1].slab.stops) do o[i] = tostring(st) end return o end)(), ",")
	out.plan_square = t.items[1].square
	t.chosen = "errand:9"
	t:Draw()
	WC.Errands.Get = function(id) return id == STANDING.id and STANDING end
	local removed
	WC.Errands.Remove = function(id) removed = id end
	assert(#t.items[1].menu == 1)
	local action = t:Chosen().menu[2]
	assert(action[1] == "Remove errand")
	assert(action.hold == WC.HOLD and not removed and t:Top().id == "plans")
	action[2]()
	assert(removed == STANDING.id and t:Top().id == "plans")
	out.standing_square = prompt("PAD3") or (t:Chosen().square and t:Chosen().square.words)
	t.chosen = "plan:Town run"
	t:Draw()
	pad.cross()
	out.trail = t:TrailWords()
	out.back = prompt("PAD2")
	out.steps, out.stops = items(t)
	-- entering a plan skips done steps (step:1, step:2) and lands on first open step (step:3)
	out.plan_first_chosen = t.chosen
	-- cursor walk never stops on done/dim steps (step:1, step:2) and visits every open step
	do
		local visited, bad = {}, {}
		t:Move(-10)
		local function rec()
			local it = t:Chosen()
			local row = t.chosen and t.list:RowOf(t.chosen)
			if it and (t.IsDim(it) or (row and row.dim)) then bad[#bad + 1] = t.chosen end
			if t.chosen then visited[t.chosen] = true end
		end
		rec()
		for _ = 1, 10 do pad.move(0, 1) rec() end
		for _ = 1, 10 do pad.move(0, -1) rec() end
		out.plan_walk_bad = table.concat(bad, ",")
		out.plan_walk_skipped_done = not visited["step:1"] and not visited["step:2"] and visited["step:3"] and visited["step:4"] and visited["step:5"] and visited["step:6"]
		-- done step's disabled look: desaturated & dimmed icon, GRAY_FONT_COLOR name, inert, lamp hidden
		local r1 = t.list:RowOf("step:1")
		local gr, gg, gb = GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b
		local tc = r1.text.textColor
		out.done_disabled_look = r1.dim == true and r1.inert == true and not r1.lamp:IsShown()
			and r1.icon.desat == true and r1.icon:GetAlpha() < 0.7
			and tc ~= nil and math.abs(tc[1] - gr) < 0.01 and math.abs(tc[2] - gg) < 0.01 and math.abs(tc[3] - gb) < 0.01
	end
	-- away from mailbox/AH: open steps with Guide here stay usable stops (no press, not dim),
	-- while a step with no Where and CanPress false is dim & skipped
	do
		local wasOpen, wasMail = WC.Market and WC.Market.Open, WC.Mail
		WC.Market = WC.Market or {}
		WC.Market.Open = function() return nil end
		WC.Mail = { Open = function() return false end }
		STEPS[4].place.nearest = "mailbox"
		local extra = { id = 99, step = 7, plan = "Town run", text = "Nowhere buy", place = {}, done = { bought = { item=3730,count=1 } },
			press = { label = "Buy", macro = "/run WCAHBuy(3730,1)" }, added = 0 }
		STEPS[7] = extra
		t:Draw()
		local r4, r99 = t.list:RowOf("step:4"), t.list:RowOf("step:99")
		out.away_open_step = (not r4.dim) and (t.PressOf(r4.entry) == nil) and (r4.entry.square ~= nil)
		out.away_nowhere_step = r99.dim == true and r99.inert == true
		t.chosen = "step:99"
		t:Draw()
		out.away_nowhere_skipped = t.chosen ~= "step:99"
		STEPS[7] = nil
		STEPS[4].place.nearest = nil
		WC.Market.Open, WC.Mail = wasOpen, wasMail
		t:Draw()
	end
	-- the cursor on the Mailbox's first step
	t.chosen = "step:3"
	t:Draw()
	out.square = t:Chosen().square and t:Chosen().square.words
	pad.square()
	out.aimed = AIMED
	t.chosen = "step:4"
	t:Draw()
	out.cross_button = pad.crossButton()
	out.macro = _G["WCToolCrossErrands"]:GetAttribute("macrotext")
	out.cross_words = prompt("PAD1")
	-- the button clicked: the errand named as its presser before its macro runs
	local b = _G["WCToolCrossErrands"]
	for _, h in ipairs(b.hooks.PreClick or {}) do h(b, "LeftButton", true) end
	out.pressing = PRESSING
	-- the step whose last press failed: why, on its row
	t.chosen = "step:5"
	t:Draw()
	local row = t.list:RowOf("step:5")
	out.failed_words = row and row.detail:GetText()
	t.chosen = "step:3"
	t:Draw()
	-- Selecting the actual route step is the read; no preliminary key edge.
	do
		local e = STEPS[3]
		e.done.posted, e.press = {item=2318,count=3,got=1}, {macro="/run WCAHPost(2318,3,100,2)"}
		local warm, reads, sent = false, 0, 0
		local trade = WC.Trade
		local quote, post, getCount = trade.PostQuote, trade.Post, C_Item.GetItemCount
		C_Item.GetItemCount = function(id) return id == 2318 and 2 or getCount(id) end
		trade.PostQuote = function(_,_,_,_,read)
			if warm then return "Ready", 23, "L2318" end
			if read then reads = reads+1 end
			return "Reading"
		end
		trade.Post = function(link,n,each,len)
			assert(PRESSING==3 and link=="L2318" and n==2 and each==100 and len==2)
			sent=sent+1
		end
		t:Draw()
		assert(reads>0 and not pad.crossButton() and sent==0)
		warm=true
		t:Draw()
		assert(pad.crossButton()=="WCToolHoldErrands")
		local h = WCToolHoldErrands
		local function gesture(seconds)
			h.scripts.PreClick(h,"LeftButton",true)
			BASE=BASE+seconds
			h.scripts.PreClick(h,"LeftButton",false)
			WCToolRelease("Errands")
		end
		gesture(.1); assert(sent==0)
		gesture(1); assert(sent==1)
		trade.PostQuote,trade.Post,C_Item.GetItemCount=quote,post,getCount
		e.done.posted,e.press=nil,nil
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
		t:Push(t.items[1].go)
		for _, b in ipairs(FIT(t, w)) do misfits[#misfits + 1] = b end
	end
	out.misfits = table.concat(misfits, "\n")
	return out
end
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
PAGE.pad.cross()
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


def load():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "ReadModel.lua"), encoding="utf-8").read())
    luagame.gate(lua)
    lua.execute(ERRANDS)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    # Errands' own words for a failed press and its press as a row takes it
    errands = open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua"), encoding="utf-8").read()
    for name in ("BuyOffer", "PostOffer", "FailedWhy", "FailedWords", "Wanted", "BuyOptions", "PressOf", "CanPress"):
        fn = re.search(r"(?ms)^function E\.%s\(.*?^end$" % name, errands)
        if not fn:
            sys.exit("E.%s not found in Errands.lua" % name)
        lua.execute("local E, reading = WC.Errands, {} " + fn.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Chart.lua"),
                 os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"),
                 os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsRoute.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # the ToolPage's tool: WC.ToolPage is wrapped to keep what it returns
    lua.execute("local make = WC.ToolPage function WC.ToolPage(...) TOOL = make(...) return TOOL end")
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    return lua


def shown_up(r):
    while r is not None:
        if not r["shown"]:
            return False
        r = r["parent"]
    return True


def main():
    lua = load()
    walk = lua.execute(WALK)
    o = walk(lua.eval("TOOL"))
    # Actual triangle drawer input: hold in place, abort on moving off, never commit twice.
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ConvMenu.lua"), encoding="utf-8").read())
    lua.execute("""
        GetCursorPosition = function() return 0, 0 end
        SetOverrideBindingClick, ClearOverrideBindings = function() end, function() end
        local make=WCConvMenu.CreateFontString
        function WCConvMenu:CreateFontString(...)
            local f=make(self,...); f.GetUnboundedStringWidth=f.GetStringWidth; return f
        end
        WC.Companion.built = function() return PAGE end
        local n = 0
        local list = {{"Remove",function() n=n+1 end,hold=WC.HOLD},{"Guide",function() end}}
        local function show(mouse)
            WC.Mouse=function() return mouse end
            WC.ConvMenu.Show(list,PAGE)
        end
        show(false)
        local pick = WCConvMenuPick.scripts.OnClick
        pick(nil,nil,true); BASE=BASE+.1; pick(nil,nil,false); assert(n==0)
        pick(nil,nil,true); BASE=BASE+1; WCConvMenuDown:Click(); WCConvMenuUp:Click()
        pick(nil,nil,false); assert(n==0)
        pick(nil,nil,true); BASE=BASE+1; pick(nil,nil,false); pick(nil,nil,false); assert(n==1)
        show(true)
        local b = WCConvMenu.hits[1]
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnLeave(b)
        b.scripts.OnClick(b,"LeftButton"); assert(n==1)
        b.scripts.OnMouseDown(b,"LeftButton"); BASE=BASE+1; b.scripts.OnClick(b,"LeftButton"); assert(n==2)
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
    want("a plan says where the next stop is", o["plan_detail"], "Mailbox   105 yd")
    want("a plan's slab draws its route: two done, the next, two to come", o["plan_route"], "done,done,next,false,false")
    want("the plan followed has no Follow", o["plan_square"], None)
    want("a standing errand's square", o["standing_square"], "Guide here")
    want("the trail in a plan", o["trail"], "Plans  >  Town run")
    want("circle in a plan names the plans", o["back"], "Plans")
    want("a row a step", o["steps"], "step:1,step:2,step:3,step:4,step:5,step:6")
    want("entering a plan skips done steps and starts on first open step", o["plan_first_chosen"], "step:3")
    want("cursor walk on plan never stops on dim/done steps", o["plan_walk_bad"], "")
    want("cursor walk skips done steps 1-2 and visits open steps 3-6", o["plan_walk_skipped_done"], True)
    want("done step has whole-row disabled look (desaturated icon, GRAY_FONT_COLOR, inert, no lamp)", o["done_disabled_look"], True)
    want("open step away from service with Guide here stays usable stop without press", o["away_open_step"], True)
    want("step away from service with no Where is dim, inert and skipped", (o["away_nowhere_step"], o["away_nowhere_skipped"]), (True, True))
    stops = str(o["stops"]).split("|")
    if len(stops) != 5 or not all(x.startswith("big:") for x in stops) or not stops[2].startswith("big:Mailbox"):
        problems.append("a label at each of the five stops, naming it in the title face: %r" % o["stops"])
    want("square on a step is Guide here", o["square"], "Guide here")
    want("Guide here aims at that step", o["aimed"], 3)
    want("a step's own button: cross is the secure button", o["cross_button"], "WCToolCrossErrands")
    want("the button's macro is the errand's", o["macro"], "/run WCMailCollect()")
    want("cross says the step's button", o["cross_words"], "Collect 3 sales")
    want("the step's errand named as its presser as its button is clicked", o["pressing"], 4)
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
    c = load().execute(CHANGES)
    want("an errand added while the plans show is drawn among them", c["added"], "plan:Town run,errand:9,errand:10")
    if "Repair the axe" not in str(c["added_words"]).split("|"):
        problems.append("the errand added has no row saying its words: %r" % c["added_words"])
    want("the plans stay shown as an errand is added", c["added_trail"], "Plans")
    want("a step removed leaves the plan's drawn rows", c["removed"], "step:1,step:2,step:4,step:5,step:6")
    want("the plan stays shown as its step is removed", c["removed_trail"], "Plans  >  Town run")
    want("the cursor on the removed step goes to the row now at its place", c["chosen"], "step:4")
    want("that row is the one lit", c["lit"], "step:4")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("errands route: plans, the itinerary's vine and numbers, the route's pins and legs, a step's own button, a change drawn while open held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
