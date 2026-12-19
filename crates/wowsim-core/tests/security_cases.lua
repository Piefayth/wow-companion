-- The measured combat cases (crates/wowsim-core/src/security.lua, each rule's source beside it)
-- run by tests/lua.rs. Set up out of a fight, then
-- `cases(fight)` before, in and after one. As in the game a refusal is no Lua error: the call
-- does nothing (or, for SmartNavigation's hook, the hide still happens), a protected call fires
-- ADDON_ACTION_BLOCKED, and SmartNavigation's wrapped calls fire nothing. Each refused case has
-- an accepted control beside it.
guard = CreateFrame("Frame", "Guard", UIParent, "SecureHandlerStateTemplate")
holder = CreateFrame("Frame", "Holder", UIParent)
CreateFrame("Frame", nil, holder, "SecureHandlerStateTemplate")
target = CreateFrame("Frame", "Target", UIParent)
CreateFrame("Frame", nil, UIParent, "SecureFrameTemplate"):SetPoint("TOP", target, "BOTTOM")
plain = CreateFrame("Frame", "Plain", UIParent)
managed = CreateFrame("Frame", "Managed", UIParent)
GamepadMode.FrameControlsManager:FrameShown(managed)
driven = CreateFrame("Frame", "Driven", UIParent, "SecureHandlerStateTemplate")
RegisterStateDriver(driven, "visibility", "[combat] show; hide")
drivenDialog = CreateFrame("Frame", "DrivenDialog", UIParent, "GamepadBaseDialogTemplate, SecureHandlerStateTemplate")
local addonSecure, hookSecure
drivenDialog:SetScript("OnShow", function() addonSecure = issecure() end)
drivenDialog:HookScript("OnShow", function() hookSecure = issecure() end)
RegisterStateDriver(drivenDialog, "visibility", "[combat] show; hide")
assert(guard:IsProtected() and holder:IsProtected() and target:IsProtected(), "protection spreads")
assert(select(2, holder:IsProtected()) == false and select(2, guard:IsProtected()) == true)
assert(not plain:IsProtected() and not driven:IsShown())
EVENTS = 0
local listen = CreateFrame("Frame")
listen:RegisterEvent("ADDON_ACTION_BLOCKED")
listen:SetScript("OnEvent", function() EVENTS = EVENTS + 1 end)
-- what the call left in SIM_REFUSED and how many ADDON_ACTION_BLOCKED it fired
local function refusal(fn, ...)
	local seen, events = #SIM_REFUSED, EVENTS
	fn(...)
	assert(#SIM_REFUSED <= seen + 1)
	return SIM_REFUSED[seen + 1], EVENTS - events
end
function cases(fight)
	local function check(want, name, fn, ...)
		local got, events = refusal(fn, ...)
		local kind = want and fight and want or nil
		assert(kind == nil and got == nil or got and got:find(kind, 1, true) == 1, name .. ": " .. tostring(got))
		assert(events == (kind == "ADDON_ACTION_BLOCKED" and 1 or 0), name .. ": " .. events .. " events")
	end
	local blocked, failed = "ADDON_ACTION_BLOCKED", "Interface action failed"
	-- a state driver shows a dialog-template window in a fight, as secure code: it is focused
	assert(drivenDialog:IsShown() == fight, "the driver shows the dialog in a fight")
	assert(not fight or GamepadMode.FrameControlsManager.focusedFrame == drivenDialog, "a secure show is focused")
	assert(not fight or addonSecure == false and hookSecure == false, "a secure show must not grant privileges to addon scripts")
	if fight then
		check(blocked, "protected managed Hide", drivenDialog.Hide, drivenDialog)
		assert(drivenDialog:IsShown())
	end
	check(blocked, "protected Hide", guard.Hide, guard)
	assert(guard:IsShown() == fight, "a refused Hide changes nothing")
	if not fight then guard:Show() end
	check(blocked, "parent of protected", holder.Hide, holder)
	check(blocked, "anchor target of protected", target.SetPoint, target, "CENTER")
	check(nil, "plain Hide", plain.Hide, plain)
	plain:Show()
	check(blocked, "SetOverrideBindingClick", SetOverrideBindingClick, plain, true, "A", "Plain")
	check(blocked, "ClearOverrideBindings", ClearOverrideBindings, plain)
	check(failed, "CreateFrame under a managed window", CreateFrame, "Frame", nil, managed)
	check(nil, "CreateFrame under a plain frame", CreateFrame, "Frame", nil, plain)
	local controls = GamepadMode.FrameControlsManager
	check(failed, "FrameHidden", controls.FrameHidden, controls, plain)
	check(failed, "hiding a managed window", managed.Hide, managed)
	assert(not managed:IsShown(), "the managed window still hides")
	managed:Show()
	check(failed, "FrameShown", controls.FrameShown, controls, CreateFrame("Frame", nil, UIParent))
	check(failed, "MarkFrameFocusable", SmartNavigation_MarkFrameFocusable, CreateFrame("Frame", nil, UIParent))
	local panel = CreateFrame("Frame", nil, UIParent)
	panel:Hide()
	check(failed, "ShowUIPanel", ShowUIPanel, panel)
	assert(panel:IsShown(), "the panel still shows")
	check(failed, "HideUIPanel", HideUIPanel, panel)
	assert(not panel:IsShown(), "the panel still hides")
	-- a window on GamepadBaseDialogTemplate: its own OnShow tells the controls manager in the
	-- caller's context, so our insecure Show in a fight is refused the focus
	local dialog = CreateFrame("Frame", nil, UIParent, "GamepadBaseDialogTemplate")
	dialog:Hide()
	check(failed, "insecure Show of a dialog", dialog.Show, dialog)
	assert(dialog:IsShown() and (GamepadMode.FrameControlsManager.focusedFrame == dialog) == not fight,
		"an insecure show focuses out of a fight only")
	dialog:Hide()
	assert(driven:IsShown() == fight, "a state driver shows its window in a fight")
end
