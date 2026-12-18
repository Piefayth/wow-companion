assert(WC.Kept("Frames")["Window/Mouse"] == nil, "fresh boot must not create Window/Mouse frame")
-- Simulate predecessor state (b03f3db4 + cf337f65) mid-hold: K.scrolling=1, no K.repeating,
-- old repeat callback in Background, old Window/Mouse listener, and old K.keys updater.
local bgK = WC.Kept("Background")
local wkK = WC.Kept("Window/Keys")
local oldRepeatRan = 0
bgK.repeatInput = function() oldRepeatRan = oldRepeatRan + 1 end
bgK.runner:Show()
wkK.scrolling = 1
wkK.focusedRoot = WIN
local oldMouse = WC.KeptEvents("Window/Mouse", {"GLOBAL_MOUSE_DOWN", "GLOBAL_MOUSE_UP"}, function() end)
assert(oldMouse:IsEventRegistered("GLOBAL_MOUSE_DOWN"))
wkK.keys = CreateFrame("Frame")
wkK.keys:RegisterEvent("UPDATE_BINDINGS")
wkK.keys:SetScript("OnUpdate", function() end)
OLD_MOUSE = oldMouse
OLD_KEYS = wkK.keys
OLD_REPEAT_COUNT = function() return oldRepeatRan end
