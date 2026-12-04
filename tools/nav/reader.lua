-- Our walking maps read back (tools/nav/pack.py writes them): the part an engine addon of ours would be built on,
-- kept beside the packer so the test holds the two to each other and times it under Lua 5.1, the game's.
--   R.Tile(map, tx, ty) -> nil where the map has no surface there, else { n, counts (16384 bytes: a cell's surfaces),
--       first ([cell + 1] = the index of the cell's first surface), z ([i] yards), kind ([i] 1 ground, 2 water),
--       comp ([i] the map's component) }; cell = I * 128 + J, I cells along x and J along y from the tile's least corner
--   R.Reach(map, comps) -> { [component] = true } for every component a walk from the fixed places gets to (walked to
--       or by a drop) and, with comps (a list of components, the ones the player's own points stand on), from those
--   R.Ground(map, tx, ty, reach) -> s, spread, floors as Sources.lua's S.Ground hands them on
-- Needs C_EncodingUtil.DecodeBase64 and DecompressString (the game's; the test gives Python's).
local R = {}
local byte, char, floor, concat = string.byte, string.char, math.floor, table.concat

local function raw(s)
	return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), Enum.CompressionMethod.Zlib)
end

function R.Tile(map, tx, ty)
	local D = HarvestNavData and HarvestNavData[map]
	local s = D and D.tiles[ty * 64 + tx]
	if not s then return nil end
	local b = raw(s)
	local b1, b2, b3, b4 = byte(b, 1, 4)
	local n = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	local t = { n = n, counts = b:sub(5, 16388), first = {}, z = {}, kind = {}, comp = {} }
	local at = 16388
	local first, counts, i = t.first, t.counts, 1
	for c = 1, 16384 do
		first[c] = i
		i = i + byte(counts, c)
	end
	local z, q = t.z, 0
	for k = 1, n do
		q = (q + byte(b, at + k) + byte(b, at + n + k) * 256) % 65536
		z[k] = (q >= 32768 and q - 65536 or q) / 4
	end
	at = at + 2 * n
	local kind = t.kind
	for k = 1, n do kind[k] = byte(b, at + k) end
	at = at + n
	local m = byte(b, at + 2 * n + 1) + byte(b, at + 2 * n + 2) * 256
	local cat = at + 2 * n + 2
	local comps = {}
	for k = 1, m do
		comps[k] = byte(b, cat + k) + byte(b, cat + m + k) * 256 + byte(b, cat + 2 * m + k) * 65536 + byte(b, cat + 3 * m + k) * 16777216
	end
	local comp = t.comp
	for k = 1, n do comp[k] = comps[byte(b, at + k) + byte(b, at + n + k) * 256 + 1] end
	return t
end

-- the map's part, read once: reach (a string, a byte a component) and the drops as lists by the component left
local function whole(map)
	local D = HarvestNavData[map]
	if not D.read then
		local d = raw(D.drops)
		local n = #d / 8
		local out = {}
		for k = 1, n do
			local a = byte(d, k) + byte(d, n + k) * 256 + byte(d, 2 * n + k) * 65536 + byte(d, 3 * n + k) * 16777216
			local o = 4 * n
			local to = byte(d, o + k) + byte(d, o + n + k) * 256 + byte(d, o + 2 * n + k) * 65536 + byte(d, o + 3 * n + k) * 16777216
			local list = out[a]
			if list then list[#list + 1] = to else out[a] = { to } end
		end
		D.read = { reach = raw(D.reach), drops = out }
	end
	return D.read
end

function R.Reach(map, comps)
	local W = whole(map)
	local got, queue = {}, {}
	for _, c in ipairs(comps or {}) do
		if not got[c] then
			got[c] = true
			queue[#queue + 1] = c
		end
	end
	local head = 1
	while head <= #queue do
		local list = W.drops[queue[head]]
		head = head + 1
		if list then
			for i = 1, #list do
				local c = list[i]
				if not got[c] then
					got[c] = true
					queue[#queue + 1] = c
				end
			end
		end
	end
	local fixed = W.reach
	return setmetatable(got, { __index = function(_, c) return byte(fixed, c + 1) > 0 end })
end

function R.Ground(map, tx, ty, reach)
	local t = R.Tile(map, tx, ty)
	if not t then return false end
	local out, spread, floors = {}, {}, {}
	local first, z, kind, comp, counts = t.first, t.z, t.kind, t.comp, t.counts
	for c = 1, 16384 do
		local v, lo, hi, n, missed, list = 0, nil, nil, 0, false, nil
		local i0 = first[c]
		for i = i0, i0 + byte(counts, c) - 1 do
			if reach and not reach[comp[i]] then
				missed = true
			else
				if kind[i] == 1 then v = 1 elseif v == 0 then v = 2 end
				local h = z[i]
				-- surfaces of one level (two components a wall parts) are one floor
				if not hi or h - hi > 2 then
					n = n + 1
					if n == 2 then list = { lo, h } elseif n > 2 then list[n] = h end
				end
				lo, hi = lo or h, h
			end
		end
		if v == 0 and missed then v = 3 end
		out[c] = v
		spread[c] = hi and hi > lo and math.min(255, floor(hi - lo)) or 0
		if list then floors[c] = list end
	end
	local parts, sp = {}, {}
	for i = 1, 16384, 4096 do
		parts[#parts + 1] = char(unpack(out, i, i + 4095))
		sp[#sp + 1] = char(unpack(spread, i, i + 4095))
	end
	return concat(parts), concat(sp), floors
end

return R
