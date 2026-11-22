-- Combat interact: one press of a key
-- loots the nearest corpse, else interacts with the nearest thing, in combat too.
--
-- Why it needs a trick: Blizzard's gamepad code turns soft interact off while
-- the target is attackable in combat (Blizzard_GamepadTargeting/TargetLogic.lua,
-- UpdateSoftTargetInteract), and SoftTargetInteract is a secure CVar: addon code
-- cannot set it in combat, nor can /console (it runs forceinsecure()). Blizzard
-- re-checks it only when the target changes.
--
-- How (measured working; the designs that fail, and why, are in
-- docs/api-useful.md, "Looting in combat on the gamepad"):
--   down: in a fight with a live enemy targeted, target yourself, so Blizzard
--         turns soft interact on (the corpse is picked in about 0.1 s), then
--         press Blizzard's own gamepad interact button down
--         (GamepadMainActionBarFrame, top bar Right.ActionButton1, via /click);
--   up:   let that button go: it decides now, lootable soft interact first
--         (MainActionBarFrame.lua interactActions), or at 0.5 s held. Then
--         /targetlasttarget returns to the enemy, unless the gamepad's
--         auto-retarget (about 1 s) already has: the target is no longer friendly.
-- A secure button acts on one edge only (SecureTemplates.lua), so a wrapper
-- picks each edge's macro, and remembers whether the down edge left the enemy.
--
-- The key is an addon keybinding (Bindings.xml, "Combat loot"): the binding
-- clicks the secure button below. It is set on our settings page by pressing
-- (the row at the end, WC.SettingsPage.BindingRow), or in WoW's own
-- Keybindings screen.
WC.Saved("WowCompanion_Interact", "WowCompanionInteractDB")
do
	local function say(text)
		WC.Say("combat interact: " .. text)
	end

	local tap = _G["WCCombatInteractTap"] or CreateFrame("Button", "WCCombatInteractTap", UIParent, "SecureActionButtonTemplate")
	tap:RegisterForClicks("AnyDown", "AnyUp")
	local header = _G["WCCombatInteractTapHeader"]
		or CreateFrame("Frame", "WCCombatInteractTapHeader", UIParent, "SecureHandlerBaseTemplate")
	local function interactButtonName()
		local ok, name = pcall(function()
			return GamepadMainActionBarFrame:GetActionBars().topBar.Right.ActionButton1:GetName()
		end)
		return ok and name or nil
	end
	local function setup()
		if InCombatLockdown() then return false end
		local name = interactButtonName()
		if not name then say("Blizzard's gamepad interact button was not found (is the gamepad UI on?)") return true end
		local press, release = "/click " .. name .. " LeftButton true", "/click " .. name .. " LeftButton false"
		for edge, text in pairs({
			leave = "/target player\n" .. press,
			stay = press,
			back = release .. "\n/targetlasttarget [help]",
			up = release,
		}) do
			tap:SetAttribute("type-" .. edge, "macro")
			tap:SetAttribute("macrotext-" .. edge, text)
		end
		if not tap.wcWrapped then
			tap.wcWrapped = true
			SecureHandlerWrapScript(tap, "OnClick", header, [[
				self:SetAttribute("useOnKeyDown", down and true or false)
				if down then
					left = SecureCmdOptionParse("[combat,@target,harm,nodead] 1") == "1"
					return left and "leave" or "stay"
				end
				local edge = left and "back" or "up"
				left = false
				return edge
			]])
		end
		return true
	end
	_G["BINDING_NAME_CLICK WCCombatInteractTap:LeftButton"] = "Combat loot (loot or interact, in combat too)"

	local login = CreateFrame("Frame")
	login:RegisterEvent("PLAYER_LOGIN")
	login:SetScript("OnEvent", function()
		if not setup() then WC.AfterCombat(setup) end
	end)
end

-- its button, set on our settings page by pressing
WC.SettingsPage.BindingRow({
	action = "CLICK WCCombatInteractTap:LeftButton", section = "Combat loot", order = 60,
	label = "Loot button", what = "Loots the nearest corpse, else interacts, in combat too.",
})
