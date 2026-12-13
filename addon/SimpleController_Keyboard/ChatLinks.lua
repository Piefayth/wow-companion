-- Links seen in chat (any kind: items, quests, professions, spells...), kept through
-- reloads in SimpleControllerKeyboardDB.chatLinks, newest first, each once: the
-- keyboard's Chat key offers them, and other addons read them through
-- SimpleControllerKeyboard.Links(kind) (WoW Companion's agent: its item viewer and
-- profession links). Chat history itself is wiped at every reload.
--
-- In a fight inside an instance, chat arrives as secret values (12.0's rules): an addon
-- may not read them, so those lines and their links are not caught.
local _, KB = ...

local KEEP = 40
local EVENTS = { "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER",
	"CHAT_MSG_BN_WHISPER", "CHAT_MSG_CHANNEL" }

local function list()
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	SimpleControllerKeyboardDB.chatLinks = SimpleControllerKeyboardDB.chatLinks or {}
	return SimpleControllerKeyboardDB.chatLinks
end

local listeners = {}
local function keep(entry)
	local links = list()
	for i = #links, 1, -1 do
		if links[i].link == entry.link then table.remove(links, i) end
	end
	table.insert(links, 1, entry)
	while #links > KEEP do table.remove(links) end
	local changed = listeners[entry.kind]
	if changed then changed() end
end

-- each whole link in the line: its colour (|cffRRGGBB, or |cnIQ4: by quality name), |H...|h[label]|h and |r
local function heard(_, event, text, sender, _, channelName)
	if type(text) ~= "string" or issecretvalue(text) or issecretvalue(sender) or issecretvalue(channelName) then return end
	local where = event:gsub("CHAT_MSG_", ""):lower()
	if where == "channel" and type(channelName) == "string" and channelName ~= "" then where = channelName end
	for link, data, label in text:gmatch("(|c[^|]+|H([^|]+)|h(%[.-%])|h|r)") do
		keep({
			link = link, data = data, kind = data:match("^[^:]+"), label = label,
			from = tostring(sender or "?"), where = where, at = time(),
		})
	end
end

local events = CreateFrame("Frame")
for _, e in ipairs(EVENTS) do events:RegisterEvent(e) end
events:SetScript("OnEvent", heard)

-- newest first; `kind` ("item", "trade", "quest"...) keeps only that kind
function KB.ChatLinks(kind,changed)
	if kind and changed then listeners[kind] = changed end
	local out = {}
	for _, entry in ipairs(list()) do
		if not kind or entry.kind == kind then out[#out + 1] = entry end
	end
	return out
end
