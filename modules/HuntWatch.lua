-- Temporary hunt list (the player, 2026-11-18): NPCs that are not rares, fed to
-- Polestar's rare alert when a nameplate, the target or the mouseover shows
-- one. Polestar alerts only for units the client calls rare (or its Codex
-- knows), so each is passed as a rare elite. Remove the module when the hunt
-- is over.
local M = WC.Module('HuntWatch', { combat = 'wait' })

local HUNT = {
	[270094] = true, -- Stormheart (Thundering Hearts), Thousand Needles
	[5600] = true, -- Khan Dez'hepah (Khan Dez'hepah), Desolace
}

local function look(unit, source)
	local R = Polestar and Polestar.Rares
	if not (R and R.Sighting) then return end
	local ok, guid = pcall(UnitGUID, unit)
	if not ok or type(guid) ~= 'string' or (issecretvalue and issecretvalue(guid)) then return end
	local kind, _, _, _, _, id = strsplit('-', guid)
	id = tonumber(id)
	if kind ~= 'Creature' or not HUNT[id] then return end
	local level = UnitLevel(unit)
	pcall(R.Sighting, {
		source = source, kind = 'rare', id = id, guid = guid,
		name = UnitName(unit), classification = 'rareelite',
		level = type(level) == 'number' and level or nil,
		dead = UnitIsDead(unit) and true or false,
	})
end

function M:Enable()
	self:Event('NAME_PLATE_UNIT_ADDED', function(_, unit) look(unit, 'nameplate') end)
	self:Event('PLAYER_TARGET_CHANGED', function() look('target', 'target') end)
	self:Event('UPDATE_MOUSEOVER_UNIT', function() look('mouseover', 'mouseover') end)
end
