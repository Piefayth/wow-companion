-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. All data addons of ours: the items' names (WowCompanion_Items), the
-- walking maps
-- (Compendium_Walk<instance map>, load on demand, built by tools/nav/ from the game client's own
-- terrain, buildings and models and written by tools/nav/pack.py), and other players' records
-- (Compendium_EGLink, Compendium_DropTables). Where no walking maps are installed (an instance
-- map they do not cover), the ground functions answer nothing, and every cell is ground; a tile
-- that cannot be told (a part that would not load) is ground too. tools/test_checklist.py holds
-- every other file of the addon to naming none. A map's addon is loaded when the map is first
-- asked about and a part of it when a tile in it is, one load a call and never in a fight; a tile
-- is read in slices, the last few kept; the reach is a walk over the maps' components and drops,
-- never cells, seeded from the fixed places and the player's walked points.
--   S.HasGround(inst)  whether walking maps of instance map inst are installed
--   S.Ground(inst, x, y, reach, ms)  the walking maps' tile holding world point x, y (x north,
--                    y west) of instance map inst: s (C * C bytes: 1 ground, 2 water swum, 0 neither:
--                    walls, slopes steeper than the game walks, the sea the game tires you in;
--                    with reach, 3 where no walk from where players are gets to any of it), x0, y0
--                    (the tile's least corner), cell size, C, spread (C * C bytes: the yards between
--                    the cell's highest and lowest surface counted), floors ({ [byte] = { z, ... } }:
--                    the heights of a cell's floors counted, surfaces more than 2 yd apart, for cells
--                    of more than one); false for a tile with nothing; nil when it cannot tell; true
--                    while the read, ms milliseconds a call, is not done or the maps not yet loaded
--                    (ask again). A cell's byte is s:byte(I * C + J + 1), I cells along x, J along y.
--   S.Reach(inst, points)  where walks get to on inst, for S.Ground: from the fixed places the
--                    maps were built with (the client's flight and transport nodes) and from the
--                    points ({ x, y, z, ze }: world points the player walked, z the height where
--                    known, ze its error); a handle whose .Step(ms) works that long and says whether
--                    it is done (nil: it cannot tell now)
--   S.Maps           { [inst] = { reach, drops, parts, tiles } }: what the walking maps' addons fill
--                    (tools/nav/pack.py says the bytes)
--   S.EGLink()       EG Link's Forever data (Compendium_EGLink, Efficient Games' players' records,
--                    CC BY 4.0): its raw table of one string a record (Claims.lua reads it); nil when
--                    that addon is not loaded. A claim of other players', never a record of ours.
--   S.DropTables()   Forever Drop Tables' counts (Compendium_DropTables, its players' corpses,
--                    CC BY-SA 4.0), the same way; nil when that addon is not loaded
--   S.Travel()       our own navigation's travel facts (WowCompanion_Travel's WC.Travel: the client's
--                    flight nodes and their names, the dungeon entrances) once loaded, else nil;
--                    S.TravelWaits() whether it is installed and unloaded, S.LoadTravel() loads it
--                    (out of a fight: the Compendium's background reader)
--   S.ItemName(id)   an item's name as WowCompanion_Items packs it (the game's own, in English: the
--                    server's row, else the client's table; tools/items.py); nil for one it does not
--                    hold, or when that addon is not loaded
local S = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Sources = S
S.Maps = {}

function S.EGLink()
	local d = CompendiumEGLink
	if type(d) == "table" and type(d.npc) == "table" and type(d.builds) == "table" then return d end
end
function S.DropTables()
	local d = CompendiumDropTables
	if type(d) == "table" and type(d.mob) == "table" and type(d.item) == "table" then return d end
end
-- our own navigation's travel facts (WowCompanion_Travel: its client tables' nodes' names and dungeon
-- entrances, WC.Travel.Data) once loaded, else nil (never loaded here: S.LoadTravel)
function S.Travel()
	local T = WC and WC.Travel
	return type(T) == "table" and T or nil
end
-- whether WowCompanion_Travel is installed and not yet loaded (it is load on demand)
function S.TravelWaits() return S.Travel() == nil and HarvestChecklist.Game.AddOnExists("WowCompanion_Travel") end
-- WowCompanion_Travel loaded, out of a fight (a load is one frame's work: the page's background reader
-- does it, never a draw); true when it was loaded now
function S.LoadTravel()
	if not S.TravelWaits() or InCombatLockdown() then return false end
	HarvestChecklist.Game.LoadAddOn("WowCompanion_Travel")
	return S.Travel() ~= nil
end
function S.ItemName(id)
	local d = WowCompanionItems
	if type(d) == "table" and type(d.Get) == "function" then return (d.Get(id)) end
end

local byte, char, floor, concat = string.byte, string.char, math.floor, table.concat
local TILE = 1600 / 3
local C = 128
local CS = TILE / C
local FLOOR = 2 -- yards: a cell's surfaces closer than this are one floor
local function Game() return HarvestChecklist.Game end

-- The maps of inst: its table, true while it cannot be loaded now (a fight), nil when none is
-- installed (its addon loaded, then its map-wide part unpacked: each a call of its own). Each
-- map is one addon, Compendium_Walk<inst> (its reach, drops, and which part holds each tile),
-- and its tiles a few more, Compendium_Walk<inst>_<part>, about 2 MB each (one loaded at a
-- time, when a tile in it is first asked for: a load is one frame's work).
local none = {}
local function maps(inst)
	local d = S.Maps[inst]
	if not d then
		if none[inst] then return nil end
		local name = "Compendium_Walk" .. inst
		if not Game().AddOnExists(name) then
			none[inst] = true
			return nil
		end
		if InCombatLockdown() then return true end
		Game().LoadAddOn(name)
		if not S.Maps[inst] then
			none[inst] = true
			return nil
		end
		return true
	end
	if not d.fixed then
		local fixed, drops, parts = Game().Inflate(d.reach), Game().Inflate(d.drops), Game().Inflate(d.parts)
		if not (fixed and drops and parts) then
			S.Maps[inst], none[inst] = nil, true
			return nil
		end
		d.fixed, d.dropBytes, d.dropCount, d.partOf, d.tried = fixed, drops, #drops / 8, parts, {}
		-- a call of its own: unpacked with a part's load after it, one call took 15 ms in game (2026-12-05)
		return true
	end
	return d
end
function S.HasGround(inst) return S.Maps[inst] ~= nil or (not none[inst] and Game().AddOnExists("Compendium_Walk" .. inst)) end

-- tile key's string: false where the maps hold nothing, true while its part is loaded (ask
-- again: one part a call, never in a fight), nil when its part would not load
local function tileSource(d, inst, key)
	local part = byte(d.partOf, key + 1)
	if part == 0 then return false end
	local src = d.tiles[key]
	if src then return src end
	if d.tried[part] then return nil end
	if InCombatLockdown() then return true end
	d.tried[part] = true
	Game().LoadAddOn("Compendium_Walk" .. inst .. "_" .. part)
	return true
end

-- a tile's bytes unpacked: { b, n, comps (the map's component of each local index) }, or nil
local function unpackTile(src)
	local b = Game().Inflate(src)
	if not b then return nil end
	local b1, b2, b3, b4 = byte(b, 1, 4)
	local n = b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
	local at = 16388 + 5 * n
	local m = byte(b, at + 1) + byte(b, at + 2) * 256
	local comps = {}
	for k = 1, m do
		local o = at + 2 + k
		comps[k] = byte(b, o) + byte(b, o + m) * 256 + byte(b, o + 2 * m) * 65536 + byte(b, o + 3 * m) * 16777216
	end
	return { b = b, n = n, comps = comps }
end

-- the uint32 at index k (1-based) of a list of count, laid as four byte planes from offset o
local function u32(s, o, count, k)
	return byte(s, o + k) + byte(s, o + count + k) * 256 + byte(s, o + 2 * count + k) * 65536 + byte(s, o + 3 * count + k) * 16777216
end
-- whether a walk from the fixed places or the handle's own points gets to component c
local function reached(d, reach, c) return reach.got[c] or byte(d.fixed, c + 1) > 0 end

-- Ground's reads: kept whole once done (the last few: the Compendium keeps what it reads itself,
-- Checklist's C.Ground and C.Walk, so these only hand a read to a second caller; a city tile's floors
-- are up to 1.5 MB, and 32 kept held 6 MB in the replay, 2026-12-05), and those under way
local done, doneOrder, working, workOrder = {}, {}, {}, {}
local KEEP, WORKING = 4, 8
-- the reads kept and under way (a memory probe through the strip walks them)
function S.Stores() return { done = done, working = working } end
local function remember(list, order, limit, id, v)
	list[id] = v
	order[#order + 1] = id
	while #order > limit do list[table.remove(order, 1)] = nil end
end

-- one read's cells from job.c on, until ms is spent: true when every cell is read
local function work(d, job, reach, ms)
	local t, b, n = job.t, job.t.b, job.t.n
	local comps, zat, kat, cat = t.comps, 16388, 16388 + 2 * n, 16388 + 3 * n
	local out, spread, floors = job.out, job.spread, job.floors
	local i, q = job.i, job.q
	local start = ms and debugprofilestop()
	for c = job.c, 16384 do
		local v, lo, hi, nf, missed, list = 0, nil, nil, 0, false, nil
		for _ = 1, byte(b, 4 + c) do
			i = i + 1
			q = (q + byte(b, zat + i) + byte(b, zat + n + i) * 256) % 65536
			if reach and not reached(d, reach, comps[byte(b, cat + i) + byte(b, cat + n + i) * 256 + 1]) then
				missed = true
			else
				local h = (q >= 32768 and q - 65536 or q) / 4
				local kind = byte(b, kat + i)
				if kind == 1 then v = 1 elseif v == 0 then v = 2 end
				if not hi or h - hi > FLOOR then
					nf = nf + 1
					if nf == 2 then list = { lo, h } elseif nf > 2 then list[nf] = h end
				end
				lo, hi = lo or h, h
			end
		end
		if v == 0 and missed then v = 3 end
		out[c] = v
		spread[c] = hi and hi > lo and math.min(255, floor(hi - lo)) or 0
		if list then floors[c] = list end
		if ms and c % 512 == 0 and c < 16384 and debugprofilestop() - start > ms then
			job.c, job.i, job.q = c + 1, i, q
			return false
		end
	end
	local a, s = {}, {}
	for k = 1, 16384, 4096 do
		a[#a + 1] = char(unpack(out, k, k + 4095))
		s[#s + 1] = char(unpack(spread, k, k + 4095))
	end
	job.s, job.spreadBytes = concat(a), concat(s)
	return true
end

function S.Ground(inst, x, y, reach, ms)
	local d = maps(inst)
	if d == nil or d == true then return d end
	local tx, ty = floor(32 - y / TILE), floor(32 - x / TILE)
	if tx < 0 or tx > 63 or ty < 0 or ty > 63 then return false end
	local src = tileSource(d, inst, ty * 64 + tx)
	if type(src) ~= "string" then return src end
	local x0, y0 = (31 - ty) * TILE, (31 - tx) * TILE
	local id = inst .. ":" .. (ty * 64 + tx) .. ":" .. (reach and reach.id or 0)
	local job = done[id]
	if not job then
		job = working[id]
		if not job then
			local t = unpackTile(src)
			if not t then return nil end
			job = { t = t, c = 1, i = 0, q = 0, out = {}, spread = {}, floors = {} }
			remember(working, workOrder, WORKING, id, job)
		end
		if not work(d, job, reach, ms) then return true end
		working[id] = nil
		job.t, job.out, job.spread = nil, nil, nil
		remember(done, doneOrder, KEEP, id, job)
	end
	return job.s, x0, y0, CS, C, job.spreadBytes, job.floors
end

-- A point seeds the components of the floor it stood on: the cell's one floor its height allows
-- (within ze of the floor's surfaces; every floor when it has no height). A cell where more than
-- one floor is allowed does not say which, and seeds nothing.
local function seedTile(t, cells, into)
	local b, n, comps = t.b, t.n, t.comps
	local zat, cat = 16388, 16388 + 3 * n
	local i, q = 0, 0
	for c = 1, 16384 do
		local cnt = byte(b, 4 + c)
		local want = cells[c]
		if want and cnt > 0 then
			local hs, cs = {}, {}
			for k = 1, cnt do
				i = i + 1
				q = (q + byte(b, zat + i) + byte(b, zat + n + i) * 256) % 65536
				hs[k] = (q >= 32768 and q - 65536 or q) / 4
				cs[k] = comps[byte(b, cat + i) + byte(b, cat + n + i) * 256 + 1]
			end
			for _, p in ipairs(want) do
				local first, last, from = nil, nil, 1
				local ok = true
				for k = 1, cnt + 1 do
					if k > cnt or (k > 1 and hs[k] - hs[k - 1] > FLOOR) then
						-- the floor of surfaces from .. k - 1
						if not p.z or (p.z >= hs[from] - p.ze and p.z <= hs[k - 1] + p.ze) then
							if first then ok = false end
							first, last = from, k - 1
						end
						from = k
					end
				end
				if ok and first then
					for k = first, last do into[#into + 1] = cs[k] end
				end
			end
		else
			for _ = 1, cnt do
				i = i + 1
				q = (q + byte(b, zat + i) + byte(b, zat + n + i) * 256) % 65536
			end
		end
	end
end

local reaches = 0
function S.Reach(inst, points)
	if maps(inst) == nil then return nil end
	reaches = reaches + 1
	-- the points by tile and cell
	local tiles, order = {}, {}
	for _, p in ipairs(points) do
		local tx, ty = floor(32 - p.y / TILE), floor(32 - p.x / TILE)
		if tx >= 0 and tx < 64 and ty >= 0 and ty < 64 then
			local key = ty * 64 + tx
			local I, J = floor((p.x - (31 - ty) * TILE) / CS), floor((p.y - (31 - tx) * TILE) / CS)
			local cells = tiles[key]
			if not cells then
				cells = {}
				tiles[key] = cells
				order[#order + 1] = key
			end
			local cell = I * C + J + 1
			cells[cell] = cells[cell] or {}
			table.insert(cells[cell], { z = p.z, ze = p.ze or 0 })
		end
	end
	local handle = { id = reaches, got = {} }
	local seeds, at, failed = {}, 1, false
	function handle.Step(ms)
		if failed then return nil end
		local d = maps(inst)
		if d == true then return false end
		if not d then
			failed = true
			return nil
		end
		local start = debugprofilestop()
		while at <= #order do
			local src = tileSource(d, inst, order[at])
			if src == true then return false end
			local t = src and unpackTile(src)
			if t then seedTile(t, tiles[order[at]], seeds) end
			at = at + 1
			if ms and at <= #order and debugprofilestop() - start > ms then return false end
		end
		-- every component the points stand on that no walk from a fixed place gets to, and
		-- what falls from those lead to (the drops, sorted by the component left)
		local got, queue, head = handle.got, {}, 1
		for _, c in ipairs(seeds) do
			if not got[c] and byte(d.fixed, c + 1) == 0 then
				got[c] = true
				queue[#queue + 1] = c
			end
		end
		local drops, count = d.dropBytes, d.dropCount
		while head <= #queue do
			local c = queue[head]
			head = head + 1
			local lo, hi = 1, count + 1
			while lo < hi do
				local mid = floor((lo + hi) / 2)
				if u32(drops, 0, count, mid) < c then lo = mid + 1 else hi = mid end
			end
			while lo <= count and u32(drops, 0, count, lo) == c do
				local to = u32(drops, 4 * count, count, lo)
				if not got[to] and byte(d.fixed, to + 1) == 0 then
					got[to] = true
					queue[#queue + 1] = to
				end
				lo = lo + 1
			end
		end
		seeds, order = {}, {}
		return true
	end
	return handle
end
