-- Orgrimmar (node 23) to Thunder Bluff (node 22):
-- When alive with known nodes 22 & 23 + Hearthstone to Thunder Bluff + Teleport: Moonglade,
-- the planner picks Hearthstone or flight. When ghost, it MUST walk directly!
local D = WC.Travel.Data
local org, tb = D.nodes[23], D.nodes[22]
WowCompanionNavKnown = { [22] = true, [23] = true }
Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, org.x, org.y, 8.75, 0
PlayerMap = 1411

-- Map 1412 covers Thunder Bluff area cleanly
Maps[1412] = { name = "Mulgore", cont = 1, north0 = tb.x + 500, west0 = tb.y + 500, span = 1000 }
-- Place corpse in Mulgore right at Thunder Bluff's coordinates (0.5, 0.5)
CorpseOnMap = { [1412] = { x = 0.5, y = 0.5 } }

-- Sanity check A: while alive with ONLY flights (no hearth/teleport), planner picks "flight"
HaveHearth = false
KnownSpells = {}
assert(PROVIDED.aim(1412, 50, 50, "TB flight"))
STEP()
local flightAim = GET_AIM()
assert(flightAim and flightAim.way, "alive flight plan did not finish")
local hasFlight = false
for _, leg in ipairs(flightAim.way.legs) do if leg.kind == "flight" then hasFlight = true end end
assert(hasFlight, "expected living route with known flight masters to include a flight leg")
PROVIDED.release()

-- Sanity check B: while alive with ONLY Hearthstone/teleport (no known flights), planner picks "jump"
HaveHearth = true
KnownSpells = { [18960] = true }
WowCompanionNavKnown = {}
assert(PROVIDED.aim(1412, 50, 50, "TB jump"))
STEP()
local jumpAim = GET_AIM()
assert(jumpAim and jumpAim.way and jumpAim.way.legs[1].kind == "jump",
    "expected living route with ready Hearthstone to pick jump, got " .. tostring(jumpAim and jumpAim.way and jumpAim.way.legs[1].kind))
PROVIDED.release()
assert(not ARROW_FRAME:IsShown())

-- Now enable BOTH flight masters AND Hearthstone/teleport for the ghost test!
WowCompanionNavKnown = { [22] = true, [23] = true }

-- Die (before releasing spirit): UnitIsDead=true, UnitIsGhost=false -> arrow stays hidden!
Dead, Ghost = true, false
ARROW_FRAME:OnEvent("PLAYER_DEAD")
assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow activated before releasing spirit")

-- Release spirit: UnitIsGhost=true, PLAYER_ALIVE fires -> arrow points to corpse!
Dead, Ghost = false, true
ARROW_FRAME:OnEvent("PLAYER_ALIVE")
assert(ARROW_FRAME:IsShown(), "corpse arrow not shown after releasing spirit")
assert(GET_LABEL() == "Corpse (Mulgore)", "unexpected cross-zone label: " .. tostring(GET_LABEL()))
STEP()
local ghostAim = GET_AIM()
assert(ghostAim and ghostAim.corpse and ghostAim.way, "ghost plan did not produce a way")
for _, leg in ipairs(ghostAim.way.legs) do
    assert(leg.kind ~= "flight", "ghost route proposed a flight leg!")
    assert(leg.kind ~= "jump", "ghost route proposed a jump/hearth/teleport leg!")
end
assert(#ghostAim.way.legs == 1 and ghostAim.way.legs[1].kind == "walk",
    "expected single walk leg for same-continent ghost route, got " .. #ghostAim.way.legs .. " legs, first=" .. tostring(ghostAim.way.legs[1].kind))
-- Verify ghost route points to Thunder Bluff corpse coords
assert(math.abs(ghostAim.north - tb.x) < 1e-6 and math.abs(ghostAim.west - tb.y) < 1e-6)
-- Verify ghost speed comes from GetUnitSpeed("player") (8.75 -> 12.25 replans cleanly)
local plansBefore = PLAN_CALLS
Player.run = 12.25
STEP()
assert(PLAN_CALLS > plansBefore, "changing ghost GetUnitSpeed did not replan")
assert(GET_AIM().run == 12.25)

-- Also check Plan.lua directly with knows=nil: no flights ever proposed
local directJob = WC.Travel.Plan({ c = 1, x = org.x, y = org.y }, { c = 1, x = tb.x, y = tb.y },
    nil, { run = 8.75, swim = 4.72 }, {}, "Horde", nil)
while not directJob.Step(function() return true end) do end
assert(directJob.legs and #directJob.legs == 1 and directJob.legs[1].kind == "walk",
    "T.Plan with knows=nil did not plan walk-only")

-- Resurrect with no prior aim -> arrow hides cleanly
Ghost = false
ARROW_FRAME:OnEvent("PLAYER_UNGHOST")
assert(not ARROW_FRAME:IsShown() and not GET_AIM(), "arrow stayed visible after resurrecting with no prior aim")
