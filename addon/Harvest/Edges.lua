-- A creature's edges, for its place (Harvest_Checklist solves it): each time its nameplate came
-- ("in") or went ("out"), each time, while it had one, the game's interaction distances it
-- is within changed ("near") or the character's spell ranges it is within did ("range"), and
-- mid-walk snapshots ("hold", schema 28) triggered by Path.lua's "at" records for each open,
-- living, calm plate out of a fight whose position changed without crossing a ring, with
-- where the player stood. For a creature standing still each edge is a sphere round the player
-- that its place lies on, and the state at every edge (near, range) a bound inside or outside
-- each. Measured 2026-12-03 (player/research/plate-triangulation-results.md, runs 1 to 10, the
-- truth a circle fitted to interaction distance 1's crossings): the interaction distances and the
-- spell ranges are sharp (rms 0.05 to 0.2 yd); a range reads about 1.5 yd past the spell's
-- (the creature's combat reach, most likely), interaction distance 1 is 26.4 to 30.6 yd by
-- creature kind; a plate comes at about 41 and goes at 40 yd in the open and looser in a city,
-- and goes inside its reach in bursts (5 or more plates within 150 ms, the same place and heading:
-- not distance), so its edges are a coarse ring, decided apart in the reading, never dropped here.
-- Items not held answer no range (C_Item.IsItemInRange, run 10's Discover), so the rungs are the
-- character's own spells.
--
-- life names one creature's life within the UI session (a login or reload begins a new count): a
-- number this file gives each GUID as its plate first comes, written once with the GUID as a "life"
-- line, so the edges stay short and one GUID across reloads is one life (measured 2026-12-04 in the
-- combat log: a creature keeps its GUID across logins on one layer, Thrall one over 4 logins in 2
-- days; each layer's copy has its own, 258 of Thrall's; a respawn takes a new one). The dialog line
-- carries the number too (Units.lua), so a dialog's spot pairs with the very creature's edges.
-- What of a plate's going the game tells is written with the "out": dead (UnitIsDead), near,
-- loading (between a loading screen's start and its end, LOADING_SCREEN_ENABLED or
-- PLAYER_LEAVING_WORLD to LOADING_SCREEN_DISABLED; the addon loads inside one); a unit the game
-- no longer names at its plate's going is unread ("-", counted: edge.gone). alpha is the plate's
-- at the edge, two decimals: the game sets it each frame from the distance, times 0.4 out of
-- sight (nameplateOccludedAlphaMult; not eased, run 10), so it tells a creature seen from one
-- behind a wall, coarsely; nil while the plates are hidden (Mode.lua's alphas at 0). ms is the
-- client's clock (GetTime) in milliseconds, to order edges inside a second. tap, combat, target and
-- threat say whether the creature was disturbed at the edge (schema 19: Core.lua's H.Disturbed): a
-- pulled creature's edges are where it was dragged, so only an undisturbed edge places it.
-- speed and runspeed are the creature's GetUnitSpeed at the edge, yards a second, two decimals (schema
-- 21): how fast it moves then and its running speed, the most it can cover between two of its
-- readings; secret while unit stats are restricted, then unread. mine (schema 22) is whether the
-- creature was the player's target or a soft target at the edge: a target's plate shows from farther
-- than the plates' reach (75.8 yd with the reach at 45, the plate probe's run 3), an untargeted one's
-- went at 50.9 at most (runs 9 and 10), so Places.lua bounds the two apart; unread when a token's
-- GUID is hidden.
--
-- range is { [spell] = 1 within, 0 beyond } for the rungs that answered for this unit (a heal
-- answers only for a friend, a harmful spell only for a foe; one that answers nothing is left
-- out); the rungs are one spell for each distinct range the character's spellbook holds (its
-- minimum and maximum, helpful or harmful), written as a "rungs" record whenever they change,
-- each with its yards as the game gives them now. The distances and ranges are asked every
-- TOOLTIP_UPDATE_TIME (Blizzard's own range checks' interval, 0.2 s), out of a fight only (a
-- fight forgets them, and the first ask after it writes nothing). A creature a player controls
-- has none (only UnitPlayerControlled's "no" makes one the world's, as Units.lua).
local H = Harvest

local state = H.State("Edges")
state.lives = state.lives or {}   -- GUID -> life, this UI session
state.count = state.count or 0
state.plates = state.plates or {} -- unit token -> { guid, npc, life, near, range, map, x, y }
if state.loading == nil then state.loading = true end
local lives, plates = state.lives, state.plates
local rungs                       -- the spells asked, { spell, ... }; nil until read, again after SPELLS_CHANGED

function H.Life(guid)
	return guid and lives[guid]
end

-- the spellbook's rungs: one spell for each distinct range, and its "rungs" record
local function read()
	local out, rows, seen = {}, {}, {}
	for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
		local l = C_SpellBook.GetSpellBookSkillLineInfo(line)
		if l and not l.offSpecID then
			for i = l.itemIndexOffset + 1, l.itemIndexOffset + l.numSpellBookItems do
				local it = C_SpellBook.GetSpellBookItemInfo(i, Enum.SpellBookSpellBank.Player)
				local spell = it and it.itemType == Enum.SpellBookItemType.Spell and not it.isPassive and H.Read("rung.spell", it.spellID)
				local s = spell and C_Spell.GetSpellInfo(spell)
				local max = s and H.Read("rung.max", s.maxRange)
				if max and max > 0 then
					local min = H.Read("rung.min", s.minRange) or 0
					local key = ("%s %s %s %s"):format(min, max, tostring(C_Spell.IsSpellHelpful(spell)), tostring(C_Spell.IsSpellHarmful(spell)))
					if not seen[key] then
						seen[key] = true
						out[#out + 1] = spell
						rows[#rows + 1] = { spell = spell, min = math.floor(min * 100 + 0.5) / 100, max = math.floor(max * 100 + 0.5) / 100 }
					end
				end
			end
		end
	end
	table.sort(rows, function(a, b) return a.spell < b.spell end)
	local rec = { kind = "rungs", rows = rows }
	if H.Changed("rungs", rec) then H.Write(rec) end
	return out
end

-- the rungs unit is within (1) or beyond (0), nil in a fight
local function ranges(unit)
	if InCombatLockdown() then return nil end
	rungs = rungs or read()
	local out = {}
	for _, spell in ipairs(rungs) do
		local r = H.Read("edge.range", C_Spell.IsSpellInRange(spell, unit))
		if r ~= nil then out[spell] = r and 1 or 0 end
	end
	return out
end

local function same(a, b)
	if not a or not b then return a == b end
	for k, v in pairs(a) do if b[k] ~= v then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

-- the plate's alpha, two decimals
local function alpha(unit)
	local plate = C_NamePlate.GetNamePlateForUnit(unit, false)
	local a = plate and H.Read("edge.alpha", plate:GetAlpha())
	return a and math.floor(a * 100 + 0.5) / 100
end

local function hundredths(v) return v and math.floor(v * 100 + 0.5) / 100 end
-- whether the unit of GUID guid is the player's target or a soft target: true, false, nil when unread
local MINE = { "target", "softenemy", "softfriend", "softinteract" }
local function mine(guid)
	if not guid then return nil end
	for _, token in ipairs(MINE) do
		if H.Read("edge.mine", UnitExists(token)) then
			local g = H.Read("edge.mine", UnitGUID(token))
			if g == nil then return nil end
			if g == guid then return true end
		end
	end
	return false
end
-- near, range and dead as read at the edge (nil: unread); with the unit, whether it was disturbed
-- (tap, combat, target, threat: Core.lua's H.Disturbed), unread without it
local function emitEdge(what, p, unit, near, range, dead, map, x, y, tap, combat, target, threat)
	local speed, runspeed, own
	if unit then
		speed, runspeed = GetUnitSpeed(unit)
		speed, runspeed = H.Read("edge.speed", speed), H.Read("edge.runspeed", runspeed)
		own = mine(p.guid)
	end
	if map and x then p.map, p.x, p.y = map, x, y end
	H.Write({ kind = "edge", edge = what, npc = p.npc, life = p.life, near = near, dead = dead, loading = state.loading,
		map = map, x = x, y = y, ms = math.floor(GetTime() * 1000 + 0.5), alpha = unit and alpha(unit), range = range,
		tap = tap, combat = combat, target = target, threat = threat, speed = hundredths(speed), runspeed = hundredths(runspeed), mine = own })
end

local function edge(what, p, unit, near, range, dead)
	local map, x, y = H.Place()
	local tap, combat, target, threat
	if unit then
		tap = H.Read("edge.tap", UnitIsTapDenied(unit))
		combat, target, threat = H.Disturbed(unit, "edge")
	end
	emitEdge(what, p, unit, near, range, dead, map, x, y, tap, combat, target, threat)
end

H.Events("Edges", {
	NAME_PLATE_UNIT_ADDED = function(unit)
		local guid = H.Read("edge.guid", UnitGUID(unit))
		local kind, npc = H.Parse(guid)
		if kind ~= "npc" or H.Read("edge.controlled", UnitPlayerControlled(unit)) ~= false then
			plates[unit] = nil
			return
		end
		if not lives[guid] then
			state.count = state.count + 1
			lives[guid] = state.count
			H.Write({ kind = "life", life = state.count, npc = npc, guid = guid })
		end
		local p = { guid = guid, npc = npc, life = lives[guid], near = H.Near(unit, "edge.near"), range = ranges(unit) }
		plates[unit] = p
		edge("in", p, unit, p.near, p.range, H.Read("edge.dead", UnitIsDead(unit)))
	end,
	NAME_PLATE_UNIT_REMOVED = function(unit)
		local p = plates[unit]
		if not p then return end
		plates[unit] = nil
		if H.Read("edge.guid", UnitGUID(unit)) ~= p.guid then
			H.Count("edge.gone")
			return edge("out", p)
		end
		edge("out", p, unit, H.Near(unit, "edge.near"), ranges(unit), H.Read("edge.dead", UnitIsDead(unit)))
	end,
	SPELLS_CHANGED = function() rungs = nil end,
})

-- the loading screens, whether or not the journal has begun (the addon loads inside one)
local screen = H.Frame("Edges.screen")
screen:UnregisterAllEvents()
screen:RegisterEvent("PLAYER_LEAVING_WORLD")
screen:RegisterEvent("LOADING_SCREEN_ENABLED")
screen:RegisterEvent("LOADING_SCREEN_DISABLED")
screen:SetScript("OnEvent", function(_, event) state.loading = event ~= "LOADING_SCREEN_DISABLED" end)

-- Mid-walk snapshots triggered by Path.lua's "at" record (already spaced by MOVED = 5 thousandths,
-- under half of interaction distance 1's radius): for each open, living, undisturbed plate out of a
-- fight whose position moved without crossing a ring, record a "hold" edge so Places.lua keeps the
-- intermediate distance bounds instead of only the plate's in and out.
H.On("Edges.at", function(rec)
	if rec.kind ~= "at" or not rec.x or rec.as == "taxi" or state.loading or InCombatLockdown() or not next(plates) then return end
	local map, x, y = H.Place()
	if not (map and x) then return end
	for unit, p in pairs(plates) do
		if H.Read("edge.guid", UnitGUID(unit)) == p.guid then
			local near, range = H.Near(unit, "edge.near"), ranges(unit)
			local moved = near and p.near and near ~= p.near
			local dead = H.Read("edge.dead", UnitIsDead(unit))
			if moved or (range and p.range and not same(range, p.range)) then
				local tap = H.Read("edge.tap", UnitIsTapDenied(unit))
				local combat, target, threat = H.Disturbed(unit, "edge")
				emitEdge(moved and "near" or "range", p, unit, near, range, dead, map, x, y, tap, combat, target, threat)
			elseif dead == false and not (p.map == map and p.x == x and p.y == y) then
				local tap = H.Read("edge.tap", UnitIsTapDenied(unit))
				local combat, target, threat = H.Disturbed(unit, "edge")
				if combat == false and threat == -1 and tap == false then
					emitEdge("hold", p, unit, near, range, dead, map, x, y, tap, combat, target, threat)
				end
			end
			p.near, p.range = near, range
		end
	end
end)

local function look()
	for unit, p in pairs(plates) do
		local near, range = H.Near(unit, "edge.near"), ranges(unit)
		local moved = near and p.near and near ~= p.near
		if moved or (range and p.range and not same(range, p.range)) then
			edge(moved and "near" or "range", p, unit, near, range, H.Read("edge.dead", UnitIsDead(unit)))
		end
		p.near, p.range = near, range
	end
end

local wait = 0
screen:SetScript("OnUpdate", function(self, elapsed)
	wait = wait + elapsed
	if wait < TOOLTIP_UPDATE_TIME or not H.model then return end
	wait = 0
	local ok, err = pcall(look)
	if not ok then
		-- once, not five times a second
		self:SetScript("OnUpdate", nil)
		error(err, 0)
	end
end)
