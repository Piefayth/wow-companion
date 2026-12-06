-- What Harvest saw of creatures, as the Compendium reads it: where each stood (Places.lua's facts,
-- every record folded in as Checklist.lua hands it over: C.Facts) and what the game calls each
-- (C.NpcName, C.NpcTitle: its tooltip's lines).
local C = HarvestChecklist
local T = C.Places
local R = C.Game -- every read of the game's (Game.lua)

local facts = T.Facts()
-- the maps' sizes T.When measures a holiday's chances in (Checklist.lua's, false for none)
T.Sizes(C.Map)
-- the walking maps' ground for the solver's tiers (Places' T.Floor): false only where they say none,
-- nil while its tile is read (a millisecond of reading a call)
T.Floor(function(map, x, y) return C.Ground(map, x, y, 1) end)
-- what Harvest's records say of where creatures stood: the Compendium's places (T.Places) read them
function C.Facts() return facts end
C.OnRecord(function(rec, time, _, reach, scope, events) T.Add(facts, rec, time, scope, reach, events) end, T.KINDS)

-- A creature's name as the game's own cache has it (the tooltip of its unit link), else EG Link's
-- players' record of it (Claims.lua), else its ID; a name found is kept, and one not found is not looked up
-- again for RETRY seconds (a list drawn twice a second asked the tooltip for every unnamed row).
-- Its title is the same tooltip's second line ("Stable Master", "Leatherworking Supplies": this
-- client's creature cache holds one for 59 of 62 vendors seen, the critique's sixth round; read
-- as Questie reads it, player/research/data-harvest/fields.md; unconfirmed in game): a plain line
-- (the tooltip's line type None), never the level line (the game's own TOOLTIP_UNIT_LEVEL words).
-- What the game or a player's record says of the creature, never a database's.
local names, titles = {}, {}
local own = {} -- id -> true: its name is the game's own (its tooltip), not a player's record
local missed = {} -- id -> the server's time a lookup last found no name: asked again after RETRY
local RETRY = 5
local LEVEL = type(TOOLTIP_UNIT_LEVEL) == "string" and TOOLTIP_UNIT_LEVEL:match("^(.-)%%") or "Level"
-- a line of the creature's tooltip (Game.lua's: its text nil when hidden or empty) as a title: a
-- plain line (type 0 or none), never the level line
local function plainLine(line)
	local text = line and line.text
	if not text or (line.type and line.type ~= 0) then return nil end
	if LEVEL ~= "" and text:sub(1, #LEVEL) == LEVEL then return nil end
	return text
end
-- a name the game hides (in a battleground or an instance) is not known yet: asked again after RETRY
local function look(id)
	if names[id] then return true end
	if missed[id] and GetServerTime() - missed[id] < RETRY then return false end
	local lines = R.CreatureTooltip(id)
	local name = lines[1] and lines[1].text
	if name then
		names[id], titles[id], own[id] = name, plainLine(lines[2]) or false, true
		return true
	end
	local c = C.Claims.Npc(id)
	name = c and c.name
	if name then
		names[id] = name
		return true
	end
	missed[id] = GetServerTime()
	return false
end
function C.NpcName(id)
	return look(id) and names[id] or "Creature " .. id
end
-- whether the game has named it (C.NpcName's words are then its name, not a stand-in)
function C.NpcNamed(id) return look(id) end
-- its name as this game's client has it (its tooltip), never a player's record of it; nil while unknown
function C.NpcGameName(id) return look(id) and own[id] and names[id] or nil end
-- its title as the game gives it; nil with none (or none known yet)
function C.NpcTitle(id)
	return look(id) and titles[id] or nil
end
