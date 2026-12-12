-- The soft target's changes (schema 23): a "soft" line each time the game's soft enemy, friend
-- or interact target becomes another unit or none, with the way the player faced then
-- (GetPlayerFacing, radians; none in an instance) and the arc and range the game soft-targets
-- within (the SoftTarget<Kind>Arc and Range settings, read, never set: arc 0 directly in front,
-- 1 a yaw arc in front, 2 anywhere in range). A creature or object soft-targeted stood in front of
-- the player within that range, so with the facing a soft line is a direction, where a plate's
-- coming is only a distance (its screen place is a restricted region's: unreadable,
-- docs/history.md). The arc's angle is not the game's to tell: player/research/soft-cone-calibration.md
-- measures it against creatures and objects with known spots (python -I tools/guard.py tools/soft_cone.py). A line with no source is the soft
-- target going to none (the last one left the arc or range, or the player turned). Only a
-- creature no player controls and a world object are written, as Units.lua's sightings.
local H = Harvest

local KINDS = { enemy = "softenemy", friend = "softfriend", interact = "softinteract" }
local CVAR = { enemy = "Enemy", friend = "Friend", interact = "Interact" }

local function changed(kind)
	local unit = KINDS[kind]
	local guid = H.Read("soft.guid", UnitGUID(unit))
	local src, id = H.Parse(guid)
	if guid and not src then return end -- another player, a pet: not the world's
	if src == "npc" and H.Read("soft.controlled", UnitPlayerControlled(unit)) ~= false then return end
	if src == "item" then return end
	local map, x, y = H.Place()
	local facing = H.Read("soft.facing", GetPlayerFacing())
	local combat, target, threat
	if src == "npc" then combat, target, threat = H.Disturbed(unit, "soft") end
	H.Write({ kind = "soft", soft = kind, src = src, id = id, life = src == "npc" and H.Life(guid) or nil,
		map = map, x = x, y = y, facing = facing and math.floor(facing * 1000 + 0.5) / 1000,
		arc = tonumber(GetCVar("SoftTarget" .. CVAR[kind] .. "Arc")), reach = tonumber(GetCVar("SoftTarget" .. CVAR[kind] .. "Range")),
		near = src == "npc" and H.Near(unit, "soft.near") or nil, combat = combat, target = target, threat = threat })
end

H.Events("Soft", {
	PLAYER_SOFT_ENEMY_CHANGED = function() changed("enemy") end,
	PLAYER_SOFT_FRIEND_CHANGED = function() changed("friend") end,
	PLAYER_SOFT_INTERACT_CHANGED = function() changed("interact") end,
})
