local P = HarvestChecklist.Places
maps={
 [1454]={1,2176,2273.8771972656,-3680.6010742188,1402.6044921875,935.41662597656},
 [1458]={0,2163,1877.9453125,873.19262695312,959.375,640.10412597656},
 [1449]={1,2184,-5966.6665039062,533.33331298828,3699.9997558594,2466.6665039062},
 [1416]={0,2133,1500,783.33331298828,2800,1866.6666259766},
 [1451]={1,2177,-5958.333984375,2537.5,3483.333984375,2322.916015625}}
function surfaces(f,id,map,service,art,confirmed)
    local c,a,x,y,w,h=unpack(maps[map])
    return P.Surfaces(f,id,map,c,art or a,service,x,y,{w=w,h=h},nil,nil,confirmed)
end
function reader()
    local f, scope, inside = P.Facts()
    return f,function(r)
        if r.kind=="session" then
            if r.start=="login" or r.start=="reload" or not scope then scope=r.time end
            inside=r.instance and r.instance~="none"
        elseif r.kind=="instance" then inside=r.type and r.type~="none" end
        if inside then r.map=nil end
        P.Add(f,r,r.at,scope,45)
    end
end
