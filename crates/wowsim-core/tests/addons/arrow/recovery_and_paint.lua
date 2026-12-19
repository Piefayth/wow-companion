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
local a
local function settle(dt)
    local prev
    for _ = 1, 60 do
        tick(dt)
        if #Jobs == 0 and not (a.search or a.continue or a.pending or a.retryWait) then
            local r = ROUTES[#ROUTES]
            local sig = table.concat({ plans, tostring(a.way ~= nil), tostring(a.way and a.way.hx), tostring(a.none), tostring(r and r.lines ~= false) }, ":")
            if sig == prev then return end
            prev = sig
        else
            prev = nil
        end
    end
    error("recovery_and_paint did not settle within 60 frames")
end
PROVIDED.aim(3000, 0, 0, "Rec")
for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
settle()
assert(a.none == "no way" and plans == 1)
-- 1. Moving onto another sample without stopping retries after rate-limit cooldown
allowWay = true
p.north = 2
settle(0.5)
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
settle()
assert(plans > pBefore and a.way, "PLAYER_ENTERING_WORLD left loading latched true")
PROVIDED.release()
