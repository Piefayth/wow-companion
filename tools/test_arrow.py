"""Our arrow (addon/WowCompanion_Nav/Arrow.lua) on a stand-in of the game (python -I tools/guard.py tools/test_arrow.py; needs lupa).

The raw aim never steers. On a priced straight walk, body and highlight point
at the destination to a thousandth of a radian and show whole yards. Check
unreadable pose, taxi status, release and rejected map conversions.
  5. an aim at a map with no place in the world: rejected, preserving the last working aim
  6. the Crown: each way's bar shown, as long and coloured as its warmth, hollow and bronze where unknown,
     notched where notched, none where the way holds no ground, turned to its bearing against the facing;
     the done mark only with "done"; a new aim or a release clears it; unseen with no place; refused with
     no aim
  7. WC.Arrow.Look: Arrowhead and Broad each on every layer of the needle (bodies blended, highlights added);
     a name of no look changes nothing
  8. the committed sheets: each frame's tip where its heading puts it (the tool's tilt), within 8 degrees,
     and nothing in a frame's 8 px margin
  9. Travel, using a straight test walk. Check known flight updates, combat,
     instance exit, replacement during search, landing, failures and release.
  11. the way drawn (the pins capability's route): the walk from the player along the corners left, the
     flight along its masters' tracks with a mark where it begins; none on a new aim, a taxi (drawn again
     on landing) or a release
  10. the way's corridor (Travel's T.Steer, stood in for): the needle at the funnel's first corner from where the
     player stands, the yards through it and on along the path; Harvest's height, when its fix gives one, the
     walk's start, nothing planned before it; past the corner, the corridor's next point; off the corridor,
     the hand and stale map line withdrawn until contact is restored. A fall
     suspends guidance until landing.
  12. a frame with nothing changed makes nothing (the collector stopped, the Lua heap after the frame what it
     was before) and formats no string; nor does a step on along the way (no background work, no new steering)
  13. the Compendium's guide at a spot 60 yd away keeps its aim on a nameplate and releases it on arrival.
  14. carried vs stopping on one's own feet: stopping after walking (was.speed > 0, speed == 0, position changed)
      never counts as carried and keeps the shown way; moving with speed == 0 across consecutive frames (a boat
      or lift), a loading screen (LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD to LOADING_SCREEN_DISABLED) and
      a continent change wipe the way and replan with height.
  16. the ground under the player: a load queued whenever T.Locate says "unread" (a way shown or not) or a way is shown
      whose corridor's ground is not held yet (T.Hold), asked again
      while it stays so, never once it gives a why no load changes ("unreadable", "no map"), which the words say;
      "Finding direction..." only with a job toward an answer queued and never over a way shown (its words kept); a
      replan answering with the hearth leaves no route drawn (footing_and_drawn); on the shipped maps, the ground at
      leg 11 read by the arrow's own load, read again (the way's own too) after sixteen other reads pushed it out, and
      kept once read
  17. a way that begins with a jump, the player riding on: planned once, not again until they have moved as far as
      could let walking catch up (the plan's rival), then switched to the walk just past where walking is the faster,
      kept as they ride on along it (jump_first)
  18. a mounted player (14 yd a second) followed on long routes (Durotar's coast, the Barrens' road, Silithus:
      tools/arrow_follow.py) under a starved slice (a Compendium's kind of job beside it, reading other ground, at 30
      frames a second), in a fight for ten seconds and out for ten in turn from the aim on: planned in the fight, the
      needle never more than 90 degrees from the way ahead but past a reversal of the path, never held, never hidden
      (fast_and_starved)
  19. a mounted player cutting the way's corners (tools/arrow_follow.py --cut: riding at the path's point after the one
      the line leads on from) from Silithus's south to Gadgetzan and to Cenarion Hold: the walk's corridor followed with
      them (Travel's T.Steer, Detour's corridor), planned again at most once (its challenges apart), the needle never at a corner passed (behind
      the player along the way, further than their turning circle: nearer, the corner they are turning round), never
      held or hidden, and the line drawn from the player through the needle's corners and on along the way, never back to
      a corner passed (corners_cut)
  20. the player's live Silithus trip, ridden off the corridor to where the line curled (map 42.9, 45.3) and to the road
      where it zigzagged (46.6, 47.6): the way shown there no longer than a fresh walk from there (the corridor
      challenged as the player leaves it, the challenger shown only when cheaper), the needle never held or hidden
      (live_points)
  15. on the shipped maps: the first way's frames and CPU across Orgrimmar, to Durotar's coast and to Thunder
      Bluff, standing and walking (Harvest's height the player's own); 60 frames walking a warm way at the
      Orgrimmar and Stormwind masters; Durotar's leg 11 walked, its needle blank at most 2 of 40 frames
The stand-in's conventions are the game's as Providers/Nav.lua's world and here read them (north and west
yards, facing 0 north growing toward the west, SetRotation counterclockwise): the test holds the arrow to
them, not them to the game, which only the game can.
The frames, textures and font strings are strict stand-ins: a method no bare widget of the game has fails.
"""
import math
import multiprocessing
import os
from pathlib import Path
import random
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import guard  # noqa: E402
import luagame  # noqa: E402  (contained)
import work_budget  # noqa: E402

from harness_arrow import ARROW, game, moving_cold_start, shipped_mesh  # noqa: E402,F401


# the walking maps' stand-in: WALK_MODE "none" (no way), "throw" (an error), "straight" (a straight line at run speed),
# "corner" (to the aim by CORNER) or "drop" (by TOP and its LANDING); the heights the walks began from kept in FROM_Z;
# where the player stands and the corridor's point (Locate, Steer) as below
WALK_STAND_IN = r"""
WALK_MODE, FROM_Z = "none", {}
function WC.Travel.Worked() end
function WC.Travel.Approach(p) return function() return true,p[2] end end
function WC.Travel.Walk(from, to, speeds)
    local job = {}
    function job.Step()
        FROM_Z[#FROM_Z + 1] = from.z or false
        if WALK_MODE == "throw" then error("a walk that throws") end
        if WALK_MODE == "none" or from.c ~= to.c then return true end
        local path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
        if WALK_MODE == "corner" and to.x == AIMX and to.y == AIMY then table.insert(path, 2, CORNER) end
        if WALK_MODE == "drop" and to.x == AIMX and to.y == AIMY then
            table.insert(path, 2, TOP)
            table.insert(path, 3, LANDING)
        end
        local yards = 0
        for k = 1, #path - 1 do yards = yards + math.sqrt((path[k + 1].x - path[k].x) ^ 2 + (path[k + 1].y - path[k].y) ^ 2) end
        job.seconds, job.path = yards / speeds.run, path
        return true
    end
    return job
end
-- the walking mesh's stand-in: the player on one place everywhere (OFF_MESH: none, and why); the corridor's needle
-- point the path's point STEER_AT (2 unless set; STEER_FN, when set, answers instead), its stretch's end the point
-- before the path's next drop, or its last
STEERS = 0
local here = {}
function WC.Travel.Locate(c, x, y, z, was)
    local off = rawget(_G, "OFF_MESH")
    if off then return nil, off end
    here.c, here.a, here.p = c, 0, 0
    return here
end
-- (the ground always read: nothing to load under the player or along a way)
function WC.Travel.Footing() return function() return true end end
function WC.Travel.Steer(walk, at, x, y, from)
    STEERS = STEERS + 1
    local fn = rawget(_G, "STEER_FN")
    if fn then return fn(walk, at, x, y, from) end
    local path, i = walk.path, rawget(_G, "STEER_AT") or 2
    local p = path[i]
    if not p then return nil end
    local k = i
    while path[k + 1] and not path[k + 1].drop do k = k + 1 end
    local yards = math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
    for j = i + 1, k do yards = yards + math.sqrt((path[j].x - path[j - 1].x) ^ 2 + (path[j].y - path[j - 1].y) ^ 2) end
    return p.x, p.y, yards, false, k, i
end
PLANS = 0
local plan = WC.Travel.Plan
function WC.Travel.Plan(...) PLANS = PLANS + 1 return plan(...) end
"""


def charts(lua):
    """A late provider supplies missing nodes even on a partially known continent."""
    lua.execute("""
        local T=WC.Travel
        local has,use=WC.Has,WC.Use
        local ready=false
        local installed=false
        WC.Has=function(c,m) return installed and m=="flightCharts" or has(c,m) end
        local charts={{t=9,node=23,rows={{node=80,reach=1}}},
           {t=2,node=11,rows={{node=11,reach=0},{node=20,reach=1},{node=18,reach=1},{node=68,reach=2}}},
           {t=1,node=20,rows={{node=68,reach=1}}}}
        WC.Use=function(c)
            if c=="nav" then return {flightCharts=function() return ready and charts or false end} end
            return use(c)
        end
        WowCompanionNavKnown={[23]=true}
        Maps[3000]={name="start",cont=1,north0=25,west0=0}
        PROVIDED.aim(3000,0,0,"chart test")
        ARROW_FRAME:OnUpdate()
        installed=true
        ARROW_FRAME:OnUpdate()
        ready=true; RunJobs(10)
        assert(WowCompanionNavKnown[18] and WowCompanionNavKnown[20] and WowCompanionNavKnown[11])
        assert(not WowCompanionNavKnown[68] and WowCompanionNavKnown[80])
        PROVIDED.release()
        WC.Has,WC.Use=has,use
    """)


def load_guide(lua):
    hc = os.path.join(os.path.dirname(HERE), "addon", "Harvest_Checklist")
    ui = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Compendium")
    lua.execute("""
        WowCompanionCompendium = {}
        local facts = {rev={["3331:1454"]={n=1}}}
        HarvestChecklist = {
            Map = function() return { w=1000,h=1000 } end,
            Sources = {},
            Book = { Facts=function() return {} end, Apart=function() return {} end, RecordKinds=function() return {} end },
            Game = { UnitNpc=function() return 3331 end, PlayerMap=function() end, MapOrigin=function(map)
                return 1,Maps[map].north0,Maps[map].west0
            end },
            Claims = { Npc=function() end, Object=function() end },
            LoadLog={}, BookIndex={install=function() end, subscribe=function() end}, Fused={Header=function() end},
            Facts=function() return facts end,
            BookFormat = { player=function()
                return 1454, Maps[1454].west0-Player.west, Maps[1454].north0-Player.north
            end },
        }
        local function noop() end
        local c=HarvestChecklist
        c.OnRecord,c.ReadWatched,c.OnNpcChanged,c.Kept,c.OnSeen,c.OnReset=noop,noop,noop,noop,noop,noop
        WC.KeptEvents=noop
        WC.Perf=WC.Perf or {}
        WC.Perf.Wrap=function(_,fn) return fn end
        WC.Say = function(words) if words:find("^Kareth") then SAID=words end end
    """)
    for module in ("Grid", "Places", "BookStore"):
        lua.execute(open(os.path.join(hc, module + ".lua"), "rb").read())
    lua.execute(open(os.path.join(ui, "BookGuide.lua"), "rb").read())
    lua.execute("""
        local s=HarvestChecklist.BookStore
        GUIDE_SITE={spots={{x=454,y=556,direct=true}},areas={}}
        s.places["3331:1454"]=GUIDE_SITE
        s.answers["place:npc:3331:1454"]={facts=HarvestChecklist.Facts(),rev=1,value=GUIDE_SITE}
        s.surfaces=function() return SURFACES end
        s.visits=function() end
    """)


def challenges(lua):
    lua.execute("""
        local T, P = WC.Travel, Player
        WowCompanionNavKnown, WALK_MODE = {}, "corner"
        Maps[3000].north0, Maps[3000].west0 = 100, 0
        P.north, P.west, P.speed, P.run = 0, 0, 7, 7
        AIMX, AIMY = 100, 0
        local function frames()
            for i = 1, 5 do ARROW_FRAME:OnUpdate(1/60) RunJobs(3) end
        end
        STEER_FN = function(walk, at, x, y)
            local p, q = walk.path[2], walk.path[3]
            if LOST and p.y == 10 then return nil end
            return p.x, p.y, math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2) + math.sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2), false, 3, 2
        end
        local function corner(y) CORNER = { x = 50, y = y } end
        local function point(y) local _, x, at = WC.Arrow.At() return x == 50 and at == y end
        corner(10)
        PROVIDED.aim(3000, 0, 0, "goal")
        frames()
        assert(point(10))
        local function paints() local n=0 for _,r in ipairs(ROUTES) do if r.lines then n=n+1 end end return n end
        -- (the line drawn now: its head, the needle's point)
        local function drawnAt(y) local r = ROUTES[#ROUTES] return r.lines and r.lines[1].pts[1].x == 50 and r.lines[1].pts[1].y == y end
        local draws = paints()
        corner(-10)
        P.north, P.run = 1,8
        frames()
        assert(point(10) and paints() == draws, "an equal alternate replaced the shown way")
        corner(-11)
        P.north, P.run = 2,9
        frames()
        assert(point(10) and paints() == draws, "a slower alternate replaced the shown way")
        LOST, P.north = true, 3
        frames()
        assert(point(-11) and paints() > draws and drawnAt(-11), "a lost way kept out a slower replacement")
        draws = paints()
        LOST, P.north, P.run = false, 4,10
        corner(1)
        frames()
        assert(point(1) and paints() > draws and drawnAt(1), "a visible incumbent kept out a real shortcut")

        WALK_MODE, STEER_FN = "straight", nil
        -- a boat priced by T.TransportEstimate: 100 yd a way at its 30 yd/s, no waits, so half its loop's 6.7 s to come
        -- and 3.3 s aboard; faster than a walk at 7 or 14 yd/s, slower than one at 20
        T.Data.transports = { [1] = { stops = {{ c=1, x=0, y=0, wait=0, nextYards=100 }, { c=1, x=100, y=0, wait=0, nextYards=100 }} } }
        T.Data.transports[1].docks, T.Data.transports[1].side = T.Data.transports[1].stops, "test"
        P.north, P.west, P.run = 0, 0, 7
        PROVIDED.aim(3000, 0, 0, "dock")
        frames()
        assert(ROUTES[#ROUTES].lines[2].kind == "ride", "a faster boat not taken")
        P.run = 14
        frames()
        assert(ROUTES[#ROUTES].lines[2].kind == "ride", "mounting left a boat still the faster")
        P.run = 20
        frames()
        assert(#ROUTES[#ROUTES].lines == 1, "mounting kept the slower boat")
        local function words(s)
            for _,w in ipairs(Made) do if rawget(w,"text")==s then return true end end
        end
        Maps[3001]={name="Across",cont=0,north0=100,west0=0}
        local tr=T.Data.transports[1]
        tr.vessel="boat"
        tr.docks={{c=1,x=0,y=0,name="Here"},{c=0,x=100,y=0,name="There"}}
        P.cont,P.speed=1,7
        local requested=GetTimePreciseSec()
        PROVIDED.aim(3001,0,0,"across")
        Clock=Clock+4300
        frames()
        local trace=TRACES[#TRACES]
        assert(trace.result=="first direction" and trace.destination=="across" and trace.seconds>=4.3 and trace.seconds<=GetTimePreciseSec()-requested)
        local total=0; for _,v in pairs(trace.wall) do total=total+v end
        assert(math.abs(total-trace.seconds)<1e-6 and trace.frames>0 and trace.slices.search>0 and trace.attempts==1 and trace.maxGap>=4.3-1e-9)
        local legs = WC.Arrow.Display().way.legs
        assert(#legs == 3 and legs[1].kind == "walk" and legs[1].to.c == 1 and legs[2].kind == "ride"
            and legs[2].to.c == 0 and legs[3].kind == "walk" and legs[3].to.c == 0)
        assert(legs[2].seconds == T.TransportEstimate(1, 1, 2), "a ride's seconds not its price")
        assert(words("0 yd, wait; board boat to There"))
        ARROW_FRAME:OnEvent("LOADING_SCREEN_ENABLED"); frames()
        assert(words("If aboard, leave when docked at There"))
        ARROW_FRAME:OnEvent("LOADING_SCREEN_DISABLED")
        P.cont,P.north=0,100; frames()
        assert(words("0 yd"),"actual arrival replans from this shore")
        tr.side="ineligible"
        P.cont,P.north=1,0
        PROVIDED.aim(3001,0,0,"across"); frames()
        assert(words("no verified crossing route"),"map name hid cross-continent failure")
        -- At an intermediate result's edge already: while the plan goes on, do not
        -- finalize the bearing before its strictly closer endpoint.
        local plan=T.Plan
        T.Plan=function()
            local first=true;local job={}
            job.Step=function()
                if first then
                    first=false
                    local path={{x=0,y=0},{x=0,y=0}}
                    job.legs={{kind="walk",to={x=0,y=0},path=path,walk={path=path}},
                        {kind="bearing",to={x=100,y=0,c=1}}}
                    return false
                end
                local path={{x=0,y=0},{x=100,y=0}}
                job.legs={{kind="walk",to={x=100,y=0},path=path,walk={path=path}}}
                return true
            end
            return job
        end
        PROVIDED.aim(3000,0,0,"better endpoint")
        ARROW_FRAME:OnUpdate()
        local firstJob=table.remove(Jobs,1); assert(Serve(firstJob,1e10))
        ARROW_FRAME:OnUpdate()
        assert(words("0 yd, to mapped edge"),"provisional edge finalized before the plan ended")
        frames()
        assert(words("100 yd"),"closer endpoint discarded by early bearing")
        T.Plan=plan
        PROVIDED.release()
    """)


def floor_dispatch():
    """Real speed-change starts, synthetic contacts. A pending read owns its original position."""
    for x, y, z in ((-2064.300048828125, -369.3000183105469, -6.5),
                    (-1276.5, 95.4000015258789, 128.886)):
        lua, _ = shipped_mesh()
        lua.execute("""
            local x,y,z = ...
            local T,p,hold = WC.Travel,Player,{}
            while not T.Load(1,x,y,hold) do end
            -- (the floor at the measured height, located afresh: what the start must stand on)
            local floor = assert(T.Locate(1,x,y,z)).p
            p.cont,p.north,p.west,p.speed,p.run = 1,x,y,0,7
            Maps[3000]={name="Aim",cont=1,north0=-1197,west0=29}
            ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
            ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
            local plans,asks,done=0,0
            T.Plan=function(src)
                assert(src.x==p.north and src.p==floor and src.z==z, "unresolved or stale start")
                plans=plans+1
                return {Step=function() return true end,reason=T.UNKNOWN_FLOOR}
            end
            Harvest={Height=function(cb)
                asks=asks+1
                if asks==1 then return false,"busy" end
                assert(not done, "replaced accepted height request")
                done=cb
                return true
            end}
            local function tick()
                Clock=Clock+16
                ARROW_FRAME:OnUpdate(.016)
                RunJobs()
                return WC.Arrow.Display()
            end
            local function finish()
                local cb=done
                done=nil
                cb(z,.01)
            end
            PROVIDED.aim(3000,0,0,"test")
            local a=tick()
            assert(a.why=="floors" and not a.floorQuery and not WC.Arrow.At())
            p.north=x+.01
            tick()
            assert(done and a.floorQuery and plans==0)
            finish()
            assert(a.z==z, "busy retry used previous position")
            tick()
            assert(plans==1 and a.none==T.UNKNOWN_FLOOR)
            -- Lose the surface before a speed-only change.
            a.at,a.z,a.ze=nil,nil,nil
            p.run=14
            tick()
            local owner=a.floorQuery
            assert(owner and plans==1)
            p.north=x+.02
            tick()
            assert(a.floorQuery==owner and plans==1)
            finish()
            assert(not a.z and not a.floorQuery)
            for i=1,18 do tick() end
            assert(done and plans==1)
            finish()
            tick()
            assert(plans==2 and a.planWhy=="speed")
            PROVIDED.aim(3000,0,0,"next")
            tick()
            assert(done)
            PROVIDED.release()
            finish()
            assert(not WC.Arrow.Display() and plans==2)
        """, x, y, z)
    print("ok   Both ambiguous starts: busy, speed, movement, delayed fix and release")


def floors():
    """Orgrimmar tile 1832. Neither lower control is a claim about Kareth's true height."""
    lua, _ = shipped_mesh()
    lua.execute("""
        function WC.Kept() return {} end
        function WC.Module() return {On=function() end} end
        local use = WC.Use
        function WC.Use(cap) if cap == "nav" then return PROVIDED end return use(cap) end
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        WC.Problem = error
    """)
    lua.execute(open(os.path.join(os.path.dirname(os.path.dirname(ARROW)), "WowCompanion", "Aim.lua"), "rb").read())
    load_guide(lua)
    lua.execute("""
        local T = WC.Travel
        local x,y = 1753.78555322, -4317.38351367
        local hold = {}
        while not T.Load(1,x,y,hold) do end
        local dataset = T.Dataset(1)
        local function locate(x,y,z,p,was,ze)
            local at,why = T.Locate(1,x,y,z,was,ze)
            assert(at and at.p == p, (at and at.p or tostring(why)) .. " expected " .. p)
            return at
        end
        -- the floor at a height, located afresh: the shop's (6), its middle deck (16.35), the roof (46.22)
        local function floorAt(x,y,z)
            while not T.Load(1,x,y,hold) do end
            return assert(T.Locate(1,x,y,z)).p
        end
        local LOW, MID, ROOF = floorAt(x,y,6), floorAt(x,y,16.35), floorAt(x,y,46.22)
        assert(LOW ~= MID and MID ~= ROOF and LOW ~= ROOF, LOW .. " " .. MID .. " " .. ROOF)
        -- a height given wins over the polygon kept
        local low = locate(x,y,6,LOW)
        local roof = locate(x,y,46.22,ROOF,low)
        locate(x,y,6,LOW,roof)
        -- the gate's deck (25.2) over the ground (measured 12.98 and 9)
        local DECK, GROUND = floorAt(1444.8,-4420,25.2), floorAt(1444.8,-4420,9)
        assert(DECK ~= GROUND)
        local under = {c=1,x=1444.8,y=-4420,z=9,a=1832,p=GROUND,dataset=dataset}
        local deck = locate(1444.8,-4420,25.2,DECK,under)
        local ground = locate(1444.8,-4420,12.980924425137,GROUND,deck)
        locate(1444.8,-4420,25.2,DECK,ground)
        local back = T.Locate(1,1444.8,-4420,9,deck)
        assert(not back or back.p ~= deck.p)
        local speed, kept = {run=7,swim=4.72}, {}
        local function route(start, goal)
            goal.c,goal.x,goal.y = 1,x,y
            local j = T.Plan(start,goal,nil,speed,kept,"Horde")
            while not j.Step(function() return true end) do end
            return j.legs,j.reason
        end
        local function check(start,goal,p)
            local legs,reason = route(start,goal)
            assert(legs, tostring(reason) .. " from " .. start.p .. " to " .. p)
            local last = legs[#legs]
            local walk = last.walk
            assert(last.kind == "walk" and walk.endpoint.p == p and walk.endpoint.a == 1832)
            local cells = walk.corridor.cells
            assert(cells[1][1] == start.a*65536+start.p and cells[#cells][1] == 1832*65536+p)
            assert(walk.path[#walk.path].x == x and walk.path[#walk.path].y == y)
            assert(T.Arrived(legs,walk.endpoint) and not T.Arrived(legs,roof))
            return legs
        end
        local explicit = {c=1,x=x,y=y,a=1832,p=LOW,dataset=dataset}
        -- starts around the shop, each on a floor there at its height (wc-nav floors, 2026-12-16), and the auction house's
        local starts = {{x+30,y,-10.82},{x,y-30,-8},{x-30,y,29.14},{x,y+30,7.5},
                        {1670.7000732422,-4436.8999023438,19.25}}
        for _,s in ipairs(starts) do
            local start = {c=1,x=s[1],y=s[2],a=1832,p=floorAt(s[1],s[2],s[3]),dataset=dataset}
            -- The XY alone gives no floor: all three decks planned, none chosen.
            -- The way ends where their ways part, or there are only the words.
            local words = T.UNKNOWN_FLOOR..": lowest or middle or highest"
            local legs,reason = route(start,{})
            local split = legs and legs[#legs]
            assert(split and split.kind=="split" and split.name==words and not T.Arrived(legs,split.to)
                or not legs and reason==words,tostring(reason))
            local a = check(start,{z=6},LOW)
            local b = check(start,{z=16.35},MID)
            check(start,{surfaces={explicit}},LOW)
            local missing,why=route(start,{surfaces={{z=17}}})
            assert(not missing and why==T.UNKNOWN_FLOOR)
            check(start,{surfaces={explicit,{c=1,x=x,y=y,z=16.35}}},a.seconds < b.seconds and LOW or MID)
        end
        local other,problem = T.Locate(1,1656.9699707031,-4425.3837890625)
        assert(not other and problem == "floors", tostring(other and other.p or problem))
        local legs = check(roof,{z=6},LOW)
        assert(legs.seconds > 0 and not T.Arrived(legs,roof))
        -- The same map pin through Aim, Nav, Plan and Walk. The player's fresh
        -- observation changes only altitude. Neither the pin nor the player moves.
        Player.cont,Player.north,Player.west = 1,x,y
        local function frame()
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
            ARROW_FRAME:OnUpdate(1/60)
        end
        local height = 46.22
        Harvest={Height=function(done) done(height,.01) return true end}
        local point = {map=1454,x=45.4,y=55.6,npc=3331,service="merchant"}
        assert(WC.Aim.Set("test",3331,{point},"Kareth")=="rejected")
        assert(not WC.Arrow.At() and not WC.Aim.Holds("test",3331))
        Maps[1454]={cont=1,north0=x+556,west0=y+454,name="Orgrimmar"}
        ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
        assert(WC.Aim.Set("test",3331,{point},"Kareth")=="accepted")
        assert(WC.Aim.Set("next",1,{{map=999,x=1,y=2}})=="rejected")
        assert(WC.Aim.Holds("test",3331))
        frame()
        local aim,mode = WC.Arrow.Display()
        -- On the roof over the shop the ways to its decks part at once.
        assert(mode == T.UNKNOWN_FLOOR..": lowest or middle or highest" and not WC.Arrow.At() and not WC.Aim.Arrived("test",3331),mode)
        -- Dec 11, the last measured footstep before this merchant window.
        point.surfaces={{c=1,x=1755.224224,y=-4315.185632,z=5.9,ze=.145,
                         window={x=1751.737926,y=-4318.515415,span=23.2}}}
        WC.Aim.Set("test",3331,{point},"Kareth")
        frame()
        aim,mode = WC.Arrow.Display()
        assert(mode=="route" and not aim.way.text,mode)
        assert(aim.way.legs.surface.window and not WC.Aim.Arrived("test",3331))
        point.surfaces={{c=1,x=x,y=y,z=6,ze=.01}}
        WC.Aim.Set("test",3331,{point},"Kareth")
        frame()
        aim,mode = WC.Arrow.Display()
        assert(mode == "route" and not WC.Aim.Arrived("test",3331),mode)
        assert(aim.way.legs.destination.point.npc==3331 and aim.way.legs.surface.ze==.01)
        height=6
        Harvest.HeightSample={c=1,x=x,y=y,z=height,ze=.01}
        frame()
        assert(aim.at.p==LOW and WC.Aim.Arrived("test",3331))
        height=46.22
        Harvest.HeightSample={c=1,x=x,y=y,z=height,ze=.01}
        assert(not WC.Aim.Arrived("test",3331))
        frame()
        assert(aim.at.p==ROOF and not WC.Aim.Arrived("test",3331))
        local GD = WowCompanionCompendium.BookGuide
        local function stand(n,w,z)
            Player.north, Player.west, height = n,w,z
            Harvest.HeightSample = {c=1,x=n,y=w,z=z,ze=.01}
        end
        for _, s in ipairs(starts) do
            for _, z in ipairs({false,6,16.35}) do
                stand(s[1],s[2],nil)
                Harvest.HeightSample = nil
                SAID, SURFACES = nil, z and {{c=1,x=x,y=y,z=z,ze=.01}} or nil
                GD.start({key="npc:3331",e={npc=3331},map=1454,service="merchant",name="Kareth"})
                frame()
                GD.plate("nameplate1")
                assert(GD.cur and SAID=="Kareth in view")
                stand(x,y,46.22)
                frame()
                GD.step()
                assert(GD.cur and not GD.cur.reached[1] and WC.Aim.Holds("compendium","npc:3331"), tostring(SAID))
                assert(SAID=="Kareth in view", tostring(SAID))
                if z then
                    stand(x,y,z)
                    frame()
                    GD.step()
                    local a,m = WC.Arrow.Display()
                    assert(not GD.cur and SAID=="Kareth: you're there" and not WC.Aim.Holds("compendium"),
                        table.concat({s[3],z,SAID or "-",m or "-",a and a.at and a.at.p or "-"}, " "))
                else
                    GD.stop()
                end
            end
        end
        stand(x,y,46.22)
        Harvest.HeightSample = nil
        local callback
        Harvest.Height = function(done) callback=done return true end
        WC.Aim.Set("test",3331,{point},"Kareth")
        frame()
        Player.north = x+30
        callback(6,.01)
        assert(not WC.Arrow.Display().z and not WC.Aim.Arrived("test",3331))
        WC.Aim.Release()
        -- (Orgrimmar's arch and, since the bake splits a watershed region over itself, Thunder Bluff's inner spiral are
        -- walked on the maps baked 2026-12-16: from the spiral's foot the way to its flight master is a walk, its
        -- surveyed passage unused; the passages still crossed are narrow_passage_handoff's)
        local spiral
        for _,link in ipairs(T.Data.passages) do if link.stops[1].x==-1196.25 then spiral=link end end
        local foot=spiral.stops[1]
        local j=T.Plan({c=foot.c,x=foot.x,y=foot.y,z=foot.z},{c=1,x=T.Data.nodes[22].x,y=T.Data.nodes[22].y,z=T.Data.nodes[22].z},nil,{run=7,swim=4.72},{},"Horde")
        while not j.Step(function() return true end) do end
        assert(j.legs and #j.legs==1 and j.legs[1].kind=="walk",tostring(j.reason or j.legs and #j.legs))
        local old = T.Maps[1]
        local replacement = {}
        for k,v in pairs(old) do if k ~= "dataset" then replacement[k] = v end end
        T.Maps[1] = replacement
        assert(not T.Arrived(legs,low))
        while not T.Load(1,x,y,hold) do end
        local stale,issue = route(locate(x,y,46.22,ROOF),{surfaces={explicit}})
        assert(not stale and issue == "stale surface",tostring(issue))
    """)
    print("ok   Kareth from four directions and the AH, both controls, allowed surfaces, gate, uncertainty and bake replacement")


_WALK_MEASURE_LUA = """
        local plan = WC.Travel.Plan
        local started, finished, planWork = 0, 0, 0
        function WC.Travel.Plan(...)
            started = started + 1
            assert(started == finished + 1, "overlapping plans")
            local job = plan(...)
            local step = job.Step
            function job.Step(more)
                local w0 = WORK_INSTRUCTIONS()
                local done = step(more)
                planWork = planWork + WORK_INSTRUCTIONS() - w0
                if done then finished = finished + 1 end
                return done
            end
            return job
        end
        START_Z = { [23] = 30.9, [2] = 98.17 }
        function measure(id)
            local dest = WC.Travel.Data.nodes[id]
            Maps[3000] = { cont=dest.c, north0=dest.x, west0=dest.y, name=dest.name }
            local p, runner = Player, Made[#Made]
            p.cont, p.north, p.west, p.speed, p.z = dest.c, dest.x + 70, dest.y, 0, START_Z[id]
            PROVIDED.aim(3000, 0, 0, dest.name, {z=dest.z})
            local function frame()
                ARROW_FRAME:OnUpdate(1/60)
                if runner:IsShown() then runner:OnUpdate(1/60) end
            end
            for i=1, 600 do
                frame()
                if ROUTES[#ROUTES].lines then break end
            end
            assert(ROUTES[#ROUTES].lines, dest.name .. ": no initial way")
            local initialWork, totalWork, peakFrame, ended = planWork, 0, 0, finished
            local bgTurns, bgDone = 0, false
            WC.Background(function() bgTurns = bgTurns + 1; return bgDone end)
            p.speed = 7
            local a
            for i = 1, 80 do local k, v = debug.getupvalue(WC.Arrow.Display, i) if k == "aim" then a = v break end end
            local airborne
            for i=1, 60 do
                local hit = airborne or ROUTES[#ROUTES].lines[1].pts[1]
                local dx, dy = hit.x - p.north, hit.y - p.west
                local d = math.sqrt(dx*dx + dy*dy)
                local step = math.min(d, 7/60)
                if d > 0 then p.north, p.west = p.north + step*dx/d, p.west + step*dy/d end
                -- toward a drop's landing (the needle aims over the takeoff's edge at it): falling until there, as the
                -- game's body would
                local landing
                for _, q in ipairs(a.way and a.way.path or {}) do if q.drop and q.x == hit.x and q.y == hit.y then landing = q end end
                p.falling = landing ~= nil and step < d
                airborne = p.falling and landing or nil
                if landing and not p.falling then p.z = landing.z or p.z end
                local w0 = WORK_INSTRUCTIONS()
                frame()
                local fw = WORK_INSTRUCTIONS() - w0
                totalWork = totalWork + fw
                if fw > peakFrame then peakFrame = fw end
            end
            if airborne then
                p.north,p.west,p.z,p.falling=airborne.x,airborne.y,airborne.z,false
                frame()
            end
            bgDone = true
            frame()
            assert(started == ended and finished == ended and ARROW_FRAME:IsShown(), "on-path steps started a trip search")
            assert(bgTurns >= 50, dest.name .. ": normal WC.Background job starved: " .. bgTurns .. "/60")
            local searchWork = planWork - initialWork
            -- Stopping on one's own feet (speed 7 -> 0 with one final step) must never wipe the way
            local hit = ROUTES[#ROUTES].lines[1].pts[1]
            local dx, dy = hit.x - p.north, hit.y - p.west
            local d = math.sqrt(dx*dx + dy*dy)
            if d > 0 then p.north, p.west = p.north + math.min(d, 0.1)*dx/d, p.west + math.min(d, 0.1)*dy/d end
            p.speed = 0
            local routesBefore = #ROUTES
            frame()
            assert(ROUTES[#ROUTES].lines, dest.name .. ": stopping on own feet wiped the way")
            assert(#ROUTES == routesBefore, dest.name .. ": stopping on own feet redrew the way")
            p.falling = false
            PROVIDED.release()
            started, finished = 0, 0
            return searchWork, totalWork, peakFrame
        end
"""


def walking_cost():
    work_budget.compare_to_base("arrow_walking", _measure_walking_work)
    durotar_leg11()


def durotar_leg11():
    """Durotar's leg 11, on this tree's own addon (behaviour, no work measured): walking it from its start, the
    needle blank at most 2 of 40 frames, and little memory made."""
    lua, _ = shipped_mesh()
    luagame.execute_file(lua, Path(os.path.dirname(os.path.dirname(ARROW))) / "WowCompanion" / "Background.lua",
                         "Background.lua")
    work_budget.install_clock(lua)
    lua.execute("WC.Problem = error WowCompanionNavKnown = {} Harvest={Height=function(done) done(Player.z);return true end}")
    lua.execute("""
        local T, p, runner = WC.Travel, Player, Made[#Made]
        local org = T.Data.nodes[23]
        Maps[3001] = { cont=1, north0=330, west0=-4700, name="coast" }
        p.cont, p.north, p.west, p.speed, p.z = 1, org.x+30, org.y+20, 0, 30.9
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        PROVIDED.aim(3001, 0, 0, "coast", {z=17})
        local a; for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=="aim" then a=v;break end end
        for i=1,1200 do
            if runner:IsShown() then runner:OnUpdate(1/60) end
            ARROW_FRAME:OnUpdate(1/60)
            if a.way and a.way.hx then break end
        end
        assert(a.way and a.way.hx and #a.way.path >= 12, a.way and #a.way.path)
        local leg11 = a.way.path[11]
        -- (the player on leg 11, the corner: a vertex of the way's corridor polygons, at the height there of the one
        -- the path leaves it by, the corridor's polygon holding the point a hundredth of a yard on toward leg 12; put
        -- there, its ground read by the arrow's own load)
        local x, y, z = leg11.x, leg11.y
        do
            local CS, CH, hold, nx = 1600 / 3 / 1024, .25, {}, a.way.path[12]
            local d = math.sqrt((nx.x - x) ^ 2 + (nx.y - y) ^ 2)
            local ox, oy = x + (nx.x - x) * .01 / d, y + (nx.y - y) * .01 / d
            while not T.Load(1, x, y, hold) do end
            for _, cell in ipairs(a.way.walk.corridor.cells) do
                local A, q = hold[4096 + math.floor(cell[1] / 65536)], cell[1] % 65536
                if A and T.Mesh.holds(A, q, (oy - A.y0) / CS, (ox - A.x0) / CS) then
                    z = T.Mesh.heightAt(A, q, (y - A.y0) / CS, (x - A.x0) / CS) * CH
                    break
                end
            end
        end
        assert(z, "leg 11 off its own corridor")
        p.north, p.west, p.speed, p.z = x, y, 7, z
        -- (put there, not walked: no polygon kept from where it stood, whose height a walk would carry)
        a.way.k, a.at = 11, nil
        local function frame()
            if runner:IsShown() then runner:OnUpdate(1/60) end
            ARROW_FRAME:OnUpdate(1/60)
        end
        local function read(limit)
            for i = 1, limit do
                frame()
                if a.at then return i end
                assert(a.footing or a.search or a.continue, "no place on the way and nothing queued: " .. tostring(a.why))
            end
        end
        assert(read(600), "the arrow never read the ground at leg 11")
        -- the reads of others (sixteen ADTs: the Compendium's walks, the live Silithus case of 2026-12-10) push out the
        -- ground under the player when the arrow keeps none (a.held, its last load's): the arrow reads it again
        local d = T.WalkMaps(1)
        local function churn()
            local key, got = T.TileAt(leg11.x, leg11.y), 0
            for k = key - 200, key + 200 do
                if got == 16 then break end
                if k ~= key and math.abs(k % 64 - key % 64) > 1 then
                    local A repeat A = T.Mesh.adt(1, d, k, {}, true) until A ~= nil
                    if A then got = got + 1 end
                end
            end
            collectgarbage()
        end
        a.held = nil
        churn()
        assert(not T.Locate(1, p.north, p.west, p.z), "sixteen reads did not let the ground go")
        assert(read(600), "the ground let go was never read again")
        churn()
        assert(T.Locate(1, p.north, p.west, p.z), "the ground the arrow read was let go")
        -- (the way's own ground read again too, before frames are measured: the reads are a job's, not a frame's)
        for i = 1, 600 do if not a.footing then break end frame() end
        assert(not a.footing, "the way's ground never read again")
        -- (put there, the way's corridor cannot be followed from where it was planned: planned again from leg 11, as a
        -- teleport is; the frames measured are the warm way's from there)
        for i = 1, 1200 do
            if a.way and a.way.hx and not (a.search or a.continue or a.replan or a.footing or a.paint) then break end
            frame()
        end
        assert(a.way and a.way.hx and not a.replan, ("never followed from leg 11: %s, %s, at p%s off %s"):format(
            tostring(a.none), tostring(a.why), tostring(a.at and a.at.p), tostring(a.at and a.at.gap)))
        collectgarbage()
        local mem0 = collectgarbage("count")
        local blank = 0
        for i=1,40 do
            frame()
            if not select(3, WC.Arrow.Display()) then blank = blank + 1 end
            -- walking where the needle points, at the height of the path's next point
            local _, n, w = WC.Arrow.At()
            if n then
                local dn, dw = n - p.north, w - p.west
                local d = math.sqrt(dn * dn + dw * dw)
                if d > 0 then p.north, p.west = p.north + math.min(d, 7/60) * dn / d, p.west + math.min(d, 7/60) * dw / d end
            end
        end
        collectgarbage()
        local memDelta = collectgarbage("count") - mem0
        assert(blank <= 2, "Durotar leg 11 blanked for " .. blank .. " frames")
        assert(memDelta < 500, "Durotar leg 11 allocated " .. memDelta .. " KB")
        PROVIDED.release()
    """)


def _measure_walking_work(addon):
    lua, loaded = shipped_mesh(addon)
    g = lua.globals()
    luagame.execute_file(lua, addon / "WowCompanion" / "Background.lua", "Background.lua")
    work_budget.install_clock(lua)
    lua.execute("""
        local T = WC.Travel
        WALKED = { n = 0, ms = 0 }
        local walk = T.Walk
        function T.Walk(...)
            local job = walk(...)
            local step = job.Step
            WALKED.n = WALKED.n + 1
            function job.Step(more)
                local t = CPU_MS()
                local done = step(more)
                WALKED.ms = WALKED.ms + CPU_MS() - t
                return done
            end
            return job
        end
        PLANNED = 0
        local plan = T.Plan
        function T.Plan(...) PLANNED = PLANNED + 1 return plan(...) end
        WC.Problem = error
        -- from (north, west) on Kalimdor to (n, w): the frames to the first way drawn (nil past limit), their
        -- CPU and the words under the arrow at the frame before it (after the yards), walking at the aim when
        -- walking
        function firstWay(north, west, n, w, walking, limit, z)
            Maps[3001] = { cont = 1, north0 = n, west0 = w, name = "aim" }
            local p, runner = Player, Made[#Made]
            p.cont, p.north, p.west, p.speed, p.facing, p.taxi = 1, north, west, 0, 0, false
            WALKED.n, WALKED.ms, PLANNED = 0, 0, 0
            local said
            local traced = #TRACES
            local t = CPU_MS()
            PROVIDED.aim(3001, 0, 0, "aim", {z=z})
            for i = 1, limit do
                if walking and i > 1 then
                    local dn, dw = n - p.north, w - p.west
                    local d = math.sqrt(dn * dn + dw * dw)
                    p.speed = 7
                    -- The breadcrumb measures the start only.
                    p.z = nil
                    if d > 1 then p.north, p.west = p.north + 7 / 60 * dn / d, p.west + 7 / 60 * dw / d end
                end
                ARROW_FRAME:OnUpdate(1/60)
                if runner:IsShown() then runner:OnUpdate(1/60) end
                if #TRACES > traced then
                    PROVIDED.release()
                    return i, CPU_MS() - t, said, TRACES[#TRACES].result
                end
                said = WORDS:GetText():match("^%d+ yd, (.*)$") or WORDS:GetText()
            end
            PROVIDED.release()
            return nil, CPU_MS() - t, said, "no way in time"
        end
    """)
    g.WORDS = [w for w in g.Made.values() if w.kind == "FontString"][0]
    lua.execute("WowCompanionNavKnown = {}")
    for n, e in g.WC.Travel.Data.nodes.items():
        if int(e.c) == 1 and e.side in ("H", "B"):
            g.WowCompanionNavKnown[n] = True
    org = g.WC.Travel.Data.nodes[23]
    # No altitude: two overlapping floors at this benchmark start. Do not
    # measure a fictional first direction. The same start with a floor fix
    # must still pass every original walking and stationary timing scenario.
    frames, _, words, _ = g.firstWay(org.x + 30, org.y + 20, 1580, -4420, False, 6000)
    assert frames is None and words == "Need your floor", (frames, words)
    # Harvest's height is the simulated player's own (Player.z), each start's: in Orgrimmar a Harvest breadcrumb near
    # it, at (1707.015, -4294.942), measured 30.9 yd; in Stormwind (no breadcrumb there) the street's, the flight
    # master's floor 70 yd north of it on the mesh (its polygon over the point, 98.17; a floor at 60 lies under it)
    lua.execute("Player.z = 30.9; Harvest={Height=function(done) done(Player.z);return true end}")
    # Timing controls are explicit mesh contacts (1896/6363 and 2024/3027).
    for label, (n, w, z) in (("across Orgrimmar", (1580.0, -4420.0, -1.671)),
                             ("Durotar's coast", (330.0, -4700.0, 17)), ("Thunder Bluff", (-1250.0, 60.0, None))):
        for walking in (False, True):
            g.Player.z = 30.9
            loaded.update(loads=0, inflates=0, ms=0.0)
            frames, ms, words, outcome = g.firstWay(org.x + 30, org.y + 20, n, w, walking, 6000, z)
            assert outcome=="first direction", (label,outcome,words)
            assert frames, "%s: no way in 6,000 frames" % label
            assert words == 'Planning route...', (label, words)
            print("first way, %s%s: %d frames (%.1f s at 60 a second), %.0f ms: %d plans, %d walks %.0f ms, "
                  "%d map loads and %d inflates %.0f ms"
                  % (label, ", walking" if walking else "", frames, frames / 60, ms, g.PLANNED, g.WALKED.n,
                     g.WALKED.ms, loaded["loads"], loaded["inflates"], loaded["ms"]))
    lua.execute("WowCompanionNavKnown = {}")
    lua.execute(_WALK_MEASURE_LUA)
    metrics = {}
    for node in (23, 2):
        search, total, peak = g.measure(node)
        metrics[f"node_{node}_search"] = int(search)
        metrics[f"node_{node}_total"] = int(total)
        metrics[f"node_{node}_peak"] = int(peak)

    return metrics


def carried_stops(lua):
    """Stopping on one's own feet never counts as carried; boats/lifts, loading screens and continent jumps do."""
    lua.execute("""
        local P, frame = Player, ARROW_FRAME
        WowCompanionNavKnown, WALK_MODE = {}, "corner"
        Maps[3000].north0, Maps[3000].west0 = 100, 0
        AIMX, AIMY, CORNER = 100, 0, { x = 50, y = 10 }
        STEER_AT, STEER_FN = 2, nil
        local heights = 0
        Harvest = { Height = function(done) heights = heights + 1 done(5) return true end }
        local function settle()
            for i = 1, 4 do frame:OnUpdate(1/60) RunJobs() end
        end
        local function onWay()
            local _, x, y = WC.Arrow.At()
            return x == 50 and y == 10 and ROUTES[#ROUTES].lines ~= false
        end

        -- 1. Walk then stop on one's own feet (position changes on the stop frame as speed hits 0)
        P.cont, P.north, P.west, P.speed, P.run, P.taxi = 1, 0, 0, 7, 7, false
        PROVIDED.aim(3000, 0, 0, "stop")
        settle()
        assert(onWay(), "14: initial way not shown")
        local h0, r0 = heights, #ROUTES
        P.north = 2
        frame:OnUpdate(1/60) -- still walking (speed 7)
        P.north, P.speed = 2.1, 0 -- stopped on own feet: moved from 2 to 2.1, speed now 0
        frame:OnUpdate(1/60)
        assert(ROUTES[#ROUTES].lines, "14: stopping on own feet wiped the shown way")
        assert(#ROUTES == r0, "14: stopping on own feet cleared or redrew the route")
        frame:OnUpdate(1/60) -- still standing still
        RunJobs()
        assert(onWay() and heights == h0, "14: stopping on own feet triggered a carried height replan")

        -- 2. Walk onto a moving boat and stop: stop frame is NOT carried, next frame moving at speed 0 IS carried
        P.north, P.speed = 3, 7
        frame:OnUpdate(1/60)
        P.north, P.speed = 3.1, 0 -- stop frame
        frame:OnUpdate(1/60)
        assert(ROUTES[#ROUTES].lines, "14: stop frame before boat motion counted as carried")
        P.north, P.speed = 4.0, 0 -- moved again while speed stayed 0: a slip on a slope or a landing does this
        frame:OnUpdate(1/60)      -- for a frame or two (clips 326 and 328, 2026-12-08), so it is not yet carried
        assert(ROUTES[#ROUTES].lines, "14: one frame of motion with speed 0 wiped the way (a slip, not a boat)")
        for i = 1, 31 do P.north = 4.0 + i * 0.3 frame:OnUpdate(1/60) end -- half a second of it: a boat or a lift
        assert(ROUTES[#ROUTES].lines == false, "14: boat/lift motion with speed 0 did not wipe the way")
        -- Boat stops at dock -> replans with height
        local h1 = heights
        settle()
        assert(onWay() and heights == h1 + 1, "14: stopping after boat/lift did not replan with height")

        -- 3. Loading screen with zero OnUpdate frames between enabled and disabled while walking
        P.north, P.speed = 5, 7
        frame:OnUpdate(1/60)
        local h2 = heights
        frame:OnEvent("LOADING_SCREEN_ENABLED")
        assert(ROUTES[#ROUTES].lines == false, "14: LOADING_SCREEN_ENABLED did not wipe the way")
        frame:OnEvent("LOADING_SCREEN_DISABLED")
        settle()
        assert(onWay() and heights == h2 + 1, "14: LOADING_SCREEN_DISABLED did not replan with height")

        -- 4. PLAYER_LEAVING_WORLD -> LOADING_SCREEN_DISABLED
        local h3 = heights
        frame:OnEvent("PLAYER_LEAVING_WORLD")
        assert(ROUTES[#ROUTES].lines == false, "14: PLAYER_LEAVING_WORLD did not wipe the way")
        frame:OnEvent("LOADING_SCREEN_DISABLED")
        settle()
        assert(onWay() and heights == h3 + 1, "14: PLAYER_LEAVING_WORLD end did not replan with height")

        -- 5. Continent change while moving (speed > 0) counts as carried
        P.speed = 7
        frame:OnUpdate(1/60)
        local h4 = heights
        P.cont = 0
        frame:OnUpdate(1/60)
        assert(ROUTES[#ROUTES].lines == false, "14: continent change while moving did not wipe the way")
        P.cont = 1
        settle()
        assert(onWay() and heights == h4 + 1, "14: returning from continent change did not replan with height")

        Harvest = nil
        PROVIDED.release()
    """)


def tip_error(headings):
    """Ground headings are counterclockwise from north, one turn per sheet set."""
    return max(abs(math.remainder(angle - i * math.tau / 64, math.tau))
               for i, angle in enumerate(headings))


def main():
    lua = luagame.runtime()
    game(lua)
    travel = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Travel")
    def load_travel():
        for f in ("TravelData.lua", "Travel.lua", "Plan.lua"):
            lua.execute(open(os.path.join(travel, f), encoding="utf-8").read())
        lua.execute(WALK_STAND_IN)
    lua.globals().LOAD_TRAVEL = load_travel
    lua.execute(open(ARROW, encoding="utf-8").read())
    G = lua.globals()
    impl, frame = G.PROVIDED, G.ARROW_FRAME
    made = list(G.Made.values())
    layers = [w for w in made if w.kind == "Texture"][:2]  # the needle: the body's frame, the highlight's

    class Needle:
        @property
        def shown(self):
            return all(t.shown for t in layers)

        def heading(self):
            """The heading the needle shows (radians counterclockwise from up): one frame of the sheet, the
            body's and the highlight's the same, whole (never two faded together), turned about its own
            middle by its corners' coordinates; the turn on the screen brought back to the ground's (the
            sheets see the ground at 52 degrees)."""
            if layers[0].alpha != layers[1].alpha or layers[0].alpha not in (None, 1, 0.65):
                return None

            def frame(t, row):
                """(the frame of its sheet a layer shows, how far it is turned), a sheet row frames a row."""
                c = list(t.coords.values())
                if len(c) != 8:
                    return None
                (ulx, uly, llx, lly, urx, ury, lrx, lry) = c
                cu, cv = (ulx + lrx) / 2, (uly + lry) / 2
                if abs(cu - (llx + urx) / 2) > 1e-9 or abs(cv - (lly + ury) / 2) > 1e-9:
                    return None  # not a frame turned about its middle
                q, r = cu * row - 0.5, cv * row - 0.5
                if abs(q - round(q)) > 1e-6 or abs(r - round(r)) > 1e-6:
                    return None  # its middle is no frame's
                if abs(math.hypot(urx - ulx, ury - uly) - 1.0 / row) > 1e-9 or abs(math.hypot(llx - ulx, lly - uly) - 1.0 / row) > 1e-9:
                    return None  # not one whole frame
                return int(round(r)) * row + int(round(q)), math.atan2(ury - uly, urx - ulx)
            body, shine = frame(layers[0], 4), frame(layers[1], 8)
            sheet = re.search(r"Body(\d)-5$", layers[0].texture or "")
            if not (body and shine and sheet):
                return None
            i, turned = (int(sheet.group(1)) - 1) * 16 + body[0], body[1]
            if shine[0] != i or abs(shine[1] - turned) > 1e-9:
                return None  # the highlight is not on the body's frame
            self.most = max(getattr(self, "most", 0), abs(turned))
            th, tilt = 2 * math.pi * i / 64, math.sin(math.radians(52))
            return th + turned * (math.cos(th) ** 2 * tilt ** 2 + math.sin(th) ** 2) / tilt
    needle = Needle()
    words, label = [w for w in made if w.kind == "FontString"][:2]
    problems = []
    rng = random.Random(7)
    G.Maps[1440] = lua.table_from({"cont": 1, "north0": 3000, "west0": 2000, "name": "Ashenvale"})
    G.Maps[1429] = lua.table_from({"cont": 0, "north0": -9000, "west0": 500, "name": "Elwynn Forest"})
    G.Maps[2000] = lua.table_from({"cont": 2, "north0": 0, "west0": 0})  # a map the game names nothing

    def step():
        frame.OnUpdate(frame, 0.016)

    lua.execute("""
        local secret = setmetatable({secret=true}, {__index=function() error("secret read") end})
        local world = C_Map.GetWorldPosFromMapPos
        C_Map.GetWorldPosFromMapPos = function() return 1, secret end
        assert(PROVIDED.aim(1440, 50, 50, "unreadable")=="rejected")
        C_Map.GetWorldPosFromMapPos = world
        assert(PROVIDED.aim(1440, 50, 50, "test"))
        Player.north, Player.speed, Player.run = secret, secret, secret
        ARROW_FRAME:OnUpdate(0.016)
        Player.north, Player.speed, Player.run = 0, nil, nil
        Player.taxi = secret
        ARROW_FRAME:OnUpdate(0.016)
        assert(ARROW_FRAME.alpha == 0)
        Player.taxi = false
        PROVIDED.release()
    """)
    for case in range(2000):
        map_ = rng.choice([1440] * 17 + [1429, 1429, 2000])
        x, y = rng.uniform(0, 100), rng.uniform(0, 100)
        text = "place %d" % case
        if rng.random() < 0.03:
            before = frame.shown, label.text
            assert impl.aim(999, x, y, text) == "rejected"
            assert (frame.shown, label.text) == before
            continue
        if impl.aim(map_, x, y, text) != "accepted" or not frame.shown or label.text != text:
            problems.append("1 case %d: aimed, the arrow %s with words %r" % (case, frame.shown, label.text))
            break
        P = G.Player
        P.cont, P.taxi = 1, False
        near = rng.random() < 0.1
        if map_ == 1440:
            tn, tw = 3000 - y / 100 * 1000, 2000 - x / 100 * 1000
            if near:
                a, r = rng.uniform(0, 2 * math.pi), rng.uniform(0.5, 12)  # close by: the turn holds there too
                P.north, P.west = tn + r * math.cos(a), tw + r * math.sin(a)
            else:
                P.north, P.west = tn + rng.uniform(-3000, 3000), tw + rng.uniform(-3000, 3000)
        else:
            P.north, P.west = rng.uniform(-5000, 5000), rng.uniform(-5000, 5000)
        P.facing = rng.uniform(0, 2 * math.pi)
        odd = rng.random()
        if odd < 0.05:
            P.facing = None
        elif odd < 0.08:
            P.facing = lua.table_from({"secret": True})
        elif odd < 0.11:
            P.north = None
        step()
        if needle.shown or G.WC.Arrow.At() is not None:
            problems.append("a raw map bearing escaped before a route")
        if P.north is None:
            assert frame.alpha == 0
            continue
        if map_ != 1440 or odd < 0.08:
            continue
        G.WALK_MODE = "straight"
        G.RunJobs()
        step()
        dn, dw = tn - P.north, tw - P.west
        yards = math.hypot(dn, dw)
        want = math.atan2(dw, dn)
        shown_heading = needle.heading()
        got = P.facing + (shown_heading if shown_heading is not None else 99)
        off = math.atan2(math.sin(got - want), math.cos(got - want))
        if not needle.shown or abs(off) > 1e-3 or words.text != "%d yd" % int(yards):
            problems.append("1 case %d: needle %s, off by %.4f rad, words %r for %.1f yd" % (case, needle.shown, off, words.text, yards))
        if rng.random() < 0.05:
            flight_icon = [w for w in made if w.kind == "Texture"][-1]
            P.taxi = True
            step()
            if needle.shown or not flight_icon.shown or frame.alpha != 1:
                problems.append("3 case %d: on a taxi the arrow did not switch to flight icon" % case)
            P.taxi = False
            step()
            if flight_icon.shown or frame.alpha != 1 or label.text != text:
                problems.append("3 case %d: off the taxi the arrow did not restore" % case)
        if rng.random() < 0.05:
            impl.release()
            if frame.shown:
                problems.append("4 case %d: released, the arrow is shown" % case)
        if len(problems) > 8:
            break
    # the Crown: each way's bar as the ways say, turned to its bearing against the facing
    textures = [w for w in made if w.kind == "Texture"]
    bars, notches, done = textures[2:26:2], textures[3:26:2], textures[26]
    # the looks the player judges: each its own sheets on every layer; a name of none changes nothing
    for look in ("Broad", "Arrowhead"):
        if lua.eval("WC.Arrow.Look")(look) != look or not (re.search(look + r"Body\d-5$", layers[0].texture)
                                                         and layers[1].texture.endswith(look + "Shine-5")):
            problems.append("7: the look %s is not shown on the needle's layers" % look)
    if lua.eval("WC.Arrow.Look")("Barbed") != "Arrowhead":
        problems.append("7: a look of none changed the needle")
    if [t.blend for t in layers] != ["BLEND", "ADD"]:
        problems.append("7: the needle's layers blend %s" % [t.blend for t in layers])
    # 8: the sheets themselves: frame i's tip where a turn of i / 64 counterclockwise puts it, seen from the
    # tool's tilt (ELEVATION), and nothing drawn in a frame's margin
    from PIL import Image
    # a frame is 256 pixels: on a 2160 screen the arrow is 173 across, so the game only ever makes it
    # smaller (64 a frame, enlarged 2.7 times, was blurred); its margin 8 (2 of the design's 64), which a
    # frame turned half a step about its middle stays within (its corners reach 11.3 past it: its own
    # margin is its neighbour's too)
    CELL, MARGIN = 256, 8
    art = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Nav", "Art")
    for look in ("Arrowhead", "Broad"):
        sheets = [Image.open(os.path.join(art, "%sBody%d-5.tga" % (look, k))).convert("RGBA") for k in (1, 2, 3, 4)]
        if any(sheet.size != (4 * CELL, 4 * CELL) for sheet in sheets):
            problems.append("8: %s's sheets are %s, not 16 frames of %d each" % (look, [sheet.size for sheet in sheets], CELL))
            continue
        if Image.open(os.path.join(art, "%sShine-5.tga" % look)).size != (4 * CELL, 4 * CELL):
            problems.append("8: %s's highlight is not 64 frames of %d" % (look, CELL // 2))
        alphas = [sheet.getchannel("A") for sheet in sheets]
        mid = (CELL - 1) / 2.0
        strips = ((0, 0, CELL, MARGIN), (0, CELL - MARGIN, CELL, CELL), (0, 0, MARGIN, CELL), (CELL - MARGIN, 0, CELL, CELL))
        headings = []
        elevation = math.sin(math.radians(52))
        for i in range(64):
            q, r = i % 16 % 4, i % 16 // 4
            cell = alphas[i // 16].crop((q * CELL, r * CELL, (q + 1) * CELL, (r + 1) * CELL))
            if any(cell.crop(s).getbbox() for s in strips):
                problems.append("8: %s frame %d draws in its margin" % (look, i))
            # Undo the ground projection. The centroid-pivoted outline's tip is
            # its unique farthest vertex (design radii 21.42 and 21.24, with
            # wings below 20.48). The shadow and halo are translucent.
            solid = cell.tobytes()
            tip = max(((x - mid, (mid - y) / elevation)
                       for j, alpha in enumerate(solid) if alpha == 255
                       for y, x in [divmod(j, CELL)]),
                      key=lambda p: p[0]**2 + p[1]**2)
            headings.append(math.atan2(-tip[0], tip[1]))
            sx = sy = cnt = 0.0
            for y in range(0, CELL, 2):
                row = y * CELL
                for x in range(0, CELL, 2):
                    if solid[row + x] > 128:
                        sx += x - mid
                        sy += mid - y
                        cnt += 1
            if cnt and math.hypot(sx / cnt, sy / cnt) > 6:
                problems.append("8: %s frame %d centroid off centre by %.1f px" % (look, i, math.hypot(sx / cnt, sy / cnt)))
        worst = tip_error(headings)
        assert tip_error(headings[16:] + headings[:16]) > math.radians(8), "quarter-turn control escaped"
        if worst > math.radians(8):
            problems.append("8: %s's tips stray %.1f degrees from their headings" % (look, math.degrees(worst)))
    crown = next(w for w in made[1:] if w.kind == "Frame")
    WARM = [(0, (0.42, 0.52, 0.62)), (0.35, (0.50, 0.50, 0.48)), (0.7, (0.84, 0.58, 0.30)), (1, (0.98, 0.82, 0.50))]

    def warm(w):
        for (x0, c0), (x1, c1) in zip(WARM, WARM[1:]):
            if w <= x1:
                t = (w - x0) / (x1 - x0)
                return tuple(c0[i] + (c1[i] - c0[i]) * t for i in range(3))
        return WARM[-1][1]
    for case in range(400):
        impl.aim(1440, 50, 50, "x")
        if crown.shown:
            problems.append("6 case %d: a new aim keeps the last Crown" % case)
        P = G.Player
        P.cont, P.taxi, P.north, P.west = 1, False, 2400, 1400
        P.facing = rng.uniform(0, 2 * math.pi)
        ways = {}
        for k in range(1, 13):
            r = rng.random()
            if r < 0.15:
                continue
            if r < 0.3:
                ways[k] = {"unknown": True}
            else:
                ways[k] = {"w": rng.random() if r > 0.4 else 0.0, "notched": rng.random() < 0.2 or None}
        centre = "done" if rng.random() < 0.3 else None
        lw = lua.table_from({k: lua.table_from({kk: vv for kk, vv in v.items() if vv is not None}) for k, v in ways.items()})
        impl.crown(lw, centre)
        step()
        if not crown.shown or done.shown != (centre == "done"):
            problems.append("6 case %d: crown shown %s, done %s for %s" % (case, crown.shown, done.shown, centre))
        for k in range(1, 13):
            bar, notch, way = bars[k - 1], notches[k - 1], ways.get(k)
            turn = -(k - 1) * math.pi / 6 - P.facing
            if way is None:
                if bar.shown or notch.shown:
                    problems.append("6 case %d way %d: drawn with no ground" % (case, k))
                continue
            if not bar.shown or abs(math.atan2(math.sin(bar.rotation - turn), math.cos(bar.rotation - turn))) > 1e-9:
                problems.append("6 case %d way %d: shown %s, turned %.3f for %.3f" % (case, k, bar.shown, bar.rotation, turn))
            if way.get("unknown"):
                want_tex, want_col = "CrownHollow-1", (0.78, 0.66, 0.45)
            else:
                want_tex = "CrownBar%d-1" % (1 + min(4, int(math.floor(way["w"] * 5))))
                want_col = warm(way["w"])
            col = tuple(bar.colour.values()) if bar.colour else None
            if not bar.texture.endswith(want_tex) or col is None or max(abs(col[i] - want_col[i]) for i in range(3)) > 1e-9:
                problems.append("6 case %d way %d: %s %s, want %s %s" % (case, k, bar.texture, col, want_tex, want_col))
            if notch.shown != bool(way.get("notched")):
                problems.append("6 case %d way %d: notch %s" % (case, k, notch.shown))
        if len(problems) > 8:
            break
    # the place unknown (an instance): the Crown unseen with the needle; back on the map: seen again
    G.Player.north = None
    step()
    if crown.alpha != 0:
        problems.append("6: with no place, the Crown is seen")
    G.Player.north = 2400
    step()
    if crown.alpha != 1:
        problems.append("6: the place back, the Crown is not seen again")
    impl.release()
    if crown.shown:
        problems.append("6: released, the Crown stays")
    if impl.crown(lua.table_from({}), None) is not None or crown.shown:
        problems.append("6: a Crown with no aim is taken")
    # 9: the planner's waypoint
    org, tbn = lua.eval("WowCompanionNavData.nodes[23]"), lua.eval("WowCompanionNavData.nodes[22]")
    G.Maps[3000] = lua.table_from({"cont": 1, "north0": -1100, "west0": 30, "name": "Mulgore"})  # near Thunder Bluff
    G.Player.cont, G.Player.north, G.Player.west, G.Player.facing, G.Player.taxi = 1, org.x + 30, org.y + 40, 0, False
    G.Player.speed = 0
    G.WALK_MODE = "none"

    def at(n, w):
        h = needle.heading()
        if h is None or not needle.shown:
            return False
        dn, dw = n - G.Player.north, w - G.Player.west
        return abs(((math.atan2(dw, dn) - G.Player.facing - h) + math.pi) % (2 * math.pi) - math.pi) < 1e-3

    def straight(why=None):
        if why:
            return not needle.shown and words.text == ("Planning route..." if why == "planning" else why)
        yards = "%d yd" % math.dist((G.Player.north, G.Player.west), (-1100, 30))
        return at(-1100, 30) and words.text == yards

    def flight():
        return at(org.x, org.y) and str(words.text).endswith("fly to Thunder Bluff, Mulgore")

    def settle(slice=None):  # frames until nothing is left to plan or run (a place jumped to with speed 0 is
        for _ in range(4):     # carried for a frame, as the game's loading screens and landings are; a way
                               # found is looked along at the frame after)
            step()
            G.RunJobs(slice)
        for _ in range(40):  # the hand eases onto a new bearing (a critically damped spring, about 0.3 s)
            step()
            G.RunJobs(slice)

    impl.release()
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    if not straight("planning"):
        problems.append("9 aimed, nothing planned yet: %s" % words.text)
    settle()
    if not straight("no way"):
        problems.append("9 no walking: %s" % words.text)
    G.Player.north = org.x + 31  # moved: planned again, the last answer said until the next
    step()
    if not straight("planning"):
        problems.append("9 no walking, planning again from a step on: %s" % words.text)
    settle()
    G.Player.north = org.x + 30
    settle()
    G.WALK_MODE = "throw"
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    lua.execute("assert(not pcall(RunJobs), 'a walk that throws did not')")
    step()
    if not straight("plan failed"):
        problems.append("9 a plan that threw: %s" % words.text)
    G.WALK_MODE = "straight"
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    if not straight("planning"):
        problems.append("9 aimed again, nothing planned yet: %s" % words.text)
    settle()
    if not straight():
        problems.append("9 no node known: %s" % words.text)
    G.Listed = lua.table_from([22, 23])
    frame.OnEvent(frame, "TAXIMAP_OPENED")  # a flight map opened: the nodes known grew, a way wanted again
    settle(slice=3)
    if not flight():
        problems.append("9 a flight map opened, then sliced: %s" % words.text)
    # an aim in a fight: planned in it (the arrow's jobs run in fights)
    G.Fight = True
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not flight():
        problems.append("9 in a fight: %s" % words.text)
    G.Fight = False
    # an aim where the game gives no place, then out: planned there
    G.Player.north = None
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    G.Player.north = org.x + 30
    settle()
    if not flight():
        problems.append("9 out of an instance: %s" % words.text)
    # a newer plan while the older runs: the older writes nothing, even done last
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    old = lua.eval("table.remove(Jobs, 1)")
    G.Player.north, G.Player.west = tbn.x, tbn.y + 300  # carried (own speed 0) near Thunder Bluff
    step()
    step()  # not carried now: a way wanted from here
    G.RunJobs()
    G.Serve(old, 1e9)
    step()
    if flight() or not straight():
        problems.append("9 an older plan's way taken over the newer: %s" % words.text)
    # landed from a flight: planned again from where it landed
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    G.Player.taxi = True
    step()
    G.Player.taxi, G.Player.north, G.Player.west = False, tbn.x, tbn.y
    settle()
    if not straight():
        problems.append("9 landed: %s" % words.text)
    # Walking on along the way's corridor plans nothing and keeps the same drawing.
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    settle()
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    p0 = G.PLANS
    G.Player.speed, G.Player.north = 7, org.x + 60
    step()
    step()
    routes = len(G.ROUTES)
    settle()
    planned = G.PLANS - p0
    if planned != 0 or not flight() or len(G.ROUTES) != routes:
        problems.append("9 walked: %d plans, %s" % (planned, words.text))
    G.Player.speed = 0
    # released on a taxi, aimed after landing: one plan
    G.Player.taxi = True
    step()
    impl.release()
    G.Player.taxi, G.Player.north = False, org.x + 90  # landed elsewhere
    p0 = G.PLANS
    impl.aim(3000, 0, 0, "Mulgore")
    step()
    step()
    G.RunJobs()
    if G.PLANS - p0 != 1:
        problems.append("9 released on a taxi: %d plans" % (G.PLANS - p0))
    # 11: the way drawn: a plan's flight (section 9's last flight way) and the walk under way
    impl.aim(3000, 0, 0, "Mulgore")
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 a new aim keeps the last way drawn")
    lua.execute("WowCompanionNavKnown = { [22] = true, [23] = true }")
    G.Player.north, G.Player.west, G.Player.speed = org.x + 30, org.y + 40, 0
    G.WALK_MODE = "straight"
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    last = G.ROUTES[len(G.ROUTES)]
    lines = list(last.lines.values()) if last.lines else []
    kinds = [l.kind for l in lines]
    first = lines[0] if lines else None
    track = lua.eval("WowCompanionNavData.flights[23][22].track")
    fl = lines[1] if len(lines) > 1 else None
    if not (flight() and kinds == ["walk", "flight", "walk"] and first["from"] and not first.later
            and [(p.x, p.y) for p in first.pts.values()] == [(org.x, org.y)]
            and fl.later and (fl.pts[1].x, fl.pts[1].y) == (org.x, org.y) and (fl.pts[2].x, fl.pts[2].y) == (track[1], track[2])
            and (fl.pts[len(fl.pts)].x, fl.pts[len(fl.pts)].y) == (tbn.x, tbn.y)
            and [(m.x, m.y) for m in last.marks.values()] == [(org.x, org.y)]):
        problems.append("11 the flight's way drawn: %s" % kinds)
    G.Player.taxi = True
    step()
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 on a taxi, the way from where they stood still drawn")
    G.Player.taxi = False
    G.Player.north, G.Player.west = org.x + 30, org.y + 40
    settle()
    if not G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 landed, no way drawn again")
    impl.release()
    if G.ROUTES[len(G.ROUTES)].lines:
        problems.append("11 released, the way still drawn")

    # 10: the way's corridor: the needle at the funnel's first corner from where the player stands (Travel's
    # T.Steer, stood in for), the yards through it and on along the path; Harvest's height, when it gives one, the
    # walk's start
    lua.execute("WowCompanionNavKnown = {} FROM_Z = {} STEER_AT = 2 STEER_FN = nil OFF_MESH = nil")
    G.Player.north, G.Player.west, G.Player.speed, G.Player.taxi = org.x + 30, org.y + 40, 0, False
    px, py = org.x + 30, org.y + 40
    cx, cy = px - 300, py + 100
    G.AIMX, G.AIMY, G.CORNER = -1100, 30, lua.table(x=cx, y=cy)
    G.WALK_MODE = "corner"
    G.Harvest = lua.table(Height=lua.eval("function(done) HEIGHT = done return true end"))
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if G.HEIGHT is None or len(list(G.FROM_Z.values())) != 0:
        problems.append("10 planned before Harvest's height: %d walks" % len(list(G.FROM_Z.values())))
    G.HEIGHT(12.5, 0.1)
    settle()
    zs = list(G.FROM_Z.values())
    if 12.5 not in zs:
        problems.append("10 the walk's start not Harvest's height: %s" % zs)
    G.Harvest = None
    along = math.dist((px, py), (cx, cy)) + math.dist((cx, cy), (-1100, 30))
    if not at(cx, cy) or words.text != "%d yd" % along:
        problems.append("10 the corner first: %s" % words.text)
    drawn = G.ROUTES[len(G.ROUTES)].lines
    if not drawn or [(p_.x, p_.y) for p_ in drawn[1].pts.values()] != [(cx, cy), (-1100, 30)]:
        problems.append("11 the way drawn from its corner on: %s" % (drawn and [(p_.x, p_.y) for p_ in drawn[1].pts.values()]))
    # 12: nothing made by a frame with nothing changed, nor by a step on along the way (no background work either).
    # Each is measured after a full collection, the collector then stopped, and one frame (which interns again the
    # strings it makes). The collection also trims Lua's stack, and a frame a few slots deeper than the one before
    # it grew it back by doubling, which is the collector's, never the frame's (2.2 KB, or none, as the stack's
    # size fell: with Python's hash seed, 2026-12-10): so the stack is grown back at once, past any frame's
    # need (unpack checks the stack for every value it returns, up to the 8,000 slots Lua lets a C call ask).
    lua.execute("""function QUIET()
        collectgarbage()
        collectgarbage("stop")
        unpack({}, 1, 7900)
    end""")
    made, formats = lua.eval("""function(frame)
        local format, n = string.format, 0
        string.format = function(...) n = n + 1 return format(...) end
        QUIET()
        frame.OnUpdate(frame, 0.016)
        local before = collectgarbage("count")
        frame.OnUpdate(frame, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        string.format = format
        return made, n
    end""")(frame)
    if made != 0 or formats != 0:
        problems.append("12 a frame with nothing changed made %s KB and formatted %d strings" % (made, formats))
    G.Player.speed = 7
    made, jobs, steers = lua.eval("""function(frame)
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        RunJobs()
        QUIET()
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        local before, steers = collectgarbage("count"), STEERS
        Player.north = Player.north - 0.0001
        frame.OnUpdate(frame, 0.016)
        local made = collectgarbage("count") - before
        collectgarbage("restart")
        return made, #Jobs, STEERS - steers
    end""")(frame)
    if made != 0 or jobs != 0 or steers != 1:
        problems.append("12 a step on along the way made %s KB, queued %d jobs, steered %d times" % (made, jobs, steers))
    # past the corner (the corridor's next point the aim): the needle at it, drawn from it
    G.STEER_AT = 3
    G.Player.north, G.Player.west = cx - 1, cy
    settle()
    if not at(-1100, 30) or words.text != "%d yd" % math.dist((cx - 1, cy), (-1100, 30)):
        problems.append("10 past the corner, the aim: %s" % words.text)
    drawn = G.ROUTES[len(G.ROUTES)].lines
    if not drawn or [(p_.x, p_.y) for p_ in drawn[1].pts.values()] != [(-1100, 30)]:
        problems.append("11 past the corner, the way drawn from it: %s" % (drawn and [(p_.x, p_.y) for p_ in drawn[1].pts.values()]))
    # Losing steering must retire the invalid corner immediately.
    p0 = G.PLANS
    lua.execute("STEER_FN = function() return nil end")
    G.Player.north = cx - 3
    step()
    held = at(-1100, 30)
    G.RunJobs()
    step()
    if G.PLANS - p0 != 1 or held:
        problems.append("10 off the corridor: %d plans, the last point %s" % (G.PLANS - p0, "held" if held else "not held"))
    lua.execute("STEER_FN = nil")
    G.RunJobs()
    impl.release()
    # a drop on the way: its top first; at the top, falling off the mesh: no new way; landed: the aim
    G.Player.north, G.Player.west, G.Player.speed = px, py, 0
    tx_, lx = px - 100, px - 130
    G.TOP, G.LANDING = lua.table(x=tx_, y=py), lua.table(x=lx, y=py, drop=True)
    G.WALK_MODE, G.STEER_AT = "drop", 2
    impl.aim(3000, 0, 0, "Mulgore")
    settle()
    if not at(tx_, py) or words.text != "%d yd" % (100 + 30 + math.dist((lx, py), (-1100, 30))):
        problems.append("10 a drop: its top first: %s" % words.text)
    p0 = G.PLANS
    lua.execute("OFF_MESH = 'nowhere' Player.falling = true")
    G.Player.north, G.Player.speed = tx_ - 5, 7
    settle()
    if G.PLANS != p0:
        problems.append("10 a drop: falling, %d new plans" % (G.PLANS - p0))
    if lua.globals().WC.ArrowFrame and lua.globals().WC.ArrowFrame.alpha == 0:
        problems.append("10 a drop: jumping/falling hid active walking arrow")
    lua.execute("OFF_MESH = nil Player.falling = false")
    G.STEER_AT = 4
    G.Player.north = lx - 1
    settle()
    if not at(-1100, 30) or G.PLANS != p0:
        problems.append("10 a drop: landed, the aim: %s, %d new plans" % (words.text, G.PLANS - p0))
    G.Player.speed = 0
    G.STEER_AT = 2
    impl.release()
    # a frame is turned at most half a step as the screen shows it (3.6 degrees across the view): its
    # corners then stay inside its neighbours' margins
    if getattr(needle, "most", 0) > math.pi / 64 / math.sin(math.radians(52)) + 1e-9:
        problems.append("1: a frame turned %.2f degrees, past half a step" % math.degrees(needle.most))
    if 128 * math.sqrt(2) * math.sin(math.pi / 64 / math.sin(math.radians(52))) > 2 * 8:
        problems.append("8: a frame turned half a step reaches past its neighbour's margin")
    challenges(lua)
    carried_stops(lua)
    for p in problems:
        print("FAILED:", p)
    print("arrow: %s" % ("ok" if not problems else "%d problems" % len(problems)), flush=True)
    if problems:
        raise AssertionError("arrow: %d problems" % len(problems))


def chart_replay():
    lua = luagame.runtime()
    game(lua)
    lua.execute("Maps[3000]={name='Here',cont=1,north0=0,west0=0}; Player.cont=1; Player.north=0;Player.west=0;Player.speed=7;Player.run=7")
    for name in ("TravelData.lua","Travel.lua","Plan.lua"):
        lua.execute(open(os.path.join(HERE,"..","addon","WowCompanion_Travel",name),encoding="utf8").read())
    lua.execute(WALK_STAND_IN)
    lua.execute(open(ARROW,encoding="utf8").read())
    charts(lua)
    lua.execute("""
        local runes,cd=1,12
        C_Item={GetItemCount=function(id) return id==6948 and 1 or runes end}
        C_Container={GetItemCooldown=function() return 0,cd,1 end}
        GetBindLocation=function() return "Inn" end
        Harvest={Height=function(done) done(18,.1) return true end}
        Clock=1000
        local function land(id)
            ARROW_FRAME:OnEvent("UNIT_SPELLCAST_SUCCEEDED","player","cast",id)
            ARROW_FRAME:OnEvent("LOADING_SCREEN_ENABLED")
            ARROW_FRAME:OnEvent("LOADING_SCREEN_DISABLED")
        end
        assert(not WC.Arrow.Jumps())
        land(8690)
        local j=WC.Arrow.Jumps()[1]
        assert(j.ends==12 and j.ready==11 and j.z==18 and j.ze==.1)
        Clock=13000
        assert(WC.Arrow.Jumps()[1].ready==0)
        cd={secret=true}
        assert(not WC.Arrow.Jumps())
        cd=0
        ARROW_FRAME:OnEvent("HEARTHSTONE_BOUND")
        assert(not WC.Arrow.Jumps())
        IsSpellKnown=function(id) return id==3567 end
        C_Spell={GetSpellCooldown=function() return {startTime=0,duration=0,isEnabled=true} end}
        land(3567)
        assert(WC.Arrow.Jumps()[1].name=="Teleport: Orgrimmar")
        runes=0
        assert(not WC.Arrow.Jumps())
    """)


def footing_and_drawn():
    """The ground under the player and what the map draws, on stand-ins of Travel (Locate, Load, Steer, Plan):
    whenever T.Locate says "unread" a load is queued (with a way shown and without one), asked again once a load
    ended with the ground still unread, never once T.Locate gives a why no load changes, which the words say; and
    whenever the words are "Finding direction..." a job toward an answer is queued. A replan answering with the
    hearth leaves no route drawn."""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        local p = Player
        p.cont, p.north, p.west, p.speed, p.run = 1, 0, 0, 7, 7
        Maps[3000] = { name = "Foot", cont = 1, north0 = 50, west0 = 0 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local words; for _, w in ipairs(Made) do if w.kind == "FontString" then words = w break end end
        local goal = { x = 50, y = 0, c = 1 }
        local here = { c = 1, a = 0, p = 0 }
        -- FOOT: what T.Locate says (nil: the place); a load reads (READS: ends with the ground read) after three calls
        local loads, reads, outcome = 0, 0, "walk"
        FOOT, READS = nil, false
        WC.Travel = {
            Data = { nodes = {} }, NO_FOOTING = "no mapped footing here", NO_WALK_MAP = "no walking map here",
            Locate = function() if FOOT then return nil, FOOT end return here end,
            Footing = function() return function()
                loads = loads + 1
                if loads % 3 ~= 0 then return false end
                reads = reads + 1
                if READS then FOOT = nil end
                return true
            end end,
            Steer = function(walk, at, x, y)
                if y ~= 0 or not walk.path then return nil end
                return goal.x, goal.y, math.abs(goal.x - x), false, 2, 1
            end,
            Plan = function()
                if outcome == "none" then return { Step = function() return true end, reason = WC.Travel.NO_FOOTING } end
                if outcome == "hearth" then
                    return { Step = function() return true end,
                        legs = { { kind = "jump", name = "Hearthstone", to = goal, seconds = 10 } } }
                end
                local path = { { x = p.north, y = p.west }, goal }
                return { Step = function() return true end, legs = { { kind = "walk", to = goal, path = path, walk = { path = path } } } }
            end,
        }
        local a
        -- a frame, then the runner: "Finding direction..." only with a job of the aim's toward an answer queued, and
        -- never while a way is shown
        local function tick()
            ARROW_FRAME:OnUpdate(1/60)
            if words:GetText() == "Finding direction..." then
                assert(a.footing or a.search or a.continue or a.pending or a.floorQuery,
                    "Finding direction... with nothing queued (why " .. tostring(a.why) .. ")")
                assert(not WC.Arrow.At() and not ROUTES[#ROUTES].lines)
            end
            RunJobs()
        end
        PROVIDED.aim(3000, 0, 0, "Foot")
        for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
        for i = 1, 4 do tick() end
        assert(a.way and a.way.hx == 50 and ROUTES[#ROUTES].lines, "no way drawn")
        -- the ground let go under a way shown: loaded, and a load that ended with it still unread asked again
        FOOT, p.north = "unread", 10
        for i = 1, 4 do tick() end
        assert(words:GetText() == "Finding direction..." and reads >= 2, words:GetText())
        READS = true
        for i = 1, 4 do tick() end
        assert(FOOT == nil and words:GetText():match("^40 yd"), "a read footing did not steer: " .. tostring(words:GetText()))
        -- no load changes it: the words say why, and nothing is asked again
        FOOT, p.north = "unreadable", 25
        local before = loads
        for i = 1, 6 do tick() end
        assert(loads == before and words:GetText() == "walking map unreadable here", words:GetText())
        FOOT = "no map"
        tick()
        assert(loads == before and words:GetText() == "no walking map here", words:GetText())
        -- with no way (no mapped footing): unread asked until read, then planned from it
        FOOT, READS = nil, false
        PROVIDED.release()
        outcome = "none"
        PROVIDED.aim(3000, 0, 0, "Foot")
        for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
        for i = 1, 4 do tick() end
        assert(a.none == "no mapped footing here" and not a.way, tostring(a.none))
        FOOT, reads = "unread", 0
        for i = 1, 4 do tick() end
        assert(reads >= 2, "an unread footing with no way was not asked again: " .. reads)
        outcome, READS = "walk", true
        for i = 1, 4 do tick() end
        assert(FOOT == nil and a.way and ROUTES[#ROUTES].lines, "the footing read planned no way")
        -- a replan answering with the hearth: the walk it replaces is no longer drawn
        outcome = "hearth"
        p.west = 5 -- off the corridor: planned again
        for i = 1, 4 do tick() end
        assert(a.way and a.way.walks == 0 and words:GetText() == "Cast Hearthstone", tostring(words:GetText()))
        assert(ROUTES[#ROUTES].lines == false, "the hearth left the replaced walk drawn")
        PROVIDED.release()
    """)


def challenge_costs():
    """A challenge against a steerable walk prices both itineraries from the player's feet."""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, 0, 0, 7, 7
        Maps[3000] = { name = "Goal", cont = 1, north0 = 700, west0 = 0 }
        local goal, here = { c = 1, x = 700, y = 0 }, { c = 1, a = 0, p = 1 }
        local function walk(yards, via)
            local path = via and { { x = 0, y = 0 }, via, goal } or { { x = 0, y = 0 }, goal }
            return { kind = "walk", to = goal, path = path, walk = { yards = yards, via = via } }
        end
        local nextLeg
        WC.Travel = {
            Data = { nodes = {} }, Locate = function() return here end,
            Footing = function() return function() return true end end,
            Steer = function(w, at, x)
                local aim = w.via or goal
                return aim.x, aim.y, math.abs(w.yards - x), false, w.via and 3 or 2, 1
            end,
            Plan = function()
                return { legs = nextLeg.kind and { nextLeg } or nextLeg, Step = function() return true end }
            end,
        }
        local function tick()
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
        end
        local function challenge(leg, wins, during, initial)
            nextLeg = initial or walk(700)
            PROVIDED.aim(3000, 0, 0, "Goal")
            local a
            for i = 1, 60 do
                local key, value = debug.getupvalue(WC.Arrow.Display, i)
                if key == "aim" then a = value break end
            end
            tick() tick()
            local old = a.way
            assert(old and old.hx)
            nextLeg, a.challenge = leg, true
            if during then during(a, old) else tick() tick() tick() end
            local first = leg.kind and leg or leg[1]
            assert(a.way.legs[1] == (wins and first or old.legs[1]),
                "wrong winner against the displayed walk: " .. first.kind .. " " .. tostring(first.seconds or first.walk.yards / 7))
            local winner = a.way
            PROVIDED.release()
            return winner
        end
        challenge({ kind = "jump", name = "Hearthstone", to = goal, seconds = 10 }, true)
        challenge({ kind = "jump", name = "Hearthstone", to = goal, seconds = 101, wait = 91 }, false)
        -- Cheaper quote, identical remaining path and instruction.
        challenge(walk(699.3), false)
        challenge(walk(700), false)
        -- Distinct cheaper walk wins and records old/new price, bearing and reason.
        local via = { x = 350, y = 20 }
        local won = challenge(walk(690, via), true)
        assert(won.change and won.change.reason == "compare trips", "missing change record on distinct walk")
        assert(won.change.oldPrice == 700 / 7 and won.change.newPrice == 690 / 7)
        assert(won.change.oldBearing == 0 and won.change.newBearing == math.atan2(via.y, via.x))
        -- Identical multi-leg route must not replace even when Pins is disabled (old.later is nil).
        WC.Travel.Data.nodes[2] = goal
        WC.Travel.Data.flights = {}
        local function multi(yards)
            local ap = walk(yards)
            ap.to = { c = 1, x = 35, y = 0, node = 1 }
            ap.path = { { x = 0, y = 0 }, { x = 35, y = 0 } }
            return { ap, { kind = "flight", hops = { 2 }, to = goal, seconds = 5 } }
        end
        local origHas = WC.Has
        WC.Has = function() return false end
        local kept = challenge(multi(34), false, nil, multi(35))
        assert(not kept.change, "identical multi-leg route recorded a change without Pins")
        WC.Has = origHas
        -- Same when Pins is enabled but old.later has not been painted yet.
        local keptPending = challenge(multi(34), false, function(a, old)
            old.later, old.marks = nil, nil
            tick() tick() tick()
        end, multi(35))
        assert(not keptPending.change, "identical multi-leg route replaced while paint was pending")
        -- The player reaches the old goal while the candidate's flight track is being prepared
        -- over several slices. From there the old route has zero seconds left.
        local preparing = false
        WC.Travel.Data.flights = setmetatable({}, { __index = function() preparing = true end })
        local approach = walk(35)
        approach.to = { c = 1, x = 35, y = 0, node = 1 }
        challenge({ approach, { kind = "flight", hops = { 2 }, to = goal, seconds = 5 } }, false, function()
            repeat
                ARROW_FRAME:OnUpdate(1/60)
                local j = table.remove(Jobs, 1)
                assert(j, "candidate never prepared its flight track")
                if not Serve(j, Clock + 1) then Jobs[#Jobs + 1] = j end
            until preparing
            Player.north = 700
            tick() tick()
        end)
    """)


def pending_pairs():
    """A challenger is compared only with the way it was prepared against: a passage handing the player to its
    outgoing way, during the challenger's preparation or between its preparation and the next steering frame,
    drops it. (The stand-in Steer follows any way from anywhere, so a stale challenger would win.)"""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, 0, 0, 7, 7
        Maps[3000] = { name = "Goal", cont = 1, north0 = 700, west0 = 0 }
        local goal, here = { c = 1, x = 700, y = 0 }, { c = 1, a = 0, p = 1 }
        local entry, exit = { c = 1, x = 5, y = 0, passage = 1, stop = 1 }, { c = 1, x = 10, y = 0, passage = 1, stop = 2 }
        local function walk(to, yards, from)
            return { kind = "walk", to = to, path = { from or { x = 0, y = 0 }, to }, walk = { yards = yards } }
        end
        local preparing
        local nextLegs
        WC.Travel = {
            Data = { nodes = { [2] = { c = 1, x = 400, y = 0 }, [3] = goal }, passages = { { stops = { entry, exit } } } },
            Locate = function() return here end, InPassage = function() return false end, Follow = function(w) return w end,
            Footing = function() return function() return true end end,
            Steer = function(w, at, x) return goal.x, goal.y, math.abs(w.yards - x), false, 2, 1 end,
            Plan = function() return { legs = nextLegs, Step = function() return true end } end,
        }
        local function tick()
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
        end
        local function aim()
            for i = 1, 60 do
                local key, value = debug.getupvalue(WC.Arrow.Display, i)
                if key == "aim" then return value end
            end
        end
        -- through the passage (5 to 10 yd north), then 690 yd on; the challenger: 35 yd to a master, a 5 s flight of
        -- two hops (each hop's track read in a slice of its own)
        local function run(during)
            preparing = false
            WC.Travel.Data.flights = setmetatable({}, { __index = function() preparing = true end })
            Player.north = 0
            nextLegs = { walk(entry, 5), { kind = "passage", to = exit }, walk(goal, 690, exit) }
            PROVIDED.aim(3000, 0, 0, "Goal")
            local a = aim()
            tick() tick()
            local old = a.way
            assert(old and old.passage and old.outgoing and old.outgoing.walks > 0)
            local approach = walk({ c = 1, x = 35, y = 0, node = 1 }, 35)
            nextLegs, a.challenge = { approach, { kind = "flight", hops = { 2, 3 }, to = goal, seconds = 5 } }, true
            during(a)
            tick() tick()
            assert(a.way == old.outgoing, "a challenger prepared against the way before the passage replaced the way after it")
            PROVIDED.release()
        end
        -- handed off while the challenger's flight track is prepared over several slices
        run(function(a)
            repeat
                ARROW_FRAME:OnUpdate(1/60)
                local j = table.remove(Jobs, 1)
                assert(j, "challenger never prepared its flight track")
                if not Serve(j, Clock + 1) then Jobs[#Jobs + 1] = j end
            until preparing
            assert(a.search and not a.pending, "challenger prepared in one slice")
            Player.north = 11
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
        end)
        -- prepared, then handed off before a steering frame compares it
        run(function(a)
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
            assert(a.pending, "challenger not prepared")
            Player.north = 11
        end)
    """)
    print("ok   A challenger prepared against one way is never compared with the way a passage handed off to")


def floor_unknown():
    """A service over stacked decks: the arrow steers the stretch the decks' ways share, saying the floor is unknown
    and which decks remain; where they part it keeps saying so with no needle, plans again as the player moves, and
    never says arrived."""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, 0, 0, 7, 7
        Maps[3000] = { name = "Goal", cont = 1, north0 = 700, west0 = 0 }
        local here = { c = 1, a = 0, p = 1 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local words = "Destination floor unknown: lower or upper"
        local split = { c = 1, x = 650, y = 0 }
        local plans, answer = 0
        WC.Travel = {
            Data = { nodes = {} }, Locate = function() return here end, UNKNOWN_FLOOR = "Destination floor unknown",
            NO_FOOTING = "no mapped footing here", Footing = function() return function() return true end end,
            -- (past where the ways part the shared walk's corridor cannot be followed)
            Steer = function(w, at, x) if x <= split.x then return split.x, split.y, split.x - x, false, 2, 1 end end,
            Arrived = function(legs) return legs[#legs].kind == "walk" end,
            Plan = function()
                plans = plans + 1
                return { legs = answer and answer.legs, reason = answer and answer.reason, Step = function() return true end }
            end,
        }
        local function tick() ARROW_FRAME:OnUpdate(1/60) RunJobs() end
        answer = { legs = { { kind = "walk", to = split, path = { { x = 0, y = 0 }, split }, walk = {} },
                            { kind = "split", to = split, name = words } } }
        PROVIDED.aim(3000, 0, 0, "Bank")
        tick() tick()
        local a, mode = WC.Arrow.Display()
        assert(mode == "route" and a.way.text == words and WC.Arrow.At(), mode)
        assert(not PROVIDED.arrived())
        -- where the ways part: the words alone, again after each move, never an arrival
        answer = { reason = words }
        Player.north = 651
        tick() tick()
        a, mode = WC.Arrow.Display()
        assert(mode == words and not WC.Arrow.At() and not PROVIDED.arrived(), mode)
        local before = plans
        Player.north = 655
        for _ = 1, 90 do tick() end
        a, mode = WC.Arrow.Display()
        assert(plans > before and mode == words and not PROVIDED.arrived(), "not planned again after a move")
    """)
    print("ok   Floor unknown: the decks' shared stretch steered, then the words alone, planned again on moving, never arrived")


def jump_first():
    """A way that begins with a jump (the hearth), the player riding on toward the aim (the player in Silithus,
    2026-12-10): moving never leaves it, so it is not planned again frame after frame ("lost route"); it is compared
    again (planned from here) only once the player has moved as far as could let walking gain the seconds it was
    behind (the plan's rival against its seconds), and switched to the walk once walking is the faster, never back while
    they ride on along it; no frame says "Finding direction..." while a way is shown."""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        local p = Player
        p.cont, p.north, p.west, p.speed, p.run = 1, 0, 0, 12, 12
        Maps[3000] = { name = "Far", cont = 1, north0 = 200, west0 = 0 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local words; for _, w in ipairs(Made) do if w.kind == "FontString" then words = w break end end
        local goal = { x = 200, y = 0, c = 1 }
        local here = { c = 1, a = 0, p = 0 }
        local HEARTH = 10 -- seconds of the hearth's way: walking (at 12 yd a second) is the faster within 120 yd of the aim
        PLANS = 0
        WC.Travel = {
            Data = { nodes = {} }, NO_FOOTING = "no mapped footing here", NO_WALK_MAP = "no walking map here",
            Locate = function() return here end,
            Footing = function() return function() return true end end,
            -- the walk's corridor: on the line from where it was planned to the aim
            Steer = function(walk, at, x, y)
                if y ~= 0 or x < walk.path[1].x - 1 or x > goal.x then return nil end
                return goal.x, goal.y, goal.x - x, false, 2, 1
            end,
            -- the plan from where the player stands, answered three frames later: the faster of the hearth and the walk
            Plan = function(from)
                PLANS = PLANS + 1
                local frames, walk = 0, (goal.x - from.x) / p.run
                local path = { { x = from.x, y = from.y }, goal }
                local job = {}
                function job.Step()
                    frames = frames + 1
                    if frames < 3 then return false end
                    if walk < HEARTH then
                        job.legs = { { kind = "walk", to = goal, path = path, walk = { path = path } }, seconds = walk }
                    else
                        job.legs = { { kind = "jump", name = "Hearthstone", to = goal, seconds = HEARTH },
                            { kind = "walk", to = goal, path = { goal, goal }, walk = {} }, seconds = HEARTH, rival = walk }
                    end
                    return true
                end
                return job
            end,
        }
        local a
        local function tick(step)
            p.north = p.north + step
            ARROW_FRAME:OnUpdate(1/60)
            assert(not (a.way and words:GetText() == "Finding direction..."), "Finding direction... over a way shown at " .. p.north)
            RunJobs()
        end
        PROVIDED.aim(3000, 0, 0, "Far")
        for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
        for i = 1, 6 do tick(0) end
        assert(a.way and a.way.walks == 0 and words:GetText() == "Cast Hearthstone" and PLANS == 1, tostring(words:GetText()))
        -- riding on (0.2 yd a frame) to 70 yd: the hearth stays, planned once only
        while p.north < 70 do tick(0.2) end
        assert(a.way.walks == 0 and PLANS == 1, "a hearth way was planned again while the player rode on: " .. PLANS)
        -- on past where walking is the faster (80 yd): switched to the walk soon after, with a plan or two at the boundary
        local switched
        while p.north < 100 do
            tick(0.2)
            if not switched and a.way.walks > 0 then switched = p.north end
        end
        assert(switched and switched > 80 and switched < 82, "the walk was not taken at the boundary: " .. tostring(switched))
        assert(PLANS <= 4, "planned " .. PLANS .. " times about the boundary")
        local plans = PLANS
        -- riding on along it: kept, never back to the hearth, nothing planned
        while p.north < 180 do tick(0.2) end
        assert(a.way.walks > 0 and PLANS == plans and words:GetText():match("^%d+ yd"), "the walk was not kept: " .. PLANS)
        PROVIDED.release()
    """)


def recovery_and_paint():
    """Verify PLAYER_ENTERING_WORLD clears loading, moving 'no way' retries without stopping, the line while the corridor
    is not followed starts at the held needle's point, a new way's line is drawn in the frame it steers, and Errands/Route
    finish() skips dead errands."""
    lua = luagame.runtime()
    game(lua)
    lua.execute(open(ARROW, encoding="utf8").read())
    lua.execute(r"""
        local p = Player
        p.cont, p.north, p.west, p.speed, p.run = 1, 0, 0, 7, 7
        Maps[3000] = { name = "Rec", cont = 1, north0 = 50, west0 = 0 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local goal = { x = 50, y = 0, c = 1 }
        local plans, allowWay = 0, false
        local here = { c = 1, a = 0, p = 0 }
        WC.Travel = {
            Data = { nodes = {} }, NO_FOOTING = "no mapped footing here",
            Locate = function() return here end,
            Footing = function() return function() return true end end,
            -- on the way's corridor while on its line (west 0), the goal its next point
            Steer = function(walk, at, x, y)
                if y ~= 0 then return nil end
                return goal.x, goal.y, math.abs(goal.x - x), false, 2, 1
            end,
            Plan = function()
                plans = plans + 1
                if not allowWay then return { Step = function() return true end } end
                local path = { { x = p.north, y = p.west }, goal }
                return { Step = function() return true end, legs = { { kind = "walk", to = goal, path = path, walk = { path = path } } } }
            end,
        }
        local function tick(dt)
            ARROW_FRAME:OnUpdate(dt or 1/60)
            RunJobs()
        end
        PROVIDED.aim(3000, 0, 0, "Rec")
        for i = 1, 4 do tick() end
        local a; for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
        assert(a.none == "no way" and plans == 1)
        -- 1. Moving onto another sample without stopping retries after rate-limit cooldown
        allowWay = true
        p.north = 2
        for i = 1, 4 do tick(0.5) end
        assert(plans == 2 and a.way and a.way.hx == 50, "moving 'no way' did not recover without stopping")
        -- Withdraw the invalid line and republish it on rejoining.
        assert(a.way.line and a.way.line.from == true)
        p.west = 5 -- step off the corridor so target() returns nil
        ARROW_FRAME:OnUpdate(1/60)
        assert(not ROUTES[#ROUTES].lines and not WC.Arrow.At(), "stale line or needle")
        p.west = 0
        tick()
        local line = ROUTES[#ROUTES].lines[1]
        assert(line.from == true and line.pts[1].x == a.way.hx, "followed again: the line not from the player through the needle's point")
        -- 3. A new way: its line drawn in the frame its needle steers, before the job joining the legs after it has run;
        -- then joined
        local fresh = { c = 1, walks = 1, k = 1, planned = 0, after = { dry = 0, wet = 0, fixed = 0 },
            path = { { x = 2, y = 0 }, goal }, rest = { 48, 0 }, water = { 0, 0 },
            walk = { path = { { x = 2, y = 0 }, goal } }, legs = { { kind = "walk", to = goal, path = { { x = 2, y = 0 }, goal } } } }
        a.way = fresh
        ARROW_FRAME:OnUpdate(1/60)
        local drawn, n = ROUTES[#ROUTES].lines, #ROUTES
        assert(drawn and drawn[1] == fresh.line and drawn[1].from == true and drawn[1].pts[1].x == goal.x and not fresh.later,
            "a new way's line not drawn in the frame its needle steered")
        RunJobs()
        -- (no legs after its walk: joined, the lines are the ones drawn, and nothing is drawn anew)
        assert(fresh.later and #ROUTES == n and ROUTES[#ROUTES].lines[1] == fresh.line, "the legs after the walk never joined")
        -- An intercontinental crossing adds just a boarding mark to the same walk.
        fresh.later, fresh.drawn = nil, nil
        fresh.legs[2] = { kind = "ride", to = { c = 2, x = 0, y = 0 } }
        tick()
        local marks = ROUTES[#ROUTES].marks
        assert(#ROUTES == n + 1 and marks and #marks == 1 and marks[1].c == goal.c
            and marks[1].x == goal.x and marks[1].y == goal.y, "boarding marker missing from unchanged walk")
        fresh.later, fresh.drawn, fresh.legs[2] = nil, nil, nil
        tick()
        assert(#ROUTES == n + 2 and #ROUTES[#ROUTES].marks == 0, "old boarding marker still drawn")
        -- 4. PLAYER_LEAVING_WORLD -> PLAYER_ENTERING_WORLD without LOADING_SCREEN_DISABLED clears loading
        local pBefore = plans
        ARROW_FRAME:OnEvent("PLAYER_LEAVING_WORLD")
        tick()
        assert(not a.way)
        ARROW_FRAME:OnEvent("PLAYER_ENTERING_WORLD")
        for i = 1, 4 do tick() end
        assert(plans > pBefore and a.way, "PLAYER_ENTERING_WORLD left loading latched true")
        PROVIDED.release()
    """)

    # 5. Errands/Route.lua finish() skips completed or deleted errands instead of mutating or aiming them
    elua = luagame.runtime()
    elua.execute(r"""
        local frame
        CreateFrame = function()
            frame = { shown = false, Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
                SetScript = function(s, k, fn) s[k] = fn end }
            return frame
        end
        GetTime = function() return 100 end
        time = function() return 100 end
        C_Map = { GetBestMapForUnit = function() return 1 end, GetPlayerMapPosition = function() return { x = 0, y = 0 } end }
        local e1 = { id = 1, plan = "P", text = "done mid-poll", place = { npc = 1 }, at = { map = 1, x = 1, y = 1 } }
        local e2 = { id = 2, plan = "P", text = "deleted mid-poll", place = { npc = 2 }, at = { map = 1, x = 2, y = 2 } }
        local e3 = { id = 3, plan = "P", text = "still open", place = { npc = 3 }, at = { map = 1, x = 3, y = 3 } }
        local byId = { [1] = e1, [2] = e2, [3] = e3 }
        AIMS = {}
        local providers = {
            nav = {
                aim = function(map, x, y, label, point)
                    AIMS[#AIMS+1] = {map=map, x=x, y=y, label=label, point=point}
                    return "accepted"
                end,
            },
            itemSource = {npc=function(id)
                local surface = {c=1, x=id*100, y=12, z=id+20}
                return {name="S"..id, spawns={{map=1,x=id*10,y=10,surfaces={surface}}}}
            end},
        }
        WC = {
            Background=function(fn)
                local f=CreateFrame()
                f:Show()
                f.OnUpdate=function() if fn(100) then f:Hide() end end
            end,
            Arrow={Trip=function()
                return {start={},jumps={},valid=function() return true end,quote=function(_,p)
                    coroutine.yield()
                    return {endpoint=p,seconds=10}
                end}
            end},
            Say = function() end, Problem = error,
            Use = function(cap) return providers[cap] end,
            Has = function(cap, method) return providers[cap] and providers[cap][method] ~= nil end,
            Errands = {
                Following=function() return nil end,
                Plan = function() return { e1, e2, e3 } end,
                RouteRecord = function() return RESULT end,
                Here = function() return { map = 1, x = 0, y = 0 } end,
                Get = function(id) return byId[id] end,
                MarkRouted = function() end, SaveRoute = function(_,r) RESULT=r end,
                Changed = function() end,
                MinutesText = function() return "1m" end,
            },
        }
        function debugprofilestop() return 0 end
        _G.ROUTE_FRAME = function() return frame end
        _G.TEST_E = { e1, e2, e3, byId }
    """)
    elua.execute("WC.Saved = function(_, n) _G[n] = {} end "
                 "WC.Module = function() return {} end WC.Safely = function(_, fn, ...) return fn(...) end")
    elua.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion", "Aim.lua"), encoding="utf8").read())
    elua.execute(open(os.path.join(HERE, "..", "addon", "WowCompanion_Errands", "Route.lua"), encoding="utf8").read())
    elua.execute(r"""
        assert(WC.Errands.Route("P"))
        local stale = ROUTE_FRAME()
        stale.OnUpdate(stale, 0.016)
        WC.Aim.Set("Panel", "B", {{map=1,x=90,y=1}}, "New destination")
        for i = 1, 200 do if stale.shown then stale.OnUpdate(stale, 0.016) end end
        assert(#AIMS == 1 and AIMS[1].x == 90 and WC.Aim.Holds("Panel", "B") and not TEST_E[1].step,
               "a superseded route published its result")
        assert(WC.Errands.Route("P"))
        local f = ROUTE_FRAME()
        -- Run 1 poll tick, then complete e1 and delete e2 mid-poll!
        f.OnUpdate(f, 0.016)
        TEST_E[1].doneAt = 99
        TEST_E[4][2] = nil
        for i = 1, 200 do
            if not f.shown then break end
            f.OnUpdate(f, 0.016)
        end
        assert(not f.shown, "errands asker did not finish")
        local call = AIMS[2]
        assert(#AIMS == 2 and WC.Aim.Holds("errands", 3) and call.map == 1 and call.x == 30 and call.y == 10
               and call.label == "still open" and call.point.npc == 3, "wrong live destination or call count")
        local s = call.point.surfaces[1]
        assert(s.c == 1 and s.x == 300 and s.y == 12 and s.z == 23, "the chosen surface was lost")
        assert(TEST_E[1].at.x == 1 and TEST_E[1].step == nil, "finish() mutated a completed errand")
        assert(TEST_E[2].at.x == 2 and TEST_E[2].step == nil, "finish() mutated a deleted errand")
        assert(not TEST_E[3].step and TEST_E[3].at.x==3 and RESULT.sequence[1]==3)
        assert(WC.Errands.Where(TEST_E[3]).x==30)
        WC.Errands.Where(TEST_E[3]).surfaces = {}
        assert(not WC.Errands.Aim(TEST_E[3], true) and not WC.Aim.Holds("errands") and #AIMS == 2,
               "a rejected floor still aimed")
    """)


def fast_and_starved(trips=("coast", "barrens", "silithus")):
    """18: the needle never points back along the way, mounted, starved, in and out of fights"""
    import arrow_follow
    for trip in trips:
        rows = arrow_follow.run(trip, 14.0, 180.0, 30.0, 400.0, busy=True, fight=10.0)
        back = [r for r in rows if r["back"]]
        held = sum(1 for r in rows if r["kind"] == "held")
        hidden = sum(1 for r in rows if r["shown"] is None)
        fought = sum(1 for r in rows if r["fight"] and r["shown"] is not None)
        assert not back, "18 %s: the needle back at %d frames, first at %.2f s (%s)" % (trip, len(back), back[0]["t"], back[0]["kind"])
        assert not held and not hidden, "18 %s: held %d frames, hidden %d" % (trip, held, hidden)
        assert arrow_follow.planned_in_fight, "18 %s: not planned in the fight" % trip
        assert fought > 0, "18 %s: no needle in a fight" % trip
        assert rows[-1]["left"] < 5, "18 %s: not followed to its end (%s yd left)" % (trip, rows[-1]["left"])
        print("ok   18 %s: %d frames mounted under a starved slice, %d in fights, the needle never back" % (trip, len(rows), fought))


def follow_gadgetzan(trip, *args, **kwargs):
    """Give the 2D follower harness an explicit Gadgetzan street contact (tile 2919, polygon 2257)."""
    import arrow_follow
    from unittest.mock import patch
    with patch.object(arrow_follow, "FOLLOW", """
        local aim = PROVIDED.aim
        function PROVIDED.aim(map,x,y,name) return aim(map,x,y,name,{z=9.078}) end
    """ + arrow_follow.FOLLOW):
        return arrow_follow.run(trip, *args, **kwargs)


def corners_cut(trips=("gadgetzan", "silithus")):
    """19: a mounted player cutting the way's corners: the corridor followed with them, the needle and the line ahead"""
    import arrow_follow
    for trip in trips:
        run = follow_gadgetzan if trip == "gadgetzan" else arrow_follow.run
        rows = run(trip, 14.0, 180.0, 30.0, 400.0, cut=True)
        # (within the turning circle a needle back is the corner the player is turning round, ridden past it into a wall;
        # further, a corner passed)
        R = arrow_follow.circle(14.0, 180.0)
        back = [r for r in rows if r["back"] and (r["behind"] > R or r["kind"] == "held")]
        drawn = [r for r in rows if r["drawnBehind"] is not None]
        behind = [r for r in drawn if r["drawnBehind"] > R]
        stale = [r for r in drawn if r["stale"] or r["drawnFirst"] > 0]
        # (planned again: the way lost; challenges, plans that could only replace it with a cheaper one, apart)
        plans = rows[-1]["plans"] - rows[-1]["challenges"]
        states = [(r["kind"], r["shown"] is None) for r in rows]
        flips = sum(1 for a, b in zip(states, states[1:]) if a != b)
        assert plans <= 1, "19 %s: planned again %d times" % (trip, plans)
        assert not back, "19 %s: the needle at a corner passed at %d frames, first at %.2f s" % (trip, len(back), back[0]["t"])
        assert not behind, "19 %s: the line drawn back to a corner passed at %d frames" % (trip, len(behind))
        assert not stale and len(drawn) == len(rows), "19 %s: the line not the way's own from the player at %d frames, "             "undrawn at %d" % (trip, len(stale), len(rows) - len(drawn))
        assert flips <= 2 * plans, "19 %s: the needle held or hidden and back %d times" % (trip, flips)
        assert rows[-1]["left"] < 5, "19 %s: not followed to its end (%s yd left)" % (trip, rows[-1]["left"])
        print("ok   19 %s: %d frames cutting corners, %d plans again, %d challenges (%d ways swapped), the needle and the line "
              "ahead" % (trip, len(rows), plans, rows[-1]["challenges"], rows[-1]["swaps"]))


def live_points():
    """20: the player's live Silithus trip (2026-12-10, the detour shots): ridden off the way's corridor to where the line
    curled back south (map 42.9, 45.3) and to the road where it zigzagged (46.6, 47.6), then stood: the way shown there no
    longer than a walk planned afresh from there (the corridor challenged as the player left it, replaced when cheaper),
    the needle never held or hidden on the way"""
    import arrow_follow
    for name, point in (("42.9, 45.3", (-7010.6, 1043.1)), ("46.6, 47.6", (-7064.6, 915.1))):
        rows = follow_gadgetzan("silithus-live", 14.0, 180.0, 60.0, 400.0, track=[point], stand=5.0)
        e = arrow_follow.ended
        states = [(r["kind"], r["shown"] is None) for r in rows]
        flips = sum(1 for a, b in zip(states, states[1:]) if a != b)
        assert e and math.hypot(e["x"] - point[0], e["y"] - point[1]) < 1, "20 %s: the ride ended elsewhere" % name
        assert e["yards"] <= e["freshYards"] + 1, "20 %s: the way shown %.1f yd, a fresh walk %.1f (corners %s, fresh %s)" % (
            name, e["yards"], e["freshYards"], e["corners"], e["fresh"][1:3])
        assert flips == 0 and not any(r["kind"] == "held" or r["shown"] is None for r in rows),             "20 %s: the needle held or hidden while the way was challenged" % name
        print("ok   20 %s: the way shown %.1f yd, a fresh walk %.1f; %d challenges, %d ways swapped" % (
            name, e["yards"], e["freshYards"], rows[-1]["challenges"], rows[-1]["swaps"]))


def stationary():
    import plan_replay as replay

    tal = dict(c=1, x=-1198.700073, y=29.600000, z=176.6, ze=.275)
    hearth = dict(name="Hearthstone", cast=10, c=1, x=1677.59, y=-4315.71, z=61.17)
    # At the first position no polygon holds the point: the middle floor's nearest stands 0.30 yd across at 45.75 yd
    # (measured 2026-12-16), within T.Locate's REACH and RISE, so the body is on it there and
    # the way starts from it. The mailbox stands on a floor at its measured height (within a climb, T.Locate's own term).
    for x, y, z, ze, floor in ((-6865.800293, 737.600037, 45.695947, .074429, True),
                               (-6838., 736.200012, 41.986875, .057870, True)):
        for jumps in ([], [hearth]):
            for busy in (0, 4):
                lua = replay.runtime(60)
                g = lua.globals()
                r = replay.request((1, x, y, z, 1, tal["x"], tal["y"]))
                r.update(ze=ze, busy=busy, jumps=jumps, run=14, swim=4.72222, to=dict(tal, surfaces=[tal]))
                for temperature in ("cold", "warm"):
                    text, frames, _, _ = g.replay(lua.table_from(r, recursive=True), temperature)
                    assert busy < frames < g.FRAMES, text
                    t = g.TRACES[len(g.TRACES)]
                    a = t.starts[1]
                    assert t.attempts == 1 and a.height == "measured" and a.z == z and a.ze == ze, text
                    assert (a.o is not None) == floor and a.castOnly == (not floor), text
                    if floor:
                        h = lua.eval('''function(x, y, a, p)
                            local T, hold, CS = WC.Travel, {}, 1600 / 3 / 1024
                            while not T.Load(1, x, y, hold) do end
                            local A = hold[4096 + a]
                            return T.Mesh.heightAt(A, p, (y - A.y0) / CS, (x - A.x0) / CS) * .25
                        end''')(x, y, a.a, a.o)
                        assert abs(h - z) <= 1.5, "%s: the start's floor at %.2f, measured %.2f" % (text, h, z)
                    if jumps:
                        assert g.LAST.way.legs[1].kind == "jump" and t.result == "first direction", text
                    elif floor:
                        assert g.LAST.way.legs[1].kind == "walk" and t.result == "first direction", text
                    else:
                        assert t.result == g.WC.Travel.NO_FOOTING and not g.LAST.way, text
    r = replay.request((0, -12400., 160., None, 1, hearth["x"], hearth["y"]))
    r.update(known=[], jumps=[hearth])
    r["to"]["z"] = hearth["z"]
    text, *_ = g.replay(lua.table_from(r, recursive=True), "landing")
    assert g.LAST.way.legs[1].kind == "jump" and g.LAST.way.legs.seconds == 10, text
    lua.execute("""
        local T=WC.Travel
        local j=T.Plan({c=1,x=300,y=-4700},T.Data.nodes[80],nil,{run=7,swim=4.72},{},"Horde")
        while not j.Step(function() return true end) do end
        assert(j.legs.drops==0 and math.abs(j.legs.seconds-246.4125)<.001)
    """)
    print("ok   Cold/warm, busy/measured, cast-only starts, cross-continent landing and drop-free node 80")


def contention():
    import plan_replay as replay

    for fps in (30, 60):
        for tier in (0, 1, 3):
            lua = replay.runtime(fps)
            g = lua.globals()
            g.compete(tier)
            g.FRAMES = 600
            r = replay.request(replay.TRIPS["orgrimmar-thunderbluff"])
            text, frames, _, _ = g.replay(lua.table_from(r, recursive=True), "competing")
            assert g.BUSY and frames < g.FRAMES and g.TRACES[1].share.frames > 0, text
            assert g.TRACES[1].result == "first direction" and g.LAST.way.legs[1].kind == "walk", text
            print("ok   %d Hz tier %d, Orgrimmar to Thunder Bluff in %d frames" % (fps, tier, frames))


def loader():
    import plan_replay as replay

    lua = replay.runtime(60)
    lua.execute("RUNNER = Made[#Made]")
    lua.execute(Path(replay.ADDON, "Harvest_Checklist", "Sources.lua").read_bytes())
    lua.execute("""
        local T=WC.Travel
        local S=HarvestChecklist.Sources
        -- The addon list includes maps enabled only for another character.
        C_AddOns.GetAddOnInfo=function(id) return id,nil,nil,true end
        assert(S.HasGround(1) and not T.Maps[1], "checking an enabled map loaded it")
        local calls,load={},T.Game.LoadAddOn
        T.Game.LoadAddOn=function(id)
            calls[id]=(calls[id] or 0)+1
            return load(id)
        end
        local hold={}
        local function position() return 1707.59,-4295.71,nil,1 end
        -- two readers of the same map, each a job of Background's, served in the same frames
        local done={}
        for i,read in ipairs({T.Footing(hold,nil,position),T.Footing({},nil,position)}) do
            WC.Background(function(stop)
                done[i]=read(function() return debugprofilestop()<stop end)
                return done[i]
            end)
        end
        while RUNNER:IsShown() do RUNNER:OnUpdate(1/60) NEXT_FRAME() end
        assert(done[1] and done[2], "a reader never finished")
        local at=T.Locate(1,1707.59,-4295.71,30.9)
        assert(at and at.p)
        for _,n in pairs(calls) do assert(n==1, "a package loaded again") end
        local A=hold[4096+at.a]
        assert(A.loc and A.stage=="ready")
        A.stage,A.b="fail",nil
        assert(T.Mesh.adt(1,T.Maps[1],at.a,hold,true)=="fail")
        local checks=0
        C_AddOns.IsAddOnLoadable=function(id,character,demandLoaded)
            assert(character==UnitGUID("player") and demandLoaded==true)
            if id=="WowCompanion_Walk9" then return false,"MISSING" end
            if id=="WowCompanion_Walk12" then checks=checks+1 return false,"DISABLED" end
            if id=="WowCompanion_Walk13_1" then return false,"DISABLED" end
            return true
        end
        T.Game.LoadAddOn=function(id) error("tried to load "..id) end
        assert(not S.HasGround(12) and not T.Reach(12,{}), "disabled map offered before the first load")
        assert(not T.WalkMaps(12) and select(2,T.Locate(12,0,0))=="no map" and checks==1)
        assert(select(2,T.Locate(9,0,0))=="no map" and not T.WalkMaps(9))
        T.Maps[13]={partOf=string.rep(string.char(1,0),4096),tiles={}}
        assert(S.HasGround(13) and select(2,T.Locate(13,1,1))=="unreadable")
        assert(T.Load(13,1,1,{}), "disabled tile package still pending")
        T.Game.LoadAddOn=function() return true end
        assert(not T.WalkMaps(10) and select(2,T.Locate(10,0,0))=="unreadable")
        -- The game can still refuse a package after a successful check.
        assert(S.HasGround(11))
        local refused=0
        T.Game.LoadAddOn=function() refused=refused+1 return false,"DISABLED" end
        for i=1,50 do assert(T.WalkMaps(11)==nil, "a refused map answered as loading") end
        assert(refused==1 and select(2,T.Locate(11,0,0))=="no map", "a refused map asked again")
        assert(not T.HasWalkMaps(9) and not T.HasWalkMaps(11) and T.HasWalkMaps(10), "two answers to whether a map is there")
        assert(not S.HasGround(11) and not S.HasGround(12) and S.HasGround(10))
    """)
    print("ok   Shared map loads, disabled and missing maps skipped, corrupt and refused loads distinguished")


def tour_contacts():
    lua, _ = shipped_mesh()
    lua.execute("""
        local p=Player
        p.cont,p.north,p.west=1,1707.59,-4295.71
        local busy=true
        Harvest={Height=function(done)
            if busy then busy=false return false,"busy" end
            done(30.9,.01)
            return true
        end}
        local function yes() return true end
        local work=coroutine.create(function()
            local t,why=WC.Arrow.Trip(yes,yes)
            assert(t and t.start.z==30.9 and t.valid(),why)
            local b={world={c=1,x=1712,y=p.west},z=30.9}
            local outward,problem=t.quote(t.start,b)
            assert(outward and outward.endpoint.dataset==t.start.dataset,problem)
            local back=t.quote(outward.endpoint,{world=t.start,z=30.9})
            assert(back and back.endpoint.p==t.start.p and back.seconds==outward.seconds)
            p.north=p.north+1
            assert(not t.valid())
        end)
        while coroutine.status(work)~="dead" do assert(coroutine.resume(work)) end
    """)


_FAST_CHART = (10, 11, 13, 17, 18, 20, 21, 22, 23, 25, 29, 30, 38, 40, 42, 44,
               48, 53, 55, 56, 58, 61, 69, 70, 72, 75, 76, 77, 79, 80, 559, 3203, 3242)


def narrow_passage_handoff():
    """60 Hz running and mounted steps across narrow passages (halfWidth < 7/60) hand off without blank frames."""
    lua, _ = shipped_mesh()
    lua.execute(r"""
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local T = WC.Travel
        local D = T.Data
        local function tick()
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs()
            ARROW_FRAME:OnUpdate(1/60)
        end
        local function check(idx, rev, speed)
            local link = D.passages[idx]
            local a, b = link.stops[rev and 2 or 1], link.stops[rev and 1 or 2]
            local dx, dy = b.x - a.x, b.y - a.y
            local len = math.sqrt(dx * dx + dy * dy)
            local ux, uy = dx / len, dy / len
            local hold = {}
            while not T.Load(a.c, a.x, a.y, hold) do end
            while not T.Load(b.c, b.x, b.y, hold) do end
            local bat = assert(T.Locate(b.c, b.x, b.y, b.z), "no exit contact for passage " .. idx)
            -- Pick a reachable point on the outgoing surface past the exit lip (beyond link.halfWidth).
            local step = speed / 60
            local gx, gy
            for _, dist in ipairs({ 2.0, 1.0, 0.5, step + 0.05 }) do
                local tx, ty = b.x + ux * dist, b.y + uy * dist
                local open = T.Sight(b.c, bat, b.x, b.y, tx, ty)
                if open then gx, gy = tx, ty break end
            end
            assert(gx, "no reachable outgoing goal for passage " .. idx)
            Maps[3000] = { cont = a.c, north0 = gx, west0 = gy, name = "passage-" .. idx }
            Player.cont, Player.north, Player.west, Player.speed, Player.run = a.c, a.x, a.y, speed, speed
            Harvest = { Height = function(done) done(a.z, .01) return true end }
            PROVIDED.aim(3000, 0, 0, "p" .. idx)
            local aim
            -- (until the plan is drawn, or none can be, or it waits for exact footing: the maps it reads load a part a frame)
            repeat tick() aim = WC.Arrow.Display() until aim and (aim.way and aim.way.legs or aim.none or aim.gapSince)
            assert(aim and aim.way and aim.way.passage and aim.way.passage.to.passage == idx,
                "passage " .. idx .. " did not plan through link" .. (aim and aim.gapSince and ": waits for footing (nowhere)" or ""))
            local origLegs = aim.way.legs
            -- Step along the passage axis at 60 Hz until past b onto the outgoing surface.
            local s = 0
            local handedOff = false
            for f = 1, math.ceil((len + step * 2) / step) + 2 do
                s = s + step
                local nx, ny = a.x + ux * s, a.y + uy * s
                if s > len and not T.Sight(b.c, bat, b.x, b.y, nx, ny) then break end
                Player.north, Player.west = nx, ny
                Harvest.Height = function(done) return false, "busy" end
                ARROW_FRAME:OnUpdate(1/60)
                local cur, mode, angle = WC.Arrow.Display()
                assert(mode == "route" and angle ~= nil,
                    ("passage %d (rev=%s speed=%g) blank frame at s=%.3f (len=%.2f, hw=%.2f): why=%s replan=%s"):format(
                        idx, tostring(rev), speed, s, len, link.halfWidth, tostring(cur and cur.planWhy), tostring(cur and cur.replan ~= nil)))
                assert(cur.way.legs == origLegs,
                    ("passage %d (rev=%s speed=%g) replanned (%s) instead of handing off"):format(idx, tostring(rev), speed, tostring(cur.way.reason)))
                RunJobs()
                if not cur.way.passage then
                    handedOff = true
                    break
                end
            end
            assert(handedOff, ("passage %d (rev=%s speed=%g) never handed off to outgoing walk"):format(idx, tostring(rev), speed))
            PROVIDED.release()
        end
        -- the narrow passages: a tenth of a yard either side of their line or less
        NARROW = 0
        for idx, link in ipairs(D.passages) do
            if link.halfWidth <= .1 then
                NARROW = NARROW + 1
                for _, rev in ipairs({ false, true }) do
                    check(idx, rev, 7)
                    check(idx, rev, 14)
                end
            end
        end
    """)
    print("ok   All %d narrow passages (both directions) hand off cleanly at 60 Hz run & mount" % lua.globals().NARROW)


def _fast_suite():
    loader()
    narrow_passage_handoff()
    tour_contacts()
    # Cenarion Hold to Tal with the recorded flight chart. Feed C also
    # runs every frame order and height state with no flight knowledge.
    moving_cold_start(_FAST_CHART)
    floor_dispatch()
    challenge_costs()
    pending_pairs()
    floor_unknown()
    footing_and_drawn()
    jump_first()
    recovery_and_paint()
    chart_replay()


# Ordered longest-first so parallel workers finish together without tail stragglers.
def target_moves():
    """The thing aimed at moves (the Compendium's guide re-aims when Harvest's record of it in view moves its spot):
    within the current goal's reach nothing is planned; further, the needle is shown every frame, the old way steered,
    until the way to the new place replaces it in one frame."""
    lua, _ = shipped_mesh()
    lua.execute("""
        function WC.Kept() return {} end
        function WC.Module() return {On=function() end} end
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        WC.Problem = error
        local T = WC.Travel
        Maps[1411] = {cont=1, north0=0, west0=0, name="Durotar"}
        ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
        -- on Durotar's coast (test_arrow's walking_cost goal: 330, -4700 at 17 yd), the thing 30 yd north
        Player.cont, Player.north, Player.west, Player.speed = 1, 300, -4700, 0
        Harvest = {Height = function(done) done(17, .01) return true end}
        local function at(n, w) return {npc=3331, radius=4, world={c=1, x=n, y=w}} end
        local function frame() ARROW_FRAME:OnUpdate(1/60) RunJobs() end
        local function shown() return select(3, WC.Arrow.Display()) ~= nil end
        local plans, plan = 0, T.Plan
        function T.Plan(...) plans = plans + 1 return plan(...) end
        assert(PROVIDED.aim(1411, 50, 50, "Kareth", at(330, -4700)) == "accepted")
        for i = 1, 600 do frame() if shown() then break end end
        assert(shown(), "no first way")
        local a = WC.Arrow.Display()
        local first, goal = a.way, a.goal
        -- within its reach (4 yd): taken as it is, nothing planned
        while a.search or a.continue do frame() end
        local before = plans
        assert(PROVIDED.aim(1411, 50, 50, "Kareth", at(332, -4701)) == "accepted")
        for i = 1, 30 do frame() assert(shown(), "blank within reach") end
        assert(plans == before and a.way == first and a.goal == goal, "planned again within reach")
        -- 30 yd on: planned to, the way shown meanwhile
        assert(PROVIDED.aim(1411, 50, 50, "Kareth", at(330, -4730)) == "accepted")
        assert(a.goal ~= goal and a.way == first, "the way shown was dropped")
        local frames = 0
        repeat
            frame()
            frames = frames + 1
            assert(shown(), "the needle blank on frame " .. frames .. " of the plan to where the thing moved")
        until a.way ~= first or frames > 600
        assert(a.way ~= first and plans > before, ("never replaced: %d plans, search %s, continue %s, want %s, none %s, regoal %s, height %s, why %s"):format(
            plans - before, tostring(a.search), tostring(a.continue), tostring(a.want), tostring(a.none), tostring(a.regoal), tostring(a.height), tostring(a.why)))
        local last = a.way.legs[#a.way.legs]
        local e = last.walk and last.walk.endpoint
        assert(e and math.abs(e.x - a.goal.x) < 1e-6 and math.abs(e.y - a.goal.y) < 1e-6, "the new way's end is not the new place")
    """)
    print("ok   A moved target: nothing planned within reach; beyond, the old way shown and steered until the new one replaces it")


_TASKS = (
    ("fast_and_starved", ("barrens",)),
    ("main", None),
    ("fast_and_starved", ("coast",)),
    ("fast_and_starved", ("silithus",)),
    ("walking_cost", None),
    ("contention", None),
    ("stationary", None),
    ("floors", None),
    ("target_moves", None),
    ("_fast_suite", None),
    ("live_points", None),
    ("corners_cut", ("gadgetzan",)),
    ("corners_cut", ("silithus",)),
)


def _run_task(task):
    name, arg = task
    fn = globals()[name]
    if arg is None:
        fn()
    else:
        fn(arg)
    return task


if __name__ == "__main__":
    workers = guard.workers(4)
    if workers <= 1:
        for task in _TASKS:
            _run_task(task)
    else:
        with multiprocessing.Pool(min(workers, len(_TASKS))) as pool:
            for _ in pool.imap_unordered(_run_task, _TASKS, chunksize=1):
                pass
