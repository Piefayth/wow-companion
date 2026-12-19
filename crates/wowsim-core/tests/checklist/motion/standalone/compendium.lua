assert(WC.Companion == nil, "WC.Companion must not exist without WowCompanion_Agent")
assert(WC.Link == nil, "WC.Link must not exist without WowCompanion_Link")
assert(WC.Panel == nil, "WC.Panel must not exist without WowCompanion_Panels")
assert(WC.Pad == nil, "WC.Pad must not exist without WowCompanion_Link")
assert(WC.ConvMenu == nil, "WC.ConvMenu must not exist without WowCompanion_Agent")
assert(WC.Window and WC.Window.Get and WC.Drawer, "WowCompanion_Window API missing")

WC.Tap.Fire()
local win = assert(WC.Window.Built(), "Window did not build on Tap.Fire")
assert(win:IsShown(), "Window must be shown after Tap.Fire")
assert(#win.Tabs == 2, "Expected 2 tabs (Compendium, Settings), got " .. tostring(#win.Tabs))
assert(win.Tabs[1].Text:GetText() == "Compendium", "Tab 1 must be Compendium")
assert(win.Tabs[2].Text:GetText() == "Settings", "Tab 2 must be Settings")
assert(win:GetAttribute("tab") == "Compendium", "Initial tab must be Compendium")

GamepadMode.FrameControlsManager:SetFocus(win)
assert(WC.IsFocused(win), "Window must hold controller focus")
tap("TabNext")
assert(win:GetAttribute("tab") == "Settings", "R1 must switch to Settings, got " .. tostring(win:GetAttribute("tab")))

local statusLabels = {}
for _, entry in ipairs(WC.Kept("SettingsPage").rows or {}) do
    if entry.row and entry.row.section == "Status" and type(entry.row.label) == "string" then
        statusLabels[entry.row.label] = true
    end
end
for _, want in ipairs({ "Map pins", "Wheels", "Addon links", "Combat", "Problems" }) do
    assert(statusLabels[want], "Missing neutral Status fact: " .. want)
end
for _, forbidden in ipairs({ "Companion app", "Messages", "My modules", "Blocked actions", "Export" }) do
    assert(not statusLabels[forbidden], "Agent/Link Status fact leaked into standalone window: " .. forbidden)
end

tap("TabPrev")
assert(win:GetAttribute("tab") == "Compendium", "L1 must return to Compendium, got " .. tostring(win:GetAttribute("tab")))
