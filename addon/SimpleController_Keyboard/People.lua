-- The people the player can name: their own other characters (each one that has
-- logged in with this addon, kept in SimpleControllerKeyboardDB.alts), then, online
-- only, the group, whoever whispered or was whispered this session, Battle.net friends
-- in WoW, character friends and the guild (by name). The keyboard's Names shortcut offers them; WoW Companion's
-- whispers find a spoken name among them (SimpleControllerKeyboard.People).
--
-- Names here are first and last, and UnitName gives only the first, so a whisper
-- to "Aren" came back "no player named Aren". The unit popup joins name and
-- surname with CHARACTERNAME_SURNAME_SEPARATOR when regional unique names are on
-- (UnitPopupUtils.lua, GetFullPlayerName); so do we.
local _, KB = ...

local function visible(value)
	if not issecretvalue(value) then return value end
end

local function fullUnitName(unit)
	local name, surname = UnitName(unit)
	if issecretvalue(name) or issecretvalue(surname) or not name then return end
	if surname and surname ~= "" then
		local seps = Constants and Constants.CharacterNameSeparatorConsts
		if RegionalUniqueNamesEnabled and RegionalUniqueNamesEnabled() and seps then
			return name .. seps.CHARACTERNAME_SURNAME_SEPARATOR .. surname
		elseif seps then
			return name .. seps.CHARACTERNAME_REALMNAME_SEPARATOR .. surname
		end
	end
	return name
end

-- newest first; the sender the game gives is already the name /w takes
-- ("Taliyah Ghostwind"). Strangers are in no other list.
local talkedTo = {}
do
	local frame = CreateFrame("Frame")
	frame:RegisterEvent("CHAT_MSG_WHISPER")
	frame:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
	frame:SetScript("OnEvent", function(_, _, _, sender)
		-- secret in a fight inside an instance: not ours to read
		if issecretvalue(sender) or type(sender) ~= "string" or sender == "" then return end
		for i = #talkedTo, 1, -1 do
			if talkedTo[i] == sender then table.remove(talkedTo, i) end
		end
		table.insert(talkedTo, 1, sender)
		if #talkedTo > 20 then table.remove(talkedTo) end
	end)
end

local function first(name) return name:match("^[^%-%s]+") end

-- this character, by the name /w takes, remembered as one of the account's
local me
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
	me = fullUnitName("player")
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local alts = SimpleControllerKeyboardDB.alts or {}
	SimpleControllerKeyboardDB.alts = alts
	if me then alts[me] = GetNormalizedRealmName() end
end)

-- { name = what /w takes and chat shows, from = "group"..., also = other names they go by }
function KB.People()
	local list, seen = {}, {}
	local function add(name, from, ...)
		if issecretvalue(name) or not name or name == "" or seen[name] then return end
		seen[name] = true
		list[#list + 1] = { name = name, from = from, also = { ... } }
	end
	local alts = {}
	for name, realm in pairs(SimpleControllerKeyboardDB and SimpleControllerKeyboardDB.alts or {}) do
		if name ~= me then alts[#alts + 1] = realm == GetNormalizedRealmName() and name or name .. "-" .. realm end
	end
	table.sort(alts)
	for _, name in ipairs(alts) do add(name, "alt", first(name)) end
	local raid = visible(IsInRaid())
	for i = 1, (raid and GetNumGroupMembers() or GetNumSubgroupMembers()) or 0 do
		local unit = (raid and "raid" or "party") .. i
		local self = UnitIsUnit(unit, "player")
		if not issecretvalue(self) and not self and visible(UnitExists(unit)) and visible(UnitIsPlayer(unit)) then
			local name = fullUnitName(unit)
			if name then add(name, "group", first(name)) end
		end
	end
	for _, name in ipairs(talkedTo) do add(name, "whispers", first(name)) end
	-- a Battle.net whisper cannot go out from a macro: the character they are on, by name and realm
	for i = 1, BNGetNumFriends() or 0 do
		local info = visible(C_BattleNet.GetFriendAccountInfo(i))
		local game = info and visible(info.gameAccountInfo)
		local name, realm = game and visible(game.characterName), game and visible(game.realmName)
		if game and visible(game.isOnline) and name and name ~= "" and realm and realm ~= "" then
			local tag = visible(info.battleTag)
			local alias = tag and tag:match("^[^#]+")
			add(realm == GetNormalizedRealmName() and name or name .. "-" .. realm,
				(alias or "?") .. " (Battle.net)", alias, name)
		end
	end
	for i = 1, C_FriendList.GetNumFriends() or 0 do
		local info = visible(C_FriendList.GetFriendInfoByIndex(i))
		local name = info and visible(info.name)
		if name and visible(info.connected) then add(name, "friend", first(name)) end
	end
	if IsInGuild() then
		local guild = {}
		for i = 1, GetNumGuildMembers() or 0 do
			local name, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
			if visible(name) and visible(online) then guild[#guild + 1] = name end
		end
		table.sort(guild)
		for _, name in ipairs(guild) do add(name, "guild", first(name)) end
	end
	return list
end
