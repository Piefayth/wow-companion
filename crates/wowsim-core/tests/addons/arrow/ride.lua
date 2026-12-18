local args=...
local trip,cut,point=args[1],args[2],args[3]
local starved=not cut and not point
local rows=follow(trip,14,math.pi,400,starved,starved and 10,cut,point and {point},5)
local flips,fought,radius=0,0,14/math.pi
for i,row in ipairs(rows) do
    local shown,kind,back=row[9]~=false,row[11],row[21]==1
    local prev=rows[i-1]
    if prev and (prev[11]~=kind or (prev[9]~=false)~=shown) then flips=flips+1 end
    if cut then
        assert(not back or (row[22]<=radius and kind~="held"),i)
        assert(row[24] and row[24]<=radius and row[25]<=0 and row[26]==0,i)
    else
        assert(shown and kind~="held",i)
        if starved then
            assert(not back,i)
            if row[23]==1 then fought=fought+1 end
        end
    end
end
local last=assert(rows[#rows])
if point then
    assert((ENDED.x-point[1])^2+(ENDED.y-point[2])^2<1)
    assert(ENDED.yards<=ENDED.freshYards+1)
    assert(flips==0)
else
    assert(last[15]<5,last[15])
    if cut then
        local plans=last[17]-last[28]
        assert(plans<=1 and flips<=2*plans)
    else
        assert(PLANNED_IN_FIGHT and fought>0 and BUSY>0)
    end
end
