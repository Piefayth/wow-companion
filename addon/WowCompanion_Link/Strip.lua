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
--   WowCompanion_Strip.Command(words, done)  a command for the companion, queued, none while it
--                                            is not heard; done(read) once read or given up
WowCompanion_Strip = WowCompanion_Strip or {}
WC.Strip = WowCompanion_Strip
do
	local CELL, COLS = 4, 256
	local frame, pool, hideTimer
	local function build()
		frame = CreateFrame("Frame", "WowCompanionStrip", UIParent)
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
		for i = cells, #pool do pool[i]:Hide() end
		-- unused cells of the last row stay black, which decodes as padding
		for i = cells, rows * COLS - 1 do cell(i, 0, 0, 0) end
		frame:Show()
	end

	-- One strip shows at a time; the rest wait their turn in order, so no strip
	-- is drawn over another (two reads queued for a fight's end each failed, the
	-- second drawn over the first, 2026-11-22). A strip with a key (a read's
	-- "WCREQ <id>\n", a command's nonce) is taken down when the companion answers
	-- `read` with that key, which it does the moment it has decoded it; any strip
	-- gives way after its seconds (no companion, or no key).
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
			geterrorhandler()(err)
			return nextStrip()
		end
		hideTimer = C_Timer.NewTimer(shown.seconds, function()
			if showing ~= shown then return end
			if shown.done then shown.done(false) end
			nextStrip()
		end)
	end
	local function enqueue(text, key, seconds, done)
		queue[#queue + 1] = { text = text, key = key, seconds = seconds, done = done }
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

	-- A command for the companion: "WCCMD <nonce> <words>" (src/requests.rs). A
	-- fresh nonce for every draw gets a repeated command past the companion's
	-- same-strip dedupe; one it never reads gives way after COMMAND_SECONDS.
	-- done(read), when given, is told which. None is drawn while the companion is
	-- not heard (WC.Link.Unheard): done(false) at once.
	local COMMAND_SECONDS = 2.5
	function WowCompanion_Strip.Command(words, done)
		if WC.Link.Unheard() then
			if done then done(false) end
			return
		end
		local nonce = ("%d%04d"):format(time(), math.random(0, 9999))
		enqueue(("WCCMD %s %s"):format(nonce, words), nonce, COMMAND_SECONDS, done)
	end
	WC.Link.Handle("read", function(inbox)
		local key = tostring(inbox.key)
		if showing and showing.key == key then
			if showing.done then showing.done(true) end
			nextStrip()
		end
		return "read: " .. key
	end)
end
