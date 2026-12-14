"""Exercise the actual HUD each frame. Optional argument: archived fieldlaps/.../poses.csv.

The recording contains sampled bearings, not intermediate frames or altitude. Replay
each recorded target as a held input and interpolate player facing on its shortest arc.
This tests presentation, not whether a different solver would find more directions.
"""
import csv
import math
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
import harness_arrow as ar
import luagame

L=luagame.runtime()
ar.game(L)
L.execute(Path(ar.ARROW).read_bytes())
L.execute("""
Player.speed=7
Maps[3000]={name="lab",cont=1,north0=100,west0=200}
WC.Has=function() return false end
ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
local socket=Made[#Made-1]
local function state()
 for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then return v end end
end
-- the walking mesh's stand-in: one place everywhere; the corridor's point the one draw() gives the walk
local here={c=1,a=0,p=0}
local function footing() return function() return true end end
LAB_TRAVEL={Footing=footing,Locate=function() if FLOORS then return nil,'floors' end return here end,
 Steer=function(walk) if walk.tx then return walk.tx,walk.ty,20,false,1,1 end end,
 Load=function() return true end,Hold=function() return true end,
 -- (a way lost is planned again: a plan that never answers, so the way is held as the test looks)
 Data={nodes={}},Plan=function() return {Step=function() return false end} end}
WC.Travel=LAB_TRAVEL
function trip()
 PROVIDED.aim(3000,0,0,'lap')
 assert(not socket:IsShown() and not select(3,WC.Arrow.Display()))
 state().way={k=1,walks=1,legs={},path={{x=0,y=0}},rest={0},water={0},c=1,walk={}}
 state().hadWalk=true
-- (a way of the test's own, nothing wanted of the planner, its speeds the plan's: nothing plans)
 local a=state();a.want,a.run,a.swim=nil,7,4.72
end
-- a frame with the corridor's point at bearing b (nil: none in sight), the player facing f: a way shown, the needle
-- never the planning circle (the socket) over it, and pointing wherever the way has been steered
function draw(b,f,dt)
 local w=state().way
 w.walk={tx=b and math.cos(b)*20,ty=b and math.sin(b)*20}
 Player.facing=f;ARROW_FRAME:OnUpdate(dt)
 local _,m,a=WC.Arrow.Display()
 assert(m=='route' and not socket:IsShown() and (a~=nil or b==nil and not w.hx))
 return a
end
-- a frame with no floor to stand the player on: at rest under "Need your floor", the socket shown
function floors(f,dt)
 FLOORS=true;Player.facing=f;ARROW_FRAME:OnUpdate(dt);FLOORS=nil
 local _,m,a=WC.Arrow.Display()
 assert(m=='route' and socket:IsShown() and a==nil)
end
function replan()
 state().way=nil; ARROW_FRAME:OnUpdate(1/60)
 assert(not socket:IsShown() and select(3,WC.Arrow.Display())~=nil and WC.Arrow.At()==nil)
end
""")
wrap=lambda x: math.remainder(x,2*math.pi)
trip,draw=L.globals().trip,L.globals().draw
for hz in (30,60,144):
    trip();dt=1/hz
    assert abs(draw(0,0,dt))<1e-10
    prev_err=math.pi
    for i in range(1,hz//2+1):
        face=2.1 if i>2 else 0
        got=wrap(draw(math.pi,face,dt)+face)
        err=abs(wrap(math.pi-got))
        assert err<=prev_err+1e-9
        prev_err=err
    assert prev_err<1e-3
    # none in sight: the needle on the way's last point (bearing pi), the player turned to 1
    assert abs(wrap(draw(None,1,dt)-(math.pi-1)))<1e-3
    # no floor: at rest, and a fix after it shown at once
    L.globals().floors(1,dt)
    assert abs(draw(.7,1,dt)+.3)<1e-10
    assert abs(draw(.7,-2,dt)-2.7)<1e-10
    trip();draw(math.radians(179),0,dt)
    got=wrap(draw(math.radians(-179),0,dt))
    assert abs(wrap(math.radians(-179)-got))<math.radians(2)
    L.globals().replan()
print("PASS: shortest arc, half-turn <=0.5s, immediate facing, the way's last point held while none is in sight, no stale hand across floor loss/replan/re-aim.")
L.execute("""
trip()
local a;for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then a=v;break end end
a.want=nil;a.run=7;a.swim=4.72
local tries,finish=0,nil
WC.Travel={Footing=LAB_TRAVEL.Footing,Data={nodes={}},Locate=function(c,x,y,z) if z then return {c=c,a=0,p=0} end return nil,'floors' end,Steer=function(_,_,x,y) return x+10,y,10,false,1,1 end}
Harvest={Height=function(cb)
 tries=tries+1
 if tries==1 then return false,'busy' end
 assert(not finish,'second height probe started');finish=cb;return true
end}
for i=1,6 do ARROW_FRAME:OnUpdate(1/60) end
assert(tries==2 and finish and a.why=='floors')
finish(30)
ARROW_FRAME:OnUpdate(1/60)
assert(a.at and a.at.p==0 and not a.why and tries==2)
WC.Travel=nil;Harvest=nil;PROVIDED.release()
""")
print("PASS: a busy height reader accepted one retry, no duplicate in-flight probe; ordinal zero recovered.")

L.execute("""
-- 1. Interrupted height probe (cb(nil)) clears floorQuery and recovers after short backoff
trip()
local a;for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then a=v;break end end
a.want=nil;a.run=7;a.swim=4.72
local calls,cb=0,nil
WC.Travel={Footing=LAB_TRAVEL.Footing,Data={nodes={}},Locate=function(c,x,y,z) if z then return {c=c,a=0,p=0} end return nil,'floors' end,Steer=function(_,_,x,y) return x+10,y,10,false,1,1 end}
Harvest={Height=function(fn) calls=calls+1; cb=fn; return true end}
ARROW_FRAME:OnUpdate(1/60)
assert(calls==1 and cb and a.why=='floors')
cb(nil) -- interrupted by combat / tracking change
for i=1,20 do ARROW_FRAME:OnUpdate(1/60) end
assert(calls==2 and cb,'cb(nil) wedged resolveFloor permanently')
cb(25)
ARROW_FRAME:OnUpdate(1/60)
assert(a.at and a.at.p==0 and not a.why)
PROVIDED.release()

-- 2. Transient non-busy rejection ("tracked.Corpse") does not wedge resolveFloor permanently
trip()
for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then a=v;break end end
a.want=nil;a.run=7;a.swim=4.72
local corpse=true; calls,cb=0,nil
Harvest={Height=function(fn)
 calls=calls+1
 if corpse then return false,'tracked.Corpse' end
 cb=fn; return true
end}
ARROW_FRAME:OnUpdate(1/60)
assert(calls==1 and a.why=='floors')
corpse=false
for i=1,20 do ARROW_FRAME:OnUpdate(1/60) end
assert(calls==2 and cb,'tracked.Corpse wedged resolveFloor permanently')
cb(25)
ARROW_FRAME:OnUpdate(1/60)
assert(a.at and a.at.p==0 and not a.why)
PROVIDED.release()

-- 3. Initial plan() retries instead of calling go(nil) when Harvest.Height is busy on ambiguous sample
local planned=0
WC.Travel={Footing=LAB_TRAVEL.Footing,Data={nodes={}},
 Locate=function(c,x,y,z) if z then return {c=c,a=0,p=0} end return nil,'floors' end,
 Plan=function(from) planned=planned+1; assert(from.z==25,'planned blindly with nil height while busy'); return {Step=function() return true end} end}
local busy=true; calls=0
Harvest={Height=function(fn)
 calls=calls+1
 if busy then return false,'busy' end
 fn(25); return true
end}
PROVIDED.aim(3000,0,0,'ambig')
ARROW_FRAME:OnUpdate(1/60); RunJobs()
assert(planned==0 and calls==1,'busy height on ambiguous initial plan fell back to go(nil)')
busy=false
ARROW_FRAME:OnUpdate(1/60); RunJobs()
assert(planned==1 and calls==2)
WC.Travel=nil;Harvest=nil;PROVIDED.release()
""")
print("PASS: resolveFloor recovers from cb(nil) and tracked.Corpse; initial plan retries busy height on ambiguous sample.")

L.execute("""
-- 4. Minimap/map route invariants: stays visible during replan, stays attached (from=true), advances & paints in combat
-- (its paint a job of the arrow's, which runs in fights)
local lastLines, clears = nil, 0
local origHas, origUse = WC.Has, WC.Use
WC.Has = function(cap, fn) if cap == 'pins' and fn == 'route' then return true end return origHas(cap, fn) end
WC.Use = function(cap)
 if cap == 'pins' then
  return { route = function(lines)
   if lines == nil then clears = clears + 1 else lastLines = lines end
  end }
 end
 return origUse(cap)
end
Fight = true
-- the walking mesh's stand-in: one place everywhere; the corridor's next point the path's first a yard ahead
local here = { c = 1, a = 0, p = 0 }
WC.Travel = {
 Footing=LAB_TRAVEL.Footing, Data={nodes={}},
 Locate = function() return here end,
 Load = function() return true end, Hold = function() return true end,
 Steer = function(walk, at, x, y)
  for i = 2, #walk.path do
   local p = walk.path[i]
   if p.x > x + 1 then return p.x, p.y, math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2), false, i, i end
  end
 end,
}
Player.north, Player.west, Player.cont = 0, 0, 1
PROVIDED.aim(3000, 100, 0, 'combat-route')
local a; for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i); if k=='aim' then a=v; break end end
local path = { {x=0,y=0}, {x=20,y=0}, {x=60,y=0}, {x=100,y=0} }
a.way = { c = 1, k = 1, walks = 1, hx = 20, hy = 0, left = 80, path = path, walk = { path = path },
 rest = { 100, 80, 40, 0 }, water = { 0, 0, 0, 0 }, legs = { { kind='walk', to={c=1,x=100,y=0} } } }
a.hadWalk, a.want, a.run, a.swim = true, nil, 7, 4.72
-- Move to first waypoint during combat: k must advance and the route paint with from=true
Player.north, Player.west = 18, 0
ARROW_FRAME:OnUpdate(1/60)
RunJobs()
assert(a.way.k == 2, 'combat did not advance way.k past passed waypoint: ' .. tostring(a.way.k))
assert(lastLines and lastLines[1] and lastLines[1].from == true, 'minimap route not painted/attached in combat')
assert(lastLines[1].pts[2] and lastLines[1].pts[2].x == 60, 'minimap route did not advance to next waypoint in combat')
-- Replan must not clear the minimap route
local clearsBefore = clears
a.way = nil
ARROW_FRAME:OnUpdate(1/60)
assert(clears == clearsBefore, 'replan cleared minimap route')
-- Explicit release DOES clear the minimap route
PROVIDED.release()
assert(clears == clearsBefore + 1, 'release did not clear minimap route')
WC.Has, WC.Use, WC.Travel, Fight = origHas, origUse, nil, false
""")
# a way shown with no direction from where the player stands: its own words (its yards, here none), in a fight and out,
# never "Finding direction..." over it (planned again every frame, it flashed so: Silithus, 2026-12-10)
said = L.execute("""
local words
for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
LOAD_TRAVEL = LOAD_TRAVEL or function() end
local out = {}
for _, fight in ipairs({ true, false }) do
	Fight = fight
	trip()
	draw(nil, 0, 1/60)
	out[#out + 1] = words:GetText()
	PROVIDED.release()
end
Fight = false
return table.concat(out, " | ")
""")
assert said == "0 yd | 0 yd", said
print("PASS: minimap route stays visible during replan, stays attached (from=true), and advances/paints in combat; no direction yet keeps the way's words.")

# A replan, every frame of it (the player, 2026-12-10: "no planning text appears now, the arrow still becomes the
# planning circle in those same places"): the way steered, then none of it in sight from where the player stands
# (planned again, the plan answering 20 slices later), then the new way. Every frame the way is shown, its words are
# its yards and its needle points at a point of it (the one it steered to last, held while none is in sight), never
# the socket; the new way's needle at its own point from the frame it is shown.
looks = L.execute("""
local words
for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
local function aimOf() for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then return v end end end
local socket
for _, m in ipairs(Made) do if rawget(m, "texture") == [[Interface\\Buttons\\UI-RadioButton]] then socket = m end end
Player.north, Player.west, Player.facing, Player.speed = 0, 0, 0, 7
local T = LAB_TRAVEL
WC.Travel = T
T.Data = { nodes = {} }
local plans = 0
function T.Plan()
	plans = plans + 1
	local job, n = {}, 0
	function job.Step()
		n = n + 1
		if n < 20 then return false end
		local path = { { x = 0, y = 0 }, { x = -5, y = 15 } }
		job.legs = { { kind = "walk", path = path, walk = { tx = -5, ty = 15 }, to = { c = 1, x = -5, y = 15 } } }
		return true
	end
	return job
end
trip()
local a = aimOf()
a.want, a.run, a.swim = nil, 7, 4.72
local old = a.way
old.walk = { tx = 20, ty = 0 }
local held, shownNew, frames = 0, nil, {}
for f = 1, 60 do
	if f == 10 then old.walk.tx = nil end -- none of the way in sight from here on
	Player.north = Player.north + 0.1 -- (running on: each frame a new place)
	ARROW_FRAME:OnUpdate(1/60)
	local _, mode, angle = WC.Arrow.Display()
	local o = select(5, WC.Arrow.Observation())
	local w = a.way -- (the way the frame drew)
	-- then each job one slice (the plan's search a step a slice)
	local queued = Jobs
	Jobs = {}
	for _, j in ipairs(queued) do if not j(math.huge) then Jobs[#Jobs + 1] = j end end
	assert(mode == "route" and w, "frame " .. f .. ": no way shown (" .. tostring(mode) .. ")")
	assert(not socket:IsShown(), "frame " .. f .. ": the planning circle over the way")
	assert(angle ~= nil, "frame " .. f .. ": no needle over the way")
	assert(o[23] == w.hx and o[24] == w.hy, "frame " .. f .. ": the needle at a point not the way's")
	assert(words:GetText():match("^%d+ yd"), "frame " .. f .. ": words " .. tostring(words:GetText()))
	if w == old and f >= 10 then held = held + 1 end
	if w ~= old and not shownNew then shownNew = f end
end
assert(plans == 1 and shownNew and held >= 10, ("plans %d, new way at frame %s, held %d"):format(plans, tostring(shownNew), held))
PROVIDED.release()
WC.Travel = LAB_TRAVEL
return ("%d frames held, the new way from frame %d"):format(held, shownNew)
""")
print("PASS: a replan, every frame: the way's words and its needle at its point, never the planning circle (%s)." % looks)

if len(sys.argv)>1:
    with open(sys.argv[1],newline="",encoding="utf-8") as f: rows=list(csv.DictReader(f))
    for hz in (30,60,144):
        prev=None; old=[];new=[];gaps=0
        for r in rows:
            leg,t,f=int(r['leg']),float(r['seconds']),float(r['facing'])
            a=float(r['companion_angle']) if r['companion_state']=='route' and r['companion_angle']!='-' else None
            if r['companion_state']=='route' and a is None:gaps+=1
            moving=float(r['speed'])>0 and r['polestar_state']=='travel' and r['polestar_angle']!='-'
            if prev is None or leg!=prev[0]:trip();prev=None
            span=t-prev[1] if prev else 1/hz
            count=max(1,round(span*hz))
            face0=prev[2] if prev else f
            for j in range(1,count+1):
                h=draw(None if a is None else a+f,face0+wrap(f-face0)*j/count,span/count)
            if prev and moving and prev[5] and a is not None and prev[3] is not None and span<=.16 and abs(wrap(f-prev[2]))<=math.radians(10):
                old.append(abs(math.degrees(wrap(a-prev[3]))))
                new.append(abs(math.degrees(wrap(h-prev[4]))))
            prev=(leg,t,f,a,h,moving)
        print(f"{hz} Hz, {len(old)} matched intervals, >90 deg: {sum(i>90 for i in old)} -> {sum(i>90 for i in new)}; max {max(old):.1f} -> {max(new):.1f} deg; {gaps} absent sampled inputs left non-directional.")
