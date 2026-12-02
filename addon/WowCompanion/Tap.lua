-- The Companion button: one button for everything of ours, so a player spends
-- one binding. A tap asks each answer in order (WC.Tap.Answer(order, fn), lower
-- first; fn returns true when the tap was its): the Agent closes its open
-- window (10), the Agent opens its window (30). With no answer the settings window opens or
-- closes. The talk button's tap is this button (Link); there is no WoW binding of it
-- (the player, 2026-12-01: one in Key Bindings did nothing with the companion running).

WC.Tap = {}
local answers = {}

function WC.Tap.Answer(order, fn)
	answers[#answers + 1] = { order = order, fn = fn }
	table.sort(answers, function(a, b) return a.order < b.order end)
end

function WC.Tap.Fire()
	for _, answer in ipairs(answers) do
		local ok, mine = pcall(answer.fn)
		if not ok then WC.Problem("Companion button: " .. tostring(mine)) end
		if ok and mine then return end
	end
	WC.SettingsPage.Toggle()
end


