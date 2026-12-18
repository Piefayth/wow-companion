local T, D = WC.Travel, WC.Travel.Data
-- The pacing, each frame (Background's one deadline, WC.SLICE, for every job it serves): a load or an inflate (the
-- units the maps' reads are cut into) runs only after its job's more() said there was time, one between two
-- askings; once more() says no, that job asks and does nothing more; and a load, which cannot be cut, is the first
-- of Travel's work in its frame, whichever job did the rest.
local G, loads = T.Game, {}
local load, inflate, worked = G.LoadAddOn, G.Inflate, T.Worked
local frame, running, broken
local function unit(kind)
    if not running then return end
    if running.refused then broken = broken or kind .. " after more() said no" end
    running.units = running.units + 1
    if running.units > 1 then broken = broken or "two units between askings: " .. kind end
end
function T.Worked(...) if frame then frame.worked = true end return worked(...) end
function G.LoadAddOn(...)
    if frame and frame.worked then broken = broken or "a load after other work of its frame" end
    unit("a load")
    local t = debugprofilestop()
    local ok = load(...)
    loads[#loads + 1] = debugprofilestop() - t
    return ok
end
function G.Inflate(...) unit("an inflate") return inflate(...) end
local function node(id) local n = D.nodes[id] return {c=n.c, x=n.x, y=n.y, z=n.z} end
local allH = function(id) local n = D.nodes[id] return n and (n.side == "H" or n.side == "B") end
-- a plan as its caller steps it (Arrow.lua's background(), Route.lua's run): a coroutine resumed once a turn,
-- its more() the turn's deadline
local plans = {}
local function queue(label, from, to, urgent, combat)
    local p, stop = { label = label }
    local function more()
        if p.refused then broken = broken or label .. " asked again after more() said no" end
        local yes = debugprofilestop() < stop
        p.units, p.refused = 0, not yes
        return yes
    end
    local co = coroutine.create(function()
        local job = T.Plan(from, to, allH, {run=14, swim=4.72}, {}, "Horde")
        while not job.Step(more) do coroutine.yield() end
        p.job = job
    end)
    WC.Background(function(deadline)
        stop, running, p.units, p.refused = deadline, p, 0, false
        local ok, err = coroutine.resume(co)
        running = nil
        assert(ok, err)
        return coroutine.status(co) == "dead"
    end, nil, urgent, combat)
    plans[#plans + 1] = p
end
queue("the arrow's search", node(72), node(11), true, true)
queue("a route's quote", node(23), node(22))
local runner, frames = WC.Kept("Background").runner, 0
while runner:IsShown() do
    frame, frames = {}, frames + 1
    runner.OnUpdate(runner)
    frame = nil
    assert(frames < 1e6, "the plans never finished")
end
for _, p in ipairs(plans) do assert(p.job and p.job.legs, p.label .. ": " .. tostring(p.job and p.job.reason)) end
assert(not broken, "paced wrong: " .. tostring(broken))
table.sort(loads)
print(string.format("ok   slices paced: two plans in %d frames; %d loads, the slowest %.2f ms", frames, #loads,
    loads[#loads] or 0))
