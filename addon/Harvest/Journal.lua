-- The journal: HarvestDB = { install, schema, seq, on, chunks = { [n] = text }, live, unsummoned,
-- calendarKnown (Holidays.lua) },
-- account wide. A chunk is plain lines (Model.lua's Line), the first a session header,
-- the last the chunk's counts; it closes after 15 minutes or at logout and is then never
-- changed, but for Model.lua's Unsummon, once (`unsummoned`). `install` is a random ID made at first run, and HarvestCharacterDB.id one
-- made at a character's first login (per character), named in every session header as
-- `character`: the only identities anywhere (HarvestCharacterDB.held is H.Held's); the PC finds a character's by the folder
-- its save is in. `live` is the model's memory of GUIDs across reloads, which stays on
-- this PC. The session header holds every nameplate setting that decides which units get a
-- plate; a change of one, by anyone, ends the chunk, so the next header reads it.
--
-- H.Write(rec) is the one way in: the record's line joins the open chunk while
-- recording is on, and every subscriber (H.On) is handed the record either way,
-- since what they keep is the player's own.
local H = Harvest
local M = H.Model

-- The journal's schema, by what changed in Model.lua's FIELDS and ROWS: 2 dropped unit's health and the can line; 3 vendor's
-- filtered; 4 unit's dead, cx, cy, cd, and the back and recipes lines; 5 trainer's filtered
-- leaves out the used filter (Trainers.lua); 6 the offer line (Offers.lua); 7 the log line
-- in place of quest, the done, level, rep and layer lines, no quest in the header; 8 the at
-- line's height (z, ze: Height.lua); 9 unit's attack (whether the player could attack it); 10
-- no back line (a GUID never lives again: Model.lua); the instance and group lines (Company.lua),
-- and the header's instance (now "none" in the open world), iid, difficulty and raid; the skill
-- line (Skills.lua); the encounter line (Encounters.lua); loot's facing (Windows.lua); 11 (the
-- audit's missing records, 2026-12-03) unit's near, tap, them, sex, pvp and uclass (Units.lua);
-- loot's odd, the empty and variant lines (Windows.lua); container's busy (Containers.lua);
-- at's area and art (Path.lua); handin's rewards, choices, coin and xp (Handins.lua); the
-- gossip, object, balk, gain, progress, refuse, questmap, craft and made lines; the header's region;
-- 12 (the Fable audit, 2026-12-03) unit's behind; the header's nameplateShowEnemyMinus and
-- nameplateShowOffscreen; no unit cx, cy, cd (m19: ClosestUnitPosition never answered, 0 of 3,148); vendor's and trainer's reaction; gain's pool and rested; kill's late; loot's
-- currencies, taken, area and age; unit's drunk and the drunk line; the
-- turnin line; 13 the edge line (Edges.lua: each plate's coming and going and each interaction
-- distance crossed, for a creature's place) and dialog's life (the creature's, Edges.lua's); 14
-- places to a millionth of the map (thousandths to three decimals, H.Point), the edge line's
-- alpha and range and the "range" edge, and the rungs line (Edges.lua: the spells whose ranges
-- the edges read); 15 the life line (Edges.lua: a life's number in its UI session and its
-- GUID, so one GUID across reloads is one life); 16 the vendor line's repair (CanMerchantRepair);
-- 17 (the 2026-12-04 audit) the trainer line's type and a trainer row's item (an item's tooltip),
-- no trainer list before its services load, and a trainer window's dialog line; unit's ctype,
-- related and quests; vendor rows' purchasable and queststart; handin's spells and skill; offer
-- rows' trivial, frequency and repeatable; gossip rows' override; craft's place; the flight,
-- graveyard and entrance lines; an empty window's corpse as its kill window (Model.lua's Shut); 18
-- the header's events and the events line (Holidays.lua: the holidays on, by the calendar); 19
-- unit's and edge's combat, target and threat, and edge's tap (Core.lua's H.Disturbed: a pulled
-- creature is seen where it was dragged, so only an undisturbed one says where it stands); 20
-- unit's life (Edges.lua's number once its plate had shown: a target sighting goes on that life); 21
-- edge's speed and runspeed; 22 edge's mine (the player's target or a soft target: its plate reaches
-- farther); 23 the soft line (Soft.lua: each change of a soft target, with the player's facing, the
-- arc and range it was chosen within); 24 the flew, jump, ride, speed and bound lines (Travel.lua) and the
-- flight line's hops (Taxis.lua): our own navigation's measurements; 25 the graveyard line only once the
-- server's list has answered (an empty one now the server's: Pois.lua), and no entrance line (its reader
-- answered nothing on Forever); 26 the empty line's source (what the cast was aimed at: Windows.lua); 27
-- the variant line's suffix and bonus read from the link's fields by their places (Windows.lua: empty
-- ones were dropped before, every later field read in an earlier one's place)
local SCHEMA = 27
local CHUNK = 900 -- seconds a chunk stays open

-- fn(rec, written, line) gets the actual appended bytes, not a second sample of the clock, for every record Harvest makes, Record on or off: written whether the journal
-- holds it (Record on), so a reader of the journal (Harvest_Checklist, which folds only written ones:
-- its read next session folds the same) and a live tally of play (Loot's, which counts every one)
-- each take what they are for
local subscribers = {}
function H.On(fn) subscribers[#subscribers + 1] = fn end

local function tell(rec, written, line)
	for _, fn in ipairs(subscribers) do
		local ok, err = pcall(fn, rec, written, line)
		if not ok then geterrorhandler()(err) end
	end
end

local lines, start -- the open chunk, and the server's time at its first line
local why          -- what begins the next chunk: login, reload, on, chunk
local early = {}   -- records made before the session began

-- The player's nameplate settings (set by Harvest mode only while the player has it on,
-- Mode.lua): which units get a plate (friendly NPCs, enemies, the minor ones, out of a fight too,
-- off the screen) and how far it reaches say what a "plate" sighting, and a walk with none, means
-- (Harvest_Checklist's Grid.lua). The header holds them, so a change of one ends the chunk: the
-- next begins with a header that reads them again (CVAR_UPDATE, below).
local CVARS = { "nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs",
	"nameplateShowEnemyMinus", "nameplateShowOffscreen" }
local PLATES = {}
for _, name in ipairs(CVARS) do PLATES[name] = true end

local function session()
	local version, build = GetBuildInfo()
	local _, _, race = UnitRace("player")
	local _, _, class = UnitClass("player")
	local instance, company = H.Instance(), H.Company()
	local prof = {}
	H.Professions(function(line, rank) prof[line] = rank end)
	local rec = {
		kind = "session", start = why, schema = SCHEMA, addon = H.VERSION, install = HarvestDB.install, character = HarvestCharacterDB.id,
		time = GetServerTime(), build = version .. "." .. build, locale = GetLocale(),
		faction = UnitFactionGroup("player"), race = H.Read("session.race", race), class = H.Read("session.class", class),
		level = UnitLevel("player"), prof = prof, harvest = H.HarvestRank(),
		xp = C_GameRules.GetForeverExperiencePreset(), mode = C_GameRules.GetCurrentGameModeRecordID(),
		group = company.size, raid = company.raid,
		instance = instance.type, iid = instance.id, difficulty = instance.difficulty,
		region = C_CVar.GetCVar("portal"), events = H.Holidays(),
	}
	for _, name in ipairs(CVARS) do rec[name] = C_CVar.GetCVar(name) end
	why = "chunk"
	return rec
end

local function close()
	if not lines then return end
	local rec = H.counts
	H.counts = {}
	rec.kind = "count"
	lines[#lines + 1] = M.Line(rec, GetServerTime() - start)
	local d = HarvestDB
	d.seq = d.seq + 1
	d.chunks[d.seq] = table.concat(lines, "\n")
	lines = nil
end

local function open(now)
	start, lines = now, {}
	local rec = session()
	lines[1] = M.Line(rec, 0)
	tell(rec, true, lines[1])
	M.Expire(H.model, now)
end

-- true when the record joins the journal (recording on)
function H.Write(rec)
	if not why then
		early[#early + 1] = rec
		return HarvestDB.on
	end
	if HarvestDB.on then
		local now = GetServerTime()
		if lines and now - start >= CHUNK then close() end
		if not lines then open(now) end
		lines[#lines + 1] = M.Line(rec, now - start)
	end
	tell(rec, HarvestDB.on == true, HarvestDB.on and lines[#lines] or nil)
	return HarvestDB.on
end

-- What the journal last held of this character's state (its completed quests, its
-- standings: Quests.lua, Character.lua), in this install's journal; a journal begun anew
-- holds none of it.
function H.Held()
	local c = HarvestCharacterDB
	if not c.held or c.held.install ~= HarvestDB.install then c.held = { install = HarvestDB.install } end
	return c.held
end

-- the Record setting changed
function H.Switched()
	if HarvestDB.on then why = "on" else close() end
end

-- how many bytes of journal are kept
function H.Kept()
	local bytes = 0
	for _, text in pairs(HarvestDB.chunks) do bytes = bytes + #text end
	return bytes
end

-- fn() as the session ends (a logout or a reload), its last record written and its chunk closed: every
-- record this session journaled is then in a chunk up to H.Chunks()' seq (Harvest_Checklist keeps its fold
-- of them then, Checkpoint.lua)
local ending = {}
function H.OnEnd(fn) ending[#ending + 1] = fn end

-- Closed journal chunks for readers (Harvest_Checklist): seq, chunks table, install ID.
-- Callers treat the returned chunks table as read-only and never read HarvestDB directly.
function H.Chunks()
	local d = HarvestDB
	if not d then return 0, nil, nil end
	return d.seq or 0, d.chunks, d.install
end

-- This character's random journal ID (never a character name), or "?" before load.
function H.CharacterID()
	return HarvestCharacterDB and HarvestCharacterDB.id or "?"
end

local function id()
	local out = {}
	for i = 1, 8 do out[i] = ("%04x"):format(math.random(0, 65535)) end
	return table.concat(out)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("CVAR_UPDATE")
frame:SetScript("OnEvent", function(_, event, a)
	if event == "CVAR_UPDATE" then
		if PLATES[a] then close() end
	elseif event == "ADDON_LOADED" then
		if a ~= "Harvest" then return end
		HarvestDB = HarvestDB or {}
		local d = HarvestDB
		d.schema = SCHEMA
		d.install = d.install or id()
		d.seq = d.seq or 0
		d.chunks = d.chunks or {}
		d.live = d.live or {}
		-- once per install (2026-12-03): every record of player summons journaled before
		-- Units.lua and Kills.lua skipped them; unsummoned holds what was removed, by creature
		if not d.unsummoned then d.unsummoned = M.Unsummon(d.chunks, H.Summons) end
		if d.on == nil then d.on = true end
		HarvestCharacterDB = HarvestCharacterDB or {}
		HarvestCharacterDB.id = HarvestCharacterDB.id or id()
		H.model = M.new(d.live, H.Write)
	elseif event == "PLAYER_ENTERING_WORLD" then
		if why then return end
		-- the session begins: its header first, then what was seen before it
		why = a and "login" or "reload"
		local now = GetServerTime()
		if HarvestDB.on then
			open(now)
		else
			tell(session(), false)
			M.Expire(H.model, now)
		end
		for _, rec in ipairs(early) do H.Write(rec) end
		early = nil
	else
		M.Expire(H.model, GetServerTime())
		close()
		for _, fn in ipairs(ending) do
			local ok, err = pcall(fn)
			if not ok then geterrorhandler()(err) end
		end
	end
end)
