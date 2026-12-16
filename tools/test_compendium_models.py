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
        local function assertSameKeys(a, b, label)
            assert(#a == #b, label .. ": length " .. #a .. " ~= " .. #b)
            for i = 1, #a do
                assert(a[i] == b[i], label .. ": key[" .. i .. "] " .. tostring(a[i]) .. " ~= " .. tostring(b[i]))
            end
        end

        -- Open current zone before its places are solved (e.g. walking into MAP before prewarm).
        curMap = MAP
        local place = C.BookPlaces.list("zone", MAP, "Test Zone")
        local ent = { place = place }
        local m1 = list.of(ent)
        ent.order = m1.order
        assert(m1.waiting, "expected zone to be waiting before places solve")
        assertNoDupHeadings(m1.items, "waiting")

        -- Solve places and redraw the same entry (as BookTab.draw carries ent.order).
        store.sliceEnd = math.huge
        store.solve()
        local m2 = list.of(ent)
        ent.order = m2.order
        assert(not m2.waiting and not m2.claimsPending, "expected zone to be settled after solve")
        assertNoDupHeadings(m2.items, "settled")
        local fresh = list.of({ place = place })
        assertSameKeys(keysOf(m2.items), keysOf(fresh.items), "settled vs fresh")

        -- Adding a late entity to an already-settled zone keeps held rows in place and never repeats headings.
        store.onRecord({ kind = "unit", npc = 99901, map = MAP, x = 400, y = 600, reaction = 5, level = 5 }, 999, "me")
        store.solve()
        local m3 = list.of(ent)
        ent.order = m3.order
        assertNoDupHeadings(m3.items, "after late row")
        local foundLate = false
        for _, it in ipairs(m3.items) do
            if it.key == "npc:99901" then foundLate = true end
        end
        assert(foundLate, "late entity must appear in settled zone list")

        C_Map.GetBestMapForUnit = origMap
    """)


def main():
    publications()
    zone_rows_settle()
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


if __name__ == "__main__":
    main()
