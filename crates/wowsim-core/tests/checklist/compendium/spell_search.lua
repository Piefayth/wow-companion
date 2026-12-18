S = HarvestChecklist.Spells
assert(not S.Has(1) and not S.Get(1))
function search(filter, text, source)
    local model = HarvestChecklist.BookSpellModel
    local ent = {filter=filter, find=text, source=source}
    for _=1,100 do
        local result = model.list(ent)
        if not result.waiting then return result end
        TICK(1/60,true)
    end
    error("catalog never settled")
end
