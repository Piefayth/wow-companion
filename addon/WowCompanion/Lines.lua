-- Detail lines and tables (WC.Lines): shared renderer for ToolPage's details pane
-- and the Agent side panel. Strictly uses WC.Style's three TV font sizes (title 20,
-- row 16, caption/caps 13) and native Companion parts (Style.VineLine, Style.Container,
-- Style.Band, Style.Progress, Style.Icon, Errands check/ring marks).
-- Every lazily created frame uses WC.ChildFrame so drawing mid-fight never triggers
-- SmartNavigation's parented-frame hook (docs/game-code-rules.md).
--
-- WC.Lines(parent, opts) -> view:
--   view:Lay(list, width, startY) -> bottomY (negative from parent's TOPLEFT)
--   view:Hide()
--   view:EachText(visit)
--   view.LINE_PITCH, view.TABLE_PITCH, view.TABLE_GAP
local S = WC.Style

local LINE_PITCH = 24
local ICON_SIZE, ICON_GAP = 18, 6
local COL_GAP, TABLE_PAD = 18, 8
local TABLE_AIR, TABLE_GAP = 5, 10
local TABLE_PITCH = 16 + 2 * TABLE_AIR + 2
local BAR_H, BAR_GAP = 8, 6
local TIPS_GAP = 16

local LINE_PARTS = { "left", "right", "sum", "bar", "wash", "stripe", "mark", "vine", "rule" }

local function segment(x, w, i, n)
	local a = math.floor(w * (i - 1) / n)
	return x + a, math.floor(w * i / n) - a
end

local function textTone(tone, fallback)
	if tone == "good" or tone == "sage" or tone == "done" then return S.TONE.good end
	if tone == "gold" or tone == "title" or tone == "running" or tone == "active" then return S.GOLD end
	if tone == "amber" or tone == "blocked" then return S.AMBER end
	if tone == "bad" or tone == "failed" or tone == "crimson" then return S.TONE.bad end
	if tone == "dim" or tone == "queued" then return S.CAPTION end
	return fallback or S.PARCHMENT
end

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
	f.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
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
	if f.summaryCols then
		for _, c in ipairs(f.summaryCols.items) do
			c.label:Hide(); c.value:Hide(); c.sub:Hide()
		end
		for _, r in ipairs(f.summaryCols.hRules) do r:Hide() end
	end
	if f.loading then f.loading:Hide() end
	for _, b in ipairs(f.tipBlocks or {}) do b:Hide() end
	for _, w in ipairs(f.tipWords or {}) do w:Hide() end
	if f.pick then f.pick:Hide() end
	if f.meter then f.meter:Hide() end
	if f.meterProgress then f.meterProgress:Hide() end
	if f.meterOf then f.meterOf:Hide() end
	if f.verdictHead then f.verdictHead:Hide() end
	if f.verdictMeta then f.verdictMeta:Hide() end
	for _, p in ipairs(f.verdictParas or {}) do p:Hide() end
	if f.meterNote then f.meterNote:Hide() end
	if f.meterStatus then f.meterStatus:Hide() end
	if f.timeline then
		for _, s in ipairs(f.timeline.stops) do
			s.mark:Hide(); s.label:Hide(); s.time:Hide()
		end
	end
	for _, k in ipairs(LINE_PARTS) do f[k]:Hide() end
	for _, c in pairs(f.cells) do c:Hide() end
	if f.left.SetSpacing then f.left:SetSpacing(0) end
	if f.right.SetSpacing then f.right:SetSpacing(0) end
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

function WC.Lines(parent, opts)
	local view = {
		LINE_PITCH = LINE_PITCH,
		TABLE_PITCH = TABLE_PITCH,
		TABLE_GAP = TABLE_GAP,
		TABLE_AIR = TABLE_AIR,
		panel = opts and opts.panel == true or false,
	}
	local pool, boxes = {}, {}
	local probe = S.Font(parent, S.FONT.row)
	local probeSmall = S.Font(parent, S.FONT.caption)
	local probeTitle = S.Font(parent, S.FONT.title)
	probe:Hide()
	probeSmall:Hide()
	probeTitle:Hide()
	local function wide(text)
		probe:SetWordWrap(false)
		probe:SetWidth(0)
		probe:SetText(text or "")
		return probe:GetStringWidth()
	end
	local function wideTitle(text)
		probeTitle:SetWordWrap(false)
		probeTitle:SetWidth(0)
		probeTitle:SetText(text or "")
		return probeTitle:GetStringWidth()
	end
	local function wideSmall(text)
		probeSmall:SetWordWrap(false)
		probeSmall:SetWidth(0)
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
			fs:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3], 1)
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

	-- Strip of KPI values: each a caption over its row-face value, spread evenly across the width
	-- (stacking cleanly if narrow so no value is ever clipped).
	local function laySummary(f, l, x0, y, block)
		local items = l.summary or {}
		local n = #items
		if n == 0 then return 0 end
		f.summaryCols = f.summaryCols or { items = {}, hRules = {} }
		local sc = f.summaryCols
		local aside = l.weight == "aside"
		local isLead = l.weight == "lead"
		local function checkFits(measure)
			for i, t in ipairs(items) do
				local lbl = tostring(t[1] or "")
				local val = tostring(t[2] or "")
				local sub = tostring(t.sub or "")
				local _, dw = segment(x0, block, i, n)
				local need = math.max(wideSmall(lbl), measure(val), sub ~= "" and wideSmall(sub) or 0)
				if need > dw - 8 then return false end
			end
			return true
		end
		local hasSub = false
		for _, t in ipairs(items) do
			if tostring(t.sub or "") ~= "" then hasSub = true break end
		end
		local valFont, valSize, fitsAcross
		if aside then
			valFont, valSize, fitsAcross = S.FONT.caption, S.SIZE.caption, checkFits(wideSmall)
		elseif isLead and checkFits(wideTitle) then
			valFont, valSize, fitsAcross = S.FONT.title, S.SIZE.title, true
		else
			valFont, valSize, fitsAcross = S.FONT.row, S.SIZE.row, checkFits(wide)
		end

		local function slot(i)
			local s = sc.items[i]
			if not s then
				s = {
					label = S.Font(parent, S.FONT.caption, S.CAPTION),
					value = S.Font(parent, S.FONT.row, S.PARCHMENT),
					sub = S.Font(parent, S.FONT.caption, S.CAPTION),
				}
				sc.items[i] = s
			end
			return s
		end

		if fitsAcross then
			local labelGap = isLead and (S.CLEAR + 2) or S.CLEAR
			local valY = y - (S.SIZE.caption + labelGap)
			local subY = valY - valSize - S.CLEAR
			for i, t in ipairs(items) do
				local dx, dw = segment(x0, block, i, n)
				local s = slot(i)
				local lbl = tostring(t[1] or "")
				local val = tostring(t[2] or "")
				local sub = tostring(t.sub or "")
				local colW = math.max(1, dw - 8)

				s.label:SetFontObject(S.FONT.caption)
				s.label:SetWordWrap(false)
				s.label:SetMaxLines(1)
				s.label:ClearAllPoints()
				s.label:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, y)
				s.label:SetWidth(colW)
				s.label:SetText(lbl)
				s.label:SetTextColor(S.LABEL[1], S.LABEL[2], S.LABEL[3], 1)
				s.label:SetShown(lbl ~= "")

				local vc = textTone(t.tone or (t.dim and "dim"), aside and S.CAPTION or S.PARCHMENT)
				s.value:SetFontObject(valFont)
				s.value:SetWordWrap(false)
				s.value:SetMaxLines(1)
				s.value:ClearAllPoints()
				s.value:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, valY)
				s.value:SetWidth(colW)
				s.value:SetText(val)
				s.value:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				s.value:SetShown(val ~= "")

				if sub ~= "" then
					s.sub:SetFontObject(S.FONT.caption)
					s.sub:SetWordWrap(false)
					s.sub:SetMaxLines(1)
					s.sub:ClearAllPoints()
					s.sub:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, subY)
					s.sub:SetWidth(colW)
					s.sub:SetText(sub)
					s.sub:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					s.sub:Show()
				else
					s.sub:Hide()
				end
			end
			local h = S.SIZE.caption + labelGap + valSize + 2
			if hasSub then h = h + S.CLEAR + S.SIZE.caption end
			return h
		end

		-- Narrow fallback: stack metrics cleanly with subtle bronze hairlines.
		local cy = y
		for i, t in ipairs(items) do
			if i > 1 then
				local hr = sc.hRules[i - 1]
				if not hr then
					hr = S.Hairline(parent, "ARTWORK", 6)
					hr:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.22)
					sc.hRules[i - 1] = hr
				end
				hr:ClearAllPoints()
				hr:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy - 5)
				hr:SetWidth(block)
				hr:Fit()
				hr:Show()
				cy = cy - 11
			end
			local s = slot(i)
			local lbl = tostring(t[1] or "")
			local val = tostring(t[2] or "")
			local sub = tostring(t.sub or "")
			if lbl ~= "" then
				s.label:SetFontObject(S.FONT.caption)
				s.label:SetWordWrap(true)
				s.label:SetMaxLines(0)
				s.label:ClearAllPoints()
				s.label:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
				s.label:SetWidth(block)
				s.label:SetText(lbl)
				s.label:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				s.label:Show()
				cy = cy - math.max(S.SIZE.caption + S.CLEAR, math.ceil(s.label:GetStringHeight()) + S.CLEAR)
			else
				s.label:Hide()
			end
			if val ~= "" then
				local vc = textTone(t.tone or (t.dim and "dim"), aside and S.CAPTION or S.PARCHMENT)
				s.value:SetFontObject(valFont)
				s.value:SetWordWrap(true)
				s.value:SetMaxLines(0)
				s.value:ClearAllPoints()
				s.value:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
				s.value:SetWidth(block)
				s.value:SetText(val)
				s.value:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				s.value:Show()
				cy = cy - math.ceil(s.value:GetStringHeight())
			else
				s.value:Hide()
			end
			if sub ~= "" then
				cy = cy - S.CLEAR
				s.sub:SetFontObject(S.FONT.caption)
				s.sub:SetWordWrap(true)
				s.sub:SetMaxLines(0)
				s.sub:ClearAllPoints()
				s.sub:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
				s.sub:SetWidth(block)
				s.sub:SetText(sub)
				s.sub:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				s.sub:Show()
				cy = cy - math.ceil(s.sub:GetStringHeight())
			else
				s.sub:Hide()
			end
		end
		return y - cy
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
			if f.summaryCols then
				for _, c in ipairs(f.summaryCols.items) do
					visit(c.label); visit(c.value); visit(c.sub)
				end
			end
			if f.verdictHead then visit(f.verdictHead) end
			if f.verdictMeta then visit(f.verdictMeta) end
			for _, p in ipairs(f.verdictParas or {}) do visit(p) end
			if f.meterOf then visit(f.meterOf) end
			if f.meterNote then visit(f.meterNote) end
			if f.meterStatus then visit(f.meterStatus) end
			if f.timeline then
				for _, s in ipairs(f.timeline.stops) do
					visit(s.label)
					visit(s.time)
				end
			end
		end
	end

	function view:Hide()
		for i = 1, pool.used or #pool do hideParts(pool[i]) end
		pool.used = 0
		for i = 1, #boxes do boxes[i]:Hide() end
	end

	function view:Lay(list, width, startY)
		list = list or {}
		local isPanel = self.panel == true
		local x0 = 0
		local block = math.max(1, width or parent:GetWidth() or 1)
		local y = startY or 0

		-- Precompute shared label width for panel fact runs (Opus B.facts: values aligned in one column)
		local factColW = {}
		if isPanel then
			local runStart, maxW = nil, 0
			local function flushFact(lastIdx)
				if runStart then
					for k = runStart, lastIdx do factColW[k] = maxW end
					runStart, maxW = nil, 0
				end
			end
			for i, l in ipairs(list) do
				if l.fact and not l.cells and not l.meter and not l.count then
					runStart = runStart or i
					local iconW = l.icon and (ICON_SIZE + ICON_GAP) or 0
					local mFn = l.weight == "aside" and wideSmall or wide
					maxW = math.max(maxW, iconW + math.ceil(mFn(l.text or "")))
				else
					flushFact(i - 1)
				end
			end
			flushFact(#list)
		end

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
			-- Fit all columns, the name's too: each first gets its longest word, then the room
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
				if room < 0 then
					local total = 0
					for _, p in ipairs(parts) do total = total + p.min end
					for _, p in ipairs(parts) do p.min = p.min * (total + room) / total end
					room = 0
				end
				table.sort(parts, function(a, b) return a.want - a.min < b.want - b.min end)
				for idx, p in ipairs(parts) do
					local grow = math.min(p.want - p.min, room / (#parts - idx + 1))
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
			local face = small and S.FONT.caption or S.FONT.row
			local measureFn = small and wideSmall or wide
			fs:SetFontObject(face)
			fs:ClearAllPoints()
			local left = cols[j].align == "left"
			fs:SetJustifyH(left and "LEFT" or "RIGHT")
			local px = left and (colEnd[j] - wides[j]) or colEnd[j]
			local drop = small and S.Baseline(S.SIZE.row, S.SIZE.caption) or 0
			fs:SetPoint(left and "TOPLEFT" or "TOPRIGHT", parent, "TOPLEFT", px, cy - drop)
			if list.wrap then
				local w = math.max(1, wides[j])
				fs:SetWidth(w)
				fs:SetWordWrap(true)
				if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
				fs:SetMaxLines(0)
				fs:SetText(breakLongWords(said or "", w, measureFn))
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
				h = laySummary(f, l, x0, y, block)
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
			elseif l.verdict then
				-- Lead text verdict: optional 32px bark-rimmed icon, gold row-face title + caption
				-- meta, body in row face with NAME_LIT colour. Sits inside Panel.lua's lead band.
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local v = l.verdict
				f.verdictParas = f.verdictParas or {}
				local tx = x0
				if v.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + 2, y - 2)
					S.Icon(parent, f.icon, v.icon, v.atlas or false, 32)
					tx = x0 + 32 + 12
				end
				local tw = math.max(20, x0 + block - tx)
				local cy = y
				local hasHead = (v.label and v.label ~= "") or (v.meta and v.meta ~= "")
				if hasHead then
					local metaW = 0
					if v.meta and v.meta ~= "" then
						if not f.verdictMeta then
							f.verdictMeta = S.Font(parent, S.FONT.caption, S.CAPTION)
							f.verdictMeta:SetJustifyH("RIGHT")
							f.verdictMeta:SetWordWrap(false)
						end
						f.verdictMeta:SetFontObject(S.FONT.caption)
						f.verdictMeta:ClearAllPoints()
						f.verdictMeta:SetWidth(0)
						f.verdictMeta:SetText(v.meta)
						metaW = math.ceil(f.verdictMeta:GetUnboundedStringWidth())
						f.verdictMeta:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
						f.verdictMeta:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, cy - S.Baseline(S.SIZE.row, S.SIZE.caption))
						f.verdictMeta:Show()
					end
					local headH = 0
					if v.label and v.label ~= "" then
						if not f.verdictHead then
							f.verdictHead = S.Font(parent, S.FONT.row, S.GOLD)
						end
						local titleW = math.max(20, tw - (metaW > 0 and (metaW + 10) or 0))
						f.verdictHead:SetFontObject(S.FONT.row)
						f.verdictHead:ClearAllPoints()
						f.verdictHead:SetPoint("TOPLEFT", parent, "TOPLEFT", tx, cy)
						f.verdictHead:SetWidth(titleW)
						f.verdictHead:SetWordWrap(true)
						f.verdictHead:SetMaxLines(0)
						f.verdictHead:SetText(v.label)
						f.verdictHead:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3], 1)
						f.verdictHead:Show()
						headH = math.ceil(f.verdictHead:GetStringHeight())
					end
					cy = cy - math.max(S.SIZE.row, headH) - 8
				end
				local paraColour = v.tone == "dim" and { 0.90, 0.88, 0.83, 0.78 } or { 0.94, 0.92, 0.87, 0.90 }
				local paras = v.paras or {}
				for idx, para in ipairs(paras) do
					local fs = f.verdictParas[idx]
					if not fs then
						fs = S.Font(parent, S.FONT.body)
						f.verdictParas[idx] = fs
					end
					fs:SetFontObject(S.FONT.body)
					if fs.SetSpacing then fs:SetSpacing(S.LINE_SPACING) end
					fs:ClearAllPoints()
					fs:SetPoint("TOPLEFT", parent, "TOPLEFT", tx, cy)
					fs:SetWidth(tw)
					fs:SetWordWrap(true)
					fs:SetMaxLines(0)
					fs:SetJustifyH("LEFT")
					fs:SetTextColor(paraColour[1], paraColour[2], paraColour[3], paraColour[4] or 1)
					fs:SetText(S.Rich(para))
					fs:Show()
					cy = cy - math.ceil(fs:GetStringHeight())
					if idx < #paras then cy = cy - S.PARA_GAP end
				end
				h = math.max(y - cy, v.icon and 34 or 0)
			elseif l.timeline then
				-- Vertical milestone list using Errands' step marks: bronze checkmark when done,
				-- open ring while pending, caption words and right-aligned time.
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local stops = l.timeline
				local n = #stops
				if n == 0 then
					h = 0
				else
					f.timeline = f.timeline or { stops = {} }
					local aside = l.weight == "aside"
					local cy = y
					for idx, stop in ipairs(stops) do
						local slot = f.timeline.stops[idx]
						if not slot then
							local mark = parent:CreateTexture(nil, "ARTWORK")
							mark:SetSize(14, 14)
							local lbl = S.Font(parent, S.FONT.caption)
							lbl:SetWordWrap(false)
							local tm = S.Font(parent, S.FONT.caption, S.CAPTION)
							tm:SetJustifyH("RIGHT")
							tm:SetWordWrap(false)
							slot = { mark = mark, label = lbl, time = tm }
							f.timeline.stops[idx] = slot
						end
						local st = stop.state or "queued"
						local isDone = st == "done"
						local isActive = st == "running" or st == "active" or st == "next"
						local rowMid = cy - 9
						slot.mark:ClearAllPoints()
						slot.mark:SetPoint("CENTER", parent, "TOPLEFT", x0 + 7, rowMid)
						slot.mark:SetAtlas(isDone and "common-icon-checkmark" or "talents-node-circle-gray")
						slot.mark:SetDesaturated(true)
						local mc = isDone and S.BRONZE_LIT or isActive and S.GOLD or S.BRONZE
						slot.mark:SetVertexColor(mc[1], mc[2], mc[3], (isDone or isActive) and 1 or 0.6)
						slot.mark:Show()

						local timeStr = stop.time or ""
						local tw = 0
						slot.time:ClearAllPoints()
						if timeStr ~= "" then
							slot.time:SetWidth(0)
							slot.time:SetText(timeStr)
							tw = math.ceil(slot.time:GetUnboundedStringWidth()) + 10
							slot.time:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
							slot.time:SetPoint("RIGHT", parent, "TOPLEFT", x0 + block, rowMid + S.Line(S.SIZE.caption))
							slot.time:Show()
						else
							slot.time:SetText("")
							slot.time:Hide()
						end

						slot.label:SetFontObject(S.FONT.caption)
						slot.label:ClearAllPoints()
						slot.label:SetPoint("LEFT", parent, "TOPLEFT", x0 + 26, rowMid + S.Line(S.SIZE.caption))
						slot.label:SetWidth(math.max(20, block - 26 - tw))
						slot.label:SetText(stop.label or "")
						local lc = isActive and S.GOLD or (aside and S.CAPTION or S.PARCHMENT)
						slot.label:SetTextColor(lc[1], lc[2], lc[3], lc[4] or 1)
						slot.label:Show()

						cy = cy - 18
					end
					h = y - cy
				end
			elseif l.meter and type(l.progress) == "number" then
				-- Ratio meter: optional 32px bark-rimmed hero icon (lead) or 24px hairline icon,
				-- row-face label in LABEL, title-face gold value + caption "of N" on its baseline,
				-- Home's Walked bar (Style.Progress at SUMMARY.barH 12), optional caption note/status.
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local iconSize = l.weight == "lead" and 32 or 24
				local ix = x0
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + 2, y - 2)
					S.Icon(parent, f.icon, l.icon, l.atlas or false, iconSize)
					ix = x0 + iconSize + 12
				end
				local iw = math.max(40, x0 + block - ix)
				local frac = math.max(0, math.min(1, l.progress))
				local done = frac >= 1
				local hasRatio = type(l.n) == "number" and type(l.total) == "number" and l.total > 0
				local ofW = 0
				if hasRatio then
					if not f.meterOf then
						f.meterOf = S.Font(parent, S.FONT.caption, S.CAPTION)
						f.meterOf:SetJustifyH("RIGHT")
						f.meterOf:SetWordWrap(false)
					end
					f.meterOf:ClearAllPoints()
					f.meterOf:SetWidth(0)
					f.meterOf:SetText("of " .. S.Count(l.total))
					ofW = math.ceil(f.meterOf:GetUnboundedStringWidth()) + 5
					f.meterOf:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					f.meterOf:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y + 1 - (S.SIZE.title - S.SIZE.caption) * 0.71)
					f.meterOf:Show()
					f.right:SetFontObject(S.FONT.title)
					f.right:SetText(S.Count(l.n))
				else
					f.right:SetFontObject(S.FONT.title)
					f.right:SetText(l.value or "")
				end
				f.right:SetWordWrap(false)
				f.right:SetMaxLines(1)
				f.right:ClearAllPoints()
				f.right:SetWidth(0)
				local rw = math.ceil(f.right:GetUnboundedStringWidth()) + ofW
				local rc = (done and (l.tone == "good" or l.tone == "sage")) and S.TONE.good or S.GOLD
				f.right:SetTextColor(rc[1], rc[2], rc[3], 1)
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block - ofW, y + 1)
				f.right:Show()

				f.left:SetFontObject(S.FONT.row)
				f.left:SetWordWrap(true)
				f.left:SetMaxLines(0)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y + S.Line(S.SIZE.title, S.SIZE.row) - 1)
				f.left:SetWidth(math.max(20, iw - rw - 10))
				f.left:SetTextColor(S.LABEL[1], S.LABEL[2], S.LABEL[3], 1)
				f.left:SetText(l.text or "")
				f.left:Show()
				local nameH = math.ceil(f.left:GetStringHeight())
				local barTop = math.max(22, nameH + 6)

				if not f.meterProgress then
					f.meterProgress = S.Progress(parent)
					f.meterProgress:SetHeight(S.SUMMARY.barH)
				end
				f.meterProgress:ClearAllPoints()
				f.meterProgress:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y - barTop)
				f.meterProgress:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y - barTop)
				f.meterProgress:Set(hasRatio and l.n or frac, hasRatio and l.total or 1, "")
				f.meterProgress:Show()

				local bottomOff = barTop + S.SUMMARY.barH
				local hasNote = l.note and l.note ~= ""
				local hasStatus = l.status and l.status ~= ""
				if hasNote or hasStatus then
					local noteTop = bottomOff + 6
					local sw, footH = 0, 0
					if hasStatus then
						if not f.meterStatus then
							f.meterStatus = S.Font(parent, S.FONT.caption)
							f.meterStatus:SetJustifyH("RIGHT")
							f.meterStatus:SetWordWrap(false)
						end
						f.meterStatus:SetFontObject(S.FONT.caption)
						f.meterStatus:ClearAllPoints()
						f.meterStatus:SetWidth(0)
						f.meterStatus:SetText(l.status)
						sw = math.ceil(f.meterStatus:GetUnboundedStringWidth())
						local sc = textTone(l.tone or (done and "good" or nil), S.CAPTION)
						f.meterStatus:SetTextColor(sc[1], sc[2], sc[3], sc[4] or 1)
						f.meterStatus:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y - noteTop)
						f.meterStatus:Show()
						footH = math.max(footH, math.ceil(f.meterStatus:GetStringHeight()))
					end
					if hasNote then
						if not f.meterNote then
							f.meterNote = S.Font(parent, S.FONT.caption, S.CAPTION)
							f.meterNote:SetWordWrap(true)
						end
						f.meterNote:SetFontObject(S.FONT.caption)
						if f.meterNote.SetSpacing then f.meterNote:SetSpacing(S.LINE_SPACING) end
						f.meterNote:ClearAllPoints()
						f.meterNote:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y - noteTop)
						f.meterNote:SetWidth(math.max(20, iw - (sw > 0 and (sw + 10) or 0)))
						f.meterNote:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
						f.meterNote:SetText(S.Rich(l.note))
						f.meterNote:Show()
						footH = math.max(footH, math.ceil(f.meterNote:GetStringHeight()))
					end
					bottomOff = noteTop + footH
				end
				h = math.max(l.icon and (iconSize + 2) or 0, bottomOff)
			elseif kind == "lead" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				f.left:SetFontObject(S.FONT.row)
				if f.left.SetSpacing then f.left:SetSpacing(S.LINE_SPACING) end
				f.left:SetTextColor(S.NAME_LIT[1], S.NAME_LIT[2], S.NAME_LIT[3], 1)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.left:SetWidth(block)
				f.left:SetWordWrap(true)
				f.left:SetMaxLines(0)
				f.left:SetJustifyH("LEFT")
				f.left:SetText(S.Rich(l.text or ""))
				f.left:Show()
				f.right:Hide()
				h = math.ceil(f.left:GetStringHeight()) + 6
			elseif kind == "prose" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local aside = l.weight == "aside"
				local face = S.FONT.body
				local col = (aside or l.tone == "dim") and { 0.90, 0.88, 0.83, 0.78 }
					or (l.weight == "lead" and S.NAME_LIT or { 0.94, 0.92, 0.87, 0.90 })
				f.left:SetFontObject(face)
				if f.left.SetSpacing then f.left:SetSpacing(S.LINE_SPACING) end
				f.left:SetTextColor(col[1], col[2], col[3], col[4] or 1)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
				f.left:SetWidth(block)
				f.left:SetWordWrap(true)
				f.left:SetMaxLines(0)
				f.left:SetJustifyH("LEFT")
				f.left:SetText(S.Rich(l.text or ""))
				f.left:Show()
				f.right:Hide()
				h = math.ceil(f.left:GetStringHeight())
			elseif kind == "head" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				if i > 1 then y = y - 8 end
				local aside = l.weight == "aside"
				local text = l.text or ""
				local said = l.value or ""
				if text ~= "" then
					f.left:SetFontObject(aside and S.FONT.caption or S.FONT.caps)
					f.left:ClearAllPoints()
					f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
					f.left:SetWidth(0)
					f.left:SetText(text)
					local hc = aside and S.LABEL or S.GOLD
					f.left:SetTextColor(hc[1], hc[2], hc[3], hc[4] or 1)
					f.left:Show()
				else
					f.left:Hide()
				end
				f.right:SetFontObject(S.FONT.caption)
				f.right:ClearAllPoints()
				f.right:SetText(said)
				f.right:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				f.right:SetShown(said ~= "")
				local tw = text ~= "" and f.left:GetStringWidth() or 0
				local rw = said ~= "" and f.right:GetStringWidth() or 0
				local under = text ~= "" and said ~= "" and tw + rw + 40 > block
				f.right:SetPoint("RIGHT", parent, "TOPLEFT", x0 + block, y - 8 - (under and 18 or 0))
				local vx0 = text ~= "" and (x0 + tw + 8) or x0
				local vx1 = (said ~= "" and not under) and (x0 + block - rw - 8) or (x0 + block)
				if vx1 - vx0 >= 2 * S.VINE_CAP then
					f.vine:ClearAllPoints()
					f.vine:SetPoint("LEFT", parent, "TOPLEFT", vx0, y - 8)
					f.vine:SetWidth(vx1 - vx0)
					f.vine:Show()
				else
					f.vine:Hide()
				end
				h = (under and 34 or 16) + 8
				if cols and l.cols then
					local colH = 0
					for j, c in ipairs(cols) do
						colH = math.max(colH, cell(f, j, type(l.cols) == "table" and (l.cols[j] or "") or c.title, y - 20, S.CAPTION, true))
					end
					h = h + math.max(20, colH + 4)
				end
				if tabled then h = h + 6 end
			elseif isPanel and l.fact and not cols and not l.count then
				-- Open panel facts (and live rows): optional 18px icon centered on the text line,
				-- label in row-face LABEL, value in row-face PARCHMENT (or tone), values aligned
				-- in one column when they fit beside the shared label column.
				local aside = l.weight == "aside"
				local face = aside and S.FONT.caption or S.FONT.row
				local faceSize = aside and S.SIZE.caption or S.SIZE.row
				local measureFn = aside and wideSmall or wide
				local leadX = x0
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("CENTER", parent, "TOPLEFT", leadX + ICON_SIZE / 2, y - math.floor(faceSize / 2) - 1)
					S.Icon(parent, f.icon, l.icon, l.atlas or false, ICON_SIZE)
					leadX = leadX + ICON_SIZE + ICON_GAP
				end
				local iconOff = leadX - x0
				local lw = factColW[i] or (iconOff + math.ceil(measureFn(l.text or "")))
				local valX = x0 + lw + 2 * S.PANEL_PAD
				local valStr = tostring(l.value or "")
				local valW = valStr ~= "" and math.ceil(measureFn(valStr)) or 0
				local fits = valStr == "" or (valX + valW <= x0 + block)
				f.left:SetFontObject(face)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", leadX, y)
				f.left:SetWidth(fits and math.max(1, lw - iconOff + 2) or math.max(1, block - iconOff))
				f.left:SetWordWrap(not fits)
				f.left:SetMaxLines(fits and 1 or 0)
				local lc = aside and S.CAPTION or S.LABEL
				f.left:SetTextColor(lc[1], lc[2], lc[3], lc[4] or 1)
				f.left:SetText(l.text or "")
				f.left:Show()
				local lh = math.ceil(f.left:GetStringHeight())
				if valStr ~= "" then
					local vc = textTone(l.tone or kind, aside and S.CAPTION or S.PARCHMENT)
					f.right:SetFontObject(face)
					f.right:SetJustifyH("LEFT")
					f.right:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					f.right:ClearAllPoints()
					if fits then
						f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", valX, y)
						f.right:SetWidth(math.max(1, x0 + block - valX))
						f.right:SetWordWrap(false)
						f.right:SetMaxLines(1)
						f.right:SetText(valStr)
						f.right:Show()
						h = math.max(l.icon and (ICON_SIZE + 2) or 0, lh, math.ceil(f.right:GetStringHeight()))
					else
						f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", leadX, y - lh - 2)
						f.right:SetWidth(math.max(1, block - iconOff))
						f.right:SetWordWrap(true)
						f.right:SetMaxLines(0)
						f.right:SetText(breakLongWords(valStr, math.max(1, block - iconOff), measureFn))
						f.right:Show()
						h = math.max(l.icon and (ICON_SIZE + 2) or 0, lh + 2 + math.ceil(f.right:GetStringHeight()))
					end
				else
					f.right:Hide()
					h = math.max(l.icon and (ICON_SIZE + 2) or 0, lh)
				end
			else
				local font = (l.fact or kind == "dim" or l.weight == "aside") and S.FONT.caption or S.FONT.row
				local rightFont = l.weight == "aside" and S.FONT.caption or S.FONT.row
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
				f.right:SetFontObject(rightFont)
				f.right:ClearAllPoints()
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", l.count and countEnd or (x0 + block - pad), y)
				if l.count and l.value then
					f.sum:SetFontObject(rightFont)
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
				if not stacked and not l.fact and not cols and not l.count and rw > 0 then
					f.right:ClearAllPoints()
					f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", lead + labelW + 14, y)
				end
				local leftW = math.max(1, (l.cells and (l.text or "") ~= "") and (nameEnd - lead)
					or (stacked and room or room - rw))
				local topDrop = (font == S.FONT.caption and rightFont == S.FONT.row and not stacked) and S.FACT.topDrop or 0
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y - topDrop)
				f.left:SetWidth(leftW)
				local wraps = list.wrap or (not cols and l.wrap ~= false)
				f.left:SetWordWrap(wraps)
				if f.left.SetNonSpaceWrap then f.left:SetNonSpaceWrap(wraps) end
				f.left:SetMaxLines(wraps and 0 or 1)
				local leftMeasure = (l.fact or kind == "dim" or l.weight == "aside") and wideSmall or wide
				local rightMeasure = l.weight == "aside" and wideSmall or wide
				f.left:SetText(wraps and breakLongWords(l.text or "", leftW, leftMeasure) or (l.text or ""))
				if l.fact then
					f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					local vc = textTone(l.tone or kind, S.PARCHMENT)
					f.right:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					f.sum:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				else
					local c = S.TONE[kind]
						or kind == "title" and S.GOLD or nil
					local v = (kind == "bad" or kind == "good") and c or (l.weight == "aside" and S.CAPTION or S.PARCHMENT)
					f.right:SetTextColor(v[1], v[2], v[3], v[4] or 1)
					f.sum:SetTextColor(v[1], v[2], v[3], v[4] or 1)
					if c then f.left:SetTextColor(c[1], c[2], c[3], 1)
					elseif kind == "dim" or l.weight == "aside" then f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					else f.left:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3], 1) end
				end
				f.left:Show()
				f.right:SetShown(rw > 0)
				local cellH = 0
				if l.cells then
					for j, col in ipairs(cols) do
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
					f.right:SetMaxLines(0)
					if f.right.SetNonSpaceWrap then f.right:SetNonSpaceWrap(true) end
					f.right:SetText(breakLongWords(l.count or l.value or "", room, rightMeasure))
					h = h + f.right:GetStringHeight()
				elseif rw > 0 then
					h = math.max(h, f.right:GetStringHeight())
				end
				if type(l.progress) == "number" then
					if not f.meter then
						local host = WC.ChildFrame("Frame", parent, true)
						host:SetHeight(BAR_H)
						host.bar = S.Bar(host, BAR_H, true)
						host.bar:SetAllPoints()
						f.meter = host
					end
					local frac = math.max(0, math.min(1, l.progress))
					local fillC = frac >= 1 and S.SAGE or S.BAR_GOLD
					f.meter:ClearAllPoints()
					f.meter:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + pad, y - h - BAR_GAP)
					f.meter:SetWidth(math.max(20, block - 2 * pad))
					f.meter.bar.fill:SetStatusBarColor(fillC[1], fillC[2], fillC[3], 1)
					f.meter.bar:Value(frac, 1)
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
					f.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.30)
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
			local nxt = list[i + 1]
			local gap
			if l.verdict or l.timeline or l.summary then
				gap = 0
			elseif kind == "head" then
				gap = 0
			elseif l.meter then
				gap = nxt and 10 or 0
			elseif kind == "prose" then
				gap = (nxt and nxt.kind == "prose") and S.PARA_GAP or 0
			elseif kind == "title" then
				gap = 12
			elseif cols and kind ~= "head" then
				gap = 2 * TABLE_AIR + 2
			elseif isPanel and l.fact then
				gap = (nxt and nxt.fact) and 6 or 0
			else
				gap = nxt and (LINE_PITCH - 16) or 0
			end
			y = y - h - gap
		end
		closeBox(y + 2)
		for j = boxCount + 1, #boxes do boxes[j]:Hide() end
		for i = #list + 1, pool.used or #pool do hideParts(pool[i]) end
		pool.used = #list
		return y
	end

	return view
end
