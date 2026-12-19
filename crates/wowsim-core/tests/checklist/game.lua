for i,name in ipairs({"Hated","Hostile","Unfriendly","Neutral","Friendly","Honored","Revered","Exalted"}) do
    _G["FACTION_STANDING_LABEL"..i]=name
end
BUILT, NOW, CLOCK, MOUSE = false, 0, 0, false
GetServerTime = function() return NOW end
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
GetTime = function() if type(CLOCK) == "number" then return CLOCK / 1000 end return CLOCK() end
function RegisterStateDriver(frame, state, conditions)
	frame.drivers = frame.drivers or {}
	frame.drivers[state] = conditions
end
GetPhysicalScreenSize = function() return 1920, 1080 end
issecretvalue, IsXPUserDisabled = nil, nil
SLASH_CLEARTARGET1, SLASH_TARGET_EXACT1, SLASH_TARGET_MARKER1 = "/cleartarget", "/targetexact", "/tm"
C_AreaPoiInfo.GetAreaPOIInfo = function(map, id) return { name = "Point " .. id } end
UnitClass = function() return "Warrior", "WARRIOR", 1 end
UnitLevel = function() return 10 end
BreakUpLargeNumbers = nil
WowCompanion_Glyph = function(name) return "[" .. name .. "]" end
C_CVar.GetCVar = function(name) return name == "nameplateMaxDistance" and "45" or "1" end
C_Calendar.GetMonthInfo = function() return { month = 5, year = 2026, numDays = 31 } end
C_Calendar.GetNumDayEvents = function(offset, day) return (offset == 0 and day == 5) and 1 or 0 end
C_Calendar.GetDayEvent = function() return { eventID = 141, calendarType = "HOLIDAY", title = "Children's Week" } end
C_QuestLog.ReadyForTurnIn = function(q) return q % 3 == 0 end
C_QuestLog.IsOnQuest = function(q) return q % 3 == 1 end
C_QuestLog.RequestLoadQuestByID = function() QUEST_ASKS = (QUEST_ASKS or 0) + 1 end
C_QuestLog.GetQuestObjectives = function(q) if q == 3 then return { { text = "2/8 Wolves slain" }, { text = "Boars slain: 1/4" } } end end
TOOLTIP_UNIT_LEVEL = "Level %s"
C_TooltipInfo.GetHyperlink = function(link)
	local id = tonumber(tostring(link):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
	if not id or id % 4 > 1 then return nil end
	if TIPS == "one" then return { lines = { { leftText = "Creature " .. id, type = 2 } } } end
	if TIPS == "empty" then return { lines = {} } end
	if TIPS == "bare" then return {} end
	return { lines = { { leftText = "Creature " .. id, type = 2 }, { leftText = id % 4 == 0 and ("Title " .. id) or "Level 5", type = 0 } } }
end
C_GamePad.GetActiveDeviceID = function() return 0 end
C_GamePad.GetDeviceMappedState = function() return STICKS and { sticks = STICKS } end
C_GamePad.StickIndexToConfigName = function(i) return i == 0 and "Movement" or "Camera" end
local LAYER = { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } }
C_Map.GetMapWorldSize = function(map) if map == MAP or map == CHILD then return MW, MH end return 0, 0 end
C_Map.GetMapInfo = function(map)
	if map == MAP then return { mapID = MAP, name = "Test Zone", mapType = 3, parentMapID = PARENT } end
	if map == CHILD then return { mapID = CHILD, name = "Test Child", mapType = 3, parentMapID = MAP } end
	if map == PARENT then return { mapID = PARENT, name = "Test Continent", mapType = 2, parentMapID = 0 } end
	if map == NEIGHBOUR then return { mapID = NEIGHBOUR, name = "Test Neighbour", mapType = 3, parentMapID = PARENT } end
end
C_Map.GetMapArtLayers = function(map) if map == MAP or map == CHILD or map == PARENT then return LAYER end end
C_Map.GetMapArtID = function(map) if map == MAP or map == CHILD then return 2169 end end
C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = 0.4, y = 0.6 } end end
C_Map.GetBestMapForUnit = function() return MAP end
C_Map.GetMapInfoAtPosition = function(map, x)
	if map == PARENT then return C_Map.GetMapInfo(MAP) end
	if map == MAP then return C_Map.GetMapInfo(WEST and x < WEST and NEIGHBOUR or MAP) end
end
C_Map.GetMapChildrenInfo = function(map) if map == MAP then return { C_Map.GetMapInfo(CHILD) } end return {} end
C_Map.GetMapRectOnMap = function() return 0.2, 0.4, 0.2, 0.4 end
C_Map.GetWorldPosFromMapPos = function() return 0, { x = 0, y = 0 } end
C_Map.GetAreaInfo = function(area) return area == 14 and "Durotar" or nil end
C_AddOns.GetAddOnInfo = function(name) return name, nil, nil, false, "MISSING" end
local listeners = {}
local function listen(owner, message, fn)
	listeners[message] = listeners[message] or {}
	listeners[message][owner] = fn
end
WC = {
	House = { Pays = function(c, h) return math.floor(c * (h == "Neutral" and 0.85 or 0.95)) end },
	Saved = function(_, global) _G[global] = _G[global] or {} end,
	Mouse = function() return MOUSE end, ChatLink = function() return false end, Pointed = function() return nil end,
	IsFocused = function(page) return page:IsVisible() end,
	Has = function() return false end, Use = function() return {} end,
	Provide = function(cap, _, impl) PROVIDED[cap] = impl end,
	Safely = function(_, fn, ...) return fn(...) end,
	Module = function() return { On = listen } end,
	Send = function(message, ...) for _, fn in pairs(listeners[message] or {}) do fn(...) end end,
	MarkFocusable = function() end, RereadCursor = function() end,
	HoldCursor = function(f) f.held = true end,
	AimCursor = function(_, b) SELECT(b) end, MarkIgnored = function(f) f.ignored = true end,
	Perf = { Wrap = function(_, fn) return fn end },
	Say = function(text) SAID[#SAID + 1] = text end,
	Window = { Menu = function() end, Get = function() return WINDOW end, Built = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	Pages = { Opens = function() end, CanOpen = function() return false end, Open = function() end, ShowTab = function() end },
	Companion = { LOG_KEEP = 300, window = function() return WINDOW end,
		AddTab = function(name, build) TABS[#TABS + 1] = { name = name, build = build } TAB = TAB or TABS[1] end },
	ScrollBar = { ROOM = 20, Build = function(parent) return CreateFrame("Frame", nil, parent) end },
}
TABS, SAID, PROVIDED = {}, {}, {}
UnitGUID = function(unit) return UNITGUIDS and UNITGUIDS[unit] end
function WC.Window.Views(p, names, pick)
	local views = { body = CreateFrame("Frame", nil, p), names = names, pick = pick }
	function views:Paint(i, dim) self.lit, self.dim = i, dim end
	return views
end
TABBUTTON = { scripts = {}, shown = true }
WC.Window.AimPage = function()
	local p = BOOKPAGE and BOOKPAGE.shown and BOOKPAGE or nil
	if not (p and p.pad) then return end
	SELECT(p.pad.first and p.pad.first() or TABBUTTON)
end
ITEM_QUALITY_COLORS = {}
C_Item.GetItemNameByID = function(id) return id % 2 == 0 and ("Ware " .. id) or nil end
C_Item.GetItemIconByID = function() return 1 end
C_Item.GetItemInfoInstant = function(id) return id, ({ "Consumable", "Trade Goods", "Weapon" })[id % 3 + 1] end
C_Spell.GetSpellName = function(id) return "Lesson " .. id end
C_Spell.GetSpellTexture = function() return 1 end
C_CreatureInfo.GetCreatureTypeInfo = function(id) return ({ [1] = { name = "Beast" }, [7] = { name = "Humanoid" }, [10] = { name = "Not specified" } })[id] end
C_CreatureInfo.GetClassInfo = function(id) return id == 1 and { className = "Warrior" } or nil end
C_TradeSkillUI.GetTradeSkillDisplayName = function(line) return ({ [165] = "Leatherworking", [356] = "Fishing", [185] = "Cooking" })[line] end
C_QuestLine.GetQuestLineInfo = function(q, map) if q == 5 then return { questLineName = "Line A" } end end
GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
C_CurrencyInfo.GetCurrencyInfo = function(id) if id == 5 then return { name = "Honor", iconFileID = 1 } end end
local headTime
Harvest = {
	ErrorText = function(id) return HarvestDB and HarvestDB.messages and HarvestDB.messages[id] end,
	OpenLines = function() return {} end,
	On = function(fn) HARVEST_ON = function(rec, written)
		if rec.kind == "session" then headTime = rec.time end
		return fn(rec, written ~= false, Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime())))
	end end,
	Chunks = function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install, HarvestDB and HarvestDB.manifest end,
	Covered = function(cut, root)
		local saved = HarvestChecklistDB.checkpoint
		assert(saved.cut == cut and saved.root == root)
	end,
	CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end,
}
CURSOR = nil
function SELECT(b)
	if CURSOR == b then return end
	local was = CURSOR
	CURSOR = b
	if was and was.scripts.OnLeave then was.scripts.OnLeave(was) end
	if b and b.scripts.OnEnter then b.scripts.OnEnter(b) end
end
local function settlePending()
	local C = HarvestChecklist
	local fight = InCombatLockdown() == true
	local missingMaps = C and C.LoadLog and (C.LoadLog.pendingClaimZones or 0) > 0
	local bg = WC and WC.Kept and WC.Kept("Background")
	if bg then
		for _, job in ipairs(bg.jobs) do
			local name = bg.names[job]
			if name ~= "Journal tiles" and (not fight or bg.combat[job]) then return "bg.jobs (" .. tostring(name) .. ")" end
		end
		for _, job in ipairs(bg.urgent) do
			if not fight or bg.combat[job] then return "bg.urgent (" .. tostring(bg.names[job]) .. ")" end
		end
		if #bg.first > 0 then return "bg.first (" .. tostring(bg.names[bg.first[1]]) .. ")" end
		local d = bg.deferred and bg.deferred.head
		while d do
			if not fight or d.combat then return "bg.deferred (" .. tostring(d.key) .. ")" end
			d = d.next
		end
		if bg.repeatInput then return "bg.repeatInput" end
		for tier = 0, 3 do
			local n = bg.ready and bg.ready[tier] and bg.ready[tier].head
			while n do
				if (not fight or n.combat) and not (tier == 0 and n.key == "viewport" and missingMaps) then
					return "bg.ready[" .. tier .. "] (" .. tostring(n.key) .. ")"
				end
				n = n.next
			end
		end
	end
	if C and not fight then
		local r = C.LoadLog and C.LoadLog.read
		if r and not (r.ended or r.error) then return "journal read active" end
		if r and r.kept and not (r.kept.ended or r.kept.error) then return "journal kept read active" end
		if C.BookStore and next(C.BookStore.jobs) ~= nil then return "BookStore job " .. tostring((next(C.BookStore.jobs))) end
	end
	if not fight and not missingMaps and WowCompanionCompendium and WowCompanionCompendium.BookUI then
		local u = WowCompanionCompendium.BookUI
		if u.page and u.page:IsVisible() and (u.waiting or (u.model and u.model.waiting)) then return "BookUI waiting" end
	end
	return nil
end
local function settleSig()
	local C = HarvestChecklist
	local solves = C and C.BookStore and C.BookStore.solves or 0
	local built = C and C.BookIndex and C.BookIndex.built and 1 or 0
	local claims = C and C.BookStore and C.BookStore.claimsDone and 1 or 0
	local draws = WowCompanionCompendium and WowCompanionCompendium.BookUI and WowCompanionCompendium.BookUI.draws or 0
	return table.concat({ solves, built, claims, draws, #(FRAMES or {}) }, ":")
end
function SETTLE(dt, limit, shown)
	dt, limit = dt or 0.6, limit or 600
	local prev, lastWhy
	for frame = 1, limit do
		TICK(dt, shown)
		local why = settlePending()
		if why then
			prev, lastWhy = nil, why
		else
			local sig = settleSig()
			if sig == prev then return frame end
			lastWhy = prev and ("state changed " .. prev .. " -> " .. sig) or ("quiet " .. sig)
			prev = sig
		end
	end
	error("did not settle within " .. limit .. " frames: " .. tostring(lastWhy), 2)
end
function UNTIL(cond, dt, limit, shown, what)
	dt, limit = dt or 0.6, limit or 600
	for frame = 1, limit do
		if cond() then return frame - 1 end
		TICK(dt, shown)
	end
	if cond() then return limit end
	error((what or "condition") .. " did not settle within " .. limit .. " frames", 2)
end
