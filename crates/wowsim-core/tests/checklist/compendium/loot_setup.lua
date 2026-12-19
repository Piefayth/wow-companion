local fns = {}
Harvest = { On = function(a, b) fns[#fns + 1] = b or a end, Model = { KEEP = 600 } }
WC = { Saved = function() end, LootData = { Changed = function() end } }
WowCompanionLootDB = {}
function time() return 1000 end
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
C_Item = { GetItemInfo = function() end, GetItemInfoInstant = function() end }
Enum = { ItemClass = { Questitem = 12 } }
function HAND(rec, written) for _, fn in ipairs(fns) do fn(rec, written) end end
