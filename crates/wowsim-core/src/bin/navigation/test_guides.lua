local T=WC.Travel
        local controls={[2996]=22,[5099]=6,[8669]=27,[6740]=2,[254089]=0}
        local terminal={[2996]="split",[5099]="bearing",[8669]="bearing",[6740]="walk",[254089]="split"}
        local check=endpoint
        local function route(start,p,want)
            local j=T.Plan(start,p,nil,{run=7,swim=4.72},{},"Alliance")
            while not j.Step(function() return true end) do end
            local legs=assert(j.legs,j.reason)
            local last=legs[#legs]
            want = want or "walk"
            assert(last.kind==want and legs.drops==0, tostring(last.kind).."~="..want)
            local walk = last.kind=="walk" and last or legs[#legs-1]
            assert(walk and walk.kind=="walk")
            return legs,walk,last
        end
        function endpoint(start,p)
            local id=p.point.npc
            if p.point.service and controls[id] then
                local node=controls[id]
                local legs,walk=route(node>0 and T.Data.nodes[node] or start,p,terminal[id])
                assert(not T.Arrived(legs,walk.walk.endpoint))
                controls[id]=nil
            end
            return "passed"
        end
        function coverage()
            assert(not next(controls))
            local D=T.Data
            route(D.nodes[23],{c=1,x=2151.3376192626783,y=-4654.008591796855,
                point={npc=4752,map=1454,locationKind="reference"}})
            for _,id in ipairs({48,53,69,3242}) do
                assert(check(D.nodes[65],D.nodes[id])=="reachable")
            end
            local portal=route(D.nodes[27],D.transfers[542].stops[2])
            assert(portal[2].kind=="portal")
        end
