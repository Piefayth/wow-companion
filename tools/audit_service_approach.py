"""Replay Horde city service guides or test the client's flight endpoints.

    python -I tools/guard.py tools/audit_service_approach.py [--journal] [--guides file.json | --cities]

Guides are [npc, map, x%, y%, role, name] from nav find; walk from a fixed
city entrance, no flights. --cities checks reachable floors (not paths or
live solver pins) from a fixed point in each Horde capital; a report over several decks is
planned to every deck (T.Plan), steered along their shared stretch or parting at the start.
By default check each outdoor
taxi NPC with a matched client node from that node (endpoint test only).
"""
import csv
import json
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import plan_replay
from places_truth import frames
from plan_replay import READER


def runtime(journal):
    lua = plan_replay.runtime(60)
    addon = Path(plan_replay.ADDON)
    lua.execute("Harvest={} CompendiumEGLink={npc={},flight={}} HarvestChecklist={BookFormat={TRAINER={}}}")
    lua.execute("WC.Perf.Wrap=function(_,fn) return fn end")
    for name in ("Harvest/Model", "Harvest_Checklist/Grid", "Harvest_Checklist/Sources",
                 "Harvest_Checklist/Places", "Harvest_Checklist/Claims",
                 "Harvest_Checklist/Book", "Harvest_Checklist/Find", "Harvest_Checklist/BookIndex"):
        lua.execute((addon / (name + ".lua")).read_bytes())
    for pack in ("npc", "flight"):
        for file in (addon / "Compendium_EGLink").glob(f"Data_{pack}_*.lua"):
            lua.execute(file.read_bytes())
    lua.execute(READER + RUN)
    g = lua.globals()
    data = Path(os.environ["LOCALAPPDATA"]) / "wow-companion/gamedata/1.60.1.71346"
    with (data / "UiMapXMapArt.csv").open(encoding="utf-8-sig") as f:
        art = {int(r["UiMapID"]): int(r["UiMapArtID"]) for r in csv.DictReader(f) if not int(r["PhaseID"])}
    for ui, m in frames(data).items():
        if m.instance in (0, 1, 2991):
            g.maps[ui] = lua.table_from([m.instance, art.get(ui), *m[1:]])
    if journal:
        import compendium
        for record in compendium.observations():
            g.read(lua.table_from(record, recursive=True))
    return lua


RUN = """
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
                    rows[#rows+1]={id,map,q.name,p.surfaces and run(n,p) or "no matched approach"}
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
                    rows[#rows+1]={id,map,q.name,kind,status}
                end
            end
        end
    end
    return rows
end
"""


def main():
    lua = runtime("--journal" in sys.argv)
    g = lua.globals()
    if "--cities" in sys.argv:
        rows = sorted(tuple(r[i] for i in range(1, 6)) for r in g.cities().values())
        for ui in (1456, 1454, 1458):
            city = [r for r in rows if r[1] == ui]
            bad = [r for r in city if r[4] != "reachable"]
            shared = sum(r[4].startswith("shared") for r in city)
            parted = sum(r[4].startswith("parted") for r in city)
            print(ui, len(city), "services;", len(bad), "without a resolved endpoint;", shared,
                  "steered along the decks' shared stretch;", parted, "parting at the start")
            for r in bad:
                print(*r)
    elif "--guides" in sys.argv:
        guides = json.loads(Path(sys.argv[sys.argv.index("--guides")+1]).read_text())
        for id, ui, x, y, role, name in guides:
            assert ui == 1456
            pin = g.goal(id, ui, x, y, role)
            print(id, name, role, "3D" if pin.surfaces else "map", g.run(g.WC.Travel.Data.transfers[4171].stops[1], pin))
    else:
        rows = sorted(tuple(r[i] for i in range(1, 5)) for r in g.flights().values())
        for r in rows:
            if r[3] != "walk":
                print(*r)
        print(len(rows), "flight NPC/map pairs;", sum(r[3] == "walk" for r in rows), "endpoint walks")


if __name__ == "__main__":
    main()
