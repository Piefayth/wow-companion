-- Draws and cooperative jobs spend the same 3 ms deadline. When draws and jobs both
-- want every frame they alternate first turn; draws still run in combat, while jobs
-- pause in combat unless explicitly opted in (combat = true: a visible read-only tab the
-- player is browsing, the arrow's plans and reads), using the same measured headroom budget.
-- Within a job turn, the direction the player is waiting for gets first use of the
-- slice. The ordinary round-robin cursor is preserved while it waits. A callback runs
-- at most once per frame, even when it yields before the deadline.
WC.SLICE = 3
local RUSH_SLICE, RUSH_MS, FRAME_MS, MIN_SLICE = 6, 2000, 16.67, 0.5
-- The queues and their runner, kept across this file's second run (WC.Kept): a job queued before it
-- goes on. K.rushUntil, K.lastStart, K.slice, K.turnAt, K.lastSpent: the slice's clock.
local K = WC.Kept("Background")
-- queued: job -> its queue; moves: the jobs to move, in the order asked, each job -> the queue it goes to
-- (a list: a table keyed by functions walks in their addresses' order, another each session)
K.urgent, K.jobs, K.queued, K.moves = K.urgent or {turn=1}, K.jobs or {turn=1}, K.queued or {}, K.moves or {}
K.combat = K.combat or {}
K.first, K.firstSet = K.first or {}, K.firstSet or {}
-- K.jobsFirst: the draws ran first last time both wanted the frame: the jobs' turn now
-- While a measured job is queued, count each runner frame once (K.watched, K.counts). Missed turns are
-- named by the last callback's registration site, not charged the time between frames.
K.names = K.names or setmetatable({}, { __mode = "k" })
if not K.runner then
	K.runner = CreateFrame("Frame")
	K.runner:Hide()
end
local function problem(fn, err)
	WC.Problem(("Background work stopped (%s): %s"):format(K.names[fn], tostring(err)))
end
local function serve(q, stop, target, onlyCombat)
	local tried, served, last = 0
	while tried < #q do
		local now = debugprofilestop()
		if now >= stop then break end
		K.turnAt = now
		if q.turn > #q then q.turn = 1 end
		local job = q[q.turn]
		if onlyCombat and not K.combat[job] then
			q.turn, tried = q.turn + 1, tried + 1
		else
			last = job
			if job == target then served = true end
			local ok, done
			if WC.Perf and WC.Perf.Call then ok, done = WC.Perf.Call("bg " .. (K.names[job] or "?"), job, stop)
			else ok, done = pcall(job, stop) end
			if not ok then problem(job, done) end
			if not ok or done then
				if K.watched == job then K.watched, K.counts = nil, nil end
				K.queued[job], K.moves[job], K.combat[job] = nil, nil, nil
				table.remove(q, q.turn)
			else
				q.turn, tried = q.turn + 1, tried + 1
			end
		end
	end
	return served, last
end
local function hasCombatJobs()
	for _, q in ipairs({ K.urgent, K.jobs }) do
		for i = 1, #q do
			if K.combat[q[i]] then return true end
		end
	end
	return false
end
local function headroom(start)
	local cap = (K.rushUntil and start < K.rushUntil) and math.max(WC.SLICE, RUSH_SLICE) or WC.SLICE
	if K.rushUntil and start >= K.rushUntil then K.rushUntil = nil end
	if not K.lastStart then return cap end
	local dt = start - K.lastStart
	if dt <= 17.5 or dt >= 100 then return cap end
	return math.max(MIN_SLICE, math.min(cap, cap * (FRAME_MS / dt)))
end
K.runner:SetScript("OnUpdate", function(self)
	local start = debugprofilestop()
	for i = 1, #K.moves do
		local job = K.moves[i]
		local to = K.moves[job]
		if to then
			local from = K.queued[job]
			for k = #from, 1, -1 do
				if from[k] == job then
					table.remove(from, k)
					if from.turn > k then from.turn = from.turn - 1 end
				end
			end
			to[#to + 1], K.queued[job], K.moves[job] = job, to, nil
		end
		K.moves[i] = nil
	end
	local slice = headroom(start)
	K.lastStart, K.slice = start, slice
	local target, tally = K.watched, K.counts
	local served, last
	local fight = InCombatLockdown()
	local canRunJobs = (not fight and (#K.urgent > 0 or #K.jobs > 0)) or (fight and hasCombatJobs())
	-- both want the frame: the draws' turn, then the jobs'
	local draws = #K.first > 0
	if draws and canRunJobs then
		draws = not K.jobsFirst
		K.jobsFirst = not K.jobsFirst
	end
	if draws then
		local fns = K.first
		K.first, K.firstSet = {}, {}
		for _, fn in ipairs(fns) do
			last = fn
			local ok, err
			if WC.Perf and WC.Perf.Call then ok, err = WC.Perf.Call("draw " .. (K.names[fn] or "?"), fn)
			else ok, err = pcall(fn) end
			if not ok then problem(fn, err) end
		end
	end
	if #K.urgent == 0 and #K.jobs == 0 then
		K.lastSpent = debugprofilestop() - start
		if #K.first == 0 then self:Hide() end
		return
	end
	if fight and not hasCombatJobs() then
		K.lastSpent = debugprofilestop() - start
		if tally then tally.combat = (tally.combat or 0) + 1 end
		return
	end
	local stop = start + slice
	local hi, hlast = serve(K.urgent, stop, target, fight)
	local lo, llast = serve(K.jobs, stop, target, fight)
	K.lastSpent = debugprofilestop() - start
	served, last = hi or lo, llast or hlast or last
	if tally then
		if fight and target and not K.combat[target] then
			tally.combat = (tally.combat or 0) + 1
		else
			local key = served and "ran" or (last and K.names[last]) or "frame setup"
			tally[key] = (tally[key] or 0) + 1
		end
	end
end)
function WC.First(fn)
	if K.firstSet[fn] then return end
	K.names[fn] = K.names[fn] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown draw"
	K.firstSet[fn] = true
	K.first[#K.first + 1] = fn
	K.runner:Show()
end
-- this frame's slice: when it began (debugprofilestop), its ms and when the job running now was given its turn,
-- for a job's own account of what it got
function WC.Slice() return K.lastStart, K.slice, K.turnAt end
function WC.Rush(on)
	K.rushUntil = on and (debugprofilestop() + RUSH_MS) or nil
end
-- A job is in the queue it was last asked for: one the player has come to wait on (direction) moves to
-- the first use of the slice, and back when asked without (the Compendium's while its page shown waits),
-- moved as the next frame begins (never inside a queue's turn). combat: opt in to run during combat
-- (false/nil pauses in combat as before).
function WC.Background(job, frameCounts, direction, combat)
	local q = direction and K.urgent or K.jobs
	K.combat[job] = combat and true or nil
	if frameCounts then K.watched, K.counts = job, frameCounts end
	if K.queued[job] then
		local to = K.queued[job] ~= q and q or nil
		if to and not K.moves[job] then K.moves[#K.moves + 1] = job end
		K.moves[job] = to
		return
	end
	K.queued[job] = q
	K.names[job] = K.names[job] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown job"
	q[#q + 1] = job
	K.runner:Show()
end

-- A sort done a slice at a time (the Counter's catalogue's orders, the Compendium's Market lists:
-- thousands of items sorted in one frame froze it): a merge sort, so a comparison that changes its
-- mind meanwhile (a name arriving) never breaks it, only leaves that item out of place until the next
-- sort. WC.Sorting(list, before, spare)
-- -> a job on list itself, given over (the caller's own, gathered for it: copied, 7,000 items ran a
-- frame's slice over), merged through spare (a table given over, whatever it holds: a sort done's
-- job.b, so sorts one after another make one between them, not one each); WC.SortSome(job, steps)
-- does up to steps comparisons (or clearings of what a longer spare held past the list) and says
-- whether it is done, job.out then the sorted list and job.b the other; job.share how far along it
-- is (0 to 1).
function WC.Sorting(list, before, spare)
	local a = list
	local n = #a
	local passes = 0
	while 2 ^ passes < n do passes = passes + 1 end
	return { a = a, b = spare or {}, n = n, width = 1, i = 1, before = before, passes = passes, pass = 0, share = n < 2 and 1 or 0 }
end
function WC.SortSome(job, steps)
	local a, b, n, before = job.a, job.b, job.n, job.before
	while job.width < n do
		if not job.l then
			local i, w = job.i, job.width
			job.l, job.lend = i, math.min(i + w, n + 1)
			job.r, job.rend = job.lend, math.min(i + 2 * w, n + 1)
			job.k = i
		end
		local l, lend, r, rend, k = job.l, job.lend, job.r, job.rend, job.k
		while (l < lend or r < rend) and steps > 0 do
			if r >= rend or (l < lend and not before(a[r], a[l])) then
				b[k], l = a[l], l + 1
			else
				b[k], r = a[r], r + 1
			end
			k, steps = k + 1, steps - 1
		end
		job.l, job.r, job.k = l, r, k
		if l < lend or r < rend then
			job.share = (job.pass + (k - 1) / n) / job.passes
			return false
		end
		job.l = nil
		job.i = job.i + 2 * job.width
		if job.i > n then
			job.a, job.b = b, a
			a, b = b, a
			job.width, job.i, job.pass = job.width * 2, 1, job.pass + 1
		end
	end
	-- the list sorted into a spare longer than it: the spare's own past its end cleared, from the end
	local m = #a
	while m > n do
		if steps <= 0 then return false end
		a[m], m, steps = nil, m - 1, steps - 1
	end
	job.out, job.share = a, 1
	return true
end
