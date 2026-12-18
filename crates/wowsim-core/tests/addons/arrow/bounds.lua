local T = WC.Travel
local D = T.Data
local more = function() return true end
-- 1. WalkFrom boundOnly pre-probe + resume exactness
local a = {c=0, x=-9462.0, y=62.0, z=56.0}
local b = {c=0, x=D.nodes[2].x, y=D.nodes[2].y, z=D.nodes[2].z}
local src = T.WalkFrom(a, {run=14, swim=4.72}, nil, "level")
local bnd = src.To(b, true, 45.0)
while not bnd.Step(more) do end
assert(bnd.bound and bnd.bound > 45.0, "expected lower bound > 45s")
local resumed = src.To(b)
while not resumed.Step(more) do end
local fresh = T.WalkFrom(a, {run=14, swim=4.72}, nil, "level").To(b)
while not fresh.Step(more) do end
assert(resumed.seconds and math.abs(resumed.seconds - fresh.seconds) < 1e-6,
    ("resumed %.6f ~= fresh %.6f"):format(resumed.seconds or -1, fresh.seconds or -1))
src.Close()

-- 2. Sliced vs unsliced determinism + reverse goalSrc endpoint validity on UC/Great Lift/xcont
local h_set, a_set = {}, {}
for k, v in pairs(D.nodes) do
    if v.side == "H" or v.side == "B" then h_set[k] = true end
    if v.side == "A" or v.side == "B" then a_set[k] = true end
end
local function sig(legs)
    local out = {}
    for i, l in ipairs(legs) do
        out[i] = table.concat({l.kind, tostring(l.node or l.transport or l.transfer or ""),
            l.seconds and ("%.2f"):format(l.seconds) or "-"}, ":")
    end
    return table.concat(out, "|")
end
local cases = {
    { {c=0,x=1630.0,y=240.0,z=62.0}, {c=0,x=1594.7,y=291.75,z=-41.25}, "Horde", nil },
    { {c=1,x=-4660.73,y=-1852.71,z=85.7}, {c=1,x=-4664.24,y=-1834.9,z=-43.33}, "Horde", nil },
    { D.nodes[23], D.nodes[11], "Horde", function(n) return h_set[n] end },
    { D.nodes[2], D.nodes[26], "Alliance", function(n) return a_set[n] end },
}
local peakBetween, peakStep = 0, 0
for ci, c in ipairs(cases) do
    local fr = {c=c[1].c, x=c[1].x, y=c[1].y, z=c[1].z}
    local to = {c=c[2].c, x=c[2].x, y=c[2].y, z=c[2].z}
    local whole, sliced, stats = planPair(fr, to, c[3], c[4])
    peakBetween = math.max(peakBetween, stats.peak_between_polls)
    peakStep = math.max(peakStep, stats.peak_step)
    assert(sig(whole) == sig(sliced), ("case %d sliced mismatch: %s vs %s"):format(ci, sig(whole), sig(sliced)))
    local last = whole[#whole]
    if last.kind == "walk" then
        assert(last.walk and last.walk.endpoint and last.walk.endpoint.dataset == T.Dataset(to.c),
            "case " .. ci .. " missing valid arrival endpoint")
        local p = last.path
        assert(p and #p >= 2 and math.abs(p[#p].x - to.x) < 1e-3 and math.abs(p[#p].y - to.y) < 1e-3,
            "case " .. ci .. " last walk path does not end at destination")
    end
end
return { peak_between_polls = peakBetween, peak_step = peakStep }
