-- The keyboard's Phrases and Recent shortcuts: a few common lines, and every line the
-- player sent (no links in it), newest first, kept through reloads in
-- SimpleControllerKeyboardDB.recent.
local _, KB = ...

local KEEP = 40
local PHRASES = { "thanks!", "ty", "np", "hi", "gg", "omw", "brb", "one sec", "inv please", "lol" }
local EVENTS = { "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER_INFORM",
	"CHAT_MSG_BN_WHISPER_INFORM", "CHAT_MSG_CHANNEL" }

local function recent()
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local db = SimpleControllerKeyboardDB
	db.phrases = nil -- the old counted list, which mixed the two
	db.recent = db.recent or {}
	return db.recent
end

local function said(text)
	local lines = recent()
	for i = #lines, 1, -1 do
		if lines[i] == text then table.remove(lines, i) end
	end
	table.insert(lines, 1, text)
	while #lines > KEEP do table.remove(lines) end
end

local events = CreateFrame("Frame")
for _, e in ipairs(EVENTS) do events:RegisterEvent(e) end
events:SetScript("OnEvent", function(_, event, text, ...)
	if type(text) ~= "string" or issecretvalue(text) or text == "" or text:find("|H") then return end
	local mine = event:find("_INFORM$")
	if not mine then
		local guid = select(11, ...)
		mine = type(guid) == "string" and not issecretvalue(guid) and guid == UnitGUID("player")
	end
	if mine then said(text) end
end)

function KB.Phrases() return PHRASES end
function KB.Recent() return recent() end
