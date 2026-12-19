-- The journal: HarvestDB = { install, schema, seq, on, chunks = { [n] = text }, manifest, live,
-- messages (local UI errors, Windows.lua), calendarKnown (Holidays.lua) }, account wide. A chunk of plain lines (Model.lua's Line)
-- starts with a session header and ends with its counts. It closes after 15 minutes or at
-- logout and stays unchanged until it is dropped (H.Covered, below: the save stays bounded). `install` is a random ID made at first run, and HarvestCharacterDB.id one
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

-- Changes by journal schema (Model.Schema.version): 2 dropped unit's health and the can line; 3 vendor's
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
-- ones were dropped before, every later field read in an earlier one's place); 28 the at and kill
-- lines' client clock in milliseconds (ms: Path.lua, Kills.lua) and the edge line's mid-walk "hold"
-- snapshot (Edges.lua). Schema 29 embeds the synchronous plate readings in at (Path.lua).
-- Schema 30 adds time-stamped service observations. Schema 31 replaces the number
-- extracted from an error with the ID of its local message. Schema 32 gives the empty line its
-- group (Windows.lua: Loot read every empty window as solo). Schema 33 adds the learned line (Recipes.lua: a
-- recipe the character learned, as the game says it).

local CHUNK = 900 -- seconds a chunk stays open

-- H.Tell (Core.lua) delivers each record, Record on or off: written whether the journal
-- holds it (Record on), so a reader of the journal (Harvest_Checklist, which folds only written ones:
-- its read next session folds the same) and a live tally of play (Loot's, which counts every one)
-- each take what they are for
local journal = H.State("Journal")
if journal.early == nil and not journal.why then journal.early = {} end
journal.hooks = journal.hooks or {}

local function runHooks(phase, ...)
	local h = journal.hooks[phase]
	if not h then return end
	for _, k in ipairs(h.order) do
		local fn = h.byKey[k]
		if fn then fn(...) end
	end
end

-- Keyed lifecycle hooks (close, reset, beforeSwitch, afterSwitch, logout) so later modules
-- participate without Journal reaching forward into them.
function H.Hook(phase, key, fn)
	local h = journal.hooks[phase]
	if not h then
		h = { order = {}, byKey = {} }
		journal.hooks[phase] = h
	end
	if not h.byKey[key] then h.order[#h.order + 1] = key end
	h.byKey[key] = fn
end

function H.RegisterHolidays(fn) journal.holidays = fn end
function H.Session() return journal.model end
function H.Epoch() return journal.epoch or 0 end
function H.Recording() return HarvestDB and HarvestDB.on and true or false end
function H.Started() return journal.why ~= nil end

-- The player's nameplate settings (set by Harvest mode only while the player has it on,
-- Mode.lua): which units get a plate (friendly NPCs, enemies, the minor ones, out of a fight too,
-- off the screen) and how far it reaches say what a "plate" sighting, and a walk with none, means
-- (Harvest_Checklist's Grid.lua). The header holds them, so a change of one ends the chunk: the
-- next begins with a header that reads them again (CVAR_UPDATE, below).
local CVARS = { "nameplateMaxDistance", "nameplateShowAll", "nameplateShowEnemies", "nameplateShowFriendlyNpcs",
	"nameplateShowEnemyMinus", "nameplateShowOffscreen" }
local PLATES = {}
for _, name in ipairs(CVARS) do PLATES[name] = true end

function H.PlateSettings(rec)
	for _, name in ipairs(CVARS) do rec[name] = H.Read("plates.setting", C_CVar.GetCVar(name)) end
end

local function session(now)
	local version, build = GetBuildInfo()
	local _, _, race = UnitRace("player")
	local _, _, class = UnitClass("player")
	local instance, company = H.Instance(), H.Company()
	local prof = {}
	H.Professions(function(line, rank) prof[line] = rank end)
	local rec = {
		kind = "session", start = journal.why, schema = M.Schema.version, addon = H.VERSION, install = HarvestDB.install, character = HarvestCharacterDB.id,
		time = now, build = version .. "." .. build, locale = GetLocale(),
		faction = UnitFactionGroup("player"), race = H.Read("session.race", race), class = H.Read("session.class", class),
		level = UnitLevel("player"), prof = prof, harvest = H.HarvestRank(),
		xp = C_GameRules.GetForeverExperiencePreset(), mode = C_GameRules.GetCurrentGameModeRecordID(),
		group = company.size, raid = company.raid,
		instance = instance.type, iid = instance.id, difficulty = instance.difficulty,
		region = C_CVar.GetCVar("portal"), events = journal.holidays and journal.holidays() or nil,
	}
	H.PlateSettings(rec)
	journal.why = "chunk"
	return rec
end

-- One FIFO for height waits and nested writes. Reserve the path line at read time, so
-- even a same-ms out or layer marker remains after it in the file and for subscribers.
journal.queue = journal.queue or {}
local queue = journal.queue
local function deliver(rec, written, line)
	if rec then queue[#queue + 1] = { rec, written, line } end
	if journal.fix or journal.telling then return end
	journal.telling = true
	for _, item in ipairs(queue) do H.Tell(item[1], item[2], item[3]) end
	wipe(queue)
	journal.telling = nil
end

local function append(line)
	local lines = journal.lines
	lines[#lines+1] = line
	if not journal.fix then
		journal.digest = M.Digest(line, journal.digest and M.Digest("\n", journal.digest))
	end
end

function H.Fixed(z, ze, _, job)
	if not job or journal.fix ~= job then return end
	journal.fix = nil
	local rec, state = job.rec, H.State("Path")
	local keep = not job.stationary or z and ze and (rec.kind ~= "at" or not state.z or math.abs(z-state.z) > ze + state.ze)
	if keep then
		if rec.kind == "at" then state.z, state.ze = z, ze end
		rec.z, rec.ze = z and math.floor(z * 10 + 0.5) / 10, ze and math.floor(ze * 100 + 0.5) / 100
		local line = M.Line(rec, job.dt)
		journal.lines[job.index] = line
		table.insert(queue, 1, { rec, true, line })
	else
		table.remove(journal.lines, job.index)
		if rec.kind == "at" then state.sample = state.sample - 1 end
	end
	for i = job.index, #journal.lines do
		journal.digest = M.Digest(journal.lines[i], M.Digest("\n", journal.digest))
	end
	deliver()
end

local function elapsed()
	return math.floor(GetTime() - journal.start)
end

local function close()
	if journal.closing or not journal.lines then return end
	-- A settings change or recording stop seals this sample under its original header.
	journal.closing = true
	if journal.fix then runHooks("close") end
	local rec = H.TakeCounts()
	rec.kind = "count"
	append(M.Line(rec, elapsed()))
	local d = HarvestDB
	d.seq = d.seq + 1
	d.chunks[d.seq] = table.concat(journal.lines, "\n")
	local m = d.manifest
	if m.cut == d.seq-1 then M.Commit(m,d.seq,#d.chunks[d.seq],journal.digest) end
	journal.lines, journal.digest, journal.closing = nil, nil, nil
end

local function open(now)
	journal.start, journal.lines = GetTime(), {}
	local rec = session(now)
	append(M.Line(rec, 0))
	deliver(rec, true, journal.lines[1])
	M.Expire(journal.model, now)
end

-- true when the record joins the journal (recording on)
function H.Write(rec, job)
	if job and (journal.fix or journal.closing or journal.telling or not journal.why or not HarvestDB.on) then return false end
	if not journal.why then
		journal.early[#journal.early + 1] = rec
		return HarvestDB.on
	end
	local line
	if HarvestDB.on then
		if journal.lines and not journal.fix and not journal.closing and elapsed() >= CHUNK then close() end
		if not journal.lines then open(GetServerTime()) end
		if job then
			job.rec, job.index, job.dt = rec, #journal.lines + 1, elapsed()
			journal.fix = job
			journal.lines[job.index] = false
			return true
		end
		line = M.Line(rec, elapsed())
		append(line)
	end
	deliver(rec, line ~= nil, line)
	return line ~= nil
end

-- What the journal last held of this character's state (its completed quests, its
-- standings: Quests.lua, Character.lua), in this install's journal; a journal begun anew
-- holds none of it.
function H.Held()
	local c = HarvestCharacterDB
	if not c.held or c.held.install ~= HarvestDB.install then c.held = { install = HarvestDB.install } end
	return c.held
end

-- The saved counter names only written kills. Live-only kills use negative
-- keys so a subscriber cannot mistake them for a later recorded kill.
local function epoch()
	local d = HarvestDB
	local busy = journal.model and journal.model.busy
	journal.model = M.new(d.on and d.live or { k = -1 }, H.Write)
	journal.model.busy = busy
	journal.epoch = (journal.epoch or 0) + 1
	H.ResetSession()
	H.SetReady(true)
	runHooks("reset")
end

function H.Switched()
	runHooks("close")
	close()
	runHooks("beforeSwitch")
	local d = HarvestDB
	d.live = { k = d.live.k }
	epoch()
	if journal.early then wipe(journal.early) end
	if d.on and journal.why then
		journal.why = "on"
		open(GetServerTime())
	end
	runHooks("afterSwitch")
end

function H.Kept()
	local m = HarvestDB.manifest
	local bytes = m.bytes
	for i=m.cut+1,HarvestDB.seq do bytes=bytes+#(HarvestDB.chunks[i] or "") end
	return bytes
end

-- A closed chunk leaves the save once nothing needs its text: Harvest alone drops it, from two
-- facts it is told. H.Covered: a verified Compendium checkpoint (Harvest_Checklist) holds the
-- journal through cut, proved by the manifest's root there. H.Copied: a copier (the companion's
-- Link, which declares itself at its load, before any checkpoint can be written) says how far the
-- PC has taken this install's chunks (src/harvest.rs: every chunk of the save it last copied).
-- Without a copier the checkpoint is the player's history; with one, a chunk stays until taken.
-- The roots below the lowest root still needed go with the chunks: the checkpoint's cut is proved
-- by its own root, and each later chunk by its own.
local function drop()
	local through = journal.covered
	if not through then return end
	if journal.copier then through = math.min(through, journal.copier.through or 0) end
	if through == 0 then return end
	local d = HarvestDB
	for n in pairs(d.chunks) do
		if n <= through then d.chunks[n] = nil end
	end
	-- a new table: the old one's emptied slots would stay with it
	local roots = {}
	for n, root in pairs(d.manifest.roots) do
		if n >= through then roots[n] = root end
	end
	d.manifest.roots = roots
end
function H.Covered(cut, root)
	local m = HarvestDB.manifest
	if type(cut) ~= "number" or m.roots[cut] == nil or m.roots[cut] ~= root then return end
	journal.covered = math.max(journal.covered or cut, cut)
	drop()
end
-- install and through nil: a copier is present and has said nothing yet
function H.Copied(install, generation, through, root)
	journal.copier = journal.copier or {}
	local m = HarvestDB.manifest
	if install == HarvestDB.install and generation == m.generation and root and root == m.roots[through] then
		journal.copier.through = math.max(through, journal.copier.through or 0)
	end
	drop()
end

-- Closed chunks are immutable. The verifier can advance the manifest only
-- on this generation, in sequence, while the writer appends beyond its cut.
function H.Chunks()
	local d = HarvestDB
	if not d then return 0, nil, nil end
	return d.seq or 0, d.chunks, d.install, d.manifest
end

-- Reacquire the delivered tail if a reader discards its projection. Lines
-- behind an unresolved height reservation still belong to the delivery FIFO.
function H.OpenLines()
	local lines,out = journal.lines or {},{}
	for i=1,journal.fix and journal.fix.index-1 or #lines do out[i]=lines[i] end
	return out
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

-- Replacement/import must start a new generation even under the same install; what covered
-- the old one covers nothing of it.
function H.ReplaceChunks(chunks, seq)
	local d = HarvestDB
	d.chunks, d.seq = chunks, seq
	d.manifest = {install=d.install, generation=id(), cut=0, bytes=0, roots={}}
	journal.covered = nil
	if journal.copier then journal.copier.through = nil end
end

local frame = H.Frame("Journal")
frame:UnregisterAllEvents()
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
		d.schema = M.Schema.version
		d.install = d.install or id()
		d.seq = d.seq or 0
		d.chunks = d.chunks or {}
		local m = d.manifest
		if not (type(m)=="table" and m.install==d.install and type(m.generation)=="string"
			and type(m.roots)=="table" and type(m.bytes)=="number" and m.cut==d.seq
			and (m.cut==0 or type(m.root)=="number" and m.roots[m.cut]==m.root)) then
			H.ReplaceChunks(d.chunks,d.seq)
		end
		d.live = d.live or {}
		if d.on == nil then d.on = true end
		HarvestCharacterDB = HarvestCharacterDB or {}
		HarvestCharacterDB.id = HarvestCharacterDB.id or id()
		epoch()
	elseif event == "PLAYER_ENTERING_WORLD" then
		if journal.why then return end
		-- the session begins: its header first, then what was seen before it
		journal.why = a and "login" or "reload"
		local now = GetServerTime()
		if HarvestDB.on then
			open(now)
		else
			deliver(session(now), false)
			M.Expire(journal.model, now)
		end
		for _, rec in ipairs(journal.early) do H.Write(rec) end
		journal.early = nil
	else
		runHooks("logout")
		M.Expire(journal.model, GetServerTime())
		close()
	end
end)
