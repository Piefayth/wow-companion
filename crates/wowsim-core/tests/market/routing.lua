ROUTING:Enable()
    local E=WC.Errands
    local function poll()
        for i=1,100 do
            if not POLL:IsShown() then return end
            POLL.scripts.OnUpdate()
        end
        error("still polling")
    end
    local use=WC.Use
    WC.Use=function(cap)
        if cap~="itemSource" then return use(cap) end
        return {npc=function(id,service)
            assert(id==3407 and service=="repair")
            return {spawns={{map=1,x=2,y=2,surfaces={}}, {map=1,x=3,y=2,locationKind="reference"},
                {map=1,x=4,y=2,locationKind="spot",surfaces={{z=18}}}}}
        end}
    end
    local choices=E.Spots({place={npc=3407,service="repair"}})
    assert(#choices==1 and choices[1].x==4 and choices[1].surfaces[1].z==18)
    WC.Use=use
    local replies, refusal = {}, nil
    local request = {refusal=function() return refusal end,finish=function(why) replies[#replies+1]=why or RESULT end}
    assert(E.Route("Town run",true,request))
    refusal="Launch expired"
    poll()
    assert(replies[1]==refusal and not RESULT and not AIMED)
    refusal=nil
    assert(E.Route("Town run",true,request))
    poll()
    assert(#replies==2 and replies[2]==RESULT and #RESULT.legs==4)
    assert(E.Route("Town run",true,request))
    POLL.scripts.OnUpdate()
    ESTIMATE=5
    FLIGHTS()
    poll()
    assert(#replies==3 and replies[3]=="Route replaced")
    assert(RESULT and RESULT.total==20 and #RESULT.legs==4, PROBLEM)
    assert(AIMED==2 and #PINS==4 and PINS[1].surfaces[1].ze==.5 and PINS[3].map==2 and PINS[4].map==1)
    assert(PINS[3].label=="Mail" and PINS[4].label=="Return")
    assert(#E.Stops("Town run")==5)
    assert(E.Away(STEPS[2])~="Arrived")
    HERE=2
    assert(E.Away(STEPS[2])=="Arrived" and not STEPS[2].doneAt)
    assert(E.CurrentStep("Town run")==STEPS[2])
    STEPS[2].doneAt=1
    assert(E.CurrentStep("Town run")==STEPS[3] and not STEPS[3].doneAt)
    ESTIMATE=nil WHY="Destination floor unknown"
    assert(E.Route("Town run"))
    poll()
    assert(not RESULT and PROBLEM:find(WHY,1,true))
    assert(E.Route("Town run"))
    STEPS[3].place.surfaces={}
    assert(E.Route("Town run"))
    poll()
    assert(not RESULT and PROBLEM:find(WHY,1,true))
    local function step(id,x,need)
        return {id=id,plan="Town run",text=tostring(id),place=x and {map=1,x=x,y=1},needs=need and {need}}
    end
    local function route()
        PROBLEM=nil
        assert(E.Route("Town run"))
        poll()
        assert(not PROBLEM,PROBLEM)
        return table.concat(RESULT.sequence,",")
    end
    ESTIMATE=10 WHY=nil
    STEPS={step(4,2,1),step(3,1,2),step(2,2),step(1,1)}
    assert(route()=="1,2,4,3" and RESULT.total==30 and #RESULT.legs==3)
    STEPS={step(1,1,2),step(2,1,1)}
    local ok,why=E.Route("Town run")
    assert(not ok and why:find("circle"))
    STEPS={step(1,nil,2),step(2,nil,1),step(3,3)}
    ok,why=E.Route("Town run")
    assert(not ok and why:find("circle"))
    STEPS={step(1,1,2),step(2,nil,3),step(3,nil,4),step(4,1)}
    assert(route()=="4,3,2,1" and RESULT.total==10 and AIMED==4)
    STEPS[4].doneAt=1
    assert(route()=="3,2,1" and not AIMED)
    STEPS[1].doneAt=1
    assert(not E.Route("Town run") and not AIMED and not RESULT)

    STEPS={step(1,1),step(2,2,1)}
    assert(E.Route("Town run"))
    POLL.scripts.OnUpdate()
    STEPS[2].place.x=4
    STEPS[3]=step(3,5,2)
    poll()
    assert(RESULT.total==30 and not STEPS[2].at and E.Where(STEPS[2]).x==4 and PINS[3].x==5)
    STEPS[2].place.x=6
    E.RouteChanged("Town run")
    poll()
    assert(E.Where(STEPS[2]).x==6 and PINS[2].x==6)
    local prior=RESULT
    REJECT=true
    STEPS[2].place.x=31
    assert(E.Route("Town run"))
    poll()
    assert(RESULT==prior and not STEPS[2].at and PINS[2].x==6 and PROBLEM:find("unavailable"))
    REJECT=nil
    STEPS={step(1,1),step(2,2,1)}
    STEPS[1].place.surfaces={{c=1,x=1,y=1,z=7},{c=1,x=1,y=1,z=4}}
    QUOTE=function(a,b)
        if b.x==1 then
            local s=b.surfaces[1]
            assert(#b.surfaces==1)
            return {seconds=s.z,endpoint=s}
        end
        return {seconds=a.z==7 and 2 or 20,endpoint=b}
    end
    assert(route()=="1,2" and RESULT.total==9 and PINS[1].surfaces[1].z==7)
    JUMPS={{name="jump",map=1,x=5,y=1,cast=1,ready=3,cooldown=0}}
    STEPS={step(1,1)}
    QUOTE=function(a,b)
        return {seconds=a.x==5 and 1 or 9,endpoint=b}
    end
    assert(route()=="1" and RESULT.total==5 and RESULT.legs[1].jump=="jump")
    JUMPS=nil
    QUOTE=function(_,b) return {seconds=1,endpoint=b} end
    STEPS={}
    for i=1,31 do STEPS[i]=step(i,i,i>1 and i-1) end
    route()
    assert(#RESULT.sequence==31 and RESULT.total==31)
    for i=32,33 do
        STEPS[i]=step(i,i,i-1)
        ok,why=E.Route("Town run")
        assert(not ok and why:find("31"))
    end
    STEPS={}
    for i=1,12 do STEPS[i]=step(i,i) end
    assert(route()=="1,2,3,4,5,6,7,8,9,10,11,12")
    STEPS[13]=step(13,13)
    assert(E.Route("Town run"))
    poll()
    assert(PROBLEM:find("4096"))
