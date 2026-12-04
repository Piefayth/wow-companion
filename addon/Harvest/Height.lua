-- The player's height, which UnitPosition does not give on Forever (its z is always 0). The game
-- gives the 3D distance to what is super-tracked (C_Navigation.GetDistance), so a fix tracks the
-- flight masters' map pins nearest the player (Anchors.lua), one a frame, and solves the height
-- from those distances and the player's x, y (Model.lua's M.Height). Measured 2026-12-02 (build
-- 71139): the distance is the one for the pin tracked when the frame began, never one switched
-- to within it (so one reading a frame, and nothing at all from a pin set and cleared in one
-- frame); each answers in the next frame, exact to about 0.01 yd (a standing fix's misses).
-- DungeonNav's locator reads a switch the game answers within the call itself; a fix here counts
-- whether that happens (height.same: the distance changed inside the call; .agree or .differ: it
-- matched the next frame's reading to 0.05 yd or not), and reads only the next frame's.
--
-- A fix is taken only where the ground does not already say the height (H.GroundHeight): on
-- ground whose walking map (Polestar's, read when it is installed: Polestar_NavEngine.SurfacesAt,
-- the surfaces of the 4.17 yd cell under a point, each with its height) holds one walkable
-- surface there, not water, the player stands on it, so its height is the player's, recorded as
-- the ground's (the at line's zby "ground", no ze: the walking map's own accuracy, unmeasured)
-- and no fix is taken. Blizzard's arrow goes transparent for 0.2 s at every change of what is
-- tracked (Blizzard_QuestNavigation's SuperTrackedFrame, SUPER_TRACKING_CHANGED), so every fix
-- blinks it; on single-level ground none is needed. A fix is taken where the cell holds several
-- surfaces (stacked ground: which one is the player's, only a fix tells), water, no walking map
-- (Polestar absent, or a place outside its maps), a cell not yet decoded (the read queues it, never
-- decodes), or the player is not on ground (swimming, flying, a taxi). Counted: height.ground
-- (none needed), height.borrow.<why> ("stacked", "water", "nomap", "pending", "air").
--
-- The slot is borrowed (the player's yes, 2026-12-04: DungeonNav borrows it the same way): out of
-- a fight, a fix keeps what the player tracks (quest, waypoint, content, vignette, a map pin not
-- ours), tracks its pins for COUNT + 1 frames, then clears its pin and sets again whatever of the
-- player's is no longer set, the kind that was on top last so that it is on top again. Anything
-- the player sets during a fix ends it at once, and is set again after the rest, so it stays on
-- top. The give-back is read back: a kind of the player's not set again, or another on top, is
-- counted (height.restore_fail) and no fix is tried again this session ("broken"). Blizzard's
-- arrow blinks once a fix (a fix comes with an "at" record of Path.lua where the ground does not
-- give the height, one per 0.5% of the map moved). Never while
-- DungeonNav's locator runs (it holds the slot in a dungeon; the game gives no position there).
-- The cost of the game's own work on each change (its quest tracker redraws) is summed in
-- height.set_us, microseconds.
--   H.GroundHeight()  the height of the ground the player stands on, from the walking map, or nil
--                   and why a fix is needed (above)
--   H.Height(done)  starts a fix; done(z, ze) once it is over, z the height in yards and ze its
--                   standard error, both nil when none was taken. false and why when none can start
--                   now: "fight", "dungeonnav", "tracked.<kind>" (what is on top is a kind a
--                   give-back cannot set again, Enum.SuperTrackingType's name: Corpse), "unplaced" (the game gives no position: an
--                   instance), "anchorless" (no flight master on that map), "broken" (a fix failed
--                   with an error, or a give-back failed, this session).
local H = Harvest
local M = H.Model

local COUNT = 4 -- anchors a fix reads: the nearest
local PIN = Enum.SuperTrackingMapPinType.TaxiNode
local TRACK = Enum.SuperTrackingType
local SAME = 0.05 -- yards: a same-frame reading that matches the next frame's
-- the kinds a give-back can set again; one on top that it cannot (a corpse) is never borrowed from
local KEPT = { [TRACK.Quest] = true, [TRACK.UserWaypoint] = true, [TRACK.Content] = true, [TRACK.Vignette] = true,
	[TRACK.MapPin] = true }
local KINDS = {} -- Enum.SuperTrackingType's names by value
for name, value in pairs(TRACK) do KINDS[value] = name end

local broken -- a fix failed with an error, or a give-back failed: none is tried again this session
local job -- the fix under way: { inst, anchors = { { id, x, y, z } }, n (the one tracked), set (the frame's
          -- time it was tracked), same (the distance read inside the call, when it changed), readings,
          -- kept (the player's tracking), done }
local frame = CreateFrame("Frame")
frame:Hide()

local function timed(fn, ...)
	local t = debugprofilestop()
	fn(...)
	H.counts["height.set_us"] = (H.counts["height.set_us"] or 0) + math.floor((debugprofilestop() - t) * 1000 + 0.5)
end

-- What the player tracks, but our pin: each kind that is set, how to tell it still is and how to
-- set it again, and the kind on top
local function remember(ourPin)
	local T = C_SuperTrack
	local state = { entries = {}, top = T.GetHighestPrioritySuperTrackingType() }
	local function keep(kind, isSet, set)
		state.entries[#state.entries + 1] = { kind = kind, isSet = isSet, set = set }
	end
	local quest = T.GetSuperTrackedQuestID()
	if quest and quest ~= 0 then
		keep(TRACK.Quest, function() return T.GetSuperTrackedQuestID() == quest end,
			function() T.SetSuperTrackedQuestID(quest) end)
	end
	if T.IsSuperTrackingUserWaypoint() then
		keep(TRACK.UserWaypoint, T.IsSuperTrackingUserWaypoint, function() T.SetSuperTrackedUserWaypoint(true) end)
	end
	local ctype, cid = T.GetSuperTrackedContent()
	if ctype ~= nil and cid ~= nil then
		keep(TRACK.Content, function()
			local t, i = T.GetSuperTrackedContent()
			return t == ctype and i == cid
		end, function() T.SetSuperTrackedContent(ctype, cid) end)
	end
	local vignette = T.GetSuperTrackedVignette()
	if vignette then
		keep(TRACK.Vignette, function() return T.GetSuperTrackedVignette() == vignette end,
			function() T.SetSuperTrackedVignette(vignette) end)
	end
	local kind, pin = T.GetSuperTrackedMapPin()
	if kind ~= nil and pin ~= nil and not (kind == PIN and pin == ourPin) then
		keep(TRACK.MapPin, function()
			local k, p = T.GetSuperTrackedMapPin()
			return k == kind and p == pin
		end, function() T.SetSuperTrackedMapPin(kind, pin) end)
	end
	return state
end

-- sets again what of state is no longer set, its top kind last; whether all of it is set after
local function restore(state)
	local last
	for _, e in ipairs(state.entries) do
		if e.kind == state.top then last = e
		elseif not e.isSet() then timed(e.set) end
	end
	if last and not last.isSet() then timed(last.set) end
	for _, e in ipairs(state.entries) do
		if not e.isSet() then return false end
	end
	return last == nil or C_SuperTrack.GetHighestPrioritySuperTrackingType() == state.top
end

-- the map pin on top is this anchor's
local function ours(id)
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	return kind == PIN and pin == id and C_SuperTrack.GetHighestPrioritySuperTrackingType() == TRACK.MapPin
end

local function distance()
	return H.Read("height.d", C_Navigation.GetDistance())
end

local function track(id)
	local before = distance()
	timed(C_SuperTrack.SetSuperTrackedMapPin, PIN, id)
	local after = distance()
	job.same = before and after and after > 0 and math.abs(after - before) > SAME and after or nil
	job.set = GetTime()
end

local function finish()
	local j = job
	job = nil
	frame:Hide()
	local id = j.anchors[j.n].id
	-- what the player set meanwhile: set again after the rest, so it stays on top
	local theirs = not ours(id) and remember(id) or nil
	if theirs then H.Count("height.theirs") end
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	if kind == PIN and pin == id then timed(C_SuperTrack.ClearSuperTrackedMapPin) end
	local fine = restore(j.kept)
	if theirs then fine = restore(theirs) end
	if not fine then
		H.Count("height.restore_fail")
		broken = true
	end
	local z, ze = M.Height(j.readings)
	H.Count(z and "height" or "height.none")
	j.done(z, ze)
end

local function step()
	-- the frame that tracked it answers for the one before: a pin is read from the next frame on
	if GetTime() == job.set then return end
	local a = job.anchors[job.n]
	if InCombatLockdown() or not ours(a.id) then return finish() end
	local x, y, _, inst = UnitPosition("player")
	x, y = H.Read("height.x", x), H.Read("height.y", y)
	local d = distance()
	if x and y and inst == job.inst and d and d > 0 then
		job.readings[#job.readings + 1] = { x = x, y = y, ax = a.x, ay = a.y, az = a.z, d = d }
		if job.same then
			H.Count("height.same")
			H.Count(math.abs(job.same - d) <= SAME and "height.same.agree" or "height.same.differ")
		end
	end
	job.n = job.n + 1
	local next = job.anchors[job.n]
	if not next then
		job.n = job.n - 1
		return finish()
	end
	track(next.id)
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
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:SetScript("OnEvent", function()
	if job then finish() end
end)

local surfaces = {} -- Polestar_NavEngine.SurfacesAt's out, reused (it allocates nothing)
function H.GroundHeight()
	if IsSwimming() or IsFlying() or UnitOnTaxi("player") then return nil, "air" end
	local E = Polestar_NavEngine
	if type(E) ~= "table" or type(E.SurfacesAt) ~= "function" then return nil, "nomap" end
	local x, y, _, inst = UnitPosition("player")
	x, y = H.Read("height.x", x), H.Read("height.y", y)
	if not (x and y and inst) then return nil, "nomap" end
	local ok, n = pcall(E.SurfacesAt, inst, x, y, surfaces)
	if not ok or n == 0 then return nil, "nomap" end
	if n == nil then return nil, "pending" end
	if n > 1 then return nil, "stacked" end
	if (surfaces[-1] or 0) % 2 == 1 then return nil, "water" end
	return surfaces[1]
end

function H.Height(done)
	if broken or job then return false, "broken" end
	if InCombatLockdown() then return false, "fight" end
	if DungeonNavLocator and DungeonNavLocator.IsRunning and DungeonNavLocator.IsRunning() then return false, "dungeonnav" end
	local top = C_SuperTrack.GetHighestPrioritySuperTrackingType()
	if top and not KEPT[top] then return false, "tracked." .. tostring(KINDS[top] or top) end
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
	job = { inst = inst, anchors = near, n = 1, readings = {}, done = done, kept = remember() }
	track(near[1].id)
	frame:Show()
	return true
end
