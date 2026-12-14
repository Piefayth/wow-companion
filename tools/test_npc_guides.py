"""Check saved NPC guides against every shipped observation, without a player journal.

    python -I tools/guard.py tools/test_npc_guides.py

These are guide round trips and local flight contacts, not a promise that
every floor is known or that every character can walk to every NPC.
"""
from pathlib import Path
import csv
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).parent))
from audit_npc_guides import audit, HEADER, review
from audit_service_approach import runtime


if __name__ == "__main__":
    lua = runtime(False)
    flights = list(lua.globals().flights().values())
    assert flights, "no flight controls loaded"
    for r in flights:
        assert r[4] == "walk", (r[1], r[2], r[4])
    lua.execute("""
        local T=WC.Travel
        local controls={[2996]=22,[5099]=6,[8669]=27,[6740]=2,[254089]=0}
        local check=endpoint
        local function route(start,p)
            local j=T.Plan(start,p,0,nil,{run=7,swim=4.72},{},"Alliance")
            while not j.Step(function() return true end) do end
            local legs=assert(j.legs,j.reason)
            local last=legs[#legs]
            assert(last.kind=="walk" and legs.drops==0)
            return legs,last
        end
        function endpoint(start,p)
            local id=p.point.npc
            if p.point.service and controls[id] then
                local node=controls[id]
                local legs,last=route(node>0 and T.Data.nodes[node] or start,p)
                assert(not T.Arrived(legs,last.walk.endpoint))
                if id==2996 then assert(last.to.floors) end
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
    """)
    rows = audit(lua)
    lua.globals().coverage()
    tested = {(r[0], r[2]) for r in rows if r[3] == "flight" and r[6] == "3D"}
    missing = {(r[1], r[2]) for r in flights} - tested
    assert not missing, f"missing flight guide evidence: {sorted(missing)}"
    print(len(flights), "flight contacts;", sum(bool(r[6]) for r in rows), "spot/role reloads")
    with tempfile.TemporaryDirectory() as folder:
        prior = Path(folder) / "controls.csv"
        good = (1, "A", 1, "bank", "personal", "reachable", "3D", 1.0, 2.0)
        edge = (1, "A", 1, "bank", "personal", "boundary", "XY", 1.0, 2.0)
        with prior.open("w", newline="") as f:
            csv.writer(f).writerows([HEADER, good, edge])
        assert not review(prior, [edge, good])
        assert not review(prior, [good, good])
        assert len(review(prior, [edge, edge])) == 3
        assert len(review(prior, [edge])) == 2
