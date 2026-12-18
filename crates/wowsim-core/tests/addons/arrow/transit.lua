local T = WC.Travel
local D = T.Data
local p = Player
local hold = {}

-- 1. Stacked-floor T.Locate ("floors" instead of stale "nowhere" on Orgrimmar p3486 -> p3480)
while not T.Load(1, 1673.03, -4306.88, hold) do end
local prev3486 = T.Locate(1, 1672.98, -4307.00, 58.31)
assert(prev3486, "org prev3486 setup")
local at115, why115 = T.Locate(1, 1673.03, -4306.88, nil, prev3486)
assert(at115 or why115 == "floors", "M9 stacked-floor transition returned stale: " .. tostring(why115))

-- 2. Elevated Stormwind balcony (p1237 at z=106.66) remains reachable over bare ground below
while not T.Load(0, -8859.15, 533.33, hold) do end
local swBalc, swWhy = T.Locate(0, -8859.15, 533.33, 106.66, nil, 0.1)
assert(swBalc, "M9 Stormwind balcony blocked by rejectedGround: " .. tostring(swWhy))

-- 3. Ironforge Great Forge off-mesh wasComp continuity (stays on its component)
while not T.Load(0, -4827.40, -1156.06, hold) do end
local ifPrev = T.Locate(0, -4827.19, -1156.18, 502.25)
assert(ifPrev, "IF prev setup")
local ifNext = T.Locate(0, -4827.40, -1156.06, nil, ifPrev)
assert(ifNext and hold[ifNext.a].pc[ifNext.p] == hold[ifPrev.a].pc[ifPrev.p],
    "M9 Ironforge off-mesh jumped across components")

-- 4. Multi-modal transit lifecycles: plan -> carried/loading -> disembark -> immediate re-plan & steer
local function dockPt(tr, k) local d = D.transports[tr].docks[k]; return {c=d.c, x=d.x, y=d.y, z=d.z} end
local function liftPt(id, k) local s = D.transfers[id].stops[k]; return {c=s.c, x=s.x, y=s.y, z=s.z} end
local transits = {
    -- { name, side, fromPt, landPt, goalPt, expectKind }
    { "boat_t292", "Alliance",
      {c=0, x=-3792.26, y=-783.29, z=9.06},
      dockPt(292, 2),
      {c=1, x=-3828.0,  y=-4517.0, z=10.6}, "ride" },
    { "zeppelin_t302", "Horde",
      {c=1, x=1629.0,  y=-4373.0, z=31.2},
      dockPt(302, 2),
      {c=0, x=1630.0,  y=240.0,   z=62.0}, "ride" },
    { "tram_176080", "Alliance",
      {c=0, x=-8832.77, y=478.62,  z=109.62},
      liftPt(176080, 2),
      {c=0, x=-4821.78, y=-1155.44, z=502.21}, "lift" },
    { "tb_lift", "Horde",
      {c=1, x=-1556.6, y=145.3, z=-7.9},
      liftPt(4171, 1),
      {c=1, x=-1197.21, y=29.71, z=176.95}, "lift" },
    { "uc_elevator", "Horde",
      {c=0, x=1630.0,  y=240.0,  z=62.0},
      liftPt(20649, 2),
      {c=0, x=1586.0,  y=240.0,  z=-52.1}, "lift" },
    { "1k_needles_lift", "Horde",
      {c=1, x=-4660.73, y=-1852.71, z=85.7},
      liftPt(11899, 2),
      {c=1, x=-5020.0,  y=-2150.0,  z=nil}, "lift" },
}
for _, tc in ipairs(transits) do
    local name, side, fromPt, landPt, goalPt, expectKind = tc[1], tc[2], tc[3], tc[4], tc[5], tc[6]
    while not T.Load(fromPt.c, fromPt.x, fromPt.y, hold) do end
    while not T.Load(landPt.c, landPt.x, landPt.y, hold) do end
    while not T.Load(goalPt.c, goalPt.x, goalPt.y, hold) do end
    -- Phase 1: pre-boarding plan includes expected transit kind
    local j1 = T.Plan(fromPt, goalPt, nil, {run=14, swim=4.72}, {}, side)
    while not j1.Step(function() return true end) do end
    assert(j1.legs, "M9 transit " .. name .. " pre-board failed: " .. tostring(j1.reason))
    local sawKind = false
    for _, l in ipairs(j1.legs) do if l.kind == expectKind then sawKind = true end end
    assert(sawKind, "M9 transit " .. name .. " did not use " .. expectKind)
    -- Phase 2: post-disembark re-plan from landing pad solves cleanly and steers immediately
    local la = T.Locate(landPt.c, landPt.x, landPt.y, landPt.z)
    assert(la, "M9 transit " .. name .. " disembark locate failed")
    local j2 = T.Plan(
        {c=landPt.c, x=landPt.x, y=landPt.y, z=landPt.z, a=la.a, p=la.p, dataset=la.dataset},
        goalPt, nil, {run=14, swim=4.72}, {}, side)
    while not j2.Step(function() return true end) do end
    assert(j2.legs and j2.legs[1].kind == "walk", "M9 transit " .. name .. " post-disembark failed: " .. tostring(j2.reason))
    local cx, cy = T.Steer(j2.legs[1].walk, la, landPt.x, landPt.y)
    assert(cx and cy, "M9 transit " .. name .. " post-disembark steer failed")
end
