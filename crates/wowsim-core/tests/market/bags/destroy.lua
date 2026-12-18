local dialog = SimpleControllerBagsDestroy
assert(dialog:IsShown() and deletes == 0 and closes == 0)
TRIGGER(dialog, "OnGamePadButtonUp", "PAD1")
assert(not dialog:IsShown() and deletes == 1 and closes == 1)
confirm()
assert(deletes == 1 and closes == 1)
