-- UnitPosition gives x and y on Forever but always reports zero for z. M.Height
-- fits z from ranges to nearby flight masters (Anchors.lua). GetDistance reports
-- the pin tracked at frame start (build 71139, 2026-12-02), so read each pin
-- once on the next frame, alongside that frame's player position.
--
-- Start a fix outside combat with DungeonNav's locator idle (player approval
-- to borrow super-tracking, 2026-12-04). Restore the top selection last. A new
-- selection interrupts the fix and takes precedence. Pending restores survive
-- dev-load and wait out combat. The fix owns its journal line until completion,
-- and a waiting request holds that reservation until transient blocks clear.
local H = Harvest
local M = H.Model

local COUNT = 4 -- anchors a fix reads: the nearest
local PIN = Enum.SuperTrackingMapPinType.TaxiNode
local TRACK = Enum.SuperTrackingType
-- the kinds a give-back can set again; one on top that it cannot (a corpse) is never borrowed from
local KEPT = { [TRACK.Quest] = true, [TRACK.UserWaypoint] = true, [TRACK.Content] = true, [TRACK.Vignette] = true,
	[TRACK.MapPin] = true }
local KINDS = {} -- Enum.SuperTrackingType's names by value
for name, value in pairs(TRACK) do KINDS[value] = name end

local state = H.State("Height")
if state.job then H.CancelHeight() end
local frame = H.Frame("Height")
frame:Hide()

local function timed(fn, ...)
	local t = debugprofilestop()
	fn(...)
	H.Count("height.set_us", math.floor((debugprofilestop() - t) * 1000 + 0.5))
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
	if last and (not last.isSet() or C_SuperTrack.GetHighestPrioritySuperTrackingType() ~= state.top) then timed(last.set) end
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

local function track(job, id)
	job.pin = id
	timed(C_SuperTrack.SetSuperTrackedMapPin, PIN, id)
	job.set = GetTime()
end

local function giveBack(j)
	local kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	local current = remember(j.pin)
	-- A newer selection supersedes the original for that kind only.
	local kept = j.kept
	for _, e in ipairs(current.entries) do
		local found
		for i, old in ipairs(kept.entries) do
			if old.kind == e.kind then kept.entries[i], found = e, true end
		end
		if not found then kept.entries[#kept.entries+1] = e end
	end
	if not ours(j.pin) and current.top then kept.top = current.top end
	if kind == PIN and pin == j.pin then timed(C_SuperTrack.ClearSuperTrackedMapPin) end
	kind, pin = C_SuperTrack.GetSuperTrackedMapPin()
	return not (kind == PIN and pin == j.pin) and restore(kept)
end

local function retry()
	if not state.pending then return true end
	if InCombatLockdown() then return false end
	local ok, restored = pcall(giveBack, state.pending)
	if not ok or not restored then
		H.Count("height.restore_fail")
		return false
	end
	state.pending = nil
	return true
end

local function blocked()
	if GameTooltip and GameTooltip:IsShown() then return "tooltip" end
	if DungeonNavLocator and DungeonNavLocator.IsRunning and DungeonNavLocator.IsRunning() then return "dungeonnav" end
end

local function finish(reason)
	local j = state.job
	if not j then return end
	state.job = nil
	if j.kept then state.pending = j end
	frame:Hide()
	local z, ze
	if j.kept and reason ~= "PLAYER_REGEN_DISABLED" and retry() and not reason then
		local ok
		ok, z, ze = pcall(M.Height, j.readings)
		if not ok then z, ze = nil, nil H.Count("height.failed") end
	end
	H.Count(z and "height" or "height.none")
	local sample = {c=j.inst, x=j.x, y=j.y, map=j.map, time=j.time, z=z, ze=ze, reason=reason}
	if z then H.HeightSample = sample end
	j.done(z, ze, sample, j)
end

function H.CancelHeight()
	finish("interrupted")
end
function H.HeightBusy() return state.job ~= nil end
H.Hook("close", "Height", H.CancelHeight)

local function step()
	local job = state.job
	if not job or (job.kept and GetTime() == job.set) then return end
	if InCombatLockdown() then return finish("interrupted") end
	local inst,x,y = H.World()
	if inst ~= job.inst or ((job.stationary or job.rec) and (x ~= job.x or y ~= job.y))
		or H.Read("height.falling", IsFalling()) ~= false
		or H.Read("height.map", C_Map.GetBestMapForUnit("player")) ~= job.map then return finish("moved") end
	if not job.kept then
		if blocked() then return end
		local top = C_SuperTrack.GetHighestPrioritySuperTrackingType()
		if top and not KEPT[top] then return finish("interrupted") end
		job.kept = remember()
		track(job, job.anchors[1].id)
		return
	end
	local a = job.anchors[job.n]
	if not ours(a.id) then return finish("interrupted") end
	job.x, job.y = x, y
	local d = H.Read("height.d", C_Navigation.GetDistance())
	if d and d > 0 then
		job.readings[#job.readings + 1] = { x = x, y = y, ax = a.x, ay = a.y, az = a.z, d = d }
	end
	if job.n == #job.anchors then return finish() end
	job.n = job.n + 1
	track(job, job.anchors[job.n].id)
end

frame:SetScript("OnUpdate", function()
	local ok, err = pcall(step)
	if not ok then
		finish("error")
		error(err, 0)
	end
end)
frame:UnregisterAllEvents()
for _, event in ipairs({"PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT", "PLAYER_REGEN_DISABLED", "PLAYER_LEAVING_WORLD", "LOADING_SCREEN_ENABLED"}) do
	frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event)
	H.HeightSample = nil
	if event == "PLAYER_REGEN_ENABLED" then retry() else finish(event) end
end)

function H.Height(done, rec, stationary, wait)
	if state.job then return false, "busy" end
	if rec and (not H.Recording() or not H.Started()) then return false, "inactive" end
	if InCombatLockdown() then return false, "fight" end
	if not retry() then return false, "restore" end
	local why = blocked()
	if why and not wait then return false, why end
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
	local job = { inst=inst, x=x, y=y, map=H.Read("height.map", C_Map.GetBestMapForUnit("player")), time=GetTime(),
		anchors=near, n=1, readings={}, stationary=stationary, rec=rec~=nil, done=done }
	if rec and not H.Write(rec, job) then return false, "busy" end
	state.job = job
	if why then
		frame:Show()
		return true, why
	end
	job.kept = remember()
	if pcall(track, job, near[1].id) then frame:Show() else finish("error") end
	return true
end
