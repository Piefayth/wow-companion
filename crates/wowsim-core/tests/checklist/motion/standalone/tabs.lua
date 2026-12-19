local win = assert(WC.Window.Show(), "Window.Show failed")
assert(win:IsShown())
local names = {}
for i, tab in ipairs(win.Tabs) do names[i] = tab.Text:GetText() end
assert(#names == 3, "Expected 3 tabs (no Chat, no Errands: it goes with the Agent), got " .. table.concat(names, ", "))
assert(names[#names] == "Settings", "Settings must always be last")
for _, tabName in ipairs({ "Compendium", "Counter", "Settings" }) do
    assert(WC.Pages.ShowTab(tabName), "Failed to show tab " .. tabName)
end
GamepadMode.FrameControlsManager:SetFocus(win)
for _ = 1, #names do
    tap("TabNext")
end
assert(win:GetAttribute("tab") == names[#names], "Full R1 cycle must return to starting tab")
WC.Tap.Fire()
assert(not win:IsShown(), "Second Tap.Fire must hide window")
