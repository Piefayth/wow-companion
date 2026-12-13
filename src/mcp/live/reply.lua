local function quote(s)
	return '"' .. s:gsub('[%z\1-\31"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"'
end

local function encode(v)
	local t = type(v)
	if t == "string" then return quote(v) end
	if t == "number" then return ("%.17g"):format(v) end
	if t == "boolean" then return tostring(v) end
	if t ~= "table" then return "null" end
	local out, n = {}, 0
	local array = true
	for k in pairs(v) do
		n = n + 1
		if type(k) ~= "number" or k < 1 or k > #v or k % 1 ~= 0 then array = false end
	end
	if array and n == #v then
		for i = 1, n do out[i] = encode(v[i]) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for k, x in pairs(v) do
		if type(x) ~= "function" then out[#out + 1] = quote(tostring(k)) .. ":" .. encode(x) end
	end
	return "{" .. table.concat(out, ",") .. "}"
end

local function fail(why) WowCompanion_Strip.Send("!" .. tostring(why)) end
local function send(v)
	local ok, text = pcall(encode, v)
	if ok then WowCompanion_Strip.Send("=" .. text) else fail(text) end
end
if InCombatLockdown() then return fail("Blocked in combat") end
