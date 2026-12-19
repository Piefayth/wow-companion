local T = WC.Travel
local D = T.Data
local spd = { run = 14, swim = 4.72 }
local function solve(from, to, knows, side, speeds)
    local job = T.Plan(from, to, knows or function() return false end, speeds or spd, {}, side)
    while not job.Step(function() return true end) do end
    return job.legs, job.reason
end
local function hasRide(legs, tid, wantStop)
    for _, l in ipairs(legs or {}) do
        if l.kind == "ride" and l.transport == tid and (not wantStop or l.to.stop == wantStop) then
            return true
        end
    end
    return false
end
local function hasLift(legs, lid)
    for _, l in ipairs(legs or {}) do
        if l.kind == "lift" and l.transfer == lid then return true end
    end
    return false
end

-- 0. t295 superseded by t11167
assert(D.transports[295].docks == nil, "t295 must stay unwired (superseded by t11167)")
assert(D.transports[11167].docks and #D.transports[11167].docks == 3, "t11167 must have 3 docks")

-- 1. 3-stop t11167 (Menethil <-> Southshore Ferry <-> Auberdine)
-- Menethil -> Southshore (stop 1 -> stop 2)
local men = D.nodes[7]
local ss = D.nodes[14]
local legs_ms, why_ms = solve({c=men.c,x=men.x,y=men.y,z=men.z}, {c=ss.c,x=ss.x,y=ss.y,z=ss.z}, nil, "Alliance")
assert(legs_ms and hasRide(legs_ms, 11167, 2), "Menethil -> Southshore did not ride t11167 to stop 2: " .. tostring(why_ms))
-- Southshore -> Auberdine (stop 2 -> stop 3)
local aub = D.nodes[26]
local legs_sa, why_sa = solve({c=ss.c,x=ss.x,y=ss.y,z=ss.z}, {c=aub.c,x=aub.x,y=aub.y,z=aub.z}, nil, "Alliance")
assert(legs_sa and hasRide(legs_sa, 11167, 3), "Southshore -> Auberdine did not ride t11167 to stop 3: " .. tostring(why_sa))
-- Auberdine -> Menethil (stop 3 -> stop 1 direct)
local legs_am, why_am = solve({c=aub.c,x=aub.x,y=aub.y,z=aub.z}, {c=men.c,x=men.x,y=men.y,z=men.z}, nil, "Alliance")
assert(legs_am and hasRide(legs_am, 11167, 1), "Auberdine -> Menethil did not ride t11167 to stop 1: " .. tostring(why_am))

-- 2. t11616 (Stormwind Harbor <-> Auberdine) beats 3-stop t11167 from Stormwind
local sw = D.nodes[2]
local legs_swa, why_swa = solve({c=sw.c,x=sw.x,y=sw.y,z=sw.z}, {c=aub.c,x=aub.x,y=aub.y,z=aub.z}, nil, "Alliance")
assert(legs_swa and hasRide(legs_swa, 11616, 1), "SW -> Auberdine should ride direct t11616: " .. tostring(why_swa))
local legs_asw, why_asw = solve({c=aub.c,x=aub.x,y=aub.y,z=aub.z}, {c=sw.c,x=sw.x,y=sw.y,z=sw.z}, nil, "Alliance")
assert(legs_asw and hasRide(legs_asw, 11616, 2), "Auberdine -> SW should ride direct t11616: " .. tostring(why_asw))

-- 3. t11391 (Steamwheedle Port <-> Powderfuse Port) works for both Horde and Alliance
local pf = { c = 0, x = -8229.30, y = -5786.79, z = 6.25 }
local swp = { c = 1, x = -6931.60, y = -4936.78, z = 5.75 }
local legs_h, why_h = solve(swp, pf, nil, "Horde")
assert(legs_h and hasRide(legs_h, 11391, 2), "Horde Steamwheedle -> Powderfuse failed t11391: " .. tostring(why_h))
local legs_a, why_a = solve(pf, swp, nil, "Alliance")
assert(legs_a and hasRide(legs_a, 11391, 1), "Alliance Powderfuse -> Steamwheedle failed t11391: " .. tostring(why_a))

-- 4. t303 visits Feathermoon twice. Ride from the pier, swim from the flight master when mounted.
local docks = D.transports[303].docks
assert(docks[1] == docks[3] and docks[1] ~= docks[2], "t303 must return to the same Feathermoon dock")
local fm = D.nodes[41]
local fer = { c = 1, x = -4347.81, y = 2429.37, z = 7.75 }
local legs_fm, why_fm = solve({c=1,x=-4228.31,y=3286.63,z=11.0}, fer, nil, "Alliance", {run=7, swim=4.72})
assert(legs_fm and legs_fm.drops == 0 and hasRide(legs_fm, 303, 2),
    "Feathermoon dock -> Feralas did not take 0-drop t303 ferry: " .. tostring(why_fm))
local legs_sw = solve({c=fm.c,x=fm.x,y=fm.y,z=fm.z}, fer, nil, "Alliance")
assert(legs_sw and legs_sw.drops == 0 and not hasRide(legs_sw, 303) and legs_sw.seconds < T.TransportEstimate(303, 1, 2),
    "mounted Feathermoon -> Feralas did not swim the faster strait")
for k, l in ipairs(legs_fm) do
    if l.kind == "ride" then
        local prev = legs_fm[k - 1].to
        assert(l.transport == 303 and docks[prev.stop] ~= docks[l.to.stop], "degenerate self-ride on t303")
    end
end

-- 5. Zephras Isle (Map 2991) via t11398 (Alliance Dalaran) & t11457 (Horde Thunder Bluff)
local zeph = { c = 2991, x = 1960.0, y = 700.0, z = 649.50 }
local dal = { c = 0, x = 533.80, y = 423.21, z = 110.25 }
local legs_za, why_za = solve(dal, zeph, nil, "Alliance")
assert(legs_za and hasRide(legs_za, 11398, 2), "Alliance Dalaran -> Zephras Isle failed t11398: " .. tostring(why_za))
local legs_za_back, why_zab = solve(zeph, dal, nil, "Alliance")
assert(legs_za_back and hasRide(legs_za_back, 11398, 1), "Alliance Zephras -> Dalaran failed t11398: " .. tostring(why_zab))

local tb = { c = 1, x = -768.03, y = 394.52, z = 187.00 }
local legs_zh, why_zh = solve(tb, zeph, nil, "Horde")
assert(legs_zh and legs_zh.drops == 0 and hasRide(legs_zh, 11457, 2),
    "Horde Thunder Bluff -> Zephras Isle failed 0-drop t11457: " .. tostring(why_zh))
local legs_zh_back, why_zhb = solve(zeph, tb, nil, "Horde")
assert(legs_zh_back and hasRide(legs_zh_back, 11457, 1), "Horde Zephras -> Thunder Bluff failed t11457: " .. tostring(why_zhb))

-- 6. Deeprun Tram (176080): bidirectional for Alliance
local ifn = D.nodes[6]
local legs_sw_if, why_t1 = solve({c=sw.c,x=sw.x,y=sw.y,z=sw.z}, {c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z}, nil, "Alliance")
assert(legs_sw_if and hasLift(legs_sw_if, 176080), "Alliance SW -> IF did not take Deeprun Tram: " .. tostring(why_t1))
local legs_if_sw, why_t2 = solve({c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z}, {c=sw.c,x=sw.x,y=sw.y,z=sw.z}, nil, "Alliance")
assert(legs_if_sw and hasLift(legs_if_sw, 176080), "Alliance IF -> SW did not take Deeprun Tram: " .. tostring(why_t2))
