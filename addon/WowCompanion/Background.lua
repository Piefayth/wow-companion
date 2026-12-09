-- Draws and cooperative jobs spend the same 3 ms deadline. When draws and jobs both
-- want every frame they alternate first turn; draws still run in combat, jobs never do.
-- Within a job turn, the direction the player is waiting for gets first use of the
-- slice. The ordinary round-robin cursor is preserved while it waits. A callback runs
-- at most once per frame, even when it yields before the deadline.
WC.SLICE = 3
local RUSH_SLICE, RUSH_MS, FRAME_MS, MIN_SLICE = 6, 2000, 16.67, 0.5
local rushUntil, lastStart, lastSpent
-- queued: job -> its queue; moves: the jobs to move, in the order asked, each job -> the queue it goes to
-- (a list: a table keyed by functions walks in their addresses' order, another each session)
local urgent, jobs, queued, moves = {turn=1}, {turn=1}, {}, {}
local first, firstSet = {}, {}
local jobsFirst = false -- the draws ran first last time both wanted the frame: the jobs' turn now
-- While a measured job is queued, count each runner frame once. Missed turns are
-- named by the last callback's registration site, not charged the time between frames.
local watched, counts
local names = setmetatable({}, { __mode = "k" })
local runner = CreateFrame("Frame")
runner:Hide()
local function problem(fn, err)
	WC.Problem(("Background work stopped (%s): %s"):format(names[fn], tostring(err)))
end
local function serve(q, stop, target)
	local tried, served, last = 0
	while tried < #q and debugprofilestop() < stop do
		if q.turn > #q then q.turn = 1 end
		local job = q[q.turn]
		last = job
		if job == target then served = true end
		local ok, done
		if WC.Perf and WC.Perf.Call then ok, done = WC.Perf.Call("bg " .. (names[job] or "?"), job, stop)
		else ok, done = pcall(job, stop) end
		if not ok then problem(job, done) end
		if not ok or done then
			if watched == job then watched, counts = nil, nil end
			queued[job], moves[job] = nil, nil
			table.remove(q, q.turn)
		else
			q.turn, tried = q.turn + 1, tried + 1
		end
	end
	return served, last
end
local function headroom(start)
	local cap = (rushUntil and start < rushUntil) and math.max(WC.SLICE, RUSH_SLICE) or WC.SLICE
	if rushUntil and start >= rushUntil then rushUntil = nil end
	if not lastStart then return cap end
	local dt = start - lastStart
	if dt <= 17.5 or dt >= 100 then return cap end
	return math.max(MIN_SLICE, math.min(cap, cap * (FRAME_MS / dt)))
end
runner:SetScript("OnUpdate", function(self)
	local start = debugprofilestop()
	for i = 1, #moves do
		local job = moves[i]
		local to = moves[job]
		if to then
			local from = queued[job]
			for k = #from, 1, -1 do
				if from[k] == job then
					table.remove(from, k)
					if from.turn > k then from.turn = from.turn - 1 end
				end
			end
			to[#to + 1], queued[job], moves[job] = job, to, nil
		end
		moves[i] = nil
	end
	local slice = headroom(start)
	lastStart = start
	local target, tally = watched, counts
	local served, last
	local fight = InCombatLockdown()
	-- both want the frame: the draws' turn, then the jobs'
	local draws = #first > 0
	if draws and (#urgent > 0 or #jobs > 0) and not fight then
		draws = not jobsFirst
		jobsFirst = not jobsFirst
	end
	if draws then
		local fns = first
		first, firstSet = {}, {}
		for _, fn in ipairs(fns) do
			last = fn
			local ok, err
			if WC.Perf and WC.Perf.Call then ok, err = WC.Perf.Call("draw " .. (names[fn] or "?"), fn)
			else ok, err = pcall(fn) end
			if not ok then problem(fn, err) end
		end
	end
	if #urgent == 0 and #jobs == 0 then
		lastSpent = debugprofilestop() - start
		if #first == 0 then self:Hide() end
		return
	end
	if fight then
		lastSpent = debugprofilestop() - start
		if tally then tally.combat = (tally.combat or 0) + 1 end
		return
	end
	local stop = start + slice
	local hi, hlast = serve(urgent, stop, target)
	local lo, llast = serve(jobs, stop, target)
	lastSpent = debugprofilestop() - start
	served, last = hi or lo, llast or hlast or last
	if tally then
		local key = served and "ran" or (last and names[last]) or "frame setup"
		tally[key] = (tally[key] or 0) + 1
	end
end)
function WC.First(fn)
	if firstSet[fn] then return end
	names[fn] = names[fn] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown draw"
	firstSet[fn] = true
	first[#first + 1] = fn
	runner:Show()
end
function WC.Rush(on)
	rushUntil = on and (debugprofilestop() + RUSH_MS) or nil
end
-- A job is in the queue it was last asked for: one the player has come to wait on (direction) moves to
-- the first use of the slice, and back when asked without (the Compendium's while its page shown waits),
-- moved as the next frame begins (never inside a queue's turn)
function WC.Background(job, frameCounts, direction)
	local q = direction and urgent or jobs
	if frameCounts then watched, counts = job, frameCounts end
	if queued[job] then
		local to = queued[job] ~= q and q or nil
		if to and not moves[job] then moves[#moves + 1] = job end
		moves[job] = to
		return
	end
	queued[job] = q
	names[job] = names[job] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown job"
	q[#q + 1] = job
	runner:Show()
end
