"""Agent Chat side panel tests (WC.Pages, WC.Lines, WC.MapView, WC.LiveValue, WC.PanelBuild, WC.Panel).

Run with: python -I tools/guard.py tools/test_agent_panel.py (needs `pip install lupa`).
Covers canonical WC.Pages addresses & links across Compendium/Errands/Counter/Settings/Equip,
multi-level browsing with per-level view chips, Open-in-Tab with `from` back-links, zero talk-back
to the agent, browsable option sub-pages & comparisons, maps, charts, plans, live values, protected
tap/hold macros, the Reload UI action a reload asks for, combat lockdown, mouse parity, reload
persistence, and zero parented frames while drawing.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import harness_compendium  # noqa: E402
import luagame  # noqa: E402
from harness_counter import GAME  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")
ERRANDS = os.path.join(ROOT, "addon", "WowCompanion_Errands")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")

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
WC.Saved = function(_, key) _G[key] = _G[key] or {} end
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
local function itemName(id)
	local names = { [8170] = "Rugged Leather", [14047] = "Runecloth", [3730] = "Big Bear Meat" }
	return names[id] or ("Item " .. tostring(id))
end
EMPTY = "Empty"
GetLocale = function() return "enUS" end
WC.HasAtlas = function() return true end
WC.FadeStacked = function(t) return t end
WC.Send = function(msg, ...)
	SENT_EVENTS = SENT_EVENTS or {}
	SENT_EVENTS[#SENT_EVENTS + 1] = { msg, ... }
	for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
end

RegisterStateDriver = function() end
ClearOverrideBindings = function() end
SetOverrideBinding = function() end
WC.AfterCombat = function(fn) if not InCombatLockdown() then fn() end end
WC.Keys = function() end
GetMoney = function() return 123456 end
GetZoneText = function() return "Silithus" end
GetSubZoneText = function() return "Cenarion Hold" end
GetPlayerFacing = function() return 0.5 end
SECRET = {}
function issecretvalue(v) return v == SECRET end
NUM_BAG_SLOTS = 0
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
	IsItemDataCachedByID = function() return true end,
	GetItemInfo = function(id) return itemName(id), "item:" .. tostring(id), 1, 50, 0, "Trade Goods", "Leather", 20, "", 134256, 500 end,
	GetItemCount = function(id, bank)
		if id == 8170 then return bank and 25 or 12 end
		if id == 14047 then return bank and 40 or 40 end
		return 0
	end,
	GetDetailedItemLevelInfo = function() return 50 end,
}
C_Container = {
	GetContainerNumSlots = function() return 1 end,
	GetContainerItemID = function() return 8170 end,
	GetContainerNumFreeSlots = function(b) return b == 0 and 8 or 0 end,
	GetItemCooldown = function() return 0, 0, 1 end,
}
GetTimePreciseSec = GetTime
GetServerTime = function() return 0 end
UnitPosition = function() return 0, 0, 0, 1 end
CreateVector2D = function(x, y) return { x=x, y=y } end
C_Map = {
	GetWorldPosFromMapPos = function(map, pos)
		assert(map == 1451)
		return 1, { GetXY = function() return pos.x * 100, pos.y * 100 end }
	end,
	GetMapInfo = function(id) return { name = id == 1451 and "Silithus" or ("Zone " .. tostring(id)) } end,
	GetBestMapForUnit = function() return 1451 end,
	GetPlayerMapPosition = function() return { x = 0.50, y = 0.35 } end,
}
C_QuestLog = {
	IsQuestFlaggedCompleted = function(id) return id == 9001 end,
	GetLogIndexForQuestID = function(id) return id == 9002 and 1 or nil end,
	GetTitleForQuestID = function(id) return "Quest " .. tostring(id) end,
	GetQuestObjectives = function(id)
		if id == 9002 then return { { text = "0/10 Scorpid Stingers", finished = false } } end
		return {}
	end,
}

-- Capabilities & tab stubs
AIMED = nil
PINNED = nil
OPENED_TAB = nil
SHOWN_TAB = nil
LINK_HANDLERS = {}
VIEW_SLOT = ""
WowCompanion_ViewSlot = function() return VIEW_SLOT end
WowCompanionAgentDB = {}

-- Guard: nothing in the panel may ever invoke WowCompanion_Strip.Command!
WowCompanion_Strip = {
	Command = function(req)
		error("panel must never call WowCompanion_Strip.Command: " .. tostring(req), 2)
	end,
}

local CAPS = {
	itemSource = { npc = function(id)
		if id == 9136 then return { name = "Sha'ni", spawns = { { map = 1451, x = 53, y = 39 } } } end
	end },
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
	},
	market = {
		house = function() return "Horde" end,
		scanAge = function() return NOW - 900 end,
		item = function(id)
			if id == 8170 then
				return { house = "Horde", taken = NOW - 900, floor = 1464, normal = 1653, sold = 1695,
					listed = 7368, auctions = 214, perDay = 20859.6, gone = 41719, days = 2,
					seen = 5, weekdays = { [2] = { reads = 3, floor = 1480 }, [7] = { reads = 2, floor = 1464 } },
					ladder = { { each = 1464, count = 184 }, { each = 1497, count = 19 } } }
			end
			if id == 14047 then
				return { house = "Horde", taken = NOW - 900, floor = 950, normal = 1050, listed = 500, perDay = 5.4 }
			end
			return nil
		end,
		lines = function(id, house) return { { text = ("Market block for %d at %s"):format(id, tostring(house)) } } end,
		history = function()
			return { { t = NOW - 86400, low = 1500, gone = 40 }, { t = NOW - 3600, low = 1464, gone = 60 } }
		end,
	},
	compendium = {
		map = function(kind, id, map)
			local info = WC.Use("compendium").thing(kind, id)
			for _, spot in ipairs(info and info.spots or {}) do
				if spot.map == map then return { name = info.name, place = spot, marks = { { x = spot.x, y = spot.y } } } end
			end
		end,
		zoneName = function(m) return m == 1451 and "Silithus" or ("Zone " .. tostring(m)) end,
		questName = function(id) return ({ [3981] = "Commander Gor'shak" })[id] end,
		zone = function(m) return { name = "Silithus", known = 120, seen = 45, walked = 0.62 } end,
		thing = function(kind, id)
			if kind == "npc" and id == 11735 then
				return { kind = "npc", id = 11735, name = "Stonelash Scorpid", word = "Creature",
					level = { lo = 54, hi = 55 }, kills = 12, where = "Silithus",
					spots = { { map = 1451, x = 53.3, y = 31.3, zone = "Silithus" } } }
			end
			if kind == "npc" and id == 15170 then
				return { kind = "npc", id = 15170, name = "Rutgar Glyphshaper", word = "NPC", where = "Silithus",
					spots = { { map = 1451, x = 51.2, y = 38.9, zone = "Silithus" } } }
			end
			if kind == "npc" and id == 9033 then
				return { kind = "npc", id = 9033, name = "General Angerforge", word = "Creature", atlas = "vignettekill",
					unseen = true, kills = 0, corpses = 0, spots = {}, where = "1 spot in Blackrock Depths",
					claimed = { kills = 4, windows = 4, place = "Blackrock Depths",
						spots = { { pulled = true, instance = 230, zone = "Blackrock Depths" } } } }
			end
			if kind == "npc" and id == 9019 then
				return { kind = "npc", id = 9019, name = "Emperor Dagran Thaurissan", word = "Creature", atlas = "vignettekill",
					unseen = true, kills = 0, corpses = 0, spots = {}, where = "Blackrock Depths",
					claimed = { kills = 2, windows = 2, place = "Blackrock Depths" } }
			end
			if kind == "npc" and id == 99999 then
				return { kind = "npc", id = 99999, name = "Unseen Target", word = "Creature", spots = {} }
			end
			if kind == "encounter" and id == 236 then
				return { kind = "encounter", id = 236, name = "General Angerforge", kills = 4, place = "Blackrock Depths", where = "1 spot in Blackrock Depths",
					spots = { { pulled = true, instance = 230, zone = "Blackrock Depths" } } }
			end
			if kind == "encounter" and id == 2790 then
				return { kind = "encounter", id = 2790, name = "Emperor Dagran Thaurissan", kills = 2, place = "Blackrock Depths", where = "2 spots in Blackrock Depths",
					spots = { { pulled = true, instance = 230, zone = "Blackrock Depths" }, { pulled = true, instance = 230, zone = "Blackrock Depths" } } }
			end
			if kind == "npc" and id == 11736 then
				return { kind = "npc", id = 11736, name = "Stonelash Pincer", word = "Creature", kills = 3, where = "Silithus", away = 84.4,
					spots = { { map = 1451, x = 50, y = 30, zone = "Silithus", yards = 84.4 } } }
			end
			if kind == "quest" and id == 9002 then
				return { kind = "quest", id = 9002, name = "Glyphs of Silithus",
					spots = { { map = 1451, x = 51.2, y = 38.9, kind = "npc", id = 15170, name = "Rutgar Glyphshaper", role = "Starts" } } }
			end
			return nil
		end,
	},
	errands = {
		get = function(id) return id == 7 and { id = 7, plan = "Silithus", text = "Skin scorpids", item = 8170, place = { npc = 11735 }, note = "North camp" } or nil end,
		state = function() return { words = "8 left", tone = "gold", count = "12/20" } end,
		where = function() return { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" } end,
		measured = function() return { yards = 184 } end,
		plan = function(p) return p == "Silithus" and { { id = 7, plan = "Silithus", text = "Skin scorpids", item = 8170 } } or {} end,
		aim = function(e) AIMED = { errand = e.id } end,
	},
}
for cap, impl in pairs(CAPS) do WC.Provide(cap, "Fixture", impl) end
C_AddOns = { IsAddOnLoaded = function(name) return name == "Polestar" or name == "WowCompanion_Nav" end }
Polestar = { Pins = { SetLayer = function(layer, pins)
	if layer ~= "WowCompanion.aim" then
		PINNED = { map = pins[1].map, label = pins[1].tooltip }
	end
end, ClearLayer = function() end } }
WC.Conversations = {
	list = { "", "l1" },
	Label = function(s) return s == "" and "Main" or "Addons" end,
	Wire = function(s) return s == "" and "main" or s end,
}
WC.Sandbox = { Record = function(label, detail) LAST_RECORD = { label, detail } end }
WC.Link = {
	Handle = function(kind, fn) LINK_HANDLERS[kind] = fn end,
	Run = function(step)
		if step.kind and LINK_HANDLERS[step.kind] then return LINK_HANDLERS[step.kind](step) end
	end,
	Current = function() return VIEW_SLOT end,
}
WC.Window = {}
WC.FocusArt = { Sync = function() end }
ClearOverrideBindings = ClearOverrideBindings or function() end
SetOverrideBindingClick = SetOverrideBindingClick or function() end
GetBindingAction = GetBindingAction or function() return "" end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or function() end
SecureHandlerWrapScript = SecureHandlerWrapScript or function() end
WC.Perf = { Wrap = function(_, fn) return fn end, Trace = function() end, Describe = function() end }
FOCUSED_FRAME = nil
WC.IsFocused = function(f) return FOCUSED_FRAME ~= nil and f == FOCUSED_FRAME end
WC.ShowPassive = function(f)
	assert(not InCombatLockdown() and f == WowCompanionPanel)
	f:Show()
end
WC.ReturnFocus = function(f)
	FOCUSED_FRAME = f
	if WC.Panel and WC.Panel.OnFocusChanged then WC.Panel.OnFocusChanged() end
end
WC.Say = function() end
WC.AfterCombat = function(fn) if not COMBAT then fn() end end
WC.ConvMenu = { Open = function() return false end, Show = function(menu, anchor, owner) LAST_MENU, MENU_ANCHOR, MENU_OWNER = menu, anchor, owner end }

-- Errands / Market / Counter globals for real ErrandsPages.lua & CounterPages.lua!
local skin = { id = 7, plan = "Silithus", text = "Skin scorpids", done = { have = { item = 8170, count = 20 } },
	place = { npc = 11735 }, note = "North camp" }
WC.Errands = {
	List = function() return { skin } end,
	Plan = function(p) return p == skin.plan and { skin } or {} end,
	Get = function(id) return id == skin.id and skin or nil end,
	Following = function() return "Silithus" end,
	CurrentStep = function() return { id = 7, plan = "Silithus", text = "Skin scorpids" } end,
	Where = function() return { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" } end,
	Measured = function() return { yards = 184 } end,
	State = function() return { words = "8 left", tone = "gold", count = "12/20" } end,
	Select = function() end,
	Aim = function(e) AIMED = { errand = e.id } end,
}
WC.Market = { Open = function() return nil end, Home = function() return "Horde" end, Latest = function() end }
WC.AuctionBuying = { ago = function(t) return WC.Style.Ago(t) end }
WC.House = { Pays = function(n) return math.floor(n * 0.95) end }
WC.Trade = {
	Lengths = function() return { '2 hours', '8 hours', '24 hours' } end,
	Listings = function() return { { auction = 1, id = 8170, status = "active", each = 1500, units = 10, total = 15000 }, { auction = 2, id = 14047, status = "sold", units = 20, total = 19000 } } end,
	Bids = function() end, Record = function() return {} end,
	OpenBids = function() return { rows = {} } end,
	Looking = function() end, LookFailed = function() end,
}
WC.Mail = { Open = function() return false end, Letters = function() return { { subject = "Auction successful", sender = "Auction House", money = 18050, items = { { id = 14047, n = 20 } } } }, 0, NOW - 120 end }
WC.AuctionPlan = function() return { { key = "8170", id = 8170, name = "Rugged Leather", q = 12, p = 1464, post = true } } end

-- Stand-in Companion window frame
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
FOCUSED_FRAME = WINDOW
function FOCUS_LOG()
	FOCUSED_FRAME = WINDOW
	if WC.Panel and WC.Panel.OnFocusChanged then WC.Panel.OnFocusChanged() end
end
function FOCUS_PANEL()
	FOCUSED_FRAME = _G.WowCompanionPanel
	if WC.Panel and WC.Panel.OnFocusChanged then WC.Panel.OnFocusChanged() end
end

WC.Companion = {
	remember = function() end,
	window = function() return WINDOW end,
	built = function() return WINDOW end,
	ShowTab = function(name) SHOWN_TAB = name end,
	CanOpen = function(kind, arg) return kind == "compendium" or kind == "thing" or kind == "errands" or kind == "counter" or kind == "chart" end,
	Open = function(kind, arg, from) OPENED_TAB = { kind = kind, arg = arg, from = from } end,
	-- the Errands tab is never opened here: ErrandsRoute.lua is loaded for the errand's row (WC.Errands.Row)
	AddTab = function() end,
}
"""

REGISTER_STUB_COMPENDIUM = r"""
-- Register a stub Compendium + Chart + Settings WC.Pages provider mirroring Harvest_Checklist/Provide.lua
local S = WC.Style
WC.Pages.SetShowTab(function(name) SHOWN_TAB = name; return true end)
WC.Pages.Register("compendium", {
	tab = "Compendium",
	row = function(p,key,step)
		local id=tonumber(p.arg)
		local comp=WC.Use("compendium")
		local info=id and comp.thing(p.sub,id)
		local r={name=info and info.name or p.raw,key=key..p.raw,kind="door",dest=WC.Row.To(p.raw),
			spot=info and info.spots and info.spots[1],detail=info and info.where}
		if step and step.service then r.spot=comp.map(p.sub,id,step.map,step.service).place end
		if p.sub=="item" then
			r.name,r.icon=WC.ItemName(id),WC.ItemIcon(id)
			if step then
				local lv=WC.LiveValue.Read({kind="bag_count",id=id,need=step.need or 1})
				r.state={words=lv.done and "Done" or "Collect",count=lv.value}
				r.done=lv.done
			end
		elseif p.sub=="quest" then
			local lv=WC.LiveValue.Read({kind="quest",id=id})
			r.done,r.name,r.icon,r.atlas=lv.done,lv.label,lv.mark or S.QUEST.offered,true
			r.state={words=lv.value,tone=lv.tone}
		end
		r.secondary=WC.Aim.Guide("Panel",r.spot)
		return r
	end,
	build = function(parsed, ctx)
		if parsed.kind == "thing" and parsed.sub == "item" and tonumber(parsed.arg) == 8170 then
			return {
				address = "item:8170", title = "Rugged Leather", tab = "Compendium",
				lines = {
					{ kind = "head", text = "ITEM" },
					{ text = "In bags", value = "12 (13 bank)" },
					{ text = "Auction floor", value = S.Money(1464) },
				},
				items = {
					{ kind = "door", key = "src:11735", label = "GET IT", name = "Stonelash Scorpid",
						detail = "Silithus (53.3, 31.3)", right = "4% (2/55)", dest = WC.Row.To("npc:11735"),
						spot = { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" },
						secondary = WC.Aim.Guide("Compendium", { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" }) },
					{ kind = "door", key = "src:15170", name = "Rutgar Glyphshaper",
						detail = "Silithus (51.2, 38.9)", right = "25% (1/4)", dest = WC.Row.To("npc:15170"),
						spot = { map = 1451, x = 51.2, y = 38.9, name = "Rutgar Glyphshaper" } },
					{ kind = "door", key = "price:chart", label = "PRICE", name = "History", right = "2 scans", dest = WC.Row.To("chart:8170") },
					{ kind = "door", key = "yours:sell", label = "YOURS", name = "12 in bags", dest = WC.Row.To("counter:sell:8170") },
				},
				hasLive = true,
			}
		end
		if parsed.kind == "thing" and parsed.sub == "npc" and tonumber(parsed.arg) == 11735 then
			return {
				address = "npc:11735", title = "Stonelash Scorpid", tab = "Compendium",
				map = { map = 1451, marks = { { x = 53.3, y = 31.3, atlas = "Waypoint-MapPin-Untracked", lit = true, label = "Stonelash Scorpid", key = "s1" } } },
				placeSpot = { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" },
				lines = { { kind = "head", text = "CREATURE" }, { text = "Level", value = "54–55" } },
				items = {
					{ kind = "door", key = "where:1451", label = "WHERE", name = "Silithus", dest = WC.Row.To("zone:1451") },
					{ kind = "command", key = "tgt:11735", label = "CREATURE", name = "Target and mark",
						action = { words = "Target and mark", macro = "/targetexact Stonelash Scorpid" } },
					{ kind = "door", key = "item:8170", label = "DROPS", name = "Rugged Leather", right = "4%", dest = WC.Row.To("item:8170") },
					{ kind = "door", key = "item:8170", label = "SKINNED", name = "Rugged Leather", right = "30%", dest = WC.Row.To("item:8170") },
				},
			}
		end
		if parsed.kind == "thing" and parsed.sub == "npc" and tonumber(parsed.arg) == 15170 then
			return {
				address = "npc:15170", title = "Rutgar Glyphshaper", tab = "Compendium",
				placeSpot = { map = 1451, x = 51.2, y = 38.9, name = "Rutgar Glyphshaper" },
				lines = { { kind = "head", text = "NPC" } },
				items = { { kind = "door", key = "where:1451", label = "WHERE", name = "Silithus", dest = WC.Row.To("zone:1451") } },
			}
		end
		if parsed.kind == "zone" and tonumber(parsed.arg) == 1451 then
			local filter = (ctx and ctx.viewKey) or "all"
			local items = {
				{ kind = "door", key = "z:11735", label = "CREATURES", name = "Stonelash Scorpid", dest = WC.Row.To("npc:11735") },
			}
			if filter == "vendors" then
				items = { { kind = "door", key = "z:15170", label = "VENDORS", name = "Rutgar Glyphshaper", dest = WC.Row.To("npc:15170") } }
			end
			return {
				address = "zone:1451", title = "Silithus", tab = "Compendium",
				views = { { key = "all", name = "All" }, { key = "vendors", name = "Vendors" } },
				viewKey = filter,
				map = { map = 1451, marks = {} },
				lines = { { kind = "head", text = "ZONE" }, { text = "Walked", value = "62%", progress = 0.62 } },
				items = items,
			}
		end
		return nil
	end,
	openTab = function(parsed, from)
		WC.Companion.Open("compendium", parsed, from)
		return true
	end,
})
WC.Pages.Register("chart", {
	tab = "Compendium",
	build = function(parsed, ctx)
		local span = (ctx and ctx.viewKey) or "7d"
		return {
			address = parsed.raw, title = (WC.ItemName(parsed.arg) or "Item") .. " Prices", tab = "Compendium",
			views = { { key = "24h", name = "24h" }, { key = "7d", name = "7d" }, { key = "30d", name = "30d" } },
			viewKey = span,
			chart = { reads = WC.Use("market").history(parsed.arg), line = 1653, span = 7 * 86400, words = "none" },
			lines = { { kind = "head", text = "HORDE MARKET" }, { text = "Floor", value = S.Money(1464) } },
			items = { { kind = "door", key = "c:item", label = "ITEM", name = WC.ItemName(parsed.arg), dest = WC.Row.To("item:" .. parsed.arg) } },
			hasLive = true,
		}
	end,
	openTab = function(parsed, from)
		WC.Companion.Open("chart", { item = parsed.arg, house = parsed.sub }, from)
		return true
	end,
})
WC.Pages.Register("settings", {
	tab = "Settings",
	build = function(parsed)
		return {
			address = parsed.raw, title = parsed.arg or "Settings", tab = "Settings",
			lines = { { kind = "head", text = "STATUS" }, { text = "Companion app", value = "connected" } },
			items = {}, hasLive = true,
		}
	end,
	openTab = function() WC.Pages.ShowTab("Settings"); return true end,
})
"""

DRAFTS = r"""
local P, K = WC.Panel, WC.Kept("Agent/Panel")
P.Prepare(WINDOW)
local scroll, offset = K.ui.scroll, 0
scroll.SetVerticalScroll = function(_, y) offset = y end
scroll.GetVerticalScroll = function() return offset end
local range=120
scroll:SetHeight(10)
scroll.GetVerticalScrollRange=function() return range end
local function show(title, found)
    P.ShowDraft("", {title=title,lead="A summary",sections={
        {kind="facts",rows={{kind="count",label="Found",n=found or 42}}},
        {kind="list",entries={{label="Read only",macro="/reload"}}},
        {kind="actions",buttons={{label="Not yet",macro="/reload"}}}
    }})
end
local modal = {}
WINDOW.currentTab = 2
FOCUSED_FRAME = modal
show("First")
assert(FOCUSED_FRAME==modal and not P.Frame():IsShown() and P.HistoryCount()==0)
WINDOW.currentTab = 1
WC.ConvMenu.Open=function() return true end
show("Second")
assert(FOCUSED_FRAME==modal and not P.Frame():IsShown())
WC.ConvMenu.Open=function() return false end
FOCUS_LOG()
assert(P.Frame():IsShown() and FOCUSED_FRAME==WINDOW and P.Title()=="Second")
assert(K.ui.status:GetText():find("Live") and K.built.lines[1].text=="A summary")
for _,row in ipairs(K.built.laid) do
    assert(not WC.Row.IsStop(row) and not row.action and not row.dest)
end
local calls=LAYOUT_CALLS
offset=37
show("Third")
assert(offset==37 and FOCUSED_FRAME==WINDOW and P.Title()=="Third" and calls==LAYOUT_CALLS)
assert(P.HistoryCount()==0 and not WowCompanionAgentDB.panels[""].open)
local content, title = K.ui.content, K.ui.title
local inset = K.ui.inset
local function clip(self, on) self.clipping = on end
content.SetClipsChildren, inset.SetClipsChildren = clip, clip
local function step(dt)
    local n=math.ceil(dt/.05)
    for i=1,n do WC.Motion.Step(dt/n) end
end
local initial=title:GetAlpha()
assert(initial>0 and initial<1, "new title should fade in")
step(0.04)
assert(title:GetAlpha()>initial and title:GetAlpha()<1)
step(0.15)
assert(title:GetAlpha()==1 and not K.ui.motion:IsActive() and offset==37)
show("Third")
assert(not K.ui.motion:IsActive(), "unchanged page pulsed")
range=37
scroll.UpdateScrollChildRect=function() range=120 end
show("Third",43)
assert(title:GetAlpha()==1 and next(K.ui.fades.active), "only the changed fact should fade")
step(0.04)
assert(offset>37 and offset<120, "draft did not follow its old end")
offset=12
step(0.2)
assert(offset==12 and not K.ui.motion:IsActive(), "scrolling up must disengage follow")
show("Third",44)
step(0.2)
assert(offset==12 and FOCUSED_FRAME==WINDOW)
range=0
scroll.UpdateScrollChildRect=function() end
local pooled=content:CreateFontString()
pooled:SetText("one")
K.ui.fades:Reveal(pooled)
pooled:SetText("two")
pooled:SetAlpha(0.55)
step(0.2)
assert(pooled:GetAlpha()==0.55 and not K.ui.motion:IsActive())
if not MOUSE then FOCUS_PANEL() end
local focus=FOCUSED_FRAME
local _,pad=P.Page()
pad.move(0,-1)
assert(offset==0)
range=120
offset=35
local after
local counts={}
for n=1,8 do counts[n]={kind="facts",rows={{kind="count",label="Found",n=n}}} end
WC.Link.Run({kind="panel",title="Committed",sections=counts})
assert(P.HistoryCount()==1 and P.Title()=="Committed" and not K.drafts[""])
assert(FOCUSED_FRAME==focus and P.Frame():IsShown() and offset==35 and not K.ui.status:GetText():find("Live"))
local function switch(slot)
    local previous=VIEW_SLOT
    VIEW_SLOT=slot
    P.OnConversation(slot,previous)
end
switch("l1")
P.Open({title="Other",sections=counts},"l1")
offset=91
switch("")
assert(offset==35 and P.Title()=="Committed","panel borrowed the other conversation's position")
switch("l1")
assert(offset==91)
switch("")
show("Temporary")
P.ClearDraft("")
assert(P.HistoryCount()==1 and P.Title()=="Committed" and P.Frame():IsShown())
P.Close()
assert(not P.IsOpen())
WC.AfterCombat=function(fn) if COMBAT then after=fn else fn() end end
COMBAT=true
show("Deferred")
assert(not P.Frame():IsShown())
COMBAT=false
after()
assert(P.Frame():IsShown() and P.Title()=="Deferred")
COMBAT=true
P.ClearDraft("")
assert(P.Frame():IsShown())
COMBAT=false
after()
assert(not P.Frame():IsShown() and P.HistoryCount()==1 and P.LastTitle()=="Committed")

-- Stream four revisions through the job model, including a burst inside a fade.
local model = WC.JobsModel.new({store={},lines={},now=GetTime,wall=time,heard=function() return true end,
    panel=function(slot,spec)
        assert(spec, "panel cleared during promotion")
        P.ShowDraft(slot,spec)
    end})
model:Mail({{job=42,state="running",slot="",lead=42,attempt=1}})
local function grow(n)
    local spec = {title="Investigation",sections={}}
    for i=1,n do
        spec.sections[i]={kind="facts",rows={{kind="count",label="Find "..i,n=i}}}
    end
    if n==4 then spec.sections[5]={kind="actions",buttons={{label="Open",to="item:8170"}}} end
    assert(model:Preview({kind=2,slot="",lead=42,attempt=1,revision=n,spec=spec}))
    assert(P.Frame():IsShown() and #K.built.items==0 and P.HistoryCount()==1)
    return spec
end
local function label(n)
    local found
    K.ui.tables[n]:EachText(function(fs)
        if fs:IsShown() and fs:GetText()=="Find "..n then found=fs end
    end)
    return assert(found,"missing fact "..n)
end
grow(1)
assert(content.clipping and content:GetHeight()==1)
step(0.18)
local h1=content:GetHeight()
assert(h1>1 and not content.clipping)
local first, layouts = label(1), LAYOUT_CALLS
P.Frame().Hide=function() error("panel flashed closed") end
offset=17
grow(2)
assert(content:GetHeight()==h1 and content.clipping)
local second=label(2)
assert(second:GetAlpha()>0 and second:GetAlpha()<1 and first:GetAlpha()==1)
step(0.06)
local mid=second:GetAlpha()
local h2=content:GetHeight()
assert(h2>h1)
grow(3)
assert(content:GetHeight()==h2, "a burst jumped to the last target")
local third=label(3)
assert(second:GetAlpha()==mid and third:GetAlpha()<mid)
step(0.12)
assert(second:GetAlpha()==1 and third:GetAlpha()<1)
step(0.06)
assert(third:GetAlpha()==1 and not next(K.ui.fades.active))
assert(content:GetHeight()>h2 and not content.clipping)
local final=grow(4)
assert(label(1)==first and first:GetAlpha()==1 and label(4):GetAlpha()<1)
assert(model:Closing({job=42,state="answered",slot=""},true)==42)
assert(not model:Preview({kind=2,slot="",lead=42,attempt=1,revision=5,clear=true}))
final.kind="panel"
WC.Link.Run(final)
assert(P.HistoryCount()==2 and not K.drafts[""] and K.built.items[1].name=="Open")
assert(not content.clipping and K.ui.progress:Settled(), "a committed action was still clipped")
assert(first:GetAlpha()==1 and title:GetAlpha()==1 and offset==17 and LAYOUT_CALLS==layouts)
step(0.18)
assert(label(4):GetAlpha()==1 and not next(K.ui.fades.active))

local function views(n)
    local spec={title="Views",views={}}
    for i=1,n do spec.views[i]={label="View "..i,sections={final.sections[i]}} end
    P.ShowDraft("",spec)
    return spec
end
views(2)
local chips={}
K.ui.chips:EachText(function(fs) chips[#chips+1]=fs end)
assert(#chips==2 and chips[1]:GetAlpha()<1 and inset.clipping)
pad.move(1,0)
assert(not inset.clipping and chips[1]:GetAlpha()==1)
offset=21
local page=views(3)
chips={}
K.ui.chips:EachText(function(fs) chips[#chips+1]=fs end)
assert(chips[1]:GetAlpha()==1 and chips[2]:GetAlpha()==1 and chips[3]:GetAlpha()<1)
assert(K.built.viewKey==2 and offset==21)
page.kind="panel"
WC.Link.Run(page)
assert(K.built.viewKey==2 and offset==21 and P.HistoryCount()==3)

-- A map arrives above a settled section. Only the two edges move;
-- viewport redraws cannot restart the motion or create draft mouse hits.
local spec={title="Survey",sections={final.sections[1]}}
P.ShowDraft("",spec)
step(0.2)
assert(offset==0)
local base=inset:GetHeight()
local map=K.ui.mapView
spec.sections[2]={kind="map",map=1451,marks={{x=50,y=40,label="Camp"}}}
P.ShowDraft("",spec)
assert(map.frame:IsVisible() and map.pins[1]:IsShown() and #map.hits==0)
assert(not pad.squareLabel() and not K.built.placeSpot and not P.Chosen())
assert(inset.clipping and inset:GetHeight()==base and label(1):GetAlpha()==1)
local mh=map.frame:GetHeight()
local prior=map.Draw
map.Draw=function() error("map repainted in a tick") end
step(0.09)
local halfway=inset:GetHeight()
assert(halfway>base and halfway<base+mh+WC.Style.PANEL_PAD and map.frame:GetHeight()==mh)
map.Draw=prior
P.ShowDraft("",spec)
assert(inset:GetHeight()==halfway)
step(0.09)
assert(inset:GetHeight()==base+mh+WC.Style.PANEL_PAD and not inset.clipping)
assert(not K.ui.motion:IsActive(), "a duplicate publication restarted the clock")
P.Open(spec,"")
assert(not MOUSE or map.hits[1]:IsVisible())
P.ShowDraft("",spec)
assert(not MOUSE or not map.hits[1]:IsShown(), "a draft inherited a live pin")
step(0.05)
switch("l1")
assert(not inset.clipping and not content.clipping and not K.ui.motion:IsActive())
switch("")
assert(not inset.clipping and map.frame:IsVisible())

-- Use a real height-derived range. Follow a growing end until the reader
-- takes the scroll, then finish the same reveal through a read-only commit.
local facts={title="Tally",sections={}}
for i=1,3 do facts.sections[i]=final.sections[i] end
scroll:SetHeight(40)
scroll.GetVerticalScrollRange=function() return math.max(0,content:GetHeight()-scroll:GetHeight()) end
scroll.UpdateScrollChildRect=function() end
P.ShowDraft("",facts)
step(0.2)
offset=scroll:GetVerticalScrollRange()
local endAt=offset
assert(endAt>0)
facts.sections[4]=final.sections[4]
P.ShowDraft("",facts)
step(0.06)
assert(offset>endAt and offset==scroll:GetVerticalScrollRange())
offset=9
step(0.03)
local seen=content:GetHeight()
P.Open(facts,"")
assert(content.clipping and content:GetHeight()==seen and offset==9)
step(0.1)
assert(not content.clipping and content:GetHeight()>seen and offset==9)
assert(not K.ui.motion:IsActive())

-- The map reduces the viewport while sections arrive below it. Reverse
-- both sizes before they settle, then shrink and regrow across the pin.
local room=base+mh+WC.Style.PANEL_PAD+40
scroll.GetHeight=function() return room-inset:GetHeight() end
local function pageWith(n,withMap)
    local sections={}
    for i=1,n do sections[i]=counts[i] end
    if withMap then sections[n+1]=spec.sections[2] end
    P.ShowDraft("",{title="Survey",sections=sections})
end
local function covered()
    local sc=K.ui.scroller
    assert(sc:Mode()=="bottom" and sc:Slack()==0 and sc.gap:Settled())
    local h,view=content:GetHeight(),scroll:GetHeight()
    assert(offset==math.max(0,h-view) and offset==sc:VisualScroll())
    assert(h<view or h-offset>=view-1e-6)
    local page=K.ui.page
    local point=page.points[#page.points]
    local top=-point[5]-offset
    assert(point[2]==content and top<=0)
    assert(top+page:GetHeight()>=math.min(view,page:GetHeight())-1e-6,"exposed panel below rows")
    assert(K.ui.list.at==-top,"virtual rows lagged the page")
    assert(not K.ui.host.fade:IsShown())
end
pageWith(7,true)
step(.2)
offset=scroll:GetVerticalScrollRange()
assert(offset>0)
local function resize(n,withMap,frames)
    local h,y,top=content:GetHeight(),offset,inset:GetHeight()
    pageWith(n,withMap)
    covered()
    assert(content:GetHeight()==h and offset==y and inset:GetHeight()==top)
    local endAt=math.max(0,K.ui.body+K.ui.top-room)
    for i=1,frames do
        step(1/120)
        covered()
        assert((offset-y)*(endAt-y)>=-1e-6 and (endAt-offset)*(endAt-y)>=-1e-6)
        y=offset
        if i==4 then P.OnFocusChanged(); covered() end
    end
    if frames>=22 then
        assert(math.abs(y-endAt)<1e-6 and not K.ui.motion:IsActive())
    end
end
resize(5,false,7)
resize(8,true,24)
resize(1,false,24)
assert(offset==0)
resize(7,true,24)
assert(offset>0)
scroll.GetHeight=nil
P.Open(facts,"")

-- The chart is plotted once at full size. Its frame must not stretch
-- the axes as the reveal travels, even with a very short draft.
local chart=K.ui.chart
P.ShowDraft("",{sections={{kind="chart",item=8170}}})
assert(inset.clipping and chart:IsVisible() and not map.frame:IsShown())
local height=chart:GetHeight()
chart.Plot=function() error("chart replotted in a tick") end
step(0.05)
assert(chart:GetHeight()==height and inset:GetHeight()>base and inset:GetHeight()<base+height+WC.Style.PANEL_PAD)
content:Hide()
for _, hook in ipairs(content.hooks.OnHide) do hook(content) end
assert(not content.clipping and not inset.clipping and not K.ui.motion:IsActive())
"""

TESTS = r"""
local distance = WC.LiveValue.Read({ kind = "distance", target = "npc:9136" })
assert(distance.label == "Sha'ni" and distance.value == WC.Style.Yards(50))
-- 0. WC.Pages.Parse & FromPlace canonical address coverage
local p1 = WC.Pages.Parse("item:8170")
assert(p1 and p1.domain == "compendium" and p1.kind == "thing" and p1.sub == "item" and p1.arg == "8170")
local p2 = WC.Pages.Parse("zone:1451")
assert(p2 and p2.domain == "compendium" and p2.kind == "zone" and p2.arg == 1451)
local p3 = WC.Pages.Parse("plan:Silithus")
assert(p3 and p3.domain == "errands" and p3.kind == "plan" and p3.arg == "Silithus")
local p4 = WC.Pages.Parse("errand:7")
assert(p4 and p4.domain == "errands" and p4.kind == "errand" and p4.arg == 7)
local p5 = WC.Pages.Parse("selling:8170")
assert(p5 and p5.domain == "counter" and p5.kind == "sell" and p5.arg == "8170")
local p6 = WC.Pages.Parse("counter:posts")
assert(p6 and p6.domain == "counter" and p6.kind == "posts")
local p7 = WC.Pages.Parse("settings:Status")
assert(p7 and p7.domain == "settings" and p7.kind == "section" and p7.arg == "Status")
local p8 = WC.Pages.Parse("chart:8170:Horde")
assert(p8 and p8.domain == "chart" and p8.arg == 8170 and p8.sub == "Horde")
assert(WC.Pages.FromPlace({ kind = "thing", key = "npc:11735" }) == "npc:11735")
assert(WC.Pages.FromPlace({ kind = "list", set = "zone", arg = 1451 }) == "zone:1451")
assert(WC.Pages.FromPlace({ kind = "link", open = "buy", arg = 8170 }) == "counter:buy:8170")
assert(WC.Pages.FromPlace({ kind = "chart", item = 8170 }) == "chart:8170")

-- Window build calls WC.Panel.PlaceRoom(WINDOW) before drawing
WC.Panel.PlaceRoom(WINDOW)
do
	WRAPS = true
	-- a long label and a wrapped value (a live value's words) lay without overlap at any width
	local rows = {
		{ text = "Recorded loot windows", value = "4/9 = 44.4% (18.9%-73.3%); 2 unlinked empty windows" },
		{ text = "EG Link", value = "First\nSecond\nThird" }, { text = "End", value = "0" },
	}
	local view = WC.Lines(WINDOW)
	local function drawn(text)
		for _, r in ipairs(REGIONS) do
			if r.parent == WINDOW and r.shown and r.text == text then return r end
		end
		error(text)
	end
	for _, width in ipairs({ 200, 900, 200 }) do
		local bottom = view:Lay(rows, width, 0)
		local label, value = drawn(rows[1].text), drawn(rows[1].value)
		local second, last = drawn(rows[2].value), drawn(rows[3].value)
		local y = value.points[1][5]
		if width == 200 then
			assert(value.points[1][1] == "TOPLEFT" and y <= -label:GetStringHeight())
			assert(value:GetWidth() == width and value:GetStringHeight() > 12)
		else
			assert(value.points[1][1] == "TOPLEFT" and y == 0)
			assert(value.points[1][4] == label.points[1][4] + label:GetUnboundedStringWidthForText(rows[1].text) + 14)
		end
		assert(second.points[1][5] <= y - value:GetStringHeight())
		assert(last.points[1][5] <= second.points[1][5] - second:GetStringHeight())
		assert(bottom <= last.points[1][5] - last:GetStringHeight())
	end
	view:Hide()
	WRAPS = false
end
WC.Panel.Prepare(WINDOW)
DRAWING = true
assert(not pcall(CreateFrame, "Frame", nil, WINDOW), "stand-in must reject parented frames while drawing")

-- 1. Open a direct address (`to = "item:8170"`) and browse links across 3 levels!
local res = WC.Link.Run({ kind = "panel", to = "item:8170" })
assert(WC.Panel.IsOpen(), "panel should be open")
assert(not WC.Panel.Focused(), "panel should rest unfocused while Chat keeps focus (passive arrival)")
assert(WC.Panel.Title() == "Rugged Leather", "resolved title should be Rugged Leather, got " .. tostring(WC.Panel.Title()))

local K = WC.Kept("Agent/Panel")
do
	local status, focus, depth = K.ui.status:GetText(), FOCUSED_FRAME, K.nav:Depth()
	local history, calls = WC.Panel.HistoryCount(), LAYOUT_CALLS
	local slot = WowCompanion_ViewSlot()
	WC.Panel.SetRunCaption(slot, "Reading |Htest")
	assert(K.ui.run:GetText()=="Reading ||Htest")
	WC.Panel.SetRunCaption("wrong", "wrong")
	assert(K.ui.run:GetText()=="Reading ||Htest" and K.ui.status:GetText()==status)
	assert(K.nav:Depth()==depth and WC.Panel.HistoryCount()==history and FOCUSED_FRAME==focus and LAYOUT_CALLS==calls)
	WC.Panel.SetRunCaption(slot, nil)
	assert(K.ui.run:GetText()=="")
end
WC.Link.Run({ kind = "panel", issues = { "steps[1].panel.sections[2].kind: required" } })
assert(WC.Panel.Title() == "Rugged Leather" and LAST_RECORD[2]:find("sections[2]", 1, true))
assert(WC.LiveValue.Read({ kind = "bag_count", id = 8170 }).value == "11", "bag_count excludes equipped copy in slot 16")
assert(WC.LiveValue.Read({ kind = "bank_count", id = 8170 }).value == "Not recorded")
WC.Alts = {
	List = function() return { { name = "A", me = true, bankAt = NOW - 3600, mailAt = NOW - 120 }, { name = "B", seen = NOW } } end,
	Count = function() return 13, { { name = "A", bank = 7, mail = 6 } } end,
}
do
	WC.LiveValue.RegisterBank(function() return NOW end)
	WC.Provide("compendium", "Bank", {
		sparse = function() return nil, true, nil end })
	local comp = WC.Use("compendium")
	local a, b = comp.sparse()
	assert(a == nil and b and select("#", comp.sparse()) == 3)
	assert(WC.LiveValue.Read({kind="bank_count", id=8170}).value == "13")
	WC.LiveValue.RegisterBank(nil)
	WC.Provide("compendium", "Bank", {})
	GetProfessions = function() return nil, nil, 3 end
	GetProfessionInfo = function(i) assert(i == 3) return "Cooking", nil, 42, 75, nil, nil, 185 end
	assert(WC.LiveValue.Read({kind="skill", id=185}).value == "42 / 75")
	GetProfessions = function() return SECRET end
	assert(WC.LiveValue.Read({kind="skill",id=185}).value~="Unlearned")
	local hidden = SECRET
	C_UnitAuras = { GetPlayerAuraBySpellID = function() return hidden end }
	local function aura() return WC.LiveValue.Read({kind="aura", id=1, label="Test"}) end
	assert(aura().done == nil)
	C_UnitAuras.GetPlayerAuraBySpellID = function() error("restricted") end
	assert(aura().done == nil)
	C_UnitAuras.GetPlayerAuraBySpellID = function() end
	assert(aura().done == false)
end
local inventory = WC.LiveValue.Inventory(8170)
assert(inventory[1].bags == 11 and inventory[1].bank == 7 and inventory[1].mail == 6)
assert(inventory[2].bags == 0 and inventory[2].bank == nil and inventory[2].mail == nil)
local bankRead = WC.LiveValue.Read({ kind = "bank_count", id = 8170, need = 10 })
assert(bankRead.value == "7 / 10" and bankRead.rows and bankRead.rows[1].value == "7 / 10"
	and bankRead.rows[2].label == "Bank read" and bankRead.rows[2].value == WC.Style.Ago(NOW - 3600))
local held = WC.PanelBuild.Build({ sections = { { kind = "inventory", item = 8170 } } }).lines
local heldMap = {}
for _, l in ipairs(held) do
	if l.value then
		assert(not tostring(l.value):find(" · ", 1, true), "no dot join in inventory row: " .. tostring(l.value))
		heldMap[l.text] = l.value
	end
end
assert(heldMap["A bags"] == "11" and heldMap["A bank"] == "7" and heldMap["A bank read"] == WC.Style.Ago(NOW - 3600)
	and heldMap["A mail"] == "6" and heldMap["A mail read"] == WC.Style.Ago(NOW - 120)
	and heldMap["Unavailable"] == "B bank, B mail", "each holding and read time is its own fact row, unread named")
WC.Alts = nil
assert(WC.LiveValue.Held(8170).worn == 1)
assert(WC.LiveValue.Read({ kind = "bag_count", id = 8170 }).value == "11")
local cached = WC.LiveValue.Holdings(8170).bank
assert(cached.count == 13 and cached.source == "cache" and not cached.complete)
do
	local original = C_Item.GetItemCount
	C_Item.GetItemCount = function() return 0 end
	local bank = WC.LiveValue.Holdings(8170).bank
	assert(bank.count == nil and bank.status == "unavailable" and WC.LiveValue.Owned(8170) == nil)
	C_Item.GetItemCount = original
end
WC.LiveValue.RegisterBank(function() return NOW end)
assert(WC.LiveValue.HeldItems({ [8170] = true })[8170].bank == 13)
WC.LiveValue.RegisterBank(nil)
do
	local bank, interact, enum, slots = C_Bank, C_PlayerInteractionManager, Enum, C_Container.GetContainerNumSlots
	Enum = { BankType = { Character = 1 }, PlayerInteractionType = { Banker = 2 } }
	C_PlayerInteractionManager = { IsInteractingWithNpcOfType = function() return true end }
	C_Bank = { FetchPurchasedBankTabIDs = function() return { 6, 7 } end }
	C_Container.GetContainerNumSlots = function(bag) return bag == 7 and 0 or 1 end
	assert(not WC.LiveValue.BankItems() and not WC.LiveValue.Holdings(8170).bank.complete)
	C_Bank, C_PlayerInteractionManager, Enum, C_Container.GetContainerNumSlots = bank, interact, enum, slots
end
do
	local read = GetInventoryItemID
	GetInventoryItemID = function() return SECRET end
	local h = WC.LiveValue.Holdings(8170)
	assert(h.carried.count == 12 and not h.equipped.complete and not h.bags.count)
	GetInventoryItemID = read
end
assert(not K.ui.subHead:IsShown(), "sub-trail stays hidden at panel root")
for _, row in ipairs(K.list.rows or {}) do
	assert(not row.chosen, "one cursor rule: no panel row lit while Chat holds focus")
end

-- Move real Blizzard focus to Panel (R2)
FOCUS_PANEL()
assert(WC.Panel.Focused())
assert(WC.Panel.Chosen().name == "Stonelash Scorpid")
assert(WINDOW.convWell:IsShown(), "Chat header band stays intact when Panel is focused")
-- another tab: the Chat tab's header (its conversation tabs) is never shown there
WINDOW.currentTab = 2
FOCUS_LOG()
WC.Panel.OnTab(WINDOW, 2)
assert(not WINDOW.convWell:IsShown(), "convWell stays hidden on another tab")
WC.Panel.PlaceRoom(WINDOW)
assert(not WINDOW.convWell:IsShown(), "convWell stays hidden on another tab after a relayout")
WINDOW.currentTab = 1
WC.Panel.OnTab(WINDOW, 1)
FOCUS_PANEL()
assert(WC.Panel.Chosen().name == "Stonelash Scorpid")

WCWinTriangle:Click("LeftButton", true)
assert(MENU_ANCHOR == K.ui.panel and MENU_OWNER == _G.WowCompanionPanel and #LAST_MENU > 0, "Triangle must anchor More to the panel frame owned by WowCompanionPanel")
local _, pad = WC.Panel.Page()
local prompts = pad.prompts()
assert(prompts[1][1] == "PAD1" and prompts[1][2] == "Stonelash Scorpid")
assert(prompts[2][1] == "PAD2" and prompts[2][2] == "Close")
assert(pad.squareLabel() == "Guide me")
pad.square()
local continent, x, y = WC.Arrow.At()
assert(continent == 1 and math.abs(x - 53.3) < 0.01 and math.abs(y - 31.3) < 0.01)

-- Follow link: item:8170 -> npc:11735 (depth 2)
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Stonelash Scorpid" and K.built.address == "npc:11735")
assert(K.ui.subHead:IsShown(), "breadcrumb trail shows inside panel at depth > 1 in controller mode too")
assert(K.ui.mapView.frame:IsShown(), "creature page should show its map")

-- Follow link onward: npc:11735 -> zone:1451 (depth 3) with per-level view chips!
assert(WC.Panel.Chosen().name == "Silithus")
pad.crossDown()
assert(K.nav:Depth() == 3 and K.built.title == "Silithus" and K.built.address == "zone:1451")
assert(K.built.viewKey == "all" and WC.Panel.Chosen().name == "Stonelash Scorpid")
-- Step view chip on drilled-in zone page to "vendors"!
pad.move(1, 0)
assert(K.built.viewKey == "vendors" and WC.Panel.Chosen().name == "Rutgar Glyphshaper", "per-level chip switch on drilled page must work")

-- Check More menu offers "Open in Compendium" with proper `from` back-link to Chat
local menu = pad.menu()
local openFn
for _, entry in ipairs(menu) do
	if entry[1] == "Open in Compendium" then openFn = entry[2] end
end
assert(openFn ~= nil, "More menu must offer Open in Compendium")
openFn()
assert(OPENED_TAB and OPENED_TAB.kind == "compendium" and OPENED_TAB.from and OPENED_TAB.from.tab == "Chat", "OpenInTab must pass from back-link")
assert(type(OPENED_TAB.from.back) == "function", "from.back must restore Chat")
OPENED_TAB.from.back()
assert(SHOWN_TAB == "Chat", "from.back must return to Chat tab")

-- Circle back: depth 3 -> depth 2 -> depth 1 (restores cursor!), and at root pad.circle is nil
-- so WindowKeys falls through to closing the Companion window out of combat (leaving the panel open).
pad.circle()
assert(K.nav:Depth() == 2 and K.built.title == "Stonelash Scorpid")
pad.circle()
assert(K.nav:Depth() == 1 and K.built.title == "Rugged Leather" and WC.Panel.Chosen().name == "Stonelash Scorpid")
assert(pad.circle == nil, "pad.circle must be nil at panel root so WindowKeys closes the Companion window")
WC.Panel.Close()
assert(not WC.Panel.IsOpen() and not WC.Panel.Focused(), "WC.Panel.Close dismisses the panel")

-- 2. Cross-tab addresses: Errands (front, plan, errand), Counter (front, posts, sell, buy, inbox), Settings, Equip
for _, check in ipairs({
	{ addr = "errands", title = "Errands", tab = "Errands" },
	{ addr = "plan:Silithus", title = "Silithus", tab = "Errands" },
	{ addr = "errand:7", title = "Skin scorpids", tab = "Errands" },
	{ addr = "counter", title = "Counter", tab = "Counter" },
	{ addr = "counter:posts", title = "Posts", tab = "Counter" },
	{ addr = "counter:sell:8170", title = "Sell Rugged Leather", tab = "Counter" },
	{ addr = "counter:buy:8170", title = "Buy Rugged Leather", tab = "Counter" },
	{ addr = "counter:inbox", title = "Inbox", tab = "Counter" },
	{ addr = "settings:Status", title = "Status", tab = "Settings" },
	{ addr = "equip:16", title = "Rugged Leather", tab = "Compendium" },
}) do
	local page = WC.Pages.Resolve(check.addr, {})
	assert(page and page.title == check.title and page.tab == check.tab,
		("address %s resolved to title=%s tab=%s"):format(check.addr, tostring(page and page.title), tostring(page and page.tab)))
end

do
	local letters = WC.Mail.Letters
	local headers = {}
	for i = 1, 25 do headers[i] = { subject = "Letter " .. i, attached = 2 } end
	WC.Mail.Letters = function() return headers, 0, nil, "ready" end
	local inbox = WC.Pages.Resolve("counter:inbox", {})
	assert(#inbox.items == 25 and inbox.items[25].right == "2 attached")
	WC.Mail.Letters = function() return {}, 0, NOW - 120, "new" end
	assert(WC.Pages.Resolve("counter:inbox", {}).lines[1].text == "New mail — visit a mailbox")
	WC.Mail.Letters = letters
	local t, bids, commitments, listings = WC.Trade, WC.Trade.Bids, WC.Trade.OpenBids, WC.Trade.Listings
	t.Listings = function() return {}, { complete = false, status = "unavailable" } end
	assert(WC.Pages.Resolve("counter:posts", {}).lines[1].text == "Not checked")
	t.Listings = function() return { { auction=3, id=8170, units=3, total=101, status="sold" } } end
	local sale = WC.Pages.Resolve("counter:posts", {}).items[1]
	assert(sale.detail == WC.Style.Money(101) .. " gross" and sale.right == WC.Style.Money(95))
	local read = { at=NOW, full=true, rows={ { id=8170, auctionID=4, mine=true, bid=100 } } }
	local open = { rows={ { auction=4, id=8170, house="Horde", total=110, at=NOW } } }
	t.Bids, t.OpenBids = function() return read end, function() return open end
	assert(WC.Pages.Resolve("counter:bids", {}).items[1].label == "NOT SEEN")
	open = { rows={}, ended={ [4]={ ev="bidEnd", house="Horde" } } }
	local outbid = WC.Pages.Resolve("counter:bids", {}).items[1]
	assert(outbid.label == "OUTBID" and outbid.right == WC.Style.UNKNOWN)
	t.Bids, t.OpenBids, t.Listings = bids, commitments, listings
end

-- Follow links from Errands plan -> errand:7 -> item:8170!
WC.Link.Run({ kind = "panel", to = "plan:Silithus" })
FOCUS_PANEL()
assert(K.built.title == "Silithus" and K.ui.mapView.frame:IsShown())
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Skin scorpids", "plan step opens errand detail")
local foundItemLink = false
for _, it in ipairs(K.built.items) do
	if WC.Row.Address(it) == "item:8170" then foundItemLink = true end
end
assert(foundItemLink, "errand detail must link onward to its subject item:8170")

-- 3. Browsable options (replacing choices): compare + list with inline `page` sub-page + map + plan + live + facts
WC.Link.Run({ kind = "panel", sections = {
	{ kind = "compare", items = { "item:8170" }, metrics = { "bags", "level", "ilvl" } },
	{ kind = "compare", items = { "equip:17" } },
} })
-- a compare's things are its rows, each a door carrying its columns, under a label with their titles
local cmpRow = K.built.items[1]
assert(cmpRow.dest.to == "item:8170" and cmpRow.label.cols[1] == "Bags" and cmpRow.label.cols[2] == "Lvl" and cmpRow.label.cols[3] == "iLvl")
local cells = cmpRow.cells
assert(cells[1] == "11" and cells[2] == "0" and cells[3] == "50" and not K.built.tableLines, "no table above the rows")
local emptyHand
for _, l in ipairs(K.built.lines) do if l.tips then emptyHand = l end end
assert(emptyHand and emptyHand.tips[1].kind == EMPTY and #K.built.items == 1, "an empty worn slot is the slot's own empty tooltip, no door")
WC.Link.Run({
	kind = "panel",
	title = "Farming Options",
	views = {
		{ label = "Compare", sections = {
			{ kind = "compare", label = "COMPARE", items = { "item:8170", "item:14047" }, metrics = { "price", "vendor", "bags" } },
			{ kind = "list", label = "OPTIONS", entries = {
				{ label = "Silithus loop", detail = "Scorpids + sandworms", page = {
					title = "Silithus loop",
					sections = {
						{ kind = "map", map = 1451, route = true, marks = { { to = "npc:15170" }, { x = 53.3, y = 31.3, label = "Scorpids" } },
							areas = { { x0 = 48, y0 = 26, x1 = 58, y1 = 36, tone = "area" } } },
						{ kind = "facts", label = "NOTES", rows = { { kind = "count", label = "Stops", n = 3 } } },
					},
				} },
				{ to = "plan:Silithus" },
			} },
		} },
		{ label = "Prices", to = "chart:8170" },
		{ label = "Prep", sections = {
			{ kind = "plan", label = "PREP", steps = {
				{ to = "quest:9002" },
				{ to = "item:8170", need = 20 },
				{ to = "recipe:2018" },
				{ to = "errand:7" },
			} },
			{ kind = "live", label = "LIVE", values = {
				{ kind = "bag_count", id = 8170, need = 20 },
				{ kind = "gold" },
				{ kind = "zone" },
				{ kind = "price", id = 8170 },
			} },
		} },
	},
})
FOCUS_PANEL()
assert(not K.built.tableLines and K.built.items[1].cells and K.built.items[2].cells and K.built.items[1].label.text == "COMPARE",
	"a compare is two rows carrying columns, no table")
-- Walk to "Silithus loop" option door and press Cross -> opens inline sub-page locally!
pad.move(0, 1)
pad.move(0, 1)
assert(WC.Panel.Chosen().name == "Silithus loop", "cursor should reach Silithus loop option")
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Silithus loop", "option opens inline sub-page locally")
assert(K.ui.mapView.frame:IsShown(), "inline option sub-page renders route map")
pad.circle()
assert(K.nav:Depth() == 1 and WC.Panel.Chosen().name == "Silithus loop", "Circle pops back to options")
-- Switch to Prices view (direct `to = "chart:8170"` view!)
pad.move(1, 0)
assert(K.built.viewKey == 2 and K.ui.chart:IsShown(), "view with `to = chart:8170` renders chart")
-- Switch to Prep view
pad.move(1, 0)
assert(K.built.viewKey == 3 and K.built.hasLive == true)

-- each live value and detail is its own fact row: no " · " in any fact row's value
local priced = WC.LiveValue.Read({ kind = "price", id = 8170, house = "Horde" })
assert(priced.label == "Lowest" and priced.value == WC.Style.Money(1464) and priced.rows
	and priced.rows[1].label == "Lowest" and priced.rows[1].value == WC.Style.Money(1464)
	and priced.rows[2].label == "Listed" and priced.rows[2].value == WC.Style.Count(7368)
	and priced.rows[3].label == "Read" and priced.rows[3].value == "Horde, " .. WC.Style.Ago(NOW - 900))
local zoneLv = WC.LiveValue.Read({ kind = "zone" })
assert(zoneLv.value == "Silithus, Cenarion Hold", "zone and sub-zone join with comma: " .. tostring(zoneLv.value))
local liveBuilt = WC.PanelBuild.Build({ sections = {
	{ kind = "live", label = "LIVE", values = {
		{ kind = "bag_count", id = 8170, need = 20 },
		{ kind = "bank_count", id = 8170, need = 10 },
		{ kind = "zone" },
		{ kind = "price", id = 8170, house = "Horde" },
	} },
	{ kind = "inventory", item = 8170 },
} })
for _, l in ipairs(liveBuilt.lines) do
	if l.value then
		assert(not tostring(l.value):find(" · ", 1, true), "fact row value must never contain ' · ': " .. tostring(l.value))
	end
end
local chartPage = WC.PanelBuild.Build({ sections = { { kind = "chart", item = 8170, house = "Horde" } } })
assert(chartPage.lines[1].text == "Market block for 8170 at Horde", "the chart shows the market capability's own block")

-- 4. Local Actions (protected tap vs hold macro, guide, pin, link, open_tab) 
WC.Link.Run({
	kind = "panel",
	title = "Actions",
	sections = {
		{ kind = "actions", buttons = {
			{ label = "Target Rutgar", macro = "/target Rutgar Glyphshaper" },
			{ label = "Use Hearthstone", macro = "/use Hearthstone", cost = true },
			{ label = "Guide Rutgar", guide = { to = "npc:15170" } },
			{ label = "Pin Camp", pin = { map = 1451, x = 51.2, y = 38.9, name = "Camp" } },
			{ label = "Open Posts", to = "counter:posts", open_tab = true },
		} },
	},
})
FOCUS_PANEL()
assert(WC.Panel.Chosen().name == "Target Rutgar")
-- a press shows its label and the agent's detail or note, never its macro (code on the player's page:
-- "/run WCx=(WCx or 0)+1 WCAHCancel(443086331)" under a Cancel row, 2026-12-10)
do
	local built = WC.PanelBuild.Build({ sections = {
		{ kind = "actions", buttons = { { label = "Cancel 200", macro = "/run SECRET_CODE()" },
			{ label = "Equip", macro = "/equip SECRET_CODE", detail = "Off hand" } } },
		{ kind = "list", entries = { { label = "Roll", macro = "/run SECRET_CODE()" } } },
		{ kind = "plan", steps = { { label = "Mount", macro = "/run SECRET_CODE()" } } },
	} })
	for _, row in ipairs(built.items) do
		for _, field in ipairs({ "name", "detail", "right", "label" }) do
			assert(not tostring(row[field] or ""):find("SECRET_CODE", 1, true), ("a press row shows its macro in %s: %s"):format(field, tostring(row[field])))
		end
		assert(not tostring(row.widget and row.widget.words or ""):find("SECRET_CODE", 1, true), "a plan step shows its macro")
		assert(row.action and row.action.macro:find("SECRET_CODE", 1, true), "the press keeps its macro to run")
	end
	assert(built.items[2].detail == "Off hand", "the agent's detail is shown")
end
assert(pad.crossDown() == "armed")
local up = pad.crossUp()
assert(up and up.macro == "/target Rutgar Glyphshaper", "free macro arms on tap")

-- Cost macro requires WC.HOLD
pad.move(0, 1)
assert(WC.Panel.Chosen().name == "Use Hearthstone")
assert(pad.crossDown() == "armed")
NOW = NOW + 0.3
assert(pad.crossUp() == nil, "short tap must not arm cost macro")
assert(pad.crossDown() == "armed")
NOW = NOW + 0.9
up = pad.crossUp()
assert(up and up.macro == "/use Hearthstone", "full hold arms cost macro")

-- Guide & Pin actions act locally
pad.move(0, 1)
assert(pad.crossDown() == "plain")
continent, x, y = WC.Arrow.At()
assert(continent == 1 and math.abs(x - 51.2) < 0.01 and math.abs(y - 38.9) < 0.01)
pad.move(0, 1)
assert(pad.crossDown() == "plain")
assert(PINNED and PINNED.map == 1451 and PINNED.label == "Pin Camp")

-- Open Posts with open_tab = true opens Counter tab directly with `from`
pad.move(0, 1)
OPENED_TAB = nil
assert(pad.crossDown() == "plain")
assert(OPENED_TAB and OPENED_TAB.kind == "counter" and OPENED_TAB.from.tab == "Chat")

-- 5. Combat browsing (stays focused, macros blocked), History, Mouse parity, Local Close, Per-conversation persistence
for _ = 1, 4 do pad.move(0, -1) end
assert(WC.Panel.Chosen().name == "Target Rutgar")
COMBAT = true
assert(WC.Panel.Focused() and pad.crossDown() == nil)
COMBAT = false

assert(WC.Panel.HistoryCount() >= 3)
WC.Panel.OpenHistory()
assert(K.built.title == "Panels" and #K.built.items >= 3)

MOUSE = true
WC.Send("INPUT_MODE", true)
assert(not WC.Panel.Focused() and K.ui.dock:IsShown())
-- Click Close button in mouse dock: acts immediately and locally!
local closeBtn
for _, b in ipairs(K.ui.dockButtons) do
	if b:IsShown() and b.action and b.action.label == "Close" then closeBtn = b end
end
assert(closeBtn ~= nil, "mouse dock must show Close button")
closeBtn:GetScript("OnClick")(closeBtn)
assert(not WC.Panel.IsOpen(), "Close button must close panel locally at once")
MOUSE = false
WC.Send("INPUT_MODE", false)

-- Per-conversation scoping
VIEW_SLOT = "l1"
WC.Panel.OnConversation("l1")
assert(not WC.Panel.IsOpen())
WC.Link.Run({ kind = "panel", slot = "l1", to = "counter:posts" })
assert(WC.Panel.IsOpen() and WC.Panel.Title() == "Posts")
VIEW_SLOT = ""
WC.Panel.OnConversation("")
assert(not WC.Panel.IsOpen(), "Main stays closed while l1 has its own open panel")

-- A reload asked for (a look's, a `reload` step's) is the panel's Reload UI action: with no panel
-- open it is a panel of its own, and cross on it arms /reload via pad.crossDown/crossUp
WC.Link.Run({ kind = "reload" })
assert(WC.Panel.IsOpen() and WC.Panel.Title() == "Reload", "a reload opens a panel when none is open")
FOCUS_PANEL()
assert(WC.Panel.Chosen().name == "Reload UI" and #K.built.items == 1)
-- (a tap after a hold let go earlier: the hold's record, kept for its row's answer, never takes this release)
assert(K.hold and K.hold.upAt, "a hold let go earlier is still on record")
assert(pad.crossDown() == "armed")
up = pad.crossUp()
assert(up and up.macro == "/reload", "the reload action arms /reload")
-- on top of the agent's own panel, which stays under it
WC.Link.Run({ kind = "reload", slot = "l1" })
VIEW_SLOT = "l1"
WC.Panel.OnConversation("l1")
FOCUS_PANEL()
assert(WC.Panel.Title() == "Posts" and K.built.items[1].name == "Reload UI" and #K.built.items > 1,
	"the reload goes on top of the open panel, its content kept")
-- closing the panel lets the reload go too
WC.Panel.Close()
assert(not WC.Panel.IsOpen())
VIEW_SLOT = ""
WC.Panel.OnConversation("")
WC.Panel.Close()
assert(not WC.Panel.IsOpen())

C_AddOns.IsAddOnLoaded = function() return false end
local spot = { map=1451, x=51, y=39 }
local page = WC.PanelBuild.Build({ sections={{ kind="actions", buttons={{label="Guide", guide=spot}, {label="Pin", pin=spot}} }} })
assert(#page.items == 2)
for _, row in ipairs(page.items) do
	assert(WC.Row.Cant(row) == "Unavailable" and not WC.Row.Action(row), "an absent provider offered a coordinate action")
end
for _, action in ipairs(WC.Panel.RowMenu({spot=spot})) do
	assert(action[1] ~= "Guide me" and action[1] ~= "Pin on map")
end

-- 5b. A compare drawn. Short names beside short values: a grid, each thing a row carrying its cells at
-- shared widths, the label carrying the titles, a missing value the unknown mark. Names that would
-- wrap beside the values: rows of named things, the values in words on the line under each name, no
-- grid. Cross goes in either way (one cursor).
WC.Link.Run({ kind = "panel", sections = {
	{ kind = "compare", label = "Silithus", items = { "npc:11735", "npc:15170" }, metrics = { "level", "kills" } },
} })
FOCUS_PANEL()
do
	local list = K.ui.list
	local a, b = list.painted[1], list.painted[2]
	assert(a and b and a.entry.dest.to == "npc:11735" and b.entry.dest.to == "npc:15170", "the compared things are the list's rows")
	assert(a.cellFs and a.cellFs[1].text == "54–55" and a.cellFs[2].text == "12" and b.cellFs[1].text == WC.Style.UNKNOWN
		and b.cellFs[1]:IsShown(), "a grid's cells, the unknown one marked")
	local g = list.tops[1].cols
	assert(g and g == list.tops[2].cols and a.cellFs[1].w == b.cellFs[1].w, "one grid, its columns' widths shared")
	local l = list.pool[1]
	assert(l:IsShown() and l.text.text == "SILITHUS" and l.cols[1].text == "Lvl" and l.cols[2].text == "Kills", "the label carries the titles")
	assert(not a.right:IsShown() and a.entry.right == nil, "no door value beside the cells")
	local _, cpad = WC.Panel.Page()
	assert(WC.Panel.Chosen().dest.to == "npc:11735", "the first thing is the cursor's row")
	cpad.move(0, 1)
	assert(WC.Panel.Chosen().dest.to == "npc:15170", "down walks the things, no other stop between")
end
WC.Link.Run({ kind = "panel", sections = {
	{ kind = "compare", label = "Bosses", items = { "encounter:236", "encounter:2790" }, metrics = { "kills", "place", "distance" } },
} })
FOCUS_PANEL()
do
	local list = K.ui.list
	local a = list.painted[1]
	assert(list.tops[1].cols == nil and a.detail:GetText() == "4 kills, 1 spot in Blackrock Depths, Away " .. WC.Style.UNKNOWN,
		"names that would wrap: the values in words under the name, got " .. tostring(a.detail:GetText()))
	for _, fs in ipairs(a.cellFs or {}) do assert(not fs:IsShown(), "no grid cells drawn") end
	local l = list.pool[1]
	for _, fs in ipairs(l.cols or {}) do assert(not fs:IsShown(), "no titles without a grid") end
end

-- 5c. Runs and weights drawn: the answer's own row (lead), a section that lost its heading (a run of its
-- own, no label line), and what the answer points to (aside) each stand in a box of their own
WC.Link.Run({ kind = "panel", sections = {
	{ kind = "list", weight = "lead", entries = { { to = "npc:9019", note = string.rep("A long line under the name ", 12) } } },
	{ kind = "list", entries = { { to = "npc:9033" } } },
	{ kind = "list", weight = "aside", entries = { { to = "item:8170" }, { to = "quest:9002" } } },
} })
FOCUS_PANEL()
do
	local list = K.ui.list
	assert(#list.runs == 3, "three boxes: the lead, the run of its own, the asides, got " .. #list.runs)
	for _, l in ipairs(list.pool) do assert(not l:IsShown() or (l.text.text or "") ~= "", "no label line without words") end
	-- (a line's growth is not measurable here: this frame stand-in's words have no height of their own)
end

-- 5d. One section's rows stay one box: a grid's label of no words is no label once the run is words
-- under the names (R16 hoj: empty boxes between the item and the boss); nothing known said once
WC.Link.Run({ kind = "panel", sections = {
	{ kind = "facts", weight = "lead", rows = {
		{ kind = "thing", to = "item:8170" }, { kind = "thing", to = "npc:9019" },
		{ kind = "none", label = "Recorded kills", metric = "kills", of = "npc:9019" },
		{ kind = "none", label = "Recorded place", metric = "place", of = "npc:9019" },
	} },
} })
FOCUS_PANEL()
do
	local list = K.ui.list
	assert(#list.runs == 1, "one section, one box, got " .. #list.runs .. " grid " .. tostring(list.tops[2].cols) .. " label " .. tostring(list.painted[2].entry.label and list.painted[2].entry.label.text))
	for _, l in ipairs(list.pool) do assert(not l:IsShown(), "no label line in it") end
	local boss = list.painted[2]
	assert(boss.entry.dest.to == "npc:9019" and (list.tops[2].cols or boss.detail:GetText() == "None known: recorded kills, recorded place"),
		"nothing known said once, got " .. tostring(boss.detail:GetText()))
end

-- 6. One thing in two places of one list (Rugged Leather under DROPS and again under SKINNED,
-- the player's screenshot of 2026-12-10): two rows, one lit, the cursor walks from one to the other
-- and stays on the one it is on through a redraw and a level in and out
C_AddOns.IsAddOnLoaded = function(name) return name == "Polestar" or name == "WowCompanion_Nav" end
WC.Link.Run({ kind = "panel", to = "npc:11735" })
FOCUS_PANEL()
_, pad = WC.Panel.Page()
local function lit()
	local n, entry = 0, nil
	for _, row in pairs(K.ui.list.painted) do
		if row:IsShown() and row.chosen then n, entry = n + 1, row.entry end
	end
	return n, entry
end
pad.move(0, 1)
pad.move(0, 1)
local n, at = lit()
assert(n == 1 and at.label == "DROPS", ("the drop row lit alone, got %d lit"):format(n))
assert(WC.Panel.Chosen() == at, "the chosen row is the lit one")
pad.move(0, 1)
n, at = lit()
assert(n == 1 and at.label == "SKINNED", ("the cursor moves onto the skinned row alone, got %d lit"):format(n))
assert(WC.Panel.Chosen().label == "SKINNED", "the chosen row is the skinned one")
WC.Panel.PlaceRoom(WINDOW)
n, at = lit()
assert(n == 1 and at.label == "SKINNED", "a redraw keeps the cursor on the skinned row")
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Rugged Leather")
pad.circle()
n, at = lit()
assert(n == 1 and at.label == "SKINNED", "back from the item, the cursor is on the skinned row again")
pad.move(0, -1)
n, at = lit()
assert(n == 1 and at.label == "DROPS", "and walks back up to the drop row")
assert(pad.circle == nil)
WC.Panel.Close()

assert(#ROW_PROBLEMS == 0, "a list drawn with rows that are not one each:\n" .. table.concat(ROW_PROBLEMS, "\n", 1, math.min(5, #ROW_PROBLEMS)))
DRAWING = false
-- A provider finishing above a selected door cannot move the cursor to another section.
do
	local real, ready = WC.Pages.Resolve, false
	local row = { kind = "door", key = "source", name = "Source", dest = WC.Row.To("item:8170") }
	local mark = { key = "source", x = 10, y = 20 }
	local model = { items = {row}, map = {map = 1451, marks = {mark}} }
	WC.Pages.Resolve = function(address, opts)
		if address == "zone:1451" then return ready and model or { waiting = true } end
		if address == "npc:11735" then return model end
		return real(address, opts)
	end
	WC.Link.Run({ kind = "panel", sections = {{kind = "page", to = "zone:1451"}, {kind = "page", to = "npc:11735"}} })
	FOCUS_PANEL()
	assert(WC.Panel.Chosen().key == K.built.map.marks[1].key)
	local chosen = WC.Panel.Chosen().ident
	ready = true
	WC.Panel.PlaceRoom(WINDOW)
	assert(WC.Panel.Chosen().ident == chosen and K.built.items[2].ident == chosen)
	assert(K.built.items[1].key == K.built.map.marks[1].key and K.built.items[2].key ~= K.built.map.marks[1].key)
	pad.crossDown()
	assert(K.built.address == "item:8170")
	pad.circle()
	assert(WC.Panel.Chosen().ident == chosen and row.key == "source" and mark.key == "source")
	WC.Pages.Resolve = real
end

-- 7. Audit #7: Gear comparison (variant link preservation, live stats, weapon damage/speed,
-- resistances, tooltip effects/enchants/red requirements, set membership & multi-piece swap deltas,
-- honest pending/empty states, locale-independent global labels)
do
	local origEquipID, origEquipLink = GetInventoryItemID, GetInventoryItemLink
	local origGetInfo, origGetDetailed, origGetStats, origGetSetInfo = C_Item.GetItemInfo, C_Item.GetDetailedItemLevelInfo, C_Item.GetItemStats, C_Item.GetItemSetInfo
	local origTipInfo, origEnum, origAsk = C_TooltipInfo, Enum, WC.ItemAsk
	local origGlobals = {}
	local setGlobals = {
		RESISTANCE0_NAME = "Rüstung", -- non-English label proves zero English-specific stat handling
		RESISTANCE2_NAME = "Feuerwiderstand",
		ITEM_MOD_STAMINA_SHORT = "Ausdauer",
		ITEM_MOD_AGILITY_SHORT = "Beweglichkeit",
		ITEM_MOD_STRENGTH_SHORT = "Stärke",
		ITEM_MOD_INTELLECT_SHORT = "Intelligenz",
		ITEM_MOD_CRIT_RATING_SHORT = "Kritisch",
		ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "Verteidigung",
		ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "DPS",
		SHOULDERSLOT = "Schulter",
		DAMAGE = "Schaden",
		SPEED = "Tempo",
		RED_FONT_COLOR = { r = 1, g = 0.125, b = 0.125 },
	}
	for k, v in pairs(setGlobals) do origGlobals[k] = _G[k]; _G[k] = v end
	Enum = {
		TooltipDataLineType = {
			Blank = 1, GemSocket = 3, SellPrice = 11, ItemEnchantmentPermanent = 15,
			EquipSlot = 21, ItemName = 22, Separator = 23, GemSocketEnchantment = 30,
			FlavorText = 37, ItemSpellTriggerLearn = 38, ErrorLine = 41, UsageRequirement = 43,
			ItemSpellTriggerOnUse = 44, ItemSpellTriggerOnEquip = 45, ItemSpellTriggerOnProc = 46,
		},
	}
	local WORN_LINK = "|cff0070dd|Hitem:252534:1885:0:0:0:0:-18:0|h[Prowler's Leather Shoulders of the Bear]|h|r"
	local WARDEN_LINK = "|cff0070dd|Hitem:252536:0:0:0:0:0:0:0|h[Warden's Leather Shoulders]|h|r"
	local KROL_LINK = "|cffa335ee|Hitem:2244:0:0:0:0:0:0:0|h[Krol Blade]|h|r"
	local MIRAH_LINK = "|cff0070dd|Hitem:15806:0:0:0:0:0:0:0|h[Mirah's Song]|h|r"
	local DAL1_LINK = "|cff0070dd|Hitem:12940:0:0:0:0:0:0:0|h[Dal'Rend's Sacred Charge]|h|r"
	local DAL2_LINK = "|cff0070dd|Hitem:12939:0:0:0:0:0:0:0|h[Dal'Rend's Tribal Guardian]|h|r"
	local asked = {}
	local unserved = {}
	WC.ItemAsk = function(l) asked[#asked + 1] = l return not unserved[l] end

	local equippedLinks = { [3] = WORN_LINK, [16] = KROL_LINK, [17] = MIRAH_LINK }
	GetInventoryItemLink = function(_, slot) return equippedLinks[slot] end
	GetInventoryItemID = function(_, slot)
		local l = equippedLinks[slot]
		return l and tonumber(l:match("item:(%d+)")) or nil
	end
	local items = {
		["item:252534:1885:0:0:0:0:-18:0"] = {
			info = { "Prowler's Leather Shoulders of the Bear", WORN_LINK, 3, 47, 42, "Armor", "Leather", 1, "INVTYPE_SHOULDER", 135030, 0, 4, 2, 1, 0, nil },
			stats = { RESISTANCE0_NAME = 104, ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_INTELLECT_SHORT = 6, ITEM_MOD_STAMINA_SHORT = 14, ITEM_MOD_STRENGTH_SHORT = 11 },
			tip = { lines = {
				{ leftText = "Prowler's Leather Shoulders of the Bear", type = 22 },
				{ leftText = "Shoulder", rightText = "Leather", type = 21 },
				{ leftText = "+7 Stamina (Enchant)", type = 15 },
			} },
		},
		["item:252536"] = {
			info = { "Warden's Leather Shoulders", WARDEN_LINK, 3, 47, 42, "Armor", "Leather", 1, "INVTYPE_SHOULDER", 135031, 0, 4, 2, 1, 0, nil },
			stats = { RESISTANCE0_NAME = 169, ITEM_MOD_AGILITY_SHORT = 7, ITEM_MOD_STAMINA_SHORT = 11, ITEM_MOD_STRENGTH_SHORT = 9, RESISTANCE2_NAME = 10 },
			tip = { lines = {
				{ leftText = "Warden's Leather Shoulders", type = 22 },
				{ leftText = "Shoulder", rightText = "Leather", type = 21 },
				{ leftText = "Requires Level 42", type = 43, leftColor = { r = 1, g = 0.125, b = 0.125 } },
			} },
		},
		["item:2244"] = {
			info = { "Krol Blade", KROL_LINK, 4, 56, 51, "Weapon", "Sword", 1, "INVTYPE_WEAPONMAINHAND", 135275, 51857, 2, 7, 2, 0, nil },
			stats = { ITEM_MOD_STRENGTH_SHORT = 7, ITEM_MOD_STAMINA_SHORT = 5, ITEM_MOD_CRIT_RATING_SHORT = 14, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 40.9 },
			tip = { lines = {
				{ leftText = "Krol Blade", type = 22 },
				{ leftText = "Main Hand", rightText = "Sword", type = 21 },
				{ leftText = "80 - 149 Damage", rightText = "Speed 2.80", type = 0 },
			} },
		},
		["item:15806"] = {
			info = { "Mirah's Song", MIRAH_LINK, 3, 61, 55, "Weapon", "Sword", 1, "INVTYPE_WEAPON", 135276, 52229, 2, 7, 1, 0, nil },
			stats = { ITEM_MOD_STRENGTH_SHORT = 9, ITEM_MOD_AGILITY_SHORT = 9, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 40.0 },
			tip = { lines = {
				{ leftText = "Mirah's Song", type = 22 },
				{ leftText = "One-Hand", rightText = "Sword", type = 21 },
				{ leftText = "50 - 94 Damage", rightText = "Speed 1.80", type = 0 },
			} },
		},
		["item:12940"] = {
			info = { "Dal'Rend's Sacred Charge", DAL1_LINK, 3, 63, 58, "Weapon", "Sword", 1, "INVTYPE_WEAPONMAINHAND", 135277, 54812, 2, 7, 1, 0, 41 },
			stats = { ITEM_MOD_STRENGTH_SHORT = 4, ITEM_MOD_CRIT_RATING_SHORT = 14, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 41.4 },
			tip = { lines = {
				{ leftText = "Dal'Rend's Sacred Charge", type = 22 },
				{ leftText = "Main Hand", rightText = "Sword", type = 21 },
				{ leftText = "81 - 151 Damage", rightText = "Speed 2.80", type = 0 },
				{ leftText = "Dal'Rend's Arms (0/2)", type = 0 },
				{ leftText = "  Dal'Rend's Sacred Charge", type = 0 },
				{ leftText = "  Dal'Rend's Tribal Guardian", type = 0 },
				{ leftText = "(2) Set: +50 Attack Power.", type = 0 },
			} },
		},
		["item:12939"] = {
			info = { "Dal'Rend's Tribal Guardian", DAL2_LINK, 3, 63, 58, "Weapon", "Sword", 1, "INVTYPE_WEAPONOFFHAND", 135278, 60363, 2, 7, 1, 0, 41 },
			stats = { RESISTANCE0_NAME = 100, ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = 7, ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 41.4 },
			tip = { lines = {
				{ leftText = "Dal'Rend's Tribal Guardian", type = 22 },
				{ leftText = "Off Hand", rightText = "Sword", type = 21 },
				{ leftText = "52 - 97 Damage", rightText = "Speed 1.80", type = 0 },
				{ leftText = "Dal'Rend's Arms (0/2)", type = 0 },
				{ leftText = "(2) Set: +50 Attack Power.", type = 0 },
			} },
		},
	}
	local function lookup(arg)
		local s = type(arg) == "string" and (arg:match("|H(item:[^|]+)|h") or arg) or ("item:" .. tostring(arg))
		return items[s] or items["item:" .. tostring(s:match("^item:(%d+)"))]
	end
	C_Item.GetItemInfo = function(arg)
		local rec = lookup(arg)
		if rec then return unpack(rec.info, 1, 16) end
		return nil
	end
	C_Item.GetDetailedItemLevelInfo = function(arg)
		local rec = lookup(arg)
		return rec and rec.info[4] or nil
	end
	C_Item.GetItemStats = function(arg)
		local rec = lookup(arg)
		return rec and rec.stats or nil
	end
	C_Item.GetItemSetInfo = function(sid) return sid == 41 and "Dal'Rend's Arms" or nil end
	C_TooltipInfo = {
		GetInventoryItem = function(_, slot)
			local l = equippedLinks[slot]
			local rec = l and lookup(l)
			return rec and rec.tip or nil
		end,
		GetHyperlink = function(l)
			local rec = lookup(l)
			return rec and rec.tip or nil
		end,
	}

	-- Variant link parsing and preservation in WC.Pages
	local vp = WC.Pages.Parse(WORN_LINK)
	assert(vp and vp.sub == "item" and vp.itemID == 252534 and vp.link == "item:252534:1885:0:0:0:0:-18:0", "Pages.Parse must preserve variant item link")

	-- the game's own comparison lines, as Blizzard's comparison tooltip gets them
	local origCompare, origInstant = C_TooltipComparison, C_Item.GetItemInfoInstant
	C_TooltipComparison = { GetItemComparisonDelta = function(new, worn)
		local n, w = lookup(new.hyperlink), lookup(worn.hyperlink)
		local out = {}
		for _, k in ipairs({ "RESISTANCE0_NAME", "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_STAMINA_SHORT" }) do
			local d = (n.stats[k] or 0) - (w.stats[k] or 0)
			if d ~= 0 then out[#out + 1] = ("|cff%s%+d %s|r"):format(d > 0 and "00ff00" or "ff0000", d, _G[k]) end
		end
		return out
	end }
	C_Item.GetItemInfoInstant = function(arg)
		local rec = lookup(arg)
		if rec then return tonumber(rec.info[2]:match("item:(%d+)")), rec.info[6], rec.info[7], rec.info[9] end
	end
	local function tipsOf(page)
		local out = {}
		for _, l in ipairs(page.lines) do if l.tips then out[#out + 1] = l end end
		return out
	end
	local function says(lines, words)
		for _, l in ipairs(lines) do if l.left == words then return l end end
	end

	-- Single-slot swap: what is worn beside what replaces it, each its own tooltip, the game's changes under them
	local shPage = WC.PanelBuild.Build({ sections = { { kind = "compare", label = "Shoulders", current = { "equip:3" }, items = { "item:252536" } } } })
	assert(shPage.items[1].dest.to == "item:252534:1885:0:0:0:0:-18:0", "compare inspect door must preserve worn variant link, got " .. tostring(shPage.items[1].dest.to))
	assert(not shPage.tableLines and not shPage.waiting, "gear is drawn as tooltips, never a table")
	local sh = tipsOf(shPage)
	assert(#sh == 1, "one worn/new pair")
	assert(sh[1].tips[1][1].left == "Prowler's Leather Shoulders of the Bear" and sh[1].tips[2][1].left == "Warden's Leather Shoulders", "worn left, new right, each by its own name")
	assert(says(sh[1].tips[1], "+7 Stamina (Enchant)"), "the worn piece's enchant is its own tooltip's line")
	assert(says(sh[1].tips[2], "Requires Level 42").red, "an unmet requirement stays the tooltip's red line")
	assert(sh[1].deltaHead == ITEM_DELTA_DESCRIPTION and sh[1].deltas[1] == "|cff00ff00+65 Rüstung|r" and sh[1].deltas[2] == "|cffff0000-2 Stärke|r", "the game's own delta lines under the pair")

	-- weights the agent gave: each side's score, the change, and the weights with their source
	local wPage = WC.PanelBuild.Build({ sections = { { kind = "compare", current = { "equip:3" }, items = { "item:252536" },
		weights = { source = "profile", stats = {
			{ stat = "RESISTANCE0_NAME", weight = 0.1 }, { stat = "ITEM_MOD_STAMINA_SHORT", weight = 1.5 } } } } } })
	local scored, weighed
	for _, l in ipairs(wPage.lines) do
		if l.summary then assert(not scored) scored = l.summary[1] end
		if l.text and l.text:find("^Weights") then weighed = l end
	end
	assert(scored and scored[2] == "+2.0" and scored.tone == "good" and scored.sub == "31.4 to 33.4")
	assert(wPage.lines[1].summary and wPage.lines[2].tips)
	assert(weighed and weighed.text == "Weights, from your profile: Rüstung 0.1, Ausdauer 1.5", "the weights and their source are shown: " .. tostring(weighed and weighed.text))

	local function weighted(current, proposed)
		local page = WC.PanelBuild.Build({ sections = { { kind = "compare", current = current, items = { proposed },
			weights = { source = "profile", stats = { { stat = "RESISTANCE0_NAME", weight = 1 } } } } } })
		for _, line in ipairs(page.lines) do if line.value then return line.value, line.kind end end
	end
	equippedLinks[3] = SECRET
	assert(weighted({"equip:3"}, "item:252536") == "Unavailable")
	equippedLinks[3] = WORN_LINK
	local stats = lookup(WORN_LINK).stats
	stats.RESISTANCE0_NAME = SECRET
	local compare, called = C_TooltipComparison.GetItemComparisonDelta, false
	C_TooltipComparison.GetItemComparisonDelta = function() called = true return { "+1" } end
	local v, kind = weighted({"equip:3"}, "item:252536")
	assert(not called and kind == "dim" and v == "Unavailable")
	C_TooltipComparison.GetItemComparisonDelta = compare
	stats.RESISTANCE0_NAME = 104
	local valid = tipsOf(WC.PanelBuild.Build({sections={{kind="compare", current={"equip:16","equip:17"}, items={"npc:1","item:12939"}}}}))
	assert(#valid == 1 and valid[1].tips[1][1].left == "Mirah's Song")

	-- Both hands swapped: a pair per slot
	local pairPage = WC.PanelBuild.Build({ sections = { {
		kind = "compare", label = "Weapons",
		current = { "equip:16", "equip:17" },
		items = { "item:12940", "item:12939" },
	} } })
	local pr = tipsOf(pairPage)
	assert(#pr == 2 and pr[1].tips[1][1].left == "Krol Blade" and pr[2].tips[2][1].left == "Dal'Rend's Tribal Guardian", "a pair per slot")
	assert(says(pr[1].tips[2], "(2) Set: +50 Attack Power."), "a set's bonus is the tooltip's own line")

	-- Honest pending and empty states
	equippedLinks[3] = nil
	local pendPage = WC.PanelBuild.Build({ sections = { { kind = "compare", current = { "equip:3" }, items = { "item:999999" } } } })
	local pd = tipsOf(pendPage)[1]
	assert(pendPage.waiting == true and #asked > 0, "uncached item must request load and mark waiting")
	assert(pendPage.lines[1].value == EMPTY and #pd.tips == 1 and pd.tips[1].kind == WC.ITEM_WAIT, "empty slot and loading item must be shown honestly")
	for _, line in ipairs(pendPage.lines) do assert(not line.loading, "pending gear added a progress row") end
	-- A real tooltip grows by several lines. Both inspect targets must keep their coordinates.
	local ready = items["item:252536"]
	items["item:252536"] = nil
	equippedLinks[3] = WORN_LINK
	WC.Panel.Open({title="Gear", sections={{kind="compare", current={"equip:3"}, items={"item:252536"}}}})
	local ui = K.ui
	local function doorY(i)
		local row = ui.list.painted[i]
		assert(row and row.entry.dest.to == shPage.items[i].dest.to)
		return row.points[1][5]
	end
	local y1, y2, titleW = doorY(1), doorY(2), ui.title:GetWidth()
	assert(K.built.waiting and ui.status:GetText():find(WC.ITEM_WAIT, 1, true))
	items["item:252536"] = ready
	WC.Panel.OnFocusChanged()
	assert(not K.built.waiting and not ui.status:GetText():find(WC.ITEM_WAIT, 1, true))
	assert(#tipsOf(K.built)[1].tips[2] > 1 and #tipsOf(K.built)[1].deltas > 0 and ui.title:GetWidth() == titleW)
	assert(doorY(1) == y1 and doorY(2) == y2, "item data moved an inspect door")
	equippedLinks[3] = nil
	-- an item the game cannot send (or left unanswered) ends, never pending for good
	unserved["item:999999"] = true
	assert(weighted(nil, "equip:3") == "0.0")
	equippedLinks[3] = "item:999999"
	assert(weighted(nil, "equip:3") == "Not served")
	equippedLinks[3] = nil
	local goneCompare = WC.PanelBuild.Build({ sections = { { kind = "compare", current = { "equip:3" }, items = { "item:999999" } } } })
	assert(not goneCompare.waiting and tipsOf(goneCompare)[1].tips[1].kind == "Not served", "an unserved item must say so")
	C_TooltipComparison, C_Item.GetItemInfoInstant = origCompare, origInstant

	-- Restore stubs
	GetInventoryItemID, GetInventoryItemLink = origEquipID, origEquipLink
	C_Item.GetItemInfo, C_Item.GetDetailedItemLevelInfo, C_Item.GetItemStats, C_Item.GetItemSetInfo = origGetInfo, origGetDetailed, origGetStats, origGetSetInfo
	C_TooltipInfo, Enum, WC.ItemAsk = origTipInfo, origEnum, origAsk
	for k, v in pairs(origGlobals) do _G[k] = v end
end

-- 8. Per-item facts compare (items as column heads with icons, one fact per row) & real NPC compare cells
do
	-- Boss compare without rows: reads real kills, loot windows and place, and omits empty level column
	local bossMetrics = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Bosses", items = { "npc:9033", "npc:9019" } },
	} })
	assert(not bossMetrics.tableLines and #bossMetrics.items == 2, "npc compare: its things are its rows")
	local function asTable(page)
		local t = { cols = {} }
		for j, title in ipairs(page.items[1].label.cols) do t.cols[j] = { title = type(title) == "table" and title.text or title } end
		t[1] = page.items[1].label
		for i, it in ipairs(page.items) do t[i + 1] = { text = it.name, cells = it.cells, to = it.dest.to, label = it.label } end
		return t
	end
	local mt = asTable(bossMetrics)
	assert(#mt.cols == 3 and mt.cols[1].title == "Kills" and mt.cols[2].title == "Looted" and mt.cols[3].title == "Place",
		"an unasked level column nothing fills is left out, leaving Kills, Windows, Place")
	-- a boss's place is its encounters' pull spots (others' records), counted as its encounter page says them
	assert(mt[2].text == "General Angerforge" and mt[2].cells[1] == "0" and mt[2].cells[2] == "0" and mt[2].cells[3] == "1 spot in Blackrock Depths",
		"boss place from its encounter's pulls, got " .. tostring(mt[2].cells[3]))
	assert(mt[3].text == "Emperor Dagran Thaurissan" and mt[3].cells[1] == "0" and mt[3].cells[2] == "0" and mt[3].cells[3] == "Blackrock Depths")
	assert(bossMetrics.items[1].label.text == "BOSSES" and bossMetrics.items[1].detail == nil and bossMetrics.items[1].dest.to == "npc:9033",
		"one label with the titles; the place is a column, never the door's detail too")

	-- an encounter compare reads place and distance as a creature's does: its pull spots, no yards (unproven axes)
	local encCmp = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Bosses", items = { "encounter:236", "encounter:2790" }, metrics = { "kills", "place", "distance" } },
	} })
	local et = asTable(encCmp)
	assert(#et.cols == 3 and et.cols[3].title == "Away" and et[2].cells[3] == nil and et[3].cells[3] == nil,
		"an asked distance column stays, its cells unknown (the list shows Style.UNKNOWN)")
	assert(et[2].cells[2] == "1 spot in Blackrock Depths" and et[3].cells[2] == "2 spots in Blackrock Depths",
		"encounter place from its pulls, got " .. tostring(et[2].cells[2]) .. " / " .. tostring(et[3].cells[2]))

	-- a spot's yards (the Compendium's) reach the distance column
	local nearCmp = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Near", items = { "npc:11736" }, metrics = { "place", "distance" } },
	} })
	local nt = asTable(nearCmp)
	assert(nt.cols[2].title == "Away" and nt[2].cells[1] == "Silithus" and nt[2].cells[2] == WC.Style.Yards(84),
		"distance from the summary's spot yards, got " .. tostring(nt[2].cells[2]))

	-- Open-world NPC compare keeps level, kills and place, omitting absent loot windows
	local worldNpc = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Silithus", items = { "npc:11735", "npc:15170" } },
	} })
	local wt = asTable(worldNpc)
	assert(#wt.cols == 3 and wt.cols[1].title == "Lvl" and wt.cols[2].title == "Kills" and wt.cols[3].title == "Place")
	assert(wt[2].cells[1] == "54–55" and wt[2].cells[2] == "12" and wt[2].cells[3] == "Silithus")
	assert(wt[3].cells[1] == nil and wt[3].cells[2] == nil and wt[3].cells[3] == "Silithus", "a value not known is no cell: the list marks it")

	-- columns asked for stay, even when nothing fills them: every cell unknown, never a column gone
	local emptyNpc = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Unknown", items = { "npc:99999" }, metrics = { "level", "distance" } },
	} })
	-- (one thing alone: no heading, its grid's titles kept on a label of no words)
	assert(#emptyNpc.items == 1 and emptyNpc.items[1].label.text == "" and #emptyNpc.items[1].label.cols == 2
		and emptyNpc.items[1].cells[1] == nil and emptyNpc.items[1].cells[2] == nil, "asked columns are kept with unknown cells")
	-- none asked and nothing known: the kind's own columns all left out, the row a plain door
	local bareNpc = WC.PanelBuild.Build({ sections = { { kind = "compare", label = "Unknown", items = { "npc:99999" } } } })
	assert(bareNpc.items[1].label == nil and not bareNpc.items[1].cells, "unasked columns nothing fills are not drawn; one thing alone has no heading")

	-- Typed facts: things are doors with their icons, values are formatted by the panel
	local typed = WC.PanelBuild.Build({ sections = { { kind = "facts", label = "Bosses", rows = {
		{ kind = "thing", to = "npc:9033" },
		{ kind = "count", label = "Kills", n = 4 },
		{ kind = "percent", label = "Share", n = 44.44 },
		{ kind = "money", label = "Floor", copper = 1464 },
		{ kind = "change", label = "Armor", before = 104, after = 169 },
		{ kind = "change", label = "Strength", before = 11, after = 9 },
		{ kind = "none", label = "Pulls" },
	} } } })
	local said = {}
	for _, l in ipairs(typed.lines) do if l.text then said[l.text] = l end end
	local heads = 0
	for _, l in ipairs(typed.lines) do if l.kind == "head" and l.text == "BOSSES" then heads = heads + 1 end end
	assert(typed.items[1].dest.to == "npc:9033" and typed.items[1].label == nil and heads == 1,
		"a thing fact is its page's door; the section's heading said once (its lines'), never again on the door")
	assert(said.Kills.value == "4" and said.Share.value == "44%" and said.Floor.value == WC.Style.Money(1464))
	assert(said.Armor.value == "104 to 169 (+65)" and said.Armor.kind == "good" and said.Strength.value == "11 to 9 (-2)" and said.Strength.kind == "bad")
	assert(said.Pulls.value == "None known" and said.Pulls.kind == "dim")
	-- how a panel's parts are labelled and kept once (the player, 2026-12-11): a section of one thing alone
	-- has no heading; a label an earlier section has is not drawn again; a thing an earlier section opens
	-- is not listed again, its words going on that row's line under its name
	local once = WC.PanelBuild.Build({ sections = {
		{ kind = "facts", label = "The item", rows = { { kind = "thing", to = "item:8170" } } },
		{ kind = "list", label = "Creatures", entries = { { to = "npc:11735" }, { to = "npc:15170" } } },
		{ kind = "list", label = "Creatures", entries = { { to = "npc:9033" } , { to = "npc:9019" } } },
		{ kind = "list", label = "Pages", entries = { { to = "npc:11735", detail = "Seen north of the camp" }, { to = "quest:9002" } } },
	} })
	local byTo = {}
	for _, it in ipairs(once.items) do
		assert(not byTo[it.dest.to], "a thing listed twice: " .. tostring(it.dest.to))
		byTo[it.dest.to] = it
	end
	assert(byTo["item:8170"].label == nil, "one thing alone: no heading")
	assert(byTo["npc:11735"].label == "CREATURES" and byTo["npc:9033"].label == nil and byTo["npc:9033"].run,
		"a label once, never a second section's: its words gone, its rows a run of their own, no line left over")
	assert(byTo["npc:11735"].detail and byTo["npc:11735"].detail:find("Seen north of the camp", 1, true),
		"the second mention's words go under the first row's name")
	assert(byTo["quest:9002"].label == nil and byTo["quest:9002"].run, "the section left with one thing alone: no heading, a run of its own")
	-- A step keeps the quest mark, item texture or generic progress ring as appropriate.
	local plan = WC.PanelBuild.Build({ sections = { { kind = "plan", steps = {
		{ to = "quest:9001" }, { to = "quest:9003" }, { label = "Walk there", map = 1451, x = 50, y = 50 }, { to = "item:8170" },
	} } } })
	assert(plan.items[1].icon == WC.Style.QUEST.done and plan.items[2].icon == WC.Style.QUEST.offered
		and plan.items[3].icon == "talents-node-circle-gray", "plan steps: quest marks and place ring")
	assert(plan.items[4].icon == WC.ItemIcon(8170) and not plan.items[4].atlas and not plan.items[4].tint)
	-- a quest under way is drawn with its mark, the game's hand-in "?" greyed (R16 brd-3: quests in the
	-- log drew the game's in-progress atlas, three yellow dots that read as a row still waiting), and
	-- never as a name the game has no atlas for
	C_QuestLog.IsComplete = function() return true end
	local ready = WC.LiveValue.Read({kind="quest",id=9002})
	assert(ready.value=="Ready" and not ready.done)
	local route = WC.PanelBuild.Build({sections={{kind="plan",steps={
		{to="quest:9001",map=1,x=2,y=3},{to="quest:9002",map=2,x=5,y=6},{map=1,x=2,y=3}
	}}}})
	assert(route.map.map==2 and route.map.stops[1].chosen and route.map.stops[1].n==2)
	assert(#route.stages==3 and route.stages[2]==route.map)
	for i, stage in ipairs(route.stages) do
		assert(#stage.stops==1 and stage.stops[1].n==i and stage.stops[1].key==route.items[i].key)
	end
	local comp = WC.Use("compendium")
	local map = comp.map
	comp.map = function(kind,id,map,service)
		assert(kind=="npc" and id==11735)
		return {name=service, place={map=1451,x=50,y=50,npc=id,service=service,stop=service,surfaces={{p=id}}}}
	end
	local pair = WC.PanelBuild.Build({sections={{kind="plan",steps={{to="npc:11735",service="merchant"},{to="npc:11735",service="trainer"}}}}})
	comp.map = map
	assert(#pair.stages==1 and #pair.map.stops==2)
	for i, service in ipairs({"merchant","trainer"}) do
		local stop = pair.map.stops[i]
		assert(stop.service==service and stop.stop==service and stop.surfaces[1].p==stop.npc)
		assert(stop.surfaces==pair.items[i].spot.surfaces and stop.key==pair.items[i].key)
		pair.items[i].secondary.fn()
		local pin = WowCompanionAimDB.target.points[1]
		assert(WC.Aim.Key("Panel")==service and pin.service==service and pin.surfaces[1].p==11735)
	end
	WC.Aim.Release("Panel")
	C_QuestLog.IsComplete = nil
	WC.Link.Run({ kind = "panel", sections = { { kind = "list", label = "In your log", entries = { { to = "quest:9002" } } } } })
	FOCUS_PANEL()
	local drawn = K.list.rows[1] and K.list.rows[1].icon
	assert(K.built.items[1].icon == WC.Style.QUEST.log and drawn and drawn.shown and drawn.atlas == WC.Style.QUEST.ready and drawn.desat
		and drawn.vertexColor[1] < 1 and drawn.vertexColor[1] == drawn.vertexColor[2],
		"a quest in the log: the hand-in mark greyed, got " .. tostring(drawn and drawn.atlas) .. " " .. tostring(drawn and drawn.desat))
	WC.Link.Run({ kind = "panel", sections = { { kind = "list", label = "Quests", entries = { { to = "quest:9003" } } } } })
	FOCUS_PANEL()
	drawn = K.list.rows[1].icon
	assert(drawn.atlas == WC.Style.QUEST.offered and not drawn.desat and drawn.vertexColor[1] == 1, "the next mark on that row drawn as it is")
	C_QuestLog.GetLogIndexForQuestID = nil
	assert(select(2, WC.QuestState(9002)) == "unavailable")
	-- a quest's name the game has not sent is the Compendium's (R16 brd-3: "Quest 3981" to the last
	-- frame while the Compendium named it), on a list's row and a plan's step alike
	local gameTitle = C_QuestLog.GetTitleForQuestID
	C_QuestLog.GetTitleForQuestID = function(id) if id ~= 3981 then return gameTitle(id) end end
	local named = WC.PanelBuild.Build({ sections = { { kind = "list", entries = { { to = "quest:3981" } } } } })
	local stepped = WC.PanelBuild.Build({ sections = { { kind = "plan", steps = { { to = "quest:3981" } } } } })
	C_QuestLog.GetTitleForQuestID = gameTitle
	assert(named.items[1].name == "Commander Gor'shak" and stepped.items[1].name == "Commander Gor'shak",
		"a quest named by the Compendium while the game has not sent it, got " .. tostring(named.items[1].name))
	-- a place is words or a map door, never raw coordinates (R16 brd-3: a map's giver rows read "5.8,
	-- 47.6"): a map's marks, a list's things and spots, a guide's button
	local placed = WC.PanelBuild.Build({ sections = {
		{ kind = "map", map = 1451, marks = { { to = "npc:15170" }, { x = 40, y = 60, label = "The camp" } } },
		{ kind = "list", entries = { { to = "npc:11735" }, { map = 1451, x = 50, y = 50 } } },
		{ kind = "actions", buttons = { { label = "Guide", guide = { to = "npc:11736" } } } },
	} })
	assert(#placed.items == 5, "every mark, entry and button a row")
	for _, it in ipairs(placed.items) do
		for _, words in ipairs({ it.name or "", it.detail or "", it.right or "" }) do
			assert(not words:find("%d+%.%d+, %d+%.%d+"), "a place said in coordinates: " .. words)
		end
	end
	-- the answer's order kept: a list's rows, then its facts below them, laid in a room among the rows
	WC.Link.Run({ kind = "panel", sections = {
		{ kind = "list", label = "Leads", entries = { { to = "item:8170" } } },
		{ kind = "facts", label = "Counts", rows = { { kind = "count", label = "Kills", n = 4 } } },
	} })
	FOCUS_PANEL()
	local laid = K.built.laid
	assert(laid and laid[1].dest.to == "item:8170" and laid[2].block and laid[2].block[1].text == "COUNTS",
		"a facts section after a list stands after its rows")
	assert(K.list.tops[2].y < K.list.tops[1].y and laid[2].room > 0, "the facts' room is below the rows, as tall as its lines")
	-- a row's icon is its own thing's: an item's picture and a quest's mark in one list, in the order given
	local mixed = WC.PanelBuild.Build({ sections = { { kind = "list", label = "Leads", entries = {
		{ to = "item:8170" }, { to = "quest:9003" },
	} } } })
	assert(mixed.items[1].icon ~= nil and not mixed.items[1].atlas and mixed.items[2].icon == WC.Style.QUEST.offered
		and mixed.items[2].atlas, "items and quests in one list each keep their own icon")
	-- values of things (of): each thing its row, a door in the order first named, carrying its values as
	-- cells under the label's titles (a column each label) and in words for when its run is no grid
	local of = WC.PanelBuild.Build({ sections = { { kind = "facts", label = "Drop Tables", rows = {
		{ kind = "count", label = "Kills", n = 4, of = "npc:9033" },
		{ kind = "count", label = "Kills", n = 2, of = "npc:9019" },
		{ kind = "none", label = "Pulls", of = "npc:9019" },
	} } } })
	local r1, r2 = of.items[1], of.items[2]
	assert(not of.tableLines and #of.lines == 0 and r1.dest.to == "npc:9033" and r2.dest.to == "npc:9019", "values of things are the things' rows")
	assert(r1.label.text == "DROP TABLES" and r1.label.cols[1] == "Kills" and r1.label.cols[2] == "Pulls", "a column each label")
	assert(r1.cells[1] == "4" and r1.cells[2] == nil and r2.cells[1] == "2" and r2.cells[2] == "None known"
		and r1.facts == "Kills 4, Pulls " .. WC.Style.UNKNOWN and r2.facts == "Kills 2, None known: pulls", "each row's own values, cells and words")
	-- a row states each meaning once (R14 hoj: "2 kills" and "Kills logged 2" on one row): a value whose
	-- metric the row already states is not said again; a value of another meaning joins it
	local meant = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Bosses", items = { "npc:9033", "npc:9019" }, metrics = { "kills" } },
		{ kind = "facts", label = "Their loot", rows = {
			{ kind = "count", label = "Kills logged", metric = "kills", n = 4, of = "npc:9033" },
			{ kind = "count", label = "Times it dropped", n = 0, of = "npc:9033" },
		} },
	} })
	assert(#meant.items == 2 and meant.items[1].detail == "Times it dropped 0",
		"the kills said once, the new meaning joining the row, got " .. tostring(meant.items[1].detail))
	-- an embedded page keeps its own labels, whatever the answer's sections are called
	local real = WC.Pages.Resolve
	WC.Pages.Resolve = function(address, o)
		if address == "instance:230" then
			return { items = { { kind = "door", key = "b1", name = "Lord Roccor", dest = WC.Row.To("encounter:228"), label = "BOSSES" },
				{ kind = "door", key = "b2", name = "Ring of Law", dest = WC.Row.To("encounter:230") } } }
		end
		return real(address, o)
	end
	local paged = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Bosses", items = { "npc:9033", "npc:9019" }, metrics = { "kills" } },
		{ kind = "page", to = "instance:230" },
	} })
	WC.Pages.Resolve = real
	local pageRow
	for _, it in ipairs(paged.items) do if WC.Row.Address(it) == "encounter:228" then pageRow = it end end
	assert(pageRow and pageRow.label == "BOSSES", "the embedded page's own label stays, got " .. tostring(pageRow and pageRow.label))
	-- each thing once among the answer's sections (R16 hoj-2: the Emperor a row of the compare, then his
	-- whole page embedded below with its own Location row): a whole page of a thing an earlier section
	-- lists is refused, the row being its door; a part of that page stays
	WC.Pages.Resolve = function(address, o)
		if address == "npc:9019" then
			local items = { { kind = "thing", key = "loc", name = "Location", right = "Blackrock Depths", label = "WHERE" } }
			if o and o.part then items = { { kind = "door", key = "d1", name = "Ironfoe", dest = WC.Row.To("item:11684"), label = "DROPS" } } end
			return { items = items }
		end
		return real(address, o)
	end
	local again = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "The two bosses", items = { "npc:9019", "npc:9033" }, metrics = { "kills" } },
		{ kind = "page", to = "npc:9019" },
	} })
	local parted = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "The two bosses", items = { "npc:9019", "npc:9033" }, metrics = { "kills" } },
		{ kind = "page", to = "npc:9019", part = "drops" },
	} })
	local alone = WC.PanelBuild.Build({ sections = { { kind = "page", to = "npc:9019" } } })
	WC.Pages.Resolve = real
	assert(#again.items == 2 and again.refused and again.refused[1].to == "npc:9019" and again.refused[1].section == 2,
		"a page of a thing listed above is refused, got " .. #again.items .. " rows")
	assert(#parted.items == 3 and parted.items[3].dest.to == "item:11684" and not parted.refused, "a part of its page stays")
	assert(#alone.items == 1 and alone.items[1].name == "Location", "a page the answer is stays whole")
	-- a section's weight on its rows: lead (the answer's own things) and aside (what it points to)
	local weighed = WC.PanelBuild.Build({ sections = {
		{ kind = "list", weight = "lead", entries = { { to = "npc:9019" } } },
		{ kind = "list", label = "See also", weight = "aside", entries = { { to = "quest:9002" }, { to = "item:8170" } } },
	} })
	assert(weighed.items[1].weight == "lead" and weighed.items[2].weight == "aside" and weighed.items[3].weight == "aside",
		"each row carries its section's weight")
	for _, it in ipairs(weighed.items) do
		if it.icon then assert(it.iconSize == (it.weight == "lead" and WC.Style.LEAD_ICON or WC.Style.ASIDE_ICON), "its icon sized by its weight") end
	end
	-- the lead weight is one place in a panel (R16 brd: every list weighted lead, so nothing stood out):
	-- the first section that asks it and has rows; a later one asking it is drawn ordinary
	local leads = WC.PanelBuild.Build({ sections = {
		{ kind = "page", to = "npc:404404", weight = "lead" },
		{ kind = "list", label = "In your log", weight = "lead", entries = { { to = "quest:9002" } } },
		{ kind = "list", label = "Kargath", weight = "lead", entries = { { to = "npc:9019" }, { to = "npc:9033" } } },
		{ kind = "facts", label = "Counts", weight = "lead", rows = { { kind = "count", label = "Kills", n = 4, of = "npc:11735" } } },
		{ kind = "list", label = "Locked", weight = "aside", entries = { { to = "item:8170" } } },
	} })
	local weights = {}
	for _, it in ipairs(leads.items) do weights[#weights + 1] = tostring(it.weight) end
	assert(table.concat(weights, ",") == "lead,nil,nil,nil,aside" and leads.led == 2,
		"one lead section, the first with rows; got " .. table.concat(weights, ","))
	assert(leads.items[2].iconSize ~= WC.Style.LEAD_ICON, "a later lead's rows at the ordinary size")
	-- the answer's lead: its own line, first, above every section (the player, 2026-12-11)
	local led = WC.PanelBuild.Build({ lead = "Nothing on record drops it.", sections = {
		{ kind = "list", label = "Pages", entries = { { to = "npc:9033" }, { to = "npc:9019" } } },
	} })
	assert(led.lines[1].kind == "lead" and led.lines[1].text == "Nothing on record drops it." and led.flow[1].lines[1] == led.lines[1],
		"the lead is the panel's first part")
	-- a thing and values of it in one facts section, no label given (R13 hoj): one row, no made-up heading
	local self = WC.PanelBuild.Build({ sections = { { kind = "facts", rows = {
		{ kind = "thing", to = "item:8170" }, { kind = "none", label = "Recorded drop source", of = "item:8170" },
	} } } })
	assert(#self.items == 1 and self.items[1].dest.to == "item:8170" and self.items[1].cells[1] == "None known"
		and self.items[1].label.text == "" and self.items[1].label.cols[1] == "Recorded drop source",
		"one row for the thing, carrying its value; no heading the answer did not give, only its value's title")
	-- a thing a compare lists and a facts section gives values of: one row, the facts' words under its name
	local both = WC.PanelBuild.Build({ sections = {
		{ kind = "compare", label = "Bosses", items = { "npc:9033", "npc:9019" }, metrics = { "kills" } },
		{ kind = "facts", label = "Drop Tables", rows = { { kind = "count", label = "Pulls", n = 1, of = "npc:9033" } } },
	} })
	assert(#both.items == 2 and both.items[1].detail == "Pulls 1", "the later section's values go under the first row, got " .. tostring(both.items[1].detail))
end

-- 9. Fix 2: price and scan age shown once per panel (owned by market section; live & facts skip repeats)
do
	local mk = WC.Use("market")
	local origLines = mk.lines
	mk.lines = function(id, house)
		local m = mk.item(id, house)
		return {
			{ kind = "head", text = (m.house .. " MARKET"):upper(), value = WC.Style.Ago(m.taken) },
			{ text = "Floor", value = WC.Style.Money(m.floor) },
			{ text = "Listed", value = WC.Style.Count(m.listed) },
		}
	end
	local floorMoney = WC.Style.Money(1464)
	local scanAgo = WC.Style.Ago(NOW - 900)
	local function countValue(lines, needle)
		local n = 0
		for _, l in ipairs(lines) do
			if l.value and tostring(l.value):find(needle, 1, true) then n = n + 1 end
		end
		return n
	end
	local chart = { kind = "chart", item = 8170, line = 101 }
	local page = { kind = "page", to = "chart:8170:Horde" }
	for _, sections in ipairs({ { chart, page }, { page, chart }, { page, page }, { chart, chart } }) do
		local built = WC.PanelBuild.Build({ sections = sections })
		assert(countValue(built.lines, floorMoney) == 1, "one floor across chart and linked pages")
		assert(built.chart.line == (sections[1] == chart and 101 or 1653), "first chart keeps its terms")
	end
	local linkedView = WC.PanelBuild.Build({ views = { { to = page.to, sections = { page, chart } } } })
	assert(countValue(linkedView.lines, floorMoney) == 1 and linkedView.chart.line == 1653)
	assert(#WC.PanelBuild.Build({ sections = { chart, page } }).items > 0, "linked page keeps its item door")

	-- live + facts BEFORE chart (like round-R3-earth) AND chart BEFORE live (like round-R3-runecloth)
	for _, order in ipairs({ "live_first", "chart_first" }) do
		local liveSec = { kind = "live", label = "Now", values = {
			{ kind = "bag_count", id = 8170, label = "Bags" },
			{ kind = "price", id = 8170, house = "Horde", label = "AH floor" },
			{ kind = "scan_age", house = "Horde", label = "Scan age" },
		} }
		local factsSec = { kind = "facts", label = "Horde AH", rows = {
			{ kind = "money", label = "Main wall (474)", copper = 1653 },
			{ kind = "date", label = "Bank last read", at = NOW - 86400 },
		} }
		local chartSec = { kind = "chart", item = 8170, house = "Horde", span = "7d" }
		local secs = order == "live_first" and { liveSec, factsSec, chartSec } or { chartSec, liveSec, factsSec }
		local built = WC.PanelBuild.Build({ sections = secs })
		assert(countValue(built.lines, floorMoney) == 1, order .. ": floor price must appear once, got " .. countValue(built.lines, floorMoney))
		assert(countValue(built.lines, scanAgo) == 1, order .. ": scan age must appear once, got " .. countValue(built.lines, scanAgo))
		local labels = {}
		for _, l in ipairs(built.lines) do if l.text then labels[l.text] = l.value or true end end
		assert(labels["Bags"] == "11", "live keeps non-market readings")
		assert(labels["Main wall (474)"] == WC.Style.Money(1653), "facts keeps non-floor prices")
		assert(labels["Bank last read"] ~= nil, "facts keeps unrelated dates")
		assert(not labels["AH floor"] and not labels["Scan age"], "the market section owns the price and scan age live asked for")
	end
	-- live section with ONLY market-owned items emits no orphan heading
	local onlyMarket = WC.PanelBuild.Build({ sections = {
		{ kind = "live", label = "Market Now", values = {
			{ kind = "price", id = 8170, house = "Horde" },
			{ kind = "scan_age", house = "Horde" },
		} },
		{ kind = "chart", item = 8170, house = "Horde" },
	} })
	for _, l in ipairs(onlyMarket.lines) do
		assert(l.text ~= "MARKET NOW", "empty live section must not leave an orphan heading")
	end
	-- live section with a DIFFERENT item keeps that item's price, still skips repeated house scan age
	local otherItem = WC.PanelBuild.Build({ sections = {
		{ kind = "chart", item = 8170, house = "Horde" },
		{ kind = "live", label = "Also", values = { { kind = "price", id = 14047, house = "Horde" } } },
	} })
	assert(countValue(otherItem.lines, WC.Style.Money(950)) == 1, "live keeps price for item not in market section")
	assert(countValue(otherItem.lines, scanAgo) == 1, "same house scan age still shown once")
	local prices = WC.PanelBuild.Build({ sections = { { kind = "live", values = {
		{ kind = "price", id = 8170 }, { kind = "price", id = 14047, label = "Read" },
	} } } })
	assert(countValue(prices.lines, scanAgo) == 1, "one house scan time")
	local floor = prices.lines[4]
	assert(floor and floor.text == "Read" and floor.value == WC.Style.Money(950), "Read is the second price's label")
	mk.lines = origLines
end

-- 10. Fix 4: long words break onto the next line inside narrow table columns; no cell text cut
do
	WRAPS = true
	local host = CreateFrame("Frame")
	host:SetSize(180, 400)
	local tbl = {
		cols = { { title = "Kills recorded" }, { title = "Hand of Justice seen" } },
		striped = true, wrap = true,
		{ kind = "head", text = "DROP TABLES KILLS", cols = true },
		{ text = "General Angerforge", icon = 134256, cells = { "4", "0" } },
		{ text = "Emperor Dagran Thaurissan,", icon = 134256, cells = { "2", "UnbrokenLongCellValue" } },
		{ text = "Superlongitemnamewithnospaces", icon = 134256, cells = { "1", "None known" } },
	}
	local view = WC.Lines(host)
	local bottom = view:Lay(tbl, 180, 0)
	local shown = {}
	for _, r in ipairs(REGIONS) do
		if r.parent == host and r.shown and r.text and r.text ~= "" then
			shown[#shown + 1] = r
		end
	end
	assert(#shown >= 10, "expected header, column titles, names and cells to be drawn")
	local found = {}
	for _, fs in ipairs(shown) do
		local t = fs.text
		assert(not t:find("…", 1, true) and not t:find("...", 1, true), "no cell text may end in ellipsis: " .. t)
		if (fs.w or 0) > 0 then
			for word in t:gmatch("%S+") do
				assert(#word * 6 <= fs.w, ("word '%s' (%dpx) exceeds column width %dpx"):format(word, #word * 6, fs.w))
			end
			assert(fs.wraps, "table cell/name FontString must wrap")
		end
		local joined = t:gsub("\n", "")
		found[joined] = fs
	end
	assert(found["General Angerforge"] and found["General Angerforge"].text:find("\n", 1, true),
		"General Angerforge must break onto multiple lines inside narrow column without losing characters")
	assert(found["Emperor Dagran Thaurissan,"] and found["Emperor Dagran Thaurissan,"].text:find("\n", 1, true),
		"Thaurissan, must break inside column without cutting characters")
	assert(found["Superlongitemnamewithnospaces"] and found["Superlongitemnamewithnospaces"].text:find("\n", 1, true),
		"unbroken item name with no spaces must break across lines inside column")
	assert(found["UnbrokenLongCellValue"] and found["UnbrokenLongCellValue"].text:find("\n", 1, true),
		"long unbroken cell value must break inside its column")
	-- Rows must not overlap vertically after multi-line wrapping
	local r1, r2, r3 = found["General Angerforge"], found["Emperor Dagran Thaurissan,"], found["Superlongitemnamewithnospaces"]
	local y1, y2, y3 = r1.points[1][5], r2.points[1][5], r3.points[1][5]
	assert(y2 <= y1 - r1:GetStringHeight(), "row 2 must sit below wrapped row 1")
	assert(y3 <= y2 - r2:GetStringHeight(), "row 3 must sit below wrapped row 2")
	assert(bottom <= y3 - r3:GetStringHeight(), "table bottom must clear wrapped row 3")
	local value = "ABCDEFGHIJKLMNOPQRST"
	view:Lay({ wrap = true, cols = { { title = "" } }, { text = "I", icon = 134256, cells = { value } } }, 190, 0)
	local fits
	for _, fs in ipairs(REGIONS) do
		if fs.parent == host and fs.shown and fs.text == value then fits = fs end
	end
	assert(fits and fits:GetWidth() >= fits:GetStringWidth(), "a value that fits beside the icon and short name stays on one line")
	-- R8 hoj's Evidence: three value columns whose titles wrap, and the longest words of every column fit
	-- side by side, so no word breaks ("Angerfor ge", "Thaurissa n")
	view:Lay({ cols = { { title = "Drop Tables kills" }, { title = "Hand of Justice seen" }, { title = "Your kills" } },
		striped = true, wrap = true,
		{ kind = "head", text = "EVIDENCE", cols = true },
		{ text = "General Angerforge", icon = 134256, cells = { "4", "0", "0" } },
		{ text = "Emperor Dagran Thaurissan", icon = 134256, cells = { "2", "0", "0" } },
	}, 300, 0)
	local words = {}
	for _, fs in ipairs(REGIONS) do
		if fs.parent == host and fs.shown and fs.text then
			for word in fs.text:gmatch("%S+") do words[word] = true end
		end
	end
	for _, whole in ipairs({ "General", "Angerforge", "Emperor", "Dagran", "Thaurissan", "Tables", "Justice", "kills" }) do
		assert(words[whole], "a word that fits its column is never broken: " .. whole)
	end
	view:Hide()
	WRAPS = false
end
return "ok"
"""

# every list the panel draws, held as each is laid and viewed (luagame.rows): its rows each their own
# identity, one of them lit
EVERY_LIST = r"""
ROW_PROBLEMS = {}
local List = WC.Style.List
WC.Style.List = function(...)
	local list = List(...)
	for _, name in ipairs({ "Lay", "View" }) do
		local was = list[name]
		list[name] = function(self, ...)
			local out = was(self, ...)
			local bad = ROWS_LIST(self, "the panel's " .. name)
			if bad then ROW_PROBLEMS[#ROW_PROBLEMS + 1] = bad end
			return out
		end
	end
	return list
end
"""


def panel_runtime():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(GAME)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    lua.execute("function WC.InCombat() return InCombatLockdown and InCombatLockdown() == true or false end")
    for name in ("ChildFrame", "CombatOff"):
        m = re.search(r"(?ms)^(\s*)function WC\.%s\(.*?^\1end$" % name, engine)
        if not m:
            sys.exit(f"WC.{name} not found in Engine.lua")
        lua.execute(m.group(0))
    capabilities = engine[engine.index("local providers = kept"):engine.index("-- An addon's own saved table")]
    lua.execute("local kept = function() return {} end\n" + capabilities)
    lua.execute(SETUP)
    # Core's gate (WC.Press, WC.Pressing), as ToolPage.lua takes it at its load
    luagame.gate(lua)
    for path in (
        os.path.join(CORE, "Providers", "Pins.lua"),
        os.path.join(CORE, "Aim.lua"),
        os.path.join(CORE, "Background.lua"),
        os.path.join(CORE, "Style.lua"),
        os.path.join(ROOT, "addon", "WowCompanion_Nav", "Arrow.lua"),
        os.path.join(CORE, "ScrollBar.lua"),
        os.path.join(CORE, "Chart.lua"),
        os.path.join(CORE, "Lines.lua"),
        os.path.join(CORE, "MapView.lua"),
        os.path.join(CORE, "ItemNames.lua"),
        os.path.join(CORE, "LiveValue.lua"),
        os.path.join(CORE, "Nav.lua"),
        os.path.join(CORE, "ToolPage.lua"),
        os.path.join(CORE, "ToolMouse.lua"),
        os.path.join(CORE, "Pages.lua"),
        os.path.join(ERRANDS, "ErrandsRoute.lua"),
        os.path.join(ERRANDS, "ErrandsPages.lua"),
        os.path.join(BAGS, "AuctionBuy.lua"),
        os.path.join(BAGS, "AuctionCounter.lua"),
        os.path.join(BAGS, "MailPlaces.lua"),
        os.path.join(BAGS, "CounterPages.lua"),
        os.path.join(AGENT, "WindowKeys.lua"),
        os.path.join(AGENT, "PanelBuild.lua"),
        os.path.join(CORE, "Motion.lua"),
        os.path.join(AGENT, "Panel.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
        if path.endswith("Style.lua"):
            luagame.rows(lua)
            lua.execute(EVERY_LIST)
    lua.execute(REGISTER_STUB_COMPENDIUM)
    return lua


ERRANDS_PANEL = r"""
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
WC.Link.Run({ kind = "panel", title = "Penny tonight", sections = { { kind = "list", label = "Errands", entries = entries } } })
local K = WC.Kept("Agent/Panel")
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
		assert(row.dest.to == target and not (row.action and row.action.macro), "macro replaced an addressed row")
		if target == "errand:1" then assert(row.name == LIST[1].text and row.e == LIST[1]) end
	end
end
-- Choosing a buy in the panel starts its quote. Redrawing that selection shares the read.
do
	local reads, open = {}, WC.Market.Open
	WC.Market.Open = function() return "Horde" end
	WC.Trade.LookItem = function(id) reads[#reads + 1] = id end
	WC.Trade.CanCancel = function() return false, "Reading" end
	WC.Trade.Cancelling = function() end
	WC.Link.Run({ kind = "panel", title = "Buy", sections = {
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
"""


CROSS_STATES = r"""
-- Every state of the panel: the legend's cross is the act cross performs. Cross is pressed as the game
-- presses it (the window's secure cross button, its down and up edges, its macro run on the up edge).
local E = WC.Errands
local K = WC.Kept("Agent/Panel")
local problems = {}
local function bad(fmt, ...) problems[#problems + 1] = fmt:format(...) end
local function crossWords()
	for _, p in ipairs(WC.Window.KeyPrompts(WINDOW)) do
		if p[1] == "PAD1" then return p[2], p.cant end
	end
end
local function press()
	WCWinCross:Click("LeftButton", true)
	WCWinCross:Click("LeftButton", false)
end
local function where()
	return ("%s|%s|%s"):format(tostring(WC.Panel.Focused()), tostring(K.nav and K.nav:Depth()), tostring(K.built and K.built.address))
end

-- closed: no cross, and cross does nothing
WC.Panel.Close()
if crossWords() then bad("closed: cross says %s", crossWords()) end
press()
if WC.Panel.IsOpen() then bad("closed: cross opened the panel") end

LIST = {
	{ id = 1, text = "Cancel both Light Feather lots", place = { nearest = "auction" }, added = 0,
		done = { cancelled = { item = 17056, auctions = { 11 }, got = {} } } },
	{ id = 2, text = "Collect the 400 Light Feathers", place = { nearest = "mailbox" }, added = 0,
		done = { have = { item = 17056, count = 400, mail = "auction" } } },
	{ id = 3, text = "Post them", needs = { 1 }, place = { nearest = "auction" }, added = 0,
		done = { posted = { item = 17056, count = 4, each = 196, length = 2 } } },
}
E.List = function() return LIST end
E.Get = function(id) for _, e in ipairs(LIST) do if e.id == id then return e end end end
E.Pressing = function(e) PRESSING = e.id end
WC.Mail.Open = function() return true end
WC.Mail.CanCollect = function() return true end
WC.Mail.House = function() end
WC.Mail.Collect = function(pick)
	assert(WC.Pressing() and pick == WC.Mail.House)
	COLLECTED = COLLECTED + 1
end
WC.Link.Run({ kind = "panel", title = "Penny tonight", sections = {
	{ kind = "list", label = "Errands", entries = { { to = "errand:1" }, { to = "errand:2" }, { to = "errand:3" },
		{ to = "item:8170", label = "Rugged Leather" }, { label = "Wave", macro = "/run WAVED = (WAVED or 0) + 1" } } } } })

-- open, Chat focused: Cross is FREE on Chat (no Cross-to-enter; L2/R2 focuses Panel)
FOCUS_LOG()
local words = crossWords()
if words ~= nil then bad("at Chat: cross says %s (must be free; L2/R2 focuses panel)", tostring(words)) end
press()
if WC.Panel.Focused() then bad("at Chat: cross moved focus into panel") end
FOCUS_PANEL()
if not WC.Panel.Focused() or K.nav:Depth() ~= 1 then bad("focusing panel did %s", where()) end

local function on(i)
	K.chosen = WC.Style.Ident(K.built.items, i)
	FOCUS_PANEL()
	return K.built.items[i]
end
-- a thing whose verb cannot act here (a cancel away from the house), as a tool page's: cross is its way in,
-- its page, and says so; its verb greyed at the page's foot
local it = on(1)
local w, cant = crossWords()
if not (w == "Cancel both Light Feather lots" and not cant) then bad("a greyed verb: cross says %s (cant %s)", tostring(w), tostring(cant)) end
press()
if not (K.nav:Depth() == 2 and K.built.address == "errand:1") then bad("a greyed verb: cross did %s", where()) end
select(2, WC.Panel.Page()).circle()
local before = where()

-- a thing whose verb acts (a collect at the open mailbox): cross says its verb and presses it, its errand named
it = on(2)
w = crossWords()
if w ~= "Collect auction mail" then bad("a verb: cross says %s", tostring(w)) end
COLLECTED, PRESSING = 0, nil
press()
if COLLECTED ~= 1 or where() ~= before then bad("a verb: cross did %s, collected %s, pressing %s", where(), tostring(COLLECTED), tostring(PRESSING)) end

-- a thing with no verb now (after another errand): cross says its name and opens its page
it = on(3)
w = crossWords()
if w ~= "Post them" then bad("a waiting thing: cross says %s", tostring(w)) end
press()
if not (K.nav:Depth() == 2 and K.built.address == "errand:3") then bad("a waiting thing: cross did %s", where()) end
WC.Panel.Page()
select(2, WC.Panel.Page()).circle()

-- a door: cross says where it goes and goes there
it = on(4)
w = crossWords()
if w ~= it.name then bad("a door: cross says %s, the door is %s", tostring(w), tostring(it.name)) end
press()
if not (K.nav:Depth() == 2 and K.built.address == "item:8170") then bad("a door: cross did %s", where()) end
select(2, WC.Panel.Page()).circle()

-- a command: cross says it and runs its macro
it = on(5)
w = crossWords()
if w ~= "Wave" then bad("a command: cross says %s", tostring(w)) end
WAVED = 0
press()
if WAVED ~= 1 then bad("a command: cross ran its macro %s times", tostring(WAVED)) end

-- a secure act (a cancel's press at the house, as Errands.lua's state gives it there): cross says it, and it
-- runs inside the player's press on the up edge
local ran, PRESS
local state = E.State
E.State = function(e)
	if e.id == 1 and PRESS then
		return { need = "Do", words = "4 × 1s 96c", tone = "gold", verb = PRESS.words, press = PRESS, count = "0/1", facts = {} }
	end
	return state(e)
end
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = WC.Pressing() end }
on(1)
w = crossWords()
if w ~= "Cancel 4 for 12c" then bad("a secure act: cross says %s", tostring(w)) end
press()
if ran ~= true then bad("a secure act: ran %s, not inside the player's press", tostring(ran)) end
-- held: a tap does nothing, a hold acts on release
PRESS = { words = "Cancel 4 for 12c", secure = true, hold = WC.HOLD, fn = function() ran = "held" end }
on(1)
ran = nil
press()
if ran then bad("a hold: a tap acted") end
WCWinCross:Click("LeftButton", true)
NOW = NOW + 1
WCWinCross:Click("LeftButton", false)
if ran ~= "held" then bad("a hold: held past its time, nothing ran") end

-- with the mouse, a thing's secure act is its verb at the panel's foot, clicked through its secure surface,
-- run inside the player's press
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = WC.Pressing() end }
MOUSE = true
WC.Panel.OnChoose(K.built.items[1])
local found
for _, b in ipairs(K.ui.dockButtons) do
	if b:IsShown() and b.action and b.action.label == "Cancel 4 for 12c" then found = b end
end
if not (found and found.surface) then bad("the mouse: no secure surface over the verb")
else
	ran = nil
	found.surface:Position() -- a frame passes: the surface stands over its verb
	for _, h in ipairs(found.surface.hooks.OnMouseDown or {}) do h(found.surface, "LeftButton") end
	found.surface:Click("LeftButton", false)
	if ran ~= true then bad("the mouse: the verb ran %s, not inside the player's press", tostring(ran)) end
	PRESS = { words = "Free act", fn = function() ran = "free" end }
	WC.Panel.OnChoose(K.built.items[1])
	assert(found:IsEnabled() and found:GetText() == "Free act" and not found.surface:IsShown())
	found:Click("LeftButton", false)
	assert(ran == "free", "the reused dock button must run its ordinary action")
end
MOUSE = false

-- the tool pages' terms, on the panel as on them (test_errands_row_input, test_counter_buy_mouse):
-- terms changed between cross's down and up: nothing runs
PRESS = { words = "Cancel 4 for 12c", secure = true, expect = "a", fn = function() ran = "stale" end }
on(1)
ran = nil
WCWinCross:Click("LeftButton", true)
PRESS = { words = "Cancel 4 for 13c", secure = true, expect = "b", fn = function() ran = "stale" end }
WCWinCross:Click("LeftButton", false)
if ran then bad("terms changed under cross: the press ran") end
-- with the mouse, terms changed between the press and its release: nothing runs
PRESS = { words = "Cancel 4 for 12c", secure = true, expect = "a", fn = function() ran = "stale" end }
MOUSE = true
WC.Panel.OnChoose(K.built.items[1])
found = nil
for _, b in ipairs(K.ui.dockButtons) do
	if b:IsShown() and b.action and b.action.label == "Cancel 4 for 12c" then found = b end
end
if not (found and found.surface) then bad("the mouse: no secure surface over the verb (stale)")
else
	ran = nil
	found.surface:Position()
	for _, h in ipairs(found.surface.hooks.OnMouseDown or {}) do h(found.surface, "LeftButton") end
	PRESS = { words = "Cancel 4 for 13c", secure = true, expect = "b", fn = function() ran = "stale" end }
	found.surface:Click("LeftButton", false)
	if ran then bad("the mouse: terms changed under the click, the press ran") end
end
MOUSE = false
-- in a fight: a secure press is refused where it acts; cross arms nothing
PRESS = { words = "Cancel 4 for 12c", secure = true, fn = function() ran = "fight" end }
on(1)
COMBAT, ran = true, nil
if select(2, WC.Panel.Page()).crossDown() ~= nil then bad("a fight: cross armed a secure press") end
select(2, WC.Panel.Page()).crossUp()
if ran then bad("a fight: a secure press ran") end
COMBAT = false
E.State = state
return table.concat(problems, "\n")
"""


def test_errands_in_panel():
    """An errand in the panel is the Errands tab's row: its name and ring, its state, nothing joined with
    ' · ', nothing overflowing; and every state of the panel says the act cross performs."""
    lua = panel_runtime()
    luagame.errands_offers(lua)
    out = lua.execute(ERRANDS_PANEL)
    assert out == "", "errands in the panel:\n" + out
    out = lua.execute(CROSS_STATES)
    assert out == "", "the panel's cross:\n" + out


def test_zone_page_without_claims():
    """Fix 3: a zone page draws within 5 frames with claims not loaded, marks loading, then fills in."""
    lua, _ = harness_compendium.setup(71309, plant=True, claims=True)
    for path in (
        os.path.join(CORE, "Pages.lua"),
        os.path.join(ROOT, "addon", "Harvest_Checklist", "Provide.lua"),
    ):
        lua.execute(open(path, encoding="utf-8-sig").read())
    out = lua.execute(r"""
        local c, fx = HarvestChecklist, HarvestChecklist.BookIndex
        local owner = {}
        local function tick(n)
            for _ = 1, n do
                for _, f in ipairs(FRAMES) do
                    if f.scripts.OnUpdate then f.scripts.OnUpdate(f, 0.6) end
                end
                local due = TIMERS; TIMERS = {}
                for _, fn in ipairs(due) do fn() end
            end
        end
        local function hasLoading(lines)
            for _, l in ipairs(lines or {}) do
                if l.loading then return l.loading end
            end
        end
        -- Pause global claimWork so EG Link / Drop Tables claims are NOT loaded
        local origClaim = c.BookStore.claimWork
        c.BookStore.claimWork = function() return false end

        -- Frame 0 (before even C.Ready() and with claims not loaded): zone draws ready parts at once
        local z0 = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
        assert(z0 and #z0.items > 0, "zone page draws ready items on frame 0 before claims load")
        assert(z0.map and z0.map.loading and hasLoading(z0.lines), "still-loading parts are marked as loading")
        assert(z0.hasLive, "zone page stays live so arriving records fill in")

        -- Finish local journal read (C.Ready()) while claims remain paused (not loaded)
        for _ = 1, 400 do if c.Ready() then break end tick(1) end
        assert(c.Ready() and not fx.claimsDone, "journal ready while claims are still not loaded")

        -- Zone page draws its ready parts within 5 frames with claims not loaded
        local z, drawnFrame
        for frame = 0, 5 do
            z = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
            if z and #z.items > 0 and z.map and z.map.loading then drawnFrame = frame; break end
            tick(1)
        end
        assert(not fx.claimsDone, "claims must still be unloaded")
        assert(drawnFrame ~= nil and drawnFrame <= 5, "zone page must draw within 5 frames without claims")
        assert(#z.items > 0, "zone page has ready items without claims")
        local load = hasLoading(z.lines)
        assert(load and load.words == "Checking map coverage", "pending claims shown via existing loading state")
        assert(z.map and z.map.loading and z.map.loading.words == "Checking map coverage")
        assert(z.hasLive, "zone page remains live while claims arrive")
        local function holds(previous, current)
            for i, row in ipairs(previous.items) do
                assert(current.items[i] and current.items[i].key == row.key,
                    ("zone row %s lost position %d to %s"):format(row.key, i, current.items[i] and current.items[i].key or "nothing"))
            end
        end
        holds(z0, z)
        local countBefore = #z.items

        -- Unpause claims and let them arrive: zone fills in and clears loading state
        c.BookStore.claimWork = origClaim
        c.BookStore.wake()
        for _ = 1, 400 do
            if fx.claimsDone then break end
            tick(1)
        end
        assert(fx.claimsDone, "claims should finish once unpaused")
        local zDone
        for _ = 1, 200 do
            zDone = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
            if not zDone.waiting and not zDone.hasLive then break end
            tick(1)
        end
        assert(zDone and not zDone.waiting and not zDone.hasLive, "zone settles completely once claims finish")
        assert(not hasLoading(zDone.lines) and not (zDone.map and zDone.map.loading), "loading state clears once claims arrive")
        assert(#zDone.items > countBefore, ("arriving claims must fill into the zone page (%d -> %d)"):format(countBefore, #zDone.items))
        holds(z, zDone)
        return "ok"
    """)
    assert out == "ok", f"unexpected zone test result: {out}"


def test_documented_panel_presses():
    for name in ("ui-style.md", "proposals/agent-panel.md"):
        with open(os.path.join(ROOT, "docs", name), encoding="utf-8") as guide:
            assert "WCPanelPress" not in guide.read(), f"{name} directs players to a retired button"


def test_documented_inventory():
    with open(os.path.join(ROOT, "docs/ui-style.md"), encoding="utf-8") as guide:
        row = next(line for line in guide if line.lstrip().startswith("- **Holdings"))
        assert "each nonzero count on its own row" in row and "one line" not in row.lower()
    with open(os.path.join(ROOT, "agent/rules.md"), encoding="utf-8") as guide:
        for paragraph in guide.read().lower().split("\n\n"):
            if "`inventory`" in paragraph or "holdings" in paragraph:
                assert "one line" not in paragraph, "agent guidance promises a single line for multiple holdings"


def test_uncached_icons():
    lua = panel_runtime()
    for path in ("WowCompanion_Items/Items.lua", "WowCompanion_Items/Data.lua", "Harvest_Checklist/Game.lua"):
        with open(os.path.join(ROOT, "addon", path), encoding="utf-8") as source:
            lua.execute(source.read())
    lua.execute("""
        local asks = 0
        C_Item.IsItemDataCachedByID = function() return false end
        C_Item.RequestLoadItemDataByID = function() asks = asks + 1 end
        C_Item.GetItemIconByID = function() return nil end
        for id, icon in pairs({[12335]=134116, [12336]=134095, [12337]=134084}) do
            assert(WC.ItemName(id):find("Gemstone", 1, true))
            assert(HarvestChecklist.Game.ItemIcon(id) == icon)
            local to = "item:" .. id
            local page = WC.PanelBuild.Build({sections={{kind="plan",steps={{to=to}}}}})
            assert(page.items[1].icon == icon and not page.items[1].atlas)
            page = WC.PanelBuild.Build({sections={{kind="list",entries={{to=to}}}}})
            assert(page.items[1].icon == icon)
        end
        assert(asks == 0)
        WowCompanionItems.Get = function() return "Name alone" end
        assert(WC.ItemName(12335) == "Name alone" and asks == 0)
        assert(not WC.ItemIcon(12335) and not HarvestChecklist.Game.ItemIcon(12335) and asks == 1)
        C_Item.GetItemIconByID = function() return 123 end
        assert(WC.ItemIcon(12335) == 123)
        C_Item.GetItemIconByID = function() return SECRET end
        assert(not WC.ItemIcon(12335) and asks == 1)
    """)


def main():
    test_uncached_icons()
    test_documented_panel_presses()
    lua = panel_runtime()
    with open(os.path.join(ROOT, "tools", "panel_contract.txt"), encoding="utf-8") as fixture:
        page = lua.eval("WC.PanelBuild.Build(" + fixture.read() + ")")
        assert len(page["items"]) == 2
        assert page["items"][1].dest.to == "npc:11735" and page["items"][2].dest.to == "item:8170"
    for mouse in ("false", "true"):
        drafts = panel_runtime()
        with open(os.path.join(AGENT, "JobsModel.lua"), encoding="utf-8") as model:
            drafts.execute(model.read())
        drafts.execute("MOUSE="+mouse+"\n"+DRAFTS)
    out = lua.execute(TESTS)
    assert out == "ok", f"unexpected result: {out}"
    test_errands_in_panel()
    test_zone_page_without_claims()
    test_documented_inventory()
    print("test_agent_panel: all assertions passed")


if __name__ == "__main__":
    main()
