ASKED = 0
EVENTS, SKILLS = {}, {}
WC = {
	Saved = function() end,
	Module = function() return { On = function(_, _, fn) SCAN = fn end, Event = function(_, name, fn) EVENTS[name] = fn end } end,
	Professions = function() return SKILLS, not PENDING end,
	House = { Cut = function() return 0.05 end },
	Use = function(cap) if cap == "price" then return { valuation = function(id, house)
		-- no house named: Market values at the player's own (Price.lua: Mk.Home())
		assert(house == nil, "Loot named a house: " .. tostring(house))
		ASKED = ASKED + 1 return id * 10, "Horde" end } end end,
	Has = function() return false end,
}
Harvest = { On = function() end, Model = { KEEP = 600 } }
C_Item = { GetItemInfo = function() return nil end }
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
-- 3,000 creatures of 20 drops each, a few skinned and grouped
local mobs, party = {}, {}
for id = 1, 3000 do
	local items = {}
	for k = 1, 20 do items[id * 100 + k] = { n = k, q = k } end
	mobs[id] = { n = 10, e = 0, k = 10, l = 0, c = 50, i = items, g = id % 7 == 0 and { skin = { n = 3, i = { [id * 100 + 99] = { n = 2, q = 2 } } } } or nil }
	if id % 5 == 0 then party[id] = { n = 2, e = 0, k = 2, l = 0, c = 10, i = { [id * 100 + 1] = { n = 1, q = 1 } } } end
end
mobs[3001] = { n = 0, e = 0, k = 0, l = 0, i = {} } -- killed, never looted: no corpse on record
WowCompanionLootDB = { mobs = mobs, party = party }
