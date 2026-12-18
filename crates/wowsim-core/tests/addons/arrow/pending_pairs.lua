Player.cont, Player.north, Player.west, Player.run, Player.speed = 1, 0, 0, 7, 7
Maps[3000] = { name = "Goal", cont = 1, north0 = 700, west0 = 0 }
local goal, here = { c = 1, x = 700, y = 0 }, { c = 1, a = 0, p = 1 }
local entry, exit = { c = 1, x = 5, y = 0, passage = 1, stop = 1 }, { c = 1, x = 10, y = 0, passage = 1, stop = 2 }
local function walk(to, yards, from)
    return { kind = "walk", to = to, path = { from or { x = 0, y = 0 }, to }, walk = { yards = yards } }
end
local preparing
local nextLegs
WC.Travel = {
    Data = { nodes = { [2] = { c = 1, x = 400, y = 0 }, [3] = goal }, passages = { { stops = { entry, exit } } } },
    Locate = function() return here end, InPassage = function() return false end, Follow = function(w) return w end,
    Footing = function() return function() return true end end,
    Steer = function(w, at, x) return goal.x, goal.y, math.abs(w.yards - x), false, 2, 1 end,
    Plan = function() return { legs = nextLegs, Step = function() return true end } end,
}
local function tick()
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
end
local function aim()
    for i = 1, 60 do
        local key, value = debug.getupvalue(WC.Arrow.Display, i)
        if key == "aim" then return value end
    end
end
-- through the passage (5 to 10 yd north), then 690 yd on; the challenger: 35 yd to a master, a 5 s flight of
-- two hops (each hop's track read in a slice of its own)
local function run(during)
    preparing = false
    WC.Travel.Data.flights = setmetatable({}, { __index = function() preparing = true end })
    Player.north = 0
    nextLegs = { walk(entry, 5), { kind = "passage", to = exit }, walk(goal, 690, exit) }
    PROVIDED.aim(3000, 0, 0, "Goal")
    local a = aim()
    tick() tick()
    local old = a.way
    assert(old and old.passage and old.outgoing and old.outgoing.walks > 0)
    local approach = walk({ c = 1, x = 35, y = 0, node = 1 }, 35)
    nextLegs, a.challenge = { approach, { kind = "flight", hops = { 2, 3 }, to = goal, seconds = 5 } }, true
    during(a)
    tick() tick()
    assert(a.way == old.outgoing, "a challenger prepared against the way before the passage replaced the way after it")
    PROVIDED.release()
end
-- handed off while the challenger's flight track is prepared over several slices
run(function(a)
    repeat
        ARROW_FRAME:OnUpdate(1/60)
        local j = table.remove(Jobs, 1)
        assert(j, "challenger never prepared its flight track")
        if not Serve(j, Clock + 1) then Jobs[#Jobs + 1] = j end
    until preparing
    assert(a.search and not a.pending, "challenger prepared in one slice")
    Player.north = 11
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
end)
-- prepared, then handed off before a steering frame compares it
run(function(a)
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
    assert(a.pending, "challenger not prepared")
    Player.north = 11
end)
