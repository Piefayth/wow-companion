local T = WC.Travel
local hold = {}
-- Silithus live-play incident coordinates (poly 329->308 and 63->62)
while not T.Load(1, -7938.7, 1431.8, hold) do end
while not T.Load(1, -7586.5, 1269.3, hold) do end
local at1 = assert(T.Locate(1, -7938.1, 1435.4))
local w = T.Walk({ c = 1, x = -7938.1, y = 1435.4, a = at1.a, p = at1.p, dataset = at1.dataset },
                 { c = 1, x = -7586.5, y = 1269.3 }, { run = 9.1, swim = 4.72 })
while not w.Step(function() return true end) do end
assert(w.seconds and w.corridor, "Silithus walk failed")
local at = at1
local steps = {
    {-7938.2, 1434.5}, {-7938.4, 1433.6}, {-7938.7, 1431.8}, {-7938.8, 1430.9}, {-7939.1, 1429.0}
}
local cx, cy = T.Steer(w, at, -7938.1, 1435.4)
assert(cx, "initial Silithus steer failed")
for _, pt in ipairs(steps) do
    at = assert(T.Locate(1, pt[1], pt[2], nil, at))
    cx, cy = T.Steer(w, at, pt[1], pt[2])
    assert(cx, string.format("Silithus Steer lost corridor at (%.1f, %.1f) poly=%d", pt[1], pt[2], at.p))
end

-- Cenarion Hold inn floor, above the lower sheet on polygon 265.
local inn=T.Walk({c=1,x=-6863.2,y=725,z=45.66211},{c=1,x=-6858.8,y=755.1},{run=14,swim=4.72})
while not inn.Step(function() return true end) do end
assert(inn.seconds)
local contact
for i=0,20 do
    local x,y=-6864.4+i*.2,717.9+i*.2
    contact=assert(T.Locate(1,x,y,i==0 and 45.66211 or nil,contact))
    assert(contact.p~=265 and contact.p~=459 and T.Steer(inn,contact,x,y), "lost inn corridor")
end

-- Point-blank corner pass must NOT snap > 35 deg in a single frame
local p = Player
Maps[4001] = { name = "Snap", cont = 1, north0 = -7586.5, west0 = 1269.3 }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
    1, 0, 0, 0, 7, 7, 4.72, false, false, 1000
local here = { c = 1, a = 0, p = 0 }
local origLoc, origSteer, origFoot = T.Locate, T.Steer, T.Footing
T.Locate = function() return here end
T.Footing = function() return function() return true end end
T.Steer = function() return 0.15, 0.05, 10, false, 1, 1 end
PROVIDED.aim(4001, 0, 0, "Snap")
local a = WC.Arrow.Display()
a.way = { k = 1, walks = 1, legs = {}, path = {{x=0,y=0},{x=0.15,y=0.05}}, rest = {10,0}, water = {0,0}, c = 1, walk = {} }
a.want, a.run, a.swim = nil, 7, 4.72
ARROW_FRAME:OnUpdate(1/60)
local _, _, h1 = WC.Arrow.Display()
-- Pass right past the corner at 0.15, 0.05 (true bearing flips ~135 deg in one step)
p.north = 0.27
ARROW_FRAME:OnUpdate(1/60)
local _, _, h2 = WC.Arrow.Display()
assert(h1 and h2)
local deg = math.abs((h2 - h1 + math.pi) % (2 * math.pi) - math.pi) * 180 / math.pi
assert(deg < 35.0, string.format("point-blank corner snapped %.1f deg in one frame!", deg))
PROVIDED.release()
T.Locate, T.Steer, T.Footing = origLoc, origSteer, origFoot
