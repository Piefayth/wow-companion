-- A creature's edges: each time its nameplate came ("in") or went ("out"), and each time the
-- game's interaction distances it is within changed while it had one ("near"), with where the
-- player stood. A plate comes and goes as the creature crosses the plate's reach
-- (nameplateMaxDistance, in the session header) and an interaction distance as it crosses that
-- distance, so for a creature standing still each edge is a circle round the player's spot that
-- its place lies on: edges from several sides fix it (tools/harvest.py `edges` measures how well
-- against the creatures whose spot a dialog fixed; Explore does not read them yet).
--
-- life names one creature's life within the UI session (a login or reload begins a new count): a
-- number this file gives each GUID as its plate first comes, never any part of the GUID; the
-- dialog line carries it too (Units.lua), so a dialog's spot pairs with the very creature's edges.
-- A plate goes for other reasons than reach, and what of them the game tells is written with the
-- "out": dead (UnitIsDead), near (within an interaction distance: no reach of a plate's), loading
-- (between a loading screen's start and its end, LOADING_SCREEN_ENABLED or PLAYER_LEAVING_WORLD to
-- LOADING_SCREEN_DISABLED; the addon loads inside one); a unit the game no longer names at its
-- plate's going is unread ("-", counted: edge.gone). ms is the client's clock (GetTime) in
-- milliseconds, to order edges inside a second. The distances are asked every
-- TOOLTIP_UPDATE_TIME (Blizzard's own range checks' interval, 0.2 s), out of a fight only (the game
-- refuses them in one; a fight forgets them, and the first ask after it writes nothing). A creature
-- a player controls has none (only UnitPlayerControlled's "no" makes one the world's, as Units.lua).
local H = Harvest

local lives, count = {}, 0 -- GUID -> life, this UI session
local plates = {}          -- unit token -> { guid, npc, life, near }
local loading = true

function H.Life(guid)
	return guid and lives[guid]
end

-- near and dead as read at the edge (nil: unread)
local function edge(what, p, near, dead)
	local map, x, y = H.Place()
	H.Write({ kind = "edge", edge = what, npc = p.npc, life = p.life, near = near, dead = dead, loading = loading,
		map = map, x = x, y = y, ms = math.floor(GetTime() * 1000 + 0.5) })
end

H.Events({
	NAME_PLATE_UNIT_ADDED = function(unit)
		local guid = H.Read("edge.guid", UnitGUID(unit))
		local kind, npc = H.Parse(guid)
		if kind ~= "npc" or H.Read("edge.controlled", UnitPlayerControlled(unit)) ~= false then
			plates[unit] = nil
			return
		end
		if not lives[guid] then
			count = count + 1
			lives[guid] = count
		end
		local p = { guid = guid, npc = npc, life = lives[guid], near = H.Near(unit, "edge.near") }
		plates[unit] = p
		edge("in", p, p.near, H.Read("edge.dead", UnitIsDead(unit)))
	end,
	NAME_PLATE_UNIT_REMOVED = function(unit)
		local p = plates[unit]
		if not p then return end
		plates[unit] = nil
		if H.Read("edge.guid", UnitGUID(unit)) ~= p.guid then
			H.Count("edge.gone")
			return edge("out", p)
		end
		edge("out", p, H.Near(unit, "edge.near"), H.Read("edge.dead", UnitIsDead(unit)))
	end,
})

-- the loading screens, whether or not the journal has begun (the addon loads inside one)
local screen = CreateFrame("Frame")
screen:RegisterEvent("PLAYER_LEAVING_WORLD")
screen:RegisterEvent("LOADING_SCREEN_ENABLED")
screen:RegisterEvent("LOADING_SCREEN_DISABLED")
screen:SetScript("OnEvent", function(_, event) loading = event ~= "LOADING_SCREEN_DISABLED" end)

local function look()
	for unit, p in pairs(plates) do
		local near = H.Near(unit, "edge.near")
		if near and p.near and near ~= p.near then edge("near", p, near, H.Read("edge.dead", UnitIsDead(unit))) end
		p.near = near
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
