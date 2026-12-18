
local info = debug.getinfo
function debugstack(level, before, after)
	local at = info((level or 1) + 1, "Sl")
	return at and (at.short_src .. ":" .. at.currentline) or ""
end
strlen, strsub, strfind, strmatch, strlower, strupper, strrep, format, gsub, strbyte, strchar =
	string.len, string.sub, string.find, string.match, string.lower, string.upper, string.rep,
	string.format, string.gsub, string.byte, string.char
function strlenutf8(s)
	if type(s) ~= "string" then s = tostring(s or "") end
	local _, count = string.gsub(s, "[^\128-\193]", "")
	return count
end
string.utf8len = strlenutf8
-- WoW Lua 5.1 positional string.format (%1$s, %2$d, %1$.2f, etc.)
do
	local raw_format = string.format
	local find, sub, match = string.find, string.sub, string.match
	local select, unpack, tonumber, tostring, type, error = select, unpack, tonumber, tostring, type, error
	local tconcat = table.concat
	function string.format(fmt, ...)
		if type(fmt) ~= "string" then
			if type(fmt) == "number" then fmt = tostring(fmt)
			else return raw_format(fmt, ...) end
		end
		if not find(fmt, "$", 1, true) then
			return raw_format(fmt, ...)
		end
		local argc = select("#", ...)
		local args = { ... }
		local out_fmt, out_args = {}, {}
		local n_fmt, n_arg, seq = 0, 0, 0
		local i, len = 1, #fmt
		local any_pos = false
		while i <= len do
			local pct = find(fmt, "%", i, true)
			if not pct then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = sub(fmt, i)
				break
			end
			if pct > i then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = sub(fmt, i, pct - 1)
			end
			if sub(fmt, pct + 1, pct + 1) == "%" then
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = "%%"
				i = pct + 2
			else
				local pos_str, rest_start = match(fmt, "^(%d+)%$()", pct + 1)
				local arg_idx, spec_start
				if pos_str then
					any_pos = true
					arg_idx = tonumber(pos_str)
					if arg_idx < 1 then
						error("invalid positional argument index " .. pos_str .. " in 'format'", 2)
					end
					spec_start = rest_start
				else
					seq = seq + 1
					arg_idx = seq
					spec_start = pct + 1
				end
				local spec, after = match(fmt, "^([-+ #0]*%d*%.?%d*[cdiouxXeEfgGqs])()", spec_start)
				if not spec then
					return raw_format(fmt, ...)
				end
				n_fmt = n_fmt + 1
				out_fmt[n_fmt] = "%" .. spec
				n_arg = n_arg + 1
				if arg_idx <= argc then
					out_args[n_arg] = args[arg_idx]
				else
					out_args[n_arg] = nil
				end
				i = after
			end
		end
		if not any_pos then
			return raw_format(fmt, ...)
		end
		return raw_format(tconcat(out_fmt), unpack(out_args, 1, n_arg))
	end
	format = string.format
end
function string.trim(s, chars)
	s = tostring(s or "")
	if not chars then return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
	local esc = chars:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
	return (s:gsub("^[" .. esc .. "]+", ""):gsub("[" .. esc .. "]+$", ""))
end
function string.splittable(delim, s, pieces)
	local out, start, count = {}, 1, 0
	s = tostring(s or "")
	delim = tostring(delim or "")
	if delim == "" then return { s } end
	local pat = "[" .. delim:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1") .. "]"
	while true do
		if pieces and count + 1 >= pieces then out[#out + 1] = s:sub(start) break end
		local a, b = s:find(pat, start)
		if not a then out[#out + 1] = s:sub(start) break end
		out[#out + 1] = s:sub(start, a - 1)
		start = b + 1
		count = count + 1
	end
	return out
end
function string.split(delim, s, pieces)
	return unpack(string.splittable(delim, s, pieces))
end
function string.join(sep, ...)
	local n = select("#", ...)
	if n == 0 then return "" end
	local parts = {}
	for i = 1, n do parts[i] = tostring(select(i, ...)) end
	return table.concat(parts, sep or "")
end
strtrim, strsplit, strsplittable, strjoin = string.trim, string.split, string.splittable, string.join
string.rtgsub = string.gsub
function strconcat(...) return string.join("", ...) end
tinsert, tremove, wipe = table.insert, table.remove, function(t) for k in pairs(t) do t[k] = nil end return t end
-- WoW 12.1 / Forever 1.60.1 C++ engine table.* primitives
table.wipe = wipe
function table.create() return {} end
function table.count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
function table.isempty(t) return next(t) == nil end
function table.indexof(t, item)
	for i, v in ipairs(t) do if v == item then return i end end
	return nil
end
function table.contains(t, item)
	for _, v in pairs(t) do if v == item then return true end end
	return false
end
function table.removeunordered(t, index)
	local n = #t
	if index >= 1 and index <= n then
		local v = t[index]
		t[index] = t[n]
		t[n] = nil
		return v
	end
end
function table.removevalue(t, item)
	local count, i = 0, 1
	while i <= #t do
		if t[i] == item then
			table.remove(t, i)
			count = count + 1
		else
			i = i + 1
		end
	end
	return count
end
function table.keys(t)
	local out = {}
	for k in pairs(t) do out[#out + 1] = k end
	return out
end
function table.values(t)
	local out = {}
	for _, v in pairs(t) do out[#out + 1] = v end
	return out
end
tIndexOf, tContains, CountTable, TableIsEmpty = table.indexof, table.contains, table.count, table.isempty
tUnorderedRemove, tDeleteItem, GetKeysArray, GetValuesArray = table.removeunordered, table.removevalue, table.keys, table.values
-- WoW 12.1 / Forever 1.60.1 C++ engine math.* and Mixin primitives
function math.clamp(v, lo, hi)
	if v > hi then return hi elseif v < lo then return lo end
	return v
end
function math.saturate(v) return math.clamp(v, 0, 1) end
function math.lerp(a, b, t) return (1 - t) * a + t * b end
function math.normalize(v, lo, hi)
	if lo == hi then return 0 end
	return (v - lo) / (hi - lo)
end
function math.round(v, sigDigits)
	if sigDigits and sigDigits > 0 then
		local mult = 10 ^ sigDigits
		return (v < 0 and math.ceil(v * mult - 0.5) or math.floor(v * mult + 0.5)) / mult
	end
	return v < 0 and math.ceil(v - 0.5) or math.floor(v + 0.5)
end
function math.sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
function math.wrap(v, lo, hi)
	local span = hi - lo
	if span <= 0 then return lo end
	return lo + ((v - lo) % span)
end
function Mixin(o, ...)
	for i = 1, select("#", ...) do
		local m = select(i, ...)
		if type(m) == "table" then
			for k, v in pairs(m) do o[k] = v end
		end
	end
	return o
end
function CreateFromMixins(...) return Mixin({}, ...) end
floor, ceil, abs, min, max, mod = math.floor, math.ceil, math.abs, math.min, math.max, math.fmod
local function op(a, b, f)
	local r, p = 0, 1
	a, b = a % 4294967296, b % 4294967296
	for _ = 1, 32 do
		local x, y = a % 2, b % 2
		if f(x, y) then r = r + p end
		a, b, p = (a - x) / 2, (b - y) / 2, p * 2
	end
	return r
end
bit = {
	band = function(a, b) return op(a, b, function(x, y) return x == 1 and y == 1 end) end,
	bor = function(a, b) return op(a, b, function(x, y) return x == 1 or y == 1 end) end,
	bxor = function(a, b) return op(a, b, function(x, y) return x ~= y end) end,
	bnot = function(a) return 4294967295 - a % 4294967296 end,
	lshift = function(a, n) return (a * 2 ^ n) % 4294967296 end,
	rshift = function(a, n) return math.floor((a % 4294967296) / 2 ^ n) end,
}
