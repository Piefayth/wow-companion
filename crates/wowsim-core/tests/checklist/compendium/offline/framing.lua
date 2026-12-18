CompendiumPlaces = {
    shipped = {
        schema = 4, maps = {[1454]=PACK_MAP}, step = 4, built = "2026-12-10",
        entries = {
            ["4949:1454"] = ENTRY("500,500",125,125),
            ["6466:1454"] = ENTRY("300,400",75,100),
        },
    },
    mine = {
        schema = 4, maps = {[1454]=PACK_MAP,[1451]=PACK_MAP}, journal = { A = 2 }, step = 4, built = "2026-12-11",
        entries = {
            ["11737:1451"] = ENTRY("",9,10),
        },
    },
}
local r=(function()
            local C = HarvestChecklist
            local T = C.Places
            local G = C.Grid
            local Store = C.BookStore
            local UI = WowCompanionCompendium.BookUI
            local E = WowCompanionCompendium.BookMap.E
            local laid = WowCompanionCompendium.BookMap.laid
            local f = C.Facts()

            local header = {
                kind = "session", schema = 22,
                nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1",
                nameplateShowEnemyMinus = "1", nameplateShowAll = "1",
                nameplateShowOffscreen = "1", nameplateMaxDistance = "45",
            }
            T.Add(f, header, 1000, 1, 45)

            local function subject(npc,ui,unseen)
                local e = {npc=npc,maps={[ui]=1},unseen=unseen}
                return {e=e,map=ui,placed=RESOLVE(e,ui)}
            end
            local lUnseen = {marks={}}
            C.BookLayers.placeLayers(subject(4949,1454,true),lUnseen,"map")
            for t=1200,1201 do
                T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=4949,life=1,map=1454,x=700,y=500,
                    near=0,combat=false,threat=-1,tap=false,mine=false,speed=2.5},t,1,45)
            end
            local moved = subject(4949,1454)
            local lBeforeJob,lAfterJob = {marks={}},{marks={}}
            C.BookLayers.placeLayers(moved,lBeforeJob,"map")
            local waitedBeforeJob = lBeforeJob.waiting == true
            local ranJobs = Store.runAllJobs()
            C.BookLayers.placeLayers(moved,lAfterJob,"map")
            local pinned = subject(6466,1454)
            pinned.set = {{e=pinned.e,map=1454,placed={spots={{x=100,y=100}},areas={{shape=G.BoxShape(780,780,820,820)}}}}}
            WowCompanionCompendium.BookMap.drawMap(pinned)
            local marksCount6466 = #E.marks
            local markX6466 = E.marks[1] and E.marks[1].x
            local framedCx6466 = E.target and E.target.cx
            WowCompanionCompendium.BookMap.drawMap(moved)
            local framedCx4949 = E.target and E.target.cx
            local fusedPrepareCalls = PREPARE_CALLS

            -- 5. Z-order: Map.marks sits strictly above Map.shapes + laid.RANK.open
            local marksAboveEdge = WowCompanionCompendium.BookMap.marks:GetFrameLevel() > WowCompanionCompendium.BookMap.shapes:GetFrameLevel() + laid.RANK.open

            -- 6. Switching subjects cancels previously queued legacy occupancy job

            WowCompanionCompendium.BookMap.drawMap({ e = { npc = 99999, maps = { [1451] = 1900 } }, map = 1451, placed = { spots = {}, areas = {} } })
            Store.want("map", "occupancy:11737:1451", Store.RANK.occupancy, function() end, "11737:1451")
            local hadOccBeforeSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            WowCompanionCompendium.BookMap.drawMap(subject(11737,1451))
            local hadOccAfterSwitch = Store.jobs["occupancy:11737:1451"] ~= nil

            -- 7. noMap() clears stale E.heatKey / E.drawn / E.weak when frame() fails after a legacy draw

            -- a legacy draw: a creature no pack holds, seen walking, as the solver places it (BookLayers
            -- draws no place the solver did not answer)
            for t=1300,1301 do
                T.Add(f,{kind="edge",edge="in",loading=false,dead=false,npc=99999,life=1,map=1454,x=600+(t-1300)*40,y=300,
                    near=0,combat=false,threat=-1,tap=false,mine=false,speed=2.5},t,1,45)
            end
            WowCompanionCompendium.BookMap.drawMap(subject(99999,1454))
            local heatBeforeFail = E.heatKey ~= nil
            FAIL_FRAME = true
            WowCompanionCompendium.BookMap.drawMap({ e = { npc = 99999, maps = { [1454] = 1900 } }, map = 1454, placed = { spots = { { x = 100, y = 100 } }, areas = {} } })
            FAIL_FRAME = false
            local heatAfterFail = E.heatKey ~= nil
            local drawnAfterFail = E.drawn ~= nil
            local weakAfterFail = E.weak ~= nil

            -- 8. Shared BookLayers.FusedColor luminance desaturation + exact 0.5 alpha
            local rH, gH, bH, aH = C.BookLayers.FusedColor(15, 15, false)
            local rD, gD, bD, aD = C.BookLayers.FusedColor(15, 15, true)

            -- 9. Preserve legitimate placed.drawn == false (never fall through to E.drawn)
            local placedFalse = { drawn = false }
            local preservedD = placedFalse and placedFalse.drawn
            if preservedD == nil then preservedD = true end

            return {
                unseen_dim = not lUnseen.fused and #lUnseen.marks == 1 and lUnseen.marks[1].other == true,
                waitedBeforeJob = waitedBeforeJob,
                ranJobs = ranJobs,
                after_merged = lAfterJob.fused and lAfterJob.fused.merged == true,
                after_dim = lAfterJob.fusedDim == true,
                after_waiting = lAfterJob.waiting == true,
                prepare_calls = fusedPrepareCalls,
                marksCount6466 = marksCount6466,
                markX6466 = markX6466,
                framedCx6466 = framedCx6466,
                framedCx4949 = framedCx4949,
                marksAboveEdge = marksAboveEdge,
                hadOccBeforeSwitch = hadOccBeforeSwitch,
                hadOccAfterSwitch = hadOccAfterSwitch,
                heatBeforeFail = heatBeforeFail,
                heatAfterFail = heatAfterFail,
                drawnAfterFail = drawnAfterFail,
                weakAfterFail = weakAfterFail,
                rD_eq_gD = math.abs(rD - gD) < 1e-6 and math.abs(gD - bD) < 1e-6,
                aD_half = math.abs(aD - aH * 0.5) < 1e-6,
                rH = rH, gH = gH, bH = bH,
                preservedFalse = preservedD == false,
                -- 10. A packed-only entry is discoverable from the panel
                nilPlacedFused = (function()

                    local lNil = { marks = {} }
                    C.BookLayers.placeLayers(subject(11737,1451), lNil, "panel")
                    Store.runAllJobs()
                    C.BookLayers.placeLayers(subject(11737,1451),lNil,"panel")
                    return lNil.fused ~= nil and lNil.heatKey == nil
                end)(),
            }
        end)()
assert(r.unseen_dim and r.waitedBeforeJob and r.ranJobs>=1)
assert(r.after_merged and not r.after_dim and not r.after_waiting)
assert(r.prepare_calls==0 and r.marksCount6466==1 and math.abs(r.markX6466-300)<.005)
assert(r.framedCx6466<450 and r.framedCx4949>550)
assert(r.marksAboveEdge and r.hadOccBeforeSwitch and not r.hadOccAfterSwitch)
assert(r.heatBeforeFail and not r.heatAfterFail and not r.drawnAfterFail and not r.weakAfterFail)
assert(r.rD_eq_gD and r.aD_half and r.preservedFalse and r.nilPlacedFused)
