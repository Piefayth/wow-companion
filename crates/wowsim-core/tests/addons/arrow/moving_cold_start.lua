local T, p = WC.Travel, Player
local sx, sy, sz = -6830.1, 742.5, 42.3
local tx, ty, tz = -1197.21, 29.71, 176.95
Maps[4100] = { name = "Tal", cont = 1, north0 = tx, west0 = ty }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
local hold = {}
while not T.Load(1, sx, sy, hold) do end
while not T.Load(1, tx, ty, hold) do end

-- 1. Riding continuously across 4-frame Harvest.Height: works in BOTH OnUpdate orders
for _, heightBeforeArrow in ipairs({ true, false }) do
    local pending
    Harvest = { Height = function(cb)
        pending = { cb = cb, n = 0 }
        return true
    end }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, sx, sy, 0, 14, 14, 4.72, false, false, 1000
    PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
    local gotRoute = false
    for f = 1, 90 do
        Clock = Clock + 16.667
        p.north = p.north - 0.12 -- riding at ~7.2 yd/s
        local function tickHeight()
            if pending then
                pending.n = pending.n + 1
                if pending.n >= 4 then
                    local cb = pending.cb
                    pending = nil
                    cb(sz, 0.05, { c = 1, x = p.north, y = p.west, z = sz, ze = 0.05 })
                end
            end
        end
        if heightBeforeArrow then
            tickHeight()
            ARROW_FRAME:OnUpdate(1 / 60)
        else
            ARROW_FRAME:OnUpdate(1 / 60)
            tickHeight()
        end
        RunJobs(3)
        local _, m, h = WC.Arrow.Display()
        if m == "route" and h then gotRoute = true break end
    end
    assert(gotRoute, "moving cold start deadlocked (heightBeforeArrow=" .. tostring(heightBeforeArrow) .. ")")
    PROVIDED.release()
end

-- 2. Single-floor ground while height is blocked by combat/tooltip: defers height and plans immediately
for _, why in ipairs({ "fight", "tooltip" }) do
    Harvest = { Height = function() return false, why end }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, sx, sy, 0, 14, 14, 4.72, false, false, 1000
    PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
    local gotRoute = false
    for _ = 1, 90 do
        Clock = Clock + 16.667
        ARROW_FRAME:OnUpdate(1 / 60)
        RunJobs(3)
        local _, m, h = WC.Arrow.Display()
        if m == "route" and h then gotRoute = true break end
    end
    assert(gotRoute, "single-floor start deadlocked when Harvest.Height returned " .. why)
    PROVIDED.release()
end

-- 3. Multi-floor stacked spot while height is blocked by combat: MUST NOT route blindly
local fx, fy = -2064.300048828125, -369.3000183105469
while not T.Load(1, fx, fy, hold) do end
Harvest = { Height = function() return false, "fight" end }
p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
    1, fx, fy, 0, 0, 14, 4.72, false, false, 1000
PROVIDED.aim(4100, 0, 0, "Tal", { z = tz })
for _ = 1, 15 do
    Clock = Clock + 16.667
    ARROW_FRAME:OnUpdate(1 / 60)
    RunJobs(3)
end
local a, m, h = WC.Arrow.Display()
assert(a.stand.why == "floors" and not a.height and m ~= "route" and not h,
    "stacked multi-floor start routed blindly during combat: " .. tostring(m))
PROVIDED.release()
