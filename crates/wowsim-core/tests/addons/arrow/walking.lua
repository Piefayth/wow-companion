local plan = WC.Travel.Plan
local started, finished, planWork = 0, 0, 0
function WC.Travel.Plan(...)
    started = started + 1
    assert(started == finished + 1, "overlapping plans")
    local job = plan(...)
    local step = job.Step
    function job.Step(more)
        local w0 = WORK_INSTRUCTIONS()
        local done = step(more)
        planWork = planWork + WORK_INSTRUCTIONS() - w0
        if done then finished = finished + 1 end
        return done
    end
    return job
end
START_Z = { [23] = 30.9, [2] = 98.17 }
function measure(id)
    local dest = WC.Travel.Data.nodes[id]
    Maps[3000] = { cont=dest.c, north0=dest.x, west0=dest.y, name=dest.name }
    local p, runner = Player, Made[#Made]
    p.cont, p.north, p.west, p.speed, p.z = dest.c, dest.x + 70, dest.y, 0, START_Z[id]
    PROVIDED.aim(3000, 0, 0, dest.name, {z=dest.z})
    local a = WC.Arrow.Display()
    local function frame()
        ARROW_FRAME:OnUpdate(1/60)
        if runner:IsShown() then runner:OnUpdate(1/60) end
    end
    for i=1, 600 do
        frame()
        if ROUTES[#ROUTES].lines then break end
    end
    assert(ROUTES[#ROUTES].lines, dest.name .. ": no initial way")
    local initialWork, totalWork, peakFrame, ended = planWork, 0, 0, finished
    local bgTurns, bgDone = 0, false
    WC.Background(function() bgTurns = bgTurns + 1; return bgDone end)
    p.speed = 7
    local airborne
    for i=1, 60 do
        local hit = airborne or ROUTES[#ROUTES].lines[1].pts[1]
        local dx, dy = hit.x - p.north, hit.y - p.west
        local d = math.sqrt(dx*dx + dy*dy)
        local step = math.min(d, 7/60)
        -- Check the published landing against the directed drop before following it.
        local landing
        for _, q in ipairs(a.way and a.way.path or {}) do if q.drop and q.x == hit.x and q.y == hit.y then landing = q end end
        if landing and not airborne then
            local drop = WC.Travel.Fall(a.stand.at, p.north, p.west)
            assert(drop(hit.x, hit.y, false), "published drop did not reach its mapped landing")
        end
        if d > 0 then p.north, p.west = p.north + step*dx/d, p.west + step*dy/d end
        p.falling = landing ~= nil and step < d
        airborne = p.falling and landing or nil
        if landing and not p.falling then p.z = landing.z or p.z end
        local w0 = WORK_INSTRUCTIONS()
        frame()
        local fw = WORK_INSTRUCTIONS() - w0
        assert(ROUTES[#ROUTES].lines, ("%s: route lost on step %d at %.3f, %.3f"):format(dest.name, i, p.north, p.west))
        totalWork = totalWork + fw
        if fw > peakFrame then peakFrame = fw end
    end
    if airborne then
        p.north,p.west,p.z,p.falling=airborne.x,airborne.y,airborne.z,false
        frame()
    end
    bgDone = true
    frame()
    assert(started == ended and finished == ended and ARROW_FRAME:IsShown(), "on-path steps started a trip search")
    assert(bgTurns >= 50, dest.name .. ": normal WC.Background job starved: " .. bgTurns .. "/60")
    local searchWork = planWork - initialWork
    -- Stopping on one's own feet (speed 7 -> 0 with one final step) must never wipe the way
    local hit = ROUTES[#ROUTES].lines[1].pts[1]
    local dx, dy = hit.x - p.north, hit.y - p.west
    local d = math.sqrt(dx*dx + dy*dy)
    if d > 0 then p.north, p.west = p.north + math.min(d, 0.1)*dx/d, p.west + math.min(d, 0.1)*dy/d end
    p.speed = 0
    local routesBefore = #ROUTES
    frame()
    assert(ROUTES[#ROUTES].lines, dest.name .. ": stopping on own feet wiped the way")
    assert(#ROUTES == routesBefore, dest.name .. ": stopping on own feet redrew the way")
    p.falling = false
    PROVIDED.release()
    started, finished = 0, 0
    return searchWork, totalWork, peakFrame
end
