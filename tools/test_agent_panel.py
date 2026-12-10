"""Agent Chat side panel tests (WC.Lines, WC.MapView, WC.LiveValue, WC.PanelBuild, WC.Panel).

Run with: python -I tools/test_agent_panel.py (needs `pip install lupa`).
Covers all 10 section types, controller navigation & one-cursor invariant, protected tap/hold
macros and combat lockdown, mouse parity & verb dock, waiting Chat offer integration, reload
persistence across conversations, icon homogeneity, and zero parented frames while drawing.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402, F401
import luagame  # noqa: E402
from harness_counter import GAME  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")

SETUP = r"""
DRAWING = false
local origCreateFrame = CreateFrame
function CreateFrame(kind, name, parent, template)
	if parent ~= nil and DRAWING then
		error("a " .. tostring(kind) .. " made with a parent while drawing:\n" .. debug.traceback(), 2)
	end
	local f = origCreateFrame(kind, name, parent, template)
	if not f.GetRect then
		f.GetRect = function() return 10, 10, 200, 30 end
	end
	if not f.GetFrameStrata then
		f.GetFrameStrata = function() return "MEDIUM" end
	end
	if not f.IsForbidden then
		f.IsForbidden = function() return false end
	end
	return f
end

NOW = 10000
GetTime = function() return NOW end
time = function() return NOW end
date = os.date
InCombatLockdown = function() return COMBAT == true end
COMBAT = false
MOUSE = false
WC.Mouse = function() return MOUSE end
WC.HOLD = 0.8
WC.Kept = WC.Kept or function(k)
	WC._kept = WC._kept or {}
	WC._kept[k] = WC._kept[k] or {}
	return WC._kept[k]
end
WC.KeptHook = WC.KeptHook or function(K, name, f, script, fn)
	K._hooks = K._hooks or {}
	K._hooks[name] = fn
	if not K._hooked then K._hooked = {} end
	if not K._hooked[name] then
		K._hooked[name] = true
		f:HookScript(script, function(...) if K._hooks[name] then K._hooks[name](...) end end)
	end
end
WC.ItemName = function(id)
	local names = { [8170] = "Rugged Leather", [14047] = "Runecloth", [3730] = "Big Bear Meat", [12037] = "Mystery Meat" }
	return names[id] or ("Item " .. tostring(id))
end
WC.HasAtlas = function() return true end
WC.FadeStacked = function(t) return t end
WC.Send = function(msg, ...)
	SENT_EVENTS = SENT_EVENTS or {}
	SENT_EVENTS[#SENT_EVENTS + 1] = { msg, ... }
	for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
end

RegisterStateDriver = function() end
GetMoney = function() return 123456 end
GetZoneText = function() return "Silithus" end
GetSubZoneText = function() return "Cenarion Hold" end
GetPlayerFacing = function() return 0.5 end
GetInventoryItemID = function(_, slot) return slot == 16 and 8170 or nil end
GetInventoryItemLink = function(_, slot) return slot == 16 and "item:8170" or nil end
IsSpellKnown = function(id) return id == 2018 end
C_Spell = {
	GetSpellName = function(id) return id == 2018 and "Blacksmithing" or ("Spell " .. id) end,
	GetSpellTexture = function() return 136241 end,
	GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
}
C_Item = {
	GetItemIconByID = function(id) return 134250 + (tonumber(id) or 0) % 10 end,
	GetItemInfo = function(id) return WC.ItemName(id), "item:" .. tostring(id), 1, 50, 0, "Trade Goods", "Leather", 20, "", 134256, 500 end,
	GetItemCount = function(id, bank)
		if id == 8170 then return bank and 25 or 12 end
		if id == 14047 then return bank and 40 or 40 end
		return 0
	end,
	GetDetailedItemLevelInfo = function() return 50 end,
}
C_Container = {
	GetContainerNumFreeSlots = function(b) return b == 0 and 8 or 0 end,
	GetItemCooldown = function() return 0, 0, 1 end,
}
C_Map = {
	GetMapInfo = function(id) return { name = id == 1451 and "Silithus" or ("Zone " .. tostring(id)) } end,
	GetBestMapForUnit = function() return 1451 end,
	GetPlayerMapPosition = function() return { x = 0.50, y = 0.35 } end,
}
C_QuestLog = {
	IsQuestFlaggedCompleted = function(id) return id == 9001 end,
	IsOnQuest = function(id) return id == 9002 end,
	GetTitleForQuestID = function(id) return "Quest " .. tostring(id) end,
	GetQuestObjectives = function(id)
		if id == 9002 then return { { text = "0/10 Scorpid Stingers", finished = false } } end
		return {}
	end,
}

-- Capabilities
AIMED = nil
PINNED = nil
OPENED_COMPENDIUM = nil
LINK_RUNS = {}
LINK_HANDLERS = {}
OFFER_WAITING = nil
VIEW_SLOT = ""
WowCompanion_ViewSlot = function() return VIEW_SLOT end
WowCompanionAgentDB = {}

local CAPS = {
	mapArt = {
		new = function()
			return {
				Draw = function() return { layerWidth = 1002, layerHeight = 668 } end,
				Layout = function() end,
				Shade = function() end,
			}
		end,
		look = function() return { area = { 0.8, 0.6, 0.32, 0.38 }, areaEdge = { 0.96, 0.78, 0.46, 1 },
			roam = { 0.84, 0.94, 1, 0.28 }, roamEdge = { 0.75, 0.9, 1, 1 }, edge = 1.5, dimSize = 13, arrow = 22 } end,
	},
	nav = {
		here = function() return 1, 1000, 2000 end,
		world = function(map, x, y) return 1, 1000 + (x - 50) * 10, 2000 + (y - 35) * 10 end,
		to = function(map, x, y, name) AIMED = { map = map, x = x, y = y, name = name } end,
	},
	pins = {
		add = function(map, x, y, label) PINNED = { map = map, x = x, y = y, label = label } end,
	},
	market = {
		house = function() return "Horde" end,
		scanAge = function() return 900 end,
		item = function(id)
			if id == 8170 then
				return { house = "Horde", taken = NOW - 900, floor = 1464, normal = 1653, sold = 1695,
					listed = 7368, auctions = 214, perDay = 20859.6,
					ladder = { { each = 1464, count = 184 }, { each = 1497, count = 19 } } }
			end
			if id == 14047 then
				return { house = "Horde", taken = NOW - 900, floor = 950, normal = 1050, listed = 500, perDay = 5.4 }
			end
			return nil
		end,
		history = function()
			return { { t = NOW - 86400, low = 1500, gone = 40 }, { t = NOW - 3600, low = 1464, gone = 60 } }
		end,
	},
	compendium = {
		zoneName = function(m) return m == 1451 and "Silithus" or ("Zone " .. tostring(m)) end,
		zone = function(m) return { name = "Silithus", known = 120, seen = 45, walked = 0.62 } end,
		thing = function(kind, id)
			if kind == "item" and id == 8170 then
				return { kind = "item", id = 8170, name = "Rugged Leather",
					sources = {
						{ type = "skin", npc = 11735, drops = 2, of = 55 },
						{ type = "drop", npc = 15170, drops = 1, of = 4 },
					} }
			end
			if kind == "npc" and id == 11735 then
				return { kind = "npc", id = 11735, name = "Stonelash Scorpid", word = "Creature",
					level = { lo = 54, hi = 55 }, kills = 12,
					spots = { { map = 1451, x = 53.3, y = 31.3, zone = "Silithus" } },
					drops = { { item = 8170, drops = 2, of = 55, claimed = false } } }
			end
			if kind == "npc" and id == 15170 then
				return { kind = "npc", id = 15170, name = "Rutgar Glyphshaper", word = "NPC",
					title = "Cenarion Circle", services = { "Quest" },
					spots = { { map = 1451, x = 51.2, y = 38.9, zone = "Silithus" } },
					quests = { { id = 9002, title = "Glyphs of Silithus", claimed = false } } }
			end
			if kind == "object" and id == 500 then
				return { kind = "object", id = 500, name = "Rich Thorium Vein", gather = 186, opened = 8,
					spots = { { map = 1451, x = 44.0, y = 28.0, zone = "Silithus" } },
					gave = { { item = 8170, count = 3 } } }
			end
			if kind == "quest" and id == 9002 then
				return { kind = "quest", id = 9002, name = "Glyphs of Silithus",
					spots = { { map = 1451, x = 51.2, y = 38.9, kind = "npc", id = 15170, name = "Rutgar Glyphshaper", role = "Starts" } } }
			end
			return nil
		end,
	},
	errands = {
		get = function(id) return id == 7 and { id = 7, text = "Skin scorpids", note = "North camp" } or nil end,
		state = function() return { words = "8 left", tone = "gold", count = "12/20" } end,
		where = function() return { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" } end,
		measured = function() return { yards = 184 } end,
		plan = function(p)
			if p == "Silithus" then
				return { { id = 7, text = "Skin scorpids" } }
			end
			return {}
		end,
		aim = function(e) AIMED = { errand = e.id } end,
	},
}
WC.Has = function(cap, method)
	return CAPS[cap] and type(CAPS[cap][method]) == "function" and "Stub" or nil
end
WC.Use = function(cap) return CAPS[cap] end
WC.Conversations = {
	list = { "", "l1" },
	Label = function(s) return s == "" and "Main" or "Addons" end,
	Wire = function(s) return s == "" and "main" or s end,
}
WowCompanion_Strip = {
	Command = function(req, cb)
		STRIP_COMMANDS = STRIP_COMMANDS or {}
		STRIP_COMMANDS[#STRIP_COMMANDS + 1] = req
		if cb then cb(true) end
	end,
}
WC.Link = {
	Handle = function(kind, fn) LINK_HANDLERS[kind] = fn end,
	Run = function(step)
		LINK_RUNS[#LINK_RUNS + 1] = step
		if step.kind and LINK_HANDLERS[step.kind] then return LINK_HANDLERS[step.kind](step) end
	end,
	Ask = function(text, slot)
		ASKED = { text = text, slot = slot }
		return true
	end,
	Current = function() return VIEW_SLOT end,
	Unheard = function() return OFFLINE == true end,
}
WC.Offer = {
	BUTTON = "WCOfferPress",
	Waiting = function() return OFFER_WAITING end,
}
WC.ConvMenu = { Show = function(menu) LAST_MENU = menu end }

-- Stand-in Companion window frame with headerBand, convWell, chatWell, askWell, footRule
WINDOW = CreateFrame("Frame", "WowCompanionLog", UIParent)
WINDOW:SetSize(820, 560)
WINDOW.currentTab = 1
WINDOW.headerBand = CreateFrame("Frame", nil, WINDOW)
WINDOW.headerBand:SetSize(800, 32)
WINDOW.convWell = CreateFrame("Frame", nil, WINDOW.headerBand)
WINDOW.chatWell = CreateFrame("Frame", nil, WINDOW)
WINDOW.askWell = CreateFrame("Frame", nil, WINDOW)
WINDOW.footRule = CreateFrame("Frame", nil, WINDOW)
WINDOW.messages = { Layout = function() LAYOUT_CALLS = (LAYOUT_CALLS or 0) + 1 end }

WC.Companion = {
	built = function() return WINDOW end,
	CanOpen = function(kind, key) return kind == "thing" and key ~= nil end,
	Open = function(kind, key) OPENED_COMPENDIUM = { kind = kind, key = key } end,
}
"""

TESTS = r"""
-- Window build calls WC.Panel.PlaceRoom(WINDOW) before any drawing occurs.
WC.Panel.PlaceRoom(WINDOW)

-- 1. All 10 section types build cleanly and render with DRAWING = true (zero parented frames!)
DRAWING = true
assert(not pcall(CreateFrame, "Frame", nil, WINDOW), "stand-in must reject parented frames while drawing")

local res = WC.Link.Run({
	kind = "panel",
	title = "Rugged Leather",
	views = {
		{ label = "Summary", sections = { { type = "thing", kind = "item", id = 8170, part = "summary" } } },
		{ label = "Prices", sections = { { type = "chart", item = 8170, span = "7d" } } },
		{ label = "Sources", sections = { { type = "thing", kind = "item", id = 8170, part = "sources" } } },
	},
})
assert(res == "panel opened: Rugged Leather", "unexpected open return: " .. tostring(res))
assert(WC.Panel.IsOpen(), "panel should be open")
assert(not WC.Panel.Entered(), "panel should rest at Chat level until Cross")
assert(WC.Panel.Title() == "Rugged Leather")

-- Resting at Chat level: one cursor rule (no row chosen/lit, header trail hidden)
local K = WC.Kept("Agent/Panel")
assert(not K.ui.head:IsShown(), "header trail must stay hidden while resting at Chat level")
assert(K.ui.convWell == nil or WINDOW.convWell:IsShown(), "convWell stays visible at Chat level")
for _, row in ipairs(K.list.rows or {}) do
	assert(not row.chosen, "no panel row may be lit while resting at Chat level")
end

-- Check Sold / day formatted with comma grouping (20,860 not 20859.6)
local foundRate = false
for _, ln in ipairs(K.built.lines or {}) do
	if ln.text == "Sold / day" then
		assert(ln.value == "20,860", "Sold / day should group thousands: got " .. tostring(ln.value))
		foundRate = true
	end
end
assert(foundRate, "Sold / day line missing")

-- 2. Enter panel via controller Cross
WC.Panel.Enter()
assert(WC.Panel.Entered(), "panel should be entered")
assert(K.ui.head:IsShown(), "header trail must show when entered")
assert(not WINDOW.convWell:IsShown(), "convWell hides while panel trail occupies header band")
-- another tab: the Chat tab's header (its conversation tabs) is never shown there, entered or not
WINDOW.currentTab = 2
WC.Panel.OnTab(WINDOW, 2)
assert(not WINDOW.convWell:IsShown(), "convWell stays hidden on another tab")
WC.Panel.PlaceRoom(WINDOW)
assert(not WINDOW.convWell:IsShown(), "convWell stays hidden on another tab after a relayout")
WINDOW.currentTab = 1
WC.Panel.OnTab(WINDOW, 1)
WC.Panel.Enter()
local chosen = WC.Panel.Chosen()
assert(chosen and chosen.name == "Stonelash Scorpid", "first source row should be chosen")
assert(K.list.mixed == nil, "SOURCES list must not mix art and glyph icons")

local pad = WC.Panel.PadPage().pad
local prompts = pad.prompts()
assert(prompts[1][1] == "PAD1" and prompts[1][2] == "Stonelash Scorpid", "Cross should name door")
assert(prompts[2][1] == "PAD2" and prompts[2][2] == "Chat", "Circle should name Chat")
assert(prompts[3][1] == "DIRPADHORIZONTAL" and prompts[3][2] == "View", "D-pad H should say View")
assert(pad.squareLabel() == "Guide me", "Square should offer Guide me")

-- Square guides to Stonelash Scorpid
pad.square()
assert(AIMED and AIMED.map == 1451 and math.abs(AIMED.x - 53.3) < 0.01, "Square should aim at chosen row spot")

-- Move cursor down to second source
pad.move(0, 1)
assert(WC.Panel.Chosen().name == "Rutgar Glyphshaper", "move(0,1) should select second source")

-- Drill into Rutgar Glyphshaper (depth 2)
pad.cross()
assert(K.nav:Depth() == 2, "drilling into door should push Nav depth 2")
assert(K.built.title == "Rutgar Glyphshaper")
local p2 = pad.prompts()
local circlePrompt
for _, pr in ipairs(p2) do if pr[1] == "PAD2" then circlePrompt = pr[2] end end
assert(circlePrompt == "Rugged Leather", "Circle at depth 2 should name parent place, got " .. tostring(circlePrompt))

-- Circle pops back to depth 1 and restores cursor on Rutgar Glyphshaper
pad.circle()
assert(K.nav:Depth() == 1, "Circle should pop back to depth 1")
assert(WC.Panel.Chosen().name == "Rutgar Glyphshaper", "cursor should restore on return")

-- Left/right switches view chip to Prices (chart + ladder)
pad.move(1, 0)
assert(K.built.viewKey == 2, "move(1,0) should advance to Prices view")
assert(K.built.chart ~= nil, "Prices view should have chart")
assert(K.ui.chart:IsShown(), "WC.Chart should be shown")

-- Circle at depth 1 exits to Chat without closing panel
pad.circle()
assert(not WC.Panel.Entered(), "Circle at depth 1 exits panel")
assert(WC.Panel.IsOpen(), "panel remains open after exiting to Chat")

-- 3. Map section (route + shaded areas + click pick)
WC.Link.Run({
	kind = "panel",
	title = "Silithus Route",
	sections = {
		{
			type = "map",
			map = 1451,
			route = true,
			marks = {
				{ kind = "npc", id = 15170, label = "Rutgar Glyphshaper" },
				{ kind = "spot", x = 53.3, y = 31.3, label = "Stonelash Scorpids" },
			},
			areas = {
				{ x0 = 48, y0 = 26, x1 = 58, y1 = 36, tone = "area" },
				{ x = 41, y = 42, radius = 4, tone = "roam" },
			},
		},
	},
})
WC.Panel.Enter()
assert(K.ui.mapView.frame:IsShown(), "MapView should be shown")
assert(K.ui.mapView.overlay ~= nil, "MapView should have dedicated overlay frame above canvas")
assert(#K.built.items == 2 and K.built.items[1].spot.map == 1451)

-- 4. Compare + List (including mixed icon normalization) + Plan + Live + Facts + Object/Quest/Recipe/Zone/Equip/Errand
WC.Link.Run({
	kind = "panel",
	title = "All Sections",
	sections = {
		{ type = "compare", kind = "item", ids = { 8170, 14047 }, metrics = { "price", "vendor", "bags" } },
		{ type = "list", label = "MIXED", entries = {
			{ kind = "item", id = 8170 },
			{ kind = "npc", id = 15170 },
			{ kind = "quest", id = 9002 },
			{ kind = "spot", map = 1451, x = 50, y = 40, label = "Camp" },
		} },
		{ type = "plan", label = "PREP", steps = {
			{ kind = "quest", id = 9001, label = "Done quest" },
			{ kind = "item", id = 8170, need = 20, label = "Gather leather" },
			{ kind = "spell", id = 2018 },
			{ kind = "errand", id = 7 },
		} },
		{ type = "live", label = "LIVE", values = {
			{ kind = "bag_count", id = 8170, need = 20 },
			{ kind = "gold" },
			{ kind = "bag_free" },
			{ kind = "zone" },
			{ kind = "scan_age" },
			{ kind = "spell_cd", id = 2018 },
			{ kind = "countdown", at = NOW + 125, label = "Buff" },
			{ kind = "price", id = 8170 },
		} },
		{ type = "facts", label = "NOTES", rows = { { key = "Route", value = "North", tone = "gold" } } },
	},
})
WC.Panel.Enter()
assert(K.list.mixed == nil, "mixed art+glyph list run must normalize so Style.List never mixes icons")
assert(K.built.tableLines and #K.built.tableLines[1] == 3, "compare table should have head + 2 item rows")
assert(K.built.hasLive == true)

-- Exercise remaining thing kinds cleanly
for _, spec in ipairs({
	{ type = "thing", kind = "object", id = 500 },
	{ type = "thing", kind = "quest", id = 9002 },
	{ type = "thing", kind = "recipe", id = 2018 },
	{ type = "thing", kind = "zone", id = 1451 },
	{ type = "thing", kind = "equip", id = 16 },
	{ type = "thing", kind = "errand", id = 7 },
	{ type = "thing", kind = "plan", id = "Silithus" },
}) do
	local built = WC.PanelBuild.Build({ sections = { spec } }, 1, {})
	assert(built and built.title and built.title ~= "", "thing kind failed to build: " .. spec.kind)
end

-- 5. Choices + Actions (protected tap vs hold macro) + Waiting Chat Offer
OFFER_WAITING = "Reload UI"
WC.Link.Run({
	kind = "panel",
	title = "Actions",
	sections = {
		{ type = "choices", options = { { label = "Farm now", reply = "Let's farm" } } },
		{ type = "actions", buttons = {
			{ label = "Target Rutgar", macro = "/target Rutgar Glyphshaper" },
			{ label = "Spend Gold", macro = "/use Hearthstone", cost = true },
			{ label = "Open Item", open_kind = "item", open_id = 8170 },
		} },
	},
})
WC.Panel.Enter()
assert(WC.Panel.Chosen().name == "Farm now")
-- Tap choice sends reply through WowCompanion_Strip.Command; sent row becomes waiting/dim so cursor advances to "Target Rutgar"
pad.cross()
assert(STRIP_COMMANDS and STRIP_COMMANDS[#STRIP_COMMANDS] == "ask main Let's farm", "choice should send reply via WowCompanion_Strip.Command")
assert(WC.Panel.Chosen().name == "Target Rutgar", "cursor should advance past Sent choice to Target Rutgar")
assert(pad.crossButton() == "WCPanelPress", "macro action should bind Cross to WCPanelPress")
local btn = _G.WCPanelPress
local pre = btn:GetScript("PreClick")
local post = btn:GetScript("PostClick")
-- Down then Up arms macrotext for free macro
pre(btn, "LeftButton", true)
pre(btn, "LeftButton", false)
assert(btn:GetAttribute("macrotext") == "/target Rutgar Glyphshaper", "free macro should arm on tap")
post(btn, "LeftButton", false)
assert(btn:GetAttribute("macrotext") == nil, "PostClick must clear macrotext")

-- Move to cost macro action ("Spend Gold") -> requires WC.HOLD (0.8s)
pad.move(0, 1)
assert(WC.Panel.Chosen().name == "Spend Gold")
pre(btn, "LeftButton", true)
NOW = NOW + 0.3 -- too short!
pre(btn, "LeftButton", false)
assert(btn:GetAttribute("macrotext") == nil, "short tap must NOT arm cost macro")
pre(btn, "LeftButton", true)
NOW = NOW + 0.9 -- held past WC.HOLD!
pre(btn, "LeftButton", false)
assert(btn:GetAttribute("macrotext") == "/use Hearthstone", "full hold must arm cost macro")
post(btn, "LeftButton", false)

-- Move to Open Item door and check Compendium open
pad.move(0, 1)
assert(WC.Panel.Chosen().name == "Open Item")
pad.cross()
assert(OPENED_COMPENDIUM and OPENED_COMPENDIUM.key == "item:8170")

-- Move to waiting Chat OFFERED row -> routes crossButton to WC.Offer.BUTTON
pad.move(0, 1)
assert(WC.Panel.Chosen().key == "chat:offer" and WC.Panel.Chosen().name == "Reload UI")
assert(pad.crossButton() == "WCOfferPress", "waiting Chat Offer must route directly to WC.Offer.BUTTON")
OFFER_WAITING = nil

-- 6. Combat lockdown blocks panel entry and secure crossButton
COMBAT = true
assert(not WC.Panel.Entered(), "Entered() must be false in combat")
assert(pad.crossButton() == nil, "crossButton() must return nil in combat")
COMBAT = false

-- 7. Earlier panels history level
assert(WC.Panel.HistoryCount() >= 3, "history should retain earlier panels")
WC.Panel.OpenHistory()
assert(K.built.title == "Panels" and #K.built.items >= 3, "history place should list earlier panels")

-- 8. Mouse parity (verb dock shown, no controller trail, sub-trail at depth > 1)
MOUSE = true
WC.Send("INPUT_MODE", true)
assert(not WC.Panel.Entered(), "mouse mode must not be in controller Entered state")
assert(K.ui.dock:IsShown(), "mouse mode must show bottom verb dock")
assert(not K.ui.head:IsShown(), "controller header trail must stay hidden in mouse mode")
MOUSE = false
WC.Send("INPUT_MODE", false)

-- 9. Per-conversation scoping & reload persistence + Close
VIEW_SLOT = "l1"
WC.Panel.OnConversation("l1")
assert(not WC.Panel.IsOpen(), "conversation l1 has no panel open yet")
WC.Link.Run({ kind = "panel", slot = "l1", title = "Addons Panel", sections = { { type = "facts", rows = { { key = "Slot", value = "l1" } } } } })
assert(WC.Panel.IsOpen() and WC.Panel.Title() == "Addons Panel")
VIEW_SLOT = ""
WC.Panel.OnConversation("")
assert(WC.Panel.IsOpen() and WC.Panel.Title() ~= "Addons Panel", "Main conversation retains its own panel")
local closeRes = WC.Link.Run({ kind = "panel", close = true })
assert(closeRes == "panel closed" and not WC.Panel.IsOpen(), "close=true closes panel cleanly")

DRAWING = false
return "ok"
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    lua.execute(SETUP)
    for path in (
        os.path.join(CORE, "Background.lua"),
        os.path.join(CORE, "Style.lua"),
        os.path.join(CORE, "ScrollBar.lua"),
        os.path.join(CORE, "Chart.lua"),
        os.path.join(CORE, "Lines.lua"),
        os.path.join(CORE, "MapView.lua"),
        os.path.join(CORE, "LiveValue.lua"),
        os.path.join(CORE, "Nav.lua"),
        os.path.join(AGENT, "PanelBuild.lua"),
        os.path.join(AGENT, "Panel.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
    out = lua.execute(TESTS)
    assert out == "ok", f"unexpected result: {out}"
    print("test_agent_panel: all assertions passed")


if __name__ == "__main__":
    main()
