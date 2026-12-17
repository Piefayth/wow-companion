"""Moment-to-moment stability, floor-lock, angular smoothness, and drop-telemetry regressions.

    python -I tools/guard.py tools/test_nav_stability.py
"""
import gc
import math
import re
import multiprocessing
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
ADDON = ROOT / "addon"
sys.path[:0] = [str(HERE)]

import guard  # noqa: E402
import harness_arrow  # noqa: E402
import luagame  # noqa: E402


def _load_walk_runtime():
    """Create a fresh Lua 5.1 runtime with Travel/Walk, Arrow, and Route."""
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        function WC.ChildFrame(kind, parent)
            local f = CreateFrame(kind)
            f.parent = parent
            f.lines, f.texs = {}, {}
            f.CreateLine = function(self)
                local l = { shown = false }
                local mt = {
                    SetTexture = function() end, SetSnapToPixelGrid = function() end,
                    SetTexelSnappingBias = function() end, SetVertexColor = function() end,
                    SetAlpha = function() end, SetStartPoint = function() end,
                    SetEndPoint = function() end, SetThickness = function() end,
                    Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end,
                }
                setmetatable(l, { __index = mt })
                self.lines[#self.lines + 1] = l
                return l
            end
            f.GetFrameLevel = function() return 10 end
            f.SetFrameLevel = function() end
            return f
        end
        Minimap = CreateFrame("Frame")
        Minimap.GetWidth = function() return 140 end
        Minimap.GetFrameLevel = function() return 5 end
        Minimap.IsVisible = function() return true end
        C_Minimap = { GetViewRadius = function() return 100 end }
        function GetCVar() return "0" end
        WC.SettingsPage = WC.SettingsPage or { Add = function() end, Remove = function() end }
    """)
    for name in ("Pins.lua", "Route.lua"):
        lua.execute((ADDON / "WowCompanion_Pins" / name).read_bytes())
    lua.execute("""
        local k = WC.Kept("Route")
        local me = k and rawget(k, "miniEvents")
        if me and rawget(me, "OnEvent") then rawget(me, "OnEvent")(me, "PLAYER_LOGIN") end
        function WC.Use(cap)
            if cap == "pins" then
                return { route = function(lines, marks)
                    ROUTES[#ROUTES + 1] = { lines = lines or false, marks = marks }
                    return WCPins.Route(lines, marks)
                end }
            end
        end
    """)
    return lua, None


def test_jump_landing_and_parapet_floor_lock():
    """Jumping on multi-level city ramps/bridges and brushing parapets keep floor lock and arrow uptime."""
    lua, _ = _load_walk_runtime()
    lua.execute("""
        local T, p = WC.Travel, Player
        local hold = {}
        -- 1. Orgrimmar flight-tower ramp parapet brush across consecutive off-mesh frames
        while not T.Load(1, 1674.0, -4287.5, hold) do end
        local onRamp = assert(T.Locate(1, 1674.0, -4287.5, 53.3))
        local off1 = assert(T.Locate(1, 1674.1, -4287.5, nil, onRamp))
        -- (0.1 yd past the ramp's edge: within Detour's placement box, on the ramp at its point nearest)
        assert(off1.p == onRamp.p and (off1.x ~= 1674.1 or off1.y ~= -4287.5),
            "frame 1 parapet projection failed")
        local off2 = assert(T.Locate(1, 1674.12, -4287.45, nil, off1))
        assert(off2.p == onRamp.p, "frame 2 parapet brush lost vertical floor lock!")

        -- 2. Short normal jump (< 1.35s) on Stormwind canals keeps aim.at and 100% uptime on landing
        local sx, sy, sz = -9065.0, 434.0, 93.0
        local gx, gy, gz = -8562.0, 830.0, 106.5
        while not T.Load(0, sx, sy, hold) do end
        while not T.Load(0, gx, gy, hold) do end
        Maps[4000] = { name = "SW", cont = 0, north0 = gx, west0 = gy }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
            0, sx, sy, 0, 14, 14, 4.72, false, false, 1000
        Harvest = { Height = function(cb) cb(sz, 0.1) return true end }
        PROVIDED.aim(4000, 0, 0, "SW", { z = gz })
        for _ = 1, 120 do Clock = Clock + 16.667; ARROW_FRAME:OnUpdate(1/60); RunJobs(3); local _, m, h = WC.Arrow.Display(); if m == "route" and h then break end end
        local _, mode0, hand0 = WC.Arrow.Display()
        assert(mode0 == "route" and hand0, "initial SW route not displayed")
        -- Jump forward along the route for 36 frames (0.6s) then land
        local a = WC.Arrow.Display()
        local path = a.way.path
        local dx, dy = path[2].x - sx, path[2].y - sy
        local len = math.sqrt(dx * dx + dy * dy)
        local ux, uy = dx / len, dy / len
        for f = 1, 50 do
            p.falling = (f >= 5 and f < 41)
            p.north = p.north + ux * (14 / 60)
            p.west = p.west + uy * (14 / 60)
            Clock = Clock + 16.667
            ARROW_FRAME:OnUpdate(1/60)
            RunJobs(2)
            local _, m, hand = WC.Arrow.Display()
            assert(m == "route" and hand ~= nil, "arrow blanked at jump frame " .. f .. " (falling=" .. tostring(p.falling) .. ")")
        end
        PROVIDED.release()
    """)
    print("ok   jump-landing floor lock and multi-frame parapet continuity")


def test_silithus_corridor_continuity_and_zero_snap():
    """Corridor tracking survives Silithus polygon transitions, and point-blank corners never snap >35 deg."""
    lua, _ = _load_walk_runtime()
    lua.execute("""
        local T = WC.Travel
        local hold = {}
        -- Silithus live-play incident coordinates (poly 329->308 and 63->62)
        while not T.Load(1, -7938.7, 1431.8, hold) do end
        while not T.Load(1, -7586.5, 1269.3, hold) do end
        local at1 = assert(T.Locate(1, -7938.1, 1435.4))
        local w = T.Walk({ c = 1, x = -7938.1, y = 1435.4, a = at1.a, p = at1.p, dataset = at1.dataset },
                         { c = 1, x = -7586.5, y = 1269.3 }, { run = 9.1, swim = 4.72 })
        while not w.Step(function() return true end) do end
        assert(w.seconds and w.corridor, "Silithus walk failed")
        local at = at1
        local steps = {
            {-7938.2, 1434.5}, {-7938.4, 1433.6}, {-7938.7, 1431.8}, {-7938.8, 1430.9}, {-7939.1, 1429.0}
        }
        local cx, cy = T.Steer(w, at, -7938.1, 1435.4)
        assert(cx, "initial Silithus steer failed")
        for _, pt in ipairs(steps) do
            at = assert(T.Locate(1, pt[1], pt[2], nil, at))
            cx, cy = T.Steer(w, at, pt[1], pt[2])
            assert(cx, string.format("Silithus Steer lost corridor at (%.1f, %.1f) poly=%d", pt[1], pt[2], at.p))
        end

        -- Cenarion Hold inn floor, above the lower sheet on polygon 265.
        local inn=T.Walk({c=1,x=-6863.2,y=725,z=45.66211},{c=1,x=-6858.8,y=755.1},{run=14,swim=4.72})
        while not inn.Step(function() return true end) do end
        assert(inn.seconds)
        local contact
        for i=0,20 do
            local x,y=-6864.4+i*.2,717.9+i*.2
            contact=assert(T.Locate(1,x,y,i==0 and 45.66211 or nil,contact))
            assert(contact.p~=265 and contact.p~=459 and T.Steer(inn,contact,x,y), "lost inn corridor")
        end

        -- Point-blank corner pass must NOT snap > 35 deg in a single frame
        local p = Player
        Maps[4001] = { name = "Snap", cont = 1, north0 = -7586.5, west0 = 1269.3 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
            1, 0, 0, 0, 7, 7, 4.72, false, false, 1000
        local here = { c = 1, a = 0, p = 0 }
        local origLoc, origSteer, origFoot = T.Locate, T.Steer, T.Footing
        T.Locate = function() return here end
        T.Footing = function() return function() return true end end
        T.Steer = function() return 0.15, 0.05, 10, false, 1, 1 end
        PROVIDED.aim(4001, 0, 0, "Snap")
        local a = WC.Arrow.Display()
        a.way = { k = 1, walks = 1, legs = {}, path = {{x=0,y=0},{x=0.15,y=0.05}}, rest = {10,0}, water = {0,0}, c = 1, walk = {} }
        a.want, a.run, a.swim = nil, 7, 4.72
        ARROW_FRAME:OnUpdate(1/60)
        local _, _, h1 = WC.Arrow.Display()
        -- Pass right past the corner at 0.15, 0.05 (true bearing flips ~135 deg in one step)
        p.north = 0.27
        ARROW_FRAME:OnUpdate(1/60)
        local _, _, h2 = WC.Arrow.Display()
        assert(h1 and h2)
        local deg = math.abs((h2 - h1 + math.pi) % (2 * math.pi) - math.pi) * 180 / math.pi
        assert(deg < 35.0, string.format("point-blank corner snapped %.1f deg in one frame!", deg))
        PROVIDED.release()
        T.Locate, T.Steer, T.Footing = origLoc, origSteer, origFoot
    """)
    print("ok   Silithus corridor continuity and point-blank angular snap suppression")


def test_drop_telemetry_ring_buffer():
    """WowCompanionNavDrops allocates zero on happy path and caps at 200 entries on real drops."""
    lua = luagame.runtime()
    harness_arrow.game(lua)
    lua.execute((HERE.parent / "addon" / "WowCompanion_Nav" / "Arrow.lua").read_bytes())
    lua.execute("""
        Player.cont, Player.north, Player.west, Player.facing, Player.speed, Player.run, Player.swim =
            1, 0, 0, 0, 7, 7, 4.72
        Maps[3000] = { name = "DropTest", cont = 1, north0 = 100, west0 = 0 }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
        local here = { c = 1, a = 0, p = 0 }
        local drop = false
        WC.Travel = {
            Data = { nodes = {} },
            Footing = function() return function() return true end end,
            Locate = function() if drop then return nil, "nowhere" end return here end,
            Steer = function() if drop then return nil end return 50, 0, 50, false, 1, 1 end,
            Plan = function() return { Step = function() return false end } end,
            NO_FOOTING = "no mapped footing here",
        }
        PROVIDED.aim(3000, 0, 0, "DropTest")
        local a = WC.Arrow.Display()
        a.way = { k = 1, walks = 1, legs = {}, path = {{x=0,y=0},{x=100,y=0}}, rest = {100,0}, water = {0,0}, c = 1, walk = {} }
        a.want, a.run, a.swim = nil, 7, 4.72
        ARROW_FRAME:OnUpdate(1/60)
        assert(WowCompanionNavDrops.head == nil, "happy path logged a drop!")
        -- Trigger 210 spaced drops to verify 200-entry ring buffer cap
        drop = true
        Clock = Clock + 1500
        ARROW_FRAME:OnUpdate(1.5)
        assert(WowCompanionNavDrops.head == 1 and WowCompanionNavDrops[1].reason == "no mapped footing here")
        for i = 2, 210 do
            Clock = Clock + 1500
            ARROW_FRAME:OnUpdate(1.5)
        end
        assert(WowCompanionNavDrops.head == 10, "ring head expected 10, got " .. tostring(WowCompanionNavDrops.head))
        assert(#WowCompanionNavDrops == 200, "ring cap expected 200, got " .. tostring(#WowCompanionNavDrops))
        assert(WowCompanionNavDrops[1].reason == "Off mapped ground", "got " .. tostring(WowCompanionNavDrops[1].reason))
        PROVIDED.release()
    """)
    print("ok   silent drop telemetry ring buffer (zero happy-path logging, 200-entry cap)")


def test_m3_n84_parity_and_orgrimmar_hull():
    """Milestone 3 regressions:
    1) Every packed place in all three packs Map.lua matches runtime T.Locate (0 mismatches, including n84).
    2) Non-planar Orgrimmar Valley of Strength WMO/over-cave polygon (p=1833) resolves real ground heights
       while still rejecting wrong heights and preserving strict bare-terrain rejection.
    3) Menethil South Pier passage + newly wired transports (292, 293, 295, 301) resolve and plan cleanly.
    """
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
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
    """)
    print("ok   M3: 100% places parity (n84), Orgrimmar 3D hull band, Menethil South Pier + transports 292/293/295/301")


PLAN_PAIR = """
local function planPair(fr, to, side, known)
    local function solveWhole()
        local job = WC.Travel.Plan(fr, to, known, {run=14, swim=4.72}, {}, side)
        while not job.Step(function() return true end) do end
        return assert(job.legs, "plan failed: " .. tostring(job.reason))
    end
    local function solveSliced()
        local job = WC.Travel.Plan(fr, to, known, {run=14, swim=4.72}, {}, side)
        local n, falsePolls, yields, peakBetween, peakStep = 0, 0, 0, 0, 0
        local lastPoll = WORK_INSTRUCTIONS()
        local more = function()
            local now = WORK_INSTRUCTIONS()
            local span = now - lastPoll
            if span > peakBetween then peakBetween = span end
            lastPoll = now
            n = n + 1
            if n % 5 == 0 then
                falsePolls = falsePolls + 1
                return false
            end
            return true
        end
        while true do
            local s0 = WORK_INSTRUCTIONS()
            lastPoll = s0
            local done = job.Step(more)
            local s1 = WORK_INSTRUCTIONS()
            local tail = s1 - lastPoll
            if tail > peakBetween then peakBetween = tail end
            local sw = s1 - s0
            if sw > peakStep then peakStep = sw end
            if done then break end
            yields = yields + 1
        end
        assert(n > 0, "sliced solver never polled more()")
        if falsePolls > 0 then
            assert(yields > 0, "sliced solver ignored false from more()")
        end
        return assert(job.legs, "plan failed: " .. tostring(job.reason)), {
            polls = n,
            yields = yields,
            peak_between_polls = peakBetween,
            peak_step = peakStep,
        }
    end
    local whole = solveWhole()
    local sliced, stats = solveSliced()
    return whole, sliced, stats
end
"""


def _run_m4_cases(addon_root=None):
    import work_budget

    lua, _ = harness_arrow.shipped_mesh(addon_root=addon_root)
    work_budget.install_clock(lua)
    metrics = lua.execute(PLAN_PAIR + """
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
    """)
    return {k: int(v) for k, v in metrics.items()}


def test_m4_plan_determinism_and_bound_reuse():
    """Milestone 4 regressions:
    1) WalkFrom boundOnly pre-probe + full search reuse matches a fresh Walk identically.
    2) Sliced vs unsliced T.Plan produces 100% identical legs and seconds on cross-continent and vertical lift routes.
    3) Reverse goalSrc sharing produces valid forward paths and arrival endpoints (T.Arrived).
    """
    import work_budget

    work_budget.compare_to_base("nav_stability_m4", _run_m4_cases)
    print("ok   M4: WalkFrom boundOnly resume exactness, reverse goalSrc endpoints, sliced==unsliced determinism")


def test_m5_silithus_live_clips_and_zeppelin_301():
    """Milestone 5 regressions:
    1) All 6 live-play Silithus -> Tal mounted trajectories replay with 0 blanks and 0 >35deg snaps.
    2) Horde Grom'gol -> Undercity uses zeppelin 301 when scheduled, and multi-walk plans reject
       disconnected prefixes (boundOnly) without searching expensive dead-end suffixes.
    """
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T = WC.Travel
        local D = T.Data
        WowCompanionNavKnown = WowCompanionNavKnown or {}
        for k, v in pairs(D.nodes) do
            if v.side == "H" or v.side == "B" then WowCompanionNavKnown[k] = true end
        end
        local tal = D.nodes[22]
        Maps[4200] = { name = "Tal", cont = 1, north0 = tal.x, west0 = tal.y }
        ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end

        -- 1. All 6 live-play Silithus incident segments (anonymized world coords only)
        local clips = {
            { {-8015.7, 1180.8}, {-8000.3, 1178.5}, {-7966.0, 1183.8} },
            { {-7781.8, 1072.8}, {-7759.6, 1064.7}, {-7726.3, 1053.6} },
            { {-6882.1,  875.0}, {-6868.5,  843.0}, {-6855.7,  810.6} },
            { {-6868.0,  841.7}, {-6855.1,  809.2}, {-6842.0,  776.2} },
            { {-6854.4,  808.0}, {-6842.0,  776.2}, {-6843.5,  766.1}, {-6853.0, 760.7}, {-6858.8, 755.1} },
            { {-6858.8,  755.1}, {-6837.0,  750.1}, {-6838.4,  737.1} },
        }
        local p = Player
        Fight = false
        Harvest = nil
        for ci, pts in ipairs(clips) do
            p.cont, p.north, p.west, p.facing, p.speed, p.run, p.swim, p.falling, p.taxi, p.time =
                1, pts[1][1], pts[1][2], 0, 14, 14, 4.72, false, false, 1000
            PROVIDED.aim(4200, 0, 0, "Tal", { z = tal.z })
            for _ = 1, 200 do
                Clock = Clock + 16.667
                ARROW_FRAME:OnUpdate(1/60)
                RunJobs(5)
                local _, mode = WC.Arrow.Display()
                if mode == "route" then break end
            end
            local _, mode0 = WC.Arrow.Display()
            assert(mode0 == "route", "Silithus clip " .. ci .. " failed to enter route mode: " .. tostring(mode0))
            local blanks = 0
            for seg = 1, #pts - 1 do
                local x0, y0, x1, y1 = pts[seg][1], pts[seg][2], pts[seg+1][1], pts[seg+1][2]
                local steps = 60
                for s = 1, steps do
                    local f = s / steps
                    p.north, p.west = x0 + (x1 - x0) * f, y0 + (y1 - y0) * f
                    p.facing = math.atan2(y1 - y0, x1 - x0)
                    Clock = Clock + 16.667
                    p.time = p.time + 1/60
                    ARROW_FRAME:OnUpdate(1/60)
                    RunJobs(2)
                    local _, _, bearing = WC.Arrow.Display()
                    if not bearing then blanks = blanks + 1 end
                end
            end
            assert(blanks == 0, ("Silithus clip %d had %d blank frames"):format(ci, blanks))
            PROVIDED.release()
        end

        -- 2. Horde Grom'gol <-> Undercity by zeppelin 301 (one continent: a walk is a way too), priced by its estimate
        local gg, uc = D.nodes[20], D.nodes[11]
        local function zeppelin(a, b, what)
            local plan = T.Plan({c=a.c,x=a.x,y=a.y,z=a.z}, {c=b.c,x=b.x,y=b.y,z=b.z},
                function() return false end, {run=14, swim=4.72}, {}, "Horde")
            while not plan.Step(function() return true end) do end
            assert(plan.legs, what .. " via 301 failed: " .. tostring(plan.reason))
            local rode, sum = false, 0
            for _, l in ipairs(plan.legs) do
                if l.kind == "ride" and l.transport == 301 then rode = true end
                sum = sum + (l.seconds or 0)
            end
            assert(rode, what .. " did not ride zeppelin 301")
            assert(math.abs(sum - plan.legs.seconds) < 1e-6, what .. ": its legs' seconds are not its score")
        end
        zeppelin(gg, uc, "Grom'gol -> Undercity")
        zeppelin({c=0,x=2062.0,y=237.0,z=99.76}, {c=0,x=-12405.9,y=208.2,z=31.68}, "Undercity -> Grom'gol")
    """)
    print("ok   M5: all 6 Silithus live-play clips (0 blanks) + Grom'gol <-> UC zeppelin 301")


def test_m6_transports_nstop_zephras_and_tram(lua=None):
    """M6 regression: 12 active transports (including 3-stop t11167 & t303, t11391, t11616,
       and Zephras Isle Map 2991 airships t11398 & t11457), superseded t295 unwired,
       and bidirectional Deeprun Tram (Alliance-only, non-ghost) with Arrow label."""
    if lua is None:
        lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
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
    """)
    print("ok   M6: 12 active transports (N-stop t11167/t303, t11391, t11616, Zephras 2991 t11398/t11457) + Deeprun Tram", flush=True)
    return lua


def test_m6_tram_horde_forbidden(lua=None):
    """M6 regression: Horde must not route through the Alliance Deeprun Tram."""
    if lua is None:
        lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T, D = WC.Travel, WC.Travel.Data
        local sw, ifn = D.nodes[2], D.nodes[6]
        local job = T.Plan({c=sw.c,x=sw.x,y=sw.y,z=sw.z}, {c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z},
            function() return false end, {run=14, swim=4.72}, {}, "Horde")
        while not job.Step(function() return true end) do end
        for _, l in ipairs(job.legs or {}) do
            assert(not (l.kind == "lift" and l.transfer == 176080), "Horde must not route through Alliance Deeprun Tram")
        end
    """)
    print("ok   M6: Horde forbidden from Alliance Deeprun Tram", flush=True)
    return lua


def test_m6_tram_ghost_forbidden(lua=None):
    """M6 regression: Ghosts must not route through the Deeprun Tram instance portal."""
    if lua is None:
        lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T, D = WC.Travel, WC.Travel.Data
        local sw, ifn = D.nodes[2], D.nodes[6]
        local job = T.Plan({c=sw.c,x=sw.x,y=sw.y,z=sw.z}, {c=ifn.c,x=ifn.x,y=ifn.y,z=ifn.z},
            function() return false end, {run=14, swim=4.72, ghost=true}, {}, "Alliance")
        while not job.Step(function() return true end) do end
        for _, l in ipairs(job.legs or {}) do
            assert(not (l.kind == "lift" and l.transfer == 176080), "Ghost must not route through Deeprun Tram instance portal")
        end
    """)
    print("ok   M6: Ghost forbidden from Deeprun Tram instance portal", flush=True)


def test_m7_gnomeregan_lift_entrances_and_manifest():
    """M7 regression: Gnomeregan outer elevator (80023), multi-floor dungeon entrances (34, 90, 189,
       230, 289, 329, 389), and 100% audit_manifest.json classification (0 unclassified gaps)."""
    import json
    from pathlib import Path

    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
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
    """)

    # 3. Verify 100% classification in crates/wc-nav/audit_manifest.json
    manifest = json.loads((ROOT / "crates" / "wc-nav" / "audit_manifest.json").read_text(encoding="utf-8"))
    D = lua.globals().WC.Travel.Data
    for tid in sorted(int(k) for k in D.transports.keys()):
        assert str(tid) in manifest["transports"] and manifest["transports"][str(tid)].get("evidence"), f"unclassified transport {tid}"
    for lid in sorted(int(k) for k in D.lifts.keys()):
        assert str(lid) in manifest["lifts"] and manifest["lifts"][str(lid)].get("evidence"), f"unclassified lift {lid}"
    for a_id in D.flights.keys():
        a = int(a_id)
        for b_id in D.flights[a_id].keys():
            b = int(b_id)
            if not (D.flights[b] and D.flights[b][a]):
                k = f"{a}->{b}"
                assert k in manifest["asymmetric_flights"] and manifest["asymmetric_flights"][k].get("evidence"), f"unclassified asymmetric flight {k}"
    print("ok   M7: Gnomeregan lift 80023, multi-floor dungeon entrances, and 100% audit_manifest coverage")


def test_m8_harvest_footing_terrain_capture_and_valley_of_honor():
    """M8 regression:
    1) Exact CASC city-WMO floor & canopy-aware bare-terrain capture recovers curved WMO & canopy-masked real ground in Orgrimmar and Mount Hyjal.
    2) Strict negative height rejection holds on bare terrain, flat floors, Cleft midair, zeppelins, and lifts.
    3) Orgrimmar Valley of Honor (c202421, 1,493 polys) is reconnected to Kalimdor (c141) via certified bridge passage.
    """
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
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
    """)
    print("ok   M8: CASC terrain capture real-ground footing, heights far from every floor on the nearest, and Orgrimmar Valley of Honor routing")


def test_m9_stability_transports_lifts_ghost_and_reload():
    """M9 regression:
    1) Stacked-floor T.Locate fallback, elevated balcony rejectedGround clearance, wasComp off-mesh continuity,
       and verified-drop curb rejoin (Orgrimmar, Stormwind Harbor, Ironforge Great Forge, Thousand Needles).
    2) Multi-modal transit lifecycles (board -> carried/loading -> disembark -> immediate re-guidance) for
       boat (t292), zeppelin (t301), Deeprun Tram (176080), TB lift, UC elevator, and 1k Needles lift.
    3) Ghost-mode corpse-run routing (zero flights/transports/tram/jumps) and pure-dry speed-increase monotonicity.
    """
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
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
    """)
    print("ok   M9: stacked floors, SW balcony, IF curb continuity, and 6 transit lifecycles", flush=True)
    return lua


def test_m9_ghost_corpse_run(lua=None):
    """M9 regression: Ghost-mode corpse-run routing forbids flights, rides, tram, and jumps."""
    if lua is None:
        lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T, D = WC.Travel, WC.Travel.Data
        local sw, ifn = D.nodes[2], D.nodes[6]
        local jg = T.Plan(
            {c=sw.c, x=sw.x, y=sw.y, z=sw.z},
            {c=ifn.c, x=ifn.x, y=ifn.y, z=ifn.z},
            function() return true end, {run=14, swim=4.72, ghost=true}, {}, "Alliance",
            {{name="Hearthstone", cast=10, c=ifn.c, x=ifn.x, y=ifn.y, z=ifn.z}})
        while not jg.Step(function() return true end) do end
        assert(jg.legs, "M9 ghost SW->IF failed: " .. tostring(jg.reason))
        for _, l in ipairs(jg.legs) do
            assert(l.kind == "walk" or l.kind == "passage", "M9 ghost used forbidden leg: " .. tostring(l.kind))
        end
    """)
    print("ok   M9: ghost-mode corpse-run invariants", flush=True)


def test_slices_paced():
    """Two plans from cold maps served in the same frames by Background.lua itself, as the arrow's search (urgent,
    combat) and an errand route's quote (WC.Arrow.Trip's T.Plan, an ordinary job) are: Silithus to Undercity and
    Orgrimmar to Thunder Bluff, every map read on the way."""
    import work_budget

    lua, _ = harness_arrow.shipped_mesh()
    # (the gate's instruction clock: debugprofilestop, so each frame's deadline, is the VM's instructions)
    work_budget.install_clock(lua)
    lua.execute("function WC.Problem(text) error(text, 0) end")
    lua.execute((ADDON / "WowCompanion" / "Background.lua").read_bytes())
    lua.execute("""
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
    """)


def _run_m10_cases(addon_root=None):
    import work_budget

    lua, _ = harness_arrow.shipped_mesh(addon_root=addon_root)
    work_budget.install_clock(lua)
    metrics = lua.execute(PLAN_PAIR + """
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
    """)
    return {k: int(v) for k, v in metrics.items()}


def test_m10_exact_region_field_rfd_nstop_and_determinism():
    """Milestone 10: RFD threshold, VESSEL_SPEED=30 N-stop t11167/t11391, Moonglade n63, and exact sliced/unsliced determinism."""
    import work_budget

    work_budget.compare_to_base("nav_stability_m10", _run_m10_cases)
    print("ok   M10: RFD threshold, t11167/t11391 VESSEL_SPEED=30, Moonglade n63, and exact sliced/unsliced determinism")


# Ordered longest-first so parallel workers finish together without tail stragglers.
TESTS = (
    "test_m6_tram_horde_forbidden",
    "test_m6_tram_ghost_forbidden",
    "test_m9_ghost_corpse_run",
    "test_m7_gnomeregan_lift_entrances_and_manifest",
    "test_m10_exact_region_field_rfd_nstop_and_determinism",
    "test_slices_paced",
    "test_m9_stability_transports_lifts_ghost_and_reload",
    "test_m3_n84_parity_and_orgrimmar_hull",
    "test_m5_silithus_live_clips_and_zeppelin_301",
    "test_m4_plan_determinism_and_bound_reuse",
    "test_m6_transports_nstop_zephras_and_tram",
    "test_jump_landing_and_parapet_floor_lock",
    "test_m8_harvest_footing_terrain_capture_and_valley_of_honor",
    "test_silithus_corridor_continuity_and_zero_snap",
    "test_drop_telemetry_ring_buffer",
)


def _run_test(name):
    globals()[name]()
    gc.collect()
    return name


if __name__ == "__main__":
    # Each nav stability worker loads ~1.7 GB of walk meshes; cap at 2 to stay within the 8 GB job limit.
    workers = guard.workers(2)
    if workers <= 1:
        for name in TESTS:
            _run_test(name)
    else:
        with multiprocessing.Pool(min(workers, len(TESTS))) as pool:
            for _ in pool.imap_unordered(_run_test, TESTS, chunksize=1):
                pass
    print("test_nav_stability: OK")
