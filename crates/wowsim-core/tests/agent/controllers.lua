assert(WC == nil)
GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_RIGHT = "PAD1", "PAD2"
WCWheel, WCWheelRing = {}, CreateFrame("Frame")
local button = {slot=1, icon={}, Count={}}
SimpleController = {EachActionButton=function(fn) fn(button) end}
HOOKS, LOOKUPS = 0, 0
hooksecurefunc = function(t, k, fn) HOOKS=HOOKS+1 end
button.icon.SetTexture = function(_, icon) assert(icon==22) end
button.Count.SetText = function() end
function IsInInstance() return false end
InputFunctionBindingButton_PAD1, InputFunctionBindingButton_PAD2 = {}, {}
ChatFrameUtil = {GetActiveWindow=function() return {HasFocus=function() return true end} end}
WHEELS = {WheelOn=function(slot) LOOKUPS=LOOKUPS+1 return slot end, WheelShown=function() return 22 end}
PRIVATE = setmetatable({}, {__index=error, __newindex=error})
