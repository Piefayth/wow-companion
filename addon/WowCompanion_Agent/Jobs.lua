-- Your messages while something can still be done to them, their controls on
-- the lines that already say so, gone once nothing can be done: the waiting line (hearing
-- you, working) and each queued message's header. Reachable with the cursor:
--   hearing: Cancel (the words are dropped when they arrive)
--   queued:  Send now (ends the running request so this one starts), Cancel
--   working: Cancel (ends the agent)
-- The game cannot write to the PC while it runs, so a button draws a command on
-- the data strip ("WCCMD <nonce> <verb> <slot> [job]"), which the companion
-- watches (src/strip.rs serve, src/requests.rs watch_commands). So while the
-- companion is not heard (its heartbeat) every live job reads "companion not
-- heard from", with no seconds or progress, and its buttons are greyed.
--
-- The PC's ledger (src/jobs.rs) is the truth: every request is a job whose id
-- never repeats, moving one way, hearing -> queued -> running -> answered |
-- cancelled | failed, and every message about one carries `job` and `state`.
-- Here the whole rule is: keep each job's state, and take a message's state
-- only when it ranks above what is held, never once an end is held. A late,
-- repeated or reordered message then changes nothing; none can undo another.
-- Everything shown (queued marks, the running X, tombstones) derives from it.
-- A cancel is a pending intent on top, resolved by whatever end the job reaches.
-- This file draws JobsModel.lua's model, and the window's one legend: every tab's keys, in one
-- order.

local K = WC.Kept("Agent/Jobs")
local jobs = {} -- the model's jobs (JobsModel.lua), once it is made


-- what the window drew and predicted, in the channel's audit trail (Link.lua)
local function wallMs() return time() * 1000 end
local function audit(what, slot, detail) WC.Safely("jobs audit", WC.Link.Audit, what, slot, detail) end

local function command(verb, slot, id)
	audit("draw", slot, ("%s%s"):format(verb, id and (" %.0f"):format(id) or ""))
	if not (WowCompanion_Strip and WowCompanion_Strip.Command) then return end
	WowCompanion_Strip.Command(("%s %s%s"):format(verb, WC.Conversations.Wire(slot),
		id and (" " .. ("%.0f"):format(id)) or ""))
end

local function nowMs() return GetTime() * 1000 end
WC.Jobs = WC.Jobs or {}

-- The model (JobsModel.lua) holds every job and every decision about them; it is tested on its own (tools/test_jobs.py). This file
-- draws it. It is made once the save file is loaded (its ledger is kept there).
local model
local function getModel()
	if model then return model end
	if type(WowCompanionAgentDB) ~= "table" or not WC.JobsModel then return nil end
	WowCompanionAgentDB.jobModel = WowCompanionAgentDB.jobModel or {}
	WowCompanionAgentDB.lines = WowCompanionAgentDB.lines or {}
	model = WC.JobsModel.new({
		now = nowMs,
		wall = wallMs,
		heard = function() return not WC.Link.Unheard() end,
		command = command,
		audit = audit,
		store = WowCompanionAgentDB.jobModel,
		lines = WowCompanionAgentDB.lines,
		changed = function()
			if WC.Jobs.Refresh then WC.Jobs.Refresh() end
			WC.Send("JOBS_CHANGED")
		end,
	})
	jobs = model.jobs
	return model
end


local RANK_LIVE = { hearing = true, queued = true, running = true }
local refresh
WC.Jobs = WC.Jobs or {}
-- the companion heard again, or lost: every live line redrawn (Link's Status.lua)
WC.Module("Jobs"):On("COMPANION_HEARD", function() if model then model:changed() end end)

-- small icon buttons on the lines that already say what is going on: the
-- game's own art, named in a tooltip; one family of flat icons from the game's
-- own common set. Disabled (greyed, its tooltip saying why) while the companion
-- that would read its command is not heard.
local ICONS = { cancel = "common-icon-redx", now = "common-icon-forwardarrow" }
local function icon(parent, kind, tip, onClick)
	local b = WC.ChildFrame("Button", parent, true) -- ignored by the cursor (below)
	b:SetSize(16, 16)
	b:SetNormalAtlas(ICONS[kind])
	b:SetPushedAtlas(ICONS[kind])
	b:GetPushedTexture():SetVertexColor(0.7, 0.7, 0.7)
	b:SetHighlightAtlas(ICONS[kind], "ADD")
	b:GetHighlightTexture():SetAlpha(0.4)
	b:SetDisabledAtlas(ICONS[kind])
	b:GetDisabledTexture():SetDesaturated(true)
	b:GetDisabledTexture():SetAlpha(0.4)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText(self:IsEnabled() and tip or WC.Link.UNHEARD)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnClick", function(self) if self.job then onClick(self.job) end end)
	WC.MarkIgnored(b)
	b:Hide()
	return b
end

-- A cancel is a pending intent, so it is known whether it happened: the header says "cancelling" at once,
-- the command is drawn again every few seconds while the job has not ended
-- (the strip can be missed; the PC takes repeats as one), and the job's end
-- resolves it: cancelled, too late (answered), or failed. The message stays
-- as a tombstone (JobsModel.lua keeps the tries)
local GREY, GOOD, BAD = "|cff9d9d9d", "|cff7fd27f", "|cffff7777"
local function transcriptNow()
	local frame = WC.Companion.window()
	return frame and frame.messages
end
local function rowOf(job)
	-- a cached row is trusted only while it is live and still this job's: a released row's
	-- font string is reused by another line (the buttons landed on Claude's text, 2026-12-04)
	local cached = job.row
	if cached and not cached.released and cached.job == job.id and cached.fs:IsShown() then return cached end
	job.row = nil
	local transcript = transcriptNow()
	if not transcript then return end
	-- each message line carries its job's id (Transcript.lua), saved with it
	for i = #(transcript.rows or {}), 1, -1 do
		local row = transcript.rows[i]
		if row.job == job.id and row.fs:IsShown() then return row end
	end
end

-- What a message's header says, derived from its job alone (one source of
-- truth, so a cancel survives a reload)
local WORDS = {
	["cancelled"] = GOOD .. "cancelled|r", ["too late"] = BAD .. "too late: already answered|r",
	["failed"] = BAD .. "failed|r", ["cancelling"] = GREY .. "cancelling...|r",
	["not confirmed"] = BAD .. "cancel not confirmed|r", ["queued"] = GREY .. "queued|r",
}
local function statusOf(job)
	local word, grey = model:StatusOf(job)
	return word and ("  " .. WORDS[word]) or nil, grey
end
local function paint(job)
	local transcript = transcriptNow()
	local row = rowOf(job)
	if not (transcript and row and WC.Transcript.markRow) then return end
	local status, grey = statusOf(job)
	if row.status ~= status or (grey and not row.greyed) then
		row.greyed = row.greyed or grey
		WC.Safely("a row's mark", WC.Transcript.markRow, transcript, row, status, grey)
	end
end

local function cancel(job)
	if not job or not getModel() then return end
	model:CancelJob(job.id)
end
local function sendNow(job)
	if job and getModel() then model:SendNow(job.id) end
end

function WC.Jobs.Running(slot) return getModel() and model:Running(slot) or false end
function WC.Jobs.State(id) local job = getModel() and model:Job(id) return job and job.state end
-- the clip being heard and the run at work in a conversation (JobsModel Work)
function WC.Jobs.Work(slot) if getModel() then return model:Work(slot) end end
-- whole seconds since a wall-clock ms stamp (a job's `since`)
function WC.Jobs.Age(since) return math.max(0, math.floor((wallMs() - (since or wallMs())) / 1000)) end
function WC.Jobs.Apply(inbox) if getModel() then WC.Perf.Call("Jobs apply", model.Apply, model, inbox) end end
-- a numbered line: true to apply it, false when it is held already
function WC.Jobs.Hold(slot, n) if getModel() then return model:Hold(slot, n) end return true end
function WC.Jobs.Mail(jobs) if getModel() then WC.Perf.Call("Jobs mail", model.Mail, model, jobs) end end

-- time passing: the model's retries and settling, in combat too
K.ticker = K.ticker or CreateFrame("Frame")
local ticker = K.ticker
local tickAt = 0
ticker:SetScript("OnUpdate", function(_, dt)
	tickAt = tickAt + dt
	if tickAt < 0.2 then return end
	tickAt = 0
	if getModel() then WC.Perf.Call("Jobs tick", WC.Safely, "jobs Tick", model.Tick, model) end
end)

-- the waiting line (hearing you / working) gets an X at its end; each queued
-- message's own header line in the transcript gets a play and an X
-- one X per clip being heard, cancelling its job
local hearXs = {}
local pairsPool = {}


refresh = function()
	local frame = WC.Companion.window()
	if not frame or not frame.messages then return end
	local now = GetTime()
	local view = WowCompanion_ViewSlot and WowCompanion_ViewSlot() or ""
	if not getModel() then return end
	-- every message line's status comes from its job
	for _, row in ipairs(frame.messages.rows or {}) do
		local job = row.job and jobs[row.job]
		if job and row.fs:IsShown() then
			if not job.row or job.row.released then job.row = row end
			paint(job)
		end
	end
	-- the waiting line: hearing first (the newest thing), else the running request
	-- only a clip still being heard has no line of its own yet: its X sits
	-- on the waiting line; a request being worked on has it on its own line
	-- the clips being heard in view, oldest first; drop ones whose words never
	-- came (the PC drops a clip that held nothing, without a word)
	local heard = model:Hearing(view)
	-- In the chat itself: the states are lines at the end of the conversation,
	-- where the reply will appear: the agent working, then your next clip
	-- being heard.
	local transcript0 = frame.messages
	-- each state laid out as a message: the name and time as a header, what is happening under it
	local ghosts = transcript0.jobsGhosts
	if not ghosts then
		ghosts = {}
		for i = 1, 4 do
			-- the chat's own fonts (Transcript.lua)
			local head = transcript0.content:CreateFontString(nil, "OVERLAY", "WowCompanionChatHead")
			head:SetJustifyH("LEFT")
			local line = transcript0.content:CreateFontString(nil, "OVERLAY", "WowCompanionChatBody")
			line:SetJustifyH("LEFT")
			line:SetWordWrap(false)
			line:SetTextColor(0.6, 0.6, 0.6)
			head:Hide() line:Hide()
			-- each pending line is a turn like any other: its backing and divider
			local band, divider = WC.Transcript.turnBand(transcript0.content, "you")
			band:Hide() divider:Hide()
			ghosts[i] = { head = head, line = line, band = band, divider = divider }
		end
		transcript0.jobsGhosts = ghosts
	end
	local items = {}
	local dots = ("."):rep(math.floor(now * 2) % 4)
	local stamp = "  |cff5c6370" .. date("%H:%M") .. "|r"
	-- the run at work in view (the model's Work): one entry while it runs,
	-- changed in place, holding the ids of every job it ran
	local _, entry = model:Work(view)
	local live = transcript0.live
	if live and (live.slot ~= view or not entry) then
		-- its end word is its jobs' (EndOf); a reply takes the entry's place.
		-- None when the view moved while it still runs: the transcript is redrawn
		local word = live.slot == view and model:EndOf(live.ids)
		if word then
			local ended = word == "answered" and (GREY .. "answered below|r") or WORDS[word]
			transcript0:EndLive(live, ended, word == "answered" or word == "too late")
		end
		transcript0.live, live = nil, nil
	end
	if entry then
		local text
		if entry.away then
			text = GREY .. WC.Link.UNHEARD .. "|r"
		else
			local doing = tostring(entry.text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
			-- a compaction holds the run up until it ends (Agent.lua's context)
			if WC.Companion.compacting(view) then doing = "compacting the conversation" end
			-- the seconds first: a line cut short keeps them, so a long doing never looks stuck
			text = ("%ds  %s%s"):format(WC.Jobs.Age(entry.since), doing, dots)
			local status = model:WorkStatus(view)
			if status then text = WORDS[status] end
		end
		local label = WC.Companion.engineLabel and WC.Companion.engineLabel(view) or "Claude"
		if not live then
			live = transcript0:AddLive("|cffffd100" .. label .. "|r" .. stamp, text)
			live.slot, live.ids, live.label = view, {}, label
			transcript0.live = live
		else
			if live.label ~= label and live.head and live.head.fs then
				live.label = label
				live.head.fs:SetText("|cffffd100" .. label .. "|r" .. stamp)
			end
			transcript0:SetLive(live, text)
		end
		live.held = live.held or {}
		for _, id in ipairs(entry.ids) do
			if not live.held[id] then live.held[id], live.ids[#live.ids + 1] = true, id end
		end
	end
	for _, job in ipairs(heard) do
		if #items >= #ghosts then break end
		local word = job.cancel and (GREY .. "cancelling|r") or ("%ds  hearing you%s"):format(WC.Jobs.Age(job.since), dots)
		items[#items + 1] = { "|cff9ad5ffYou|r" .. stamp, word, hearing = not job.cancel, job = job }
	end
	local base = transcript0.height or 0
	local width = transcript0.Width and transcript0:Width() or 300
	local y = base
	local hearingLines = {}
	for i, g in ipairs(ghosts) do
		local item = items[i]
		if item then
			-- halfway into the gap above, as a turn's backing (Transcript.lua); the first turn at the top
			local top = (i == 1 and not transcript0.turnBand) and 0 or y + math.floor(WC.Transcript.TURN_GAP / 2)
			y = y + WC.Transcript.TURN_GAP
			g.head:ClearAllPoints()
			g.head:SetPoint("TOPLEFT", transcript0.content, "TOPLEFT", WC.Transcript.PAD_X, -y)
			g.head:SetText(item[1])
			g.head:Show()
			g.head.y = y
			y = y + g.head:GetStringHeight() + 3
			g.line:ClearAllPoints()
			g.line:SetPoint("TOPLEFT", transcript0.content, "TOPLEFT", WC.Transcript.PAD_X, -y)
			g.line:SetWidth(math.max(50, width - 2 * WC.Transcript.PAD_X))
			g.line:SetText(item[2])
			g.line:Show()
			y = y + g.line:GetStringHeight()
			WC.Transcript.ownBand(g.band, item[1]:find("You", 1, true) and "you" or "claude")
			g.band:ClearAllPoints()
			g.band:SetPoint("TOPLEFT", transcript0.content, "TOPLEFT", 0, -top)
			g.band:SetPoint("TOPRIGHT", transcript0.content, "TOPRIGHT", 0, -top)
			g.band:SetHeight(y + math.floor(WC.Transcript.TURN_GAP / 2) - top)
			g.divider:ClearAllPoints()
			g.divider:SetPoint("LEFT", g.band, "TOPLEFT", 0, 0)
			g.divider:SetPoint("RIGHT", g.band, "TOPRIGHT", 0, 0)
			g.band:Show() g.divider:Show()
			if item.hearing then hearingLines[#hearingLines + 1] = { head = g.head, job = item.job } end
		else
			g.head:Hide()
			g.line:Hide()
			g.band:Hide() g.divider:Hide()
		end
	end
	local scroll = transcript0.scroll
	local following = scroll:GetVerticalScroll() >= scroll:GetVerticalScrollRange() - 30
	-- a scroll frame only redraws its child's new area when told
	local want = math.max(y, base, 1)
	if math.abs((transcript0.content:GetHeight() or 0) - want) > 0.5 then
		transcript0.content:SetHeight(want)
		scroll:UpdateScrollChildRect()
		if following and y > base then scroll:SetVerticalScroll(scroll:GetVerticalScrollRange()) end
	end
	for i, line in ipairs(hearingLines) do
		local x = hearXs[i]
		if not x then
			x = icon(transcript0.content, "cancel", CANCEL or "Cancel", cancel)
			hearXs[i] = x
		end
		x.job = line.job
		x:ClearAllPoints()
		x:SetPoint("TOPRIGHT", transcript0.content, "TOPLEFT", width - WC.Transcript.PAD_X, -(line.head.y - 3))
		x:SetFrameLevel(transcript0.content:GetFrameLevel() + 5)
		x:Show()
	end
	for i = #hearingLines + 1, #hearXs do
		hearXs[i].job = nil
		hearXs[i]:Hide()
	end
	-- queued messages, on their own lines
	local transcript = frame.messages
	local used = 0
	local runningThere = WC.Jobs.Running(view)
	local heard = model:Heard()
	local list = model:Ordered()
	for _, job in ipairs(list) do
		local row = job.slot == view and job.state == "queued" and not job.cancel
			and rowOf(job)
		if row then
			used = used + 1
			local pair = pairsPool[used]
			if not pair then
				pair = { x = icon(transcript.content, "cancel", CANCEL or "Cancel", cancel),
					go = icon(transcript.content, "now", "Send now", sendNow) }
				pairsPool[used] = pair
			end
			pair.x.job, pair.go.job = job, job
			pair.x:ClearAllPoints()
			pair.x:SetPoint("TOPRIGHT", row.fs, "TOPRIGHT", -4, 3)
			pair.x:SetEnabled(heard)
			pair.x:Show()
			pair.go:ClearAllPoints()
			pair.go:SetPoint("RIGHT", pair.x, "LEFT", -2, 0)
			pair.go:SetEnabled(heard)
			pair.go:SetShown(runningThere and not job.sending)
		end
	end
	-- the request being worked on: an X on its own line, the newest of yours
	-- that is not queued
	local running
	for _, job in ipairs(list) do
		if job.slot == view and job.state == "running" and not job.cancel then running = job end
	end
	-- its own line: every line of yours carries its job (src/requests.rs)
	local runRow = running and rowOf(running)
	if runRow then
		used = used + 1
		local pair = pairsPool[used]
		if not pair then
			pair = { x = icon(transcript.content, "cancel", CANCEL or "Cancel", cancel),
				go = icon(transcript.content, "now", "Send now", sendNow) }
			pairsPool[used] = pair
		end
		pair.x.job = running
		pair.x:ClearAllPoints()
		-- on the thinking line, the work it cancels (on a message already sent
		-- it would read as cancelling the message); the message itself still
		-- carries the tombstone
		local head = transcript0.live and transcript0.live.head
		if head and head.fs:IsShown() then
			pair.x:SetPoint("TOPRIGHT", head.fs, "TOPRIGHT", -4, 3)
		else
			pair.x:SetPoint("TOPRIGHT", runRow.fs, "TOPRIGHT", -4, 3)
		end
		pair.x:SetEnabled(heard)
		pair.x:Show()
		pair.go:Hide()
	end
	for i = used + 1, #pairsPool do
		pairsPool[i].x:Hide()
		pairsPool[i].go:Hide()
	end
	if not scroll.wcJobsHooked then
		scroll.wcJobsHooked = true
		local busy
		scroll:HookScript("OnVerticalScroll", function()
			if busy then return end
			busy = true
			WC.Jobs.Refresh()
			busy = false
		end)
	end
end

-- not re-entered: adding the work's entry adds rows, and rows ask to refresh
local refreshing = false
WC.Jobs.Refresh = function()
	if refreshing then return end
	refreshing = true
	WC.Perf.Call("Jobs refresh", refresh)
	refreshing = false
end

WC.Jobs.Model = getModel


-- Keys while the Chat tab has the controller's focus: square cancels the newest
-- message of the conversation in view, triangle opens the menu. Live only while the UI is
-- focused on our window (Blizzard's FrameControlsManager.isUIFocused and
-- focusedFrame, read, never set): the d-pad and face buttons belong to the
-- cursor then anyway, so nothing of the bars is taken. Set and cleared out of
-- combat only: in a fight the window is the Chat tab's reading alone (WindowKeys.lua).
-- None while the companion is not heard: nothing there would read the press.
local function newest(state)
	local view = WowCompanion_ViewSlot and WowCompanion_ViewSlot() or ""
	if not getModel() or not model:Heard() then return end
	local list = model:Ordered()
	for i = #list, 1, -1 do
		local job = list[i]
		if job.slot == view and not job.cancel
			and (state and job.state == state or (not state and RANK_LIVE[job.state])) then
			return job
		end
	end
end
-- what Send now would send: the newest queued message of the view, only while
-- something there runs (nothing to interrupt otherwise) and no press is pending
local function sendable()
	local job = newest("queued")
	if job and not job.sending and model:Running(job.slot) then return job end
end
local cancelKey = _G.WCJobsCancelKey or CreateFrame("Button", "WCJobsCancelKey", UIParent)
cancelKey:RegisterForClicks("AnyDown")
cancelKey:SetScript("OnClick", function()
	local w = WC.Companion.window()
	if w and (w.currentTab or 1) == 1 and WC.IsFocused(w) and not WC.Mouse()
		and not WC.InCombat() and not WC.ConvMenu.Open() and not (WC.Panel and WC.Panel.Entered()) then cancel(newest()) end
end)
function WC.Jobs.CancelNewest() cancel(newest()) end
function WC.Jobs.Sendable() return sendable() ~= nil end
function WC.Jobs.SendNow()
	local job = sendable()
	if job then sendNow(job) end
end
local keyOwner = _G.WCJobsKeys or CreateFrame("Frame", "WCJobsKeys", UIParent)
local bound = nil
local elapsed = 0
local lastTab, lastKeys
local keysUpdate
local keysTimed = WC.Perf.Wrap("Jobs keys", function() keysUpdate() end)
-- the legend's one order, whatever page gives the keys: cross, circle, square, triangle, the
-- sticks, the d-pad
local LEGEND_ORDER = { PAD1 = 1, PAD2 = 2, PAD3 = 3, PAD4 = 4, PADLSTICK = 5, PADRSTICK = 6,
	DIRPADVERTICAL = 7, DIRPADHORIZONTAL = 8 }
local function inOrder(parts)
	for i, pr in ipairs(parts) do pr.at = i end
	table.sort(parts, function(a, b)
		local x, y = LEGEND_ORDER[a[1]] or 9, LEGEND_ORDER[b[1]] or 9
		if x ~= y then return x < y end
		return a.at < b.at
	end)
	return parts
end
-- Chat owns cross (into the panel, named by its title), Cancel and More while it has focus.
local function chatParts(cross, cancel, menu)
	local parts = {}
	if cross then parts[#parts + 1] = { "PAD1", cross } end
	if cancel then parts[#parts + 1] = { "PAD3", "Cancel" } end
	if menu then parts[#parts + 1] = { "PAD4", "More" } end
	return parts
end
keyOwner:SetScript("OnUpdate", function(_, dt)
	elapsed = elapsed + dt
	-- a tab change, or the page's keys reading differently (a row moved onto, a place entered),
	-- redraws at once; otherwise five times a second
	local frame = WC.Companion.window()
	local tab = frame and WC.PanelShown(frame) and frame.currentTab or 0
	local keys = ""
	if tab ~= 0 then
		local said = {}
		for i, pr in ipairs(WC.Window.KeyPrompts(frame)) do said[i] = pr[1] .. pr[2] end
		keys = table.concat(said, "|")
	end
	if elapsed < 0.2 and tab == lastTab and keys == lastKeys then return end
	lastTab, lastKeys = tab, keys
	elapsed = 0
	if WC.InCombat() then
		-- Close drawer if controller focus left the window (matches out-of-combat behavior),
		-- and render the active combat-capable tab's real prompts without touching override bindings
		-- (focusBinder owns combat bindings). Circle is always Back in combat; Minus closes.
		local anyTab = frame and (WC.Mouse() and frame:IsShown() or WC.IsFocused(frame)) or false
		if WC.ConvMenu and WC.ConvMenu.Open() and not anyTab then WC.ConvMenu.Close() end
		local legend = frame and tab ~= 0 and frame.jobsLegend
		if legend then
			local parts = {}
			if not WC.Mouse() and WC.IsFocused(frame) and not (WC.ConvMenu and WC.ConvMenu.Open()) then
				local panelEntered = WC.Panel and WC.Panel.Entered()
				local panelOpen = WC.Panel and WC.Panel.IsOpen()
				if tab == 1 and not panelEntered then
					local crossWord = panelOpen and WC.Panel.Title() or nil
					parts = chatParts(crossWord, newest(), true)
				end
				for _, prompt in ipairs(WC.Window.KeyPrompts(frame)) do parts[#parts + 1] = prompt end
				parts = inOrder(parts)
			end
			local meters = frame.usageMeters
			local taken = meters and meters:IsShown() and (meters:GetWidth() + 4) or 0
			local room = frame:GetWidth() - 37 - (WC.Style.HEAD_PAD + 6) - taken
			legend.foot:SetWidth(math.max(1, legend.legend:Set(parts, room)))
			legend.foot:SetShown(#parts > 0)
		end
		return
	end
	keysTimed()
end)
keysUpdate = function()
	local window = WC.Companion.window()
	local mouse = WC.Mouse()
	local anyTab = window and (mouse and window:IsShown() or WC.IsFocused(window)) or false
	local panelEntered = WC.Panel and WC.Panel.Entered()
	local panelOpen = WC.Panel and WC.Panel.IsOpen()
	local focused = anyTab and (window.currentTab or 1) == 1 and not panelEntered
	local crossWord = focused and panelOpen and WC.Panel.Title() or nil
	-- the window's menu (ConvMenu.lua): open, it has the pad
	local menuOpen = WC.ConvMenu and WC.ConvMenu.Open()
	-- the menu lives only while the window has the pad (with the mouse, while it
	-- is open): focus gone (the chat box, another window) closes it, as any menu
	-- closes when it is left; left open, the focus coming back took the d-pad and
	-- the menu was dead
	if menuOpen and not anyTab then
		WC.ConvMenu.Close()
		menuOpen = false
	end
	-- the legend: what square and triangle do right now, shown only while
	-- they work
	if window then
		-- the one legend, every page's keys (WC.Style.Legend) in the panel's bottom strip,
		-- at the window's right, where Blizzard's panels keep their buttons, centred in the
		-- strip between the wells and the rim (Window.lua), clear of the size grip
		if not window.jobsLegend then
			local foot = WC.ChildFrame("Frame", window)
			foot:SetHeight(WC.Style.LEGEND.box)
			foot:SetPoint("RIGHT", window, "BOTTOMRIGHT", -37, WC.Window.FOOT_MID)
			window.jobsLegend = { foot = foot, legend = WC.Style.Legend(foot, 0, 0) }
		end
		local parts = chatParts(not menuOpen and crossWord, focused and not menuOpen and newest(), focused and not menuOpen)
		-- a settings row under the cursor, on any tab (WC.RowStop binds the keys)
		local adjust = WC.RowPrompt(window)
		if adjust then parts[#parts + 1] = adjust end
		if anyTab and not menuOpen then
			for _, prompt in ipairs(WC.Window.KeyPrompts(window)) do parts[#parts + 1] = prompt end
		end
		parts = inOrder(parts)
		if mouse then parts = {} end
		local legend = window.jobsLegend
		local meters = window.usageMeters
		local taken = meters and meters:IsShown() and (meters:GetWidth() + 4) or 0
		local room = window:GetWidth() - 37 - (WC.Style.HEAD_PAD + 6) - taken
		legend.foot:SetWidth(math.max(1, legend.legend:Set(parts, room)))
		legend.foot:SetShown(#parts > 0)
	end
	-- what is bound follows what the legend shows; rebound only on a change
	local chat = focused and not mouse and not menuOpen
	local cancel = chat and newest()
	local want = chat and ("chat" .. (cancel and "cancel" or ""))
	if want ~= bound then
		if chat then
			local map = { PAD4 = WC.ConvMenu.BUTTON }
			if cancel then map.PAD3 = "WCJobsCancelKey" end
			WC.Keys("jobs", map)
		else
			WC.Keys("jobs", nil)
		end
		bound = want
	end
end
-- Release out-of-combat Chat bindings at combat Activating (before lockdown); focusBinder takes over.
WC.Module("JobsKeys"):On("COMBAT_CHANGED", function(inCombat)
	if inCombat then
		WC.Keys("jobs", nil)
		bound = nil
	end
	lastKeys = nil
end)

-- a press being held on a tool page (ToolPage.lua's hold button: the bus's LEGEND_HOLD, its seconds;
-- nil at the release): the legend's press-and-hold ring fills meanwhile (Style.Legend's Hold)
WC.Module("LegendHold"):On("LEGEND_HOLD", function(seconds)
	local frame = WC.Companion.window()
	local legend = frame and frame.jobsLegend
	if legend then legend.legend:Hold(seconds) end
end)
