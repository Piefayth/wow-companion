local status=...
local rows,stamp=status.rows,status.stamp
local reader=WowCompanionItems
local count=0
DIRECT={}
for id,expected in pairs(rows) do
    local facts,date,label,types=reader.Availability(tonumber(id))
    local keys,observed,play={},false,false
    for key in pairs(expected) do
        assert(key~="observed:eglink-quest")
        keys[#keys+1]=key
        if key:match("^observed:") then
            observed=true
            if key~="observed:ah" then play=true end
        end
    end
    if observed then DIRECT[#DIRECT+1]=tonumber(id) end
    assert(label==(play and "Recorded in play" or observed and "Seen at auction" or "Game data only"),id)
    table.sort(keys)
    local byKey={}
    for _,row in pairs(types) do assert(expected[row.key]==row.text) byKey[row.key]=row.text end
    for i,key in ipairs(keys) do keys[i]=assert(byKey[key]) end
    assert(date==stamp and facts==table.concat(keys,"\t"),id)
    count=count+1
end
local _,lines=reader.evidence:gsub("\n","")
assert(count==lines-1)
assert(select(3,reader.Availability(1000000))=="Unconfirmed")
reader.evidence="\n1000000\tRecorded in play\tobserved:test=New observation\n"
assert(reader.Availability(1000000)=="New observation")
assert(select(3,reader.Availability(tonumber((next(rows)))))=="Unconfirmed")
