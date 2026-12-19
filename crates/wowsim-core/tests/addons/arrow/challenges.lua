local T, P = WC.Travel, Player
WowCompanionNavKnown, WALK_MODE = {}, "corner"
Maps[3000].north0, Maps[3000].west0 = 100, 0
P.north, P.west, P.speed, P.run = 0, 0, 7, 7
AIMX, AIMY = 100, 0
local function settle()
    local prev
    for _ = 1, 60 do
        RunJobs(3)
        ARROW_FRAME:OnUpdate(1/60)
        if #Jobs == 0 then
            local _, x, y = WC.Arrow.At()
            local r = ROUTES[#ROUTES]
            local n = r and r.lines and #r.lines or 0
            local texts = {}
            for _, w in ipairs(Made) do
                if w.kind == "FontString" then texts[#texts + 1] = tostring(rawget(w, "text")) end
            end
            local sig = table.concat({ tostring(x), tostring(y), n, table.concat(texts, "|"), #TRACES }, ":")
            if sig == prev then return end
            prev = sig
        else
            prev = nil
        end
    end
    error("challenges did not settle within 60 frames")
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
settle()
assert(point(10))
local function paints() local n=0 for _,r in ipairs(ROUTES) do if r.lines then n=n+1 end end return n end
-- (the line drawn now: its head, the needle's point)
local function drawnAt(y) local r = ROUTES[#ROUTES] return r.lines and r.lines[1].pts[1].x == 50 and r.lines[1].pts[1].y == y end
local draws = paints()
corner(-10)
P.north, P.run = 1,8
settle()
assert(point(10) and paints() == draws, "an equal alternate replaced the shown way")
corner(-11)
P.north, P.run = 2,9
settle()
assert(point(10) and paints() == draws, "a slower alternate replaced the shown way")
LOST, P.north = true, 3
settle()
assert(point(-11) and paints() > draws and drawnAt(-11), "a lost way kept out a slower replacement")
draws = paints()
LOST, P.north, P.run = false, 4,10
corner(1)
settle()
assert(point(1) and paints() > draws and drawnAt(1), "a visible incumbent kept out a real shortcut")

WALK_MODE, STEER_FN = "straight", nil
-- a boat priced by T.TransportEstimate: 100 yd a way at its 30 yd/s, no waits, so half its loop's 6.7 s to come
-- and 3.3 s aboard; faster than a walk at 7 or 14 yd/s, slower than one at 20
T.Data.transports = { [1] = { stops = {{ c=1, x=0, y=0, wait=0, nextYards=100 }, { c=1, x=100, y=0, wait=0, nextYards=100 }} } }
T.Data.transports[1].docks, T.Data.transports[1].side = T.Data.transports[1].stops, "test"
P.north, P.west, P.run = 0, 0, 7
PROVIDED.aim(3000, 0, 0, "dock")
settle()
assert(ROUTES[#ROUTES].lines[2].kind == "ride", "a faster boat not taken")
P.run = 14
settle()
assert(ROUTES[#ROUTES].lines[2].kind == "ride", "mounting left a boat still the faster")
P.run = 20
settle()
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
settle()
local trace=TRACES[#TRACES]
assert(trace.result=="first direction" and trace.destination=="across" and trace.seconds>=4.3 and trace.seconds<=GetTimePreciseSec()-requested)
local total=0; for _,v in pairs(trace.wall) do total=total+v end
assert(math.abs(total-trace.seconds)<1e-6 and trace.frames>0 and trace.slices.search>0 and trace.attempts==1 and trace.maxGap>=4.3-1e-9)
local legs = WC.Arrow.Display().way.legs
assert(#legs == 3 and legs[1].kind == "walk" and legs[1].to.c == 1 and legs[2].kind == "ride"
    and legs[2].to.c == 0 and legs[3].kind == "walk" and legs[3].to.c == 0)
assert(legs[2].seconds == T.TransportEstimate(1, 1, 2), "a ride's seconds not its price")
assert(words("0 yd, wait; board boat to There"))
ARROW_FRAME:OnEvent("LOADING_SCREEN_ENABLED"); settle()
assert(words("If aboard, leave when docked at There"))
ARROW_FRAME:OnEvent("LOADING_SCREEN_DISABLED")
P.cont,P.north=0,100; settle()
assert(words("0 yd"),"actual arrival replans from this shore")
tr.side="ineligible"
P.cont,P.north=1,0
PROVIDED.aim(3001,0,0,"across"); settle()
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
settle()
assert(words("100 yd"),"closer endpoint discarded by early bearing")
T.Plan=plan
PROVIDED.release()
