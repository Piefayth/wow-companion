-- Only work that can run without further player input or server events can drain.
local function pending()
	local bg = WC and WC.Kept and WC.Kept("Background")
	if bg and bg.runner and bg.runner:IsShown() then return "background runner" end
	local C = HarvestChecklist
	if C then
		local r = C.LoadLog and C.LoadLog.read
		if r and not (r.ended or r.error) then return "journal read active" end
		if r and r.kept and not (r.kept.ended or r.kept.error) then return "journal kept read active" end
		if C.BookStore and next(C.BookStore.jobs) then
			return "BookStore job " .. tostring((next(C.BookStore.jobs)))
		end
	end
	local u = WowCompanionCompendium and WowCompanionCompendium.BookUI
	if u and u.page and u.page:IsVisible() and (u.waiting or (u.model and u.model.waiting)) then
		return "Compendium page"
	end
end

local function run(opts)
	local limit, dt = opts.limit or 600, opts.dt or 1 / 60
	local prev, reason
	for frame = 1, limit do
		opts.step(frame, dt)
		reason = opts.pending()
		if reason then
			prev = nil
		else
			local now = opts.state()
			if now == prev then return frame end
			prev = now
		end
	end
	error("did not settle within " .. limit .. " frames: " .. (reason or "state changing"), 2)
end

return { pending = pending, run = run }
