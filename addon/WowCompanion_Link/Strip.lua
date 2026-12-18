-- dev-load: never (the channel, never changed in the live game: CLAUDE.md, Changing the channel)
-- Region zero holds the position independently of the queue in region one.
local Strip = {}
WC.Strip = Strip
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
	local function encode(start, bytes)
		local n = #bytes
		local a, b = 0, 0
		for i = 1, n do
			a = (a + bytes:byte(i)) % 16777216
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
			cell(start + 5 + k, bytes:byte(p + 1) or 0, bytes:byte(p + 2) or 0, bytes:byte(p + 3) or 0)
		end
		return start + cells
	end

	local function draw(bytes, value)
		if not value and not bytes then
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
		if bytes then
			local finish = encode(FACT, bytes)
			-- Allocate complete rows. Padding also keeps the command background stable.
			cells = math.ceil(finish / COLS) * COLS
			for i = finish, cells - 1 do cell(i, 0, 0, 0) end
		end
		pool.used = cells
		frame:SetSize(COLS * CELL, math.ceil(cells / COLS) * CELL)
		frame:Show()
	end

	local function finish(entry, ok, inbox)
		entry.bytes = nil
		if entry.done then entry.done(ok, inbox) end
	end
	local function nextStrip()
		if hideTimer then hideTimer:Cancel() end
		showing = table.remove(queue, 1)
		local shown = showing
		local ok, err = WC.Perf.Call("Link strip draw", draw, shown and shown.bytes, fact)
		if not ok then
			WC.Problem(tostring(err))
			if shown then finish(shown, false) return nextStrip() end
		end
		if not shown then return end
		hideTimer = C_Timer.NewTimer(shown.seconds, function()
			if showing ~= shown then return end
			finish(shown, false)
			nextStrip()
		end)
	end

	local function payload(msg)
		if not WC.Wire.Check(msg, "Strip1") then return end
		local bytes = WC.Wire.Bin(msg)
		if #bytes <= MAX_BYTES then return bytes end
	end

	-- The pending entry outlives its bytes. A retry redraws the same claim
	-- with a new attempt, and a late projection can still confirm it.
	local pending, serial = { ask_cmd = {}, compact = {} }, 0
	function Strip.Post(msg, done, seconds)
		if not msg or msg.kind == "position" then
			local bytes = msg and WC.Wire.Bin(msg)
			if bytes == fact then
				if frame then place() end
				return
			end
			draw(showing and showing.bytes, bytes)
			fact = bytes
			return
		end
		local answer = msg.kind == "answer"
		if not answer and WC.Link.Unheard() then
			if done then done(false) end
			return
		end
		if msg.text then
			msg.text = msg.text:gsub("\r\n", "\n"):gsub("[%z\1-\9\11-\31\127]", " "):gsub("\194[\128-\159]", " ")
		end
		local retries = pending[msg.kind]
		local entry = retries and retries[msg.slot]
		if answer then
			entry = { key = msg.key, seconds = seconds or 3 }
		else
			if not entry or entry.text ~= msg.text then
				serial = serial + 1
				entry = { kind = msg.kind, slot = msg.slot, text = msg.text, attempt = 0, seconds = 2.5,
					key = ("%d%06d%06d"):format(time(), WC.Link.Loads(), serial) }
			elseif entry.bytes then
				return entry.key
			end
			entry.attempt = entry.attempt + 1
			msg.key, msg.attempt = entry.key, entry.attempt
		end
		entry.bytes = payload(msg)
		if answer and not entry.bytes then
			entry.bytes = payload({ kind = "answer", key = msg.key, ok = false,
				text = "Invalid or oversized strip answer. Send less, one section at a time." })
		end
		if not entry.bytes then
			if done then done(false) end
			return
		end
		if retries then retries[msg.slot] = entry end
		entry.done = done
		queue[#queue + 1] = entry
		if not showing then nextStrip() end
		return entry.key
	end

	function Strip.Receipt(inbox)
		local key = inbox.claim or inbox.key
		local entry = showing and showing.key == key and showing
		if not entry and inbox.claim then
			for _, retries in pairs(pending) do
				local candidate = retries[inbox.slot]
				if candidate and candidate.key == key then entry = candidate break end
			end
		end
		if not entry then return end
		local retries = pending[entry.kind]
		local ok = not inbox.refused
		if retries then
			ok = inbox.claim == key
			if ok and retries[entry.slot] == entry then retries[entry.slot] = nil end
		end
		if showing == entry then
			nextStrip()
		else
			-- A claim can arrive before a queued retry is drawn.
			for i, queued in ipairs(queue) do
				if queued == entry then table.remove(queue, i) break end
			end
		end
		finish(entry, ok, inbox)
	end
	WC.Link.SetStrip(Strip)
	WC.Link.Handle("receipt", function(inbox)
		Strip.Receipt(inbox)
		if inbox.answer then WC.Send("COMPANION_ANSWER", inbox.answer) end
		if inbox.refused and not inbox.field then WC.Say("|cffff7777" .. inbox.refused .. "|r") end
		return "receipt: " .. inbox.key
	end)
end
