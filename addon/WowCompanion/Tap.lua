-- The Companion button: one button for everything of ours, so a player spends
-- one binding. When WowCompanion_Window sets WC.Tap.handler, a tap calls it (toggling
-- the Companion window); otherwise WC.Tap.fallback (set by WowCompanion_Settings)
-- runs if registered. The talk button's tap is this button (Link); there is no WoW
-- binding of it (one in Key Bindings did nothing with the companion running).
--
-- In a fight our code may not show a protected window, so there the tap is the talk
-- button's secure code (Link.lua). This is where the two meet, neither reading the
-- other: Link gives its talk button (WC.Tap.SetKey), WowCompanion_Window its window and
-- the window's panel (WC.Tap.SetWindow), and out of combat each is handed to the other
-- as frame refs: the key's "fightTap" (the window) and "panel", the window's "talk"
-- (the key, whose "held" the window's secure clicks read).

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
-- panel: nil keeps the one given before
function WC.Tap.SetWindow(window, panel)
	T.window, T.panel = window, panel or T.panel
	wire()
end
