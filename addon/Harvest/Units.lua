-- Creatures seen: one "unit" record per creature and way of seeing it (target,
-- mouse, plate, soft) in a session and quest state (Quests.lua's done line): its ID, level, classification, reaction to the
-- player, whether the player could attack it, whether it was dead, and where the player stood (its health is hidden out of a
-- fight too: the combat log file has it, plan.md m6). Other players and their pets are never read past the kind of their GUID,
-- and a creature a player controls (a totem, a guardian: a Creature GUID like the world's) is
-- not written, only counted (unit.theirs): it is a player's, not the world's. Nor is one whose
-- answer the game hid (unit.controlled!): only the game's "no" makes a sighting the world's.
-- The "plate" records after a kill of their ID are what tools/harvest.py's `respawns` lists
-- after the death, by place: the GUID names a life, never its spawn point (plan.md, m3).
--
-- Measurement m10 (plan.md, stage 0), how far off a creature first shows: the "plate"
-- sighting's place, against the place of a "dialog" record for the same creature (the
-- player stands by it when its gossip, merchant or quest window opens).
--
-- Measurement m19: whether ClosestUnitPosition(npc) gives a creature's place out of a
-- fight. Asked at each sighting out of one (never in one: its answer then would be of a
-- later moment); where it answers, the record carries the place on the player's map (cx,
-- cy) and the distance in yards (cd) of the nearest creature of that ID, which need not
-- be the one seen.
local H = Harvest

local seen = {} -- way .. GUID, this session and quest state

-- the character's completed quests grew: each creature is written again, so what a place
-- shows can be told before and after (docs/proposals/checklist-quest-states.md, 6.3)
H.On(function(rec)
	if rec.kind == "done" and rec.add and not rec.base then seen = {} end
end)

local function closest(npc, map)
	if InCombatLockdown() then
		H.Count("m19.fight")
		return nil
	end
	H.Count("m19.calls")
	local x, y, far = ClosestUnitPosition(npc)
	x, y, far = H.Read("m19.x", x), H.Read("m19.y", y), H.Read("m19.far", far)
	if not (x and y) then return nil end
	H.Count("m19.some")
	local continent = H.Read("m19.continent", (select(4, UnitPosition("player"))))
	if not (continent and map) then return nil end
	local _, pos = C_Map.GetMapPosFromWorldPos(continent, { x = x, y = y }, map)
	local cx, cy = H.Point("m19.map", pos)
	if cx then H.Count("m19.placed") end
	return cx, cy, far and math.floor(far + 0.5)
end

local function sighted(unit, via, guid)
	local kind, npc = H.Parse(guid)
	if kind ~= "npc" then return end
	local controlled = H.Read("unit.controlled", UnitPlayerControlled(unit))
	if controlled ~= false then
		if controlled then H.Count("unit.theirs") end
		return
	end
	if seen[via .. guid] then return end
	seen[via .. guid] = true
	local map, x, y = H.Place()
	local cx, cy, cd = closest(npc, map)
	H.Write({ kind = "unit", via = via, npc = npc, level = H.Read("unit.level", UnitLevel(unit)),
		class = H.Read("unit.class", UnitClassification(unit)), reaction = H.Read("unit.reaction", UnitReaction(unit, "player")),
		map = map, x = x, y = y, dead = H.Read("unit.dead", UnitIsDead(unit)), cx = cx, cy = cy, cd = cd,
		attack = H.Read("unit.attack", UnitCanAttack("player", unit)) })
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
	NAME_PLATE_UNIT_ADDED = function(unit) sighted(unit, "plate", H.Read("unit.guid.plate", UnitGUID(unit))) end,
	GOSSIP_SHOW = dialog("gossip", "npc"),
	MERCHANT_SHOW = dialog("merchant", "npc"),
	QUEST_GREETING = dialog("quest", "questnpc"),
	QUEST_DETAIL = dialog("quest", "questnpc"),
	QUEST_PROGRESS = dialog("quest", "questnpc"),
	QUEST_COMPLETE = dialog("quest", "questnpc"),
})
