local c=HarvestChecklist;local I=WowCompanionItems;local fx=c.BookIndex
        I.baked="1.60.1.71309 / 2026-12-07 21:15"
        I.evidence="\n424244\tGame data only\tclient:quest=Listed in quest 424245 reward data (not an observed offer)\n"
        local owner = {}
        local function tick(n)
            for _=1,n do
                TICK(0.6)
            end
        end
        -- Before C.Ready(): item page resolves packed facts quickly, keeps waiting=true for local journal
        assert(not c.Ready())
        local p0 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p0 and p0.waiting, "frame 0 starts sliced itemWays job")
        c.BookStore.sliceEnd=math.huge
        WC.Step(c.BookStore.jobs["ways:159"],math.huge)
        assert(not c.Ready(), "journal still reading during early packed check")
        local p1 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p1 and p1.waiting, "local journal still pending must remain explicit")
        local hasVendor, hasLocalLoad = false, false
        for _,it in ipairs(p1.items) do if it.key == "get:sell:npc:900" then hasVendor = true end end
        for _,ln in ipairs(p1.lines) do if ln.loading and ln.loading.words == "Reading your journal" then hasLocalLoad = true end end
        assert(hasVendor and hasLocalLoad, "packed vendor shown immediately beside explicit journal loading")
        local k1 = WC.Pages.Resolve("known:159", { owner = owner })
        assert(k1 and k1.waiting and #k1.lines > 0, "known:159 shows records with explicit pending local evidence")
        -- The fold publishes even empty postings while global claims are paused.
        local origClaim = c.BookStore.claimWork
        c.BookStore.claimWork = function() return false end
        for _=1,400 do if c.Ready() then break end tick(1) end
        assert(c.Ready() and not c.BookStore.claimsReady())
        local p2 = WC.Pages.Resolve("item:159", { owner = owner })
        for _=1,30 do local w=c.BookItemModel.itemWays(159); if w and not w.localPending then break end tick(1) end
        local p3 = WC.Pages.Resolve("item:159", { owner = owner })
        assert(p3 and not p3.waiting, "item:159 settles without waiting for global claimsDone")
        local k3 = WC.Pages.Resolve("known:159", { owner = owner })
        assert(k3 and not k3.waiting, "known:159 settles without waiting for global claimsDone")
        local empty = WC.Pages.Resolve("item:424242", { owner = owner })
        for _=1,30 do local w=c.BookItemModel.itemWays(424242); if w and not w.localPending then break end tick(1) end
        local empty2 = WC.Pages.Resolve("item:424242", { owner = owner })
        assert(empty2 and not empty2.waiting, "item with no sources reaches definitive state without claimsDone")
        -- A place solve or item arrival cannot invalidate unrelated source rows.
        local runs, origBuild = 0, c.BookItemModel.itemWaySections
        c.BookItemModel.itemWaySections = function(...) runs = runs + 1 return origBuild(...) end
        c.BookStore.solves = (c.BookStore.solves or 0) + 50
        WC.Send("ITEM_ARRIVED",{[159]=true})
        c.BookItemModel.itemWays(424242); tick(2)
        assert(runs == 0, "unrelated global churn must not rebuild itemWays: " .. runs)
        c.BookItemModel.itemWaySections = origBuild
        -- Compendium tab settles on item:424242 without waiting for global claimsDone
        BOOKPAGE:Show()
        WowCompanionCompendium.BookUI.push(c.BookPlaces.thing("item:424242"))
        UNTIL(function() return not c.BookStore.finding() and not WowCompanionCompendium.BookUI.waiting end, 0.6, 120, nil, "item:424242")
        assert(not c.BookStore.finding() and not WowCompanionCompendium.BookUI.waiting, "Compendium tab item page settles without claimsDone")
        c.BookStore.claimWork = origClaim
        -- The panel and Compendium use the same counts. Harvest supplies the recorded bank date.
        WC.Has = function(cap, method) return PROVIDED[cap] and PROVIDED[cap][method] ~= nil end
        WC.Use = function(cap) return PROVIDED[cap] or {} end
        C_Item.IsItemDataCachedByID = C_Item.IsItemDataCachedByID or function() return false end
        assert(WC.Has("compendium", "bankState"))
        local b = c.BookStore.book
        b.banked = { [HarvestCharacterDB.id] = NOW - 7200 }
        WC.LiveValue.bankAt = WC.Use("compendium").bankState().at
        local held = WC.LiveValue.Read({ kind = "bag_count", id = 101, label = "Bags" })
        local bank = WC.LiveValue.Read({ kind = "bank_count", id = 101, label = "Bank" })
        assert(held.value == "11", "bag_count uses the shared inventory reader split: " .. tostring(held.value))
        assert(bank.value == "3" and bank.rows and bank.rows[2].label == "Bank read" and bank.rows[2].value == "2 h ago", "bank_count uses the shared inventory reader + MK.bankState: " .. tostring(bank.value))
        local wornOnly = WC.LiveValue.Read({ kind = "bag_count", id = 104, label = "Equipped bag" })
        assert(wornOnly.value == "0", "bag_count excludes equipped bag slot 104: " .. tostring(wornOnly.value))
