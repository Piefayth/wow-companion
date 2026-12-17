-- C_EncodingUtil's CBOR for the Lua-only runtimes (tools/luagame.py, crates/wc-nav): WoWSim's own is
-- native (cbor.rs), as the game's is, and tests/lua.rs holds the two to the same bytes.
local char, floor, frexp = string.char, math.floor, math.frexp
-- each piece put at out[n + 1], the new n returned (a call and a length a piece were most of a checkpoint's
-- write); a head of one byte made once
local ONE = {}
for b = 0, 255 do ONE[b] = char(b) end
local function head(major, v, out, n)
	local m = major * 32
	n = n + 1
	if v < 24 then out[n] = ONE[m + v]
	elseif v < 256 then out[n] = char(m + 24, v)
	elseif v < 65536 then out[n] = char(m + 25, floor(v / 256), v % 256)
	elseif v < 4294967296 then
		out[n] = char(m + 26, floor(v / 16777216), floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
	else
		local hi, lo = floor(v / 4294967296), v % 4294967296
		out[n] = char(m + 27, floor(hi / 16777216), floor(hi / 65536) % 256, floor(hi / 256) % 256, hi % 256,
			floor(lo / 16777216), floor(lo / 65536) % 256, floor(lo / 256) % 256, lo % 256)
	end
	return n
end
-- v as an IEEE double, its bytes high first
local function double(v, out, n)
	local sign, e, m = 0, 0, 0
	if v < 0 or (v == 0 and 1 / v < 0) then sign, v = 128, -v end
	if v ~= v then e, m = 2047, 2 ^ 51
	elseif v == math.huge then e = 2047
	elseif v ~= 0 then
		local f, x = frexp(v) -- v = f * 2^x, f in [0.5, 1)
		e = x + 1022
		if e <= 0 then m, e = f * 2 ^ (52 + e), 0 -- subnormal
		else m = (f * 2 - 1) * 2 ^ 52 end
	end
	local bytes = {}
	for i = 8, 3, -1 do bytes[i] = m % 256; m = floor(m / 256) end
	bytes[2] = (e % 16) * 16 + m
	bytes[1] = sign + floor(e / 16)
	n = n + 1
	out[n] = char(0xfb, unpack(bytes))
	return n
end
-- a table whose keys are 1..n an array, any other a map
local TRUE, FALSE, NIL = char(0xf5), char(0xf4), char(0xf6)
local function encode(v, out, n)
	local t = type(v)
	if t == "table" then
		local count, most = 0, 0
		for k in pairs(v) do
			count = count + 1
			if most and type(k) == "number" and k >= 1 and k % 1 == 0 then if k > most then most = k end else most = nil end
		end
		if count > 0 and most == count then
			n = head(4, count, out, n)
			for i = 1, count do n = encode(v[i], out, n) end
		else
			n = head(5, count, out, n)
			for k, x in pairs(v) do n = encode(x, out, encode(k, out, n)) end
		end
	elseif t == "string" then
		n = head(3, #v, out, n) + 1
		out[n] = v
	elseif t == "number" then
		if v % 1 == 0 and v >= -9007199254740992 and v <= 9007199254740992 then
			if v >= 0 then n = head(0, v, out, n) else n = head(1, -1 - v, out, n) end
		else n = double(v, out, n) end
	else
		n = n + 1
		out[n] = t == "boolean" and (v and TRUE or FALSE) or NIL
	end
	return n
end
-- CBOR read back: an array a list, a map a table, a byte or text string a string, a float the double
-- its bits are (a Lua literal made in Python and compiled, its earlier stand-in, was most of load_all's
-- minute: 12 s making 61 MB of literal and 5 compiling it)
local byte, sub, ldexp, floor = string.byte, string.sub, math.ldexp, math.floor
-- n bytes at i (at most four) as an unsigned number, high first
local function bits(s, i, n)
	local v = 0
	for k = i, i + n - 1 do v = v * 256 + byte(s, k) end
	return v
end
-- an IEEE float of n bytes (2, 4, 8) at i: its exponent's and mantissa's widths and the bias
local FLOATS = { [2] = { 5, 10, 15 }, [4] = { 8, 23, 127 }, [8] = { 11, 52, 1023 } }
local function float(s, i, n)
	local e, m, bias = FLOATS[n][1], FLOATS[n][2], FLOATS[n][3]
	local hi = byte(s, i)
	local sign = hi >= 128 and -1 or 1
	local exp, man
	if n == 8 then
		-- (the mantissa's 52 bits whole, exact in a double)
		exp = (hi % 128) * 16 + floor(byte(s, i + 1) / 16)
		man = (byte(s, i + 1) % 16) * 2 ^ 48 + bits(s, i + 2, 2) * 2 ^ 32 + bits(s, i + 4, 4)
	else
		local whole = bits(s, i, n)
		exp = floor(whole / 2 ^ m) % 2 ^ e
		man = whole % 2 ^ m
	end
	if exp == 2 ^ e - 1 then return man == 0 and sign / 0 or 0 / 0 end
	if exp == 0 then return sign * ldexp(man, 1 - bias - m) end
	return sign * ldexp(man + 2 ^ m, exp - bias - m)
end
local SIMPLE = { [20] = false, [21] = true }
local function decode(s)
	local i = 1
	local function item()
		local first = byte(s, i)
		local major, info = math.floor(first / 32), first % 32
		i = i + 1
		if major == 7 then
			if info >= 25 and info <= 27 then
				local n = 2 ^ (info - 24)
				local v = float(s, i, n)
				i = i + n
				return v
			end
			return SIMPLE[info] -- (22, 23: nil)
		end
		local v = info
		if info == 27 then
			-- (past 2^53 a double holds it rounded: its halves summed once, a negative's one added first)
			local hi, lo = bits(s, i, 4), bits(s, i + 4, 4)
			i = i + 8
			if major == 1 then return -(hi * 2 ^ 32 + (lo + 1)) end
			v = hi * 2 ^ 32 + lo
		elseif info >= 24 then
			local n = 2 ^ (info - 24)
			v = bits(s, i, n)
			i = i + n
		end
		if major == 0 then return v
		elseif major == 1 then return -1 - v
		elseif major <= 3 then
			local str = sub(s, i, i + v - 1)
			i = i + v
			return str
		elseif major == 4 then
			local t = {}
			for k = 1, v do t[k] = item() end
			return t
		elseif major == 5 then
			local t = {}
			for _ = 1, v do
				local k = item()
				t[k] = item()
			end
			return t
		end
		return item() -- a tag: the item after it is the item
	end
	return item()
end
local function serialize(v) local out={} encode(v,out,0) return table.concat(out) end
