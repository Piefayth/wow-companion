//! Input identity, measured places, closures, and gaps.

use crate::checkout;

use wc_nav::{bake, harness};

#[test]
fn terrain_input_identity() {
    let key = [0; 32];
    let hash = bake::settings_hash(&key);
    for i in 0..key.len() {
        let mut changed = key;
        changed[i] = 1;
        assert_ne!(hash, bake::settings_hash(&changed), "ignored input byte {i}");
    }
}

#[test]
fn terrain_measured_places() {
    let lua = harness::shipped_mesh(&checkout()).unwrap();
    lua.load(
        r#"
        local T, keep = WC.Travel, {}
        for _, s in ipairs({
            {-6827.1, 758.5, 44},
            {-6822.8, 742.7, 42.54},
            {-6840.8002929688, 736.20001220703, 42.4},
            {-6837.7001953125, 735, 42},
            {1660.3000488281, -4430.5, 17.2},
            {1660.2710177071694, -4430.810736350582, 17.13717343974},
        }) do
            local x, y, z = unpack(s)
            while not T.Load(1, x, y, keep) do end
            local at, why = T.Locate(1, x, y, z)
            assert(at, tostring(why))
            local A = keep[4096 + at.a]
            local px, pz = (y - A.y0) * 1024 * 3 / 1600, (x - A.x0) * 1024 * 3 / 1600
            local mine = math.abs(T.Mesh.heightAt(A, at.p, px, pz) * .25 - z)
            for p = 1, A.np do
                local others = T.Mesh.holds(A, p, px, pz) and math.abs(T.Mesh.heightAt(A, p, px, pz) * .25 - z)
                assert(not others or others >= mine, "a floor nearer the height was passed over")
            end
            local fix = {c = 1, x = x, y = y, z = z}
            local j = T.Plan(fix, {c = 1, x = x, y = y, surfaces = {fix}}, nil, {run = 7, swim = 4.72}, {})
            while not j.Step(function() return true end) do end
            assert(j.legs and T.Arrived(j.legs, at), j.reason)
        end
        local at, why = T.Locate(1, 1660.3000488281, -4430.5)
        assert(not at and why == "floors")
        "#,
    )
    .exec()
    .unwrap();
}

/// Silverpine's cliffs, 51 to 62 degrees: no floor on them, and a way round each. The ramps over steps before Stormwind's
/// cathedral and auction house and before the smith of Brill: walked.
#[test]
fn terrain_cliffs_and_ramps() {
    let lua = harness::shipped_mesh(&checkout()).unwrap();
    lua.load(
        r#"
        local T, keep = WC.Travel, {}
        for _, s in ipairs({{666.87, 1215.01, 69.8}, {568.42, 1494.94, 118.7}, {566.9, 1501.94, 125.7}}) do
            while not T.Load(0, s[1], s[2], keep) do end
            local at = T.Locate(0, unpack(s))
            assert(not at or at.gap, "a floor on the cliff at " .. s[1])
        end
        for _, w in ipairs({
            {669.9, 1215.7, 67.7, 522, 1653.7, 126},
            {578.2, 1479.7, 117, 553.1, 1597.4, 130},
            {-8535, 842, 105.5, -8513.6, 860.5, 111},
            {-8800, 625, 95, -8780.6, 642.2, 97.2},
            {2145, 664, 33.5, 2159.5, 658.7, 34.7},
        }) do
            while not T.Load(0, w[1], w[2], keep) do end
            local at = assert(T.Locate(0, w[1], w[2], w[3]))
            local j = T.WalkFrom({c = 0, x = w[1], y = w[2], z = w[3], a = at.a, p = at.p, dataset = at.dataset},
                {run = 7, swim = 4.72}).To({c = 0, x = w[4], y = w[5], z = w[6]})
            while not j.Step(function() return true end) do end
            assert(j.seconds, tostring(j.reason))
        end
        "#,
    )
    .exec()
    .unwrap();
}

#[test]
fn terrain_closures() {
    let lua = harness::shipped_mesh(&checkout()).unwrap();
    lua.load(
        r#"
        local T, cache = WC.Travel, {}
        local function node(i)
            local p = T.Data.nodes[i]
            return {x = p.x, y = p.y, z = p.z, c = p.c, node = i, id = "n" .. i}
        end
        local function attempt(i, j)
            local s = T.WalkFrom(node(i), {run = 14, swim = 4.72}, cache)
            local job = s.To(node(j))
            local checks = 0
            repeat
                local done = job.Step(function() checks = checks + 1 return checks % 100 ~= 0 end)
            until done
            s.Close()
            return job, checks
        end
        local first, n = attempt(42, 22)
        assert(first.reason == "no way")
        local d = T.Maps[1]
        local previous = assert(cache[d])
        local second, m = attempt(42, 22)
        assert(second.reason == "no way" and m < n and cache[d] == previous)
        assert(attempt(22, 22).seconds == 0)
        d.dataset = "another bake"
        local third, k = attempt(42, 22)
        assert(third.reason == "no way" and k > m and cache[d] ~= previous)
        "#,
    )
    .exec()
    .unwrap();
}

#[test]
fn terrain_gaps() {
    let root = checkout();
    for stop in [true, false] {
        let lua = harness::shipped_mesh(&root).unwrap();
        let func: mlua::Function = lua
            .load(
                r#"
                return function(stop)
                    local T, p = WC.Travel, Player
                    p.cont, p.north, p.west, p.speed, p.run = 1, 1707.59, -4295.71, 7, 7
                    Maps[3000] = {name = "Aim", cont = 1, north0 = 330, west0 = -4700}
                    ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
                    ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
                    local keep, locate, plans = {}, T.Locate, 0
                    while not T.Load(1, p.north, p.west, keep) do end
                    local exact = assert(locate(1, p.north, p.west, 30.9))
                    T.Locate = function() return nil, "nowhere" end
                    T.Plan = function(src)
                        plans = plans + 1
                        if p.speed > 0 then assert(src.p == exact.p) end
                        return {Step = function() return true end, reason = T.NO_FOOTING}
                    end
                    local function tick()
                        Clock = Clock + 20
                        ARROW_FRAME:OnUpdate(.02)
                        RunJobs()
                        return WC.Arrow.Display()
                    end
                    local function off()
                        for _, w in ipairs(Made) do
                            if rawget(w, "text") == "Off mapped ground" then return true end
                        end
                    end
                    PROVIDED.aim(3000, 0, 0, "test")
                    for i = 1, 124 do tick() end
                    assert(not off() and plans == 0)
                    for i = 1, 60 do tick() end
                    assert(off() and plans == 0 and not WC.Arrow.At())
                    if stop then
                        p.speed = 0
                        local a = tick()
                        assert(a.none == T.NO_FOOTING and not off())
                    else
                        T.Locate = function() return exact end
                        tick()
                        assert(not off() and plans == 1)
                    end
                end
                "#,
            )
            .eval()
            .unwrap();
        func.call::<()>(stop).unwrap();
    }
}
