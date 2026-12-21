-- The window's model of your messages. Jobs.lua draws from it.
--
-- Only Mail advances jobs. A preview becomes visible when Mail confirms
-- its conversation, leader and attempt.
-- The design (docs/proposals/ledger.md, conversation-sync.md):
-- * Job states are a join-semilattice: hearing < queued < running < an end,
--   the first end wins. A message's state is taken only when it ranks higher.
--   Any order or repetition of delivery converges (a state-based CRDT).
-- * Every identity comes from the PC: a clip is named by its job id the moment
--   it is let go, so a cancel names the job, exactly, like any other.
-- * Conversation lines are numbered per conversation; each is applied once,
--   whether it came in a slot or from the mailbox at load.
-- * Cancel retries until the job moves. Send now retries until its receipt.
-- * A live state (hearing, queued, running) and its progress are the PC's truth only
--   while a companion is there to keep them: shown live, and pressed, only while it
--   is heard (`heard`). Unheard (a crashed PC, a closed companion, a load before its
--   first pulse), a conversation's live jobs are one `away` work (Work), no press is
--   taken and no retry spent; an end still shows, being the end.
--
-- deps: now() ms (monotonic); wall() unix ms; heard() whether the companion is
-- heard (its heartbeat, Link's Status.lua); command(verb, slot, id, done);
-- audit(what, slot, detail); store (kept across
-- reloads: its jobs); lines (kept across reloads: WowCompanionAgentDB.lines); changed().

local M = {}
M.__index = M

local RANK = { hearing = 0, queued = 1, running = 2, answered = 3, cancelled = 3, failed = 3 }
M.RANK = RANK
local RETRY_MS, TRIES = 4000, 3

-- Persist only Mail state, elapsed time and the player's cancel intent.
local function saved(job)
	return { slot = job.slot or "", state = job.state, asked = job.asked,
		since = job.since, lead = job.lead, attempt = job.attempt, through = job.through }
end

function M.new(deps)
	local m = setmetatable({ deps = deps, jobs = {}, views = {}, pending = {} }, M)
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
			local job = saved(e)
			job.id = id
			m.jobs[id] = job
			store.jobs[id] = saved(job)
		end
	end
	return m
end

function M:audit(what, slot, detail) if self.deps.audit then self.deps.audit(what, slot, detail) end end
function M:changed(turn)
	if self.deps.changed then self.deps.changed(turn) end
end

function M:save(job)
	self.store.jobs[job.id] = saved(job)
end

local function newer(view, previous)
	return not previous or view.round > previous.round
		or view.round == previous.round and view.revision > previous.revision
end

local function drop(self, job)
	if job.id ~= job.lead then return end
	job.reply, job.details = nil, nil
	local slot = job.slot
	local view = self.views[slot]
	if view and view.lead == job.lead and view.attempt == job.attempt then self.views[slot] = nil end
end

-- The same ledger position travels on Mail and Stream. Either can arrive first.
local function advance(self, job, through)
	if (through or 0) <= (job.through or 0) then return false end
	job.through = through
	self:save(job)
	return true
end

function M:Preview(view)
	if not view then
		self.pending = {}
		if not next(self.views) then return false end
		self.views = {}
		return true
	end
	local slot = view.slot
	local job = self.jobs[view.lead]
	if not self:Heard() or job and (job.slot ~= slot or job.cancel or RANK[job.state] == 3) then return false end
	if not job or not job.attempt or view.attempt > job.attempt then
		-- Stream can overtake the snapshot, including a Send now relaunch.
		local pending = self.pending[view.lead]
		if not pending or view.attempt > pending.attempt then
			pending = { attempt = view.attempt }
			self.pending[view.lead] = pending
		end
		if view.attempt == pending.attempt and newer(view, pending[view.kind]) then
			pending[view.kind] = view
		end
		return false
	end
	if job.lead ~= job.id or job.attempt ~= view.attempt then return false end
	local reply, activity = job.reply, self.views[slot]
	if view.round < math.max(activity and activity.round or 0,
		reply and reply.round or 0, job.details and job.details.round or 0) then return false end
	if view.kind == "draft" then
		if not newer(view, reply) then return false end
		if activity and view.round > activity.round then self.views[slot] = nil end
		job.reply = view
	else
		if not newer(view, activity)
			or job.details and view.round == job.details.round and view.revision < job.details.revision then return false end
		if reply and view.round > reply.round then job.reply = nil end
		view.received = self.deps.now()
		self.views[slot] = view
		-- Keep steps readable when the live headline expires.
		if (view.total or 0) > 0 or (not job.details and (view.thought or "") ~= "") then
			job.details = view
		end
	end
	return true, advance(self, job, view.through)
end

-- A pickup moves the existing draft. Only a relaunch or terminal state retires it.
function M:merge(entry)
	local id, slot, state = entry.job, entry.slot, entry.state
	local job = self.jobs[id]
	if not RANK[state] then return false end
	if job then
		if job.slot ~= slot or RANK[job.state] > RANK[state] then return false end
		if RANK[job.state] == RANK[state] then
			if state ~= "running" or not entry.attempt or job.lead and job.lead ~= entry.lead
				or job.attempt and job.attempt > entry.attempt then return false end
			if job.attempt == entry.attempt then return advance(self, job, entry.through) end
		end
		if job.state == "running" then drop(self, job) end
	else
		job = { id = id, slot = slot }
		self.jobs[id] = job
	end
	if state ~= job.state and (state == "hearing" or state == "running") then job.since = self.deps.wall() end
	job.state = state
	if state == "running" then
		job.lead, job.attempt, job.through = entry.lead, entry.attempt, entry.through
		local pending = self.pending[id]
		if pending and pending.attempt <= job.attempt then
			self.pending[id] = nil
			if pending.activity then self:Preview(pending.activity) end
			if pending.draft then self:Preview(pending.draft) end
		end
	elseif RANK[state] == 3 then
		self.pending[id] = nil
		job.cancel, job.endedAt = nil, self.deps.now()
	end
	if state ~= "queued" then job.sending = nil end
	self:save(job)
	return true
end

function M:Mail(jobs)
	local advanced = false
	for _, entry in ipairs(jobs) do
		if self:merge(entry) then advanced = true end
	end
	if advanced then self:changed() end
end

local function copy(t)
	local out = {}
	for k, v in pairs(t or {}) do out[k] = v end
	return out
end

function M:Through(slot)
	return self.lines[slot] or 0
end

-- Publish the line cursor only after the caller has prepared its history.
function M:Prepare(inbox)
	local slot, n, lines = inbox.slot or "", inbox.n, self.lines
	local top = self:Through(slot)
	local above = lines.above and lines.above[slot]
	if n then
		if n <= top or above and above[n] then return end
		above = copy(above)
		if inbox.who == "reset" then
			-- A reset covers every gap below it. Later lines may already be present.
			top = n
			for i in pairs(above) do if i <= n then above[i] = nil end end
		else
			above[n] = true
		end
		while above[top + 1] do
			top = top + 1
			above[top] = nil
		end
	end
	return function(turn)
		if n then
			lines.above = lines.above or {}
			lines[slot], lines.above[slot] = top, next(above) and above or nil
			-- A committed answer can beat its terminal snapshot.
			if inbox.job and inbox.who == "claude" then
				self:merge({ slot = slot, job = inbox.job, state = "answered" })
			end
		end
		self:changed(turn)
	end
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

-- One press covers the queued group. A late callback can only stop its own retries.
local function sendNow(self, job, press)
	self.deps.command("now", job.slot, job.id, function(ok)
		if ok then press.received = true end
	end)
end

function M:SendNow(id)
	local job = self.jobs[id]
	if not self:Heard() or not job or job.sending or job.state ~= "queued" then return end
	local press = { tries = 1, sentAt = self.deps.now(), lead = id }
	for _, other in pairs(self.jobs) do
		if other.slot == job.slot and other.state == "queued" then other.sending = press end
	end
	sendNow(self, job, press)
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
		if heard and s and not s.received and s.lead == id and now - s.sentAt >= RETRY_MS then
			if s.tries < TRIES then
				s.tries, s.sentAt = s.tries + 1, now
				sendNow(self, job, s)
			else
				for _, other in pairs(self.jobs) do
					if other.sending == s then other.sending = nil end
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
				if job.id == job.lead then away.lead, away.through = job.id, job.through end
			end
		end
		if away then table.sort(away.ids) end
		return nil, away
	end
	local hearing = self:Hearing(slot)[1]
	local work
	for _, job in pairs(self.jobs) do
		if job.slot == slot and job.state == "running" then
			work = work or { ids = {} }
			work.ids[#work.ids + 1] = job.id
			if not work.since or (job.since or 0) < work.since then work.since = job.since end
			if job.lead == job.id then work.lead, work.through = job.id, job.through end
		end
	end
	if work then
		table.sort(work.ids)
		work.view = self.views[slot]
		work.text = work.view and work.view.caption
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
