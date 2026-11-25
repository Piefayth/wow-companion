-- What each trainer teaches, read from the game as the player opens one
-- (2026-11-25: recipe sources must come from the game, not guesses). Every
-- service the window lists under its current filters, with its skill need, kept
-- per NPC in WowCompanionAgentDB.trainers across reloads. Only reads.
local M = WC.Module('TrainerLog', { combat = 'wait' })

local WATCH = { ['Nightscape Cloak'] = true, ['Nightscape Pants'] = true }

local function npcID()
	local guid = UnitGUID('npc')
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit('-', guid)
	if kind == 'Creature' then return tonumber(id) end
end

local function record()
	local id = npcID()
	if not id then return end
	local list, found = {}, {}
	for i = 1, GetNumTrainerServices() do
		local name, kind = GetTrainerServiceInfo(i)
		if name and kind ~= 'header' then
			local skill, rank = GetTrainerServiceSkillReq(i)
			list[#list + 1] = { name = name, kind = kind, skill = skill, rank = rank }
			if WATCH[name] then found[#found + 1] = ('%s (%s %s, %s)'):format(name, tostring(skill), tostring(rank), kind) end
		end
	end
	WowCompanionAgentDB.trainers = WowCompanionAgentDB.trainers or {}
	WowCompanionAgentDB.trainers[id] = {
		name = UnitName('npc'), at = time(), services = list,
		filters = { available = GetTrainerServiceTypeFilter('available'), unavailable = GetTrainerServiceTypeFilter('unavailable'),
			used = GetTrainerServiceTypeFilter('used') },
	}
	local hidden = not GetTrainerServiceTypeFilter('unavailable') and ' (its Unavailable filter is off, so recipes you cannot learn yet are hidden)' or ''
	WC.Say(('%s lists %d recipes%s. %s'):format(UnitName('npc') or '?', #list, hidden,
		#found > 0 and ('Teaches: ' .. table.concat(found, '; ')) or 'No Nightscape Cloak or Pants.'))
end

function M:Enable()
	M:Event('TRAINER_SHOW', function() C_Timer.After(0.3, function() pcall(record) end) end)
end
