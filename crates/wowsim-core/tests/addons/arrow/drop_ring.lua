Player.cont, Player.north, Player.west, Player.facing, Player.speed, Player.run, Player.swim =
    1, 0, 0, 0, 7, 7, 4.72
Maps[3000] = { name = "DropTest", cont = 1, north0 = 100, west0 = 0 }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
local here = { c = 1, a = 0, p = 0 }
local drop = false
WC.Travel = {
    Data = { nodes = {} },
    Footing = function() return function() return true end end,
    Locate = function() if drop then return nil, "nowhere" end return here end,
    Steer = function() if drop then return nil end return 50, 0, 50, false, 1, 1 end,
    Plan = function() return { Step = function() return false end } end,
    NO_FOOTING = "no mapped footing here",
}
PROVIDED.aim(3000, 0, 0, "DropTest")
local a = WC.Arrow.Display()
a.way = { k = 1, walks = 1, legs = {}, path = {{x=0,y=0},{x=100,y=0}}, rest = {100,0}, water = {0,0}, c = 1, walk = {} }
a.want, a.run, a.swim = nil, 7, 4.72
ARROW_FRAME:OnUpdate(1/60)
assert(WowCompanionNavDrops.head == nil, "happy path logged a drop!")
-- Trigger 210 spaced drops to verify 200-entry ring buffer cap
drop = true
Clock = Clock + 1500
ARROW_FRAME:OnUpdate(1.5)
assert(WowCompanionNavDrops.head == 1 and WowCompanionNavDrops[1].reason == "no mapped footing here")
for i = 2, 210 do
    Clock = Clock + 1500
    ARROW_FRAME:OnUpdate(1.5)
end
assert(WowCompanionNavDrops.head == 10, "ring head expected 10, got " .. tostring(WowCompanionNavDrops.head))
assert(#WowCompanionNavDrops == 200, "ring cap expected 200, got " .. tostring(#WowCompanionNavDrops))
assert(WowCompanionNavDrops[1].reason == "Off mapped ground", "got " .. tostring(WowCompanionNavDrops[1].reason))
PROVIDED.release()
