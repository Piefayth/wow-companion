-- Freeze map, clock and plate state together. The journal reserves the line while
-- Height reads anchors. A service opening is its own observation even when its
-- inventory was already known or no map assignment is available. A transient
-- height block (e.g. a shown tooltip when clicking an NPC) retries once clear
-- while the player has not moved or fallen.
local H = Harvest
local state = H.State("Path")
local live = {}
H.Hook("reset", "Path", function() live.sample, state.map, state.retry = nil, nil, nil end)
H.Hook("close", "Path", function() state.retry = nil end)
local PERIOD = 0.5
local RETRY = 0.15
local MOVED = 5
local RETRYABLE = { tooltip = true, busy = true, dungeonnav = true, restore = true }

local function record(rec, stationary)
	local waiting, why = H.Height(H.Fixed, rec, stationary)
	H.Count((rec.kind == "at" and "path" or rec.kind) .. "." .. (waiting and "free" or why))
	if not waiting then
		if stationary then
			state.sample = state.sample - 1
		else
			H.Write(rec)
		end
	end
	return waiting, why
end

function H.Interaction(what, unit, repair)
	local src, id, guid = H.Source(unit, "interaction")
	if not src and guid ~= false then return end
	state.retry = nil
	H.CancelHeight()
	local map, x, y = H.Place()
	local c, north, west = H.World()
	local rec = { kind="interaction", what=what, src=src, id=id, repair=repair, map=map, x=x, y=y,
		art=map and H.Read("interaction.art", C_Map.GetMapArtID(map)), inst=c, north=north, west=west,
		ms=math.floor(GetTime()*1000 + 0.5) }
	local waiting, why = record(rec)
	if not waiting and RETRYABLE[why] and src and id and map and c and north and west then
		state.retry = { what=what, src=src, id=id, repair=repair, map=map, x=x, y=y,
			art=rec.art, inst=c, north=north, west=west }
	end
	return rec, guid
end

local services = {}
for name, id in pairs(Enum.PlayerInteractionType) do
	services[id] = name:sub(1,1):lower() .. name:sub(2)
end
H.Events("Path.services", {
	PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(kind)
		local what = services[H.Read("interaction.type", kind)]
		if what and what ~= "merchant" and what ~= "none" then
			H.Interaction(what, what == "questGiver" and "questnpc" or "npc")
		end
	end,
	PLAYER_LEAVING_WORLD = function() state.map, state.retry = nil, nil end,
})

local function snapshot(m, x, y)
	local sequence = H.Recording() and state or live
	sequence.sample = (sequence.sample or 0) + 1
	local taxi = H.Read("path.taxi", UnitOnTaxi("player"))
	local ghost = H.Read("path.ghost", UnitIsGhost("player"))
	local rec = { kind = "at", map = m, x = x, y = y, sample = sequence.sample, ms = math.floor(GetTime() * 1000 + 0.5),
		as = taxi and "taxi" or ghost and "ghost" or nil, mounted = H.Read("path.mounted", IsMounted()),
		area = H.Areas(m, x, y), art = H.Read("path.art", C_Map.GetMapArtID(m)) }
	H.PlateSettings(rec)
	rec.eligible = x ~= nil and rec.art ~= nil and taxi == false and ghost == false
		and rec.nameplateShowAll == "1" and rec.nameplateShowEnemies == "1" and rec.nameplateShowFriendlyNpcs == "1"
		and rec.nameplateShowEnemyMinus == "1" and rec.nameplateShowOffscreen == "1" and tonumber(rec.nameplateMaxDistance) == 45
	H.Snapshot(rec)
	state.map, state.x, state.y = m, x, y
	return rec
end

local function retryInteraction()
	local r = state.retry
	if not r then return false end
	if not H.Started() or not H.Recording() then state.retry = nil return false end
	local c, north, west = H.World()
	local map = H.Read("place.map", C_Map.GetBestMapForUnit("player"))
	if c ~= r.inst or north ~= r.north or west ~= r.west or map ~= r.map
		or H.Read("height.falling", IsFalling()) ~= false then
		state.retry = nil
		return false
	end
	if H.HeightBusy() then return false end
	local rec = { kind="interaction", what=r.what, src=r.src, id=r.id, repair=r.repair,
		map=r.map, x=r.x, y=r.y, art=r.art, inst=r.inst, north=r.north, west=r.west,
		ms=math.floor(GetTime()*1000 + 0.5) }
	local waiting, why = H.Height(H.Fixed, rec, true)
	if waiting then
		H.Count("interaction.retry")
		state.retry = nil
		return true
	end
	if not RETRYABLE[why] then state.retry = nil end
	return false
end

local function look()
	if not H.Started() or H.HeightBusy() then return end
	local m, x, y = H.Place()
	if not m then return end
	if m ~= state.map or x and (not state.x or (x-state.x)^2 + (y-state.y)^2 > MOVED^2) then
		state.z, state.ze = nil, nil
		record(snapshot(m,x,y))
		return
	end
	-- A lift can move while both map coordinates and walking speed stand still.
	-- Check at the same sampling cadence. Only disjoint error intervals add a line.
	if not x or H.Read("path.speed", GetUnitSpeed("player")) ~= 0 then return end
	-- A stationary check must not continually displace the player's own tracker.
	if H.Read("path.tracking", C_SuperTrack.GetHighestPrioritySuperTrackingType()) then return end
	if H.Recording() then record(snapshot(m,x,y), true) end
end

local wait, retryWait = 0, 0
local function run(fn)
	local ok, err = pcall(fn)
	if ok then state.failed = nil return true end
	H.Count("path.failed")
	if not state.failed then
		state.failed = true
		error(err, 0)
	end
end
H.Update("Path", function(_, elapsed)
	if not H.Ready() then return end
	if state.retry then
		retryWait = retryWait + elapsed
		if retryWait >= RETRY then
			retryWait = 0
			if not run(retryInteraction) then
				state.retry = nil
				return
			end
		end
	else
		retryWait = 0
	end
	wait = wait + elapsed
	if wait < PERIOD then return end
	wait = 0
	run(look)
end)
