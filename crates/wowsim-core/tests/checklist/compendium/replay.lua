compare(EXPECTED)
for _,kind in ipairs({"npc","object"}) do
    for _,id in ipairs(C.Claims.Ids(kind)) do
        local e=S.entry(kind,id)
        assert(S.entryOf(kind..":"..id)==e)
        if e then
            X.answersOf(e)
            for map in pairs(e.maps) do S.placeOf(e,map) end
        end
    end
end
untilDone(function() return S.claimsReady() end)
S.sliceEnd=math.huge
S.solve()
for npc,e in pairs(S.catalogue.npcs) do
    for map in pairs(e.maps) do
        local m=C.Map(map)
        if m then C.Places.Occupancy(C.Facts(),map,m,npc) end
    end
end
compare(EXPECTED)
