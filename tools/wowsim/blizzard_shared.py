"""Bytecode-cached real Blizzard Forever 1.60.1 SharedXML & FrameXML pure-Lua core booter.

Loads Blizzard's genuine dependency-ordered pure-Lua utility libraries straight from
`docs/wow-ui-source/Interface/AddOns/` (`Blizzard_ProjectConstants`,
`Blizzard_SharedXMLBase`, `Blizzard_Colors`, `Blizzard_SharedXML`,
`Blizzard_ObjectAPI`, `Blizzard_FrameXMLBase`, `Blizzard_FrameXMLUtil`,
`Blizzard_ChatFrameBase`) so WoWSim executes real Blizzard code for `Mixin`,
`TableUtil`, `MathUtil`, `ColorMixin`/`CreateColor`, `Pools`, `AnchorUtil`,
`FrameUtil`, `CallbackRegistry`/`EventRegistry`, `EventUtil`, `TimeUtil`/
`SecondsFormatter`, `FormattingUtil`, `Vector2D`/`Vector3D`, `PixelUtil`,
`SoundKitConstants`, `ItemLocation`, `AuraUtil`, `MapUtil`, `ChatFrameUtil`,
etc. instead of hand-written duplicate shims.
"""
from __future__ import annotations

import hashlib
import os
import struct
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

_TOOLS_DIR = Path(__file__).resolve().parents[1]
if str(_TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(_TOOLS_DIR))

import game  # noqa: E402
import luagame  # noqa: E402
from wowsim.blizzard_data import (  # noqa: E402
    _atomic_write_bytes,
    enum_chunk,
    get_cache_dir,
    install_ui_colors,
    load_global_strings,
)

# Exact dependency-ordered Forever 1.60.1 pure-Lua core files from Blizzard's .toc manifests.
SHARED_CORE_FILES: Tuple[str, ...] = (
    # 1. Forever 1.60.1 (Camelot) project constants
    "Blizzard_ProjectConstants/ProjectConstants.lua",
    "Blizzard_ProjectConstants/Camelot/ProjectConstants.lua",
    # 2. Blizzard_SharedXMLBase pure-Lua core
    "Blizzard_SharedXMLBase/Compat.lua",
    "Blizzard_SharedXMLBase/ErrorUtil.lua",
    "Blizzard_SharedXMLBase/Mixin.lua",
    "Blizzard_SharedXMLBase/TableUtil.lua",
    "Blizzard_SharedXMLBase/EnumUtil.lua",
    "Blizzard_SharedXMLBase/LocaleUtil.lua",
    "Blizzard_SharedXMLBase/FunctionUtil.lua",
    "Blizzard_SharedXMLBase/ObjectUpdater.lua",
    "Blizzard_SharedXMLBase/MathUtil.lua",
    "Blizzard_SharedXMLBase/ExportUtil.lua",
    "Blizzard_SharedXMLBase/Rectangle.lua",
    "Blizzard_SharedXMLBase/TextureUtil.lua",
    "Blizzard_SharedXMLBase/AddOnUtil.lua",
    "Blizzard_SharedXMLBase/Flags.lua",
    "Blizzard_SharedXMLBase/Event.lua",
    "Blizzard_SharedXMLBase/CallbackRegistry.lua",
    "Blizzard_SharedXMLBase/CallbackRegistrant.lua",
    "Blizzard_SharedXMLBase/GlobalCallbackRegistry.lua",
    "Blizzard_SharedXMLBase/CvarUtil.lua",
    "Blizzard_SharedXMLBase/TemplateInfoCache.lua",
    "Blizzard_SharedXMLBase/FrameUtil.lua",
    "Blizzard_SharedXMLBase/FrameFactory.lua",
    "Blizzard_SharedXMLBase/SecureTypes.lua",
    "Blizzard_SharedXMLBase/ProxyUtil.lua",
    "Blizzard_SharedXMLBase/Pools.lua",
    "Blizzard_SharedXMLBase/ButtonStateBehavior.lua",
    "Blizzard_SharedXMLBase/EnvironmentUtil.lua",
    "Blizzard_SharedXMLBase/Color.lua",
    "Blizzard_SharedXMLBase/ColorSwatch.lua",
    "Blizzard_SharedXMLBase/FrameWatcher.lua",
    "Blizzard_SharedXMLBase/TaggableObject.lua",
    "Blizzard_SharedXMLBase/TimedCallback.lua",
    "Blizzard_SharedXMLBase/RegionLayoutManager.lua",
    "Blizzard_SharedXMLBase/ModelSceneUtil.lua",
    "Blizzard_SharedXMLBase/AnchorUtil.lua",
    "Blizzard_SharedXMLBase/CurveConstants.lua",
    "Blizzard_SharedXMLBase/TimerUtil.lua",
    # 3. Blizzard_Colors (populates ITEM_QUALITY_COLORS, BAG_ITEM_QUALITY_COLORS, MATERIAL_*_COLOR_TABLE)
    "Blizzard_Colors/Shared/ColorConstants.lua",
    "Blizzard_Colors/Shared/MaterialColors.lua",
    "Blizzard_Colors/Mainline/ColorConstants.lua",
    "Blizzard_Colors/Mainline/ColorManager.lua",
    # 4. Blizzard_SharedXML pure-Lua core
    "Blizzard_SharedXML/Shared/GamepadConstants.lua",
    "Blizzard_SharedXML/SharedConstants.lua",
    "Blizzard_SharedXML/ColorUtil.lua",
    "Blizzard_SharedXML/AddOnUtil.lua",
    "Blizzard_SharedXML/ClassColors.lua",
    "Blizzard_SharedXML/SharedColorConstants.lua",
    "Blizzard_SharedXML/LinkUtil.lua",
    "Blizzard_SharedXML/InterfaceUtil.lua",
    "Blizzard_SharedXML/UnitUtil.lua",
    "Blizzard_SharedXML/AccountUtil.lua",
    "Blizzard_SharedXML/GameRulesUtil.lua",
    "Blizzard_SharedXML/Mainline/GameRulesUtil.lua",
    "Blizzard_SharedXML/FormattingUtil.lua",
    "Blizzard_SharedXML/TimeUtil.lua",
    "Blizzard_SharedXML/Vector2D.lua",
    "Blizzard_SharedXML/Vector3D.lua",
    "Blizzard_SharedXML/EasingUtil.lua",
    "Blizzard_SharedXML/BindingUtil.lua",
    "Blizzard_SharedXML/Mainline/InputUtil.lua",
    "Blizzard_SharedXML/InputUtil.lua",
    "Blizzard_SharedXML/EventUtil.lua",
    "Blizzard_SharedXML/RegionUtil.lua",
    "Blizzard_SharedXML/SortUtil.lua",
    "Blizzard_SharedXML/GridLayoutUtil.lua",
    "Blizzard_SharedXML/StringUtil.lua",
    "Blizzard_SharedXML/TypeUtil.lua",
    "Blizzard_SharedXML/CircularBuffer.lua",
    "Blizzard_SharedXML/PixelUtil.lua",
    "Blizzard_SharedXML/Mainline/NineSliceLayouts.lua",
    "Blizzard_SharedXML/Camelot/NineSliceLayouts.lua",
    "Blizzard_SharedXML/NineSlice.lua",
    "Blizzard_SharedXML/Backdrop.lua",
    "Blizzard_SharedXML/TableBuilder.lua",
    "Blizzard_SharedXML/Interpolator.lua",
    "Blizzard_SharedXML/Shared/Frame/EventFrame.lua",
    "Blizzard_SharedXML/Shared/Frame/EventButton.lua",
    "Blizzard_SharedXML/Shared/Frame/EventEditBox.lua",
    "Blizzard_SharedXML/Shared/Frame/EventScrollFrame.lua",
    "Blizzard_SharedXML/DataProvider.lua",
    "Blizzard_SharedXML/IndexRangeDataProvider.lua",
    "Blizzard_SharedXML/TreeListDataProvider.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollUtil.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollController.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxPadding.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxViewUtil.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxStride.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxListView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxLinearView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxBiaxalView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxTreeView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxSequenceView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBoxGridView.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBox.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBar.lua",
    "Blizzard_SharedXML/Shared/Scroll/ScrollTemplates.lua",
    "Blizzard_SharedXML/Shared/Scroll/TrimScrollBar.lua",
    "Blizzard_SharedXML/Shared/Scroll/MinimalScrollBar.lua",
    "Blizzard_SharedXML/Shared/InputBox/InputBoxTemplates.lua",
    "Blizzard_SharedXML/SecureScrollTemplates.lua",
    "Blizzard_SharedXML/SecureUIPanelTemplates.lua",
    "Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.lua",
    "Blizzard_SharedXML/Camelot/SharedUIPanelTemplates.lua",
    "Blizzard_SharedXML/PortraitFrame.lua",
    "Blizzard_SharedXML/Shared/Button/UIPanelButtonTemplates.lua",
    "Blizzard_SharedXML/HybridScrollFrame.lua",
    "Blizzard_FrameXML/DeprecatedTemplates.lua",
    "Blizzard_SharedXML/Mainline/SoundKitConstants.lua",
    # 5. Blizzard_ObjectAPI pure-Lua core
    "Blizzard_ObjectAPI/Mainline/ItemLocation.lua",
    "Blizzard_ObjectAPI/Mainline/PlayerLocation.lua",
    "Blizzard_ObjectAPI/Mainline/UiMapPoint.lua",
    # 6. Blizzard_FrameXMLBase constants (exact Camelot/Forever .toc order)
    "Blizzard_FrameXMLBase/Camelot/Constants.lua",
    "Blizzard_FrameXMLBase/Shared/Constants.lua",
    "Blizzard_FrameXMLBase/Constants.lua",
    # 7. Blizzard_FrameXMLUtil pure-Lua core
    "Blizzard_FrameXMLUtil/AuraUtil.lua",
    "Blizzard_FrameXMLUtil/Mainline/MapUtil.lua",
    "Blizzard_FrameXMLUtil/ItemUtil.lua",
    "Blizzard_FrameXMLUtil/Camelot/ItemUtil.lua",
    "Blizzard_FrameXMLUtil/GameTimeUtil.lua",
    "Blizzard_FrameXMLUtil/Mainline/DifficultyUtil_Base.lua",
    "Blizzard_FrameXMLUtil/DifficultyUtil_Shared.lua",
    "Blizzard_FrameXMLUtil/Camelot/DifficultyUtilOverrides.lua",
    "Blizzard_FrameXMLUtil/Mainline/DifficultyUtil.lua",
    "Blizzard_FrameXMLUtil/CommunitiesUtil.lua",
    "Blizzard_FrameXMLUtil/CurrencyContainer.lua",
    # 8. Blizzard_ChatFrameBase & UnitFrame pure-Lua utilities
    "Blizzard_ChatFrameBase/Shared/ChatFrameConstants.lua",
    "Blizzard_ChatFrameBase/Shared/ChatTypeInfoConstants.lua",
    "Blizzard_ChatFrameBase/Shared/ChatFrameUtil.lua",
    "Blizzard_ChatFrameBase/Shared/ChatFrameFiltersSecure.lua",
    "Blizzard_ChatFrameBase/Shared/ChatFrameFilters.lua",
    "Blizzard_UnitFrame/Mainline/PowerBarColorUtil.lua",
    "Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionData.lua",
    "Blizzard_AuctionHouseUI/Camelot/Blizzard_AuctionData.lua",
    "Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseUtil.lua",
    "Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseCategoriesList.lua",
    "Blizzard_AuraContainer/Blizzard_AuraContainerShared.lua",
    "Blizzard_AuraContainer/Blizzard_AuraContainerUtil.lua",
    "Blizzard_AuraContainer/Blizzard_CustomAuraButton.lua",
    "Blizzard_AuraContainer/Blizzard_CustomAuraContainer.lua",
)

# Minimal C++ engine functions expected by real Blizzard SharedXML/FrameXML at load time.
_PRE_SHARED_ENGINE_LUA = r"""
GetCurrentEnvironment = GetCurrentEnvironment or function() return _G end
GetGlobalEnvironment = GetGlobalEnvironment or function() return _G end
AddSourceLocationExclude = AddSourceLocationExclude or function() end
CreateSecureDelegate = CreateSecureDelegate or function(fn) return fn end
RegisterStaticConstants = RegisterStaticConstants or function() end
GetTickTime = GetTickTime or function() return 1 / 60 end
GetCallstackHeight = GetCallstackHeight or function()
	local n = 0
	while debug and debug.getinfo(n + 2, "n") do n = n + 1 end
	return n
end
securecall = securecall or function(fn, ...)
	if type(fn) == "string" then fn = _G[fn] end
	if type(fn) == "function" then return fn(...) end
end
securecallfunction = securecallfunction or function(fn, ...) if type(fn) == "function" then return fn(...) end end
secureexecuterange = secureexecuterange or function(tbl, fn, ...)
	if type(tbl) ~= "table" or type(fn) ~= "function" then return end
	for k, v in pairs(tbl) do fn(k, v, ...) end
end
securecopy = securecopy or function(v)
	if type(v) ~= "table" then return v end
	if CopyTable then return CopyTable(v) end
	local out = {}
	for k, val in pairs(v) do out[k] = val end
	return out
end
C_Glue = C_Glue or { IsOnGlueScreen = function() return false end }

-- Real C++ C_ClassColor engine API (backed by static class colors so ClassColors.lua populates RAID_CLASS_COLORS)
do
	local _CLASS_RGB = {
		WARRIOR     = { 198 / 255, 155 / 255, 109 / 255 },
		PALADIN     = { 244 / 255, 140 / 255, 186 / 255 },
		HUNTER      = { 170 / 255, 211 / 255, 114 / 255 },
		ROGUE       = { 255 / 255, 244 / 255, 104 / 255 },
		PRIEST      = { 1.00, 1.00, 1.00 },
		DEATHKNIGHT = { 196 / 255,  30 / 255,  58 / 255 },
		SHAMAN      = {   0 / 255, 112 / 255, 221 / 255 },
		MAGE        = {  63 / 255, 199 / 255, 235 / 255 },
		WARLOCK     = { 135 / 255, 136 / 255, 238 / 255 },
		MONK        = {   0 / 255, 255 / 255, 152 / 255 },
		DRUID       = { 255 / 255, 124 / 255,  10 / 255 },
		DEMONHUNTER = { 163 / 255,  48 / 255, 201 / 255 },
		EVOKER      = {  51 / 255, 147 / 255, 127 / 255 },
		ADVENTURER  = { 1.00, 1.00, 1.00 },
		TRAVELER    = { 1.00, 1.00, 1.00 },
	}
	C_ClassColor = C_ClassColor or {}
	function C_ClassColor.GetClassColor(className)
		local rgb = _CLASS_RGB[className]
		if rgb then
			if CreateColor then return CreateColor(rgb[1], rgb[2], rgb[3], 1) end
			return { r = rgb[1], g = rgb[2], b = rgb[3], a = 1 }
		end
		return nil
	end
end

-- Real C++ C_ColorUtil implementation (used by Blizzard Color.lua, ClassColors.lua, ColorUtil.lua)
C_ColorUtil = C_ColorUtil or {}
if not C_ColorUtil.GenerateTextColorCode then
	function C_ColorUtil.GenerateTextColorCode(color)
		if type(color) ~= "table" then return "ffffffff" end
		local r = math.floor(math.max(0, math.min(1, color.r or 1)) * 255 + 0.5)
		local g = math.floor(math.max(0, math.min(1, color.g or 1)) * 255 + 0.5)
		local b = math.floor(math.max(0, math.min(1, color.b or 1)) * 255 + 0.5)
		local a = math.floor(math.max(0, math.min(1, color.a ~= nil and color.a or 1)) * 255 + 0.5)
		return string.format("%02x%02x%02x%02x", a, r, g, b)
	end
end
if not C_ColorUtil.WrapTextInColorCode then
	function C_ColorUtil.WrapTextInColorCode(text, hex)
		return "|c" .. tostring(hex or "ffffffff") .. tostring(text or "") .. "|r"
	end
end
if not C_ColorUtil.WrapTextInColor then
	function C_ColorUtil.WrapTextInColor(text, color)
		return "|c" .. C_ColorUtil.GenerateTextColorCode(color) .. tostring(text or "") .. "|r"
	end
end
if not C_ColorUtil.ConvertRGBToHSV then
	function C_ColorUtil.ConvertRGBToHSV(r, g, b)
		local mx = math.max(r, g, b)
		local mn = math.min(r, g, b)
		local d = mx - mn
		local h = -1
		if d > 0 then
			if mx == r then h = ((g - b) / d) % 6
			elseif mx == g then h = (b - r) / d + 2
			else h = (r - g) / d + 4 end
			h = h * 60
		end
		local s = mx == 0 and 0 or (d / mx)
		return h, s, mx
	end
end
if not C_ColorUtil.ConvertHSVToRGB then
	function C_ColorUtil.ConvertHSVToRGB(h, s, v)
		if s <= 0 or h < 0 then return v, v, v end
		local c = v * s
		local x = c * (1 - math.abs(((h / 60) % 2) - 1))
		local m = v - c
		local r, g, b = 0, 0, 0
		local sector = math.floor((h % 360) / 60)
		if sector == 0 then r, g, b = c, x, 0
		elseif sector == 1 then r, g, b = x, c, 0
		elseif sector == 2 then r, g, b = 0, c, x
		elseif sector == 3 then r, g, b = 0, x, c
		elseif sector == 4 then r, g, b = x, 0, c
		else r, g, b = c, 0, x end
		return r + m, g + m, b + m
	end
end
if not C_ColorUtil.ConvertHSVToHSL then
	function C_ColorUtil.ConvertHSVToHSL(h, s, v)
		local l = v * (1 - s / 2)
		local sl = (l == 0 or l == 1) and 0 or ((v - l) / math.min(l, 1 - l))
		return h, sl, l
	end
end
if not C_ColorUtil.ConvertHSLToHSV then
	function C_ColorUtil.ConvertHSLToHSV(h, s, l)
		local v = l + s * math.min(l, 1 - l)
		local sv = v == 0 and 0 or (2 * (1 - l / v))
		return h, sv, v
	end
end

C_TradeSkillUI = C_TradeSkillUI or {}
if not C_TradeSkillUI.GetProfessionSkillLineID then
	local _PROF_SKILL_LINES = {
		[0] = 129, [1] = 164, [2] = 165, [3] = 171, [4] = 182, [5] = 185,
		[6] = 186, [7] = 197, [8] = 202, [9] = 333, [10] = 356, [11] = 393,
		[12] = 755, [13] = 773, [14] = 794,
	}
	function C_TradeSkillUI.GetProfessionSkillLineID(prof)
		return _PROF_SKILL_LINES[prof] or 0
	end
end

if not FillLocalizedClassList then
	local _CLASSES = {
		WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter",
		ROGUE = "Rogue", PRIEST = "Priest", SHAMAN = "Shaman",
		MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid",
	}
	function FillLocalizedClassList(tbl, isFemale)
		tbl = tbl or {}
		for k, v in pairs(_CLASSES) do tbl[k] = v end
		return tbl
	end
end
if not LocalizedClassList then
	function LocalizedClassList(isFemale)
		return FillLocalizedClassList({}, isFemale)
	end
end
"""

_PRE_SHARED_BC: Optional[bytes] = None
_SHARED_FP_CACHE: Dict[str, str] = {}
_SHARED_BC_MEM: Dict[str, List[Tuple[str, str, bytes]]] = {}  # key -> [(addon_name, rel, chunk)]
_SHARED_XML_CACHE: Dict[str, Tuple[Dict[str, Any], Dict[str, Tuple[str, Any]]]] = {}
_BUNDLE_HEADER = b"WCSB1" + luagame.BYTECODE_HEADER
_COUNT = struct.Struct("<I")
_LENGTHS = struct.Struct("<HHI")

# Blizzard virtual templates, parsed once per process.
SHARED_VIRTUAL_XML_FILES: Tuple[str, ...] = (
    "Blizzard_SharedXML/Backdrop.xml",
    "Blizzard_SharedXML/Shared/Frame/EventFrame.xml",
    "Blizzard_SharedXML/Shared/Frame/EventButton.xml",
    "Blizzard_SharedXML/Shared/Frame/EventEditBox.xml",
    "Blizzard_SharedXML/Shared/Frame/EventScrollFrame.xml",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBox.xml",
    "Blizzard_SharedXML/Shared/Scroll/ScrollBar.xml",
    "Blizzard_SharedXML/Shared/Scroll/ScrollTemplates.xml",
    "Blizzard_SharedXML/Shared/Scroll/TrimScrollBar.xml",
    "Blizzard_SharedXML/Shared/Scroll/MinimalScrollBar.xml",
    "Blizzard_SharedXML/Shared/InputBox/InputBoxTemplates.xml",
    "Blizzard_SharedXML/SecureScrollTemplates.xml",
    "Blizzard_SharedXML/SecureUIPanelTemplates.xml",
    "Blizzard_SharedXML/Shared/Button/UIPanelButtonTemplates.xml",
    "Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.xml",
    "Blizzard_SharedXML/Mainline/UIDropDownMenuTemplates.xml",
    "Blizzard_SharedXML/HybridScrollFrame.xml",
    "Blizzard_FrameXML/DeprecatedTemplates.xml",
    "Blizzard_ActionBar/Mainline/ActionButtonTemplate.xml",
    "Blizzard_GamepadActionBars/ActionBarTemplates.xml",
    "Blizzard_AuctionHouseUI/Mainline/Blizzard_AuctionHouseCategoriesList.xml",
    "Blizzard_TokenUI/Camelot/Blizzard_TokenUI.xml",
)


def install_shared_xml_templates(sim: Any, ui_source: Optional[str] = None) -> int:
    """Register Blizzard's virtual XML templates and intrinsics for this VM."""
    import xml.etree.ElementTree as ET
    src = ui_source or game.UI_SOURCE
    if not src:
        return 0
    addons_dir = Path(src) / "Interface" / "AddOns"
    key = str(addons_dir)
    cached = _SHARED_XML_CACHE.get(key)
    if cached is None:
        tmpls: Dict[str, Any] = {}
        intrs: Dict[str, Tuple[str, Any]] = {}
        if addons_dir.is_dir():
            for rel in SHARED_VIRTUAL_XML_FILES:
                p = addons_dir / rel
                if not p.is_file():
                    continue
                try:
                    root = ET.fromstring(p.read_text(encoding="utf-8-sig", errors="replace").lstrip())
                except ET.ParseError:
                    continue
                for ch in root:
                    tname = ch.attrib.get("name")
                    if not tname:
                        continue
                    if ch.attrib.get("intrinsic", "").lower() == "true":
                        ct = ch.tag.split("}", 1)[-1]
                        base = intrs[ct][0] if ct in intrs else ct
                        intrs[tname] = (base, ch)
                    elif ch.attrib.get("virtual", "").lower() == "true":
                        tmpls[tname] = ch
        cached = (tmpls, intrs)
        _SHARED_XML_CACHE[key] = cached
    tmpls, intrs = cached
    if tmpls:
        sim._xml_templates.update(tmpls)
    if intrs:
        sim._xml_intrinsics.update(intrs)
    return len(tmpls)


def _shared_fingerprint(addons_dir: Path) -> str:
    key = str(addons_dir)
    cached = _SHARED_FP_CACHE.get(key)
    if cached is not None:
        return cached
    h = hashlib.sha1(b"v1|")
    for rel in SHARED_CORE_FILES:
        p = addons_dir / rel
        if p.is_file():
            st = p.stat()
            h.update(f"{rel}:{st.st_mtime_ns}:{st.st_size}\n".encode("utf-8"))
        else:
            h.update(f"{rel}:MISSING\n".encode("utf-8"))
    fp = h.hexdigest()[:16]
    _SHARED_FP_CACHE[key] = fp
    return fp


def _encode_bundle(chunks: List[Tuple[str, str, bytes]]) -> bytes:
    parts = [_BUNDLE_HEADER, _COUNT.pack(len(chunks))]
    for addon_name, rel, chunk in chunks:
        ab = addon_name.encode("utf-8")
        rb = rel.encode("utf-8")
        parts.extend((_LENGTHS.pack(len(ab), len(rb), len(chunk)), ab, rb, chunk))
    return b"".join(parts)


def _decode_bundle(raw: bytes) -> Optional[List[Tuple[str, str, bytes]]]:
    off = len(_BUNDLE_HEADER)
    if not raw.startswith(_BUNDLE_HEADER) or off + _COUNT.size > len(raw):
        return None
    (count,) = _COUNT.unpack_from(raw, off)
    off += _COUNT.size
    out = []
    for _ in range(count):
        if off + _LENGTHS.size > len(raw):
            return None
        alen, rlen, blen = _LENGTHS.unpack_from(raw, off)
        off += _LENGTHS.size
        if off + alen + rlen + blen > len(raw):
            return None
        addon_name = raw[off:off + alen].decode("utf-8")
        off += alen
        rel = raw[off:off + rlen].decode("utf-8")
        off += rlen
        chunk = raw[off:off + blen]
        off += blen
        out.append((addon_name, rel, chunk))
    return out if off == len(raw) else None


def _get_compiled_chunks(
    addons_dir: Path,
    cache_dir: Path,
) -> List[Tuple[str, str, bytes]]:
    fp = _shared_fingerprint(addons_dir)
    mem_key = f"{cache_dir}|{fp}"
    mem = _SHARED_BC_MEM.get(mem_key)
    if mem is not None:
        return mem

    bundle_path = cache_dir / f"blizzard_shared-{fp}.luac_bundle"
    if bundle_path.is_file():
        decoded = _decode_bundle(bundle_path.read_bytes())
        if decoded is not None:
            _SHARED_BC_MEM[mem_key] = decoded
            return decoded

    chunks: List[Tuple[str, str, bytes]] = []
    for rel in SHARED_CORE_FILES:
        p = addons_dir / rel
        if not p.is_file():
            continue
        src = p.read_bytes().removeprefix(b"\xef\xbb\xbf")
        chunk = luagame.bytecode(src, f"@{rel}")
        addon_name = rel.split("/", 1)[0]
        chunks.append((addon_name, rel, chunk))

    _atomic_write_bytes(bundle_path, _encode_bundle(chunks))
    _SHARED_BC_MEM[mem_key] = chunks
    return chunks


def work_fixture():
    """Fingerprint the same compiled fixtures that the simulator actually executes."""
    key = hashlib.sha256(enum_chunk())
    if game.UI_SOURCE:
        addons = Path(game.UI_SOURCE) / "Interface/AddOns"
        if addons.is_dir():
            key.update(_encode_bundle(_get_compiled_chunks(addons, get_cache_dir())))
            for rel in SHARED_VIRTUAL_XML_FILES:
                path = addons / rel
                if path.is_file():
                    key.update(rel.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return key.hexdigest(), load_global_strings(), sorted(luagame.known()), sorted(luagame.widget())


def boot_blizzard_shared(
    lua: Any,
    ui_source: Optional[str] = None,
    cache_dir: Optional[str | Path] = None,
) -> int:
    """Boot real Blizzard Forever 1.60.1 SharedXML/FrameXML pure-Lua core into `lua`.
    Returns the number of real Blizzard Lua files executed (0 Lua errors guaranteed)."""
    global _PRE_SHARED_BC
    install_ui_colors(lua)
    if _PRE_SHARED_BC is None:
        _PRE_SHARED_BC = luagame.bytecode(_PRE_SHARED_ENGINE_LUA, "@sim_pre_shared.lua")
    lua.execute(_PRE_SHARED_BC)

    src = ui_source or game.UI_SOURCE
    if not src:
        return 0
    addons_dir = Path(src) / "Interface" / "AddOns"
    if not addons_dir.is_dir():
        return 0

    cdir = get_cache_dir(cache_dir)
    chunks = _get_compiled_chunks(addons_dir, cdir)

    exec_one = lua.execute(r"""
        local ns_by_addon = {}
        return function(addon, bc)
            local ns = ns_by_addon[addon]
            if not ns then ns = {}; ns_by_addon[addon] = ns end
            local fn = assert(loadstring(bc, "@" .. addon))
            fn(addon, ns)
        end
    """)
    for addon_name, _rel, chunk in chunks:
        exec_one(addon_name, chunk)
    # In Forever 1.60.1, SetBackdrop only exists on frames inheriting BackdropTemplateMixin (not bare Frames).
    lua.execute(r"""
        if BackdropTemplateMixin and REGION_METHODS then
            REGION_METHODS.SetBackdrop = nil
            REGION_METHODS.GetBackdrop = nil
            REGION_METHODS.SetBackdropColor = nil
            REGION_METHODS.GetBackdropColor = nil
            REGION_METHODS.SetBackdropBorderColor = nil
            REGION_METHODS.GetBackdropBorderColor = nil
        end
    """)
    return len(chunks)
