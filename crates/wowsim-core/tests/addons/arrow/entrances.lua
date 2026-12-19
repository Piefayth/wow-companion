local T = WC.Travel
local D = T.Data
local spd = { run = 14, swim = 4.72 }
local function solve(from, to, side)
    local job = T.Plan(from, to, function() return true end, spd, {}, side)
    while not job.Step(function() return true end) do end
    return job.legs, job.reason
end
local function hasLift(legs, lid)
    for _, l in ipairs(legs or {}) do
        if l.kind == "lift" and l.transfer == lid then return true end
    end
    return false
end

local hold={}
-- 1. Ironforge -> Gnomeregan underground (ent 90, comp 31789) rides elevator 80023
local ifn = D.nodes[6]
local legs_g, why_g = solve({c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z}, {c=90, x=0, y=0}, "Alliance")
assert(legs_g and hasLift(legs_g, 80023), "IF -> Gnomeregan did not use elevator 80023: " .. tostring(why_g))
-- Reverse: Gnomeregan underground -> Ironforge
local gbot = D.entrances[90]
local legs_gb, why_gb = solve({c=gbot.c,x=gbot.x,y=gbot.y,z=gbot.z}, {c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z}, "Alliance")
assert(legs_gb and hasLift(legs_gb, 80023), "Gnomeregan -> IF did not use elevator 80023: " .. tostring(why_gb))

for _,mid in ipairs({43,129,229,349}) do
    local e=assert(D.entrances[mid])
    while not T.Load(e.c,e.x,e.y,hold) do end
    local at=assert(T.Locate(e.c,e.x,e.y,assert(e.z)))
    assert(at.a and at.p)
end

-- Cross-zone entrance routes
local cases = {
    { 34, 2, "Alliance" },   -- Stormwind Stockade
    { 189, 11, "Horde" },    -- Scarlet Monastery
    { 230, 2, "Alliance" },  -- Blackrock Depths
    { 289, 11, "Horde" },    -- Scholomance
    { 329, 11, "Horde" },    -- Stratholme
    { 389, 23, "Horde" },    -- Ragefire Chasm
}
for _, tc in ipairs(cases) do
    local mid, nid, side = tc[1], tc[2], tc[3]
    local s = D.nodes[nid]
    local legs, why = solve({c=s.c,x=s.x,y=s.y,z=s.z}, {c=mid, x=0, y=0}, side)
    assert(legs, ("Entrance %d failed from n%d: %s"):format(mid, nid, tostring(why)))
end

local manifest=...
local function classified(group,id)
    local entry=manifest[group][tostring(id)]
    assert(entry and entry.evidence and entry.evidence~="",group.." "..id)
end
for id in pairs(D.transports) do classified("transports",id) end
for id in pairs(D.lifts) do classified("lifts",id) end
for a,links in pairs(D.flights) do
    for b in pairs(links) do
        if not (D.flights[b] and D.flights[b][a]) then classified("asymmetric_flights",a.."->"..b) end
    end
end
