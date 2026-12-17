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
local reader, validate = Wire.Reader, Wire.Text

-- Only a complete revision can enter the panel handler.
local function chunk(e, conv, slot, rev, uint, take, check)
	local idx, chunks, n = uint(1), uint(1), uint(2)
	assert(rev > 0 and idx < chunks and chunks <= Wire.PanelChunks)
	assert(n > 0 and n <= Wire.PanelChunk and (idx+1 == chunks or n == Wire.PanelChunk))
	local part = e.panels[conv]
	if idx == 0 then
		part = { rev = rev, count = chunks }
		e.panels[conv] = part
	end
	local bytes = take(n)
	if not part or rev ~= part.rev or part.count ~= chunks or idx ~= #part then
		e.panels[conv] = nil
		return {gap = true}
	end
	part[idx+1] = bytes
	if #part < chunks then return end
	e.panels[conv] = nil
	local msg = Wire.Value(table.concat(part), check)
	assert(msg.kind == "panel" and msg.slot == slot and msg.rev == rev and Wire.Check(msg, "Stream", check))
	return msg
end

-- Immutable FSB2 destinations, independent of tab order and status delivery.
local original = { "", "l1", "l2", "r1", "r2", "quick" }
local function records(body, e, check)
	local uint, take, finished = reader(body)
	local count, views = uint(1)-0x80, {}
	assert(count >= 1 and count <= 18)
	e.seen, e.panels = e.seen or {}, e.panels or {}
	for i = 1, count do
		check()
		local kind, conv, high = uint(1), uint(1), uint(4)
		assert(kind <= 2 and conv < 255 and high <= 0x1fffff)
		local lead = high*4294967296 + uint(4)
		local slot = original[conv+1] or ("c" .. (conv - 5))
		local v
		if kind == 2 then
			v = chunk(e, conv, slot, lead, uint, take, check)
		else
			local attempt, round, revision = uint(4), uint(4), uint(4)
			assert(revision > 0 and lead > 0 and attempt > 0)
			v = { kind = kind, slot = slot, lead = lead, attempt = attempt, round = round, revision = revision }
		end
		if kind == 0 then
			assert(not e.seen[conv])
			e.seen[conv] = true
			v.phase, v.tool, v.tool_event = uint(1), uint(1), uint(1)
			v.active_tools, v.active_helpers, v.total_steps = uint(2), uint(2), uint(2)
			assert(v.phase <= 8 and v.tool <= 7 and v.tool_event <= 3)
			assert((v.tool == 0) == (v.tool_event == 0) and v.active_tools <= math.min(256, v.total_steps))
			local a, b, c, n = uint(1), uint(1), uint(1), uint(1)
			assert(a <= 160 and b <= 112 and c <= 140 and n == math.min(8, v.total_steps))
			if v.tool_event > 0 then
				assert(a > 0 and a <= 64)
				if v.tool_event == 1 then assert(v.active_tools > 0)
				else assert(v.total_steps > v.active_tools) end
			end
			v.detail = validate(take(a), check, true)
			v.caption = validate(take(b), check, true)
			v.thought = validate(take(c), check, true)
			v.steps = {}
			local helpers = 0
			for j = 1, n do
				local tool, status, secs, len = uint(1), uint(1), uint(2), uint(1)
				assert(tool >= 1 and tool <= 7 and status >= 1 and status <= 3 and len >= 1 and len <= 64)
				assert((status == 1) == (j <= v.active_tools))
				if status == 1 and tool == 6 then helpers = helpers+1 end
				local label = validate(take(len), check, true)
				local step = { tool = tool, status = status, secs = secs, label = label }
				if tool == 6 then
					local id, role = label:match("^#([1-9]%d*) (.+)$")
					if id then
						step.id = tonumber(id)
						assert(step.id <= 4294967295)
						local split = role:find(" · ", 1, true)
						step.label = split and role:sub(1, split - 1) or role
						if split then step.child = role:sub(split + #" · ") end
					end
				end
				v.steps[j] = step
			end
			assert(v.active_helpers >= helpers and v.active_helpers <= helpers + math.max(0, v.active_tools-n))
		elseif kind == 1 then
			local flags, offset, total, n = uint(1), uint(2), uint(2), uint(2)
			assert(flags <= 1 and total <= 16384 and offset+n <= total and (n > 0 or total == 0))
			v.offset, v.total, v.omitted = offset, total, flags == 1
			v.text = validate(take(n), check)
		end
		views[#views+1] = v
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
	return records(body, e, check)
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
