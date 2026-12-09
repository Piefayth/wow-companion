-- What other addons tell the checklist, behind one small interface of our own: the only file
-- here that names another addon. All addons of ours: the items' names (WowCompanion_Items), the
-- journal (Harvest's schema, chunks, live records and character ID), walking maps
-- (WowCompanion_Travel's reader of them, Walk.lua, loaded here out of a fight; their bytes are its alone),
-- and other players' records (Compendium_EGLink, Compendium_DropTables). Where no walking maps are
-- installed (an instance map they do not cover, or no WowCompanion_Travel), the ground functions answer
-- nothing, and every cell is ground; a tile that cannot be told (a part that would not load) is ground too.
-- tools/test_checklist.py holds every other file of the addon to naming none.
--   S.HasGround(inst)  whether walking maps of instance map inst are installed (while
--                    WowCompanion_Travel is not yet loaded, whether it is)
--   S.Ground(inst, x, y, reach, ms)  the walking maps' tile holding world point x, y (x north,
--                    y west) of instance map inst, as Travel's T.GroundRead reads it (with reach, an S.Reach
--                    handle done): kinds, x0, y0 (the tile's least corner), cell size, C (cells a side),
--                    spread, floors; false for a tile with nothing; nil when it cannot tell; true while
--                    the read, ms milliseconds a call, is not done or the maps not yet loaded (ask again).
--                    A cell's byte is s:byte(I * C + J + 1), I cells along x, J along y. The last 4 reads
--                    are kept whole and 8 under way (the Compendium keeps what it reads itself, Checklist's
--                    C.Ground and C.Walk, so these only hand a read to a second caller; a city tile's floors
--                    are up to 1.5 MB, and 32 kept held 6 MB in the replay, 2026-12-05)
--   S.Reach(inst, points)  where walks get to on inst, for S.Ground: Travel's T.Reach (from the fixed
--                    places and the points, { x, y, z, ze }), its .got and .id, its .Step(ms) working ms
--                    milliseconds and saying whether it is done (nil: it cannot tell now)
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
--                    server's row, else the client's table; tools/items.py); nil for one it does not
--                    hold, or when that addon is not loaded
local S = {}
HarvestChecklist = HarvestChecklist or {}
HarvestChecklist.Sources = S

function S.RecordSchema() return Harvest.Model.Schema end
function S.HarvestChunks() return Harvest.Chunks() end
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
-- our own navigation's travel facts and walking maps (WowCompanion_Travel: its client tables' nodes'
-- names and dungeon entrances, WC.Travel.Data; the maps' reader) once loaded, else nil (S.LoadTravel)
function S.Travel()
	local T = WC and WC.Travel
	return type(T) == "table" and T or nil
end
-- whether WowCompanion_Travel is installed and not yet loaded (it is load on demand); a load that left no
-- WC.Travel (the addon disabled, or an error in it) says it cannot be had, for the session
local unloadable = false
function S.TravelWaits() return not unloadable and S.Travel() == nil and HarvestChecklist.Game.AddOnExists("WowCompanion_Travel") end
-- WowCompanion_Travel loaded, out of a fight (a load is one frame's work: the page's background reader
-- does it, never a draw); true when it was loaded now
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
function S.Trade() return WC and WC.Trade or nil end
function S.Loot() return WC and WC.LootData or nil end
function S.Companion() return WC and WC.Companion or nil end
function S.OnKeyboardClosed(fn)
	if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
		SimpleControllerKeyboard.OnClosed(fn)
	end
end

-- Travel's reads go on while more(): ms milliseconds from now, or as long as they take
local function clock(ms)
	if not ms then return nil end
	local stop = debugprofilestop() + ms
	return function() return debugprofilestop() <= stop end
end

-- The maps of inst: its table, true while they cannot be read yet (Travel or the map's addon loaded,
-- its map-wide part unpacked: each a call of its own, never in a fight), nil when none are installed
local function maps(inst)
	local T = S.Travel()
	if T then return T.WalkMaps(inst) end
	if not S.TravelWaits() then return nil end
	S.LoadTravel()
	return true
end
function S.HasGround(inst)
	local T = S.Travel()
	if T then return T.HasWalkMaps(inst) end
	return S.TravelWaits()
end

local done, doneOrder, working, workOrder = {}, {}, {}, {}
local KEEP, WORKING = 4, 8
-- the reads kept and under way (a memory probe through the strip walks them)
function S.Stores() return { done = done, working = working } end
local function remember(list, order, limit, id, v)
	list[id] = v
	order[#order + 1] = id
	while #order > limit do list[table.remove(order, 1)] = nil end
end

function S.Ground(inst, x, y, reach, ms)
	local d = maps(inst)
	if d == nil or d == true then return d end
	local T = S.Travel()
	local key, x0, y0 = T.TileAt(x, y)
	if not key then return false end
	local id = inst .. ":" .. key .. ":" .. (reach and reach.id or 0)
	local job = done[id]
	if not job then
		job = working[id]
		if not job then
			job = T.GroundRead(inst, key, reach)
			if type(job) ~= "table" then return job end
			remember(working, workOrder, WORKING, id, job)
		end
		local ok = job.Step(clock(ms))
		if ok == false then return true end
		working[id] = nil
		if ok == nil then return nil end
		remember(done, doneOrder, KEEP, id, job)
	end
	return job.kinds, x0, y0, T.CELL, T.CELLS, job.spread, job.floors
end

function S.Reach(inst, points)
	if maps(inst) == nil then return nil end
	local T = S.Travel()
	local r = T and T.Reach(inst, points)
	if not r then return nil end
	return setmetatable({ Step = function(ms) return r.Step(clock(ms)) end }, { __index = r })
end
