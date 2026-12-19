local C = HarvestChecklist
local S, K, X = C.BookStore, C.Checkpoint, C.BookIndex
WC.Problem = error

CompendiumEGLink = {
	builds = {"1.60.1.71427"}, quest = {}, vendor = {}, trainer = {}, loot = {}, lootOf = {},
	flight = {}, route = {}, item = {}, also = {},
	npc = {
		[3] = "Seen Three\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t",
		[901] = "Claimed Wolf\t\t\t10\t12\t1\tBeast\t\t\t\t\t\t\t1\t2\t1454,400,400\tH2",
	},
	object = { [903] = "Claimed Clam\t3\t\t1454,450,450\t\t\t1\t2" },
}

local function same(a, b, path)
	if type(a) ~= "table" or type(b) ~= "table" then
		assert(a == b or a ~= a and b ~= b, path .. " differs: " .. tostring(a) .. " / " .. tostring(b))
		return
	end
	for k, v in K.Each(a) do same(v, b[k], path .. "." .. k) end
	for k in K.Keys(b) do assert(a[k] ~= nil, path .. " extra field " .. k) end
end
local function unpackFold(saved)
	local head = K.Decode("head", saved.cut, saved.head)
	local out = { scope = head.scope }
	for name, fields in pairs(head.fields) do
		local root = head.scalars[name]
		out[name] = root
		for field in pairs(fields) do
			local address = name .. "." .. field
			root[field] = K.UnpackDir(address, saved.blocks[address], saved.cut)
		end
	end
	return out
end
function Check(saved)
	local a, b = unpackFold(saved), unpackFold(HarvestChecklistDB.checkpoint)
	same(a, b, "checkpoint")
	same(a.book, S.book, "book")
	same(a.index, X.personal, "index")
	same(a.places, C.Facts(), "places")
	for k, v in pairs(a.ground) do same(v, C.journal[k], k) end
	for _, set in ipairs({ b.book.npcs, b.book.objects }) do
		for id, e in pairs(set) do assert(not e.claims and not e.unseen, id) end
	end
end
local function count(t)
	local n = 0
	for _ in K.Keys(t) do n = n + 1 end
	return n
end

function Fold()
	local reader = C.Read()
	while not WC.Step(reader,math.huge) do end
	local log = C.LoadLog.read
	assert(C.Ready() and log.ended and not log.missing and not log.error and not C.LoadLog.jobError)
	assert(HarvestChecklistDB.checkpoint.format == 22)
	assert(not next(HarvestDB.chunks) and count(HarvestDB.manifest.roots) == 1)
	local f = C.Facts()
	assert(count(f.scopes) <= 1 and count(f.rungs) <= 1)
	for k in K.Keys(f.guids) do
		local scope = k:match("^(.-):[^:]+$")
		assert(f.scopes[tonumber(scope) or scope], k)
	end
	for map in K.Keys(C.Stores().whole) do assert(K.Has(C.journal.grids, map), map) end
	Check(HarvestChecklistDB.checkpoint)
end

function Resume(cut)
	Harvest.Covered(cut, HarvestDB.manifest.roots[cut])
	Fold()
	assert(C.LoadLog.read.restored == cut)
end

function Warm()
	local saved = HarvestChecklistDB.checkpoint
	GetBuildInfo = function() return "1.60.1", "99999" end
	Fold()
	assert(C.LoadLog.read.restored == HarvestDB.seq and not C.LoadLog.read.kept)
	for map in K.Keys(C.Stores().clear) do assert(C.ClearStamp(map)>0) end
	assert(C.Map(1454).w == 2000)
	Check(saved)
end

function Inspect()
	assert(S.entry("npc",901) and S.entry("object",903))
	for _,kind in ipairs({"npc","object"}) do
		for _,id in ipairs(C.Claims.Ids(kind)) do
			local e=S.entry(kind,id)
			assert(S.entryOf(kind..":"..id)==e)
			if e then
				X.answersOf(e)
				for map in pairs(e.maps) do S.placeOf(e,map) end
			end
		end
	end
	S.sliceEnd=math.huge
	S.solve()
	for npc,e in pairs(S.catalogue.npcs) do
		for map in pairs(e.maps) do
			local m=C.Map(map)
			if m then C.Places.Occupancy(C.Facts(),map,m,npc) end
		end
	end
end

function Paint()
	local W = WowCompanionCompendium
	local U, rows = W.BookUI, W.BookList
	local function suspend()
		local items, model, wants = rows.items(), U.model, C.BookFormat.getWants()
		S.dirty("list")
		local paint = assert(S.jobs["Compendium paint"])
		assert(not WC.Step(paint, 0))
		assert(U.model == model and rows.items() == items)
		assert(not S.reader() and C.BookFormat.getWants() == wants)
		return paint
	end
	local paint = suspend()
	U.push(C.BookPlaces.list("zone", 1454, "Orgrimmar"))
	assert(not WC.Scheduled(paint) and U:Top().place.arg == 1454)
	local update, patch, patched = U.page:GetScript("OnUpdate"), U.patch
	U.patch = function(keys)
		patched = keys["npc:901"]
		return patch(keys)
	end
	paint = suspend()
	S.dirty("place", "npc:901")
	update(U.page, 0.5)
	assert(not patched, "patched rows about to be replaced")
	assert(WC.Step(paint, math.huge))
	update(U.page, 0.5)
	assert(patched, "paint discarded a newer place update")
	U.patch = patch
	paint = suspend()
	U.push(C.BookPlaces.thing("npc:7"))
	assert(not WC.Scheduled(paint))
end

function PaintSettled()
	local U = WowCompanionCompendium.BookUI
	assert(U:Top().place.key == "npc:7" and not C.LoadLog.jobError, C.LoadLog.jobError)
	return not U.listDirty and not U.model.pendingModel
end

function Damage()
	local saved = HarvestChecklistDB.checkpoint
	local name = "book.npcs"
	local rows = saved.blocks[name]
	local key,blob = next(rows)
	rows[key] = blob:sub(1,-2)..(blob:sub(-1)=="A" and "B" or "A")
	local covered = Harvest.Covered
	Harvest.Covered = function(cut,root)
		for dir,blocks in pairs(HarvestChecklistDB.checkpoint.blocks) do
			for k,v in pairs(blocks) do K.Decode(dir,k,v) end
		end
		covered(cut,root)
	end
	C.Read()
	local first = C.LoadLog.read
	function Recovered()
		if first==C.LoadLog.read or not C.LoadLog.read.ended then return false end
		assert(first.restored and C.LoadLog.checkpointError == "Rejected "..name, C.LoadLog.checkpointError)
		assert(saved.cut ~= HarvestDB.seq or first.phases["checkpoint verify"])
		assert(not next(HarvestDB.chunks))
		return true
	end
end
