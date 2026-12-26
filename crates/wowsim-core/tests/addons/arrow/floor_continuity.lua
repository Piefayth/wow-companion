local T, p = WC.Travel, Player
local words
for _, w in ipairs(Made) do if w.kind == "FontString" then words = w break end end
assert(words, "arrow FontString not found")
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end

local function stepJobs(ms)
    local queued = Jobs
    Jobs = {}
    for _, j in ipairs(queued) do
        if not Serve(j, Clock + (ms or 3)) then Jobs[#Jobs + 1] = j end
    end
end

local function runCrossing(label, sx, sy, sz, ex, ey, destX, destY, destZ, wantA, wantP, expectUnread)
    local gave = false
    Harvest = { Height = function(cb)
        if not gave then
            gave = true
            cb(sz, 0.05, { c = 1, x = p.north, y = p.west, z = sz, ze = 0.05 })
            return true
        end
        return false, "tooltip"
    end }
    Maps[4200] = { name = label, cont = 1, north0 = destX, west0 = destY }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, sx, sy, 0, 11.2, 11.2, 4.72, false, false, 1000
    PROVIDED.aim(4200, 0, 0, label, { z = destZ })
    for _ = 1, 200 do
        Clock = Clock + 16.667
        ARROW_FRAME:OnUpdate(1 / 60)
        RunJobs(3)
        local a, m, h = WC.Arrow.Display()
        if m == "route" and h and a.stand.at and a.stand.at.a == 1832 then break end
    end
    local a0, m0, h0 = WC.Arrow.Display()
    assert(m0 == "route" and h0 and a0.stand.at and a0.stand.at.a == 1832, label .. ": initial route not ready")
    local preAt, preWhy = T.Locate(1, ex, ey)
    assert(not preAt and preWhy == "unread", label .. ": target ADT was already loaded (" .. tostring(preWhy) .. ")")

    -- Step past REACH into the adjacent ADT while Harvest.Height stays blocked ("tooltip").
    local sawUnread, sawPrior, resolved = false, false, false
    p.north, p.west = ex, ey
    for f = 1, 400 do
        Clock = Clock + 16.667
        ARROW_FRAME:OnUpdate(1 / 60)
        local a = WC.Arrow.Display()
        local txt = words:GetText()
        assert(txt ~= "Need your floor", label .. ": unexpected Need your floor on frame " .. f)
        assert(a.stand.why ~= "floors", label .. ": unexpected floors why on frame " .. f)
        if a.stand.why == "unread" then
            sawUnread = true
            if a.stand.at and a.stand.at.a == 1832 then sawPrior = true end
        end
        stepJobs(4)
        if a.stand.at and a.stand.at.a == wantA and not a.footing then
            assert(a.stand.at.p == wantP, label .. ": expected poly " .. wantP .. ", got " .. tostring(a.stand.at.p))
            assert(not a.stand.why, label .. ": stale why after crossing")
            assert(a.held and a.held[1 * 4096 + wantA], label .. ": footing did not hold new ADT")
            resolved = true
            break
        end
    end
    if expectUnread then
        assert(sawUnread and sawPrior, label .. ": expected unread crossing with preserved a.stand.at")
    else
        assert(not sawUnread, label .. ": mesh-ready ADT should not drop to unread")
    end
    assert(resolved, label .. ": never resolved onto ADT " .. wantA)
    PROVIDED.release()
end

-- 1. Orgrimmar ADT border crossings (y = -4800 mesh-ready seam, x = 1600 completely unread ADT):
--    neither loses the player's floor or reports "Need your floor".
runCrossing("Kaja y=-4800", 1983.3, -4798.6, 55.75, 1984.2, -4801.6, 1956.7, -4727.6, 45.52, 1833, 2680, false)
runCrossing("Talo x=1600", 1601.5, -4386.0, 9.92, 1581.1, -4399.9, 1650.7, -4402.3, 19.02, 1896, 6995, true)

-- A new aim starts from the floor the last one tracked the player to where the height cannot be read again, whatever
-- refuses it; also after a release. Several floors lie under the point.
do
    local x, y, z = 1650.7, -4402.3, 19.02
    local blocked
    Harvest = { Height = function(cb)
        if blocked then return false, blocked end
        cb(z, 0.05, { c = 1, x = p.north, y = p.west, z = z, ze = 0.05 })
        return true
    end }
    Maps[4204] = { name = "Org", cont = 1, north0 = 1690.6, west0 = -4409.4 }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, x, y, 0, 0, 11.2, 4.72, false, false, 1000
    local function walked(label)
        for _ = 1, 120 do
            Clock = Clock + 16.667
            ARROW_FRAME:OnUpdate(1 / 60)
            RunJobs(3)
            assert(words:GetText() ~= "Need your floor", label .. ": forgot the player's floor")
            local a, m, h = WC.Arrow.Display()
            if m == "route" and h then return a.stand.at.p end
        end
        error(label .. ": no way")
    end
    PROVIDED.aim(4204, 0, 0, "first", { z = 21.91 })
    local floor = walked("first")
    assert(select(2, T.Locate(1, x, y)) == "floors")
    for i, why in ipairs({ "tooltip", "dungeonnav", "restore", "unplaced", "fight", "tracked.Corpse" }) do
        blocked = why
        PROVIDED.aim(4204, i % 2, 0, why, { z = 21.91 })
        assert(walked(why) == floor)
    end
    PROVIDED.release()
    PROVIDED.aim(4204, 0, 1, "released", { z = 21.91 })
    assert(walked("released") == floor)
    PROVIDED.release()
end

-- 2. Active Harvest.Height probe (4 frames) on cold start does not flash "Need your floor"
do
    local pending
    Harvest = { Height = function(cb)
        pending = { cb = cb, n = 0 }
        return true
    end }
    local sx, sy, sz = 1650.6, -4402.3, 19.02 -- (beside the last case's place, whose floor is known)
    Maps[4201] = { name = "Org", cont = 1, north0 = 1690.6, west0 = -4409.4 }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, sx, sy, 0, 0, 11.2, 4.72, false, false, 1000
    PROVIDED.aim(4201, 0, 0, "Org", { z = 21.91 })
    local sawQuery, gotRoute = false, false
    for _ = 1, 120 do
        Clock = Clock + 16.667
        if pending then
            pending.n = pending.n + 1
            if pending.n >= 4 then
                local cb = pending.cb
                pending = nil
                cb(sz, 0.05, { c = 1, x = p.north, y = p.west, z = sz, ze = 0.05 })
            end
        end
        ARROW_FRAME:OnUpdate(1 / 60)
        local a, m, h = WC.Arrow.Display()
        if a.stand.why == "floors" and a.floorQuery then
            sawQuery = true
            assert(words:GetText() == "Planning route...", "cold probe flashed: " .. tostring(words:GetText()))
        end
        RunJobs(3)
        if m == "route" and h then gotRoute = true break end
    end
    assert(sawQuery and gotRoute, "cold start active probe check failed")
    PROVIDED.release()
end

-- The Orgrimmar ramp runs over another surface. A mounted jump down it
-- stays over connected ground all the way to the landing.
do
    local sx, sy, sz = 1965.9, -4751.1, 56.2
    local x, y = 1955.9, -4725
    Maps[4203] = { name = "Ramp", cont = 1, north0 = 1935.7, west0 = -4672.9 }
    p.cont, p.north, p.west, p.speed, p.run = 1, sx, sy, 14, 14
    Harvest = { Height = function(cb) cb(sz, .05) return true end }
    PROVIDED.aim(4203, 0, 0, "Ramp", { z = 25.76 })
    for _ = 1, 120 do
        ARROW_FRAME:OnUpdate(1 / 60)
        RunJobs(3)
        if WC.Arrow.At() then break end
    end
    assert(WC.Arrow.At())
    local _, why = T.Locate(1, x, y)
    assert(why == "floors")
    local landing = assert(T.Locate(1, x, y, 44))
    Harvest.Height = function() error("asked for a height over a continuous ramp") end
    for i = 1, 120 do
        p.falling = i < 120
        p.north, p.west = sx + (x - sx) * i / 120, sy + (y - sy) * i / 120
        Clock = Clock + 1000 / 60
        ARROW_FRAME:OnUpdate(1 / 60)
        RunJobs(3)
        local _, _, issue, blank, row = WC.Arrow.Observation()
        assert(WC.Arrow.At() and not issue and blank == 0 and row[12] ~= "lost route")
        if p.falling then
            assert(not row[9] and row[10] == "falling" and not PROVIDED.arrived())
        else
            assert(row[9] == landing.p and not row[10])
        end
    end
    -- In reverse the same ray ends underneath a higher deck. A gap
    -- mid-flight also breaks continuity even if the endpoints line up.
    assert(T.Sight(1, landing, x, y, sx, sy))
    assert(not T.Fall(landing, x, y)(sx, sy, false))
    local start = assert(T.Locate(1, sx, sy, sz))
    local fall = T.Fall(start, sx, sy)
    assert(not T.Sight(1, start, sx, sy, 1962, -4754))
    fall(1962, -4754, true)
    assert(not fall(x, y, false))
    PROVIDED.release()
end

-- Orgrimmar ledge, sampled between waypoints. Both ends are off the
-- planner's samples and several surfaces overlap the landing.
do
    local sx, sy, x, y = 1749, -4313.3, 1749.2, -4312.8
    local start = assert(T.Locate(1, sx, sy, 30.9))
    local landing = assert(T.Locate(1, x, y, 20))
    assert(start.p == 5334 and landing.p == 5325)
    assert(select(2, T.Locate(1, x, y)) == "floors")
    local fall = T.Fall(start, sx, sy)
    assert(not fall(1749.1, -4313, true))
    local at = assert(fall(x, y, false), "missed off-centre ledge drop")
    assert(at.a == landing.a and at.p == landing.p and at.x == x and at.y == y)
    assert(not T.Fall(start, sx, sy)(1753, y, false), "accepted a point outside the landing")

    -- On the next ledge only one section of the edge drops onto this triangle.
    local tx, ty = 1752.3, -4310.2
    local direct = assert(T.Fall(landing, x, y)(tx, ty, false))
    assert(direct.p == 5392)
    local diverted = T.Fall(landing, x, y)
    diverted(1749, -4310.5, true)
    assert(not diverted(tx, ty, false), "accepted a drop from another section of the edge")
end

-- Without a horizontal track the decks need a measurement. Waiting for
-- that measurement must not schedule a replacement for a usable walk.
do
    local sx, sy, sz = 1805.2, -4521.4, 20.67
    local blocked, pending
    Harvest = { Height = function(cb)
        if blocked then return false, blocked end
        pending = { cb = cb, n = 0 }
        return true
    end }
    Maps[4202] = { name = "Drag", cont = 1, north0 = 1690.6, west0 = -4409.4 }
    p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
        1, sx, sy, 0, 0, 11.2, 4.72, false, false, 1000
    local function frame()
        Clock = Clock + 16.667
        if pending then
            pending.n = pending.n + 1
            if pending.n >= 4 then
                local cb = pending.cb; pending = nil
                cb(sz, 0.05, { c = 1, x = p.north, y = p.west, z = sz, ze = 0.05 })
            end
        end
        ARROW_FRAME:OnUpdate(1 / 60)
    end
    local function fall()
        p.falling = true
        for _ = 1, 90 do frame() end
        p.falling = false
    end
    PROVIDED.aim(4202, 0, 0, "Drag", { z = 21.91 })
    for _ = 1, 120 do
        frame()
        RunJobs(3)
        local _, m, h = WC.Arrow.Display()
        if m == "route" and h then break end
    end
    WowCompanionNavDrops = {}
    fall()
    local sawProbing, recovered = false, false
    for _ = 1, 20 do
        frame()
        local a = WC.Arrow.Display()
        assert(not a.replan and a.planWhy ~= "lost route", "floor probe lost the route")
        if a.stand.why == "floors" and a.floorQuery then
            sawProbing = true
            assert(select(5, WC.Arrow.Observation())[10] == "floors")
            assert(words:GetText() == "Finding direction...", "active probe flashed: " .. tostring(words:GetText()))
        end
        RunJobs(3)
        if a.stand.at and a.stand.at.p == 1347 then recovered = true break end
    end
    assert(sawProbing and recovered, "active route probe recovery failed")
    for _, e in ipairs(WowCompanionNavDrops) do
        assert(e.reason ~= "Need your floor", "logged Need your floor while floorQuery was active")
    end

    -- A tooltip blocks measurement. A busy reader retries on the next update.
    blocked = "tooltip"
    fall()
    frame()
    local a = WC.Arrow.Display()
    assert(a.stand.why == "floors" and not a.floorQuery and words:GetText() == "Need your floor",
        "blocked height did not report Need your floor: " .. tostring(words:GetText()))
    blocked = "busy"
    fall()
    assert(not WC.Arrow.At(), "a second jump revived the previous floor's direction")
    frame()
    assert(a.stand.why == "floors" and not a.replan and words:GetText() == "Finding direction...")
    blocked = nil
    frame()
    assert(pending and a.floorQuery)
    PROVIDED.release()
end
