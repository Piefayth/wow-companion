-- Foreground (the page's draws, K.first, then its work, ready[0]) runs first in every update.
-- Background (urgent, ready[1..3], jobs) takes the rest: urgent keeps a floor while foreground waits,
-- the ordinary jobs the slice's last part, and the whole of the update after draws overran one.
-- Input yields background for at most one update at a time (alternating during continuous input).
WC.SLICE = 3
local FRAME_MS, MIN_SLICE = 1000 / 60, 0.5 -- 60 Hz target and minimum job turn
-- The queues and their runner, kept across this file's second run (WC.Kept): a job queued before it
-- goes on. WC.Slice reports the slice running: its start, budget and current turn.
local K = WC.Kept("Background")
-- queued: job -> its queue; moves: the jobs to move, in the order asked, each job -> the queue it goes to
-- (a list: a table keyed by functions walks in their addresses' order, another each session)
K.urgent, K.jobs, K.queued, K.moves = K.urgent or {turn=1}, K.jobs or {turn=1}, K.queued or {}, K.moves or {}
K.combat = K.combat or {}
K.first, K.firstSet = K.first or {}, K.firstSet or {}
K.ready = K.ready or {[0]={},{},{},{}}
K.deferred = K.deferred or {}
-- K.overran: the draws used the last update's whole slice while background waited: this one is background's
-- While a measured job is queued, count each runner frame once (K.watched, K.counts). Missed turns are
-- named by the last callback's registration site, not charged the time between frames.
K.names = K.names or setmetatable({}, { __mode = "k" })
-- state tracks K.runner's lifecycle: 0 = hidden/idle, 1 = shown (fg/repeat only), 2 = shown + watching global mouse.
-- Initialized from runner:IsShown() so a second run of this file stays in sync with K.runner.
if not K.runner then
	K.runner = CreateFrame("Frame")
	K.runner:Hide()
end
local ready0, ready1, ready2, ready3, deferred = K.ready[0], K.ready[1], K.ready[2], K.ready[3], K.deferred
local first, firstSet, urgent, jobs = K.first, K.firstSet, K.urgent, K.jobs
local queued, moves, combat, names = K.queued, K.moves, K.combat, K.names
local runner = K.runner
local showRunner, hideRunner = runner.Show, runner.Hide
local registerEvent, unregisterEvent = runner.RegisterEvent, runner.UnregisterEvent
local state = runner.IsShown and runner:IsShown() and 1 or 0
local function unlink(n)
	local q = n.queue
	if not q then return end
	if n.prev then n.prev.next = n.next else q.head = n.next end
	if n.next then n.next.prev = n.prev else q.tail = n.prev end
	n.prev,n.next,n.queue = nil,nil,nil
end
local function append(n,q)
	n.queue,n.prev = q,q.tail
	if q.tail then q.tail.next = n else q.head = n end
	q.tail = n
end
local function restoreDeferred()
	while deferred.head do
		local n = deferred.head
		unlink(n)
		if n.tier then append(n, K.ready[n.tier]) end
	end
end
local function hasBgWork()
	return #urgent > 0 or #jobs > 0
		or ready1.head ~= nil or ready2.head ~= nil or ready3.head ~= nil
		or deferred.head ~= nil
end
local function onInput() K.input = true end
runner:SetScript("OnEvent", onInput)
local function watch()
	if state == 0 then showRunner(runner) end
	state = 2
	if registerEvent then
		registerEvent(runner, "GLOBAL_MOUSE_DOWN")
		registerEvent(runner, "GLOBAL_MOUSE_UP")
	end
end
local function unwatch()
	if state == 2 then state = 1 end
	if unregisterEvent then
		unregisterEvent(runner, "GLOBAL_MOUSE_DOWN")
		unregisterEvent(runner, "GLOBAL_MOUSE_UP")
	end
end
restoreDeferred()
do
	if hasBgWork() then
		watch()
	else
		unwatch()
		if (#first > 0 or ready0.head ~= nil or K.repeatInput) and state == 0 then
			state = 1
			showRunner(runner)
		end
	end
end
-- Yield background queues on the next update only while background work is already queued
-- (never wake an idle runner or delay work newly scheduled by the input itself).
function WC.Input()
	if state == 2 then K.input = true end
end
function WC.InputHandler(fn)
	return function(...)
		WC.Input()
		return fn(...)
	end
end
-- Only the focused control can repeat. Its predecessor may release later.
function WC.RepeatInput(fn, held)
	if held then
		K.repeatInput = fn
		if state == 0 then state = 1; showRunner(runner) end
	elseif K.repeatInput == fn then
		K.repeatInput = nil
		if state == 1 and #first == 0 and ready0.head == nil then
			state = 0
			hideRunner(runner)
		end
	end
end
-- Work whose inputs were withdrawn under it (a Compendium transaction rejected as it read) raises
-- WC.WITHDRAWN: it ends with no answer, and that is no problem. Its owner starts it again on the new inputs.
WC.WITHDRAWN = WC.WITHDRAWN or setmetatable({}, { __tostring = function() return "its inputs were withdrawn" end })
-- A coroutine's failure as its runner passes it on: the error and where the coroutine's own stack stood
-- (the runner's stack is not the coroutine's, and an error the VM raises itself, a yield across a C call,
-- names no line). Called only on the failure, so a resume that succeeds pays nothing.
function WC.Stacked(co, err)
	if err == WC.WITHDRAWN then return err end
	return tostring(err) .. "\n" .. debugstack(co)
end
local function problem(fn, err)
	if err == WC.WITHDRAWN then return end
	WC.Problem(("Background work stopped (%s): %s"):format(K.names[fn], tostring(err)))
end
-- Each resumable product is its own queue link. Relinking never discards
-- a suspended stack. A nil tier parks the product until its input arrives.
K.stats = K.stats or {steps=0,overruns=0,maxMS=0,frames=0,maxAge=0}
local stats = K.stats
WC.WorkStats = stats
function WC.Scheduled(n, tier)
	if not n or (tier ~= nil and n.tier ~= tier) then return false end
	return n.running == true or n.queue ~= nil
end
function WC.Schedule(n,tier)
	if n.tier == tier and (n.queue or n.running) then return end
	if n.queue then unlink(n) end
	n.tier = tier
	if tier and not n.running then
		n.since = stats.frames
		append(n,K.ready[tier])
		if tier > 0 then
			if state ~= 2 then watch() end
		elseif state == 0 then
			state = 1
			showRunner(runner)
		end
	end
end
local function run(n,stop)
	unlink(n)
	n.running = true
	local ok,done,wait = pcall(n.step,stop,n)
	if ok and not done and type(wait)=="function" then wait(n.step); done=true end
	n.running = nil
	if not ok then
		if done ~= WC.WITHDRAWN then WC.Problem("Background work stopped (" .. n.key .. "): " .. tostring(done)) end
		done = true
	end
	if done then n.tier = nil end
	if n.tier then WC.Schedule(n,n.tier) end
	return done
end
-- A reader with its own deadline may advance the same continuation directly.
function WC.Step(n,stop) return run(n,stop) end
local function ready(limit)
	for t=0,limit do
		local n = K.ready[t].head
		if n then return n end
	end
end
local function dispatch(stop,limit,fight)
	while true do
		local n = ready(limit)
		if not n then break end
		local start = debugprofilestop()
		if start >= stop then break end
		if fight and not n.combat or n.live and stats.live >= 0.25 or n.frame == stats.frames then
			unlink(n)
			append(n,deferred)
		else
			-- Reserve the last 0.05 ms of a unit for publication and queue rotation.
			local quantum = math.min(stop,start+0.2)
			stats.maxAge = math.max(stats.maxAge,stats.frames-n.since)
			K.turnAt = start
			run(n,quantum)
			local ms = debugprofilestop()-start
			stats.steps = stats.steps+1
			if ms>stats.maxMS then stats.maxMS,stats.maxJob = ms,n.key end
			if ms > 0.25 then stats.overruns = stats.overruns+1 end
			if n.live then
				stats.live = stats.live+ms
				stats.maxLive = math.max(stats.maxLive or 0,stats.live)
			end
		end
	end
	if deferred.head then restoreDeferred() end
end
local function serve(q, stop, target, onlyCombat)
	local tried, served, last = 0
	while tried < #q do
		local now = debugprofilestop()
		if now >= stop then break end
		K.turnAt = now
		if q.turn > #q then q.turn = 1 end
		local job = q[q.turn]
		if onlyCombat and not combat[job] then
			q.turn, tried = q.turn + 1, tried + 1
		else
			last = job
			if job == target then served = true end
			local ok, done, wait
			if WC.Perf and WC.Perf.Call then ok, done, wait = WC.Perf.Call("bg " .. (names[job] or "?"), job, stop)
			else ok, done, wait = pcall(job, stop) end
			-- A blocked reader may subscribe its continuation to an input.
			if ok and not done and type(wait)=="function" then wait(job); done=true end
			if not ok then problem(job, done) end
			if not ok or done then
				if K.watched == job then K.watched, K.counts = nil, nil end
				queued[job], moves[job], combat[job] = nil, nil, nil
				table.remove(q, q.turn)
			else
				q.turn, tried = q.turn + 1, tried + 1
			end
		end
	end
	return served, last
end
local function headroom(start)
	local cap = WC.SLICE
	if not K.lastStart then return cap end
	local dt = start - K.lastStart
	if dt <= 17.5 or dt >= 100 then return cap end
	return math.max(MIN_SLICE, math.min(cap, cap * (FRAME_MS / dt)))
end
K.runner:SetScript("OnUpdate", function(self, elapsed)
	if deferred.head then restoreDeferred() end
	if K.repeatInput then K.repeatInput(elapsed) end
	local bg = state == 2 and (#jobs > 0 or #urgent > 0 or ready1.head ~= nil or ready2.head ~= nil or ready3.head ~= nil)
	local yield
	if bg then
		yield = K.input and not K.yielded
		K.input = nil
		K.yielded = yield or nil
		if yield then
			if K.counts then K.counts.input = (K.counts.input or 0) + 1 end
			if #first == 0 and ready0.head == nil then return end
		end
	else
		if state == 2 then unwatch() end
		K.input, K.yielded = nil, nil
		if #first == 0 and ready0.head == nil then
			if not K.repeatInput and state ~= 0 then state = 0; hideRunner(self) end
			return
		end
	end
	local start = debugprofilestop()
	local slice = headroom(start)
	K.lastStart, K.slice = start, slice
	local nextFrame = stats.frames + 1
	stats.frames, stats.live, stats.active = nextFrame, 0, nextFrame
	local stop = start + slice
	if not bg or yield then
		for _ = 1, #first do
			if debugprofilestop() >= stop then break end
			local fn = table.remove(first, 1)
			firstSet[fn] = nil
			local ok, err
			if WC.Perf and WC.Perf.Call then ok, err = WC.Perf.Call("draw " .. (names[fn] or "?"), fn)
			else ok, err = pcall(fn) end
			if not ok then problem(fn, err) end
		end
		if yield or state ~= 2 then
			if ready0.head then dispatch(stop, 0, InCombatLockdown()) end
			stats.active = nil
			if not yield and state == 1 and #first == 0 and ready0.head == nil and not K.repeatInput then
				state = 0
				hideRunner(self)
			end
			return
		end
	end
	local fight = InCombatLockdown()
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
	local target, tally = K.watched, K.counts
	local served, last
	-- Only runnable competitors need a share of the deadline.
	local ordinary = #jobs > 0 and not fight
	if fight then
		for job in pairs(combat) do
			if queued[job] == jobs then ordinary = true break end
		end
	end
	local product = ready0.head or ready1.head or ready2.head or ready3.head
	while fight and product and not product.combat do
		unlink(product)
		append(product, deferred)
		product = ready0.head or ready1.head or ready2.head or ready3.head
	end
	-- Leave the final turn for ordinary jobs and the page's own OnUpdate.
	local floor = math.min(MIN_SLICE, slice / 4)
	local workStop = (ordinary or product) and stop - floor or stop
	if #first > 0 and not K.overran then
		for _ = 1, #first do
			if debugprofilestop() >= stop then break end
			local fn = table.remove(first, 1)
			firstSet[fn] = nil
			last = fn
			local ok, err
			if WC.Perf and WC.Perf.Call then ok, err = WC.Perf.Call("draw " .. (names[fn] or "?"), fn)
			else ok, err = pcall(fn) end
			if not ok then problem(fn, err) end
		end
		K.overran = debugprofilestop() >= stop or nil
	else
		K.overran = nil
	end
	if ready0.head then dispatch(#urgent > 0 and workStop - floor or workStop, 0, fight) end
	local later = ready1.head or ready2.head or ready3.head
	local hi, hlast = serve(urgent, later and workStop - 0.2 or workStop, target, fight)
	if later or ready0.head then
		dispatch(workStop, 3, fight)
	elseif deferred.head then
		restoreDeferred()
	end
	if not tally and #jobs == 0 then
		stats.active = nil
		if #urgent == 0 and ready1.head == nil and ready2.head == nil and ready3.head == nil then
			if state == 2 then unwatch() end
			K.yielded = nil
			if #first == 0 and ready0.head == nil and not K.repeatInput and state ~= 0 then state = 0; hideRunner(self) end
		end
		return
	end
	if fight and not next(combat) then
		if tally then tally.combat = (tally.combat or 0) + 1 end
		stats.active = nil
		return
	end
	local lo, llast = serve(jobs, stop, target, fight)
	served, last = hi or lo, llast or hlast or last
	if tally then
		if fight and target and not combat[target] then
			tally.combat = (tally.combat or 0) + 1
		else
			local key = served and "ran" or (last and names[last]) or "frame setup"
			tally[key] = (tally[key] or 0) + 1
		end
	end
	stats.active = nil
	if #jobs == 0 and #urgent == 0 and ready1.head == nil and ready2.head == nil and ready3.head == nil then
		if state == 2 then unwatch() end
		K.yielded = nil
		if #first == 0 and ready0.head == nil and not K.repeatInput and state ~= 0 then state = 0; hideRunner(self) end
	end
end)
function WC.First(fn)
	if firstSet[fn] then return end
	names[fn] = names[fn] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown draw"
	firstSet[fn] = true
	first[#first + 1] = fn
	if state == 0 then state = 1; showRunner(runner) end
end
-- the slice running now: when it began (debugprofilestop, its identity: one deadline for every job it serves), its ms
-- and when the job running now was given its turn, for a job's own account of what it got; nothing outside the
-- runner's frame
function WC.Slice() if K.stats.active then return K.lastStart, K.slice, K.turnAt end end
-- Ordinary WC callbacks change queues only between frames. Combat is opt-in.
function WC.Background(job, frameCounts, direction, combat)
	local q = direction and urgent or jobs
	K.combat[job] = combat and true or nil
	if frameCounts then K.watched, K.counts = job, frameCounts end
	if queued[job] then
		local to = queued[job] ~= q and q or nil
		if to and not moves[job] then moves[#moves + 1] = job end
		moves[job] = to
		return
	end
	queued[job] = q
	names[job] = names[job] or debugstack(2, 1, 0):match("^[^%c]+") or "unknown job"
	q[#q + 1] = job
	if state ~= 2 then watch() end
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
