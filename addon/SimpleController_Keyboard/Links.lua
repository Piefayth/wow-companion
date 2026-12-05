-- What the keyboard's shortcuts offer (R2 or L2 held, then a d-pad or face button), in
-- two ways (the player, 2026-11-30):
--
-- Pages (PAGED): Channel, Commands, Emotes, Phrases, Professions. Eight to a page, one on
-- each face button and d-pad direction (SLOTS), L1 and R1 to turn; every open starts on
-- page 1 and nothing ever moves, so a hand learns them: what is out of reach now (Party
-- out of a group, an addon's command without the addon) stays in its place, dimmed.
-- Page 1 of each is set here, by hand ("fixed for now"), not by what is picked most.
--
-- Search: Names, Chat (links seen in chat, with who posted them), Items (worn, then the
-- bags), Quests, Recent (lines sent). A list over the keys, narrowed as the player types;
-- what is picked most comes first (counted in SimpleControllerKeyboardDB.picks; Recent:
-- newest first).
--
-- A link is text with escape codes; written into the chat box it is sent as a link
-- (measured 2026-11-27). A profession's link is built from the character, the
-- profession's spell and its skill line, as Blizzard's own reads
-- (trade:<guid>:<spell>:<line>): C_TradeSkillUI.GetTradeSkillListLink gives one only
-- with the profession's window open. Built, it opened the recipe list (2026-11-27).
--
-- An entry: put (what goes in the line), label (a page's short word), name (a search
-- row's), prefix (goes at the line's start), whole (makes the line whole: the pick
-- closes the keyboard, so the next cross is the chat's send: a phrase, a recent line, an
-- emote, a command taking nothing after it), off (dimmed on a page).
local _, KB = ...

-- a page's places, in the order its entries fill them: the face buttons' first, the right
-- hand's alone, so a page's first four are what a fight needs (the player, 2026-11-30);
-- then the d-pad's, for out of a fight
KB.SLOTS = { "PAD1", "PAD2", "PAD3", "PAD4", "PADDUP", "PADDLEFT", "PADDRIGHT", "PADDDOWN" }
KB.PAGE = #KB.SLOTS

local function items()
	local list, seen = {}, {}
	local function add(link, icon)
		if not link or seen[link] then return end
		seen[link] = true
		list[#list + 1] = { put = link, icon = icon }
	end
	for slot = 1, 19 do add(GetInventoryItemLink("player", slot), GetInventoryItemTexture("player", slot)) end
	for bag = 0, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info then add(info.hyperlink, info.iconFileID) end
		end
	end
	return list
end

local function quests()
	local list = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader and not info.isHidden then
			local link = GetQuestLink(info.questID)
			if link then list[#list + 1] = { put = link, name = info.title } end
		end
	end
	return list
end

local function professions()
	local list, guid = {}, UnitGUID("player")
	for _, index in pairs({ GetProfessions() }) do
		local name, icon, _, _, _, offset, line = GetProfessionInfo(index)
		local spell = C_SpellBook.GetSpellBookItemInfo(offset + 1, Enum.SpellBookSpellBank.Player)
		if spell and spell.spellID and line then
			list[#list + 1] = {
				put = ("|cffffd000|Htrade:%s:%d:%d|h[%s]|h|r"):format(guid, spell.spellID, line, name),
				label = name, icon = icon,
			}
		end
	end
	return list
end

local function chat()
	local list = {}
	for _, e in ipairs(KB.ChatLinks()) do
		list[#list + 1] = { put = e.link, name = ("%s  |cff9d9d9d%s|r"):format(e.label, (e.from:match("^[^%-]+") or e.from)),
			match = e.label .. " " .. e.from }
	end
	return list
end

local function names()
	local list = {}
	for _, p in ipairs(KB.People()) do
		list[#list + 1] = { put = p.name, name = ("%s  |cff9d9d9d%s|r"):format(p.name, p.from), match = p.name }
	end
	return list
end

local function recent()
	local list = {}
	for _, text in ipairs(KB.Recent()) do list[#list + 1] = { put = text, name = text, whole = true } end
	return list
end

local function phrases()
	local list = {}
	for _, text in ipairs(KB.Phrases()) do list[#list + 1] = { put = text, label = text, whole = true } end
	return list
end

-- where the line goes; a pick puts its command at the line's start, which the chat box
-- takes out as it switches (Keyboard.lua's edit). Page 1 the same eight always; then
-- the instance and the numbered channels past Trade, then whispers to whoever was
-- whispered with.
local function channels()
	local list = {}
	local function add(label, prefix, on) list[#list + 1] = { put = prefix, prefix = prefix, label = label, off = not on } end
	local function numbered(n, fallback)
		local id, name = GetChannelName(n)
		local on = id and id > 0 and name
		add(on and (name:gsub("%s*%-.*$", "")) or fallback, ("/%d "):format(n), on)
	end
	local reply = ChatFrameUtil and ChatFrameUtil.GetLastTellTarget and ChatFrameUtil.GetLastTellTarget()
	-- cross, circle, square, triangle (a fight's); up, left, right, down
	add("Party", "/p ", IsInGroup(LE_PARTY_CATEGORY_HOME))
	add("Raid", "/raid ", IsInRaid(LE_PARTY_CATEGORY_HOME))
	add("Instance", "/i ", IsInGroup(LE_PARTY_CATEGORY_INSTANCE))
	add("Say", "/s ", true)
	add("Guild", "/g ", IsInGuild())
	add("Reply", "/r ", reply)
	add("Yell", "/y ", true)
	numbered(2, "Trade")
	numbered(1, "General")
	for n = 3, 5 do numbered(n, "Channel " .. n) end
	for _, p in ipairs(KB.People()) do
		if p.from == "whispers" then add(p.name, "/w " .. p.name .. " ", true) end
	end
	return list
end

-- Commands worth having to hand: its line, its word on the page, and an addon's only
-- while that addon is loaded (its SlashCmdList key third). /target is the one secure
-- command here (the player asked, 2026-12-02). MEASURED 2026-12-02: the player's send
-- of it was blocked (TargetUnit, blamed on us, from ChatFrame1EditBox); why is not
-- known yet, though Blizzard's ParseText reads only the box's text. One taking nothing after it is whole; `arg` ones wait for the
-- rest. The first eight are page 1, face buttons first (fight things there).
local COMMANDS = {
	{ "/reload", "Reload" }, { "/target", "Target...", arg = true }, { "/roll", "Roll" }, { "/ls swap", "Layer swap", "LAYERSWAP" },
	{ "/who", "Who...", arg = true }, { "/invite", "Invite...", arg = true }, { "/afk", "Away" }, { "/readycheck", "Ready check" },

	{ "/played", "Played" },

	{ "/polestar next", "Step next", "POLESTAR" }, { "/polestar prev", "Step back", "POLESTAR" },
	{ "/polestar skip", "Step skip", "POLESTAR" }, { "/dnd", "Busy" },
	{ "/camp", "Log out" }, { "/wc log", "Companion" },
	{ "/polestar guides", "Guides", "POLESTAR" }, { "/way", "Waypoint...", "POLESTARWAY", arg = true },

	{ "/polestar questlog", "Quest log", "POLESTAR" }, { "/polestar alts", "Alts", "POLESTAR" },
	{ "/polestar report", "Report step", "POLESTAR" }, { "/ls", "LayerSwap", "LAYERSWAP" },
	{ "/dnav", "DungeonNav", "DUNGEONNAV" }, { "/gq", "GearQuest", "GEARQUEST" },
	{ "/atr p", "Atr post", "Auctionator" }, { "/atr cu", "Atr undercut", "Auctionator" },
}
local function commands()
	local list = {}
	for _, c in ipairs(COMMANDS) do
		local put = c.arg and c[1] .. " " or c[1] -- "/reload " does nothing: only "/reload" runs
		list[#list + 1] = { put = put, prefix = put, label = c[2], whole = not c.arg,
			off = c[3] and not SlashCmdList[c[3]] or nil }
	end
	return list
end

-- emotes the controller's emote wheel lacks (it has dance, point, wave, kneel, train,
-- chicken, angry and cheer); each at the line's start, at the target if there is one.
-- The first eight are page 1.
local EMOTES = { "hello", "bow", "thank", "bye", "lol", "sorry", "yes", "no",
	"laugh", "salute", "hug", "clap", "applaud", "cry", "flex", "roar",
	"kiss", "shrug", "nod", "beg", "flirt", "joke", "silly", "rude",
	"facepalm", "sigh", "sit", "sleep", "ready", "oom", "wait", "followme",
	"charge", "incoming", "healme" }
local function emotes()
	local list = {}
	for _, e in ipairs(EMOTES) do
		list[#list + 1] = { put = "/" .. e .. " ", prefix = "/" .. e .. " ", label = e:sub(1, 1):upper() .. e:sub(2), whole = true }
	end
	return list
end

local KINDS = { Chat = chat, Items = items, Quests = quests, Professions = professions, Names = names,
	Phrases = phrases, Recent = recent, Channel = channels, Commands = commands, Emotes = emotes }
KB.PAGED = { Channel = true, Commands = true, Emotes = true, Phrases = true, Professions = true }
local EMPTY = { Chat = "No links seen in chat yet.", Recent = "Nothing sent yet.", Names = "Nobody: no alt, and nobody online.",
	Professions = "No professions learned." }

-- a kind's entries, or nil and why there are none
function KB.Entries(kind)
	local list = KINDS[kind]()
	if #list == 0 then return nil, EMPTY[kind] or ("No %s to link."):format(kind:lower()) end
	return list
end

-- the words an entry is found by: its name, else a link's [Name]
local function words(entry)
	return (entry.match or entry.name or entry.put:match("|h%[(.-)%]|h") or entry.put):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
end

-- what the player picked in each kind, counted through reloads
local function picks(kind)
	SimpleControllerKeyboardDB = SimpleControllerKeyboardDB or {}
	local db = SimpleControllerKeyboardDB
	db.picks = db.picks or {}
	db.picks[kind] = db.picks[kind] or {}
	return db.picks[kind]
end
function KB.Picked(kind, entry)
	local counts = picks(kind)
	counts[entry.put] = (counts[entry.put] or 0) + 1
end

-- A search's entries for `typed`: those with a word starting with it (spaces in it
-- run on over the words, "aren v" finds Aren Valecrest), the most picked first, the
-- rest in the list's own order; Recent newest first.
function KB.Find(kind, list, typed)
	local low, out = typed:lower(), {}
	for _, entry in ipairs(list) do
		local plain = " " .. words(entry):lower():gsub("[%s%-/%.%[%]]+", " ")
		if low == "" or plain:find(" " .. low, 1, true) then out[#out + 1] = entry end
	end
	if kind == "Recent" then return out end
	local counts, top, rest = picks(kind), {}, {}
	for i, entry in ipairs(out) do
		local n = counts[entry.put]
		if n then top[#top + 1] = { entry = entry, n = n, i = i } else rest[#rest + 1] = entry end
	end
	table.sort(top, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.i < b.i end)
	local sorted = {}
	for _, t in ipairs(top) do sorted[#sorted + 1] = t.entry end
	for _, entry in ipairs(rest) do sorted[#sorted + 1] = entry end
	return sorted
end

-- a search row's words: its name, else the link itself (it draws as its [Name])
function KB.RowText(entry) return entry.name or entry.put end
