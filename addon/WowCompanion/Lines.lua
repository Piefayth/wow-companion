-- Detail lines and striped tables (WC.Lines): one shared renderer for ToolPage's details pane
-- and the Chat side panel. Draws headings (small gold capitals on a thin vine), key/value facts,
-- wrapped notes, icons, progress bars (Style.Bar), ladders with volume bars, items side by side
-- as their tooltips (a line with tips = { left, right }: Style.ItemTip lines; heads, deltas), and striped
-- multi-column tables inside Style.Container frames. Every lazily created frame uses WC.ChildFrame
-- so drawing mid-fight never triggers SmartNavigation's parented-frame hook (docs/game-code-rules.md).
--
-- WC.Lines(parent) -> view:
--   view:Lay(list, width, startY) -> bottomY (negative from parent's TOPLEFT)
--   view:Hide()
--   view.LINE_PITCH, view.TABLE_PITCH, view.TABLE_GAP
local S = WC.Style

local LINE_PITCH = 24
local ICON_SIZE, ICON_GAP = 18, 6
local COL_GAP, TABLE_PAD = 18, 8
local TABLE_AIR, TABLE_GAP = 5, 10
local TABLE_PITCH = 16 + 2 * TABLE_AIR + 2
local BAR_H, BAR_GAP = 10, 6
local TIPS_GAP = 16

local LINE_PARTS = { "left", "right", "sum", "bar", "wash", "stripe", "mark", "vine", "rule" }

local function makeParts(parent)
	local f = { left = S.Font(parent, S.FONT.row), right = S.Font(parent, S.FONT.row) }
	f.left:SetJustifyH("LEFT")
	f.bar = parent:CreateTexture(nil, "BACKGROUND", nil, 3)
	f.bar:SetColorTexture(1, 1, 1, 1)
	f.wash = parent:CreateTexture(nil, "BACKGROUND", nil, 2)
	f.wash:SetColorTexture(1, 1, 1, 1)
	f.stripe = S.Band(parent)
	f.sum = S.Font(parent, S.FONT.row)
	f.sum:SetJustifyH("RIGHT")
	f.cells = {}
	f.rule = S.Hairline(parent, "BACKGROUND", 2)
	f.rule:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
	f.mark = parent:CreateTexture(nil, "ARTWORK")
	f.mark:SetColorTexture(1, 1, 1, 1)
	f.mark:SetWidth(2)
	f.icon = parent:CreateTexture(nil, "ARTWORK")
	f.owner = parent
	f.vine = WC.ChildFrame("Frame", parent, true)
	f.vine:SetHeight(16)
	S.VineLine(f.vine, "Thin", false, true, true)
	return f
end

local function hideParts(f)
	if f.summary then f.summary:Hide() end
	if f.loading then f.loading:Hide() end
	for _, b in ipairs(f.tipBlocks or {}) do b:Hide() end
	for _, w in ipairs(f.tipWords or {}) do w:Hide() end
	if f.pick then f.pick:Hide() end
	if f.meter then f.meter:Hide() end
	for _, k in ipairs(LINE_PARTS) do f[k]:Hide() end
	for _, c in pairs(f.cells) do c:Hide() end
	S.Icon(f.owner, f.icon)
end

-- Next atomic UTF-8 character or WoW escape sequence in s starting at i -> end index j.
local function nextAtom(s, i)
	local b = s:byte(i)
	if not b then return i end
	if b == 124 then -- '|'
		local n = s:sub(i + 1, i + 1)
		if n == "c" then return math.min(#s, i + 9)
		elseif n == "r" or n == "|" then return math.min(#s, i + 1)
		elseif n == "T" or n == "A" or n == "H" then
			local close = s:find("|" .. n:lower(), i + 2, true)
			if close then return close + 1 end
		end
	end
	if b >= 240 then return math.min(#s, i + 3)
	elseif b >= 224 then return math.min(#s, i + 2)
	elseif b >= 192 then return math.min(#s, i + 1) end
	return i
end

function WC.Clip(text, limit)
	local i, cut = 1, 0
	for n = 1, limit do
		if i > #text then return text end
		i = nextAtom(text, i) + 1
		if n == limit - 3 then cut = i - 1 end
	end
	if i > #text then return text end
	return text:sub(1, cut) .. "..."
end

-- the ink of text's widest word: the narrowest a column of it can be without breaking a word
local function longestWord(text, measure)
	local w = 0
	for word in tostring(text or ""):gmatch("%S+") do w = math.max(w, measure(word)) end
	return w
end

-- Break only words that are themselves wider than maxW so SetWordWrap(true) never clips or
-- ellipsizes a long unbroken word inside a narrow column, while normal words stay intact.
local function breakLongWords(text, maxW, measure)
	text = tostring(text or "")
	if text == "" or not maxW or maxW <= 0 or measure(text) <= maxW then return text end
	local changed = false
	local out = text:gsub("(%S+)", function(word)
		if measure(word) <= maxW then return word end
		changed = true
		local pieces, piece, i, len = {}, "", 1, #word
		while i <= len do
			local j = nextAtom(word, i)
			local atom = word:sub(i, j)
			local try = piece .. atom
			if piece ~= "" and measure(try) > maxW then
				pieces[#pieces + 1] = piece
				piece = atom
			else
				piece = try
			end
			i = j + 1
		end
		if piece ~= "" then pieces[#pieces + 1] = piece end
		return table.concat(pieces, "\n")
	end)
	return changed and out or text
end

function WC.Lines(parent)
	local view = {
		LINE_PITCH = LINE_PITCH,
		TABLE_PITCH = TABLE_PITCH,
		TABLE_GAP = TABLE_GAP,
		TABLE_AIR = TABLE_AIR,
	}
	local pool, boxes = {}, {}
	local probe = S.Font(parent, S.FONT.row)
	local probeSmall = S.Font(parent, S.FONT.caption)
	probe:Hide()
	probeSmall:Hide()
	local function wide(text)
		probe:SetText(text or "")
		return probe:GetStringWidth()
	end
	local function wideSmall(text)
		probeSmall:SetText(text or "")
		return probeSmall:GetStringWidth()
	end

	-- two items side by side as their own tooltips (Style.TipBlock), a caption over each column,
	-- then lines under both (a comparison's changes, already in the game's words and colours)
	local function layTips(f, l, x, y, block)
		f.tipBlocks = f.tipBlocks or { S.TipBlock(parent), S.TipBlock(parent) }
		f.tipWords = f.tipWords or {}
		local colW = l.tips[2] and math.floor((block - TIPS_GAP) / 2) or block
		local n = 0
		local function say(text, face, at, top, w)
			n = n + 1
			local fs = f.tipWords[n] or S.Font(parent, face)
			f.tipWords[n] = fs
			fs:SetFontObject(face)
			fs:ClearAllPoints()
			fs:SetPoint("TOPLEFT", parent, "TOPLEFT", at, top)
			fs:SetWidth(w)
			fs:SetJustifyH("LEFT")
			fs:SetWordWrap(true)
			fs:SetText(text)
			fs:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3])
			fs:Show()
			return math.ceil(fs:GetStringHeight())
		end
		local headH = 0
		for c = 1, 2 do
			local head = l.heads and l.heads[c]
			if head and head ~= "" then
				headH = math.max(headH, say(head, S.FONT.caption, x + (c - 1) * (colW + TIPS_GAP), y, colW) + 4)
				f.tipWords[n]:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
			end
		end
		local tall = 0
		for c = 1, 2 do
			local lines = l.tips[c] or {}
			if #lines > 0 then
				local height = f.tipBlocks[c]:Set(lines, x + (c - 1) * (colW + TIPS_GAP), y - headH, colW)
				tall = math.max(tall, height)
			else
				f.tipBlocks[c]:Hide()
			end
		end
		local h = headH + tall
		if l.deltaHead then h = h + TIPS_GAP + say(l.deltaHead, S.FONT.row, x, y - h - TIPS_GAP, block) end
		for _, d in ipairs(l.deltas or {}) do h = h + 2 + say(d, S.FONT.row, x, y - h - 2, block) end
		return h
	end

	-- Visit only the current ink, not measurement strings or pooled spare lines.
	function view:EachText(visit)
		for i = 1, pool.used or 0 do
			local f = pool[i]
			visit(f.left)
			visit(f.right)
			visit(f.sum)
			for _, cell in pairs(f.cells) do visit(cell) end
			for _, word in ipairs(f.tipWords or {}) do visit(word) end
			for _, tip in ipairs(f.tipBlocks or {}) do tip:EachText(visit) end
			if f.summary then f.summary:EachText(visit) end
		end
	end

	function view:Hide()
		for i = 1, pool.used or #pool do hideParts(pool[i]) end
		pool.used = 0
		for i = 1, #boxes do boxes[i]:Hide() end
	end

	function view:Lay(list, width, startY)
		list = list or {}
		local x0 = 0
		local block = math.max(1, width or parent:GetWidth() or 1)
		local y = startY or 0

		local priceW, countW = 0, 0
		for _, l in ipairs(list) do
			if l.count then
				priceW = math.max(priceW, wide(l.text))
				countW = math.max(countW, wide(l.count))
			end
		end
		local countEnd = x0 + 10 + priceW + 16 + countW

		local cols = list.cols
		local tabled = cols ~= nil or list.striped == true
		local pad = tabled and TABLE_PAD or 0

		local colEnd, nameEnd, wides = {}, nil, {}
		if cols then
			for j, c in ipairs(cols) do
				local w = wideSmall(c.title)
				for _, l in ipairs(list) do
					local said = l.cells and l.cells[j]
					if said then w = math.max(w, wide(type(said) == "table" and said[1] or said)) end
					if type(l.cols) == "table" and l.cols[j] then w = math.max(w, wideSmall(l.cols[j])) end
				end
				wides[j] = w
			end
			-- Fit all columns, the name's too: each first gets its longest word (a word is never
			-- broken while the longest words fit side by side: "Angerfor ge", R8 hoj), then the room
			-- left is shared equally toward each one's whole ink, the narrowest filled first.
			if list.wrap then
				local mins = {}
				for j, c in ipairs(cols) do
					local m = longestWord(c.title, wideSmall)
					for _, l in ipairs(list) do
						local said = l.cells and l.cells[j]
						if said then m = math.max(m, longestWord(type(said) == "table" and said[1] or said, wide)) end
						if type(l.cols) == "table" and l.cols[j] then m = math.max(m, longestWord(l.cols[j], wideSmall)) end
					end
					mins[j] = m
				end
				local nameW, nameMin, inset = 0, 0, 0
				for _, row in ipairs(list) do
					if row.cells and (row.text or "") ~= "" then
						inset = math.max(inset, row.icon and (ICON_SIZE + ICON_GAP) or 0)
						local measure = row.kind == "dim" and wideSmall or wide
						nameW = math.max(nameW, measure(row.text))
						nameMin = math.max(nameMin, longestWord(row.text, measure))
					end
				end
				local parts = {}
				for j, w in ipairs(wides) do parts[j] = { min = mins[j], want = w, col = j } end
				if nameW > 0 then parts[#parts + 1] = { min = nameMin, want = nameW } end
				local room = block - 2 * pad - inset - (#parts - 1) * COL_GAP
				for _, p in ipairs(parts) do room = room - p.min end
				-- the longest words side by side are wider than the block: each part gets its share of
				-- the block by its longest word, and breakLongWords breaks what is still too wide
				if room < 0 then
					local total = 0
					for _, p in ipairs(parts) do total = total + p.min end
					for _, p in ipairs(parts) do p.min = p.min * (total + room) / total end
					room = 0
				end
				table.sort(parts, function(a, b) return a.want - a.min < b.want - b.min end)
				for i, p in ipairs(parts) do
					local grow = math.min(p.want - p.min, room / (#parts - i + 1))
					p.got = p.min + math.max(0, grow)
					room = room - math.max(0, grow)
				end
				for _, p in ipairs(parts) do
					if p.col then wides[p.col] = math.max(1, p.got) end
				end
			end
			local x = x0 + pad
			for j, c in ipairs(cols) do
				if c.side == "left" then
					colEnd[j] = x + wides[j]
					x = colEnd[j] + COL_GAP
				end
			end
			x = x0 + block - pad
			for j = #cols, 1, -1 do
				if cols[j].side ~= "left" then
					colEnd[j] = x
					x = x - wides[j] - COL_GAP
				end
			end
			nameEnd = x
		end

		local function cell(f, j, said, cy, c, small)
			local fs = f.cells[j]
			if not fs then
				fs = S.Font(parent, S.FONT.row)
				f.cells[j] = fs
			end
			fs:SetFontObject(small and S.FONT.caption or S.FONT.row)
			fs:ClearAllPoints()
			local left = cols[j].align == "left"
			fs:SetJustifyH(left and "LEFT" or "RIGHT")
			fs:SetPoint(left and "TOPLEFT" or "TOPRIGHT", parent, "TOPLEFT", left and colEnd[j] - wides[j] or colEnd[j],
				cy - (small and S.Baseline(S.SIZE.row, S.SIZE.caption) or 0))
			if list.wrap then
				local w = math.max(1, wides[j])
				fs:SetWidth(w)
				fs:SetWordWrap(true)
				if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
				fs:SetMaxLines(0)
				fs:SetText(breakLongWords(said or "", w, small and wideSmall or wide))
			else
				fs:SetWidth(0)
				fs:SetWordWrap(false)
				if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(false) end
				fs:SetMaxLines(1)
				fs:SetText(said)
			end
			fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
			fs:Show()
			return math.ceil(fs:GetStringHeight())
		end

		local boxCount, boxTop = 0, nil
		local function closeBox(bottom)
			if not boxTop then return end
			boxCount = boxCount + 1
			boxes[boxCount] = boxes[boxCount] or S.Container(parent)
			boxes[boxCount]:Set(x0, boxTop, block, boxTop - bottom)
			boxTop = nil
		end

		local nth = 0
		for i, l in ipairs(list) do
			local f = pool[i]
			if not f then
				f = makeParts(parent)
				pool[i] = f
			end
			hideParts(f)
			f.right:SetWidth(0)
			f.right:SetJustifyH("RIGHT")
			local kind = l.kind
			local h
			if l.summary then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - S.PANEL_PAD
				end
				f.summary = f.summary or S.Summary(parent)
				h = y - f.summary:Set(l.summary, x0, y, block)
			elseif l.tips then
				h = layTips(f, l, x0, y, block)
			elseif l.loading then
				f.loading = f.loading or S.Progress(parent)
				f.loading:ClearAllPoints()
				f.loading:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.loading:SetWidth(block)
				f.loading:Set(l.loading.done or 0, l.loading.total or 1, l.loading.words)
				f.loading:Show()
				h = f.loading:GetHeight()
			elseif kind == "lead" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				S.Type(f.left, "lead")
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.left:SetWidth(block)
				f.left:SetMaxLines(0)
				f.left:SetJustifyH("LEFT")
				f.left:SetText(l.text or "")
				f.left:Show()
				f.right:Hide()
				h = f.left:GetStringHeight() + 6
			elseif kind == "head" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				if i > 1 then y = y - 8 end
				f.left:SetFontObject(S.FONT.caps)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.left:SetWidth(0)
				f.left:SetText(l.text or "")
				f.left:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3])
				f.left:Show()
				local said = l.value or ""
				f.right:SetFontObject(S.FONT.caption)
				f.right:ClearAllPoints()
				f.right:SetText(said)
				f.right:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				f.right:SetShown(said ~= "")
				local under = said ~= "" and f.left:GetStringWidth() + f.right:GetStringWidth() + 40 > block
				f.right:SetPoint("RIGHT", parent, "TOPLEFT", x0 + block, y - 8 - (under and 18 or 0))
				f.vine:ClearAllPoints()
				f.vine:SetPoint("LEFT", f.left, "RIGHT", 8, 0)
				f.vine:SetPoint("RIGHT", parent, "TOPLEFT", (said ~= "" and not under) and (x0 + block - f.right:GetStringWidth() - 8) or (x0 + block), y - 8)
				f.vine:Show()
				h = under and 34 or 16
				if cols and l.cols then
					local colH = 0
					for j, c in ipairs(cols) do
						colH = math.max(colH, cell(f, j, type(l.cols) == "table" and (l.cols[j] or "") or c.title, y - 20, S.CAPTION, true))
					end
					h = h + math.max(20, colH + 4)
				end
				if tabled then h = h + 6 end
			else
				local font = kind == "dim" and S.FONT.caption or S.FONT.row
				f.left:SetFontObject(font)
				local lead = x0 + pad + (l.count and 10 or 0)
				local air = cols and TABLE_AIR or 3
				local ruled = l.rule or (cols and kind == "title")
				if ruled then y = y - TABLE_GAP end
				if tabled and not boxTop then boxTop = y + air + 3 end
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("CENTER", parent, "TOPLEFT", lead + ICON_SIZE / 2, y - ICON_SIZE / 2)
					S.Icon(parent, f.icon, l.icon, l.atlas or false, ICON_SIZE)
					lead = lead + ICON_SIZE + ICON_GAP
				end
				f.right:SetFontObject(S.FONT.row)
				f.right:ClearAllPoints()
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", l.count and countEnd or (x0 + block - pad), y)
				if l.count and l.value then
					f.sum:ClearAllPoints()
					f.sum:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y)
					f.sum:SetText(l.value)
					f.sum:Show()
				end
				f.right:SetText(l.count or l.value or "")
				local rw = l.count and (x0 + block - lead - priceW - 2)
					or (l.value and l.value ~= "") and (f.right:GetUnboundedStringWidthForText(tostring(l.value)) + 14) or 0
				local room = math.max(1, x0 + block - pad - lead)
				local labelW = f.left:GetUnboundedStringWidthForText(l.text or "")
				local stacked = l.wrap ~= false and not cols and not l.count and rw > 0
					and labelW + rw > room
				if not stacked and not cols and not l.count and rw > 0 then
					f.right:ClearAllPoints()
					f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", lead + labelW + 14, y)
				end
				local leftW = math.max(1, (l.cells and (l.text or "") ~= "") and (nameEnd - lead)
					or (stacked and room or room - rw))
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y)
				f.left:SetWidth(leftW)
				local wraps = list.wrap or (not cols and l.wrap ~= false)
				f.left:SetWordWrap(wraps)
				if f.left.SetNonSpaceWrap then f.left:SetNonSpaceWrap(wraps) end
				f.left:SetMaxLines(wraps and 0 or 1)
				local leftMeasure = kind == "dim" and wideSmall or wide
				f.left:SetText(wraps and breakLongWords(l.text or "", leftW, leftMeasure) or (l.text or ""))
				local c = S.TONE[kind]
					or kind == "title" and S.GOLD or nil
				local v = (kind == "bad" or kind == "good") and c or S.PARCHMENT
				f.right:SetTextColor(v[1], v[2], v[3])
				f.sum:SetTextColor(v[1], v[2], v[3])
				if c then f.left:SetTextColor(c[1], c[2], c[3])
				elseif kind == "dim" then f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				else f.left:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3]) end
				f.left:Show()
				f.right:SetShown(rw > 0)
				local cellH = 0
				if l.cells then
					for j, col in ipairs(cols) do
						-- a cell with no value shows the unknown mark (S.UNKNOWN), never a blank
						local said = l.cells[j]
						if type(said) == "table" then cellH = math.max(cellH, cell(f, j, said[1], y, said[2]))
						else cellH = math.max(cellH, cell(f, j, said or S.UNKNOWN, y, (col.dim or said == nil) and S.CAPTION or S.PARCHMENT)) end
					end
				end
				h = math.max(l.icon and 20 or 16, f.left:GetStringHeight(), cellH)
				if stacked then
					f.right:ClearAllPoints()
					f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y - h)
					f.right:SetJustifyH("LEFT")
					f.right:SetWidth(room)
					f.right:SetWordWrap(true)
					if f.right.SetNonSpaceWrap then f.right:SetNonSpaceWrap(true) end
					f.right:SetText(breakLongWords(l.count or l.value or "", room, wide))
					h = h + f.right:GetStringHeight()
				elseif rw > 0 then
					h = math.max(h, f.right:GetStringHeight())
				end
				if type(l.progress) == "number" then
					if not f.meter then
						local host = WC.ChildFrame("Frame", parent, true)
						host:SetHeight(BAR_H)
						host.bar = S.Bar(host, BAR_H)
						host.bar:SetAllPoints()
						f.meter = host
					end
					f.meter:ClearAllPoints()
					f.meter:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + pad, y - h - BAR_GAP)
					f.meter:SetWidth(math.max(20, block - 2 * pad))
					f.meter.bar:Value(math.max(0, math.min(1, l.progress)), 1)
					f.meter:Show()
					h = h + BAR_GAP + BAR_H
				end
				local top, bottom = y + air, y - h - air
				if l.pick and WC.Mouse() then
					if not f.pick then
						local b = WC.ChildFrame("Button", parent, true)
						WC.MarkIgnored(b)
						S.RowHover(b)
						b:SetScript("OnMouseDown", function(self, button)
							self.down = button == "LeftButton" and self.key
						end)
						b:SetScript("OnLeave", function(self) self.down = nil end)
						b:SetScript("OnClick", function(self, button)
							if button == "LeftButton" and self.down == self.key and WC.Mouse() then self.run() end
							self.down = nil
						end)
						f.pick = b
					end
					local b = f.pick
					b.key, b.run = l.pick.key, l.pick.run
					b:ClearAllPoints()
					b:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, top)
					b:SetSize(block, top - bottom)
					b:Show()
				end
				if kind ~= "title" then nth = nth + 1 end
				local banded = l.band
				if banded == nil then banded = list.striped == true and nth % 2 == 0 end
				if banded and kind ~= "title" then
					local hair = S.Snap(parent, S.HAIR)
					f.stripe:ClearAllPoints()
					f.stripe:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + hair, top)
					f.stripe:SetSize(block - 2 * hair, top - bottom)
					f.stripe:Show()
				end
				if ruled then
					f.rule:ClearAllPoints()
					f.rule:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + pad, top + TABLE_GAP / 2)
					f.rule:SetWidth(block - 2 * pad)
					f.rule:Fit()
					f.rule:Show()
				end
				if l.bar then
					f.bar:ClearAllPoints()
					f.bar:SetPoint("TOPLEFT", parent, "TOPLEFT", countEnd + 12, top - 3)
					f.bar:SetSize(math.max(2, (x0 + block - countEnd - 12) * math.min(1, l.bar)), top - bottom - 6)
					f.bar:SetVertexColor(S.VOLUME[1], S.VOLUME[2], S.VOLUME[3], 0.28)
					f.bar:Show()
				end
				if l.lit then
					f.wash:ClearAllPoints()
					f.wash:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, top)
					f.wash:SetSize(block, top - bottom)
					f.wash:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.16)
					f.wash:Show()
					f.left:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3])
				end
				if l.mark then
					f.mark:ClearAllPoints()
					f.mark:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, top)
					f.mark:SetHeight(top - bottom)
					f.mark:SetVertexColor(l.mark[1], l.mark[2], l.mark[3], 1)
					f.mark:Show()
				end
			end
			y = y - h - (kind == "title" and 12 or (cols and kind ~= "head") and (2 * TABLE_AIR + 2) or LINE_PITCH - 16)
		end
		closeBox(y + 2)
		for j = boxCount + 1, #boxes do boxes[j]:Hide() end
		for i = #list + 1, pool.used or #pool do hideParts(pool[i]) end
		pool.used = #list
		return y
	end

	return view
end
