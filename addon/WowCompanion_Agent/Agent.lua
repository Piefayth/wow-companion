-- WowCompanion_Agent: composition root. Wires the Companion window,
-- conversations, log history, the board's rows, conversation message kinds,
-- /wc's agent commands, and publishes WC.Companion. Loaded last in .toc so
-- every dependency points strictly downward.
-- Saved: WowCompanionAgentDB (AgentStore.lua), WowCompanionModulesDB (ModuleSaves.lua).

-- how much conversation to keep; it rides in SavedVariables, so not unbounded
local LOG_KEEP = 300

-- What the session holds here is kept across this file's second run (WC.Kept: wow-companion dev-load):
-- the window (built once, at login), the conversation in view, the board's ticker, the recent
-- replies, the event frame. The functions are the new code's.
local K = WC.Kept("Agent")
local store = WC.AgentStore
local say = WC.Link.say
-- the conversation of the message being handled (WowCompanion_Link), so what its
-- steps report lands in that conversation, not whichever one is in view
local function replySlot() return WC.Link.Current() end

local function logFrame()
	if not store.Built() then
		if WC.CursorLocked() then return nil end
		local win = WC.Window.buildLog()
		store.SetBuilt(win)
		-- opening the window shows the conversation in view: its news is seen
		win:HookScript("OnShow", function()
			WC.Companion.seen(WowCompanion_ViewSlot())
		end)
	end
	return store.Built()
end

local toastBoard = WC.Perf.Wrap("Agent board", function(...) return WC.Board.toastBoard(...) end)
-- a UI panel, so the window joins the controller's focus cycle (WC.ShowPanel;
-- in a fight only minus opens it, WindowKeys.lua)
local function reveal(frame)
	toastBoard(nil)
	WC.ShowPanel(frame)
end

-- What each conversation is doing comes from the jobs (JobsModel.lua, Work):
-- the clip being heard, the run at work and its progress. One row per
-- conversation on the board, its seconds in the list, the work line in the
-- window (Jobs.lua); while the companion is not heard, "waiting" with no seconds
-- (Work's `away`). Nothing here keeps a state of its own.
-- "chat" is not a conversation: its row says a line is waiting for the chat box
local function slotLabel(slot)
	return slot == "chat" and "Chat" or WC.Conversations.Label(slot)
end
local renderPending
local pendingTimed = WC.Perf.Wrap("Agent pending", function() renderPending() end)
-- The board tracks the selected destination throughout a press.
local talking = _G["WCTalkingWatch"] or CreateFrame("Frame", "WCTalkingWatch")
talking:Hide()
-- the last reply or error per conversation, shown in its row for a while
K.recent = K.recent or {}
local recent, RECENT_FOR = K.recent, 30
-- opts (optional): state = the word shown instead of replied ("problem" is
-- drawn red), keep = no expiry. No text clears the row.
local function setRecent(slot, text, opts)
	opts = opts or {}
	recent[slot or ""] = text and { text = text, at = GetTime(), state = opts.state, keep = opts.keep } or nil
end
function WowCompanion_Recent(slot, text, opts)
	setRecent(slot, text, opts)
	renderPending()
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
	if talking.on then
		local dictation = talking.slot == WC.Conversations.DICTATION
		lines[1] = row(dictation and "chat" or talking.slot, "ff8080",
			("talking %ds"):format(math.floor(now - talking.at)),
			dictation and ("Release for " .. WC.ChatChannel.Name()) or talking.latch:Hint())
	end
	local list = WC.Conversations.list
	for i = 1, talking.on and 0 or #list + 1 do
		local slot = list[i] or "chat"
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
		if talking.on or not chatInView then
			-- During Talk the board stays visible even over the Chat page.
			local key = WC.Link.TalkKey()
			local hint = (not frame or not WC.PanelShown(frame))
				and (key and ("tap %s to read"):format(WowCompanion_Glyph(key)) or "open the Companion window to read")
			toastBoard(lines, talking.on and "Release to send" or hint or nil)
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

local unreadSet = store.UnreadSet
-- news seen or arrived: the minimap button (Link's Status.lua) hears it
local function setUnread(slot, on)
	unreadSet()[slot] = on or nil
	WC.Link.SetUnread(unreadSet())
end
local contextSet = store.ContextSet
local engineLabel = store.EngineLabel
K.quotas, K.quotaAt = K.quotas or {}, K.quotaAt or 0
local function tabMark(key)
	if talking.on and talking.slot == key then return "|A:voicechat-icon-mic:16:16|a" end
	local heard, running = work(key)
	if heard then return "|cff9ad5ff" .. WC.Jobs.Age(heard.since) .. "s|r" end
	if running and running.away then return "|cff9d9d9dwait|r" end
	if running then return "|cffb0b0b0" .. WC.Jobs.Age(running.since) .. "s|r" end
	if unreadSet()[key] then return WC.Style.GOOD .. "new|r" end
end

local function paintConversations()
	local frame = store.Built()
	if not (frame and frame.convButtons) then return end
	for key, button in pairs(frame.convButtons) do
		button.Paint(slotLabel(key), tabMark(key))
	end
	local view = store.ViewSlot()
	local agent = WC.Conversations.Agent(view)
	local engine = agent and agent.cli or "claude"
	local quota = K.quotas[view]
	if quota and (quota.engine ~= engine or time() - K.quotaAt > 300) then quota = nil end
	local context = quota and quota.context
	local tokens, window = quota and quota.tokens, quota and quota.window
	if engine == "claude" then
		local c = contextSet()[view]
		if c and c.window and c.tokens then
			tokens, window = c.tokens, c.window
			context = math.max(0, 100 - math.floor(tokens / window * 100 + 0.5))
		end
	end
	frame.usageMeters:Paint(context, quota and quota.five, quota and quota.week, tokens, window,
		quota and quota.fiveReset, quota and quota.weekReset, quota and quota.estimated, agent)
end

paintHook = WC.Perf.Wrap("Agent paint tabs", paintConversations)

-- Saved entries stay flat for export. Retention always cuts before a turn,
-- both for this conversation and at the hard ceiling shared by all slots.
local function history(message)
	local slot, who, at = message.slot, message.who, time()
	local key = slot ~= "" and slot or nil
	local turn = {}
	for line in (message.text .. "\n"):gmatch("([^\n]*)\n") do
		if #turn == LOG_KEEP then
			turn[LOG_KEEP].text = "[Rest of turn truncated]"
			break
		end
		turn[#turn + 1] = { slot = key, who = who, at = at, text = line, continued = #turn > 0 or nil }
	end
	turn[1].job = message.job
	if who == "claude" then turn[1].engine = engineLabel(slot) end

	local old, count = store.Log(), #turn
	for _, e in ipairs(old) do if e.slot == key then count = count + 1 end end
	local entries = {}
	local fold = count > LOG_KEEP and math.max(math.floor(LOG_KEEP / 3), count - LOG_KEEP + 1) or 0
	local asked, first, last, index = {}
	local compact
	for _, e in ipairs(old) do
		if not e.continued then compact = e.slot == key and fold > 0 end
		if compact then
			first, last, index = first or e, e, index or #entries + 1
			fold = fold - 1
			if e.who == "you" and not e.continued then
				local text = e.text:gsub("%s+", " ")
				asked[#asked + 1] = "- " .. (#text > 90 and text:sub(1, 87) .. "..." or text)
			elseif e.who == "summary" then
				asked[#asked + 1] = e.text
			end
		else
			entries[#entries + 1] = e
		end
	end
	if first and #turn < LOG_KEEP then
		local body = table.concat(asked, "\n")
		if #body > 3000 then body = "...\n" .. body:sub(-3000):gsub("^[^\n]*\n", "") end
		local head = ("Earlier, %s to %s, compacted: what you asked"):format(
			date("%b %d %H:%M", first.at), date("%H:%M", last.at))
		table.insert(entries, index, { at = first.at, who = "summary", slot = key, text = head .. "\n" .. body })
	end
	for _, e in ipairs(turn) do entries[#entries + 1] = e end
	local start = #entries - LOG_KEEP * 8 + 1
	if start > 1 then
		while entries[start].continued do start = start + 1 end
		local kept = {}
		for i = start, #entries do kept[#kept + 1] = entries[i] end
		entries = kept
	end
	return entries
end

local replayLog = WC.Perf.Wrap("Agent replay", function()
	local frame = logFrame()
	if not frame then return end
	local messages = frame.messages
	messages:Hold(true)
	messages:Clear()
	WC.Jobs.Refresh()
	messages:Hold(false, store.ViewSlot())
	renderPending()
end)

local function setConversation(slot)
	local previous = store.ViewSlot()
	if previous ~= (slot or "") and WC.Jobs then WC.Jobs.ResetCancel() end
	local built = store.Built()
	if built then built.messages:SavePosition(previous) end
	store.SetViewSlot(slot)
	local view = store.ViewSlot()
	local frame = logFrame()
	if not frame then return end
	if frame.showConversation then frame.showConversation(view) end
	frame.selectAsk(view)
	setUnread(view, false)
	if WC.Panel and WC.Panel.OnConversation then WC.Panel.OnConversation(view, previous) end
	replayLog()
end

-- What the helper is allowed to ask for. A dispatch table rather than loadstring on
-- whatever arrives: the rule is configuration only, and this is where that rule lives.
local handlers = {}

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

function handlers.log(inbox)
	local model = assert(WC.Jobs.Model())
	local commit = model:Prepare(inbox)
	if not commit then
		if inbox.submission then WC.Strip.Receipt(inbox) end
		return WC.Link.HELD
	end
	local prior = model:Job(tonumber(inbox.job))
	local who = inbox.who or "claude"
	local turn = {
		slot = inbox.slot or "", who = who, text = inbox.text or "", job = inbox.job,
		news = who == "claude" or who == "error" and prior and prior.state == "running",
		promoting = commitsPanel(inbox.andThen),
	}
	store.SetLog(history(turn))
	commit(turn)
	if inbox.submission then WC.Strip.Receipt(inbox) end
end


local function remember(who, text)
	handlers.log({ kind = "log", slot = replySlot() or store.ViewSlot(), who = who, text = text })
end

-- In combat only the secure window toggle can close it.
function WowCompanion_HideWindow()
	local win = store.Built()
	if win then WC.HidePanel(win) end
end
local function windowOpen()
	local win = store.Built()
	return win and WC.PanelShown(win)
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
		if WC.AgentsOff then WC.Companion.ShowTab("Compendium") end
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
	slot = slot or store.ViewSlot()
	if WC.Jobs then WC.Jobs.Invalidate(slot) end
	local key = slot ~= "" and slot or nil
	local kept = {}
	for _, e in ipairs(store.Log()) do
		if e.slot ~= key then kept[#kept + 1] = e end
	end
	store.SetLog(kept)
	local built = store.Built()
	if slot == store.ViewSlot() and built then built.messages:Clear() end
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
		if WC.ShotView and WC.ShotView.Prepare then WC.AfterCursor(WC.ShotView.Prepare) end
		WC.Link.SetUnread(unreadSet())
		-- the last reply per conversation, as it stood when the reload saved
		WC.Safely("the board's restore", function()
			local board = store.Get("board")
			store.Set("board", nil)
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
		store.Set("mailOwner", WC.Link.MailOwner())
		WC.Export.Context()
		-- the board lives in memory only; keep it for the next session to show
		WC.Safely("the board's save", function()
			local clock = GetTime()
			local board = { at = time(), recent = {} }
			for slot, done in pairs(recent) do
				board.recent[slot] = { text = done.text, age = clock - done.at, state = done.state }
			end
			store.Set("board", board)
		end)
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		-- taint cascades, and the first block names the real culprit, so number them
		-- rather than letting each one overwrite the last
		-- kept for the agents (the export) and Settings' Status, not said in the
		-- conversation: it is a diagnosis, not news for the player
		local addon, func = ...
		store.AddBlocked(event, addon, func)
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
	local settings = WC.Link.Settings()
	if not settings or settings.speech == "none" then return end
	talking.latch = WC.Pad.Latch()
	talking.at, talking.slot = GetTime(), talking.latch.slot
	talking.on = true
	talking:Show()
	renderPending()
end)
bus:On("TALK_UP", function()
	talking:Hide()
	talking.slot, talking.on, talking.latch = nil, nil, nil
	renderPending()
end)
bus:On("STREAM_VIEW", function(view) WC.Jobs.Preview(view) end)
bus:On("JOB_MESSAGE", function(inbox)
	if inbox.kind ~= "log" then WC.Jobs.Apply(inbox) end
end)
-- A clip that never ran lights no tab. The accepted turn carries its
-- pre-transition decision, even though the board now sees the terminal job.
bus:On("JOBS_CHANGED", function(turn)
	if turn then
		local win = store.Built()
		local shown = win and WC.PanelShown(win)
		if turn.news and (turn.slot ~= store.ViewSlot() or not shown) then setUnread(turn.slot, true) end
		if not shown and (turn.who == "claude" or turn.who == "error") then
			local first = (turn.text:match("^%s*([^\n]+)") or ""):gsub("%*%*", ""):gsub("`", "")
			if #first > 110 then first = first:sub(1, 107) .. "..." end
			if first ~= "" then setRecent(turn.slot, first, { state = turn.who == "error" and "problem" or nil }) end
		end
	end
	renderPending()
end)
bus:On("AGENT_REMEMBER", remember)
bus:On("MAILBOX_JOBS", function(jobs) if WC.Jobs then WC.Safely("jobs Mail", WC.Jobs.Mail, jobs) end end)
-- Directory updates are immediate. A requested selection waits for a legal
-- publication of the matching secure order, and is reconciled by slot ID.
local function reconcile()
	local requested, created = K.requested, K.created
	K.requested, K.created = nil, nil
	local selected = requested and WC.Conversations.Index(requested) and requested or store.ViewSlot()
	if not WC.Conversations.Index(selected) then selected = "" end
	if selected ~= store.ViewSlot() then
		WowCompanion_SetConversation(selected)
		if selected == created and not WC.ConvMenu.Open() then WC.ConvMenu.Setup() end
	else
		local frame = store.Built()
		if frame then
			WC.WindowKeys.PublishSlots(frame)
			frame.showConversation(selected)
		end
		renderPending()
	end
end
bus:On("COMPANION_STATUS", function(inbox)
	if inbox.created or inbox.restored then
		K.requested, K.created = inbox.created or inbox.restored, inbox.created
	end
	if not InCombatLockdown() then return reconcile() end
	if not WC.Conversations.Index(store.ViewSlot()) then
		WC.ConvMenu.Close()
		WowCompanion_SetConversation("")
	end
	if not K.reconcile then
		K.reconcile = true
		WC.AfterCombat(function()
			K.reconcile = nil
			reconcile()
		end)
	end
end)
WC.Board.SetPoster(function(slot, text, opts) return WowCompanion_Recent(slot, text, opts) end)
for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end

-- /wc's agent commands (WowCompanion_Link owns /wc)
local slash = WC.Link.Slash
slash("context", function() say(("context: %d lines; /reload to write it to disk"):format(WC.Export.Context())) end)
slash("log", function() toggleWindow() end)


store.SetWindowBuilder(logFrame)
store.SetTabMark(tabMark)
store.SetConversationHandler(setConversation)

-- Sole publisher of the external WC.Companion facade.
WC.Companion = {
	AddTab = WC.Window and WC.Window.AddTab,
	Opens = WC.Pages and WC.Pages.Opens,
	CanOpen = WC.Pages and WC.Pages.CanOpen,
	Open = WC.Pages and WC.Pages.Open,
	ShowTab = WC.Pages and WC.Pages.ShowTab,
	CanRename = WC.Rename and WC.Rename.CanRename,
	Rename = WC.Rename and WC.Rename.Open,
	tabMark = tabMark,
	remember = remember,
	window = logFrame,
	modules = store.Modules,
	engineLabel = engineLabel,
	built = store.Built,
	seen = function(slot)
		setUnread(slot or "", false)
		paintConversations()
	end,
	compacting = store.Compacting,
}
