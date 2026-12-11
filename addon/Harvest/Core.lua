-- Harvest: a journal of what play shows about the game (kills, corpses, loot, the
-- creatures seen, the ground walked, what vendors sell, trainers teach, quest givers
-- offer and quest hand-ins ask and reward, the other windows NPCs and objects open, the recipes
-- each character knows and what crafting makes, each character's quests and their progress,
-- level, experience, professions' ranks and standings, the layer, instance and group changes, the boss
-- encounters, what the map marks beyond sight), as
-- IDs and numbers only, kept in
-- HarvestDB for a reader on the PC (player/research/data-harvest/plan.md). It reads events,
-- the windows the player opened and the map's lists; it asks the server only what
-- Blizzard's own map asks (a map's quest lines); it clicks, sends and opens nothing, shows
-- nothing, and changes nothing but what is super-tracked, for a few frames out of a fight, to
-- read its height, setting again whatever the player tracked (Height.lua), and, while Harvest
-- mode is on, the nameplate settings it names (Mode.lua). Harvest (a working name) stands alone:
-- it needs no other addon and has no window; other addons hear its records through H.On.
--
-- What the world holds, never what a player brought: a creature a player controls (a totem, a
-- guardian, a companion) is counted and never journaled. Only UnitPlayerControlled's "no" makes
-- one the world's, a hidden answer withholds it, and a kill with no unit token is the world's only
-- when no player's spell can summon its creature (Summons.lua, Kills.lua, Units.lua).
--
-- On the PC: the companion, where it runs, copies each closed chunk off the save as it lands
-- (%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt; nothing is deleted from the save).
-- tools/harvest.py reads the journal (rates with intervals, the measurements, the path, what
-- vendors, trainers, hand-ins and givers showed; `check`, the lines no game could write, listed and
-- never dropped), and tools/plan.py and tools/gamedata.py read it through that.
--
-- No names, no text, no chat; no character, realm, account or guild: a character is
-- told apart only by a random ID of its own (Journal.lua). A GUID is read for its kind
-- and ID only (H.Parse), and the journal never holds one.
--
-- This file: the table the other files share (Harvest), the one boundary every read
-- of the game goes through (H.Read), and what several of them read.
Harvest = Harvest or {}
local H = Harvest

H.VERSION = 1

-- Counted through the chunk and written as its last line: every read site's reads
-- ("site") and how many of them the game hid ("site!"), and the measurements.
H.counts = H.counts or {}
function H.Count(key)
	H.counts[key] = (H.counts[key] or 0) + 1
end

-- A value read from the game: nil when it gave none or hid it. A hidden value is
-- unknown, never 0, and whoever needed it leaves out what it was for.
local secret = issecretvalue or function() return false end
function H.Read(site, v)
	H.Count(site)
	-- asked whether it is secret before anything else is done with it, a comparison with nil too
	if secret(v) then
		H.Count(site .. "!")
		return nil
	end
	return v
end

-- "Creature-0-server-instance-zone-npcID-spawn": its kind and ID, nothing else (the
-- spawn part names one life, never the place it stands: plan.md, m3).
-- Only creatures, vehicles, world objects and items; nil for anything else.
function H.Parse(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Item" then
		id = H.Read("item.id", C_Item.GetItemIDByGUID(guid))
		if id then return "item", id end
		return nil
	end
	id = tonumber(id)
	if not id then return nil end
	if kind == "Creature" or kind == "Vehicle" then return "npc", id end
	if kind == "GameObject" then return "object", id end
	return nil
end

-- A position the game gave (anything with x and y, 0 to 1 across the map) in
-- thousandths of the map to three decimals (a millionth: under 0.01 yd on the largest zones;
-- whole thousandths, as schemas before 14 wrote, are up to 4 yd, and a creature's place solved
-- from rounded places drifted 0.5 to 13 yd, plate-triangulation-results.md run 10): x, y, or
-- nothing when it gave none or hid either. A place off the map (not a finite number from 0 to 1,
-- or exactly 0, 0: the game's "none") is no place, and counted (site.off).
function H.Point(site, pos)
	if not pos then return nil end
	local x, y = H.Read(site .. ".x", pos.x), H.Read(site .. ".y", pos.y)
	if not x or not y then return nil end
	if not (x >= 0 and x <= 1 and y >= 0 and y <= 1) or (x == 0 and y == 0) then
		H.Count(site .. ".off")
		return nil
	end
	return math.floor(x * 1000000 + 0.5) / 1000, math.floor(y * 1000000 + 0.5) / 1000
end

-- The game's area IDs at a place of map (thousandths): its subzone and zone as the client's
-- AreaTable numbers them (C_MapExplorationInfo, explored by being there), as "id,id"; nil when none.
function H.Areas(map, x, y)
	if not (map and x) then return nil end
	local area = {}
	for _, id in ipairs(C_MapExplorationInfo.GetExploredAreaIDsAtPosition(map, CreateVector2D(x / 1000, y / 1000)) or {}) do
		id = H.Read("path.area", id)
		if id then area[#area + 1] = id end
	end
	if #area == 0 then return nil end
	table.sort(area)
	return table.concat(area, ",")
end

-- Where the player stands: uiMapID, and x and y in thousandths of the map (nil
-- where the game gives no position: indoors of an instance).
function H.Place()
	local map = H.Read("place.map", C_Map.GetBestMapForUnit("player"))
	if not map then return nil end
	return map, H.Point("place", C_Map.GetPlayerMapPosition(map, "player"))
end

-- The player's continent (the map a flight map's list is of), read at site: the player's map, up
-- its parents to the first a continent.
function H.Continent(site)
	local m = H.Read(site, C_Map.GetBestMapForUnit("player"))
	for _ = 1, 8 do
		local info = m and C_Map.GetMapInfo(m)
		if not info or info.mapType == Enum.UIMapType.Continent then return m end
		m = info.parentMapID
	end
	return m
end

-- fn, never in a fight: a call made in one runs once at its end. The map's lists
-- (vignettes, quest lines, flight masters, POIs) are read only this way.
H.waiting = H.waiting or {}
function H.Calm(fn)
	return function()
		if InCombatLockdown() then H.waiting[fn] = true else fn() end
	end
end

-- A world list's lines as last written this session, by key: H.Changed says whether
-- rec (a record of one map's list) differs from it, and keeps it when it does.
H.lists = H.lists or {}
function H.Changed(key, rec)
	local line = H.Model.Line(rec, 0)
	if H.lists[key] == line then return false end
	H.lists[key] = line
	return true
end

-- Every subscriber hears each record Harvest makes (Journal.lua's H.Write): fn(rec, written, line).
-- Keyed by owner/name so a file run again replaces its own subscriber instead of adding another;
-- an external caller passing fn alone still works. Re-entrant writes (a subscriber writing a
-- derived record, e.g. Edges.lua's mid-walk snapshot on an "at" record) queue behind the record
-- being told, so every subscriber sees records in the same order the journal writes them.
H.subscribers = H.subscribers or { order = {}, byKey = {} }
function H.On(key, fn)
	if type(key) == "function" then
		fn = key
		key = fn
	end
	local subs = H.subscribers
	if not subs.byKey[key] then subs.order[#subs.order + 1] = key end
	subs.byKey[key] = fn
end
local telling, queue, tail = false, {}, 0
function H.Tell(rec, written, line)
	if telling then
		tail = tail + 1
		queue[tail] = { rec, written, line }
		return
	end
	telling = true
	local subs, head = H.subscribers, 0
	local r, w, l = rec, written, line
	while r do
		for _, k in ipairs(subs.order) do
			local fn = subs.byKey[k]
			if fn then
				local ok, err = pcall(fn, r, w, l)
				if not ok then geterrorhandler()(err) end
			end
		end
		head = head + 1
		local nextItem = head <= tail and queue[head] or nil
		if nextItem then
			queue[head] = nil
			r, w, l = nextItem[1], nextItem[2], nextItem[3]
		else
			r = nil
		end
	end
	tail = 0
	telling = false
end

-- fn() each time the player's map changes, as the path records it (Path.lua's at line, written
-- at every change of map): the zone events can fire before the player's map has changed, so a list
-- read at them alone was read on the old map and the new one waited (HereBeDragons re-checks for
-- the same: the Fable audit's 15). Keyed by owner/name so a file run again replaces its own listener.
H.mapListeners = H.mapListeners or { order = {}, byKey = {} }
H.On("Core.mapChanged", function(rec)
	local ml = H.mapListeners
	if rec.kind ~= "at" or rec.map == ml.last then return end
	ml.last = rec.map
	for _, k in ipairs(ml.order) do
		local fn = ml.byKey[k]
		if fn then fn() end
	end
end)
function H.MapChanged(key, fn)
	local ml = H.mapListeners
	if not ml.byKey[key] then ml.order[#ml.order + 1] = key end
	ml.byKey[key] = fn
end

-- The game's interaction distances unit is within (CheckInteractDistance's indexes 1 to 4 as
-- bits 1, 2, 4, 8), read at site; nil in a fight, where the game refuses the call.
function H.Near(unit, site)
	if InCombatLockdown() then return nil end
	local bits = 0
	for i = 1, 4 do
		if H.Read(site, CheckInteractDistance(unit, i)) then bits = bits + 2 ^ (i - 1) end
	end
	return bits
end

-- Whether a creature was disturbed, as a record's fields, read at site: combat (UnitAffectingCombat),
-- target (it had one: UnitExists of its target), threat (the player's UnitThreatSituation on it,
-- 0 to 3, -1 when the player is not on its threat list; secret in a fight's restrictions: unknown).
-- A pulled creature is seen where it was dragged, never where it stands (the player, 2026-12-04:
-- "the undisturbed state has much higher confidence"), so only an undisturbed sighting places one
-- (Harvest_Checklist's Places.lua). Its health would say so too, but the game keeps a creature's
-- health secret out of a fight as well (measured 2026-12-04, three plates: UnitHealth and
-- UnitHealthMax secret), so it is not read; nor is "tagged by anyone": this build has no
-- UnitIsTapped, only UnitIsTapDenied (tagged by someone not of the player's group: `tap`).
function H.Disturbed(unit, site)
	local raw = UnitThreatSituation("player", unit)
	local threat = raw == nil and -1 or H.Read(site .. ".threat", raw)
	return H.Read(site .. ".combat", UnitAffectingCombat(unit)), H.Read(site .. ".target", UnitExists(unit .. "target")), threat
end

-- how many are in the player's group, 0 alone
function H.Group() return GetNumGroupMembers() end

-- The group as a record's fields: size (H.Group) and raid (a raid group, not a party).
function H.Company()
	return { size = H.Group(), raid = IsInRaid() }
end

-- Where the player is, as a record's fields (GetInstanceInfo): type ("none" in the open world,
-- "party", "raid", "pvp", "arena", "scenario"), id (the instance's map: the continent's in the
-- open world) and difficulty (its difficulty ID, 0 in the open world).
function H.Instance()
	local _, kind, difficulty, _, _, _, _, id = GetInstanceInfo()
	return { type = H.Read("instance.type", kind), id = H.Read("instance.id", id), difficulty = H.Read("instance.difficulty", difficulty) }
end

-- fn(skill line, rank, spells, spellbook offset) for each profession
local function professions(fn, ...)
	for i = 1, select("#", ...) do
		local index = select(i, ...)
		if index then
			local _, _, rank, _, count, offset, line = GetProfessionInfo(index)
			if line then fn(line, rank, count, offset) end
		end
	end
end
function H.Professions(fn) professions(fn, GetProfessions()) end

-- The Legacy talent that changes what gathering gives, from the client's own tables
-- (TraitNode, build 71139): Bountiful Harvest, node 110291 of the Professions tree,
-- Scarce materials from skinning, herbs and ore. Its rank in effect, nil when the
-- game does not say.
local HARVEST_NODE = 110291
function H.HarvestRank()
	local tree = Constants.LegacyConsts and Constants.LegacyConsts.LEGACY_TREE_PROFESSIONS_ID
	local config = tree and H.Read("harvest.config", C_Traits.GetConfigIDByTreeID(tree))
	local info = config and C_Traits.GetNodeInfo(config, HARVEST_NODE)
	return info and H.Read("harvest.rank", info.activeRank)
end

-- A unit token for this GUID now, if the game has one.
local TOKENS = { "target", "mouseover", "softenemy", "softinteract" }
for i = 1, 40 do TOKENS[#TOKENS + 1] = "nameplate" .. i end
function H.UnitOf(guid)
	for _, unit in ipairs(TOKENS) do
		if H.Read("token", UnitGUID(unit)) == guid then return unit end
	end
end

-- A file's persistent frame, keyed by owner/name so a file run again reuses its own frame.
H.frames = H.frames or {}
function H.Frame(key)
	local frame = H.frames[key]
	if not frame then
		frame = CreateFrame("Frame")
		H.frames[key] = frame
	end
	return frame
end

-- A file's persistent state across a second run (dev-load), keyed by owner/name.
H.state = H.state or {}
function H.State(key)
	local s = H.state[key]
	if not s then
		s = {}
		H.state[key] = s
	end
	return s
end

-- A file's OnUpdate handler on a keyed frame, replaced cleanly on a second run.
function H.Update(key, fn)
	local frame = H.Frame(key)
	frame:SetScript("OnUpdate", fn)
	return frame
end

-- A file's events: handlers[event](...), once the saved journal is loaded (H.model);
-- units[event] names the one unit an event is wanted for. Keyed by owner/name so a second
-- run reuses its frame, unregisters stale events and replaces its handler.
function H.Events(key, handlers, units)
	local frame = H.Frame(key)
	frame:UnregisterAllEvents()
	for event in pairs(handlers) do
		if units and units[event] then frame:RegisterUnitEvent(event, units[event]) else frame:RegisterEvent(event) end
	end
	frame:SetScript("OnEvent", function(_, event, ...)
		if H.model then handlers[event](...) end
	end)
	return frame
end

H.calm = H.calm or CreateFrame("Frame")
local calm = H.calm
calm:RegisterEvent("PLAYER_REGEN_ENABLED")
calm:SetScript("OnEvent", function()
	local due = H.waiting
	H.waiting = {}
	for fn in pairs(due) do fn() end
end)
