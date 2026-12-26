local T, p = WC.Travel, Player
local hold = {}
-- 1. Orgrimmar flight-tower ramp parapet brush across consecutive off-mesh frames
while not T.Load(1, 1674.0, -4287.5, hold) do end
local onRamp = assert(T.Locate(1, 1674.0, -4287.5, 53.3))
local off1 = assert(T.Locate(1, 1674.1, -4287.5, nil, onRamp))
-- (0.1 yd past the ramp's edge: within Detour's placement box, on the ramp at its point nearest)
assert(off1.p == onRamp.p and (off1.x ~= 1674.1 or off1.y ~= -4287.5),
    "frame 1 parapet projection failed")
local off2 = assert(T.Locate(1, 1674.12, -4287.45, nil, off1))
assert(off2.p == onRamp.p, "frame 2 parapet brush lost vertical floor lock!")

-- 2. Short normal jump (< 1.35s) on Stormwind canals keeps aim.stand.at and 100% uptime on landing
local sx, sy, sz = -9065.0, 434.0, 93.0
local gx, gy, gz = -8562.0, 830.0, 106.5
while not T.Load(0, sx, sy, hold) do end
while not T.Load(0, gx, gy, hold) do end
Maps[4000] = { name = "SW", cont = 0, north0 = gx, west0 = gy }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
    0, sx, sy, 0, 14, 14, 4.72, false, false, 1000
Harvest = { Height = function(cb) cb(sz, 0.1) return true end }
PROVIDED.aim(4000, 0, 0, "SW", { z = gz })
for _ = 1, 120 do Clock = Clock + 16.667; ARROW_FRAME:OnUpdate(1/60); RunJobs(3); local _, m, h = WC.Arrow.Display(); if m == "route" and h then break end end
local _, mode0, hand0 = WC.Arrow.Display()
assert(mode0 == "route" and hand0, "initial SW route not displayed")
-- Jump forward along the route for 36 frames (0.6s) then land
local a = WC.Arrow.Display()
local path = a.way.path
local dx, dy = path[2].x - sx, path[2].y - sy
local len = math.sqrt(dx * dx + dy * dy)
local ux, uy = dx / len, dy / len
for f = 1, 50 do
    p.falling = (f >= 5 and f < 41)
    p.north = p.north + ux * (14 / 60)
    p.west = p.west + uy * (14 / 60)
    Clock = Clock + 16.667
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs(2)
    local _, m, hand = WC.Arrow.Display()
    assert(m == "route" and hand ~= nil, "arrow blanked at jump frame " .. f .. " (falling=" .. tostring(p.falling) .. ")")
end
PROVIDED.release()
