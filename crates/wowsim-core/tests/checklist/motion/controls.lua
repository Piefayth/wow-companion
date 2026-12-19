Minimap = CreateFrame("Frame")
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = 1 } }
CURSOR = { 0, 0 }
GetCursorPosition = function() return CURSOR[1], CURSOR[2] end
MOUSEDOWN = false
IsMouseButtonDown = function() return MOUSEDOWN end
InCombatLockdown = function() return false end
debugprofilestop = function() return GetTime() * 1000 end
C_Timer = { After = function() end }
hooksecurefunc = function() end
geterrorhandler = function() return function(e) error(e, 0) end end
CreateColor = function() return {} end
GetBindingAction = function() return "" end
RegisterStateDriver = function() end
ClearOverrideBindings = function() end
SetOverrideBindingClick = function() end
BUS = {}
TAPS = 0
WC = {
	Saved = function() end,
	Module = function() return { On = function(_, ev, fn) BUS[ev] = BUS[ev] or {} table.insert(BUS[ev], fn) end } end,
	Send = function() end, HasAtlas = function() return true end, Mouse = function() return true end,
	InCombat = function() return InCombatLockdown() end,
	MarkFocusable = function() end, MarkIgnored = function(f) f.ignored = true end, RereadCursor = function() end,
	Safely = function(_, fn, ...) return fn(...) end, AfterCombat = function(f) f() end,
	Tap = { Fire = function() TAPS = TAPS + 1 end },
	ChatLink = function() return false end, SetCursorAnchor = function() end,
	Perf = { Wrap = function(_, fn) return fn end },
}
