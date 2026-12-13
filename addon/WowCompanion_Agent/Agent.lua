-- WowCompanion_Agent: the agents' half. This file: the Companion window and
-- its conversations, the log, the board's rows, the conversation message kinds,
-- /wc's agent commands, and what the other files of this addon ask of it
-- (WC.Companion). Beside it: Steps.lua (an answer's steps), Panel.lua (the side
-- panel, the player's presses). Link owns delivery. Only numbered Mail commits text.
-- The Agent needs Link. Modules.lua is generated (src/modules.rs, from player/modules/).
-- Saved: WowCompanionAgentDB, WowCompanionModulesDB (ModuleSaves.lua).

WC.Saved("WowCompanion_Agent", "WowCompanionAgentDB")

-- how much conversation to keep; it rides in SavedVariables, so not unbounded
local LOG_KEEP = 300

-- What the session holds here is kept across this file's second run (WC.Kept: wow-companion dev-load):
-- the window (built once, at login), the conversation in view, the board's ticker, the recent
-- replies, the event frame. The functions are the new code's.
local K = WC.Kept("Agent")
local say = WC.Link.say
-- the conversation of the message being handled (WowCompanion_Link), so what its
-- steps report lands in that conversation, not whichever one is in view
local function replySlot() return WC.Link.Current() end


-- Every module to run, name -> { code }: player/modules/<Name>.lua on the PC, the one
-- copy, reaching the game as Modules.lua (WowCompanion_DiskModules, reread at every
-- /reload). A module sent this session already ran; a removed one's file is gone.
local function effectiveModules()
	local all = {}
	for name, code in pairs(type(WowCompanion_DiskModules) == "table" and WowCompanion_DiskModules or {}) do
		if type(code) == "string" then all[name] = { code = code } end
	end
	return all
end

local function buildLog(...) return WC.Window.buildLog(...) end
local function logFrame()
	if not K.logWindow then
		if WC.CursorLocked() then return nil end
		K.logWindow = buildLog()
		-- opening the window shows the conversation in view: its news is seen
		K.logWindow:HookScript("OnShow", function()
			WC.Companion.seen(WowCompanion_ViewSlot())
		end)
	end
	return K.logWindow
end

local toastBoard = WC.Perf.Wrap("Agent board", function(...) return WC.Board.toastBoard(...) end)
-- a UI panel, so the window joins the controller's focus cycle (WC.ShowPanel;
-- in a fight only minus opens it, WindowKeys.lua)
local function reveal(frame)
	toastBoard(nil)
	WC.ShowPanel(frame)
end

local function showLine(entry)
	local frame = logFrame()
	if not frame then return end
	local t = frame.messages
	if t.deferred then
		t.deferred[#t.deferred + 1] = entry
	else
		t:Add(entry)
	end
end

-- What each conversation is doing comes from the jobs (JobsModel.lua, Work):
-- the clip being heard, the run at work and its progress. One row per
-- conversation on the board, its seconds in the list, the work line in the
-- window (Jobs.lua); while the companion is not heard, "waiting" with no seconds
-- (Work's `away`). Nothing here keeps a state of its own.
-- "chat" is not a conversation: its row says a line is waiting for the chat box
local SLOT_ORDER = { "chat" }
for i, slot in ipairs(WC.Conversations.list) do table.insert(SLOT_ORDER, i, slot) end
local function slotLabel(slot)
	return slot == "chat" and "Chat" or WC.Conversations.Label(slot)
end
local renderPending
local pendingTimed = WC.Perf.Wrap("Agent pending", function() renderPending() end)
-- the Companion key held (TALK_DOWN to TALK_UP): `slot` the conversation the
-- chord names now, `at` when it was pressed, `on` once it is a hold (TALK_HOLD)
local talking = _G["WCTalkingWatch"] or CreateFrame("Frame", "WCTalkingWatch")
talking:Hide()
-- the last reply or error per conversation, shown in its row for a while
K.recent = K.recent or {}
local recent, RECENT_FOR = K.recent, 30
-- opts (optional): state = the word shown instead of replied ("problem" is
-- drawn red), keep = no expiry. No text clears the row.
function WowCompanion_Recent(slot, text, opts)
	opts = type(opts) == "table" and opts or {}
	recent[slot or ""] = text and { text = text, at = GetTime(), state = opts.state, keep = opts.keep } or nil
	if renderPending then renderPending() end
end
local paintHook -- the conversations' painter, set once they exist
local function work(slot)
	if WC.Jobs and WC.Jobs.Work then return WC.Jobs.Work(slot) end
end
renderPending = function()
	local frame = logFrame()
	local lines = {}
	local now = GetTime()
	-- One row per conversation with something going on, readable at a glance:
	-- the name in its state's colour, the state and
	-- its seconds, then the detail in grey. Blue is hearing you (Whisper has the
	-- clip), gold is working, green has answered, red went wrong.
	local function row(slot, colour, state, detail)
		local r = tonumber(colour:sub(1, 2), 16) / 255
		local g = tonumber(colour:sub(3, 4), 16) / 255
		local b = tonumber(colour:sub(5, 6), 16) / 255
		return { slotLabel(slot), state, WC.Clip(detail or "", 90), r, g, b }
	end
	-- while the Companion key is held: talking, and where it will go (the
	-- last trigger pulled in the hold, as the PC picks it)
	if talking.on then
		local dictation = talking.slot == WC.Conversations.DICTATION
		lines[#lines + 1] = row(dictation and "chat" or talking.slot, "ff8080",
			("talking %ds"):format(math.floor(now - talking.at)),
			dictation and ("let go to put it in chat: " .. WC.ChatChannel.Name()) or "let go to send it here")
	end
	for _, slot in ipairs(SLOT_ORDER) do
		local heard, running = work(slot)
		local action = running and running.text and running.text:gsub("[\r\n]", " "):gsub("|", "||")
		local done = recent[slot]
		if done and not done.keep and now - done.at > RECENT_FOR then recent[slot] = nil done = nil end
		local line
		if heard then
			line = row(slot, "9ad5ff", ("hearing %ds"):format(WC.Jobs.Age(heard.since)), action)
		elseif running and running.away then
			line = row(slot, "9d9d9d", "waiting", WC.Link.UNHEARD)
		elseif running then
			line = row(slot, "ffd100", ("working %ds"):format(WC.Jobs.Age(running.since)), action)
		elseif done then
			line = row(slot, done.state == "problem" and "ff6060" or done.state and "ffd100" or "40ff40",
				done.state or "replied", tostring(done.text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
		end
		if line then lines[#lines + 1] = line end
	end
	if paintHook then paintHook() end
	-- the board stands in for the chat while the chat is out of sight: the
	-- window closed, or another tab up (a tab switch redraws it)
	if frame and not frame.boardFollowsTabs and frame.SelectTab then
		frame.boardFollowsTabs = true
		hooksecurefunc(frame, "SelectTab", function() K.renderPending() end)
	end
	local chatInView = frame ~= nil and WC.PanelShown(frame) and (frame.currentTab or 1) == 1
	if #lines > 0 then
		if not chatInView then
			-- the hint says how to open the window; with it open there is none
			local key = WC.Link.TalkKey()
			local hint = (not frame or not WC.PanelShown(frame))
				and (key and ("tap %s to read"):format(WowCompanion_Glyph(key)) or "open the Companion window to read")
			toastBoard(lines, hint or nil)
		else
			toastBoard(nil)
		end
		if not K.pendingTicker then K.pendingTicker = C_Timer.NewTicker(0.4, pendingTimed) end
	else
		if K.pendingTicker then K.pendingTicker:Cancel() K.pendingTicker = nil end
		toastBoard(nil)
	end
end

K.renderPending = renderPending

-- Kept in SavedVariables, so it is written on /reload or logout like everything else.
-- Conversations: the talk button alone is the main one
-- (""), and with a trigger held each of L1, L2, R1, R2 is its own. Every line
-- remembers which it belongs to; the window shows one at a time, picked with the
-- buttons above the transcript, and a slot with news it has not shown glows.
K.viewSlot = K.viewSlot or ""
-- which conversations have news not yet looked at, kept in SavedVariables so a
-- reload does not forget a reply waiting in another conversation. Read through this, since WowCompanionAgentDB exists only once loaded.
local function unreadSet()
	if type(WowCompanionAgentDB) ~= "table" then return {} end
	WowCompanionAgentDB.unread = WowCompanionAgentDB.unread or {}
	return WowCompanionAgentDB.unread
end
-- news seen or arrived: the minimap button (Link's Status.lua) hears it
local function setUnread(slot, on)
	unreadSet()[slot] = on or nil
	WC.Link.SetUnread(unreadSet())
end
-- how full each conversation's context is after its last answer (the PC's
-- `context` message: tokens of window, or compacting while a compaction
-- runs), kept through a reload; none until it has answered once
local function contextSet()
	if type(WowCompanionAgentDB) ~= "table" then return {} end
	WowCompanionAgentDB.contextSize = WowCompanionAgentDB.contextSize or {}
	return WowCompanionAgentDB.contextSize
end
local function engineOf(slot)
	local settings = WC.Link and WC.Link.Settings and WC.Link.Settings()
	local wire = WC.Conversations and WC.Conversations.Wire(slot) or "main"
	local e = settings and settings["agent_cli_" .. wire]
	if type(e) == "string" and e ~= "" then return e end
	return "claude"
end
local function engineLabel(slot)
	local settings = WC.Link and WC.Link.Settings and WC.Link.Settings()
	local wire = WC.Conversations and WC.Conversations.Wire(slot) or "main"
	local label = settings and settings["agent_label_" .. wire]
	if type(label) == "string" and label ~= "" then return label end
	local e = engineOf(slot)
	return e:sub(1, 1):upper() .. e:sub(2)
end
K.quotas, K.quotaAt = K.quotas or {}, K.quotaAt or 0
local function paintConversations()
	local frame = K.logWindow
	if not (frame and frame.convButtons) then return end
	for key, button in pairs(frame.convButtons) do
		-- each conversation shows its own progress in its chord's place: the
		-- mic while it is talked to, the seconds while its agent works, "new"
		-- once it answered
		local heard, running = work(key)
		local word
		if talking.on and talking.slot == key then
			-- the Companion key is held with this conversation's chord: the
			-- board's mark for talking (Board.lua), Blizzard's voice chat mic
			word = "|A:voicechat-icon-mic:16:16|a"
		elseif heard then
			-- Whisper still has this conversation's clip
			word = "|cff9ad5ff" .. WC.Jobs.Age(heard.since) .. "s|r"
		elseif running and running.away then
			word = "|cff9d9d9dwaiting|r"
		elseif running then
			word = "|cffb0b0b0" .. WC.Jobs.Age(running.since) .. "s|r"
		elseif unreadSet()[key] then
			word = WC.Style.GOOD .. "new|r"
		end
		button.Paint(slotLabel(key), word)
		if button.selected then button.selected:SetShown(key == K.viewSlot) end
	end
	local engine = engineOf(K.viewSlot)
	local quota = K.quotas[K.viewSlot]
	if quota and (quota.engine ~= engine or time() - K.quotaAt > 300) then quota = nil end
	local context = quota and quota.context
	local tokens, window = quota and quota.tokens, quota and quota.window
	if engine == "claude" then
		local c = contextSet()[K.viewSlot]
		if c and c.window and c.tokens then
			tokens, window = c.tokens, c.window
			context = math.max(0, 100 - math.floor(tokens / window * 100 + 0.5))
		end
	end
	frame.usageMeters:Paint(context, quota and quota.five, quota and quota.week, tokens, window,
		quota and quota.fiveReset, quota and quota.weekReset, quota and quota.estimated)
	-- each message's panel, with its Cancel and Send now (Jobs.lua)
	if WC.Jobs then WC.Jobs.Refresh() end
end

paintHook = WC.Perf.Wrap("Agent paint tabs", paintConversations)

-- `quiet`: not news (a notice about the player's own clip), so it lights nothing
local function remember(who, text, continued, slot, job, quiet)
	slot = slot or replySlot() or K.viewSlot
	WowCompanionAgentDB.log = WowCompanionAgentDB.log or {}
	local entries = WowCompanionAgentDB.log
	entries[#entries + 1] = { at = time(), who = who, text = text, continued = continued or nil,
		slot = slot ~= "" and slot or nil, job = job }
	-- Each conversation keeps its own LOG_KEEP lines, so a busy one never pushes
	-- out a quiet one; when one fills, its oldest third is compacted into one
	-- line that keeps what was asked, not dropped.
	local key = slot ~= "" and slot or nil
	local count = 0
	for _, e in ipairs(entries) do
		if e.slot == key then count = count + 1 end
	end
	if count > LOG_KEEP then
		local fold, asked, first, last, at = math.floor(LOG_KEEP / 3), {}, nil, nil, nil
		local i, taken = 1, 0
		while i <= #entries and taken < fold do
			local e = entries[i]
			if e.slot == key then
				at = at or i
				first = first or e.at
				last = e.at
				if e.who == "you" and not e.continued and type(e.text) == "string" then
					local t = e.text:gsub("%s+", " ")
					asked[#asked + 1] = "- " .. (#t > 90 and (t:sub(1, 87) .. "...") or t)
				elseif e.who == "summary" and type(e.text) == "string" then
					asked[#asked + 1] = e.text
				end
				table.remove(entries, i)
				taken = taken + 1
			else
				i = i + 1
			end
		end
		local head = ("Earlier, %s to %s, compacted: what you asked"):format(
			first and date("%b %d %H:%M", first) or "?", last and date("%H:%M", last) or "?")
		local body = table.concat(asked, "\n")
		if #body > 3000 then body = "...\n" .. body:sub(-3000):gsub("^[^\n]*\n", "") end
		table.insert(entries, at or 1, { at = first or time(), who = "summary", slot = key,
			text = head .. "\n" .. body })
	end
	-- a hard ceiling over all conversations, so the save file stays bounded
	while #entries > LOG_KEEP * 8 do
		table.remove(entries, 1)
	end
	if slot == K.viewSlot then
		showLine(entries[#entries])
	end
	-- news nobody has seen yet: a reply in another conversation, or in this one
	-- while the window is closed; the minimap button shows it (Status.lua)
	if not continued and not quiet and (who == "claude" or who == "error")
		and (slot ~= K.viewSlot or not (K.logWindow and WC.PanelShown(K.logWindow))) then
		setUnread(slot, true)
		paintConversations()
	end
end

local replayLog
replayLog = WC.Perf.Wrap("Agent replay", function()
	local frame = logFrame()
	if not frame then return end
	local messages = frame.messages
	messages:Hold(true)
	messages:Clear()
	for _, entry in ipairs(WowCompanionAgentDB.log or {}) do
		if (entry.slot or "") == K.viewSlot then
			showLine(entry)
		end
	end
	renderPending()
	messages:Hold(false, K.viewSlot)
end)

function WowCompanion_ViewSlot() return K.viewSlot end

function WowCompanion_SetConversation(slot)
	local previous = K.viewSlot
	if K.logWindow then K.logWindow.messages:SavePosition(previous) end
	K.viewSlot = slot or ""
	local frame = logFrame()
	if not frame then return end
	frame.selectAsk(K.viewSlot)
	setUnread(K.viewSlot, false)
	if WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(K.viewSlot, previous) end
	replayLog()
end

-- What the helper is allowed to ask for. A dispatch table rather than loadstring on
-- whatever arrives: the rule is configuration only, and this is where that rule lives.
local handlers = {}


-- A held line and its JOB_MESSAGE are one synchronous Link dispatch. Combat
-- defers display only. The log, job merge and action receipt still commit now.
local transaction
local function finishLog(t)
	if not t.deferred then t:Batch(false) end
end

-- Steps may queue behind an earlier action. Leave a live panel in place
-- until its replacement actually runs.
local function commitsPanel(step)
	if not step then return false end
	if step.kind == "panel" then return true end
	if step.kind == "batch" then
		for _, child in ipairs(step.steps or {}) do
			if child.kind == "panel" then return true end
		end
	end
	return false
end

local function beginLog(inbox, slot)
	local model = WC.Jobs and WC.Jobs.Model()
	local lead = model and model:Closing(inbox, commitsPanel(inbox.andThen))
	local t = slot == K.viewSlot and K.logWindow and K.logWindow.messages
	if not t then return end
	if inbox.job or inbox.list then transaction = { inbox = inbox, messages = t } end
	if InCombatLockdown() then
		if not t.deferred then
			local lines = {}
			t.deferred = lines
			WC.AfterCombat(function()
				if t.deferred ~= lines then return end
				t.deferred = nil
				t:Batch(true)
				local ok, err = pcall(function()
					if t.live and t.live.ending then t:EndLive(t.live, t.live.ending, true) end
					for _, line in ipairs(lines) do t:Add(line) end
				end)
				t:Batch(false)
				if not ok then error(err) end
			end)
		end
	else
		t:Batch(true)
	end
	local live = t.live
	if lead and live and live.slot == slot and (live.lead == lead or not live.lead and tContains(live.ids, lead)) then
		if t.deferred then live.ending = inbox.text or "" else t:EndLive(live, inbox.text, true) end
		if WC.Panel then WC.Panel.SetRunCaption(slot, nil) end
	end
	return t
end

function handlers.log(inbox)
	if inbox.submission then WC.Strip.Receipt(inbox) end
	local text = inbox.text or ""
	local who = inbox.who or "claude"
	local lines = 0
	-- every line names its conversation and its number (src/ledger.rs): one
	-- already held acknowledges its text and job; Link receipts its live steps separately
	local islot = inbox.slot or ""
	if WC.Jobs and not WC.Jobs.Hold(islot, inbox.n) then return WC.Link.HELD end
	-- An error about a clip that never ran (nothing heard, noise) is the
	-- player's own news, not a reply: it lights no tab. Read before its job's
	-- end is applied (after this handler, JOB_MESSAGE).
	local was = WC.Jobs and inbox.job and WC.Jobs.State(inbox.job)
	local quiet = who == "error" and was ~= "running"
	local messages = beginLog(inbox, islot)
	local ok, err = pcall(function()
		for line in (text .. "\n"):gmatch("([^\n]*)\n") do
			remember(who, line, lines > 0, islot, lines == 0 and who == "you" and inbox.job or nil, quiet)
			lines = lines + 1
		end
	end)
	if messages and not transaction then finishLog(messages) end
	if not ok then error(err) end
	-- never opens the window: a reply's first line shows as a toast, errors in
	-- red, and step results only go in the log
	if not (K.logWindow and WC.PanelShown(K.logWindow)) then
		local first = text:match("^%s*([^\n]+)") or ""
		first = first:gsub("%*%*", ""):gsub("`", "")
		if #first > 110 then first = first:sub(1, 107) .. "..." end
		-- a row of its own in the toast, under its conversation's label, so
		-- the other agents' rows stay visible beside it
		if who == "claude" and first ~= "" then
			WowCompanion_Recent(islot, first)
		elseif who == "error" and first ~= "" then
			WowCompanion_Recent(islot, first, { state = "problem" })
		end
	end
	return ("logged %d line(s)"):format(lines)
end

-- Closed as every window of ours is (WC.HidePanel: in a fight only minus and
-- circle close it, WindowKeys.lua), never by HideUIPanel from our code (docs/history.md)
function WowCompanion_HideWindow()
	if K.logWindow then WC.HidePanel(K.logWindow) end
end
local function windowOpen()
	return K.logWindow and WC.PanelShown(K.logWindow)
end
function WC.Link.PreviewWindow()
	local why = WC.Held() or (windowOpen() and "the player has the Companion window open")
		or (((AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (MailFrame and MailFrame:IsShown())
			or (MerchantFrame and MerchantFrame:IsShown())) and "the player is at the auction house, the mailbox or a vendor")
	if why then return nil, why end
	return logFrame()
end
local function toggleWindow(context)
	local frame = logFrame()
	if not frame then return end
	if windowOpen() then
		WowCompanion_HideWindow()
	else
		local book = context and WC.Use("compendium")
		local key = book and book.context and book.context()
		reveal(frame)
		if key and WC.Companion.CanOpen("thing", key) then WC.Companion.Open("thing", key) end
	end
end

-- What the agent is doing right now, on the work line: "reading StanceBar.lua".
-- Not logged; the reply is what stays. Its job keeps it (JOB_MESSAGE).
function handlers.progress()
	return "progress"
end

-- Empty one conversation's saved and visible transcript lines (used by Start over / `fresh`).
local function clearConversation(slot)
	slot = slot or K.viewSlot
	if WC.Jobs then WC.Jobs.Invalidate(slot) end
	local key = slot ~= "" and slot or nil
	local kept = {}
	for _, e in ipairs(WowCompanionAgentDB.log or {}) do
		if e.slot ~= key then kept[#kept + 1] = e end
	end
	WowCompanionAgentDB.log = kept
	if slot == K.viewSlot and K.logWindow then K.logWindow.messages:Clear() end
end

-- A conversation's context: started over (fresh: its chat emptied, its size
-- none), a compaction starting (compacting, no size), or its size after an
-- answer or a compaction (tokens of window; a missing window keeps the last
-- one known)
function handlers.context(inbox)
	local slot = inbox.slot or ""
	local was = contextSet()[slot] or {}
	if inbox.fresh then
		if K.quotas[slot] then K.quotas[slot].context = nil end
		clearConversation(slot)
		contextSet()[slot] = was.window and { tokens = 0, window = was.window } or nil
	elseif inbox.compacting then
		contextSet()[slot] = { tokens = was.tokens, window = was.window, compacting = true }
	else
		local tokens, window = tonumber(inbox.tokens), tonumber(inbox.window) or was.window
		if not (tokens and window and window > 0) then return "context: no size" end
		contextSet()[slot] = { tokens = tokens, window = window }
	end
	paintConversations()
	return "context"
end

function handlers.usage(inbox)
	K.quotas, K.quotaAt = {}, time()
	for _, row in ipairs(inbox.rows or {}) do K.quotas[row.slot] = row end
	paintConversations()
	return "usage"
end

-- The PC read a press (Send now): the window stops drawing it again.
function handlers.ack(inbox)
	if WC.Jobs and WC.Jobs.Model() then WC.Jobs.Model():Acked(inbox.verb, inbox.job) end
	return "ack"
end

-- The PC's answer to a cancel: the states of the jobs it touched (JOB_MESSAGE).
function handlers.stopped()
	return "stopped"
end

local function loadModules(...) return WC.Sandbox.loadModules(...) end

local frame = K.events or CreateFrame("Frame")
K.events = frame
frame:RegisterEvent("PLAYER_LOGIN")
-- fires on /reload as well as logout, just before SavedVariables is written: the
-- one moment worth exporting at, since nothing reaches disk any other time
frame:RegisterEvent("PLAYER_LOGOUT")
frame:RegisterEvent("ADDON_ACTION_BLOCKED")
frame:RegisterEvent("ADDON_ACTION_FORBIDDEN")
-- the spellbook shows a form's own spells only while in it
frame:RegisterEvent("UPDATE_SHAPESHIFT_FORM")
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "UPDATE_SHAPESHIFT_FORM" then
		-- a moment later, once the book has swapped its entries
		C_Timer.After(0.2, function() WC.Safely("noting forms", WC.Export.NoteForms) end)
		return
	end
	if event == "PLAYER_LOGIN" then
		-- build the window and refill it before anything can write to it (the
		-- mailbox's lines come at PLAYER_ENTERING_WORLD, WowCompanion_Link); if a
		-- mid-fight reload enters PLAYER_LOGIN already under lockdown, defer protected
		-- window and item-viewer construction until combat ends.
		local function initWindow()
			if not logFrame() then return end
			replayLog()
		end
		-- Gate window + item viewer build on WC.AfterCursor (both lockdown and Combat restriction
		-- clear) so SmartNavigation marks and WCWindowStop's permanent cursor anchor run synchronously.
		WC.AfterCursor(initWindow)
		if WC.ItemView and WC.ItemView.Prepare then WC.AfterCursor(WC.ItemView.Prepare) end
		WC.Link.SetUnread(unreadSet())
		-- the last reply per conversation, as it stood when the reload saved
		WC.Safely("the board's restore", function()
			local board = WowCompanionAgentDB.board
			WowCompanionAgentDB.board = nil
			if type(board) ~= "table" then return end
			local gone = time() - (tonumber(board.at) or 0)
			if gone < 0 then return end
			for slot, e in pairs(board.recent or {}) do
				local age = type(e) == "table" and (tonumber(e.age) or 0) + gone
				if age and e.text and age < RECENT_FOR then
					recent[slot] = { text = e.text, at = GetTime() - age, state = e.state }
				end
			end
			renderPending()
		end)
		loadModules()
	elseif event == "PLAYER_LOGOUT" then
		WC.Export.Context()
		-- the board lives in memory only; keep it for the next session to show
		WC.Safely("the board's save", function()
			local clock = GetTime()
			local board = { at = time(), recent = {} }
			for slot, done in pairs(recent) do
				board.recent[slot] = { text = done.text, age = clock - done.at, state = done.state }
			end
			WowCompanionAgentDB.board = board
		end)
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		-- taint cascades, and the first block names the real culprit, so number them
		-- rather than letting each one overwrite the last
		-- kept for the agents (the export) and Settings' Status, not said in the
		-- conversation: it is a diagnosis, not news for the player
		local addon, func = ...
		local list = WowCompanionAgentDB.blocked or {}
		WowCompanionAgentDB.blocked = list
		local last = list[#list]
		local what = ("%s called %s"):format(tostring(addon), tostring(func))
		if last and last.what == what and last.event == event then
			last.count, last.at = (last.count or 1) + 1, time()
		else
			list[#list + 1] = { at = time(), event = event, what = what, count = 1, combat = InCombatLockdown() or nil }
			while #list > 20 do table.remove(list, 1) end
		end
	end
end)

-- what WowCompanion_Link and the other addons say on the bus
local bus = WC.Module("Agent")
-- the Companion button (Core's Tap.lua): a tap toggles the window
WC.Tap.handler = function() toggleWindow(true) end
-- a hold is talking: the board's talking row and, with the window open, the
-- conversation's tab (renderPending) follow the pick each frame (the
-- companion's rule, Pad.lua's latch), and go when the key is let go
talking:SetScript("OnUpdate", WC.Perf.Wrap("Agent talking", function(self)
	local slot = self.latch:Update()
	if slot ~= self.slot then
		self.slot = slot
		renderPending()
	end
end))
bus:On("TALK_DOWN", function()
	talking.latch = WC.Pad.Latch()
	talking.at, talking.slot = GetTime(), talking.latch.slot
	talking:Show()
end)
-- shown only once the press is a hold: a tap opens the window, it says nothing
bus:On("TALK_HOLD", function()
	talking.on = true
	renderPending()
end)
bus:On("TALK_UP", function()
	talking:Hide()
	talking.slot, talking.on = nil, nil
	renderPending()
end)
-- Drafts are scoped to a Mail launch. Only JOB_MESSAGE can finish it.
bus:On("STREAM_VIEW", function(view) if WC.Jobs then WC.Jobs.Preview(view) end end)
bus:On("JOB_MESSAGE", function(inbox)
	local current = transaction
	if current and current.inbox == inbox then transaction = nil else current = nil end
	local ok, err = pcall(WC.Jobs.Apply, inbox)
	if current then finishLog(current.messages) end
	if not ok then error(err) end
end)
-- the model changed: the board, the list and the working line follow at once
-- (a message on the bus: Jobs.lua loads after this file)
bus:On("JOBS_CHANGED", function() renderPending() end)
bus:On("MAILBOX_JOBS", function(jobs) if WC.Jobs then WC.Safely("jobs Mail", WC.Jobs.Mail, jobs) end end)
-- the conversations' names come in the companion's status (Conversations.lua)
bus:On("COMPANION_STATUS", function() renderPending() end)
WC.Board.SetPoster(function(slot, text, opts) return WowCompanion_Recent(slot, text, opts) end)
for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end

-- /wc's agent commands (WowCompanion_Link owns /wc)
local slash = WC.Link.Slash
slash("context", function() say(("context: %d lines; /reload to write it to disk"):format(WC.Export.Context())) end)
slash("log", function() toggleWindow() end)


-- Window, Rename and ConvList also publish methods on this shared table.
WC.Companion = WC.Companion or {}
local companion = WC.Companion
companion.LOG_KEEP = LOG_KEEP
companion.remember = remember
companion.window = logFrame
companion.modules = effectiveModules
companion.engine = engineOf
companion.engineLabel = engineLabel
companion.replySlot = replySlot
function companion.built() return K.logWindow end
function companion.seen(slot) setUnread(slot or "", false) end
function companion.compacting(slot)
	local c = contextSet()[slot or ""]
	return c and c.compacting or false
end
