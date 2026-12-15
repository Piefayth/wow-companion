-- The Companion button: one button for everything of ours, so a player spends
-- one binding. When WowCompanion_Window sets WC.Tap.handler, a tap calls it (toggling
-- the Companion window); otherwise WC.Tap.fallback (set by WowCompanion_Settings)
-- runs if registered. The talk button's tap is this button (Link); there is no WoW
-- binding of it (one in Key Bindings did nothing with the companion running).

WC.Tap = WC.Tap or {}

function WC.Tap.Fire()
	local fn = WC.Tap.handler or WC.Tap.fallback
	if not fn then return end
	local ok, err = pcall(fn)
	if not ok then WC.Problem("Companion button: " .. tostring(err)) end
end
