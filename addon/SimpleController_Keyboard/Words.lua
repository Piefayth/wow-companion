-- Words for the keyboard's suggestions, two over the keys for the word being written,
-- on L1 and R1: every word seen in chat is counted, the
-- player's own five times over, kept through reloads in SimpleControllerKeyboardDB.words.
-- Nothing ships: the list is how this player and the people round them talk. Names of
-- who is online now (People.lua) come first.
local _, KB = ...

local KEEP, MINE = 3000, 5
local EVENTS = { "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID",
	"CHAT_MSG_RAID_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_WHISPER",
	"CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM", "CHAT_MSG_CHANNEL" }

local size
local function words()
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local db = SimpleControllerKeyboardDB
	db.words = db.words or {}
	if not size then
		size = 0
		for _ in pairs(db.words) do size = size + 1 end
	end
	return db.words
end

-- past KEEP words, every count halves and the ones left at nothing go
local function count(word, by)
	local all = words()
	if not all[word] then size = size + 1 end
	all[word] = (all[word] or 0) + by
	if size <= KEEP then return end
	size = 0
	for w, n in pairs(all) do
		n = math.floor(n / 2)
		all[w] = n > 0 and n or nil
		if n > 0 then size = size + 1 end
	end
end

local events = CreateFrame("Frame")
for _, e in ipairs(EVENTS) do events:RegisterEvent(e) end
events:SetScript("OnEvent", function(_, event, text, ...)
	if type(text) ~= "string" or issecretvalue(text) then return end
	local mine = event:find("_INFORM$")
	if not mine then
		local guid = select(11, ...)
		mine = type(guid) == "string" and not issecretvalue(guid) and guid == UnitGUID("player")
	end
	text = text:gsub("|H.-|h.-|h", " "):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
	for word in text:lower():gmatch("[%a][%a']+[%a]") do count(word, mine and MINE or 1) end
end)

-- up to `n` endings for `typed` (the word being written), best first: names, then
-- words by count; a word typed with a capital is offered with one
function KB.Complete(typed, n)
	local out, seen, low = {}, {}, typed:lower()
	if #low < 1 then return out end
	local function offer(word)
		if #out < n and not seen[word:lower()] and #word > #typed then
			seen[word:lower()] = true
			out[#out + 1] = word
		end
	end
	for _, p in ipairs(KB.People()) do
		for part in p.name:gmatch("[^%s%-]+") do
			if part:lower():sub(1, #low) == low then offer(p.name) break end
		end
	end
	local hits = {}
	for word, c in pairs(words()) do
		if word:sub(1, #low) == low then hits[#hits + 1] = { word, c } end
	end
	table.sort(hits, function(a, b) return a[2] > b[2] end)
	local capital = typed:find("^%u")
	for _, h in ipairs(hits) do offer(capital and (h[1]:gsub("^%l", string.upper)) or h[1]) end
	return out
end
