local C, db = HarvestChecklist, HarvestDB
local K = C.Checkpoint
local same = ...
local function counts(items)
	local n,loot,opened = 0,0,0
	for _,f in pairs(items) do
		n = n+1
		for _ in pairs(f.loot or {}) do loot=loot+1 end
		if f.opened then opened=opened+1 end
	end
	return ("items=%d loot=%d opened=%d"):format(n,loot,opened)
end

-- Capture every item before the checkpoint writer takes ownership.
local items = {}
C.OnSeen(function()
	for id,f in K.Each(C.Journal("book").items) do items[id]=f end
end)
WC.Problem = error
local reader = C.Read()
while not WC.Step(reader,math.huge) do end
local log = C.LoadLog.read
assert(C.Ready() and log.ended and not log.missing and not log.restored and log.kept.ended)
local cp = assert(HarvestChecklistDB.checkpoint)
return cp, function()
	local _,base,_,archive = K.Source(db.seq,{},db.install,db.manifest,nil,function() end,{})
	assert(archive and base == archive and base.cut == db.seq, "archive failed checkpoint selection")
	same(cp,base)
	local restored = K.UnpackDir("book.items",base.blocks["book.items"],base.cut)
	same(items,restored)
	return counts(items),counts(restored)
end
