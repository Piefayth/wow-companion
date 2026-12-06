-- Background work, one owner and one budget a frame (a list laid on past its view, the auction
-- catalogue built and its orders sorted, a list's rows made, a search matched, the journal read, the
-- walking maps' tiles, the Compendium's places, index and readers): each a job that does
-- what it can before the clock passes the stop it is given and says whether it is done. Several
-- slicers, each with a budget of its own, together took 9 to 12 ms of one frame (2026-12-05); here
-- they take turns within WC.SLICE ms, the first job of a frame the one after the last frame's last.
-- WC.Background(job) adds job (once: a job already waiting is not added again); job(stop) -> true
-- when it has nothing left. Out of a fight only: a fight's frames are the player's. A job that
-- throws is stopped and says so, as a problem with its error (WC.Problem: in chat once, and in
-- Settings' Status), never left out silently; its owner adding it again runs it again.
-- WC.First(fn): fn runs at the start of the next frame, once however often asked, in a fight too: a
-- page's draw for what changed (ToolPage's Later). What it takes counts against the frame's slice, so
-- a draw a job's end asked for and the next slice never stack in one frame (a slice and a whole
-- shelf's draw, each in its own budget, took 7.7 to 9 ms of a frame, 2026-12-06).
WC.SLICE = 3
local jobs, turn = {}, 1
local first, firstSet = {}, {}
local runner = CreateFrame("Frame")
runner:Hide()
local function problem(fn, err)
	local at = debug.getinfo(fn, "S")
	WC.Problem(("Background work stopped (%s:%s): %s"):format(tostring(at and at.short_src or "?"):match("[^/\\]+$") or "?",
		tostring(at and at.linedefined or "?"), tostring(err)))
end
runner:SetScript("OnUpdate", function(self)
	local start = debugprofilestop()
	if #first > 0 then
		local fns = first
		first, firstSet = {}, {}
		for _, fn in ipairs(fns) do
			local ok, err = pcall(fn)
			if not ok then problem(fn, err) end
		end
	end
	if #jobs == 0 then
		if #first == 0 then self:Hide() end
		return
	end
	if InCombatLockdown() then return end
	local stop = start + WC.SLICE
	local tried = 0
	while #jobs > 0 and tried < #jobs and debugprofilestop() < stop do
		if turn > #jobs then turn = 1 end
		local job = jobs[turn]
		local ok, done = pcall(job, stop)
		if not ok then problem(job, done) end
		if not ok or done then
			table.remove(jobs, turn)
		else
			turn, tried = turn + 1, tried + 1
		end
	end
end)
function WC.First(fn)
	if firstSet[fn] then return end
	firstSet[fn] = true
	first[#first + 1] = fn
	runner:Show()
end
function WC.Background(job)
	for _, j in ipairs(jobs) do if j == job then return end end
	jobs[#jobs + 1] = job
	runner:Show()
end
