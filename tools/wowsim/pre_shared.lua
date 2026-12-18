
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
