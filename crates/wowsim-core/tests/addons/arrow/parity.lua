local T = WC.Travel
local D = T.Data
local excluded={[0]="n36",[1]="n2930",[2991]="n3361"}
for _, c in ipairs({0, 1, 2991}) do
    while T.WalkMaps(c) == true do end
    local m = assert(T.Maps[c])
    local hold = {}
    assert(not m.places[excluded[c]])
    if c==0 then assert(m.fixed:byte(24207+1)~=2) end
    for pid, entry in pairs(m.places) do
        assert(m.fixed:byte(entry[4]+1)==2,pid.." cannot be walked")
        local x, y, z = entry[1], entry[2], entry[3] or nil
        while not T.Load(c, x, y, hold) do end
        local at, why = T.Locate(c, x, y, z)
        assert(at, ("place %s on c=%d failed Locate: %s"):format(pid, c, tostring(why)))
        local comp = hold[c * 4096 + at.a].pc[at.p]
        assert(entry[4] == comp, ("place %s parity mismatch: packed=%s runtime=%s"):format(pid, tostring(entry[4]), tostring(comp)))
    end
end
-- (the Eastern Kingdoms' main component: the one most of its places stand on)
local count, main = {}, nil
for _, entry in pairs(T.Maps[0].places) do count[entry[4]] = (count[entry[4]] or 0) + 1 end
for comp, n in pairs(count) do if not main or n > count[main] then main = comp end end
assert(T.Maps[0].places["n84"][4] == main, "n84 must resolve to the Eastern Kingdoms' main component")

-- 2. Orgrimmar Valley of Strength warped 6-gon over Cleft of Shadow: each measured point stands exactly on the
-- plaza, a floor within a climb of its height (the Cleft lies under it), one component; heights off every floor
-- (10 between the Cleft and the plaza, 26 over it) stand on the floor nearest them (T.Locate's rule)
local hold1, CS, CH, CLIMB, plaza = {}, 1600 / 3 / 1024, .25, 1.5, nil
local function height(at, x, y)
    local A = hold1[4096 + at.a]
    return T.Mesh.heightAt(A, at.p, (y - A.y0) / CS, (x - A.x0) / CS) * CH, A
end
for _, pt in ipairs({
    {1657.4, -4417.0, 16.5},
    {1650.9, -4407.2, 16.9},
    {1644.3, -4408.6, 16.9},
}) do
    while not T.Load(1, pt[1], pt[2], hold1) do end
    local at, why = T.Locate(1, pt[1], pt[2], pt[3])
    assert(at, ("Orgrimmar plaza (%.1f,%.1f,%.1f) failed: %s"):format(pt[1], pt[2], pt[3], tostring(why)))
    local h, A = height(at, pt[1], pt[2])
    assert(math.abs(h - pt[3]) <= CLIMB, ("Orgrimmar plaza (%.1f,%.1f) on a floor at %.2f"):format(pt[1], pt[2], h))
    plaza = plaza or A.pc[at.p]
    assert(A.pc[at.p] == plaza, "Orgrimmar plaza points on two components")
end
-- (the plaza holds the point, just shown: on the mesh, never off it)
for _, z in ipairs({10.0, 26.0}) do
    local at, why = T.Locate(1, 1657.4, -4417.0, z)
    assert(at or why == "floors", ("z=%.1f: %s"):format(z, tostring(why)))
    if at then
        local A = hold1[4096 + at.a]
        local px, pz = (-4417.0 - A.y0) / CS, (1657.4 - A.x0) / CS
        local function off(p) return math.max(0, math.abs(T.Mesh.heightAt(A, p, px, pz) * CH - z) - CLIMB) end
        for p = 1, A.np do
            if T.Mesh.holds(A, p, px, pz) then assert(off(at.p) <= off(p), ("z=%.1f on p%d, p%d nearer"):format(z, at.p, p)) end
        end
    end
end

-- 3. Wired Classic transports (292, 293, 301; t295 superseded by 3-stop t11167) & Menethil South Pier passage
for _, tid in ipairs({292, 293, 301}) do
    local tr = D.transports[tid]
    assert(tr and tr.docks and #tr.docks == 2, "transport " .. tid .. " missing docks")
end
local more = function() return true end
local aub, rut = D.nodes[26], D.nodes[27]
local plan = T.Plan({c=aub.c,x=aub.x,y=aub.y,z=aub.z}, {c=rut.c,x=rut.x,y=rut.y,z=rut.z},
    function() return false end, {run=7, swim=4.72}, {}, "Alliance")
while not plan.Step(more) do end
assert(plan.legs, "Auberdine -> Rut'theran failed: " .. tostring(plan.reason))
local rode293 = false
for _, l in ipairs(plan.legs) do
    if l.kind == "ride" and l.transport == 293 then rode293 = true end
end
assert(rode293, "Auberdine -> Rut'theran did not use boat 293")

local men, the = D.nodes[7], D.nodes[32]
local p2 = T.Plan({c=men.c,x=men.x,y=men.y,z=men.z}, {c=the.c,x=the.x,y=the.y,z=the.z},
    function() return false end, {run=7, swim=4.72}, {}, "Alliance")
while not p2.Step(more) do end
assert(p2.legs, "Menethil -> Theramore failed: " .. tostring(p2.reason))
local rode292 = false
for _, l in ipairs(p2.legs) do
    if l.kind == "ride" and l.transport == 292 then rode292 = true end
end
assert(rode292, "Menethil -> Theramore did not use boat 292")
