local menu = SimpleControllerBagsMenu
local destroy = SimpleControllerBagsDestroy
local search = SimpleControllerBagsSearch
assert(not menu:IsShown() and not destroy:IsShown() and not search:IsShown())
function press(frame, key)
    assert(frame:IsShown() and frame:IsGamePadButtonEnabled() and not frame:GetPropagateKeyboardInput())
    TRIGGER(frame, "OnGamePadButtonDown", key)
    TRIGGER(frame, "OnGamePadButtonUp", key)
end
function openMenu()
    SimpleControllerBagsMenuKey:Click()
    assert(menu:IsShown())
    return menu:GetHeight()
end
full = openMenu()
press(menu, "PAD2")
assert(not menu:IsShown())
function confirm()
    local closed = 0
    assert(SimpleControllerBags.ConfirmDestroy(0, 1, function() closed = closed + 1 end))
    TRIGGER(destroy, "OnGamePadButtonDown", "PAD1")
    press(destroy, "PAD2")
    assert(closed == 1 and not destroy:IsShown())
end
confirm()
openMenu()
press(menu, "PAD1")
assert(not menu:IsShown())
press(destroy, "PAD1")
press(destroy, "PAD2")
assert(not destroy:IsShown())
