-- Kills by the player or the pet (PARTY_KILL), and what became of each corpse.
-- In a fight only the kill's own lines are written; at the kill the game never says a corpse
-- holds loot (plan.md, m5). It says when it knows: UNIT_LOOT(guid, hasLoot) for that corpse, which
-- Blizzard's own corpse watcher waits for and then asks CanLootUnit (Blizzard_TutorialWatchers;
-- the Fable audit's 14), as this does (verdict.event). A corpse no UNIT_LOOT answered is asked
-- when the fight ends (verdict.calm). Model.lua has the rules. A creature a
-- player controls cannot be a world kill. Without a live unit token
-- we cannot verify ownership. A later loot window can still name its source.
local H = Harvest
local M = H.Model

-- whether the corpse was another player's, while the game has a unit for it
function H.Tap(guid)
	local unit = H.UnitOf(guid)
	if unit then M.Tap(H.Session(), guid, H.Read("tap", UnitIsTapDenied(unit))) end
end

-- whether the corpse holds loot for us: nil when the game gives no answer
local function has(guid)
	return H.Read("can.has", (CanLootUnit(guid)))
end

H.Events("Kills", {
	PARTY_KILL = function(attacker, target)
		attacker, target = H.Read("kill.attacker", attacker), H.Read("kill.target", target)
		if not attacker or not target then return end
		if attacker ~= H.Read("kill.player", UnitGUID("player")) and attacker ~= H.Read("kill.pet", UnitGUID("pet")) then return end
		local unit = H.UnitOf(target)
		if not unit then return H.Count("kill.notoken") end
		local kind, npc, guid = H.Source(unit, "kill")
		if kind ~= "npc" or guid ~= target then return end
		local map, x, y = H.Place()
		local k = M.Kill(H.Session(), target, GetServerTime(), { npc = npc, group = H.Group(), map = map, x = x, y = y,
			ms = math.floor(GetTime() * 1000 + 0.5) })
		if not k then return H.Count("kill.again") end
		H.Tap(target)
	end,
	UNIT_LOOT = function(guid)
		guid = H.Read("verdict.guid", guid)
		if not guid then return end
		local m = H.Session()
		M.Expire(m, GetServerTime())
		H.Count("verdict.event")
		H.Tap(guid)
		M.Verdict(m, guid, has(guid), H.Group())
	end,
	PLAYER_REGEN_ENABLED = function()
		local group, m = H.Group(), H.Session()
		M.Expire(m, GetServerTime())
		for _, kill in ipairs(M.Unasked(m)) do
			H.Count("verdict.calm")
			H.Tap(kill.guid)
			M.Verdict(m, kill.guid, has(kill.guid), group)
		end
	end,
})
