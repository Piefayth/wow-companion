"""Replay failed Tal guides from Mulgore and Thunder Bluff, and the bank's overlapping levels.

    python -I tools/guard.py tools/test_thunder_bluff.py
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from audit_service_approach import runtime

if __name__ == "__main__":
    lua = runtime(False)
    lua.execute("""
    local T,C=WC.Travel,HarvestChecklist
    local p=goal(2995,1456,46.52605170284454,49.42765209504656,"flight")
    assert(p.surfaces[1].window.node==22 and p.surfaces[1].z==T.Data.nodes[22].z)
    assert(not goal(2995,1456,46.53,49.43,"bank").surfaces)
    assert(not goal(2995,1454,46.53,49.43,"flight").surfaces)
    local from={
        {c=1,x=-2280.60009765625,y=-371,z=-9.56808748,ze=.14944},
        {c=1,x=-2269.60009765625,y=-438.1000061,z=-7.9107116,ze=.143296},
    }
    for _,s in ipairs(from) do
        local hold={}
        while not T.Load(s.c,s.x,s.y,hold) do end
        local at=assert(T.Locate(s.c,s.x,s.y,s.z,nil,s.ze))
        assert(at)
        s.a,s.p,s.dataset=at.a,at.p,at.dataset
        local path=run(s,p)
        assert(path=="walk/lift/walk",path)
    end
    -- Dec 13 plan traces (rounded world coordinates). A direct NPC guide
    -- has no service filter, but must use the same measured flight contact.
    local direct=goal(2995,1456,46.52605170284454,49.42765209504656)
    assert(direct.surfaces[1].window.node==22)
    local function check(s,expected)
        for _,target in ipairs({p,direct}) do
            local path=run(s,target)
            assert(path==expected,path)
        end
    end
    -- (the inner spiral is walked on the maps baked 2026-12-16, where the bake splits a watershed region over itself:
    -- its surveyed passage is no longer the way)
    check({c=1,x=-1556.6,y=145.3,z=-7.9},"walk/lift/walk")
    check({c=1,x=-1276.9,y=99.3,z=128.7},"walk")
    check({c=1,x=-1253.3,y=111,z=128.8},"walk")
    for _,id in ipairs({4171,47296}) do
        local path=run(T.Data.transfers[id].stops[1],p)
        assert(path=="walk",path)
    end
    local s=T.Data.transfers[4171].stops[1]
    for _,b in ipairs({{8357,46.9,59,"lower or upper"},{8356,46.85416666569341,58.32187500493464,"lowest or middle or highest"},
        {2996,47.4,58.3,"lower or upper"}}) do
        local g=goal(b[1],1456,b[2],b[3],"bank")
        local j=T.Plan(s,g,nil,{run=14,swim=4.72},{},"Horde")
        while not j.Step(function() return true end) do end
        do
            -- The bank's decks are reachable: over every banker's visits the floor at 128.25 and, on the maps baked
            -- 2026-12-16, of the same component walked to from the lift without a drop, the surface at 139.3 to 141
            -- and, for 8356, the one at 143.5 to 143.7 at other visits, a storey of its own (its region
            -- shares heightfield columns with the 140's: Recast's stacking); the one at 148 over 8356's and 2996's is a
            -- component no walk reaches, never a deck. Neither the centre nor a visit (no height) identifies one: the
            -- walk to the decks is shared up to where they part, which names the decks and is never an arrival.
            local split=assert(j.legs,j.reason)[#j.legs]
            local words=T.UNKNOWN_FLOOR..": "..b[4]
            assert(#j.legs==2 and j.legs[1].kind=="walk" and split.kind=="split" and split.name==words,split.name)
            local e=j.legs[1].walk.endpoint
            assert(split.to.x==e.x and split.to.y==e.y and not T.Arrived(j.legs,e))
            -- From the place they part, they part at once: words, no way.
            local there={c=e.c,x=e.x,y=e.y,a=e.a,p=e.p,dataset=e.dataset}
            local k=T.Plan(there,g,nil,{run=14,swim=4.72},{},"Horde")
            while not k.Step(function() return true end) do end
            assert(not k.legs and k.reason==words,k.reason)
        end
        -- Guided from the banker's own page (no service asked) the banker's reports are still its visits: the
        -- same way as picking Bank.
        local own=goal(b[1],1456,b[2],b[3])
        assert(own.visits and #own.visits==#g.visits)
        assert(run(s,own)==run(s,g))
        g.visits=nil
        assert(run(s,g)=="walk/split")
    end
    local link
    for _,l in ipairs(T.Data.passages) do if l.stops[1].x==-1196.25 then link=l end end
    local a,b=unpack(link.stops)
    assert(not T.InPassage(nil,a.x,a.y,link,130,.1,true))
    assert(not T.InPassage(nil,b.x+2,b.y,link,b.z,.1,true))
    assert(not T.InPassage(nil,(a.x+b.x)/2,(a.y+b.y)/2,link))
    """)
    print("Tal and both upper landings passed. The bank's three bankers over their reachable decks, steered to where they part.")
