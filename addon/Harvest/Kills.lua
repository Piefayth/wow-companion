-- Kills by the player or the pet (PARTY_KILL), and what became of each corpse.
-- In a fight only the kill's own lines are written; the game is asked about the
-- corpses when the fight ends (Model.lua has the rules).
--
-- Measurements (plan.md, stage 0):
--   m1  how often PARTY_KILL hides its GUIDs: counts "m1.<solo|group>.<world|inst>.
--       <plain|hidden>"
--   m5  when CanLootUnit's answer is final: a "can" line at the kill, 1.5 s and 4 s
--       after it, and at the fight's end
local H = Harvest
local M = H.Model

-- whether the corpse was another player's, while the game has a unit for it
function H.Tap(guid)
	local unit = H.UnitOf(guid)
	if unit then M.Tap(H.model, guid, H.Read("tap", UnitIsTapDenied(unit))) end
end

local function can(guid, k, stage)
	local has, may = CanLootUnit(guid)
	has, may = H.Read("can.has", has), H.Read("can.may", may)
	H.Write({ kind = "can", k = k, stage = stage, has = has, may = may })
	return has
end

H.Events({
	PARTY_KILL = function(attacker, target)
		local group = H.Group()
		attacker, target = H.Read("kill.attacker", attacker), H.Read("kill.target", target)
		H.Count(("m1.%s.%s.%s"):format(group == 0 and "solo" or "group", IsInInstance() and "inst" or "world",
			attacker and target and "plain" or "hidden"))
		if not attacker or not target then return end
		if attacker ~= H.Read("kill.player", UnitGUID("player")) and attacker ~= H.Read("kill.pet", UnitGUID("pet")) then return end
		local kind, npc = H.Parse(target)
		if kind ~= "npc" then return end
		local map, x, y = H.Place()
		local k = M.Kill(H.model, target, GetServerTime(), { npc = npc, group = group, map = map, x = x, y = y })
		if not k then return end
		H.Tap(target)
		can(target, k, "0")
		C_Timer.After(1.5, function() can(target, k, "1.5") end)
		C_Timer.After(4, function()
			local has = can(target, k, "4")
			-- a kill with no fight around it has no fight's end to be asked at
			if not InCombatLockdown() then
				H.Tap(target)
				M.Verdict(H.model, target, has, H.Group())
			end
		end)
	end,
	PLAYER_REGEN_ENABLED = function()
		local group = H.Group()
		for _, kill in ipairs(M.Unasked(H.model)) do
			H.Tap(kill.guid)
			M.Verdict(H.model, kill.guid, can(kill.guid, kill.k, "end"), group)
		end
	end,
})
