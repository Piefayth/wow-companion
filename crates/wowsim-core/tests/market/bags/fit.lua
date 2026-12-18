C_Container.GetContainerItemEquipmentSetInfo = function(b, s)
    return C_Container.GetContainerItemID(b, s) == 90101, "Fire Resist"
end
WC.BagsEval.Mark(14047, "auction")
bags = SimpleControllerBagsFrame
for _, prompt in ipairs(bags.prompts) do prompt:SetWidth(70) end
bags:Show()
function checkFit(height)
    local search = SimpleControllerBagsSearch
    local corner, parent, anchor, x, y = bags:GetPoint()
    local edge, owner, above, dx, dy = search:GetPoint()
    assert(corner == "BOTTOMRIGHT" and parent == UIParent and anchor == corner)
    assert(edge == "BOTTOMLEFT" and owner == bags and above == "TOPLEFT")
    assert(bags:GetHeight() == height, bags:GetHeight())
    local s = bags:GetScale()
    local left = UIParent:GetWidth() + (x - bags:GetWidth()) * s
    local top = (y + height) * s + (dy + search:GetHeight()) * search:GetScale()
    assert(math.abs(x * s + 4) < 1e-6 and math.abs(y * s - 85) < 1e-6)
    assert(s > 0 and s <= 1 and left >= -1e-6)
    assert(top <= UIParent:GetHeight() + 1e-6, top)
    assert(s == 1 or math.abs(top - UIParent:GetHeight()) < 1e-6 or math.abs(left) < 1e-6)
    assert(left + (dx + search:GetWidth()) * search:GetScale() <= UIParent:GetWidth())
    return s
end
