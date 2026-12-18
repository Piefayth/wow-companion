WALK = 7
DETOUR, NOWAY, walked = false, false, 0
function detour(a, b) return 1 + math.abs(math.sin(a.x * 12.9898 + a.y * 78.233 + b.x * 3.17 + b.y * 0.71)) end
WALKS = {}
function walkFn(from, to, speeds)
    walked = walked + 1
    WALKS[#WALKS + 1] = from.x .. "," .. from.y .. ">" .. to.x .. "," .. to.y
    local job = { calls = 0 }
    function job.Step()
        -- a walk takes two steps, the first giving the slice up, so the planner resumes it
        job.calls = job.calls + 1
        if job.calls == 1 then return false end
        if not NOWAY and to.c == from.c then
            job.seconds = math.sqrt((to.x - from.x) ^ 2 + (to.y - from.y) ^ 2) / speeds.run * (DETOUR and detour(from, to) or 1)
            job.path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
        end
        return true
    end
    return job
end
WC.Travel.Worked = function() end
WC.Travel.Approach = function(p) return function() return true,p[2] end end
WC.Travel.Walk = walkFn
function run(job, every)
    local n = 0
    while not job.Step(function() n = n + 1 return not every or n % every ~= 0 end) do end
    return job.legs
end
function place(c, x, y) return { c = c, x = x, y = y } end

local T=WC.Travel
local D=T.Data
local speed={run=WALK,swim=WALK}
local function plan(a,b,known,every,kept)
    return run(T.Plan(a,b,known,speed,kept,"test"),every)
end
local function none() return false end
NOWAY=true
assert(not plan(D.nodes[23],D.nodes[22],function(n) return n==22 or n==23 end))
NOWAY,DETOUR=false,true
local function ends(legs)
    local result,t={},0
    for i,l in ipairs(legs) do
        local next=t+(l.seconds or 0)
        assert(next>=t)
        result[i],t=next,next
    end
    return result
end
local function same(a,b)
    assert(#a==#b)
    for i,v in ipairs(a) do assert(v==b[i]) end
end
function check(a,b,known,a2)
    local before=walked
    local legs=assert(plan(a,b,known))
    local count=walked-before
    local times=ends(legs)
    local last=legs[#legs].to
    assert(last.x==b.x and last.y==b.y)
    for i,l in ipairs(legs) do
        local start=i==1 and a or legs[i-1].to
        if l.kind=="walk" then
            local p=l.path
            assert(p[1].x==start.x and p[1].y==start.y and p[#p].x==l.to.x and p[#p].y==l.to.y)
        elseif l.kind=="flight" then
            assert(i==1 or legs[i-1].kind~="flight")
            same(T.FlightsFrom(start.node,known)[l.node].hops,l.hops)
        end
    end
    if a2 then
        same(ends(plan(a,b,known,2)),times)
        local kept,n={},0
        T.Plan(a,b,known,speed,kept).Step(function() n=n+1 return n<40 end)
        WALKS={}
        same(ends(plan(a,b,known,nil,kept)),times)
        local first={}
        for _,w in ipairs(WALKS) do first[w]=true end
        WALKS={}
        local second=ends(plan(a2,b,known,nil,kept))
        local prefix=a2.x..","..a2.y..">"
        for _,w in ipairs(WALKS) do assert(not first[w] or w:sub(1,#prefix)==prefix,w) end
        same(second,ends(plan(a2,b,known)))
    end
    return times[#times],count
end

function controls()
    DETOUR=false
    local tr=D.transports[303]
    local side,docks,s=tr.side,tr.docks,tr.stops
    tr.docks=s
    assert(#s==3 and s[1].c==s[2].c and s[2].c==s[3].c)
    local function copy(p) return place(p.c,p.x,p.y) end
    local function eq(p,q) return p.x==q.x and p.y==q.y end
    local first=plan(copy(s[1]),copy(s[2]),none)
    assert(#first==1 and first[1].kind=="walk")
    tr.side="test"
    for _,a in ipairs(s) do for _,b in ipairs(s) do
        if not eq(a,b) then
            local ride=math.huge
            for p,x in ipairs(s) do for q,y in ipairs(s) do
                if eq(x,a) and eq(y,b) then ride=math.min(ride,T.TransportEstimate(303,p,q)) end
            end end
            local walk=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)/WALK
            local legs=plan(copy(a),copy(b),none)
            assert(math.abs(ends(legs)[#legs]-math.min(walk,ride))<1e-6)
            local rode=false
            for _,l in ipairs(legs) do if l.kind=="ride" then rode=true end end
            assert(rode==(ride<walk))
        end
    end end
    tr.side,tr.docks=side,docks
    local mid,e=next(D.entrances)
    local inside=place(mid,10,10)
    local legs=plan(place(e.c,e.x+300,e.y),inside,none)
    assert(#legs==2 and legs[1].kind=="walk" and legs[2].kind=="enter")
    assert(eq(legs[1].to,e) and math.abs(legs[1].seconds-300/WALK)<1e-6)
    legs=plan(inside,place(mid,10,80),none)
    assert(#legs==1 and legs[1].kind=="walk" and math.abs(legs[1].seconds-10)<1e-6)
    local savedNodes, savedFlights = WC.Travel.Data.nodes, WC.Travel.Data.flights
    local picks = {}
    for _, order in ipairs({ { 10, 20, 30, 40 }, { 40, 30, 20, 10 } }) do
        local nd = {}
        -- force different hash layouts with distinct dummy keys
        for k = 1, (order[1] == 10 and 1 or 50) do nd[1000 + k] = { c = 9, x = 0, y = 0, side = "B", name = "d" } end
        for _, id in ipairs(order) do
            if id == 10 then nd[id] = { c = 5, x = 0, y = 0, side = "B", name = "A" }
            elseif id == 20 then nd[id] = { c = 5, x = 100, y = 100, side = "B", name = "B1" }
            elseif id == 30 then nd[id] = { c = 5, x = 100, y = -100, side = "B", name = "B2" }
            else nd[id] = { c = 5, x = 200, y = 0, side = "B", name = "C" } end
        end
        WC.Travel.Data.nodes = nd
        WC.Travel.Data.flights = {
            [10] = { [20] = { seconds = 5, yards = 100 }, [30] = { seconds = 5, yards = 100 } },
            [20] = { [40] = { seconds = 5, yards = 100 } },
            [30] = { [40] = { seconds = 5, yards = 100 } },
        }
        local job = WC.Travel.Plan(place(5, 0, 0), place(5, 200, 0), function(n) return n <= 40 end, { run = WALK, swim = WALK })
        local legs = run(job)
        picks[#picks + 1] = legs and legs[2] and legs[2].hops and legs[2].hops[1] or -1
    end
    WC.Travel.Data.nodes, WC.Travel.Data.flights = savedNodes, savedFlights
    assert(picks[1]==20 and picks[2]==20)

    do
        local kept = {}
        local a,b = place(1,0,0),place(1,100,0)
        run(T.Plan(a,b,none,{run=7,swim=4.72},kept,"test"))
        local first=kept.walks
        run(T.Plan(a,b,none,{run=11.2,swim=4.72},kept,"test"))
        assert(first and kept.walks and first~=kept.walks)
        for k in pairs(kept) do assert(k=="approach" or k=="speed" or k=="walks") end
    end
    for _,sample in ipairs({
        {536,55,23,44,53},{726,69,48,25,30,40},{700,69,48,25,42},
        {612,69,48,25,55},{465,80,25,44,53},
    }) do
        local elapsed,from=table.remove(sample,1),table.remove(sample,1)
        assert(T.FlightSeconds(from,sample)==elapsed)
    end
    DETOUR,NOWAY=false,false
    local a=place(1,20,0)
    local b,c=place(1,21,0),place(1,19,0)
    b.z,c.z=1,1
    local function pick(x,y)
        return run(T.Plan(a,{c=1,surfaces={x,y}},nil,{run=7,swim=4.72},{},"test"),7)
    end
    assert(pick(b,c).surface==pick(c,b).surface)
    T.Walk=function(from,to,speeds)
        local w=walkFn(from,to,speeds)
        w.drops=to.x==21 and 1 or 0
        return w
    end
    c.x=32
    assert(pick(b,c).surface==c and pick(c,b).surface==c)
    assert(pick(b,b).drops==1)
end
