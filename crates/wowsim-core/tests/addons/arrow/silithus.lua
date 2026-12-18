local T = WC.Travel
local D = T.Data
WowCompanionNavKnown = WowCompanionNavKnown or {}
for k, v in pairs(D.nodes) do
    if v.side == "H" or v.side == "B" then WowCompanionNavKnown[k] = true end
end
local tal = D.nodes[22]
Maps[4200] = { name = "Tal", cont = 1, north0 = tal.x, west0 = tal.y }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end

-- 1. All 6 live-play Silithus incident segments (anonymized world coords only)
local clips = {
    { {-8015.7, 1180.8}, {-8000.3, 1178.5}, {-7966.0, 1183.8} },
    { {-7781.8, 1072.8}, {-7759.6, 1064.7}, {-7726.3, 1053.6} },
    { {-6882.1,  875.0}, {-6868.5,  843.0}, {-6855.7,  810.6} },
    { {-6868.0,  841.7}, {-6855.1,  809.2}, {-6842.0,  776.2} },
    { {-6854.4,  808.0}, {-6842.0,  776.2}, {-6843.5,  766.1}, {-6853.0, 760.7}, {-6858.8, 755.1} },
    { {-6858.8,  755.1}, {-6837.0,  750.1}, {-6838.4,  737.1} },
}
local p = Player
Fight = false
Harvest = nil
for ci, pts in ipairs(clips) do
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, pts[1][1], pts[1][2], 0, 14, 14, 4.72, false, false, 1000
    PROVIDED.aim(4200, 0, 0, "Tal", { z = tal.z })
    for _ = 1, 200 do
        Clock = Clock + 16.667
        ARROW_FRAME:OnUpdate(1/60)
        RunJobs(5)
        local _, mode = WC.Arrow.Display()
        if mode == "route" then break end
    end
    local _, mode0 = WC.Arrow.Display()
    assert(mode0 == "route", "Silithus clip " .. ci .. " failed to enter route mode: " .. tostring(mode0))
    local blanks = 0
    for seg = 1, #pts - 1 do
        local x0, y0, x1, y1 = pts[seg][1], pts[seg][2], pts[seg+1][1], pts[seg+1][2]
        local steps = 60
        for s = 1, steps do
            local f = s / steps
            p.north, p.west = x0 + (x1 - x0) * f, y0 + (y1 - y0) * f
            p.facing = math.atan2(y1 - y0, x1 - x0)
            Clock = Clock + 16.667
            p.time = p.time + 1/60
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs(2)
            local _, _, bearing = WC.Arrow.Display()
            if not bearing then blanks = blanks + 1 end
        end
    end
    assert(blanks == 0, ("Silithus clip %d had %d blank frames"):format(ci, blanks))
    PROVIDED.release()
end

-- 2. Horde Grom'gol <-> Undercity by zeppelin 301 (one continent: a walk is a way too), priced by its estimate
local gg, uc = D.nodes[20], D.nodes[11]
local function zeppelin(a, b, what)
    local plan = T.Plan({c=a.c,x=a.x,y=a.y,z=a.z}, {c=b.c,x=b.x,y=b.y,z=b.z},
        function() return false end, {run=14, swim=4.72}, {}, "Horde")
    while not plan.Step(function() return true end) do end
    assert(plan.legs, what .. " via 301 failed: " .. tostring(plan.reason))
    local rode, sum = false, 0
    for _, l in ipairs(plan.legs) do
        if l.kind == "ride" and l.transport == 301 then rode = true end
        sum = sum + (l.seconds or 0)
    end
    assert(rode, what .. " did not ride zeppelin 301")
    assert(math.abs(sum - plan.legs.seconds) < 1e-6, what .. ": its legs' seconds are not its score")
end
zeppelin(gg, uc, "Grom'gol -> Undercity")
zeppelin({c=0,x=2062.0,y=237.0,z=99.76}, {c=0,x=-12405.9,y=208.2,z=31.68}, "Undercity -> Grom'gol")
