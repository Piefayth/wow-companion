local c = HarvestChecklist
local function npc(id)
    return PROVIDED.compendium.thing("npc", id)
end
local pix = npc(227853)
local prices = {}
for _, w in ipairs(c.Claims.Vendor(227853).rows) do prices[w.key] = w.costs[1].n end
assert(#pix.wares == 24 and prices["item:272437"] == 125)
for _, w in ipairs(pix.wares) do
    local cost = w.costs[1]
    assert(w.source.build and cost.currency == 3469 and cost.n > 0 and cost.n == prices[w.key])
    prices[w.key] = nil
end
assert(not next(prices))
local sellers = c.Claims.Item(252850).vendors
assert(#sellers == 2)
for _, id in ipairs(sellers) do
    local found
    for _, w in ipairs(npc(id).wares) do
        if w.item == 252850 then found = w.costs[1].currency == 3402 and w.costs[1].n == 60 end
    end
    assert(found)
end
assert(#npc(11098).lessons > 0)
