CompendiumPlaces = {
    mine = {
        schema = 4, maps = {[1454]=PACK_MAP,[1451]=PACK_MAP}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            -- Stationary NPC pinned at (300, 400) yards on 1000x1000 map
            ["4949:1454"] = ENTRY("300,400",75,100),
        },
    },
}
local r=(function()
            local F = HarvestChecklist.Fused
            local m = { w = 1000, h = 1000 }
            local thrall = F.Get(4949, 1454)
            local T = HarvestChecklist.Places
            local function merge(entry,ev)
                T.LiveEvidence = function() return ev end
                T.HasLiveEvidence = function() return true end
                return F.MergeLive(entry,T.Facts(),1454,m)
            end

            -- 1. Radius-1 spot 7 yd from home (307, 400) MUST NOT be discarded by the guard!
            local ev7 = { rev = 1, lives = { { moving = false, visits = {
                { cons = { { x = 307, y = 400, lo = 0, hi = 1, e = 0 } }, p = { x = 307, y = 400, r = 1 }, spot = true },
            } } } }
            local m7 = merge(thrall, ev7, m)

            -- 2. Wide unflipped 35 yd disc at (320, 400) containing home (300, 400) IS guarded!
            local ev35 = { rev = 2, lives = { { moving = false, visits = {
                { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false },
            } } } }
            local m35 = merge(thrall, ev35, m)

            -- 3. Ring visit (lo=20, hi=40) centered at (305, 400): enclosing circle covers home (5 yd away),
            --    but actual feasible ring excludes home -> NOT guarded!
            local evRing = { rev = 3, lives = { { moving = false, visits = {
                { cons = { { x = 305, y = 400, lo = 20, hi = 40, e = 0 } }, p = { x = 305, y = 400, r = 40 }, spot = false },
            } } } }
            local mRing = merge(thrall, evRing, m)

            -- 4. Per-life movement: one mover life + one unrelated wide stationary visit covering home ->
            --    Only the mover extends the outline.
            local evMixed = { rev = 4, lives = {
                { moving = true, visits = { { cons = { { x = 400, y = 400, lo = 0, hi = 10, e = 0 } }, p = { x = 400, y = 400, r = 10 }, spot = false } } },
                { moving = false, visits = { { cons = { { x = 320, y = 400, lo = 0, hi = 35, e = 0 } }, p = { x = 320, y = 400, r = 35 }, spot = false } } },
            } }
            local mMixed = merge(thrall, evMixed, m)

            -- Neither hydration nor merging owns a completed view once the caller releases it.
            local probe = setmetatable({}, { __mode = "v" })
            do
                local tmp = F.Get(4949, 1454)
                probe[1], probe[2] = tmp, merge(tmp, ev7, m)
                assert(merge(tmp, ev35).outline == tmp.outline)
            end
            collectgarbage("collect")
            local collected = probe[1] == nil and probe[2] == nil

            return {
                m7_merged = m7.merged == true,
                m7_pins = #m7.pins,
                m35_guarded = m35.outline == thrall.outline,
                mRing_merged = mRing.outline.n > 1,
                guarded = not HarvestChecklist.Grid.InShape(mMixed.outline,340,400),
                mMixed_stationary = mMixed.stationary == true,
                collected = collected,
            }
        end)()
assert(r.m7_merged and r.m7_pins==1 and r.m35_guarded and r.mRing_merged and r.guarded and r.mMixed_stationary and r.collected)
