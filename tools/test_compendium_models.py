"""Compendium data, jobs and summaries run without a window or a navigation stack."""
from wowsim.compendium import setup


def publications():
    lua, _ = setup(17, chunks=[], headless=True)
    lua.execute("""
        local C=HarvestChecklist
        local B,S,X,I,L=C.Book,C.BookStore,C.BookIndex,C.BookItemModel,C.BookListModel
        C.Read()
        for i=1,100 do TICK(.05,true) if S.known() then break end end
        assert(S.known())
        local function meet(npc,map)
            S.onRecord({kind="unit",npc=npc,map=map},1,"me")
        end
        for i=1,64 do meet(i,88) end
        local read=coroutine.wrap(function()
            return X.posting("byMap",88,coroutine.yield)
        end)
        assert(not read())
        meet(65,88)
        local held
        repeat held=read() until held
        local seen={}
        for _,e in ipairs(held) do assert(not seen[e.npc]); seen[e.npc]=true end
        assert(#held==65 and seen[65] and X.forMap(88)==held)
        meet(66,88)
        assert(#held==65 and #X.forMap(88)==66)
        local function sell(npc,item,time)
            S.onRecord({kind="vendor",npc=npc,rows={{item=item,price=500}}},time or 1,"me")
        end
        local function ways(id)
            S.sliceEnd=math.huge
            I.itemWays(id)
            while S.jobs["ways:"..id] do WC.Step(S.jobs["ways:"..id],math.huge) end
            return assert(I.itemWays(id))
        end
        sell(70,99)
        assert(ways(99)[1].rows[1].src=="npc:70")
        local rev=B.ItemRev(99)
        sell(70,100,2)
        assert(B.ItemRev(99)>rev and not I.itemWays(99))
        assert(#ways(99)==0 and ways(100)[1].rows[1].src=="npc:70")

        -- Re-entering Item.itemWays while ways:<id> is in flight must not clobber job.wants
        -- or lose awaited item/quest arrivals recorded on later slices.
        local origSections = I.itemWaySections
        local awaitedItem, awaitedQuest = 888001, 888002
        I.itemWaySections = function(id, pace)
            coroutine.yield()
            C.BookFormat.want("items", awaitedItem)
            C.BookFormat.want("quests", awaitedQuest)
            return { { label = "Placeholder", rows = {} } }
        end
        assert(not I.itemWays(888000))
        local job1 = assert(S.jobs["ways:888000"])
        local wants1 = assert(job1.wants)
        -- First slice yields mid-way; a repaint calls itemWays again before completion.
        WC.Step(job1, math.huge)
        assert(S.jobs["ways:888000"] == job1)
        assert(not I.itemWays(888000))
        assert(job1.wants == wants1, "reused ways job must keep its original wants table")
        -- Finish remaining slice so awaitedItem/awaitedQuest are recorded on the job's wants.
        while S.jobs["ways:888000"] do WC.Step(S.jobs["ways:888000"], math.huge) end
        I.itemWaySections = origSections
        assert(I.itemWays(888000) ~= nil)
        C.BookFormat.arrived("items", awaitedItem)
        assert(not I.itemWays(888000), "item arrival must invalidate cached itemWays after reused in-flight job")
        -- Also check quest arrival invalidation when itemWays is called twice before slice 1 runs.
        I.itemWaySections = function(id, pace)
            C.BookFormat.want("quests", awaitedQuest)
            return { { label = "Placeholder", rows = {} } }
        end
        local job2 = assert(S.jobs["ways:888000"])
        local wants2 = assert(job2.wants)
        assert(not I.itemWays(888000))
        assert(S.jobs["ways:888000"] == job2 and job2.wants == wants2)
        while S.jobs["ways:888000"] do WC.Step(S.jobs["ways:888000"], math.huge) end
        assert(I.itemWays(888000) ~= nil)
        C.BookFormat.arrived("quests", awaitedQuest)
        assert(not I.itemWays(888000), "quest arrival must invalidate cached itemWays")
        I.itemWaySections = origSections

        -- A queued tooltip invalidates the old result once. Reading it publishes the new one.
        local origId = C.Game.CreatureIdentity
        local npcName = "Initial Vendor"
        C.Game.CreatureIdentity = function(id)
            if id == 72 then return npcName, nil, 727272, true end
            return origId(id)
        end
        sell(72, 101, 4)
        assert(C.NpcName(72) == "Initial Vendor")
        assert(ways(101)[1].rows[1].src == "npc:72")
        assert(I.itemWays(101) ~= nil)
        npcName = "Renamed Vendor"
        C.NpcUpdate("TOOLTIP_DATA_UPDATE", 727272, false)
        assert(not I.itemWays(101), "handle-specific NPC tooltip update must invalidate cached itemWays")
        local refresh = assert(S.jobs["ways:101"])
        while S.jobs["ways:101"] do WC.Step(refresh,math.huge) end
        assert(I.itemWays(101), "the job reading the new name cancelled itself")
        assert(C.NpcName(72) == npcName)
        C.Game.CreatureIdentity = origId

        local tx=assert(C.journal.tx)
        local calls={}
        local observer=S.mount(function(kind)
            assert(not tx.live)
            calls[kind]=true
        end)
        C.OnRecord(function() assert(not tx.live); calls.read=true end,{})
        C.journal.fold({kind="vendor",npc=71,rows={{item=99}}},3)
        assert(calls.read and calls.record)
        observer.close()

        local one,two=S.mount(),S.mount()
        local frost={place=C.BookPlaces.spells(),find="frost"}
        local fire={place=C.BookPlaces.spells(),find="fire"}
        L.prepare(frost,nil,one)
        L.prepare(fire,nil,two)
        local old,other=one.spell,two.spell
        assert(old~=other and S.jobs[old.slot] and S.jobs[other.slot])
        frost.find="fire"
        L.prepare(frost,nil,one)
        assert(not S.jobs[old.slot] and one.spell==other and S.jobs[other.slot].askers[one])
        one.close()
        assert(S.jobs[other.slot].askers[two])
        two.close()
        assert(not S.jobs[other.slot])

        one,two=S.mount(),S.mount()
        C.Find.Set(X.ix,"item:900001",{name={"Frost"}})
        C.Find.Set(X.ix,"item:900002",{name={"Fire"}})
        L.prepare({place=C.BookPlaces.home(),find="frost"},nil,one)
        L.prepare({place=C.BookPlaces.home(),find="fire"},nil,two)
        for i=1,500 do
            TICK(.05,true)
            if not one.search.job and not two.search.job then break end
        end
        assert(one.search.hits["item:900001"] and not one.search.hits["item:900002"])
        assert(two.search.hits["item:900002"] and not two.search.hits["item:900001"])
        local closed=one.search
        one.close()
        assert(not X.asked(closed) and X.asked(two.search))
        two.close()
        assert(not X.searching())

        tx.restored=true
        local a,b=S.mount(nil,coroutine.yield),S.mount(nil,coroutine.yield)
        local first={place=C.BookPlaces.spells(),find="frost"}
        local second={place=C.BookPlaces.spells(),find="arcane"}
        L.of=function(input) return {items={{name=input.find}}} end
        local function resume(reader)
            WC.Step(assert(S.jobs["model:"..tostring(reader)]),math.huge)
        end
        L.prepare(first,nil,a)
        L.prepare(second,nil,b)
        resume(a)
        resume(b)
        first.find="fire"
        resume(a)
        assert(not a.request.result and a.request.find=="frost")
        L.prepare(first,nil,a)
        resume(a)
        resume(a)
        assert(L.prepare(first,nil,a).items[1].name=="fire")
        a.close()
        resume(b)
        assert(L.prepare(second,nil,b).items[1].name=="arcane")
        b.close()
    """)


def zone_rows_settle():
    lua, _ = setup(17, plant=True, headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local store, list = C.BookStore, C.BookListModel
        local origMap = C_Map.GetBestMapForUnit
        local curMap = NEIGHBOUR
        C_Map.GetBestMapForUnit = function() return curMap end
        store.wake()
        for _ = 1, 10000 do
            TICK(.05)
            if store.known() and store.mapsReady() then break end
        end
        assert(store.known() and store.mapsReady())

        local function keysOf(items)
            local out = {}
            for i, it in ipairs(items) do out[i] = it.key end
            return out
        end
        local function assertNoDupHeadings(items, label)
            local seen = {}
            for _, it in ipairs(items) do
                if it.heading then
                    assert(not seen[it.key], label .. ": duplicate heading " .. tostring(it.key))
                    seen[it.key] = true
                end
            end
        end

        -- Open current zone before its places are solved (e.g. walking into MAP before prewarm).
        curMap = MAP
        local place = C.BookPlaces.list("zone", MAP, "Test Zone")
        local ent = { place = place }
        local m1 = list.of(ent)
        ent.order = m1.order
        assert(m1.waiting, "expected zone to be waiting before places solve")
        -- the rows whose place is known show at once; one still waiting for its place is not shown
        for _, it in ipairs(m1.items) do
            assert(it.key ~= "head:here", "provisional head:here must never appear")
            assert(it.heading or it.note or it.kind == "fact" or not it.pending, "a row waiting for its place showed: " .. tostring(it.key))
        end
        assertNoDupHeadings(m1.items, "waiting")
        local firstKeys = keysOf(m1.items)
        local function holds(items, shown, label)
            for i, key in ipairs(shown) do
                assert(items[i] and items[i].key == key, label .. ": shown row " .. key .. " moved from " .. i)
            end
        end

        -- Solve places and redraw the same entry (as BookTab.draw carries ent.order).
        store.sliceEnd = math.huge
        store.solve()
        local m2 = list.of(ent)
        ent.order = m2.order
        assert(not m2.waiting and not m2.claimsPending, "expected zone to be settled after solve")
        assertNoDupHeadings(m2.items, "settled")
        if not (#firstKeys == 1 and firstKeys[1] == "pending") then holds(m2.items, firstKeys, "solved") end
        -- the rows placed since go after every row shown, under Added since
        local laterAt
        for i, it in ipairs(m2.items) do if it.key == "head:later" then laterAt = i end end
        assert(laterAt == nil or laterAt > #firstKeys, "Added since comes after the rows shown")
        -- the one reorder is the next time the list is entered: the same rows, in order, no Added since
        local fresh = list.of({ place = place })
        local freshSet, settledSet = {}, {}
        for _, it in ipairs(fresh.items) do
            assert(it.key ~= "head:later", "a list entered again has no Added since")
            if not it.heading then freshSet[it.key] = true end
        end
        for _, it in ipairs(m2.items) do if not it.heading then settledSet[it.key] = true end end
        for k in pairs(freshSet) do assert(settledSet[k], "entered again, row " .. k .. " was missing before") end
        for k in pairs(settledSet) do assert(freshSet[k], "entered again, row " .. k .. " went") end
        local settledKeys = keysOf(m2.items)

        -- A late entity in a zone shown: the rows shown stay where they are, the list never blanks,
        -- and the late row goes after them under Added since.
        store.onRecord({ kind = "unit", npc = 99901, map = MAP, x = 400, y = 600, reaction = 5, level = 5 }, 999, "me")
        local mLive = list.of(ent)
        ent.order = mLive.order
        holds(mLive.items, settledKeys, "live sighting")
        store.solve()
        local m3 = list.of(ent)
        ent.order = m3.order
        assertNoDupHeadings(m3.items, "after late row")
        holds(m3.items, settledKeys, "after late row")
        local foundLate = false
        for i, it in ipairs(m3.items) do
            if it.key == "npc:99901" then foundLate = true assert(i > #settledKeys, "the late entity went after the rows shown") end
        end
        assert(foundLate, "late entity must appear in settled zone list")

        -- If claims fail, zone must settle honestly instead of hanging behind pending forever.
        store.claimsDone, store.claimsMarked, store.claims.failed = false, false, true
        local mFail = list.of({ place = place })
        assert(not mFail.waiting and not mFail.claimsPending, "failed claims must not hang zone list behind pending")
        store.claims.failed, store.claimsDone, store.claimsMarked = nil, true, true

        C_Map.GetBestMapForUnit = origMap
    """)


def projection_survives_gc():
    lua, _ = setup(17, chunks=[], headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local S = C.BookStore
        C.Read()
        for _ = 1, 100 do TICK(.05, true) if S.known() then break end end
        assert(S.known())

        -- Register a multi-window object claim (not an immediate single-point answer).
        local origObj, origPresent = C.Claims.Object, C.Claims.Present
        local claim = { points = { [MAP] = { { x = 400, y = 500 }, { x = 410, y = 510 } } } }
        C.Claims.Object = function(id) return id == 999123 and claim or origObj(id) end
        C.Claims.Present = function(c) return c == claim or origPresent(c) end

        local reader = S.mount()
        local function solve()
            local e = assert(S.entry("object", 999123))
            local p, pending = S.placeOf(e, MAP, reader)
            assert(pending and not p, "multi-window claim must start pending")
            S.sliceEnd = math.huge
            S.solve()
            p, pending = S.placeOf(e, MAP, reader)
            assert(not pending and p and p.source == "eg_window" and #p.spots >= 1)
        end
        solve()

        -- Drop the weak catalogue entry via GC while the reader still retains the projection.
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.catalogue.objects[999123] == nil, "weak catalogue entry should be collected")

        -- Rebuilding the entry must find the retained projection immediately without re-solving.
        local rebuilt = assert(S.entry("object", 999123))
        local p2, pending2 = S.placeOf(rebuilt, MAP, reader)
        assert(not pending2 and p2 and p2.source == "eg_window" and #p2.spots >= 1,
            "rebuilt entry must find its retained projection immediately")

        reader.close()
        C.Claims.Object, C.Claims.Present = origObj, origPresent
    """)


def main():
    publications()
    zone_rows_settle()
    projection_survives_gc()
    lua, _ = setup(17, plant=True, headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local store, list, item = C.BookStore, C.BookListModel, C.BookItemModel
        assert(HarvestChecklist.BookState == nil and C.BookUI == nil and C.BookNav == nil)
        assert(not C.BookMap and not C.BookGuide and C.Fused and not C.BookReader and not store.loading.W)
        local home = {place=C.BookPlaces.home()}
        local function summary(ready)
            local model = list.homeItems(home)
            assert(#model.items > 0 and #model.homeFacts == 1)
            local row = model.homeFacts[1]
            assert(row[1] == "To do" and (row[2] ~= "…") == ready, "To do")
            assert(not C.BookIndex.homeKnown and not C.BookIndex.homeFacts)
        end
        summary(false)
        C.BookStore.wake()
        for i=1,10000 do
            TICK(.05)
            if store.known() then break end
        end
        assert(store.known())
        store.sliceEnd = math.huge
        list.homeItems(home)
        store.solve()
        summary(true)
        C.BookIndex.search("wolf")
        list.homeItems(home)
        assert(not home.order and not home.query)
        C.BookIndex.search("")
        local e = assert(store.book.npcs[4])
        local p = store.placeOf(e, MAP)
        if not p then store.solve(); p = assert((store.placeOf(e, MAP))) end
        local function facts(fused)
            local rows, where = C.BookEntityModel.thingFactRows({e=e, map=MAP, placed=p}, p, {heat=true, fused=fused})
            local heat
            for _, row in ipairs(rows) do
                assert(row[1] ~= "Roam" and row[1] ~= "Empty" and row[2] ~= "working out")
                if row[1] == "Heat" then assert(not heat); heat = row end
            end
            assert(where)
            return heat, #rows
        end
        local before, count = facts(false)
        assert(before[2] == "…" and before.hasSubSlot and not before.sub)
        store.setHeat("4:"..MAP,p,{most={4,10},empty=3})
        local after, n = facts(false)
        assert(n == count and after[2] == "4 of 10 looks" and after.hasSubSlot)
        assert(after.sub == "3 empty (10+ looks)" and not facts(true))
        local sections, gaps = item.itemSections(159)
        assert(#sections > 0 and gaps and not C.BookMarket.gaps)
        store.heatWork("item")
        assert(item.itemWays(159) and #item.itemSections(159) > 0)
        C.Sources.ItemAvailability = function() return nil, "loaded" end
        for _, where in ipairs({"bags","worn","bank"}) do
            C_Item.GetItemCount = function(id, bank) return (bank or where~="bank") and 1 or 0 end
            GetInventoryItemID = function(_,slot) if where=="worn" and slot==1 then return 6948 end end
            assert(store.itemSeen(6948),where)
            local section = item.getItSection(6948, {})
            assert(section.rows[1].note=="Where it comes from: not known.",where)
        end
        C.Sources.Loot = function() return {
            Haul=function(scope)
                assert(scope=="all")
                return {runs={{key="kill",n=4752,c=842550,i={[42]=636}}}}
            end,
            Drops=function() return {},11324500,636 end,
        } end
        local items, waiting, right = list.haulList({filter="ever"})
        assert(not waiting and items[1].note=="636 unpriced")
        assert(right=="12167050c",right)
    """)
    print("Headless Home, Heat, Fused suppression and item jobs passed.")


def fast_tab_caches():
    lua, _ = setup(17, chunks=[], headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local B, R, S, X, Fmt = C.Book, C.Game, C.BookStore, C.BookIndex, C.BookFormat
        R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
        local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
        C.Map = function() return mapDim end
        R.PlayerMap = function() return MAP end
        R.PlayerPlace = function() return 0.5, 0.5 end
        C.Read()
        for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
        assert(S.mapsReady())
        S.wake()
        assert(S.warmedMap == MAP and S.during)

        -- Finding 3a: Store.localRow must refresh NPC name after general TOOLTIP_DATA_UPDATE.
        local origId, origTip = R.CreatureIdentity, R.TooltipUpdate
        local npcName, npcTitle = nil, nil
        R.CreatureIdentity = function(id)
            if id == 12345 then return npcName, nil, nil, npcName ~= nil end
            if id == 55510 then return "Randal", npcTitle, nil, npcTitle ~= nil end
            return origId(id)
        end
        R.TooltipUpdate = function(arg)
            if arg == nil then return true end
            return origTip(arg)
        end
        S.onRecord({ kind = "unit", npc = 12345, map = MAP, x = 500, y = 500 }, 10, "me")
        local eNpc = assert(S.entry("npc", 12345))
        local place12345 = { spots = { { x = 500, y = 500, r = 0 } }, areas = {} }
        S.places["12345:" .. MAP] = place12345
        S.answers["place:npc:12345:" .. MAP] = { facts = C.Facts(), rev = C.Places.EvidenceRev(C.Facts(), 12345, MAP), value = place12345 }
        local r1 = S.localRow(eNpc, MAP, 500, 500)
        assert(r1.name == "Creature 12345", r1.name)
        npcName = "Bramwell"
        C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
        S.dirty("npc")
        local r2 = S.localRow(eNpc, MAP, 500, 500)
        assert(r2.name == "Bramwell", "stale localRow NPC name after general tooltip update: " .. tostring(r2.name))

        -- Finding 3b: Store.localRow must refresh object name after item arrival.
        local origItemName = R.ItemName
        local itemName = nil
        R.ItemName = function(id)
            if id == 77701 then return itemName end
            return origItemName(id)
        end
        S.onRecord({ kind = "loot", src = "object", id = 55501, map = MAP, x = 500, y = 500, items = { [77701] = 1 } }, 11, "me")
        local eObj = assert(S.entry("object", 55501))
        local ro1 = S.localRow(eObj, MAP, 500, 500)
        assert(ro1.name == "Container", ro1.name)
        itemName = "Silver Ore"
        Fmt.arrived("items", 77701)
        S.dirty("item", 77701)
        local ro2 = S.localRow(eObj, MAP, 500, 500)
        assert(ro2.name == "Silver Ore (container)", "stale localRow object name after item arrival: " .. tostring(ro2.name))
        R.ItemName = origItemName

        -- Finding 3c: Store.localRow must refresh quest-object name after quest arrival.
        local origQuestTitle = R.QuestTitle
        local qTitle = nil
        R.QuestTitle = function(id)
            if id == 88801 then return qTitle end
            return origQuestTitle(id)
        end
        S.onRecord({ kind = "offer", src = "object", id = 55502, map = MAP, x = 500, y = 500, rows = { { quest = 88801, state = "offer" } } }, 12, "me")
        local eQObj = assert(S.entry("object", 55502))
        local rq1 = S.localRow(eQObj, MAP, 500, 500)
        assert(rq1.name == "Something with a quest", rq1.name)
        qTitle = "Wanted: Hogger"
        Fmt.arrived("quests", 88801)
        S.dirty("quest", 88801)
        local rq2 = S.localRow(eQObj, MAP, 500, 500)
        assert(rq2.name == "Wanted: Hogger (object)", "stale localRow quest-object name: " .. tostring(rq2.name))
        R.QuestTitle = origQuestTitle

        -- Finding 3d: Store.dirty("list") with key == nil must flush Store.during.rows.
        assert(next(S.during.rows) ~= nil)
        S.dirty("list")
        assert(next(S.during.rows) == nil, "Store.dirty('list') with nil key left stale Store.during.rows")

        -- Finding 4: FX.ans[e] must invalidate on general TOOLTIP_DATA_UPDATE so riding trainers update.
        S.onRecord({ kind = "unit", npc = 55510, map = MAP, x = 510, y = 510 }, 13, "me")
        local eRider = assert(S.entry("npc", 55510))
        local beforeAns = X.answersOf(eRider)
        assert(not beforeAns.riding)
        npcTitle = "Riding Trainer"
        C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
        local afterWanted = X.answersOf(eRider, { X.pick("riding") })
        assert(afterWanted.riding == "yes", "stale FX.ans[e] defeated general TOOLTIP_DATA_UPDATE (wanted)")
        local afterFull = X.answersOf(eRider)
        assert(afterFull.riding == "yes", "stale FX.ans[e] defeated general TOOLTIP_DATA_UPDATE (full)")

        R.CreatureIdentity, R.TooltipUpdate = origId, origTip
    """)
    print("BookStore.localRow and FX.answersOf cache invalidation passed.")


def fast_tab_keys():
    from pathlib import Path
    lua, _ = setup(17, chunks=[], headless=True)
    blm_src = (Path(__file__).resolve().parents[1] / "addon/Harvest_Checklist/BookListModel.lua").read_text(encoding="utf8")
    lua.globals().BLM_SRC = blm_src
    lua.execute("""
        local C = HarvestChecklist
        local B, T, R, S, X, L, P, Fmt = C.Book, C.Places, C.Game, C.BookStore, C.BookIndex, C.BookListModel, C.BookPlaces, C.BookFormat
        R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
        R.MapOrigin = function(id) return 1, 1000, 1000 end
        local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
        C.Map = function() return mapDim end
        R.PlayerMap = function() return MAP end
        R.PlayerPlace = function() return 0.1, 0.1 end
        R.PlayerFaction = function() return "Alliance" end
        local mapArt = 1001
        R.MapArtID = function() return mapArt end
        local curMe = "charA"
        C.Sources.CharacterID = function() return curMe end
        Fmt.me = C.Sources.CharacterID
        local doneQuests, onQuests = {}, {}
        R.QuestDone = function(q) return doneQuests[q] == true end
        R.QuestReady = function() return false end
        R.OnQuest = function(q) return onQuests[q] == true end

        C.Read()
        for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
        assert(S.mapsReady())

        -- Helper to settle List.prepare for Home.
        local reader = S.mount(function() end)
        local ent = { place = P.home() }
        local function settleHome()
            local m = L.prepare(ent, nil, reader)
            if S.pending(reader.model) then
                for i = 1, 50 do
                    TICK(.05, true)
                    if not S.pending(reader.model) then break end
                end
                m = L.prepare(ent, nil, reader)
            end
            return m
        end

        -- Finding 2a: Fmt.me() character identity must be part of homeCurrent.
        S.onRecord({ kind = "offer", src = "npc", id = 66001, map = MAP, x = 100, y = 100,
            rows = { { quest = 66101, state = "offer" } } }, 10, "charA")
        local mA = settleHome()
        assert(mA.homeFacts[1][2] == "1", "expected 1 todo for charA, got " .. tostring(mA.homeFacts[1][2]))
        curMe = "charB"
        local mB = settleHome()
        assert(mB.homeFacts[1][2] == "0", "reused charA todo count for charB: " .. tostring(mB.homeFacts[1][2]))

        -- Finding 2b: QUEST_TURNED_IN and QUEST_REMOVED (without QUEST_LOG_UPDATE) must invalidate Home.
        curMe = "charA"
        assert(settleHome().homeFacts[1][2] == "1")
        local homeEvFrame = WC.KeptFrame("HarvestChecklist/Home")
        local onEv = homeEvFrame:GetScript("OnEvent")
        doneQuests[66101] = true
        onEv(homeEvFrame, "QUEST_TURNED_IN", 66101)
        assert(settleHome().homeFacts[1][2] == "0", "QUEST_TURNED_IN did not invalidate cached Home todo count")

        doneQuests[66101] = false
        onQuests[66101] = true
        onEv(homeEvFrame, "QUEST_ACCEPTED", 66101)
        assert(settleHome().homeFacts[1][2] == "0")
        onQuests[66101] = false
        onEv(homeEvFrame, "QUEST_REMOVED", 66101)
        assert(settleHome().homeFacts[1][2] == "1", "QUEST_REMOVED did not invalidate cached Home todo count")

        -- Finding 2c: dev-load reload of BookListModel.lua must not reset quest revision counter to 0.
        doneQuests[66101] = true
        assert(loadstring(BLM_SRC, "@addon/Harvest_Checklist/BookListModel.lua"))()
        L = C.BookListModel
        assert(settleHome().homeFacts[1][2] == "0", "dev-load reload of BookListModel.lua reused stale ent.prepared")
        doneQuests[66101] = false

        -- Finding 5a: Phase art ID (R.MapArtID) change on same map must invalidate nearestAll / Home.
        S.onRecord({ kind = "vendor", npc = 66002, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 20, "charA")
        local ePhase = assert(S.entry("npc", 66002))
        C.Facts().rev["66002:" .. MAP] = { n = 1 }
        local place66002 = { spots = { { x = 100, y = 100, r = 0 }, { x = 400, y = 400, r = 0 } }, areas = {} }
        S.places["66002:" .. MAP] = place66002
        S.answers["place:npc:66002:" .. MAP] = { facts = C.Facts(), rev = 1, value = place66002 }
        -- Interactions on two different phases (1001 at 100,100; 1002 at 400,400)
        C.Facts().interactions[66002] = {
            { map = MAP, service = "merchant", art = 1001, source = "direct_window",
              surface = { c = 1, x = 900, y = 900, z = 0, ze = 0.1, mapX = 100, mapY = 100 } },
            { map = MAP, service = "merchant", art = 1002, source = "direct_window",
              surface = { c = 1, x = 600, y = 600, z = 0, ze = 0.1, mapX = 400, mapY = 400 } },
        }
        mapArt = 1001
        local function tileRight(model, key)
            for _, it in ipairs(model.items) do if it.key == key then return it.right end end
        end
        local mPhase1 = settleHome()
        local dPhase1 = tileRight(mPhase1, "pick:vendor")
        assert(dPhase1 == "0 yd", "expected 0 yd in phase 1001, got " .. tostring(dPhase1))
        mapArt = 1002
        local mPhase2 = settleHome()
        local dPhase2 = tileRight(mPhase2, "pick:vendor")
        assert(dPhase2 ~= "0 yd" and dPhase2 ~= dPhase1, "phase art change reused wrong-phase distance: " .. tostring(dPhase2))

        -- Finding 5b: Post-dialog `at` corroboration (`v.fixes = {fix}`) must bump EvidenceRev and invalidate candidates.
        S.onRecord({ kind = "vendor", npc = 66003, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 30, "charA")
        local eCorr = assert(S.entry("npc", 66003))
        C.Facts().rev["66003:" .. MAP] = { n = 1 }
        local place66003 = { spots = { { x = 100, y = 100, r = 0 }, { x = 400, y = 400, r = 0 } }, areas = {} }
        S.places["66003:" .. MAP] = place66003
        S.answers["place:npc:66003:" .. MAP] = { facts = C.Facts(), rev = 1, value = place66003 }
        local facts = C.Facts()
        facts.interactions[66003] = {
            { map = MAP, service = "merchant", art = 1002, x = 400, y = 400, enterX = 400, enterY = 400,
              source = "approach", services = {} },
        }
        facts.scopes["s1"] = {
            schema = 17, trust = true, stretch = 1, k = 1, art = 1002, lastMap = MAP,
            close = { L1 = { npc = 66003, map = MAP, x = 400, y = 400, visit = 1, opened = 50 } },
        }
        local _, sBefore = L.nearestAll()
        local revBefore = T.EvidenceRev(facts, 66003, MAP)
        T.Add(facts, { kind = "at", map = MAP, x = 400, y = 400, art = 1002, z = 10, ze = 0.1, ms = 100 }, 50, "s1")
        local revAfter = T.EvidenceRev(facts, 66003, MAP)
        assert(revAfter > revBefore, "post-dialog at corroboration did not bump EvidenceRev")
        local _, sAfter = L.nearestAll()
        assert(sAfter ~= sBefore, "post-dialog at corroboration reused stale services cache")

        -- Finding 5c: C.Fused.Packs() swap before Store.wake() must invalidate candidates.
        local _, sPack1 = L.nearestAll()
        CompendiumPlaces = { shipped = { schema = 4, step = 4, maps = {}, entries = {} } }
        local _, sPack2 = L.nearestAll()
        assert(sPack2 ~= sPack1, "C.Fused.Packs() swap before Store.wake() reused stale services cache")
        CompendiumPlaces = nil
    """)
    print("Home/Services cache keys (Fmt.me, quests, dev-load, MapArtID, at-corroboration, Fused packs) passed.")


def fast_tab_partial_and_nil_map():
    lua, _ = setup(17, chunks=[], headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local R, S, L, P, Fmt = C.Game, C.BookStore, C.BookListModel, C.BookPlaces, C.BookFormat
        local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
        R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
        C.Map = function() return mapDim end
        local curMap, curX, curY = MAP, 0.1, 0.1
        R.PlayerMap = function() return curMap end
        R.PlayerPlace = function() if curMap then return curX, curY end end
        R.PlayerFaction = function() return "Alliance" end
        local sessionHaul = { at = time() - 300, k = 2, runs = { { key = "kill", n = 2, c = 100, i = {} } } }
        C.Sources.Loot = function() return {
            Haul = function() return sessionHaul end,
            Drops = function() return {}, 0, 0 end,
        } end

        C.Read()
        for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
        assert(S.mapsReady())

        -- Seed one narrow-map vendor so Home and Services have a measured candidate.
        S.onRecord({ kind = "vendor", npc = 67001, map = MAP, x = 100, y = 100, rows = { { item = 159, price = 5 } } }, 10, "me")
        C.Facts().rev["67001:" .. MAP] = { n = 1 }
        local place67001 = { spots = { { x = 100, y = 100, r = 0 } }, areas = {} }
        S.places["67001:" .. MAP] = place67001
        S.answers["place:npc:67001:" .. MAP] = { facts = C.Facts(), rev = 1, value = place67001 }

        local function byKey(items, key)
            for _, it in ipairs(items) do if it.key == key then return it end end
        end

        -- Finding 6a & 6b: Partial coverage (claims still completing: mapsReady == false, failed == nil)
        S.claimsDone = false
        S.claimsMarked = false
        S.claims.failed = nil
        assert(not S.mapsReady())

        local svcEnt = { place = P.list("services", nil, "Services") }
        assert(S.loading.claims.forPlace(svcEnt), "Services must declare claims dependency in needsClaims")
        assert(S.loading.claims.pending(svcEnt), "Services claims loader must be pending while mapsReady is false")

        local svcPartial = L.of(svcEnt)
        local svcHead = byKey(svcPartial.items, "head:services")
        assert(svcHead and svcHead.heading == "Nearest so far",
            "Services partial view must label heading 'Nearest so far', got " .. tostring(svcHead and svcHead.heading))
        local svcVendor = byKey(svcPartial.items, "pick:vendor")
        assert(svcVendor and svcVendor.right == "0 yd" and svcVendor.partial == true,
            "Services partial measured row must carry partial=true")
        assert(svcPartial.waiting == true)

        local homeEnt = { place = P.home() }
        local homePartial = L.homeItems(homeEnt, false)
        local homeHead = byKey(homePartial.items, "head:nearest")
        assert(homeHead and homeHead.heading == "Nearest so far",
            "Home partial view must label heading 'Nearest so far', got " .. tostring(homeHead and homeHead.heading))
        local homeVendor = byKey(homePartial.items, "pick:vendor")
        assert(homeVendor and homeVendor.right == "0 yd" and homeVendor.partial == true,
            "Home partial measured tile must carry partial=true")
        assert(homePartial.waiting == true)

        -- Finding 6c: Claims failed -> honest incomplete label, no permanent '...' or stuck waiting.
        S.claims.failed = true
        local homeFailed = L.homeItems(homeEnt, false)
        local fh = byKey(homeFailed.items, "head:nearest")
        assert(fh and fh.heading == "Nearest so far" and fh.right == "records incomplete",
            "Home failed claims must show 'Nearest so far' / 'records incomplete'")
        local fBank = byKey(homeFailed.items, "pick:bank")
        assert(fBank and fBank.right == "--", "Home failed claims missing tile must show '--', got " .. tostring(fBank and fBank.right))
        assert(homeFailed.homeFacts[1][2] == "--", "Home failed claims To do must not stay pending")
        assert(not homeFailed.waiting, "Home failed claims must not stay stuck waiting")

        local svcFailed = L.of(svcEnt)
        local sfh = byKey(svcFailed.items, "head:services")
        assert(sfh and sfh.heading == "Nearest so far" and sfh.right == "records incomplete",
            "Services failed claims must show 'Nearest so far' / 'records incomplete'")
        local sfBank = byKey(svcFailed.items, "pick:bank")
        assert(sfBank and sfBank.right == "--", "Services failed claims missing row must show '--'")
        assert(not svcFailed.waiting, "Services failed claims must not stay stuck waiting")

        -- Restore mapsReady -> complete labels restored.
        S.claims.failed = nil
        S.claimsDone = true
        S.claimsMarked = true
        assert(S.mapsReady())
        local svcReady = L.of(svcEnt)
        assert(byKey(svcReady.items, "head:services").heading == "Nearest")
        assert(not byKey(svcReady.items, "pick:vendor").partial)
        local homeReady = L.homeItems(homeEnt, false)
        assert(byKey(homeReady.items, "head:nearest").heading == "Nearest")
        assert(not byKey(homeReady.items, "pick:vendor").partial)

        -- Finding 7: Cold Home with R.PlayerMap() == nil must not stay stuck on skeleton;
        -- it must show Session age & worth and 'no map known', then recover when map becomes known.
        curMap = nil
        local reader = S.mount(function() end)
        local nilEnt = { place = P.home() }
        local function settle()
            local m = L.prepare(nilEnt, nil, reader)
            if S.pending(reader.model) then
                for i = 1, 50 do
                    TICK(.05, true)
                    if not S.pending(reader.model) then break end
                end
                m = L.prepare(nilEnt, nil, reader)
            end
            return m
        end
        local mNil = settle()
        local sessRow = byKey(mNil.items, "home:session")
        assert(sessRow and sessRow.right:find("5m", 1, true) and sessRow.right:find(Fmt.money(100), 1, true),
            "nil-map Home left Session blank (stuck on skeleton): " .. tostring(sessRow and sessRow.right))
        local nh = byKey(mNil.items, "head:nearest")
        assert(nh and nh.right == "no map known", "nil-map Home must say 'no map known', got " .. tostring(nh and nh.right))
        assert(byKey(mNil.items, "pick:vendor").right == "--", "nil-map Home tile must show '--'")
        assert(mNil.homeFacts[1][2] == "--", "nil-map Home To do must show '--'")
        assert(not mNil.waiting, "nil-map Home must not stay stuck waiting")

        -- Recover when R.PlayerMap() becomes known.
        curMap, curX, curY = MAP, 0.1, 0.1
        local mRec = settle()
        assert(byKey(mRec.items, "home:here").name == "Zone " .. MAP, "did not recover zone name when map became known")
        assert(byKey(mRec.items, "pick:vendor").right == "0 yd", "did not recover nearest vendor when map became known")
        assert(byKey(mRec.items, "head:nearest").right == nil)
        assert(mRec.homeFacts[1][2] == "0")
    """)
    print("Partial coverage labels and nil-map Home recovery passed.")


def unified_page_wait():
    lua, _ = setup(17, chunks=[], headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local R, S, L, P = C.Game, C.BookStore, C.BookListModel, C.BookPlaces
        R.MapInfo = function(id) return { mapID = id, mapType = 3, name = "Zone " .. id } end
        C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
        R.PlayerMap = function() return MAP end
        R.PlayerPlace = function() return 0.5, 0.5 end

        -- Distinct non-empty labels for claims and model.
        local claimsWords = S.loading.claims.words
        local modelWords = S.loading.model.words
        local placesWords = S.loading.places.words
        assert(type(claimsWords) == "string" and #claimsWords > 0)
        assert(type(modelWords) == "string" and #modelWords > 0)
        assert(claimsWords ~= modelWords, "claims and model must have distinct words: " .. claimsWords)

        C.Read()
        for i = 1, 100 do TICK(.05, true); if S.mapsReady() then break end end
        assert(S.mapsReady())

        -- Interleaving model and places on one page: one monotonic wait, never flipping back to model.
        local reader = S.mount(function() end)
        local ent = { place = P.list("zone", MAP, "Zone " .. MAP) }
        reader.place = ent
        local slot = "model:" .. tostring(reader)
        reader.model = slot

        local function startModel()
            S.jobs[slot] = { key = slot, askers = {} }
        end
        local function finishModel(remaining)
            S.jobs[slot] = nil
            reader.awaited = {}
            for _, k in ipairs(remaining) do reader.awaited[k] = true end
        end

        local keys = { "71001:" .. MAP, "71002:" .. MAP, "71003:" .. MAP, "71004:" .. MAP, "71005:" .. MAP }
        local seenWords, shares = {}, {}
        local function sample()
            local words, d, t, _, stage, stages, measured = reader.state()
            assert(words ~= nil, "expected active wait")
            assert(stage == 1 and stages == 1, "expected unified single-stage wait")
            if #shares > 0 then
                assert(d >= shares[#shares], ("progress went backwards: %d -> %d (%s)"):format(shares[#shares], d, words))
            end
            assert(d < 1000, "wait reported 100% while still pending: " .. d)
            seenWords[#seenWords + 1] = words
            shares[#shares + 1] = d
            return words, d, t, measured
        end

        -- 1. Initial model build before places are known -> model words, unmeasured.
        startModel()
        local w0, d0, t0, m0 = sample()
        assert(w0 == modelWords and d0 == 0 and t0 == 0 and not m0, tostring(w0))

        -- 2. Model finishes and discovers 5 places -> advances to places words, measured.
        finishModel(keys)
        local w1, d1, t1, m1 = sample()
        assert(w1 == placesWords and d1 == 0 and t1 == 1000 and m1, tostring(w1))

        -- 3. First place solves -> progress strictly increases.
        local function publishPlace(k, x)
            local v = { spots = { { x = x, y = 10, r = 0 } }, areas = {} }
            S.places[k] = v
            S.answers["place:npc:" .. k] = { facts = C.Facts(), rev = 0, value = v }
        end
        publishPlace(keys[1], 10)
        local w2, d2 = sample()
        assert(w2 == placesWords and d2 > d1, ("expected increase after solve 1: %d -> %d"):format(d1, d2))

        -- 4. Model starts again while places 2..5 are still pending -> MUST NOT flip back to model words.
        startModel()
        local w3, d3, t3, m3 = sample()
        assert(w3 == placesWords and d3 == d2 and t3 == 1000 and m3,
            ("flipped back during interleaving model: %s (%d)"):format(tostring(w3), d3))

        -- 5. Place 2 solves while model is running -> progress still strictly increases.
        publishPlace(keys[2], 20)
        local w4, d4 = sample()
        assert(w4 == placesWords and d4 > d3, ("expected increase during model: %d -> %d"):format(d3, d4))

        -- 6. Model finishes and resets reader.awaited to only the 3 remaining unsolved places.
        finishModel({ keys[3], keys[4], keys[5] })
        local w5, d5 = sample()
        assert(w5 == placesWords and d5 == d4,
            ("model rebuild reset progress: %d -> %d"):format(d4, d5))

        -- 7. Places 3..5 solve one by one; final model rebuild starts after place 5 solves.
        local prev = d5
        for i = 3, 5 do
            publishPlace(keys[i], i * 10)
            if i == 5 then startModel() end
            local wi, di = sample()
            assert(wi == placesWords and di > prev,
                ("solve %d did not advance monotonically: %s %d -> %d"):format(i, tostring(wi), prev, di))
            prev = di
        end

        -- 8. Final model finishes -> wait clears cleanly.
        finishModel({})
        assert(reader.state() == nil, "wait did not clear after model and places settled")
        assert(reader.wait == nil, "reader.wait was not cleared")

        -- Verify no stage ever reappeared after leaving it.
        local closed = {}
        local lastWord
        for _, w in ipairs(seenWords) do
            if lastWord and w ~= lastWord then closed[lastWord] = true end
            assert(not closed[w], "stage label flipped back to " .. w)
            lastWord = w
        end

        -- Also verify claims -> places transition uses distinct claims words and advances monotonically.
        local claimsReader = S.mount(function() end)
        local svcEnt = { place = P.list("services", nil, "Services") }
        claimsReader.place = svcEnt
        S.claimsDone = false
        S.claimsMarked = false
        S.claims.failed = nil
        S.claims.done, S.claims.total = 0, 10
        local cw0, cd0 = claimsReader.state()
        assert(cw0 == claimsWords and cd0 == 0, tostring(cw0))
        S.claims.done = 5
        local cw1, cd1 = claimsReader.state()
        assert(cw1 == claimsWords and cd1 > cd0, ("claims progress stuck: %d -> %d"):format(cd0, cd1))
        S.claims.done = 10
        local cw2, cd2 = claimsReader.state()
        assert(cw2 == claimsWords and cd2 > cd1 and cd2 < 1000)
        -- Claims finishes, places still pending -> advances monotonically into places.
        S.claimsDone, S.claimsMarked = true, true
        claimsReader.awaited["71099:" .. MAP] = true
        local pw0, pd0 = claimsReader.state()
        assert(pw0 == placesWords and pd0 >= cd2 and pd0 < 1000,
            ("claims -> places jump failed: %s %d vs %d"):format(tostring(pw0), pd0, cd2))
        publishPlace("71099:" .. MAP, 10)
        assert(claimsReader.state() == nil)
        reader.close()
        claimsReader.close()
    """)
    print("Unified monotonic page wait and distinct claims/model words passed.")


def zone_prewarm_and_change():
    lua, _ = setup(17, plant=True, claims=True, headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local R, S, L, P, M = C.Game, C.BookStore, C.BookListModel, C.BookPlaces, Harvest.Model
        local mapDim = { w = 1000, h = 1000, cols = 250, rows = 250 }
        local origMapInfo, origMap = R.MapInfo, C.Map
        R.MapInfo = function(id)
            if id == MAP or id == NEIGHBOUR then return { mapID = id, mapType = 3, name = "Zone " .. id } end
            return origMapInfo(id)
        end
        C.Map = function(id)
            if id == MAP or id == NEIGHBOUR then return mapDim end
            return origMap(id)
        end
        local curMap = MAP
        R.PlayerMap = function() return curMap end
        R.PlayerPlace = function() return 0.5, 0.5 end
        R.PlayerFaction = function() return "Horde" end

        -- Append a second zone (NEIGHBOUR) with a vendor and creature sighting to the planted journal chunk.
        local z1, z2 = MAP, NEIGHBOUR
        local extra = {
            M.Line({ kind = "at", map = z2, x = 480, y = 520 }, 500),
            M.Line({ kind = "dialog", what = "merchant", src = "npc", id = 72003, map = z2, x = 480, y = 520 }, 502),
            M.Line({ kind = "vendor", npc = 72003, map = z2, x = 480, y = 520, rows = { { item = 159, price = 5 } } }, 502),
            M.Line({ kind = "dialog", what = "gossip", src = "npc", id = 72004, map = z2, x = 700, y = 500 }, 505),
            M.Line({ kind = "unit", via = "plate", npc = 72004, map = z2, x = 700, y = 500, class = "normal",
                dead = false, combat = false, threat = -1, tap = false, mine = false, level = 10, reaction = 4, attack = true }, 505),
        }
        HarvestDB.chunks[HarvestDB.seq] = HarvestDB.chunks[HarvestDB.seq] .. "\\n" .. table.concat(extra, "\\n")

        -- Finish journal read with Compendium tab closed -> claims + current zone prewarm run in tier-3 background slices.
        local solvesBefore = S.solves
        C.Read()
        for i = 1, 800 do
            TICK(.05, true)
            for _, j in pairs(S.jobs) do
                if j.askers and j.askers.zone and not next(j.askers, next(j.askers)) then
                    assert((j.parked and j.tier == nil or j.tier == S.RANK.zone) and not j.combat,
                        "zone prewarm job ran outside tier-3 background: " .. tostring(j.key) .. " tier=" .. tostring(j.tier))
                end
            end
            if S.mapsReady() and S.during and S.during.warmed then break end
        end
        assert(S.mapsReady(), "claims did not finish in background")
        assert(S.warmedMap == z1 and S.during and S.during.warmed, "current zone did not prewarm in background")
        assert(S.solves > solvesBefore, "expected current zone places solved in background, solves=" .. S.solves)
        assert(not S.places["72003:" .. z2] and not S.places["72004:" .. z2], "unrelated zone 2 should not prewarm")

        -- First open of Services, Home, and current zone must open ready with zero additional solves
        -- even after a full GC (proving "zone" prewarm retains current-zone geometry across GC).
        local solvesAfterWarm1 = S.solves
        local warmedBeforeGC = {}
        S.eachWarmedPlace(function(e, p) warmedBeforeGC[C.BookFormat.keyOf(e)] = p.rank end)
        assert(next(warmedBeforeGC), "expected warmed places on z1")
        local z1PlacesBefore = {}
        for k, v in pairs(S.places) do
            if k:match(":" .. z1 .. "$") and v then z1PlacesBefore[k] = true end
        end
        assert(next(z1PlacesBefore), "expected z1 weak places after prewarm")
        collectgarbage("collect")
        collectgarbage("collect")
        for k in pairs(z1PlacesBefore) do
            assert(S.places[k] ~= nil, "zone prewarm did not retain weak place across GC: " .. k)
        end
        local warmedAfterGC = {}
        S.eachWarmedPlace(function(e, p) warmedAfterGC[C.BookFormat.keyOf(e)] = p.rank end)
        for k, r in pairs(warmedBeforeGC) do
            assert(warmedAfterGC[k] == r, "eachWarmedPlace changed after GC for " .. k)
        end
        local reader = S.mount(function() end)
        local svc = S.read(reader, L.of, { place = P.list("services", nil, "Services") })
        assert(not svc.waiting and not next(reader.awaited), "Services was not ready after prewarm + GC")
        local zone = S.read(reader, L.of, { place = P.list("zone", z1, "Zone " .. z1) })
        assert(not zone.waiting and not next(reader.awaited), "Current zone was not ready after prewarm + GC")
        local home = S.read(reader, L.homeItems, { place = P.home() }, false)
        assert(not home.waiting and not next(reader.awaited), "Home was not ready after prewarm + GC")
        assert(S.solves == solvesAfterWarm1, "First open triggered extra solves: " .. (S.solves - solvesAfterWarm1))
        svc, zone, home = nil, nil, nil
        reader.close()

        -- Zone change -> cancels old zone retention and prewarms new zone in background slices.
        curMap = z2
        S.wake()
        assert(S.warmedMap == z2 and S.during and not S.during.warmed)
        for i = 1, 800 do
            TICK(.05, true)
            if S.during and S.during.warmed then break end
        end
        assert(S.warmedMap == z2 and S.during and S.during.warmed, "zone 2 did not prewarm after zone change")
        assert(S.places["72003:" .. z2] and S.places["72004:" .. z2],
            ("zone 2 places missing: p3=%s p4=%s ev3=%s ev4=%s book3=%s row3=%s"):format(
                tostring(S.places["72003:" .. z2]), tostring(S.places["72004:" .. z2]),
                tostring(C.Places.EvidenceRev(C.Facts(), 72003, z2)), tostring(C.Places.EvidenceRev(C.Facts(), 72004, z2)),
                tostring(S.book.npcs[72003]), tostring(S.during.rows["npc:72003"])))

        local solvesAfterWarm2 = S.solves
        reader = S.mount(function() end)
        local svc2 = S.read(reader, L.of, { place = P.list("services", nil, "Services") })
        assert(not svc2.waiting and not next(reader.awaited), "Services not ready after zone change")
        local vendor2Found = false
        for _, it in ipairs(svc2.items) do
            if it.key == "pick:vendor" and it.e and it.e.npc == 72003 then vendor2Found = true end
        end
        assert(vendor2Found, "Services did not show zone 2 prewarmed vendor")
        local zone2 = S.read(reader, L.of, { place = P.list("zone", z2, "Zone " .. z2) })
        assert(not zone2.waiting and not next(reader.awaited), "Zone 2 not ready after zone change")
        assert(S.solves == solvesAfterWarm2, "Zone 2 first open triggered extra solves")
        svc2, zone2 = nil, nil
        reader.close()

        -- Full GC after zone change: z2 survives under "zone", z1 weak geometry is freed while z1 answers stay.
        collectgarbage("collect")
        collectgarbage("collect")
        assert(S.places["72003:" .. z2] and S.places["72004:" .. z2], "zone 2 prewarm did not survive GC")
        for k in pairs(z1PlacesBefore) do
            assert(S.places[k] == nil, "old zone 1 weak geometry was not released on zone change: " .. k)
            assert(S.answers["place:npc:" .. k] ~= nil, "old zone 1 compact answer was lost on GC: " .. k)
        end
    """)
    print("Background prewarm for claims, Services and current/changed zone passed.")


def per_subject_claim_retry_version():
    """Resolving one subject's zone retry must stale only that subject, never unrelated
    settled projections or in-flight claim/habitat jobs."""
    lua, _ = setup(17, chunks=[])
    lua.execute(r"""
        local C = HarvestChecklist
        local S, R = C.BookStore, C.Game
        local M1, WIDE = 1429, 1415
        local wideReady = false
        local origInfo, origAt, origRect = R.MapInfo, R.MapAt, R.MapRect
        R.MapInfo = function(m)
            if m == WIDE then return wideReady and { mapID = m, mapType = 2, name = "Wide" } or { mapID = m } end
            if m == M1 then return { mapID = m, mapType = 3, name = "Zone1" } end
            return origInfo(m)
        end
        R.MapAt = function(m, x, y)
            if m == WIDE then return wideReady and { mapID = M1, mapType = 3 } or nil end
            return origAt(m, x, y)
        end
        R.MapRect = function(z, on)
            if z == M1 and on == WIDE then return 0, 1, 0, 1 end
            return origRect(z, on)
        end
        C.Map = function() return { w = 1000, h = 1000, cols = 250, rows = 250 } end
        C.Read()
        for i = 1, 200 do TICK(.05, true); if S.known() then break end end
        assert(S.known())

        -- Subject A: settled multi-window claim on M1
        local claimA = { windows = {}, offers = {}, takes = {}, points = { [M1] = { { x = 100, y = 100 }, { x = 200, y = 200 } } } }
        C.Claims.cache.object[99201] = claimA
        local eA = S.applyClaim("object", 99201, claimA)
        local _, pendA = S.placeOf(eA, M1, "testA")
        assert(pendA)
        S.sliceEnd = math.huge
        S.solve()
        local pA1, pendA1 = S.placeOf(eA, M1, "testA")
        assert(pA1 and not pendA1, "subject A did not settle")
        local recA = S.answers["claim:object:99201:" .. M1]
        assert(recA, "subject A answer missing")

        -- Subject B: queued in-flight multi-window claim job on M1 (not yet published)
        local claimB = { windows = {}, offers = {}, takes = {}, points = { [M1] = { { x = 300, y = 300 }, { x = 400, y = 400 } } } }
        C.Claims.cache.object[99202] = claimB
        local eB = S.applyClaim("object", 99202, claimB)
        local _, pendB = S.placeOf(eB, M1, "testB")
        assert(pendB and S.jobs["place:claim:object:99202:" .. M1], "subject B job not queued")

        -- Subject C: has a multi-window claim on M1 AND a blocked continent point on WIDE
        local claimC = {
            windows = {}, offers = {}, takes = {},
            points = {
                [M1] = { { x = 500, y = 500 }, { x = 520, y = 520 } },
                [WIDE] = { { x = 600, y = 600 } },
            },
        }
        C.Claims.cache.object[99203] = claimC
        local eC = S.applyClaim("object", 99203, claimC)
        assert(S.zoneRetry.subscriptions[eC], "subject C should have a zone retry subscription")
        -- Settle C's initial M1 projection before WIDE resolves
        local _, pendC = S.placeOf(eC, M1, "testC")
        assert(pendC)
        -- Step ONLY C's job, leaving B's job in-flight
        S.sliceEnd = math.huge
        S.resolve(S.jobs["place:claim:object:99203:" .. M1])
        local pC1, pendC1 = S.placeOf(eC, M1, "testC")
        assert(pC1 and not pendC1 and #pC1.spots == 2, "subject C initial projection expected 2 spots")
        assert(S.jobs["place:claim:object:99202:" .. M1], "subject B job must still be in-flight")

        -- Now WIDE resolves and retryZones re-applies subject C
        wideReady = true
        S.retryZones()
        for i = 1, 100 do
            TICK(.05, true)
            if not S.zoneRetry.running and not S.zoneRetry.subscriptions[eC] then break end
        end
        assert(not S.zoneRetry.subscriptions[eC], "subject C retry did not complete")
        assert(S.claimRev["object:99203"] == 1, "subject C claimRev should bump to 1")
        assert(S.claimRev["object:99201"] == nil and S.claimRev["object:99202"] == nil,
            "unrelated subjects must not bump claimRev")

        -- Subject A must STILL be fresh (not stale, no job queued, same projection record)
        local pA2, pendA2 = S.placeOf(eA, M1, "testA")
        assert(pA2 == pA1 and not pendA2 and not S.jobs["place:claim:object:99201:" .. M1],
            "unrelated subject A was staled by subject C retry")
        assert(S.answers["claim:object:99201:" .. M1] == recA, "subject A answer was replaced")

        -- Subject B's already-queued job must publish (not be discarded)
        S.sliceEnd = math.huge
        S.solve()
        local pB, pendB2 = S.placeOf(eB, M1, "testB")
        assert(pB and not pendB2 and #pB.spots == 2,
            "unrelated subject B in-flight job was discarded by subject C retry")

        -- Subject C itself MUST be stale after retry and refresh to 3 spots
        local pC2, pendC2, staleC = S.placeOf(eC, M1, "testC")
        assert(pC2 == pC1 and not pendC2 and staleC, "retried subject C projection must be kept, marked stale")
        S.sliceEnd = math.huge
        S.solve()
        local pC3, pendC3 = S.placeOf(eC, M1, "testC")
        assert(pC3 and not pendC3 and #pC3.spots == 3,
            "retried subject C did not refresh to 3 spots, got " .. tostring(pC3 and #pC3.spots))

        S.asking("testA", nil); S.asking("testB", nil); S.asking("testC", nil)

        -- BookLayers.placeLayers must never mutate a strong compact answer when geometryOf returns nil without waiting.
        local eM = S.entry("npc", 99209)
        if not eM then
            local row = C.Book.blank(99209)
            row.maps[M1] = 1
            S.book.npcs[99209] = row
            eM = S.entry("npc", 99209)
        end
        local ans = {
            spots = {},
            areas = { { shape = C.Grid.BoxShape(100, 100, 140, 140) } },
            moved = true,
            revision = 1,
        }
        S.answers["place:npc:99209:" .. M1] = { facts = C.Facts(), rev = 1, value = ans }
        local origCMap = C.Map
        C.Map = function() return nil end
        local layers = { marks = {} }
        C.BookLayers.placeLayers({ e = eM, map = M1, placed = ans }, layers, "testAns")
        C.Map = origCMap
        assert(ans.drawn == nil and ans.apart == nil and ans.areas[1].shape.fill == nil,
            "BookLayers.placeLayers mutated compact answer when geometryOf returned nil without waiting")
        assert(not layers.waiting and not layers.placed and #layers.shapes == 0)
    """)
    print("Per-subject claim retry versioning passed.")


if __name__ == "__main__":
    main()
    fast_tab_caches()
    fast_tab_keys()
    fast_tab_partial_and_nil_map()
    unified_page_wait()
    zone_prewarm_and_change()
    per_subject_claim_retry_version()
