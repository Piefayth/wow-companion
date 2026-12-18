WC.Window = WC.Window or {}
WC.Perf = WC.Perf or { Wrap = function(_, fn) return fn end }
WC.FocusArt = WC.FocusArt or { Sync = function() end }
WC.Pad = WC.Pad or { State = function() return nil, {} end }
WC.AimCursor = WC.AimCursor or function() end
WC.WindowStore = WC.WindowStore or {
	Built = function() return WINDOW end,
	Window = function() return WINDOW end,
	Panel = function() return nil end,
	PanelProvider = function() return nil end,
}
WC.Drawer = WC.Drawer or { Open = function() return false end, Close = function() end, CancelHold = function() end }
WC.Companion = WC.Companion or {}
WC.Companion.built = function() return WINDOW end
BOUND = {}
ClearOverrideBindings = function() BOUND = {} end
SetOverrideBindingClick = function(_, _, key, button) BOUND[key] = button end
GetBindingAction = function(key) return BOUND[key] and ("CLICK " .. BOUND[key] .. ":LeftButton") or "" end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or function() end
SecureHandlerWrapScript = SecureHandlerWrapScript or function() end
