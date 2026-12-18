local S = HarvestChecklist.Spells
for npc, raw in pairs(CompendiumSpells.mine.byNpc) do
    local previous
    for _, row in ipairs(S.OfCreature(npc)) do
        local counts = raw[row.spell]
        assert(row.start == counts[1] and row.cast == counts[2] and row.aura == counts[3])
        assert(row.total == row.start + row.cast + row.aura)
        assert(not previous or previous.total > row.total or
            (previous.total == row.total and previous.spell < row.spell))
        previous = row
        local found = false
        local casters = S.CastersOf(row.spell)
        for i, caster in ipairs(casters) do
            local last = casters[i-1]
            assert(not last or last.total > caster.total or
                (last.total == caster.total and last.npc < caster.npc))
            found = found or (caster.npc == npc and caster.total == row.total)
        end
        assert(found and S.Get(row.spell).seen)
    end
end
