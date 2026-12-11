"""Shared ErrandsRoute.lua stand-in harness."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
from harness_counter import GAME, page_widths  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")

ERRANDS = r"""
C_Map = { GetPlayerMapPosition = function() return { x = 0.5, y = 0.6 } end }
GetPlayerFacing = function() return 1 end
InCombatLockdown = function() return false end
local MAP_ART = { new = function() return {
	Draw = function() return { layerWidth = 1002, layerHeight = 668 } end, Layout = function() end, Shade = function() end } end }
WC.Has = function(cap) return cap == "mapArt" end
WC.Use = function(cap) return cap == "mapArt" and MAP_ART or nil end
local function place(name, map, x, y, npc) return { name = name, map = map, x = x, y = y, npc = npc } end
local A, B, C, D, F = place("Smith", 1454, 40, 50, 1), place("Innkeeper", 1454, 45, 55, 2), place("Mailbox", 1454, 52, 60, 3),
	place("Auction house", 1454, 60, 48, 4), place("Trak'gen", 1411, 30, 30, 5)
STEPS = {}
for i, s in ipairs({ { A, true }, { B, true }, { C }, { C }, { D }, { F } }) do
	STEPS[i] = { id = i, step = i, plan = "Town run", text = ("Step %d at %s"):format(i, s[1].name),
		place = { npc = s[1].npc }, at = s[1], done = {}, doneAt = s[2] and 1 or nil, added = 0 }
end
STEPS[4].done = { collected = { source = "auction" } }
STEPS[5].done = { bought = { item = 3730, count = 200, got = 0 } }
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
	Following = function() return "Town run" end, TrackerHidden = function() return false end,
	Aim = function(e) AIMED = e.id return true end,
	Pressing = function(e) PRESSING = e.id end,
	CurrentStep = function(plan)
		for _, e in ipairs(STEPS) do if e.plan == plan and not e.doneAt then return e end end
	end,
	Get = function(id)
		for _, e in ipairs(STEPS) do if e.id == id then return e end end
		if STANDING.id == id then return STANDING end
	end,
	HaveOf = function(c) return 0, c.items[1] end, SkillRank = function() return 0 end, ZoneName = function() return "A zone" end,
}
WC.Market = WC.Market or {}
WC.Market.Open = WC.Market.Open or function() return nil end
MAILOPEN = true
WC.Mail.CanCollect = function() return true end
WC.Mail.CanCompose = function() return true end
WC.Mail.House = function() end
WC.Mail.Collect = function(pick)
	assert(WC.Pressing() and pick == WC.Mail.House)
	COLLECTED = (COLLECTED or 0) + 1
end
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
    # Errands' own words for a failed press and its press as a row takes it (shared module upvalues)
    luagame.errands_offers(lua)
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"), os.path.join(CORE, "Chart.lua"),
                 os.path.join(CORE, "Lines.lua"), os.path.join(CORE, "MapView.lua"),
                 os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "Row.lua"), os.path.join(CORE, "PageChrome.lua"), os.path.join(CORE, "ToolPage.lua"), os.path.join(CORE, "ToolMouse.lua"),
                 os.path.join(ROOT, "addon", "WowCompanion_Errands", "ErrandsRoute.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    # the ToolPage's tool: WC.ToolPage is wrapped to keep what it returns
    lua.execute("local make = WC.ToolPage function WC.ToolPage(...) TOOL = make(...) return TOOL end")
    lua.execute("PAGE = CreateFrame('Frame', nil, WELL) PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in page_widths()))
    return lua

