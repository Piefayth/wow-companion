Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, 0, 0, 7, 7
Maps[3000] = { name = "Goal", cont = 1, north0 = 700, west0 = 0 }
local goal, here = { c = 1, x = 700, y = 0 }, { c = 1, a = 0, p = 1 }
local function walk(yards, via)
    local path = via and { { x = 0, y = 0 }, via, goal } or { { x = 0, y = 0 }, goal }
    return { kind = "walk", to = goal, path = path, walk = { yards = yards, via = via } }
end
local nextLeg
WC.Travel = {
    Data = { nodes = {} }, Locate = function() return here end,
    Footing = function() return function() return true end end,
    Steer = function(w, at, x)
        local aim = w.via or goal
        return aim.x, aim.y, math.abs(w.yards - x), false, w.via and 3 or 2, 1
    end,
    Plan = function()
        return { legs = nextLeg.kind and { nextLeg } or nextLeg, Step = function() return true end }
    end,
}
local function tick()
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
end
local function challenge(leg, wins, during, initial)
    nextLeg = initial or walk(700)
    PROVIDED.aim(3000, 0, 0, "Goal")
    local a
    for i = 1, 60 do
        local key, value = debug.getupvalue(WC.Arrow.Display, i)
        if key == "aim" then a = value break end
    end
    tick() tick()
    local old = a.way
    assert(old and old.hx)
    nextLeg, a.challenge = leg, true
    if during then during(a, old) else tick() tick() tick() end
    local first = leg.kind and leg or leg[1]
    assert(a.way.legs[1] == (wins and first or old.legs[1]),
        "wrong winner against the displayed walk: " .. first.kind .. " " .. tostring(first.seconds or first.walk.yards / 7))
    local winner = a.way
    PROVIDED.release()
    return winner
end
challenge({ kind = "jump", name = "Hearthstone", to = goal, seconds = 10 }, true)
challenge({ kind = "jump", name = "Hearthstone", to = goal, seconds = 101, wait = 91 }, false)
-- Cheaper quote, identical remaining path and instruction.
challenge(walk(699.3), false)
challenge(walk(700), false)
-- Distinct cheaper walk wins and records old/new price, bearing and reason.
local via = { x = 350, y = 20 }
local won = challenge(walk(690, via), true)
assert(won.change and won.change.reason == "compare trips", "missing change record on distinct walk")
assert(won.change.oldPrice == 700 / 7 and won.change.newPrice == 690 / 7)
assert(won.change.oldBearing == 0 and won.change.newBearing == math.atan2(via.y, via.x))
-- Identical multi-leg route must not replace even when Pins is disabled (old.later is nil).
WC.Travel.Data.nodes[2] = goal
WC.Travel.Data.flights = {}
local function multi(yards)
    local ap = walk(yards)
    ap.to = { c = 1, x = 35, y = 0, node = 1 }
    ap.path = { { x = 0, y = 0 }, { x = 35, y = 0 } }
    return { ap, { kind = "flight", hops = { 2 }, to = goal, seconds = 5 } }
end
local origHas = WC.Has
WC.Has = function() return false end
local kept = challenge(multi(34), false, nil, multi(35))
assert(not kept.change, "identical multi-leg route recorded a change without Pins")
WC.Has = origHas
-- Same when Pins is enabled but old.later has not been painted yet.
local keptPending = challenge(multi(34), false, function(a, old)
    old.later, old.marks = nil, nil
    tick() tick() tick()
end, multi(35))
assert(not keptPending.change, "identical multi-leg route replaced while paint was pending")
-- The player reaches the old goal while the candidate's flight track is being prepared
-- over several slices. From there the old route has zero seconds left.
local preparing = false
WC.Travel.Data.flights = setmetatable({}, { __index = function() preparing = true end })
local approach = walk(35)
approach.to = { c = 1, x = 35, y = 0, node = 1 }
challenge({ approach, { kind = "flight", hops = { 2 }, to = goal, seconds = 5 } }, false, function()
    repeat
        ARROW_FRAME:OnUpdate(1/60)
        local j = table.remove(Jobs, 1)
        assert(j, "candidate never prepared its flight track")
        if not Serve(j, Clock + 1) then Jobs[#Jobs + 1] = j end
    until preparing
    Player.north = 700
    tick() tick()
end)
