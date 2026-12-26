function WC.Kept() return {} end
function WC.Module() return {On=function() end} end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
WC.Problem = error
local T = WC.Travel
Maps[1411] = {cont=1, north0=0, west0=0, name="Durotar"}
ARROW_FRAME:OnEvent("ZONE_CHANGED_NEW_AREA")
-- on Durotar's coast (the walking_cost goal: 330, -4700 at 17 yd), the thing 30 yd north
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
    plans - before, tostring(a.search), tostring(a.continue), tostring(a.want), tostring(a.none), tostring(a.regoal), tostring(a.height), tostring(a.stand.why)))
local last = a.way.legs[#a.way.legs]
local e = last.walk and last.walk.endpoint
assert(e and math.abs(e.x - a.goal.x) < 1e-6 and math.abs(e.y - a.goal.y) < 1e-6, "the new way's end is not the new place")
