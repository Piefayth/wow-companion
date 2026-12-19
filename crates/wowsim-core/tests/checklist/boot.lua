C = HarvestChecklist
S, K, X = C.BookStore, C.Checkpoint, C.BookIndex
function untilDone(done)
	for i = 1, 20000 do
		if done() then return i - 1 end
		TICK(1 / 60, true)
	end
	error("background did not settle")
end
function finish()
	untilDone(function() return C.LoadLog.read.ended end)
	assert(not C.LoadLog.read.error and not C.LoadLog.jobError)
end
function same(a, b, path)
	if type(a) ~= "table" or type(b) ~= "table" then
		assert(a == b or a ~= a and b ~= b, path .. " differs: " .. tostring(a) .. " / " .. tostring(b))
		return
	end
	for k, v in K.Each(a) do same(v, b[k], path .. "." .. k) end
	for k in K.Keys(b) do assert(a[k] ~= nil, path .. " extra field " .. k) end
end
function unpackFold(saved)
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
function compare(saved)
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
