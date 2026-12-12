-- Freeze map, clock and plate state together. The journal reserves the line while
-- Height reads anchors. A service opening is its own observation even when its
-- inventory was already known or no map assignment is available.
local H = Harvest
local state = H.State("Path")
local PERIOD = 0.5
local MOVED = 5

local function record(rec)
	local waiting, why = H.Height(function(z, ze)
		state.fixing = nil
		if rec.kind == "at" then state.z, state.ze = z, ze end
		H.Fixed(rec, z, ze)
	end)
	if waiting then state.fixing = true end
	H.Count((rec.kind == "at" and "path" or rec.kind) .. "." .. (waiting and "free" or why))
	H.Write(rec, waiting)
end

function H.Interaction(what, unit, repair)
	local src, id = H.Parse(H.Read("interaction.guid", UnitGUID(unit)))
	if src == "npc" and H.Read("interaction.controlled", UnitPlayerControlled(unit)) ~= false then return end
	H.CancelHeight()
	local map, x, y = H.Place()
	local c, north, west = H.World()
	local rec = { kind="interaction", what=what, src=src, id=id, repair=repair, map=map, x=x, y=y,
		art=map and H.Read("interaction.art", C_Map.GetMapArtID(map)), inst=c, north=north, west=west,
		ms=math.floor(GetTime()*1000 + 0.5) }
	record(rec)
	return rec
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
	PLAYER_LEAVING_WORLD = function() state.map = nil end,
})

local function snapshot(m, x, y)
	state.sample = (state.sample or 0) + 1
	local taxi = H.Read("path.taxi", UnitOnTaxi("player"))
	local ghost = H.Read("path.ghost", UnitIsGhost("player"))
	local rec = { kind = "at", map = m, x = x, y = y, sample = state.sample, ms = math.floor(GetTime() * 1000 + 0.5),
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

local function look()
	if state.fixing then return end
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
	state.fixing = H.Height(function(z, ze)
		state.fixing = nil
		if not z or not ze or state.z and math.abs(z-state.z) <= ze + state.ze then return end
		local map,nx,ny = H.Place()
		if map ~= m or nx ~= x or ny ~= y then return end
		local rec = snapshot(m,x,y)
		state.z, state.ze = z, ze
		rec.z, rec.ze = z, ze
		H.Write(rec)
	end)
end

local wait = 0
H.Update("Path", function(_, elapsed)
	wait = wait + elapsed
	if wait < PERIOD or not H.model then return end
	wait = 0
	local ok, err = pcall(look)
	if ok then state.failed = nil return end
	H.Count("path.failed")
	if not state.failed then
		state.failed = true
		error(err, 0)
	end
end)
