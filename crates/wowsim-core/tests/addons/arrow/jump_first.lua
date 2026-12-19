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
local prev, settled
for _ = 1, 60 do
    tick(0)
    if #Jobs == 0 and not (a.search or a.continue or a.pending) then
        local sig = table.concat({ PLANS, tostring(a.way ~= nil), tostring(a.way and a.way.walks), tostring(words:GetText()) }, ":")
        if sig == prev then settled = true break end
        prev = sig
    else
        prev = nil
    end
end
assert(settled, "jump_first initial aim did not settle within 60 frames")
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
