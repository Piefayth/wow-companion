local S = HarvestChecklist.Spells
assert(S.Get(133).name == "Fireball" and S.Get(133).classId == 8)
assert(S.Get(4036).skillLine == 202 and S.Get(120).cdMs == 10000)
assert(S.TalentsOf(11083)[1].tree == 41)
for item, spells in pairs(CompendiumSpells.shipped.items) do
    for _, id in ipairs(spells) do
        local reverse = false
        for _, other in ipairs(S.ItemsOf(id)) do reverse = reverse or other == item end
        assert(reverse and S.Get(id))
    end
end
