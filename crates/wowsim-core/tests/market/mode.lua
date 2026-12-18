saved = { SoftTargetFriend = "0", SoftTargetFriendArc = "2", SoftTargetFriendRange = "45.000000",
	SoftTargetEnemy = "1", SoftTargetEnemyArc = "1", SoftTargetInteractArc = "1", nameplateMaxDistance = "60" }
temp = {}
C_CVar = {
	GetCVar = function(n) local v = temp[n] or saved[n] or "0" return v end,
	SetCVar = function(n, v) saved[n] = tostring(v) end,
	SetTempCVar = function(n, v) temp[n] = tostring(v) end,
	RemoveTempCVar = function(n) temp[n] = nil end,
}
-- Blizzard_Gamepad's Core.lua at entering gamepad mode
function blizzardGamepad()
	temp.SoftTargetFriend, temp.SoftTargetFriendArc = "0", "2"
	temp.SoftTargetEnemy, temp.SoftTargetEnemyArc, temp.SoftTargetInteractArc = "1", "1", "1"
end
fight = false
function InCombatLockdown() return fight end
later = {}
C_Timer = { After = function(_, fn) later[#later + 1] = fn end }
function frames() local due = later later = {} for _, fn in ipairs(due) do fn() end end
HarvestDB = {}
handlers = {}
Harvest = { model = true,
	Calm = function(fn) return function() if not fight then fn() end end end,
	Events = function(_, h) for k, fn in pairs(h) do handlers[k] = fn end end }
function fire(e, ...) handlers[e](...) end
function get(n) return C_CVar.GetCVar(n) end
blizzardGamepad()
