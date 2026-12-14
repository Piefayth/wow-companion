"""Window, transcript and panel fixtures."""
import os
from pathlib import Path

import luagame
from harness_counter import GAME as COUNTER

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
CORE = os.path.join(ROOT, "addon", "WowCompanion")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")
LINK = os.path.join(ROOT, "addon", "WowCompanion_Link")
BAGS = os.path.join(ROOT, "addon", "WowCompanion_Bags")
ERRANDS = os.path.join(ROOT, "addon", "WowCompanion_Errands")

GAME = r"""
DRAWING, MADE = false, 0
InCombatLockdown = function() return false end
function stepMotion(dt)
    local pieces=math.max(1,math.ceil(dt/.05))
    for i=1,pieces do WC.Motion.Step(dt/pieces) end
end
C_Spell = { GetSpellTexture = function() return 136096 end }
C_Item = { IsItemDataCachedByID = function() return true end, GetItemIconByID = function() return 135349 end, GetItemQualityByID = function() return 4 end,
	GetItemQualityColor = function() return 0.64, 0.21, 0.93 end }
date, time = os.date, os.time
GetPhysicalScreenSize = function() return 3840, 2160 end
IsShiftKeyDown = function() return false end
CreateColor = function() return {} end
hooksecurefunc = function() end
WC = {
	Perf = { Wrap = function(_,fn) return fn end },
	Module = function() return { On = function() end } end,
	HasAtlas = function() end, Mouse = function() return false end,
	MarkFocusable = function() end, MarkIgnored = function() end, RereadCursor = function() end,
	Companion = { LOG_KEEP = 300 },
}
"""


VIEWPORT = r"""
-- Read widget anchors after each synchronous publication and each driver tick.
-- The stand-ins store the last SetPoint, including the divider's RIGHT anchor.
function watchViewport(t)
    local s, sc = t.scroll, t.scroller
    local function near(a,b,what)
        assert(math.abs(a-b)<1e-6, ("%s: %.8f vs %.8f"):format(what,a,b))
    end
    local function check()
        local y,view=s:GetVerticalScroll(),s:GetHeight()
        local h=t.height+(t.extra or 0)
        local occupied=#t.rows>0 or (t.extra or 0)>0 or (t.pending or 0)>0
        local doc=occupied and h+WC.Transcript.HALF_GAP or h
        near(t.content:GetHeight(),doc,"scroll child")
        assert(sc:Slack()==0)
        assert(t.seam.parent==s,"seam must not overhang scroll child")
        local gap=view-(occupied and doc or 0)
        assert(t.inlay:IsShown()==(gap>0),"inlay beyond free space")
        assert(t.seam:IsShown()==(occupied and gap>=t.seam:GetHeight()/2))
        assert(t.shade:IsShown()==t.seam:IsShown())
        if doc>=view then
            assert(not t.inlay:IsShown() and not t.seam:IsShown() and not t.shade:IsShown())
        end
        local bottom=math.max(0,doc-view)
        if sc:Mode()=="bottom" and sc.gap:Settled() then
            near(y,math.min(bottom,s:GetVerticalScrollRange()),"bottom pin")
        end
        assert(y<=bottom+1e-6,"scroll below document")
        local edge=-y
        for _,row in ipairs(t.rows) do
            local band=row.turn
            if band then
                local a=band.point
                assert(a[2]==t.content and a[3]:find("TOP"))
                local top=-y-a[5]
                if band:IsShown() then
                    near(top,edge,"turn join")
                    local rule=row.divider
                    assert(rule:IsShown()==(top> -y))
                    if rule:IsShown() then
                        assert(rule.point[2]==band and rule.point[3]:find("TOP"))
                        near(top-rule.point[5],edge,"divider")
                    end
                    edge=top+band:GetHeight()
                else
                    assert(top>=t.height+WC.Transcript.HALF_GAP-y and not row.divider:IsShown())
                end
            end
        end
        if (t.extra or 0)>0 then
            local ghosts=t.jobsGhosts
            local foot=ghosts.foot
            assert(foot:IsShown() and foot.point[2]==t.content)
            near(-y-foot.point[5],edge,"pending join")
            assert(ghosts.band:IsShown() and ghosts.band.allPoints==foot)
            edge=edge+foot:GetHeight()
        end
        if #t.rows>0 or (t.extra or 0)>0 then
            assert(edge>=h-y-1e-6,"last backing ended before the document")
            if h>=view then assert(edge>=view-1e-6,"exposed viewport bottom") end
        end
    end
    local fit,step=t.FitContent,WC.Motion.Step
    function t:FitContent()
        fit(self)
        check()
    end
    function WC.Motion.Step(dt)
        step(dt)
        check()
    end
    return check
end
"""


def window(extra=()):
    lua = luagame.ui()
    lua.execute(GAME)
    lua.execute(VIEWPORT)
    lua.execute("""
        local module = WC.Module
        WC.Module = function(name, ...)
            if name ~= "ActivityDetails" then return module(name, ...) end
            return { On = function(_, event, fn)
                assert(event == "COMBAT_CHANGED")
                detailsCombat = fn
            end }
        end
    """)
    luagame.gate(lua)
    luagame.engine(lua, "ChildFrame")
    for path in (os.path.join(CORE, "ItemNames.lua"), os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Row.lua"), os.path.join(CORE, "Motion.lua"),
                 os.path.join(AGENT, "Transcript.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    for chunk in extra:
        lua.execute(chunk)
    return lua


SETUP = r"""
DRAWING = false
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
    lua = luagame.ui()
    lua.execute(COUNTER)
    luagame.engine(lua, "ChildFrame")
    engine = luagame.ENGINE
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
        os.path.join(CORE, "Motion.lua"),
        os.path.join(AGENT, "WindowKeys.lua"),
        os.path.join(AGENT, "PanelBuild.lua"),
        os.path.join(AGENT, "Panel.lua"),
    ):
        lua.execute(open(path, encoding="utf-8").read())
        if path.endswith("Style.lua"):
            luagame.rows(lua)
            lua.execute(EVERY_LIST)
    lua.execute(REGISTER_STUB_COMPENDIUM)
    window_src = open(os.path.join(AGENT, "Window.lua"), encoding="utf-8").read()
    lua.execute(window_src[window_src.index("local RIM ="):window_src.index("local TAB_ART")] + """
        WC.CanShowPassive = function() return true end
        function WINDOW.UpdateTabCombat() end
        function WINDOW.placeRoom(publication) WC.Window.LayoutRoom(WINDOW, publication) end
        WC.Module("RequestBox"):On("INPUT_MODE", function() WINDOW.placeRoom() end)
        function FOCUS_LOG() FOCUSED_FRAME = WINDOW WINDOW.placeRoom() end
        function FOCUS_PANEL() FOCUSED_FRAME = WowCompanionPanel WINDOW.placeRoom() end
    """)
    return lua


REAL_WINDOW_HARNESS = r"""
NOW = 1000.0
CPU_TIME = 100.0
LOCKDOWN = START_LOCKDOWN == true
MOUSE = false
SECURE_EXEC = false
RESTRICTED = LOCKDOWN and { [1] = true } or {}
BINDINGS = {}
DRIVERS = {}
MENU_UTIL_CALLS = 0
ANCHOR_CALLS = {}
IGNORED_FRAMES = {}
FOCUSABLE_FRAMES = {}
STOP_MOVING_CALLS = 0
STOP_MOVING_IN_COMBAT = 0
PARENTED_IN_COMBAT = 0
function InCombatLockdown() return LOCKDOWN end
function UnitAffectingCombat() return LOCKDOWN end
function GetTime() return NOW end
function time() return math.floor(NOW) end
date = os.date
function debugprofilestop() return CPU_TIME end
function issecretvalue() return false end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function geterrorhandler() return function(e) error(tostring(e), 0) end end
local loggedIn = false
function IsLoggedIn() return loggedIn end
function LOGIN()
	for _, name in ipairs({"WowCompanion", "WowCompanion_Link", "WowCompanion_Agent"}) do
		FIRE("ADDON_LOADED", name)
	end
	RUN_TIMERS()
	loggedIn = true
	FIRE("PLAYER_LOGIN")
	RUN_TIMERS()
end
function IsModifierKeyDown() return false end
function IsShiftKeyDown() return false end
function IsModifiedClick() return false end
function GetPhysicalScreenSize() return 1920, 1080 end
function GetCursorPosition() return 500, 500 end
function GetMouseFoci() return {} end
function BreakUpLargeNumbers(n) return tostring(n) end
function GetMoney() return 500000 end
function UnitFactionGroup() return "Horde" end
function UnitExists() return false end
function PlaySound() end
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a or 1 } end
function CreateAnchor(point, rel, relPoint, x, y) return { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 } end
function PanelTemplates_SetNumTabs(f, n) f.numTabs = n end
function PanelTemplates_SetTab() error("PanelTemplates_SetTab must not be called by Window.lua SelectTab", 2) end
UI_PANEL_LEFT = nil
function ShowUIPanel(f)
	if LOCKDOWN and not SECURE_EXEC then error("ShowUIPanel in combat lockdown", 2) end
	if f and f.name and UIPanelWindows[f.name] and UIPanelWindows[f.name].area == "left" then
		UI_PANEL_LEFT = f
	end
	f:Show()
end
function HideUIPanel(f)
	if not f then return end
	if LOCKDOWN and not SECURE_EXEC then error("HideUIPanel in combat lockdown", 2) end
	if UI_PANEL_LEFT == f then UI_PANEL_LEFT = nil end
	f:Hide()
end
function CloseAllWindows()
	if UI_PANEL_LEFT then HideUIPanel(UI_PANEL_LEFT) end
end
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }

Enum = {
	AddOnRestrictionType = { Combat = 1, Chat = 2 },
	AddOnRestrictionState = { Inactive = 0, Activating = 1, Active = 2 },
	InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 },
	ItemClass = { Weapon = 2, Armor = 4 },
	TooltipDataLineType = { Blank = 1, SellPrice = 11, ItemName = 22, Separator = 23 },
}
C_InputInterfaceStyle = { GetCurrentStyle = function() return MOUSE and 0 or 1 end }
C_RestrictedActions = { IsAddOnRestrictionActive = function(t) return RESTRICTED[t] == true end }
InputUtil = { IsGamepadUIEnabled = function() return not MOUSE end }
C_Texture = { GetAtlasInfo = function() return { width = 16, height = 16 } end }
C_AddOns = {
	IsAddOnLoaded = function() return true end,
	GetNumAddOns = function() return 0 end,
	GetAddOnInfo = function() return nil end,
	LoadAddOn = function() return false end,
}
C_Item = { IsItemDataCachedByID = function() return true end, GetItemInfo = function() return "Rugged Leather", "|Hitem:8170|h[Rugged Leather]|h" end, GetItemIconByID = function() return 134400 end, GetItemCount = function() return 0 end }
C_Spell = { GetSpellLink = function(id) return "|Hspell:" .. tostring(id) .. "|h[Spell]|h" end }
C_TooltipInfo = { GetHyperlink = function() return nil end }
C_CurrencyInfo = { GetCoinTextureString = function(c) return tostring(c) .. "c" end }
C_Map = { GetBestMapForUnit = function() return 1411 end, GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end }
PixelUtil = { GetPixelToUIUnitFactor = function() return 1 end }
MenuUtil = {
	CreateContextMenu = function(owner, fn)
		MENU_UTIL_CALLS = MENU_UTIL_CALLS + 1
		if LOCKDOWN then error("MenuUtil.CreateContextMenu called during combat!", 2) end
		if fn then
			local m = {
				CreateTitle = function() end,
				CreateButton = function() return { SetEnabled = function() end } end,
				CreateRadio = function() return { SetEnabled = function() end } end,
			}
			fn(owner, m)
		end
	end,
}

function hooksecurefunc(tbl, name, hook)
	if type(tbl) == "table" and type(name) == "string" then
		local orig = tbl[name]
		tbl[name] = function(...)
			local r = orig and { orig(...) } or {}
			hook(...)
			return unpack(r)
		end
	end
end

BIND_SEQ = 0
function ClearOverrideBindings(owner)
	if LOCKDOWN and not SECURE_EXEC then
		error("ClearOverrideBindings called insecurely in combat on " .. tostring(owner and owner.name or owner), 2)
	end
	BINDINGS[owner] = {}
end
function SetOverrideBindingClick(owner, _, key, btn)
	if LOCKDOWN and not SECURE_EXEC then
		error("SetOverrideBindingClick called insecurely in combat on " .. tostring(owner and owner.name or owner), 2)
	end
	BIND_SEQ = BIND_SEQ + 1
	BINDINGS[owner] = BINDINGS[owner] or {}
	BINDINGS[owner][key] = { btn = btn, seq = BIND_SEQ }
end
function EFFECTIVE_BUTTON(key)
	local best, bestSeq
	for _, map in pairs(BINDINGS) do
		local e = map[key]
		if e and (not bestSeq or e.seq > bestSeq) then
			best, bestSeq = e.btn, e.seq
		end
	end
	return best
end
function COMPETING_OWNERS(key)
	local n = 0
	for _, map in pairs(BINDINGS) do
		if map[key] then n = n + 1 end
	end
	return n
end
BIND_READS = 0
function GetBindingAction(key)
	BIND_READS = BIND_READS + 1
	local btn = EFFECTIVE_BUTTON(key)
	return btn and ("CLICK " .. btn .. ":LeftButton") or ""
end
function COUNT_BINDINGS(owner)
	local n = 0
	for _ in pairs(BINDINGS[owner] or {}) do n = n + 1 end
	return n
end
function TOTAL_BINDINGS()
	local n = 0
	for _, map in pairs(BINDINGS) do
		for _ in pairs(map) do n = n + 1 end
	end
	return n
end
LAST_MACRO_RAN = nil
function PRESS_KEY(key, down)
	local btnName = EFFECTIVE_BUTTON(key)
	if not btnName then return false end
	local b = _G[btnName]
	assert(b, "bound button missing: " .. tostring(btnName))
	b:Click("LeftButton", down)
	return true
end

local function makeHandle(frame)
	return {
		GetFrameRef = function(_, name)
			local target = frame.frameRefs and frame.frameRefs[name]
			return target and makeHandle(target) or nil
		end,
		GetAttribute = function(_, k) return frame:GetAttribute(k) end,
		IsShown = function() return frame:IsShown() end,
		IsVisible = function() return frame:IsVisible() end,
		ClearBindings = function() BINDINGS[frame] = {} end,
		SetBindingClick = function(_, _, key, btn)
			BIND_SEQ = BIND_SEQ + 1
			BINDINGS[frame] = BINDINGS[frame] or {}
			BINDINGS[frame][key] = { btn = btn, seq = BIND_SEQ }
		end,
		GetParent = function() return frame.parent and makeHandle(frame.parent) or nil end,
		Hide = function()
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			frame:Hide()
			SECURE_EXEC = prev
		end,
		Show = function()
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			frame:Show()
			SECURE_EXEC = prev
		end,
		SetAttribute = function(_, k, v) frame.attrs[k] = v end,
	}
end

local function runSnippet(frame, code, extra)
	if not code or code == "" then return end
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	local env = {
		self = makeHandle(frame),
		PlayerInCombat = function() return LOCKDOWN or RESTRICTED[1] == true end,
		pairs = pairs, ipairs = ipairs, tostring = tostring,
	}
	if extra then for k, v in pairs(extra) do env[k] = v end end
	local fn = assert(loadstring(code, "secure-snippet"))
	setfenv(fn, env)
	local ok, err = pcall(fn)
	SECURE_EXEC = prev
	if not ok then error("Secure snippet failed: " .. tostring(err), 2) end
end

function SecureHandlerSetFrameRef(frame, label, target)
	if LOCKDOWN and not SECURE_EXEC then error("SecureHandlerSetFrameRef in combat", 2) end
	frame.frameRefs = frame.frameRefs or {}
	frame.frameRefs[label] = target
	frame.attrs = frame.attrs or {}
	frame.attrs["frameref-" .. label] = target
end

function SecureHandlerWrapScript(frame, handler, header, snippet)
	if LOCKDOWN and not SECURE_EXEC then error("SecureHandlerWrapScript in combat", 2) end
	frame.wrapped = frame.wrapped or {}
	frame.wrapped[handler] = { header = header, snippet = snippet }
end

function RegisterStateDriver(frame, state, expr)
	if LOCKDOWN and not SECURE_EXEC then error("RegisterStateDriver in combat", 2) end
	DRIVERS[#DRIVERS + 1] = { frame = frame, state = state, expr = expr }
	if state == "visibility" and expr == "[combat] show; hide" then
		local prev = SECURE_EXEC
		SECURE_EXEC = true
		frame:SetShown(LOCKDOWN)
		SECURE_EXEC = prev
	end
end


function OnVisibility(f, showing)
    if not showing and f.wrapped and f.wrapped.OnHide then runSnippet(f, f.wrapped.OnHide.snippet) end
    local key = showing and "_onshow" or "_onhide"
    if f.template and f.template:find("SecureHandlerShowHideTemplate") and f.attrs[key] then
        runSnippet(f, f.attrs[key])
    end
end
local function secureClick(s, btn, down)
		if down == nil then down = true end
		if s.template and s.template:find("SecureHandlerClickTemplate") and s.attrs._onclick then
			runSnippet(s, s.attrs._onclick, {
				button = btn or "LeftButton",
				down = down,
				PlayerInCombat = function() return LOCKDOWN end,
			})
			for _, h in ipairs(s.hooks.OnClick or {}) do h(s, btn or "LeftButton", down) end
			return
		end
		if s.wrapped and s.wrapped.PreClick then
			runSnippet(s, s.wrapped.PreClick.snippet, {
				owner = makeHandle(s.wrapped.PreClick.header),
				button = btn or "LeftButton",
				down = down,
				PlayerInCombat = function() return LOCKDOWN end,
			})
		end
		if s.scripts.PreClick then s.scripts.PreClick(s, btn or "LeftButton", down) end
		-- Faithful SecureActionButtonTemplate macro dispatch on useOnKeyDown edge
		if s.attrs.type == "macro" then
			local onDown = s.attrs.useOnKeyDown ~= false
			local text = s.attrs.macrotext
			if text and text ~= "" and down == onDown then
				LAST_MACRO_RAN = text
				local run = text:match("^/run (.+)$")
				if run then assert(loadstring(run))() end
			end
		end
		if s.scripts.OnClick then s.scripts.OnClick(s, btn or "LeftButton", down) end
		for _, h in ipairs(s.hooks.OnClick or {}) do h(s, btn or "LeftButton", down) end
		if s.scripts.PostClick then s.scripts.PostClick(s, btn or "LeftButton", down) end
end
-- Faithful Blizzard_UIParent/UIParent.lua:5-11 + Blizzard_Game/Shared/Game.lua:91-93:
-- UIParent:Show() triggers UI.TopLevelParentShown -> CloseAllWindows() -> HideUIPanel(left) securely!
UIParent:SetScript("OnShow", function()
	EventRegistry:TriggerEvent("UI.TopLevelParentShown")
end)
UIParent:SetScript("OnHide", function()
	EventRegistry:TriggerEvent("UI.TopLevelParentHidden")
end)
UIPanelWindows = {}
UISpecialFrames = {}
SlashCmdList = {}
PlaySoundFile = function() return false end
GetBindingKey = function() end
SetBinding = function() end
SetBindingClick = function() end
GetBindingName = function(a) return a end
SaveBindings = function() end
GetCurrentBindingSet = function() return 1 end
GetFramerate = function() return 60 end
GamepadReticle = CreateFrame("Frame", "GamepadReticle", UIParent)
GamepadReticle.shown = true
GamepadMainActionBarFrame = CreateFrame("Frame", "GamepadMainActionBarFrame", UIParent, "SecureFrameTemplate")
GamepadMainActionBarFrame.shown = true
EventRegistry = {
	cbs = {},
	RegisterCallback = function(s, ev, fn, owner)
		s.cbs[ev] = s.cbs[ev] or {}
		s.cbs[ev][#s.cbs[ev] + 1] = { fn = fn, owner = owner }
	end,
	UnregisterCallback = function(s, ev, owner)
		local list = s.cbs[ev]
		if not list then return end
		for i = #list, 1, -1 do
			if list[i].owner == owner then table.remove(list, i) end
		end
	end,
	TriggerEvent = function(s, ev, ...)
		for _, c in ipairs(s.cbs[ev] or {}) do c.fn(c.owner, ...) end
	end,
}
EventRegistry:RegisterCallback("UI.TopLevelParentShown", function()
	CloseAllWindows()
end, "Blizzard_Game")

CreateFont("WowCompanionChatHead")
CreateFont("WowCompanionChatBody")
GRAY_FONT_COLOR = { r = 0.5, g = 0.5, b = 0.5 }

local function underBuiltWindow(p)
	local win = _G.WowCompanionLog
	while p do
		if p == win then return true end
		p = p.parent
	end
	return false
end
CHECK_LATE_TAB_PARENTED = false
function BeforeFrame(kind, name, parent, template)
	if LOCKDOWN and not SECURE_EXEC then
		if template and template:find("Secure") then
			error("Protected CreateFrame(" .. tostring(name or template) .. ") during combat lockdown", 2)
		end
		if parent ~= nil and (CHECK_PARENTED or underBuiltWindow(parent)) then
			PARENTED_IN_COMBAT = PARENTED_IN_COMBAT + 1
			error("Parented CreateFrame(" .. tostring(name or kind) .. ") during combat lockdown!", 2)
		end
	elseif CHECK_LATE_TAB_PARENTED and parent ~= nil and underBuiltWindow(parent) and not (template and template:find("Secure")) then
		error("Parented CreateFrame(" .. tostring(name or kind) .. ") under built window (must use WC.ChildFrame)!", 2)
	end
	if template and parent == nil then
		-- WC.ChildFrame creates parentless before SetParent; any template whose OnLoad/OnShow
		-- indexes self:GetParent() (e.g. PanelTopTabButtonTemplate -> SharedUIPanelTemplates.lua:265)
		-- crashes in live WoW. Only templates verified parentless-safe in docs/wow-ui-source are allowed.
		local PARENTLESS_SAFE = {
			SecureFrameTemplate = true,
			SecureActionButtonTemplate = true,
			SecureHandlerStateTemplate = true,
			SecureHandlerClickTemplate = true,
			SecureHandlerShowHideTemplate = true,
			InputIconTextureFrameTemplate = true,
		}
		for part in template:gmatch("[^,%s]+") do
			if not PARENTLESS_SAFE[part] then
				error("parentless CreateFrame with unverified template: " .. tostring(part), 2)
			end
		end
	end
end
function FrameCreated(f, template)
    f.Click = secureClick
	if template and (template:find("FocusFramesInterfaceTemplate") or template:find("ButtonFrameTemplate")) then
		f.FrameGlow = CreateFrame("Frame", nil, f)
		f.FrameGlow.GlowTexture = f.FrameGlow:CreateTexture()
		f.FrameGlow.shown = false
		f.LeftJumpHint = CreateFrame("Frame", nil, f)
		f.LeftJumpHint.shown = false
		f.RightJumpHint = CreateFrame("Frame", nil, f)
		f.RightJumpHint.shown = false
		f.FocusJumpHint = CreateFrame("Frame", nil, f)
		f.FocusJumpHint.shown = false
		f.EndFocus = function() error("Insecure code must NEVER call EndFocus()!", 2) end
	end
	if template and template:find("GamepadBaseDialogTemplate") then
		f:HookScript("OnShow", function(self)
			if not MOUSE and not GamepadMode.FrameControlsManager._bypassBaseDialog then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				GamepadMode.FrameControlsManager:FrameShown(self)
				SECURE_EXEC = prev
			end
		end)
		f:HookScript("OnHide", function(self)
			if not self:IsShown() and not MOUSE then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				GamepadMode.FrameControlsManager:FrameHidden(self)
				SECURE_EXEC = prev
			end
		end)
	end
	if template and template:find("ButtonFrameTemplate") then
		f.Inset = CreateFrame("Frame", nil, f)
		f.SetTitle = function() end
	end
	if template and template:find("Metal2DropdownWithSteppersAndLabelTemplate") then
		f.Dropdown = CreateFrame("Button", nil, f)
		f.Dropdown.Text = f.Dropdown:CreateFontString()
		f.DecrementButton = CreateFrame("Button", nil, f)
		f.IncrementButton = CreateFrame("Button", nil, f)
		f.Label = f:CreateFontString()
		f.Init = function() end
	end
end

GamepadMode = {
	FrameControlsManager = {
		isUIFocused = false,
		focusedFrame = nil,
		shownFrames = {},
		_focus = function(self, f)
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			if self.focusedFrame and self.focusedFrame ~= f and self.focusedFrame.FrameGlow then
				self.focusedFrame.FrameGlow:Hide()
			end
			self.isUIFocused = f ~= nil
			self.focusedFrame = f
			if f and f.FrameGlow then f.FrameGlow:Show() end
			SECURE_EXEC = prev
			EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
		end,
		FrameHidden = function(self, f)
			if LOCKDOWN and not SECURE_EXEC then error("FrameHidden called in combat lockdown", 2) end
			for i = #self.shownFrames, 1, -1 do
				if self.shownFrames[i] == f then table.remove(self.shownFrames, i) end
			end
			if self.focusedFrame == f then
				local prev = SECURE_EXEC
				SECURE_EXEC = true
				if f.FrameGlow then f.FrameGlow:Hide() end
				SECURE_EXEC = prev
				if #self.shownFrames > 0 and self.isUIFocused then
					self:_focus(self.shownFrames[1])
				else
					self.focusedFrame = nil
					self.isUIFocused = false
					EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
				end
			elseif #self.shownFrames == 0 then
				self.focusedFrame = nil
				self.isUIFocused = false
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		FrameShown = function(self, f, _, shouldFocus)
			if LOCKDOWN and not SECURE_EXEC then error("FrameShown called in combat lockdown", 2) end
			for _, cur in ipairs(self.shownFrames) do
				if cur == f then return false end
			end
			self.shownFrames[#self.shownFrames + 1] = f
			-- Sort left-to-right: WowCompanionLog before WowCompanionPanel
			table.sort(self.shownFrames, function(a, b)
				local ax = a.name == "WowCompanionPanel" and 590 or a:GetCenter()
				local bx = b.name == "WowCompanionPanel" and 590 or b:GetCenter()
				return ax < bx
			end)
			if shouldFocus == nil then shouldFocus = true end
			self.isUIFocused = true
			if shouldFocus then
				self:_focus(f)
			else
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
			return true
		end,
		FocusNextFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i < #self.shownFrames then
					local nxt = self.shownFrames[i + 1]
					if nxt:IsShown() then self:_focus(nxt); return true end
					return false
				end
			end
			return false
		end,
		FocusPreviousFrame = function(self)
			for i, f in ipairs(self.shownFrames) do
				if f == self.focusedFrame and i > 1 then
					local prv = self.shownFrames[i - 1]
					if prv:IsShown() then self:_focus(prv); return true end
					return false
				end
			end
			return false
		end,
	},
}
SMART_NAV_INPUT_DIRECTION = { Up = 1, Down = 2, Left = 3, Right = 4 }
SmartNavigation = {
	currentButton = nil,
	Pointer = CreateFrame("Frame", nil, UIParent),
	UpdateParent = function()
		if LOCKDOWN or RESTRICTED[1] then error("SmartNavigation:UpdateParent called under combat restriction", 2) end
	end,
	SetTargetButtonForFrame = function(_, _, btn)
		if LOCKDOWN or RESTRICTED[1] then error("SmartNavigation:SetTargetButtonForFrame called under combat restriction", 2) end
		if btn then
			SmartNavigation.currentButton = btn
		end
	end,
	SelectButton = function() end,
	ClearActiveFrames = function() end,
	UpdateCursorColor = function() end,
	SetOverrideIconAtlas = function() end,
	ClearOverrideIconAtlas = function() end,
}
SmartNavigation.Pointer.Icon = { Cursor = SmartNavigation.Pointer:CreateTexture() }
function SmartNavigation_MarkFrameFocusable(f)
	if LOCKDOWN or RESTRICTED[1] then error("MarkFrameFocusable under combat restriction", 2) end
	FOCUSABLE_FRAMES[f] = true
end
function SmartNavigation_MarkFrameIgnored(f)
	if LOCKDOWN or RESTRICTED[1] then error("MarkFrameIgnored under combat restriction", 2) end
	IGNORED_FRAMES[f] = true
end
function SmartNavigation_AddIgnoreInputNavigationOverride()
	if LOCKDOWN or RESTRICTED[1] then error("HoldCursor under combat restriction", 2) end
end
function SmartNavigation_MarkScrollFrameMaintainPreviousButtonOnScroll() end
function SmartNavigation_SetCustomCursorAnchorPointForFrame(f, anchor)
	if LOCKDOWN or RESTRICTED[1] then error("SetCursorAnchor under combat restriction", 2) end
	ANCHOR_CALLS[#ANCHOR_CALLS + 1] = { frame = f, x = anchor.x, to = anchor.rel }
end

function START_FOCUS(w)
	local m = GamepadMode.FrameControlsManager
	local found = false
	for _, f in ipairs(m.shownFrames) do if f == w then found = true break end end
	if not found then m.shownFrames[#m.shownFrames + 1] = w end
	m:_focus(w)
end
function END_FOCUS(w)
	local m = GamepadMode.FrameControlsManager
	m.isUIFocused = false
	m.focusedFrame = nil
	local prev = SECURE_EXEC
	SECURE_EXEC = true
	if w and w.FrameGlow then w.FrameGlow:Hide() end
	SECURE_EXEC = prev
	EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
end
function SWITCH_TO_MOUSE_REAL()
	GamepadMode.FrameControlsManager.isUIFocused = false
	GamepadMode.FrameControlsManager.focusedFrame = nil
	GamepadMode.FrameControlsManager.shownFrames = {}
	MOUSE = true
	FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function SWITCH_TO_GAMEPAD_REAL()
	MOUSE = false
	FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
end
function ENTER_COMBAT_LATE(withDriver)
	LOCKDOWN = true
	RESTRICTED[1] = true
	FIRE("PLAYER_REGEN_DISABLED")
	if withDriver then SET_COMBAT_DRIVER(true) end
end
function SET_COMBAT_DRIVER(on)
	for _, d in ipairs(DRIVERS) do
		if d.state == "fight" and d.frame.attrs["_onstate-fight"] then
			runSnippet(d.frame, d.frame.attrs["_onstate-fight"], { newstate = on and "combat" or "free" })
		elseif d.state == "visibility" and d.expr == "[combat] show; hide" then
			local prev = SECURE_EXEC
			SECURE_EXEC = true
			d.frame:SetShown(on)
			SECURE_EXEC = prev
		end
	end
end
function ENTER_COMBAT()
	FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Activating)
	LOCKDOWN = true
	RESTRICTED[1] = true
	FIRE("PLAYER_REGEN_DISABLED")
	SET_COMBAT_DRIVER(true)
end
function LEAVE_COMBAT()
	LOCKDOWN = false
	RESTRICTED[1] = false
	SET_COMBAT_DRIVER(false)
	FIRE("PLAYER_REGEN_ENABLED")
	FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
end

WowCompanionDB = {}
WowCompanionAgentDB = {}
WowCompanion_Glyph = function(k) return "[" .. k .. "]" end
VIEW_SLOT = ""
function WowCompanion_ViewSlot() return VIEW_SLOT end
function WowCompanion_SetConversation(slot)
	VIEW_SLOT = slot
	if WC and WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(slot) end
end
STRIP_CMDS = {}
WowCompanion_Strip = { Command = function(cmd) STRIP_CMDS[#STRIP_CMDS + 1] = cmd end }
"""

POST_ENGINE_STUBS = r"""
WC.Perf = {
	Wrap = function(_, fn) return fn end,
	Call = function(_, fn, ...) return pcall(fn, ...) end,
}
WC.Say = function() end
WC.Problem = function(msg) error("WC.Problem: " .. tostring(msg), 2) end
WC.Problems = function() return {} end
WC.ProviderProblems = function() return {} end
WC.Chat = { Line = function() end }
WC.Tap = { Fire = function() end }
WC.Pad = { State = function() return nil, {} end, Chord = function() return {} end }
WC.Companion = {
	LOG_KEEP = 300,
	modules = function() return {} end,
	clear = function() end,
	compacting = function() return false end,
	CanRename = function() return true end,
	Rename = function() RENAMED = (RENAMED or 0) + 1 end,
	ConvList = function() end,
	seen = function() end,
}
WC.CanType = function() return false end
"""

POST_LINK_STUBS = r"""
WC.Link.UNHEARD = "companion not heard from"
WC.Link.Unheard = function() return nil end
WC.Link.SetUnread = function() end
WC.Link.Settings = function() return { talk = "PADBACK", feedback = "beep", engines = { "whisper" }, mics = { "Mic" } } end
WowCompanion_Strip = { Command = function() end }
WowCompanionLinkDB = { loads = 1 }
"""

COLD_LOCKDOWN_STARTUP_ASSERT = r"""
-- Finding 7: Cold reload under LOCKDOWN = true AND Combat restriction outlasting PLAYER_REGEN_ENABLED!
assert(InCombatLockdown() == true and RESTRICTED[1] == true)
assert(_G.WCTalkKey == nil, "WCTalkKey must defer under lockdown")
assert(_G.WCRowKeyOwner == nil, "WCRowKeyOwner must defer under lockdown")
assert(_G.WCWinCross == nil, "WCWinCross must defer under lockdown")
LOGIN()
assert(WC.Companion.built() == nil, "Companion window must defer under lockdown")
assert(not WC.ItemView.Ready(), "ItemView must defer under lockdown")

-- PLAYER_REGEN_ENABLED fires while Combat restriction STILL active!
-- WC.AfterCursor must keep initWindow & ItemView.Prepare queued AND Jobs.lua OnUpdate / Refresh / window()
-- must NEVER build WowCompanionLog prematurely while Combat restriction is still active!
LOCKDOWN = false
FIRE("PLAYER_REGEN_ENABLED")
assert(not WC.Kept("Agent/WindowKeys").legendTimer)
WC.Jobs.Refresh()
WC.Send("LEGEND_HOLD", 0.5)
assert(WC.Companion.window() == nil, "logFrame() must guard WC.CursorLocked() while Combat restriction is still active!")
assert(WC.Companion.built() == nil, "Jobs.lua OnUpdate must NOT bypass WC.AfterCursor while Combat restriction is still active!")
assert(not WC.ItemView.Ready(), "ItemView.Prepare must wait on WC.AfterCursor while Combat restriction is still active!")

-- The first unrestricted frame runs the deferred module starts.
RESTRICTED[1] = false
FIRE("ADDON_RESTRICTION_STATE_CHANGED", Enum.AddOnRestrictionType.Combat, Enum.AddOnRestrictionState.Inactive)
RUN_TIMERS()
assert(_G.WCTalkKey ~= nil, "WCTalkKey did not build")
assert(_G.WCRowKeyOwner ~= nil, "WCRowKeyOwner did not build")
assert(_G.WCWinCross ~= nil, "WCWinCross did not build")
assert(WC.Companion.built() ~= nil, "Companion window did not build after Combat restriction cleared")
assert(_G.WCTalkKey:GetAttribute("frameref-fightTap") == WC.Companion.built(), "WCTalkKey fightTap not wired")
assert(WC.Companion.built().windowState == _G.WCWindowState, "WCWindowState not built")
assert(WC.Companion.built().windowStop ~= nil and FOCUSABLE_FRAMES[WC.Companion.built().windowStop], "WCWindowStop not marked focusable")
assert(WC.ItemView.Ready(), "ItemView did not build")
return "ok"
"""

CORE_AND_AGENT_FILES = (
    os.path.join(CORE, "Aim.lua"),
    os.path.join(CORE, "Background.lua"),
    os.path.join(CORE, "Style.lua"),
    os.path.join(CORE, "ScrollBar.lua"),
    os.path.join(CORE, "Chart.lua"),
    os.path.join(CORE, "Lines.lua"),
    os.path.join(CORE, "MapView.lua"),
    os.path.join(CORE, "ItemNames.lua"),
    os.path.join(CORE, "LiveValue.lua"),
    os.path.join(CORE, "Nav.lua"),
    os.path.join(CORE, "Pages.lua"),
    os.path.join(CORE, "Rows.lua"),
    os.path.join(CORE, "SettingsPage.lua"),
    os.path.join(LINK, "Conversations.lua"),
    os.path.join(LINK, "CompanionSettings.lua"),
    os.path.join(CORE, "ToolMouse.lua"),
    os.path.join(CORE, "Row.lua"), os.path.join(CORE, "PageChrome.lua"), os.path.join(CORE, "ToolPage.lua"),
    os.path.join(AGENT, "FocusArt.lua"),
    os.path.join(AGENT, "ItemView.lua"),
    os.path.join(CORE, "Motion.lua"),
    os.path.join(AGENT, "Transcript.lua"),
    os.path.join(AGENT, "Window.lua"),
    os.path.join(AGENT, "WindowKeys.lua"),
    os.path.join(AGENT, "ConvMenu.lua"),
    os.path.join(AGENT, "JobsModel.lua"),
    os.path.join(AGENT, "Jobs.lua"),
    os.path.join(AGENT, "PanelBuild.lua"),
    os.path.join(AGENT, "Panel.lua"),
)


def combat_engine(locked):
    lua = luagame.ui()
    lua.globals().START_LOCKDOWN = locked
    lua.execute(luagame.DEBUGSTACK)
    lua.execute(REAL_WINDOW_HARNESS)
    luagame.engine(lua)
    lua.execute(POST_ENGINE_STUBS)
    return lua


def combat_window(locked):
    lua = combat_engine(locked)
    lua.execute(Path(LINK, "Link.lua").read_bytes())
    lua.execute(POST_LINK_STUBS)
    return lua


JOBS_GAME = r"""
HEARD, COMBAT = false, false
InCombatLockdown = function() return COMBAT end
WC.AfterCombat = function(fn) if COMBAT then AFTER = fn else fn() end end
WowCompanion_ViewSlot = function() return "" end
WowCompanionAgentDB = {}
GetTime = function() return 100 end
UIParent = CreateFrame("Frame")
CANCEL = "Cancel"
WC.Safely = function(_, fn, ...) return fn(...) end
-- every strip drawn, by its words
DRAWN = {}
WC.Perf = { Call = function(name, fn, text, ...)
	if name == "Link strip draw" then DRAWN[#DRAWN + 1] = text return true end
	return fn(text, ...)
end, Wrap = function(_, fn) return fn end }
C_Timer.NewTimer = function() return { Cancel = function() end } end
local listeners={}
WC.Module = function() return {On=function(_,key,fn)
    listeners[key]=listeners[key] or {}
    table.insert(listeners[key],fn)
end} end
WC.Send = function(key,...) for _,fn in ipairs(listeners[key] or {}) do fn(...) end end
WC.Link = { Audit = function() end, Handle = function() end, UNHEARD = "companion not heard from",
	Unheard = function() return not HEARD and "companion not heard from" or nil end }
WC.Conversations = { Agent = function() end, Wire = function(k) return k == "" and "main" or k end }
-- every button Jobs.lua makes, to find the X on the running job's line
BUTTONS = {}
WC.MarkIgnored = function(b) b.ignored = true end
function FrameCreated(f)
	if f.kind == "Button" then
		BUTTONS[#BUTTONS + 1] = f
		f.SetNormalAtlas = function(self, atlas) self.icon = atlas end
	end
end
"""

AGENT_GAME = r"""
WC.Tap = {}
WC.Conversations.list = {""}
WC.Conversations.Label = function() return "Main" end
WC.Link.Slash = function() end
WC.Link.HELD = "held"
WC.Link.Current = function() return "" end
WC.Link.SetUnread = function() end
WC.Link.Handle = function(kind,fn) if kind=="log" then LOG=fn end end
WC.PanelShown = function() return true end
WC.Board = {toastBoard=function() end,SetPoster=function() end}
WC.Clip = function(s) return s end
WC.Panel = {SetRunCaption=function(_,text) CAPTION=text end,
    ShowDraft=function(_,spec) PAGE=spec end, ClearDraft=function() PAGE=nil end}
C_Timer.NewTicker = function() return {Cancel=function() end} end
WC.Saved = function() end
WC.CursorLocked = function() return false end
WC.Window = {buildLog=function()
    local f = CreateFrame("Frame","WowCompanionLog")
    f.convButtons, f.usageMeters = {}, {Paint=function() end}
    f.selectAsk=function() end
    f.messages=WC.Transcript.newTranscript(f)
    return f
end}
HEARD=true
"""
