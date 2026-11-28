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

local function fullUnitName(unit)
	local name, surname = UnitName(unit)
	if not name then return nil end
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
		if type(sender) ~= "string" or issecretvalue(sender) or sender == "" then return end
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
	alts[me] = GetNormalizedRealmName()
end)

-- { name = what /w takes and chat shows, from = "group"..., also = other names they go by }
function KB.People()
	local list, seen = {}, {}
	local function add(name, from, ...)
		if not name or name == "" or seen[name] then return end
		seen[name] = true
		list[#list + 1] = { name = name, from = from, also = { ... } }
	end
	local alts = {}
	for name, realm in pairs(SimpleControllerKeyboardDB and SimpleControllerKeyboardDB.alts or {}) do
		if name ~= me then alts[#alts + 1] = realm == GetNormalizedRealmName() and name or name .. "-" .. realm end
	end
	table.sort(alts)
	for _, name in ipairs(alts) do add(name, "alt", first(name)) end
	local raid = IsInRaid()
	for i = 1, (raid and GetNumGroupMembers() or GetNumSubgroupMembers()) or 0 do
		local unit = (raid and "raid" or "party") .. i
		if UnitExists(unit) and UnitIsPlayer(unit) and not UnitIsUnit(unit, "player") then
			add(fullUnitName(unit), "group", (UnitName(unit)))
		end
	end
	for _, name in ipairs(talkedTo) do add(name, "whispers", first(name)) end
	-- a Battle.net whisper cannot go out from a macro: the character they are on, by name and realm
	for i = 1, BNGetNumFriends() or 0 do
		local info = C_BattleNet.GetFriendAccountInfo(i)
		local game = info and info.gameAccountInfo
		if game and game.isOnline and game.characterName and game.characterName ~= ""
			and game.realmName and game.realmName ~= "" then
			local name = game.characterName
			if game.realmName ~= GetNormalizedRealmName() then name = name .. "-" .. game.realmName end
			add(name, (info.battleTag and info.battleTag:match("^[^#]+") or "?") .. " (Battle.net)",
				info.battleTag and info.battleTag:match("^[^#]+"), game.characterName)
		end
	end
	for i = 1, C_FriendList.GetNumFriends() or 0 do
		local info = C_FriendList.GetFriendInfoByIndex(i)
		if info and info.connected and info.name then add(info.name, "friend", first(info.name)) end
	end
	if IsInGuild() then
		local guild = {}
		for i = 1, GetNumGuildMembers() or 0 do
			local name, _, _, _, _, _, _, _, online = GetGuildRosterInfo(i)
			if name and online then guild[#guild + 1] = name end
		end
		table.sort(guild)
		for _, name in ipairs(guild) do add(name, "guild", first(name)) end
	end
	return list
end
