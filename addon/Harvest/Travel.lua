-- The player's travel, for our own navigation's measurements (Model.lua's Travel: flew, jump,
-- ride; player/research/own-navigation-plan-2026-12-05.md, M1, M3, M4, M5): where the player is,
-- sampled every SAMPLE seconds, with whether their own speed is 0 and whether they are on a taxi;
-- the spells of theirs that succeed (UNIT_SPELLCAST_SUCCEEDED) and the loading screens, for what
-- a jump followed; the node of the flight map open (TAXIMAP_OPENED, kept until NODE_KEPT seconds
-- after it closed), for where a flight was taken.
--   speed  the player's speeds (GetUnitSpeed: run, swim, two decimals) and what decides them
--          (mounted, a ghost, the shapeshift form), written when any changes in a session, out of a
--          fight (the game hides them in one)
--   bound  where the player stood as the Hearthstone was bound (HEARTHSTONE_BOUND), the binder and
--          the place's area IDs: whether the Hearthstone lands there or at a place of the inn's own
--          is a jump record after spell 8690 (the client holds no landing: the spell's target is
--          the home bind, Spell 8690's effect, TARGET_DEST_HOME)
-- A ride's rows are times before the record, whose time is the server's in whole seconds: a
-- transport's phase from one sighting is known to a second.
-- Measurement: "ride.carried" samples carried (moving while the player's own speed read 0) against
-- "ride.moving" (moving with a speed of their own), so the journal says whether GetUnitSpeed reads
-- 0 on a boat at all.
local H = Harvest
local M = H.Model

local SAMPLE = 0.25 -- seconds between samples
local NODE_KEPT = 5 -- seconds a closed flight map's node is still the one a take-off was at
local FLIGHT_NODE = Enum.FlightPathState.Current

local travel = M.Travel(H.Write)
local node, closedAt -- the open (or just closed) flight map's node

local function flightNode()
	local m = H.Continent("travel.map")
	for _, info in ipairs(m and C_TaxiMap.GetAllTaxiNodes(m) or {}) do
		if H.Read("travel.state", info.state) == FLIGHT_NODE then return H.Read("travel.node", info.nodeID) end
	end
end

local spoke -- the last speed record's line
local function speeds(mounted, ghost, run, swim)
	if InCombatLockdown() or not run then return end
	local rec = { kind = "speed", run = math.floor(run * 100 + 0.5) / 100, swim = swim and math.floor(swim * 100 + 0.5) / 100,
		mounted = mounted, ghost = ghost, form = H.Read("speed.form", GetShapeshiftFormID()) }
	local line = M.Line(rec, 0)
	if line == spoke then return end
	spoke = line
	H.Write(rec)
end

local function sample()
	local now = GetTime()
	if node and closedAt and now - closedAt > NODE_KEPT then node, closedAt = nil, nil end
	local wx, wy = UnitPosition("player")
	local current, run, _, swim = GetUnitSpeed("player")
	current, run, swim = H.Read("travel.speed", current), H.Read("travel.run", run), H.Read("travel.swim", swim)
	local map, x, y = H.Place()
	local _, _, _, _, _, _, _, inst = GetInstanceInfo()
	local taxi = H.Read("travel.taxi", UnitOnTaxi("player"))
	local p = { t = now, inst = H.Read("travel.inst", inst), wx = H.Read("travel.wx", wx), wy = H.Read("travel.wy", wy),
		map = map, x = x, y = y, still = current and current == 0, taxi = taxi, node = node }
	if M.TravelSample(travel, p) then
		H.Count("ride.carried")
	elseif current and current > 0 and not taxi then
		H.Count("ride.moving")
	end
	if not taxi then speeds(H.Read("speed.mounted", IsMounted()), H.Read("speed.ghost", UnitIsGhost("player")), run, swim) end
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
	LOADING_SCREEN_ENABLED = function() M.TravelLoading(travel, GetTime(), true) end,
	LOADING_SCREEN_DISABLED = function() M.TravelLoading(travel, GetTime(), false) end,
	TAXIMAP_OPENED = function()
		node, closedAt = flightNode(), nil
	end,
	TAXIMAP_CLOSED = function() closedAt = GetTime() end,
	HEARTHSTONE_BOUND = function()
		local src, id = H.Parse(H.Read("bound.guid", UnitGUID("npc")))
		local map, x, y = H.Place()
		H.Write({ kind = "bound", src = src, id = id, map = map, x = x, y = y, area = H.Areas(map, x, y) })
	end,
}, { UNIT_SPELLCAST_SUCCEEDED = "player" })
