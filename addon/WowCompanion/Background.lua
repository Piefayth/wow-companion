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
WC.SLICE = 3
local jobs, turn = {}, 1
local runner = CreateFrame("Frame")
runner:Hide()
runner:SetScript("OnUpdate", function(self)
	if #jobs == 0 then return self:Hide() end
	if InCombatLockdown() then return end
	local stop = debugprofilestop() + WC.SLICE
	local tried = 0
	while #jobs > 0 and tried < #jobs and debugprofilestop() < stop do
		if turn > #jobs then turn = 1 end
		local job = jobs[turn]
		local ok, done = pcall(job, stop)
		if not ok then
			local at = debug.getinfo(job, "S")
			WC.Problem(("Background work stopped (%s:%s): %s"):format(tostring(at and at.short_src or "?"):match("[^/\\]+$") or "?",
				tostring(at and at.linedefined or "?"), tostring(done)))
		end
		if not ok or done then
			table.remove(jobs, turn)
		else
			turn, tried = turn + 1, tried + 1
		end
	end
end)
function WC.Background(job)
	for _, j in ipairs(jobs) do if j == job then return end end
	jobs[#jobs + 1] = job
	runner:Show()
end
