-- Your messages while something can still be done to them, their controls on
-- the lines that already say so, gone once nothing can be done: the waiting line (hearing
-- you, working) and each queued message's header. Reachable with the cursor:
--   hearing: Cancel (the words are dropped when they arrive)
--   queued:  Send now (ends the running request so this one starts), Cancel
--   working: Cancel (ends the agent)
-- Commands use Link's command sink. Mail owns job transitions. Stream paints
-- the active job entry and slot-owned live panels.

local K = WC.Kept("Agent/Jobs")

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
	if not WC.AgentStore.Ready() or not WC.JobsModel then return nil end
	model = WC.JobsModel.new({
		now = nowMs,
		wall = wallMs,
		heard = function() return not WC.Link.Unheard() end,
		command = command,
		audit = audit,
		store = WC.AgentStore.Table("jobModel"),
		lines = WC.AgentStore.Table("lines"),
		resync = function() WC.Stream.Resync() end,
		changed = function(turn) WC.Send("JOBS_CHANGED", turn) end,
	})
	return model
end

local RANK_LIVE = { hearing = true, queued = true, running = true }
-- states a job reaches once its turn has begun
local RANK_TURN = { running = true, answered = true, failed = true }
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
	return WC.Transcript and WC.Transcript.Current and WC.Transcript.Current() or nil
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
local function paint(transcript, row, job)
	local status, grey = statusOf(job)
	if row.status ~= status or (grey and not row.greyed) then
		row.greyed = row.greyed or grey
		WC.Safely("a row's mark", WC.Transcript.markRow, transcript, row, status, grey)
	end
end

-- a running job's cancel freezes its conversation's panel at the press (Panel.lua P.Freeze)
local function cancel(job)
	if not job or not getModel() then return end
	if job.state == "running" and WC.Panel and WC.Panel.Freeze then WC.Panel.Freeze(job.slot, job.id) end
	model:CancelJob(job.id)
end
-- a later job's turn starting in a frozen conversation lifts its panel's freeze: one
-- turn runs at a time, so the cancelled one writes nothing more by then
local function thaw()
	if not (WC.Panel and WC.Panel.Frozen) or not getModel() then return end
	for _, job in ipairs(model:Ordered()) do
		local frozen = WC.Panel.Frozen(job.slot)
		if frozen and job.id > frozen and RANK_TURN[job.state] then WC.Panel.Thaw(job.slot) end
	end
end
WC.Module("JobsPanelThaw"):On("JOBS_CHANGED", thaw)
-- a panel's page is live while its job runs (Panel.lua)
if WC.Panel and WC.Panel.SetRunning then
	WC.Panel.SetRunning(function(id)
		local job = getModel() and model:Job(id)
		return job and job.state == "running" or false
	end)
end
local function sendNow(job)
	if job and getModel() then model:SendNow(job.id) end
end

function WC.Jobs.Running(slot) return getModel() and model:Running(slot) or false end
-- the clip being heard and the run at work in a conversation (JobsModel Work)
function WC.Jobs.Work(slot) if getModel() then return model:Work(slot) end end
-- whole seconds since a wall-clock ms stamp (a job's `since`)
function WC.Jobs.Age(since) return math.max(0, math.floor((wallMs() - (since or wallMs())) / 1000)) end
function WC.Jobs.Apply(inbox) getModel():Apply(inbox) end
function WC.Jobs.Mail(jobs) getModel():Mail(jobs) end

-- time passing: the model's retries and settling, in combat too
K.ticker = K.ticker or CreateFrame("Frame")
local ticker = K.ticker
local tickAt = 0
ticker:SetScript("OnUpdate", function(_, dt)
	tickAt = tickAt + dt
	if tickAt < 0.2 then return end
	tickAt = 0
	if not getModel() then return end
	WC.Perf.Call("Jobs tick", WC.Safely, "jobs Tick", model.Tick, model)
	-- Keep the active clock and hearing dots moving between deliveries.
	local t = transcriptNow()
	if t and (t.live or (t.pending or 0) > 0) and t.clock ~= math.floor(GetTime() * 2) then
		WC.Jobs.Refresh()
	end
end)

-- Activity and chat advance independently, even during a tool call.
local phases = { [0] = "Starting", "Thinking", "Working", "Working", "Writing", "Compacting", "Continuing", "Finishing", "Problem" }

function WC.Jobs.PaintPreview(slot)
	local t = transcriptNow()
	if not t or not t.scroll:IsVisible() then return end
	local live = t.live
	if not live or live.slot ~= slot then return end
	local v = getModel() and model.views[slot]
	local leader = model:Job(live.lead)
	local details = leader and not leader.cancel and leader.details
	local reply = leader and leader.reply
	local body = reply and reply.text or ""
	if not v or live.status then
		t:SetLive(live, live.status or live.fallback, live.header, body, reply and reply.omitted, nil, details)
		return
	end
	local age = WC.Jobs.Age(live.since)
	local parts = { live.header, age .. "s", v.phase == 2 and v.caption == "Activity" and "Activity" or phases[v.phase] }
	local detail = v.detail ~= "" and v.detail or v.caption
	if v.active_helpers > 0 and v.phase < 6 then
		local count = v.active_helpers .. (v.active_helpers == 1 and " helper" or " helpers")
		if v.phase == 3 then
			parts[3] = count .. " working"
			local step = v.steps[1]
			if step and step.tool == 6 and step.status == 1 then
				detail = step.label .. (step.child and (" · " .. step.child) or "")
			end
		else
			parts[4] = count
		end
	end
	if v.active_tools > v.active_helpers and v.phase < 6 then parts[#parts + 1] = v.active_tools .. " active" end
	if v.total_steps > 0 then parts[#parts + 1] = v.total_steps .. (v.total_steps == 1 and " step" or " steps") end
	t:SetLive(live, detail, table.concat(parts, "  ·  "), body, reply and reply.omitted, v, details)
end

function WC.Jobs.Preview(view)
	if not getModel() or not model:Preview(view) or view and view.kind == 2 then return end
	WC.Jobs.PaintPreview(view and view.slot or WowCompanion_ViewSlot())
end

function WC.Jobs.Invalidate(slot)
	if getModel() then
		-- A phase change may leave only the leader's step history.
		for _, job in pairs(model.jobs) do
			if job.slot == slot and job.id == job.lead and job.state == "running" then model:Drop(job) end
		end
	end
end

local hearXs = {}
local pairsPool = {}

local function refresh(transcript, view, turn)
	transcript.clock = math.floor(GetTime() * 2)
	local _, entry = model:Work(view)
	local live = transcript.live
	if live and (live.slot ~= view or not entry or live.lead and entry.lead and live.lead ~= entry.lead) then
		local word = live.slot == view and model:EndOf(live.ids)
		local final = turn and turn.slot == view and turn.text
		transcript:EndLive(live, final or WORDS[word], final or not word or word == "answered" or word == "too late")
		live = nil
	end
	transcript:AppendHistory(view)
	local rows = {}
	for _, row in ipairs(transcript.rows) do
		local job = row.job and model:Job(row.job)
		if job then
			rows[job.id] = row
			paint(transcript, row, job)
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
	-- each state laid out as a message: the name and time as a header, what is happening under it
	local ghosts = transcript.jobsGhosts
	if not ghosts then
		-- All pending turns are the player's. Their shared stone fills
		-- the clip even after the last hearing line has been removed.
		local foot = WC.ChildFrame("Frame", transcript.content, true)
		foot:SetClipsChildren(true)
		foot:Hide()
		local band, divider = WC.Transcript.turnBand(foot, "you")
		band:SetAllPoints(foot)
		ghosts = { foot = foot, band = band }
		for i = 1, 4 do
			-- the chat's own fonts (Transcript.lua)
			local head = foot:CreateFontString(nil, "OVERLAY", "WowCompanionChatHead")
			head:SetJustifyH("LEFT")
			local line = foot:CreateFontString(nil, "OVERLAY", "WowCompanionChatBody")
			line:SetJustifyH("LEFT")
			line:SetWordWrap(false)
			line:SetTextColor(0.6, 0.6, 0.6)
			head:Hide() line:Hide()
			if i > 1 then divider = WC.ScrollBar.Divider(foot) end
			divider:Hide()
			ghosts[i] = { head = head, line = line, divider = divider }
		end
		transcript.jobsGhosts = ghosts
	end
	local items = {}
	local dots = ("."):rep(transcript.clock % 4)
	local stamp = "  |cff5c6370" .. date("%H:%M") .. "|r"
	if entry then
		if not live then
			live = transcript:AddLive("", "")
			live.slot, live.stamp = view, stamp
		end
		local label = WC.AgentStore.EngineLabel(view)
		local header = "|cffffd100" .. label .. "|r" .. live.stamp
		live.header, live.ids, live.lead, live.since = header, entry.ids, entry.lead, entry.since
		local status = model:WorkStatus(view)
		live.status = entry.away and (GREY .. WC.Link.UNHEARD .. "|r") or WORDS[status]
		local leader = model:Job(entry.lead)
		local doing = leader and leader.text or (not entry.view and entry.text) or "thinking"
		live.fallback = WC.AgentStore.Compacting(view) and "compacting the conversation"
			or ("%ds  %s"):format(WC.Jobs.Age(entry.since), doing:gsub("[\r\n]", " "):gsub("|", "||"))
		WC.Jobs.PaintPreview(view)
	end
	for _, job in ipairs(heard) do
		if #items >= #ghosts then break end
		local word = job.cancel and (GREY .. "cancelling|r") or ("%ds  hearing you%s"):format(WC.Jobs.Age(job.since), dots)
		items[#items + 1] = { "|cff9ad5ffYou|r" .. stamp, word, hearing = not job.cancel, job = job }
	end
	local width = transcript.Width and transcript:Width() or 300
	local y = 0
	local hearingLines = {}
	local visible = math.min(#items, #ghosts)
	for i = 1, math.max(visible, ghosts.used or 0) do
		local g = ghosts[i]
		local item = items[i]
		if item then
			g.divider:SetPoint("LEFT", ghosts.foot, "TOPLEFT", 0, -y)
			g.divider:SetPoint("RIGHT", ghosts.foot, "TOPRIGHT", 0, -y)
			g.divider:SetShown(i > 1 or #transcript.rows > 0)
			y = y + WC.Transcript.HALF_GAP
			g.head:ClearAllPoints()
			g.head:SetPoint("TOPLEFT", ghosts.foot, "TOPLEFT", WC.Transcript.PAD_X, -y)
			g.head:SetText(item[1])
			g.head:Show()
			g.head.y = y
			y = y + g.head:GetStringHeight() + 3
			g.line:ClearAllPoints()
			g.line:SetPoint("TOPLEFT", ghosts.foot, "TOPLEFT", WC.Transcript.PAD_X, -y)
			g.line:SetWidth(math.max(50, width - 2 * WC.Transcript.PAD_X))
			g.line:SetText(item[2])
			g.line:Show()
			y = y + g.line:GetStringHeight() + WC.Transcript.HALF_GAP
			if item.hearing then hearingLines[#hearingLines + 1] = { head = g.head, job = item.job } end
		else
			g.head:Hide()
			g.line:Hide()
			g.divider:Hide()
		end
	end
	ghosts.used = visible
	transcript:SetPending(y)
	for i, line in ipairs(hearingLines) do
		local x = hearXs[i]
		if not x then
			x = icon(ghosts.foot, "cancel", CANCEL or "Cancel", cancel)
			hearXs[i] = x
		end
		x.job = line.job
		x:ClearAllPoints()
		x:SetPoint("TOPRIGHT", ghosts.foot, "TOPLEFT", width - WC.Transcript.PAD_X, -(line.head.y - 3))
		x:SetFrameLevel(transcript.content:GetFrameLevel() + 5)
		x:Show()
	end
	for i = #hearingLines + 1, hearXs.used or 0 do
		hearXs[i].job = nil
		hearXs[i]:ClearAllPoints()
		hearXs[i]:Hide()
	end
	hearXs.used = #hearingLines
	-- queued messages, on their own lines
	local used = 0
	local runningThere = WC.Jobs.Running(view)
	local heard = model:Heard()
	local list = model:Ordered()
	for _, job in ipairs(list) do
		local row = job.slot == view and job.state == "queued" and not job.cancel
			and rows[job.id]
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
	-- The live header owns its X, even if the original request has scrolled out of history.
	local running
	for _, job in ipairs(list) do
		if job.slot == view and job.state == "running" and not job.cancel then running = job end
	end
	if live then
		transcript:SetCancel(live.head, running, heard, function()
			return icon(transcript.content, "cancel", CANCEL or "Cancel", cancel)
		end)
	end
	for i = used + 1, pairsPool.used or 0 do
		local pair = pairsPool[i]
		pair.x.job, pair.go.job = nil, nil
		pair.x:ClearAllPoints()
		pair.x:Hide()
		pair.go:ClearAllPoints()
		pair.go:Hide()
	end
	pairsPool.used = used
end

-- A hidden or locked view catches up from the saved history and current jobs.
-- Keep only the request to repaint, never a queue of old display lines.
function WC.Jobs.Refresh(turn)
	local t = transcriptNow()
	if not t or not t.holding and not t.scroll:IsVisible() or not getModel() then return end
	if InCombatLockdown() and not t.holding then
		if not t.waiting then
			t.waiting = true
			WC.AfterCombat(function()
				t.waiting = nil
				WC.Jobs.Refresh()
			end)
		end
		return
	end
	local view = WowCompanion_ViewSlot()
	local history = WC.AgentStore.Log()
	local rebuild = t.batching or t.last and history[t.last] ~= t.entry
	if rebuild then
		t:SavePosition(view)
		t:Hold(true)
		t:Clear()
	end
	if not t.holding then t:Batch(true) end
	refresh(t, view, turn)
	if rebuild then t:Hold(false, view) else t:Batch(false) end
end

local jobTranscript = WC.Module("JobTranscript")
jobTranscript:On("JOBS_CHANGED", WC.Jobs.Refresh)
jobTranscript:On("TRANSCRIPT_SHOW", WC.Jobs.Refresh)

WC.Jobs.Model = getModel

-- Chat's actions target the newest eligible job in the selected conversation.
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
-- A hold belongs to the message and action shown at button-down. A
-- pickup, a new clip or a finished reply must not inherit that press.
local cancelHold
function WC.Jobs.ResetCancel()
	if not cancelHold then return end
	cancelHold = nil
	WC.Send("LEGEND_HOLD", nil)
end
local function cancelTarget()
	local job = newest()
	if cancelHold and (not job or job.id ~= cancelHold.id or job.state ~= cancelHold.state or job.slot ~= cancelHold.slot) then
		WC.Jobs.ResetCancel()
	end
	return job
end
function WC.Jobs.CancelPress(down)
	local job = cancelTarget()
	if down then
		if not job or cancelHold then return end
		cancelHold = { id = job.id, slot = job.slot, state = job.state, at = GetTime(), need = WC.HOLD }
		WC.Send("LEGEND_HOLD", WC.HOLD)
	elseif cancelHold then
		local ready = WC.Style.Held(cancelHold, GetTime())
		WC.Jobs.ResetCancel()
		if ready then cancel(job) end
	end
end
function WC.Jobs.CancelPrompt()
	if not cancelTarget() then return end
	local full = cancelHold and WC.Style.Held(cancelHold, GetTime())
	return { "PAD3", full and WC.Style.RELEASE or "Hold to cancel", true,
		lit = full, rest = full and "Hold to cancel" or nil }
end
WC.Module("JobCancel"):On("JOBS_CHANGED", function()
	if cancelHold then cancelTarget() end
end)
function WC.Jobs.Sendable() return sendable() ~= nil end
function WC.Jobs.SendNow()
	local job = sendable()
	if job then sendNow(job) end
end
