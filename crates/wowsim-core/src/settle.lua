-- Single owner of run-until-settled across Session, offline reload, and checklist tests.
local function pendingTimer()
	local dispatch = debug.getregistry().dispatch
	local list = (dispatch and dispatch.timers and dispatch.timers()) or rawget(_G, "TIMERS")
	if not list then return nil end
	local label = rawget(_G, "HandlerLabel")
	for _, t in ipairs(list) do
		if not t.cancelled and t.n == 1 then
			local fn = t.src or t.fn
			if label and fn then return "pending timer " .. label(t, fn) end
			local info = type(fn) == "function" and debug.getinfo(fn, "S")
			local where = info and (info.source .. ":" .. info.linedefined)
			return "pending timer" .. (where and (" (" .. where .. ")") or "")
		end
	end
	return nil
end

local function pending()
	local fight = InCombatLockdown and InCombatLockdown() == true
	local bg = WC and WC.Kept and WC.Kept("Background")
	if bg then
		for _, job in ipairs(bg.jobs) do
			if not fight or bg.combat[job] then
				return "bg.jobs (" .. tostring(bg.names[job]) .. ")"
			end
		end
		for _, job in ipairs(bg.urgent) do
			if not fight or bg.combat[job] then
				return "bg.urgent (" .. tostring(bg.names[job]) .. ")"
			end
		end
		if #bg.first > 0 then
			return "bg.first (" .. tostring(bg.names[bg.first[1]]) .. ")"
		end
		local d = bg.deferred and bg.deferred.head
		while d do
			if not fight or d.combat then
				return "bg.deferred (" .. tostring(d.key) .. ")"
			end
			d = d.next
		end
		if bg.repeatInput then return "bg.repeatInput" end
		for tier = 0, 3 do
			local n = bg.ready and bg.ready[tier] and bg.ready[tier].head
			while n do
				if not fight or n.combat then
					return "bg.ready[" .. tier .. "] (" .. tostring(n.key) .. ")"
				end
				n = n.next
			end
		end
	end
	local C = HarvestChecklist
	if C and not fight then
		local r = C.LoadLog and C.LoadLog.read
		if r and not (r.ended or r.error) then return "journal read active" end
		if r and r.kept and not (r.kept.ended or r.kept.error) then return "journal kept read active" end
		if C.BookStore and next(C.BookStore.jobs) ~= nil then
			return "BookStore job " .. tostring((next(C.BookStore.jobs)))
		end
	end
	if not fight and WowCompanionCompendium and WowCompanionCompendium.BookUI then
		local u = WowCompanionCompendium.BookUI
		if u.page and u.page:IsVisible() and (u.waiting or (u.model and u.model.waiting)) then
			return "BookUI waiting"
		end
	end
	return pendingTimer()
end

local function snapshot(extra)
	local C = HarvestChecklist
	local errs = rawget(_G, "ERRCOUNT") or (rawget(_G, "LUA_ERRORS") and #LUA_ERRORS or 0)
	local probs = WC and WC.Problems and #WC.Problems() or 0
	local marks = 0
	local st = WC and WC.Kept and WC.Kept("Startup")
	if st and st.marks then for _ in pairs(st.marks) do marks = marks + 1 end end
	local solves = C and C.BookStore and C.BookStore.solves or 0
	local built = C and C.BookIndex and C.BookIndex.built and 1 or 0
	local claims = C and C.BookStore and C.BookStore.claimsDone and 1 or 0
	local cat = WC and WC.AuctionBuying and WC.AuctionBuying.cat
	local catVer = cat and ((cat.version or 0) .. "/" .. (cat.ordered or 0)) or ""
	return table.concat({ errs, probs, marks, solves, built, claims, catVer, extra and extra() or "" }, ":")
end

local function run(opts)
	local dt = opts.dt or 1 / 60
	local limit = opts.limit or 600
	local minFrame = opts.minFrame or 1
	local prev, lastWhy
	for frame = 1, limit do
		opts.step(frame, dt)
		if frame >= minFrame then
			local why = pending()
			if why then
				prev, lastWhy = nil, why
			else
				local now = snapshot(opts.extraState)
				if now == prev then return frame end
				lastWhy = prev and ("state changed " .. prev .. " -> " .. now) or ("quiet " .. now)
				prev = now
			end
		end
	end
	local lastErr = rawget(_G, "LASTERR")
	local errs = rawget(_G, "LUA_ERRORS")
	if not lastErr and errs and #errs > 0 then lastErr = tostring(errs[#errs]) end
	error(
		"did not settle within " .. limit .. " frames: " .. tostring(lastWhy)
			.. (lastErr and (" (last error: " .. lastErr .. ")") or ""),
		2
	)
end

return { pending = pending, snapshot = snapshot, run = run }
