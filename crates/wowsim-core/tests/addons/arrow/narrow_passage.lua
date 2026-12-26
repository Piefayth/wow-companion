ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
local T = WC.Travel
local D = T.Data
local function tick()
    ARROW_FRAME:OnUpdate(1/60)
    RunJobs()
    ARROW_FRAME:OnUpdate(1/60)
end
local function check(idx, rev, speed)
    local link = D.passages[idx]
    local a, b = link.stops[rev and 2 or 1], link.stops[rev and 1 or 2]
    local dx, dy = b.x - a.x, b.y - a.y
    local len = math.sqrt(dx * dx + dy * dy)
    local ux, uy = dx / len, dy / len
    local hold = {}
    while not T.Load(a.c, a.x, a.y, hold) do end
    while not T.Load(b.c, b.x, b.y, hold) do end
    local bat = assert(T.Locate(b.c, b.x, b.y, b.z), "no exit contact for passage " .. idx)
    -- Pick a reachable point on the outgoing surface past the exit lip (beyond link.halfWidth).
    local step = speed / 60
    local gx, gy
    for _, dist in ipairs({ 2.0, 1.0, 0.5, step + 0.05 }) do
        local tx, ty = b.x + ux * dist, b.y + uy * dist
        local open = T.Sight(b.c, bat, b.x, b.y, tx, ty)
        if open then gx, gy = tx, ty break end
    end
    assert(gx, "no reachable outgoing goal for passage " .. idx)
    Maps[3000] = { cont = a.c, north0 = gx, west0 = gy, name = "passage-" .. idx }
    Player.cont, Player.north, Player.west, Player.speed, Player.run = a.c, a.x, a.y, speed, speed
    Harvest = { Height = function(done) done(a.z, .01) return true end }
    PROVIDED.aim(3000, 0, 0, "p" .. idx, { z = b.z })
    local aim
    -- (until the plan is drawn, or none can be, or it waits for exact footing: the maps it reads load a part a frame)
    repeat tick() aim = WC.Arrow.Display() until aim and (aim.way and aim.way.legs or aim.none or aim.gapSince)
    assert(aim and aim.way and aim.way.passage and aim.way.passage.to.passage == idx,
        "passage " .. idx .. " did not plan through link" .. (aim and aim.gapSince and ": waits for footing (nowhere)" or ""))
    local origLegs = aim.way.legs
    -- Step along the passage axis at 60 Hz until past b onto the outgoing surface.
    local s = 0
    local handedOff = false
    for f = 1, math.ceil((len + step * 2) / step) + 2 do
        s = s + step
        local nx, ny = a.x + ux * s, a.y + uy * s
        if s > len and not T.Sight(b.c, bat, b.x, b.y, nx, ny) then break end
        Player.north, Player.west = nx, ny
        Harvest.Height = function(done) return false, "busy" end
        ARROW_FRAME:OnUpdate(1/60)
        local cur, mode, angle = WC.Arrow.Display()
        assert(mode == "route" and angle ~= nil,
            ("passage %d (rev=%s speed=%g) blank frame at s=%.3f (len=%.2f, hw=%.2f): why=%s replan=%s"):format(
                idx, tostring(rev), speed, s, len, link.halfWidth, tostring(cur and cur.planWhy), tostring(cur and cur.replan ~= nil)))
        assert(cur.way.legs == origLegs,
            ("passage %d (rev=%s speed=%g) replanned (%s) instead of handing off"):format(idx, tostring(rev), speed, tostring(cur.way.reason)))
        RunJobs()
        if not cur.way.passage then
            handedOff = true
            break
        end
    end
    assert(handedOff, ("passage %d (rev=%s speed=%g) never handed off to outgoing walk"):format(idx, tostring(rev), speed))
    PROVIDED.release()
end
-- the narrow passages: a tenth of a yard either side of their line or less
NARROW = 0
for idx, link in ipairs(D.passages) do
    if link.halfWidth <= .1 then
        NARROW = NARROW + 1
        for _, rev in ipairs({ false, true }) do
            check(idx, rev, 7)
            check(idx, rev, 14)
        end
    end
end
