"""The Compendium's trail and back on the actual page: going in grows the trail, going across starts a
new trail at the place's own path, back stays history (player/research/compendium-breadcrumb-audit-
2026-12-08.md, option B, the player's pick of 2026-12-08; its section 6, the walks below).

    python -I tools/guard.py tools/test_compendium_trail.py      (needs `pip install lupa`)

Each walk pushes the places its rows name (UI.push, as cross on a row does: the page decides in or
across, C.BookPlaces.door) and checks the trail's crumbs as drawn, the back control's name (said only when back
leaves the trail) and what circle's prompt names (always the place behind: history).
"""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_compendium import setup, MAP  # noqa: E402

NEIGHBOUR = 77

WALKS = r"""
local C, page = HarvestChecklist, BOOKPAGE
local UI, nav, P = C.BookUI, C.BookNav, C.BookPlaces
MOUSE = false
page:Show(); page:GetScript("OnShow")(page)
local function frames()
	for _ = 1, 60 do
		for _, f in ipairs(FRAMES) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.6) end end
		local due = TIMERS; TIMERS = {}; for _, fn in ipairs(due) do fn() end
	end
end
frames()
UI.page.host.head.w = 4000 -- room for every crumb: the fold is test_nav's
local problems = {}
local function plain(t) return (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function name(place) return plain(C.BookPlaces.name(place)) end
-- what the page shows: the trail's crumbs, the back control's name, circle's prompt
local function shown()
	C.BookRedraw()
	local got = {}
	for _, b in ipairs(UI.header.trail.buttons) do if b.shown then got[#got + 1] = plain(b.text.text) end end
	local back = UI.header.backText.shown and plain(UI.header.backText.text) or nil
	local circle
	for _, p in ipairs(page.pad.prompts()) do if p[1] == "PAD2" then circle = p[2] end end
	return table.concat(got, " > "), back, circle
end
local function expect(walk, trail, back, circle)
	local t, b, c = shown()
	if t ~= trail or b ~= back or c ~= circle then
		problems[#problems + 1] = ("%s: trail %q back %s circle %s; wanted %q back %s circle %s"):format(walk, t,
			tostring(b), tostring(c), trail, tostring(back), tostring(circle))
	end
end
local function home() nav:Reset(); C.BookRedraw() end
local function go(place) UI.push(place); frames() end
local function crumb(text)
	for _, b in ipairs(UI.header.trail.buttons) do
		if b.shown and plain(b.text.text) == text then b.scripts.OnClick(b); frames(); return end
	end
	problems[#problems + 1] = "no crumb " .. text
end

local nearby, zones = P.list("nearby", nil, "Nearby"), P.list("zones", nil, "Zones")
local zone = P.list("zone", MAP, ZONE_NAME)
local grull, kodo = P.thing("npc:8"), P.thing("npc:3")
local G, K, Z = name(grull), name(kodo), ZONE_NAME

-- Nearby > Grull > Where: the zone (across)
home(); go(nearby); go(grull); go(zone)
expect("Nearby > Grull > its zone", "Home > Zones > " .. Z, G, G)
-- ... then a row of the zone (in)
go(kodo)
expect("... then Kodo from the zone's rows", "Home > Zones > " .. Z .. " > " .. K, nil, Z)
-- ... circle, circle: history
UI.pop(); frames(); UI.pop(); frames()
expect("... circle, circle", "Home > Nearby > " .. G, nil, "Nearby")

-- Zones > the zone > Kodo > Where: the zone, on the stack: popped back to it
home(); go(zones); go(zone); go(kodo); go(zone)
expect("Zones > zone > Kodo > its zone", "Home > Zones > " .. Z, nil, "Zones")

-- a profession's recipe > its material (thing to thing: across, the record's own path is Home)
local line, recipes
for l, ids in pairs(C.LineRecipes) do if not line or l < line then line, recipes = l, ids end end
local recipe, material = P.thing("recipe:" .. recipes[1]), P.thing("item:159")
home(); go(P.list("recipes", nil, "Professions")); go(P.list("recipes", line, "Line"))
expect("Professions > a line", "Home > Professions > Line", nil, "Professions")
go(recipe); go(material)
expect("a line > recipe > material", "Home > " .. name(material), name(recipe), name(recipe))

-- a level (in) then a record from it (across)
local wolf = P.thing("npc:901")
home(); go(nearby); go(wolf); go(P.thing("npcloot:901"))
local gives = name(P.thing("npcloot:901"))
expect("Wolf > what it gives", "Home > Nearby > " .. name(wolf) .. " > " .. gives, nil, name(wolf))
go(material)
expect("Wolf > what it gives > an item", "Home > " .. name(material), gives, gives)

-- a zone's point of interest leading to another zone (across: not its own parent)
local other = P.list("zone", NEIGHBOUR, "Other Zone")
home(); go(zones); go(zone); go(other)
expect("zone > Leads to another", "Home > Zones > Other Zone", Z, Z)

-- the Map of a List: its pins go in; the Map of a record: its pins go across
home(); go(nearby)
local map = P.map(nav:Top()); go(map); go(grull)
expect("Nearby > Map > pin", "Home > Nearby > Map > " .. G, nil, "Map")
home(); go(grull)
go(P.map(nav:Top())); go(kodo)
expect("Grull's Map > pin", "Home > " .. K, "Map", "Map")

-- a tool's link in, then across from it
local backed = 0
C.OpenFrom({ key = "test:selling", tab = "Auction", trail = { "Auction", "Selling" }, back = function() backed = backed + 1 end }, "item:159")
frames()
expect("Auction > Selling > item", "Auction > Selling > " .. name(material), nil, "Selling")
go(P.thing("npc:900"))
expect("... > its seller", "Home > " .. name(P.thing("npc:900")), name(material), name(material))
UI.pop(); frames(); UI.pop(); frames()
if backed ~= 1 or nav:Depth() ~= 1 then problems[#problems + 1] = "the tool's link: circle did not hand back" end

-- a path crumb not on the stack opens its place across; back returns
home(); go(nearby); go(grull); go(zone)
crumb("Zones")
expect("Zones crumb above an across zone", "Home > Zones", Z, Z)
UI.pop(); frames()
expect("... circle", "Home > Zones > " .. Z, G, G)
-- Home's crumb: Home
crumb("Home")
local t, b = shown()
if t ~= "Home" or b ~= nil or nav:Depth() ~= 1 then problems[#problems + 1] = "the Home crumb: " .. t end

-- a search result from Home (in)
home(); go(P.thing("npc:901"))
expect("Home > a search result", "Home > " .. name(wolf), nil, "Home")

-- the door rules alone (C.BookPlaces.door)
local function door(from, to, want, what)
	local got = C.BookPlaces.door(from, to)
	if got ~= want then problems[#problems + 1] = ("door %s: %s, wanted %s"):format(what, got, want) end
end
door(P.home(), zone, "in", "Home to a list")
door(zones, zone, "in", "Zones to a zone")
door(zone, kodo, "in", "a zone to its row")
door(kodo, zone, "across", "a record to its zone")
door(kodo, grull, "across", "a record to a record")
door(kodo, P.thing("npcknown:3"), "in", "a record to its level")
door(kodo, P.thing("credits:1"), "in", "a record to Credits")
door(kodo, P.chart(159), "in", "a record to Prices")
door(P.list("section", "npc:8|Sells"), material, "across", "a section's list to a record")
door(zone, P.list("zonequests", MAP, "q"), "in", "a zone to its quests")
door(zone, P.list("zonequests", NEIGHBOUR, "q"), "across", "a zone to another's quests")
door(P.list("pick", "profession", "Profession trainers"), P.list("profession", 165, "t"), "in", "trainers to a line's")
door(zone, zones, "across", "a zone to Zones")
return problems
"""


if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    g = lua.globals()
    zone_name = lua.eval("HarvestChecklist.BookFormat.zoneName")(MAP)
    g.ZONE_NAME, g.NEIGHBOUR = zone_name, NEIGHBOUR
    problems = lua.execute(WALKS)
    problems = [problems[i] for i in range(1, len(problems) + 1)]
    for p in problems:
        print("FAIL", p)
    print("trail walks: %s" % ("ok" if not problems else "%d problems" % len(problems)))
    sys.exit(1 if problems else 0)
