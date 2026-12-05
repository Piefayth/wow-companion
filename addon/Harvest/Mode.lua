-- Harvest mode (the player's, 2026-12-03): one switch that turns on every nameplate setting a
-- walk needs for Harvest_Checklist to call a cell seen whole (its Grid.lua: friendly NPCs,
-- enemies, the minor ones, plates out of a fight, and the reach), and plates for creatures off
-- the screen (measured 2026-12-03, `harvest.py edges`: with them off, plates came and went with
-- the camera, 87% of goings within an interaction distance of the creature), and a second that draws those
-- plates at no alpha while the mode is on. The player's own values are kept (HarvestDB.modeKept)
-- and put back when the switch goes off, and at every logout: the game keeps these settings in
-- its own config, so an addon removed while they stood changed would leave them changed. At each
-- login the mode is set again, before the journal's header reads them. A change the player makes
-- to one of them while the mode is on is theirs: it is what the switch puts back, and the mode
-- leaves that setting alone until the switch is turned on anew.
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
local beam

-- the saved table, its kept values (name -> the player's) and the settings the player took back
local function db()
	local d = HarvestDB
	d.modeKept, d.modeLeft = d.modeKept or {}, d.modeLeft or {}
	return d
end

-- name to value; a refusal (a fight at logout) leaves it, the flag cleared either way
local function set(name, value)
	if C_CVar.GetCVar(name) == value then return end
	ours = true
	pcall(C_CVar.SetCVar, name, value)
	ours = false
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

-- The friendly soft-target beam (the player, 2026-12-04: yes to testing it, knowing a helpful spell
-- cast with no hard target may land on the friendly unit ahead): while the mode is on, every
-- friendly unit is soft-targeted (SoftTargetFriend 3) at the narrowest arc (0, "must be directly in
-- front") and the longest range (45, the cap: "limited to tab targeting range"), so each friendly
-- creature ahead is a sighting in a narrow cone round the facing (Soft.lua's soft line records it).
-- Only the friend settings: the enemy and interact ones, the player's aim, are never touched.
-- Blizzard holds these as temporary settings in gamepad mode (Blizzard_Gamepad's Core.lua,
-- C_CVar.SetTempCVar at each input-mode change), and a temporary value hides the saved one:
-- C_CVar.SetCVar changed the saved value and nothing the game used (measured 2026-12-04 through the
-- strip: the arc read 2 after setting it 0). So the beam is a temporary value too: never saved,
-- gone at a reload or logout with nothing to put back, the value it covered kept for this session
-- only and set back when the switch goes off; set again after every input-mode change, the frame
-- after Blizzard's own.
local BEAM = { SoftTargetFriend = "3", SoftTargetFriendArc = "0", SoftTargetFriendRange = "45" }
local covered = {} -- name -> the value the beam covers, this session
-- whether the setting reads the beam's value (a number reads back as "45.000000")
local function beaming(name)
	return tonumber(C_CVar.GetCVar(name)) == tonumber(BEAM[name])
end

beam = function()
	local on = db().mode
	for name, value in pairs(BEAM) do
		if on and not beaming(name) then
			if covered[name] == nil then covered[name] = C_CVar.GetCVar(name) end
			ours = true
			pcall(C_CVar.SetTempCVar, name, value)
			ours = false
		elseif not on and covered[name] ~= nil then
			ours = true
			pcall(C_CVar.SetTempCVar, name, covered[name])
			ours = false
			covered[name] = nil
		end
	end
end

-- Blizzard sets its temporary values at an input-mode change (and its gamepad setup at a load):
-- the frame after, a value it replaced is what the beam covers now, and the beam goes over it
local function rebeam()
	C_Timer.After(0, function()
		for name in pairs(BEAM) do
			if not beaming(name) then covered[name] = nil end
		end
		H.Calm(beam)()
	end)
end

-- every setting to what the switches say: the mode's values over the player's kept ones, and a
-- kept one the mode no longer wants put back and forgotten
local function apply()
	local d = db()
	local want = wanted()
	for name, value in pairs(d.modeKept) do
		if not want[name] then
			set(name, value)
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
	beam()
end
H.ModeApply = H.Calm(apply)

-- the player's own values back, the mode's kept to set again at the next login
local function restore()
	for name, value in pairs(db().modeKept) do set(name, value) end
end

H.Events({
	PLAYER_LOGIN = H.ModeApply,
	PLAYER_LOGOUT = restore,
	INPUT_DEVICE_INTERFACE_TRANSITION = rebeam,
	PLAYER_ENTERING_WORLD = rebeam,
	CVAR_UPDATE = function(name, value)
		local d = db()
		if ours or not d.mode or d.modeKept[name] == nil then return end
		d.modeKept[name], d.modeLeft[name] = value, true
	end,
})
