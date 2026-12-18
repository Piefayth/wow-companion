local C,T = HarvestChecklist,WC.Travel
C.Sources.EGLink=function() return CompendiumEGLink end
C.Sources.DropTables=function() end
F,read=reader()
function goal(id,map,x,y,role)
    local c,art,top,left,w,h=unpack(maps[map])
    local node,claim=C.Claims.Flight(id),C.Claims.Npc(id)
    local e=C.Book.blank(id)
    e.claims=claim
    local pick=role and C.BookIndex.pick(role)
    local confirmed=pick and C.BookIndex.answers(e,pick)=="yes"
    local surfaces=C.Places.Surfaces(F,id,map,c,art,pick and (pick.services or pick.surface) or role,
        top,left,{w=w,h=h},node,claim,confirmed)
    local visits=C.Places.Visits(claim,map,c,top,left,{w=w,h=h})
    return {c=c,x=top-y*h/100,y=left-x*w/100,surfaces=surfaces,visits=visits,radius=C.Places.WINDOW}
end
function run(src,pin)
    local j=T.Plan(src,pin,nil,{run=14,swim=4.72},{},"Horde")
    while not j.Step(function() return true end) do end
    if not j.legs then return j.reason end
    local list={}
    for _,l in ipairs(j.legs) do list[#list+1]=l.kind end
    return table.concat(list,"/")
end
function flights()
    local rows={}
    for id in pairs(CompendiumEGLink.flight) do
        local q=C.Claims.Npc(id)
        local n=T.Data.nodes[C.Claims.Flight(id)]
        if q and n then
            for map,ps in pairs(q.points) do
                if maps[map] and n.c==maps[map][1] then
                    local p=goal(id,map,ps[1].x/10,ps[1].y/10,"flight")
                    rows[#rows+1]={id,map,q.name or "",p.surfaces and run(n,p) or "no matched approach"}
                end
            end
        end
    end
    return rows
end
function endpoint(start,p)
    local reason
    for _,s in ipairs(p.surfaces or {p}) do
        local pin={c=s.c,x=s.x,y=s.y,z=s.z,ze=s.ze,window=s.window,
            locationKind=p.point and p.point.locationKind,visits=s.visits,key="goal",interaction=p.surfaces~=nil}
        local places={start,pin}
        local function add(kind,prefix,id,stops)
            for j,v in ipairs(stops) do
                if v.c==s.c then
                    local key=prefix..id.."."..j
                    places[#places+1]={c=v.c,x=v.x,y=v.y,z=v.z,[kind]=id,key=key,id=key}
                end
            end
        end
        for id,tr in pairs(T.Data.transports) do
            if tr.docks and tr.side then add("transport","t",id,tr.docks) end
        end
        for id,tr in pairs(T.Data.transfers) do add("transfer","l",id,tr.stops) end
        for id,tr in ipairs(T.Data.passages) do add("passage","p",id,tr.stops) end
        local step=T.Approach(places,function() end,{})
        local done,q
        repeat done,q,reason=step(function() return true end) until done
        if q and not q.boundary then return "reachable" end
    end
    return reason or "boundary"
end
function cities()
    local starts={[1456]=T.Data.transfers[4171].stops[1],[1454]=T.Data.nodes[23],
        [1458]=T.Data.transfers[20649].stops[2]}
    local rows={}
    for id in pairs(CompendiumEGLink.npc) do
        local q=C.Claims.Npc(id)
        for map,start in pairs(starts) do
            local ps=q.points[map]
            if ps then
                local w=q.windows
                local kind=w.taxiNode and "flight" or (w.banker or w.characterBanker or w.accountBanker) and "bank"
                    or w.auctioneer and "auction" or w.binder and "inn" or w.stableMaster and "stable"
                    or w.trainer and "trainer" or q.repairs and "repair" or w.merchant and "vendor"
                if kind then
                    local status
                    for _,s in ipairs(ps) do
                        local p=goal(id,map,s.x/10,s.y/10,kind)
                        status=endpoint(start,p)
                        if status=="reachable" or p.surfaces then break end
                    end
                    if status==T.UNKNOWN_FLOOR then
                        -- A planning control for every unresolved NPC: the
                        -- full itinerary plans every deck of the same report.
                        local p=goal(id,map,ps[1].x/10,ps[1].y/10,kind)
                        local result=run(start,p)
                        if result:match("split$") then status="shared "..result
                        elseif result:sub(1,#T.UNKNOWN_FLOOR+2)==T.UNKNOWN_FLOOR..": " then status="parted: "..result
                        else error(table.concat({map,id,status,tostring(result)},":")) end
                    end
                    rows[#rows+1]={id,map,q.name or "",kind,status}
                end
            end
        end
    end
    return rows
end
