DRAWING, NOW, COMBAT, MOUSE, EMPTY = false, 10000, false, false, "Empty"
GetTime = function() return NOW end
time = function() return NOW end
InCombatLockdown = function() return COMBAT == true end
WC.Mouse = function() return MOUSE end
WC.Saved = function(_, key) _G[key] = _G[key] or {} end
WC.HOLD = 0.8
local function itemName(id) return ({ [8170] = "Rugged Leather", [14047] = "Runecloth", [3730] = "Big Bear Meat" })[id] or ("Item " .. tostring(id)) end
WC.HasAtlas = function() return true end
WC.FadeStacked = function(t) return t end
WC.Send = function(msg, ...)
	SENT_EVENTS = SENT_EVENTS or {}
	SENT_EVENTS[#SENT_EVENTS + 1] = { msg, ... }
	for _, fn in ipairs(BUS[msg] or {}) do fn(...) end
end
SetOverrideBinding = function() end
WC.AfterCombat = function(fn) if not InCombatLockdown() then fn() end end
WC.Keys = function() end
GetMoney, GetZoneText, GetSubZoneText, GetPlayerFacing = function() return 123456 end, function() return "Silithus" end, function() return "Cenarion Hold" end, function() return 0.5 end
SECRET = {}
function issecretvalue(v) return v == SECRET end
NUM_BAG_SLOTS = 0
GetInventoryItemID = function(_, slot) return slot == 16 and 8170 or nil end
GetInventoryItemLink = function(_, slot) return slot == 16 and "item:8170" or nil end
IsSpellKnown = function(id) return id == 2018 end
C_Spell.GetSpellName = function(id) return id == 2018 and "Blacksmithing" or ("Spell " .. id) end
C_Spell.GetSpellTexture = function() return 136241 end
C_Item.GetItemIconByID = function(id) return 134250 + (tonumber(id) or 0) % 10 end
C_Item.IsItemDataCachedByID = function() return true end
C_Item.GetItemInfo = function(id) return itemName(id), "item:" .. tostring(id), 1, 50, 0, "Trade Goods", "Leather", 20, "", 134256, 500 end
C_Item.GetItemCount = function(id, bank) if id == 8170 then return bank and 25 or 12 end if id == 14047 then return 40 end return 0 end
C_Item.GetDetailedItemLevelInfo = function() return 50 end
C_Container.GetContainerNumSlots = function() return 1 end
C_Container.GetContainerItemID = function() return 8170 end
C_Container.GetContainerNumFreeSlots = function(b) return b == 0 and 8 or 0 end
C_Container.GetItemCooldown = function() return 0, 0, 1 end
GetServerTime, UnitPosition = function() return 0 end, function() return 0, 0, 0, 1 end
C_Map.GetWorldPosFromMapPos = function(map, pos) assert(map == 1451) return 1, { GetXY = function() return pos.x * 100, pos.y * 100 end } end
C_Map.GetMapInfo = function(id) return { name = id == 1451 and "Silithus" or ("Zone " .. tostring(id)) } end
C_Map.GetBestMapForUnit = function() return 1451 end
C_Map.GetPlayerMapPosition = function() return { x = 0.50, y = 0.35 } end
C_QuestLog.IsQuestFlaggedCompleted = function(id) return id == 9001 end
C_QuestLog.GetLogIndexForQuestID = function(id) return id == 9002 and 1 or nil end
C_QuestLog.GetTitleForQuestID = function(id) return "Quest " .. tostring(id) end
C_QuestLog.GetQuestObjectives = function(id) return id == 9002 and { { text = "0/10 Scorpid Stingers", finished = false } } or {} end

AIMED, PINNED, OPENED_TAB, SHOWN_TAB = nil, nil, nil, nil
LINK_HANDLERS, VIEW_SLOT, WowCompanionAgentDB, WowCompanionPanelsDB = {}, "", {}, {}
WowCompanion_ViewSlot = function() return VIEW_SLOT end
WC.Strip = {
	Post = function(req)
		error("panel must never call WC.Strip.Post: " .. tostring(req), 2)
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
C_AddOns.IsAddOnLoaded = function(name) return name == "Polestar" or name == "WowCompanion_Nav" end
Polestar = { Pins = { SetLayer = function(layer, pins)
	if layer ~= "WowCompanion.aim" then
		PINNED = { map = pins[1].map, label = pins[1].tooltip }
	end
end, ClearLayer = function() end } }
WC.Conversations = {
	Serve = function() end,
	list = { "", "l1" },
	Label = function(s) return s == "" and "Main" or "Addons" end,
	Wire = function(s) return s == "" and "main" or s end,
}
BUS.PANEL_ISSUE = { function(issue) LAST_RECORD = { "panel", issue } end }
WC.Link = {
	Handle = function(kind, fn) LINK_HANDLERS[kind] = fn end,
	Current = function() return VIEW_SLOT end,
}
WC.Window = { AddTab = function() end, Get = function() return WINDOW end, Built = function() return WINDOW end, RIM = 6, RULE_FOOT = 37, FOOT = 32, FOOT_TOP = 41, FOOT_MID = 22, FOOT_PAD = 12 }
WC.FocusArt = { Sync = function() end }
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
WC.Drawer = { Open = function() return false end, Close = function() end, Show = function(menu, anchor, owner) LAST_MENU, MENU_ANCHOR, MENU_OWNER = menu, anchor, owner end }
WC.ConvMenu = WC.Drawer
BUS.MENU_SHOW = { function(menu, anchor, owner) WC.Drawer.Show(menu, anchor, owner) end }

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

WINDOW = CreateFrame("Frame", "WowCompanionLog", UIParent)
WINDOW:SetSize(820, 560)
WINDOW:SetAttribute("tab", 1)
WINDOW:SetAttribute("panelTab", 1)
WINDOW.headerBand = CreateFrame("Frame", nil, WINDOW)
WINDOW.headerBand:SetSize(800, 32)
WINDOW.convWell = CreateFrame("Frame", nil, WINDOW.headerBand)
WINDOW.chatWell = CreateFrame("Frame", nil, WINDOW)
WINDOW.chatWell.host = { head = WINDOW.convWell }
WINDOW.pages = { [1] = WINDOW.chatWell }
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
	AddTab = function() end,
}
