local p = Player
p.cont, p.north, p.west, p.speed, p.run = 1, 0, 0, 7, 7
Maps[3000] = { name = "Foot", cont = 1, north0 = 50, west0 = 0 }
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
local words; for _, w in ipairs(Made) do if w.kind == "FontString" then words = w break end end
local goal = { x = 50, y = 0, c = 1 }
local here = { c = 1, a = 0, p = 0 }
-- FOOT: what T.Locate says (nil: the place); a load reads (READS: ends with the ground read) after three calls
local loads, reads, outcome = 0, 0, "walk"
FOOT, READS = nil, false
WC.Travel = {
    Data = { nodes = {} }, NO_FOOTING = "no mapped footing here", NO_WALK_MAP = "no walking map here",
    Locate = function() if FOOT then return nil, FOOT end return here end,
    Footing = function() return function()
        loads = loads + 1
        if loads % 3 ~= 0 then return false end
        reads = reads + 1
        if READS then FOOT = nil end
        return true
    end end,
    Steer = function(walk, at, x, y)
        if y ~= 0 or not walk.path then return nil end
        return goal.x, goal.y, math.abs(goal.x - x), false, 2, 1
    end,
    Plan = function()
        if outcome == "none" then return { Step = function() return true end, reason = WC.Travel.NO_FOOTING } end
        if outcome == "hearth" then
            return { Step = function() return true end,
                legs = { { kind = "jump", name = "Hearthstone", to = goal, seconds = 10 } } }
        end
        local path = { { x = p.north, y = p.west }, goal }
        return { Step = function() return true end, legs = { { kind = "walk", to = goal, path = path, walk = { path = path } } } }
    end,
}
local a
-- a frame, then the runner: "Finding direction..." only with a job of the aim's toward an answer queued, and
-- never while a way is shown
local function tick()
    ARROW_FRAME:OnUpdate(1/60)
    if words:GetText() == "Finding direction..." then
        assert(a.footing or a.search or a.continue or a.pending or a.floorQuery,
            "Finding direction... with nothing queued (why " .. tostring(a.why) .. ")")
        assert(not WC.Arrow.At() and not ROUTES[#ROUTES].lines)
    end
    RunJobs()
end
local function settle()
    local prev
    for _ = 1, 60 do
        tick()
        if #Jobs == 0 and not (a.search or a.continue or a.pending or a.footing) then
            local r = ROUTES[#ROUTES]
            local sig = table.concat({
                tostring(a.way ~= nil), tostring(a.way and a.way.hx), tostring(a.way and a.way.walks),
                tostring(a.none), tostring(words:GetText()), tostring(r and r.lines ~= false), tostring(FOOT),
            }, ":")
            if sig == prev then return end
            prev = sig
        else
            prev = nil
        end
    end
    error("footing_and_drawn did not settle within 60 frames")
end
PROVIDED.aim(3000, 0, 0, "Foot")
for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
settle()
assert(a.way and a.way.hx == 50 and ROUTES[#ROUTES].lines, "no way drawn")
-- the ground let go under a way shown: loaded, and a load that ended with it still unread asked again
FOOT, p.north = "unread", 10
for i = 1, 4 do tick() end
assert(words:GetText() == "Finding direction..." and reads >= 2, words:GetText())
READS = true
settle()
assert(FOOT == nil and words:GetText():match("^40 yd"), "a read footing did not steer: " .. tostring(words:GetText()))
-- no load changes it: the words say why, and nothing is asked again
FOOT, p.north = "unreadable", 25
local before = loads
settle()
assert(loads == before and words:GetText() == "walking map unreadable here", words:GetText())
FOOT = "no map"
tick()
assert(loads == before and words:GetText() == "no walking map here", words:GetText())
-- with no way (no mapped footing): unread asked until read, then planned from it
FOOT, READS = nil, false
PROVIDED.release()
outcome = "none"
PROVIDED.aim(3000, 0, 0, "Foot")
for i = 1, 60 do local k, v = debug.getupvalue(WC.Arrow.Display, i); if k == "aim" then a = v; break end end
settle()
assert(a.none == "no mapped footing here" and not a.way, tostring(a.none))
FOOT, reads = "unread", 0
for i = 1, 4 do tick() end
assert(reads >= 2, "an unread footing with no way was not asked again: " .. reads)
outcome, READS = "walk", true
settle()
assert(FOOT == nil and a.way and ROUTES[#ROUTES].lines, "the footing read planned no way")
-- a replan answering with the hearth: the walk it replaces is no longer drawn
outcome = "hearth"
p.west = 5 -- off the corridor: planned again
settle()
assert(a.way and a.way.walks == 0 and words:GetText() == "Cast Hearthstone", tostring(words:GetText()))
assert(ROUTES[#ROUTES].lines == false, "the hearth left the replaced walk drawn")
PROVIDED.release()
