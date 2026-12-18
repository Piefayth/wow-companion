WC.Window = WC.Window or {}
WC.Perf = WC.Perf or { Wrap = function(_, fn) return fn end }
WC.WindowStore = WC.WindowStore or { Window = function() return nil end, Built = function() return nil end, Panel = function() return nil end, PanelProvider = function() return nil end }
WC.Drawer = WC.Drawer or { Open = function() return false end, Close = function() end, CancelHold = function() end }
WC.Companion = WC.Companion or {}
WC.Companion.window = WC.Companion.window or function() return nil end
WC.FocusArt = WC.FocusArt or { Sync = function() end }
WC.Pad = WC.Pad or { State = function() return nil, {} end }
WC.AimCursor = WC.AimCursor or function() end
WC.Focus = WC.Focus or function() end
WC.Mouse = function() return true end
