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

local Wire = WC.Wire
local reader = Wire.Reader

local function apply(bytes, old, check)
	local uint, take, finished = reader(bytes)
	local parts, size = {}, 0
	while not finished() do
		check()
		local op, n = uint(1), uint(2)
		assert(n > 0 and size+n <= 65535)
		if op == 0 then
			parts[#parts+1] = take(n)
		elseif op == 1 then
			assert(old and size+n <= #old)
			parts[#parts+1] = old:sub(size+1, size+n)
		else
			assert(op == 2)
			parts[#parts+1] = take(1):rep(n)
		end
		size = size+n
	end
	return table.concat(parts)
end

-- A watch owns one completed value per stream key. Parts can interleave
-- across frames and bells. A missing prefix or base requests a snapshot.
local function assembler()
	local latest, complete, partial = {}, {}, {}
	return function(body, slot, check)
		local uint, take, finished = reader(body)
		local deliveries, pos = {}, slot*1024
		while not finished() do
			check()
			local id, base, at, total, n = uint(4), uint(4), uint(2), uint(2), uint(2)
			assert(id > base and n > 0 and at+n <= total)
			local bytes = take(n)
			if at == 0 then
				assert(id == pos)
				partial[id] = { base = base, total = total, at = 0 }
			else
				assert(id < pos)
			end
			pos = pos+14+n
			local p = partial[id]
			if not p or base > 0 and not complete[base] then
				partial[id] = nil
				deliveries[#deliveries+1] = false
			else
				assert(p.at == at and p.total == total and p.base == base)
				p[#p+1], p.at = bytes, at+n
				if p.at == total then
					partial[id] = nil
					local payload = apply(table.concat(p), complete[base], check)
					local msg = Wire.Value(payload, check)
					local send = WC.Link.Dispatch(msg, "Stream", "stream", check, #payload)
					local key = msg.kind .. "/" .. (msg.slot or "")
					local previous = latest[key]
					assert(base == 0 or previous == base)
					if previous then complete[previous] = nil end
					latest[key], complete[id] = id, payload
					deliveries[#deliveries+1] = send
				end
			end
		end
		return deliveries
	end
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
	assert(slot <= last and last <= e.capacity and (not e.last or e.last == last))
	assert((flags >= 2) == (slot < last) and plain >= 1 and plain <= 1024 and n >= 1 and n <= 1020)
	assert(n <= plain and (flags%2 == 1) == (n < plain))
	local body = read(n, true)
	local checksum = reader(read(4))
	assert(checksum(4) == bit.bnot(sum)%4294967296)
	e.last = last
	if n < plain then body = WC.Inflate.Decode(body, plain, check) end
	e.records = e.records or assembler()
	return e.records(body, slot, check)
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
