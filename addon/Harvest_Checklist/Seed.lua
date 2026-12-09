-- One private restore. No partially decoded table is handed to the journal.
local C = HarvestChecklist
function C.SeedReader(queue, before, mark)
	local seed = C.StartupSeed
	C.StartupSeed = nil
	local _, initChunks, install
	if Harvest and Harvest.Chunks then _, initChunks, install = Harvest.Chunks() end
	if not initChunks or type(seed) ~= "table" or seed.format ~= "04bd33a2ac8a971e53cad2ff704920cd34215b7b750f135d5764f11d3f866634" or seed.install ~= install or type(seed.cut) ~= "number" or seed.cut > before
		or select(2, GetBuildInfo()) ~= seed.build or GetLocale() ~= seed.locale then return end
	local spent, stage = nil, "prefix"
	local function phase(name) stage = name; mark(name) end
	local function pause() if spent() then coroutine.yield() end end
	local function hydrate()
		local manifest = C.Game.SeedPage(seed.keys)
		local keys, chunks, checked = manifest[1], initChunks, {}
		if #seed.nodes ~= manifest[2] or #seed.links ~= manifest[3] then error("incomplete checkpoint") end
		local first = #queue
		for _, n in ipairs(keys) do
			local bytes = chunks[n]
			if not bytes or queue[first] ~= n or C.Game.SeedBytes(seed.source[n]) ~= bytes then return end
			checked[n], first = bytes, first - 1
			pause()
		end
		if queue[first] and queue[first] <= seed.cut then return end
		phase("map answers")
		local inputs = C.Game.SeedPage(seed.maps)
		for _, row in ipairs(inputs[1]) do
			local id, kind, w, h = unpack(row)
			local info = C.Game.MapInfo(id)
			local x, y = C.Game.MapSize(id)
			if not info or info.mapType ~= kind or (x or 0) ~= w or (y or 0) ~= h then return end
			pause()
		end
		local zones = {}
		for _, row in ipairs(inputs[2]) do
			local z, unknown = C.ZoneOfRecord(row[1], row[2], row[3], zones)
			if unknown or (z and z.map or false) ~= row[4] or z and
				(z.x0 ~= row[5] or z.x1 ~= row[6] or z.y0 ~= row[7] or z.y1 ~= row[8]) then return end
			pause()
		end
		local nodes = {}
		local function page(family,i)
			phase("page decode")
			local p = C.Game.SeedPage(assert(seed[family][i]))
			assert(p[1] == family and p[2] == i, "wrong checkpoint page")
			return p[3]
		end
		for i=1,manifest[2] do
			local rows = page("nodes",i)
			phase("node assembly")
			for _, r in ipairs(rows) do
				local t = nodes[r[1]]
				if not t then nodes[r[1]] = r[2] else for k,v in pairs(r[2]) do t[k] = v end end
			end
			pause()
		end
		for i=1,manifest[3] do
			local groups = page("links",i)
			phase("link bind")
			for mode,fields in ipairs(groups) do
				for j=1,#fields,3 do
					local owner,k,v = nodes[fields[j]],fields[j+1],fields[j+2]
					if mode ~= 2 then k = assert(nodes[k]) end
					if mode ~= 1 then v = assert(nodes[v]) end
					owner[k] = v
				end
			end
			pause()
		end
		phase("prefix seal")
		-- A privacy edit can replace an earlier verified string between slices.
		-- Compare references to the actual immutable bytes, including removed/new keys.
		local count=0
		local _, liveChunks = Harvest.Chunks()
		for k,v in pairs(liveChunks or {}) do
			if k<=seed.cut then
				if checked[k]~=v then return end
				count=count+1
			end
		end
		if count~=#keys then return end
		local x = assert(nodes[1])
		for _, k in ipairs({"facts","events","book","places","whole","visited","points","lifted","clear","stamps"}) do
			assert(type(x[k]) == "table")
		end
		assert(type(x.serial) == "number")
		x.zones = zones
		return x
	end
	local job = coroutine.create(hydrate)
	return function(expired)
		spent = expired
		mark(stage)
		local ok, x = coroutine.resume(job)
		if not ok then C.LoadLog.seedError = tostring(x); return true end
		if coroutine.status(job) == "dead" then return true, x, seed.cut, seed.scope end
	end
end
