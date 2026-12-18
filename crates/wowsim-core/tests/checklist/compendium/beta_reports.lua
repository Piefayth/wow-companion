local c=HarvestChecklist
for id,r in pairs({[11318]={213,4},[11319]={213,1},[11320]={213,3},[3630]={279,2},[3631]={279,2},[3632]={279,8},
    [3633]={279,3},[3634]={279,4},[3638]={279,1},[3641]={279,1},[3655]={279,1}}) do
    local m,kills=unpack(r)
    local dt=c.Claims.Drops(id)
    assert(#dt.betaReports==1 and dt.betaReports[1].map==m and dt.betaReports[1].kills==kills)
    assert(not c.BookStore.entry("npc",id).maps[m] and not dt.cells[m] and not dt.maps[m])
    local found=false
    for _,row in pairs(c.BookLootModel.dropSourceRows(dt,"src")) do
        if row.right==kills.." killed" and row.name:find(tostring(m)) then found=true end
    end
    assert(found)
end
assert(not Q["info:213"] and not Q["info:279"])
assert(c.Claims.Npc(900011).points[1414][1].x==250 and c.BookStore.entry("npc",900011).maps[1414]==0)
Q,PUBLISHED={},0
timer()
assert(PUBLISHED==0 and Q["info:1414"]==1 and Q["info:1415"]==1)
Q["info:1414"],Q["info:1415"]=nil,nil
assert(not next(Q))
