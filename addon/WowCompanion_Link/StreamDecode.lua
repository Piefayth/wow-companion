-- A decoder retains one font binding for its whole lifetime. No bytes from
-- an unverified frame leave this file.
local D = WC.Kept("Link/StreamDecode")
WC.StreamDecode = D
local floor, xor, shift = math.floor, bit.bxor, bit.rshift
local crc, pairsOfGlyphs = {}, {}
for i = 0, 255 do
	local c = i
	for _ = 1, 8 do
		c = c % 2 == 1 and xor(shift(c, 1), 0xedb88320) or shift(c, 1)
	end
	crc[i] = c
end
for i = 0, 1045 do
	pairsOfGlyphs[i] = string.char(238, 128 + floor(i/64), 128 + i%64, 238, 128, 130)
end

-- Minimal UTF-8, scalar values only. Text stays literal through the transport.
local function validate(s, check)
	local i = 1
	while i <= #s do
		check()
		local c = s:byte(i)
		local n = c < 128 and 0 or c < 194 and -1 or c < 224 and 1 or c < 240 and 2 or c < 245 and 3 or -1
		assert(n >= 0)
		if n > 0 then
			c = c % 2^(6-n)
			for j = 1, n do
				local b = s:byte(i+j)
				assert(b >= 128 and b < 192)
				c = c*64 + b-128
			end
			assert((n ~= 2 or c >= 2048) and (n ~= 3 or c >= 65536))
			assert((c < 55296 or c > 57343) and c <= 1114111)
		end
		assert(c == 10 or (c >= 32 and (c < 127 or c >= 160)))
		i = i+n+1
	end
	return s
end

local function reader(s)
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

local function records(body, seen, check)
	local uint, take, finished = reader(body)
	local count, views = uint(1), {}
	assert(count >= 1 and count <= 6)
	for i = 1, count do
		check()
		local conv, phase, tool, flags = uint(1), uint(1), uint(1), uint(1)
		assert(conv <= 5 and not seen[conv] and phase <= 8 and tool <= 7 and flags < 8)
		assert((tool == 0) == (flags % 4 == 0))
		seen[conv] = true
		local tools, helpers, high = uint(2), uint(2), uint(4)
		assert(helpers <= tools and high <= 0x1fffff)
		local lead = high*4294967296 + uint(4)
		check()
		local attempt, round, revision = uint(4), uint(4), uint(4)
		assert(lead > 0 and attempt > 0 and revision > 0)
		local a, b, c = uint(2), uint(2), uint(2)
		assert(a <= 160 and b <= 696 and c <= 112)
		views[i] = {
			slot = WC.Conversations.list[conv+1], phase = phase, tool = tool, tool_event = flags % 4,
			omitted = flags >= 4, active_tools = tools, active_helpers = helpers, lead = lead,
			attempt = attempt, round = round, revision = revision,
			detail = validate(take(a), check), preview = validate(take(b), check), caption = validate(take(c), check),
		}
	end
	assert(finished())
	return views
end

local function decode(e, meter, check)
	local function width(i)
		check()
		meter:SetText(pairsOfGlyphs[i])
		local w = meter:GetStringWidth()
		assert(w > 0 and w < math.huge)
		return w
	end
	local low, high = width(0), width(1)
	local step = (high-low)/255
	assert(step > 0)
	local pos, sum = 3, 0xffffffff
	local function read(n, signed)
		local bytes = {}
		for i = 1, n do
			local v = floor((width(pos)-low)/step+0.5)
			assert(v >= 0 and v <= 255)
			pos, bytes[i] = pos+1, string.char(v)
			if signed then sum = xor(shift(sum,8), crc[xor(sum%256,v)]) end
		end
		return table.concat(bytes)
	end
	if e.calibration then
		for i = 0, 255 do assert(read(1, true):byte() == i) end
		assert(read(4) == "\041\005\140\115" and bit.bnot(sum)%4294967296 == 0x29058c73)
		return {}
	end
	local magic = read(4, true)
	if magic == "\0\0\0\0" then error("blank", 0) end
	assert(magic == "FSB2")
	local uint = reader(read(15, true))
	local flags, gen, seq, slot, last = uint(1), uint(4), uint(2), uint(2), uint(2)
	local plain, n = uint(2), uint(2)
	assert(flags < 4 and gen == e.generation and seq == e.seq and slot == e.slot)
	assert(slot <= last and last <= math.min(slot+5, e.capacity) and (not e.last or e.last == last))
	assert((flags >= 2) == (slot < last) and plain >= 1 and plain <= 1024 and n >= 1 and n <= 1020)
	assert(n <= plain and (flags%2 == 1) == (n < plain))
	local body = read(n, true)
	local checksum = reader(read(4))
	assert(checksum(4) == bit.bnot(sum)%4294967296)
	e.last = last
	if n < plain then body = WC.Inflate.Decode(body, plain, check) end
	return records(body, e.seen or {}, check)
end

function D.Start(expected, meter, font)
	-- On Forever 1.60.1, Font:SetFont() returns nil on success (false on rejection); verify via meter:GetFont().
	assert(font:SetFont(expected.path, 64, "") ~= false)
	meter:SetFontObject(font)
	local path, size = meter:GetFont()
	assert(type(path) == "string" and path:lower() == expected.path:lower() and type(size) == "number" and math.abs(size - 64) < 0.1)
	return WC.Inflate.Task(function(check) return decode(expected, meter, check) end)
end

function D.Step(task, deadline)
	return WC.Inflate.Step(task, deadline)
end
