local color=HarvestChecklist.BookLayers.FusedColor
local function check(q,max,dim,want)
    local rgba={color(q,max,dim)}
    for i=1,4 do assert(math.abs(rgba[i]-want[i])<5e-8) end
end
local low,mid,high={.08,.56,.54,.24},{.16,.78,.68,.46},{.98,.80,.24,.76}
local avg={}
for i=1,4 do avg[i]=(mid[i]+high[i])/2 end
for q,want in pairs({[0]=low,low,[5]=mid,[10]=avg,[17]=high,[18]=high}) do check(q,17,false,want) end
local r,g,b,a=color(2,15,false)
assert(math.abs(a-(low[4]+2*math.sqrt(1/14)*(mid[4]-low[4])))<5e-8)
local lum=.299*r+.587*g+.114*b
check(2,15,true,{lum,lum,lum,a/2})
