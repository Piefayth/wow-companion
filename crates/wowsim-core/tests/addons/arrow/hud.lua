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
-- Only a current direction can drive the hand on the ground.
function draw(b,f,dt)
 local w=state().way
 w.walk={tx=b and math.cos(b)*20,ty=b and math.sin(b)*20}
 Player.facing=f;ARROW_FRAME:OnUpdate(dt)
 local _,m,a=WC.Arrow.Display()
 assert(m=='route' and (a~=nil)==(b~=nil))
 if b then assert(not socket:IsShown()) else assert(not WC.Arrow.At()) end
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
 assert(socket:IsShown() and select(3,WC.Arrow.Display())==nil and WC.Arrow.At()==nil)
end

local function wrap(a) return (a+math.pi)%(2*math.pi)-math.pi end
for _,hz in ipairs({30,60,144}) do
    trip()
    local dt=1/hz
    assert(math.abs(draw(0,0,dt))<1e-10)
    local previous=math.pi
    for i=1,hz/2 do
        local face=i>2 and 2.1 or 0
        local error=math.abs(wrap(math.pi-draw(math.pi,face,dt)-face))
        assert(error<=previous+1e-9)
        previous=error
    end
    assert(previous<1e-3 and draw(nil,1,dt)==nil)
    floors(1,dt)
    assert(math.abs(draw(.7,1,dt)+.3)<1e-10)
    assert(math.abs(draw(.7,-2,dt)-2.7)<1e-10)
    trip()
    draw(math.rad(179),0,dt)
    assert(math.abs(wrap(math.rad(-179)-draw(math.rad(-179),0,dt)))<math.rad(2))
    replan()
end

do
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
local prev, settled
for _ = 1, 60 do
 ARROW_FRAME:OnUpdate(1/60)
 if not a.floorWait then
  local sig = table.concat({ tries, tostring(finish~=nil), tostring(a.why), tostring(a.floorQuery~=nil) }, ":")
  if sig == prev then settled = true break end
  prev = sig
 else prev = nil end
end
assert(settled, "busy height retry did not settle")
assert(tries==2 and finish and a.why=='floors')
finish(30)
ARROW_FRAME:OnUpdate(1/60)
assert(a.at and a.at.p==0 and not a.why and tries==2)
WC.Travel=nil;Harvest=nil;PROVIDED.release()
end

do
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
local prev, settled
for _ = 1, 120 do
 ARROW_FRAME:OnUpdate(1/60)
 if not a.floorWait then
  local sig = table.concat({ calls, tostring(cb~=nil), tostring(a.why), tostring(a.floorQuery~=nil) }, ":")
  if sig == prev then settled = true break end
  prev = sig
 else prev = nil end
end
assert(settled, "cb(nil) retry did not settle")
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
local prev, settled
for _ = 1, 120 do
 ARROW_FRAME:OnUpdate(1/60)
 if not a.floorWait then
  local sig = table.concat({ calls, tostring(cb~=nil), tostring(a.why), tostring(a.floorQuery~=nil) }, ":")
  if sig == prev then settled = true break end
  prev = sig
 else prev = nil end
end
assert(settled, "tracked.Corpse retry did not settle")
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
end

do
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
end

do
local words
for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
LOAD_TRAVEL = LOAD_TRAVEL or function() end
local out = {}
for _, fight in ipairs({ true, false }) do
	Fight = fight
	trip()
	WC.Travel=LAB_TRAVEL
	draw(nil, 0, 1/60)
	out[#out + 1] = words:GetText()
	PROVIDED.release()
end
Fight = false
assert(table.concat(out, " | ")=="Finding direction... | Finding direction...")
end

do
local words
for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m end end
local function aimOf() for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=='aim' then return v end end end
local socket
for _, m in ipairs(Made) do if rawget(m, "texture") == [[Interface\Buttons\UI-RadioButton]] then socket = m end end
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
local waiting, shownNew = 0, nil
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
	for _, j in ipairs(queued) do if not Serve(j, math.huge) then Jobs[#Jobs + 1] = j end end
	assert(mode == "route" and w, "frame " .. f .. ": no way shown (" .. tostring(mode) .. ")")
	if w == old and f >= 10 then
		assert(not angle and not o[23] and not o[24] and not WC.Arrow.At())
		assert(words:GetText()=="Finding direction...")
		waiting = waiting + 1
	else
		assert(angle and not socket:IsShown() and o[23] == w.hx and o[24] == w.hy)
		assert(words:GetText():match("^%d+ yd"))
	end
	if w ~= old and not shownNew then shownNew = f end
end
assert(plans == 1 and shownNew and waiting >= 10)
PROVIDED.release()
WC.Travel = LAB_TRAVEL
end
