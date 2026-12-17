-- Mail loads a literal. Stream values are read inside Inflate's sliced task.
local W = {}
WC.Wire = W
local function noop() end
local keys, kinds, depthLimit, dataLimit
local function key(k)
	return type(k) == "string" and #k <= 255 and k:match("^[a-z][a-z0-9_]*$") ~= nil
end

-- Minimal UTF-8, scalar values only. Text is already normalized by its builder.
local function text(s, check, single)
	local i = 1
	while i <= #s do
		check()
		local c = s:byte(i)
		local n = c < 128 and 0 or c < 194 and -1 or c < 224 and 1 or c < 240 and 2 or c < 245 and 3 or -1
		if n < 0 then return false end
		if n > 0 then
			c = c % 2^(6-n)
			for j = 1, n do
				local b = s:byte(i+j)
				if not b or b < 128 or b >= 192 then return false end
				c = c*64 + b-128
			end
			if n == 2 and c < 2048 or n == 3 and c < 65536 or c >= 55296 and c <= 57343 or c > 1114111 then return false end
		end
		if (c < 32 and (single or c ~= 10)) or c >= 127 and c < 160 then return false end
		i = i+n+1
	end
	return true
end

function W.Text(s, check, single)
	assert(text(s, check, single))
	return s
end

function W.Reader(s)
	local pos = 1
	local function take(n)
		assert(pos+n <= #s+1)
		pos = pos+n
		return s:sub(pos-n, pos-1)
	end
	local function uint(n)
		local v = 0
		for _ = 1, n do v, pos = v*256+s:byte(pos), pos+1 end
		return v
	end
	return uint, take, function() return pos == #s+1 end
end

local function finite(n) return type(n) == "number" and math.abs(n) < math.huge end
local function positive(n) return finite(n) and n > 0 end
local function boolean(b) return type(b) == "boolean" end
local function number(lo, hi)
	return function(n) return finite(n) and n >= lo and n <= hi and n % 1 == 0 end
end
local function str(max, single, nonblank)
	return function(s, check)
		return type(s) == "string" and #s <= max and (not nonblank or s:find("%S")) and text(s, check, single)
	end
end
local function one(...)
	local set = {}
	for _, v in ipairs({...}) do set[v] = true end
	return function(v) return set[v] == true end
end
local function either(...)
	local options = {...}
	return function(v, check, depth)
		for _, test in ipairs(options) do if test(v, check, depth) then return true end end
		return false
	end
end
local function optional(test)
	return function(v, check, depth) return v == nil or test(v, check, depth) end
end
local function list(test, min, max)
	return function(t, check, depth)
		if type(t) ~= "table" or depth > depthLimit or #t < min or #t > max then return false end
		local n = 0
		for k, v in pairs(t) do
			check()
			n = n+1
			if type(k) ~= "number" or k < 1 or k > #t or k%1 ~= 0 or not test(v, check, depth+1) then return false end
		end
		return n == #t
	end
end
local function record(fields, exclusive, relation)
	return function(t, check, depth)
		if type(t) ~= "table" or depth > depthLimit then return false end
		if exclusive then
			local found = 0
			for _, k in ipairs(exclusive) do if t[k] ~= nil then found = found+1 end end
			if found ~= 1 then return false end
		end
		for k in pairs(t) do if not fields[k] then return false end end
		for k, test in pairs(fields) do
			check()
			if not test(t[k], check, depth+1) then return false end
		end
		return not relation or relation(t)
	end
end

local function widget(v, check, depth, level)
	check()
	if depth > depthLimit or level > dataLimit then return false end
	if type(v) ~= "table" then
		return level > 0 and (finite(v) or boolean(v) or type(v) == "string" and text(v, check))
	end
	local n = 0
	for k, item in pairs(v) do
		n = n+1
		if #v > 0 then
			if level == 0 or type(k) ~= "number" or k < 1 or k > #v or k%1 ~= 0 then return false end
		elseif not key(k) then return false end
		if not widget(item, check, depth+1, level+1) then return false end
	end
	return #v == 0 or #v == n
end
local function data(v, check, depth) return widget(v, check, depth, 0) end
local slots
keys, kinds, slots, depthLimit, dataLimit, W.PanelChunk, W.Version, W.Paused = WC.WireCatalog(
	record, optional, list, either, one, str, number, boolean, finite, positive, key, data)

function W.Slot(conv) return slots[conv+1] end
W.PanelChunks = math.ceil(kinds.panel.cap / W.PanelChunk)

function W.Check(msg, carrier, check, size)
	local kind = type(msg) == "table" and kinds[msg.kind]
	return kind and kind.carriers[carrier] and (not size or size <= kind.cap)
		and kind.check(msg, check or noop, 0) or false
end

function W.Value(bytes, check)
	check = check or noop
	local uint, take, finished = W.Reader(bytes)
	local function value(depth)
		check()
		assert(depth <= depthLimit)
		local tag = uint(1)
		if tag <= 1 then return tag == 1 end
		if tag == 2 then return take(uint(2)) end
		if tag == 3 then
			local s = take(uint(1))
			assert(s:match("^[%d.eE+-]+$"))
			local v = tonumber(s)
			assert(finite(v))
			return v
		end
		if tag == 6 then
			local n = uint(1)
			assert(n >= 1 and n <= 7)
			local v = uint(n)
			assert(v < 2^53)
			return v
		end
		assert(tag == 4 or tag == 5)
		local out = {}
		for i = 1, uint(2) do
			local k = i
			if tag == 5 then
				local id = uint(1)
				k = id == 0 and take(uint(1)) or keys[id]
				assert(key(k) and out[k] == nil)
			end
			out[k] = value(depth+1)
		end
		return out
	end
	local msg = value(0)
	assert(finished())
	return msg
end
