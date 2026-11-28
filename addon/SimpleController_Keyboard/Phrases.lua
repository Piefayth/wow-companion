-- Lines the player says again and again, for the keyboard's Phrases shortcut: every line
-- they send (no links in it) is counted, the most said first, kept through reloads in
-- SimpleControllerKeyboardDB.phrases. A few common ones start the list, at no uses,
-- so the player's own pass them as soon as said.
local _, KB = ...

local KEEP = 40
local START = { "thanks!", "ty", "np", "hi", "gg", "omw", "brb", "one sec", "inv please", "lol" }
local EVENTS = { "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER_INFORM",
	"CHAT_MSG_BN_WHISPER_INFORM", "CHAT_MSG_CHANNEL" }

local function list()
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local db = SimpleControllerKeyboardDB
	if not db.phrases then
		db.phrases = {}
		for _, text in ipairs(START) do db.phrases[#db.phrases + 1] = { text = text, uses = 0 } end
	end
	return db.phrases
end

-- most said first, newest first among equals
local function said(text)
	local phrases = list()
	local entry
	for i = #phrases, 1, -1 do
		if phrases[i].text == text then entry = table.remove(phrases, i) end
	end
	entry = entry or { text = text, uses = 0 }
	entry.uses, entry.at = entry.uses + 1, time()
	local at = #phrases + 1
	for i, other in ipairs(phrases) do
		if other.uses <= entry.uses then at = i break end
	end
	table.insert(phrases, at, entry)
	while #phrases > KEEP do table.remove(phrases) end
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

function KB.Phrases()
	local out = {}
	for i, entry in ipairs(list()) do out[i] = entry.text end
	return out
end
