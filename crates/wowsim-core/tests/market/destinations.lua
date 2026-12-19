local E=WC.Errands
    local which, held, nav, rec
    local first={map=1,x=1.001,y=3,service="repair",surfaces={{c=1,x=7,y=8,z=18,ze=.5}}}
    local vendor={map=1,x=1.001,y=3,service="vendor",surfaces={{c=1,x=7,y=8,z=35}}}
    local far={map=2,x=5,y=3,service="mail"}
    STEPS={
        {id=1,text="Objective",plan="Town run",place=first,doneAt=1,done={quest={id=10,state="complete"}}},
        {id=2,text="Repair",plan="Town run",place=first,needs={1}},
        {id=3,text="Turn in",plan="Town run",place=vendor,needs={2},done={quest={id=10,state="turnedin"}}},
        {id=4,text="Mail",plan="Town run",place=far,needs={3}},
        {id=5,text="Return",plan="Town run",place={map=1,x=1.002,y=3,service="repair"},needs={4}},
    }
    WC.Module=function() ROUTING={Event=function(_,_,fn) FLIGHTS=fn end,On=function() end} return ROUTING end
    WC.Aim={
        RestoreWith=function() end, Can=function() return true end, Holds=function(_,id) return id==AIMED end,
        Key=function() return AIMED end,
        Arrived=function(owner,id) return owner=="errands" and id==HERE end,
        Watch=function() local token=held return function() return token==held end end,
        Release=function() held,AIMED=nil,nil end,
        Set=function(_,id,pins) if REJECT then return "rejected" end AIMED=id PINS=pins held={} return "accepted" end,
    }
    E.RouteRecord=function() return RESULT end
    E.Routed=function() return true end
    E.SaveRoute=function(_,r) RESULT=r end
    E.MinutesText=tostring
    E.MarkRouted=function() end
    E.Changed=function() end
    WC.Say=function() end
    WC.Problem=function(why) PROBLEM=why end
    C_Map.GetBestMapForUnit=function() return 1 end
    ESTIMATE=10
    function debugprofilestop() return 0 end
    WC.Arrow={Trip=function()
        return {start={map=1,x=0,y=0},jumps=JUMPS or {},valid=function() return true end,quote=function(a,b)
            assert((a.map or a.c) and b.map and b.stop)
            if b.service=="vendor" then assert(b.surfaces[1].z==35) end
            if QUOTE then return QUOTE(a,b) end
            coroutine.yield()
            if ESTIMATE then return {seconds=ESTIMATE,endpoint=b} end
            return nil,WHY
        end}
    end}
    WC.Use=function(cap) if cap=="nav" then return nav end end
    WC.Background=function(fn)
        local f=CreateFrame("Frame")
        POLL=f
        f:Show()
        f:SetScript("OnUpdate",function() if fn(100) then f:Hide() end end)
    end
