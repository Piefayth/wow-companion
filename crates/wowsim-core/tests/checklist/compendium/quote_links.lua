u.shift:SetSize(560,360);u.lay()
OPENED={}
WC.Pages.Opens("buy", function(id) OPENED[#OPENED+1]="buy:"..id end, function() return HOUSE ~= nil end)
WC.Pages.Opens("selling", function(id) OPENED[#OPENED+1]="sell:"..tostring(id) end, function() return HOUSE ~= nil end)
-- every door to another tab on the page, pressed: each opens what it names
function doors()
    local said={}
    for i,r in ipairs(R.items()) do
        if r.dest and r.dest.place.kind=="link" then
            local before=#OPENED
            u.cross.Plain(r)
            said[#said+1]=r.key..(#OPENED>before and ">"..OPENED[#OPENED] or ">nothing")
        end
    end
    return table.concat(said," ")
end
-- item 101: the home house's last read lists it (the harness's Latest), its history one read
WC.Market.Series=function(h,id) return id==101 and {{taken=NOW-100,low=50,gone=0}} or {} end
HOUSE=nil
item(101)
AWAY=doors()
HOUSE="Horde"
WowCompanionCompendium.BookRedraw()
HERE=doors()
