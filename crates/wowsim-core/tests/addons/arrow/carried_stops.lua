local P, frame = Player, ARROW_FRAME
WowCompanionNavKnown, WALK_MODE = {}, "corner"
Maps[3000].north0, Maps[3000].west0 = 100, 0
AIMX, AIMY, CORNER = 100, 0, { x = 50, y = 10 }
STEER_AT, STEER_FN = 2, nil
local heights = 0
Harvest = { Height = function(done) heights = heights + 1 done(5) return true end }
local function settle()
    local prev
    for _ = 1, 60 do
        frame:OnUpdate(1/60)
        RunJobs()
        if #Jobs == 0 then
            local _, x, y = WC.Arrow.At()
            local r = ROUTES[#ROUTES]
            local sig = table.concat({ tostring(x), tostring(y), tostring(r and r.lines ~= false), heights }, ":")
            if sig == prev then return end
            prev = sig
        else
            prev = nil
        end
    end
    error("carried_stops did not settle within 60 frames")
end
local function onWay()
    local _, x, y = WC.Arrow.At()
    return x == 50 and y == 10 and ROUTES[#ROUTES].lines ~= false
end

-- 1. Walk then stop on one's own feet (position changes on the stop frame as speed hits 0)
P.cont, P.north, P.west, P.speed, P.run, P.taxi = 1, 0, 0, 7, 7, false
PROVIDED.aim(3000, 0, 0, "stop")
settle()
assert(onWay(), "14: initial way not shown")
local h0, r0 = heights, #ROUTES
P.north = 2
frame:OnUpdate(1/60) -- still walking (speed 7)
P.north, P.speed = 2.1, 0 -- stopped on own feet: moved from 2 to 2.1, speed now 0
frame:OnUpdate(1/60)
assert(ROUTES[#ROUTES].lines, "14: stopping on own feet wiped the shown way")
assert(#ROUTES == r0, "14: stopping on own feet cleared or redrew the route")
frame:OnUpdate(1/60) -- still standing still
RunJobs()
assert(onWay() and heights == h0, "14: stopping on own feet triggered a carried height replan")

-- 2. Walk onto a moving boat and stop: stop frame is NOT carried, next frame moving at speed 0 IS carried
P.north, P.speed = 3, 7
frame:OnUpdate(1/60)
P.north, P.speed = 3.1, 0 -- stop frame
frame:OnUpdate(1/60)
assert(ROUTES[#ROUTES].lines, "14: stop frame before boat motion counted as carried")
P.north, P.speed = 4.0, 0 -- moved again while speed stayed 0: a slip on a slope or a landing does this
frame:OnUpdate(1/60)      -- for a frame or two (clips 326 and 328, 2026-12-08), so it is not yet carried
assert(ROUTES[#ROUTES].lines, "14: one frame of motion with speed 0 wiped the way (a slip, not a boat)")
for i = 1, 31 do P.north = 4.0 + i * 0.3 frame:OnUpdate(1/60) end -- half a second of it: a boat or a lift
assert(ROUTES[#ROUTES].lines == false, "14: boat/lift motion with speed 0 did not wipe the way")
-- Boat stops at dock -> replans with height
local h1 = heights
settle()
assert(onWay() and heights == h1 + 1, "14: stopping after boat/lift did not replan with height")

-- 3. Loading screen with zero OnUpdate frames between enabled and disabled while walking
P.north, P.speed = 5, 7
frame:OnUpdate(1/60)
local h2 = heights
frame:OnEvent("LOADING_SCREEN_ENABLED")
assert(ROUTES[#ROUTES].lines == false, "14: LOADING_SCREEN_ENABLED did not wipe the way")
frame:OnEvent("LOADING_SCREEN_DISABLED")
settle()
assert(onWay() and heights == h2 + 1, "14: LOADING_SCREEN_DISABLED did not replan with height")

-- 4. PLAYER_LEAVING_WORLD -> LOADING_SCREEN_DISABLED
local h3 = heights
frame:OnEvent("PLAYER_LEAVING_WORLD")
assert(ROUTES[#ROUTES].lines == false, "14: PLAYER_LEAVING_WORLD did not wipe the way")
frame:OnEvent("LOADING_SCREEN_DISABLED")
settle()
assert(onWay() and heights == h3 + 1, "14: PLAYER_LEAVING_WORLD end did not replan with height")

-- 5. Continent change while moving (speed > 0) counts as carried
P.speed = 7
frame:OnUpdate(1/60)
local h4 = heights
P.cont = 0
frame:OnUpdate(1/60)
assert(ROUTES[#ROUTES].lines == false, "14: continent change while moving did not wipe the way")
P.cont = 1
settle()
assert(onWay() and heights == h4 + 1, "14: returning from continent change did not replan with height")

Harvest = nil
PROVIDED.release()
