local items = unpackFold(HarvestChecklistDB.checkpoint).book.items
for id=5001,5008 do assert(items[id],id) end
assert(items[5003].opened and items[5004].loot and items[5005].vendors)
local n = 0
for _ in pairs(items[5001].loot) do n = n+1 end
assert(n == 3)
