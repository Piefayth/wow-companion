"""Every installed addon of ours loaded as the game loads it at a /reload, on this PC's real saves, every
step timed (the developers'; never run by the agents). Lua 5.1 as the client's (luagame), on a broad
stand-in of the game: every function and frame method the client has answers (nothing, unless this
stand-in keeps it), so what runs is our code as it runs at a reload, not the game's answers. The maps
answer from the client's own tables (tools/gamedata.py's UiMap and UiMapAssignment: every map's name,
parent, type, size and place in the world), so what waits on the game's maps (other players' records
put on their zones, the walking maps) runs as in the game.

    python -I tools/guard.py tools/load_all.py [--open [nearby]] [--search WORDS] [--thing KEY [--heat]] [--repo] [--frames N] [--character Name-Realm] [--all] [--keep ADDON] [--again [Addon/File.lua ...]]

The game's order: each enabled addon that is not load-on-demand by folder name, what it requires
first; for each its files, then its saved variables (the account's and the character's, from WTF),
then ADDON_LOADED. Then PLAYER_LOGIN, PLAYER_ENTERING_WORLD as a reload (Harvest's calendar known),
and N frames (default 3600, a minute at 60 a second) of every shown frame's OnUpdate and the timers
due, the game's clock 1/60 s a frame. --repo (implicit with --again) loads this checkout's addons over the installed copies
(a change measured before it is installed). --open opens the Companion window on the Compendium tab after
the first frame (--open nearby on its Nearby; --search WORDS on Home, those words asked; --thing KEY on that
thing's page, "npc:11737", its map watched each frame: what it draws, in the look picked or another, the stars,
the heat map with --heat on, what it says it still works out, the frames to each; --keep Harvest_Checklist
twice in a row is two reloads; --again, after the frames, loads our enabled on-demand addons, then runs
every loaded file of ours (or those named)
a second time as `wow-companion dev-load` does, through Link.lua's own dev_load, and says what each one's
second run raised, then a second of frames, and what the window is after: what a builder's preview of that
file meets). Every file, handler and frame is timed on this thread's CPU (luagame.CPU_MS); one
call running past WATCHDOG_MS is stopped where it stands and its stack said (a hang shows as that,
never as a harness that never returns), and the Lua heap is said as it grows. Errors are counted per
addon and the first few said: the stand-in answers nothing, so a nil the game would have answered
is expected; what this looks for is time and memory.

By default only the companion's addons and the Simple Controller suite (ours, installed or not by
install), Harvest's and the data packs; --all every enabled addon (other authors' too).
"""
import gc
import glob
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import luagame  # noqa: E402

WATCHDOG_MS = 3000
# the Lua heap it may hold, MB: past it the run stops (a runaway once took the PC's memory, and the game's with it)
HEAP_LIMIT_MB = 2500
# where --keep keeps an addon's saves between runs (this checkout's, never the game's)
KEPT = os.path.join(luagame.ROOT, "target", "load_all")
OURS = re.compile(r"^(WowCompanion|Harvest|SimpleController|Compendium_)")

STAND_IN = r"""
local API, KNOWN, BLIZZARD = ...
GAMETIME, FRAMES, EVENTS, TIMERS, HOOKS, UPDATERS, MADE = 0, {}, {}, {}, {}, {}, {}
BORN, HOOKED = 0, 0
-- Core registers its SavedVariables initializer before an addon's own ADDON_LOADED.
local order = 0
local function register(f, e)
	EVENTS[e] = EVENTS[e] or {}
	if EVENTS[e][f] then return end
	order = order + 1
	EVENTS[e][f] = order
end
function Listeners(e)
	local set, list = EVENTS[e] or {}, {}
	for f in pairs(set) do list[#list + 1] = f end
	table.sort(list, function(a, b) return set[a] < set[b] end)
	return list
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
	SetWidth = function(s, w) s.w = w end, SetHeight = function(s, h) s.h = h end,
	SetSize = function(s, w, h) s.w, s.h = w, h end, GetSize = function(s) return s.w, s.h end,
	GetRect = function(s) return 0, 0, s.w, s.h end, GetScale = function() return 1 end,
	GetEffectiveScale = function() return 1 end, GetFrameLevel = function() return 1 end,
	GetLeft = function() return 0 end, GetRight = function(s) return s.w end, GetTop = function(s) return s.h end,
	GetBottom = function() return 0 end, GetCenter = function(s) return s.w / 2, s.h / 2 end,
	GetNumPoints = function(s) return #s.points end, GetPoint = function(s, i) local p = s.points[i or 1] if p then return unpack(p) end end,
	SetPoint = function(s, ...) s.points[#s.points + 1] = { ... } end, ClearAllPoints = function(s) s.points = {} end,
	SetAllPoints = function(s) s.points = { { "TOPLEFT" } } end,
	Show = function(s) if not s.shown then s.shown = true local f = s.scripts.OnShow if f then f(s) end end end,
	Hide = function(s) if s.shown then s.shown = false local f = s.scripts.OnHide if f then f(s) end end end,
	SetShown = function(s, v) if v then s:Show() else s:Hide() end end,
	IsShown = function(s) return s.shown end,
	IsVisible = function(s) local f = s while f do if not f.shown then return false end f = rawget(f, "parent") end return true end,
	SetScript = function(s, k, fn) s.scripts[k] = fn if k == "OnUpdate" and fn then UPDATERS[s] = true end end, GetScript = function(s, k) return s.scripts[k] end,
	HasScript = function() return true end,
	HookScript = function(s, k, fn)
		-- a hook on a frame made before the file now run (--again's mark): one more on what was there
		if (rawget(s, "born") or 0) < BORN then HOOKED = HOOKED + 1 end
		local was = s.scripts[k]
		s.scripts[k] = was and function(...) was(...) return fn(...) end or fn
		if k == "OnUpdate" then UPDATERS[s] = true end
	end,
	RegisterEvent = register,
	RegisterUnitEvent = register,
	UnregisterEvent = function(s, e) if EVENTS[e] then EVENTS[e][s] = nil end end,
	UnregisterAllEvents = function(s) for _, set in pairs(EVENTS) do set[s] = nil end end,
	IsEventRegistered = function(s, e) return EVENTS[e] and EVENTS[e][s] ~= nil or false end,
	SetAttribute = function(s, k, v) s.attrs[k] = v end, GetAttribute = function(s, k) return s.attrs[k] end,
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
UIPanelWindows, UISpecialFrames, StaticPopupDialogs = {}, {}, {}
-- The offline player has no active bindings, focused edit box or spells.
function GetBindingAction() return "" end
function GetCurrentKeyBoardFocus() return nil end
function C_SpellBook.GetNumSpellBookSkillLines() return 0 end
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }
GamepadMode = { FrameControlsManager = setmetatable({}, { __index = function(_, k) return noop("gpm." .. k) end }) }
EventRegistry = setmetatable({}, { __index = function(_, k) return noop("er." .. k) end })
Settings = setmetatable({}, { __index = function(_, k) return noop("settings." .. k) end })
Enum = setmetatable({}, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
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
debugprofilestop = CPU_MS
function GetTime() return GAMETIME end
function GetServerTime() return math.floor(1796500000 + GAMETIME) end
function GetTimePreciseSec() return GAMETIME end
time, date = function(t) if t then return os.time(t) end return GetServerTime() end, os.date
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
C_Timer = {
	After = function(s, fn) TIMERS[#TIMERS + 1] = { at = GAMETIME + (s or 0), fn = fn } end,
	NewTimer = function(s, fn) local t = { at = GAMETIME + (s or 0), fn = fn, Cancel = function(self) self.cancelled = true end } TIMERS[#TIMERS + 1] = t return t end,
	NewTicker = function(s, fn, n)
		local t = { every = s, at = GAMETIME + s, fn = fn, left = n, Cancel = function(self) self.cancelled = true end }
		TIMERS[#TIMERS + 1] = t
		return t
	end,
}
local addons = ADDONS
C_AddOns = over("C_AddOns", {
	IsAddOnLoaded = function(n) return LOADED[n] == true, LOADED[n] == true end,
	GetAddOnMetadata = function(n, k) local a = addons[n] return a and a.meta[k] end,
	DoesAddOnExist = function(n) return addons[n] ~= nil end,
	GetNumAddOns = function() return #ADDONLIST end,
	GetAddOnInfo = function(i) local n = type(i) == "number" and ADDONLIST[i] or i local a = addons[n] if a then return n, a.meta.Title, a.meta.Notes, true, "INSECURE", false end end,
	GetAddOnEnableState = function(n) return addons[n] and addons[n].enabled and 2 or 0 end,
	IsAddOnLoadOnDemand = function(n) return addons[n] and addons[n].lod or false end,
	IsAddOnLoadable = function(n, _, demand)
		if LOADED[n] then return true end
		if not addons[n] then return false, "MISSING" end
		if not addons[n].enabled then return false, "DISABLED" end
		if addons[n].lod and not demand then return false, "DEMAND_LOADED" end
		return true
	end,
	LoadAddOn = function(n)
		local ok, reason = C_AddOns.IsAddOnLoadable(n, nil, true)
		if not ok then return false, reason end
		return LOADADDON(n)
	end,
})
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
"""


def client_maps(lua):
    """The game's maps from the client's tables (tools/gamedata.py's UiMap and UiMapAssignment): each
    map's name, parent and type, and the region its whole lies on (its one assignment spanning the
    map, UiMin 0,0 to UiMax 1,1); none when the tables cannot be had."""
    import gamedata
    out = {}
    try:
        maps, whole = gamedata.table("UiMap"), gamedata.table("UiMapAssignment")
    except (OSError, SystemExit) as e:
        print(f"the client's map tables could not be had ({e}): no map but the one stood on answers")
        return lua.table()
    for r in maps:
        out[int(r["ID"])] = {"name": r["Name_lang"], "parent": int(r["ParentUiMapID"]), "type": int(r["Type"])}
    spans = {}
    for a in whole:
        if [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] == [0, 0, 1, 1]:
            spans.setdefault(int(a["UiMapID"]), []).append(a)
    for m, rows in spans.items():
        # a map with floors has an assignment a floor: the first in the client's order stands for it
        a = min(rows, key=lambda r: int(r["OrderIndex"]))
        if m in out:
            out[m].update(inst=int(a["MapID"]), bottom=float(a["Region_0"]), right=float(a["Region_1"]),
                          top=float(a["Region_3"]), left=float(a["Region_4"]))
    return lua.table_from({m: lua.table_from(u) for m, u in out.items()})


def page_faults():
    """A function giving this process's page faults so far (Windows; 0 elsewhere): a call's time
    spent having its new memory mapped is the system's, not its Lua's."""
    if os.name != "nt":
        return lambda: 0
    import ctypes
    from ctypes import wintypes

    class Counters(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("PageFaultCount", wintypes.DWORD)] + [
            (n, ctypes.c_size_t) for n in ("PeakWorkingSetSize", "WorkingSetSize", "QuotaPeakPagedPoolUsage",
                                          "QuotaPagedPoolUsage", "QuotaPeakNonPagedPoolUsage", "QuotaNonPagedPoolUsage",
                                          "PagefileUsage", "PeakPagefileUsage")]
    c = Counters()
    c.cb = ctypes.sizeof(c)
    get = ctypes.windll.psapi.GetProcessMemoryInfo
    me = ctypes.windll.kernel32.GetCurrentProcess()

    def faults():
        get(me, ctypes.byref(c), c.cb)
        return c.PageFaultCount
    return faults


def blizzard_globals():
    """{name: "function" | "table"}: the globals Blizzard's own Lua defines (its UI source)."""
    out = {}
    if not game.UI_SOURCE:
        sys.exit(game.UI_SOURCE_MISSING)
    fn = re.compile(r"^function\s+([A-Za-z_]\w*)\s*\(", re.M)
    tab = re.compile(r"^([A-Za-z_]\w*)\s*=\s*(\{|CreateFromMixins|Mixin\(|CreateAndInitFromMixin)", re.M)
    for path in glob.glob(os.path.join(game.UI_SOURCE, "Interface", "**", "*.lua"), recursive=True):
        text = open(path, encoding="utf-8", errors="replace").read()
        for m in tab.finditer(text):
            out.setdefault(m.group(1), "table")
        for m in fn.finditer(text):
            out[m.group(1)] = "function"
    return out


def tocs(folder):
    """{name: {path, meta, files, deps, optional, lod, saved, perChar}} of every addon installed."""
    out = {}
    for d in sorted(os.listdir(folder)):
        toc = os.path.join(folder, d, d + ".toc")
        if not os.path.isfile(toc):
            continue
        meta, files = {}, []
        for line in open(toc, encoding="utf-8-sig", errors="replace"):
            line = line.strip()
            m = re.match(r"^##\s*([\w-]+)\s*:\s*(.*)$", line)
            if m:
                meta[m.group(1)] = m.group(2).strip()
            elif line and not line.startswith("#"):
                files.append(line.replace("\\", os.sep))

        def names(*keys):
            return [n.strip() for k in keys for n in meta.get(k, "").split(",") if n.strip()]
        out[d] = {"path": os.path.join(folder, d), "meta": meta, "files": files,
                  "deps": names("Dependencies", "RequiredDeps", "Dependancies"), "optional": names("OptionalDeps"),
                  "lod": meta.get("LoadOnDemand") == "1", "saved": names("SavedVariables"),
                  "perChar": names("SavedVariablesPerCharacter"), "enabled": meta.get("DefaultState", "enabled") != "disabled"}
    return out


def enabled(addons, character_dir):
    states = {}
    path = os.path.join(character_dir, "AddOns.txt")
    if os.path.exists(path):
        for line in open(path, encoding="utf-8", errors="replace"):
            m = re.match(r"^([^:]+):\s*(\w+)", line.strip())
            if m:
                states[m.group(1)] = m.group(2) == "enabled"
    for name, a in addons.items():
        a["enabled"] = states.get(name, a["enabled"])


def order(addons, only, on_demand=False):
    """The game's order: by folder name, each one's required addons first (optional ones too, when
    they load at all)."""
    out, seen = [], set()

    def visit(n):
        a = addons.get(n)
        if n in seen or not a or not a["enabled"] or (a["lod"] and not on_demand) or not only(n):
            return
        seen.add(n)
        for d in a["deps"] + a["optional"]:
            visit(d)
        out.append(n)
    for n in sorted(addons, key=str.lower):
        visit(n)
    return out


DRIVE = r"""
local steps, errs, slow = {}, {}, {}
WATCH = { at = 0, what = nil }
local function errfn(e)
	local who = CURRENT or "?"
	errs[who] = (errs[who] or 0) + 1
	FIRSTERR[who] = FIRSTERR[who] or {}
	if #FIRSTERR[who] < 3 then FIRSTERR[who][#FIRSTERR[who] + 1] = tostring(e) end
end
ERRORS = errfn
-- a call stopped once it ran past the watchdog: its stack said
-- the hook samples too: while the frames run, where the code is each 100,000 instructions
PROFILE, SLOW = {}, {}
local CALL = {}
local function place(level)
	local at = debug.getinfo(level, "Sl")
	return at and ((at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.currentline))
end
debug.sethook(function()
	if COUNTING then
		local key = place(3)
		if key then
			PROFILE[key] = (PROFILE[key] or 0) + 1
			-- the call's own samples with their callers: what a slow frame was doing
			local stack = key
			for level = 4, 12 do
				local at = place(level)
				if not at then break end
				if not at:find("^%[C%]") then stack = stack .. " < " .. at end
			end
			CALL[stack] = (CALL[stack] or 0) + 1
		end
	end
	if collectgarbage("count") > HEAPLIMIT then
		if not OVER then OVER = (WATCH.what or "?") .. "\n" .. debug.traceback("", 2) end
		error("HEAP LIMIT", 2)
	end
	-- raised again at every count past it, so a loop that catches errors itself is still left
	if WATCH.what and CPU_MS() - WATCH.at > WATCHDOG then
		if not WATCH.said then
			WATCH.said = true
			HUNG[#HUNG + 1] = WATCH.what .. "\n" .. debug.traceback("", 2)
		end
		error("WATCHDOG: " .. WATCH.what, 2)
	end
end, "", 20000)
function RUN(what, who, fn, ...)
	CURRENT = who
	if type(fn) ~= "function" then errfn(what .. ": " .. tostring(fn)) return 0, false end
	WATCH.at, WATCH.what, WATCH.said = CPU_MS(), what, false
	CALL = {}
	local t, faults = CPU_MS(), FAULTS()
	local args, n = { ... }, select("#", ...)
	local ok, e = xpcall(function() return fn(unpack(args, 1, n)) end,
		function(e) return tostring(e) .. "\n" .. debug.traceback("", 2) end)
	local ms = CPU_MS() - t
	WATCH.what = nil
	-- a call over a frame's 8 ms while the frames run: what it was doing, kept
	if COUNTING and ms > 8 then
		local top = {}
		for stack, n in pairs(CALL) do top[#top + 1] = { stack, n } end
		table.sort(top, function(a, b) return a[2] > b[2] end)
		SLOW[#SLOW + 1] = { what = what, ms = ms, top = top, frame = FRAMENO, faults = FAULTS() - faults }
	end
	if not ok then errfn(e) end
	return ms, ok
end
"""


# What the session holds, asked through our own functions: what a file run a second time must leave as it
# was. Its listeners (frames' events with a handler, OnUpdates running, hooks, the bus's listeners), the
# Companion window (the same frame, its tabs, each chosen by ShowTab, a tab added again kept one tab), and
# the registries (Link's handlers and slash words, the modules, the capabilities, the tabs' openers, the
# export's sections, the saves the guard counts), each reached through a probe put in once.
DEVCHECK = r"""
DEVCHECK_BUS, DEVCHECK_HEARD, DEVCHECK_FILLED = 0, false, false
local m = WC.Module("dev-load check")
m:On("DEVCHECK", function() DEVCHECK_BUS = DEVCHECK_BUS + 1 end)
if WC.Link then
	WC.Link.Handle("devcheck", function() DEVCHECK_HEARD = true end)
	WC.Link.Slash("devcheck", function() DEVCHECK_HEARD = true end)
end
if WC.Companion and WC.Companion.AddTab then
	WC.Companion.AddTab("dev-load check", function() DEVCHECK_FILLED = true end)
	WC.Companion.Opens("devcheck", function() end)
end
local function sorted(t) table.sort(t) return table.concat(t, " ") end
-- the Companion window (what it draws is asked tab by tab), and whether f is in it
function WINDOW() return WC.Companion and WC.Companion.built and WC.Companion.built() end
-- f and every frame it is in shown (the frames' own flags, whatever a stand-in's IsVisible answers)
function SHOWN(f)
	while f do
		if not rawget(f, "shown") then return false end
		f = rawget(f, "parent")
	end
	return true
end
function INSIDE(f, w)
	while w and f do
		if f == w then return true end
		f = rawget(f, "parent")
	end
	return false
end
-- a short fingerprint of a long text
function DEVCHECK_HASH(text)
	local a, b = 0, 0
	for i = 1, #text do
		a = (a + text:byte(i)) % 65521
		b = (b + a) % 65521
	end
	return ("%04x%04x"):format(b, a)
end
function DEVCHECK_SIG()
	local s = {}
	DEVCHECK_BUS = 0
	WC.Send("DEVCHECK")
	s[#s + 1] = "bus " .. DEVCHECK_BUS
	local mods = {}
	for _, e in ipairs(WC.List()) do mods[#mods + 1] = e.name .. (e.enabled and "+" or "-") end
	s[#s + 1] = "modules " .. sorted(mods)
	local caps = {}
	for _, c in ipairs(WC.Capabilities() or {}) do caps[#caps + 1] = c.name .. "=" .. table.concat(c.using, ",") end
	s[#s + 1] = "capabilities " .. sorted(caps)
	if WC.Link then
		DEVCHECK_HEARD = false
		WC.Link.Run({ kind = "devcheck" })
		local run = DEVCHECK_HEARD
		DEVCHECK_HEARD = false
		SlashCmdList.WOWCOMPANION("devcheck")
		s[#s + 1] = "link " .. tostring(run) .. " slash " .. tostring(DEVCHECK_HEARD)
	end
	local w = WC.Companion and WC.Companion.built and WC.Companion.built()
	if WC.Companion and WC.Companion.AddTab then
		s[#s + 1] = "window " .. tostring(w)
		local names = {}
		for _, t in ipairs(w and w.Tabs or {}) do names[#names + 1] = t.Text and t.Text:GetText() or "?" end
		s[#s + 1] = "tabs " .. table.concat(names, " ")
		-- each tab chosen, and what the window then draws: every shown frame, text and texture in it
		local chosen = {}
		local open = w and w:IsShown()
		if w then w:Show() end
		for i, name in ipairs(names) do
			-- (a tab's draw the stand-in cannot answer fails the same way every time: said, not stopped)
			local ok, shown = pcall(WC.Companion.ShowTab, name)
			chosen[#chosen + 1] = not ok and "E" or (shown and w.currentTab == i) and "y" or "N"
			local drawn = {}
			local function walk(f)
				if not rawget(f, "shown") then return end
				drawn[#drawn + 1] = ("%s %s %s %s %dx%d"):format(f.kind, tostring(rawget(f, "_text") or ""), tostring(rawget(f, "texture") or ""),
					tostring(rawget(f, "atlas") or ""), math.floor(tonumber(rawget(f, "w")) or 0), math.floor(tonumber(rawget(f, "h")) or 0))
				for _, c in ipairs(rawget(f, "children") or {}) do walk(c) end
			end
			walk(w)
			table.sort(drawn)
			s[#s + 1] = ("drawn on %s: %d parts, %s"):format(name, #drawn, DEVCHECK_HASH(table.concat(drawn, "\n")))
		end
		if w and not open then w:Hide() end
		s[#s + 1] = "ShowTab " .. table.concat(chosen)
		DEVCHECK_FILLED = false
		WC.Companion.AddTab("dev-load check", function() DEVCHECK_FILLED = true end)
		s[#s + 1] = "AddTab " .. tostring(DEVCHECK_FILLED and #(w and w.Tabs or {}) == #names)
		s[#s + 1] = "Opens " .. tostring(WC.Companion.CanOpen("devcheck"))
	end
	do
		local drawn, w = {}, WINDOW()
		for _, f in ipairs(FRAMES) do
			if f.kind ~= "Font" and #(rawget(f, "points") or {}) > 0 and SHOWN(f) and not INSIDE(f, w) then
				drawn[#drawn + 1] = ("%s %s %s %s"):format(f.kind, tostring(rawget(f, "_text") or ""), tostring(rawget(f, "texture") or ""),
					tostring(rawget(f, "atlas") or ""))
			end
		end
		table.sort(drawn)
		s[#s + 1] = ("drawn outside the window: %d parts, %s"):format(#drawn, DEVCHECK_HASH(table.concat(drawn, "\n")))
	end
	if WC.Export and WC.Export.Sections then s[#s + 1] = "export " .. #WC.Export.Sections() end
	if WC.SettingsPage and WC.SettingsPage.Count then s[#s + 1] = "settings rows " .. WC.SettingsPage.Count() end
	-- Drawing the tabs can start listeners, including the item name timer on first use.
	local n = 0
	for _, set in pairs(EVENTS) do for f in pairs(set) do if f.scripts.OnEvent then n = n + 1 end end end
	s[#s + 1] = "events " .. n
	n = 0
	for f in pairs(UPDATERS) do if f.scripts.OnUpdate and SHOWN(f) then n = n + 1 end end
	s[#s + 1] = "updates " .. n
	s[#s + 1] = "hooks " .. #HOOKS .. " " .. HOOKED
	return s
end
"""
# Where dev-load reads what it refuses (src/dev_load.rs): written by a whole --again run, never by hand.
REFUSED = os.path.join(luagame.ROOT, "tools", "dev_load_refused.txt")
PRIVATE = "its addon's private table"

# Capture the game's globals before the addons load. Snapshot the contents of the tables they
# publish immediately around each rerun, before a timer or a probe can change them. Compare
# fields, so rebuilding identical constants or refreshing a file's functions is fine. A frame
# is a handle; its simulated internals belong to the stand-in.
PUBLISHED = r"""
local game, frame = {}, getmetatable(UIParent)
for k in pairs(_G) do game[k] = true end
local nodes, tables, parents, keys, starts, fields = {}, {}, {}, {}, {}, {}
local function trim(array, count)
    for i = count + 1, #array do array[i] = nil end
end
local refreshed = setmetatable({}, {__mode = "k"})
local function source(fn)
    return (debug.getinfo(fn, "S").source:gsub("\\", "/"):gsub("^@Interface/AddOns/", "@"))
end
return function(file)
    for _, t in ipairs(tables) do nodes[t] = nil end
    local roots, count, n = {}, 0, 0
    local function add(t, parent, key)
        if nodes[t] or t == _G or (frame and getmetatable(t) == frame) then return end
        count = count + 1
        nodes[t], tables[count], parents[count], keys[count] = count, t, parent, key
    end
    for k, t in pairs(_G) do
        if not game[k] and type(t) == "table" then
            roots[k] = t
            add(t, _G, k)
        end
    end
    -- Store edges contiguously. A populated journal can publish millions of small tables.
    local i = 1
    while i <= count do
        local t = tables[i]
        starts[i] = n + 1
        for k, v in pairs(t) do
            fields[n+1], fields[n+2] = k, v
            n = n + 2
            if type(v) == "table" then add(v, t, k) end
        end
        i = i + 1
    end
    starts[count+1] = n + 1
    trim(tables, count)
    trim(parents, count)
    trim(keys, count)
    trim(fields, n)
    local function path(t, k)
        local node = nodes[t]
        local name = type(k) == "table" and "<table key>" or tostring(k)
        return node and (path(parents[node], keys[node]) .. "." .. name) or name
    end
    return function()
        -- Resolve object keys through their published bindings too: a module re-registers
        -- under its name and its new object is the key in the bus's listener table.
        local current = {}
        local function locate(t)
            local node = nodes[t]
            if not node then return t end
            if current[node] ~= nil then return current[node] end
            current[node] = false
            local p = locate(parents[node])
            local k = keys[node]
            local v = type(p) == "table" and (rawget(p, k) or (nodes[k] and rawget(p, locate(k))))
            current[node] = type(v) == "table" and v or false
            return current[node]
        end
        local comparing = {}
        local function matches(was, now)
            if rawequal(was, now) then return true end
            if nodes[was] then return type(now) == "table" and rawequal(locate(was), now) end
            if type(was) == "function" and type(now) == "function" then
                if source(was) == "@" .. file and source(now) == "@" .. file then
                    refreshed[was] = now
                    return true
                end
                if refreshed[was] == now then return true end
                -- A factory (e.g. a timing wrapper) can make this file's callback. Its
                -- code and every captured value must still match, including the callback.
                if debug.getinfo(was, "S").what == "C" or debug.getinfo(now, "S").what == "C"
                    or string.dump(was) ~= string.dump(now) then return false end
                if comparing[was] then return comparing[was] == now end
                comparing[was] = now
                local i, equal, changed = 1, true, false
                while equal do
                    local name, old = debug.getupvalue(was, i)
                    if not name then break end
                    local _, new = debug.getupvalue(now, i)
                    equal = matches(old, new)
                    changed = changed or not rawequal(old, new)
                    i = i + 1
                end
                comparing[was] = nil
                return equal and changed
            end
            return false
        end
        local lost = {}
        local function field(t, k, v, now)
            if not matches(v, now) then lost[#lost+1] = {t, k, v} end
        end
        for k, t in pairs(roots) do field(_G, k, t, rawget(_G, k)) end
        for node = 1, count do
            local t = tables[node]
            local now = locate(t)
            if now then
                for i = starts[node], starts[node+1]-1, 2 do
                    local k, v = fields[i], fields[i+1]
                    local value = rawget(now, k)
                    if value == nil and nodes[k] then value = rawget(now, locate(k)) end
                    if not rawequal(v, value) then field(t, k, v, value) end
                end
            end
        end
        -- Only reconsider differences caused by the file itself. A module's Enable runs
        -- on the next frame, and unrelated work done during those frames is not a loss.
        return function()
            current = {}
            local first
            for _, loss in ipairs(lost) do
                local t, k, v = unpack(loss)
                local p = locate(t)
                local value
                if p then
                    value = rawget(p, k)
                    if value == nil and nodes[k] then value = rawget(p, locate(k)) end
                end
                if not matches(v, value) then
                    local name = path(t, k)
                    if not first or name < first then first = name end
                end
            end
            return first
        end
    end
end
"""


def again(lua, addons, tick, only, snapshot):
    """--again: every loaded file of ours (or only those named, "Addon/File.lua") run a second time, in
    load order, as `wow-companion dev-load` runs it (Link.lua's dev_load block, the real one), each
    followed by a few frames and the session asked again (DEVCHECK): a file whose second run raised an
    error or left anything other than it was is broken. A file that uses its addon's private table is not
    sendable (the game hands that table only to the addon's own load). A whole run writes both lists to
    REFUSED, which dev-load refuses; any broken file fails the run. -> the number of broken files."""
    names = order(addons, lambda n: os.path.isdir(os.path.join(luagame.ROOT, "addon", n)), on_demand=True)
    for name in names:
        if not lua.globals().LOADED[name]:
            lua.globals().LOADADDON(name)
    link = open(os.path.join(luagame.ROOT, "addon", "WowCompanion_Link", "Link.lua"), encoding="utf-8").read()
    lua.execute(re.search(r"(?s)-- dev_load >>>.*?\n(.*?)-- <<< dev_load", link).group(1) + "\nDEV_LOAD_AGAIN = runFile")
    again_ = lua.eval(r"""function(path, text)
        local fn, problem = loadstring(text, "@Interface\\AddOns\\" .. path:gsub("/", "\\"))
        if not fn then return "x1 " .. tostring(problem) end
        local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
        local from = #errors
        -- The calls made by this check are not gameplay timing samples. Leave the accumulated
        -- measurements in place so losing them is still observable.
        local perf = WC.Perf
        local measure = perf and perf.Call
        local function call(_, fn, ...) return pcall(fn, ...) end
        if measure then perf.Call = call end
        local ok, err = pcall(DEV_LOAD_AGAIN, fn, path:match("^[^/]+"))
        if measure and perf.Call == call then perf.Call = measure end
        if not ok then return "x1 " .. tostring(err) end
        if #errors > from then return "x1 " .. tostring(errors[from+1].message) end
    end
""")
    lua.execute(DEVCHECK)
    for _ in range(2):
        tick(1 / 60)
    sig = lambda: list(lua.eval("DEVCHECK_SIG()").values())  # noqa: E731
    was = sig()
    if only:
        print("the session asked before: " + " | ".join(was)[:3000])
    print("every file of ours run again (wow-companion dev-load), the session asked after each:")
    ran, refused, broken = 0, [], []
    missing = set(only)
    for name in names:
        a = addons[name]
        for rel in a["files"]:
            path = os.path.join(a["path"], rel)
            file = name + "/" + rel.replace("\\", "/")
            if not rel.endswith(".lua") or not os.path.exists(path) or (only and file not in only):
                continue
            missing.discard(file)
            text = open(path, encoding="utf-8", errors="replace").read()
            never = re.search(r"^-- dev-load: never \((.+)\)$", text, re.M)
            if never:
                refused.append((file, never.group(1)))
                continue
            lua.execute("collectgarbage('collect'); BORN = BORN + 1")
            compare = snapshot(file)
            said = str(again_(file, text) or "")
            check_loss = compare()
            del compare
            ran += 1
            # the listeners as the run left them, before time moves anything; the rest a few frames
            # on (a module enables on the next frame)
            right = sig()
            for _ in range(3):
                tick(1 / 60)
            lost = check_loss()
            del check_loss
            later = sig()
            # what changed, each line as it can be told from time passing: a listener count both at once
            # and a few frames on (a module re-registered is off until its next frame), what a tab draws at
            # once (the Compendium's reading goes on with the frames), the registries a few frames on
            def kind(line):
                head = line.split(" ")[0]
                return "count" if head in ("events", "updates", "hooks") else "drawn" if head == "drawn" else "later"
            now = [b if (kind(b) == "count" and (r == b or l == b)) else r if kind(b) == "drawn" else l
                   for b, r, l in zip(was, right, later)]
            errors = [line for line in said.split("\n") if line.startswith("x")]
            if errors and PRIVATE in errors[0]:
                refused.append((file, "it uses " + PRIVATE + ", which the game hands only to the addon's own load"))
            elif errors or lost or now != was:
                changed = [f"{b} -> {c}" for b, c in zip(was, now) if b != c]
                if lost:
                    changed.append("changed published state at " + lost)
                why = "; ".join(([errors[0][:200]] if errors else []) + changed)
                broken.append((file, "its second run left the session broken: " + why))
                print(f"  BROKEN {file}: {why}", flush=True)
            was = later
    print(f"{ran} files run again: {len(broken)} broken, {len(refused)} not sendable")
    if not only:
        with open(REFUSED, "w", encoding="utf-8", newline="\n") as f:
            f.write("# What wow-companion dev-load refuses (src/dev_load.rs), each with why. Written by\n"
                    "# python -I tools/guard.py tools/load_all.py --again (a whole run), never by hand.\n")
            for file, why in sorted(refused + broken):
                f.write(f"{file}: {why}\n")
        print(f"written: {os.path.relpath(REFUSED, luagame.ROOT)}")
    for file in sorted(missing):
        print(f"  NOT CHECKED {file}: no such file in the loaded addons")
    return len(broken) + len(missing)


def main():
    args = sys.argv[1:]
    # --keep ADDON (again for more): that addon's saves as a logout at the end leaves them, kept in
    # KEPT and read from there at the next run with it (a fold kept at logout read back, measured)
    keep = [args[i + 1] for i, a in enumerate(args) if a == "--keep"]
    want_open = "--open" in args
    # --open nearby: on the Compendium's Nearby (the player's map's things), not Home
    nearby = want_open and args[args.index("--open") + 1:args.index("--open") + 2] == ["nearby"]
    # --search WORDS: those words asked in Home's search as the window opens
    words = args[args.index("--search") + 1] if "--search" in args else None
    # --thing KEY: on that thing's page ("npc:11737"), its map watched each frame (the map's watch, below);
    # --heat with the heat map on, as the player turns it on
    thing = args[args.index("--thing") + 1] if "--thing" in args else None
    heat_on = "--heat" in args
    want_open = want_open or words is not None or thing is not None
    everything = "--all" in args
    nframes = int(args[args.index("--frames") + 1]) if "--frames" in args else 3600
    folder = game.addons()
    client = game.need()
    # the account's folder: the one holding characters (WTF/Account/<account>/<realm>/<character>)
    account = next(a for a in glob.glob(os.path.join(client, "WTF", "Account", "*"))
                   if glob.glob(os.path.join(a, "*", "*", "SavedVariables")))
    if "--character" in args:
        who = args[args.index("--character") + 1]
    else:
        # the character played last: the newest per-character saves
        dirs = glob.glob(os.path.join(account, "*", "*", "SavedVariables", "*.lua"))
        who = os.path.basename(os.path.dirname(os.path.dirname(max(dirs, key=os.path.getmtime))))
    chardir = glob.glob(os.path.join(account, "*", who))[0]
    player, realm = who.split("-", 1)
    addons = tocs(folder)
    if "--repo" in args or "--again" in args:
        # this checkout's addons in place of the installed copies of them (a change measured before
        # it is installed); what only the AddOns folder holds (the player's own, generated files,
        # other authors') stays the installed one
        for name, a in tocs(os.path.join(luagame.ROOT, "addon")).items():
            if name in addons:
                a["enabled"] = addons[name]["enabled"]
                installed = addons[name]["path"]
                for rel in addons[name]["files"]:
                    if not os.path.exists(os.path.join(a["path"], rel)) and os.path.exists(os.path.join(installed, rel)):
                        a.setdefault("generated", {})[rel] = installed
                addons[name] = a
            elif a["meta"].get("Group") == "WowCompanion":
                addons[name] = a
    enabled(addons, chardir)
    names = order(addons, (lambda n: True) if everything else (lambda n: bool(OURS.match(n))))
    print(f"{len(names)} addons for {who}, as a reload (Harvest's calendar known)")

    lua = luagame.runtime()
    luagame.strict(lua)
    g = lua.globals()
    api, known = {}, set()
    for line in open(os.path.join(luagame.ROOT, "docs", "api-1.60.1-signatures.txt"), encoding="utf-8", errors="replace"):
        m = re.match(r"([A-Za-z_]\w*)(?:\.([A-Za-z_]\w*))?\(", line)
        if not m:
            continue
        if m.group(2):
            api.setdefault(m.group(1), set()).add(m.group(2))
        else:
            api[m.group(1)] = True
        known.add(m.group(2) or m.group(1))
    known |= luagame.known()
    lapi = lua.table_from({k: (True if v is True else lua.table_from({f: True for f in v})) for k, v in api.items()})
    g.ADDONS = lua.table_from({n: lua.table_from({"meta": lua.table_from(a["meta"]), "lod": a["lod"], "enabled": a["enabled"]})
                               for n, a in addons.items()})
    g.ADDONLIST = lua.table_from(sorted(addons))
    g.LOADED = lua.table()
    g.PLAYER, g.REALM = player, realm
    g.MAP, g.PX, g.PY = 1454, 0.793, 0.310
    g.UIMAPS = client_maps(lua)
    g.SEARCH = words
    g.THING, g.HEAT = thing, heat_on
    # the installed client's version and build (what a save's answers of the game held for: a checkpoint's)
    import gamedata
    g.CLIENT_VERSION, _, g.CLIENT_BUILD = gamedata.game_build().rpartition(".")
    g.WATCHDOG, g.HEAPLIMIT = WATCHDOG_MS, HEAP_LIMIT_MB * 1024
    g.FAULTS = page_faults()
    g.HUNG, g.FIRSTERR, g.GREW, g.WORK, g.BGMS = (lua.table() for _ in range(5))
    lua.execute("return function(...) " + STAND_IN + " end")(lapi, lua.table_from({k: True for k in known}),
                                                            lua.table_from(blizzard_globals()))
    lua.execute(DRIVE)
    # the client's encoding stands in as Lua (luagame.ENCODING); the client does it in C, so every clock
    # here (each call's, each frame's, the slices' deadline) leaves its time out, said apart instead
    lua.execute(luagame.ENCODING)
    lua.execute("local raw = CPU_MS CPU_MS = function() return raw() - ENCODING_MS end debugprofilestop = CPU_MS")
    run = g.RUN
    # a chunk and its error: (fn, None) or (None, error)
    compile_ = lua.eval("function(text, name) local f, e = loadstring(text, name) return { f or false, e or false } end")

    def compile_text(text, name):
        """The chunk, its error, and the ms its compiling took (the game's parse of a save is most of
        loading it)."""
        t = luagame.cpu_ms()
        r = compile_(text, name)
        return r[1] or None, r[2] or None, luagame.cpu_ms() - t
    times = []  # (ms, what)

    def heap():
        """The Lua heap's live MB: collected first (between collections it holds garbage too)."""
        lua.execute("collectgarbage('collect')")
        return lua.eval("collectgarbage('count')") / 1024

    def saved(name, a):
        for base, vars_ in ((os.path.join(account, "SavedVariables"), a["saved"]),
                            (os.path.join(chardir, "SavedVariables"), a["perChar"])):
            path = os.path.join(base, name + ".lua")
            if name in keep and os.path.exists(os.path.join(KEPT, name + ".lua")):
                path = os.path.join(KEPT, name + ".lua")
            if vars_ and os.path.exists(path):
                text = open(path, encoding="utf-8", errors="replace").read()
                fn, err, parse = compile_text(text, "@" + path)
                ms, _ = run("saved " + name, name, fn or err)
                times.append((parse + ms, "saved variables of " + name + (" (%.1f MB)" % (len(text) / 1e6))))

    def fire(event, *a):
        handlers = lua.globals().Listeners(event)
        total = 0
        for f in handlers.values():
            onevent = f.scripts.OnEvent
            if onevent:
                who = f.addon or "?"
                ms, _ = run(f"{event} on {f.name or 'a frame'} ({who})", who, onevent, f, event, *a)
                times.append((ms, f"{event} on {f.name or 'a frame'} ({who})"))
                total += ms
        return total

    background = None

    def load(name):
        nonlocal background
        a = addons[name]
        t = 0.0
        ns = lua.table()
        for rel in a["files"]:
            path = os.path.join(a.get("generated", {}).get(rel, a["path"]), rel)
            if not path.endswith(".lua") or not os.path.exists(path):
                continue
            text = open(path, encoding="utf-8", errors="replace").read()
            fn, err, parse = compile_text(text, "@Interface\\AddOns\\" + name + "\\" + rel.replace("/", "\\"))
            ms, ok = run("load " + rel, name, fn or err, name, ns)
            times.append((parse + ms, f"file {name}/{rel}"))
            t += parse + ms
        saved(name, a)
        g.LOADED[name] = True
        if name == "WowCompanion":
            # each background job timed on its own (WC.Background's runner runs several in a frame):
            # a job over 8 ms said by where it was made
            background = g.WC.Background
            lua.execute("""
                local add, wrapped = WC.Background, {}
                WC.Background = function(job, ...)
                    local w = wrapped[job]
                    if not w then
                        local at = debug.getinfo(job, "S")
                        local where = (at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.linedefined)
                        w = function(stop)
                            local t = CPU_MS()
                            local done = job(stop)
                            local ms = CPU_MS() - t
                            BGMS[where] = (BGMS[where] or 0) + ms
                            if COUNTING and ms > 8 then SLOW[#SLOW + 1] = { what = "background job " .. where, ms = ms, top = {}, frame = FRAMENO } end
                            if done then wrapped[job] = nil end
                            return done
                        end
                        wrapped[job] = w
                    end
                    return add(w, ...)
                end
""")
        t += fire("ADDON_LOADED", name)
        return t

    # every frame made remembers the addon whose code made it (its events said by addon)
    lua.execute("""local cf = CreateFrame
        CreateFrame = function(...)
            local f = cf(...)
            rawset(f, "addon", CURRENT)
            local at = debug.getinfo(2, "Sl")
            if at then rawset(f, "label", (at.short_src or "?"):match("[^/\\]+$") .. ":" .. tostring(at.currentline)) end
            return f
        end
""")
    def loadaddon(n):
        if not g.LOADED[n]:
            size = sum(os.path.getsize(os.path.join(addons[n]["path"], f)) for f in addons[n]["files"]
                       if os.path.exists(os.path.join(addons[n]["path"], f)))
            print(f"  loaded on demand at frame {g.FRAMENO}: {n} ({size / 1e6:.1f} MB) in {load(n):.1f} ms")
        return True
    g.LOADADDON = loadaddon
    snapshot = lua.execute(PUBLISHED) if "--again" in args else None
    began = time.perf_counter()
    per = {}
    for name in names:
        per[name] = load(name)
        if g.OVER:
            print(f"STOPPED loading {name}: the Lua heap passed {HEAP_LIMIT_MB} MB in {g.OVER}")
            return 1
    print(f"files, saves and ADDON_LOADED: {sum(per.values()):.0f} ms; heap {heap():.0f} MB")
    for name, ms in sorted(per.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.1f} ms  {name}")
    lua.execute("for _, k in ipairs({ 'HarvestDB' }) do if _G[k] then _G[k].calendarKnown = true end end")
    print(f"PLAYER_LOGIN {fire('PLAYER_LOGIN'):.0f} ms; PLAYER_ENTERING_WORLD {fire('PLAYER_ENTERING_WORLD', False, True):.0f} ms; "
          f"heap {heap():.0f} MB")
    fire("SPELLS_CHANGED")
    fire("BAG_UPDATE_DELAYED")
    fire("ZONE_CHANGED_NEW_AREA")

    tick = lua.eval(r"""function(dt)
        GAMETIME = GAMETIME + dt
        local worst, who, total = 0, nil, 0
        local list = {}
        for f in pairs(UPDATERS) do if f.scripts.OnUpdate and f:IsVisible() then list[#list + 1] = f end end
        for _, f in ipairs(list) do
            local u = f.scripts.OnUpdate
            if u and f:IsVisible() then
                local label = tostring(f.name or f.label or "a frame") .. " (" .. tostring(f.addon) .. ")"
                local kb = collectgarbage("count")
                local ms = RUN("OnUpdate of " .. label, f.addon, u, f, dt)
                GREW[label] = (GREW[label] or 0) + collectgarbage("count") - kb
                WORK[label] = (WORK[label] or 0) + ms
                total = total + ms
                if ms > worst then worst, who = ms, label end
            end
        end
        local due, keep = {}, {}
        for _, t in ipairs(TIMERS) do
            if t.cancelled then
            elseif t.at <= GAMETIME then due[#due + 1] = t else keep[#keep + 1] = t end
        end
        TIMERS = keep
        for _, t in ipairs(due) do
            local ms = RUN("a timer", "timer", t.fn, t)
            total = total + ms
            if ms > worst then worst, who = ms, "a timer" end
            if t.every and (not t.left or t.left > 1) then
                t.at, t.left = GAMETIME + t.every, t.left and t.left - 1
                TIMERS[#TIMERS + 1] = t
            end
        end
        return total, worst, who
    end
""")
    longest, over, work, mark = (0, None, 0), 0, 0.0, heap()
    lua.execute("COUNTING = true")
    # the collector between frames, timed apart: a collection runs inside whatever call allocates when
    # it is due, which charged one frame of the journal's reading with 15 ms of it; here it runs after
    # the frame's work, a whole collection each time the heap doubles (Lua's own pause), and is said
    # as its own
    collect = lua.eval("""function()
        local t = CPU_MS()
        collectgarbage("collect")
        return CPU_MS() - t, collectgarbage("count")
    end
""")
    lua.execute("collectgarbage('stop')")
    # Lua's table of strings grown ahead: it doubles when the strings it holds outgrow it, rehashing
    # every string in one go, inside whatever call made the string that crossed (on these saves, about
    # 16 ms in the reader or job that ran at frame 16, whichever it was; with the table grown ahead
    # no call of ours passed 8 ms, 2026-12-05). The game's Lua does the same, at its own moments; it
    # is the heap's cost, said here as its own, and the frames are then our code's
    t0 = luagame.cpu_ms()
    lua.execute("local t = {} for i = 1, 3000000 do t[i] = 'grown ahead ' .. i end t = nil collectgarbage('collect') collectgarbage('stop')")
    print(f"Lua's table of strings grown ahead (3,000,000 strings made and dropped): {luagame.cpu_ms() - t0:.0f} ms")
    # nor Python's own collector inside a frame: the clock the frames are timed by is Python's, and a
    # pause of its collector there was charged to whatever frame asked the time (frame 16's 15 ms)
    gc.disable()
    live = lua.eval("collectgarbage('count')")
    gc_ms, gc_most, gc_runs = 0.0, 0.0, 0
    by = {}
    # the shown thing's map, a frame at a time: the shapes drawn (in the look picked, else another), the
    # stars (pins of others' records and kills), the heat map, and what the map says it still works out
    watch = lua.eval("""function()
        local W = WowCompanionCompendium
        local E, laid = W.BookMap.E, W.BookMap.laid
        local mine, other, heat = 0, 0, 0
        -- every shape the look picked has drawn for it (a shape laid while a newer one of the same look is made stays shown)
        ONES = ONES or setmetatable({}, { __mode = "k" })
        if E.one then ONES[E.one.shape] = true end
        for _, l in ipairs(laid.pool) do
            if l.on and l.kind == "fill" then
                if ONES[l.key] then mine = mine + l.nt else other = other + l.nt end
            elseif l.on and l.kind == "heat" then heat = heat + l.nt end
        end
        local stars = 0
        for _, k in ipairs(E.marks or {}) do if k.other then stars = stars + 1 end end
        local w = W.BookUI.working and W.BookUI.working:IsShown() and E.work and E.work.words or nil
        return (mine > 0 and "the shape" or "no shape") .. (other > 0 and ", ANOTHER LOOK" or "") .. ", "
            .. stars .. " stars, " .. (heat > 0 and "heat drawn" or "no heat") .. (w and (", says: " .. w) or "")
    end
""") if thing else None
    # the map's jobs waiting (* the one running)
    jobs = lua.eval("""function() local out = {} for slot, j in pairs(HarvestChecklist.BookStore.jobs) do out[#out+1] = slot .. (j.run and "*" or "") end
        table.sort(out) return table.concat(out, " ") end
""")
    last_seen, first = None, {}
    for i in range(1, nframes + 1):
        if want_open and i == 2:
            # the game shows the window by its state driver (secure code), which the stand-in does not run
            ms, ok = run("the Companion window opened on the Compendium", "open", lua.eval(
                "function() WC.Tap.Fire() WC.Companion.ShowTab('Compendium') if WowCompanionLog then WowCompanionLog:Show() end "
                + ("local C, W = HarvestChecklist, WowCompanionCompendium W.BookNav:Push(C.BookPlaces.list('nearby', nil, 'Nearby')) " if nearby else "")
                + ("HarvestChecklist.BookIndex.search(SEARCH) " if words else "")
                # (the stand-in lays out no anchors: the preview's map given its size in the window)
                + ("local C, W = HarvestChecklist, WowCompanionCompendium W.BookMap.mini:SetSize(360, 240) W.BookMap.view:SetSize(360, 240) "
                   "W.BookMap.setHeat(HEAT) W.BookNav:Push(C.BookPlaces.thing(THING)) " if thing else "")
                + "end"))
            shown = lua.eval("(function() local u = WowCompanionCompendium and WowCompanionCompendium.BookUI return u and u.page and u.page:IsVisible() end)()")
            print(f"the window opened on the Compendium: {ms:.0f} ms{'' if ok else ' (failed: see errors)'}"
                  f"{'' if shown else ', its page not shown'}")
        g.FRAMENO = i
        total, worst, who = tick(1 / 60)
        if thing and i >= 2:
            seen = watch()
            said = f"{seen}; jobs: {jobs() or 'none'}"
            if said != last_seen:
                print(f"  the map at frame {i} ({(i - 2) / 60:.2f} s after the open): {said}")
                last_seen = said
            for what in ("the shape", "heat drawn", "ANOTHER LOOK"):
                if what in seen and what not in first:
                    first[what] = i
        if lua.eval("collectgarbage('count')") > 2 * live:
            ms, live = collect()
            gc_ms, gc_most, gc_runs = gc_ms + ms, max(gc_most, ms), gc_runs + 1
        if g.OVER:
            print(f"STOPPED at frame {i}: the Lua heap passed {HEAP_LIMIT_MB} MB in {g.OVER}")
            break
        work += total
        if total > 8:
            over += 1
        if total > longest[0]:
            longest = (total, i, who)
        by[who] = max(by.get(who, 0), worst)
        if i % 300 == 0:
            h = heap()
            print(f"  frame {i}: {work:.0f} ms of work so far, heap {h:.0f} MB ({h - mark:+.0f}), "
                  f"{lua.eval('#FRAMES')} frames and regions")
            mark = h
    if thing:
        for what in ("the shape", "heat drawn", "ANOTHER LOOK"):
            at = first.get(what)
            print(f"{thing}'s map: {what} " + (f"first at frame {at} ({(at - 2) / 60:.2f} s after the open)" if at else "never"))
    lua.execute("COUNTING = false; collectgarbage('restart')")
    gc.enable()
    broken = 0
    if "--again" in args:
        g.WC.Background = background
        only = []
        for arg in args[args.index("--again") + 1:]:
            if arg.startswith("--"):
                break
            only.append(arg.replace("\\", "/").removeprefix("addon/"))
        broken = again(lua, addons, tick, only, snapshot)
        del snapshot
    print(f"the collector between frames: {gc_runs} collections, {gc_ms:.0f} ms in all, the longest {gc_most:.1f} ms")
    print(f"{nframes} frames: {work:.0f} ms of work, {over} over 8 ms, the longest {longest[0]:.1f} ms (frame {longest[1]}, "
          f"its worst {longest[2]}); heap {heap():.0f} MB; {time.perf_counter() - began:.0f} s here")
    for who, ms in sorted(by.items(), key=lambda kv: -kv[1])[:6]:
        if who:
            print(f"  {ms:8.1f} ms  the longest of {who}")
    print("each frame's OnUpdate in all: its work, and what the heap grew while it ran (less what was collected)")
    grew = dict(g.GREW.items())
    for label, ms in sorted(g.WORK.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.0f} ms  {grew.get(label, 0) / 1024:+7.0f} MB  {label}")
    made = sorted(lua.eval("MADE").items(), key=lambda kv: -kv[1])
    if made:
        print(f"frames, textures and font strings made while it ran ({nframes} frames), by the line that made them:")
        for where, n in made[:10]:
            print(f"  {n:8d}  {where}")
    prof = sorted(lua.eval("PROFILE").items(), key=lambda kv: -kv[1])
    if prof:
        n = sum(v for _, v in prof)
        print("where the frames' code was, sampled every 100,000 Lua instructions:")
        for where, k in prof[:15]:
            print(f"  {100 * k / n:5.1f}%  {where}")
    slow = sorted(lua.eval("SLOW").values(), key=lambda c: -c.ms)
    if slow:
        print(f"calls over 8 ms while the frames ran ({len(slow)}), the longest with where they were:")
        for c in slow[:5]:
            top = list(c.top.values())
            n = sum(x[2] for x in top) or 1
            print(f"  {c.ms:7.1f} ms  frame {c.frame}  {c.what}" + (f"  ({c.faults} page faults: memory first touched)" if c.faults else ""))
            for x in top[:8]:
                print(f"           {100 * x[2] / n:5.1f}%  {x[1]}")
    # the milestones on the game's clock (1/60 s a frame here), and the journal's read: its CPU and the
    # frames it was spread over
    print(lua.eval("WC and WC.StartupText and WC.StartupText() or 'no startup milestones'"))
    print(lua.eval("""(function() local r = HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.read
        if not r then return 'the journal was not read' end
        local out = { ('the journal read: %s chunks, %.0f ms of work over %d frames, the longest %.1f ms'):format(
            tostring(r.chunks), r.work or 0, r.frames or 0, r.maxMS or 0) }
        for name, p in pairs(r.phases or {}) do out[#out + 1] = ('  %-16s %8.0f ms, its longest slice %.1f ms'):format(name, p.ms, p.maxSliceMS) end
        if r.restored then out[#out + 1] = ('  restored from the checkpoint: %d chunks'):format(r.restored) end
        if HarvestChecklist.LoadLog.checkpointError then out[#out + 1] = '  the checkpoint refused: ' .. HarvestChecklist.LoadLog.checkpointError end
        if r.kept then out[#out + 1] = ('  checkpoint cut %d, %d dirty blocks, ended %s s'):format(r.kept.cut, r.kept.blocks, tostring(r.kept.ended)) end
        return table.concat(out, '\\n') end)()"""))
    print(lua.eval("""(function() local s = HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.solves
        if not s then return 'the places: none solved' end
        local out = {}
        for tier, name in ipairs({ 'shown', 'likely next', 'the rest' }) do
            local t = s[tier]
            if t then out[#out + 1] = ('%s %d in %.0f ms'):format(name, t.n, t.ms) end
        end
        return 'the places solved: ' .. table.concat(out, ', ') .. ('; solving %.0f ms, preparing %.0f'):format(s.solve or 0, s.prepare or 0) .. (s.most and ('; the longest turn %.1f ms (%s)'):format(s.most.ms, s.most.key) or '')
    end)()"""))
    print(lua.eval("""(function() local l = HarvestChecklist and HarvestChecklist.LoadLog
        if not l then return '' end
        return ('the Compendium\\'s work: claims %.0f ms, the item and recipe names %.0f ms, the entries indexed %.0f ms'):format(
            l.claimsMS or 0, l.namesMS or 0, l.entriesMS or 0) end)()"""))
    print("the background's jobs, their work in all, by where each was made:")
    for where, ms in sorted(g.BGMS.items(), key=lambda kv: -kv[1])[:8]:
        print(f"  {ms:8.0f} ms  {where}")
    print(f"the client's encoding and decoding, all the run (here in Lua, not ours): {g.ENCODING_MS:.0f} ms")
    print("the longest single steps:")
    for ms, what in sorted(times, reverse=True)[:12]:
        print(f"  {ms:8.1f} ms  {what}")
    # the session's end, as a logout: every handler of it timed, then the kept addons' saves written
    print(f"PLAYER_LOGOUT {fire('PLAYER_LOGOUT'):.0f} ms")
    for name in keep:
        a = addons.get(name)
        if not a:
            continue
        os.makedirs(KEPT, exist_ok=True)
        with open(os.path.join(KEPT, name + ".lua"), "w", encoding="utf-8", newline="\n") as f:
            for var in a["saved"] + a["perChar"]:
                v = g[var]
                if v is not None:
                    f.write(f"{var} = {g.SAVE_LITERAL(v)}\n")
        print(f"kept {name}'s saves: {os.path.getsize(os.path.join(KEPT, name + '.lua')) / 1e6:.1f} MB")
    hung = list(g.HUNG.values())
    for h in hung:
        print("STOPPED past %d ms: %s" % (WATCHDOG_MS, h))
    errs = {k: list(v.values()) for k, v in g.FIRSTERR.items()}
    if errs:
        print("errors (the stand-in answers nothing; these are expected where the game would have answered):")
        for who, es in sorted(errs.items()):
            print(f"  {who}: {es[0].splitlines()[0][:200]}")
    # a frame's work over 8 ms once loading is done fails the run, as a stop or the heap limit does
    if slow:
        print(f"FAIL {len(slow)} calls over 8 ms while the frames ran")
    # and a frame whose calls together passed 8 ms: what the player feels is the frame
    if over:
        print(f"FAIL {over} frames whose work together passed 8 ms (the longest {longest[0]:.1f} ms)")
    if broken:
        print(f"FAIL {broken} files whose second run left the session broken")
    return 1 if hung or g.OVER or slow or over or broken else 0


if __name__ == "__main__":
    sys.exit(main())
