-- WowCompanion_Link: lines for other players. Dictation and the agents' `send`
-- steps go into Blizzard's chat box, and only there (WC.Chat; the messages
-- `chat` and `send`). Whispers are addressed by the name the player knows.
-- A line goes into the chat box the player opened, or waits for the next one;
-- nothing opens it. With SimpleController_Keyboard loaded: whisper lookup, and
-- dictation into another focused text box (the auction search's onto the keyboard).

if SimpleControllerKeyboard then
	-- Whispers by the name the player knows someone by, with Simple Controller:
	-- Keyboard loaded. "whisper Mira, on my way" arrives as "/w Mira, on my way"; this
	-- finds who Mira is among the people the game can see (SimpleControllerKeyboard.People:
	-- the group, whisper partners, Battle.net friends by BattleTag or the character they
	-- are on, character friends, the guild) and writes the name /w takes, first and last.
	-- Without the keyboard a whisper goes as said.
	local function plain(text)
		return (text or ""):lower():gsub("[^%w]", "")
	end

	-- Speech-to-text gets invented names a letter or two wrong ("Mirra" for
	-- Mira), and the game is the only side that knows
	-- the real spelling. Edit distance on the plain forms; close enough is about
	-- one slip per three letters, and the best must be the only one that close.
	local function distance(a, b)
		local prev, cur = {}, {}
		for j = 0, #b do prev[j] = j end
		for i = 1, #a do
			cur[0] = i
			local ca = a:byte(i)
			for j = 1, #b do
				local cost = (ca == b:byte(j)) and 0 or 1
				cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
			end
			prev, cur = cur, prev
		end
		return prev[#b]
	end

	-- spoken: what was heard; names: a list of strings; owners (optional): who each
	-- name belongs to, so two names of one person never count as a tie. Returns the
	-- index of the one name it most likely meant, or nil. A spoken first name matches the start
	-- of a longer one ("Aren" in "Aren Valecrest").
	function WowCompanion_Closest(spokenText, names, owners)
		local want = plain(spokenText)
		if want == "" then return nil end
		local best, bestD, tie = nil, math.huge, false
		for i, name in ipairs(names) do
			local have = plain(name)
			local d = distance(want, have)
			if #have > #want then d = math.min(d, distance(want, have:sub(1, #want))) end
			if d < bestD then best, bestD, tie = i, d, false
			elseif d == bestD and not (owners and owners[i] == owners[best]) then tie = true end
		end
		if best and not tie and bestD <= math.max(1, math.floor(#want / 3)) then return best end
		return nil
	end

	-- every person we could mean: { keys = {...}, target = what goes after /w, label }
	local function people()
		local list = {}
		for _, p in ipairs(SimpleControllerKeyboard.People()) do
			local keys = {}
			for _, key in ipairs({ p.name, unpack(p.also) }) do
				key = plain(key)
				if key ~= "" then keys[#keys + 1] = key end
			end
			list[#list + 1] = { target = p.name, label = p.name .. " (" .. p.from .. ")", keys = keys }
		end
		return list
	end

	-- "/w sage on my way" -> target, message; or nil and why. Tries the first one to
	-- three words as the name, longest first, so a two-word name wins over its
	-- first word.
	function WowCompanion_ResolveWhisper(rest)
		local words = {}
		for word in rest:gmatch("%S+") do words[#words + 1] = word end
		local everyone = people()
		for take = math.min(3, #words), 1, -1 do
			local spoken = plain(table.concat(words, " ", 1, take))
			local hits, seen = {}, {}
			for _, person in ipairs(everyone) do
				for _, key in ipairs(person.keys) do
					if key == spoken and not seen[person.target] then
						seen[person.target] = true
						hits[#hits + 1] = person
						break
					end
				end
			end
			if #hits == 1 then
				local message = table.concat(words, " ", take + 1):gsub("^[,:%.%-%s]+", "")
				return hits[1].target, message, hits[1].label
			elseif #hits > 1 then
				local labels = {}
				for _, hit in ipairs(hits) do labels[#labels + 1] = hit.label end
				return nil, "more than one person is called that: " .. table.concat(labels, ", ")
			end
		end
		-- nobody by that exact name: the closest one, a mis-heard letter or two away
		for take = math.min(3, #words), 1, -1 do
			local keys, owner = {}, {}
			for _, person in ipairs(everyone) do
				for _, key in ipairs(person.keys) do keys[#keys + 1] = key owner[#keys] = person end
			end
			local i = WowCompanion_Closest(table.concat(words, " ", 1, take), keys, owner)
			if i then
				local message = table.concat(words, " ", take + 1):gsub("^[,:%.%-%s]+", "")
				return owner[i].target, message, owner[i].label .. " (closest to what I heard)"
			end
		end
		local names = {}
		for i, person in ipairs(everyone) do
			if i > 12 then break end
			names[#names + 1] = person.label
		end
		return nil, "I don't see anyone called " .. (words[1] or "that") .. " online. "
			.. (#names > 0 and ("I can see: " .. table.concat(names, ", ")) or "Nobody on your friends list, guild or group is online.")
	end
end

-- Lines for other players go into Blizzard's chat box, and only there. A line
-- (dictated, an agent's `send` step, an agent's WowCompanion_ChatLine) goes into
-- the box the player has open. With none open it waits, and goes into the box
-- the next time they open one, oldest first, one at a time: the next goes in
-- when that one was sent or cleared and the box is opened again, so cross always
-- sends exactly what they see. Nothing here ever opens the box; our code only
-- sets the text of a box the player opened. Blizzard parses the slash prefix on
-- send. The board's Chat row says a line is waiting. Waiting lines are saved, so
-- a reload before the box opens keeps them.
local function waiting()
	WowCompanionLinkDB.chatWaiting = WowCompanionLinkDB.chatWaiting or {}
	return WowCompanionLinkDB.chatWaiting
end

local function activeEditBox()
	local get = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
	return get and get()
end

local function openBox()
	local box = activeEditBox()
	if box and box.HasFocus and box:HasFocus() and box:IsVisible() then return box end
end

local function boardRow()
	local n = #waiting()
	WC.Board.Post("chat", n > 0 and (n == 1 and "a line is waiting: open chat"
		or ("%d lines are waiting: open chat"):format(n)) or nil, { state = "waiting", keep = true })
end

-- "/g hi" placed by SetText still says Say: the box only reads its slash command
-- when a space is typed (OnSpacePressed -> ParseText(0)) or on send. Run the same
-- parse, so the header shows the channel before the player presses send.
local function parsed(box)
	local text = box:GetText() or ""
	if text:find("^/%S+ ") and box.ParseText then
		pcall(box.ParseText, box, 0)
	end
end

local function into(box, text)
	box:SetText(text)
	parsed(box)
	return ("chat box holds %q"):format(box:GetText() or "")
end

-- line: the full slash line ("/p words", "/w Name words"); words: what was
-- dictated, added to a draft already in the box (nil for an agent's line, which
-- then waits rather than joining someone's draft). Returns what happened.
local function chatLine(line, words)
	line = tostring(line or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if line == "" then return "refused: an empty line" end
	local rest = line:match("^/w%s+(.+)") or line:match("^/whisper%s+(.+)")
	if rest and WowCompanion_ResolveWhisper then
		local target, message = WowCompanion_ResolveWhisper(rest)
		if not target then
			WC.Problem("Whisper not written: " .. message .. ".")
			return "refused: " .. message
		end
		line = "/w " .. target .. " " .. message
	end
	if #line > 255 then return "refused: longer than a chat line (255)" end
	local box = openBox()
	if box and #waiting() == 0 then
		local had = box:GetText() or ""
		if had == "" then return into(box, line) end
		if words and words ~= "" then return into(box, had .. " " .. words) end
	end
	local lines = waiting()
	lines[#lines + 1] = line
	boardRow()
	return ("waiting for the chat box: %q"):format(line)
end

-- (the hooks and frames below kept across this file's second run: WC.Kept)
local K = WC.Kept("Link/Chat")
-- lines left waiting at a reload: the board says so again once it is up
if not K.login then
	K.login = CreateFrame("Frame")
	K.login:RegisterEvent("PLAYER_LOGIN")
end
K.login:SetScript("OnEvent", function() if #waiting() > 0 then boardRow() end end)

-- The box opened: the oldest waiting line goes in. A post-hook on Blizzard's
-- ActivateChat, which every way of opening chat ends in (a key, the pad's
-- radial focusing the chat frame, a click: the edit box's OnEditFocusGained
-- calls it), and which has shown and focused the box by the time it returns,
-- so no timer. A line that cannot go in stays waiting and the board says why.
local function refusedBecause(box)
	if not box:HasFocus() then return "the chat box opened without the cursor in it" end
	local had = box:GetText() or ""
	if had ~= "" then return ("the chat box opened holding %q: clear it with circle, then open chat again"):format(had) end
end
local function waitingWhy(why)
	local n = #waiting()
	WC.Board.Post("chat", ("%s waiting, not placed: %s"):format(n == 1 and "a line is" or n .. " lines are", why),
		{ state = "waiting", keep = true })
end
-- K.justPlaced: { box, line }, until OpenChat has had its say
WC.KeptSecureHook(K, "activate", ChatFrameUtil, "ActivateChat", function(box)
	K.justPlaced = nil
	if #waiting() == 0 or not (box and box.GetText and box.SetText) then return end
	local why = refusedBecause(box)
	if why then
		waitingWhy(why)
		return
	end
	local line = table.remove(waiting(), 1)
	into(box, line)
	K.justPlaced = { box = box, line = line }
	boardRow()
end)
-- OpenChat(text) activates the box and then sets its own text (a reply's /r)
-- on the box's next update, over ours: put the line back at the front, and say so.
WC.KeptSecureHook(K, "open", ChatFrameUtil, "OpenChat", function(text)
	local placed = K.justPlaced
	K.justPlaced = nil
	if not (placed and text) then return end
	table.insert(waiting(), 1, placed.line)
	waitingWhy(("chat opened with its own text (%q); send or clear that, then open chat again"):format(text))
end)

-- Blizzard's chat prints nothing when a Battle.net whisper cannot be delivered
-- (the friend is offline, or appearing offline), so say it ourselves
K.undeliverable = K.undeliverable or CreateFrame("Frame")
K.undeliverable:RegisterEvent("BN_CHAT_WHISPER_UNDELIVERABLE")
K.undeliverable:SetScript("OnEvent", function()
	WC.Problem("Battle.net could not deliver that whisper: they are offline, or appearing offline")
end)

-- the agent's `send` step: a chat line for the player to send from the chat box.
-- Not agent code, so it goes in a fight, where a lua step waits for its end.
WC.Link.Handle("send", function(inbox) return chatLine(inbox.text or "") end)

-- Dictation (L1+R1, `wheel`) goes where the cursor is: with Simple Controller: Keyboard
-- loaded, a text box other than chat with the keyboard focus (a mail recipient, any
-- search field) gets the words as said, appended, no channel, when the keyboard's rule
-- says addon text may go there; otherwise the chat box on the chosen channel. The
-- auction search is never written to (the keyboard says why): the words go onto the
-- keyboard, one press from Search. An agent's chat step (a whole line) goes only to the chat box. A chat line goes
-- into the chat box the player opened, or waits for the next one (chatLine).
-- Never opens one itself: when we called ChatFrame_OpenChat, the gamepad focus
-- restore on close came back blocked and the A and B buttons died.
-- When a release was seen by the game, remember which channel it picked so
-- out-of-order transcriptions keep their own channel; when an already-open
-- EditBox swallowed the talk binding, fall back to the current channel instead
-- of dropping the player's words.
local contexts, pendingSay, lastDictation = {}, false, nil
local TAP_MAX = 0.35

WC.Link.Handle("chat", function(inbox)
	local text = (inbox.text or ""):gsub("^%s+", "")
	if not inbox.wheel then return chatLine(text) end
	local context = inbox.job and contexts[inbox.job]
	if inbox.job then contexts[inbox.job] = nil end
	local channel = (context and context.channel) or WC.ChatChannel.Current()
	local line = channel .. " " .. text
	local focused = GetCurrentKeyBoardFocus()
	if SimpleControllerKeyboard and focused and focused ~= activeEditBox() and focused.IsObjectType and focused:IsObjectType("EditBox")
		and focused:IsVisible() then
		if SimpleControllerKeyboard.IsAuctionBox(focused) then
			SimpleControllerKeyboard.Search(text)
			return "on the keyboard: the auction search"
		end
		-- only into a box known safe for addon text (Simple Controller: Keyboard's rule)
		if not SimpleControllerKeyboard.Writable(focused) then
			WC.Say(SimpleControllerKeyboard.REFUSED .. " Said: " .. text)
			return "refused: not a box addons may write to"
		end
		local had = focused:GetText() or ""
		local want = had == "" and text or (had .. " " .. text)
		focused:SetText(want)
		if focused:GetText() ~= want then
			-- Blizzard locks some boxes against addon text (SetSecurityDisableSetText:
			-- the Group Finder listing's title and description); only typing fills them
			WC.Say(SimpleControllerKeyboard.REFUSED .. " Said: " .. text)
			return "refused by a locked box"
		end
		return ("%s holds %q"):format(tostring(focused:GetName() or "a text box"), want)
	end
	return chatLine(line, text)
end)

-- for agent code: a slash line into the chat box, or waiting for it
WowCompanion_ChatLine = function(line) return chatLine(line) end
WC.Chat = { Line = chatLine }
local release = WC.Module("ChatRelease")
release:On("TALK_RELEASE", function(held)
	pendingSay = held ~= nil and held >= TAP_MAX
		and (WC.AgentsOff or (WowCompanion_PadSlot and WowCompanion_PadSlot() == WC.Conversations.DICTATION))
end)
release:On("TALK_ENDED", function()
	if pendingSay then
		pendingSay = false
		lastDictation = { channel = WC.ChatChannel.Current() }
	end
end)
release:On("JOB_MESSAGE", function(inbox)
	if inbox.kind == "heard" and inbox.slot == WC.Conversations.DICTATION and lastDictation then
		if inbox.job then contexts[inbox.job] = lastDictation end
		lastDictation = nil
	end
	if inbox.job and (inbox.state == "failed" or inbox.state == "cancelled") then contexts[inbox.job] = nil end
end)
