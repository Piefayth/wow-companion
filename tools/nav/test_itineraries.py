"""Compare sliced and unsliced itineraries with independent, fully priced Dijkstra.
Run: python -I tools/guard.py tools/nav/test_itineraries.py
"""
import collections
import heapq
from pathlib import Path
import random
import sys

sys.path.insert(0, str(Path("tools").resolve()))
import luagame

lua = luagame.runtime()
lua.execute("WC={Travel={Data={entrances={}}}}")
lua.execute(Path("addon/WowCompanion_Travel/Plan.lua").read_text("utf8"))
lua.execute("""
local T=WC.Travel
local D=T.Data
local function at(x) return {c=1,x=x,y=0,wait=2} end
D.nodes={[8]=at(6),[9]=at(49)}
D.transfers={[1]={kind="lift",stops={at(10),at(44)},seconds=5}}
D.passages={{stops={at(50),at(55)}}}
D.transports={[2]={side='Both',docks={at(4),at(52)},stops={at(4),at(52)}}}
T.TransportEstimate=function() return ride end
T.FlightsFrom=function(i) return i==8 and {[9]={seconds=fly,hops={9}}} or {} end
T.Approach=function(ps)return function()return true,ps[2] end end
T.Walk=function(a,b)
 local job={}
 local tick=0
 job.Step=function()
    tick=tick+1
    if tick==1 then return false end
    job.seconds=W[a.x][b.x]
    return true
 end
 return job
end
function run(ready,stride)
    local js
    if ready>=0 then local j=at(58);j.ready=ready;j.cast=3;js={j} end
    local plan=T.Plan(at(0),at(60),function()return true end,{run=1,swim=1},{},'Horde',js)
    local it=0
    repeat
        local done=plan.Step(function() it=it+1;return it%stride~=0 end)
        assert(it<100000)
    until done
    local l=plan.legs
    if not l then return -1,-1,false end
    local sum=0
    for _,leg in ipairs(l) do sum=sum+(leg.seconds or 0) end
    assert(sum==l.seconds,"legs' seconds not the way's")
    return l.seconds,l.rival or -1,l[1].kind=='jump'
end
""")


def oracle(ready, fly, ride_seconds, walks):
    # Dijkstra on the fully priced graph
    queue = [(0, 0, False)]
    visited = set()
    while queue:
        t, u, foot = heapq.heappop(queue)
        if (u, foot) in visited:
            continue
        visited.add((u, foot))
        if u == 60:
            yield t
            continue

        def ride(v, seconds):
            heapq.heappush(queue, (t + seconds, v, False))

        if u == 0 and ready >= 0:
            ride(58, ready + 3)
        if u in (4, 52):
            ride(56 - u, ride_seconds)
        if u in (10, 44):
            ride(54 - u, 5)
        if u in (50, 55):
            ride(105 - u, 5)
        if u == 6:
            ride(49, fly)
        if not foot:
            for v, seconds in walks[u].items():
                if v != 58:
                    heapq.heappush(queue, (t + seconds, v, True))


def check():
    rng = random.Random(731)
    nodes = [0, 60, 6, 49, 10, 44, 50, 55, 4, 52, 58]
    g = lua.globals()
    stats = collections.Counter()
    for i in range(1200):
        g.fly = fly = rng.randint(6, 85)
        g.ride = ride = rng.randint(6, 60)
        ready = rng.choice([-1, 0, 6, 55])
        walks = {a: {b: abs(b-a) + rng.randint(0, 26) for b in nodes if b != a and rng.random() < .55}
                 for a in nodes}
        g.W = lua.table_from(walks, recursive=True)
        sliced = g.run(ready, 2)
        assert sliced == g.run(ready, 1000000)
        t, rival, jump = sliced
        opt = list(oracle(ready, fly, ride, walks))
        assert t == min(opt, default=-1), (i, sliced, opt)
        if jump:
            assert rival == min(oracle(-1, fly, ride, walks), default=-1)
        else:
            assert rival == -1
        stats["jump" if jump else "no path" if t < 0 else "ordinary"] += 1
        stats["no jumps supplied"] += int(ready == -1)
    print(stats)


if __name__ == "__main__":
    check()
