-- The player's route (2026-11-23): the leveling guide to 44, then Razorfen Downs'
-- quests, then, once those are turned in, Krol'dok Stronghold's. Each pickup guide
-- is built by Polestar when its turn comes. Remove the module when the route ends.
local M = WC.Module('DungeonRoute', { combat = 'wait' })
local db = WC.Settings('DungeonRoute', { stage = 1 })

local RFD = { 6626, 97196, 3341 }

local function open(key, name, nextStage)
	WC.AfterCombat(function()
		if db.stage == nextStage then return end
		local ok, guide, why = pcall(Polestar.Dungeons.PickUp, key)
		if ok and guide then
			db.stage = nextStage
			WC.Say('Route: ' .. name .. ' quests are next.')
		else
			WC.Say('Route: could not open ' .. name .. ' (' .. tostring(ok and why or guide) .. ').')
		end
	end)
end

local function rfdFinished()
	local turnedIn = false
	for _, id in ipairs(RFD) do
		if C_QuestLog.GetLogIndexForQuestID(id) then return false end
		turnedIn = turnedIn or C_QuestLog.IsQuestFlaggedCompleted(id)
	end
	return turnedIn
end

local function check(level)
	if db.stage == 1 and (level or UnitLevel('player')) >= 44 then
		open('razorfen-downs', 'Razorfen Downs', 2)
	elseif db.stage == 2 and rfdFinished() then
		open('kroldok-stronghold', "Krol'dok Stronghold", 3)
	end
end

function M:Enable()
	self:Event('PLAYER_LEVEL_UP', function(_, level) check(level) end)
	self:Event('QUEST_TURNED_IN', function() C_Timer.After(1, function() check() end) end)
	C_Timer.After(2, function() check() end)
end
