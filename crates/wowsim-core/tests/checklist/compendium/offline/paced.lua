local r=(function()
            local mv = WC.MapView(CreateFrame("Frame"))
            -- Build a synthetic fused view with 300 spans so the advancing clock crosses the draw budget
            local rows = {}
            for j = 1, 30 do
                local r = {}
                for k = 1, 10 do
                    r[#r + 1], r[#r + 2], r[#r + 3], r[#r + 4] = k * 2, k * 2 + 1, (k % 15) + 1, (k % 4) + 1
                end
                rows[j] = r
            end
            local view = { step = 4, maxQ = 15, rows = rows }
            local ok = mv:Draw({ map = 1451, areas = { { mw = 1000, mh = 1000, fused = view, fusedDim = false } } }, 240, 160)
            local paced = mv.layCo ~= nil
            local frames = 1
            while mv.layCo do
                frames = frames + 1
                FRAME()
                assert(frames <= 301)
            end
            local fillCount = mv.shapeFillCount
            local c1 = mv.front.fills[1] and mv.front.fills[1].colour
            local rExp, gExp, bExp, aExp = HarvestChecklist.BookLayers.FusedColor(2, 15, false, 2)
            local colorMatch = c1 and math.abs(c1[1] - rExp) < 1e-6 and math.abs(c1[2] - gExp) < 1e-6
                and math.abs(c1[3] - bExp) < 1e-6 and math.abs(c1[4] - aExp) < 1e-6

            -- Keep the complete layer until the replacement is ready.
            local front = mv.front
            mv:Draw({ map = 1451, areas = {{mw=1000,mh=1000,fused={rows={rows[1],rows[2]}}}} },240,160)
            FRAME()
            assert(mv.layCo and front.frame:IsShown() and not mv.back.frame:IsShown())
            while mv.layCo do FRAME() end
            assert(not front.frame:IsShown() and mv.front.frame:IsShown())
            mv:Draw({map=1451},240,160)
            assert(not mv.front.frame:IsShown())
            -- Start another lay and cancel mid-flight via Hide()
            mv:Draw({ map = 1454, areas = { { mw = 1000, mh = 1000, fused = view, fusedDim = true } } }, 240, 160)
            local hadCo = mv.layCo ~= nil
            mv:Hide()
            local cancelled = mv.layCo == nil and FRAME()
            mv:Draw({map=1454, areas={{mw=1000,mh=1000,fused=view,fusedDim=true}}},240,160)
            while mv.layCo do FRAME() end
            assert(mv.shapeFillCount == 300 and mv.shapeSig and not mv.layingSig)
            for _, t in ipairs(mv.front.fills) do assert(t:IsShown()) end

            return {
                ok = ok,
                paced = paced,
                frames = frames,
                fillCount = fillCount,
                colorMatch = colorMatch,
                hadCo = hadCo,
                cancelled = cancelled,
            }
        end)()
assert(r.ok and r.paced and r.frames>1 and r.fillCount==300 and r.colorMatch and r.hadCo and r.cancelled)
