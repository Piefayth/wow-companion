-- At map changes and each move over five thousandths, freeze the player and open
-- plates together. Only the height waits. Journal.lua reserves the sample's place
-- before later records can cross it, even when their client clocks tie.
local H = Harvest
local state = H.State("Path")
local PERIOD = 0.5
local MOVED = 5

local function look()
	if state.fixing then return end
	local m, x, y = H.Place()
	if not m then return end
	if m == state.map and (not x or (state.x and (x - state.x) ^ 2 + (y - state.y) ^ 2 <= MOVED ^ 2)) then return end
	state.map, state.x, state.y = m, x, y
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
	local why
	state.fixing, why = H.Height(function(z, ze)
		state.fixing = nil
		H.Fixed(rec, z, ze)
	end)
	H.Count("path." .. (state.fixing and "free" or why))
	H.Write(rec, state.fixing)
end

local wait = 0
H.Update("Path", function(self, elapsed)
	wait = wait + elapsed
	if wait < PERIOD or not H.model then return end
	wait = 0
	local ok, err = pcall(look)
	if not ok then
		-- once, not twice a second
		self:SetScript("OnUpdate", nil)
		error(err, 0)
	end
end)
