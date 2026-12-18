local E, A, nav = WC.Errands, WC.Aim, WC.Use("nav")
    local jobs, trips, ready = {}, 0, false
    WC.Background=function(fn) jobs[#jobs+1]=fn end
    function debugprofilestop() return 0 end
    WC.Safely=function(_,fn,...) return fn(...) end
    WC.Send=function(msg,...) if HEARS[msg] then HEARS[msg](...) end end
    WC.Use=function(k) if k=="nav" then return nav end end
    WC.Has=function(k,f) return (WC.Use(k) or {})[f] end
    nav.aim=function() return "accepted" end
    nav.travel=function(_,_,_,_,x) return x end
    nav.spotApproach=function() if not ready then return false end return {{z=2}} end
    WC.Arrow={Trip=function()
        trips=trips+1
        return {start={x=0},jumps={},valid=function() return true end,quote=function(a,b)
            coroutine.yield()
            return {seconds=math.abs(b.x-a.x),endpoint=b}
        end}
    end}
    for _,m in ipairs(MODULES) do if m.Enable then m:Enable() end end
    local function add(x,step,level)
        return E.Get(assert(E.Add{text=tostring(x),plan="P",step=step,everyone=true,
            place={map=1,x=x,y=1},done={level=level or 50}}))
    end
    local far,near=add(50,1),add(10,2)
    near.place.surfaces={{x=10,y=1,z=2},{x=10,y=1,z=1}}
    E.Resolve(near)
    assert(E.Route("P") and not jobs[1](100))
    E.SetTracker(false)
    SCRIPTS.OnEvent(nil,"BAG_UPDATE_DELAYED")
    WC.Send("MAIL_CHANGED")
    SCRIPTS.OnUpdate(nil,10)
    for i=1,20 do if jobs[1](100) then break end end
    assert(trips==1 and E.Plan("P")[1]==near and E.List()[1]==near)
    assert(E.Where(near).surfaces[1].z==1 and not near.at and not far.at and far.step==1 and near.step==2)
    local original=UnitFullName
    UnitFullName=function() return "B","Realm" end
    assert(E.Plan("P")[1]==far and not E.RouteRecord("P") and E.Where(near).surfaces[1].z==2)
    UnitFullName=original
    assert(E.Measured(far.id).eta==50)
    assert(E.Edit(far.id,{place={map=1,x=3,y=1}}))
    assert(not E.Measured(far.id) and not E.RouteRecord("P"))
    SCRIPTS.OnUpdate(nil,10)
    assert(E.Measured(far.id).eta==3)
    for i=1,20 do if jobs[2](100) then break end end
    assert(trips==2 and E.Plan("P")[1]==far)
    assert(A.Set("panel","npc:7",{{npc=7,map=1,x=8,y=1}})=="deferred")
    assert(E.Remove(far.id) and not E.Measured(far.id) and not E.Where(far))
    ready=true
    assert(jobs[#jobs](100) and A.Holds("panel","npc:7"))
    local done=add(20,2,11)
    SCRIPTS.OnUpdate(nil,10)
    assert(E.Measured(done.id))
    LEVEL=11
    SCRIPTS.OnEvent(nil,"PLAYER_LEVEL_UP")
    assert(done.doneAt and not E.Measured(done.id) and not E.Where(done))
    assert(E.Plan("P")[1]==done and E.Plan("P")[2]==near)
    -- A save written by an older solver (the player's, 2026-12-13: stops as text, no sequence) is
    -- never served as a route: it is dropped as the save is met, the plan solved again.
    local name, realm = UnitFullName("player")
    local mine = WowCompanionErrandsDB[name .. "-" .. realm]
    mine.routes = { Legacy = { at = 1, total = 6, stops = { "1454 57.5,53.9 Old stop" },
        legs = { { text = "Old stop", where = "Voggah Deathgrip", seconds = 6 } } } }
    for _, m in ipairs(MODULES) do if m.name == "ErrandsRoutes" then m:Enable() end end
    assert(#E.List() >= 1 and not E.RouteRecord("Legacy") and next(mine.routes) == nil)
    E.SaveRoute("Priced", { at = 1, legs = { { text = "Stop", seconds = 60 } }, sequence = {}, stops = {}, total = 60 })
    assert(E.RouteText("Priced"):find("Stop", 1, true))
