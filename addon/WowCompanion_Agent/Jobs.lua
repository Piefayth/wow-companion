-- Your messages while something can still be done to them, their controls on
-- the lines that already say so, gone once nothing can be done: the waiting line (hearing
-- you, working) and each queued message's header. Reachable with the cursor:
--   hearing: Cancel (the words are dropped when they arrive)
--   queued:  Send now (ends the running request so this one starts), Cancel
--   working: Cancel (ends the agent)
-- Commands use Link's command sink. Mail owns job transitions. Stream paints
-- only the existing live strings and never rebuilds controls or changes focus.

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
		demand = function(running) WC.Send("STREAM_DEMAND", running) end,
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
WC.Module("Jobs"):On("COMPANION_HEARD", function(heard)
	if not model then return end
	if not heard then model:Preview(nil) end
	model:changed()
end)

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
	local frame = WC.Companion.built()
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

-- A dirty snapshot only changes the three reserved strings and the panel caption.
local phases = { [0] = "Starting", "Thinking", "Working", "Helper", "Writing", "Compacting", "Continuing", "Finishing", "Problem" }
local tools = { "Read", "Search", "Web", "Command", "Edit", "Helper", "Tool" }

local function caption(slot, text)
	if WC.Panel and WC.Panel.SetRunCaption then WC.Panel.SetRunCaption(slot, text) end
end

local deferred
local function blocked()
	if not InCombatLockdown() then return false end
	if not deferred then
		deferred = true
		WC.AfterCombat(function()
			deferred = nil
			WC.Jobs.Refresh()
		end)
	end
	return true
end

function WC.Jobs.PaintPreview(slot)
	if blocked() then return end
	local t = transcriptNow()
	if not t or t.batching or not t.scroll:IsVisible() then return end
	local live = t.live
	if not live or live.slot ~= slot then caption(slot, nil) return end
	local v = getModel() and model.views[slot]
	local status = live.status
	if not v or status then
		caption(slot, nil)
		t:SetLive(live, status or live.fallback)
		live.head.fs:SetText(live.header)
		live.painted = nil
		return
	end
	local age = WC.Jobs.Age(live.since)
	if live.painted == v.revision and live.round == v.round and live.attempt == v.attempt
		and live.age == age and live.width == live.line.fs:GetWidth() then return end
	live.width = live.line.fs:GetWidth()
	live.painted, live.round, live.attempt, live.age = v.revision, v.round, v.attempt, age
	local parts = { live.header, age .. "s", v.phase == 2 and v.caption == "Activity" and "Activity" or phases[v.phase] }
	if v.tool > 0 then parts[#parts + 1] = tools[v.tool] end
	if v.active_tools > 0 then parts[#parts + 1] = v.active_tools .. (v.active_tools == 1 and " tool" or " tools") end
	if v.active_helpers > 0 then parts[#parts + 1] = v.active_helpers .. (v.active_helpers == 1 and " helper" or " helpers") end
	local body = v.preview ~= "" and v.preview or v.detail
	t:SetLive(live, body, table.concat(parts, "  "), v.omitted)
	caption(slot, v.caption)
end

function WC.Jobs.Preview(view)
	if not getModel() or not model:Preview(view) then return end
	WC.Jobs.PaintPreview(view and view.slot or WowCompanion_ViewSlot())
end

function WC.Jobs.RunCaption(slot)
	local t = transcriptNow()
	local live = t and t.live
	local view = live and live.slot == slot and live.painted and model and model.views[slot]
	return view and view.caption
end

function WC.Jobs.Invalidate(slot)
	if getModel() then model.views[slot] = nil end
	caption(slot, nil)
end

local hearXs = {}
local pairsPool = {}


refresh = function()
	local frame = WC.Companion.built()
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
	if live and (live.slot ~= view or not entry or live.lead and entry.lead and live.lead ~= entry.lead) then
		local word = live.slot == view and model:EndOf(live.ids)
		caption(live.slot, nil)
		transcript0:EndLive(live, WORDS[word], not word or word == "answered" or word == "too late")
		live = nil
	end
	if entry then
		if not live then
			live = transcript0:AddLive("", "")
			live.slot, live.stamp = view, stamp
			transcript0.live = live
		end
		local label = WC.Companion.engineLabel and WC.Companion.engineLabel(view) or "Claude"
		local header = "|cffffd100" .. label .. "|r" .. live.stamp
		if header ~= live.header then live.painted = nil end
		live.header, live.ids, live.lead, live.since = header, entry.ids, entry.lead, entry.since
		local status = model:WorkStatus(view)
		live.status = entry.away and (GREY .. WC.Link.UNHEARD .. "|r") or WORDS[status]
			or WC.Companion.compacting(view) and "compacting the conversation"
		local leader = model:Job(entry.lead)
		local doing = leader and leader.text or (not entry.view and entry.text) or "thinking"
		live.fallback = ("%ds  %s"):format(WC.Jobs.Age(entry.since), doing:gsub("[\r\n]", " "):gsub("|", "||"))
		WC.Jobs.PaintPreview(view)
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
	local following = scroll:GetVerticalScroll() >= scroll:GetVerticalScrollRange() - 4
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
	local t = transcriptNow()
	if refreshing or t and (t.batching or t.deferred or t.holding) or blocked() then return end
	refreshing = true
	WC.Perf.Call("Jobs refresh", refresh)
	refreshing = false
end

WC.Jobs.Model = getModel


-- Chat's job actions and the window's controller legend: WindowKeys.lua binds the keys
-- (square cancels the newest live message via CancelNewest/CancelLabel, triangle opens
-- ConvMenu.More) in free play and combat alike; this file draws the footer legend from
-- WC.Window.KeyPrompts(window) whenever the active tab or its prompts change.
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
function WC.Jobs.CancelNewest() cancel(newest()) end
function WC.Jobs.CancelLabel() return newest() and "Cancel" or nil end
function WC.Jobs.Sendable() return sendable() ~= nil end
function WC.Jobs.SendNow()
	local job = sendable()
	if job then sendNow(job) end
end
local keyOwner = _G.WCJobsKeys or CreateFrame("Frame", "WCJobsKeys", UIParent)
local elapsed = 0
local lastTab, lastKeys
local legendUpdate
local legendTimed = WC.Perf.Wrap("Jobs keys", function() legendUpdate() end)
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
keyOwner:SetScript("OnUpdate", function(_, dt)
	elapsed = elapsed + dt
	-- a tab change, focus move (Log <-> Panel), or prompts reading differently redraws at once;
	-- otherwise five times a second
	local frame = WC.Companion.built()
	local panel = WC.Panel and WC.Panel.Frame and WC.Panel.Frame()
	local tab = frame and WC.PanelShown(frame) and frame.currentTab or 0
	local keys = ""
	if tab ~= 0 then
		local said = { (panel and panel:IsShown() and WC.IsFocused(panel)) and "P" or "W" }
		for _, pr in ipairs(WC.Window.KeyPrompts(frame)) do said[#said + 1] = pr[1] .. pr[2] end
		keys = table.concat(said, "|")
	end
	if elapsed < 0.2 and tab == lastTab and keys == lastKeys then return end
	lastTab, lastKeys = tab, keys
	elapsed = 0
	legendTimed()
end)
legendUpdate = function()
	local window = WC.Companion.built()
	if not window then return end
	local panel = WC.Panel and WC.Panel.Frame and WC.Panel.Frame()
	local mouse = WC.Mouse()
	local panelFocused = not mouse and panel ~= nil and panel:IsShown() and WC.IsFocused(panel)
	local anyTab = mouse and window:IsShown() or WC.IsFocused(window) or panelFocused
	local menuOpen = WC.ConvMenu and WC.ConvMenu.Open()
	if menuOpen and not anyTab then
		WC.ConvMenu.Close()
		menuOpen = false
	end
	if not window.jobsLegend then
		local foot = WC.ChildFrame("Frame", window, true)
		foot:SetHeight(WC.Style.LEGEND.box)
		foot:SetPoint("RIGHT", window, "BOTTOMRIGHT", -37, WC.Window.FOOT_MID)
		WC.MarkIgnored(foot)
		window.jobsLegend = { foot = foot, legend = WC.Style.Legend(foot, 0, 0) }
	end
	local parts = {}
	if not mouse and anyTab and not menuOpen then
		for _, prompt in ipairs(WC.Window.KeyPrompts(window)) do parts[#parts + 1] = prompt end
		parts = inOrder(parts)
	end
	local legend = window.jobsLegend
	local meters = window.usageMeters
	local taken = meters and meters:IsShown() and (meters:GetWidth() + 4) or 0
	local room = window:GetWidth() - 37 - (WC.Style.HEAD_PAD + 6) - taken
	legend.foot:SetWidth(math.max(1, legend.legend:Set(parts, room)))
	legend.foot:SetShown(#parts > 0)
end
WC.Module("JobsKeys"):On("COMBAT_CHANGED", function() lastKeys = nil end)

-- a press being held on a tool page or panel (the bus's LEGEND_HOLD, its seconds;
-- nil at the release): the legend's press-and-hold ring fills meanwhile (Style.Legend's Hold)
WC.Module("LegendHold"):On("LEGEND_HOLD", function(seconds)
	local frame = WC.Companion.built()
	local legend = frame and frame.jobsLegend
	if legend then legend.legend:Hold(seconds) end
end)
