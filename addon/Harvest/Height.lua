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
-- The slot is borrowed (the player's yes, 2026-12-04: DungeonNav borrows it the same way): out of
-- a fight, a fix keeps what the player tracks (quest, waypoint, content, vignette, a map pin not
-- ours), tracks its pins for COUNT + 1 frames, then clears its pin and sets again whatever of the
-- player's is no longer set, the kind that was on top last so that it is on top again. Anything
-- the player sets during a fix ends it at once, and is set again after the rest, so it stays on
-- top. The give-back is read back: a kind of the player's not set again, or another on top, is
-- counted (height.restore_fail). A failed give-back blocks new borrowing until
-- the player restores their tracking. Interruptions invalidate the whole fix.
-- The cost of the game's own work on each change (its quest tracker redraws) is summed in
-- height.set_us, microseconds.
--   H.Height(done) starts a fix. done(z, ze, sample) receives height in yards and its
--                   standard error, both nil when none was taken. false and why when none can start
--                   now: "busy" (a fix is in flight), "fight", "dungeonnav", "tracked.<kind>" (what is on top is a kind a
--                   give-back cannot set again, Enum.SuperTrackingType's name: Corpse), "unplaced" (the game gives no position: an
--                   instance), "anchorless" or "restore". H.HeightSample is the last
--                   completed measurement at its own world position and frame.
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

local pendingRestore
local job -- the fix under way: { inst, anchors = { { id, x, y, z } }, n (the one tracked), set (the frame's
          -- time it was tracked), same (the distance read inside the call, when it changed), readings,
          -- kept (the player's tracking), done }
local frame = H.Frame("Height")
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

local function giveBack(j)
	local id = j.anchors[j.n].id
	-- what the player set meanwhile: set again after the rest, so it stays on top
	local theirs = not ours(id) and remember(id) or nil
	if theirs then H.Count("height.theirs") end
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	if kind == PIN and pin == id then timed(C_SuperTrack.ClearSuperTrackedMapPin) end
	local fine = restore(j.kept)
	if theirs then fine = restore(theirs) and fine end
	if not fine then
		H.Count("height.restore_fail")
		pendingRestore = theirs or j.kept
	end
end

local function finish(reason)
	local j = job
	job = nil
	frame:Hide()
	local ok, err = pcall(giveBack, j)
	if not ok then pendingRestore = j.kept end
	if pendingRestore then reason = "restore" end
	local z, ze
	if not reason then z, ze = M.Height(j.readings) end
	H.Count(z and "height" or "height.none")
	local sample = {c=j.inst, x=j.x, y=j.y, map=j.map, time=j.time, z=z, ze=ze, reason=reason}
	if z then H.HeightSample = sample end
	j.done(z, ze, sample)
	if not ok then error(err, 0) end
end

-- An interaction has a fixed start frame. End any older request first so its
-- journal reservation is released before the service line is reserved.
function H.CancelHeight()
	if job then finish("interrupted") end
end

local function step()
	-- the frame that tracked it answers for the one before: a pin is read from the next frame on
	if GetTime() == job.set then return end
	local a = job.anchors[job.n]
	if InCombatLockdown() or not ours(a.id) then return finish("interrupted") end
	local inst,x,y = H.World()
	if inst ~= job.inst or x ~= job.x or y ~= job.y or H.Read("height.falling", IsFalling()) ~= false
		or H.Read("height.map", C_Map.GetBestMapForUnit("player")) ~= job.map then return finish("moved") end
	local d = distance()
	if d and d > 0 then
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
		if job then pcall(finish, "error") end
		error(err, 0)
	end
end)
frame:UnregisterAllEvents()
for _, event in ipairs({"PLAYER_LOGOUT", "PLAYER_REGEN_DISABLED", "PLAYER_LEAVING_WORLD", "LOADING_SCREEN_ENABLED"}) do
	frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event)
	H.HeightSample = nil
	if job then finish(event) end
end)

function H.Height(done)
	if pendingRestore then
		for _, e in ipairs(pendingRestore.entries) do
			if not e.isSet() then return false, "restore" end
		end
		if pendingRestore.top ~= C_SuperTrack.GetHighestPrioritySuperTrackingType() then return false, "restore" end
		pendingRestore = nil
	end
	if job then return false, "busy" end
	if InCombatLockdown() then return false, "fight" end
	if GameTooltip and GameTooltip:IsShown() then return false, "tooltip" end
	if DungeonNavLocator and DungeonNavLocator.IsRunning and DungeonNavLocator.IsRunning() then return false, "dungeonnav" end
	local top = C_SuperTrack.GetHighestPrioritySuperTrackingType()
	if top and not KEPT[top] then return false, "tracked." .. tostring(KINDS[top] or top) end
	local inst,x,y = H.World()
	if not (inst and x and y) then return false, "unplaced" end
	if H.Read("height.falling", IsFalling()) ~= false then return false, "falling" end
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
	job = { inst=inst, x=x, y=y, map=H.Read("height.map", C_Map.GetBestMapForUnit("player")), time=GetTime(),
		anchors=near, n=1, readings={}, done=done, kept=remember() }
	local ok, err = pcall(track, near[1].id)
	if not ok then
		job.done = function() end
		finish("error")
		error(err, 0)
	end
	frame:Show()
	return true
end
