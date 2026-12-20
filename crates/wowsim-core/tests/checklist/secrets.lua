local function hide(v)
	if type(v) == "table" then
		local t = {}
		for k, x in pairs(v) do t[k] = hide(x) end
		return t
	end
	if v == nil then return nil end
	return secretwrap(v)
end
HIDDEN = hide
local function wrap(name, fn)
	return function(...)
		if not HIDE[name] then return fn(...) end
		local r = { fn(...) }
		local n = table.maxn(r)
		for i = 1, n do r[i] = hide(r[i]) end
		return unpack(r, 1, n)
	end
end
for _, ns in ipairs({ "C_Map", "C_Item", "C_QuestLog", "C_Spell", "C_CurrencyInfo", "C_TooltipInfo",
	"C_CVar", "C_Texture", "C_GamePad", "C_TaxiMap", "C_AreaPoiInfo" }) do
	for k, fn in pairs(_G[ns]) do
		if type(fn) == "function" then _G[ns][k] = wrap(ns .. "." .. k, fn) end
	end
end
for _, k in ipairs({ "UnitClass", "UnitFactionGroup", "GetPlayerFacing" }) do _G[k] = wrap(k, _G[k]) end
