"""Real WoW Companion UI session bootstrapper & deterministic screen navigator.

Boots the REAL addon Lua (WowCompanion Core, Market, Agent, Bags, Errands, Harvest,
Harvest_Checklist) in a single luagame.ui() runtime wired with UIBridge (real CASC
assets, FreeType fonts, topological layout solver) and Compositor.

Supports:
- All 6 screen families (23 screens total):
    chat, panel, settings,
    compendium:home, compendium:nearby, compendium:zone, compendium:item,
    compendium:npc, compendium:quest, compendium:spell, compendium:chart, compendium:map,
    counter:front, counter:sell, counter:buy_front, counter:buy_shelf, counter:buy_item,
    counter:posts, counter:bids, counter:inbox, counter:send,
    errands:front, errands:plan
- Window size presets: small (560x340), medium (760x520), large (980x700), or custom WxH
- Input modes: controller (PlayStation Shapes glyphs, legend band, focus cursor) & mouse
- Combat lockdown toggle (InCombatLockdown + PLAYER_REGEN_DISABLED/ENABLED)
- Synthetic rich fixtures vs optional read-only real SavedVariables
- Clean hot-reload of changed addon/**/*.lua files preserving tab/screen/mode/size
"""
from __future__ import annotations

import csv
import glob
import math
import os
import sys
import time
from typing import Any, Dict, List, Optional, Tuple

_TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

import game  # noqa: E402
import luagame  # noqa: E402
from ui_render.assets import AssetStore, get_store  # noqa: E402
from ui_render.bridge import UIBridge  # noqa: E402
from ui_render.compositor import Compositor  # noqa: E402

WORKTREE_ROOT = os.path.dirname(_TOOLS)

SIZE_PRESETS: Dict[str, Tuple[int, int, int]] = {
    # name -> (Window.lua preset index, width, height)
    "small": (1, 560, 340),
    "medium": (2, 760, 520),
    "large": (3, 980, 700),
}

DISPLAY_PRESETS: Dict[str, Tuple[int, int, float, bool]] = {
    # name -> (phys_w, phys_h, default_ui_scale, hidpi)
    "default": (1280, 800, 1.0, False),
    "720p": (1280, 720, 1.0, True),
    "1080p": (1920, 1080, 1.0, True),
    "1440p": (2560, 1440, 0.85, True),
    "4k": (3840, 2160, 0.71, True),
}


def parse_display_spec(
    res: Optional[str] = None,
    ui_scale: Optional[float] = None,
    hidpi: Optional[bool] = None,
) -> Tuple[int, int, float, bool]:
    """Parse a resolution string like '4k', '1080p', '2560x1440', or None into (w, h, ui_scale, hidpi)."""
    if not res:
        w, h, sc, hd = DISPLAY_PRESETS["default"]
    else:
        key = res.strip().lower()
        if key in DISPLAY_PRESETS:
            w, h, sc, hd = DISPLAY_PRESETS[key]
        elif "x" in key:
            parts = key.split("x", 1)
            w, h = max(320, int(parts[0])), max(240, int(parts[1]))
            sc = 1.0
            hd = True
        else:
            raise ValueError(f"Unknown resolution spec: {res!r} (use 720p, 1080p, 1440p, 4k, or WxH)")
    if ui_scale is not None:
        sc = max(0.4, min(2.0, float(ui_scale)))
    if hidpi is not None:
        hd = bool(hidpi)
    return w, h, sc, hd

ALL_SCREENS: List[str] = [
    "chat",
    "panel",
    "compendium:home",
    "compendium:nearby",
    "compendium:zone",
    "compendium:item",
    "compendium:npc",
    "compendium:quest",
    "compendium:spell",
    "compendium:chart",
    "compendium:map",
    "counter:front",
    "counter:sell",
    "counter:buy_front",
    "counter:buy_shelf",
    "counter:buy_item",
    "counter:posts",
    "counter:bids",
    "counter:inbox",
    "counter:send",
    "errands:front",
    "errands:plan",
    "settings",
]

# Real WoW Classic / Forever items with authentic IconFileDataIDs from CASC
FIXTURE_ITEMS: Dict[int, Dict[str, Any]] = {
    8170:  {"name": "Rugged Leather", "quality": 1, "ilvl": 50, "req": 0, "cls": "Trade Goods", "sub": "Leather", "stack": 20, "icon": 134256, "vendor": 500},
    14047: {"name": "Runecloth", "quality": 1, "ilvl": 50, "req": 0, "cls": "Trade Goods", "sub": "Cloth", "stack": 20, "icon": 132903, "vendor": 400},
    13452: {"name": "Elixir of the Mongoose", "quality": 1, "ilvl": 58, "req": 46, "cls": "Consumable", "sub": "Elixir", "stack": 5, "icon": 134812, "vendor": 1250},
    13468: {"name": "Black Lotus", "quality": 2, "ilvl": 60, "req": 0, "cls": "Trade Goods", "sub": "Herb", "stack": 10, "icon": 134207, "vendor": 2500},
    13444: {"name": "Major Mana Potion", "quality": 1, "ilvl": 55, "req": 49, "cls": "Consumable", "sub": "Potion", "stack": 5, "icon": 134856, "vendor": 1200},
    13446: {"name": "Major Healing Potion", "quality": 1, "ilvl": 55, "req": 45, "cls": "Consumable", "sub": "Potion", "stack": 5, "icon": 134834, "vendor": 1000},
    10620: {"name": "Thorium Ore", "quality": 1, "ilvl": 55, "req": 0, "cls": "Trade Goods", "sub": "Metal & Stone", "stack": 10, "icon": 134578, "vendor": 500},
    12363: {"name": "Arcane Crystal", "quality": 2, "ilvl": 58, "req": 0, "cls": "Trade Goods", "sub": "Metal & Stone", "stack": 10, "icon": 134109, "vendor": 2500},
    12811: {"name": "Righteous Orb", "quality": 2, "ilvl": 58, "req": 0, "cls": "Trade Goods", "sub": "Enchanting", "stack": 10, "icon": 135215, "vendor": 5000},
    15417: {"name": "Devilsaur Leather", "quality": 2, "ilvl": 55, "req": 0, "cls": "Trade Goods", "sub": "Leather", "stack": 20, "icon": 134252, "vendor": 1500},
    13510: {"name": "Flask of the Titans", "quality": 1, "ilvl": 60, "req": 50, "cls": "Consumable", "sub": "Flask", "stack": 5, "icon": 134842, "vendor": 5000},
    14344: {"name": "Large Brilliant Shard", "quality": 3, "ilvl": 58, "req": 0, "cls": "Trade Goods", "sub": "Enchanting", "stack": 20, "icon": 132882, "vendor": 0},
    11815: {"name": "Hand of Justice", "quality": 3, "ilvl": 58, "req": 53, "cls": "Armor", "sub": "Miscellaneous", "stack": 1, "icon": 134909, "vendor": 38500},
    8345:  {"name": "Wolfshead Helm", "quality": 3, "ilvl": 45, "req": 40, "cls": "Armor", "sub": "Leather", "stack": 1, "icon": 133134, "vendor": 18200},
}

FIXTURE_SPELLS: Dict[int, Dict[str, Any]] = {
    8921:  {"name": "Moonfire", "icon": 136096, "desc": "Burns the enemy for Arcane damage and causes additional Arcane damage over 12 sec."},
    2108:  {"name": "Leatherworking", "icon": 136247, "desc": "Craft leather armor and kits from hides and scales."},
    10662: {"name": "Wolfshead Helm", "icon": 133134, "desc": "Creates a Wolfshead Helm (Requires Rugged Leather, Thick Hide)."},
    2018:  {"name": "Blacksmithing", "icon": 136241, "desc": "Forge metal weapons and armor."},
    5185:  {"name": "Healing Touch", "icon": 136041, "desc": "Heals a friendly target for a large amount."},
    1126:  {"name": "Mark of the Wild", "icon": 136078, "desc": "Increases armor, all attributes, and all resistances for 30 min."},
}

_WOW_ENV_LUA = r"""
-- Full WoW 1.60.1 Forever client environment for 1:1 offline UI rendering & interaction.
CLIENT_VERSION, CLIENT_BUILD = "1.60.1", "71346"
LUA_ERRORS = {}
function geterrorhandler()
	return function(err)
		LUA_ERRORS[#LUA_ERRORS + 1] = tostring(err)
	end
end
function seterrorhandler() end

-- Clock & combat & input mode controls (toggled live from Python)
_UI_COMBAT = false
_UI_MOUSE = false
_UI_NOW = 1796550000
_UI_SHIFT = false
_UI_CTRL = false
_UI_ALT = false
_UI_CURSOR_X, _UI_CURSOR_Y = 0, 0

function InCombatLockdown() return _UI_COMBAT == true end
function IsShiftKeyDown() return _UI_SHIFT == true end
function IsControlKeyDown() return _UI_CTRL == true end
function IsAltKeyDown() return _UI_ALT == true end
function IsModifierKeyDown() return _UI_SHIFT or _UI_CTRL or _UI_ALT end
function GetCursorPosition() return _UI_CURSOR_X, _UI_CURSOR_Y end
function GetServerTime() return math.floor(_UI_NOW + GetTime()) end
function GetTimePreciseSec() return GetTime() end
function debugprofilestop() return CPU_MS() end
function time(t) if t then return os.time(t) end return GetServerTime() end
date = os.date
function issecretvalue() return false end
function GetLocale() return "enUS" end
function GetBuildInfo() return CLIENT_VERSION, CLIENT_BUILD, "Dec 14 2026", 16001 end
function GetPhysicalScreenSize() return UIParent._pw or UIParent:GetWidth(), UIParent._ph or UIParent:GetHeight() end
function GetScreenWidth() return UIParent:GetWidth() end
function GetScreenHeight() return UIParent:GetHeight() end
PixelUtil = {
	GetPixelToUIUnitFactor = function()
		local _, ph = GetPhysicalScreenSize()
		return 768 / (ph and ph > 0 and ph or 768)
	end,
	GetNearestPixelSize = function(uiUnitSize, layoutScale, minPixels)
		local _, ph = GetPhysicalScreenSize()
		local f = 768 / (ph and ph > 0 and ph or 768)
		local sc = (layoutScale and layoutScale > 0) and layoutScale or 1
		local px = math.floor((uiUnitSize * sc) / f + 0.5)
		if minPixels and px < minPixels then px = minPixels end
		return px * f / sc
	end,
}

-- Input interface style (drives WC.Mouse() directly!)
Enum = Enum or {}
Enum.InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 }
Enum.InputInterfaceStyle = { MouseAndKeyboard = 0, Gamepad = 1 }
Enum.UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 }
Enum.FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 }
Enum.FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 }
Enum.ItemQuality = { Poor = 0, Standard = 1, Good = 2, Rare = 3, Epic = 4, Legendary = 5 }
Enum.ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 }
Enum.CompressionMethod = { Deflate = 0, Zlib = 1, Gzip = 2 }
setmetatable(Enum, { __index = function(t, k)
	local sub = setmetatable({}, { __index = function() return 0 end })
	rawset(t, k, sub)
	return sub
end })

C_InputInterfaceStyle = {
	GetCurrentStyle = function()
		return _UI_MOUSE and Enum.InputDeviceInterfaceType.Mkb or Enum.InputDeviceInterfaceType.Gamepad
	end,
	GetCurrentInputInterfaceStyle = function()
		return _UI_MOUSE and Enum.InputInterfaceStyle.MouseAndKeyboard or Enum.InputInterfaceStyle.Gamepad
	end,
}
function IsModifiedClick(action)
	if action == "CHATLINK" then return _UI_SHIFT == true end
	return false
end
InputUtil = {
	IsGamepadUIEnabled = function() return not _UI_MOUSE end,
}

-- Gamepad focus manager (tracks real focusedFrame & FrameGlow so WC.IsFocused, FocusArt & WindowKeys work 1:1)
GamepadMode = {
	FrameControlsManager = {
		isUIFocused = true,
		focusedFrame = nil,
		SetFocus = function(self, f)
			local prev = self.focusedFrame
			if prev and prev ~= f and prev.FrameGlow then prev.FrameGlow:Hide() end
			self.focusedFrame = f
			self.isUIFocused = (f ~= nil)
			if f and f.FrameGlow and not _UI_MOUSE then f.FrameGlow:Show() end
		end,
		FrameShown = function() end,
		FrameHidden = function() end,
		GetFocusedFrame = function(self) return self.focusedFrame end,
		ClearFocus = function(self)
			if self.focusedFrame and self.focusedFrame.FrameGlow then self.focusedFrame.FrameGlow:Hide() end
			self.focusedFrame = nil
			self.isUIFocused = false
		end,
		RefreshFocus = function() end,
		SelectButton = function(self, b)
			if _UI_PAD_CURSOR == b then return end
			local was = _UI_PAD_CURSOR
			_UI_PAD_CURSOR = b
			if was then TRIGGER(was, "OnLeave") end
			if b then TRIGGER(b, "OnEnter") end
		end,
	},
}
SmartNavigation = {
	UpdateParent = function() end,
	SetTargetButtonForFrame = function() end,
	Pointer = CreateFrame("Frame"),
}
C_GamePad = {
	IsEnabled = function() return not _UI_MOUSE end,
	GetActiveDeviceID = function() return 1 end,
	GetDeviceMappedState = function() return { labelStyle = "Shapes", name = "DualSense", sticks = { { x = 0, y = 0 }, { x = 0, y = 0 } } } end,
	StickIndexToConfigName = function(i) return i == 0 and "Movement" or "Camera" end,
}
function GetBindingText(k) return tostring(k or "") end
function GetBindingAction() return "" end
function ClearOverrideBindings() end
function SetOverrideBinding() end
function SetOverrideBindingClick() end
function RegisterStateDriver(f, state, cond) f._drivers = f._drivers or {} f._drivers[state] = cond end
function UnregisterStateDriver(f, state) if f._drivers then f._drivers[state] = nil end end
function RegisterAttributeDriver(f, attr, cond) f._attrDrivers = f._attrDrivers or {} f._attrDrivers[attr] = cond end
function SecureHandlerSetFrameRef(f, label, ref) if f then f:SetAttribute("ref-" .. tostring(label), ref) end end
function SecureHandlerWrapScript() end
function SecureHandlerExecute() end
function GetMouseFoci() return _UI_MOUSE_FOCI or {} end
function GetMouseFocus() return (_UI_MOUSE_FOCI and _UI_MOUSE_FOCI[1]) or nil end

-- Common WoW utility globals
function Mixin(o, ...) for i = 1, select("#", ...) do for k, v in pairs((select(i, ...))) do o[k] = v end end return o end
function CreateFromMixins(...) return Mixin({}, ...) end
function CreateAndInitFromMixin(m, ...) local o = Mixin({}, m) if o.Init then o:Init(...) end return o end
function CreateColor(r, g, b, a)
	a = a or 1
	return {
		r = r, g = g, b = b, a = a,
		GetRGB = function(self) return self.r, self.g, self.b end,
		GetRGBA = function(self) return self.r, self.g, self.b, self.a end,
		GenerateHexColor = function(self)
			return ("%02x%02x%02x%02x"):format(
				math.floor((self.a or 1) * 255 + 0.5),
				math.floor((self.r or 0) * 255 + 0.5),
				math.floor((self.g or 0) * 255 + 0.5),
				math.floor((self.b or 0) * 255 + 0.5))
		end,
		WrapTextInColorCode = function(self, text)
			return "|c" .. self:GenerateHexColor() .. tostring(text or "") .. "|r"
		end,
	}
end
function CreateVector2D(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
function hooksecurefunc(a, b, c)
	if type(a) == "table" and type(b) == "string" and type(c) == "function" then
		local orig = a[b]
		if type(orig) == "function" then
			a[b] = function(...) local r = { orig(...) } c(...) return unpack(r) end
		end
	elseif type(a) == "string" and type(b) == "function" then
		local orig = _G[a]
		if type(orig) == "function" then
			_G[a] = function(...) local r = { orig(...) } b(...) return unpack(r) end
		end
	end
end
function securecall(f, ...) if type(f) == "string" then f = _G[f] end if f then return f(...) end end
function securecallfunction(f, ...) return f(...) end
function secureexecuterange(t, f, ...) for k, v in pairs(t) do f(k, v, ...) end end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function strsplit(sep, s, n)
	local out, from = {}, 1
	s = tostring(s or "")
	while true do
		local a, b = s:find(sep, from, true)
		if not a or (n and #out == n - 1) then out[#out + 1] = s:sub(from) break end
		out[#out + 1] = s:sub(from, a - 1)
		from = b + 1
	end
	return unpack(out)
end
function strjoin(sep, ...) return table.concat({ ... }, sep) end
function tContains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
function CopyTable(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end return o end
function tInvert(t) local o = {} for k, v in pairs(t) do o[v] = k end return o end
function PlaySound() end
function PlaySoundFile() return true, 1 end
SOUNDKIT = setmetatable({}, { __index = function() return 1 end })

-- Colors & quality tables
NORMAL_FONT_COLOR = CreateColor(1, 0.82, 0, 1)
HIGHLIGHT_FONT_COLOR = CreateColor(1, 1, 1, 1)
GRAY_FONT_COLOR = CreateColor(0.5, 0.5, 0.5, 1)
RED_FONT_COLOR = CreateColor(1, 0.1, 0.1, 1)
GREEN_FONT_COLOR = CreateColor(0.1, 1, 0.1, 1)
ITEM_QUALITY_COLORS = {
	[0] = { r = 0.62, g = 0.62, b = 0.62, hex = "|cff9d9d9d", color = CreateColor(0.62, 0.62, 0.62, 1) },
	[1] = { r = 1.00, g = 1.00, b = 1.00, hex = "|cffffffff", color = CreateColor(1, 1, 1, 1) },
	[2] = { r = 0.12, g = 1.00, b = 0.00, hex = "|cff1eff00", color = CreateColor(0.12, 1, 0, 1) },
	[3] = { r = 0.00, g = 0.44, b = 0.87, hex = "|cff0070dd", color = CreateColor(0, 0.44, 0.87, 1) },
	[4] = { r = 0.64, g = 0.21, b = 0.93, hex = "|cffa335ee", color = CreateColor(0.64, 0.21, 0.93, 1) },
	[5] = { r = 1.00, g = 0.50, b = 0.00, hex = "|cffff8000", color = CreateColor(1, 0.5, 0, 1) },
}
RAID_CLASS_COLORS = {
	WARRIOR = { r = 0.78, g = 0.61, b = 0.43, colorStr = "ffc79c6e" },
	DRUID   = { r = 1.00, g = 0.49, b = 0.04, colorStr = "ffff7d0a" },
	MAGE    = { r = 0.41, g = 0.80, b = 0.94, colorStr = "ff69ccf0" },
	PRIEST  = { r = 1.00, g = 1.00, b = 1.00, colorStr = "ffffffff" },
	ROGUE   = { r = 1.00, g = 0.96, b = 0.41, colorStr = "fffff569" },
	HUNTER  = { r = 0.67, g = 0.83, b = 0.45, colorStr = "ffabd473" },
	SHAMAN  = { r = 0.00, g = 0.44, b = 0.87, colorStr = "ff0070de" },
	WARLOCK = { r = 0.58, g = 0.51, b = 0.79, colorStr = "ff9482c9" },
	PALADIN = { r = 0.96, g = 0.55, b = 0.73, colorStr = "fff58cba" },
}

-- PanelTemplates & ButtonFrameTemplate helpers
function PanelTemplates_SetNumTabs(frame, numTabs)
	frame.numTabs = numTabs
	-- Match Blizzard SharedUIPanelTemplates.lua: focus glow sits a level under the first tab so idle plaques stand in front of it
	if frame.FrameGlow and frame.Tabs and frame.Tabs[1] then
		frame.FrameGlow:SetFrameLevel(math.max(0, frame.Tabs[1]:GetFrameLevel() - 1))
	end
end
function PanelTemplates_SetTab(frame, id) frame.selectedTab = id end
function PanelTemplates_GetSelectedTab(frame) return frame.selectedTab or 1 end
function PanelTemplates_UpdateTabs() end
function PanelTemplates_SelectTab(tab) tab._selected = true end
function PanelTemplates_DeselectTab(tab) tab._selected = false end
function ButtonFrameTemplate_HidePortrait(frame)
	if frame.PortraitContainer then frame.PortraitContainer:Hide() end
end
function CloseSpecialWindows() end
UIPanelWindows, UISpecialFrames, StaticPopupDialogs = {}, {}, {}
SlashCmdList, hash_SlashCmdList = {}, {}
EventRegistry = { RegisterCallback = function() end, UnregisterCallback = function() end, TriggerEvent = function() end }
Settings = {
	VarType = { Boolean = "boolean", String = "string", Number = "number" },
	Default = { True = true, False = false },
	RegisterCanvasLayoutCategory = function() return {} end,
	RegisterVerticalLayoutCategory = function() return {} end,
	RegisterAddOnCategory = function() end,
	RegisterAddOnSetting = function() return { SetValueChangedCallback = function() end } end,
	CreateCheckbox = function() return {} end,
	OpenToCategory = function() end,
}
C_GameRules = {
	IsHardcoreActive = function() return false end,
	IsSelfFoundActive = function() return false end,
	GetForeverExperiencePreset = function() return 0 end,
	GetCurrentGameModeRecordID = function() return 0 end,
}
function LoggingCombat() return false end
C_Traits = {
	GetConfigIDBySystemID = function() return nil end,
	GetConfigIDByTreeID = function() return nil end,
	GetConfigInfo = function() return nil end,
}
Constants = setmetatable({}, { __index = function(t, k)
	local sub = setmetatable({}, { __index = function() return 0 end })
	rawset(t, k, sub)
	return sub
end })
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5, FACTION_STANDING_LABEL6 = "Neutral", "Friendly", "Honored"
FACTION_STANDING_LABEL7, FACTION_STANDING_LABEL8 = "Revered", "Exalted"
EMPTY = "Empty"
TOOLTIP_UPDATE_TIME = 0.2
TOOLTIP_UNIT_LEVEL = "Level %s"
SLASH_CLEARTARGET1, SLASH_TARGET_EXACT1, SLASH_TARGET_MARKER1 = "/cleartarget", "/targetexact", "/tm"
NUM_BAG_SLOTS = 4
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
BACKPACK_CONTAINER = 0
AUCTION_DURATION_ONE = "12 Hours"
AUCTION_DURATION_TWO = "24 Hours"
AUCTION_DURATION_THREE = "48 Hours"

TooltipDataProcessor = { AddTooltipPostCall = function() end }
C_RestrictedActions = { IsAddOnRestrictionActive = function() return false end }
function IsLoggedIn() return true end
function GetNumGroupMembers() return 0 end
function IsInRaid() return false end
function IsInGroup() return false end
function UnitXP() return 0 end
function UnitXPMax() return 100000 end
function GetXPExhaustion() return 0 end
function GetProfessions() return 1, 2 end
function GetProfessionInfo(i)
	if i == 1 then return "Leatherworking", 136247, 300, 300, 0, 0, 165 end
	if i == 2 then return "Skinning", 134366, 300, 300, 0, 0, 393 end
end
function GetInstanceInfo() return "Kalimdor", "none", 0, "", 0, 0, false, 1, 0 end
function GetNumSkillLines() return 0 end
function GetSkillLineInfo() return nil end
function GetNumQuestLogEntries() return 0, 0 end
function GetQuestLogTitle() return nil end
function IsInInstance() return false, "none" end
function IsMounted() return false end
function IsFlying() return false end
function IsSwimming() return false end
function IsFalling() return false end
function GetUnitSpeed() return 0 end
function UnitIsDeadOrGhost() return false end
function UnitIsDead() return false end
function UnitIsGhost() return false end
function UnitOnTaxi() return false end
function UnitAffectingCombat() return _UI_COMBAT == true end
function GetBindLocation() return "Orgrimmar" end
function GetNumFactions() return 0 end
function GetFactionInfo() return nil end
function GetFactionInfoByID() return nil end
function GetQuestLink(id) return "|cffffff00|Hquest:" .. tostring(id) .. ":60|h[Quest " .. tostring(id) .. "]|h|r" end
function GetAddOnMemoryUsage() return 0 end
function UpdateAddOnMemoryUsage() end
function GetFramerate() return 60 end
function GetCoinTextureString(copper, size)
	copper = math.floor(tonumber(copper) or 0)
	size = size or 14
	local g = math.floor(copper / 10000)
	local s = math.floor(copper / 100) % 100
	local c = copper % 100
	local out = {}
	if g > 0 then out[#out + 1] = g .. "|TInterface\\MoneyFrame\\UI-GoldIcon:" .. size .. ":" .. size .. ":2:0|t" end
	if s > 0 or g > 0 then out[#out + 1] = s .. "|TInterface\\MoneyFrame\\UI-SilverIcon:" .. size .. ":" .. size .. ":2:0|t" end
	out[#out + 1] = c .. "|TInterface\\MoneyFrame\\UI-CopperIcon:" .. size .. ":" .. size .. ":2:0|t"
	return table.concat(out, " ")
end

-- Stock Blizzard frames referenced by addons
for _, n in ipairs({ "WorldFrame", "ItemRefTooltip", "Minimap", "MinimapCluster", "ChatFrame1",
	"DEFAULT_CHAT_FRAME", "ContainerFrameCombinedBags", "CharacterFrame", "AuctionHouseFrame",
	"MerchantFrame", "MailFrame", "SettingsPanel", "WorldMapFrame", "EditModeManagerFrame",
	"PlayerFrame", "TargetFrame", "MainMenuBar", "ChatFrame1EditBox", "GameMenuFrame" }) do
	local f = CreateFrame("Frame", n, UIParent)
	f:Hide()
end
DEFAULT_CHAT_FRAME.AddMessage = function() end
ChatFrame1.AddMessage = function() end
WorldMapFrame.ScrollContainer = CreateFrame("Frame", nil, WorldMapFrame)

-- Real visual MenuUtil popup menu builder (so right-click & Triangle menus render & click 1:1!)
_UI_ACTIVE_MENU = nil
MenuUtil = {}
function MenuUtil.CreateContextMenu(owner, generator)
	if _UI_ACTIVE_MENU then _UI_ACTIVE_MENU:Hide() end
	local items = {}
	local rootDesc = {
		CreateTitle = function(_, text) items[#items + 1] = { kind = "title", text = text } end,
		CreateDivider = function() items[#items + 1] = { kind = "divider" } end,
		CreateButton = function(_, text, fn)
			local btn = { kind = "button", text = text, fn = fn, enabled = true }
			function btn:SetEnabled(v) self.enabled = not not v end
			items[#items + 1] = btn
			return btn
		end,
		CreateRadio = function(_, text, isSel, setSel, val)
			local btn = { kind = "button", text = (isSel and isSel(val) and "* " or "  ") .. text,
				fn = function() if setSel then setSel(val) end end, enabled = true }
			items[#items + 1] = btn
			return btn
		end,
		CreateCheckbox = function(_, text, isSel, setSel)
			local btn = { kind = "button", text = (isSel and isSel() and "[x] " or "[ ] ") .. text,
				fn = function() if setSel then setSel() end end, enabled = true }
			items[#items + 1] = btn
			return btn
		end,
	}
	if generator then generator(owner, rootDesc) end
	if #items == 0 then return nil end

	local menu = CreateFrame("Frame", "WCOfflineContextMenu", UIParent)
	menu:SetFrameStrata("TOOLTIP")
	menu:SetFrameLevel(100)
	menu:EnableMouse(true)
	menu:SetBackdrop({
		bgFile = [[Interface\Tooltips\UI-Tooltip-Background]],
		edgeFile = [[Interface\DialogFrame\UI-DialogBox-Border]],
		tile = true, tileSize = 16, edgeSize = 12,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	})
	menu:SetBackdropColor(0.06, 0.07, 0.10, 0.96)
	menu:SetBackdropBorderColor(0.80, 0.66, 0.34, 1.0)
	local y, maxW = -8, 160
	menu._buttons = {}
	for _, it in ipairs(items) do
		if it.kind == "divider" then
			local sep = menu:CreateTexture(nil, "ARTWORK")
			sep:SetColorTexture(0.55, 0.45, 0.25, 0.45)
			sep:SetHeight(1)
			sep:SetPoint("TOPLEFT", menu, "TOPLEFT", 8, y - 3)
			sep:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -8, y - 3)
			y = y - 7
		elseif it.kind == "title" then
			local fs = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
			fs:SetPoint("TOPLEFT", menu, "TOPLEFT", 12, y)
			fs:SetText(tostring(it.text or ""))
			maxW = math.max(maxW, (fs:GetUnboundedStringWidth() or 80) + 24)
			y = y - 20
		else
			local b = CreateFrame("Button", nil, menu)
			b:SetHeight(24)
			b:EnableMouse(true)
			b:SetPoint("TOPLEFT", menu, "TOPLEFT", 6, y)
			b:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -6, y)
			local hl = b:CreateTexture(nil, "HIGHLIGHT")
			hl:SetColorTexture(0.95, 0.78, 0.32, 0.22)
			hl:SetAllPoints(b)
			local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			fs:SetPoint("LEFT", b, "LEFT", 8, 0)
			fs:SetJustifyH("LEFT")
			fs:SetText(tostring(it.text or ""))
			if not it.enabled then fs:SetTextColor(0.5, 0.5, 0.5, 1) end
			maxW = math.max(maxW, (fs:GetUnboundedStringWidth() or 80) + 32)
			b:SetScript("OnClick", function()
				menu:Hide()
				_UI_ACTIVE_MENU = nil
				if it.enabled and it.fn then it.fn() end
			end)
			menu._buttons[#menu._buttons + 1] = b
			y = y - 24
		end
	end
	menu:SetSize(maxW, -y + 8)
	if owner and owner.GetRight then
		menu:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
	else
		menu:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	end
	menu:Show()
	_UI_ACTIVE_MENU = menu
	return menu
end

-- Character & world fixture state (Orgrimmar, Level 60 Tauren Druid, Horde)
function UnitName(u) if u == "player" then return "Kaelor", "Nightslayer" end end
function UnitFullName(u) if u == "player" then return "Kaelor", "Nightslayer" end end
function GetRealmName() return "Nightslayer" end
function GetNormalizedRealmName() return "Nightslayer" end
function UnitFactionGroup(u) if u == "player" or u == "npc" then return "Horde", "Horde" end end
function UnitClass(u) if u == "player" then return "Druid", "DRUID", 11 end end
function UnitRace(u) if u == "player" then return "Tauren", "Tauren", 6 end end
function UnitLevel(u) if u == "player" then return 60 end return 60 end
function UnitGUID(u) if u == "player" then return "Player-5827-00000001" end end
function UnitExists(u) return u == "player" or u == "npc" end
function UnitHealth() return 4200 end
function UnitHealthMax() return 4200 end
function UnitPosition() return 1629.0, -4373.0, 31.0, 1 end
function GetPlayerFacing() return 0.9 end
function GetZoneText() return "Orgrimmar" end
function GetSubZoneText() return "Valley of Strength" end
function GetMoney() return 4821540 end
function GetCVar(name)
	if name == "nameplateMaxDistance" then return "45" end
	if name == "nameplateShowFriendlyNpcs" or name == "nameplateShowEnemies"
		or name == "nameplateShowEnemyMinus" or name == "nameplateShowAll"
		or name == "nameplateShowOffscreen" then
		return "1"
	end
	return "0"
end
function GetCVarBool() return false end
C_CVar = { GetCVar = GetCVar, GetCVarBool = GetCVarBool, SetCVar = function() end }

-- C_AddOns
_LOADED_ADDONS = {}
C_AddOns = {
	IsAddOnLoaded = function(n) return _LOADED_ADDONS[n] == true, _LOADED_ADDONS[n] == true end,
	GetAddOnMetadata = function() return "1.0" end,
	DoesAddOnExist = function(n) return _LOADED_ADDONS[n] == true end,
	GetNumAddOns = function() return 0 end,
	GetAddOnInfo = function(n) return n, n, "", true, _LOADED_ADDONS[n] and "INSECURE" or "MISSING", false end,
	GetAddOnEnableState = function(n) return _LOADED_ADDONS[n] and 2 or 0 end,
	IsAddOnLoadOnDemand = function() return false end,
	LoadAddOn = function(n) return _LOADED_ADDONS[n] == true end,
}

-- Calendar, Taxi, AreaPOI, Creature, TradeSkill, Quest, Currency, SpellBook
C_Calendar = {
	OpenCalendar = function() end,
	GetMonthInfo = function() return { month = 12, year = 2026, numDays = 31 } end,
	GetNumDayEvents = function() return 0 end,
	GetDayEvent = function() return nil end,
}
C_Reputation = {
	GetNumFactions = function() return 0 end,
	GetFactionDataByIndex = function() return nil end,
}
C_TaxiMap = { GetTaxiNodesForMap = function() return {} end, ShouldMapShowTaxiNodes = function() return false end }
C_AreaPoiInfo = { GetAreaPOIInfo = function() return nil end, GetAreaPOIForMap = function() return {} end }
C_PlayerInteractionManager = {
	IsInteractingWithNpcOfType = function() return false end,
	GetInteractionType = function() return nil end,
}
C_CreatureInfo = {
	GetCreatureTypeInfo = function(id)
		local names = { [1] = "Beast", [2] = "Dragonkin", [3] = "Demon", [4] = "Elemental", [6] = "Undead", [7] = "Humanoid", [10] = "Not specified" }
		return { name = names[id] or "Humanoid" }
	end,
	GetClassInfo = function(id)
		local cls = { [1] = "Warrior", [11] = "Druid", [8] = "Mage", [4] = "Rogue", [5] = "Priest" }
		return { className = cls[id] or "Druid" }
	end,
}
C_TradeSkillUI = {
	GetTradeSkillDisplayName = function(line)
		local names = { [165] = "Leatherworking", [171] = "Alchemy", [164] = "Blacksmithing", [185] = "Cooking", [356] = "Fishing", [333] = "Enchanting" }
		return names[line] or ("Skill " .. tostring(line))
	end,
}
C_QuestLine = { GetQuestLineInfo = function() return nil end, RequestQuestLinesForMap = function() end }
C_CurrencyInfo = { GetCurrencyInfo = function(id) return { name = "Honor", iconFileID = 132485 } end }
C_SpellBook = { GetNumSpellBookSkillLines = function() return 0 end, GetSpellBookItemInfo = function() return nil end }
C_TooltipInfo = {
	GetHyperlink = function(link)
		local cid = tonumber(tostring(link or ""):match("^unit:Creature%-0%-0%-0%-0%-(%d+)"))
		if cid and FIXTURE_NPCS and FIXTURE_NPCS[cid] then
			local npc = FIXTURE_NPCS[cid]
			return { lines = { { leftText = npc.name, type = 2 }, { leftText = npc.title or ("Level " .. tostring(npc.level or 60)), type = 0 } } }
		end
		return nil
	end,
}

-- Quests
FIXTURE_QUESTS = {
	[8318] = { title = "Secret Communication", on = true, ready = false, objectives = { { text = "6/10 Encrypted Twilight Texts", finished = false } } },
	[8284] = { title = "The Twilight Mystery", on = true, ready = true, objectives = { { text = "8/8 Twilight Tablet Fragments", finished = true } } },
	[8304] = { title = "Dearest Natalia", on = false, ready = false, done = true, objectives = {} },
}
C_QuestLog = {
	GetNumQuestLogEntries = function() return 0, 0 end,
	GetInfo = function() return nil end,
	GetAllCompletedQuestIDs = function() return { 8304 } end,
	IsQuestFlaggedCompleted = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].done == true or false end,
	GetTitleForQuestID = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].title or ("Quest " .. tostring(id)) end,
	ReadyForTurnIn = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].ready == true or false end,
	IsOnQuest = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].on == true or false end,
	GetLogIndexForQuestID = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].on and 1 or nil end,
	RequestLoadQuestByID = function() end,
	GetQuestObjectives = function(id) return FIXTURE_QUESTS[id] and FIXTURE_QUESTS[id].objectives or {} end,
}

-- Spells & Items backed by FIXTURE_ITEMS / FIXTURE_SPELLS (populated from Python)
function IsSpellKnown(id) return FIXTURE_SPELLS and FIXTURE_SPELLS[id] ~= nil end
C_Spell = {
	GetSpellName = function(id) local s = FIXTURE_SPELLS and FIXTURE_SPELLS[id] return s and s.name or ("Spell " .. tostring(id)) end,
	GetSpellTexture = function(id) local s = FIXTURE_SPELLS and FIXTURE_SPELLS[id] return s and s.icon or 136096 end,
	GetSpellDescription = function(id) local s = FIXTURE_SPELLS and FIXTURE_SPELLS[id] return s and s.desc or "" end,
	GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
	IsSpellDataCached = function() return true end,
	RequestLoadSpellData = function() end,
}
function GetSpellInfo(id)
	local s = FIXTURE_SPELLS and FIXTURE_SPELLS[id]
	if not s then return nil end
	return s.name, "", s.icon, 0, 0, 0, id
end

-- Bags / Inventory / Mail / Auction House fixtures
FIXTURE_BAGS = {
	[0] = {
		[1] = { id = 8170, count = 20 },
		[2] = { id = 14047, count = 20 },
		[3] = { id = 13468, count = 3 },
		[4] = { id = 13444, count = 5 },
		[5] = { id = 10620, count = 10 },
		[6] = { id = 15417, count = 8 },
		[7] = { id = 12363, count = 2 },
	},
}
function GetInventoryItemID(_, slot) return slot == 16 and 11815 or nil end
function GetInventoryItemLink(_, slot) return slot == 16 and "|cff0070dd|Hitem:11815|h[Hand of Justice]|h|r" or nil end

C_Item = {
	IsItemDataCachedByID = function() return true end,
	RequestLoadItemDataByID = function() end,
	GetItemNameByID = function(id) local it = FIXTURE_ITEMS and FIXTURE_ITEMS[id] return it and it.name or nil end,
	GetItemIconByID = function(id) local it = FIXTURE_ITEMS and FIXTURE_ITEMS[id] return it and it.icon or 134400 end,
	GetItemQualityByID = function(id) local it = FIXTURE_ITEMS and FIXTURE_ITEMS[id] return it and it.quality or 1 end,
	GetItemQualityColor = function(q)
		local c = ITEM_QUALITY_COLORS[q or 1] or ITEM_QUALITY_COLORS[1]
		return c.r, c.g, c.b, c.hex
	end,
	GetDetailedItemLevelInfo = function(id) local it = FIXTURE_ITEMS and FIXTURE_ITEMS[id] return it and it.ilvl or 50 end,
	GetItemInfo = function(id)
		local nid = tonumber(id)
		if not nid and type(id) == "string" then nid = tonumber(id:match("item:(%d+)")) end
		local it = nid and FIXTURE_ITEMS and FIXTURE_ITEMS[nid]
		if not it then return nil end
		local q = ITEM_QUALITY_COLORS[it.quality or 1] or ITEM_QUALITY_COLORS[1]
		local link = q.hex .. "|Hitem:" .. nid .. "|h[" .. it.name .. "]|h|r"
		return it.name, link, it.quality, it.ilvl, it.req, it.cls, it.sub, it.stack, "", it.icon, it.vendor
	end,
	GetItemInfoInstant = function(id)
		local it = FIXTURE_ITEMS and FIXTURE_ITEMS[tonumber(id) or 0]
		if not it then return id, "Trade Goods", "Other", "", 134400, 7, 0 end
		return tonumber(id), it.cls, it.sub, "", it.icon, 7, 0
	end,
	GetItemCount = function(id, bank)
		local total = 0
		for _, bag in pairs(FIXTURE_BAGS) do
			for _, slot in pairs(bag) do
				if slot.id == id then total = total + slot.count end
			end
		end
		if bank and id == 8170 then total = total + 40 end
		return total
	end,
	DoesItemExist = function(loc)
		if not loc then return false end
		local b = FIXTURE_BAGS[loc.bagID]
		return b ~= nil and b[loc.slotIndex] ~= nil
	end,
	DoesItemExistByID = function(id)
		return FIXTURE_ITEMS and FIXTURE_ITEMS[tonumber(id) or 0] ~= nil
	end,
	GetItemGUID = function(loc)
		if not loc then return nil end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		if not e then return nil end
		return ("Item-5827-0-%d-%d-%d"):format(loc.bagID, loc.slotIndex, e.id)
	end,
	IsLocked = function() return false end,
	IsBound = function() return false end,
}
ItemLocation = {
	CreateFromBagAndSlot = function(_, bag, slot) return { bagID = bag, slotIndex = slot } end,
}
Item = {
	CreateFromItemID = function(_, id)
		return {
			itemID = id,
			ContinueOnItemLoad = function(_, fn) if fn then fn() end end,
			IsItemDataCached = function() return true end,
		}
	end,
	CreateFromBagAndSlot = function(_, bag, slot)
		local b = FIXTURE_BAGS[bag]
		local e = b and b[slot]
		return {
			itemID = e and e.id or 0,
			ContinueOnItemLoad = function(_, fn) if fn then fn() end end,
			IsItemDataCached = function() return true end,
		}
	end,
}
C_Container = {
	GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
	GetContainerNumFreeSlots = function(b) return b == 0 and 9 or 0 end,
	GetContainerItemID = function(b, s) local bag = FIXTURE_BAGS[b] return bag and bag[s] and bag[s].id or nil end,
	GetContainerItemInfo = function(b, s)
		local bag = FIXTURE_BAGS[b]
		local e = bag and bag[s]
		if not e then return nil end
		local it = FIXTURE_ITEMS[e.id] or {}
		return {
			itemID = e.id, stackCount = e.count, iconFileID = it.icon or 134400,
			quality = it.quality or 1, isLocked = false, isBound = false, hasLoot = false,
			hyperlink = "|cffffffff|Hitem:" .. e.id .. "|h[" .. (it.name or "Item") .. "]|h|r",
		}
	end,
	GetItemCooldown = function() return 0, 0, 1 end,
	GetBagName = function(b) return b == 0 and "Backpack" or nil end,
	GetContainerItemEquipmentSetInfo = function() return false end,
	GetContainerItemQuestInfo = function() return { isQuestItem = false, questID = nil, isActive = false } end,
}

-- Auction House & Mailbox live fixtures (Counter Sell/Buy/Posts/Bids/Inbox/Send!)
_UI_POSTED = {}
_UI_BOUGHT = {}
C_AuctionHouse = {
	IsThrottledMessageSystemReady = function() return true end,
	IsSellItemValid = function() return true end,
	SupportsCopperValues = function() return true end,
	GetItemCommodityStatus = function() return Enum.ItemCommodityStatus.Item end,
	MakeItemKey = function(id, ilvl, suf) return { itemID = id, itemLevel = ilvl or 0, itemSuffix = suf or 0 } end,
	GetItemKeyFromItem = function(loc)
		if not loc then return nil end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		if not e then return nil end
		return { itemID = e.id, itemLevel = 0, itemSuffix = 0 }
	end,
	GetAvailablePostCount = function(loc)
		if not loc then return 0 end
		local b = FIXTURE_BAGS[loc.bagID]
		local e = b and b[loc.slotIndex]
		return e and e.count or 0
	end,
	GetItemKeyInfo = function(key)
		local it = key and FIXTURE_ITEMS[key.itemID]
		if not it then return nil end
		return { itemName = it.name, quality = it.quality, iconFileID = it.icon, isCommodity = false, isEquipment = false }
	end,
	GetPostItemDeposit = function() return 350 end,
	CalculateItemDeposit = function() return 350 end,
	CalculateCommodityDeposit = function() return 350 end,
	PostItem = function(loc, dur, qty, bid, buyout)
		local bag = FIXTURE_BAGS[loc.bagID]
		local e = bag and bag[loc.slotIndex]
		_UI_POSTED[#_UI_POSTED + 1] = { itemID = e and e.id, qty = qty, bid = bid, buyout = buyout, dur = dur }
		C_Timer.After(0, function() FIRE("AUCTION_HOUSE_AUCTION_CREATED", 7000 + #_UI_POSTED) end)
		return true
	end,
	PostCommodity = function(loc, dur, qty, unitPrice)
		local bag = FIXTURE_BAGS[loc.bagID]
		local e = bag and bag[loc.slotIndex]
		_UI_POSTED[#_UI_POSTED + 1] = { itemID = e and e.id, qty = qty, unitPrice = unitPrice, dur = dur }
		C_Timer.After(0, function() FIRE("AUCTION_HOUSE_AUCTION_CREATED", 7000 + #_UI_POSTED) end)
		return true
	end,
	HasSearchResults = function() return false end,
	SendBrowseQuery = function() end,
	SendSearchQuery = function(key)
		if key then
			C_Timer.After(0, function()
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
				FIRE("ITEM_SEARCH_RESULTS_UPDATED", key)
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
				FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			end)
		end
	end,
	RefreshItemSearchResults = function(key)
		if key then
			C_Timer.After(0, function()
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
				FIRE("ITEM_SEARCH_RESULTS_UPDATED", key)
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
				FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			end)
		end
	end,
	RefreshCommoditySearchResults = function(id)
		if id then
			C_Timer.After(0, function()
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
				FIRE("COMMODITY_SEARCH_RESULTS_UPDATED", id)
				FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
				FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
			end)
		end
	end,
	GetNumBrowseResults = function() return 0 end,
	GetBrowseResults = function() return {} end,
	HasFullBrowseResults = function() return true end,
	HasFullItemSearchResults = function() return true end,
	HasFullOwnedAuctionResults = function() return true end,
	HasFullBidResults = function() return true end,
	GetNumItemSearchResults = function(key)
		if not key then return 0 end
		return 3
	end,
	GetItemSearchResultsQuantity = function(key)
		if not key then return 0 end
		return 50
	end,
	GetItemSearchResultInfo = function(key, idx)
		local id = key and key.itemID or 8170
		local baseMap = { [8170] = 1435, [14047] = 1190, [13468] = 885000, [13452] = 48000, [13444] = 24500, [10620] = 4200, [12363] = 485000, [15417] = 85000 }
		local base = baseMap[id] or 1500
		local mult = ({ 1.0, 1.06, 1.14 })[idx] or 1.2
		local each = math.floor(base * mult)
		local qtys = { 20, 10, 20 }
		return {
			auctionID = 9000 + id * 10 + idx, itemKey = key, quantity = qtys[idx] or 5,
			buyoutAmount = each,
			minBid = math.floor(each * 0.9),
			timeLeft = 2, containsOwnerItem = false, owners = { "Grommash" },
		}
	end,
	PlaceBid = function(aid, amt) _UI_BOUGHT[#_UI_BOUGHT + 1] = { auctionID = aid, amount = amt } end,
	GetOwnedAuctions = function()
		return {
			{ auctionID = 5001, itemKey = { itemID = 8170 }, quantity = 20, buyoutAmount = 29000, status = 0, timeLeftSeconds = 28800 },
			{ auctionID = 5002, itemKey = { itemID = 14047 }, quantity = 20, buyoutAmount = 24000, status = 0, timeLeftSeconds = 14400 },
		}
	end,
	GetNumOwnedAuctions = function() return 2 end,
	GetOwnedAuctionInfo = function(i) return C_AuctionHouse.GetOwnedAuctions()[i] end,
	GetBids = function()
		return {
			{ auctionID = 6001, itemKey = { itemID = 13468 }, quantity = 1, bidAmount = 820000, buyoutAmount = 950000, timeLeftSeconds = 3600 },
		}
	end,
	GetNumBids = function() return 1 end,
	GetBidInfo = function(i) return C_AuctionHouse.GetBids()[i] end,
	CancelAuction = function() end,
	QueryOwnedAuctions = function()
		C_Timer.After(0, function()
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
			FIRE("OWNED_AUCTIONS_UPDATED")
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
			FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end)
	end,
	QueryBids = function()
		C_Timer.After(0, function()
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
			FIRE("BIDS_UPDATED")
			FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
			FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
		end)
	end,
	CloseAuctionHouse = function() end,
}

-- Mailbox API
local MAIL_ITEMS = {
	{ sender = "Auction House", subject = "Auction successful: Rugged Leather (20)", money = 27550, cod = 0, days = 29.5, items = 0, read = false },
	{ sender = "Auction House", subject = "Auction won: Black Lotus", money = 0, cod = 0, days = 28.2, items = 1, read = false, itemID = 13468, count = 1 },
	{ sender = "Thrag", subject = "Raid consumables for BWL", money = 50000, cod = 0, days = 18.0, items = 1, read = true, itemID = 13452, count = 5 },
}
function GetInboxNumItems() return #MAIL_ITEMS, #MAIL_ITEMS end
function GetInboxHeaderInfo(i)
	local m = MAIL_ITEMS[i]
	if not m then return end
	return nil, nil, m.sender, m.subject, m.money, m.cod, m.days, m.items, m.read, false, false, false, false
end
function GetInboxItem(i, slot)
	local m = MAIL_ITEMS[i]
	if not (m and m.itemID and slot == 1) then return end
	local it = FIXTURE_ITEMS[m.itemID]
	return it.name, m.itemID, it.icon, m.count, it.quality, true
end
function GetInboxItemLink(i, slot)
	local m = MAIL_ITEMS[i]
	if not (m and m.itemID and slot == 1) then return end
	local it = FIXTURE_ITEMS[m.itemID]
	return "|cffffffff|Hitem:" .. m.itemID .. "|h[" .. it.name .. "]|h|r"
end
function CheckInbox() end
function GetSendMailMoney() return 0 end
function GetSendMailItem() return nil end
function SendMail() end

-- C_Map backed by real UiMap + UiMapAssignment tables (injected from Python)
_PLAYER_MAP = 1454 -- Orgrimmar
_PLAYER_X, _PLAYER_Y = 0.52, 0.64
C_Map = {
	GetBestMapForUnit = function(u) if u == "player" then return _PLAYER_MAP end end,
	GetPlayerMapPosition = function(m, u)
		if m == _PLAYER_MAP then
			return { x = _PLAYER_X, y = _PLAYER_Y, GetXY = function() return _PLAYER_X, _PLAYER_Y end }
		end
	end,
	GetMapInfo = function(m)
		local u = UIMAPS and UIMAPS[m]
		if u then return { mapID = m, name = u.name, mapType = u.type, parentMapID = u.parent } end
		return nil
	end,
	GetMapWorldSize = function(m)
		local u = UIMAPS and UIMAPS[m]
		if u and u.inst then return u.left - u.right, u.top - u.bottom end
		return 0, 0
	end,
	GetMapChildrenInfo = function(m)
		local out = {}
		if UIMAPS then
			for id, u in pairs(UIMAPS) do
				if u.parent == m then
					out[#out + 1] = { mapID = id, name = u.name, mapType = u.type, parentMapID = u.parent }
				end
			end
		end
		return out
	end,
	GetMapArtLayers = function(m)
		return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } }
	end,
	GetMapArtLayerTextures = function() return {} end,
	GetMapArtID = function() return nil end,
	GetWorldPosFromMapPos = function(m, p)
		local u = UIMAPS and UIMAPS[m]
		if not (u and u.inst) then return end
		local wx = u.top - p.y * (u.top - u.bottom)
		local wy = u.left - p.x * (u.left - u.right)
		return u.inst, { x = wx, y = wy, GetXY = function() return wx, wy end }
	end,
	GetMapRectOnMap = function(m, on)
		local a, b = UIMAPS and UIMAPS[m], UIMAPS and UIMAPS[on]
		if not (a and b and a.inst and b.inst == a.inst) then return end
		local w, h = b.left - b.right, b.top - b.bottom
		return (b.left - a.left) / w, (b.left - a.right) / w, (b.top - a.top) / h, (b.top - a.bottom) / h
	end,
	GetMapInfoAtPosition = function(m)
		return C_Map.GetMapInfo(m)
	end,
	GetMapHighlightInfoAtPosition = function() return nil end,
	GetAreaInfo = function(a)
		local areas = { [1637] = "Orgrimmar", [1377] = "Silithus", [14] = "Durotar" }
		return areas[a]
	end,
}
"""

_FIXTURE_SEED_LUA = r"""
-- Seed realistic SavedVariables & runtime fixtures across Chat, Panel, Compendium, Counter & Errands.
-- Called AFTER addons load and ADDON_LOADED/PLAYER_LOGIN fire so all tables & frames are live.

FIXTURE_NPCS = {
	[3313] = { name = "Trak'gen", title = "General Goods", level = 50, x = 0.50, y = 0.62, kind = "vendor", general = true },
	[3315] = { name = "Tor'phan", title = "Cloth & Leather Armor Merchant", level = 50, x = 0.54, y = 0.66, kind = "vendor", repair = true },
	[8719] = { name = "Auctioneer Thathung", title = "Auctioneer", level = 55, x = 0.55, y = 0.63, kind = "auction" },
	[3310] = { name = "Doras", title = "Wind Rider Master", level = 55, x = 0.45, y = 0.64, kind = "flight" },
	[6929] = { name = "Innkeeper Gryshka", title = "Innkeeper", level = 50, x = 0.54, y = 0.68, kind = "inn" },
	[3365] = { name = "Karolek", title = "Master Leatherworker", level = 55, x = 0.62, y = 0.45, kind = "trainer" },
	[3353] = { name = "Grezz Ragefist", title = "Warrior Trainer", level = 60, x = 0.79, y = 0.31, kind = "class_trainer" },
	[3342] = { name = "Shan'ti", title = "Reagents", level = 50, x = 0.48, y = 0.53, kind = "reagents" },
	[11737] = { name = "Stonelash Flayer", title = "Silithid", level = 58, x = 0.44, y = 0.52, kind = "hostile" },
}

-- 1. Seed WowCompanionMarketDB in the exact Market.lua schema (scans + history[house].times/items)
local function seedMarket()
	WowCompanionMarketDB = WowCompanionMarketDB or {}
	local now = GetServerTime()
	local itemPrices = {
		[8170]  = { base = 1435, spread = 420, vol = 1800 },
		[14047] = { base = 1190, spread = 240, vol = 2200 },
		[13468] = { base = 885000, spread = 95000, vol = 18 },
		[13452] = { base = 48000, spread = 6500, vol = 120 },
		[13444] = { base = 24500, spread = 3200, vol = 240 },
		[10620] = { base = 4200, spread = 600, vol = 600 },
		[12363] = { base = 485000, spread = 45000, vol = 24 },
		[15417] = { base = 85000, spread = 12000, vol = 45 },
	}
	local times, histItems, latestItems = {}, {}, {}
	local nScans = 44
	for s = nScans, 0, -1 do
		local st = now - s * 14400 - 2040
		times[#times + 1] = st
	end
	for id, spec in pairs(itemPrices) do
		local recs = {}
		for idx, st in ipairs(times) do
			local wave = math.sin(idx * 0.43 + id * 0.1) * spec.spread + math.cos(idx * 0.19) * (spec.spread * 0.35)
			local low = math.max(100, math.floor(spec.base + wave))
			local stock = math.max(5, math.floor(spec.vol * (0.7 + 0.4 * math.abs(math.cos(idx * 0.3 + id)))))
			local gone = math.max(1, math.floor(stock * (0.12 + 0.25 * math.abs(math.sin(idx * 0.65 + id)))))
			local eligible = math.max(gone, math.floor(stock * 0.6))
			-- Market.lua written() format: taken,low,each:units,eligible,stock,gap
			recs[#recs + 1] = ("%d,%d,%d:%d,%d,%d,%d"):format(st, low, low, gone, eligible, stock, 14400)
		end
		histItems[id] = table.concat(recs, ";")
		local p = spec.base
		-- Latest scan listings string: count,buyout,band;...
		latestItems[id] = ("20,%d,3;20,%d,3;10,%d,2"):format(p * 20, math.floor(p * 1.06) * 20, math.floor(p * 1.12) * 10)
	end
	WowCompanionMarketDB.history = { Horde = { times = times, items = histItems } }
	WowCompanionMarketDB.scans = { { house = "Horde", taken = times[#times], bands = 4, items = latestItems } }
	WowCompanionMarketDB.where = { Horde = { map = 1454, x = 55, y = 63 } }
end

-- 2. Seed HarvestDB journal chunks using exact Harvest.Model.Line schema (Orgrimmar 1454 & Silithus 1451)
local function seedHarvest()
	local now = GetServerTime()
	HarvestCharacterDB = HarvestCharacterDB or { id = "Kaelor-Nightslayer" }
	HarvestDB = HarvestDB or { on = true, seq = 1, chunks = {}, install = "offline-fixture", manifest = {} }
	local recs = {
		{ kind = "session", schema = (Harvest and Harvest.SCHEMA) or 31, time = now - 1440,
			character = "Kaelor-Nightslayer", faction = "Horde", class = 11, race = 6, level = 60,
			instance = "none", start = "login",
			nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
			nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
			nameplateShowOffscreen = "1", nameplateMaxDistance = "45" },
		-- Orgrimmar vendors, repair, mailbox, bank, auction, flight, inn, trainers, reagents (x,y in 0..1000 permille)
		{ kind = "unit", t = 10, via = "target", npc = 3313, level = 50, reaction = 5, map = 1454, x = 500, y = 620, ctype = 7 },
		{ kind = "vendor", t = 12, npc = 3313, map = 1454, x = 500, y = 620, hid = 0, reaction = 5, repair = false,
			rows = { { item = 13444, price = 1200, stack = 1, stock = -1, usable = true }, { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
		{ kind = "unit", t = 14, via = "target", npc = 3315, level = 50, reaction = 5, map = 1454, x = 540, y = 660, ctype = 7 },
		{ kind = "vendor", t = 15, npc = 3315, map = 1454, x = 540, y = 660, hid = 0, reaction = 5, repair = true,
			rows = { { item = 8170, price = 500, stack = 1, stock = -1, usable = true } } },
		{ kind = "unit", t = 16, via = "target", npc = 8719, level = 55, reaction = 5, map = 1454, x = 550, y = 630, ctype = 7 },
		{ kind = "interaction", t = 16, what = "auction", src = "npc", id = 8719, map = 1454, x = 550, y = 630 },
		{ kind = "interaction", t = 17, what = "mail", src = "object", id = 142094, map = 1454, x = 510, y = 660 },
		{ kind = "unit", t = 18, via = "target", npc = 3310, level = 55, reaction = 5, map = 1454, x = 450, y = 640, ctype = 7 },
		{ kind = "interaction", t = 18, what = "taxi", src = "npc", id = 3310, map = 1454, x = 450, y = 640 },
		{ kind = "unit", t = 19, via = "target", npc = 6929, level = 50, reaction = 5, map = 1454, x = 540, y = 680, ctype = 7 },
		{ kind = "interaction", t = 19, what = "inn", src = "npc", id = 6929, map = 1454, x = 540, y = 680 },
		{ kind = "unit", t = 20, via = "target", npc = 3365, level = 55, reaction = 5, map = 1454, x = 620, y = 450, ctype = 7 },
		{ kind = "trainer", t = 20, npc = 3365, map = 1454, x = 620, y = 450, filtered = false, hid = 0, reaction = 5, type = "TRADESKILL",
			rows = { { spell = 10662, cost = 5000, level = 40, state = "available", item = 8345 } } },
		{ kind = "unit", t = 21, via = "target", npc = 3353, level = 60, reaction = 5, map = 1454, x = 790, y = 310, ctype = 7 },
		{ kind = "trainer", t = 21, npc = 3353, map = 1454, x = 790, y = 310, filtered = false, hid = 0, reaction = 5, type = "CLASS",
			rows = { { spell = 8921, cost = 10000, level = 50, state = "available" } } },
		{ kind = "unit", t = 22, via = "target", npc = 3342, level = 50, reaction = 5, map = 1454, x = 480, y = 530, ctype = 7 },
		{ kind = "vendor", t = 22, npc = 3342, map = 1454, x = 480, y = 530, hid = 0, reaction = 5, repair = false,
			rows = { { item = 13468, price = 2500, stack = 1, stock = -1, usable = true } } },
		-- Silithus hostile creature + kills + loot + skinning Rugged Leather + quests
		{ kind = "unit", t = 30, via = "target", npc = 11737, level = 58, reaction = 2, map = 1451, x = 440, y = 520, ctype = 1 },
		{ kind = "kill", t = 35, k = 1, npc = 11737, group = 0, map = 1451, x = 440, y = 520 },
		{ kind = "loot", t = 36, window = "corpse", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
			copper = 425, items = { [8170] = 2, [14047] = 1 } },
		{ kind = "loot", t = 40, window = "skin", src = "npc", id = 11737, k = 1, group = 0, map = 1451, x = 440, y = 520,
			copper = 0, items = { [8170] = 1 } },
		{ kind = "kill", t = 42, k = 2, npc = 11737, group = 0, map = 1451, x = 460, y = 550 },
		{ kind = "loot", t = 43, window = "corpse", src = "npc", id = 11737, k = 2, group = 0, map = 1451, x = 460, y = 550,
			copper = 380, items = { [8170] = 1, [15417] = 1 } },
		{ kind = "offer", t = 45, src = "npc", id = 3313, window = "quest", hid = 0,
			rows = { { quest = 8318, state = "available" }, { quest = 8284, state = "complete" } } },
		{ kind = "recipes", t = 50, line = 165, rank = 300, filtered = false,
			rows = { { spell = 10662, ready = 1 } } },
	}
	-- Walked cells (`at` records!) forming a realistic contiguous walked area in Valley of Strength & Cenarion Hold
	local stepT = 60
	for gx = 440, 620, 20 do
		for gy = 540, 700, 20 do
			stepT = stepT + 2
			recs[#recs + 1] = { kind = "at", t = stepT, map = 1454, x = gx, y = gy }
		end
	end
	for gx = 420, 540, 25 do
		for gy = 400, 560, 25 do
			stepT = stepT + 2
			recs[#recs + 1] = { kind = "at", t = stepT, map = 1451, x = gx, y = gy }
		end
	end
	if Harvest and Harvest.Model and Harvest.Model.Line then
		local lines = {}
		for _, r in ipairs(recs) do
			local ok, line = pcall(Harvest.Model.Line, r, r.t or 0)
			if ok and type(line) == "string" and line ~= "" then
				lines[#lines + 1] = line
			end
		end
		if #lines > 0 then
			HarvestDB.chunks = { table.concat(lines, "\n") }
			HarvestDB.seq = 1
		end
	end
	-- Also provide simple WC.ItemNames if WowCompanion_Items is not loaded
	if WC and WC.ItemNames then
		local origGet = WC.ItemNames.Get
		WC.ItemNames.Get = function(id)
			local it = FIXTURE_ITEMS[tonumber(id) or 0]
			if it then return it.name, it.quality, it.req, it.icon end
			if origGet then return origGet(id) end
		end
	end
end

-- 3. Seed Chat conversation turns & usage footer in exact AgentDB.log schema
local function seedChatAndPanel()
	local now = GetServerTime()
	WowCompanionAgentDB = WowCompanionAgentDB or {}
	WowCompanionAgentDB.windowSize = 2
	WowCompanionAgentDB.context = { [""] = { tokens = 42000, window = 200000 } }
	WowCompanionAgentDB.log = {
		{ who = "you", at = now - 240, text = "Where is the best place to farm Rugged Leather and what is the current Horde AH price?" },
		{ who = "claude", at = now - 220, engine = "Claude Opus", text = "Rugged Leather is currently 14s 35c on Horde AH (2,198 listed, ~25k sold/day)." },
		{ who = "claude", at = now - 220, continued = true, text = "" },
		{ who = "claude", at = now - 220, continued = true, text = "Best skinning spots nearby:" },
		{ who = "claude", at = now - 220, continued = true, text = "- Silithus: Stonelash Flayers (lvl 57-58) drop and skin Rugged Leather reliably." },
		{ who = "claude", at = now - 220, continued = true, text = "- Un'Goro Crater: Devilsaurs give Rugged Leather + Devilsaur Leather." },
		{ who = "claude", at = now - 220, continued = true, text = "Tip: /way Silithus 44 52 Stonelash Flayers" },
		{ who = "you", at = now - 90, text = "Queue an errand to post my bag stack and collect my mailbox gold." },
		{ who = "claude", at = now - 75, engine = "Claude Opus", text = "Added your Orgrimmar Prep plan to Errands. You have 20x Rugged Leather ready in Counter > Sell and 2g 75s 50c waiting in Inbox." },
	}
end

-- 4. Seed Errands plans & items using exact Errands.lua done conditions
function seedErrands()
	WowCompanionErrandsDB = WowCompanionErrandsDB or {}
	local now = GetServerTime()
	if WC.Errands and WC.Errands.Add then
		pcall(WC.Errands.Add, {
			plan = "Orgrimmar Prep", step = 1, text = "Scan Horde Auction House & post Rugged Leather",
			place = { map = 1454, x = 55, y = 63, name = "Auctioneer Thathung" },
			done = { scanned = { house = "Horde", after = now + 60 } },
			note = "20x Rugged Leather @ 14s 35c",
		})
		pcall(WC.Errands.Add, {
			plan = "Orgrimmar Prep", step = 2, text = "Collect sales from Valley of Honor Mailbox",
			place = { map = 1454, x = 74, y = 29, name = "Valley of Honor Mailbox" },
			done = { currency = { id = 5, count = 500 } },
			note = "2g 75s 50c + Black Lotus waiting",
		})
		pcall(WC.Errands.Add, {
			plan = "Orgrimmar Prep", step = 3, text = "Repair gear with Tor'phan in The Drag",
			place = { map = 1454, x = 63, y = 46, name = "Tor'phan" },
			done = { currency = { id = 5, count = 600 } },
			note = "Durability 74%",
		})
		pcall(WC.Errands.Add, {
			plan = "Orgrimmar Prep", step = 4, text = "Fly to Cenarion Hold via Doras",
			place = { map = 1454, x = 45, y = 64, name = "Doras" },
			done = { currency = { id = 5, count = 700 } },
			note = "Wind Rider Master",
		})
	end
end

seedMarket()
seedHarvest()
seedChatAndPanel()
-- seedErrands() runs after ADDON_LOADED once Errands store is initialized
"""


def _read_toc_lua_files(addon_dir: str, toc_name: str, skip: Tuple[str, ...] = ()) -> List[str]:
    toc_path = os.path.join(addon_dir, toc_name)
    out = []
    for raw in open(toc_path, encoding="utf-8", errors="replace"):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.lower().endswith(".lua"):
            norm = line.replace("\\", "/")
            if os.path.basename(norm) in skip:
                continue
            full = os.path.join(addon_dir, *norm.split("/"))
            if os.path.isfile(full):
                out.append(full)
    return out


def _load_client_uimap_table(lua: Any, client_version: str) -> Any:
    gd = os.path.join(game.HOME, "gamedata", client_version)
    uimap_csv = os.path.join(gd, "UiMap.csv")
    assign_csv = os.path.join(gd, "UiMapAssignment.csv")
    out: Dict[int, Dict[str, Any]] = {}
    if os.path.isfile(uimap_csv):
        with open(uimap_csv, encoding="utf-8", newline="") as fh:
            for r in csv.DictReader(fh):
                out[int(r["ID"])] = {
                    "name": r["Name_lang"],
                    "parent": int(r["ParentUiMapID"]),
                    "type": int(r["Type"]),
                }
    if os.path.isfile(assign_csv):
        spans: Dict[int, List[Dict[str, str]]] = {}
        with open(assign_csv, encoding="utf-8", newline="") as fh:
            for a in csv.DictReader(fh):
                if (float(a["UiMin_0"]), float(a["UiMin_1"]), float(a["UiMax_0"]), float(a["UiMax_1"])) == (0, 0, 1, 1):
                    spans.setdefault(int(a["UiMapID"]), []).append(a)
        for mid, rows in spans.items():
            a = min(rows, key=lambda r: int(r["OrderIndex"]))
            if mid in out:
                out[mid].update(
                    inst=int(a["MapID"]),
                    bottom=float(a["Region_0"]),
                    right=float(a["Region_1"]),
                    top=float(a["Region_3"]),
                    left=float(a["Region_4"]),
                )
    if not out:
        # Minimal fallback if gamedata CSVs are absent
        out = {
            1414: {"name": "Kalimdor", "parent": 947, "type": 2, "inst": 1, "bottom": -12000.0, "right": -8000.0, "top": 12000.0, "left": 8000.0},
            1454: {"name": "Orgrimmar", "parent": 1414, "type": 3, "inst": 1, "bottom": 1000.0, "right": -5000.0, "top": 2200.0, "left": -3800.0},
            1451: {"name": "Silithus", "parent": 1414, "type": 3, "inst": 1, "bottom": -8500.0, "right": -2500.0, "top": -5500.0, "left": 2500.0},
            1411: {"name": "Durotar", "parent": 1414, "type": 3, "inst": 1, "bottom": -1500.0, "right": -6000.0, "top": 2500.0, "left": -2500.0},
        }
    return lua.table_from({k: lua.table_from(v) for k, v in out.items()})


class CompanionSession:
    """Live offline WoW Companion UI runtime + compositor + screen navigator."""

    def __init__(
        self,
        worktree_root: Optional[str] = None,
        screen_w: int = 1280,
        screen_h: int = 800,
        ui_scale: float = 1.0,
        hidpi: bool = False,
        size: str = "medium",
        mode: str = "controller",
        use_real_saves: bool = False,
        assets: Optional[AssetStore] = None,
    ):
        self.worktree_root = os.path.abspath(worktree_root or WORKTREE_ROOT)
        self.assets = assets or get_store()
        self.screen_w = int(screen_w)
        self.screen_h = int(screen_h)
        self.ui_scale = float(ui_scale)
        self.hidpi = bool(hidpi)
        self.pixel_ratio = (float(self.screen_h) / 768.0) if self.hidpi else 1.0
        self.size_name = size
        self.mode = mode
        self.use_real_saves = use_real_saves
        self.current_screen = "compendium:home"
        self.combat = False
        self.loaded_files: List[Tuple[str, str]] = []
        self.boot_errors: List[str] = []

        t0 = time.perf_counter()
        self._boot()
        self.boot_ms = round((time.perf_counter() - t0) * 1000.0, 1)

    def _boot(self) -> None:
        self.lua = luagame.ui()
        self.bridge = UIBridge(
            self.lua,
            screen_w=self.screen_w,
            screen_h=self.screen_h,
            ui_scale=self.ui_scale,
            pixel_ratio=self.pixel_ratio,
            assets=self.assets,
        )
        self.compositor = Compositor(self.bridge)
        g = self.lua.globals()

        # Install client encoding & debugstack & full WoW environment
        self.lua.execute(luagame.ENCODING, name="@encoding.lua")
        self.lua.execute(luagame.DEBUGSTACK, name="@debugstack.lua")
        self.lua.execute(_WOW_ENV_LUA, name="@wow_env.lua")

        # Inject FIXTURE_ITEMS, FIXTURE_SPELLS, and real client UIMAPS
        g.FIXTURE_ITEMS = self.lua.table_from({k: self.lua.table_from(v) for k, v in FIXTURE_ITEMS.items()})
        g.FIXTURE_SPELLS = self.lua.table_from({k: self.lua.table_from(v) for k, v in FIXTURE_SPELLS.items()})
        g.UIMAPS = _load_client_uimap_table(self.lua, self.assets.client_version)

        # Bind real CASC map art tiles & atlas APIs AFTER _WOW_ENV_LUA creates C_Map
        self.bridge.install_wow_asset_apis()
        self.bridge.bind_real_map_art()

        # Set initial mode before loading addons
        g._UI_MOUSE = (self.mode == "mouse")

        # Load real Companion addons in exact WoW dependency order
        addon_specs = [
            ("WowCompanion", "WowCompanion.toc", ()),
            ("WowCompanion_Window", "WowCompanion_Window.toc", ()),
            ("WowCompanion_Link_Stub", None, ()),
            ("WowCompanion_Market", "WowCompanion_Market.toc", ()),
            ("WowCompanion_Agent", "WowCompanion_Agent.toc", ("Modules.lua", "Export.lua")),
            ("Harvest", "Harvest.toc", ("Path.lua", "Edges.lua", "Height.lua", "Soft.lua", "Units.lua")),
            ("Harvest_Checklist", "Harvest_Checklist.toc", ()),
            ("WowCompanion_Bags", "WowCompanion_Bags.toc", ()),
            ("WowCompanion_Counter", "WowCompanion_Counter.toc", ()),
            ("WowCompanion_Errands", "WowCompanion_Errands.toc", ()),
        ]

        for addon_name, toc_name, skip in addon_specs:
            if addon_name == "WowCompanion_Link_Stub":
                # Lightweight WC.Link surface + real Conversations.lua & CompanionSettings.lua
                self.lua.execute(r"""
                    WC.Link = WC.Link or {}
                    WC.Link.Unheard = function() return false end
                    WC.Link.Slots = function() return 4, 512 end
                    WC.Link.Send = function() return true end
                    WC.Link.SendStrip = function() return true end
                    WC.Link.Ask = function() return true end
                    WC.Link.SetViewSlot = function() end
                    WC.Link.Handle = function() end
                    WC.Link.Slash = function() end
                    WC.Link.Stream = function() return nil end
                    WC.Link.StreamDemand = function() end
                    WC.Link.Ready = function() return true end
                    WC.Link.Settings = function() return {} end
                    WC.Link.Setting = function() return nil end
                    WC.Link.SetUnread = function() end
                    setmetatable(WC.Link, { __index = function() return function() end end })
                    WC.Export = WC.Export or { Section = function() end, Write = function() end }
                    _LOADED_ADDONS["WowCompanion_Link"] = true
                """, name="@link_stub.lua")
                link_dir = os.path.join(self.worktree_root, "addon", "WowCompanion_Link")
                for fn in ("Build.lua", "Conversations.lua", "Pad.lua"):
                    fp = os.path.join(link_dir, fn)
                    if os.path.isfile(fp):
                        try:
                            self.lua.execute(open(fp, encoding="utf-8", errors="replace").read(), name=f"@addon/WowCompanion_Link/{fn}")
                            self.loaded_files.append(("WowCompanion_Link", fp))
                        except Exception as exc:
                            self.boot_errors.append(f"WowCompanion_Link/{fn}: {exc}")
                continue

            adir = os.path.join(self.worktree_root, "addon", addon_name)
            if not os.path.isdir(adir):
                continue
            files = _read_toc_lua_files(adir, toc_name, skip=skip)
            for fpath in files:
                src = open(fpath, encoding="utf-8", errors="replace").read()
                rel = os.path.relpath(fpath, self.worktree_root).replace("\\", "/")
                try:
                    self.lua.execute(src, name=f"@{rel}")
                    self.loaded_files.append((addon_name, fpath))
                except Exception as exc:
                    self.boot_errors.append(f"{rel}: {exc}")
            g._LOADED_ADDONS[addon_name] = True
            # Seed HarvestDB right after Harvest loads (before Harvest_Checklist snapshots Harvest.Chunks())!
            if addon_name == "Harvest" and not self.use_real_saves:
                try:
                    self.lua.execute(_FIXTURE_SEED_LUA, name="@fixtures.lua")
                except Exception as exc:
                    self.boot_errors.append(f"fixtures: {exc}")

        # Optionally load read-only real SavedVariables before ADDON_LOADED
        if self.use_real_saves:
            self._load_real_saved_vars()

        # Fire ADDON_LOADED for each loaded addon, then PLAYER_LOGIN & PLAYER_ENTERING_WORLD
        for addon_name, _, _ in addon_specs:
            if addon_name == "WowCompanion_Link_Stub":
                addon_name = "WowCompanion_Link"
            try:
                g.FIRE("ADDON_LOADED", addon_name)
            except Exception as exc:
                self.boot_errors.append(f"ADDON_LOADED({addon_name}): {exc}")

        for ev in ("PLAYER_LOGIN", "PLAYER_ENTERING_WORLD"):
            try:
                g.FIRE(ev, True, False)
            except Exception as exc:
                self.boot_errors.append(f"{ev}: {exc}")

        # Re-seed Errands after ADDON_LOADED (needs Errands store initialized)
        if not self.use_real_saves:
            self.lua.execute(r"""
                if seedErrands then seedErrands() end
                if WC.Errands and WC.Errands.SetTracker then pcall(WC.Errands.SetTracker, false) end
            """)

        # Run initial motion/startup frames so deferred builds & HarvestChecklist.Read() settle
        self.lua.execute(r"""
            for _ = 1, 160 do
                TICK(1/60, true)
                if WC and WC.Motion and WC.Motion.Step then WC.Motion.Step(1/60) end
                if HarvestChecklist and HarvestChecklist.LoadLog and HarvestChecklist.LoadLog.read and HarvestChecklist.LoadLog.read.ended then
                    break
                end
            end
        """)
        self.bridge.ensure_layout()

        # Open the main Companion window & position it centered on screen
        self._open_window()
        self.set_size(self.size_name)
        self.set_mode(self.mode)

    def _load_real_saved_vars(self) -> None:
        client = game.client()
        if not client:
            return
        sv_root = os.path.join(client, "WTF", "Account")
        if not os.path.isdir(sv_root):
            return
        want = ("WowCompanion.lua", "WowCompanion_Window.lua", "WowCompanion_Agent.lua", "WowCompanion_Market.lua",
                "WowCompanion_Bags.lua", "WowCompanion_Counter.lua", "WowCompanion_Errands.lua", "HarvestChecklist.lua")
        for acc in sorted(os.listdir(sv_root)):
            sv_dir = os.path.join(sv_root, acc, "SavedVariables")
            if not os.path.isdir(sv_dir):
                continue
            for fn in want:
                p = os.path.join(sv_dir, fn)
                if os.path.isfile(p) and os.path.getsize(p) < 8 * 1024 * 1024:
                    try:
                        self.lua.execute(open(p, encoding="utf-8", errors="replace").read(), name=f"@sv/{fn}")
                    except Exception:
                        pass
            break

    def _open_window(self) -> None:
        self.lua.execute(r"""
            if WC and WC.Companion and WC.Companion.window then
                local w = WC.Companion.window()
                if w then
                    w:ClearAllPoints()
                    w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                    w:Show()
                    GamepadMode.FrameControlsManager:SetFocus(w)
                end
            end
        """)
        self.tick(0.05, steps=3)

    def window_frame(self) -> Any:
        return self.lua.execute("return WC and WC.Companion and WC.Companion.window and WC.Companion.window() or nil")

    def tick(self, dt: float = 1.0 / 60.0, steps: int = 1) -> None:
        g = self.lua.globals()
        n = max(1, steps)
        for i in range(n):
            if i == 1 and g.UI_DIRTY:
                # Fire OnSizeChanged once mid-loop (exact WoW layout -> OnUpdate order)
                self.bridge.ensure_layout()
            g.TICK(dt, True)
            self.lua.execute("if WC and WC.Motion and WC.Motion.Step then WC.Motion.Step(" + str(float(dt)) + ") end")
        self.bridge.ensure_layout()

    def set_display(
        self,
        screen_w: int,
        screen_h: int,
        ui_scale: float = 1.0,
        hidpi: bool = True,
    ) -> None:
        """Switch physical display resolution and WoW UI scale live, re-fitting hairlines and layout."""
        self.screen_w = max(320, int(screen_w))
        self.screen_h = max(240, int(screen_h))
        self.ui_scale = max(0.4, min(2.0, float(ui_scale)))
        self.hidpi = bool(hidpi)
        self.pixel_ratio = (float(self.screen_h) / 768.0) if self.hidpi else 1.0
        self.bridge.set_screen_size(
            self.screen_w,
            self.screen_h,
            ui_scale=self.ui_scale,
            pixel_ratio=self.pixel_ratio,
        )
        self.lua.execute(r"""
            FIRE("DISPLAY_SIZE_CHANGED")
            FIRE("UI_SCALE_CHANGED")
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
            if w then
                w:ClearAllPoints()
                w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
                if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """)
        self.tick(0.05, steps=3)

    def set_size(self, size_or_wh: Any) -> None:
        if isinstance(size_or_wh, str):
            key = size_or_wh.lower()
            idx, w, h = SIZE_PRESETS.get(key, SIZE_PRESETS["medium"])
            self.size_name = key
        else:
            w, h = int(size_or_wh[0]), int(size_or_wh[1])
            idx = 2
            self.size_name = f"{w}x{h}"
        self.lua.execute(f"""
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
            if w then
                WowCompanionAgentDB = WowCompanionAgentDB or {{}}
                WowCompanionAgentDB.windowSize = {idx}
                w:SetSize({w}, {h})
                w:ClearAllPoints()
                w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                TRIGGER(w, "OnSizeChanged", {w}, {h})
            end
        """)
        self.tick(0.05, steps=3)

    def set_mode(self, mode: str) -> None:
        self.mode = "mouse" if mode.lower() == "mouse" else "controller"
        g = self.lua.globals()
        g._UI_MOUSE = (self.mode == "mouse")
        self.lua.execute(r"""
            if WC and WC.Send then
                pcall(WC.Send, "INPUT_MODE_CHANGED", WC.Mouse())
            end
            FIRE("INPUT_INTERFACE_STYLE_CHANGED")
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
            if w then
                if w.FrameGlow then
                    w.FrameGlow:Hide()
                    if not WC.Mouse() then w.FrameGlow:Show() end
                end
                w:SetAlpha(1)
                if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
                if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """)
        self.tick(0.05, steps=3)

    def set_combat(self, in_combat: bool) -> None:
        self.combat = bool(in_combat)
        g = self.lua.globals()
        g._UI_COMBAT = self.combat
        ev = "PLAYER_REGEN_DISABLED" if self.combat else "PLAYER_REGEN_ENABLED"
        self.lua.execute(f"""
            FIRE("{ev}")
            if WC and WC.Send then pcall(WC.Send, "COMBAT_CHANGED", {str(self.combat).lower()}) end
        """)
        self.tick(0.05, steps=3)

    def goto(self, screen_id: str) -> None:
        """Navigate cleanly to any supported Companion screen."""
        self.current_screen = screen_id
        # Close any stale context menu or tooltip first
        self.lua.execute("if _UI_ACTIVE_MENU then _UI_ACTIVE_MENU:Hide() _UI_ACTIVE_MENU = nil end GameTooltip:Hide()")

        if screen_id == "chat":
            self.lua.execute(r"""
                if WC.Panel and WC.Panel.Close then pcall(WC.Panel.Close, "") end
                if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Chat") end
            """)
        elif screen_id == "panel":
            self.lua.execute(r"""
                if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Chat") end
                if WC.Panel and WC.Panel.Open then
                    pcall(WC.Panel.Open, {
                        title = "Rugged Leather — Farm & Market",
                        lead = "Silithus skinning & Horde AH snapshot",
                        sections = {
                            { kind = "chart", item = 8170 },
                            { kind = "facts", label = "Market", rows = {
                                { label = "Lowest buyout", kind = "money", copper = 1435 },
                                { label = "Listed now", kind = "count", n = 2198 },
                                { label = "Leaves per day", kind = "count", n = 25169 },
                            }},
                            { kind = "list", label = "Items & Spots", items = {
                                { to = "item:8170", note = "20 in bags" },
                                { to = "item:14047", note = "20 in bags" },
                                { to = "item:13468", note = "3 in bags" },
                                { to = "npc:11737", note = "Silithus" },
                            }},
                        },
                    }, "")
                end
                local w = WC.Companion.window and WC.Companion.window()
                if w and WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
            """)
        elif screen_id == "settings":
            self.lua.execute('if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Settings") end')
        elif screen_id.startswith("compendium:"):
            sub = screen_id.split(":", 1)[1]
            self.lua.execute('if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Compendium") end')
            self.tick(0.05, steps=2)
            open_map = {
                "home": 'local P = HarvestChecklist.BookPlaces; pcall(WC.Companion.Open, "compendium", P.home())',
                "nearby": 'local P = HarvestChecklist.BookPlaces; pcall(WC.Companion.Open, "compendium", P.list("here", 1454, "Nearby"))',
                "zone": 'local P = HarvestChecklist.BookPlaces; pcall(WC.Companion.Open, "compendium", P.list("zone", 1451, "Silithus"))',
                "item": 'pcall(WC.Companion.Open, "thing", "item:8170")',
                "npc": 'pcall(WC.Companion.Open, "thing", "npc:11737")',
                "quest": 'pcall(WC.Companion.Open, "thing", "quest:8318")',
                "spell": 'pcall(WC.Companion.Open, "thing", "spell:8921")',
                "chart": 'pcall(WC.Companion.Open, "chart", 8170)',
                "map": r'''
                    local P = HarvestChecklist.BookPlaces
                    pcall(WC.Companion.Open, "compendium", P.list("zone", 1454, "Orgrimmar"))
                    local from = HarvestChecklist.BookNav and HarvestChecklist.BookNav:Top()
                    local mplace = P.map(from)
                    mplace.map = 1454
                    pcall(WC.Companion.Open, "compendium", mplace)
                ''',
            }
            cmd = open_map.get(sub, open_map["home"])
            self.lua.execute(cmd)
        elif screen_id.startswith("counter:"):
            sub = screen_id.split(":", 1)[1]
            self.lua.execute(r"""
                -- Simulate standing at Horde AH & Mailbox so all Counter doors are active!
                FIRE("AUCTION_HOUSE_SHOW")
                FIRE("MAIL_SHOW")
                FIRE("MAIL_INBOX_UPDATE")
                FIRE("OWNED_AUCTIONS_UPDATED")
                if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Counter") end
            """)
            self.tick(0.05, steps=2)
            open_map = {
                "front": 'pcall(WC.Companion.Open, "counter", { kind = "front" })',
                "sell": 'pcall(WC.Companion.Open, "counter", { kind = "sell" })',
                "buy_front": 'pcall(WC.Companion.Open, "counter", { kind = "buy" })',
                "buy_shelf": r'''
                    pcall(WC.Companion.Open, "counter", { kind = "buy" })
                    local tool = WC.AuctionBuying and WC.AuctionBuying.Tool and WC.AuctionBuying.Tool()
                    if tool and tool.items then
                        for _, it in ipairs(tool.items) do
                            if it.dest and it.dest.place and it.key ~= "find" then
                                tool:Push(it.dest.place)
                                break
                            end
                        end
                    end
                ''',
                "buy_item": 'pcall(WC.Companion.Open, "counter", { kind = "buy", arg = 8170 })',
                "posts": 'pcall(WC.Companion.Open, "counter", { kind = "posts" })',
                "bids": 'pcall(WC.Companion.Open, "counter", { kind = "bids" })',
                "inbox": 'pcall(WC.Companion.Open, "counter", { kind = "inbox" })',
                "send": 'pcall(WC.Companion.Open, "counter", { kind = "send" })',
            }
            self.lua.execute(open_map.get(sub, open_map["front"]))
        elif screen_id.startswith("errands:"):
            sub = screen_id.split(":", 1)[1]
            self.lua.execute('if WC.Companion.ShowTab then pcall(WC.Companion.ShowTab, "Errands") end')
            self.tick(0.05, steps=2)
            if sub == "plan":
                self.lua.execute('pcall(WC.Companion.Open, "errands", { kind = "plan", arg = "Orgrimmar Prep" })')
            else:
                self.lua.execute('pcall(WC.Companion.Open, "errands", { kind = "front" })')

        self.tick(0.1, steps=6)

    def render(self, crop_window: bool = False, pad: int = 24):
        """Render current live UI state to PIL RGBA Image."""
        win = self.window_frame() if crop_window else None
        return self.compositor.render(crop_to_frame=win, crop_pad=pad)

    def hot_reload_files(self, paths: List[str]) -> List[str]:
        """Re-run changed addon/**/*.lua files live (like dev-load) preserving tab, size, and mode."""
        errors: List[str] = []
        for fpath in paths:
            if not os.path.isfile(fpath):
                continue
            rel = os.path.relpath(fpath, self.worktree_root).replace("\\", "/")
            try:
                src = open(fpath, encoding="utf-8", errors="replace").read()
                self.lua.execute(src, name=f"@{rel}")
            except Exception as exc:
                errors.append(f"{rel}: {exc}")
        self.tick(0.05, steps=2)
        return errors

    def lua_errors(self) -> List[str]:
        errs = self.lua.globals().LUA_ERRORS
        out = list(self.boot_errors)
        if errs is not None:
            for i in range(1, len(errs) + 1):
                out.append(str(errs[i]))
        return out
