local lock, eval = SimpleControllerBags.Lock, WC.BagsEval
local queries = 0
C_Container.GetContainerItemEquipmentSetInfo = function(bag, slot)
    queries = queries + 1
    return slot == 1, "Fire Resist"
end
local function expect(slot, verdict, reason, reads)
    queries = 0
    local v, why = eval.Verdict(0, slot)
    assert(v == verdict and why == reason, tostring(v) .. "/" .. tostring(why))
    assert(queries == reads, queries)
end
expect(1, "sets", "Fire Resist", 1)
assert(lock.At(0, 1) and not lock.ByGUID(0, 1) and not eval.Eligible("sets"))
eval.Mark(90101, "keep")
expect(1, "keep", "marked by you", 0)
eval.Mark(90101, "auction")
expect(1, "sets", "Fire Resist", 1)
lock.Toggle(0, 2)
expect(2, "keep", "locked", 1)
assert(lock.At(0, 2) and not lock.At(0, 3))
local plan = WC.AuctionPlan()
assert(#plan == 1 and plan[1].slot == 3 and plan[1].q == 1)
