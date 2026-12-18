local menu, box = SimpleControllerBagsMenu, SimpleControllerBagsSearch
local taller = openMenu()
assert(taller > full)
press(menu, "PADDDOWN")
press(menu, "PAD1")
assert(menu:GetHeight() < full)
press(menu, "PAD2")
assert(menu:GetHeight() == taller)
press(menu, "PAD4")
function chooseSearch()
    openMenu()
    press(menu, "PADDUP")
    press(menu, "PADDUP")
    press(menu, "PAD1")
    assert(not menu:IsShown())
end
function search()
    chooseSearch()
    assert(box:IsShown() and box:HasFocus())
    assert(SimpleControllerKeyboardFrame:IsShown())
    SimpleControllerKeyboard.Toggle()
    assert(not box:IsShown() and not box:HasFocus() and not SimpleControllerKeyboardFrame:IsShown())
end
search()
chooseSearch()
box:SetText("Leather")
TRIGGER(box, "OnTextChanged")
SimpleControllerKeyboard.Toggle()
assert(filter == "Leather" and box:IsShown() and not box:HasFocus())
chooseSearch()
assert(not box:IsShown() and box:GetText() == "")
confirm()
deletes, closes = 0, 0
function ClearCursor() end
function GetCursorInfo() return "item", 8170 end
function DeleteCursorItem() deletes = deletes + 1 end
assert(SimpleControllerBags.ConfirmDestroy(0, 1, function() closes = closes + 1 end))
TRIGGER(SimpleControllerBagsDestroy, "OnGamePadButtonDown", "PAD1")
