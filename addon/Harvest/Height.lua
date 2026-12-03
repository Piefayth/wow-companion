-- The player's height, which UnitPosition does not give on Forever (its z is always 0). The game
-- gives the 3D distance to what is super-tracked (C_Navigation.GetDistance), so a fix tracks the
-- flight masters' map pins nearest the player (Anchors.lua), one a frame, and solves the height
-- from those distances and the player's x, y (Model.lua's M.Height). Measured 2026-12-02 (build
-- 71139): the distance is the one for the pin tracked when the frame began, never one switched
-- to within it (so one reading a frame, and nothing at all from a pin set and cleared in one
-- frame); each answers in the next frame, exact to about 0.01 yd (a standing fix's misses).
--
-- It takes the super-track only while the player tracks nothing (no quest, waypoint, pin,
-- vignette, content or corpse) and out of a fight, and gives it back empty: a fix holds a
-- pin of ours for COUNT + 1 frames, and a fight, or anything the player tracks meanwhile, ends
-- it at once. Blizzard's arrow stays hidden through it (SuperTrackedFrame turns transparent for
-- 0.2 s at every change of what is tracked).
--   H.Height(done)  starts a fix; done(z, ze) once it is over, z the height in yards and ze its
--                   standard error, both nil when none was taken. false and why when none can start
--                   now: "fight", "tracked.<what>" (the kind on top of what the player tracks, by
--                   Enum.SuperTrackingType's name: Quest, UserWaypoint, MapPin, Corpse...), "unplaced"
--                   (the game gives no position: an instance), "anchorless" (no flight master on
--                   that map), "broken" (a fix failed with an error this session).
local H = Harvest
local M = H.Model

local COUNT = 4 -- anchors a fix reads: the nearest
local PIN = Enum.SuperTrackingMapPinType.TaxiNode
local MAP_PIN = Enum.SuperTrackingType.MapPin
local KINDS = {} -- Enum.SuperTrackingType's names by value
for name, value in pairs(Enum.SuperTrackingType) do KINDS[value] = name end

local broken -- a fix failed with an error: none is tried again this session
local job -- the fix under way: { inst, anchors = { { id, x, y, z } }, n (the one tracked), set (the frame's
          -- time it was tracked), readings, done }
local frame = CreateFrame("Frame")
frame:Hide()

-- the map pin tracked is this anchor's and nothing else is tracked
local function alone(id)
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	return kind == PIN and pin == id and C_SuperTrack.GetHighestPrioritySuperTrackingType() == MAP_PIN
		and (C_SuperTrack.GetSuperTrackedQuestID() or 0) == 0 and not C_SuperTrack.IsSuperTrackingUserWaypoint() and not C_SuperTrack.GetSuperTrackedVignette()
		and C_SuperTrack.GetSuperTrackedContent() == nil
end

local function finish()
	local j = job
	job = nil
	frame:Hide()
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	if kind == PIN and pin == j.anchors[j.n].id then C_SuperTrack.ClearSuperTrackedMapPin() end
	local z, ze = M.Height(j.readings)
	H.Count(z and "height" or "height.none")
	j.done(z, ze)
end

local function step()
	-- the frame that tracked it answers for the one before: a pin is read from the next frame on
	if GetTime() == job.set then return end
	local a = job.anchors[job.n]
	if InCombatLockdown() or not alone(a.id) then return finish() end
	local x, y, _, inst = UnitPosition("player")
	x, y = H.Read("height.x", x), H.Read("height.y", y)
	local d = H.Read("height.d", C_Navigation.GetDistance())
	if x and y and inst == job.inst and d and d > 0 then
		job.readings[#job.readings + 1] = { x = x, y = y, ax = a.x, ay = a.y, az = a.z, d = d }
	end
	job.n = job.n + 1
	local next = job.anchors[job.n]
	if not next then
		job.n = job.n - 1
		return finish()
	end
	C_SuperTrack.SetSuperTrackedMapPin(PIN, next.id)
	job.set = GetTime()
end

frame:SetScript("OnUpdate", function()
	local ok, err = pcall(step)
	if not ok then
		broken = true
		if job then pcall(finish) end
		error(err, 0)
	end
end)
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function()
	if job then finish() end
end)

function H.Height(done)
	if broken or job then return false, "broken" end
	if InCombatLockdown() then return false, "fight" end
	if C_SuperTrack.IsSuperTrackingAnything() then
		local top = C_SuperTrack.GetHighestPrioritySuperTrackingType()
		return false, "tracked." .. tostring(top and KINDS[top] or top)
	end
	local x, y, _, inst = UnitPosition("player")
	x, y = H.Read("height.x", x), H.Read("height.y", y)
	if not (x and y) then return false, "unplaced" end
	local list = H.Anchors[inst]
	if not list then return false, "anchorless" end
	local near = {}
	for i = 1, #list, 4 do
		near[#near + 1] = { id = list[i], x = list[i + 1], y = list[i + 2], z = list[i + 3],
			h = (list[i + 1] - x) ^ 2 + (list[i + 2] - y) ^ 2 }
	end
	if #near < 2 then return false, "anchorless" end
	table.sort(near, function(a, b) return a.h < b.h end)
	for i = COUNT + 1, #near do near[i] = nil end
	job = { inst = inst, anchors = near, n = 1, readings = {}, done = done, set = GetTime() }
	C_SuperTrack.SetSuperTrackedMapPin(PIN, near[1].id)
	frame:Show()
	return true
end
