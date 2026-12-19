local D = WC.LootData
local out = {}
ASKED = 0
local a = D.Mob(43)
out.first = ASKED
out.drops = #a.sections[1].drops
ASKED = 0
local again = D.Mob(43)
out.cached = ASKED
out.same = again == a
D.Changed() -- a record of Loot's
ASKED = 0
local b = D.Mob(43)
out.after = ASKED
out.worth = math.abs(b.worth - a.worth) < 1e-9
ASKED = 0
out.group = D.GroupMob(40) ~= nil and D.GroupMob(41) == nil
out.groupAsked = ASKED
out.none = D.Mob(3001) == nil and D.Mob(99999) == nil and D.Corpses(3001) == nil
-- what its corpses held, nothing priced
ASKED = 0
local matches = D.LootSamples(3501)
assert(#matches == 2 and matches[1].npc == 35 and matches[2].npc == 35)
local found = {}
for _, row in ipairs(D.LootSamples(nil, 35)) do
	if row.item == 3501 then found[row.group and "group" or "solo"] = row.of end
	if row.item == 3599 then found.skin = row.type == "skin" and row.drops == 2 and row.of == 3 end
end
assert(found.solo == 10 and found.group == 2 and found.skin and ASKED == 0)
local c = D.Corpses(44)
out.corpses = c and c.times == 10 and c.items[4401] and c.items[4401].n == 1 and ASKED == 0
local m = { n = 3, e = 1, c = 40, g = {
	skin = { n = 2, i = { [2] = { n = 1, q = 3 } }, r = { [1] = { n = 1, i = { [2] = { n = 1, q = 3 } } } } },
	herb = { n = 3, i = { [3] = { n = 2, q = 2 } } },
	mine = { n = 5, i = { [5] = { n = 1, q = 2 } } },
	pick = { n = 1, c = 999 },
} }
WowCompanionLootDB.mobs[8] = m
PENDING = true
assert(D.Mob(8).worth == 10)
PENDING, SKILLS = false, { { line = 393 } }
local skinned = D.Mob(8)
assert(skinned.worth == 38.5 and #skinned.included == 1 and skinned.included[1].times == 2)
SKILLS = { { line = 182 }, { line = 186 } }
EVENTS.SKILL_LINES_CHANGED()
assert(D.Mob(8).worth == 48 and #D.Mob(8).included == 2 and D.Mob(8).included[1].kind == "herb")
SKILLS = {}
EVENTS.SKILL_LINES_CHANGED()
assert(D.Mob(8).worth == 10 and #D.Mob(8).included == 0)
WC.Use = function() return { valuation = function() end } end
SCAN()
SKILLS = { { line = 393 } }
assert(D.Mob(8).worth == 10 and D.Mob(8).missing == 3)
local unpriced = D.Mob(43)
assert(unpriced.worth == 5 and unpriced.sections[1].missing == 210)
local bag = { [2]={n=1,q=3}, [3]={n=1,q=4} }
local _, total, missing = D.Drops(bag, 1)
assert(total == nil and missing == 7)
C_Item.GetItemInfo = function(id) if id ~= 3 then return nil,nil,nil,nil,nil,nil,nil,nil,nil,nil,10 end end
EVENTS.ITEM_DATA_LOAD_RESULT()
assert(D.Mob(8).worth == 25 and D.Mob(8).missing == 0)
assert(D.Mob(43).worth == 215)
WC.Use = function() return { valuation = function(id) if id == 2 then return 20,"Horde",123 end end } end
local drops, part, unknown = D.Drops(bag, 1)
assert(part == 57 and unknown == 4 and drops[1].basis == "Horde" and drops[1].at == 123)
return out
