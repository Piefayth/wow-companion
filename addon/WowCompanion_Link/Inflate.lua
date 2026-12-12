-- RFC 1950/1951 for one bounded snapshot. Each decoder owns its suspended
-- stack. Dropping the thread releases the bit buffer, trees and pending copy.
local I = WC.Kept("Link/Inflate")
WC.Inflate = I
local floor = math.floor

-- resume catches faults inside the thread, so no yield crosses a pcall.
function I.Task(run)
	return coroutine.create(function(deadline)
		local function check()
			while debugprofilestop() >= deadline do deadline = coroutine.yield() end
		end
		check()
		local result = run(check)
		check()
		return result
	end)
end

function I.Step(task, deadline)
	local ok, result = coroutine.resume(task, deadline)
	if not ok then return "reject", result end
	if coroutine.status(task) == "dead" then return "done", result end
	return "pending"
end

-- Canonical codes ordered by length, then symbol number.
local function tree(lengths, start, n, complete, check)
	local counts, symbols, left, longest = {}, {}, 1, 0
	for i = 1, n do
		check()
		local size = lengths[start + i]
		if size > 0 then
			local t = symbols[size] or {}
			t[#t + 1] = i - 1
			symbols[size], counts[size] = t, #t
			longest = math.max(longest, size)
		end
	end
	for i = 1, longest do
		check()
		counts[i] = counts[i] or 0
		left = 2 * left - counts[i]
		assert(left >= 0)
	end
	assert(left == 0 or (not complete and longest <= 1))
	return function(bits)
		local code = 0
		for i = 1, longest do
			code = code * 2 + bits(1)
			if code < counts[i] then return symbols[i][code + 1] end
			code = code - counts[i]
		end
		error("invalid Huffman code")
	end
end

local lit, dist = {}, {}
for i = 0, 287 do lit[i+1] = i < 144 and 8 or i < 256 and 9 or i < 280 and 7 or 8 end
for i = 1, 32 do dist[i] = 5 end
local function loaded() end
local fixedLit, fixedDist = tree(lit, 0, 288, true, loaded), tree(dist, 0, 32, true, loaded)
local order = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}

local function dynamic(bits, check)
	local nl, nd, nc = bits(5)+257, bits(5)+1, bits(4)+4
	assert(nl <= 286)
	local sizes, lengths = {}, {}
	for i, symbol in ipairs(order) do
		check()
		sizes[symbol+1] = i <= nc and bits(3) or 0
	end
	local read = tree(sizes, 0, 19, true, check)
	while #lengths < nl + nd do
		check()
		local size, count = read(bits), 1
		if size == 16 then
			size, count = assert(lengths[#lengths]), bits(2)+3
		elseif size == 17 then
			size, count = 0, bits(3)+3
		elseif size == 18 then
			size, count = 0, bits(7)+11
		end
		assert(#lengths + count <= nl + nd)
		for _ = 1, count do check() lengths[#lengths+1] = size end
	end
	assert(lengths[257] > 0)
	return tree(lengths, 0, nl, false, check), tree(lengths, nl, nd, false, check)
end

local lengths = {3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local function inflate(s, limit, check)
	assert(type(s) == "string" and #s <= 1035 and limit >= 1 and limit <= 1024 and limit % 1 == 0)
	local cmf, flg = s:byte(1,2)
	assert(cmf % 16 == 8 and cmf <= 120 and floor(flg/32)%2 == 0 and (cmf*256+flg)%31 == 0)
	local pos, buf, left = 3, 0, 0
	local function bits(n)
		while left < n do
			assert(pos <= #s-4)
			buf, left, pos = buf + s:byte(pos)*2^left, left+8, pos+1
		end
		local v = buf % 2^n
		buf, left = floor(buf/2^n), left-n
		return v
	end
	local out, last = {}
	repeat
		check()
		last = bits(1)
		local kind = bits(2)
		assert(kind ~= 3)
		if kind == 0 then
			buf, left = 0, 0
			local n = bits(16)
			assert(bits(16)+n == 65535 and #out+n <= limit)
			for i = 1, n do
				if i % 16 == 1 then check() end
				out[#out+1] = bits(8)
			end
		else
			local literal, distance = fixedLit, fixedDist
			if kind == 2 then literal, distance = dynamic(bits, check) end
			while true do
				check()
				local v = literal(bits)
				if v == 256 then break end
				if v < 256 then
					assert(#out < limit)
					out[#out+1] = v
				else
					assert(v <= 285)
					local n = lengths[v-256]
					if v >= 265 and v < 285 then n = n + bits(floor((v-261)/4)) end
					check()
					local d = distance(bits)
					assert(d < 30 and #out+n <= limit)
					local extra = math.max(0, floor(d/2)-1)
					local back = d < 4 and d+1 or (2+d%2)*2^extra+1+bits(extra)
					assert(back <= #out and back <= 2^(floor(cmf/16)+8))
					for i = 1, n do
						if i % 16 == 1 then check() end
						out[#out+1] = out[#out+1-back]
					end
				end
			end
		end
	until last == 1
	assert(pos == #s-3 and #out == limit)
	local a, b = 1, 0
	for i, v in ipairs(out) do
		if i % 16 == 1 then check() end
		a = (a+v)%65521
		b = (b+a)%65521
		out[i] = string.char(v)
	end
	local p,q,r,t = s:byte(pos,pos+3)
	assert(b == p*256+q and a == r*256+t)
	return table.concat(out)
end

function I.Start(wire, plainLen)
	return I.Task(function(check) return inflate(wire, plainLen, check) end)
end

-- The frame decoder runs inside its own task with the same deadline.
I.Decode = inflate
