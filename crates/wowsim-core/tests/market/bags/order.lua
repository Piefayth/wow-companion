local ids = {}
for i, b in ipairs(bags.order) do
    local m = bags.meta[b]
    assert(b:IsVisible())
    ids[i] = C_Container.GetContainerItemID(m.bag, m.slot) or 0
end
return ids
