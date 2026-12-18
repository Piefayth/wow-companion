function CursorHasItem() return false end
function InRepairMode() return false end
C_Container.SetItemSearch = function(text) filter = text end
SimpleControllerBagsFrame:Show()
TRIGGER(SimpleControllerBagsSlot0_1, "OnEnter")
creations = 0
local create = CreateFrame
function CreateFrame(...)
    if InCombatLockdown() then creations = creations + 1 end
    return create(...)
end
