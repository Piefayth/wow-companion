"""Compendium data, jobs and summaries run without a window or a navigation stack."""
from harness_compendium import setup


def main():
    lua, _ = setup(17, plant=True, headless=True)
    lua.execute("""
        local C = HarvestChecklist
        local store, list, item = C.BookStore, C.BookListModel, C.BookItemModel
        assert(HarvestChecklist.BookState == nil and C.BookUI == nil and C.BookNav == nil)
        assert(not C.BookMap and not C.BookGuide and not C.Fused and not store.active())
        local home = {place=C.BookPlaces.home()}
        local function summary(ready)
            local model = list.homeItems(home)
            assert(#model.items > 0 and #model.homeFacts == 3)
            for i, label in ipairs({"Things", "Nearest", "To do"}) do
                local row = model.homeFacts[i]
                assert(row[1] == label and (row[2] ~= "…") == ready, label)
            end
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
        local p = assert((store.placeOf(e, MAP)))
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
        store.heats["4:"..MAP] = {views={[p.drawn or false]={most={4,10}, empty=3}}}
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
        assert(right=="~12167050c",right)
    """)
    print("Headless Home, Heat, Fused suppression and item jobs passed.")


if __name__ == "__main__":
    main()
