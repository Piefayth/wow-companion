-- Harvest mode (the player's, 2026-12-03): one switch that turns on every nameplate setting a
-- walk needs for Harvest_Checklist to call a cell seen whole (its Grid.lua: friendly NPCs,
-- enemies, the minor ones, plates out of a fight, and the reach), and plates for creatures off
-- the screen (measured 2026-12-03, `wow-companion harvest edges`: with them off, plates came and went with
-- the camera, 87% of goings within an interaction distance of the creature), and a second that draws those
-- plates at no alpha while the mode is on. The player's own values are kept (HarvestDB.modeKept)
-- and put back when the switch goes off, and at every logout: the game keeps these settings in
-- its own config, so an addon removed while they stood changed would leave them changed. At each
-- login the mode is set again, before the journal's header reads them. A change the player makes
-- to one of them while the mode is on is theirs: it is what the switch puts back, and the mode
-- leaves that setting alone until the switch is turned on anew. It never touches a targeting
-- setting (a friendly soft-target beam it once set cast the player's helpful spells on strangers,
-- 2026-12-05); python -I tools/guard.py tools/test_harvest_mode.py holds both.
--
-- Measured 2026-12-03 through the strip, out of a fight: C_CVar.SetCVar sets each of these from
-- addon code (read back, CVAR_UPDATE fired at once, inside the call); with the four alphas at 0
-- the plates stayed (40 of 40, effective alpha 0, shown) and NAME_PLATE_UNIT_ADDED and _REMOVED
-- still fired. In a fight the settings wait for its end (H.Calm).
local H = Harvest

-- the nameplateMaxDistance the checklist's "walked" was measured under (Harvest_Checklist's Grid.lua, G.SETTING)
local REACH = 45
local ON = { nameplateShowFriendlyNpcs = "1", nameplateShowEnemies = "1", nameplateShowEnemyMinus = "1",
	nameplateShowAll = "1", nameplateShowOffscreen = "1" }
local HIDDEN = { nameplateMinAlpha = "0", nameplateMaxAlpha = "0", nameplateSelectedAlpha = "0",
	nameplateOccludedAlphaMult = "0" }

local ours -- true while this file sets one: its CVAR_UPDATE is not the player's

-- the saved table, its kept values (name -> the player's) and the settings the player took back
local function db()
	local d = HarvestDB
	d.modeKept, d.modeLeft = d.modeKept or {}, d.modeLeft or {}
	return d
end

-- A failed restoration keeps its original value for the next attempt.
local function set(name, value)
	if C_CVar.GetCVar(name) == value then return true end
	ours = true
	pcall(C_CVar.SetCVar, name, value)
	ours = false
	local actual = C_CVar.GetCVar(name)
	return actual == value or tonumber(value) ~= nil and tonumber(actual) == tonumber(value)
end

-- what the mode wants now: name -> value
local function wanted()
	local d, out = db(), {}
	if not d.mode then return out end
	for name, value in pairs(ON) do out[name] = value end
	if (tonumber(C_CVar.GetCVar("nameplateMaxDistance")) or 0) < REACH or d.modeKept.nameplateMaxDistance then
		out.nameplateMaxDistance = tostring(REACH)
	end
	if d.modeHidden then
		for name, value in pairs(HIDDEN) do out[name] = value end
	end
	return out
end

-- every setting to what the switches say: the mode's values over the player's kept ones, and a
-- kept one the mode no longer wants put back and forgotten
local function apply()
	local d = db()
	local want = wanted()
	for name, value in pairs(d.modeKept) do
		if not want[name] and set(name, value) then
			d.modeKept[name] = nil
		end
	end
	for name, value in pairs(want) do
		if not d.modeLeft[name] then
			if d.modeKept[name] == nil then d.modeKept[name] = C_CVar.GetCVar(name) end
			set(name, value)
		end
	end
	if not d.mode then d.modeLeft = {} end
end
H.ModeApply = H.Calm(apply)

-- the player's own values back, the mode's kept to set again at the next login
local function restore()
	for name, value in pairs(db().modeKept) do set(name, value) end
end

H.Events("Mode", {
	PLAYER_LOGIN = H.ModeApply,
	PLAYER_LOGOUT = restore,
	CVAR_UPDATE = function(name, value)
		local d = db()
		if ours or not d.mode or d.modeKept[name] == nil then return end
		d.modeKept[name], d.modeLeft[name] = value, true
	end,
})
