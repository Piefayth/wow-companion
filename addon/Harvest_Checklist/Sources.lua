-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. All addons of ours: the items' names (WowCompanion_Items), the
-- journal (Harvest's schema, chunks, live records and character ID), walking maps
-- (WowCompanion_Travel's reader of them, Walk.lua, loaded here out of a fight), and other
-- players' records (Compendium_EGLink, Compendium_DropTables). Where no walking maps are installed (an
-- instance map they do not cover, or no WowCompanion_Travel), the ground functions answer nothing, and
-- every cell is ground; a tile that cannot be told (a part that would not load) is ground too.
-- tools/test_checklist.py holds every other file of the addon to naming none. A tile is read in
-- slices, the last few kept; the reach is a walk over the maps' components and drops, never cells,
-- seeded from the fixed places and the player's walked points.
--   S.HasGround(inst)  whether walking maps of instance map inst are installed (while
--                    WowCompanion_Travel is not yet loaded, whether it is)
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
--                    One call with ms: a load (the maps' own: Walk.lua), or the tile's bytes inflated
--                    and nothing else, or cells read until ms is past, the clock asked every 512.
--   S.Reach(inst, points)  where walks get to on inst, for S.Ground: from the fixed places the
--                    maps were built with (the client's flight and transport nodes) and from the
--                    points ({ x, y, z, ze }: world points the player walked, z the height where
--                    known, ze its error); a handle whose .Step(ms) works that long and says whether
--                    it is done (nil: it cannot tell now). One call with ms: a load, or a tile's
--                    bytes inflated and nothing else, or its cells and then the drops read until ms
--                    is past, the clock asked between recorded points and every 64 drops.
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

function S.RecordSchema() return Harvest.Model.Schema end
function S.HarvestChunks() return Harvest.Chunks() end
function S.OnHarvest(fn) Harvest.On(fn) end
function S.CharacterID() return Harvest.CharacterID() end

function S.EGLink()
	local d = CompendiumEGLink
	if type(d) == "table" and type(d.npc) == "table" and type(d.builds) == "table" then return d end
end
function S.DropTables()
	local d = CompendiumDropTables
	if type(d) == "table" and type(d.mob) == "table" and type(d.item) == "table" then return d end
end
-- our own navigation's travel facts and walking maps (WowCompanion_Travel: its client tables' nodes'
-- names and dungeon entrances, WC.Travel.Data; the maps' reader) once loaded, else nil (S.LoadTravel)
function S.Travel()
	local T = WC and WC.Travel
	return type(T) == "table" and T or nil
end
-- whether WowCompanion_Travel is installed and not yet loaded (it is load on demand); a load that left no
-- WC.Travel (the addon disabled, or an error in it) says it cannot be had, for the session
local unloadable = false
function S.TravelWaits() return not unloadable and S.Travel() == nil and HarvestChecklist.Game.AddOnExists("WowCompanion_Travel") end
-- WowCompanion_Travel loaded, out of a fight (a load is one frame's work: the page's background reader
-- does it, never a draw); true when it was loaded now
function S.LoadTravel()
	if not S.TravelWaits() or InCombatLockdown() then return false end
	HarvestChecklist.Game.LoadAddOn("WowCompanion_Travel")
	unloadable = S.Travel() == nil
	return not unloadable
end
function S.ItemName(id)
	local d = WowCompanionItems
	if type(d) == "table" and type(d.Get) == "function" then return (d.Get(id)) end
end
function S.ItemAvailability(id)
	local d = WowCompanionItems
	if type(d) == "table" and type(d.Availability) == "function" then return d.Availability(id) end
end

local function emptyIterator() end
function S.ItemNames()
	return WowCompanionItems and WowCompanionItems.Names() or emptyIterator
end
function S.ItemEvidenceRows()
	return WowCompanionItems and WowCompanionItems.EvidenceRows() or emptyIterator
end
function S.Market() return WC and WC.Market or nil end
function S.Trade() return WC and WC.Trade or nil end
function S.Loot() return WC and WC.LootData or nil end
function S.Companion() return WC and WC.Companion or nil end
function S.OnKeyboardClosed(fn)
	if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
		SimpleControllerKeyboard.OnClosed(fn)
	end
end

local byte, char, floor, concat = string.byte, string.char, math.floor, table.concat
local TILE = 1600 / 3
local C = 128
local CS = TILE / C
local SS = CS / 4
local FLOOR = 2 -- yards: a cell's surfaces closer than this are one floor
local P2 = { [0] = 1, 2, 4, 8, 16, 32, 64, 128 }
-- Half-open tile/cell/sample indexing matching Walk.lua (31 - floor(gx / 128)).
local function tileCell(x, y)
	local ix, iy = floor(x / SS), floor(y / SS)
	local gx, gy = floor(ix / 4), floor(iy / 4)
	return 31 - floor(gy / C), 31 - floor(gx / C), gx % C, gy % C, (ix % 4) * 4 + iy % 4
end
local function holds(b, hat, n, k, sk)
	if sk < 8 then return floor(byte(b, hat + k) / P2[sk]) % 2 == 1 end
	return floor(byte(b, hat + k + n) / P2[sk - 8]) % 2 == 1
end

-- The maps of inst: its table, true while they cannot be read yet (Travel or the map's addon loaded,
-- its map-wide part unpacked: each a call of its own, never in a fight), nil when none are installed
local function maps(inst)
	local T = S.Travel()
	if T then return T.WalkMaps(inst) end
	if not S.TravelWaits() then return nil end
	S.LoadTravel()
	return true
end
function S.HasGround(inst)
	local T = S.Travel()
	if T then return T.HasWalkMaps(inst) end
	return S.TravelWaits()
end
local function tileSource(d, inst, key) return S.Travel().WalkTile(d, inst, key) end
local function unpackTile(src) return S.Travel().UnpackTile(src) end
local function u32(s_, o, count, k) return S.Travel().U32(s_, o, count, k) end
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
	local tx, ty = tileCell(x, y)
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
			-- (its bytes inflated: with a time to keep to, a call's whole work)
			if ms then return true end
		end
		if not work(d, job, reach, ms) then return true end
		working[id] = nil
		job.t, job.out, job.spread = nil, nil, nil
		remember(done, doneOrder, KEEP, id, job)
	end
	return job.s, x0, y0, CS, C, job.spreadBytes, job.floors
end

-- A recorded point can seed just one floor. The pack's cell directory gives its
-- first surface and the preceding height; cells without points need no decoding.
local function seedReader(t, cells, into)
	local b, n = t.b, t.n
	local tail = #b - 16
	local dir = tail - 16*n - 5*16384
	if dir < 16390 + 15*n + 4*#t.comps then return end
	local expected = 16390 + 15*n + 4*#t.comps + 2*(u32(b,tail,1,1)+u32(b,tail+4,1,1))
		+ 5*u32(b,tail+8,1,1) + 3*u32(b,tail+12,1,1)
	if dir ~= expected then return end
	local zat, cat, hat = 16388, 16388 + 3*n, 16390 + 5*n + 4*#t.comps
	local cell, want = next(cells)
	local point = 1
	return function(stop)
		while cell do
			local cnt = cell >= 1 and cell <= 16384 and byte(b, 4 + cell) or 0
			if cnt > 0 then
				local a = dir + cell
				local first = byte(b,a) + 256*byte(b,a+16384) + 65536*byte(b,a+32768)
				if first < 1 or first+cnt-1 > n then return nil end
				local before = byte(b,a+49152) + 256*byte(b,a+65536)
				while point <= #want do
					local p, q = want[point], before
					local sk = p.sk
					local lo, prev, band, from, last
					local held, nh = {}, 0
					for k = first, first + cnt - 1 do
						q = (q + byte(b,zat+k) + byte(b,zat+n+k)*256) % 65536
						if not sk or holds(b, hat, n, k, sk) then
							local h = (q >= 32768 and q-65536 or q) / 4
							nh = nh + 1
							held[nh] = k
							if prev and h - prev > FLOOR then
								if not p.z or (p.z >= lo-p.ze and p.z <= prev+p.ze) then
									if from then from, band = nil, nil; break end -- ambiguous floors
									from, last = band, nh - 1
								end
								band = nil
							end
							if not band then band, lo = nh, h end
							prev = h
						end
					end
					if band and prev then
						if not p.z or (p.z >= lo-p.ze and p.z <= prev+p.ze) then
							if from then from = nil else from, last = band, nh end
						end
					end
					if from then
						for idx = from, last do
							local k = held[idx]
							into[#into+1] = t.comps[byte(b,cat+k) + 256*byte(b,cat+n+k) + 1]
						end
					end
					point = point + 1
					if stop and debugprofilestop() >= stop then return false end
				end
			end
			cell, want = next(cells, cell)
			point = 1
			if stop and cell and debugprofilestop() >= stop then return false end
		end
		return true
	end
end

local reaches = 0
function S.Reach(inst, points)
	if maps(inst) == nil then return nil end
	reaches = reaches + 1
	-- the points by tile and cell
	local tiles, order = {}, {}
	for _, p in ipairs(points) do
		local tx, ty, I, J, sk = tileCell(p.x, p.y)
		if tx >= 0 and tx < 64 and ty >= 0 and ty < 64 then
			local key = ty * 64 + tx
			local cells = tiles[key]
			if not cells then
				cells = {}
				tiles[key] = cells
				order[#order + 1] = key
			end
			local cell = I * C + J + 1
			cells[cell] = cells[cell] or {}
			table.insert(cells[cell], { z = p.z, ze = p.ze or 0, sk = sk })
		end
	end
	local handle = { id = reaches, got = {} }
	local seeds, at, failed = {}, 1, false
	local seeding -- resumes at the next recorded point
	local queue, head, lo -- the components come to, the one whose drops are read, the next of its drops
	function handle.Step(ms)
		if failed then return nil end
		local d = maps(inst)
		if d == true then return false end
		if not d then
			failed = true
			return nil
		end
		local stop = ms and debugprofilestop() + ms
		while at <= #order do
			if not seeding then
				local src = tileSource(d, inst, order[at])
				if src == true then return false end
				local t = src and unpackTile(src)
				if t then
					seeding = seedReader(t, tiles[order[at]], seeds)
					if not seeding then failed = true; return nil end
					-- (its bytes inflated: with a time to keep to, a call's whole work)
					if ms then return false end
				elseif src == false then -- a known empty tile cannot seed any floor
					at = at + 1
				else
					failed = true
					return nil
				end
			else
				local done = seeding(stop)
				if done == nil then failed = true; return nil end
				if not done then return false end
				seeding, at = nil, at + 1
			end
		end
		-- every component the points stand on that no walk from a fixed place gets to, and
		-- what falls from those lead to (the drops, sorted by the component left)
		local got = handle.got
		if not queue then
			queue, head = {}, 1
			for _, c in ipairs(seeds) do
				if not got[c] and byte(d.fixed, c + 1) == 0 then
					got[c] = true
					queue[#queue + 1] = c
				end
			end
		end
		local drops, count = d.dropBytes, d.dropCount
		local read = 0
		while head <= #queue do
			local c = queue[head]
			if not lo then
				local hi
				lo, hi = 1, count + 1
				while lo < hi do
					local mid = floor((lo + hi) / 2)
					if u32(drops, 0, count, mid) < c then lo = mid + 1 else hi = mid end
				end
			end
			while lo <= count and u32(drops, 0, count, lo) == c do
				local to = u32(drops, 4 * count, count, lo)
				if not got[to] and byte(d.fixed, to + 1) == 0 then
					got[to] = true
					queue[#queue + 1] = to
				end
				lo, read = lo + 1, read + 1
				if stop and read % 64 == 0 and debugprofilestop() > stop then return false end
			end
			head, lo, read = head + 1, nil, read + 1
			if stop and read % 64 == 0 and debugprofilestop() > stop then return false end
		end
		seeds, tiles, order = {}, {}, {}
		return true
	end
	return handle
end
