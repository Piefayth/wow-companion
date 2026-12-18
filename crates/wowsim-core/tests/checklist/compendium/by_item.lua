local q = PROVIDED.compendium.thing("quest", 4941)
assert(q.prev[1] == 4903 and q.next == 4974 and q.source.build)
local a = PROVIDED.compendium.thing("quest", 376).alsoDone
assert(a.members >= 2 and a.characters >= a.members and a.before[1] == 363)
-- a quest's title while the game has sent none: the one other players' games were sent, the
-- game asked for its own (R16 brd-3: the panel's "Quest 3981" while the Compendium named it)
local asks = QUEST_ASKS or 0
assert(PROVIDED.compendium.questName(4061) == HarvestChecklist.Claims.Quest(4061).title and (QUEST_ASKS or 0) > asks,
    "a quest's name from other players' records, the game asked for its own: " .. tostring(PROVIDED.compendium.questName(4061)))
assert(PROVIDED.compendium.questName(999999) == nil, "a quest nobody names has no name")
