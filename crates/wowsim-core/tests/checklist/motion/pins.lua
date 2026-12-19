local pins = { { map = 900, x = 50, y = 50 } }
WowCompanionPinsDB = { pins = pins }
FIRE("ADDON_LOADED", "WowCompanion_Pins")
assert(WCPins.List() == pins and #pins == 1, "addon load lost the saved pin")
assert(WC.SettingsPage.Count() == previousRows + 1, "expected one Pins control")
local clear
for _, f in ipairs(FRAMES) do
    if f.text == "Clear" and f.scripts.OnClick then clear = f end
end
assert(clear and clear.parent.name:GetText() == "Clear map pins", "missing Clear map pins button")
TRIGGER(clear, "OnClick", "LeftButton")
assert(#WCPins.List() == 0, "Clear map pins left the pin in the save")
