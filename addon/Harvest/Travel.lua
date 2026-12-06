-- The player's travel, for our own navigation's measurements (Model.lua's Travel: flew, jump,
-- ride; player/research/own-navigation-plan-2026-12-05.md): where the player is, sampled every
-- SAMPLE seconds, with their own speed and whether they are on a taxi; the spells of theirs that
-- succeed (UNIT_SPELLCAST_SUCCEEDED) and the loading screens, for what a jump followed; the node of
-- the flight map open (Taxis.lua's H.flightNode, kept NODE_KEPT seconds after the map closed: a
-- flight taken later says no node, never a wrong one), for where a flight was taken. A stretch
-- carried ends at every loading screen, reload and logout (PLAYER_LEAVING_WORLD, which the game sends
-- before PLAYER_LOGOUT, when Journal.lua closes the session's chunk: unmeasured here).
--   speed  the player's speeds (GetUnitSpeed: run, swim, two decimals) and what decides them
--          (mounted, a ghost, the shapeshift form), written when any changes, out of a fight (the
--          game hides them in one)
--   bound  where the player stood as the Hearthstone was bound (HEARTHSTONE_BOUND), the binder and
--          the place's area IDs: the client holds no landing (spell 8690's target is the home bind,
--          TARGET_DEST_HOME), so whether the Hearthstone lands there or at a place of the inn's own
--          is the jump record after spell 8690
-- A ride's rows are times before the record, whose time is the server's in whole seconds: a
-- transport's phase from one sighting is known to a second.
-- Counted: "ride.carried" samples carried, "ride.unexplained" samples moving faster than the
-- player's own speed explains: many more of the second than the first say GetUnitSpeed does not
-- read 0 on a boat, and rides need another sign.
local H = Harvest
local M = H.Model

local SAMPLE = 0.25 -- seconds between samples
local NODE_KEPT = 5 -- seconds a closed flight map's node is still the one a take-off was at

local travel = M.Travel(H.Write)

local last = {} -- the speed record's values last written
local function speeds(run, swim)
	if InCombatLockdown() or not run then return end
	local mounted, ghost = H.Read("speed.mounted", IsMounted()), H.Read("speed.ghost", UnitIsGhost("player"))
	local form = H.Read("speed.form", GetShapeshiftFormID())
	run, swim = math.floor(run * 100 + 0.5) / 100, swim and math.floor(swim * 100 + 0.5) / 100
	if last.run == run and last.swim == swim and last.mounted == mounted and last.ghost == ghost and last.form == form then return end
	last = { kind = "speed", run = run, swim = swim, mounted = mounted, ghost = ghost, form = form }
	H.Write(last)
end

local function sample()
	local now = GetTime()
	local wx, wy = UnitPosition("player")
	local speed, run, _, swim = GetUnitSpeed("player")
	speed, run, swim = H.Read("travel.speed", speed), H.Read("travel.run", run), H.Read("travel.swim", swim)
	local map, x, y = H.Place()
	local _, _, _, _, _, _, _, inst = GetInstanceInfo()
	local taxi = H.Read("travel.taxi", UnitOnTaxi("player"))
	local shut = H.flightShut
	local node = (not shut or now - shut <= NODE_KEPT) and H.flightNode or nil
	local p = { t = now, inst = H.Read("travel.inst", inst), wx = H.Read("travel.wx", wx), wy = H.Read("travel.wy", wy),
		map = map, x = x, y = y, speed = speed, taxi = taxi, node = node }
	local carried, unexplained = M.TravelSample(travel, p)
	if carried then H.Count("ride.carried") end
	if unexplained then H.Count("ride.unexplained") end
	if taxi == false then speeds(run, swim) end
end

local wait = 0
local frame = CreateFrame("Frame")
frame:SetScript("OnUpdate", function(self, elapsed)
	wait = wait + elapsed
	if wait < SAMPLE or not H.model then return end
	wait = 0
	local ok, err = pcall(sample)
	if not ok then
		-- once, not four times a second
		self:SetScript("OnUpdate", nil)
		error(err, 0)
	end
end)

H.Events({
	UNIT_SPELLCAST_SUCCEEDED = function(_, _, spell)
		spell = H.Read("travel.spell", spell)
		if spell then M.TravelSpell(travel, GetTime(), spell) end
	end,
	PLAYER_LEAVING_WORLD = function()
		M.TravelEnd(travel, GetTime())
		M.TravelLoading(travel, GetTime(), true)
	end,
	LOADING_SCREEN_ENABLED = function() M.TravelLoading(travel, GetTime(), true) end,
	LOADING_SCREEN_DISABLED = function() M.TravelLoading(travel, GetTime(), false) end,
	HEARTHSTONE_BOUND = function()
		local src, id = H.Parse(H.Read("bound.guid", UnitGUID("npc")))
		local map, x, y = H.Place()
		H.Write({ kind = "bound", src = src, id = id, map = map, x = x, y = y, area = H.Areas(map, x, y) })
	end,
}, { UNIT_SPELLCAST_SUCCEEDED = "player" })
