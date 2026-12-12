-- Kills by the player or the pet (PARTY_KILL), and what became of each corpse.
-- In a fight only the kill's own lines are written; at the kill the game never says a corpse
-- holds loot (plan.md, m5). It says when it knows: UNIT_LOOT(guid, hasLoot) for that corpse, which
-- Blizzard's own corpse watcher waits for and then asks CanLootUnit (Blizzard_TutorialWatchers;
-- the Fable audit's 14), as this does (verdict.event). A corpse no UNIT_LOOT answered is asked
-- when the fight ends (verdict.calm). Model.lua has the rules. A creature a
-- player controls (a totem, a guardian) is no kill of the world's. With a unit token for it,
-- the game says (UnitPlayerControlled): a player's is counted (kill.theirs), as is one whose
-- answer it hid (kill.controlled!), and only its "no" writes the kill. With none (a dead
-- creature's nameplate may be gone as the kill arrives), its creature ID decides only where it
-- can: one no player's spell can summon (Summons.lua, from the client's tables) is the
-- world's; one a player's spell can summon may be either (Earthbind Totem is cast by NPCs as
-- well), so it is counted (kill.notoken), never guessed at. A GUID already killed in its life
-- (Model.lua: one GUID, one life) is counted (kill.again), not written: a count above none says the
-- rule broke (Blackthornes says a respawn may reuse a GUID since 1.60.1; our measurement, none).
-- A kill not ours whose corpse we loot is Model.lua's (late).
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

H.Events("Kills", {
	PARTY_KILL = function(attacker, target)
		attacker, target = H.Read("kill.attacker", attacker), H.Read("kill.target", target)
		if not attacker or not target then return end
		if attacker ~= H.Read("kill.player", UnitGUID("player")) and attacker ~= H.Read("kill.pet", UnitGUID("pet")) then return end
		local kind, npc = H.Parse(target)
		if kind ~= "npc" then return end
		local unit = H.UnitOf(target)
		if not unit then
			if H.Summons[npc] then return H.Count("kill.notoken") end
		else
			local controlled = H.Read("kill.controlled", UnitPlayerControlled(unit))
			if controlled ~= false then
				if controlled then H.Count("kill.theirs") end
				return
			end
		end
		local map, x, y = H.Place()
		local k = M.Kill(H.model, target, GetServerTime(), { npc = npc, group = H.Group(), map = map, x = x, y = y,
			ms = math.floor(GetTime() * 1000 + 0.5) })
		if not k then return H.Count("kill.again") end
		H.Tap(target)
	end,
	UNIT_LOOT = function(guid)
		guid = H.Read("verdict.guid", guid)
		if not guid then return end
		H.Count("verdict.event")
		H.Tap(guid)
		M.Verdict(H.model, guid, has(guid), H.Group())
	end,
	PLAYER_REGEN_ENABLED = function()
		local group = H.Group()
		for _, kill in ipairs(M.Unasked(H.model)) do
			H.Count("verdict.calm")
			H.Tap(kill.guid)
			M.Verdict(H.model, kill.guid, has(kill.guid), group)
		end
	end,
})
