-- dev-load: never (the channel, never changed in the live game: CLAUDE.md, Changing the channel)
-- The data strip: game-to-PC without a reload. Bytes
-- drawn as solid colour cells, three bytes a cell, in the very bottom-right
-- corner, shown only for a moment and then gone; the PC screenshots that corner
-- and decodes it (src/strip.rs). Pixel-exact: the frame ignores the UI scale
-- and is scaled so one unit is one screen pixel.
--   cell 0, 1: magic C0FFEE, 123456   cell 2: byte length
--   cell 3: sum of bytes, cell 4: sum of running sums (both mod 2^24)
--   cell 5 on: the bytes, 3 per cell, zero padded
-- Cells fill left to right along the bottom row, then rows upward.
--   WowCompanion_Strip.Send(text, seconds)   a payload (a data read), queued
--   WowCompanion_Strip.Command(words, done) returns the nonce. For ask and compact,
--   success means the ledger accepted the request. Other commands report transport.
--   WowCompanion_Strip.Name(session, name)  this load named in the corner, or nil (Link.lua)
WowCompanion_Strip = WowCompanion_Strip or {}
WC.Strip = WowCompanion_Strip
do
	local CELL, COLS = 4, 256
	local frame, pool, hideTimer
	local function build()
		frame = WC.ChildFrame("Frame", UIParent, true, "WowCompanionStrip")
		frame:SetIgnoreParentScale(true)
		frame:SetFrameStrata("TOOLTIP")
		frame:SetFrameLevel(9999)
		frame:Hide()
		pool = {}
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
	local function draw(text)
		if not frame then build() end
		place()
		local n = #text
		local a, b = 0, 0
		for i = 1, n do
			a = (a + text:byte(i)) % 16777216
			b = (b + a) % 16777216
		end
		local cells = 5 + math.ceil(n / 3)
		local rows = math.ceil(cells / COLS)
		frame:SetSize(COLS * CELL, rows * CELL)
		cell(0, 0xC0, 0xFF, 0xEE)
		cell(1, 0x12, 0x34, 0x56)
		cell(2, triple(n))
		cell(3, triple(a))
		cell(4, triple(b))
		for k = 0, math.ceil(n / 3) - 1 do
			local p = k * 3
			cell(5 + k, text:byte(p + 1) or 0, text:byte(p + 2) or 0, text:byte(p + 3) or 0)
		end
		local total = rows * COLS
		for i = total, (pool.used or 0) - 1 do pool[i]:Hide() end
		pool.used = total
		-- unused cells of the last row stay black, which decodes as padding
		for i = cells, total - 1 do cell(i, 0, 0, 0) end
		frame:Show()
	end

	-- This load named for the PC while it is unanswered (Link.lua): seven cells
	-- in the screen's very corner, under any strip (the last seven of the bottom
	-- row, src/cells.rs `Shot::named`): two marks, the UI session's number and the
	-- load's name (36 bits each, two cells of 18), then a check over the four
	-- (1, 3, 5, 7 times each, mod 2^18), every channel 6 bits so the cells stay
	-- dark. Drawn once; nothing per frame.
	local named, nameCells = nil, {}
	local SIX, CELL18 = 64, 262144
	local function six(v)
		return { math.floor(v / 4096), math.floor(v / SIX) % SIX, v % SIX }
	end
	function WowCompanion_Strip.Name(session, name)
		if not session then
			if named then named:Hide() end
			return
		end
		if not named then
			named = WC.ChildFrame("Frame", UIParent, true, "WowCompanionStripName")
			named:SetIgnoreParentScale(true)
			named:SetFrameStrata("TOOLTIP")
			named:SetFrameLevel(9998)
			named:SetSize(7 * CELL, CELL)
		end
		local _, h = GetPhysicalScreenSize()
		named:SetScale(768 / h)
		named:ClearAllPoints()
		named:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", 0, 0)
		local parts = { math.floor(session / CELL18), session % CELL18, math.floor(name / CELL18), name % CELL18 }
		local check = (parts[1] + 3 * parts[2] + 5 * parts[3] + 7 * parts[4]) % CELL18
		local cells = { { 0x21, 0x0A, 0x33 }, { 0x0D, 0x2E, 0x17 }, six(parts[1]), six(parts[2]), six(parts[3]), six(parts[4]), six(check) }
		for i, c in ipairs(cells) do
			local t = nameCells[i]
			if not t then
				t = named:CreateTexture(nil, "OVERLAY")
				t:SetSize(CELL, CELL)
				t:SetPoint("BOTTOMLEFT", named, "BOTTOMLEFT", (i - 1) * CELL, 0)
				nameCells[i] = t
			end
			t:SetColorTexture(c[1] / 255, c[2] / 255, c[3] / 255, 1)
		end
		named:Show()
	end

	-- One strip at a time. A receipt can retire only its own key.
	local queue, showing = {}, nil -- showing: the entry drawn now
	local function nextStrip()
		if hideTimer then hideTimer:Cancel() end
		showing = table.remove(queue, 1)
		if not showing then
			if frame then frame:Hide() end
			return
		end
		local shown = showing
		local ok, err = WC.Perf.Call("Link strip draw", draw, shown.text)
		if not ok then
			if shown.done then shown.done(false) end
			geterrorhandler()(err)
			return nextStrip()
		end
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
	-- text: the payload (any bytes); seconds: how long it may wait to be read once
	-- drawn (default 3)
	-- The reader takes the corner 256 px tall (src/cells.rs FULL_HEIGHT): 64 rows of
	-- 256 cells, 5 of them the header. A longer strip was drawn whole and never read,
	-- so the read timed out saying nothing arrived (2026-12-09: "steps run" was 55 KB).
	-- Past it, the reader is told so instead, under the same key.
	local MAX_BYTES = (64 * COLS - 5) * 3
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
		request.sending, request.done = true, done
		enqueue(("WCCMD %s %s"):format(request.key, words), request.key, 2.5, function(ok, inbox)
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
