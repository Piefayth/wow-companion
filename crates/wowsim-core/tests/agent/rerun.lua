-- Finding 7 + audit5 Finding 4: After re-running WindowKeys.lua, SettingsPage.lua, Rows.lua, and Transcript.lua,
-- singletons are reused, KeptHooks route to the NEW run's closures without stacking, and Settings p.pad still works!
local win = WC.Window.Built()
START_FOCUS(win)
local setIdx
for i, tab in ipairs(win.Tabs) do
	if tab.Text:GetText() == "Settings" then setIdx = i end
end
win.SelectTab("Settings")
assert(WC.WindowKeys.PointerIdle() == false, "Settings pointer visibility must survive dev-load")
assert(PRESS_KEY("PADDDOWN", true) and PRESS_KEY("PADDDOWN", false), "Settings pad must survive dev-load")
assert(COUNT_BINDINGS(win) == 11, "single owner bindings must survive dev-load")
-- Verify WindowKeys.lua re-run re-bound FrameGlow OnHide, win OnHide, and Gamepad.RefreshFrameFocus to NEW closures!
local wkK = WC.Kept("Window/Keys")
assert(wkK.hooks.glowHide ~= PRE_DEVLOAD_GLOW_FN and wkK.hooks.winHide ~= PRE_DEVLOAD_WIN_FN,
	"WindowKeys.lua dev-load must re-bind KeptHook targets to the new run's focus handler")
local rCbs = {}
for cbType = 1, 2 do
	local tbl = EventRegistry:GetCallbacksByEvent(cbType, "Gamepad.RefreshFrameFocus")
	if tbl then for _, fn in pairs(tbl) do rCbs[#rCbs + 1] = fn end end
end
assert(#rCbs == 1 and rCbs[1] ~= PRE_DEVLOAD_REFRESH_FN,
	"WindowKeys.lua dev-load must replace Gamepad.RefreshFrameFocus callback without duplicating")
WC.ConvMenu.Show({ { "Close", function() end } }, win)
assert(WC.ConvMenu.Open())
END_FOCUS(win)
assert(COUNT_BINDINGS(win) == 0, "WCWindowState must still clear cleanly after dev-load")
assert(not WC.ConvMenu.Open(), "re-run WindowKeys FrameGlow OnHide must close ConvMenu via NEW run closure")
START_FOCUS(win)
WC.ConvMenu.Show({ { "Close", function() end } }, win)
assert(WC.ConvMenu.Open())
GamepadMode.FrameControlsManager.isUIFocused = false
GamepadMode.FrameControlsManager.focusedFrame = nil
win.isFocused = false
EventRegistry:TriggerEvent("Gamepad.RefreshFrameFocus")
assert(not WC.ConvMenu.Open(), "re-run WindowKeys RefreshFrameFocus must close ConvMenu via NEW run closure")
assert(WC.Transcript.CopyText == nil and WC.Transcript.LastMessage == nil and WC.Transcript.LinksInView == nil and _G.WowCompanionCopyFrame == nil,
	"Retired CopyText / LastMessage / LinksInView exports and WowCompanionCopyFrame must stay deleted")
win:Hide()
local reads = BIND_READS
FIRE("UPDATE_BINDINGS")
assert(not WC.Kept("Background").repeatInput and not wkK.legendTimer and BIND_READS == reads)
return "ok"
