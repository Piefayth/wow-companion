WALK_MODE, FROM_Z = "none", {}
function WC.Travel.Worked() end
function WC.Travel.Approach(p) return function() return true,p[2] end end
function WC.Travel.Walk(from, to, speeds)
    local job = {}
    function job.Step()
        FROM_Z[#FROM_Z + 1] = from.z or false
        if WALK_MODE == "throw" then error("a walk that throws") end
        if WALK_MODE == "none" or from.c ~= to.c then return true end
        local path = { { x = from.x, y = from.y }, { x = to.x, y = to.y } }
        if WALK_MODE == "corner" and to.x == AIMX and to.y == AIMY then table.insert(path, 2, CORNER) end
        if WALK_MODE == "drop" and to.x == AIMX and to.y == AIMY then
            table.insert(path, 2, TOP)
            table.insert(path, 3, LANDING)
        end
        local yards = 0
        for k = 1, #path - 1 do yards = yards + math.sqrt((path[k + 1].x - path[k].x) ^ 2 + (path[k + 1].y - path[k].y) ^ 2) end
        job.seconds, job.path = yards / speeds.run, path
        return true
    end
    return job
end
-- the walking mesh's stand-in: the player on one place everywhere (OFF_MESH: none, and why); the corridor's needle
-- point the path's point STEER_AT (2 unless set; STEER_FN, when set, answers instead), its stretch's end the point
-- before the path's next drop, or its last
STEERS = 0
local here = {}
function WC.Travel.Locate(c, x, y, z, was)
    local off = rawget(_G, "OFF_MESH")
    if off then return nil, off end
    here.c, here.a, here.p = c, 0, 0
    return here
end
-- (the ground always read: nothing to load under the player or along a way)
function WC.Travel.Footing(hold, _, pos) return function()
    local _, _, _, c = pos()
    if c then hold[c * 4096] = true end
    return true
end end
function WC.Travel.Steer(walk, at, x, y, from)
    STEERS = STEERS + 1
    local fn = rawget(_G, "STEER_FN")
    if fn then return fn(walk, at, x, y, from) end
    local path, i = walk.path, rawget(_G, "STEER_AT") or 2
    local p = path[i]
    if not p then return nil end
    local k = i
    while path[k + 1] and not path[k + 1].drop do k = k + 1 end
    local yards = math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
    for j = i + 1, k do yards = yards + math.sqrt((path[j].x - path[j - 1].x) ^ 2 + (path[j].y - path[j - 1].y) ^ 2) end
    return p.x, p.y, yards, false, k, i
end
PLANS = 0
local plan = WC.Travel.Plan
function WC.Travel.Plan(...) PLANS = PLANS + 1 return plan(...) end
