-- Creatures seen: one "unit" record per creature and way of seeing it (target,
-- mouse, plate, soft) in a session and quest state (Quests.lua's done line): its ID, level, classification, reaction to the
-- player and the player's to it (them: the two can differ), whether the player could attack it, whether it was dead,
-- whether another player had tagged it (tap), its unit class, sex and PvP flag (uclass, sex, pvp:
-- hidden where the game keeps a unit's identity secret), which of the game's interaction distances it
-- was within out of a fight (near, CheckInteractDistance's indexes 1 to 4 as bits 1, 2, 4, 8; none in
-- one, where the game refuses the call), the player's drunkenness then (drunk: Character.lua's, nil
-- when the game has not told it; a level read drunk may be wrong), for a nameplate's sighting whether the unit stood behind the
-- camera as its plate came (behind: C_NamePlateManager.IsNamePlateUnitBehindCamera; whether a unit
-- off the screen gets a plate at all, the Fable audit's 4), its creature type (ctype: UnitCreatureType's
-- ID; schema 17), whether the game says it bears on a quest in the log (related:
-- C_QuestLog.UnitIsRelatedToActiveQuest) and, unless that says no, the quests its tooltip names
-- (quests: each QuestTitle line's ID, as QuestieTrace found Forever's tooltips list them; the
-- 2026-12-04 audit's 5: a quest's creature was never named before), whether it was disturbed (combat,
-- target, threat: Core.lua's H.Disturbed; schema 19), the life Edges.lua numbered it by when its plate
-- had shown (life, schema 20: a target, mouse or soft sighting of a creature then goes on that life,
-- never a place of its own), and where the player stood (its health is hidden out of a
-- fight too: the combat log file has it, plan.md m6). Other players and their pets are never read past the kind of their GUID,
-- and a creature a player controls (a totem, a guardian: a Creature GUID like the world's) is
-- not written, only counted (unit.theirs): it is a player's, not the world's. Nor is one whose
-- answer the game hid (unit.controlled!): only the game's "no" makes a sighting the world's.
-- The "plate" records after a kill of their ID are what tools/harvest.py's `respawns` lists
-- after the death, by place: the GUID names a life, never its spawn point (plan.md, m3).
-- A dialog line carries the creature's life as Edges.lua numbers it (the player stands by it as its
-- gossip, merchant, trainer or quest window opens), so its edges are measured against that spot (m10).
-- Also: an "object" line for each world object at the soft-interact target, a "dialog" line for the
-- game's other windows of an NPC or object (bank, mailbox, flight master, innkeeper, trainer...), and
-- a "gossip" line of a gossip window's option IDs and icons.
local H = Harvest

local seen = {} -- way .. GUID, this session and quest state

-- the character's completed quests grew: each creature is written again, so what a place
-- shows can be told before and after (docs/proposals/checklist-quest-states.md, 6.3)
H.On("Units", function(rec)
	if rec.kind == "done" and rec.add and not rec.base then seen = {} end
end)

-- the quests a unit counts for, as its tooltip lists them (a QuestTitle line each, carrying the
-- quest's ID: QuestieTrace's finding on Forever), "id,id"; nil when it lists none or the game gave
-- no tooltip
local QUEST_TITLE = Enum.TooltipDataLineType.QuestTitle
local function quests(unit)
	local data = C_TooltipInfo.GetUnit(unit)
	if not data then return H.Count("unit.quests.none") end
	local ids = {}
	for _, line in ipairs(data.lines or {}) do
		if H.Read("unit.quests.type", line.type) == QUEST_TITLE then
			local id = H.Read("unit.quests.id", line.id)
			if id then ids[#ids + 1] = id end
		end
	end
	if #ids == 0 then return nil end
	table.sort(ids)
	return table.concat(ids, ",")
end

local function sighted(unit, via, guid)
	local kind, npc = H.Parse(guid)
	if kind == "object" and via == "soft" then
		-- a world object the player stood at (soft interact), looted or not: its ID and where
		H.Count("soft.object")
		if seen[via .. guid] then return end
		seen[via .. guid] = true
		local map, x, y = H.Place()
		H.Write({ kind = "object", src = "object", id = npc, map = map, x = x, y = y })
		return
	end
	if kind ~= "npc" then return end
	local controlled = H.Read("unit.controlled", UnitPlayerControlled(unit))
	if controlled ~= false then
		if controlled then H.Count("unit.theirs") end
		return
	end
	if seen[via .. guid] then return end
	seen[via .. guid] = true
	local map, x, y = H.Place()
	local related = H.Read("unit.related", C_QuestLog.UnitIsRelatedToActiveQuest(unit))
	local combat, target, threat = H.Disturbed(unit, "unit")
	H.Write({ kind = "unit", via = via, npc = npc, level = H.Read("unit.level", UnitLevel(unit)),
		class = H.Read("unit.class", UnitClassification(unit)), reaction = H.Read("unit.reaction", UnitReaction(unit, "player")),
		map = map, x = x, y = y, dead = H.Read("unit.dead", UnitIsDead(unit)),
		attack = H.Read("unit.attack", UnitCanAttack("player", unit)), near = H.Near(unit, "unit.near"),
		tap = H.Read("unit.tap", UnitIsTapDenied(unit)), them = H.Read("unit.them", UnitReaction("player", unit)),
		sex = H.Read("unit.sex", UnitSex(unit)), pvp = H.Read("unit.pvp", UnitIsPVP(unit)),
		uclass = H.Read("unit.uclass", (select(2, UnitClassBase(unit)))),
		behind = via == "plate" and H.Read("unit.behind", C_NamePlateManager.IsNamePlateUnitBehindCamera(unit)) or nil,
		drunk = H.drunk, ctype = H.Read("unit.ctype", (select(2, UnitCreatureType(unit)))), related = related,
		quests = related ~= false and quests(unit) or nil, combat = combat, target = target, threat = threat,
		life = H.Life(guid) })
end

local function token(unit, via)
	return function() sighted(unit, via, H.Read("unit.guid." .. via, UnitGUID(unit))) end
end

local function write(what, unit, any)
	local guid = H.Read("dialog.guid", UnitGUID(unit))
	local src, id = H.Parse(guid)
	if not src and not any then return end
	local map, x, y = H.Place()
	H.Write({ kind = "dialog", what = what, src = src, id = id, map = map, x = x, y = y, life = H.Life(guid) })
end
local function dialog(what, unit)
	return function() write(what, unit) end
end

-- The game's other windows of an NPC or object (PLAYER_INTERACTION_MANAGER_FRAME_SHOW: bank,
-- mailbox, flight master, innkeeper, stable, auction house, battlemaster...): a dialog line whose
-- what is the interaction's name (Enum.PlayerInteractionType's, its first letter small), with
-- the "npc" unit's ID where the game gives one (a mailbox may give none: the place alone).
-- Gossip, merchant, quest and trainer windows have their own events, read below, so they are
-- not written twice.
local INTERACTION = {}
for name, n in pairs(Enum.PlayerInteractionType) do INTERACTION[n] = name:sub(1, 1):lower() .. name:sub(2) end
local OWN = { gossip = true, questGiver = true, merchant = true, trainer = true, none = true }
local function interaction(kind)
	local what = INTERACTION[H.Read("interaction.type", kind) or -1]
	if what and not OWN[what] then write(what, "npc", true) end
end

-- A gossip window's options as the game numbers them (gossipOptionID) with their icons (and the
-- icon that replaces it where the game sets one, overrideIconID; schema 17): which services an
-- NPC offers, without their text; once per change of an NPC's list in a session.
local function gossip()
	local src, id = H.Parse(H.Read("gossip.guid", UnitGUID("npc")))
	if not src then return end
	local rows = {}
	for _, o in ipairs(C_GossipInfo.GetOptions() or {}) do
		local option = H.Read("gossip.option", o.gossipOptionID)
		if option then
			rows[#rows + 1] = { option = option, icon = H.Read("gossip.icon", o.icon), override = H.Read("gossip.override", o.overrideIconID) }
		end
	end
	table.sort(rows, function(a, b) return a.option < b.option end)
	local rec = { kind = "gossip", src = src, id = id, rows = rows }
	if H.Changed("gossip:" .. src .. id, rec) then H.Write(rec) end
end

H.Events("Units", {
	PLAYER_TARGET_CHANGED = token("target", "target"),
	UPDATE_MOUSEOVER_UNIT = token("mouseover", "mouse"),
	PLAYER_SOFT_ENEMY_CHANGED = token("softenemy", "soft"),
	PLAYER_SOFT_INTERACT_CHANGED = token("softinteract", "soft"),
	NAME_PLATE_UNIT_ADDED = function(unit) sighted(unit, "plate", H.Read("unit.guid.plate", UnitGUID(unit))) end,
	GOSSIP_SHOW = function() write("gossip", "npc") gossip() end,
	PLAYER_INTERACTION_MANAGER_FRAME_SHOW = interaction,
	ITEM_TEXT_BEGIN = dialog("text", "npc"),
	MERCHANT_SHOW = dialog("merchant", "npc"),
	TRAINER_SHOW = dialog("trainer", "npc"),
	QUEST_GREETING = dialog("quest", "questnpc"),
	QUEST_DETAIL = dialog("quest", "questnpc"),
	QUEST_PROGRESS = dialog("quest", "questnpc"),
	QUEST_COMPLETE = dialog("quest", "questnpc"),
})
