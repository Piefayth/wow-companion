function CursorHasItem() return false end
function InRepairMode() return false end
C_Container.SetItemSearch = function(text) filter = text end
SimpleControllerBagsFrame:Show()
TRIGGER(SimpleControllerBagsSlot0_1, "OnEnter")
creations = 0
function BeforeFrame() if InCombatLockdown() then creations = creations + 1 end end
