local T = WC.Travel
local hold = {}
local function loc(c, x, y, z, ze)
    while not T.Load(c, x, y, hold) do end
    return T.Locate(c, x, y, z, nil, ze)
end

-- 1. Real-ground curved WMO & canopy-masked terrain points must resolve exact (not off, not nowhere)
local good = {
    { 1, 1951.2, -4690.5, 25.7, 1.05, "Orgrimmar VoH bowl p7247" },
    { 1, 1954.2, -4717.7, 37.3, 1.05, "Orgrimmar VoH slope p6813" },
    { 1, 1663.0, -4400.1, 19.4, 1.05, "Orgrimmar VoS plaza p1833" },
    { 1, 1644.3, -4286.5, 32.2, 1.05, "Orgrimmar mound dome p2877" },
    { 1, 1552.7, -4414.2,  9.0, 1.05, "Orgrimmar gate tri p6317" },
    { 1, 5586.6, -3604.0, 1581.4, 2.60, "Mount Hyjal canopy-masked hill p1169" },
    { 1, 5244.1, -3551.9, 1597.7, 2.60, "Mount Hyjal canopy-masked hill p2956" },
}
for _, g in ipairs(good) do
    local at, why = loc(g[1], g[2], g[3], g[4], g[5])
    assert(at, ("M8 real-ground miss at %s: %s"):format(g[6], tostring(why)))
end

-- 2. A height far from every floor (on bare terrain, over a flat floor, midair in a gap, a zeppelin, a lift) is
-- never refused since the height tolerance went (round 5: a measured height's error is a standard deviation,
-- so any multiple of it is a picked number): it stands on the floor nearest it, T.Locate's one rule, Detour's
-- findNearestPoly (the polygon over it whose height less a climb is least), or two as near are "floors"
local CS, CH, CLIMB = 1600 / 3 / 1024, .25, 1.5
local bad = {
    { 1, -6827.1,   758.5,  46.891, nil,  "Silithus bare terrain +2.89yd" },
    { 1,  1896.0, -4607.0,  38.0,   nil,  "VoH flat bridge +4.1yd above deck" },
    { 1,  1663.0, -4400.1,   8.0,   1.05, "Midair between Cleft (-3) and VoS (19)" },
    { 1,  1480.5, -4812.5,  82.8,   3.97, "Durotar zeppelin midair" },
    { 1, -1285.4,   188.0, 108.6,   0.78, "Thunder Bluff elevator shaft midair" },
}
-- (off the mesh only by the same rule: the point nearest on a polygon that does not hold it, straight-line, is
-- nearer than every floor holding it is, less a climb)
local function nearer(c, x, y, z, at)
    local A = T.Mesh.adt(c, T.Maps[c], T.TileAt(x, y), hold, true)
    assert(type(A) == "table", "the point's ADT unread")
    local px, pz = (y - A.y0) / CS, (x - A.x0) / CS
    local floor = math.huge
    for p = 1, A.np do
        if T.Mesh.holds(A, p, px, pz) then
            floor = math.min(floor, math.max(0, math.abs(T.Mesh.heightAt(A, p, px, pz) * CH - z) - CLIMB))
        end
    end
    local B = T.Mesh.adt(c, T.Maps[c], at.a, hold, true)
    local sx, sz = (at.y - B.y0) / CS, (at.x - B.x0) / CS
    local h = T.Mesh.heightAt(B, at.p, sx, sz) * CH
    return math.sqrt((at.x - x) ^ 2 + (at.y - y) ^ 2 + (h - z) ^ 2) < floor
end
for _, b in ipairs(bad) do
    local at, why = loc(b[1], b[2], b[3], b[4])
    assert(at or why == "floors", ("M8 %s refused: %s"):format(b[6], tostring(why)))
    assert(not (at and at.gap) or nearer(b[1], b[2], b[3], b[4], at), ("M8 %s beside the mesh, a floor nearer"):format(b[6]))
    if at then
        local A = hold[b[1] * 4096 + at.a]
        local px, pz = (b[3] - A.y0) / CS, (b[2] - A.x0) / CS
        local function off(p) return math.max(0, math.abs(T.Mesh.heightAt(A, p, px, pz) * CH - b[4]) - CLIMB) end
        for p = 1, A.np do
            if T.Mesh.holds(A, p, px, pz) then
                assert(off(at.p) <= off(p), ("M8 %s on p%d, p%d nearer"):format(b[6], at.p, p))
            end
        end
    end
end

-- 3. Orgrimmar Valley of Strength <-> Valley of Honor (c141 <-> c202421) routes cleanly both ways
local spd = { run = 14, swim = 4.72 }
local vos = { c = 1, x = 1629.0, y = -4373.0, z = 31.2 }
local voh = { c = 1, x = 1951.2, y = -4690.5, z = 25.7 }
local function plan(a, b)
    local job = T.Plan(a, b, function() return false end, spd, {}, "Horde")
    while not job.Step(function() return true end) do end
    return job.legs, job.reason
end
local l1, w1 = plan(vos, voh)
assert(l1, "Orgrimmar VoS -> VoH failed: " .. tostring(w1))
local l2, w2 = plan(voh, vos)
assert(l2, "Orgrimmar VoH -> VoS failed: " .. tostring(w2))
