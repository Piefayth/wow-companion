local p = {}
local function problem(...) p[#p + 1] = string.format(...) end
HAND({ kind = "loot", window = "kill", src = "npc", id = 7, group = 0, map = 1454, x = 1, y = 1, copper = 5, items = { [101] = 1 }, taken = 1 })
HAND({ kind = "loot", window = "kill", src = "npc", id = 7, group = 0, map = 1454, x = 1, y = 1, copper = 5, items = { [101] = 1 } })
HAND({ kind = "loot", window = "fish", src = "object", id = 35591, map = 1454, x = 1, y = 1, copper = 0, items = { [6291] = 1 }, area = { 1519, 5148 } })
HAND({ kind = "empty", window = "fish", map = 1454, x = 1, y = 1 })
HAND({ kind = "empty", window = "skin", map = 1454, x = 1, y = 1, src = "npc", id = 7 })
HAND({ kind = "empty", window = "herb", map = 1454, x = 1, y = 1, rank = 2, src = "object", id = 1617 })
HAND({ kind = "empty", window = "herb", map = 1454, x = 1, y = 1, rank = 2 })
HAND({ kind = "empty", window = "open", map = 1454, x = 1, y = 1 })
local d = WowCompanionLootDB
local m = d.mobs and d.mobs[7]
if not (m and m.n == 1) then problem("a window with slots taken counted: the creature's windows %s, want 1", tostring(m and m.n)) end
local areas = d.fishAreas and d.fishAreas[1454] or {}
if not (areas[1519] and areas[1519].n == 1 and areas[5148] and areas[5148].n == 1) then problem("the catch by its areas: %s", tostring(next(areas))) end
local empty = d.fish and d.fish[1454] and d.fish[1454][0]
if not (empty and empty.n == 1) then problem("an empty catch not on its map's 0: %s", tostring(empty and empty.n)) end
local g = d.session and d.session.g or {}
if not (g.fish and g.fish.n == 2) then problem("the session's fishing %s, want 2 catches (one empty)", tostring(g.fish and g.fish.n)) end
if not (g.kill and g.kill.n == 1 and g.skin and g.skin.n == 1) then problem("the session's kills %s, want one corpse and a separate empty skinning", tostring(g.kill and g.kill.n)) end
if not (g.gather and g.gather.n == 2) then problem("the session's gathering %s, want 2 (the herb's on its node, the opening naming nothing)", tostring(g.gather and g.gather.n)) end
local node = d.nodes and d.nodes[1617]
if not (node and node.n == 1 and node.kind == "herb" and node.r and node.r[2] and node.r[2].n == 1) then problem("the empty herb window not on its node at its rank") end
local skin = m and m.g and m.g.skin
if not (skin and skin.n == 1) then problem("the empty skinning not on its creature: %s", tostring(skin and skin.n)) end
HAND({kind="loot", window="kill", src="npc", id=7, group=1, map=1454, copper=9, items={[101]=3}})
HAND({kind="session", start="reload"})
assert(d.session.g.kill.i[101].q==1 and d.session.g["party:kill"].i[101].q==3)
HAND({kind="session", start="login"})
assert(not next(d.session.g) and d.party[7].i[101].q==3 and m.i[101].q==1)
return p
