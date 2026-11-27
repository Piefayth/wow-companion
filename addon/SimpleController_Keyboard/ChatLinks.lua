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

local function keep(entry)
	local links = list()
	for i = #links, 1, -1 do
		if links[i].link == entry.link then table.remove(links, i) end
	end
	table.insert(links, 1, entry)
	while #links > KEEP do table.remove(links) end
end

-- each |H...|h[label]|h in the line, with its colour code and |r round it when present
local function heard(_, event, text, sender, _, channelName)
	if type(text) ~= "string" or issecretvalue(text) or issecretvalue(sender) or issecretvalue(channelName) then return end
	local where = event:gsub("CHAT_MSG_", ""):lower()
	if where == "channel" and type(channelName) == "string" and channelName ~= "" then where = channelName end
	for s, data, label, e in text:gmatch("()|H([^|]+)|h(%[.-%])|h()") do
		local colour = text:sub(s - 10, s - 1)
		local coloured = colour:match("^|c%x%x%x%x%x%x%x%x$") and text:sub(e, e + 1) == "|r"
		keep({
			link = coloured and colour .. text:sub(s, e + 1) or text:sub(s, e - 1),
			data = data, kind = data:match("^[^:]+"), label = label,
			from = tostring(sender or "?"), where = where, at = time(),
		})
	end
end

local events = CreateFrame("Frame")
for _, e in ipairs(EVENTS) do events:RegisterEvent(e) end
events:SetScript("OnEvent", heard)

-- newest first; `kind` ("item", "trade", "quest"...) keeps only that kind
function KB.ChatLinks(kind)
	local out = {}
	for _, entry in ipairs(list()) do
		if not kind or entry.kind == kind then out[#out + 1] = entry end
	end
	return out
end
