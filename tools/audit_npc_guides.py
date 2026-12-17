"""NPC evidence, guide transport and outdoor endpoint audit on this PC.

    python -I tools/guard.py tools/audit_npc_guides.py [--journal] [--csv path] [--compare prior.csv]

Uses the shipped Forever observation packs, not unverified reference pins.
Raw report maps, not the UI's zone remapping. Inventory every NPC, explicitly
separate areas and unplaced subjects. Exercise observed stationary centres
through the panel and book for the first spot, Guide for siblings, then
Aim login and the planner's approach check. Fixed
continent starts with city overrides, docks, transfers and passages, not an itinerary,
a measure of NPC presence, a faction check or proof of physical arrival.
Compare like sources. Lost reachable spots, lost 3D evidence and new failures
require review. A changed centre counts as a changed spot, not a near match.
"""
import argparse
from collections import Counter
import csv
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from audit_service_approach import runtime, plan_replay

SETUP = """
local C=HarvestChecklist
local function noop() end
C.Sources.DropTables=function() return CompendiumDropTables end
C.Sources.Places=function() return CompendiumPlaces end
C.LoadLog={}
C.BookMarket={}
C.OnRecord,C.OnSeen,C.OnNpcChanged,C.ReadWatched,C.Kept,C.OnReset,C.JournalRejected,C.JournalLive=noop,noop,noop,noop,noop,noop,noop,noop
C.Game={
    MapOrigin=function(map) local m=maps[map] return m[1],m[3],m[4] end,
    MapArtID=function(map) return maps[map][2] end,
    MapInfo=function(map) return {name=tostring(map)} end,
    PlayerMap=noop,
}
C.Map=function(map) local m=maps[map] if m then return {w=m[5],h=m[6]} end end
C.Facts=function() return F end
C.Ready=function() return ready end
C.BookFormat.keyOf=function(e) return "npc:"..e.npc end
C.BookFormat.player=noop
C.BookFormat.zoneName=tostring
C.BookFormat.getWants,C.BookFormat.setWants=noop,noop
C.NpcLabel=function(id) return tostring(id) end
WC.KeptEvents, WC.Saved=noop,noop
local module={Event=function(_,_,fn) login=fn end, On=noop}
WC.Module=function() return module end
function enable() module:Enable() end
WowCompanionAimDB={}
caps={}
WC.Provide=function(name,_,api) caps[name]=api end
WC.Has=function(name,method) return caps[name] and caps[name][method]~=nil end
WC.Use=function(name) return caps[name] end
WC.Safely=function(_,fn,...) return fn(...) end
WC.Row={Command=function(r) return r end,Address=noop,Kind=function() return "door" end}
WC.Pages={Register=function(key,api) if key=="compendium" then pages=api end end}
C.BookPlaces={list=function(set) return {set=set} end,name=function() return "Test" end}
C.BookListModel={of=function() return {items={bookRow}} end}
WC.Style={TONE={}}
WC.Background=function(fn) assert(not pending) pending=fn end
"""
BIND = """
-- Keep all sibling spawns in the resolver, with the raw report map selected.
local C=HarvestChecklist
C.BookStore.entry=function(_,id) assert(current.npc==id) return current end
C.BookStore.sliceEnd=math.huge
C.BookStore.locations=function(e)
    local map=next(e.maps)
    return {{map=map,placed=C.BookStore.placeOf(e,map)}}
end
C.BookStore.nameIn=function(key) return key end
"""
CHECK = """
enable()
local C,T=HarvestChecklist,WC.Travel
-- Exclude tooltip, reputation and loot joins. Both real providers use candidates().
caps.compendium.thing=function(kind,id)
    local r=caps.itemSource[kind](id)
    return {name=r.name,spots=r.spawns}
end
local function equal(a,b)
    if type(a)~='table' then return a==b end
    if type(b)~='table' then return false end
    for k,v in pairs(a) do if not equal(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return true
end
caps.nav.aim=function(map,x,y,label,p)
    assert(not drawn and p.map==map and p.x==x and p.y==y)
    drawn=p
    return "accepted"
end
WC.Pages.Row=function(key)
    local p=WC.Pages.Parse(key)
    local r=caps.compendium.thing(p.sub,tonumber(p.arg))
    return {spot=r.spots[1],name=r.name}
end
WC.Pages.Parse=function(key)
    return {domain='compendium',kind='thing',sub='npc',arg=key:match('^npc:(%d+)$')}
end
local starts={[1456]=T.Data.transfers[4171].stops[1],[1454]=T.Data.nodes[23],
              [1458]=T.Data.transfers[20649].stops[2]}
for _,tr in pairs(T.Data.transports) do
    for _,dock in ipairs(tr.docks or {}) do
        if dock.c==2991 then starts[2521]=dock end
    end
end
local function check(e,map,s,role)
    local id=e.npc
    local key="npc:"..id
    local m=C.Map(map)
    local x,y=s.x/m.w*100,s.y/m.h*100
    local anchor
    for _,a in ipairs(C.BookStore.anchors(selected,map,e,role)) do
        if a.spot==s then anchor=a break end
    end
    if not anchor then return "excluded by service" end
    local function verify()
        assert(drawn and drawn.npc==id and drawn.map==map and drawn.service==role
            and drawn.x==x and drawn.y==y, key.." identity")
        assert(equal(drawn.surfaces,anchor.surfaces)
            and equal(drawn.visits,anchor.visits),key.." evidence")
    end
    ready,drawn=true,nil
    local spot, first
    for i,p in ipairs(caps.itemSource.npc(id,role).spawns) do
        if p.x==x and p.y==y and p.locationKind=="spot" then spot,first=p,i==1 break end
    end
    assert(spot,key.." missing spot")
    if first and not role then
        local spec={sections={{kind="actions",buttons={{label="Guide",guide={to=key}}}}}}
        local row=WC.PanelBuild.Build(spec).items[1]
        row.action.fn()
        verify()
        drawn=nil
    end
    if first then
        bookRow={name=key,e=e,map=map,service=role,placed=selected}
        local page=pages.build({kind="list",sub="nearby",raw="compendium:nearby"})
        page.items[1].secondary.fn()
    else
        WC.Aim.Guide("Panel",spot).fn()
    end
    verify()
    -- Copy the saved data like a client reload, not a second draw of the
    -- same mutable point. The journal hasn't yet been published at login.
    local function saved(t)
        if type(t)~="table" then return t end
        local out={}
        for k,v in pairs(t) do out[k]=saved(v) end
        return out
    end
    local before=drawn
    WowCompanionAimDB=saved(WowCompanionAimDB)
    drawn,ready=nil,false
    login()
    if pending then
        assert(not drawn and not pending())
        ready=true
        assert(pending())
        pending=nil
    end
    ready=true
    verify()
    assert(equal(drawn,before),key.." reload")
    -- Also restore the failure class: only identity, service and XY persisted.
    WowCompanionAimDB.target.points={{map=map,x=x,y=y,npc=id,service=role}}
    ready,drawn=false,nil
    login()
    assert(pending and not drawn and not pending())
    ready=true
    assert(pending())
    pending=nil
    verify()
    if anchor.surfaces then
        local wrong={npc=id,map=map,x=x+100,y=y,service=role}
        local surface,visits=caps.nav.spotApproach(wrong)
        assert(not surface and not visits,key.." borrowed another centre")
        if #selected.spots==1 and not selected.areas[1] then
            WowCompanionAimDB.target={owner="compendium",key=key,points={wrong}}
            drawn=nil
            login()
            verify()
            assert(drawn.locationKind=="spot" and drawn.radius==nil)
        end
    end
    local c,_,top,left,w,h=unpack(maps[map])
    local p={c=c,x=top-y*h/100,y=left-x*w/100,point=drawn,surfaces=drawn.surfaces,visits=drawn.visits}
    local start=starts[map] or T.Data.nodes[c==1 and 23 or 11]
    return endpoint(start,p),p.surfaces and "3D" or p.visits and "visits" or "XY"
end
function census()
    local index={}
    local function add(id,map,personal)
        local t=index[id] or {}
        index[id]=t
        if map then t[map]=personal or t[map] or false end
    end
    for _,id in ipairs(C.Claims.Ids("npc")) do
        add(id)
        local q=C.Claims.Npc(id)
        for _,side in ipairs({q.points,q.died,q.drops and q.drops.maps or {},q.drops and q.drops.cells or {}}) do
            for map in pairs(side) do add(id,map) end
        end
    end
    for _,page in pairs(F.lives) do for _,v in pairs(page) do add(v.npc,v.map,true) end end
    for id,ms in pairs(F.sights) do for map in pairs(ms) do add(id,map,true) end end
    for id,vs in pairs(F.interactions) do for _,v in ipairs(vs) do add(id,v.map,true) end end
    local pairsList={}
    for id,ms in pairs(index) do
        if not next(ms) then ms[0]=false end
        for map,personal in pairs(ms) do pairsList[#pairsList+1]={id,map,personal} end
    end
    table.sort(pairsList,function(a,b)
        if a[2]==b[2] then return a[1]<b[1] end
        return a[2]<b[2]
    end)
    return pairsList
end
function inspect(id,map,personal)
    local q=C.Claims.Npc(id)
    local e=C.Book.blank(id)
    e.claims,e.maps=q,{[map]=1}
    local rows={}
    local function row(kind,status,evidence,role,s)
        rows[#rows+1]={id,q and q.name or "",map,role or "direct",kind,status,evidence or "",
            s and s.x or "",s and s.y or ""}
    end
    local m=C.Map(map)
    if not m then
        row("other",map==0 and "no map" or "outside outdoor frames")
        return rows
    end
    local live=personal and C.Places.Places(F,map,m,id)
    local points=q and q.points[map]
    if live and live.moved then row("mobile","moving area") return rows end
    local placed
    if points or live and live.spots[1] then
        -- Resolve exactly as the UI does. A direct window and the same
        -- NPC's lower-ranked range estimate are not simultaneous spawns.
        local store=C.BookStore
        local key=id..":"..map
        store.places[key]=live or nil
        local pending
        repeat
            placed,pending=store.placeOf(e,map)
            if pending then assert(store.solve(),"no progress selecting place") end
        until not pending
    end
    if not placed or #placed.spots==0 then
        local area=live and #live.areas>0 or q and (q.died[map] or q.drops and q.drops.cells[map])
        row("other",area and "area only" or "no spot")
        return rows
    end
    local kind=placed.claimed and "crowd" or "personal"
    current,selected=e,placed
    for _,s in ipairs(placed.spots) do
        local function test(role)
            local status,evidence=check(e,map,s,role)
            row(kind,status,evidence,role,s)
        end
        test()
        local w=q and q.windows or {}
        if w.taxiNode then test("flight") end
        if w.banker or w.accountBanker or w.characterBanker then test("bank") end
        if w.auctioneer then test("auction") end
        if w.trainer then test("trainer") end
        if w.merchant then test("vendor") end
        if w.stableMaster then test("stable") end
        if w.binder then test("inn") end
        if q and q.repairs then test("repair") end
    end
    return rows
end
"""


def audit(lua):
    addon = Path(plan_replay.ADDON)

    def load(name):
        lua.execute((addon / (name + ".lua")).read_bytes(), name=name)

    load("Compendium_DropTables/Data")
    for f in sorted((addon / "Compendium_DropTables").glob("Data_mob*.lua")):
        lua.execute(f.read_bytes())
    lua.execute(SETUP)
    load("Compendium_Places/Data")
    load("Harvest_Checklist/Fused")
    load("Harvest_Checklist/BookStore")
    lua.execute(BIND)
    load("Harvest_Checklist/Provide")
    load("WowCompanion/Aim")
    load("WowCompanion_Panels/PanelBuild")
    lua.execute(CHECK)
    g = lua.globals()
    cases = sorted((r[2], r[1], r[3]) for r in g.census().values())
    print(len({r[1] for r in cases}), "NPCs,", len(cases), "inventory rows", flush=True)
    rows = []
    for ui, npc, personal in cases:
        try:
            for r in g.inspect(npc, ui, personal).values():
                rows.append(tuple(r[i] for i in range(1, 10)))
        except Exception as exc:
            raise RuntimeError(f"npc:{npc} map:{ui}") from exc
    return rows


HEADER = "npc name map role source status evidence east_yd south_yd".split()


def review(prior, rows):
    def checks(records):
        passed, failed = Counter(), Counter()
        for npc, _, ui, role, _, status, evidence, x, y in records:
            if not evidence:
                continue
            key = tuple(map(str, (npc, ui, role, x, y)))
            if status == "reachable":
                passed[key + (status,)] += 1
            else:
                failed[key + (status,)] += 1
            if evidence == "3D":
                passed[key + (evidence,)] += 1
        return passed, failed

    with prior.open(newline="", encoding="utf-8") as f:
        reader = csv.reader(f)
        if next(reader) != HEADER:
            raise ValueError("Expected a guide audit CSV")
        old_ok, old_bad = checks(reader)
    if not old_ok:
        raise ValueError("No successful controls in previous audit")
    ok, bad = checks(rows)
    return (old_ok - ok) + (bad - old_bad)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--journal", action="store_true")
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--compare", type=Path)
    args = parser.parse_args()
    if args.compare and args.csv and args.csv.resolve() == args.compare.resolve():
        parser.error("Keep the previous audit separate")
    rows = audit(runtime(args.journal))
    changes = review(args.compare, rows) if args.compare else None
    if args.csv:
        with args.csv.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(HEADER)
            w.writerows(rows)
    for pair, count in sorted(Counter((r[3], r[5]) for r in rows).items()):
        print(*pair, count)
    if changes:
        for key in sorted(changes):
            print("review", *key, changes[key])
        raise SystemExit("Guide coverage changed; inspect the listed controls before release")


if __name__ == "__main__":
    main()
