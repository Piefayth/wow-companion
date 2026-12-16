-- dev-load: never (the channel, never changed in the live game: CLAUDE.md, Changing the channel)
-- One pixel grid, two independent lifetimes. The first eighth of row one
-- carries the current fact even while a queued command occupies the rest.
-- Both frames use the same two marks, byte count and two 24-bit sums.
WowCompanion_Strip = WowCompanion_Strip or {}
WC.Strip = WowCompanion_Strip
do
	local CELL, COLS = 4, 256
	local FACT = COLS / 8
	local MAX_BYTES = (64 * COLS - FACT - 5) * 3
	local frame, pool, hideTimer, fact, showing
	local queue = {}
	local function build()
		local grid = WC.ChildFrame("Frame", UIParent, true, "WowCompanionStrip")
		grid:SetIgnoreParentScale(true)
		grid:SetFrameStrata("TOOLTIP")
		grid:SetFrameLevel(9999)
		grid:Hide()
		frame, pool = grid, {}
	end
	local function place()
		local _, h = GetPhysicalScreenSize()
		frame:SetScale(768 / h)
		frame:ClearAllPoints()
		frame:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", 0, 0)
	end
	local function cell(i, r, g, b)
		local t = pool[i]
		if not t then
			t = frame:CreateTexture(nil, "OVERLAY")
			t:SetSize(CELL, CELL)
			pool[i] = t
		end
		local col, row = i % COLS, math.floor(i / COLS)
		t:ClearAllPoints()
		t:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", col * CELL, row * CELL)
		t:SetColorTexture(r / 255, g / 255, b / 255, 1)
		t:Show()
	end
	local function triple(v)
		return math.floor(v / 65536) % 256, math.floor(v / 256) % 256, v % 256
	end
	local function encode(start, text)
		local n = #text
		local a, b = 0, 0
		for i = 1, n do
			a = (a + text:byte(i)) % 16777216
			b = (b + a) % 16777216
		end
		local cells = 5 + math.ceil(n / 3)
		cell(start, 0xC0, 0xFF, 0xEE)
		cell(start+1, 0x12, 0x34, 0x56)
		cell(start+2, triple(n))
		cell(start+3, triple(a))
		cell(start+4, triple(b))
		for k = 0, math.ceil(n / 3) - 1 do
			local p = k * 3
			cell(start + 5 + k, text:byte(p + 1) or 0, text:byte(p + 2) or 0, text:byte(p + 3) or 0)
		end
		return start + cells
	end

	local function draw(text, value)
		if not value and not text then
			if frame then frame:Hide() end
			return
		end
		if not frame then build() end
		place()
		local cells = 0
		if value then
			assert(#value <= (FACT - 5) * 3, "strip fact exceeds reserved cells")
			cells = encode(0, value)
		end
		for i = cells, (pool.used or 0) - 1 do if pool[i] then pool[i]:Hide() end end
		if text then
			local finish = encode(FACT, text)
			-- Allocate complete rows. Padding also keeps the command background stable.
			cells = math.ceil(finish / COLS) * COLS
			for i = finish, cells - 1 do cell(i, 0, 0, 0) end
		end
		pool.used = cells
		frame:SetSize(COLS * CELL, math.ceil(cells / COLS) * CELL)
		frame:Show()
	end

	function WowCompanion_Strip.Fact(value)
		if value == fact then
			if frame then place() end
			return
		end
		draw(showing and showing.text, value)
		fact = value
	end

	-- A receipt can retire only its own key.
	local function nextStrip()
		if hideTimer then hideTimer:Cancel() end
		showing = table.remove(queue, 1)
		local shown = showing
		local ok, err = WC.Perf.Call("Link strip draw", draw, shown and shown.text, fact)
		if not ok then
			if shown and shown.done then shown.done(false) end
			WC.Problem(tostring(err))
			if shown then return nextStrip() end
		end
		if not shown then return end
		hideTimer = C_Timer.NewTimer(shown.seconds, function()
			if showing ~= shown then return end
			if shown.done then shown.done(false) end
			nextStrip()
		end)
	end
	local function enqueue(text, key, seconds, done, request)
		queue[#queue + 1] = { text = text, key = key, seconds = seconds, done = done, request = request }
		if not showing then nextStrip() end
	end
	-- The reader captures 64 rows. Preserve the request key on overflow.
	function WowCompanion_Strip.Send(text, seconds)
		text = tostring(text or "")
		if #text > MAX_BYTES then
			local head = text:match("^WCREQ [^\n]+\n") or ""
			text = ("%sSTRIP TOO LONG: %d bytes, the reader takes %d. Send less: one section at a time, or a :sub of it."):format(head, #text, MAX_BYTES)
		end
		enqueue(text, text:match("^WCREQ ([^\n]+)\n"), seconds or 3)
		return #text
	end

	-- One retry identity per conversation and verb. A late ledger line can
	-- still confirm the current draft after the strip has timed out.
	local pending, serial = {}, 0
	function WowCompanion_Strip.Command(words, done)
		if WC.Link.Unheard() then
			if done then done(false) end
			return
		end
		local verb, slot = words:match("^(%S+) (%S+)")
		local thread = (verb == "ask" or verb == "compact") and verb .. " " .. slot
		local request = pending[thread]
		if not request or request.words ~= words then
			serial = serial + 1
			request = { thread = thread, words = words, slot = slot == "main" and "" or slot,
				key = ("%d%06d%06d"):format(time(), WC.Link.Loads and WC.Link.Loads() or 0, serial) }
			if thread then pending[thread] = request end
		elseif request.sending then
			return request.key
		end
		-- A retry is a new presentation of the same ledger claim.
		request.attempt = (request.attempt or 0) + 1
		local text = ("WCCMD %s %d %s"):format(request.key, request.attempt, words)
		if #text > MAX_BYTES then
			if done then done(false) end
			return
		end
		request.sending, request.done = true, done
		enqueue(text, request.key, 2.5, function(ok, inbox)
			request.sending = false
			if done then done(ok, inbox) end
		end, request)
		return request.key
	end

	function WowCompanion_Strip.Receipt(inbox)
		local key = tostring(inbox.rejected or inbox.submission or inbox.key)
		local visible = showing and showing.key == key
		local request = visible and showing.request
		if not visible then
			for _, r in pairs(pending) do
				if r.key == key then request = r break end
			end
		end
		local thread = request and request.thread
		local ok = not inbox.rejected
		if thread then
			ok = tonumber(inbox.job) ~= nil and (inbox.accepted == true or
				(inbox.kind == "log" and tonumber(inbox.n) ~= nil))
			if ok then
				if pending[thread] == request then pending[thread] = nil end
				if inbox.kind == "read" then inbox.slot = request.slot end
			end
		end
		if visible then
			local done = showing.done
			nextStrip()
			if done then done(ok, inbox) end
		elseif thread and ok then
			-- Acceptance may beat a queued retry.
			for i, entry in ipairs(queue) do
				if entry.key == key then table.remove(queue, i) break end
			end
			if request.done then request.done(true, inbox) end
		end
	end
	WC.Link.Handle("read", function(inbox)
		WowCompanion_Strip.Receipt(inbox)
		return "read: " .. tostring(inbox.key)
	end)
	if WC.Link.SetStrip then WC.Link.SetStrip(WowCompanion_Strip) end
end
