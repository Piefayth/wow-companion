local T = WC.Travel
local D = T.Data
local hold = {}

-- 1. Razorfen Downs WMO 109496, portal 1. The corpse point at 48 is below the entrance.
local rfd = D.entrances[129]
assert(rfd and rfd.x==-4661.58434 and rfd.y==-2530.36567 and rfd.z==81.97356, "RFD threshold")
while not T.Load(rfd.c, rfd.x, rfd.y, hold) do end
local atRfd, whyRfd = T.Locate(rfd.c, rfd.x, rfd.y, rfd.z)
assert(atRfd, "M10 RFD exact locate failed: " .. tostring(whyRfd))

-- 2. VESSEL_SPEED=30 makes t11167 N-stop Menethil -> Auberdine & Auberdine -> Southshore take the boat cleanly
local function node(id) local n = D.nodes[id] return {c=n.c, x=n.x, y=n.y, z=n.z} end
local allH = function(id) local n = D.nodes[id] return n and (n.side == "H" or n.side == "B") end
local allA = function(id) local n = D.nodes[id] return n and (n.side == "A" or n.side == "B") end

local checks = {
    {"t11167_menethil_auberdine", node(7), node(26), "Alliance", nil, "ride"},
    {"t11167_auberdine_southshore", node(26), node(14), "Alliance", nil, "ride"},
    {"t11391_steamwheedle_powderfuse", node(40), {c=0, x=-8229.30, y=-5786.79, z=6.25}, "Horde", nil, "ride"},
    {"moonglade_n63_tb_oneway", {c=1, x=7785.5, y=-2403.5, z=489.56}, node(22), "Horde", allH, "flight"},
    {"if_gnomeregan_lift", node(6), {c=90, x=0, y=0}, "Alliance", nil, "lift"},
    {"uc_sm_ent189", node(11), {c=189, x=0, y=0}, "Horde", allH, "lift"},
    {"silithus_uc_xcont", node(72), node(11), "Horde", allH, "ride"},
    {"if_brd_ent230", node(6), {c=230, x=0, y=0}, "Alliance", allA, "flight"},
}
local peakBetween, peakStep = 0, 0
for _, tc in ipairs(checks) do
    local label, src, dst, side, kfn, expectKind = tc[1], tc[2], tc[3], tc[4], tc[5], tc[6]
    local whole, sliced, stats = planPair(src, dst, side, kfn)
    peakBetween = math.max(peakBetween, stats.peak_between_polls)
    peakStep = math.max(peakStep, stats.peak_step)
    assert(#whole == #sliced and whole.seconds == sliced.seconds, "M10 " .. label .. " sliced vs unsliced mismatch")
    local saw = false
    for i, leg in ipairs(whole) do
        assert(leg.kind == sliced[i].kind, "M10 " .. label .. " leg kind drift")
        if leg.kind == expectKind then saw = true end
        assert(not (i > 1 and leg.kind == "flight" and whole[i-1].kind == "flight"),
            "M10 " .. label .. " flight->flight chain")
    end
    assert(saw, "M10 " .. label .. " missing expected " .. expectKind)
end
return { peak_between_polls = peakBetween, peak_step = peakStep }
