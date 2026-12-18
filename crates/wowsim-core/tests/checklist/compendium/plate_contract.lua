local C,M=HarvestChecklist,Harvest.Model
local settings={"nameplateMaxDistance","nameplateShowAll","nameplateShowEnemies","nameplateShowFriendlyNpcs","nameplateShowEnemyMinus","nameplateShowOffscreen"}
local function check(schema,sample,key,value,expected)
    local header={kind="session",time=1000,schema=schema,start="login",install="A"}
    local state={life=1,npc=123,near=15,combat=false,threat=-1,dead=false,tap=false,mine=false}
    local rec={map=7,x=500,y=500,ms=1001,loading=false}
    for i,k in ipairs(settings) do header[k]=i==1 and "45" or "1" end
    if sample then
        for _,k in ipairs(settings) do rec[k]=header[k] end
        rec.kind,rec.art,rec.sample,rec.eligible,rec.complete,rec.rows="at",1,1,true,true,{state}
    else rec.kind,rec.edge="edge","in" end
    if key then
        local t=state[key]~=nil and state or rec[key]~=nil and rec or header
        t[key]=value
    end
    if not sample then for k,v in pairs(state) do rec[k]=v end end
    local text=M.Line(header,0).."\n"..M.Line(rec,1).."\n1 count"
    local f,reach=C.Places.Facts()
    C.Records.Read(text,function(r,t)
        if r.kind=="session" then reach=tonumber(r.nameplateMaxDistance) end
        C.Places.Add(f,r,t,1,reach)
    end)
    assert(C.Places.HasLiveEvidence(f,7,123)==expected,text)
end
for _,schema in ipairs({28,29}) do
    for _,sample in ipairs({false,true}) do
        if not sample or schema==29 then
            local function case(...) check(schema,sample,...) end
            case(nil,nil,true)
            case("mine",nil,not sample)
            for k,v in pairs({tap=true,dead=true,combat=true,threat=0,loading=true}) do
                case(k,v,false)
                case(k,nil,false)
            end
            for _,key in ipairs(settings) do
                case(key,"0",false)
                case(key,nil,false)
            end
            if sample then
                case("eligible",false,false)
                case("eligible",nil,false)
                case("complete",false,true)
                case("nameplateMaxDistance","44",false)
            else case("nameplateMaxDistance","46",true) end
        end
    end
end
