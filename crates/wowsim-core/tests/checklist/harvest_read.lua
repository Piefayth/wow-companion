local R = HarvestChecklist.Records
local reader = R.Reader
-- (every kind, whatever the takers declared: what each reader reads is what is measured); a live
-- record is read from its line as the journal's are (Checklist.lua), so its reads are noted there
R.Reader = function(text)
	local read, at = reader(text)
	return function(fn, stop) return read(function(rec, time) fn(RECORD(rec), time) end, stop) end, at
end
local line = R.Line
R.Line = function(text, head, fn) return line(text, head, function(rec, time) fn(RECORD(rec), time) end) end
HarvestChecklist.Read()
for _ = 1, 100000 do
	UPDATE(0.1)
	if HarvestChecklist.Ready() then break end
end
assert(HarvestChecklist.Ready(), "the journal was never read")

HARVEST_ON(RECORD{kind="interaction",src="npc",id=8,what="merchant",map=MAP,x=300,y=400,inst=1,north=11,west=12,z=20,ze=1,ms=10})
for _,rec in ipairs(LIVE) do HARVEST_ON(RECORD(rec)) end
IDS={}
local book, keys, has = HarvestChecklist.BookStore.catalogue, {}, {}
local function add(k) if not has[k] then has[k] = true keys[#keys + 1] = k end end
for i = 1, 20 do add("item:" .. i) add("item:" .. (100 + i)) add("quest:" .. i) end
add("item:900")
for _, side in ipairs({ "npc", "object" }) do
	for id in pairs(book[side .. "s"]) do add(side .. ":" .. id) end
end
SHOW=keys
