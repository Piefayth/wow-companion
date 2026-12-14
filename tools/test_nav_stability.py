"""Moment-to-moment stability, floor-lock, angular smoothness, and drop-telemetry regressions.

    python -I tools/guard.py tools/test_nav_stability.py
"""
import math
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "nav")]

import harness_arrow  # noqa: E402
import luagame  # noqa: E402
import scoreboard  # noqa: E402


def test_jump_landing_and_parapet_floor_lock():
    """Jumping on multi-level city ramps/bridges and brushing parapets keep floor lock and arrow uptime."""
    lua, _ = scoreboard._load_walk_runtime(with_arrow=True, with_route=True)
    lua.execute("""
        local T, p = WC.Travel, Player
        local hold = {}
        -- 1. Orgrimmar flight-tower ramp parapet brush across consecutive off-mesh frames
        while not T.Load(1, 1674.0, -4287.5, hold) do end
        local onRamp = assert(T.Locate(1, 1674.0, -4287.5, 53.3))
        local off1 = assert(T.Locate(1, 1674.1, -4287.5, nil, onRamp))
        assert(off1.off == true and off1.p == onRamp.p, "frame 1 parapet projection failed")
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
    lua, _ = scoreboard._load_walk_runtime(with_arrow=True, with_route=True)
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


if __name__ == "__main__":
    test_jump_landing_and_parapet_floor_lock()
    test_silithus_corridor_continuity_and_zero_snap()
    test_drop_telemetry_ring_buffer()
    print("test_nav_stability: OK")
