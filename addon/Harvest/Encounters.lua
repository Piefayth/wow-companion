-- Boss encounters: an "encounter" record each time one ends (ENCOUNTER_END): its encounter ID,
-- difficulty, group size, whether it was won, and the creature IDs of the bosses engaged, as
-- the game names them (encounterUnitStatus). Where PARTY_KILL's GUIDs are hidden (instances,
-- battlegrounds: the audit, M7, ten kills dropped in Alterac Valley), this is the one record
-- of which boss died; Kills.lua writes no kill without a GUID. The loot that follows names its
-- own sources (no loot source was ever hidden, 659 of 659, two raid-of-40 corpses among them: the
-- Fable audit's 15), and a corpse looted is its own kill (Model.lua's late one), so nothing here
-- ties loot to the encounter.
-- ENCOUNTER_END carries everything BOSS_KILL does (a won encounter), so BOSS_KILL is not read.
local H = Harvest

H.Events("Encounters", {
	ENCOUNTER_END = function(encounter, _, difficulty, size, success, units)
		local creatures = {}
		units = H.Read("encounter.units", units)
		for _, u in ipairs(type(units) == "table" and units or {}) do
			local id = H.Read("encounter.creature", u.creatureID)
			if not id then creatures = nil break end
			creatures[#creatures + 1] = id
		end
		success = H.Read("encounter.success", success)
		H.Write({ kind = "encounter", id = H.Read("encounter.id", encounter), difficulty = H.Read("encounter.difficulty", difficulty),
			size = H.Read("encounter.size", size), won = success and success == 1, creatures = creatures and #creatures > 0 and table.concat(creatures, ",") or nil })
	end,
})
