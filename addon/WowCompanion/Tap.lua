-- Tapping Link's talk key toggles the Companion window or falls back to Settings.
-- In combat the secure key needs frame refs to the window and panel. The window
-- needs the key to tell a shoulder tap from a talk chord. Either addon may load first.

WC.Tap = WC.Tap or {}
local T = WC.Kept("Tap")

function WC.Tap.Fire()
	local fn = WC.Tap.handler or WC.Tap.fallback
	if not fn then return end
	local ok, err = pcall(fn)
	if not ok then WC.Problem("Companion button: " .. tostring(err)) end
end

local function wire()
	if not (T.key and T.window) then return end
	WC.AfterCombat(function()
		SecureHandlerSetFrameRef(T.key, "fightTap", T.window)
		SecureHandlerSetFrameRef(T.window, "talk", T.key)
		if T.panel then SecureHandlerSetFrameRef(T.key, "panel", T.panel) end
	end)
end
function WC.Tap.SetKey(key)
	T.key = key
	wire()
end
function WC.Tap.SetWindow(window, panel)
	T.window, T.panel = window, panel or T.panel
	wire()
end
