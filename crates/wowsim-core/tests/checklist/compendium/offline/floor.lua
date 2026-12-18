local F = HarvestChecklist.Fused
for _,version in ipairs({1,3,4}) do
    CompendiumPlaces = {shipped={schema=version,step=version==4 and 8 or 4,maps={},entries={["123:7"]="x"}}}
    assert(not F.Lookup(123,7) and not F.Get(123,7))
end
