-- Creatures seen: one "unit" record per creature and way of seeing it (target,
-- mouse, plate, soft) in a session: its ID, level, classification, reaction to the
-- player, full health when the game gives it for one out of a fight, and where the
-- player stood. A creature seen alive is on a new life (Model.lua). Other players
-- and their pets are never read past the kind of their GUID.
--
-- Measurements (plan.md, stage 0):
--   m6   UnitHealthMax plain or hidden: the read site "unit.health"
--   m10  how far off a creature first shows: the "plate" sighting's place, against
--        the place of a "dialog" record for the same creature (the player stands by
--        it when its gossip, merchant or quest window opens)
--   m11  whether a nameplate gives its GUID: counts "m11.<calm|fight>.<npc|player|?>.
--        r<reaction>.<plain|hidden>"
local H = Harvest
local M = H.Model

local seen = {} -- way .. GUID, this session

local function sighted(unit, via, guid)
	local kind, npc = H.Parse(guid)
	if kind ~= "npc" then return end
	if H.Read("unit.dead", UnitIsDead(unit)) == false then M.Alive(H.model, guid) end
	if seen[via .. guid] then return end
	seen[via .. guid] = true
	local map, x, y = H.Place()
	local health
	if H.Read("unit.fighting", UnitAffectingCombat(unit)) == false then health = H.Read("unit.health", UnitHealthMax(unit)) end
	H.Write({ kind = "unit", via = via, npc = npc, level = H.Read("unit.level", UnitLevel(unit)),
		class = H.Read("unit.class", UnitClassification(unit)), reaction = H.Read("unit.reaction", UnitReaction(unit, "player")),
		health = health, map = map, x = x, y = y })
end

local function token(unit, via)
	return function() sighted(unit, via, H.Read("unit.guid." .. via, UnitGUID(unit))) end
end

local function dialog(what, unit)
	return function()
		local src, id = H.Parse(H.Read("dialog.guid", UnitGUID(unit)))
		if not src then return end
		local map, x, y = H.Place()
		H.Write({ kind = "dialog", what = what, src = src, id = id, map = map, x = x, y = y })
	end
end

H.Events({
	PLAYER_TARGET_CHANGED = token("target", "target"),
	UPDATE_MOUSEOVER_UNIT = token("mouseover", "mouse"),
	PLAYER_SOFT_ENEMY_CHANGED = token("softenemy", "soft"),
	PLAYER_SOFT_INTERACT_CHANGED = token("softinteract", "soft"),
	NAME_PLATE_UNIT_ADDED = function(unit)
		local guid = H.Read("unit.guid.plate", UnitGUID(unit))
		local player = H.Read("plate.player", UnitIsPlayer(unit))
		local reaction = H.Read("plate.reaction", UnitReaction(unit, "player"))
		H.Count(("m11.%s.%s.r%s.%s"):format(InCombatLockdown() and "fight" or "calm",
			player == nil and "?" or player and "player" or "npc", reaction or "?", guid and "plain" or "hidden"))
		sighted(unit, "plate", guid)
	end,
	GOSSIP_SHOW = dialog("gossip", "npc"),
	MERCHANT_SHOW = dialog("merchant", "npc"),
	QUEST_GREETING = dialog("quest", "questnpc"),
	QUEST_DETAIL = dialog("quest", "questnpc"),
	QUEST_PROGRESS = dialog("quest", "questnpc"),
	QUEST_COMPLETE = dialog("quest", "questnpc"),
})
