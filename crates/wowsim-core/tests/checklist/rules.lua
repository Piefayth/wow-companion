C=HarvestChecklist or {}
M,G,R,T=Harvest.Model,C.Grid,C.Records,C.Places
SCHEMA=M.Schema.version
function equal(a,b,path)
    if type(a)~="table" or type(b)~="table" then
        assert(a==b, (path or "value").." "..tostring(a).." ~= "..tostring(b))
        return
    end
    for k,v in pairs(a) do equal(v,b[k],(path or "").."."..k) end
    for k in pairs(b) do assert(a[k]~=nil,"unexpected "..k) end
end
function trusted(schema)
    return {kind="session",schema=schema or 17,time=1,start="login",nameplateMaxDistance="45",nameplateShowFriendlyNpcs="1",
        nameplateShowEnemies="1",nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1"}
end
function calm(r)
    r.tap,r.combat,r.target,r.threat=false,false,false,-1
    return r
end
function uniform(a,b) return a+(b-a)*math.random() end
function pick(...) return (select(math.random(select("#",...)),...)) end
function noop() end
function dist(x,y) return math.sqrt(x*x+y*y) end
function round(x,scale) return math.floor(x*scale+.5)/scale end
