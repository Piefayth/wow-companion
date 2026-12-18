local c = HarvestChecklist
local function npc(id)
    return PROVIDED.compendium.thing("npc", id)
end
local pix = npc(227853)
assert(#pix.wares > 0 and #pix.wares == #c.Claims.Vendor(227853).rows)
for _, w in ipairs(pix.wares) do assert(w.key and w.costs[1].currency == 3469 and w.source.build) end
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
