"""Loot's tallies read for one creature cost that creature's work, never every creature's
(python -I tools/guard.py tools/test_lootdata.py; needs `pip install lupa`).

WC.LootData.Mob(id) once made every creature's model (its drops priced, all of them sorted) at the
first ask and again after every record Loot handled, so the Compendium's index, which asks it for
each creature it indexes, took a 70 ms frame as the journal read ended (tools/load_all.py on the
real saves, 2026-12-05). Here the real LootData.lua on a record of many creatures: asking one prices
that one's drops alone, again after a record, and its answer is the same as before.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

SETUP = r"""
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
"""

CHECK = r"""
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
"""


def main():
    lua = luagame.runtime()
    lua.execute(SETUP)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Loot", "Loot.lua"), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Loot", "LootData.lua"), encoding="utf-8").read())
    r = lua.execute(CHECK)
    fails = []
    if r.drops != 20:
        fails.append(f"creature 43's corpses show {r.drops} drops, not its 20")
    if r.first > 20:
        fails.append(f"asking one creature priced {r.first} items (its own drops are 20): every creature's made")
    if r.cached != 0:
        fails.append(f"asked again with nothing new, {r.cached} prices asked again")
    if not r.same:
        fails.append("asked again with nothing new, made again")
    if r.after > 20:
        fails.append(f"after a record, one creature priced {r.after} items: every creature's made again")
    if not r.worth:
        fails.append("after a record, the creature's worth changed with nothing of it changed")
    if not r.group or r.groupAsked > 1:
        fails.append(f"a group's tally: found {r.group}, {r.groupAsked} prices asked for a creature of one drop")
    if not r.corpses:
        fails.append("a creature's corpses, read for what they held, asked a price or said other counts")
    if not r.none:
        fails.append("a creature with no corpse on record, or none at all, has a tally")
    for f in fails:
        print("FAIL", f)
    print(f"loot data: one creature priced {r.first} items, again {r.cached}, after a record {r.after}: "
          + ("ok" if not fails else f"{len(fails)} problems"))
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
