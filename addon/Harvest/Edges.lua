-- A creature's edges, for its place (Harvest_Checklist solves it): each time its nameplate came
-- ("in") or went ("out"), each time, while it had one, the game's interaction distances it
-- is within changed ("near") or a spell range changed ("range"). Path.lua also reads
-- every open plate synchronously, without advancing the edge detector.
-- For a creature standing still each edge is a sphere round the player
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
-- life names one creature's life within the UI session (login, reload or a Record switch begins a new count): a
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
state.plates = state.plates or {} -- unit -> identity and last rings, false while identity unread
if state.loading == nil then state.loading = true end
local plates = state.plates
local rungs

function H.Life(guid)
	return guid and state.lives[guid]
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
					local min = H.ReadOr("rung.min", 0, s.minRange)
					local helpful = H.Read("rung.helpful", C_Spell.IsSpellHelpful(spell))
					local harmful = H.Read("rung.harmful", C_Spell.IsSpellHarmful(spell))
					local key = min and helpful ~= nil and harmful ~= nil and
						("%s %s %s %s"):format(min, max, tostring(helpful), tostring(harmful))
					if key and not seen[key] then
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
		local r = H.ReadOr("edge.range", "none", C_Spell.IsSpellInRange(spell, unit))
		if r == nil then return nil end
		if r ~= "none" then out[spell] = r and 1 or 0 end
	end
	return out
end

local function same(a, b)
	for k, v in pairs(a) do if b[k] ~= v then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

-- the plate's alpha, two decimals
local function alpha(unit)
	local plate = H.Read("edge.plate", C_NamePlate.GetNamePlateForUnit(unit, false))
	local a = plate and H.Read("edge.alpha", plate:GetAlpha())
	return a and math.floor(a * 100 + 0.5) / 100
end

local function hundredths(v) return v and math.floor(v * 100 + 0.5) / 100 end
-- whether the unit of GUID guid is the player's target or a soft target: true, false, nil when unread
local MINE = { "target", "softenemy", "softfriend", "softinteract" }
local function mine(guid)
	if not guid then return nil end
	for _, token in ipairs(MINE) do
		local exists = H.ReadOr("edge.mine", false, UnitExists(token))
		if exists == nil then return nil end
		if exists then
			local g = H.Read("edge.mine", UnitGUID(token))
			if g == nil then return nil end
			if g == guid then return true end
		end
	end
	return false
end
-- A hidden addition stays in the scan until removed or positively identified.
-- Only a known world creature gets an identity. Players and their units leave no row.
local function identity(unit)
	local guid = H.Read("edge.guid", UnitGUID(unit))
	if not guid then return false end
	local kind, npc = H.Parse(guid)
	if kind ~= "npc" then return nil end
	local controlled = H.Read("edge.controlled", UnitPlayerControlled(unit))
	if controlled == nil then return false end
	if controlled then return nil end
	local lives = state.lives
	if not lives[guid] then
		state.count = state.count + 1
		lives[guid] = state.count
		H.Write({ kind = "life", life = state.count, npc = npc, guid = guid })
	end
	return { guid = guid, npc = npc, life = lives[guid] }
end

local function readPlate(row, unit, guid)
	row.dead = H.Read("edge.dead", UnitIsDead(unit))
	row.tap = H.Read("edge.tap", UnitIsTapDenied(unit))
	local target
	row.combat, target, row.threat = H.Disturbed(unit, "edge")
	if row.kind == "edge" then row.target = target end
	row.mine = mine(guid)
	local speed, run = GetUnitSpeed(unit)
	row.speed, row.runspeed = hundredths(H.Read("edge.speed", speed)), hundredths(H.Read("edge.runspeed", run))
end

local function edge(what, p, unit, near, range)
	local map, x, y = H.Place()
	local rec = { kind = "edge", edge = what, npc = p.npc, life = p.life, loading = state.loading,
		map = map, x = x, y = y, ms = math.floor(GetTime() * 1000 + 0.5), near = near, range = range }
	if unit then
		readPlate(rec, unit, p.guid)
		rec.alpha = alpha(unit)
	end
	H.Write(rec)
end

function H.OnPlate(fn) state.onPlate = fn end

local function enter(unit, added)
	plates[unit] = false
	local p = identity(unit)
	plates[unit] = p
	if not p then return end
	p.near, p.range = H.Near(unit, "edge.near"), ranges(unit)
	if added then edge("in", p, unit, p.near, p.range) end
	if state.onPlate then state.onPlate(unit, p) end
end

local function recordEdges()
	state.lives, state.count, rungs = {}, 0, nil
	for unit in pairs(plates) do plates[unit] = false end
	for unit in pairs(plates) do
		if not pcall(enter, unit) then H.Count("edge.failed") end
	end
end
H.Hook("afterSwitch", "Edges", recordEdges)

H.Events("Edges", {
	NAME_PLATE_UNIT_ADDED = function(unit)
		unit = H.Read("edge.unit", unit)
		if not unit then state.incomplete = true return end
		enter(unit, true)
	end,
	NAME_PLATE_UNIT_REMOVED = function(unit)
		unit = H.Read("edge.unit", unit)
		if not unit then state.incomplete = true return end
		local p = plates[unit]
		plates[unit] = nil
		if not p then return end
		if H.Read("edge.guid", UnitGUID(unit)) ~= p.guid or H.Read("edge.controlled", UnitPlayerControlled(unit)) ~= false then
			H.Count("edge.gone")
			return edge("out", p)
		end
		edge("out", p, unit, H.Near(unit, "edge.near"), ranges(unit))
	end,
	SPELLS_CHANGED = function() rungs = nil end,
})

-- the loading screens, whether or not the journal has begun (the addon loads inside one)
local screen = H.Frame("Edges.screen")
screen:UnregisterAllEvents()
screen:RegisterEvent("PLAYER_LEAVING_WORLD")
screen:RegisterEvent("LOADING_SCREEN_ENABLED")
screen:RegisterEvent("LOADING_SCREEN_DISABLED")
screen:SetScript("OnEvent", function(_, event)
	state.loading = event ~= "LOADING_SCREEN_DISABLED"
	if state.loading then state.incomplete = nil end
end)

local function restricted()
	if InCombatLockdown() then return true end
	for name, id in pairs(Enum.AddOnRestrictionType or {}) do
		if name ~= "Chat" and H.Read("path.restricted", C_RestrictedActions.IsAddOnRestrictionActive(id)) ~= false then return true end
	end
	return false
end

local function snapshot(rows, unit, p)
	-- includeForbidden=false. Never access a forbidden frame or infer absence from it.
	if not H.Read("path.plate", C_NamePlate.GetNamePlateForUnit(unit, false)) then return false end
	if not p then
		enter(unit)
		p = plates[unit]
		if not p then return p == nil end
	elseif H.Read("edge.guid", UnitGUID(unit)) ~= p.guid or H.Read("edge.controlled", UnitPlayerControlled(unit)) ~= false then
		return false
	end
	local row = { npc = p.npc, life = p.life }
	rows[#rows + 1] = row
	readPlate(row, unit, p.guid)
	row.near, row.range = H.Near(unit, "edge.near"), ranges(unit)
	return row.dead ~= nil and row.combat ~= nil and row.tap ~= nil and row.threat ~= nil
		and row.near ~= nil and row.range ~= nil and row.mine ~= nil and row.speed ~= nil and row.runspeed ~= nil
end

-- Loading applies to the whole list. A restricted scan has no list or count.
-- Otherwise missing counts unread tokens and partial rows, once per plate.
function H.Snapshot(rec)
	local ok, held = pcall(restricted)
	rec.loading, rec.restricted = state.loading, not ok or held
	rec.eligible = rec.eligible and not state.loading and not rec.restricted
	rec.complete = false
	if rec.restricted then return end
	local rows, missing = {}, state.incomplete and 1 or 0
	for unit, p in pairs(plates) do
		local readOK, whole = pcall(snapshot, rows, unit, p)
		if not readOK or not whole then missing = missing + 1 end
	end
	table.sort(rows, function(a, b) return a.life < b.life end)
	rec.complete, rec.missing = missing == 0 and not state.loading, missing
	if rec.complete or #rows > 0 then rec.rows = rows end
end

local function poll(unit, p)
	if not p then return enter(unit) end
	if H.Read("edge.guid", UnitGUID(unit)) ~= p.guid or H.Read("edge.controlled", UnitPlayerControlled(unit)) ~= false then
		plates[unit] = false
		return
	end
	local near, range = H.Near(unit, "edge.near"), ranges(unit)
	local moved = near and p.near and near ~= p.near
	if moved or (range and p.range and not same(range, p.range)) then
		edge(moved and "near" or "range", p, unit, near, range)
	end
	p.near, p.range = near, range
end

local wait = 0
screen:SetScript("OnUpdate", function(_, elapsed)
	wait = wait + elapsed
	if wait < TOOLTIP_UPDATE_TIME or not H.Ready() then return end
	wait = 0
	for unit, p in pairs(plates) do
		if not pcall(poll, unit, p) then
			plates[unit] = false
			H.Count("edge.failed")
		end
	end
end)
