"""Unified simulated World of Warcraft client runtime (`WoWSim`).

Boots all production addons in exact .toc topological order inside a real Lua 5.1 VM
(tools/luagame.py), supports real SavedVariables serialization + full VM teardown
sim.reload(), and integrates seamlessly with world state (M2), security/taint traps (M3),
PC <-> Game Link/FSB2 wire bridge (M4), and native screenshot capture.
"""
from __future__ import annotations

import atexit
import copy
import os
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

_TOOLS = str(Path(__file__).resolve().parents[1])
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

import luagame  # noqa: E402
from wowsim.boot import (  # noqa: E402
    LUA51_CONST_LIMIT,
    AddonSpec,
    count_lua51_constants,
    discover_all_addons,
)
from wowsim.blizzard_data import install_enums_and_constants, install_global_strings  # noqa: E402
from wowsim.blizzard_shared import boot_blizzard_shared, install_shared_xml_templates  # noqa: E402
from wowsim.blizzard_ui import boot_blizzard_ui  # noqa: E402
from wowsim.framexml import _apply_element_body, apply_template, load_xml_file  # noqa: E402
from wowsim.world import (  # noqa: E402
    AuctionListing,
    ItemDef,
    MailEntry,
    MailItem,
    MerchantEntry,
    QuestEntry,
    QuestObjective,
    WorldState,
)
from wowsim.link import LinkBridge  # noqa: E402
from wowsim.security import SecurityEnforcer, TaintReport  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ADDON_ROOT = REPO_ROOT / "addon"
STYLE_FILES: Tuple[str, ...] = (
    "WowCompanion/Style.lua",
    "WowCompanion/StyleControls.lua",
    "WowCompanion/StyleTip.lua",
    "WowCompanion/StyleSummary.lua",
    "WowCompanion/StyleList.lua",
)
_LUA_BYTECODE_CACHE: Dict[Path, Tuple[int, int, Any]] = {}


def _compile_cached(lua: Any, path: Path, rel: str) -> Any:
    """Compile a Lua file to Lua 5.1 bytecode once per (mtime_ns, size) for fast sim.reload()."""
    st = path.stat()
    g = lua.globals()
    cached = _LUA_BYTECODE_CACHE.get(path)
    if cached is not None and cached[0] == st.st_mtime_ns and cached[1] == st.st_size:
        fn, err = g._SIM_COMPILE(cached[2], f"@{rel}")
        if fn is not None:
            return fn
    src = path.read_bytes()
    if src.startswith(b"\xef\xbb\xbf"):
        src = src[3:]
    fn, err = g._SIM_COMPILE(src, f"@{rel}")
    if fn is None:
        raise SyntaxError(f"Lua compile error in {rel}: {err}")
    # Keep dumped bytecode as lua_bytes str directly (avoids Python UTF-8 re-encoding overhead)
    _LUA_BYTECODE_CACHE[path] = (st.st_mtime_ns, st.st_size, g.string.dump(fn))
    return fn


_SIM_BASE_BC: Optional[str] = None
_LUA_SNAPSHOT_SRC: Optional[str] = None
_RENDERER_POOL: Dict[Path, List[Any]] = {}


def _close_renderer_pool() -> None:
    for sessions in _RENDERER_POOL.values():
        for s in sessions:
            s.close()
    _RENDERER_POOL.clear()


atexit.register(_close_renderer_pool)


def _acquire_renderer(addon_root: Path) -> Any:
    from wowsim.native import Session

    pool = _RENDERER_POOL.get(addon_root)
    if pool:
        s = pool.pop()
        s.restore("_clean")
        return s
    s = Session(addon_root)
    s.snapshot("_clean")
    return s


def _release_renderer(addon_root: Path, renderer: Any) -> None:
    if renderer is None:
        return
    if renderer.process.poll() is not None:
        renderer.close()
        return
    _RENDERER_POOL.setdefault(addon_root, []).append(renderer)


def _snapshot_fns(lua: Any) -> Tuple[Any, Any, Any]:
    global _LUA_SNAPSHOT_SRC
    if _LUA_SNAPSHOT_SRC is None:
        _LUA_SNAPSHOT_SRC = Path(__file__).with_name("lua_snapshot.lua").read_text(encoding="utf-8")
    mod = lua.eval("debug.getregistry()._WOWSIM_SNAPSHOT")
    if mod is None:
        mod = lua.execute(_LUA_SNAPSHOT_SRC, name="@lua_snapshot.lua")
        lua.eval("function(m) debug.getregistry()._WOWSIM_SNAPSHOT = m end")(mod)
    return mod.take, mod.restore, mod.settle


def snapshot_lua(lua: Any) -> Any:
    """Capture the full mutable Lua 5.1 state of a lupa runtime without adding globals to _G."""
    take, _, _ = _snapshot_fns(lua)
    return take()


def restore_lua(lua: Any, snap: Any) -> None:
    """Restore a lupa runtime to an exact prior snapshot_lua() state."""
    _, restore, _ = _snapshot_fns(lua)
    restore(snap)


class LuaPool:
    """Boot a lupa Lua VM factory once, snapshot it, and restore on every checkout()."""

    def __init__(self, factory: Any) -> None:
        self._factory = factory
        self._lua: Any = None
        self._snap: Any = None

    def checkout(self) -> Any:
        if self._lua is None:
            self._lua = self._factory()
            self._snap = snapshot_lua(self._lua)
        else:
            restore_lua(self._lua, self._snap)
        return self._lua


def _run_sim_base_lua(lua, py_api_table, specs, files, event):
    """Install the base UI and the same addon API used by native WoWSim."""
    global _SIM_BASE_BC
    g = lua.globals()
    if _SIM_BASE_BC is None:
        fn = lua.eval(f"function(...) {_SIM_BASE_LUA} end")
        _SIM_BASE_BC = g.string.dump(fn)
    else:
        fn = lua.eval("function(b) return assert(loadstring(b, '@sim_base.lua')) end")(_SIM_BASE_BC)
    fn(py_api_table)
    plan = luagame.addon_loader(lua, specs, files, event)
    lua.execute("""
        LoadAddOn = C_AddOns.LoadAddOn
        IsAddOnLoaded = C_AddOns.IsAddOnLoaded
        GetAddOnMetadata = C_AddOns.GetAddOnMetadata
        GetNumAddOns = C_AddOns.GetNumAddOns
        GetAddOnInfo = C_AddOns.GetAddOnInfo
        DisableAddOn = C_AddOns.DisableAddOn
        EnableAddOn = C_AddOns.EnableAddOn
    """)
    return plan


def spawn_base_vm(mouse_mode: bool = False, screen_w: int = 1280, screen_h: int = 800, **ui_kwargs: Any) -> Any:
    """Spawn a lightweight Lua 5.1 UI runtime pre-populated with WoWSim's baseline Blizzard APIs."""
    lua = luagame.ui(**ui_kwargs)
    lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
    lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
    install_enums_and_constants(lua)
    install_global_strings(lua)
    g = lua.globals()
    g.SIM_MOUSE_MODE = bool(mouse_mode)
    g.SIM_LOGGED_IN = False
    g.UIParent._pw = screen_w
    g.UIParent._ph = screen_h
    _run_sim_base_lua(lua, lua.table(), {}, None, None)
    boot_blizzard_shared(lua)
    return lua


def load_addon_files(lua: Any, rel_paths: Sequence[str], addon_root: Path = DEFAULT_ADDON_ROOT) -> None:
    """Execute addon Lua files using the shared Lua 5.1 bytecode cache."""
    for rel in rel_paths:
        path = addon_root / rel
        fn = _compile_cached(lua, path, rel)
        fn(rel.split("/", 1)[0], lua.table())


# Baseline Blizzard global environment required by production addons on a real .toc boot.
_SIM_BASE_LUA = r"""
local SIM_PY = ...

-- WoW Lua 5.1 platform & frame-enumeration C++ engine functions
IsWindowsClient = IsWindowsClient or function() return true end
IsMacClient = IsMacClient or function() return false end
IsLinuxClient = IsLinuxClient or function() return false end
if not EnumerateFrames then
	function EnumerateFrames(cur)
		if not FRAMES then return nil end
		if cur == nil then return FRAMES[1] end
		for i = 1, #FRAMES do
			if FRAMES[i] == cur then return FRAMES[i + 1] end
		end
		return nil
	end
end

-- WoW 12.1 / Forever 1.60.1 secret-value engine predicates
issecretvalue = issecretvalue or function() return false end
issecrettable = issecrettable or function() return false end
canaccessvalue = canaccessvalue or function() return true end
canaccesstable = canaccesstable or function() return true end
canaccessobject = canaccessobject or function() return true end
scrubsecretvalues = scrubsecretvalues or function(...) return ... end

-- WoW's Lua 5.1 engine forwards extra arguments through xpcall(fn, err, ...), unlike stock Lua 5.1.
do
	local raw_xpcall = xpcall
	function xpcall(fn, err, ...)
		local n = select("#", ...)
		if n == 0 then
			return raw_xpcall(fn, err)
		end
		local args = { ... }
		return raw_xpcall(function() return fn(unpack(args, 1, n)) end, err)
	end
end
-- WoW Lua 5.1 engine extension: tostringall
if not tostringall then
	local function _ts(n, i, a, ...)
		if i > n then return end
		if i == n then return tostring(a) end
		return tostring(a), _ts(n, i + 1, ...)
	end
	function tostringall(...) return _ts(select("#", ...), 1, ...) end
end

function _SIM_COMPILE(src, name)
	local fn, err = loadstring(src, name)
	return fn, err or ""
end

if C_Timer and not C_Timer.NewTimer then
	function C_Timer.NewTimer(delay, fn)
		local timer = { cancelled = false }
		function timer:Cancel() self.cancelled = true end
		function timer:IsCancelled() return self.cancelled == true end
		C_Timer.After(delay, function()
			if not timer.cancelled then fn(timer) end
		end)
		return timer
	end
end
if C_Timer and not C_Timer.NewTimedSignalMap then
	function C_Timer.NewTimedSignalMap(dispatchFn)
		local map = { _pending = {} }
		function map:Schedule(key, delay)
			local token = {}
			self._pending[key] = token
			C_Timer.After(delay or 0, function()
				if self._pending[key] == token then
					self._pending[key] = nil
					if dispatchFn then dispatchFn(key) end
				end
			end)
		end
		function map:Cancel(key) self._pending[key] = nil end
		function map:Clear() self._pending = {} end
		function map:IsScheduled(key) return self._pending[key] ~= nil end
		return map
	end
end

-- Core error & diagnostics capture
SIM_LUA_ERRORS = {}
SIM_PROBLEMS = {}
SIM_ADDON_TABLES = {}
SIM_DRAW_FRAMES = {}
SIM_TRACKING_DRAW = false
SIM_IN_HARDWARE_EVENT = false
LOCKDOWN = false
SECURE_EXEC = false

function geterrorhandler()
	return function(err)
		local msg = tostring(err)
		SIM_LUA_ERRORS[#SIM_LUA_ERRORS + 1] = msg
	end
end
function seterrorhandler() end

-- Client identity & time
local CLIENT_VERSION, CLIENT_BUILD, CLIENT_TOC = "1.60.1", "71346", 16001
function GetBuildInfo() return CLIENT_VERSION, CLIENT_BUILD, "Dec 14 2026", CLIENT_TOC end
function GetLocale() return "enUS" end
function GetServerTime() return math.floor(1765728000 + GetTime()) end
function GetTimePreciseSec() return GetTime() end
function debugprofilestop() return CPU_MS() end
function time(t) if t then return os.time(t) end return GetServerTime() end
date = os.date
function issecurevariable(tbl, key)
	if SIM_PY and SIM_PY.is_secure_var then
		return SIM_PY.is_secure_var(tbl, key)
	end
	return true, nil
end
function InCombatLockdown() return LOCKDOWN == true end
function IsLoggedIn() return SIM_LOGGED_IN == true end
function IsWindowFocused() return true end
function GetPhysicalScreenSize() return UIParent._pw or 1280, UIParent._ph or 800 end
function GetScreenWidth() return UIParent:GetWidth() end
function GetScreenHeight() return UIParent:GetHeight() end
function GetFramerate() return 60 end
function GetNetStats() return 0, 0, 22, 22 end
function GetAddOnMemoryUsage() return 512 end
function UpdateAddOnMemoryUsage() end
function GetCursorPosition() return 0, 0 end
function GetMouseFoci() return {} end
function IsModifierKeyDown() return false end
function IsShiftKeyDown() return false end
function IsControlKeyDown() return false end
function IsAltKeyDown() return false end
function IsKeyDown() return false end
function IsModifiedClick() return false end
function issecure() return SECURE_EXEC == true end
function UnitClassBase(u)
	local _, file = UnitClass(u)
	return file
end
NUM_BANKBAGSLOTS = 6
STARTING_BAG_INDEX = 0
ENDING_BAG_INDEX = 4
function ContainerFrame_GetContainerNumSlots(bag) return C_Container.GetContainerNumSlots(bag) end
function UnitHasVehicleUI() return false end
function UnitGetIncomingHeals() return 0 end
function UnitGetTotalAbsorbs() return 0 end
function UnitGetTotalHealAbsorbs() return 0 end
function UnitIsConnected() return true end
function UnitInRange() return true, true end
function UnitIsAFK() return false end
function UnitIsDND() return false end
function UnitPowerType() return 0, "MANA" end
function GetCursorInfo() return end
function UnitThreatSituation() return nil end
function GetThreatStatusColor(status)
	if status == 3 then return 1.0, 0.0, 0.0
	elseif status == 2 then return 1.0, 0.6, 0.0
	elseif status == 1 then return 1.0, 1.0, 0.47 end
	return 0.69, 0.69, 0.69
end
function UnitGroupRolesAssigned() return "NONE" end
function GetRaidTargetIndex() return nil end
function UnitIsGroupLeader() return false end
function UnitIsGroupAssistant() return false end
function GetReadyCheckStatus() return nil end
function UnitHasIncomingResurrection() return false end
function UnitPhaseReason() return nil end
C_IncomingSummon = {
	HasIncomingSummon = function() return false end,
	IncomingSummonStatus = function() return 0 end,
}
function IsFlying() return false end
function IsActiveBattlefieldArena() return false end
function GetAchievementNumCriteria() return 0 end
function RegisterUnitWatch(frame, asState)
	if frame then frame._unitWatch = { asState = not not asState } end
end
function UnregisterUnitWatch(frame)
	if frame then frame._unitWatch = nil end
end
InputDeviceIconSetManager = {
	_callbacks = {},
	GetIconForKey = function(_, key) return "Interface\\Buttons\\UI-Quickslot2" end,
	GetAtlasForKey = function(_, key) return "gamepad_gen_a_32" end,
	GetMarkupForKey = function(_, key) return tostring(key or "") end,
	GetActiveInputDeviceIconSet = function() return "Generic" end,
	SetIconSet = function() end,
	RegisterActiveInputDeviceIconSetUpdatedCallback = function(self, cb, owner)
		self._callbacks[#self._callbacks + 1] = { cb = cb, owner = owner }
	end,
	UnregisterActiveInputDeviceIconSetUpdatedCallback = function(self, owner)
		for i = #self._callbacks, 1, -1 do
			if self._callbacks[i].owner == owner then table.remove(self._callbacks, i) end
		end
	end,
}
-- ActionButtonTemplate layers its text above the button and exposes both regions on it.
ActionButtonTextOverlayContainerMixin = {}
function ActionButtonTextOverlayContainerMixin:OnLoad()
	local button = self:GetParent()
	button.HotKey, button.Count = self.HotKey, self.Count
end
function GetBindingAction() return "" end
function GetBindingKey() return nil end
do
	local _overrideBindings = {}
	function SetOverrideBinding(owner, isPriority, key, command)
		if owner and key then _overrideBindings[owner] = _overrideBindings[owner] or {}; _overrideBindings[owner][key] = command end
	end
	function SetOverrideBindingClick(owner, isPriority, key, buttonName, mouseClick)
		SetOverrideBinding(owner, isPriority, key, "CLICK " .. tostring(buttonName or "") .. ":" .. tostring(mouseClick or "LeftButton"))
	end
	function SetOverrideBindingSpell(owner, isPriority, key, spellName)
		SetOverrideBinding(owner, isPriority, key, "SPELL " .. tostring(spellName or ""))
	end
	function SetOverrideBindingItem(owner, isPriority, key, itemName)
		SetOverrideBinding(owner, isPriority, key, "ITEM " .. tostring(itemName or ""))
	end
	function SetOverrideBindingMacro(owner, isPriority, key, macroName)
		SetOverrideBinding(owner, isPriority, key, "MACRO " .. tostring(macroName or ""))
	end
	function ClearOverrideBindings(owner)
		if owner then _overrideBindings[owner] = nil end
	end
end
function PlaySound() return true, 0 end
function PlaySoundFile() return true, -1 end
function StopSound() end
C_UI = {
	Reload = function()
		if SIM_PY and SIM_PY.check_hw_event then SIM_PY.check_hw_event("ReloadUI") end
		SIM_RELOAD_REQUESTED = true
	end,
	GetUIParent = function() return UIParent end,
	GetWorldFrame = function() return WorldFrame end,
	DoesAnyDisplayHaveNotch = function() return false end,
	ShouldUIParentAvoidNotch = function() return false end,
	GetTopLeftNotchSafeRegion = function() return 0, 0, 0, 0 end,
	GetTopRightNotchSafeRegion = function() return 0, 0, 0, 0 end,
}
function BreakUpLargeNumbers(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local rev = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (rev:gsub("^,", ""))
end
function hooksecurefunc(a, b, c)
	if type(a) == "table" then
		local tbl, name, fn = a, b, c
		local orig = tbl[name]
		if type(orig) == "function" then
			tbl[name] = function(...)
				local r1, r2, r3, r4, r5, r6 = orig(...)
				fn(...)
				return r1, r2, r3, r4, r5, r6
			end
		end
	else
		local name, fn = a, b
		local orig = _G[name]
		if type(orig) == "function" then
			_G[name] = function(...)
				local r1, r2, r3, r4, r5, r6 = orig(...)
				fn(...)
				return r1, r2, r3, r4, r5, r6
			end
		end
	end
end
function securecall(fn, ...)
	if type(fn) == "string" then fn = _G[fn] end
	if type(fn) == "function" then return fn(...) end
end
function securecallfunction(fn, ...)
	if type(fn) == "function" then return fn(...) end
end
function RegisterStateDriver(frame, state, values)
	if SIM_PY and SIM_PY.register_state_driver then
		SIM_PY.register_state_driver(frame, state, values)
	end
end
function UnregisterStateDriver(frame, state)
	if SIM_PY and SIM_PY.unregister_state_driver then
		SIM_PY.unregister_state_driver(frame, state)
	end
end
function RegisterAttributeDriver(frame, attr, values)
	if SIM_PY and SIM_PY.register_state_driver then
		SIM_PY.register_state_driver(frame, attr, values)
	end
end
function SecureHandlerSetFrameRef(frame, label, ref)
	frame._frameRefs = frame._frameRefs or {}
	frame._frameRefs[label] = ref
end
function SecureHandlerWrapScript(frame, script, header, preBody, postBody)
	frame._wrappedScripts = frame._wrappedScripts or {}
	frame._wrappedScripts[script] = { header = header, pre = preBody, post = postBody }
end

SIM_CVARS = {
	Sound_MasterVolume = "1",
	Sound_EnableAllSound = "1",
	Sound_EnableSoundWhenGameIsInBG = "1",
	uiScale = "1",
	useUiScale = "0",
}

function LoggingCombat(on)
	if on ~= nil then SIM_COMBAT_LOG = not not on end
	return SIM_COMBAT_LOG == true
end
C_RestrictedActions = {
	IsAddOnRestrictionActive = function(kind)
		return LOCKDOWN == true and kind == Enum.AddOnRestrictionType.Combat
	end,
}
C_Traits = {
	GetConfigIDByTreeID = function() return nil end,
	GetNodeInfo = function() return nil end,
}
C_Calendar = {
	OpenCalendar = function() end,
	GetNumDayEvents = function() return 0 end,
	GetDayEvent = function() return nil end,
	GetDate = function() return C_DateAndTime.GetCurrentCalendarTime() end,
	SetAbsMonth = function() end,
	GetNumPendingInvites = function() return 0 end,
}
C_GameRules = {
	GetForeverExperiencePreset = function() return 1 end,
	GetCurrentGameModeRecordID = function() return 1 end,
	IsHardcoreActive = function() return false end,
	GetActiveGameMode = function() return 1 end,
}
C_PlayerInteractionManager = {
	IsInteractingWithNpcOfType = function() return false end,
	ClearInteraction = function() end,
}
C_QuestLine = {
	RequestQuestLinesForMap = function() end,
	GetAvailableQuestLines = function() return {} end,
}

TooltipDataProcessor = {
	_postCalls = {},
	_preCalls = {},
	_linePreCalls = {},
	_linePostCalls = {},
	AddTooltipPostCall = function(dataType, fn)
		TooltipDataProcessor._postCalls[dataType] = TooltipDataProcessor._postCalls[dataType] or {}
		local list = TooltipDataProcessor._postCalls[dataType]
		list[#list + 1] = fn
	end,
	AddTooltipPreCall = function(dataType, fn)
		TooltipDataProcessor._preCalls[dataType] = TooltipDataProcessor._preCalls[dataType] or {}
		local list = TooltipDataProcessor._preCalls[dataType]
		list[#list + 1] = fn
	end,
	AddLinePreCall = function(lineType, fn)
		TooltipDataProcessor._linePreCalls[lineType] = TooltipDataProcessor._linePreCalls[lineType] or {}
		local list = TooltipDataProcessor._linePreCalls[lineType]
		list[#list + 1] = fn
	end,
	AddLinePostCall = function(lineType, fn)
		TooltipDataProcessor._linePostCalls[lineType] = TooltipDataProcessor._linePostCalls[lineType] or {}
		local list = TooltipDataProcessor._linePostCalls[lineType]
		list[#list + 1] = fn
	end,
}

C_AddOns = {
	SaveAddOns = function() return true end,
	GetAddOnName = function(idx) local n = C_AddOns.GetAddOnInfo(idx); return n end,
	GetAddOnTitle = function(idx) local _, t = C_AddOns.GetAddOnInfo(idx); return t end,
	GetAddOnNotes = function(idx) local _, _, notes = C_AddOns.GetAddOnInfo(idx); return notes end,
	GetAddOnInterfaceVersion = function() return 16001 end,
	GetAddOnSecurity = function() return "INSECURE" end,
	GetAddOnLocalTable = function(name) return SIM_ADDON_TABLES[tostring(name)] end,
	DoesAddOnHaveLoadError = function() return false end,
	IsAddonVersionCheckEnabled = function() return true end,
	SetAddonVersionCheck = function(on) SIM_ADDON_VER_CHECK = not not on end,
	GetScriptsDisallowedForBeta = function() return false end,
}

-- Blizzard C++ UI/input/audio namespaces (CvarUtil.lua exposes global GetCVar/SetCVar/etc. on top of C_CVar)
C_CVar = {
	GetCVar = function(k) return SIM_CVARS[k] end,
	SetCVar = function(k, v) SIM_CVARS[k] = v ~= nil and tostring(v) or nil; return true end,
	SetTempCVar = function(k, v) SIM_TEMP_CVARS = SIM_TEMP_CVARS or {}; SIM_TEMP_CVARS[k] = SIM_CVARS[k]; SIM_CVARS[k] = v ~= nil and tostring(v) or nil; return true end,
	RemoveTempCVar = function(k) if SIM_TEMP_CVARS and SIM_TEMP_CVARS[k] ~= nil then SIM_CVARS[k] = SIM_TEMP_CVARS[k]; SIM_TEMP_CVARS[k] = nil end end,
	AreCVarsLoaded = function() return true end,
	GetCVarBool = function(k)
		local v = SIM_CVARS[k]
		if v == nil then return nil end
		return v == "1" or v == "true"
	end,
	GetCVarDefault = function(k) return SIM_CVARS[k] end,
	GetCVarInfo = function(k)
		local v = SIM_CVARS[k]
		return v, v, false, false, false, false, false
	end,
	GetCVarBitfield = function() return false end,
	SetCVarBitfield = function() return true end,
	RegisterCVar = function(k, v) if SIM_CVARS[k] == nil then SIM_CVARS[k] = v ~= nil and tostring(v) or "" end end,
	ResetTestCVars = function() SIM_TEMP_CVARS = {} end,
}
C_System = {
	GetFrameStack = function() return {} end,
}
C_Sound = {
	PlaySound = PlaySound,
	PlaySoundFile = PlaySoundFile,
	StopSound = StopSound,
	IsPlaying = function() return false end,
	GetSoundScaledVolume = function() return 1.0 end,
	PlayItemSound = function() return true, 0 end,
	PlaySoundWithOptions = function() return true, 0 end,
	PlayVocalErrorSound = function() return true, 0 end,
}
function Sound_GameSystem_GetNumOutputDrivers() return 1 end
function Sound_GameSystem_GetOutputDriverNameByIndex(idx) return "System Default" end
C_KeyBindings = {
	GetBindingContextForAction = function() return 1 end,
	GetCustomBindingType = function() return nil end,
	ActivateCustomBinding = function(t, b) SIM_CUSTOM_BIND = { t, b } end,
	DeactivateCustomBinding = function() SIM_CUSTOM_BIND = nil end,
	GetBindingIndex = function() return nil end,
}
do
	local _emLayouts = { activeLayout = 1, layouts = { { layoutName = "Modern", layoutType = 0, systems = {} } } }
	local _emAcct = {}
	local _emOpen = false
	C_EditMode = {
		GetLayouts = function() return _emLayouts end,
		SaveLayouts = function(info) if type(info) == "table" then _emLayouts = info end end,
		SetActiveLayout = function(idx) _emLayouts.activeLayout = tonumber(idx) or 1 end,
		GetAccountSettings = function() return _emAcct end,
		SetAccountSetting = function(k, v) _emAcct[k] = v end,
		IsValidLayoutName = function(name) return type(name) == "string" and #name > 0 end,
		ConvertLayoutInfoToString = function() return "" end,
		ConvertStringToLayoutInfo = function() return { layoutName = "Imported", layoutType = 1, systems = {} } end,
		OnEditModeExit = function() _emOpen = false end,
	}
end
C_InputInterfaceStyle = {
	GetCurrentStyle = function() return SIM_MOUSE_MODE and 0 or 1 end,
	GetCurrentInputInterfaceStyle = function() return SIM_MOUSE_MODE and 0 or 1 end,
}
C_GamePad = {
	IsEnabled = function() return not SIM_MOUSE_MODE end,
	GetActiveDeviceID = function() return 1 end,
	GetDeviceMappedState = function() return { labelStyle = "PS4" } end,
	GetAllConfigIDs = function() return {} end,
	ButtonBindingToIndex = function(binding)
		local map = {
			PAD1 = 1, PAD2 = 2, PAD3 = 3, PAD4 = 4,
			PADLSHOULDER = 5, PADRSHOULDER = 6, PADLTRIGGER = 7, PADRTRIGGER = 8,
			PADBACK = 9, PADFORWARD = 10, PADLSTICK = 11, PADRSTICK = 12,
			PADDUP = 13, PADDDOWN = 14, PADDLEFT = 15, PADDRIGHT = 16,
			PADSOCIAL = 17, PADSYSTEM = 18,
		}
		return map[tostring(binding or "")]
	end,
	ButtonIndexToBinding = function(idx)
		local rev = {
			"PAD1", "PAD2", "PAD3", "PAD4",
			"PADLSHOULDER", "PADRSHOULDER", "PADLTRIGGER", "PADRTRIGGER",
			"PADBACK", "PADFORWARD", "PADLSTICK", "PADRSTICK",
			"PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT",
			"PADSOCIAL", "PADSYSTEM",
		}
		return rev[tonumber(idx) or 0]
	end,
}
C_Texture = {
	GetAtlasInfo = function(name)
		return SIM_PY.get_atlas_info(tostring(name))
	end,
	GetAtlasExists = function(name) return C_Texture.GetAtlasInfo(name) ~= nil end,
	GetAtlasID = function() return 0 end,
	GetAtlasElementID = function() return 0 end,
	GetAtlasElements = function() return {} end,
	GetFilenameFromFileDataID = function() return "" end,
	IsTitleIconTextureReady = function() return false end,
	GetTitleIconTexture = function(_, _, cb) if type(cb) == "function" then cb(false) end end,
	SetTitleIconTexture = function() return false end,
	ClearTitleIconTexture = function() return false end,
	SetURLTexture = function() return false end,
}

-- Standard Blizzard global frames & fonts
local function _SIM_INIT_PANEL_TAB(tb)
	if tb.Left then return tb end
	tb:SetHeight(32)
	tb.Left = tb:CreateTexture(nil, "BACKGROUND")
	tb.Left:SetSize(10, 32)
	tb.Left:SetPoint("TOPLEFT", tb, "TOPLEFT", 0, 0)
	tb.Left:SetColorTexture(0.14, 0.14, 0.18, 0.95)
	tb.Right = tb:CreateTexture(nil, "BACKGROUND")
	tb.Right:SetSize(10, 32)
	tb.Right:SetPoint("TOPRIGHT", tb, "TOPRIGHT", 0, 0)
	tb.Right:SetColorTexture(0.14, 0.14, 0.18, 0.95)
	tb.Middle = tb:CreateTexture(nil, "BACKGROUND")
	tb.Middle:SetPoint("TOPLEFT", tb.Left, "TOPRIGHT", 0, 0)
	tb.Middle:SetPoint("BOTTOMRIGHT", tb.Right, "BOTTOMLEFT", 0, 0)
	tb.Middle:SetColorTexture(0.14, 0.14, 0.18, 0.95)
	tb.LeftActive = tb:CreateTexture(nil, "BACKGROUND")
	tb.LeftActive:SetSize(10, 32)
	tb.LeftActive:SetPoint("TOPLEFT", tb, "TOPLEFT", 0, 0)
	tb.LeftActive:SetColorTexture(0.26, 0.24, 0.18, 0.98)
	tb.LeftActive:Hide()
	tb.RightActive = tb:CreateTexture(nil, "BACKGROUND")
	tb.RightActive:SetSize(10, 32)
	tb.RightActive:SetPoint("TOPRIGHT", tb, "TOPRIGHT", 0, 0)
	tb.RightActive:SetColorTexture(0.26, 0.24, 0.18, 0.98)
	tb.RightActive:Hide()
	tb.MiddleActive = tb:CreateTexture(nil, "BACKGROUND")
	tb.MiddleActive:SetPoint("TOPLEFT", tb.LeftActive, "TOPRIGHT", 0, 0)
	tb.MiddleActive:SetPoint("BOTTOMRIGHT", tb.RightActive, "BOTTOMLEFT", 0, 0)
	tb.MiddleActive:SetColorTexture(0.26, 0.24, 0.18, 0.98)
	tb.MiddleActive:Hide()
	tb.Text = tb:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	tb.Text:SetPoint("CENTER", tb, "CENTER", 0, 2)
	tb:SetFontString(tb.Text)
	return tb
end
for _, n in ipairs({
	"WorldFrame", "Minimap", "MinimapCluster", "ChatFrame1", "ChatFrame1EditBox",
	"GameTooltip", "ItemRefTooltip", "ContainerFrameCombinedBags", "CharacterFrame", "PaperDollFrame", "TalkingHeadFrame", "ColorPickerFrame", "GlobalFXDialogModelScene",
	"AuctionHouseFrame", "AuctionFrame", "MerchantFrame", "MailFrame", "SettingsPanel",
	"WorldMapFrame", "EditModeManagerFrame", "SmartNavigation", "PlayerFrame", "TargetFrame",
	"MainMenuBar", "GameMenuFrame", "GossipFrame", "QuestFrame", "SpellBookFrame",
	"ObjectiveTrackerFrame", "ProfessionsRecipeTracker", "CompactRaidFrameManager", "UIErrorsFrame", "StaticPopup1",
}) do
	if not _G[n] then
		local f = CreateFrame("Frame", n, UIParent)
		if n == "AuctionHouseFrame" or n == "AuctionFrame" or n == "MerchantFrame"
			or n == "MailFrame" or n == "SettingsPanel" or n == "WorldMapFrame"
			or n == "GameMenuFrame" or n == "GossipFrame" or n == "QuestFrame"
			or n == "GameTooltip" or n == "ItemRefTooltip" or n == "StaticPopup1" then
			f:Hide()
		end
		if n == "QuestFrame" or n == "CharacterFrame" or n == "MerchantFrame" or n == "MailFrame"
			or n == "GossipFrame" or n == "SpellBookFrame" or n == "AuctionHouseFrame"
			or n == "SettingsPanel" or n == "WorldMapFrame" then
			f.TitleContainer = CreateFrame("Frame", nil, f)
			f.TitleContainer.TitleText = f.TitleContainer:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			f.CloseButton = CreateFrame("Button", nil, f)
		end
		if n == "QuestFrame" then
			local qr = CreateFrame("Frame", "QuestInfoRewardsFrame", f)
			qr.MoneyFrame = CreateFrame("Frame", "QuestInfoMoneyFrame", qr)
			CreateFrame("Frame", "QuestFrameDetailPanel", f)
			CreateFrame("Frame", "QuestFrameRewardPanel", f)
			CreateFrame("Frame", "QuestFrameGreetingPanel", f)
			CreateFrame("Frame", "QuestFrameProgressPanel", f)
			local qm = CreateFrame("ModelScene", "QuestModelScene", UIParent)
			qm:Hide()
		end
		if n == "AuctionHouseFrame" then
			f:SetSize(838, 538)
			f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
			f.Bg = f:CreateTexture(nil, "BACKGROUND")
			f.Bg:SetAllPoints(f)
			f.Bg:SetColorTexture(0.08, 0.08, 0.10, 0.96)
			f.DisplayMode = { Buy = 1, ItemBuy = 2, CommoditiesBuy = 3, ItemSell = 4, CommoditiesSell = 5, Auctions = 6 }
			f.Tabs = {}
			local tabLabels = { "Buy", "Sell", "Auctions" }
			for ti, lbl in ipairs(tabLabels) do
				local tb = _SIM_INIT_PANEL_TAB(CreateFrame("Button", "AuctionHouseFrameTab" .. ti, f))
				tb:SetSize(90, 32)
				tb:SetText(lbl)
				if ti == 1 then
					tb:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, 2)
				else
					tb:SetPoint("TOPLEFT", f.Tabs[ti - 1], "TOPRIGHT", 4, 0)
				end
				f.Tabs[ti] = tb
			end
			f.BuyTab, f.SellTab, f.AuctionsTab = f.Tabs[1], f.Tabs[2], f.Tabs[3]
			f.SetTitle = function(self, t) self.TitleContainer.TitleText:SetText(tostring(t or "")) end
			f.SetDisplayMode = function(self, mode) self.displayMode = mode end
			f.GetDisplayMode = function(self) return self.displayMode end
			f.ClearPostItem = function() end
			f.IsVisible = function(self) return self.shown == true end
			f.BrowseResultsFrame = CreateFrame("Frame", nil, f)
			f.ItemBuyFrame = CreateFrame("Frame", nil, f)
			f.CommoditiesBuyFrame = CreateFrame("Frame", nil, f)
			f.ItemSellFrame = CreateFrame("Frame", nil, f)
			f.CommoditiesSellFrame = CreateFrame("Frame", nil, f)
			f.AuctionsFrame = CreateFrame("Frame", nil, f)
			f.SearchBar = CreateFrame("Frame", nil, f)
			f.MoneyFrameBorder = CreateFrame("Frame", nil, f)
			f.MoneyFrameBorder.MoneyFrame = CreateFrame("Frame", nil, f.MoneyFrameBorder)
			local mpf = CreateFrame("Frame", "AuctionHouseMultisellProgressFrame", UIParent)
			mpf.ProgressBar = CreateFrame("StatusBar", nil, mpf)
			mpf.Start = function(self, icon, total) self._icon, self._total = icon, total end
			mpf.Refresh = function(self, cur, total) self._cur, self._total = cur, total end
			mpf:Hide()
		end
		if n == "ProfessionsRecipeTracker" then
			f.Header = CreateFrame("Frame", nil, f)
		end
	end
end
DEFAULT_CHAT_FRAME = ChatFrame1
ChatFrame1.AddMessage = function(self, msg)
	SIM_CHAT_MESSAGES = SIM_CHAT_MESSAGES or {}
	SIM_CHAT_MESSAGES[#SIM_CHAT_MESSAGES + 1] = tostring(msg or "")
end
WorldMapFrame.ScrollContainer = WorldMapFrame.ScrollContainer or CreateFrame("Frame", nil, WorldMapFrame)
SmartNavigation.Pointer = SmartNavigation.Pointer or CreateFrame("Frame", nil, SmartNavigation)
SmartNavigation.Pointer.Icon = SmartNavigation.Pointer.Icon or CreateFrame("Frame", nil, SmartNavigation.Pointer)
SmartNavigation.Pointer.Icon.Cursor = SmartNavigation.Pointer.Icon.Cursor or SmartNavigation.Pointer.Icon:CreateTexture(nil, "OVERLAY")
function SmartNavigation:UpdateParent(parent) end
function SmartNavigation:SetTargetButtonForFrame(frame, btn) self._targets = self._targets or {} self._targets[frame] = btn end
function SmartNavigation:ClearTargetButtonForFrame(frame) if self._targets then self._targets[frame] = nil end end
function SmartNavigation:SelectButton(btn) self.currentButton = btn end
function SmartNavigation:GetCurrentButton() return self.currentButton end
function SmartNavigation_MarkFrameFocusable(frame) if frame then frame._focusable = true end end
function SmartNavigation_MarkFrameIgnored(frame) if frame then frame._ignored = true end end
function SmartNavigation_ClearIgnoreStatus(frame) if frame then frame._ignored = nil end end
function SmartNavigation_SetFrameFocusable(frame, on) if frame then frame._focusable = not not on end end

for _, fn in ipairs({
	"GameFontNormal", "GameFontNormalSmall", "GameFontNormalLarge", "GameFontNormalHuge",
	"GameFontHighlight", "GameFontHighlightSmall", "GameFontHighlightLarge", "GameFontHighlightMed2",
	"GameFontDisable", "GameFontDisableSmall", "GameFontWhite", "GameFontWhiteSmall",
	"ChatFontNormal", "NumberFontNormal", "NumberFontNormalSmall", "SystemFont_Shadow_Med1",
	"QuestFont", "GameTooltipText", "GameTooltipHeaderText", "TextStatusBarText",
}) do
	if not _G[fn] then CreateFont(fn) end
end

-- GamepadMode focus manager
GamepadMode = {
	FrameControlsManager = {
		isUIFocused = true,
		focusedFrame = nil,
		SetFocus = function(self, f)
			local prev = self.focusedFrame
			if prev and prev ~= f and prev.FrameGlow then prev.FrameGlow:Hide() end
			self.focusedFrame = f
			self.isUIFocused = (f ~= nil)
			if f and f.FrameGlow and not SIM_MOUSE_MODE then f.FrameGlow:Show() end
			if EventRegistry and EventRegistry.TriggerEvent then
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		FrameShown = function(self, f, passive, shouldFocus)
			if not f then return end
			if not passive and shouldFocus ~= false and not SIM_MOUSE_MODE then
				self:SetFocus(f)
			elseif EventRegistry and EventRegistry.TriggerEvent then
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		FrameHidden = function(self, f)
			if self.focusedFrame == f then
				self:ClearFocus()
			elseif EventRegistry and EventRegistry.TriggerEvent then
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		GetFocusedFrame = function(self) return self.focusedFrame end,
		ClearFocus = function(self)
			if self.focusedFrame and self.focusedFrame.FrameGlow then self.focusedFrame.FrameGlow:Hide() end
			self.focusedFrame = nil
			self.isUIFocused = false
			if EventRegistry and EventRegistry.TriggerEvent then
				EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
			end
		end,
		RefreshFocus = function() end,
		SelectButton = function() end,
		GetSelectedButton = function() return nil end,
		UpdateNavigation = function() end,
		IsUIFocused = function(self) return self.isUIFocused == true end,
	},
}

-- PanelTemplates & ButtonFrameTemplate are provided by real Blizzard SharedUIPanelTemplates.lua
GetAppropriateTooltip = GetAppropriateTooltip or function() return GameTooltip end
function CloseSpecialWindows() end
function ShowUIPanel(f)
	if not f then return end
	f:Show()
	if GamepadMode and GamepadMode.FrameControlsManager and not SIM_MOUSE_MODE then
		GamepadMode.FrameControlsManager:SetFocus(f)
	end
end
function HideUIPanel(f)
	if not f then return end
	f:Hide()
	if GamepadMode and GamepadMode.FrameControlsManager and GamepadMode.FrameControlsManager.focusedFrame == f then
		GamepadMode.FrameControlsManager:ClearFocus()
	end
end
UIPanelWindows, UISpecialFrames, StaticPopupDialogs = {}, {}, {}
function SetUIPanelAttribute(f, name, value)
	if not f then return end
	local key = f.GetName and f:GetName()
	if key and UIPanelWindows[key] then UIPanelWindows[key][name] = value end
end
function GetUIPanelLayoutAttribute(name)
	if name == "PANEl_SPACING_X" or name == "PANEL_SPACING_X" then return 16 end
	return 0
end
SlashCmdList, hash_SlashCmdList = {}, {}
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = {
	Event = { OnValueChanged = "OnValueChanged" },
	Label = { Left = 1, Right = 2, Top = 3, Min = 4, Max = 5 },
}
function CreateSettingsListSectionHeaderInitializer(name, tooltip)
	return { name = name, tooltip = tooltip, kind = "SectionHeader" }
end
function CreateSettingsButtonInitializer(name, buttonText, onClick, tooltip, addSearchTags)
	return { name = name, buttonText = buttonText, onClick = onClick, tooltip = tooltip, addSearchTags = addSearchTags, kind = "Button" }
end
do
	local _categories, _settings, _openCat = {}, {}, nil
	local function makeCategory(frame, name, parent)
		local layout = { _inits = {}, AddInitializer = function(self, init) self._inits[#self._inits + 1] = init end }
		local cat = {
			frame = frame, name = name, ID = name, parent = parent, _layout = layout, _subcategories = {},
			GetID = function(self) return self.ID end,
			GetName = function(self) return self.name end,
			SetOrder = function(self, o) self._order = o end,
			GetSubcategories = function(self) return self._subcategories end,
		}
		if parent and parent._subcategories then parent._subcategories[#parent._subcategories + 1] = cat end
		_categories[name] = cat
		return cat, layout
	end
	Settings = {
		VarType = { Boolean = "boolean", String = "string", Number = "number" },
		Default = { True = true, False = false },
		CommitFlag = { None = 0, ClientRestart = 1, ForceRestart = 2, GxRestart = 4, UpdateWindow = 8, SaveBindings = 16, Revertable = 32, Apply = 64, UIReload = 128 },
		RegisterCanvasLayoutCategory = function(frame, name) return makeCategory(frame, name, nil) end,
		RegisterCanvasLayoutSubcategory = function(parentCat, frame, name) return makeCategory(frame, name, parentCat) end,
		RegisterVerticalLayoutCategory = function(name) return makeCategory(nil, name, nil) end,
		RegisterVerticalLayoutSubcategory = function(parentCat, name) return makeCategory(nil, name, parentCat) end,
		RegisterAddOnSetting = function(cat, var, key, tbl, vtype, name, default)
			if tbl and tbl[key] == nil then tbl[key] = default end
			local s = { category = cat, variable = var, key = key, tbl = tbl, name = name, default = default }
			function s:SetValueChangedCallback(fn) self._cb = fn end
			function s:SetCommitFlags(...) self._commitFlags = { ... } end
			function s:GetValue() return tbl and tbl[key] end
			function s:SetValue(v)
				if tbl then tbl[key] = v end
				if self._cb then self._cb(self, v) end
			end
			_settings[var] = s
			return s
		end,
		RegisterProxySetting = function(cat, var, vtype, name, default, getValue, setValue)
			local s = { category = cat, variable = var, name = name, default = default, _get = getValue, _set = setValue }
			function s:SetValueChangedCallback(fn) self._cb = fn end
			function s:SetCommitFlags(...) self._commitFlags = { ... } end
			function s:GetValue() return self._get and self._get() or self.default end
			function s:SetValue(v)
				if self._set then self._set(v) end
				if self._cb then self._cb(self, v) end
			end
			_settings[var] = s
			return s
		end,
		GetCategory = function(id) return _categories[id] end,
		GetSetting = function(var) return _settings[var] end,
		GetValue = function(var) local s = _settings[var] return s and s:GetValue() or nil end,
		SetValue = function(var, v) local s = _settings[var] if s then s:SetValue(v) end end,
		CreateControlTextContainer = function()
			local c = { _opts = {} }
			function c:Add(val, label, tooltip) self._opts[#self._opts + 1] = { value = val, label = label, tooltip = tooltip } end
			function c:GetData() return self._opts end
			return c
		end,
		CreateCheckbox = function(cat, setting, tooltip) return { category = cat, setting = setting, tooltip = tooltip } end,
		CreateDropdown = function(cat, setting, opts, tooltip) return { category = cat, setting = setting, options = opts, tooltip = tooltip } end,
		CreateSlider = function(cat, setting, opts, tooltip) return { category = cat, setting = setting, options = opts, tooltip = tooltip } end,
		CreateSliderOptions = function(lo, hi, step)
			return { minValue = lo, maxValue = hi, steps = step, SetLabelFormatter = function(self, ...) self._fmt = { ... } end }
		end,
		RegisterAddOnCategory = function(cat) if cat and cat.ID then _categories[cat.ID] = cat end end,
		OpenToCategory = function(id) _openCat = id end,
	}
end
do
	local function makeMenuNode()
		local n = { _children = {} }
		function n:CreateTitle(t) local c = makeMenuNode(); c.title = t; self._children[#self._children + 1] = c; return c end
		function n:CreateButton(t, cb, d) local c = makeMenuNode(); c.text, c.cb, c.data = t, cb, d; self._children[#self._children + 1] = c; return c end
		function n:CreateDivider() local c = makeMenuNode(); c.divider = true; self._children[#self._children + 1] = c; return c end
		function n:CreateSpacer() local c = makeMenuNode(); c.spacer = true; self._children[#self._children + 1] = c; return c end
		function n:CreateCheckbox(t, isSel, setSel, d) local c = makeMenuNode(); c.text, c.isSel, c.setSel, c.data = t, isSel, setSel, d; self._children[#self._children + 1] = c; return c end
		function n:CreateRadio(t, isSel, setSel, d) local c = makeMenuNode(); c.text, c.isSel, c.setSel, c.data = t, isSel, setSel, d; self._children[#self._children + 1] = c; return c end
		function n:SetTooltip(fn) self._tooltip = fn; return self end
		function n:SetEnabled(v) self._enabled = v; return self end
		function n:AddInitializer(fn) self._init = fn; return self end
		function n:SetScrollMode(h) self._scrollH = h; return self end
		function n:SetTag(tag) self._tag = tag; return self end
		return n
	end
	MenuUtil = {
		CreateContextMenu = function(owner, gen)
			local root = makeMenuNode()
			if type(gen) == "function" then gen(owner, root) end
			return root
		end,
		CreateRadioMenu = function(owner, isSelected, setSelected, ...)
			local items = { ... }
			if type(owner) == "table" and owner.SetupMenu then
				owner:SetupMenu(function(_, root)
					for _, entry in ipairs(items) do
						if type(entry) == "table" then root:CreateRadio(entry[1], isSelected, setSelected, entry[2]) end
					end
				end)
			end
			return owner
		end,
		CreateCheckboxMenu = function(owner, isSelected, setSelected, ...)
			local items = { ... }
			if type(owner) == "table" and owner.SetupMenu then
				owner:SetupMenu(function(_, root)
					for _, entry in ipairs(items) do
						if type(entry) == "table" then root:CreateCheckbox(entry[1], isSelected, setSelected, entry[2]) end
					end
				end)
			end
			return owner
		end,
		CreateButtonMenu = function(owner, ...)
			local items = { ... }
			if type(owner) == "table" and owner.SetupMenu then
				owner:SetupMenu(function(_, root)
					for _, entry in ipairs(items) do
						if type(entry) == "table" then root:CreateButton(entry[1], entry[2], entry[3]) end
					end
				end)
			end
			return owner
		end,
		HookTooltipScripts = function(elem, fn) if type(elem) == "table" then elem._menuTooltip = fn end end,
		SetElementText = function(elem, t) if type(elem) == "table" then elem.text = t end end,
	}
end

-- Tooltip & standard chat/unit/world stubs (enriched by WorldState in M2)
GameTooltip.lines = {}
function GameTooltip:SetOwner(owner, anchor, x, y)
	self.owner, self.ownerAnchor, self.ownerX, self.ownerY, self.link, self.points = owner, anchor or "ANCHOR_RIGHT", x or 0, y or 0, nil, {}
	self.lines = {}
	self:Show()
end
function GameTooltip:IsOwned(owner) return self.owner == owner and self:IsShown() end
function GameTooltip:GetOwner() return self.owner end
if ColorPickerFrame then
	ColorPickerFrame.GetColorRGB = ColorPickerFrame.GetColorRGB or function() return 1, 1, 1 end
	ColorPickerFrame.GetColorAlpha = ColorPickerFrame.GetColorAlpha or function() return 1 end
	ColorPickerFrame.Content = ColorPickerFrame.Content or CreateFrame("Frame", nil, ColorPickerFrame)
	ColorPickerFrame.Content.ColorPicker = ColorPickerFrame.Content.ColorPicker or CreateFrame("Frame", nil, ColorPickerFrame.Content)
end
function GameTooltip:SetText(t, r, g, b) self.lines = { { left = t, lr = r, lg = g, lb = b } } end
function GameTooltip:AddLine(t, r, g, b, wrap) self.lines[#self.lines + 1] = { left = t, lr = r, lg = g, lb = b, wrap = wrap } end
function GameTooltip:AddDoubleLine(l, r, lr, lg, lb, rr, rg, rb)
	self.lines[#self.lines + 1] = { left = l, right = r, lr = lr, lg = lg, lb = lb, rr = rr, rg = rg, rb = rb }
end
function GameTooltip:ClearLines() self.lines = {} end
function GameTooltip:SetHyperlink(link) self.link, self.sets = link, (self.sets or 0) + 1 end
function GameTooltip:SetItemByID(id) self.itemID = id end
function GameTooltip:SetBagItem(b, s) self.bag, self.slot = b, s end
function GameTooltip:SetInventoryItem(u, s) self.unit, self.slot = u, s end

-- Baseline player/world/inventory/economy APIs (replaced/backed by WorldState in M2)
function UnitName(u) if u == "player" then return "Thrall" end return nil end
function UnitNameUnmodified(u) return UnitName(u) end
function UnitFullName(u) if u == "player" then return "Thrall", "Dreamscythe" end return nil end
function GetRealmName() return "Dreamscythe" end
function GetNormalizedRealmName() return "Dreamscythe" end
function UnitGUID(u) if u == "player" then return "Player-5827-00000001" end return nil end
function UnitClass(u) return "Shaman", "SHAMAN", 7 end
function UnitRace(u) return "Orc", "Orc", 2 end
function UnitLevel(u) return 60 end
function UnitSex(u) return 2 end
function UnitFactionGroup(u) return "Horde", "Horde" end
function UnitHealth(u) return 4200 end
function UnitHealthMax(u) return 4200 end
function UnitHealthPercent(u, includePredicted, curve)
	local m = UnitHealthMax(u)
	local p = (m and m > 0) and ((UnitHealth(u) or 0) / m) or 0
	if type(curve) == "table" and curve.Evaluate then return curve:Evaluate(p) end
	return p
end
function UnitPower(u) return 5400 end
function UnitPowerMax(u) return 5400 end
function UnitPowerPercent(u, powerType, unmodified, curve)
	local m = UnitPowerMax(u, powerType)
	local p = (m and m > 0) and ((UnitPower(u, powerType) or 0) / m) or 0
	if type(curve) == "table" and curve.Evaluate then return curve:Evaluate(p) end
	return p
end
function GetGameTime() return 12, 0 end
function UnitXP(u) return 0 end
function UnitXPMax(u) return 1 end
function UnitIsDeadOrGhost(u) return false end
function UnitIsDead(u) return false end
function UnitIsGhost(u) return false end
function UnitAffectingCombat(u) return LOCKDOWN == true end
function UnitExists(u) return u == "player" end
function UnitIsVisible(u) return u == "player" end
function UnitIsPlayer(u) return u == "player" end
function UnitCastingInfo() return nil end
function UnitChannelInfo() return nil end
function UnitCastingDuration() return nil end
function UnitChannelDuration() return nil end
function UnitPlayerControlled(u) return u == "player" end
function UnitIsTapDenied() return false end
function UnitInPartyIsAI() return false end
function UnitIsUnit(a, b) return a == b end
function GetAutoCompleteRealms() return {} end
function SecureButton_GetUnit(frame)
	return type(frame) == "table" and frame.GetAttribute and frame:GetAttribute("unit") or nil
end
function SecureButton_GetModifiedUnit(frame)
	return SecureButton_GetUnit(frame)
end
function UnitOnTaxi() return false end
function UnitPosition() return 1600.0, -4400.0, 0.0, 1 end
function IsMounted() return false end
function IsIndoors() return false end
function IsOutdoors() return true end
function IsSwimming() return false end
function IsFalling() return false end
function IsResting() return true end
function IsInInstance() return false, "none" end
function IsInGroup() return false end
function IsInRaid() return false end
function GetNumGroupMembers() return 0 end
function GetMoney() return 1254320 end
function GetZoneText() return "Orgrimmar" end
function GetRealZoneText() return "Orgrimmar" end
function GetSubZoneText() return "Valley of Strength" end
function GetMinimapZoneText() return "Valley of Strength" end
function GetBindLocation() return "Orgrimmar" end
function GetPlayerFacing() return 0.0 end
function GetUnitSpeed() return 0 end
function GetInstanceInfo() return "Kalimdor", "none", 0, "", 0, 0, false, 1 end
function GetCurrentRegion() return 1 end
function GetCurrentRegionName() return "US" end
function GetCoinTextureString(c) return tostring(c or 0) .. "c" end
function GetInventorySlotInfo(slot) return 1, nil end
function GetInventoryItemID() return nil end
function GetInventoryItemLink() return nil end
function GetInventoryItemTexture() return nil end
function GetInventoryItemQuality() return nil end
function GetInventoryItemDurability() return nil end
function GetNumSkillLines() return 0 end
function GetSkillLineInfo() return nil end
function GetNumFactions() return 0 end
function GetFactionInfo() return nil end
function GetNumSpellTabs() return 0 end
function GetSpellTabInfo() return nil end
function GetSpellInfo() return nil end
function GetSpellCooldown() return 0, 0, 1 end
function IsPlayerSpell() return false end
function IsSpellKnown() return false end
function GetItemInfo() return nil end
function GetItemInfoInstant(id) return tonumber(id) end
function GetItemCount() return 0 end
function GetItemIcon() return 134400 end
function GetInboxNumItems() return 0, 0 end
function GetInboxHeaderInfo() return nil end
function GetInboxItem() return nil end
function GetInboxText() return nil end
function InboxItemCanDelete() return true end
function GetInboxInvoiceInfo() return nil end
ATTACHMENTS_MAX_RECEIVE = 12
ATTACHMENTS_MAX_SEND = 12
function HasSendMailItem() return false end
function GetSendMailItem() return nil end
function GetSendMailItemLink() return nil end
function GetSendMailMoney() return 0 end
do
	local _mailOpening = false
	C_Mail = {
		IsCommandPending = function() return false end,
		CanCheckInbox = function() return true, 0 end,
		IsCODEnabled = function() return true end,
		HasInboxMoney = function() return false end,
		GetCraftingOrderMailInfo = function() return nil end,
		SetOpeningAll = function(on) _mailOpening = not not on end,
	}
end
function HasNewMail() return false end
function CheckInbox() end
function GetSendMailPrice() return 30 end
function GetMerchantNumItems() return 0 end
function GetMerchantItemInfo() return nil end
function GetMerchantItemLink() return nil end
function CanMerchantRepair() return false end
function GetRepairAllCost() return 0, false end
function GetNumAuctionItems() return 0, 0 end
function GetAuctionItemInfo() return nil end
function GetAuctionItemLink() return nil end
function GetAuctionItemTimeLeft() return 3 end
function CanSendAuctionQuery() return true, false end
function QueryAuctionItems() end
function GetNumTradeSkills() return 0 end
function GetTradeSkillInfo() return nil end
function GetNumCrafts() return 0 end
function GetCraftInfo() return nil end
function GetNumTrainerServices() return 0 end
function GetNumQuestLogEntries() return 0, 0 end
function GetQuestLogTitle() return nil end
function GetNumQuestLeaderBoards() return 0 end
function GetQuestLogLeaderBoard() return nil end
function GetQuestGreenRange() return 12 end
function GetNumQuests() return 0 end
function GetNumAvailableQuests() return 0 end
function GetNumActiveQuests() return 0 end
function GetNumGossipOptions() return 0 end
function GetNumTrackingTypes() return 0 end
function GetNumWorldMapOverlays() return 0 end
function GetCorpseRecoveryDelay() return 0 end
function GetReleaseTimeRemaining() return 0 end
function GetNumBindings() return 0 end
function GetActionInfo() return nil end
function GetActionBarPage() return 1 end
NUM_ACTIONBAR_BUTTONS = NUM_ACTIONBAR_BUTTONS or 12
NUM_PET_ACTION_SLOTS = NUM_PET_ACTION_SLOTS or 10
NUM_STANCE_SLOTS = NUM_STANCE_SLOTS or 10
function GetShapeshiftForm() return 0 end
function GetNumShapeshiftForms() return 0 end
function PetHasActionBar() return false end
function GetPetActionInfo() return nil end
function GetPetActionCooldown() return 0, 0, 0 end
function IsPetAttackAction() return false end
function SetPortraitTexture(tex, unit)
	if type(tex) == "table" and tex.SetTexture then tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark") end
end
function HasAction() return false end
function GetNumMacroIcons() return 0 end
function GetNumMacros() return 0, 0 end
function GetNumCompanions() return 0 end
function GetNumTalentTabs() return 0 end
function GetProfessions() return nil end
function GetSpellBookItemInfo() return nil end
function GetSpellBookItemName() return nil end
function GetTimeToWellRested() return nil end
function GetXPExhaustion() return nil end
function GetWatchedFactionInfo() return nil end
do
	local _channels = {}
	function GetChannelList()
		local out = {}
		for i, name in ipairs(_channels) do
			out[#out + 1] = i; out[#out + 1] = name; out[#out + 1] = false
		end
		return unpack(out)
	end
	function GetChannelName(idOrName)
		if type(idOrName) == "number" then
			return idOrName, _channels[idOrName], 0
		end
		for i, name in ipairs(_channels) do
			if name == idOrName then return i, name, 0 end
		end
		return 0, nil, 0
	end
	function JoinChannelByName(name)
		for i, n in ipairs(_channels) do if n == name then return i, name end end
		_channels[#_channels + 1] = tostring(name or "")
		return #_channels, _channels[#_channels]
	end
	JoinPermanentChannel = JoinChannelByName
	function LeaveChannelByName(name)
		for i = #_channels, 1, -1 do
			if _channels[i] == name then table.remove(_channels, i) end
		end
	end
end
function GetNumFriends() return 0 end
function GetNumGuildMembers() return 0, 0, 0 end
function IsInGuild() return false end
function GetGuildInfo() return nil end
function GetNumSavedInstances() return 0 end
function GetNumBattlefieldScores() return 0 end
function GetNumRoutes() return 0 end
function NumTaxiNodes() return 0 end
function TaxiNodeName() return "" end
function TaxiNodePosition() return 0, 0 end
function TaxiNodeGetType() return "NONE" end
function GetNumLootItems() return 0 end
function GetLootSlotInfo() return nil end
function GetLootSlotLink() return nil end
function GetLootSourceInfo() return nil end
function GetLootMethod() return "freeforall", 0, 0 end
function CombatLogGetCurrentEventInfo() return nil end

C_Map = {
	GetBestMapForUnit = function(u) if u == "player" then return 1454 end return nil end,
	GetPlayerMapPosition = function() return { x = 0.50, y = 0.65, GetXY = function(s) return s.x, s.y end } end,
	GetMapInfo = function(id) return { mapID = id, name = id == 1454 and "Orgrimmar" or ("Map " .. tostring(id)), mapType = 3, parentMapID = 1414 } end,
	GetMapChildrenInfo = function() return {} end,
	GetMapWorldSize = function() return 1400, 933 end,
	GetWorldPosFromMapPos = function(id, pos)
		local mx = (type(pos) == "table" and tonumber(pos.x)) or 0.5
		local my = (type(pos) == "table" and tonumber(pos.y)) or 0.65
		return 1, CreateVector2D(1600 + (mx - 0.5) * 1400, -4400 + (my - 0.65) * 935)
	end,
	GetMapPosFromWorldPos = function() return 1454, CreateVector2D(0.5, 0.65) end,
	GetUserWaypoint = function() return nil end,
	HasUserWaypoint = function() return false end,
	ClearUserWaypoint = function() end,
	SetUserWaypoint = function() end,
	GetMapArtID = function() return 1 end,
	GetMapArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 } } end,
	GetMapArtLayerTextures = function() return {} end,
	GetMapHighlightInfoAtPosition = function() return nil end,
	GetAreaInfo = function(id) return "Area " .. tostring(id) end,
}
C_MapExplorationInfo = {
	GetExploredMapTextures = function() return {} end,
	GetExploredAreaIDsAtPosition = function() return {} end,
}
do
	local _autosortBag, _autosortBank, _sortRTL, _insertLTR = false, false, false, false
	local _bagFlags, _picked, _lastUsed, _split, _sortedAt, _sortedBankAt = {}, nil, nil, nil, 0, 0
	C_Container = {
		GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
		GetContainerNumFreeSlots = function(b) return b == 0 and 16 or 0, 0 end,
		GetContainerFreeSlots = function(b)
			local n = C_Container.GetContainerNumSlots(b)
			local out = {}
			for i = 1, n do if not C_Container.GetContainerItemInfo(b, i) then out[#out + 1] = i end end
			return out
		end,
		GetContainerItemInfo = function() return nil end,
		GetContainerItemID = function() return nil end,
		GetContainerItemLink = function() return nil end,
		GetContainerItemCooldown = function() return 0, 0, 1 end,
		GetContainerItemDurability = function() return nil, nil end,
		GetContainerItemPurchaseInfo = function() return 0, 0, 0, false, false end,
		HasContainerItem = function(b, s) return C_Container.GetContainerItemInfo(b, s) ~= nil end,
		IsContainerFiltered = function() return false end,
		GetItemCooldown = function() return 0, 0, 1 end,
		PickupContainerItem = function(b, s) _picked = { b, s } end,
		UseContainerItem = function(b, s) _lastUsed = { b, s } end,
		SplitContainerItem = function(b, s, q) _split = { b, s, q } end,
		GetBagName = function(b) return b == 0 and "Backpack" or nil end,
		ContainerIDToInventoryID = function(b) b = tonumber(b) or 0; if b >= 1 then return 30 + b end return nil end,
		GetBackpackAutosortDisabled = function() return _autosortBag end,
		SetBackpackAutosortDisabled = function(on) _autosortBag = not not on end,
		GetBankAutosortDisabled = function() return _autosortBank end,
		SetBankAutosortDisabled = function(on) _autosortBank = not not on end,
		GetSortBagsRightToLeft = function() return _sortRTL end,
		SetSortBagsRightToLeft = function(on) _sortRTL = not not on end,
		GetInsertItemsLeftToRight = function() return _insertLTR end,
		SetInsertItemsLeftToRight = function(on) _insertLTR = not not on end,
		GetBagSlotFlag = function(b, f) return _bagFlags[tostring(b) .. ":" .. tostring(f)] == true end,
		SetBagSlotFlag = function(b, f, on) _bagFlags[tostring(b) .. ":" .. tostring(f)] = not not on end,
		SortBags = function() _sortedAt = GetTime() end,
		SortBankBags = function() _sortedBankAt = GetTime() end,
	}
end
do
	local _itemLoadQueue = {}
	local _ITEM_CLASSES = {
		[0] = "Consumable", [1] = "Container", [2] = "Weapon", [3] = "Gem", [4] = "Armor",
		[5] = "Reagent", [6] = "Projectile", [7] = "Trade Goods", [8] = "Item Enhancement",
		[9] = "Recipe", [10] = "Money", [11] = "Quiver", [12] = "Quest", [13] = "Key",
		[14] = "Permanent", [15] = "Miscellaneous", [16] = "Glyph", [17] = "Battle Pets",
		[18] = "WoW Token", [19] = "Profession",
	}
	local _ITEM_SUBCLASSES = {
		[0] = { [0] = "Explosives", [1] = "Potions", [2] = "Elixirs", [3] = "Flasks", [4] = "Scrolls", [5] = "Food & Drink", [6] = "Permanent", [7] = "Bandages", [8] = "Other", [13] = "Draughts", [14] = "Devices", [15] = "Temporary" },
		[1] = { [0] = "Bag", [1] = "Soul Bag", [2] = "Herb Bag", [3] = "Enchanting Bag", [4] = "Engineering Bag", [6] = "Mining Bag", [7] = "Leatherworking Bag", [9] = "Tackle Box", [10] = "Cooking Bag", [11] = "Reagent Bag", [12] = "Trinket Bag" },
		[2] = { [0] = "One-Handed Axes", [1] = "Two-Handed Axes", [2] = "Bows", [3] = "Guns", [4] = "One-Handed Maces", [5] = "Two-Handed Maces", [6] = "Polearms", [7] = "One-Handed Swords", [8] = "Two-Handed Swords", [9] = "Warglaives", [10] = "Staves", [11] = "One-Handed Exotics", [12] = "Two-Handed Exotics", [13] = "Fist Weapons", [14] = "Miscellaneous", [15] = "Daggers", [16] = "Thrown", [17] = "Spears", [18] = "Crossbows", [19] = "Wands", [20] = "Fishing Pole" },
		[3] = { [0] = "Jewelry(OBSOLETE)" },
		[4] = { [0] = "Miscellaneous", [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate", [5] = "Cosmetic", [6] = "Shields", [7] = "Librams", [8] = "Idols", [9] = "Totems" },
		[5] = { [0] = "Reagent" },
		[6] = { [0] = "Wand(OBSOLETE)", [1] = "Bolt(OBSOLETE)", [2] = "Arrow", [3] = "Bullet", [4] = "Thrown(OBSOLETE)" },
		[7] = { [0] = "Trade Goods (OBSOLETE)", [1] = "Parts", [2] = "Explosives (OBSOLETE)", [3] = "Devices (OBSOLETE)", [5] = "Cloth", [6] = "Leather", [7] = "Metal & Stone", [8] = "Cooking", [9] = "Herb", [10] = "Elemental", [11] = "Other", [12] = "Enchanting" },
		[8] = { [0] = "Generic(OBSOLETE)" },
		[9] = { [0] = "Book", [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering", [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing" },
		[10] = { [0] = "Money(OBSOLETE)" },
		[11] = { [0] = "Quiver(OBSOLETE)", [1] = "Quiver(OBSOLETE)", [2] = "Quiver", [3] = "Ammo Pouch" },
		[12] = { [0] = "Quest" },
		[13] = { [0] = "Key", [1] = "Lockpick" },
		[14] = { [0] = "Permanent" },
		[15] = { [0] = "Junk", [1] = "Reagent", [2] = "Pet", [3] = "Holiday", [4] = "Other", [5] = "Mount" },
		[17] = { [0] = "Humanoid", [1] = "Dragonkin", [2] = "Flying", [3] = "Undead", [4] = "Critter", [5] = "Magic", [6] = "Elemental", [7] = "Beast", [8] = "Aquatic", [9] = "Mechanical" },
	}
	local _ITEM_INVENTORY_SLOTS = {
		[1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest",
		[6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist", [10] = "Hands",
		[11] = "Finger", [12] = "Trinket", [13] = "One-Hand", [14] = "Off Hand",
		[15] = "Ranged", [16] = "Back", [17] = "Two-Hand", [18] = "Bag", [19] = "Tabard",
		[20] = "Chest", [21] = "Main Hand", [22] = "Off Hand", [23] = "Held In Off-hand",
		[24] = "Ammo", [25] = "Thrown", [26] = "Ranged", [27] = "Quiver", [28] = "Relic",
		[29] = "Profession Tool",
	}
	C_Item = {
		GetItemInfo = GetItemInfo,
		GetItemInfoInstant = GetItemInfoInstant,
		GetItemCount = GetItemCount,
		GetItemClassInfo = function(c) return _ITEM_CLASSES[tonumber(c)] or "" end,
		GetItemSubClassInfo = function(c, s)
			local t = _ITEM_SUBCLASSES[tonumber(c)]
			return (t and t[tonumber(s)]) or ""
		end,
		GetItemInventorySlotInfo = function(s) return _ITEM_INVENTORY_SLOTS[tonumber(s)] or "" end,
		GetItemInventoryTypeByID = function() return 0 end,
		GetItemInventoryType = function() return 0 end,
		GetItemQualityColor = function(q)
			local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[tonumber(q) or 1]
			if c then return c.r, c.g, c.b, c.hex end
			return 1, 1, 1, "|cffffffff"
		end,
		GetItemIconByID = function() return 134400 end,
		GetItemIcon = function(loc) return 134400 end,
		GetItemNameByID = function() return nil end,
		GetItemName = function(loc) return nil end,
		GetItemQualityByID = function() return 1 end,
		GetItemQuality = function(loc) return 1 end,
		GetItemMaxStackSizeByID = function() return 20 end,
		GetItemMaxStackSize = function() return 20 end,
		DoesItemExistByID = function(id) return tonumber(id) ~= nil and tonumber(id) > 0 end,
		DoesItemExist = function(loc) return type(loc) == "table" and loc.IsValid and loc:IsValid() or false end,
		GetItemID = function(loc) return type(loc) == "table" and loc._itemID or nil end,
		GetItemLink = function(loc) return type(loc) == "table" and loc._link or nil end,
		GetItemGUID = function(loc) return type(loc) == "table" and loc._guid or nil end,
		GetStackCount = function() return 1 end,
		IsItemLocked = function() return false end,
		IsBound = function() return false end,
		IsItemDataCachedByID = function() return false end,
		IsItemDataCached = function() return true end,
		RequestLoadItemDataByID = function(id) _itemLoadQueue[#_itemLoadQueue + 1] = id end,
		RequestLoadItemData = function(loc) _itemLoadQueue[#_itemLoadQueue + 1] = loc end,
		IsUsableItem = function() return false, false end,
		IsEquippableItem = function() return false end,
		IsDressableItemByID = function() return false end,
		GetDetailedItemLevelInfo = function() return 0, false, 0 end,
		GetCurrentItemLevel = function() return 0 end,
		GetItemStats = function() return {} end,
		GetItemSpell = function() return nil, nil end,
		GetItemFamily = function() return 0 end,
		GetItemCooldown = function() return 0, 0, 1 end,
		GetItemSetInfo = function() return nil end,
		GetItemUniquenessByID = function() return nil, nil end,
	}
	GetItemClassInfo = C_Item.GetItemClassInfo
	GetItemSubClassInfo = C_Item.GetItemSubClassInfo
	GetItemInventorySlotInfo = C_Item.GetItemInventorySlotInfo
	GetItemQualityColor = C_Item.GetItemQualityColor
end
do
	local _bankDeposited, _bankOpen = 0, false
	C_Bank = {
		CanUseBank = function() return false end,
		CanViewBank = function() return false end,
		AreAnyBankTypesViewable = function() return false end,
		CanDepositMoney = function() return false end,
		CanWithdrawMoney = function() return false end,
		CanPurchaseBankTab = function() return false end,
		CloseBankFrame = function() _bankOpen = false end,
		FetchDepositedMoney = function() return _bankDeposited end,
		FetchMaxNumBankTabs = function() return 0 end,
		FetchNumPurchasedBankTabs = function() return 0 end,
		FetchPurchasedBankTabData = function() return {} end,
		FetchBankLockedReason = function() return nil end,
		DoesBankTypeSupportAutoDeposit = function() return false end,
		DoesBankTypeSupportMoneyTransfer = function() return false end,
		BankBagTypeAndIDToInvSlot = function(_, id) return 63 + (tonumber(id) or 0) end,
		AutoDepositItemsIntoBank = function() return false end,
		DepositMoney = function(_, amt) _bankDeposited = _bankDeposited + (tonumber(amt) or 0) end,
		WithdrawMoney = function(_, amt) _bankDeposited = math.max(0, _bankDeposited - (tonumber(amt) or 0)) end,
	}
end
C_Loot = {
	GetLootRollDuration = function() return 60000 end,
	IsLegacyLootModeEnabled = function() return false end,
}
do
	local _spellLoadQueue, _spellPicked = {}, nil
	C_Spell = {
		GetSpellInfo = function() return nil end,
		GetSpellName = function() return nil end,
		GetSpellLink = function() return nil end,
		GetSpellSubtext = function() return nil end,
		GetSpellDescription = function() return "" end,
		GetSpellTexture = function() return 134400 end,
		GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, modRate = 1 } end,
		GetSpellCooldownDuration = function() return C_DurationUtil.CreateDuration() end,
		GetSpellCharges = function() return nil end,
		GetSpellChargeDuration = function() return C_DurationUtil.CreateDuration() end,
		GetSpellPowerCost = function() return {} end,
		GetSpellCastCount = function() return 0 end,
		GetSpellSkillLineAbilityRank = function() return nil end,
		GetSpellLossOfControlCooldown = function() return 0, 0 end,
		GetOverrideSpell = function(id) return id end,
		DoesSpellExist = function() return false end,
		IsSpellDataCached = function() return true end,
		RequestLoadSpellData = function(id) _spellLoadQueue[#_spellLoadQueue + 1] = id end,
		IsSpellUsable = function() return false, false end,
		IsSpellPassive = function() return false end,
		IsSpellHarmful = function() return false end,
		IsSpellHelpful = function() return false end,
		IsSpellInRange = function() return nil end,
		IsCurrentSpell = function() return false end,
		IsAutoRepeatSpell = function() return false end,
		IsPressHoldReleaseSpell = function() return false end,
		IsSpellDisabled = function() return false end,
		SpellHasRange = function() return false end,
		PickupSpell = function(id) _spellPicked = id end,
	}
end
C_SpellBook = {
	GetNumSpellBookSkillLines = function() return 0 end,
	GetSpellBookSkillLineInfo = function() return nil end,
	GetSpellBookItemInfo = function() return nil end,
	GetSpellBookItemName = function() return nil end,
	GetSpellBookItemType = function() return nil, nil end,
	GetSpellBookItemTexture = function() return nil end,
	GetSpellBookItemCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, modRate = 1 } end,
	GetSpellBookItemCharges = function() return nil end,
	GetSpellBookItemDescription = function() return "" end,
	GetSpellBookItemLink = function() return nil end,
	GetSpellBookItemLevelLearned = function() return 0 end,
	GetSpellBookItemAutoCast = function() return false, false end,
	GetSpellBookItemCastCount = function() return 0 end,
	GetSpellBookItemPowerCost = function() return {} end,
	GetSpellBookItemTradeSkillLink = function() return nil end,
	IsSpellKnown = function() return false end,
	IsSpellInSpellBook = function() return false end,
	IsSpellKnownOrInSpellBook = function() return false end,
	FindBaseSpellByID = function(id) return id end,
	FindSpellOverrideByID = function(id) return id end,
	FindSpellBookSlotForSpell = function() return nil end,
	GetSkillLineIndexByID = function() return nil end,
	HasPetSpells = function() return false, nil end,
	IsSpellBookItemHarmful = function() return false end,
	IsSpellBookItemHelpful = function() return false end,
	IsSpellBookItemOffSpec = function() return false end,
	IsSpellBookItemPassive = function() return false end,
	IsSpellBookItemUsable = function() return false, false end,
	SpellBookItemHasRange = function() return false end,
	IsSpellBookItemInRange = function() return nil end,
	GetCurrentLevelSpells = function() return {} end,
	ContainsAnyDisenchantSpell = function() return false end,
}
do
	local _qSelected, _qWatches, _qWorldWatches, _qAbandon, _qLastLoad = 0, {}, {}, 0, nil
	C_QuestLog = {
		GetNumQuestLogEntries = function() return 0, 0 end,
		GetInfo = function() return nil end,
		GetQuestObjectives = function() return {} end,
		IsQuestFlaggedCompleted = function() return false end,
		IsOnQuest = function() return false end,
		IsUnitOnQuest = function() return false end,
		GetTitleForQuestID = function() return nil end,
		GetAllCompletedQuestIDs = function() return {} end,
		GetSelectedQuest = function() return _qSelected end,
		SetSelectedQuest = function(id) _qSelected = tonumber(id) or 0 end,
		GetLogIndexForQuestID = function() return nil end,
		GetNumQuestWatches = function() return #_qWatches end,
		GetQuestIDForQuestWatchIndex = function(i) return _qWatches[i] end,
		AddQuestWatch = function(id) _qWatches[#_qWatches + 1] = id; return true end,
		RemoveQuestWatch = function(id) return tDeleteItem(_qWatches, id) > 0 end,
		GetNumWorldQuestWatches = function() return #_qWorldWatches end,
		AddWorldQuestWatch = function(id) _qWorldWatches[#_qWorldWatches + 1] = id; return true end,
		RemoveWorldQuestWatch = function(id) return tDeleteItem(_qWorldWatches, id) > 0 end,
		GetQuestWatchType = function() return nil end,
		SortQuestWatches = function() end,
		GetMaxNumQuests = function() return 40 end,
		GetMaxNumQuestsCanAccept = function() return 40 end,
		GetQuestTagInfo = function() return nil end,
		GetQuestType = function() return 0 end,
		GetQuestDifficultyLevel = function() return 60 end,
		GetSuggestedGroupSize = function() return 0 end,
		GetTimeAllowed = function() return 0, 0 end,
		IsComplete = function() return false end,
		IsFailed = function() return false end,
		IsPushableQuest = function() return false end,
		IsQuestCalling = function() return false end,
		IsQuestCriteriaForBounty = function() return false end,
		IsQuestDisabledForSession = function() return false end,
		IsQuestReplayable = function() return false end,
		IsQuestReplayedRecently = function() return false end,
		IsQuestTask = function() return false end,
		IsQuestTrivial = function() return false end,
		IsRepeatableQuest = function() return false end,
		IsWorldQuest = function() return false end,
		ReadyForTurnIn = function() return false end,
		ShouldDisplayTimeRemaining = function() return false end,
		SetAbandonQuest = function() _qAbandon = _qSelected end,
		AbandonQuest = function() _qAbandon = 0 end,
		CanAbandonQuest = function() return false end,
		GetAbandonQuest = function() return _qAbandon end,
		GetBountiesForMapID = function() return {} end,
		GetNextWaypoint = function() return nil, nil, nil end,
		GetNextWaypointForMap = function() return nil, nil end,
		GetQuestsOnMap = function() return {} end,
		GetMapForQuestPOIs = function() return C_Map.GetBestMapForUnit("player") end,
		RequestLoadQuestByID = function(id) _qLastLoad = id end,
		GetQuestAdditionalHighlights = function() return 0, false, false, false, false end,
		GetHeaderIndexForQuest = function() return nil end,
		GetQuestTimers = function() return nil end,
	}
end
do
	local _AH_SUBCLASSES = {
		[0]  = { 0, 1, 2, 3, 4, 5, 6, 7, 13, 14, 15, 8 },
		[1]  = { 0, 1, 2, 3, 4, 6, 7, 10, 11, 12 },
		[2]  = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 14, 15, 16, 18, 19, 20 },
		[3]  = { 0 },
		[4]  = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 },
		[5]  = { 0 },
		[6]  = { 2, 3 },
		[7]  = { 1, 5, 6, 7, 8, 9, 12, 10, 11 },
		[8]  = { 0 },
		[9]  = { 0, 1, 2, 3, 4, 5, 6, 7, 8 },
		[10] = { 0 },
		[11] = { 2, 3 },
		[12] = { 0 },
		[13] = { 0, 1 },
		[14] = { 0 },
		[15] = { 0, 1, 2, 3, 4, 5 },
		[17] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 },
	}
	C_AuctionHouse = {
		GetNumReplicateItems = function() return 0 end,
		GetReplicateItemInfo = function() return nil end,
		GetReplicateItemLink = function() return nil end,
		GetReplicateItemTimeLeft = function() return 3 end,
		ReplicateItems = function() end,
		GetTimeLeftBandInfo = function(b) return 0, 1800 end,
		PostItem = function() end,
		PostCommodity = function() end,
		CancelSell = function() end,
		PlaceBid = function() end,
		CancelAuction = function() end,
		GetNumOwnedAuctions = function() return 0 end,
		GetOwnedAuctionInfo = function() return nil end,
		QueryOwnedAuctions = function() end,
		GetNumBids = function() return 0 end,
		GetBidInfo = function() return nil end,
		QueryBids = function() end,
		SendBrowseQuery = function() end,
		RequestMoreBrowseResults = function() end,
		GetBrowseResults = function() return {} end,
		HasFullBrowseResults = function() return true end,
		SendSearchQuery = function() end,
		SendSellSearchQuery = function() end,
		GetNumItemSearchResults = function() return 0 end,
		GetItemSearchResultInfo = function() return nil end,
		GetItemSearchResultsQuantity = function() return 0 end,
		HasFullItemSearchResults = function() return true end,
		GetNumCommoditySearchResults = function() return 0 end,
		GetCommoditySearchResultInfo = function() return nil end,
		GetCommoditySearchResultsQuantity = function() return 0 end,
		HasFullCommoditySearchResults = function() return true end,
		HasSearchResults = function() return false end,
		GetItemKeyInfo = function() return nil end,
		GetItemKeyFromItem = function(itemLoc) return { itemID = 0, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 } end,
		MakeItemKey = function(id, lvl, suf, sp) return { itemID = id, itemLevel = lvl or 0, itemSuffix = suf or 0, battlePetSpeciesID = sp or 0 } end,
		CalculateItemDeposit = function() return 100 end,
		CalculateCommodityDeposit = function() return 100 end,
		GetAvailablePostCount = function() return 0 end,
		GetAuctionItemSubClasses = function(cid)
			local src = _AH_SUBCLASSES[cid]
			if not src then return {} end
			local out = {}
			for i = 1, #src do out[i] = src[i] end
			return out
		end,
		GetFilterGroups = function() return {} end,
		IsThrottledMessageSystemReady = function() return true end,
		CanCancelAuction = function() return true end,
		GetCancelCost = function() return 0 end,
		IsSellItemValid = function() return false end,
		GetItemCommodityStatus = function() return 0 end,
		RequestFavorites = function() end,
		HasFavorites = function() return false end,
		SearchForFavorites = function() end,
		SearchForItemKeys = function() end,
		CloseAuctionHouse = function() end,
	}
end
do
	local _currFilter, _currExp, _currBp, _currUnused = 0, nil, nil, nil
	C_CurrencyInfo = {
		GetCurrencyListSize = function() return 0 end,
		GetCurrencyListInfo = function() return nil end,
		GetCurrencyInfo = function() return nil end,
		GetBasicCurrencyInfo = function() return nil end,
		GetBackpackCurrencyInfo = function() return nil end,
		GetCurrencyLink = function() return nil end,
		GetCurrencyIDFromLink = function() return 0 end,
		GetCurrencyInfoFromLink = function() return nil end,
		GetCurrencyDescription = function() return "" end,
		GetCoinIcon = function() return 133784 end,
		GetCoinText = function(c) return tostring(c or 0) .. "c" end,
		GetCoinTextureString = GetCoinTextureString,
		ExpandCurrencyList = function(i, on) _currExp = { i, on } end,
		SetCurrencyBackpack = function(i, on) _currBp = { i, on } end,
		SetCurrencyUnused = function(i, on) _currUnused = { i, on } end,
		DoesWarModeBonusApply = function() return false end,
		GetCurrencyFilter = function() return _currFilter end,
		SetCurrencyFilter = function(f) _currFilter = tonumber(f) or 0 end,
		GetWarModeRewardBonus = function() return 0 end,
	}
end
C_TooltipInfo = {
	GetHyperlink = function() return nil end,
	GetItemByID = function() return nil end,
	GetBagItem = function() return nil end,
	GetInventoryItem = function() return nil end,
	GetUnit = function() return nil end,
	GetSpellByID = function() return nil end,
	GetAction = function() return nil end,
	GetOwnedItemByID = function() return nil end,
	GetMerchantItem = function() return nil end,
	GetBuybackItem = function() return nil end,
	GetInboxItem = function() return nil end,
	GetSendMailItem = function() return nil end,
	GetQuestItem = function() return nil end,
	GetQuestLogItem = function() return nil end,
	GetCurrencyByID = function() return nil end,
	GetCurrencyToken = function() return nil end,
	GetUnitBuff = function() return nil end,
	GetUnitDebuff = function() return nil end,
	GetUnitAura = function() return nil end,
	GetUnitBuffByAuraInstanceID = function() return nil end,
	GetUnitDebuffByAuraInstanceID = function() return nil end,
	GetSpellBookItem = function() return nil end,
	GetAchievementByID = function() return nil end,
	GetToyByItemID = function() return nil end,
	GetMountBySpellID = function() return nil end,
	GetEquipmentSet = function() return nil end,
	GetGuildBankItem = function() return nil end,
	GetTradeTargetItem = function() return nil end,
	GetTradePlayerItem = function() return nil end,
	GetLootItem = function() return nil end,
	GetLootRollItem = function() return nil end,
	GetRecipeResultItem = function() return nil end,
	GetRecipeReagentItem = function() return nil end,
}
C_XMLUtil = {
	GetTemplateInfo = function(name)
		if SIM_PY and SIM_PY.get_xml_template_info then return SIM_PY.get_xml_template_info(tostring(name or "")) end
		return nil
	end,
	GetTemplates = function()
		if SIM_PY and SIM_PY.list_xml_templates then return SIM_PY.list_xml_templates() end
		return {}
	end,
}
C_MerchantFrame = {
	GetNumJunkItems = function() return 0 end,
	IsSellAllJunkEnabled = function() return false end,
	SellAllJunkItems = function() return false end,
	GetBuybackItemID = function() return nil end,
	GetItemInfo = function() return nil end,
	GetMerchantCurrencies = function() return {} end,
	IsMerchantItemRefundable = function() return false end,
}
C_GossipInfo = {
	GetOptions = function() return {} end,
	GetAvailableQuests = function() return {} end,
	GetActiveQuests = function() return {} end,
	GetText = function() return "" end,
}
C_TaxiMap = {
	GetAllTaxiNodes = function() return {} end,
	GetTaxiNodesForMap = function() return {} end,
	ShouldMapShowTaxiNodes = function() return false end,
}
C_AreaPoiInfo = {
	GetAreaPOIForMap = function() return {} end,
	GetAreaPOIInfo = function() return nil end,
}
C_VignetteInfo = {
	GetVignettes = function() return {} end,
	GetVignetteInfo = function() return nil end,
}
C_DeathInfo = {
	GetCorpseMapPosition = function() return nil end,
	GetGraveyardsForMap = function() return {} end,
}
C_SuperTrack = {
	IsSuperTrackingAnything = function() return false end,
	GetHighestPrioritySuperTrackingType = function() return nil end,
	GetSuperTrackedQuestID = function() return 0 end,
	IsSuperTrackingUserWaypoint = function() return false end,
	GetSuperTrackedContent = function() return nil, nil end,
	GetSuperTrackedVignette = function() return nil end,
	GetSuperTrackedMapPin = function() return nil, nil end,
	SetSuperTrackedQuestID = function() end,
	SetSuperTrackedUserWaypoint = function() end,
	SetSuperTrackedContent = function() end,
	SetSuperTrackedVignette = function() end,
	SetSuperTrackedMapPin = function() end,
	ClearAllSuperTracked = function() end,
}
C_Navigation = {
	GetDistance = function() return 0 end,
	HasValidScreenPosition = function() return false end,
	GetFrame = function() return nil end,
}
local _SIM_PENDING_INTRINSIC = nil
do
	local _origFC = FrameCreated
	FrameCreated = function(f, template)
		if _origFC then _origFC(f, template) end
		-- Real WoW Frames do not pre-populate .text (clear BEFORE template/OnLoad so templates like OptionsListButtonTemplate can bind f.text = f.Text)
		if f.kind ~= "FontString" and f.kind ~= "EditBox" and type(f.text) == "string" then
			f.text = nil
		end
		local intr = _SIM_PENDING_INTRINSIC
		_SIM_PENDING_INTRINSIC = nil
		if intr and SIM_PY and SIM_PY.apply_xml_intrinsic then
			SIM_PY.apply_xml_intrinsic(f, intr, template ~= nil and tostring(template) ~= "")
		end
		if template and SIM_PY and SIM_PY.apply_xml_template then
			SIM_PY.apply_xml_template(f, tostring(template))
		end
	end
end
C_DateAndTime = {
	GetCurrentCalendarTime = function()
		return { year = 2026, month = 12, monthDay = 14, weekday = 2, hour = 12, minute = 0 }
	end,
	GetServerTimeLocal = function() return GetServerTime() end,
}
do
	local _blocked, _privateAnchors, _nextAnchorID, _lastCancelled, _warnAnchor = {}, {}, 1, nil, nil
	C_UnitAuras = {
		GetBuffDataByIndex = function() return nil end,
		GetDebuffDataByIndex = function() return nil end,
		GetAuraDataByIndex = function() return nil end,
		GetAuraDataBySlot = function() return nil end,
		GetAuraDataByAuraInstanceID = function() return nil end,
		GetAuraDataBySpellName = function() return nil end,
		GetPlayerAuraBySpellID = function() return nil end,
		GetUnitAuraBySpellID = function() return nil end,
		GetUnitAuras = function() return {} end,
		GetUnitAuraInstanceIDs = function() return {} end,
		GetAuraSlots = function() return nil end,
		GetCooldownAuraBySpellID = function() return nil end,
		GetAuraDuration = function() return C_DurationUtil.CreateDuration() end,
		GetAuraBaseDuration = function() return 0 end,
		GetAuraCasterGUID = function() return nil end,
		GetAuraApplicationDisplayCount = function() return "" end,
		GetAuraDispelTypeColor = function() return CreateColor(1, 1, 1, 1) end,
		DoesAuraHaveExpirationTime = function() return false end,
		IsAuraFilteredOutByInstanceID = function() return false end,
		AuraIsBigDefensive = function() return false end,
		AuraIsPrivate = function() return false end,
		CancelAuraByInstanceID = function(id) _lastCancelled = id end,
		AddPrivateAuraAnchor = function(args) local id = _nextAnchorID; _nextAnchorID = id + 1; _privateAnchors[id] = args; return id end,
		RemovePrivateAuraAnchor = function(id) _privateAnchors[id] = nil end,
		SetPrivateWarningTextAnchor = function(a) _warnAnchor = a end,
		AddBlockedAura = function(id) _blocked[id] = true end,
		ClearBlockedAuras = function() _blocked = {} end,
		WantsAlteredForm = function() return false end,
	}
end
do
	local _prefixes = {}
	C_ChatInfo = {
		RegisterAddonMessagePrefix = function(p) _prefixes[tostring(p)] = true; return true end,
		IsAddonMessagePrefixRegistered = function(p) return _prefixes[tostring(p)] == true end,
		GetRegisteredAddonMessagePrefixes = function() return table.keys(_prefixes) end,
		SendAddonMessage = function() return true end,
		SendAddonMessageLogged = function() return true end,
		GetGeneralChannelID = function() return 1 end,
		GetGeneralChannelLocalID = function() return 1 end,
		GetChannelShortcut = function(i) return tostring(i or "") end,
		GetChannelShortcutForChannelID = function(i) return tostring(i or "") end,
		GetChannelInfoFromIdentifier = function() return nil end,
		GetChannelRuleset = function() return 0 end,
		GetChannelRulesetForChannelID = function() return 0 end,
		GetChatTypeName = function(t) return tostring(t or "") end,
		GetColorForChatType = function() return CreateColor(1, 1, 1, 1) end,
		GetNumActiveChannels = function() return 0 end,
		GetNumReservedChatWindows = function() return 3 end,
		IsValidChatLine = function() return false end,
		InChatMessagingLockdown = function() return false end,
		AreOutgoingAddonChatMessagesRestricted = function() return false end,
		CanPlayerSpeakLanguage = function() return true end,
		ReplaceIconAndGroupExpressions = function(s) return tostring(s or "") end,
		UncensorChatLine = function() end,
		IsChatLineCensored = function() return false end,
	}
end
do
	local _repSel, _repWatch, _repExp, _repCol, _repAll = 0, 0, nil, nil, false
	C_Reputation = {
		GetNumFactions = function() return 0 end,
		GetFactionDataByIndex = function() return nil end,
		GetFactionDataByID = function() return nil end,
		GetWatchedFactionData = function() return nil end,
		GetGuildFactionData = function() return nil end,
		GetSelectedFaction = function() return _repSel end,
		SetSelectedFaction = function(i) _repSel = tonumber(i) or 0 end,
		SetWatchedFactionByID = function(id) _repWatch = tonumber(id) or 0 end,
		SetWatchedFactionByIndex = function(i) _repWatch = tonumber(i) or 0 end,
		IsFactionParagon = function() return false end,
		IsMajorFaction = function() return false end,
		IsAccountWideReputation = function() return false end,
		IsFactionActive = function() return true end,
		ExpandFactionHeader = function(i) _repExp = i end,
		CollapseFactionHeader = function(i) _repCol = i end,
		ExpandAllFactionHeaders = function() _repAll = true end,
		CollapseAllFactionHeaders = function() _repAll = false end,
		GetReputationSortType = function() return 0 end,
		AreLegacyReputationsShown = function() return false end,
	}
end
C_TradeSkillUI = {
	IsTradeSkillReady = function() return false end,
	GetAllRecipeIDs = function() return {} end,
	GetRecipesTracked = function() return {} end,
	GetRecipeOutputItemData = function() return nil end,
	GetItemReagentQualityInfo = function() return nil end,
	GetItemCraftedQualityInfo = function() return nil end,
	GetItemReagentQualityByItemInfo = function() return nil end,
	GetItemCraftedQualityByItemInfo = function() return nil end,
	GetTradeSkillDisplayName = function(line)
		local names = { [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism", [185] = "Cooking", [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing", [393] = "Skinning" }
		return names[line] or ("Skill " .. tostring(line))
	end,
}
C_CreatureInfo = {
	GetCreatureTypeInfo = function(id)
		local names = { [1] = "Beast", [2] = "Dragonkin", [3] = "Demon", [4] = "Elemental", [6] = "Undead", [7] = "Humanoid", [10] = "Not specified" }
		return { name = names[id] or "Humanoid" }
	end,
	GetClassInfo = function(id)
		local cls = { [1] = "Warrior", [2] = "Paladin", [3] = "Hunter", [4] = "Rogue", [5] = "Priest", [7] = "Shaman", [8] = "Mage", [9] = "Warlock", [11] = "Druid" }
		return { className = cls[id] or "Shaman" }
	end,
}
C_Minimap = {
	GetNumTrackingTypes = function() return 0 end,
	GetTrackingInfo = function() return nil end,
}
C_PlayerInfo = {
	CanUseItem = function() return true end,
	GetGlidingInfo = function() return false, false, 0 end,
}
do
	local _newItems = {}
	C_NewItems = {
		IsNewItem = function(bag, slot) return _newItems[tostring(bag) .. ":" .. tostring(slot)] == true end,
		RemoveNewItem = function(bag, slot) _newItems[tostring(bag) .. ":" .. tostring(slot)] = nil end,
		ClearAll = function() _newItems = {} end,
	}
end
C_QuestInfoSystem = {
	GetQuestClassification = function() return 0 end,
	GetQuestLogRewardFavor = function() return nil end,
	GetQuestRewardCurrencies = function() return {} end,
	GetQuestRewardSpellInfo = function() return nil end,
	GetQuestRewardSpells = function() return {} end,
	GetQuestShouldToastCompletion = function() return false end,
	HasQuestRewardCurrencies = function() return false end,
	HasQuestRewardSpells = function() return false end,
}
do
	local _dungDiff, _raidDiff, _legacyRaidDiff = 1, 14, 3
	GetDungeonDifficultyID = GetDungeonDifficultyID or function() return _dungDiff end
	SetDungeonDifficultyID = SetDungeonDifficultyID or function(id) _dungDiff = tonumber(id) or 1 end
	GetRaidDifficultyID = GetRaidDifficultyID or function() return _raidDiff end
	SetRaidDifficultyID = SetRaidDifficultyID or function(id) _raidDiff = tonumber(id) or 14 end
	GetLegacyRaidDifficultyID = GetLegacyRaidDifficultyID or function() return _legacyRaidDiff end
	SetLegacyRaidDifficultyID = SetLegacyRaidDifficultyID or function(id) _legacyRaidDiff = tonumber(id) or 3 end
	GetDifficultyInfo = GetDifficultyInfo or function(id)
		local names = { [1] = "Normal", [2] = "Heroic", [3] = "10 Player", [4] = "25 Player", [9] = "40 Player", [14] = "Normal", [15] = "Heroic", [16] = "Mythic", [23] = "Mythic", [24] = "Timewalking" }
		local gtype = (id == 3 or id == 4 or id == 9 or id == 14 or id == 15 or id == 16) and "raid" or "party"
		return names[id] or "Normal", gtype, (id == 2 or id == 15), false, (id == 16 or id == 23), false, nil, false, 5
	end
end
C_Secrets = {
	HasSecretRestrictions = function() return false end,
	CanCompareUnitTokens = function() return true end,
	ShouldUnitIdentityBeSecret = function() return false end,
	ShouldAurasBeSecret = function() return false end,
	ShouldCooldownsBeSecret = function() return false end,
	ShouldSpellCooldownBeSecret = function() return false end,
	ShouldUnitHealthMaxBeSecret = function() return false end,
	ShouldUnitPowerBeSecret = function() return false end,
	ShouldUnitSpellCastBeSecret = function() return false end,
}
C_NamePlate = { GetNamePlateForUnit = function() return nil end }
C_NamePlateManager = { IsNamePlateUnitBehindCamera = function() return false end }

-- Hide luagame_ui's internal `.events` table behind weak side-table so addons can safely store `.events` on frames
_SIM_FRAME_EVENTS = setmetatable({}, { __mode = "k" })
do
	local m = REGION_METHODS
	if m then
		function m.RegisterEvent(s, ev)
			local t = _SIM_FRAME_EVENTS[s]
			if not t then t = {}; _SIM_FRAME_EVENTS[s] = t end
			t[ev] = true
			if rawget(s, "events") == nil then s.events = t end
		end
		function m.RegisterUnitEvent(s, ev)
			local t = _SIM_FRAME_EVENTS[s]
			if not t then t = {}; _SIM_FRAME_EVENTS[s] = t end
			t[ev] = true
			if rawget(s, "events") == nil then s.events = t end
		end
		function m.RegisterAllEvents(s)
			s._allEvents = true
		end
		function m.RegisterEventCallback(s, ev, fn)
			m.RegisterEvent(s, ev)
			s._evCbs = s._evCbs or {}
			s._evCbs[ev] = fn
		end
		function m.UnregisterEvent(s, ev)
			local t = _SIM_FRAME_EVENTS[s]
			if t then t[ev] = nil end
		end
		function m.UnregisterAllEvents(s)
			local t = _SIM_FRAME_EVENTS[s]
			if t and rawget(s, "events") == t then s.events = nil end
			_SIM_FRAME_EVENTS[s] = nil
			s._allEvents = nil
		end
		function m.IsEventRegistered(s, ev)
			local t = _SIM_FRAME_EVENTS[s]
			return (t ~= nil and t[ev] == true) or s._allEvents == true
		end
	end
	function FIRE(event, ...)
		for i = 1, #FRAMES do
			local f = FRAMES[i]
			local evs = _SIM_FRAME_EVENTS[f]
			if (evs and evs[event]) or f._allEvents then TRIGGER(f, "OnEvent", event, ...) end
		end
	end
end
for i = 1, #FRAMES do
	local f = FRAMES[i]
	if rawget(f, "events") then
		if next(f.events) then _SIM_FRAME_EVENTS[f] = f.events end
		f.events = nil
	end
end

-- Augment CreateFrame to attach Blizzard XML template children (GamepadBaseDialogTemplate, ButtonFrameTemplate, etc.)
do
	local origCF = CreateFrame
	function CreateFrame(kind, name, parent, template)
		local origKind = kind
		local intrinsicBase = SIM_PY and SIM_PY.resolve_xml_intrinsic and SIM_PY.resolve_xml_intrinsic(tostring(kind or ""))
		local prevIntr = _SIM_PENDING_INTRINSIC
		if intrinsicBase then
			kind = intrinsicBase
			_SIM_PENDING_INTRINSIC = tostring(origKind)
		else
			_SIM_PENDING_INTRINSIC = nil
		end
		local f = origCF(kind, name, parent, template)
		_SIM_PENDING_INTRINSIC = prevIntr
		-- Real WoW Frames do not pre-populate .text or .events (luagame_ui sets text="" and events={})
		if kind ~= "FontString" and kind ~= "EditBox" and type(f.text) == "string" then
			f.text = nil
		end
		if rawget(f, "events") then
			if next(f.events) then
				local dst = _SIM_FRAME_EVENTS[f]
				if not dst then _SIM_FRAME_EVENTS[f] = f.events
				else for ek, ev in pairs(f.events) do dst[ek] = ev end end
			end
			f.events = nil
		end
		if kind == "GameTooltip" and type(name) == "string" and name ~= "" then
			for li = 1, 8 do
				if not _G[name .. "TextLeft" .. li] then
					f:CreateFontString(name .. "TextLeft" .. li, "OVERLAY", li == 1 and "GameTooltipHeaderText" or "GameTooltipText")
				end
				if not _G[name .. "TextRight" .. li] then
					f:CreateFontString(name .. "TextRight" .. li, "OVERLAY", li == 1 and "GameTooltipHeaderText" or "GameTooltipText")
				end
			end
		elseif kind == "ItemButton" then
			local pfx = type(name) == "string" and name ~= "" and name or nil
			f.icon = f.icon or f:CreateTexture(pfx and (pfx .. "IconTexture") or nil, "ARTWORK")
			f.IconQuestTexture = f.IconQuestTexture or f:CreateTexture(pfx and (pfx .. "IconQuestTexture") or nil, "OVERLAY")
			f.IconBorder = f.IconBorder or f:CreateTexture(nil, "OVERLAY")
			f.IconOverlay = f.IconOverlay or f:CreateTexture(nil, "OVERLAY")
			f.IconOverlay2 = f.IconOverlay2 or f:CreateTexture(nil, "OVERLAY")
			f.Count = f.Count or f:CreateFontString(pfx and (pfx .. "Count") or nil, "OVERLAY", "NumberFontNormal")
			f.Stock = f.Stock or f:CreateFontString(pfx and (pfx .. "Stock") or nil, "OVERLAY", "NumberFontNormalYellow")
			f.NormalTexture = f.NormalTexture or f:CreateTexture(pfx and (pfx .. "NormalTexture") or nil, "ARTWORK")
			f.PushedTexture = f.PushedTexture or f:CreateTexture(nil, "ARTWORK")
			f.HighlightTexture = f.HighlightTexture or f:CreateTexture(nil, "HIGHLIGHT")
			f.ItemContextOverlay = f.ItemContextOverlay or f:CreateTexture(nil, "OVERLAY")
			f.searchOverlay = f.searchOverlay or f:CreateTexture(pfx and (pfx .. "SearchOverlay") or nil, "OVERLAY")
			f.NewItemTexture = f.NewItemTexture or f:CreateTexture(nil, "OVERLAY")
			f.BattlepayItemTexture = f.BattlepayItemTexture or f:CreateTexture(nil, "OVERLAY")
			f.UpgradeIcon = f.UpgradeIcon or f:CreateTexture(nil, "OVERLAY")
			f.JunkIcon = f.JunkIcon or f:CreateTexture(nil, "OVERLAY")
			f.ExtendedSlot = f.ExtendedSlot or f:CreateTexture(nil, "BACKGROUND")
			f.cooldown = f.cooldown or origCF("Cooldown", pfx and (pfx .. "Cooldown") or nil, f)
		end
		if SIM_TRACKING_DRAW and parent ~= nil then
			local info = debug.getinfo(2, "Sl")
			SIM_DRAW_FRAMES[#SIM_DRAW_FRAMES + 1] = {
				kind = kind,
				name = name,
				source = info and (tostring(info.short_src) .. ":" .. tostring(info.currentline)) or "?",
			}
		end
		if type(template) == "string" then
			if BackdropTemplateMixin and template:find("BackdropTemplate", 1, true) then
				Mixin(f, BackdropTemplateMixin)
				if f.OnBackdropLoaded then f:OnBackdropLoaded() end
			end
			if template:find("ButtonFrameTemplate", 1, true) then
				if f.Bg then f.Bg.drawLayer, f.Bg.drawSubLevel = "BACKGROUND", -6 end
				if f.NineSlice then
					for _, piece in ipairs({ "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
						"TopEdge", "BottomEdge", "LeftEdge", "RightEdge" }) do
						local p = f.NineSlice[piece]
						if p then p.drawLayer, p.drawSubLevel = "BORDER", 0 end
					end
				end
			end
			if template:find("PanelTabButtonTemplate", 1, true)
				or template:find("PanelTopTabButtonTemplate", 1, true)
				or template:find("AuctionHouseFrameTabTemplate", 1, true)
				or template:find("AuctionHouseFrameTopTabTemplate", 1, true)
				or template:find("AuctionHouseFrameDisplayModeTabTemplate", 1, true) then
				_SIM_INIT_PANEL_TAB(f)
			end
			if template:find("GamepadBaseDialogTemplate", 1, true) then
				local fg = origCF("Frame", nil, f)
				fg:SetAllPoints(f)
				fg:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
				fg.GlowTexture = fg:CreateTexture(nil, "BACKGROUND")
				fg:Hide()
				f.FrameGlow = fg
			elseif template:find("InputIconTextureFrameTemplate", 1, true) then
				function f:SetInputKey(key) self.mappedButtonKey = key end
				function f:SetIsHoldAction(on) self.isHoldAction = on end
				function f:BeginHold(duration) assert(self.isHoldAction) self.holdDuration = duration end
				function f:EndHold() assert(self.isHoldAction) self.holdDuration = nil end
			elseif template:find("MoneyInputFrameTemplate", 1, true) then
				local pfx = f:GetName()
				local gb = origCF("EditBox", pfx and (pfx .. "Gold") or nil, f)
				local sb = origCF("EditBox", pfx and (pfx .. "Silver") or nil, f)
				local cb = origCF("EditBox", pfx and (pfx .. "Copper") or nil, f)
				f.GoldBox, f.SilverBox, f.CopperBox = gb, sb, cb
				f.gold, f.silver, f.copper = gb, sb, cb
				f.SetAmount = function(self, copper)
					copper = math.floor(tonumber(copper) or 0)
					self.GoldBox:SetNumber(math.floor(copper / 10000))
					self.SilverBox:SetNumber(math.floor((copper % 10000) / 100))
					self.CopperBox:SetNumber(copper % 100)
				end
				f.GetAmount = function(self)
					return (self.GoldBox:GetNumber() or 0) * 10000 + (self.SilverBox:GetNumber() or 0) * 100 + (self.CopperBox:GetNumber() or 0)
				end
				f.Clear = function(self) self.GoldBox:SetText(""); self.SilverBox:SetText(""); self.CopperBox:SetText("") end
				f.SetNextEditBox = function(self, nextBox) self.nextEditBox = nextBox end
			elseif template:find("DropdownWithSteppers", 1, true) then
				local dec = origCF("Button", nil, f)
				local inc = origCF("Button", nil, f)
				local dd = origCF("Button", nil, f)
				dd.SetupMenu = function(self, gen) self._menuGen = gen end
				dd.OverrideText = function(self, t) self._text = t end
				dd.GenerateMenu = function() end
				dd.SignalUpdate = function() end
				dd.RegisterCallback = function() end
				dd.SetSelectionText = function() end
				f.DecrementButton, f.IncrementButton, f.Dropdown = dec, inc, dd
				f.Label = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
			end
		end
		return f
	end
end

-- Forever 1.60.1 C++ engine bindings & system APIs
CreateFontFamily = CreateFontFamily or function(name, members) return CreateFont(name) end
GetBindingText = GetBindingText or function(key) return tostring(key or "") end
-- Headless scenario widgets have no atlas resolver.
InputIconTextureSetUtility = { GetNormalActiveInputIconButtonTexture = function() return nil end }
SetPortraitTextureFromCreatureDisplayID = SetPortraitTextureFromCreatureDisplayID or function() end
IsUsingGamepad = IsUsingGamepad or function() return SIM_MOUSE_MODE == false end
CanAutoSetGamePadCursorControl = CanAutoSetGamePadCursorControl or function() return false end
SetGamePadCursorControl = SetGamePadCursorControl or function() end
IsGamePadCursorControlEnabled = IsGamePadCursorControlEnabled or function() return false end
UnitInVehicle = UnitInVehicle or function() return false end
BNGetNumFriends = BNGetNumFriends or function() return 0, 0, 0, 0 end
C_GameRules = C_GameRules or {}
if not C_GameRules.IsGameRuleActive then function C_GameRules.IsGameRuleActive() return false end end
C_DurationUtil = C_DurationUtil or {}
if not C_DurationUtil.CreateDuration then
	function C_DurationUtil.CreateDuration()
		local d = { _start = 0, _dur = 0 }
		function d:SetTimeFromStart(s, dur) self._start, self._dur = s or 0, dur or 0 end
		function d:SetTimeSpan(s, e) self._start, self._dur = s or 0, math.max(0, (e or 0) - (s or 0)) end
		function d:GetTotalDuration() return self._dur end
		function d:GetElapsedDuration() return math.max(0, (GetTime and GetTime() or 0) - self._start) end
		function d:GetRemainingDuration() return math.max(0, self._dur - self:GetElapsedDuration()) end
		function d:IsZero() return self._dur <= 0 end
		function d:Reset() self._start, self._dur = 0, 0 end
		return d
	end
end
C_SpecializationInfo = C_SpecializationInfo or {}
if not C_SpecializationInfo.GetSpecialization then function C_SpecializationInfo.GetSpecialization() return 1 end end
if not C_SpecializationInfo.GetSpecializationInfo then function C_SpecializationInfo.GetSpecializationInfo() return 0, "", "", 0, "DAMAGER" end end
C_ChallengeMode = C_ChallengeMode or {}
if not C_ChallengeMode.GetActiveKeystoneInfo then function C_ChallengeMode.GetActiveKeystoneInfo() return 0, {}, false end end
if not C_ChallengeMode.IsChallengeModeActive then function C_ChallengeMode.IsChallengeModeActive() return false end end
if not C_ChallengeMode.GetActiveChallengeMapID then function C_ChallengeMode.GetActiveChallengeMapID() return nil end end
if not C_ChallengeMode.GetMapTable then function C_ChallengeMode.GetMapTable() return {} end end
GetCurrentBindingSet = GetCurrentBindingSet or function() return 1 end
SaveBindings = SaveBindings or function() end
GetNumTalentGroups = GetNumTalentGroups or function() return 1 end
GetActiveTalentGroup = GetActiveTalentGroup or function() return 1 end
C_CurveUtil = C_CurveUtil or {}
if not C_CurveUtil.CreateCurve then
	function C_CurveUtil.CreateCurve()
		local c = { _points = {}, _type = 0 }
		function c:SetType(t) self._type = t end
		function c:GetType() return self._type end
		function c:AddPoint(x, y) self._points[#self._points + 1] = { x = x, y = y } end
		function c:ClearPoints() self._points = {} end
		function c:GetPointCount() return #self._points end
		function c:Evaluate(x)
			if #self._points == 0 then return 0 end
			local best = self._points[1].y
			for i = 1, #self._points do
				if (x or 0) >= self._points[i].x then best = self._points[i].y end
			end
			return best
		end
		return c
	end
end
if not C_CurveUtil.CreateColorCurve then
	function C_CurveUtil.CreateColorCurve()
		local c = { _points = {} }
		function c:SetType(t) self._type = t end
		function c:AddPoint(x, col) self._points[#self._points + 1] = { x = x, col = col } end
		function c:ClearPoints() self._points = {} end
		function c:Evaluate(x)
			local last = self._points[#self._points]
			return (last and last.col) or CreateColor(1, 1, 1, 1)
		end
		return c
	end
end
if not C_CurveUtil.CreateCurve then
	function C_CurveUtil.CreateCurve()
		local c = { _points = {} }
		function c:SetType(t) self._type = t end
		function c:AddPoint(x, y) self._points[#self._points + 1] = { x = x, y = y } end
		function c:ClearPoints() self._points = {} end
		function c:Evaluate(x) return x or 0 end
		return c
	end
end
C_QuestLog = C_QuestLog or {}
if not C_QuestLog.GetQuestTimers then function C_QuestLog.GetQuestTimers() return nil end end
C_UIFileAsset = C_UIFileAsset or {}
if not C_UIFileAsset.IsKnownFile then function C_UIFileAsset.IsKnownFile(path) return type(path) == "string" and path ~= "" end end
ClassicExpansionAtLeast = ClassicExpansionAtLeast or function(lvl) return (tonumber(lvl) or 0) <= 0 end
ClassicExpansionAtMost = ClassicExpansionAtMost or function(lvl) return (tonumber(lvl) or 0) >= 0 end
GetExpansionLevel = GetExpansionLevel or function() return 0 end
GetAccountExpansionLevel = GetAccountExpansionLevel or function() return 0 end
GetServerExpansionLevel = GetServerExpansionLevel or function() return 0 end
GetMaxLevelForExpansionLevel = GetMaxLevelForExpansionLevel or function() return 60 end
GetMaxPlayerLevel = GetMaxPlayerLevel or function() return 60 end
BASE_MOVEMENT_SPEED = BASE_MOVEMENT_SPEED or 7
NUM_CHAT_WINDOWS = NUM_CHAT_WINDOWS or 10
GetNumClasses = GetNumClasses or function() return 9 end
local _SIM_CLASSES = {
	[1] = { "Warrior", "WARRIOR", 1 }, [2] = { "Paladin", "PALADIN", 2 }, [3] = { "Hunter", "HUNTER", 3 },
	[4] = { "Rogue", "ROGUE", 4 }, [5] = { "Priest", "PRIEST", 5 }, [7] = { "Shaman", "SHAMAN", 7 },
	[8] = { "Mage", "MAGE", 8 }, [9] = { "Warlock", "WARLOCK", 9 }, [11] = { "Druid", "DRUID", 11 },
}
GetClassInfo = GetClassInfo or function(i) local c = _SIM_CLASSES[i] if c then return c[1], c[2], c[3] end end
C_BattleNet = C_BattleNet or {
	GetFriendNumGameAccounts = function() return 0 end,
	GetFriendAccountInfo = function() return nil end,
	GetAccountInfoByGUID = function() return nil end,
	GetGameAccountInfoByGUID = function() return nil end,
}
do
	local _clRet, _clLim, _clFilt, _clApplied, _clCleared, _clRefilt = 300, 300, true, false, false, false
	C_CombatLog = C_CombatLog or {
		GetCurrentEventInfo = function() return nil end,
		DoesObjectMatchFilter = function() return false end,
		ApplyFilterSettings = function() _clApplied = true end,
		AreFilteredEventsEnabled = function() return _clFilt end,
		SetFilteredEventsEnabled = function(on) _clFilt = not not on end,
		ClearEntries = function() _clCleared = true end,
		GetEntryRetentionTime = function() return _clRet end,
		SetEntryRetentionTime = function(t) _clRet = tonumber(t) or 300 end,
		GetMessageLimit = function() return _clLim end,
		SetMessageLimit = function(n) _clLim = tonumber(n) or 300 end,
		IsCombatLogRestricted = function() return false end,
		RefilterEntries = function() _clRefilt = true end,
	}
end
do
	local _macroLast, _macroCb = nil, nil
	C_Macro = C_Macro or {
		GetMacroName = function() return nil end,
		GetSelectedMacroIcon = function() return nil end,
		RunMacroText = function(text) _macroLast = text end,
		SetMacroExecuteLineCallback = function(cb) _macroCb = cb end,
	}
end
do
	local _eqIgnored, _eqSets, _eqSpec = {}, {}, nil
	C_EquipmentSet = C_EquipmentSet or {
		GetEquipmentSetIDs = function() return {} end,
		GetNumEquipmentSets = function() return 0 end,
		CanUseEquipmentSets = function() return true end,
		GetEquipmentSetID = function() return nil end,
		GetEquipmentSetInfo = function() return nil end,
		GetItemIDs = function() return {} end,
		GetItemLocations = function() return {} end,
		GetIgnoredSlots = function() return _eqIgnored end,
		IsSlotIgnoredForSave = function(s) return _eqIgnored[s] == true end,
		IgnoreSlotForSave = function(s) _eqIgnored[s] = true end,
		UnignoreSlotForSave = function(s) _eqIgnored[s] = nil end,
		ClearIgnoredSlotsForSave = function() _eqIgnored = {} end,
		CreateEquipmentSet = function(name, icon) _eqSets[name] = { name = name, icon = icon } end,
		DeleteEquipmentSet = function(id) _eqSets[id] = nil end,
		ModifyEquipmentSet = function(id, name, icon) _eqSets[id] = { name = name, icon = icon } end,
		SaveEquipmentSet = function(id, icon) _eqSets[id] = { icon = icon } end,
		UseEquipmentSet = function() return false end,
		AssignSpecToEquipmentSet = function(id, spec) _eqSpec = { id, spec } end,
		GetEquipmentSetAssignedSpec = function() return nil end,
		GetEquipmentSetForSpec = function() return nil end,
		EquipmentSetContainsLockedItems = function() return false end,
	}
end
-- Additional Forever 1.60.1 C++ namespaces required by full-suite & skinner addons
C_WowTokenPublic = C_WowTokenPublic or {
	GetCurrentMarketPrice = function() return nil, 0 end,
	UpdateMarketPrice = function() return false end,
	GetCommerceSystemStatus = function() return false, 0, 0 end,
}
C_GuildInfo = C_GuildInfo or {
	GuildRoster = function() return false end,
	CanEditOfficerNote = function() return false end,
	CanSpeakInGuildChat = function() return false end,
	GetGuildRankOrder = function() return 0 end,
	IsGuildOfficer = function() return false end,
	GetGuildNewsInfo = function() return nil end,
}
C_Club = C_Club or {
	GetSubscribedClubs = function() return {} end,
	GetGuildClubId = function() return nil end,
	GetClubInfo = function() return nil end,
	GetStreams = function() return {} end,
	GetStreamInfo = function() return nil end,
	IsEnabled = function() return false end,
}
do
	local _ctUnit = "player"
	C_CombatText = C_CombatText or {
		GetActiveUnit = function() return _ctUnit end,
		GetCurrentEventInfo = function() return nil end,
		SetActiveUnit = function(u) _ctUnit = tostring(u or "player") end,
	}
end
C_ChatBubbles = C_ChatBubbles or {
	GetAllChatBubbles = function() return {} end,
}
C_LootHistory = C_LootHistory or {
	GetAllEncounterInfos = function() return {} end,
	GetNumItems = function() return 0 end,
}
C_MythicPlus = C_MythicPlus or {
	GetCurrentSeason = function() return 0 end,
	GetOwnedKeystoneChallengeMapID = function() return nil end,
	GetOwnedKeystoneLevel = function() return nil end,
	GetSeasonBestForMap = function() return nil, nil end,
	IsMythicPlusActive = function() return false end,
	RequestMapInfo = function() return false end,
}
C_Heirloom = C_Heirloom or {
	GetNumHeirlooms = function() return 0 end,
	GetNumKnownHeirlooms = function() return 0 end,
	IsItemHeirloom = function() return false end,
	PlayerHasHeirloom = function() return false end,
}
C_LFGList = C_LFGList or {
	HasActiveEntryInfo = function() return false end,
	GetActiveEntryInfo = function() return nil end,
	GetApplications = function() return {} end,
	GetNumApplications = function() return 0, 0 end,
	GetSearchResultInfo = function() return nil end,
	HasSearchResultInfo = function() return false end,
	GetAvailableActivityGroups = function() return {} end,
}
C_ToyBox = C_ToyBox or { GetNumToys = function() return 0 end, GetNumLearnedDisplayedToys = function() return 0 end, GetToyInfo = function() return nil end }
C_TransmogCollection = C_TransmogCollection or { GetAppearanceSourceInfo = function() return nil end, PlayerHasTransmog = function() return false end }
C_VoiceChat = C_VoiceChat or { IsLoggedIn = function() return false end, GetActiveChannelID = function() return nil end, GetProcesses = function() return {} end }
C_AchievementInfo = C_AchievementInfo or { IsValidAchievement = function() return false end }
C_EncounterJournal = C_EncounterJournal or { GetLootInfoByIndex = function() return nil end }
C_MajorFactions = C_MajorFactions or { GetMajorFactionIDs = function() return {} end, GetMajorFactionData = function() return nil end }
C_Garrison = C_Garrison or { HasGarrison = function() return false end, GetLandingPageGarrisonType = function() return 0 end }
C_DelvesUI = C_DelvesUI or { HasActiveDelve = function() return false end }
C_SocialRestrictions = C_SocialRestrictions or { IsMuted = function() return false end, IsSilenced = function() return false end, IsSquelched = function() return false end, IsChatDisabled = function() return false end }
C_FriendList = C_FriendList or { GetNumFriends = function() return 0 end, GetNumOnlineFriends = function() return 0 end, GetFriendInfoByIndex = function() return nil end, ShowFriends = function() return false end }
C_LossOfControl = C_LossOfControl or { GetActiveLossOfControlDataCount = function() return 0 end, GetActiveLossOfControlData = function() return nil end }
C_CooldownViewer = C_CooldownViewer or { GetCooldownViewerCategorySet = function() return {} end, GetCooldownViewerCooldownInfo = function() return nil end, IsCooldownViewerAvailable = function() return false end }
C_DamageMeter = C_DamageMeter or { IsDamageMeterAvailable = function() return false end, GetAvailableCombatSessions = function() return {} end }
C_SpellActivationOverlay = C_SpellActivationOverlay or { IsSpellOverlayed = function() return false end }
C_QuestSession = C_QuestSession or { HasJoined = function() return false end, Exists = function() return false end }
C_WeeklyRewards = C_WeeklyRewards or { HasAvailableRewards = function() return false end, GetActivities = function() return {} end }
C_SocialQueue = C_SocialQueue or { GetAllGroups = function() return {} end }
C_BlackMarket = C_BlackMarket or { GetNumItems = function() return 0 end }
C_SkillInfo = C_SkillInfo or { GetSkillLineInfo = function() return nil end }
C_PetBattles = C_PetBattles or { IsInBattle = function() return false end }
C_StorePublic = C_StorePublic or { IsEnabled = function() return false end, IsDisabledByParentalControls = function() return false end }
C_PaperDollInfo = C_PaperDollInfo or {
	GetMinItemLevel = function() return 0 end,
	GetInspectItemLevel = function() return 0 end,
	OffhandHasShield = function() return false end,
}
C_PartyInfo = C_PartyInfo or {
	GetLootMethod = function() return 0, nil, nil end,
	IsPartyWalkIn = function() return false end,
}
C_PvP = C_PvP or {
	IsWarModeDesired = function() return false end,
	IsWarModeFeatureEnabled = function() return false end,
	IsBattleground = function() return false end,
	IsRatedBattleground = function() return false end,
	IsArena = function() return false end,
	IsRatedArena = function() return false end,
	IsRatedSoloShuffle = function() return false end,
	IsSoloRBG = function() return false end,
	IsPVPMap = function() return false end,
	GetZonePVPInfo = function() return "friendly", false, nil end,
}
C_StringUtil = C_StringUtil or {
	TruncateWhenZero = function(v) return (v == 0 or v == nil) and "" or tostring(v) end,
	CreateSecondsFormatter = function()
		local f = { _minInterval = 0, _unitCount = 2 }
		function f:SetDefaultAbbreviation(a) self._abbr = a end
		function f:SetRounding(r) self._round = r end
		function f:SetCanRoundUpLastUnit(b) self._roundUp = not not b end
		function f:SetMinInterval(i) self._minInterval = i end
		function f:SetMaxIntervalCurve(c) self._maxCurve = c end
		function f:SetDesiredUnitCount(n) self._unitCount = n end
		function f:SetConvertToLower(b) self._lower = not not b end
		function f:SetStripIntervalWhitespace(b) self._strip = not not b end
		function f:Format(sec) return tostring(math.floor(tonumber(sec) or 0)) .. "s" end
		return f
	end,
}
C_MountJournal = C_MountJournal or {
	GetMountIDs = function() return {} end,
	GetNumMounts = function() return 0 end,
}
C_PetJournal = C_PetJournal or {
	GetNumPets = function() return 0, 0 end,
}
C_ClubFinder = C_ClubFinder or {
	IsEnabled = function() return false end,
}
if C_Spell and not C_Spell.GetSpellDescription then
	function C_Spell.GetSpellDescription() return "" end
end
MoneyFrame_SetType = MoneyFrame_SetType or function() end
C_ActionBar = C_ActionBar or {
	EnableActionRangeCheck = function() end,
	FindSpellActionButtons = function() return {} end,
	GetActionBarPage = function() return 1 end,
	GetActionChargeDuration = function() return C_DurationUtil.CreateDuration() end,
	GetActionCharges = function() return { currentCharges = 0, maxCharges = 0, cooldownStartTime = 0, cooldownDuration = 0, chargeModRate = 1 } end,
	GetActionCooldown = function() return { startTime = 0, duration = 0, isEnabled = true, modRate = 1 } end,
	GetActionCooldownDuration = function() return C_DurationUtil.CreateDuration() end,
	GetActionDisplayCount = function() return "" end,
	GetActionLossOfControlCooldownDuration = function() return C_DurationUtil.CreateDuration() end,
	GetActionLossOfControlCooldownInfo = function() return 0, 0 end,
	GetActionText = function() return nil end,
	GetActionTexture = function() return nil end,
	GetOverrideBarIndex = function() return 12 end,
	GetProfessionQualityInfo = function() return nil end,
	GetSpell = function() return nil end,
	GetTempShapeshiftBarIndex = function() return 11 end,
	GetVehicleBarIndex = function() return 12 end,
	HasAction = function() return false end,
	HasExtraActionBar = function() return false end,
	HasOverrideActionBar = function() return false end,
	HasTempShapeshiftActionBar = function() return false end,
	HasVehicleActionBar = function() return false end,
	IsActionInRange = function() return nil end,
	IsAssistedCombatAction = function() return false end,
	IsAttackAction = function() return false end,
	IsAutoRepeatAction = function() return false end,
	IsCurrentAction = function() return false end,
	IsEquippedAction = function() return false end,
	IsHighestSpellRank = function() return true end,
	IsUsableAction = function() return false, false end,
	RegisterActionUIButton = function() end,
	UsesActionText = function() return false end,
}
MAX_COMBO_POINTS = MAX_COMBO_POINTS or 5
MAX_TOTEMS = MAX_TOTEMS or 4
PlayerIsTimerunning = PlayerIsTimerunning or function() return false end
GetMaxLevelForPlayerExpansion = GetMaxLevelForPlayerExpansion or function() return 60 end
IsEveryoneAssistant = IsEveryoneAssistant or function() return false end
UnitSelectionType = UnitSelectionType or function() return 0 end
UnitIsPVP = UnitIsPVP or function() return false end
UnitIsPVPFreeForAll = UnitIsPVPFreeForAll or function() return false end
UnitIsPVPSanctuary = UnitIsPVPSanctuary or function() return false end
UnitIsMercenary = UnitIsMercenary or function() return false end
IsWargame = IsWargame or function() return false end
GetBattlefieldArenaFaction = GetBattlefieldArenaFaction or function() return 0 end
UnitPVPName = UnitPVPName or function(u) return UnitName(u) end
UnitInRaid = UnitInRaid or function() return nil end
UnitCanAssist = UnitCanAssist or function(u1, u2) return UnitExists(u1) and UnitExists(u2) and UnitFactionGroup(u1) == UnitFactionGroup(u2) end
UnitCanAttack = UnitCanAttack or function(u1, u2) return UnitExists(u1) and UnitExists(u2) and UnitFactionGroup(u1) ~= UnitFactionGroup(u2) end
UnitCanCooperate = UnitCanCooperate or UnitCanAssist
UnitIsFriend = UnitIsFriend or UnitCanAssist
UnitIsEnemy = UnitIsEnemy or UnitCanAttack
UnitWidgetSet = UnitWidgetSet or function() return nil end
IsUnitModelReadyForUI = IsUnitModelReadyForUI or function() return true end
GetTotemInfo = GetTotemInfo or function() return false, "", 0, 0, nil end
GetNumSpecializations = GetNumSpecializations or function() return 3 end
GetSpecialization = GetSpecialization or function() return 1 end
GetSpecializationInfo = GetSpecializationInfo or function(i) return i or 1, "Elemental", "", 136048, "DAMAGER" end
IsCombatLog = IsCombatLog or function(cf) return cf == ChatFrame2 end
GetItemButtonIconTexture = GetItemButtonIconTexture or function(btn) return btn and (btn.icon or btn.Icon or (btn.GetName and btn:GetName() and _G[btn:GetName() .. "IconTexture"])) end
BNConnected = BNConnected or function() return false end
BNGetInfo = BNGetInfo or function() return nil, nil, 0, nil, false, false, false, false end
BNFeaturesEnabled = BNFeaturesEnabled or function() return false end
UnitPvpClassification = UnitPvpClassification or function() return nil end
UnitClassification = UnitClassification or function() return "normal" end
UnitCreatureType = UnitCreatureType or function() return "Humanoid" end
UnitCreatureFamily = UnitCreatureFamily or function() return nil end
UnitIsGameObject = UnitIsGameObject or function() return false end
UnitIsBattlePet = UnitIsBattlePet or function() return false end
UnitIsWildBattlePet = UnitIsWildBattlePet or function() return false end
UnitIsBattlePetCompanion = UnitIsBattlePetCompanion or function() return false end
UnitIsOtherPlayersPet = UnitIsOtherPlayersPet or function() return false end
UnitIsOtherPlayersBattlePet = UnitIsOtherPlayersBattlePet or function() return false end
HasLFGRestrictions = HasLFGRestrictions or function() return false end
UnitLeadsAnyGroup = UnitLeadsAnyGroup or function() return false end
GetCursorMoney = GetCursorMoney or function() return 0 end
GetPlayerTradeMoney = GetPlayerTradeMoney or function() return 0 end
GetTargetTradeMoney = GetTargetTradeMoney or function() return 0 end
GetSendMailMoney = GetSendMailMoney or function() return 0 end
GetUnitPowerBarInfo = GetUnitPowerBarInfo or function() return nil end
GetUnitPowerBarInfoByID = GetUnitPowerBarInfoByID or function() return nil end
GetArenaOpponentSpec = GetArenaOpponentSpec or function() return 0 end
GetNumArenaOpponentSpecs = GetNumArenaOpponentSpecs or function() return 0 end
EJ_GetNumTiers = EJ_GetNumTiers or function() return 0 end
EJ_GetCurrentTier = EJ_GetCurrentTier or function() return 1 end
EJ_SelectTier = EJ_SelectTier or function() end
EJ_GetInstanceByIndex = EJ_GetInstanceByIndex or function() return nil end
EJ_GetNumLoot = EJ_GetNumLoot or function() return 0 end
EJ_GetEncounterInfoByIndex = EJ_GetEncounterInfoByIndex or function() return nil end
GetTotemDuration = GetTotemDuration or function() return C_DurationUtil.CreateDuration() end
SetRaidTargetIconTexture = SetRaidTargetIconTexture or function() end
UnitReaction = UnitReaction or function(u1, u2)
	if not UnitExists(u1) or not UnitExists(u2) then return nil end
	local f1, f2 = UnitFactionGroup(u1), UnitFactionGroup(u2)
	if f1 and f2 and f1 == f2 then return 5 end
	return 4
end
CreateUnitHealPredictionCalculator = CreateUnitHealPredictionCalculator or function()
	local c = {
		_hp = 100, _maxHp = 100, _inHeal = 0, _inHealFromHealer = 0,
		_dmgAbsorb = 0, _healAbsorb = 0, _overflow = 1.0,
		_dmgClamp = 0, _healClamp = 0, _inClamp = 0, _healAbsorbMode = 0, _maxHpMode = 0,
	}
	function c:Reset() self._inHeal, self._inHealFromHealer, self._dmgAbsorb, self._healAbsorb = 0, 0, 0, 0 end
	function c:ResetPredictedValues() self:Reset() end
	function c:SetToDefaults() self:Reset(); self._overflow = 1.0 end
	function c:SetDamageAbsorbClampMode(m) self._dmgClamp = m or 0 end
	function c:GetDamageAbsorbClampMode() return self._dmgClamp end
	function c:SetHealAbsorbClampMode(m) self._healClamp = m or 0 end
	function c:GetHealAbsorbClampMode() return self._healClamp end
	function c:SetIncomingHealClampMode(m) self._inClamp = m or 0 end
	function c:GetIncomingHealClampMode() return self._inClamp end
	function c:SetHealAbsorbMode(m) self._healAbsorbMode = m or 0 end
	function c:GetHealAbsorbMode() return self._healAbsorbMode end
	function c:SetIncomingHealOverflowPercent(p) self._overflow = tonumber(p) or 1.0 end
	function c:GetIncomingHealOverflowPercent() return self._overflow end
	function c:SetMaximumHealthMode(m) self._maxHpMode = m or 0 end
	function c:GetMaximumHealthMode() return self._maxHpMode end
	function c:GetCurrentHealth() return self._hp end
	function c:GetMaximumHealth() return self._maxHp end
	function c:GetMissingHealth() return math.max(0, self._maxHp - self._hp) end
	function c:GetCurrentHealthPercent() return self._maxHp > 0 and (self._hp / self._maxHp) or 1 end
	function c:GetMissingHealthPercent() return 1 - self:GetCurrentHealthPercent() end
	function c:EvaluateCurrentHealthPercent(curve) return curve and curve.Evaluate and curve:Evaluate(self:GetCurrentHealthPercent()) or 1 end
	function c:EvaluateMissingHealthPercent(curve) return curve and curve.Evaluate and curve:Evaluate(self:GetMissingHealthPercent()) or 0 end
	function c:GetIncomingHeals() return self._inHeal, self._inHealFromHealer, math.max(0, self._inHeal - self._inHealFromHealer), false end
	function c:GetTotalIncomingHeals() return self._inHeal end
	function c:GetTotalIncomingHealsFromHealer() return self._inHealFromHealer end
	function c:GetMaximumIncomingHeals() return self._maxHp * self._overflow end
	function c:GetDamageAbsorbs() return self._dmgAbsorb, false end
	function c:GetTotalDamageAbsorbs() return self._dmgAbsorb end
	function c:GetMaximumDamageAbsorbs() return self._maxHp end
	function c:GetHealAbsorbs() return self._healAbsorb, false end
	function c:GetTotalHealAbsorbs() return self._healAbsorb end
	function c:GetMaximumHealAbsorbs() return self._maxHp end
	function c:GetPredictedValues() return { currentHealth = self._hp, maximumHealth = self._maxHp, incomingHeals = self._inHeal, damageAbsorbs = self._dmgAbsorb, healAbsorbs = self._healAbsorb } end
	function c:SetPredictedValues(v) if type(v) == "table" then self._hp = v.currentHealth or self._hp; self._maxHp = v.maximumHealth or self._maxHp end end
	function c:HasSecretValues() return false end
	return c
end
UnitGetDetailedHealPrediction = UnitGetDetailedHealPrediction or function(unit, healerUnit, calc)
	if type(calc) == "table" then
		calc._hp = UnitHealth(unit) or 0
		calc._maxHp = math.max(1, UnitHealthMax(unit) or 1)
	end
end
GetShapeshiftFormID = GetShapeshiftFormID or function() return nil end
CooldownFrame_Set = CooldownFrame_Set or function(self, start, duration, enable, forceShowDrawEdge, modRate)
	if not self then return end
	if enable and enable ~= 0 and start and start > 0 and duration and duration > 0 then
		if self.SetDrawEdge and forceShowDrawEdge ~= nil then self:SetDrawEdge(forceShowDrawEdge) end
		if self.SetCooldown then self:SetCooldown(start, duration, modRate) end
	elseif self.Clear then
		self:Clear()
	end
end
CooldownFrame_Clear = CooldownFrame_Clear or function(self)
	if self and self.Clear then self:Clear() end
end
GetMacroIndexByName = GetMacroIndexByName or function() return 0 end
if not C_NamePlate.GetNamePlates then function C_NamePlate.GetNamePlates() return {} end end
C_FriendList = C_FriendList or {}
if not C_FriendList.GetNumFriends then function C_FriendList.GetNumFriends() return 0 end end
if not C_FriendList.GetNumOnlineFriends then function C_FriendList.GetNumOnlineFriends() return 0 end end
if not C_FriendList.GetFriendInfoByIndex then function C_FriendList.GetFriendInfoByIndex() return nil end end
if not C_FriendList.GetNumIgnores then function C_FriendList.GetNumIgnores() return 0 end end
"""


@dataclass
class BootReport:
    addons_loaded: List[str] = field(default_factory=list)
    wall_ms: float = 0.0
    lua_errors: List[str] = field(default_factory=list)
    wc_problems: List[str] = field(default_factory=list)
    provider_problems: List[str] = field(default_factory=list)
    sv_files: Dict[str, int] = field(default_factory=dict)  # filename -> Lua 5.1 const count
    max_sv_consts: int = 0
    is_reload: bool = False


class WoWSim:
    """Unified simulated World of Warcraft client."""

    def __init__(
        self,
        addon_root: Path = DEFAULT_ADDON_ROOT,
        addons: Optional[Sequence[str]] = None,
        include_walk: bool = False,
        include_lod_at_boot: bool = False,
        include_user_modules: bool = False,
        saved_vars: Optional[Dict[str, str]] = None,
        character: str = "Thrall",
        realm: str = "Dreamscythe",
        mouse_mode: bool = False,
        screen_w: int = 1280,
        screen_h: int = 800,
        ui_scale: float = 1.0,
        hidpi: bool = False,
        enable_ui: bool = False,
        blizzard_ui: bool = False,
        enable_security: bool = True,
        enforce_hardware_events: bool = True,
        world: Optional[WorldState] = None,
        link: Optional[LinkBridge] = None,
        reuse_base_vm: bool = False,
    ) -> None:
        self.addon_root = Path(addon_root)
        self.character = character
        self.realm = realm
        self.mouse_mode = mouse_mode
        self.screen_w = screen_w
        self.screen_h = screen_h
        self.ui_scale = ui_scale
        self.hidpi = hidpi
        self._ui_enabled = bool(enable_ui)
        self.blizzard_ui = bool(blizzard_ui)
        self._include_user_modules = bool(include_user_modules)
        self.in_hardware_event: bool = False

        self.all_specs: Dict[str, AddonSpec] = discover_all_addons(self.addon_root)
        self._roots = list(addons) if addons is not None else [
            name for name, spec in self.all_specs.items()
            if spec.group == "WowCompanion" and (include_walk or not name.startswith("WowCompanion_Walk"))
        ]
        self._demand = addons is not None or include_lod_at_boot

        # In-memory SavedVariables files: addon_name -> Lua source string (account + per-char)
        self.sv_account: Dict[str, str] = dict(saved_vars or {})
        self.sv_char: Dict[str, str] = {}
        self.sv_const_counts: Dict[str, int] = {}

        self.lua: Any = None
        self.loaded_addons: List[str] = []
        self._xml_templates: Dict[str, Any] = {}
        self._xml_intrinsics: Dict[str, Any] = {}
        self._defer_xml_onload: bool = False
        self.last_boot: Optional[BootReport] = None
        self.reload_count: int = 0

        # Authoritative game world, PC <-> Game link bridge, security sentinel & optional native renderer
        self.world: WorldState = world if world is not None else WorldState(player_name=character, realm=realm)
        self.link: LinkBridge = link if link is not None else LinkBridge()
        self.security: Optional[SecurityEnforcer] = (
            SecurityEnforcer(enforce_hardware_events=enforce_hardware_events) if enable_security else None
        )
        self._renderer = None
        self._snapshots: Dict[str, Dict[str, Any]] = {}
        self._reuse_base_vm: bool = bool(reuse_base_vm)
        self._base_vm_snap: Any = None
        self._base_vm_plan: Any = None
        self._base_xml_templates: Dict[str, Any] = {}
        self._base_xml_intrinsics: Dict[str, Any] = {}
        self._base_world_snap: Any = None
        self._base_link_snap: Any = None
        self._base_security_snap: Any = None

    # ---- Python callbacks exposed to Lua as SIM_PY ----
    def _py_api(self) -> Dict[str, Any]:
        def get_atlas_info(name: str) -> Any:
            if self._renderer:
                info = self._renderer.script("return C_Texture.GetAtlasInfo(...)", args=name)
                return self.lua.table_from(info) if info else None
            return self.lua.table_from({
                "width": 32, "height": 32, "file": 0,
                "leftTexCoord": 0.0, "rightTexCoord": 1.0,
                "topTexCoord": 0.0, "bottomTexCoord": 1.0,
                "tilesHorizontally": False, "tilesVertically": False,
            })

        def apply_xml_template(frame: Any, tmpl: str) -> None:
            if tmpl and self._xml_templates:
                apply_template(self, frame, str(tmpl), self._xml_templates)

        def resolve_xml_intrinsic(kind: str) -> Optional[str]:
            entry = self._xml_intrinsics.get(kind)
            return entry[0] if entry is not None else None

        def apply_xml_intrinsic(frame: Any, kind: str, has_template: bool = False) -> None:
            entry = self._xml_intrinsics.get(kind)
            if entry is not None:
                _apply_element_body(
                    self, frame, entry[1], Path(f"<{kind}>"), "", None, self._xml_templates,
                    run_onload=(not self._defer_xml_onload and not has_template),
                    is_intrinsic=True,
                )

        def get_xml_template_info(name: str) -> Any:
            elem = self._xml_templates.get(name)
            if elem is None:
                entry = self._xml_intrinsics.get(name)
                if entry is not None:
                    elem = entry[1]
            if elem is None:
                return None
            tag = elem.tag.split("}", 1)[-1]
            w = float(elem.attrib.get("width", 0) or 0)
            h = float(elem.attrib.get("height", 0) or 0)
            for child in elem:
                if child.tag.split("}", 1)[-1] == "Size":
                    w = float(child.attrib.get("x", w) or w)
                    h = float(child.attrib.get("y", h) or h)
            return self.lua.table_from({
                "type": tag,
                "width": w,
                "height": h,
                "inherits": elem.attrib.get("inherits", ""),
                "numPoints": 0,
            })

        def list_xml_templates() -> Any:
            names = sorted(set(self._xml_templates.keys()) | set(self._xml_intrinsics.keys()))
            return self.lua.table_from(names)

        api: Dict[str, Any] = {
            "get_atlas_info": get_atlas_info,
            "apply_xml_template": apply_xml_template,
            "resolve_xml_intrinsic": resolve_xml_intrinsic,
            "apply_xml_intrinsic": apply_xml_intrinsic,
            "get_xml_template_info": get_xml_template_info,
            "list_xml_templates": list_xml_templates,
            "register_state_driver": None,
            "unregister_state_driver": None,
            "check_hw_event": None,
            "is_secure_var": None,
        }
        if self.security is not None:
            api.update(self.security.py_callbacks())
        return api

    def _spawn_vm(self):
        self._snapshots.clear()
        self.lua = luagame.ui()
        self.lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
        self.lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
        install_enums_and_constants(self.lua)
        install_global_strings(self.lua)
        g = self.lua.globals()
        g.SIM_MOUSE_MODE = bool(self.mouse_mode)
        g.SIM_LOGGED_IN = False
        g.UIParent._pw = self.screen_w
        g.UIParent._ph = self.screen_h

        self._xml_templates.clear()
        self._xml_intrinsics.clear()
        self._defer_xml_onload = False
        specs = {
            name: dict(meta=dict(spec.metadata), requires=spec.dependencies, optional=spec.optional_deps)
            for name, spec in self.all_specs.items()
        }
        for name in self.link.slot_names:
            specs[name] = dict(meta={"LoadOnDemand": "1"}, requires=(), optional=())
        plan = _run_sim_base_lua(self.lua, self.lua.table_from(self._py_api()), specs, self._load_files, self.fire_event)
        boot_blizzard_shared(self.lua)
        install_shared_xml_templates(self)
        if self.blizzard_ui:
            boot_blizzard_ui(self.lua)

        # Install the world and link before taking the security snapshot.
        if self.world is not None:
            self.world.bind(self)
        if self._ui_enabled:
            scale = self.ui_scale * (self.screen_h / 768 if self.hidpi else 1)
            g.UIParent.SetSize(g.UIParent, self.screen_w / scale, self.screen_h / scale)
            self._start_renderer()
            g.UIParent.SetScale(g.UIParent, self.ui_scale)
        if self.link is not None:
            self.link.bind(self)
        if self.security is not None:
            self.security.bind(self)
        if self._reuse_base_vm:
            self._base_vm_plan = plan
            self._base_vm_snap = snapshot_lua(self.lua)
            self._base_xml_templates = copy.deepcopy(self._xml_templates)
            self._base_xml_intrinsics = copy.deepcopy(self._xml_intrinsics)
            self._base_world_snap = self.world.snapshot() if self.world is not None else None
            self._base_link_snap = self.link.snapshot() if self.link is not None else None
            self._base_security_snap = self.security.snapshot() if self.security is not None else None
        return plan

    def reset_for_boot(self, addons: Optional[Sequence[str]] = None) -> None:
        """Reset Python-side world/link/SV state before calling boot() on a reuse_base_vm simulator."""
        if not self._reuse_base_vm:
            raise RuntimeError("reset_for_boot() requires WoWSim(..., reuse_base_vm=True)")
        if self.world is not None and self._base_world_snap is not None:
            self.world.restore(self._base_world_snap)
        if self.link is not None and self._base_link_snap is not None:
            self.link.restore(self._base_link_snap)
        if self.security is not None and self._base_security_snap is not None:
            self.security.restore(self._base_security_snap)
        self.sv_account.clear()
        self.sv_char.clear()
        self.sv_const_counts.clear()
        self.reload_count = 0
        self.in_hardware_event = False
        if addons is not None:
            self._roots = list(addons)
            self._demand = True

    def _restore_base_vm(self):
        restore_lua(self.lua, self._base_vm_snap)
        self._xml_templates = copy.deepcopy(self._base_xml_templates)
        self._xml_intrinsics = copy.deepcopy(self._base_xml_intrinsics)
        self._defer_xml_onload = False
        g = self.lua.globals()
        g.SIM_MOUSE_MODE = bool(self.mouse_mode)
        g.SIM_LOGGED_IN = False
        if self._renderer is not None:
            self._renderer.restore("_clean")
            self._renderer.call("display", width=self.screen_w, height=self.screen_h,
                                scale=self.ui_scale, hidpi=self.hidpi)
        if self.link is not None:
            g.WowCompanion_Build = self.link.build
            self.link._active_sounds.clear()
            self.link.bell = 0
            self.link.writes = []
            if self.link.connected:
                self.link._seed_startup_mail()
            else:
                g.WowCompanion_Mail = None
        if self.security is not None:
            self.security.hw_violations = []
        return self._base_vm_plan

    def _compile_lua(self, src_bytes: bytes, chunk_name: str) -> Any:
        g = self.lua.globals()
        fn, err = g._SIM_COMPILE(src_bytes, chunk_name)
        if fn is None:
            raise SyntaxError(f"Lua compile error in {chunk_name}: {err}")
        return fn

    def _execute_lua_file(self, path: Path, addon_name: str, addon_ns: Any) -> None:
        rel = f"Interface/AddOns/{path.relative_to(self.addon_root).as_posix()}"
        loader = _compile_cached(self.lua, path, rel)
        loader(addon_name, addon_ns)

    def _restore_addon_sv(self, spec: AddonSpec) -> None:
        for store_label, store in (("account", self.sv_account), ("char", self.sv_char)):
            text = store.get(spec.name)
            if not text:
                continue
            fn = self._compile_lua(
                text.encode("utf-8", "surrogateescape"),
                f"@SavedVariables/{store_label}/{spec.name}.lua",
            )
            fn()

    def _hook_wc_problem(self) -> None:
        """Intercept WC.Problem after WowCompanion Core loads so every runtime problem is captured."""
        self.lua.execute(r"""
            if WC and type(WC.Problem) == "function" and not WC._simProblemHooked then
                local origProblem = WC.Problem
                WC._simProblemHooked = true
                function WC.Problem(text, ...)
                    SIM_PROBLEMS[#SIM_PROBLEMS + 1] = tostring(text)
                    return origProblem(text, ...)
                end
            end
        """, name="@sim_problem_hook.lua")

    def _load_files(self, name: str) -> None:
        if name in self.link.slot_names:
            self.link.load_slot()
            return
        spec = self.all_specs[name]
        g = self.lua.globals()
        ns = self.lua.table()
        g.SIM_ADDON_TABLES[name] = ns

        for fpath in spec.files:
            # Modules.lua is gitignored player-local agent code that may hook
            # arbitrary third-party addons outside the simulated boot set.
            if (
                not self._include_user_modules
                and name == "WowCompanion_Agent"
                and fpath.name == "Modules.lua"
            ):
                continue
            try:
                if fpath.suffix.lower() == ".xml":
                    load_xml_file(self, fpath, name, ns, self._xml_templates)
                else:
                    self._execute_lua_file(fpath, name, ns)
            except Exception as exc:
                g.SIM_LUA_ERRORS[len(g.SIM_LUA_ERRORS) + 1] = f"{name}/{fpath.name}: {exc}"

        if name == "WowCompanion":
            self._hook_wc_problem()

        self._restore_addon_sv(spec)
        self.loaded_addons.append(name)

    def fire_event(self, event: str, *args: Any) -> None:
        """Dispatch a WoW event to all registered frames in creation order with per-handler error capture."""
        g = self.lua.globals()
        if g._SIM_FIRE is None:
            self.lua.execute(r"""
                function _SIM_FIRE(ev, ...)
                    local a1, a2, a3, a4, a5, a6 = ...
                    local eh = geterrorhandler()
                    for i = 1, #FRAMES do
                        local f = FRAMES[i]
                        local evs = _SIM_FRAME_EVENTS and _SIM_FRAME_EVENTS[f]
                        if (evs and evs[ev]) or f._allEvents then
                            local fn = f.scripts and f.scripts.OnEvent
                            if fn then xpcall(function() fn(f, ev, a1, a2, a3, a4, a5, a6) end, eh) end
                            local hooks = f.hooks and f.hooks.OnEvent
                            if hooks then
                                for _, h in ipairs(hooks) do
                                    xpcall(function() h(f, ev, a1, a2, a3, a4, a5, a6) end, eh)
                                end
                            end
                        end
                    end
                end
            """, name="@sim_fire.lua")
        g._SIM_FIRE(event, *args)

    def tick(
        self,
        dt: float = 1.0 / 60.0,
        frames: int = 1,
        shown_only: bool = True,
        steps: Optional[int] = None,
    ) -> None:
        """Advance client clock, OnUpdate scripts, and due C_Timers in deterministic steps."""
        n = steps if steps is not None else frames
        g = self.lua.globals()
        if g._SIM_TICK is None:
            self.lua.execute(r"""
                function _SIM_TICK(dt, shown)
                    local eh = geterrorhandler()
                    xpcall(function()
                        TICK(dt, shown)
                        if WC and WC.Motion and WC.Motion.Step then
                            WC.Motion.Step(dt)
                        end
                    end, eh)
                end
            """, name="@sim_tick.lua")
        for _ in range(n):
            g._SIM_TICK(dt, shown_only)

    def settle(self, dt: float = 1.0 / 60.0) -> int:
        """Advance frames until no live coroutines remain reachable from _G."""
        _, _, settle = _snapshot_fns(self.lua)
        return int(settle(lambda: self.tick(dt, frames=1)))

    def boot(self, is_reload: bool = False, initial_frames: int = 3) -> BootReport:
        """Boot all configured addons in exact .toc order and pump initial frames."""
        t0 = time.perf_counter()
        self.loaded_addons = []

        if self._reuse_base_vm and self._base_vm_snap is not None and self.lua is not None:
            plan = self._restore_base_vm()
        else:
            if self._renderer is not None:
                _release_renderer(self.addon_root, self._renderer)
                self._renderer = None
            plan = self._spawn_vm()
        step, problem = plan(self.lua.table_from(self._roots), self._demand)
        if problem:
            raise ValueError(problem)
        self.boot_order = list(iter(step, None))

        g = self.lua.globals()
        g.SIM_LOGGED_IN = True
        self.fire_event("VARIABLES_LOADED")
        self.fire_event("PLAYER_LOGIN")
        self.fire_event("PLAYER_ENTERING_WORLD", not is_reload, is_reload)

        if initial_frames > 0:
            self.tick(1.0 / 60.0, frames=initial_frames, shown_only=True)

        wall_ms = (time.perf_counter() - t0) * 1000.0
        report = self._collect_boot_report(wall_ms, is_reload=is_reload)
        self.last_boot = report
        return report

    def _serialize_var_list(self, var_names: Sequence[str]) -> str:
        if not var_names:
            return ""
        g = self.lua.globals()
        chunks: List[str] = []
        for vname in var_names:
            val = g[vname]
            if val is None:
                continue
            lit = g.SAVE_LITERAL(val)
            chunks.append(f"{vname} = {lit}\n")
        return "".join(chunks)

    def save_variables(self) -> Dict[str, int]:
        """Serialize every loaded addon's declared SavedVariables & SavedVariablesPerCharacter.
        Verifies Lua 5.1 syntax compilation and constant count (< 262,143) for every file."""
        counts: Dict[str, int] = {}
        for name in self.loaded_addons:
            spec = self.all_specs[name]
            if spec.saved_variables:
                text = self._serialize_var_list(spec.saved_variables)
                if text:
                    c = count_lua51_constants(text)
                    if c >= LUA51_CONST_LIMIT:
                        raise RuntimeError(
                            f"SavedVariables {name}.lua exceeded Lua 5.1 constant limit: {c} >= {LUA51_CONST_LIMIT}"
                        )
                    self._compile_lua(text.encode("utf-8", "surrogateescape"), f"@SV/{name}.lua")
                    self.sv_account[name] = text
                    counts[f"account/{name}.lua"] = c
            if spec.saved_variables_per_char:
                text = self._serialize_var_list(spec.saved_variables_per_char)
                if text:
                    c = count_lua51_constants(text)
                    if c >= LUA51_CONST_LIMIT:
                        raise RuntimeError(
                            f"SavedVariablesPerCharacter {name}.lua exceeded Lua 5.1 constant limit: {c} >= {LUA51_CONST_LIMIT}"
                        )
                    self._compile_lua(text.encode("utf-8", "surrogateescape"), f"@SV_char/{name}.lua")
                    self.sv_char[name] = text
                    counts[f"char/{name}.lua"] = c
        self.sv_const_counts = counts
        return counts

    def reload(self, initial_frames: int = 3) -> BootReport:
        """Real WoW /reload: fire PLAYER_LOGOUT, serialize SVs, reset VM, boot fresh."""
        t0 = time.perf_counter()
        self.fire_event("PLAYER_LOGOUT")
        sv_counts = self.save_variables()
        if not self._reuse_base_vm:
            self.lua = None
        self.reload_count += 1
        report = self.boot(is_reload=True, initial_frames=initial_frames)
        report.wall_ms = (time.perf_counter() - t0) * 1000.0
        report.sv_files = sv_counts
        report.max_sv_consts = max(sv_counts.values(), default=0)
        self.last_boot = report
        return report

    def _collect_boot_report(self, wall_ms: float, is_reload: bool) -> BootReport:
        g = self.lua.globals()
        errors = [str(g.SIM_LUA_ERRORS[i]) for i in range(1, len(g.SIM_LUA_ERRORS) + 1)]
        problems = [str(g.SIM_PROBLEMS[i]) for i in range(1, len(g.SIM_PROBLEMS) + 1)]
        provider_problems: List[str] = []
        if g.WC is not None and g.WC.ProviderProblems is not None:
            ps = g.WC.ProviderProblems()
            if ps is not None:
                for i in range(1, len(ps) + 1):
                    p = ps[i]
                    provider_problems.append(f"{p.cap}/{p.provider}: {p.why}")
        return BootReport(
            addons_loaded=list(self.loaded_addons),
            wall_ms=round(wall_ms, 1),
            lua_errors=errors,
            wc_problems=problems,
            provider_problems=provider_problems,
            sv_files=dict(self.sv_const_counts),
            max_sv_consts=max(self.sv_const_counts.values(), default=0),
            is_reload=is_reload,
        )

    @property
    def lua_errors(self) -> List[str]:
        g = self.lua.globals()
        return [str(g.SIM_LUA_ERRORS[i]) for i in range(1, len(g.SIM_LUA_ERRORS) + 1)]

    @property
    def wc_problems(self) -> List[str]:
        g = self.lua.globals()
        return [str(g.SIM_PROBLEMS[i]) for i in range(1, len(g.SIM_PROBLEMS) + 1)]

    def clear_errors(self) -> None:
        self.lua.execute("SIM_LUA_ERRORS = {} SIM_PROBLEMS = {}")

    # ---- Stateful Game World Mutators (fire real WoW events) ----
    def register_item(
        self,
        item_id: int,
        name: str,
        quality: int = 1,
        ilvl: int = 50,
        vendor_price: int = 100,
        icon: int = 134400,
        cached: bool = True,
        **kw: Any,
    ) -> ItemDef:
        idef = ItemDef(item_id=item_id, name=name, quality=quality, ilvl=ilvl, vendor_price=vendor_price, icon=icon, cached=cached, **kw)
        self.world.register_item(idef)
        return idef

    def deliver_item_info(self, item_id: Optional[int] = None) -> List[int]:
        return self.world.deliver_item_info(item_id)

    def deliver_ah_searches(self, item_id: Optional[int] = None) -> List[int]:
        return self.world.deliver_ah_searches(item_id)

    def move_to(
        self,
        map_id: int,
        x: float,
        y: float,
        facing: Optional[float] = None,
        zone: Optional[str] = None,
        subzone: Optional[str] = None,
    ) -> None:
        self.world.move_to(map_id, x, y, facing=facing, zone=zone, subzone=subzone)

    def set_money(self, copper: int) -> None:
        self.world.set_money(copper)

    def add_bag_item(self, item_id: int, count: int = 1, bag: int = 0, slot: Optional[int] = None) -> Tuple[int, int]:
        return self.world.add_bag_item(item_id, count=count, bag=bag, slot=slot)

    def remove_bag_item(self, bag: int, slot: int, count: Optional[int] = None) -> None:
        self.world.remove_bag_item(bag, slot, count=count)

    def equip_item(self, slot_id: int, item_id: Optional[int]) -> None:
        self.world.equip_item(slot_id, item_id)

    def open_ah(self) -> None:
        self.world.ah_open = True
        g = self.lua.globals()
        if g.AuctionFrame is not None:
            g.AuctionFrame.Show(g.AuctionFrame)
        self.fire_event("AUCTION_HOUSE_SHOW")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)

    def close_ah(self) -> None:
        self.world.ah_open = False
        self.world.pending_ah_searches.clear()
        g = self.lua.globals()
        if g.AuctionFrame is not None:
            g.AuctionFrame.Hide(g.AuctionFrame)
        self.fire_event("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
        self.fire_event("AUCTION_HOUSE_CLOSED")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 21)

    def seed_ah_listings(self, listings: Sequence[AuctionListing]) -> None:
        self.world.ah_listings = list(listings)
        if self.world.ah_open:
            self.fire_event("AUCTION_ITEM_LIST_UPDATE")

    def open_mailbox(self) -> None:
        self.world.mail_open = True
        g = self.lua.globals()
        if g.MailFrame is not None:
            g.MailFrame.Show(g.MailFrame)
        self.fire_event("MAIL_SHOW")
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
        self.fire_event("MAIL_INBOX_UPDATE")

    def close_mailbox(self) -> None:
        self.world.mail_open = False
        g = self.lua.globals()
        if g.MailFrame is not None:
            g.MailFrame.Hide(g.MailFrame)
        self.fire_event("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
        self.fire_event("MAIL_CLOSED")

    def receive_mail(
        self,
        sender: str,
        subject: str,
        money: int = 0,
        items: Optional[List[Tuple[int, int]]] = None,
        body: str = "",
    ) -> MailEntry:
        mail_items = [MailItem(iid, cnt) for iid, cnt in (items or [])]
        return self.world.add_mail(sender=sender, subject=subject, money=money, items=mail_items, body=body)

    def open_vendor(
        self,
        items: Sequence[MerchantEntry] = (),
        can_repair: bool = True,
        repair_cost: int = 0,
    ) -> None:
        self.world.merchant_open = True
        self.world.merchant_items = list(items)
        self.world.merchant_can_repair = can_repair
        self.world.merchant_repair_cost = repair_cost
        g = self.lua.globals()
        if g.MerchantFrame is not None:
            g.MerchantFrame.Show(g.MerchantFrame)
        self.fire_event("MERCHANT_SHOW")
        self.fire_event("MERCHANT_UPDATE")

    def close_vendor(self) -> None:
        self.world.merchant_open = False
        g = self.lua.globals()
        if g.MerchantFrame is not None:
            g.MerchantFrame.Hide(g.MerchantFrame)
        self.fire_event("MERCHANT_CLOSED")

    def accept_quest(
        self,
        quest_id: int,
        title: str,
        objectives: Sequence[Tuple[str, int]] = (),
        level: int = 60,
    ) -> QuestEntry:
        entry = QuestEntry(
            quest_id=int(quest_id),
            title=title,
            level=level,
            objectives=[QuestObjective(text=t, required=int(r)) for t, r in objectives],
        )
        self.world.quests[entry.quest_id] = entry
        self.fire_event("QUEST_ACCEPTED", entry.quest_id)
        self.fire_event("QUEST_LOG_UPDATE")
        return entry

    def update_quest_objective(self, quest_id: int, index: int, fulfilled: int) -> None:
        q = self.world.quests.get(int(quest_id))
        if q is None or not (0 <= index < len(q.objectives)):
            return
        q.objectives[index].fulfilled = int(fulfilled)
        self.fire_event("QUEST_LOG_UPDATE")

    def complete_quest(self, quest_id: int) -> None:
        qid = int(quest_id)
        self.world.quests.pop(qid, None)
        self.world.completed_quests.add(qid)
        self.fire_event("QUEST_TURNED_IN", qid, 0, 0)
        self.fire_event("QUEST_LOG_UPDATE")

    def enter_combat(self) -> None:
        self.world.in_combat = True
        self.lua.globals().LOCKDOWN = True
        if self.security is not None:
            self.security.evaluate_state_drivers()
        self.fire_event("PLAYER_REGEN_DISABLED")

    def leave_combat(self) -> None:
        self.world.in_combat = False
        self.lua.globals().LOCKDOWN = False
        if self.security is not None:
            self.security.evaluate_state_drivers()
        self.fire_event("PLAYER_REGEN_ENABLED")

    def die(self) -> None:
        self.world.is_dead = True
        self.world.health = 0
        self.fire_event("PLAYER_DEAD")

    def resurrect(self) -> None:
        self.world.is_dead = False
        self.world.is_ghost = False
        self.world.health = self.world.health_max
        self.fire_event("PLAYER_ALIVE")
        self.fire_event("PLAYER_UNGHOST")

    def set_input_mode(self, mode: str) -> None:
        m = mode.strip().lower()
        self.mouse_mode = (m == "mouse")
        self.lua.globals().SIM_MOUSE_MODE = self.mouse_mode
        self.fire_event("INPUT_INTERFACE_STYLE_CHANGED")
        self.fire_event("INPUT_METHOD_CHANGED")
        self.lua.execute(r"""
            if WC and WC.Send then pcall(WC.Send, "INPUT_MODE_CHANGED", WC.Mouse()) end
            local w = (WC and WC.Window and WC.Window.Get and WC.Window.Get()) or (WC and WC.Companion and WC.Companion.window and WC.Companion.window())
            if w and w:IsShown() then
                if not SIM_MOUSE_MODE and GamepadMode and GamepadMode.FrameControlsManager then
                    GamepadMode.FrameControlsManager:SetFocus(w)
                end
                if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
                if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """, name="@sim_input_mode.lua")
        self.tick(0.05, frames=6)

    def window_frame(self) -> Any:
        g = self.lua.globals()
        return g.WowCompanionLog

    def open_companion(self, tab: Optional[str] = None) -> Any:
        """Open WowCompanionLog via Blizzard ShowUIPanel and optionally switch to a tab."""
        self.lua.execute(r"""
            local w = (WC and WC.Window and WC.Window.Get and WC.Window.Get()) or (WC and WC.Companion and WC.Companion.window and WC.Companion.window())
            if not w and WC and WC.Window and WC.Window.Show then
                WC.Window.Show()
                w = WowCompanionLog
            end
            if w then
                w:ClearAllPoints()
                w:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
                ShowUIPanel(w)
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """, name="@sim_open_companion.lua")
        if tab:
            self.lua.eval("function(t) if WC and WC.Pages and WC.Pages.ShowTab then WC.Pages.ShowTab(t) elseif WC and WC.Companion and WC.Companion.ShowTab then WC.Companion.ShowTab(t) end end")(tab)
        self.tick(1.0 / 60.0, frames=4)
        return self.window_frame()

    def snapshot(self, name: str = "default") -> None:
        """Snapshot the complete simulator state (Lua VM, WorldState, LinkBridge, Security, renderer)."""
        if self.lua is None:
            raise RuntimeError("Cannot snapshot WoWSim before boot()")
        if self._renderer is not None:
            self._renderer.snapshot(name)
        self._snapshots[name] = {
            "lua": snapshot_lua(self.lua),
            "world": self.world.snapshot() if self.world is not None else None,
            "link": self.link.snapshot() if self.link is not None else None,
            "security": self.security.snapshot() if self.security is not None else None,
            "sv_account": dict(self.sv_account),
            "sv_char": dict(self.sv_char),
            "sv_const_counts": dict(self.sv_const_counts),
            "loaded_addons": list(self.loaded_addons),
            "boot_order": list(getattr(self, "boot_order", [])),
            "last_boot": self.last_boot,
            "reload_count": self.reload_count,
            "in_hardware_event": self.in_hardware_event,
            "mouse_mode": self.mouse_mode,
            "screen_w": self.screen_w,
            "screen_h": self.screen_h,
            "ui_scale": self.ui_scale,
            "hidpi": self.hidpi,
            "_defer_xml_onload": self._defer_xml_onload,
            "_xml_templates": copy.deepcopy(self._xml_templates),
            "_xml_intrinsics": copy.deepcopy(self._xml_intrinsics),
        }

    def restore(self, name: str = "default") -> None:
        """Restore the complete simulator state to a named snapshot with zero leftovers."""
        snap = self._snapshots.get(name)
        if snap is None:
            raise KeyError(f"Unknown WoWSim snapshot: {name!r}")
        if self._renderer is not None:
            self._renderer.restore(name)
        restore_lua(self.lua, snap["lua"])
        if self.world is not None and snap["world"] is not None:
            self.world.restore(snap["world"])
        if self.link is not None and snap["link"] is not None:
            self.link.restore(snap["link"])
        if self.security is not None and snap["security"] is not None:
            self.security.restore(snap["security"])
        self.sv_account = dict(snap["sv_account"])
        self.sv_char = dict(snap["sv_char"])
        self.sv_const_counts = dict(snap["sv_const_counts"])
        self.loaded_addons = list(snap["loaded_addons"])
        self.boot_order = list(snap["boot_order"])
        self.last_boot = snap["last_boot"]
        self.reload_count = snap["reload_count"]
        self.in_hardware_event = snap["in_hardware_event"]
        self.mouse_mode = snap["mouse_mode"]
        self.screen_w = snap["screen_w"]
        self.screen_h = snap["screen_h"]
        self.ui_scale = snap["ui_scale"]
        self.hidpi = snap["hidpi"]
        self._defer_xml_onload = snap["_defer_xml_onload"]
        self._xml_templates = copy.deepcopy(snap["_xml_templates"])
        self._xml_intrinsics = copy.deepcopy(snap["_xml_intrinsics"])

    def close(self) -> None:
        if self._renderer is not None:
            _release_renderer(self.addon_root, self._renderer)
            self._renderer = None

    def __enter__(self) -> "WoWSim":
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()

    def _start_renderer(self):
        from wowsim.native import CRATE

        renderer = self._renderer = _acquire_renderer(self.addon_root)
        renderer.call("display", width=self.screen_w, height=self.screen_h,
                      scale=self.ui_scale, hidpi=self.hidpi)

        def query(code):
            return tuple(renderer.script(code, name="@scenario.lua"))

        art = (CRATE / "src/art.lua").read_text(encoding="utf8")
        self.lua.execute(art, self.lua.table_from(renderer.map_art(), recursive=True))
        snapshot = Path(__file__).with_name("snapshot.lua").read_text(encoding="utf8")
        self._snapshot = self.lua.execute(snapshot, query)

    def _scene(self):
        if self._renderer is None:
            raise RuntimeError("Rendering requires WoWSim(enable_ui=True)")
        self._renderer.script(self._snapshot(), name="@scenario.lua")
        return self._renderer

    def screenshot(self, path=None, crop_window=False, pad=40):
        return self._scene().screenshot(path, crop_window, pad)

    def audit_layout(self):
        return self._scene().audit_layout()

    def hardware_event(self, fn: Any, *args: Any, **kw: Any) -> Any:
        """Run a callable inside a simulated WoW hardware event (click/key/pad)."""
        prev = self.in_hardware_event
        self.in_hardware_event = True
        if self.lua is not None:
            self.lua.globals().SIM_IN_HARDWARE_EVENT = True
        try:
            return fn(*args, **kw)
        finally:
            self.in_hardware_event = prev
            if self.lua is not None:
                self.lua.globals().SIM_IN_HARDWARE_EVENT = prev
