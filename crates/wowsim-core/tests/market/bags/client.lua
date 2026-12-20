SIM_MEASURE_SECRET({}, "SecretWhenUnitIdentityRestricted", false, "player")
SIM_MEASURE_SECRET({"Combat"}, "SecretWhenUnitIdentityRestricted", false, "player")
SIM_MEASURE_SECRET({}, "SecretWhenUnitNameIdentityRestricted", false, "player")
InputDeviceIconSetManager = {
    RegisterActiveInputDeviceIconSetUpdatedCallback = function() end,
    GetActiveInputDeviceIconSet = function() return "Generic" end,
}
STARTING_BAG_INDEX, ENDING_BAG_INDEX, KEYRING_CONTAINER = 0, NUM_BAG_SLOTS, -2
GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_RIGHT, GAMEPAD_FACE_LEFT, GAMEPAD_FACE_TOP = "PAD1", "PAD2", "PAD3", "PAD4"
function SmartNavigation:IsShown() return InputUtil.IsGamepadUIEnabled() end
function SmartNavigation:GetCurrentButton() return self.targets[GamepadMode.FrameControlsManager:GetFocusedFrame()] end
