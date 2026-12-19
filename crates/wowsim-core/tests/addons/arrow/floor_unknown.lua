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
local prev, settled
for _ = 1, 120 do
    tick()
    a, mode = WC.Arrow.Display()
    if #Jobs == 0 and not (a.search or a.continue or a.pending or a.retryWait) then
        local sig = table.concat({ plans, tostring(mode), tostring(WC.Arrow.At() ~= nil), tostring(PROVIDED.arrived()) }, ":")
        if sig == prev then settled = true break end
        prev = sig
    else
        prev = nil
    end
end
assert(settled, "floor_unknown did not settle within 120 frames")
a, mode = WC.Arrow.Display()
assert(plans > before and mode == words and not PROVIDED.arrived(), "not planned again after a move")
