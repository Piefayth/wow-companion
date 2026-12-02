-- Harvest: a journal of what play shows about the game (kills, corpses, loot, the
-- creatures seen, the ground walked, what vendors sell, trainers teach and quest
-- hand-ins give), as IDs and numbers only, kept in HarvestDB for
-- a reader on the PC (docs/research/data-harvest/plan.md). It reads events and windows
-- the player opened; it clicks, sends, opens and changes nothing, and shows nothing.
--
-- No names, no text, no chat; no character, realm, account or guild. A GUID is read
-- for its kind and ID only (H.Parse), and the journal never holds one.
--
-- This file: the table the other files share (Harvest), the one boundary every read
-- of the game goes through (H.Read), and what several of them read.
Harvest = {}
local H = Harvest

H.VERSION = 1

-- Counted through the chunk and written as its last line: every read site's reads
-- ("site") and how many of them the game hid ("site!"), and the measurements.
H.counts = {}
function H.Count(key)
	H.counts[key] = (H.counts[key] or 0) + 1
end

-- A value read from the game: nil when it gave none or hid it. A hidden value is
-- unknown, never 0, and whoever needed it leaves out what it was for.
local secret = issecretvalue or function() return false end
function H.Read(site, v)
	H.Count(site)
	if v == nil then return nil end
	if secret(v) then
		H.Count(site .. "!")
		return nil
	end
	return v
end

-- "Creature-0-server-instance-zone-npcID-spawn": its kind and ID, nothing else.
-- Only creatures, vehicles, world objects and items; nil for anything else.
function H.Parse(guid)
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Item" then
		id = H.Read("item.id", C_Item.GetItemIDByGUID(guid))
		if id then return "item", id end
		return nil
	end
	id = tonumber(id)
	if not id then return nil end
	if kind == "Creature" or kind == "Vehicle" then return "npc", id end
	if kind == "GameObject" then return "object", id end
	return nil
end

-- Where the player stands: uiMapID, and x and y in thousandths of the map (nil
-- where the game gives no position: indoors of an instance).
function H.Place()
	local map = H.Read("place.map", C_Map.GetBestMapForUnit("player"))
	if not map then return nil end
	local pos = C_Map.GetPlayerMapPosition(map, "player")
	if not pos then return map end
	local x, y = H.Read("place.x", pos.x), H.Read("place.y", pos.y)
	if not x or not y then return map end
	return map, math.floor(x * 1000 + 0.5), math.floor(y * 1000 + 0.5)
end

-- how many are in the player's group, 0 alone
function H.Group() return GetNumGroupMembers() end

-- fn(skill line, rank, spells, spellbook offset) for each profession
local function professions(fn, ...)
	for i = 1, select("#", ...) do
		local index = select(i, ...)
		if index then
			local _, _, rank, _, count, offset, line = GetProfessionInfo(index)
			if line then fn(line, rank, count, offset) end
		end
	end
end
function H.Professions(fn) professions(fn, GetProfessions()) end

-- The Legacy talent that changes what gathering gives, from the client's own tables
-- (TraitNode, build 71139): Bountiful Harvest, node 110291 of the Professions tree,
-- Scarce materials from skinning, herbs and ore. Its rank in effect, nil when the
-- game does not say.
local HARVEST_NODE = 110291
function H.HarvestRank()
	local tree = Constants.LegacyConsts and Constants.LegacyConsts.LEGACY_TREE_PROFESSIONS_ID
	local config = tree and H.Read("harvest.config", C_Traits.GetConfigIDByTreeID(tree))
	local info = config and C_Traits.GetNodeInfo(config, HARVEST_NODE)
	return info and H.Read("harvest.rank", info.activeRank)
end

-- A unit token for this GUID now, if the game has one.
local TOKENS = { "target", "mouseover", "softenemy", "softinteract" }
for i = 1, 40 do TOKENS[#TOKENS + 1] = "nameplate" .. i end
function H.UnitOf(guid)
	for _, unit in ipairs(TOKENS) do
		if H.Read("token", UnitGUID(unit)) == guid then return unit end
	end
end

-- A file's events: handlers[event](...), once the saved journal is loaded (H.model);
-- units[event] names the one unit an event is wanted for.
function H.Events(handlers, units)
	local frame = CreateFrame("Frame")
	for event in pairs(handlers) do
		if units and units[event] then frame:RegisterUnitEvent(event, units[event]) else frame:RegisterEvent(event) end
	end
	frame:SetScript("OnEvent", function(_, event, ...)
		if H.model then handlers[event](...) end
	end)
	return frame
end
