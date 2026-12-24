-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. All addons of ours: the items' names (WowCompanion_Items), the
-- journal (Harvest's schema, chunks, live records and character ID), walking maps
-- (WowCompanion_Travel's reader of them, Walk.lua, loaded here out of a fight), optional places and spell packs,
-- and other players' records (Compendium_EGLink, Compendium_DropTables). Without Travel or a walking
-- map the game will load for this character, the checklist leaves every cell as ground. An unreadable
-- tile likewise leaves its cells unclassified.
-- The Checklist test holds every other file of the addon to naming none.
--   S.HasGround(inst)  Travel's T.HasWalkMaps(inst), or S.TravelWaits() until Travel loads
--   S.Ground(inst, x, y, reach, stop)  the walking maps' tile holding world point x, y (x north,
--                    y west) of instance map inst, as Travel's T.GroundRead reads it (with reach, an S.Reach
--                    handle done): kinds, x0, y0 (the tile's least corner), cell size, C (cells a side),
--                    spread, floors; false for a tile with nothing; nil when it cannot tell; true while
--                    the read, up to deadline stop, is not done or the maps not yet loaded (ask again).
--                    A cell's byte is s:byte(I * C + J + 1), I cells along x, J along y.
--                    Travel keeps the tile. A reach holds its filtered reads while they are in progress.
--   S.Reach(inst, points)  where walks get to on inst, for S.Ground: Travel's T.Reach (from the fixed
--                    places and the points, { x, y, z, ze }), its .got, its .Step(stop) working to the same deadline and saying whether it is done (nil: it cannot tell now)
--   S.EGLink()       EG Link's Forever data (Compendium_EGLink, Efficient Games' players' records,
--                    CC BY 4.0): its raw table of one string a record (Claims.lua reads it); nil when
--                    that addon is not loaded. A claim of other players', never a record of ours.
--   S.DropTables()   Forever Drop Tables' counts (Compendium_DropTables, its players' corpses,
--                    CC BY-SA 4.0), the same way; nil when that addon is not loaded
--   S.Travel()       our own navigation's travel facts (WowCompanion_Travel's WC.Travel: the client's
--                    flight nodes and their names, the dungeon entrances) once loaded, else nil;
--                    S.TravelWaits() whether it is installed and unloaded, S.LoadTravel() loads it
--                    (out of a fight: the Compendium's background reader)
--   S.ItemName(id)   an item's name as WowCompanion_Items packs it (the game's own, in English: the
--                    server's row, else the client's table; wow-companion items); nil for one it does not
--                    hold, or when that addon is not loaded
local S = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Sources = S

function S.InteractionSurface(rec) return Harvest.Model.InteractionSurface(rec) end
function S.RecordSchema() return Harvest.Model.Schema end
function S.HarvestChunks() return Harvest.Chunks() end
function S.OpenLines() return Harvest.OpenLines() end
function S.Digest(...) return Harvest.Model.Digest(...) end
function S.CommitChunk(...) Harvest.Model.Commit(...) end
-- a verified checkpoint now holds the journal through cut (root: the manifest's there): Harvest may drop what it covers
function S.Covered(cut, root) Harvest.Covered(cut, root) end
function S.ErrorText(id) return Harvest.ErrorText(id) end
function S.OnHarvest(fn) Harvest.On(fn) end
function S.CharacterID() return Harvest.CharacterID() end

function S.EGLink()
	local d = CompendiumEGLink
	if type(d) == "table" and type(d.npc) == "table" and type(d.builds) == "table" then return d end
end
function S.DropTables()
	local d = CompendiumDropTables
	if type(d) == "table" and type(d.mob) == "table" and type(d.item) == "table" then return d end
end
function S.Baseline()
	local d = CompendiumBaseline
	if type(d) == "table" and d.meta then return d end
end
function S.Places()
	local d = CompendiumPlaces
	if type(d) == "table" and (type(d.mine) == "table" or type(d.shipped) == "table") then return d end
end
local EMPTY = {}
function S.Professions()
	local d = CompendiumProfessions
	return type(d) == "table" and d or EMPTY
end
function S.Spells()
	local d = CompendiumSpells
	if type(d) == "table" then return d end
end
-- The private archive loads with the addons. Loading it inside a journal
-- slice would make the entire Lua parse part of one frame.
function S.Archive()
	return _G.HarvestArchiveDB
end
-- our own navigation's travel facts and walking maps (WowCompanion_Travel: its client tables' nodes'
-- names and dungeon entrances, WC.Travel.Data; the maps' reader) once loaded, else nil (S.LoadTravel)
function S.Travel()
	local T = WC and WC.Travel
	return type(T) == "table" and T or nil
end
-- A failed load sleeps until the next access change.
local unloadable
function S.Resume() unloadable = nil end
function S.TravelWaits() return not unloadable and S.Travel() == nil and HarvestChecklist.Game.AddOnExists("WowCompanion_Travel") end
-- Load Travel at world entry, or on demand if login was in combat.
function S.LoadTravel()
	if not S.TravelWaits() or InCombatLockdown() then return false end
	HarvestChecklist.Game.LoadAddOn("WowCompanion_Travel")
	unloadable = S.Travel() == nil
	return not unloadable
end
function S.ItemName(id)
	local d = WowCompanionItems
	if type(d) == "table" and type(d.Get) == "function" then return (d.Get(id)) end
end
function S.ItemAvailability(id)
	local d = WowCompanionItems
	if type(d) == "table" and type(d.Availability) == "function" then return d.Availability(id) end
end

local function emptyIterator() end
function S.ItemNames()
	return WowCompanionItems and WowCompanionItems.Names() or emptyIterator
end
function S.ItemEvidenceRows()
	return WowCompanionItems and WowCompanionItems.EvidenceRows() or emptyIterator
end
function S.Market() return WC and WC.Market or nil end
-- A sighting belongs to its house. Valuation and purchases still ask for Home().
local houses = { "Alliance", "Horde", "Neutral" }
function S.Listed(id, visit)
	local market = S.Market()
	if not market then return end
	local found
	for _, house in ipairs(houses) do
		local scan = market.Latest(house)
		local latest, at = scan and scan.items[id], market.Archived(house)[id]
		if latest or at or market.HasItem(house, id) then
			if not visit then return true end
			if latest then
				at = math.max(at or 0, scan.taken)
			else
				for _, row in ipairs(market.Series(house, id)) do
					if row.low > 0 and (not at or row.taken > at) then at = row.taken end
				end
			end
			visit(house, at)
			found = true
		end
	end
	return found
end
function S.ListedItems(pace)
	local market, ids = S.Market(), {}
	if not market then return ids end
	for _, house in ipairs(houses) do
		local scan = market.Latest(house)
		for id in pairs(market.Archived(house)) do ids[id] = true; pace() end
		for _, id in ipairs(market.Items(house, pace)) do ids[id] = true; pace() end
		if scan then
			for _, id in ipairs(market.ItemIDs(scan.items)) do ids[id] = true; pace() end
		end
	end
	return ids
end
function S.Trade() return WC and WC.Trade or nil end
function S.Mail() return WC and WC.Mail or nil end
function S.Loot() return WC and WC.LootData or nil end
function S.Pages() return WC and WC.Pages or nil end

-- Share the caller's absolute deadline through map acquisition and tile decoding.
local function clock(stop)
	if stop then return function() return debugprofilestop() < stop end end
end

function S.HasGround(inst)
	local T = S.Travel()
	if T then return T.HasWalkMaps(inst) end
	return S.TravelWaits()
end

function S.Ground(inst, x, y, reach, stop)
	local T = S.Travel()
	if not T then return nil end
	local key, x0, y0 = T.TileAt(x, y)
	if not key then return false end
	local job = reach and reach.pending[key] or T.GroundRead(inst, key, reach, clock(stop))
	if type(job) ~= "table" then return job end
	if not job.kinds then
		local ok = job.Step(clock(stop))
		if reach then reach.pending[key] = ok == false and job or nil end
		if ok == false then return true end
		if not ok then return nil end
	end
	return job.kinds, x0, y0, T.CELL, T.CELLS, job.spread, job.floors
end

function S.Reach(inst, points)
	S.LoadTravel()
	local T = S.Travel()
	local r = T and T.Reach(inst, points)
	if not r then return nil end
	return { got = r.got, pending = {}, Step = function(stop) return r.Step(clock(stop)) end }
end
