-- Kills by the player or the pet (PARTY_KILL), and what became of each corpse.
-- In a fight only the kill's own lines are written; the game is asked about the
-- corpses when the fight ends, or 4 s after a kill with no fight around it: at the
-- kill it never says a corpse holds loot (plan.md, m5). Model.lua has the rules. A creature a
-- player controls (a totem, a guardian) is no kill of the world's: counted, not written.
local H = Harvest
local M = H.Model

-- whether the corpse was another player's, while the game has a unit for it
function H.Tap(guid)
	local unit = H.UnitOf(guid)
	if unit then M.Tap(H.model, guid, H.Read("tap", UnitIsTapDenied(unit))) end
end

-- whether the corpse holds loot for us: nil when the game gives no answer
local function has(guid)
	return H.Read("can.has", (CanLootUnit(guid)))
end

H.Events({
	PARTY_KILL = function(attacker, target)
		attacker, target = H.Read("kill.attacker", attacker), H.Read("kill.target", target)
		if not attacker or not target then return end
		if attacker ~= H.Read("kill.player", UnitGUID("player")) and attacker ~= H.Read("kill.pet", UnitGUID("pet")) then return end
		local kind, npc = H.Parse(target)
		if kind ~= "npc" then return end
		local unit = H.UnitOf(target)
		if unit and H.Read("kill.controlled", UnitPlayerControlled(unit)) then return H.Count("kill.controlled") end
		local map, x, y = H.Place()
		local k = M.Kill(H.model, target, GetServerTime(), { npc = npc, group = H.Group(), map = map, x = x, y = y })
		if not k then return end
		H.Tap(target)
		C_Timer.After(4, function()
			if InCombatLockdown() then return end
			H.Tap(target)
			M.Verdict(H.model, target, has(target), H.Group())
		end)
	end,
	PLAYER_REGEN_ENABLED = function()
		local group = H.Group()
		for _, kill in ipairs(M.Unasked(H.model)) do
			H.Tap(kill.guid)
			M.Verdict(H.model, kill.guid, has(kill.guid), group)
		end
	end,
})
