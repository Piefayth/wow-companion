-- Fold synthetic Orgrimmar merchants through the journal writer before reloading.
local lines = { HarvestDB.chunks[1] }
for i = 1, 214 do
    local npc = 900000 + i
    lines[#lines + 1] = Harvest.Model.Line({
        kind = "vendor", npc = npc, map = 1454, x = 500 + i, y = 620, reaction = 5,
        hid = 0, repair = false, rows = {{item = 8170, price = 500, stack = 1, stock = -1, usable = true}},
    }, 1)
end
Harvest.ReplaceChunks({table.concat(lines, "\n")}, 1)
WowCompanionDB = { problems = {} }
for i = 1, 29 do
    WowCompanionDB.problems[i] = { at = 3600 - i * 60, text = "saved " .. i }
end
SavesLoaded()
