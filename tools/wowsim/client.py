"""Unified simulated World of Warcraft client runtime (`WoWSim`).

Boots all production addons in exact .toc topological order inside a real Lua 5.1 VM
(tools/luagame.py), supports real SavedVariables serialization + full VM teardown
sim.reload(), and integrates seamlessly with world state (M2), security/taint traps (M3),
PC <-> Game Link/FSB2 wire bridge (M4), and lazy 1:1 UI rendering (tools/ui_render/).
"""
from __future__ import annotations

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
    discover_companion_addons,
    resolve_load_order,
)
from wowsim.framexml import apply_template, load_xml_file  # noqa: E402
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


def spawn_base_vm(mouse_mode: bool = False, screen_w: int = 1280, screen_h: int = 800, **ui_kwargs: Any) -> Any:
    """Spawn a lightweight Lua 5.1 UI runtime pre-populated with WoWSim's baseline Blizzard APIs."""
    lua = luagame.ui(**ui_kwargs)
    lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
    lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
    g = lua.globals()
    g.SIM_MOUSE_MODE = bool(mouse_mode)
    g.SIM_LOGGED_IN = False
    g.UIParent._pw = screen_w
    g.UIParent._ph = screen_h
    setup = lua.eval(f"function(...) {_SIM_BASE_LUA} end")
    setup(lua.table())
    return lua


def load_addon_files(lua: Any, rel_paths: Sequence[str], addon_root: Path = DEFAULT_ADDON_ROOT) -> None:
    """Execute addon Lua files using the shared Lua 5.1 bytecode cache."""
    for rel in rel_paths:
        path = addon_root / rel
        fn = _compile_cached(lua, path, rel)
        fn(rel.split("/", 1)[0], lua.table())


# Baseline Blizzard global environment required by production addons on a real .toc boot.
# Stateful world APIs (M2), security traps (M3), and UIBridge (lazy) layer cleanly on top.
_SIM_BASE_LUA = r"""
local SIM_PY = ...

-- WoW Lua 5.1 engine global math/platform/frame-enumeration functions
rad = rad or math.rad
deg = deg or math.deg
sin = sin or function(d) return math.sin(math.rad(d)) end
cos = cos or function(d) return math.cos(math.rad(d)) end
tan = tan or function(d) return math.tan(math.rad(d)) end
asin = asin or function(x) return math.deg(math.asin(x)) end
acos = acos or function(x) return math.deg(math.acos(x)) end
atan = atan or function(x) return math.deg(math.atan(x)) end
atan2 = atan2 or function(y, x) return math.deg(math.atan2(y, x)) end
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
-- WoW Lua 5.1 engine extensions: table.wipe and tostringall
if wipe and not table.wipe then table.wipe = wipe end
if not tostringall then
	local function _ts(n, i, a, ...)
		if i > n then return end
		if i == n then return tostring(a) end
		return tostring(a), _ts(n, i + 1, ...)
	end
	function tostringall(...) return _ts(select("#", ...), 1, ...) end
end

-- Augment frame metatable with Blizzard methods missing from minimal luagame_ui.lua
do
	local mt = getmetatable(UIParent)
	local m = mt and mt.__index
	if type(m) == "table" then
		if not m.RegisterUnitEvent then m.RegisterUnitEvent = m.RegisterEvent end
		if not m.SetTextScale then m.SetTextScale = function(s, sc) s.textScale = tonumber(sc) or 1 end end
		if not m.SetScale then m.SetScale = function(s, v) s.scale = v end end
		if not m.SetIgnoreParentScale then m.SetIgnoreParentScale = function(s, on) s.ignoreParentScale = not not on end end
		if not m.IsIgnoringParentScale then m.IsIgnoringParentScale = function(s) return s.ignoreParentScale == true end end
		if not m.GetTextScale then m.GetTextScale = function(s) return s.textScale or 1 end end
		if not m.SetFormattedText then m.SetFormattedText = function(s, fmt, ...) s:SetText(string.format(fmt, ...)) end end
		if not m.GetNumChildren then m.GetNumChildren = function(s) return #(s.children or {}) end end
		if not m.GetNumRegions then m.GetNumRegions = function(s) return 0 end end
		if not m.HasScript then m.HasScript = function() return true end end
		if not m.SetHitRectInsets then m.SetHitRectInsets = function(s, l, r, t, b) s.hitInsets = { l or 0, r or 0, t or 0, b or 0 } end end
		if not m.GetHitRectInsets then m.GetHitRectInsets = function(s) local h = s.hitInsets return h and h[1] or 0, h and h[2] or 0, h and h[3] or 0, h and h[4] or 0 end end
		if not m.SetTextInsets then m.SetTextInsets = function(s, l, r, t, b) s.textInsets = { l or 0, r or 0, t or 0, b or 0 } end end
		if not m.SetMovable then m.SetMovable = function(s, on) s.movable = on end end
		if not m.SetResizable then m.SetResizable = function(s, on) s.resizable = on end end
		if not m.SetResizeBounds then m.SetResizeBounds = function(s, a, b, c, d) s.resizeBounds = { a, b, c, d } end end
		if not m.SetClampedToScreen then m.SetClampedToScreen = function(s, on) s.clamped = on end end
		if not m.EnableMouseWheel then m.EnableMouseWheel = function(s, on) s.mouseWheel = on end end
		if not m.SetMouseMotionEnabled then m.SetMouseMotionEnabled = function(s, on) s.mouseMotion = on end end
		if not m.SetMouseClickEnabled then m.SetMouseClickEnabled = function(s, on) s.mouseClick = on end end
		if not m.IsMouseEnabled then m.IsMouseEnabled = function(s) return s.mouse == true end end
		if not m.RegisterForDrag then m.RegisterForDrag = function(s, ...) s.dragButtons = { ... } end end
		if not m.DoesClipChildren then m.DoesClipChildren = function(s) return s.clips == true end end
		if not m.GetHorizontalScroll then m.GetHorizontalScroll = function(s) return s.hs or 0 end end
		if not m.SetHorizontalScroll then m.SetHorizontalScroll = function(s, v) s.hs = v end end
		if not m.GetVerticalScrollRange then m.GetVerticalScrollRange = function(s) return s.range or 0 end end
		if not m.GetSize then m.GetSize = function(s) return s:GetWidth(), s:GetHeight() end end
		if not m.GetEffectiveAlpha then m.GetEffectiveAlpha = function(s) return s.alpha or 1 end end
		if not m.GetLineHeight then m.GetLineHeight = function() return 12 end end
		if not m.GetNumLines then m.GetNumLines = function(s) local h = s:GetStringHeight() return h > 0 and math.max(1, math.floor(h / 12 + 0.5)) or 0 end end
		if not m.GetTexture then m.GetTexture = function(s) return s.texture end end
		if not m.GetNumber then m.GetNumber = function(s) return tonumber(s.text) or 0 end end
		if not m.Insert then m.Insert = function(s, t) s:SetText(tostring(s.text or "") .. tostring(t or "")) end end
		if not m.CreateMaskTexture then
			m.CreateMaskTexture = function(s, n, layer, template, sub)
				local t = s:CreateTexture(n, layer, template, sub)
				t.kind = "MaskTexture"
				return t
			end
		end
		if not m.AddMaskTexture then m.AddMaskTexture = function(s, mask) s.masks = s.masks or {} s.masks[#s.masks + 1] = mask end end
		if not m.SetDrawLayer then m.SetDrawLayer = function(s, layer, sub) s.drawLayer, s.drawSubLevel = layer, sub or 0 end end
		if not m.GetDrawLayer then m.GetDrawLayer = function(s) return s.drawLayer or "ARTWORK", s.drawSubLevel or 0 end end
		if not m.SetTextureSliceMargins then m.SetTextureSliceMargins = function(s, l, t, r, b) s.sliceMargins = { l or 0, t or 0, r or 0, b or 0 } end end
		if not m.GetMinMaxValues then m.GetMinMaxValues = function(s) return s.minVal or 0, s.maxVal or 1 end end
		if not m.GetValue then m.GetValue = function(s) return s.value or 0 end end
		if not m.SetMinMaxValues then m.SetMinMaxValues = function(s, lo, hi) s.minVal, s.maxVal = lo, hi end end
		if not m.SetValue then m.SetValue = function(s, v) s.value = v end end
		if not m.SetOrientation then m.SetOrientation = function(s, o) s.orientation = o end end
		if not m.GetOrientation then m.GetOrientation = function(s) return s.orientation or "HORIZONTAL" end end
		if not m.SetStatusBarTexture then
			m.SetStatusBarTexture = function(s, t) s.statusBarTexture = t if type(t) == "string" then s:GetStatusBarTexture():SetTexture(t) end end
		end
		if not m.SetStatusBarColor then
			m.SetStatusBarColor = function(s, r, g, b, a) s.statusBarColor = { r, g, b, a or 1 } end
		end
		if not m.GetFontObject then m.GetFontObject = function(s) return type(s.font) == "string" and _G[s.font] or s.font end end
		if not m.SetFixedFrameLevel then m.SetFixedFrameLevel = function(s, v) s._fixedLevel = not not v end end
		if not m.HasFixedFrameLevel then m.HasFixedFrameLevel = function(s) return s._fixedLevel == true end end
		if not m.SetHyperlinksEnabled then m.SetHyperlinksEnabled = function(s, on) s.hyperlinks = on end end
		if not m.SetFading then m.SetFading = function() end end
		if not m.SetMaxLines then m.SetMaxLines = function(s, n) s.maxLines = n end end
		if not m.Clear then m.Clear = function(s) s._messages = {} end end
		if not m.AddMessage then m.AddMessage = function(s, msg) s._messages = s._messages or {} s._messages[#s._messages + 1] = msg end end
	end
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

-- Core error & diagnostics capture
SIM_LUA_ERRORS = {}
SIM_PROBLEMS = {}
SIM_ADDON_TABLES = {}
SIM_LOADED = {}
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
function issecretvalue() return false end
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
function tContains(tbl, item)
	if type(tbl) ~= "table" then return false end
	for _, v in pairs(tbl) do
		if v == item then return true end
	end
	return false
end
function UnitClassBase(u)
	local _, file = UnitClass(u)
	return file
end
GAMEPAD_FACE_BOTTOM = "PAD1"
GAMEPAD_FACE_RIGHT = "PAD2"
GAMEPAD_FACE_LEFT = "PAD3"
GAMEPAD_FACE_TOP = "PAD4"
NUM_BAG_SLOTS = 4
NUM_BANKBAGSLOTS = 6
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
BACKPACK_CONTAINER = 0
STARTING_BAG_INDEX = 0
ENDING_BAG_INDEX = 4
KEYRING_CONTAINER = -2
INSTANCE_RESET_SUCCESS = "%s has been reset."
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
function UnitPower() return 100 end
function UnitPowerMax() return 100 end
function GetCursorInfo() return end
function GetMoneyString(copper)
	copper = math.floor(tonumber(copper) or 0)
	local g = math.floor(copper / 10000)
	local s = math.floor((copper % 10000) / 100)
	local c = copper % 100
	if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
	if s > 0 then return ("%ds %dc"):format(s, c) end
	return ("%dc"):format(c)
end
function UnitThreatSituation() return nil end
function GetThreatStatusColor() return 1, 1, 1 end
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
PowerBarColor = {
	[0] = { r = 0.0, g = 0.0, b = 1.0 },
	[1] = { r = 1.0, g = 0.0, b = 0.0 },
	[2] = { r = 1.0, g = 0.5, b = 0.25 },
	[3] = { r = 1.0, g = 1.0, b = 0.0 },
	MANA = { r = 0.0, g = 0.0, b = 1.0 },
	RAGE = { r = 1.0, g = 0.0, b = 0.0 },
	FOCUS = { r = 1.0, g = 0.5, b = 0.25 },
	ENERGY = { r = 1.0, g = 1.0, b = 0.0 },
}
function IsFlying() return false end
function IsActiveBattlefieldArena() return false end
function GetAchievementNumCriteria() return 0 end
function CreateAndInitFromMixin(mixin, ...)
	local obj = CreateFromMixins(mixin)
	if obj.Init then obj:Init(...) end
	return obj
end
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
	GetCurrentIconSet = function() return "Generic" end,
	GetIconSet = function() return "Generic" end,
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
function GetBindingAction() return "" end
function GetBindingKey() return nil end
function SetOverrideBindingClick() end
function ClearOverrideBindings() end
function GetCVar(k) return SIM_CVARS[k] end
function SetCVar(k, v) SIM_CVARS[k] = tostring(v) end
function GetCVarBool(k)
	local v = SIM_CVARS[k]
	if v == nil then return nil end
	return v == "1" or v == "true"
end
function PlaySound() return true, 0 end
function PlaySoundFile() return true, -1 end
function StopSound() end
function ReloadUI()
	if SIM_PY and SIM_PY.check_hw_event then SIM_PY.check_hw_event("ReloadUI") end
	SIM_RELOAD_REQUESTED = true
end
function BreakUpLargeNumbers(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local rev = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (rev:gsub("^,", ""))
end
function strsplit(delim, s, pieces)
	local out, start, count = {}, 1, 0
	s = tostring(s or "")
	while true do
		if pieces and count + 1 >= pieces then out[#out + 1] = s:sub(start) break end
		local a, b = s:find(delim, start, true)
		if not a then out[#out + 1] = s:sub(start) break end
		out[#out + 1] = s:sub(start, a - 1)
		start = b + 1
		count = count + 1
	end
	return unpack(out)
end
function strtrim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function strjoin(sep, ...) return table.concat({ ... }, sep) end
function tContains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
function CopyTable(t, shallow, _seen)
	if type(t) ~= "table" then return t end
	if shallow then
		local out = {}
		for k, v in pairs(t) do out[k] = v end
		return out
	end
	_seen = _seen or {}
	if _seen[t] then return _seen[t] end
	local out = {}
	_seen[t] = out
	for k, v in pairs(t) do
		out[k] = type(v) == "table" and CopyTable(v, false, _seen) or v
	end
	return out
end
function Mixin(o, ...)
	for i = 1, select("#", ...) do
		local m = select(i, ...)
		if type(m) == "table" then for k, v in pairs(m) do o[k] = v end end
	end
	return o
end
function CreateFromMixins(...) return Mixin({}, ...) end
function CreateVector2D(x, y)
	local v = { x = tonumber(x) or 0, y = tonumber(y) or 0 }
	function v:GetXY() return self.x, self.y end
	function v:SetXY(nx, ny) self.x, self.y = tonumber(nx) or 0, tonumber(ny) or 0 end
	function v:ScaleBy(s) self.x, self.y = self.x * s, self.y * s end
	function v:Add(o) self.x, self.y = self.x + o.x, self.y + o.y end
	function v:Subtract(o) self.x, self.y = self.x - o.x, self.y - o.y end
	function v:GetLengthSquared() return self.x * self.x + self.y * self.y end
	function v:GetLength() return math.sqrt(self.x * self.x + self.y * self.y) end
	function v:Clone() return CreateVector2D(self.x, self.y) end
	return v
end
ColorMixin = ColorMixin or {}
function ColorMixin:GetRGB() return self.r, self.g, self.b end
function ColorMixin:GetRGBA() return self.r, self.g, self.b, self.a or 1 end
function ColorMixin:GetRGBAsBytes()
	return math.floor(self.r * 255 + 0.5), math.floor(self.g * 255 + 0.5), math.floor(self.b * 255 + 0.5)
end
function ColorMixin:GetRGBAAsBytes()
	return math.floor(self.r * 255 + 0.5), math.floor(self.g * 255 + 0.5), math.floor(self.b * 255 + 0.5), math.floor((self.a or 1) * 255 + 0.5)
end
function ColorMixin:SetRGBA(r, g, b, a) self.r, self.g, self.b, self.a = r, g, b, a or 1 end
function ColorMixin:SetRGB(r, g, b) self.r, self.g, self.b = r, g, b end
function ColorMixin:IsEqualTo(other)
	return other and self.r == other.r and self.g == other.g and self.b == other.b and (self.a or 1) == (other.a or 1)
end
function ColorMixin:GenerateHexColor()
	local r, g, b, a = self:GetRGBAAsBytes()
	return string.format("%02x%02x%02x%02x", a, r, g, b)
end
function ColorMixin:GenerateHexColorMarkup() return "|c" .. self:GenerateHexColor() end
function ColorMixin:WrapTextInColorCode(t)
	return ("|cff%02x%02x%02x%s|r"):format(
		math.floor(self.r * 255 + 0.5), math.floor(self.g * 255 + 0.5), math.floor(self.b * 255 + 0.5), tostring(t or ""))
end
ColorMixin.__index = ColorMixin
function CreateColor(r, g, b, a)
	return setmetatable({ r = r or 1, g = g or 1, b = b or 1, a = a or 1 }, ColorMixin)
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

TOOLTIP_UPDATE_TIME = 0.2
Constants = {
	LegacyConsts = {},
	InventoryConstants = { NumBagSlots = 4 },
}
BACKPACK_CONTAINER = 0
NUM_BAG_SLOTS = 4
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4
AUCTION_DURATION_ONE = "12 Hours"
AUCTION_DURATION_TWO = "24 Hours"
AUCTION_DURATION_THREE = "48 Hours"
ItemLocation = {
	CreateFromBagAndSlot = function(self, bag, slot)
		return {
			bagID = bag,
			slotIndex = slot,
			IsBagAndSlot = function() return true end,
			GetBagAndSlot = function(loc) return loc.bagID, loc.slotIndex end,
			IsValid = function() return true end,
		}
	end,
	CreateEmpty = function()
		return {
			IsBagAndSlot = function() return false end,
			IsValid = function() return false end,
		}
	end,
}
function LoggingCombat(on)
	if on ~= nil then SIM_COMBAT_LOG = not not on end
	return SIM_COMBAT_LOG == true
end
Enum.AddOnRestrictionType = { Combat = 1, Encounter = 2, ChallengeMode = 3, PvPMatch = 4, Map = 5 }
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

-- Core Blizzard Enum & color constants
Enum = Enum or {}
Enum.InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 }
Enum.InputInterfaceStyle = { MouseAndKeyboard = 0, Gamepad = 1 }
Enum.UIMapType = { Cosmic = 0, World = 1, Continent = 2, Zone = 3, Dungeon = 4, Micro = 5, Orphan = 6 }
Enum.FlightPathState = { Current = 0, Reachable = 1, Unreachable = 2 }
Enum.FlightPathFaction = { Neutral = 0, Horde = 1, Alliance = 2 }
Enum.ItemQuality = { Poor = 0, Standard = 1, Good = 2, Rare = 3, Epic = 4, Legendary = 5 }
Enum.ItemClass = { Weapon = 2, Armor = 4 }
Enum.InventoryType = { IndexChestType = 5, IndexWaistType = 6, IndexFingerType = 11, IndexRobeType = 20 }
Enum.AuctionHouseError = { ItemNotFound = 1, NotEnoughMoney = 2 }
Enum.AddOnRestrictionState = { Inactive = 0, Activating = 1, Active = 2 }
Enum.SpellBookSpellBank = { Player = 0 }
Enum.SpellBookItemType = { Spell = 1 }
Enum.PlayerInteractionType = { TradePartner = 1, Merchant = 5, Banker = 8, GuildBanker = 10, MailInfo = 17, Auctioneer = 21 }
Enum.ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 }
Enum.PlayerInteractionType = setmetatable({
	TradePartner = 1, Gossip = 3, QuestGiver = 4, Merchant = 5, TaxiNode = 6,
	Trainer = 7, Banker = 8, GuildBanker = 10, MailInfo = 17, Auctioneer = 21,
}, { __index = function() return 0 end })
Enum.CompressionMethod = { Deflate = 0, Zlib = 1, Gzip = 2 }
Enum.TooltipDataType = {
	Item = 0, Spell = 1, Unit = 2, Corpse = 3, Object = 4, Currency = 5, BattlePet = 6,
	UnitAura = 7, AzeriteEssence = 8, CompanionPet = 9, Mount = 10, Macro = 11, EquipmentSet = 12,
	InstanceLock = 13, PvPBrawl = 14, RecipeRankInfo = 15, Totem = 16, Toy = 17,
}
TooltipDataProcessor = {
	_postCalls = {},
	AddTooltipPostCall = function(dataType, fn)
		TooltipDataProcessor._postCalls[dataType] = TooltipDataProcessor._postCalls[dataType] or {}
		local list = TooltipDataProcessor._postCalls[dataType]
		list[#list + 1] = fn
	end,
}
Enum.TooltipDataLineType = {
	None = 0, SpellName = 1, ItemBinding = 2, RestrictedRaceClass = 3, RestrictedFaction = 4,
	RestrictedSkill = 5, RestrictedPvPMedal = 6, RestrictedReputation = 7, RestrictedSpellKnown = 8,
	RestrictedLevel = 9, EquipSlot = 10, ItemName = 11, SellPrice = 12,
}
local _ENUM_FALLBACK = setmetatable({}, { __index = function() return 0 end })
local _ENUM_SUB_MT = { __index = function() return 0 end }
for _, v in pairs(Enum) do
	if type(v) == "table" and not getmetatable(v) then setmetatable(v, _ENUM_SUB_MT) end
end
setmetatable(Enum, { __index = function() return _ENUM_FALLBACK end })

NORMAL_FONT_COLOR = CreateColor(1.0, 0.82, 0.0, 1)
HIGHLIGHT_FONT_COLOR = CreateColor(1.0, 1.0, 1.0, 1)
GRAY_FONT_COLOR = CreateColor(0.5, 0.5, 0.5, 1)
DISABLED_FONT_COLOR = CreateColor(0.5, 0.5, 0.5, 1)
GREEN_FONT_COLOR = CreateColor(0.1, 1.0, 0.1, 1)
RED_FONT_COLOR = CreateColor(1.0, 0.125, 0.125, 1)
YELLOW_FONT_COLOR = CreateColor(1.0, 1.0, 0.0, 1)
ITEM_QUALITY_COLORS = {
	[0] = { r = 0.62, g = 0.62, b = 0.62, hex = "|cff9d9d9d" },
	[1] = { r = 1.00, g = 1.00, b = 1.00, hex = "|cffffffff" },
	[2] = { r = 0.12, g = 1.00, b = 0.00, hex = "|cff1eff00" },
	[3] = { r = 0.00, g = 0.44, b = 0.87, hex = "|cff0070dd" },
	[4] = { r = 0.64, g = 0.21, b = 0.93, hex = "|cffa335ee" },
	[5] = { r = 1.00, g = 0.50, b = 0.00, hex = "|cffff8000" },
}
RAID_CLASS_COLORS = setmetatable({
	WARRIOR = { r = 0.78, g = 0.61, b = 0.43, colorStr = "ffc79c6e" },
	DRUID   = { r = 1.00, g = 0.49, b = 0.04, colorStr = "ffff7d0a" },
	MAGE    = { r = 0.41, g = 0.80, b = 0.94, colorStr = "ff69ccf0" },
	PRIEST  = { r = 1.00, g = 1.00, b = 1.00, colorStr = "ffffffff" },
	ROGUE   = { r = 1.00, g = 0.96, b = 0.41, colorStr = "fffff569" },
	HUNTER  = { r = 0.67, g = 0.83, b = 0.45, colorStr = "ffabd473" },
	SHAMAN  = { r = 0.00, g = 0.44, b = 0.87, colorStr = "ff0070de" },
	WARLOCK = { r = 0.58, g = 0.51, b = 0.79, colorStr = "ff9482c9" },
	PALADIN = { r = 0.96, g = 0.55, b = 0.73, colorStr = "fff58cba" },
}, { __index = function() return { r = 1, g = 1, b = 1, colorStr = "ffffffff" } end })

SOUNDKIT = setmetatable({
	IG_MAINMENU_OPEN = 850, IG_MAINMENU_CLOSE = 851, IG_MAINMENU_OPTION_CHECKBOX_ON = 856,
	IG_CHARACTER_INFO_TAB = 841, UI_BNET_TOAST = 18019,
}, { __index = function() return 0 end })

-- C_AddOns (real LoD loader wired into Python WoWSim)
C_AddOns = {
	LoadAddOn = function(name)
		if SIM_PY and SIM_PY.load_addon then return SIM_PY.load_addon(tostring(name)) end
		return false, "MISSING"
	end,
	IsAddOnLoaded = function(name)
		local loaded = SIM_LOADED[tostring(name)] == true
		return loaded, loaded
	end,
	DoesAddOnExist = function(name)
		if SIM_PY and SIM_PY.addon_exists then return SIM_PY.addon_exists(tostring(name)) end
		return false
	end,
	GetAddOnEnableState = function(name)
		if SIM_PY and SIM_PY.addon_exists and SIM_PY.addon_exists(tostring(name)) then return 2 end
		return 0
	end,
	GetAddOnMetadata = function(name, field)
		if SIM_PY and SIM_PY.addon_metadata then return SIM_PY.addon_metadata(tostring(name), tostring(field)) end
		return nil
	end,
	GetNumAddOns = function()
		if SIM_PY and SIM_PY.num_addons then return SIM_PY.num_addons() end
		return 0
	end,
	GetAddOnInfo = function(idx)
		if SIM_PY and SIM_PY.addon_info then return SIM_PY.addon_info(idx) end
		return nil
	end,
	IsAddOnLoadOnDemand = function(name)
		if SIM_PY and SIM_PY.addon_is_lod then return SIM_PY.addon_is_lod(tostring(name)) end
		return false
	end,
}
LoadAddOn = C_AddOns.LoadAddOn
IsAddOnLoaded = C_AddOns.IsAddOnLoaded
GetAddOnMetadata = C_AddOns.GetAddOnMetadata
GetNumAddOns = C_AddOns.GetNumAddOns
GetAddOnInfo = C_AddOns.GetAddOnInfo

-- Blizzard frame & UI infrastructure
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

C_CVar = {
	GetCVar = GetCVar,
	SetCVar = SetCVar,
	SetTempCVar = SetCVar,
	GetCVarBool = GetCVarBool,
}
C_Sound = {
	PlaySound = PlaySound,
	PlaySoundFile = PlaySoundFile,
	StopSound = StopSound,
	IsPlaying = function() return false end,
}
C_InputInterfaceStyle = {
	GetCurrentStyle = function() return SIM_MOUSE_MODE and 0 or 1 end,
	GetCurrentInputInterfaceStyle = function() return SIM_MOUSE_MODE and 0 or 1 end,
}
InputUtil = { IsGamepadUIEnabled = function() return not SIM_MOUSE_MODE end }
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
		if SIM_PY and SIM_PY.get_atlas_info then return SIM_PY.get_atlas_info(tostring(name)) end
		return { width = 32, height = 32, file = 0, leftTexCoord = 0, rightTexCoord = 1, topTexCoord = 0, bottomTexCoord = 1 }
	end,
}

-- Standard Blizzard global frames & fonts
for _, n in ipairs({
	"WorldFrame", "Minimap", "MinimapCluster", "ChatFrame1", "ChatFrame1EditBox",
	"GameTooltip", "ItemRefTooltip", "ContainerFrameCombinedBags", "CharacterFrame", "PaperDollFrame", "TalkingHeadFrame", "ColorPickerFrame", "GlobalFXDialogModelScene",
	"AuctionHouseFrame", "AuctionFrame", "MerchantFrame", "MailFrame", "SettingsPanel",
	"WorldMapFrame", "EditModeManagerFrame", "SmartNavigation", "PlayerFrame", "TargetFrame",
	"MainMenuBar", "GameMenuFrame", "GossipFrame", "QuestFrame", "SpellBookFrame",
	"ObjectiveTrackerFrame", "CompactRaidFrameManager", "UIErrorsFrame", "StaticPopup1",
}) do
	if not _G[n] then
		local f = CreateFrame("Frame", n, UIParent)
		if n == "AuctionHouseFrame" or n == "AuctionFrame" or n == "MerchantFrame"
			or n == "MailFrame" or n == "SettingsPanel" or n == "WorldMapFrame"
			or n == "GameMenuFrame" or n == "GossipFrame" or n == "QuestFrame"
			or n == "GameTooltip" or n == "ItemRefTooltip" or n == "StaticPopup1" then
			f:Hide()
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
		SelectButton = function() end,
		GetSelectedButton = function() return nil end,
		UpdateNavigation = function() end,
		IsUIFocused = function(self) return self.isUIFocused == true end,
	},
}

-- PanelTemplates, Settings, EventRegistry, MenuUtil, SlashCmdList
function PanelTemplates_SetNumTabs(frame, numTabs)
	frame.numTabs = numTabs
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
SlashCmdList, hash_SlashCmdList = {}, {}
DropdownButtonMixin = { Event = { OnUpdate = "OnUpdate" } }
MinimalSliderWithSteppersMixin = {
	Event = { OnValueChanged = "OnValueChanged" },
	Label = { Left = 1, Right = 2, Top = 3, Min = 4, Max = 5 },
}
function CreateAnchor(point, rel, relPoint, x, y)
	return { point = point, rel = rel, relPoint = relPoint, x = x or 0, y = y or 0 }
end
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
function CreateSettingsListSectionHeaderInitializer(name, tooltip)
	return { name = name, tooltip = tooltip, kind = "SectionHeader" }
end
function CreateSettingsButtonInitializer(name, buttonText, onClick, tooltip, addSearchTags)
	return { name = name, buttonText = buttonText, onClick = onClick, tooltip = tooltip, addSearchTags = addSearchTags, kind = "Button" }
end
Settings = {
	VarType = { Boolean = "boolean", String = "string", Number = "number" },
	Default = { True = true, False = false },
	CommitFlag = { None = 0, ClientRestart = 1, ForceRestart = 2, GxRestart = 4, UpdateWindow = 8, SaveBindings = 16, Revertable = 32, Apply = 64, UIReload = 128 },
	RegisterCanvasLayoutCategory = function(frame, name)
		local layout = { _inits = {}, AddInitializer = function(self, init) self._inits[#self._inits + 1] = init end }
		return { frame = frame, name = name, ID = name, _layout = layout }, layout
	end,
	RegisterVerticalLayoutCategory = function(name)
		local layout = { _inits = {}, AddInitializer = function(self, init) self._inits[#self._inits + 1] = init end }
		return { name = name, ID = name, _layout = layout }, layout
	end,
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
		return s
	end,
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
		return { minValue = lo, maxValue = hi, steps = step, SetLabelFormatter = function() end }
	end,
	RegisterAddOnCategory = function() end,
	OpenToCategory = function() end,
}
MenuUtil = {
	CreateContextMenu = function(_, gen)
		local root = {
			CreateTitle = function() return {} end,
			CreateButton = function() return {} end,
			CreateDivider = function() return {} end,
			CreateCheckbox = function() return {} end,
			CreateRadio = function() return {} end,
		}
		if type(gen) == "function" then gen(nil, root) end
	end,
}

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
function UnitPower(u) return 5400 end
function UnitPowerMax(u) return 5400 end
function UnitXP(u) return 0 end
function UnitXPMax(u) return 1 end
function UnitIsDeadOrGhost(u) return false end
function UnitIsDead(u) return false end
function UnitIsGhost(u) return false end
function UnitAffectingCombat(u) return LOCKDOWN == true end
function UnitExists(u) return u == "player" end
function UnitIsPlayer(u) return u == "player" end
function UnitIsUnit(a, b) return a == b end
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
C_Mail = {
	IsCommandPending = function() return false end,
	CanCheckInbox = function() return true, 0 end,
	IsCODEnabled = function() return true end,
	HasInboxMoney = function() return false end,
}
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
function GetShapeshiftForm() return 0 end
function GetNumShapeshiftForms() return 0 end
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
function GetChannelList() return end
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
C_Container = {
	GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
	GetContainerNumFreeSlots = function(b) return b == 0 and 16 or 0, 0 end,
	GetContainerItemInfo = function() return nil end,
	GetContainerItemID = function() return nil end,
	GetContainerItemLink = function() return nil end,
	PickupContainerItem = function() end,
	UseContainerItem = function() end,
	SplitContainerItem = function() end,
	GetBagName = function(b) return b == 0 and "Backpack" or nil end,
	ContainerIDToInventoryID = function(b) return 19 + b end,
}
C_Item = {
	GetItemInfo = GetItemInfo,
	GetItemInfoInstant = GetItemInfoInstant,
	GetItemCount = GetItemCount,
	GetItemIconByID = function() return 134400 end,
	GetItemNameByID = function() return nil end,
	GetItemQualityByID = function() return 1 end,
	DoesItemExistByID = function() return true end,
	IsItemDataCachedByID = function() return false end,
	RequestLoadItemDataByID = function() end,
	IsUsableItem = function() return false, false end,
	IsEquippableItem = function() return false end,
}
C_Spell = {
	GetSpellInfo = function() return nil end,
	GetSpellName = function() return nil end,
	GetSpellTexture = function() return 134400 end,
	GetSpellCooldown = function() return { startTime = 0, duration = 0, isEnabled = true } end,
	DoesSpellExist = function() return false end,
	IsSpellDataCached = function() return true end,
	RequestLoadSpellData = function() end,
}
C_SpellBook = {
	GetNumSpellBookSkillLines = function() return 0 end,
	GetSpellBookSkillLineInfo = function() return nil end,
	GetSpellBookItemInfo = function() return nil end,
	GetSpellBookItemName = function() return nil end,
	IsSpellKnown = function() return false end,
}
C_QuestLog = {
	GetNumQuestLogEntries = function() return 0, 0 end,
	GetInfo = function() return nil end,
	GetQuestObjectives = function() return {} end,
	IsQuestFlaggedCompleted = function() return false end,
	IsOnQuest = function() return false end,
	GetTitleForQuestID = function() return nil end,
	GetAllCompletedQuestIDs = function() return {} end,
	GetSelectedQuest = function() return 0 end,
	GetLogIndexForQuestID = function() return nil end,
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
	PlaceBid = function() end,
	CancelAuction = function() end,
	GetNumOwnedAuctions = function() return 0 end,
	GetOwnedAuctionInfo = function() return nil end,
	QueryOwnedAuctions = function() end,
	SendBrowseQuery = function() end,
	GetBrowseResults = function() return {} end,
	HasFullBrowseResults = function() return true end,
	SendSearchQuery = function() end,
	GetNumItemSearchResults = function() return 0 end,
	GetItemSearchResultInfo = function() return nil end,
	GetNumCommoditySearchResults = function() return 0 end,
	GetCommoditySearchResultInfo = function() return nil end,
	GetItemKeyInfo = function() return nil end,
	MakeItemKey = function(id, lvl, suf, sp) return { itemID = id, itemLevel = lvl or 0, itemSuffix = suf or 0, battlePetSpeciesID = sp or 0 } end,
	CalculateItemDeposit = function() return 100 end,
	CalculateCommodityDeposit = function() return 100 end,
	IsThrottledMessageSystemReady = function() return true end,
	CanCancelAuction = function() return true end,
}
C_CurrencyInfo = {
	GetCurrencyListSize = function() return 0 end,
	GetCurrencyListInfo = function() return nil end,
	GetCurrencyInfo = function() return nil end,
	GetCoinTextureString = GetCoinTextureString,
}
C_TooltipInfo = {
	GetHyperlink = function() return nil end,
	GetItemByID = function() return nil end,
	GetBagItem = function() return nil end,
	GetInventoryItem = function() return nil end,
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
do
	local _origFC = FrameCreated
	FrameCreated = function(f, template)
		if _origFC then _origFC(f, template) end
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
C_UnitAuras = {
	GetBuffDataByIndex = function() return nil end,
	GetDebuffDataByIndex = function() return nil end,
	GetAuraDataByIndex = function() return nil end,
	GetPlayerAuraBySpellID = function() return nil end,
}
C_ChatInfo = {
	RegisterAddonMessagePrefix = function() return true end,
	SendAddonMessage = function() return true end,
}
C_Reputation = {
	GetNumFactions = function() return 0 end,
	GetFactionDataByIndex = function() return nil end,
}
C_TradeSkillUI = {
	IsTradeSkillReady = function() return false end,
	GetAllRecipeIDs = function() return {} end,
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
C_PlayerInfo = { CanUseItem = function() return true end }
C_CreatureInfo = {
	GetCreatureTypeInfo = function() return nil end,
	GetClassInfo = function() return nil end,
}
C_Secrets = { HasSecretRestrictions = function() return false end }
C_NamePlate = { GetNamePlateForUnit = function() return nil end }
C_NamePlateManager = { IsNamePlateUnitBehindCamera = function() return false end }
FACTION_HORDE, FACTION_ALLIANCE = "Horde", "Alliance"
FACTION_STANDING_LABEL4, FACTION_STANDING_LABEL5, FACTION_STANDING_LABEL6 = "Neutral", "Friendly", "Honored"
FACTION_STANDING_LABEL7, FACTION_STANDING_LABEL8 = "Revered", "Exalted"

-- Augment CreateFrame to attach Blizzard XML template children (GamepadBaseDialogTemplate, ButtonFrameTemplate, etc.)
do
	local origCF = CreateFrame
	function CreateFrame(kind, name, parent, template)
		local f = origCF(kind, name, parent, template)
		-- Real WoW Frames do not pre-populate .text (luagame_ui sets text="" on every region)
		if kind ~= "FontString" and kind ~= "EditBox" then
			f.text = nil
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
			if template:find("GamepadBaseDialogTemplate", 1, true) then
				local fg = origCF("Frame", nil, f)
				fg:SetAllPoints(f)
				fg:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1))
				fg.GlowTexture = fg:CreateTexture(nil, "BACKGROUND")
				fg:Hide()
				f.FrameGlow = fg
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

-- Real Forever 1.60.1 SharedXML math/color/pool/binding/system helpers
if not Clamp then
	function Clamp(v, lo, hi)
		if v > hi then return hi elseif v < lo then return lo end
		return v
	end
end
if not Saturate then function Saturate(v) return Clamp(v, 0, 1) end end
if not Lerp then function Lerp(a, b, t) return (1 - t) * a + t * b end end
if not Round then function Round(v) return v < 0 and math.ceil(v - 0.5) or math.floor(v + 0.5) end end
CreateFontFamily = CreateFontFamily or function(name, members) return CreateFont(name) end
BAG_ITEM_QUALITY_COLORS = BAG_ITEM_QUALITY_COLORS or {
	[0] = CreateColor(0.62, 0.62, 0.62, 1),
	[1] = CreateColor(1.00, 1.00, 1.00, 1),
	[2] = CreateColor(0.12, 1.00, 0.00, 1),
	[3] = CreateColor(0.00, 0.44, 0.87, 1),
	[4] = CreateColor(0.64, 0.21, 0.93, 1),
	[5] = CreateColor(1.00, 0.50, 0.00, 1),
	[6] = CreateColor(0.90, 0.80, 0.50, 1),
	[7] = CreateColor(0.00, 0.80, 1.00, 1),
}
ITEM_QUALITY_COLORS = ITEM_QUALITY_COLORS or {
	[0] = { r = 0.62, g = 0.62, b = 0.62, hex = "|cff9d9d9d", color = BAG_ITEM_QUALITY_COLORS[0] },
	[1] = { r = 1.00, g = 1.00, b = 1.00, hex = "|cffffffff", color = BAG_ITEM_QUALITY_COLORS[1] },
	[2] = { r = 0.12, g = 1.00, b = 0.00, hex = "|cff1eff00", color = BAG_ITEM_QUALITY_COLORS[2] },
	[3] = { r = 0.00, g = 0.44, b = 0.87, hex = "|cff0070dd", color = BAG_ITEM_QUALITY_COLORS[3] },
	[4] = { r = 0.64, g = 0.21, b = 0.93, hex = "|cffa335ee", color = BAG_ITEM_QUALITY_COLORS[4] },
	[5] = { r = 1.00, g = 0.50, b = 0.00, hex = "|cffff8000", color = BAG_ITEM_QUALITY_COLORS[5] },
	[6] = { r = 0.90, g = 0.80, b = 0.50, hex = "|cffe6cc80", color = BAG_ITEM_QUALITY_COLORS[6] },
	[7] = { r = 0.00, g = 0.80, b = 1.00, hex = "|cff00ccff", color = BAG_ITEM_QUALITY_COLORS[7] },
}
PLAYER_FACTION_COLORS = PLAYER_FACTION_COLORS or {
	[0] = CreateColor(0.90, 0.05, 0.07, 1),
	[1] = CreateColor(0.29, 0.33, 0.91, 1),
}
if not CreateFramePool then
	function CreateFramePool(frameType, parent, template, resetterFunc)
		local pool = { activeObjects = {}, inactiveObjects = {}, numActiveObjects = 0 }
		function pool:Acquire()
			local obj = table.remove(self.inactiveObjects)
			local isNew = false
			if not obj then
				obj = CreateFrame(frameType or "Frame", nil, parent, template)
				isNew = true
			end
			self.activeObjects[obj] = true
			self.numActiveObjects = self.numActiveObjects + 1
			return obj, isNew
		end
		function pool:Release(obj)
			if self.activeObjects[obj] then
				self.activeObjects[obj] = nil
				self.numActiveObjects = math.max(0, self.numActiveObjects - 1)
				if resetterFunc then resetterFunc(self, obj) else obj:Hide(); obj:ClearAllPoints() end
				self.inactiveObjects[#self.inactiveObjects + 1] = obj
			end
		end
		function pool:ReleaseAll()
			local toRelease = {}
			for obj in pairs(self.activeObjects) do toRelease[#toRelease + 1] = obj end
			for _, obj in ipairs(toRelease) do self:Release(obj) end
		end
		function pool:EnumerateActive() return pairs(self.activeObjects) end
		function pool:GetNumActive() return self.numActiveObjects end
		return pool
	end
end
if not CreateTexturePool then
	function CreateTexturePool(parent, layer, subLevel, template, resetterFunc)
		local pool = { activeObjects = {}, inactiveObjects = {}, numActiveObjects = 0 }
		function pool:Acquire()
			local obj = table.remove(self.inactiveObjects)
			local isNew = false
			if not obj then obj = parent:CreateTexture(nil, layer, template, subLevel); isNew = true end
			self.activeObjects[obj] = true
			self.numActiveObjects = self.numActiveObjects + 1
			return obj, isNew
		end
		function pool:Release(obj)
			if self.activeObjects[obj] then
				self.activeObjects[obj] = nil
				self.numActiveObjects = math.max(0, self.numActiveObjects - 1)
				if resetterFunc then resetterFunc(self, obj) else obj:Hide(); obj:ClearAllPoints() end
				self.inactiveObjects[#self.inactiveObjects + 1] = obj
			end
		end
		function pool:ReleaseAll()
			for obj in pairs(self.activeObjects) do self:Release(obj) end
		end
		function pool:EnumerateActive() return pairs(self.activeObjects) end
		return pool
	end
end
if not CreateFontStringPool then
	function CreateFontStringPool(parent, layer, subLevel, template, resetterFunc)
		local pool = { activeObjects = {}, inactiveObjects = {}, numActiveObjects = 0 }
		function pool:Acquire()
			local obj = table.remove(self.inactiveObjects)
			local isNew = false
			if not obj then obj = parent:CreateFontString(nil, layer, template, subLevel); isNew = true end
			self.activeObjects[obj] = true
			self.numActiveObjects = self.numActiveObjects + 1
			return obj, isNew
		end
		function pool:Release(obj)
			if self.activeObjects[obj] then
				self.activeObjects[obj] = nil
				self.numActiveObjects = math.max(0, self.numActiveObjects - 1)
				if resetterFunc then resetterFunc(self, obj) else obj:Hide(); obj:ClearAllPoints() end
				self.inactiveObjects[#self.inactiveObjects + 1] = obj
			end
		end
		function pool:ReleaseAll()
			for obj in pairs(self.activeObjects) do self:Release(obj) end
		end
		function pool:EnumerateActive() return pairs(self.activeObjects) end
		return pool
	end
end
GetBindingText = GetBindingText or function(key) return tostring(key or "") end
GetBindingName = GetBindingName or function(cmd) return tostring(cmd or "") end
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
GetCVarBitfield = GetCVarBitfield or function() return false end
SetCVarBitfield = SetCVarBitfield or function() return true end
C_CVar = C_CVar or {}
if not C_CVar.GetCVarInfo then
	function C_CVar.GetCVarInfo(k)
		local v = GetCVar and GetCVar(k) or nil
		return v, v, false, false, false, false, false
	end
end
if not C_CVar.GetCVarBitfield then C_CVar.GetCVarBitfield = GetCVarBitfield end
if not C_CVar.SetCVarBitfield then C_CVar.SetCVarBitfield = SetCVarBitfield end
if C_AddOns and not C_AddOns.IsAddOnLoadable then
	function C_AddOns.IsAddOnLoadable(name)
		local loaded = C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name)
		return loaded or (SIM_PY and SIM_PY.has_addon and SIM_PY.has_addon(tostring(name)) == true) or false
	end
end
if C_AddOns and not C_AddOns.DisableAddOn then function C_AddOns.DisableAddOn() end end
if C_AddOns and not C_AddOns.EnableAddOn then function C_AddOns.EnableAddOn() end end
DisableAddOn = DisableAddOn or (C_AddOns and C_AddOns.DisableAddOn) or function() end
EnableAddOn = EnableAddOn or (C_AddOns and C_AddOns.EnableAddOn) or function() end
GetCurrentBindingSet = GetCurrentBindingSet or function() return 1 end
SaveBindings = SaveBindings or function() end
GetNumTalentGroups = GetNumTalentGroups or function() return 1 end
GetActiveTalentGroup = GetActiveTalentGroup or function() return 1 end
INVSLOT_AMMO = INVSLOT_AMMO or 0
INVSLOT_HEAD = INVSLOT_HEAD or 1
INVSLOT_NECK = INVSLOT_NECK or 2
INVSLOT_SHOULDER = INVSLOT_SHOULDER or 3
INVSLOT_BODY = INVSLOT_BODY or 4
INVSLOT_CHEST = INVSLOT_CHEST or 5
INVSLOT_WAIST = INVSLOT_WAIST or 6
INVSLOT_LEGS = INVSLOT_LEGS or 7
INVSLOT_FEET = INVSLOT_FEET or 8
INVSLOT_WRIST = INVSLOT_WRIST or 9
INVSLOT_HAND = INVSLOT_HAND or 10
INVSLOT_FINGER1 = INVSLOT_FINGER1 or 11
INVSLOT_FINGER2 = INVSLOT_FINGER2 or 12
INVSLOT_TRINKET1 = INVSLOT_TRINKET1 or 13
INVSLOT_TRINKET2 = INVSLOT_TRINKET2 or 14
INVSLOT_BACK = INVSLOT_BACK or 15
INVSLOT_MAINHAND = INVSLOT_MAINHAND or 16
INVSLOT_OFFHAND = INVSLOT_OFFHAND or 17
INVSLOT_RANGED = INVSLOT_RANGED or 18
INVSLOT_TABARD = INVSLOT_TABARD or 19
INVSLOT_FIRST_EQUIPPED = INVSLOT_FIRST_EQUIPPED or 1
INVSLOT_LAST_EQUIPPED = INVSLOT_LAST_EQUIPPED or 19
ITEM_PET_KNOWN = ITEM_PET_KNOWN or "Collected (%d/%d)"
FACTION_BAR_COLORS = FACTION_BAR_COLORS or {
	[1] = { r = 0.8, g = 0.3, b = 0.22 },
	[2] = { r = 0.8, g = 0.3, b = 0.22 },
	[3] = { r = 0.75, g = 0.27, b = 0.0 },
	[4] = { r = 0.9, g = 0.7, b = 0.0 },
	[5] = { r = 0.0, g = 0.6, b = 0.1 },
	[6] = { r = 0.0, g = 0.6, b = 0.1 },
	[7] = { r = 0.0, g = 0.6, b = 0.1 },
	[8] = { r = 0.0, g = 0.6, b = 0.1 },
}
PowerBarColor = PowerBarColor or {
	MANA = { r = 0.0, g = 0.0, b = 1.0 },
	RAGE = { r = 1.0, g = 0.0, b = 0.0 },
	FOCUS = { r = 1.0, g = 0.5, b = 0.25 },
	ENERGY = { r = 1.0, g = 1.0, b = 0.0 },
	[0] = { r = 0.0, g = 0.0, b = 1.0 },
	[1] = { r = 1.0, g = 0.0, b = 0.0 },
	[2] = { r = 1.0, g = 0.5, b = 0.25 },
	[3] = { r = 1.0, g = 1.0, b = 0.0 },
}
GetThreatStatusColor = GetThreatStatusColor or function(status)
	if status == 3 then return 1.0, 0.0, 0.0
	elseif status == 2 then return 1.0, 0.6, 0.0
	elseif status == 1 then return 1.0, 1.0, 0.47 end
	return 0.69, 0.69, 0.69
end
Constants = Constants or {}
rawset(Constants, "MacroConsts", { MAX_ACCOUNT_MACROS = 120, MAX_CHARACTER_MACROS = 30 })
rawset(Constants, "ChatFrameConstants", { MaxChatWindows = 10, DefaultChatWindowIndex = 1 })
rawset(Constants, "CurrencyConsts", { CURRENCY_ID_GOLD = 0 })
rawset(Constants, "LegacyConsts", {
	LEGACY_REWARD_TRACK_FACTION_ID = 2802,
	LEGACY_POINTS_TRAIT_CURRENCY_ID = 4225,
	LEGACY_TREE_PROFESSIONS_ID = 1187,
	LEGACY_TREE_ADVENTURE_ID = 1188,
	LEGACY_TREE_PROGRESSION_ID = 1189,
	LEGACY_TREE_ADVENTURE_TALENTED_NODE_ID = 110298,
})
C_CurveUtil = C_CurveUtil or {}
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
ITEM_LEVEL = ITEM_LEVEL or "Item Level %d"
ITEM_MIN_LEVEL = ITEM_MIN_LEVEL or "Requires Level %d"
TOOLTIP_UNIT_LEVEL = TOOLTIP_UNIT_LEVEL or "Level %s"
TOOLTIP_UNIT_LEVEL_CLASS = TOOLTIP_UNIT_LEVEL_CLASS or "Level %s %s"
TOOLTIP_UNIT_LEVEL_RACE_CLASS = TOOLTIP_UNIT_LEVEL_RACE_CLASS or "Level %s %s %s"
MOUSE_LABEL = MOUSE_LABEL or "Mouse"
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
C_CombatLog = C_CombatLog or {
	GetCurrentEventInfo = function() return nil end,
	DoesObjectMatchFilter = function() return false end,
}
C_PetBattles = C_PetBattles or { IsInBattle = function() return false end }
C_StorePublic = C_StorePublic or { IsEnabled = function() return false end, IsDisabledByParentalControls = function() return false end }
C_PaperDollInfo = C_PaperDollInfo or {
	GetMinItemLevel = function() return 0 end,
	GetInspectItemLevel = function() return 0 end,
	OffhandHasShield = function() return false end,
}
C_ClassColor = C_ClassColor or {
	GetClassColor = function(className)
		local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[className]
		if c then return CreateColor(c.r, c.g, c.b, 1) end
		return CreateColor(1, 1, 1, 1)
	end,
}
C_PartyInfo = C_PartyInfo or {
	GetLootMethod = function() return 0, nil, nil end,
	IsPartyWalkIn = function() return false end,
}
C_PvP = C_PvP or {
	IsWarModeDesired = function() return false end,
	IsWarModeFeatureEnabled = function() return false end,
	IsBattleground = function() return false end,
	IsArena = function() return false end,
	GetZonePVPInfo = function() return "friendly", false, nil end,
}
C_StringUtil = C_StringUtil or {
	TruncateWhenZero = function(v) return (v == 0 or v == nil) and "" or tostring(v) end,
}
AuraUtil = AuraUtil or {
	ForEachAura = function() end,
	FindAuraByName = function() return nil end,
	FindAura = function() return nil end,
	ShouldSkipAuraUpdate = function() return false end,
}
LEVEL_GAINED = LEVEL_GAINED or "Level %d"
C_ColorUtil = C_ColorUtil or {
	WrapTextInColor = function(t, c) return c and c.WrapTextInColorCode and c:WrapTextInColorCode(t) or tostring(t or "") end,
	WrapTextInColorCode = function(t, hex) return "|c" .. tostring(hex or "ffffffff") .. tostring(t or "") .. "|r" end,
}
C_EquipmentSet = C_EquipmentSet or {
	GetEquipmentSetIDs = function() return {} end,
	GetNumEquipmentSets = function() return 0 end,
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
ChatFrameUtil = ChatFrameUtil or {
	ForEachChatWindow = function(cb) if ChatFrame1 and cb then cb(ChatFrame1) end end,
	GetActiveWindow = function() return ChatFrame1EditBox end,
	AddMessageEventFilter = function() end,
	RemoveMessageEventFilter = function() end,
	GetMessageEventFilters = function() return {} end,
}
MapUtil = MapUtil or {
	GetDisplayableMapForPlayer = function() return C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") or 1454 end,
	GetMapParentInfo = function() return nil end,
}
if C_Spell and not C_Spell.GetSpellDescription then
	function C_Spell.GetSpellDescription() return "" end
end
MoneyFrame_SetType = MoneyFrame_SetType or function() end
FrameUtil = FrameUtil or {
	RegisterFrameForEvents = function(f, evs)
		if f and evs then for _, e in ipairs(evs) do f:RegisterEvent(e) end end
	end,
	UnregisterFrameForEvents = function(f, evs)
		if f and evs then for _, e in ipairs(evs) do f:UnregisterEvent(e) end end
	end,
	RegisterFrameForUnitEvents = function(f, evs, ...)
		if f and evs then for _, e in ipairs(evs) do f:RegisterUnitEvent(e, ...) end end
	end,
}
CurveConstants = CurveConstants or {
	ZeroToOne = 0,
	ScaleTo100 = 1,
}
SecondsFormatter = SecondsFormatter or {
	Abbreviation = { None = 0, Truncate = 1, OneLetter = 2 },
	Interval = { Seconds = 1, Minutes = 2, Hours = 3, Days = 4 },
}
SecondsFormatterMixin = SecondsFormatterMixin or {
	Init = function(self) end,
	SetStripIntervalWhitespace = function(self, on) self._stripWs = not not on end,
	SetMinInterval = function(self, v) self._minInterval = v end,
	SetDesiredUnitCount = function(self, n) self._unitCount = n end,
	Format = function(self, secs) return tostring(math.floor(tonumber(secs) or 0)) .. "s" end,
}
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
GetShapeshiftFormID = GetShapeshiftFormID or function() return nil end
GetShapeshiftForm = GetShapeshiftForm or function() return 0 end
GetNumShapeshiftForms = GetNumShapeshiftForms or function() return 0 end
GetMacroIndexByName = GetMacroIndexByName or function() return 0 end
GetNumMacros = GetNumMacros or function() return 0, 0 end
C_NamePlate = C_NamePlate or {}
if not C_NamePlate.GetNamePlates then function C_NamePlate.GetNamePlates() return {} end end
if not C_NamePlate.GetNamePlateForUnit then function C_NamePlate.GetNamePlateForUnit() return nil end end
C_FriendList = C_FriendList or {}
if not C_FriendList.GetNumFriends then function C_FriendList.GetNumFriends() return 0 end end
if not C_FriendList.GetNumOnlineFriends then function C_FriendList.GetNumOnlineFriends() return 0 end end
if not C_FriendList.GetFriendInfoByIndex then function C_FriendList.GetFriendInfoByIndex() return nil end end
if not C_FriendList.GetNumIgnores then function C_FriendList.GetNumIgnores() return 0 end end
EventUtil = EventUtil or {
	ContinueOnAddOnLoaded = function(name, cb)
		if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name) then
			if type(cb) == "function" then cb() end
		end
	end,
	ContinueOnPlayerLogin = function(cb)
		if IsLoggedIn and IsLoggedIn() and type(cb) == "function" then cb() end
	end,
}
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
        enable_security: bool = True,
        enforce_hardware_events: bool = True,
        world: Optional[WorldState] = None,
        link: Optional[LinkBridge] = None,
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
        self._include_user_modules = bool(include_user_modules)
        self.in_hardware_event: bool = False

        self.all_specs: Dict[str, AddonSpec] = discover_all_addons(self.addon_root)
        if addons is None:
            self.boot_specs: Dict[str, AddonSpec] = discover_companion_addons(
                self.addon_root, include_walk=include_walk, include_lod=include_lod_at_boot
            )
        else:
            self.boot_specs = {n: self.all_specs[n] for n in addons}
        self.boot_order: List[str] = resolve_load_order(self.boot_specs)

        # In-memory SavedVariables files: addon_name -> Lua source string (account + per-char)
        self.sv_account: Dict[str, str] = dict(saved_vars or {})
        self.sv_char: Dict[str, str] = {}
        self.sv_const_counts: Dict[str, int] = {}

        self.lua: Any = None
        self.loaded_addons: List[str] = []
        self._loaded_set: set[str] = set()
        self._xml_templates: Dict[str, Any] = {}
        self.last_boot: Optional[BootReport] = None
        self.reload_count: int = 0

        # Authoritative game world, PC <-> Game link bridge, security sentinel & lazy UI renderer
        self.world: WorldState = world if world is not None else WorldState(player_name=character, realm=realm)
        self.link: LinkBridge = link if link is not None else LinkBridge()
        self.security: Optional[SecurityEnforcer] = (
            SecurityEnforcer(enforce_hardware_events=enforce_hardware_events) if enable_security else None
        )
        self._bridge: Any = None
        self._compositor: Any = None
        self._input: Any = None

    # ---- Python callbacks exposed to Lua as SIM_PY ----
    def _py_api(self) -> Dict[str, Any]:
        all_names = sorted(self.all_specs.keys()) + self.link.slot_names

        def load_addon(name: str) -> Tuple[bool, Optional[str]]:
            if self.link.is_slot_addon(name):
                return self.link.load_slot_addon(name)
            return self.load_addon(name)

        def addon_exists(name: str) -> bool:
            return name in self.all_specs or self.link.is_slot_addon(name)

        def addon_metadata(name: str, field: str) -> Optional[str]:
            spec = self.all_specs.get(name)
            if not spec:
                return None
            f = field.lower()
            if f == "version":
                return spec.version or "1.0"
            if f == "title":
                return spec.title or spec.name
            if f == "group":
                return spec.group or None
            for k, v in spec.metadata:
                if k == f:
                    return v
            return None

        def num_addons() -> int:
            return len(all_names)

        def addon_info(idx: Any) -> Tuple[Any, ...]:
            if isinstance(idx, str):
                name = idx
                spec = self.all_specs.get(idx)
            else:
                i = int(idx) - 1
                name = all_names[i] if 0 <= i < len(all_names) else None
                spec = self.all_specs.get(name) if name else None
            if spec is not None:
                return (spec.name, spec.title or spec.name, "", True, spec.load_on_demand, "INSECURE", False)
            if name and self.link.is_slot_addon(name):
                return (name, name, "", True, True, "INSECURE", False)
            return (None, None, None, False, "MISSING", "INSECURE", False)

        def addon_is_lod(name: str) -> bool:
            if self.link.is_slot_addon(name):
                return True
            spec = self.all_specs.get(name)
            return bool(spec and spec.load_on_demand)

        def get_atlas_info(name: str) -> Optional[Dict[str, Any]]:
            if self._bridge is not None:
                info = self._bridge.assets.get_atlas_info(name)
                if info is not None:
                    return {
                        "width": info.override_width or info.width,
                        "height": info.override_height or info.height,
                        "file": info.file_id,
                        "leftTexCoord": info.u0,
                        "rightTexCoord": info.u1,
                        "topTexCoord": info.v0,
                        "bottomTexCoord": info.v1,
                    }
            return {
                "width": 32, "height": 32, "file": 0,
                "leftTexCoord": 0.0, "rightTexCoord": 1.0,
                "topTexCoord": 0.0, "bottomTexCoord": 1.0,
            }

        def apply_xml_template(frame: Any, tmpl: str) -> None:
            if tmpl and self._xml_templates:
                apply_template(self, frame, str(tmpl), self._xml_templates)

        api: Dict[str, Any] = {
            "load_addon": load_addon,
            "addon_exists": addon_exists,
            "addon_metadata": addon_metadata,
            "num_addons": num_addons,
            "addon_info": addon_info,
            "addon_is_lod": addon_is_lod,
            "get_atlas_info": get_atlas_info,
            "apply_xml_template": apply_xml_template,
            "register_state_driver": None,
            "unregister_state_driver": None,
            "check_hw_event": None,
            "is_secure_var": None,
        }
        if self.security is not None:
            api.update(self.security.py_callbacks())
        return api

    def _spawn_vm(self) -> None:
        self.lua = luagame.ui()
        self.lua.execute(luagame.ENCODING, name="@luagame_encoding.lua")
        self.lua.execute(luagame.DEBUGSTACK, name="@luagame_debugstack.lua")
        g = self.lua.globals()
        g.SIM_MOUSE_MODE = bool(self.mouse_mode)
        g.SIM_LOGGED_IN = False
        g.UIParent._pw = self.screen_w
        g.UIParent._ph = self.screen_h

        # Run base WoW client environment passing SIM_PY callbacks as a real Lua table (no raw Python dict indexing)
        api = self._py_api()
        self._py_api_ref = api
        self._xml_templates.clear()
        setup = self.lua.eval(f"function(...) {_SIM_BASE_LUA} end")
        setup(self.lua.table_from(api))

        # Install WorldState, LinkBridge & optional UIBridge BEFORE SecurityEnforcer's Blizzard-root snapshot
        if self.world is not None:
            self.world.bind(self)
        if self._ui_enabled:
            self._attach_ui_bridge()
        if self.link is not None:
            self.link.bind(self)
        if self.security is not None:
            self.security.bind(self)

    def _compile_lua(self, src_bytes: bytes, chunk_name: str) -> Any:
        g = self.lua.globals()
        fn, err = g._SIM_COMPILE(src_bytes, chunk_name)
        if fn is None:
            raise SyntaxError(f"Lua compile error in {chunk_name}: {err}")
        return fn

    def _execute_lua_file(self, path: Path, addon_name: str, addon_ns: Any) -> None:
        rel = path.relative_to(self.addon_root).as_posix()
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

    def load_addon(self, name: str) -> Tuple[bool, Optional[str]]:
        """Load a single addon (and any unloaded required Dependencies) in exact WoW .toc order."""
        if name in self._loaded_set:
            return True, None
        spec = self.all_specs.get(name)
        if spec is None:
            return False, "MISSING"

        # Load required dependencies first
        for dep in spec.dependencies:
            if dep not in self._loaded_set:
                ok, reason = self.load_addon(dep)
                if not ok:
                    return False, reason

        g = self.lua.globals()
        ns = self.lua.table()
        g.SIM_ADDON_TABLES[name] = ns

        toc_files = spec.files if spec.files else spec.lua_files
        for fpath in toc_files:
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
        self._loaded_set.add(name)
        self.loaded_addons.append(name)
        g.SIM_LOADED[name] = True

        # Dispatch ADDON_LOADED(addonName) safely (matching WoW's per-handler pcall isolation)
        self.fire_event("ADDON_LOADED", name)
        return True, None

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
                        if f.events and f.events[ev] then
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
        sync_layout: bool = True,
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
        for i in range(n):
            if sync_layout and i == 1 and self._bridge is not None and g.UI_DIRTY:
                self._bridge.ensure_layout()
            g._SIM_TICK(dt, shown_only)
        if sync_layout and self._bridge is not None and g.UI_DIRTY:
            self._bridge.ensure_layout()

    def boot(self, is_reload: bool = False, initial_frames: int = 3) -> BootReport:
        """Boot all configured addons in exact .toc order and pump initial frames."""
        t0 = time.perf_counter()
        self.loaded_addons = []
        self._loaded_set = set()
        self._bridge = None
        self._compositor = None
        self._input = None

        self._spawn_vm()

        for name in self.boot_order:
            self.load_addon(name)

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
        """Real WoW /reload: fire PLAYER_LOGOUT, serialize SVs, tear down VM, boot fresh VM."""
        t0 = time.perf_counter()
        self.fire_event("PLAYER_LOGOUT")
        sv_counts = self.save_variables()
        # Complete VM teardown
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
        if self._input is not None:
            self.lua.globals()._UI_MOUSE = self.mouse_mode
        self.fire_event("INPUT_INTERFACE_STYLE_CHANGED")
        self.fire_event("INPUT_METHOD_CHANGED")
        self.lua.execute(r"""
            if WC and WC.Send then pcall(WC.Send, "INPUT_MODE_CHANGED", WC.Mouse()) end
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
            if w and w:IsShown() then
                if WC.Window and WC.Window.LayoutRoom then pcall(WC.Window.LayoutRoom, w) end
                if WC.Window and WC.Window.RefreshTabs then pcall(WC.Window.RefreshTabs, w) end
                TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight())
            end
        """, name="@sim_input_mode.lua")
        self.tick(1.0 / 60.0, frames=2)

    # ---- Lazy 1:1 UI Bridge, Compositor & Hardware-Event Input Integration ----
    @property
    def mode(self) -> str:
        return "mouse" if self.mouse_mode else "controller"

    @property
    def bridge(self) -> Any:
        if self._bridge is None:
            self.enable_ui()
        return self._bridge

    def window_frame(self) -> Any:
        g = self.lua.globals()
        return g.WowCompanionLog

    def open_companion(self, tab: Optional[str] = None) -> Any:
        """Open WowCompanionLog via Blizzard ShowUIPanel and optionally switch to a tab."""
        self.lua.execute(r"""
            local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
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
            self.lua.eval("function(t) if WC and WC.Companion and WC.Companion.ShowTab then WC.Companion.ShowTab(t) end end")(tab)
        self.tick(1.0 / 60.0, frames=4)
        if self._bridge is not None:
            self._bridge.ensure_layout()
            self.lua.execute(r"""
                local w = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
                if w and w:IsShown() then TRIGGER(w, "OnSizeChanged", w:GetWidth(), w:GetHeight()) end
            """, name="@sim_open_resize.lua")
            self.tick(1.0 / 60.0, frames=2)
        return self.window_frame()

    def _attach_ui_bridge(self) -> None:
        from ui_render.bridge import UIBridge
        from ui_render.compositor import Compositor
        from ui_render.input import InputController

        pr = (self.screen_h / 768.0) if self.hidpi else 1.0
        self._bridge = UIBridge(
            self.lua,
            screen_w=self.screen_w,
            screen_h=self.screen_h,
            ui_scale=self.ui_scale,
            pixel_ratio=pr,
        )
        if self.addon_root is not None:
            self._bridge.assets.add_addon_root(str(self.addon_root))
        self._bridge.install_wow_asset_apis()
        self._bridge.bind_real_map_art()
        # Re-wrap LinkBridge's FSB2 stream font-meter hook on top of UIBridge's REGION_METHODS
        if self.link is not None:
            self.link.install_stream_font_hooks()
        self._compositor = Compositor(self._bridge)
        self._input = InputController(self)

    def enable_ui(self) -> Any:
        """Lazily attach tools/ui_render/ (UIBridge, Compositor, InputController) onto this VM."""
        self._ui_enabled = True
        if self.lua is not None and self._bridge is None:
            self._attach_ui_bridge()
        return self._bridge

    def screenshot(self, path: Optional[Path | str] = None, crop_window: bool = False, pad: int = 16) -> Any:
        """Render a crisp 1:1 PNG via tools/ui_render/ Compositor (lazily initializes UIBridge)."""
        self.enable_ui()
        self._bridge.ensure_layout()
        win = self.window_frame() if crop_window else None
        img = self._compositor.render(crop_to_frame=win, crop_pad=pad)
        if path is not None:
            p = Path(path)
            p.parent.mkdir(parents=True, exist_ok=True)
            img.save(p)
        return img

    def render_ui(self, path: Optional[Path | str] = None, crop_window: bool = True, pad: int = 16) -> Any:
        """Render the live WoWSim UI window (cropped to WowCompanionLog by default) to a PIL Image/PNG."""
        return self.screenshot(path=path, crop_window=crop_window, pad=pad)

    def audit_layout(self) -> Dict[str, Any]:
        self.enable_ui()
        return self._bridge.audit()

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

    def click(self, x: float, y: float, button: str = "LeftButton") -> Any:
        self.enable_ui()
        return self.hardware_event(self._input.click, x, y, button=button)

    def press_pad(self, button: str) -> Any:
        self.enable_ui()
        return self.hardware_event(self._input.pad_press, button)

    def press_key(self, key: str) -> Any:
        self.enable_ui()
        return self.hardware_event(self._input.key_press, key)
