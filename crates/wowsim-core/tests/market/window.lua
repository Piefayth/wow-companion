WC.Window = {}
WC.FocusArt = { Sync = function() end }
ClearOverrideBindings = ClearOverrideBindings or function() end
SetOverrideBindingClick = SetOverrideBindingClick or function() end
GetBindingAction = GetBindingAction or function() return '' end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or function() end
SecureHandlerWrapScript = SecureHandlerWrapScript or function() end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE }
WC.WindowStore = { Window = function() return WINDOW end, Built = function() return WINDOW end, Panel = function() return nil end, PanelProvider = function() return nil end }
WC.Drawer = { Open = function() return false end, Close = function() end, CancelHold = function() end }
WC.Companion.window = function() return WINDOW end
WC.Companion.built = function() return WINDOW end
WC.Perf = { Wrap = function(_, fn) return fn end }
