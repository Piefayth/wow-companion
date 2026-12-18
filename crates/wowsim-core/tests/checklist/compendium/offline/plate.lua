local accepted=function(text)
            local C = HarvestChecklist
            local f, reach = C.Places.Facts()
            C.Records.Read(text, function(rec, t)
                if rec.kind == "session" then reach = tonumber(rec.nameplateMaxDistance) end
                C.Places.Add(f, rec, t, 1, reach)
            end)
            return C.Places.HasLiveEvidence(f, 7, 123)
        end
local settings={nameplateMaxDistance="45",nameplateShowAll="1",nameplateShowEnemies="1",nameplateShowFriendlyNpcs="1",
    nameplateShowEnemyMinus="1",nameplateShowOffscreen="1"}
local results={}
for _,kind in ipairs({28,29,30}) do
    local sample=kind==30
    local function check(k,v,expected)
        local head={kind="session",time=1000,schema=math.min(kind,29),start="login",install="A"}
        local state={life=1,npc=123,near=15,combat=false,threat=-1,dead=false,tap=false,mine=false}
        local rec={map=7,x=500,y=500,ms=1001,loading=false}
        for key,value in pairs(settings) do head[key]=value if sample then rec[key]=value end end
        if sample then rec.kind,rec.art,rec.sample,rec.eligible,rec.complete,rec.rows="at",1,1,true,true,{state}
        else rec.kind,rec.edge="edge","in" end
        if k then
            local t=state[k]~=nil and state or rec[k]~=nil and rec or head
            t[k]=v
        end
        if not sample then for key,value in pairs(state) do rec[key]=value end end
        local text=table.concat({Harvest.Model.Line(head,0),Harvest.Model.Line(rec,1),"1 count"},"\n")
        assert(accepted(text)==expected,text)
        results[#results+1]={text,expected}
    end
    check(nil,nil,true)
    check("mine",nil,not sample)
    for key,value in pairs({tap=true,dead=true,combat=true,threat=0,loading=true}) do check(key,value,false) check(key,nil,false) end
    for key in pairs(settings) do check(key,"0",false) check(key,nil,false) end
    if sample then
        check("eligible",false,false) check("eligible",nil,false) check("complete",false,true) check("nameplateMaxDistance","44",false)
    else check("nameplateMaxDistance","46",true) end
end
return results
