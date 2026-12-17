-- The measured combat cases (docs/taint-model.md, docs/game-code-rules.md) every simulated client
-- runs (tests/lua.rs, tools/test_wowsim.py): set up out of a fight, then `cases(fight)` before,
-- in and after one. Each refused case has an accepted control beside it.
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
assert(guard:IsProtected() and holder:IsProtected() and target:IsProtected(), "protection spreads")
assert(select(2, holder:IsProtected()) == false and select(2, guard:IsProtected()) == true)
assert(not plain:IsProtected() and not driven:IsShown())
local function refused(fn, ...)
	local ok, err = pcall(fn, ...)
	return not ok and tostring(err)
end
function cases(fight)
	local blocked = fight and "ADDON_ACTION_BLOCKED" or nil
	local failed = fight and "Interface action failed" or nil
	local function check(want, err, name)
		assert((want == nil and not err) or (want and err and err:find(want, 1, true)), name .. ": " .. tostring(err))
	end
	check(blocked, refused(guard.Hide, guard), "protected Hide")
	check(blocked, refused(holder.Hide, holder), "parent of protected")
	check(blocked, refused(target.SetPoint, target, "CENTER"), "anchor target of protected")
	check(nil, refused(plain.Hide, plain), "plain Hide")
	check(blocked, refused(SetOverrideBindingClick, plain, true, "A", "Plain"), "SetOverrideBindingClick")
	check(blocked, refused(ClearOverrideBindings, plain), "ClearOverrideBindings")
	check(failed, refused(CreateFrame, "Frame", nil, managed), "CreateFrame under a managed window")
	check(nil, refused(CreateFrame, "Frame", nil, plain), "CreateFrame under a plain frame")
	local controls = GamepadMode.FrameControlsManager
	check(failed, refused(controls.FrameHidden, controls, plain), "FrameHidden")
	check(failed, refused(HideUIPanel, plain), "HideUIPanel")
	assert(driven:IsShown() == fight, "a state driver shows its window in a fight")
end
