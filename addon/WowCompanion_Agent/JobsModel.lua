-- The window's model of your messages, pure: no frames, no timers, no game
-- calls. Everything it needs comes in as `deps`, so tools/test_jobs.py runs it
-- under Lua 5.1 against thousands of random schedules (delivery reordered,
-- repeated, dropped) and checks its invariants (needs lupa). Jobs.lua draws from it.
--
-- Only Mail advances jobs. A stream only paints a known leader's reply.
-- The design (docs/proposals/ledger.md, conversation-sync.md):
-- * Job states are a join-semilattice: hearing < queued < running < an end,
--   the first end wins. A message's state is taken only when it ranks higher.
--   Any order or repetition of delivery converges (a state-based CRDT).
-- * Every identity comes from the PC: a clip is named by its job id the moment
--   it is let go (`heard`), so a cancel names the job, exactly, like any other.
-- * Conversation lines are numbered per conversation; each is applied once,
--   whether it came in a slot or from the mailbox at load.
-- * The window predicts only your own presses (a cancel, a send now): retried
--   until the job moves, and settled to an honest "not confirmed" if it never does.
-- * A live state (hearing, queued, running) and its progress are the PC's truth only
--   while a companion is there to keep them: shown live, and pressed, only while it
--   is heard (`heard`). Unheard (a crashed PC, a closed companion, a load before its
--   first pulse), a conversation's live jobs are one `away` work (Work), no press is
--   taken and no retry spent; an end still shows, being the end.
--
-- deps: now() ms (monotonic); wall() unix ms; heard() whether the companion is
-- heard (its heartbeat, Link's Status.lua); command(verb, slot, id);
-- audit(what, slot, detail); store (kept across
-- reloads: its jobs); lines (kept across reloads: WowCompanionAgentDB.lines); changed().

local M = {}
M.__index = M

local RANK = { hearing = 0, queued = 1, running = 2, answered = 3, cancelled = 3, failed = 3 }
M.RANK = RANK
local RETRY_MS, TRIES = 4000, 3

function M.new(deps)
	local m = setmetatable({ deps = deps, jobs = {}, views = {}, drafts = {}, running = 0 }, M)
	-- both are saved tables the caller owns: a table made here would be lost at
	-- the next reload, and every line in the mailbox applied again
	local store = assert(deps.store, "JobsModel: no store")
	m.store = store
	store.jobs = store.jobs or {}
	m.lines = assert(deps.lines, "JobsModel: no lines")
	local cutoff = deps.wall() - 86400000
	for id, e in pairs(store.jobs) do
		if type(id) ~= "number" or id < cutoff or type(e) ~= "table" or not RANK[e.state] then
			store.jobs[id] = nil
		else
			m.jobs[id] = { id = id, slot = e.slot or "", state = e.state, asked = e.asked, at = deps.now(),
				since = e.since, text = e.text, lead = e.lead, attempt = e.attempt,
				mailRound = e.mailRound, mailRevision = e.mailRevision }
			if e.state == "running" then
				m.running = m.running + 1
				if id == e.lead and e.attempt then
					m.jobs[id].reply, m.jobs[id].details = e.reply, e.details
				end
			end
		end
	end
	if deps.demand then deps.demand(m.running > 0) end
	return m
end

function M:audit(what, slot, detail) if self.deps.audit then self.deps.audit(what, slot, detail) end end
function M:changed(turn)
	if self.membership then
		self.membership = nil
		if self.deps.demand then self.deps.demand(self.running > 0) end
	end
	if self.deps.changed then self.deps.changed(turn) end
end

-- Keep only what can be read as history. A reload cannot restore a live
-- headline, control, panel, or a prefix to append wire deltas to.
function M:save(job)
	local d = job.details
	self.store.jobs[job.id] = { slot = job.slot, state = job.state, asked = job.asked or nil,
		since = job.since, text = job.text, lead = job.lead, attempt = job.attempt,
		mailRound = job.mailRound, mailRevision = job.mailRevision, reply = job.reply,
		details = d and d.total_steps > 0 and { round = d.round, revision = d.revision,
			total_steps = d.total_steps, steps = d.steps } or nil }
end

-- the one way a job's state changes
function M:advance(id, slot, state)
	if not id or not RANK[state] then return false end
	local job = self.jobs[id]
	if job and (slot and job.slot ~= slot or RANK[job.state] >= RANK[state]) then return false end
	if not job then
		job = { id = id, slot = slot or "", at = self.deps.now() }
		self.jobs[id] = job
	end
	if job.state == "running" then
		self.running, self.membership = self.running - 1, true
		self:Drop(job)
	elseif state == "running" then
		self.running, self.membership = self.running + 1, true
	end
	job.state = state
	-- when it began being heard, or worked on (wall ms): the board's seconds
	if state == "hearing" or state == "running" then job.since = self.deps.wall() end
	if RANK[state] == 3 then
		job.cancel, job.sending = nil, nil
		job.endedAt = self.deps.now()
	end
	if state ~= "queued" then job.sending = nil end
	self:save(job)
	return true
end

local function newer(view, round, revision)
	return view.round > (round or -1) or (view.round == round and view.revision > revision)
end

function M:Drop(job)
	if job.id ~= job.lead then return end
	if job.reply or job.details then
		job.reply, job.details = nil, nil
		self:save(job)
	end
	local slot = job.slot
	local view = self.views[slot]
	if view and view.lead == job.lead and view.attempt == job.attempt then self.views[slot] = nil end
	local draft = self.drafts[slot]
	if draft and draft.lead == job.lead and draft.attempt == job.attempt then
		self.drafts[slot] = nil
		if draft.panelDraft then self.deps.panel(slot) end
	end
end

function M:Preview(view)
	if not view then
		if not next(self.views) and not next(self.drafts) then return false end
		for slot, draft in pairs(self.drafts) do
			if draft.panelDraft then self.deps.panel(slot) end
		end
		for _, previous in pairs(self.views) do
			local job = self.jobs[previous.lead]
			job.round, job.revision = nil, nil
		end
		self.views, self.drafts = {}, {}
		return true
	end
	local slot = view.slot
	local job = self.jobs[view.lead]
	if not job or job.state ~= "running" or job.slot ~= slot
		or job.lead ~= job.id or job.attempt ~= view.attempt or not self:Heard() then return false end
	local draft = self.drafts[slot]
	if not draft or draft.lead ~= view.lead or draft.attempt ~= view.attempt then
		draft = { lead = view.lead, attempt = view.attempt }
	end
	if view.kind == 2 then
		if view.revision <= (draft.panelRev or 0) then return false end
		draft.panelRev, draft.panelDraft = view.revision, view.spec
		self.drafts[slot] = draft
		self.deps.panel(slot, view.spec)
		return true
	end
	local reply = job.reply
	if view.round < math.max(job.mailRound or 0, job.round or 0, draft.round or 0,
		reply and reply.round or 0, job.details and job.details.round or 0) then return false end
	if view.kind == 1 then
		if draft.round == view.round and view.revision < draft.revision
			or reply and reply.round == view.round and view.revision < reply.revision then return false end
		local text = draft.round == view.round and draft.prefix or ""
		if view.offset > 0 then
			if view.offset < #text then return false end
			if view.offset > #text or draft.gap then
				if not draft.gap then self.deps.resync() end
				draft.gap = true
				self.drafts[slot] = draft
				return false
			end
		else
			-- A new round's draft can arrive before its activity snapshot.
			if job.round and view.round > job.round then self.views[slot] = nil end
			text = ""
		end
		draft.round, draft.revision, draft.gap = view.round, view.revision, nil
		text = text .. view.text
		draft.prefix = text
		self.drafts[slot] = draft
		-- Stream extensions immediately. Rebuild a replacement off screen
		-- until it covers the visible reply or is complete in its own right.
		if reply and reply.round == view.round and #text < view.total
			and text:sub(1, #reply.text) ~= reply.text then return false end
		job.reply = { round = view.round, revision = view.revision, text = text, omitted = view.omitted }
		self:save(job)
		return true
	end
	if not newer(view, job.round, job.revision)
		or view.round == job.mailRound and view.revision < job.mailRevision
		or job.details and view.round == job.details.round and view.revision < job.details.revision then return false end
	if reply and view.round > reply.round then job.reply = nil end
	job.round, job.revision = view.round, view.revision
	view.received = self.deps.now()
	self.views[slot] = view
	-- The headline expires when Mail overtakes a preview. The last set
	-- of steps belongs to this attempt, not to a particular phase.
	if (view.total_steps or 0) > 0 or (not job.details and (view.thought or "") ~= "") then
		job.details = view
	end
	self:save(job)
	return true
end

-- A started message and a load snapshot can supply identity at equal rank.
function M:merge(entry, slot)
	local id = tonumber(entry.job)
	slot = entry.slot or slot or ""
	self:advance(id, slot, entry.state)
	local job = self.jobs[id]
	if not job or job.slot ~= slot or RANK[job.state] == 3 then return end
	if entry.state == "running" and entry.lead and entry.attempt then
		if job.lead and (job.lead ~= entry.lead or job.attempt > entry.attempt) then return end
		if job.attempt ~= entry.attempt then
			self:Drop(job)
			job.lead, job.attempt = entry.lead, entry.attempt
			job.round, job.revision, job.mailRound, job.mailRevision, job.text = nil, nil, nil, nil, nil
			self:save(job)
		elseif entry.started then return end
	end
	if entry.revision then
		if job.lead ~= id or entry.lead ~= id or entry.attempt ~= job.attempt
			or not newer(entry, job.mailRound, job.mailRevision) then return end
		job.mailRound, job.mailRevision = entry.round, entry.revision
		if newer(entry, job.round, job.revision) then self.views[slot] = nil end
		if job.reply and entry.round > job.reply.round then job.reply = nil end
		self:save(job)
	end
	return job
end

local function copy(t)
	local out = {}
	for k, v in pairs(t or {}) do out[k] = v end
	return out
end

-- Stage only jobs named by this delivery. A bad later entry must not publish
-- an earlier transition, clear a draft or acknowledge part of a turn.
function M:Prepare(inbox)
	local slot, lines = inbox.slot or "", self.lines
	local n = inbox.kind == "log" and tonumber(inbox.n)
	local top, above
	if n then
		top = tonumber(lines[slot]) or 0
		above = lines.above and lines.above[slot]
		if n <= top or above and above[n] then return end
		above = copy(above)
		above[n] = true
		while above[top + 1] do
			top = top + 1
			above[top] = nil
		end
	end
	local clear = {}
	local staged = setmetatable({
		jobs = {}, store = { jobs = {} }, running = self.running,
		views = copy(self.views), drafts = copy(self.drafts),
		deps = { now = self.deps.now, wall = self.deps.wall, panel = function(key) clear[key] = true end },
	}, M)
	local function include(entry)
		local id = tonumber(entry.job)
		if self.jobs[id] and not staged.jobs[id] then staged.jobs[id] = copy(self.jobs[id]) end
	end
	include(inbox)
	for _, e in ipairs(inbox.list or {}) do include(e) end
	staged:mergeMessage(inbox)

	-- The caller publishes history immediately before this callback-free merge.
	return function(turn)
		for id, job in pairs(staged.jobs) do self.jobs[id] = job end
		for id, saved in pairs(staged.store.jobs) do self.store.jobs[id] = saved end
		self.views, self.drafts = staged.views, staged.drafts
		self.running, self.membership = staged.running, staged.membership
		if n then
			lines.above = lines.above or {}
			lines[slot], lines.above[slot] = top, next(above) and above or nil
		end
		for key in pairs(clear) do
			if not (turn and key == slot and turn.promoting) then self.deps.panel(key) end
		end
		self:changed(turn)
	end
end

function M:Apply(inbox)
	local commit = self:Prepare(inbox)
	if not commit then return false end
	commit()
	return true
end

-- any message about jobs: its own `job` and `state`, and any `list`; what a
-- running job is doing (a `progress` text, a line's `pending`), and for how
-- long (`since`: seconds it has already run, retold after a reload)
function M:mergeMessage(inbox)
	local slot = inbox.slot
	local job
	if inbox.kind == "read" then
		if inbox.accepted ~= true or not slot then return end
		self:advance(tonumber(inbox.job), slot, "queued")
	else
		job = self:merge(inbox, slot)
	end
	for _, e in ipairs(type(inbox.list) == "table" and inbox.list or {}) do
		if type(e) == "table" then self:merge(e, slot) end
	end
	local doing = inbox.kind == "progress" and inbox.text or inbox.pending
	if job and RANK[job.state] < 3 and doing then
		job.text = tostring(doing)
		if tonumber(inbox.since) then job.since = self.deps.wall() - tonumber(inbox.since) * 1000 end
		self:save(job)
	end
end

-- The mailbox's job states at load, merged forward.
function M:Mail(jobs)
	for _, e in ipairs(type(jobs) == "table" and jobs or {}) do
		local id = type(e) == "table" and tonumber(e.job)
		if id then self:merge(e) end
	end
	self:changed()
end

-- buttons -------------------------------------------------------------------

-- whether the companion is heard: the one rule for every live state shown and every press
function M:Heard() return self.deps.heard() and true or false end

-- a press draws a command only the companion reads: none while it is not heard
function M:CancelJob(id)
	local job = self.jobs[id]
	if not self:Heard() or not job or job.cancel or RANK[job.state] == 3 then return end
	-- `asked`: the state it was cancelled from; a running job's cancel shows on
	-- the work it stopped, an earlier one's on the message (StatusOf)
	job.cancel, job.asked, job.unconfirmed = { tries = 1, sentAt = self.deps.now() }, job.state, nil
	self:save(job)
	self.deps.command("cancel", job.slot, id)
	self:changed()
end

-- every queued message goes in one request, so one press sends them all
-- the PC read a Send now press: no more redraws; the press stays pending (no
-- second Send now offered) until the run it starts takes the queued messages
function M:Acked(verb, id)
	local job = self.jobs[id]
	if verb ~= "now" or not job then return end
	for _, other in pairs(self.jobs) do
		if other.slot == job.slot and other.sending then other.sending.acked = true end
	end
	self:changed()
end

function M:SendNow(id)
	local job = self.jobs[id]
	if not self:Heard() or not job or job.state ~= "queued" then return end
	for _, other in pairs(self.jobs) do
		if other.slot == job.slot and other.state == "queued" then
			other.sending = { tries = 1, sentAt = self.deps.now(), lead = id }
		end
	end
	self.deps.command("now", job.slot, id)
	self:changed()
end

-- time passing: retries, and presses that were never answered settle; while the
-- companion is not heard a press waits for it, neither drawn again nor settled
function M:Tick()
	local now = self.deps.now()
	local heard = self:Heard()
	local moved = false
	for id, job in pairs(self.jobs) do
		local intent = heard and job.cancel
		if intent and RANK[job.state] < 3 and now - intent.sentAt >= RETRY_MS then
			if intent.tries < TRIES then
				intent.tries, intent.sentAt = intent.tries + 1, now
				self.deps.command("cancel", job.slot, id)
			else
				job.cancel, job.unconfirmed = nil, true
				self:audit("settle", job.slot, ("%.0f cancel not confirmed"):format(id))
				moved = true
			end
		end
		local s = job.sending
		if heard and s and not s.acked and job.state == "queued" and s.lead == id and now - s.sentAt >= RETRY_MS then
			if s.tries < TRIES then
				s.tries, s.sentAt = s.tries + 1, now
				self.deps.command("now", job.slot, id)
			else
				for _, other in pairs(self.jobs) do
					if other.slot == job.slot then other.sending = nil end
				end
				moved = true
			end
		end
		-- a day of jobs is kept
		if job.endedAt and now - job.endedAt > 86400000 then self.jobs[id] = nil end
	end
	if moved then self:changed() end
end

-- queries -------------------------------------------------------------------

function M:Job(id) return id and self.jobs[id] end
function M:Running(slot)
	for _, job in pairs(self.jobs) do
		if job.slot == (slot or "") and job.state == "running" then return true end
	end
	return false
end
function M:Ended(id)
	local job = self.jobs[id]
	return job and RANK[job.state] == 3 or false
end
function M:Ordered()
	local list = {}
	for _, job in pairs(self.jobs) do list[#list + 1] = job end
	table.sort(list, function(a, b) return a.id < b.id end)
	return list
end
-- the clips being heard in a conversation, oldest first; none while the companion
-- is not heard (Work's `away` holds them)
-- (the day of jobs kept is never sorted here: the board asks this of every
-- conversation five times a second, and sorting them all cost 4-9 ms a paint,
-- measured 2026-12-03)
local function byId(a, b) return a.id < b.id end
function M:Hearing(slot)
	local list = {}
	if not self:Heard() then return list end
	slot = slot or ""
	for _, job in pairs(self.jobs) do
		if job.slot == slot and job.state == "hearing" then list[#list + 1] = job end
	end
	if #list > 1 then table.sort(list, byId) end
	return list
end

-- What a conversation is doing, for the board, the list and the work line:
-- the clip being heard longest (a job), and the work: { since, text, ids }
-- over its running jobs (one run takes the queued ones together), or nil.
-- While unheard, identity still locates the last readable reply, but
-- no clip, running clock or live progress is reported.
function M:Work(slot)
	slot = slot or ""
	if not self:Heard() then
		local away
		for _, job in pairs(self.jobs) do
			if job.slot == slot and (job.state == "hearing" or job.state == "running") then
				away = away or { ids = {}, away = true }
				away.ids[#away.ids + 1] = job.id
				if job.id == job.lead then away.lead = job.id end
			end
		end
		if away then table.sort(away.ids) end
		return nil, away
	end
	local hearing = self:Hearing(slot)[1]
	local work, textId
	for _, job in pairs(self.jobs) do
		if job.slot == slot and job.state == "running" then
			work = work or { ids = {} }
			work.ids[#work.ids + 1] = job.id
			if not work.since or (job.since or 0) < work.since then work.since = job.since end
			if job.lead == job.id then work.lead = job.id end
			if job.text and (not textId or job.id > textId) then work.text, textId = job.text, job.id end
		end
	end
	if work then
		table.sort(work.ids)
		local leader = self.jobs[work.lead]
		work.view = self.views[slot]
		work.text = work.view and work.view.caption or leader and leader.text or work.text or "thinking"
	end
	return hearing, work
end

-- How a run that has stopped running ended, from its jobs (Work's ids):
-- "cancelled", "too late" (answered after you cancelled it), "answered",
-- "failed", or nil while one still runs (Send now keeps the run's job running).
function M:EndOf(ids)
	local seen = {}
	for _, id in ipairs(ids or {}) do
		local job = self.jobs[id]
		if job and RANK[job.state] < 3 then return nil end
		if job then
			local word = job.state
			if job.asked == "running" and word == "answered" then word = "too late" end
			seen[word] = true
		end
	end
	for _, word in ipairs({ "cancelled", "too late", "failed", "answered" }) do
		if seen[word] then return word end
	end
end

-- Running messages have plain headers. Cancellation during a run belongs
-- on the work line (WorkStatus).
function M:StatusOf(job)
	local s = job.state
	if job.asked == "running" then
		if s == "failed" then return "failed" end
		return nil
	end
	if s == "cancelled" then return "cancelled", true
	elseif s == "answered" and job.asked then return "too late"
	elseif s == "failed" then return "failed"
	elseif job.cancel then return "cancelling"
	elseif job.unconfirmed and RANK[s] < 3 then return "not confirmed"
	elseif s == "queued" then return "queued"
	end
end

-- What the work line of a conversation says about a cancel pressed on it:
-- "cancelling", "not confirmed", or nil.
function M:WorkStatus(slot)
	for _, job in pairs(self.jobs) do
		if job.slot == slot and job.asked == "running" and RANK[job.state] < 3 then
			if job.cancel then return "cancelling" end
			if job.unconfirmed then return "not confirmed" end
		end
	end
end

WC = WC or {}
WC.JobsModel = M
return M
