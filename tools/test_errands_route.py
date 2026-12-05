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
  - a step's own button: cross is the secure button, its macro the errand's;
  - square is Guide here, and nothing shows a raw ID.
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
STANDING = { id = 9, text = "Scan the Orgrimmar house", place = { nearest = "auction" }, at = D, done = {}, added = 1 }
AIMED = nil
WC.Errands = {
	Views = {}, Plan = function(name) return name == "Town run" and STEPS or {} end,
	List = function()
		local out = {}
		for _, e in ipairs(STEPS) do if not e.doneAt then out[#out + 1] = e end end
		out[#out + 1] = STANDING
		return out
	end,
	Where = function(e) return e.at end, Measured = function(id) return { yards = 35 * id } end,
	Store = function() return { following = "Town run" } end, Aim = function(e) AIMED = e.id return true end,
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
	out.standing_square = prompt("PAD3") or (t:Chosen().square and t:Chosen().square.words)
	t.chosen = "plan:Town run"
	t:Draw()
	pad.cross()
	out.trail = t:TrailWords()
	out.back = prompt("PAD2")
	out.steps, out.stops = items(t)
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
	t.chosen = "step:3"
	t:Draw()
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


def shown_up(r):
    while r is not None:
        if not r["shown"]:
            return False
        r = r["parent"]
    return True


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    lua.execute(ERRANDS)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Chart.lua"),
                 os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"),
                 os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsRoute.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # the ToolPage's tool: WC.ToolPage is wrapped to keep what it returns
    lua.execute("local make = WC.ToolPage function WC.ToolPage(...) TOOL = make(...) return TOOL end")
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    walk = lua.execute(WALK)
    o = walk(lua.eval("TOOL"))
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
    stops = str(o["stops"]).split("|")
    if len(stops) != 5 or not all(x.startswith("big:") for x in stops) or not stops[2].startswith("big:Mailbox"):
        problems.append("a label at each of the five stops, naming it in the title face: %r" % o["stops"])
    want("square on a step is Guide here", o["square"], "Guide here")
    want("Guide here aims at that step", o["aimed"], 3)
    want("a step's own button: cross is the secure button", o["cross_button"], "WCToolCrossErrands")
    want("the button's macro is the errand's", o["macro"], "/run WCMailCollect()")
    want("cross says the step's button", o["cross_words"], "Collect 3 sales")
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
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("errands route: plans, the itinerary's vine and numbers, the route's pins and legs, a step's own button held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
