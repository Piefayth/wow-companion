local API, KNOWN, BLIZZARD = ...
GAMETIME, FRAMES, EVENTS, TIMERS, HOOKS, UPDATERS, MADE = 0, {}, {}, {}, {}, {}, {}
BORN, HOOKED = 0, 0
-- Keep registration order. Sorting frame keys would charge an address-dependent
-- number of comparisons to any handler that loads another addon.
local function register(f, e)
	local list = EVENTS[e] or {}
	if not table.indexof(list, f) then list[#list + 1] = f end
	EVENTS[e] = list
end
local Frame = {}
local NOOP = {}
local function noop(k)
	local f = NOOP[k]
	if not f then f = function() end NOOP[k] = f end
	return f
end
local function frame(kind, name, parent, template)
	local f = setmetatable({ kind = kind or "Frame", name = name, parent = parent, w = 0, h = 0, shown = true, scripts = {},
		attrs = {}, points = {}, children = {}, _text = "", template = template, born = BORN }, Frame)
	FRAMES[#FRAMES + 1] = f
	if COUNTING then
		local at = debug.getinfo(3, "Sl")
		local key = at and ((at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.currentline)) or "?"
		MADE[key] = (MADE[key] or 0) + 1
	end
	if parent and type(parent) == "table" and parent.children then parent.children[#parent.children + 1] = f end
	-- a tab template's parentArray: its window's Tabs
	if parent and type(template) == "string" and template:find("TabButton") then
		local tabs = rawget(parent, "Tabs") or {}
		rawset(parent, "Tabs", tabs)
		tabs[#tabs + 1] = f
	end
	if name then _G[name] = f end
	return f
end
NEWFRAME = frame
-- a part a frame holds of its own (a button's textures): made once
function own(s, k)
	local t = rawget(s, "_" .. k)
	if not t then t = frame("Texture", nil, s) rawset(s, "_" .. k, t) end
	return t
end
local function setScript(s, k, fn)
    s.scripts[k] = fn
    if k == "OnUpdate" and fn and not UPDATERS[s] then
        UPDATERS[s] = true
        UPDATERS[#UPDATERS + 1] = s
    end
end
local function setSize(s, w, h)
	w, h = w or s.w, h or s.h
	if s.w == w and s.h == h then return end
	s.w, s.h = w, h
	local fn = s.scripts.OnSizeChanged
	if fn then fn(s, w, h) end
	for _, c in ipairs(s.children) do
		if c._fill and (c._fill == s or c._fill == true) then setSize(c, w, h) end
	end
end
local function checkFill(s)
	local tl, br, target
	for _, p in ipairs(s.points) do
		local pt = p[1]
		if pt == "TOPLEFT" then
			tl = true
			target = type(p[2]) == "table" and p[2] or s.parent
		elseif pt == "BOTTOMRIGHT" then
			br = true
			target = target or (type(p[2]) == "table" and p[2] or s.parent)
		end
	end
	if tl and br and type(target) == "table" then
		s._fill = target
		if target.w and target.h and target.w > 0 and target.h > 0 then setSize(s, target.w, target.h) end
	end
end
local M = {
	GetName = function(s) return s.name end, GetObjectType = function(s) return s.kind end,
	IsObjectType = function(s, t) return s.kind == t end,
	GetParent = function(s) return s.parent end,
	SetParent = function(s, p)
		local was = rawget(s, "parent")
		if was == p then return end
		if type(was) == "table" and rawget(was, "children") then
			for i, c in ipairs(was.children) do if c == s then table.remove(was.children, i) break end end
		end
		s.parent = p
		if type(p) == "table" and rawget(p, "children") then p.children[#p.children + 1] = s end
	end,
	GetWidth = function(s) return s.w end, GetHeight = function(s) return s.h end,
	SetWidth = function(s, w) setSize(s, w, s.h) end, SetHeight = function(s, h) setSize(s, s.w, h) end,
	SetSize = setSize, GetSize = function(s) return s.w, s.h end,
	GetRect = function(s) return 0, 0, s.w, s.h end, GetScale = function() return 1 end,
	GetEffectiveScale = function() return 1 end, GetFrameLevel = function() return 1 end,
	GetLeft = function() return 0 end, GetRight = function(s) return s.w end, GetTop = function(s) return s.h end,
	GetBottom = function() return 0 end, GetCenter = function(s) return s.w / 2, s.h / 2 end,
	GetNumPoints = function(s) return #s.points end, GetPoint = function(s, i) local p = s.points[i or 1] if p then return unpack(p) end end,
	SetPoint = function(s, ...) s.points[#s.points + 1] = { ... } checkFill(s) end,
	ClearAllPoints = function(s) s.points, s._fill = {}, nil end,
	SetAllPoints = function(s, target)
		target = target or s.parent
		s.points = { { "TOPLEFT", target } }
		s._fill = target
		if type(target) == "table" and target.w > 0 and target.h > 0 then setSize(s, target.w, target.h) end
	end,
	Show = function(s) if not s.shown then s.shown = true local f = s.scripts.OnShow if f then f(s) end end end,
	Hide = function(s) if s.shown then s.shown = false local f = s.scripts.OnHide if f then f(s) end end end,
	SetShown = function(s, v) if v then s:Show() else s:Hide() end end,
	IsShown = function(s) return s.shown end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = rawget(f, "parent") end return true end,
	SetScript = setScript, GetScript = function(s, k) return s.scripts[k] end,
	HasScript = function() return true end,
	HookScript = function(s, k, fn)
		-- a hook on a frame made before the file now run (--again's mark): one more on what was there
		if (rawget(s, "born") or 0) < BORN then HOOKED = HOOKED + 1 end
		local was = s.scripts[k]
		setScript(s, k, was and function(...) was(...) return fn(...) end or fn)
	end,
	RegisterEvent = register,
	RegisterUnitEvent = register,
	UnregisterEvent = function(s, e) if EVENTS[e] then table.removevalue(EVENTS[e], s) end end,
	UnregisterAllEvents = function(s) for _, list in pairs(EVENTS) do table.removevalue(list, s) end end,
	IsEventRegistered = function(s, e) return EVENTS[e] and table.indexof(EVENTS[e], s) ~= nil or false end,
	SetAttribute = function(s, k, v)
		s.attrs[k] = v
		if s.scripts.OnAttributeChanged then s.scripts.OnAttributeChanged(s,k,v) end
	end,
	GetAttribute = function(s, k) return s.attrs[k] end,
	GetChildren = function(s) return unpack(s.children) end, GetNumChildren = function(s) return #s.children end,
	GetRegions = function() end,
	CreateTexture = function(s, n) return frame("Texture", n, s) end,
	CreateMaskTexture = function(s, n) return frame("MaskTexture", n, s) end,
	CreateFontString = function(s, n, layer, tpl)
		if n ~= nil and type(n) ~= "string" then error("bad argument #1 to 'CreateFontString' (string expected, got " .. type(n) .. ")", 2) end
		if layer ~= nil and type(layer) ~= "string" then error("bad argument #2 to 'CreateFontString' (string expected, got " .. type(layer) .. ")", 2) end
		if tpl ~= nil and type(tpl) ~= "string" then error("bad argument #3 to 'CreateFontString' (string expected, got " .. type(tpl) .. ")", 2) end
		return frame("FontString", n, s)
	end,
	CreateLine = function(s, n) return frame("Line", n, s) end,
	CreateAnimationGroup = function(s, n) return frame("AnimationGroup", n, s) end,
	CreateAnimation = function(s, kind, n) return frame(kind or "Animation", n, s) end,
	GetText = function(s) return s._text end, SetText = function(s, t) s._text = t end,
	SetFormattedText = function(s, f, ...) s._text = f:format(...) end,
	GetStringWidth = function(s) return #tostring(s._text or "") * 6 end, GetStringHeight = function() return 12 end,
	GetUnboundedStringWidth = function(s) return #tostring(s._text or "") * 6 end,
	GetUnboundedStringWidthForText = function(_, t) return #t * 6 end,
	GetLineHeight = function() return 12 end, GetNumLines = function() return 1 end,
	GetFont = function() return "Fonts\\FRIZQT__.TTF", 12, "" end,
	GetTextColor = function() return 1, 1, 1, 1 end, GetVertexColor = function() return 1, 1, 1, 1 end,
	GetAlpha = function() return 1 end, GetEffectiveAlpha = function() return 1 end,
	GetVerticalScroll = function() return 0 end, GetVerticalScrollRange = function() return 0 end,
	GetHorizontalScroll = function() return 0 end, GetScrollChild = function(s) return s.scrollChild end,
	SetScrollChild = function(s, c) s.scrollChild = c end,
	GetNormalTexture = function(s) return own(s, "normal") end, GetPushedTexture = function(s) return own(s, "pushed") end,
	GetHighlightTexture = function(s) return own(s, "highlight") end, GetDisabledTexture = function(s) return own(s, "disabled") end,
	GetFontString = function(s) s.fs = s.fs or frame("FontString", nil, s) return s.fs end,
	GetStatusBarTexture = function(s) return own(s, "bar") end,
	GetMinMaxValues = function() return 0, 1 end, GetValue = function() return 0 end,
	IsEnabled = function() return true end, IsMouseOver = function() return false end, IsForbidden = function() return false end,
	IsProtected = function() return false end, IsPlaying = function() return false end, IsOwned = function() return false end,
	GetCursorPosition = function() return 0 end, HasFocus = function() return false end, GetNumber = function() return 0 end,
	GetAtlas = function(s) return s.atlas end, SetAtlas = function(s, a) s.atlas = a end, GetTexture = function(s) return s.texture end,
	SetTexture = function(s, t) s.texture = t end, GetID = function(s) return s.id or 0 end, SetID = function(s, i) s.id = i end,
	GetFrameStrata = function() return "MEDIUM" end, GetDuration = function() return 0 end,
	CopyFontObject = function() end, SetFontObject = function(s, f) s.font = f end, GetFontObject = function(s) return s.font end,
}
Frame.__index = function(s, k)
	local m = M[k]
	if m then return m end
	if type(k) == "string" and KNOWN[k] then return noop(k) end
	-- a template's parts (its parentKey children: a tab's Text, a dialog's Header): made when first read
	if type(k) == "string" and rawget(s, "template") and k:match("^[A-Z]") then
		local child = frame("Frame", nil, s)
		rawset(s, k, child)
		return child
	end
end

-- the global functions and C_ namespaces the client has: each answers nothing unless kept below
local namespaces = {}
setmetatable(_G, { __index = function(_, k)
	if type(k) ~= "string" then return nil end
	local ns = namespaces[k]
	if ns then return ns end
	local api = API[k]
	if api == true then return noop(k) end
	if type(api) == "table" then
		ns = setmetatable({}, { __index = function(t, f) if api[f] then return noop(k .. "." .. f) end end })
		namespaces[k] = ns
		return ns
	end
	local b = BLIZZARD[k]
	if b == "function" then return noop(k) end
	if b == "table" then
		ns = setmetatable({}, { __index = function(_, f) if type(f) == "string" then return noop(k .. "." .. f) end end })
		namespaces[k] = ns
		return ns
	end
end })
function NS(name) return _G[name] end

CreateFrame = function(kind, name, parent, template) return frame(kind, name, parent, template) end
CreateFont = function(name) return frame("Font", name) end
for _, n in ipairs({ "UIParent", "WorldFrame", "GameTooltip", "ItemRefTooltip", "Minimap", "MinimapCluster", "ChatFrame1",
	"DEFAULT_CHAT_FRAME", "GameFontNormal", "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormalSmall",
	"GameFontNormalLarge", "GameFontHighlightLarge", "GameFontDisable", "GameFontDisableSmall", "ChatFontNormal",
	"GameFontHighlightMed2", "SystemFont_Shadow_Med1", "NumberFontNormal", "ContainerFrameCombinedBags", "CharacterFrame",
	"AuctionHouseFrame", "MerchantFrame", "MailFrame", "SettingsPanel", "WorldMapFrame", "EditModeManagerFrame",
	"SmartNavigation", "PlayerFrame", "TargetFrame", "MainMenuBar", "ChatFrame1EditBox", "GameMenuFrame", "GossipFrame",
	"QuestFrame", "SpellBookFrame", "ObjectiveTrackerFrame", "CompactRaidFrameManager" }) do
	frame("Frame", n)
end
WorldMapFrame.ScrollContainer = frame("Frame")
SmartNavigation.Pointer = frame("Frame")
UIParent:SetSize(1920, 1080)
UIPanelWindows, UISpecialFrames, StaticPopupDialogs = {}, {}, {}
-- The offline player has no active bindings, focused edit box or spells.
function GetBindingAction() return "" end
function GetBindingText(k) return tostring(k or "") end
function GetCurrentKeyBoardFocus() return nil end
function C_SpellBook.GetNumSpellBookSkillLines() return 0 end
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }
GamepadMode = { FrameControlsManager = setmetatable({}, { __index = function(_, k) return noop("gpm." .. k) end }) }
EventRegistry = setmetatable({}, { __index = function(_, k) return noop("er." .. k) end })
Settings = setmetatable({}, { __index = function(_, k) return noop("settings." .. k) end })
Enum = setmetatable({}, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
Constants = { CurrencyConsts = { HONOR_CURRENCY_ID = 1792 } }
SlashCmdList, hash_SlashCmdList = {}, {}
RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, colorStr = "ffffffff" } end })
NORMAL_FONT_COLOR = { r = 1, g = 0.82, b = 0, GetRGB = function() return 1, 0.82, 0 end }
HIGHLIGHT_FONT_COLOR = { r = 1, g = 1, b = 1, GetRGB = function() return 1, 1, 1 end }
function hooksecurefunc(a, b, c)
	HOOKS[#HOOKS + 1] = c and tostring(b) or tostring(a)
end
function Mixin(o, ...) for i = 1, select("#", ...) do for k, v in pairs((select(i, ...))) do o[k] = v end end return o end
function CreateFromMixins(...) return Mixin({}, ...) end
function CreateAndInitFromMixin(m, ...) local o = Mixin({}, m) if o.Init then o:Init(...) end return o end
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a, GetRGB = function() return r, g, b end, GetRGBA = function() return r, g, b, a end,
	WrapTextInColorCode = function(_, t) return t end, GenerateHexColor = function() return "ffffffff" end } end
function CreateVector2D(x, y) return { x = x, y = y } end
function securecall(f, ...) if type(f) == "string" then f = _G[f] end if f then return f(...) end end
function securecallfunction(f, ...) return f(...) end
function secureexecuterange(t, f, ...) for k, v in pairs(t) do f(k, v, ...) end end
function issecretvalue() return false end
function geterrorhandler() return function(e) ERRORS(e) end end
function seterrorhandler() end
function GetTime() return GAMETIME end
function GetServerTime() return math.floor(1796500000 + GAMETIME) end
function GetTimePreciseSec() return GAMETIME end
time = function(t) if t then return os.time(t) end return GetServerTime() end
date = function(f, t) return os.date(f, t or GetServerTime()) end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strsplit = function(sep, s, n)
	local out, from = {}, 1
	while true do
		local a, b = s:find(sep, from, true)
		if not a or (n and #out == n - 1) then out[#out + 1] = s:sub(from) break end
		out[#out + 1] = s:sub(from, a - 1)
		from = b + 1
	end
	return unpack(out)
end
strjoin = function(sep, ...) return table.concat({ ... }, sep) end
tContains = function(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
CopyTable = function(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end return o end
tInvert = function(t) local o = {} for k, v in pairs(t) do o[v] = k end return o end
GetLocale = function() return "enUS" end
TOOLTIP_UPDATE_TIME = 0.2
InCombatLockdown = function() return false end
UnitName = function(u) if u == "player" then return PLAYER, REALM end end
UnitFullName = function(u) if u == "player" then return PLAYER, REALM end end
GetRealmName = function() return REALM end
GetNormalizedRealmName = function() return REALM end
UnitFactionGroup = function(u) if u == "player" then return "Horde", "Horde" end end
UnitClass = function(u) if u == "player" then return "Druid", "DRUID", 11 end end
UnitRace = function(u) if u == "player" then return "Tauren", "Tauren", 6 end end
UnitLevel = function(u) if u == "player" then return 60 end return 0 end
UnitGUID = function(u) if u == "player" then return "Player-0-00000001" end end
UnitExists = function(u) return u == "player" end
UnitHealth = function() return 1 end
UnitHealthMax = function() return 1 end
GetMoney = function() return 1000000 end
GetBuildInfo = function() return CLIENT_VERSION, CLIENT_BUILD, "", 16001 end
GetPhysicalScreenSize = function() return 3840, 2160 end
GetScreenWidth = function() return 1920 end
GetScreenHeight = function() return 1080 end
IsShiftKeyDown, IsControlKeyDown, IsAltKeyDown = function() return false end, function() return false end, function() return false end
GetCVar = function() return "0" end
GetCVarBool = function() return false end
local function over(ns, t) return setmetatable(t, getmetatable(NS(ns) or {})) end
C_CVar = over("C_CVar", { GetCVar = function() return "0" end, GetCVarBool = function() return false end })
C_TooltipInfo = over("C_TooltipInfo", {
	GetHyperlink = function(link)
		local id = tonumber(tostring(link):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
		if id then return { dataInstanceID = id, lines = {} } end
	end,
})
C_Timer = {
	After = function(s, fn) TIMERS[#TIMERS + 1] = { at = GAMETIME + (s or 0), fn = fn, left = 1 } end,
	NewTimer = function(s, fn) local t = { at = GAMETIME + (s or 0), fn = fn, left = 1, Cancel = function(self) self.cancelled = true end } TIMERS[#TIMERS + 1] = t return t end,
	NewTicker = function(s, fn, n)
		local t = { every = s, at = GAMETIME + s, fn = fn, left = n, Cancel = function(self) self.cancelled = true end }
		TIMERS[#TIMERS + 1] = t
		return t
	end,
}
C_AddOns = over("C_AddOns", {})
-- the game's maps from the client's own tables (UIMAPS, client_maps()): each map's name, parent and
-- type, and where its whole lies in the world (its instance and the region's corners, yards)
rawset(Enum, "UIMapType", { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 })
local function info(m)
	local u = UIMAPS[m]
	if u then return { mapID = m, name = u.name, mapType = u.type, parentMapID = u.parent } end
end
-- a point of map (0-1) in the world: its instance, x (north), y (west)
local function world(m, x, y)
	local u = UIMAPS[m]
	if not (u and u.inst) then return end
	return u.inst, u.top - y * (u.top - u.bottom), u.left - x * (u.left - u.right)
end
local function within(m, of)
	local u = UIMAPS[m]
	while u do
		if u.parent == of then return true end
		u = UIMAPS[u.parent]
	end
	return false
end
C_Map = over("C_Map", {
	GetBestMapForUnit = function(u) if u == "player" then return MAP end end,
	GetPlayerMapPosition = function(m, u) if m == MAP then return { x = PX, y = PY, GetXY = function() return PX, PY end } end end,
	GetMapWorldSize = function(m)
		local u = UIMAPS[m]
		if u and u.inst then return u.left - u.right, u.top - u.bottom end
		return 0, 0
	end,
	GetMapInfo = info,
	-- every map's art one layer of the game's size (the art is not measured here; the maps drawn on it are)
	GetMapArtLayers = function(m)
		if UIMAPS[m] then return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } } end
	end,
	GetWorldPosFromMapPos = function(m, p)
		local inst, x, y = world(m, p.x, p.y)
		if inst then return inst, { x = x, y = y } end
	end,
	-- where map lies on on (0-1 of on): both on one instance
	GetMapRectOnMap = function(m, on)
		local a, b = UIMAPS[m], UIMAPS[on]
		if not (a and b and a.inst and b.inst == a.inst) then return end
		local w, h = b.left - b.right, b.top - b.bottom
		return (b.left - a.left) / w, (b.left - a.right) / w, (b.top - a.top) / h, (b.top - a.bottom) / h
	end,
	-- the map at a point of map: the smallest of the maps beneath it whose whole holds the point there
	-- (the stand-in's reading of the client's tables), else map itself
	GetMapInfoAtPosition = function(m, x, y)
		local inst, wx, wy = world(m, x, y)
		if not inst then return info(m) end
		local best, area
		for id, u in pairs(UIMAPS) do
			if u.inst == inst and wx <= u.top and wx >= u.bottom and wy <= u.left and wy >= u.right and within(id, m) then
				local a = (u.top - u.bottom) * (u.left - u.right)
				if not area or a < area then best, area = id, a end
			end
		end
		return info(best or m)
	end,
})
