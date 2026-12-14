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
local BAR_H, BAR_GAP = 12, 6
local TIPS_GAP = 16
local PLAQUE_INSET = 14
local METER_ICON = 36

local LINE_PARTS = { "left", "right", "sum", "bar", "wash", "stripe", "mark", "vine", "rule" }

local function railTone(tone)
	if tone == "good" or tone == "sage" or tone == "done" then return S.SAGE, 0.88 end
	if tone == "amber" or tone == "gold" or tone == "running" or tone == "blocked" then return S.AMBER_TEXT, 0.88 end
	if tone == "bad" or tone == "failed" or tone == "crimson" then return S.TONE.bad, 0.88 end
	if tone == "dim" or tone == "queued" then return S.BRONZE, 0.55 end
	return S.BRASS, 0.85
end

local function textTone(tone, fallback)
	if tone == "good" or tone == "sage" or tone == "done" then return S.SAGE_TEXT end
	if tone == "amber" or tone == "gold" or tone == "title" or tone == "running" or tone == "blocked" then return S.AMBER_TEXT end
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
	if f.plaqueBox then f.plaqueBox:Hide() end
	if f.plaqueRail then f.plaqueRail:Hide() end
	if f.plaqueHead then f.plaqueHead:Hide() end
	if f.plaqueMeta then f.plaqueMeta:Hide() end
	for _, p in ipairs(f.plaqueParas or {}) do p:Hide() end
	if f.cardBox then f.cardBox:Hide() end
	if f.cardNote then f.cardNote:Hide() end
	if f.cardStatus then f.cardStatus:Hide() end
	if f.timeline then
		for _, s in ipairs(f.timeline.stops) do
			s.time:Hide() s.halo:Hide() s.joint:Hide() s.label:Hide()
		end
		for _, w in ipairs(f.timeline.wires) do w:Hide() end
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
			if f.plaqueHead then visit(f.plaqueHead) end
			if f.plaqueMeta then visit(f.plaqueMeta) end
			for _, p in ipairs(f.plaqueParas or {}) do visit(p) end
			if f.cardNote then visit(f.cardNote) end
			if f.cardStatus then visit(f.cardStatus) end
			if f.timeline then
				for _, s in ipairs(f.timeline.stops) do
					visit(s.time)
					visit(s.label)
					if s.joint and s.joint.num then visit(s.joint.num) end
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
			elseif l.plaque then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local pl = l.plaque
				f.plaqueBox = f.plaqueBox or S.StatWell(parent)
				if not f.plaqueRail then
					f.plaqueRail = S.Unsnapped(parent:CreateTexture(nil, "OVERLAY", nil, 2))
					f.plaqueRail:SetColorTexture(1, 1, 1, 1)
				end
				f.plaqueParas = f.plaqueParas or {}
				local inset = PLAQUE_INSET
				local innerX = x0 + inset
				local innerW = math.max(20, block - 2 * inset)
				local cy = y - inset
				local hasHead = (pl.label and pl.label ~= "") or (pl.meta and pl.meta ~= "")
				if hasHead then
					local metaW = 0
					if pl.meta and pl.meta ~= "" then
						if not f.plaqueMeta then
							f.plaqueMeta = S.Font(parent, S.FONT.caption, S.CAPTION)
							f.plaqueMeta:SetJustifyH("RIGHT")
							f.plaqueMeta:SetWordWrap(false)
						end
						f.plaqueMeta:ClearAllPoints()
						f.plaqueMeta:SetWidth(0)
						f.plaqueMeta:SetText(pl.meta)
						metaW = math.ceil(f.plaqueMeta:GetStringWidth())
						f.plaqueMeta:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block - inset, cy)
						f.plaqueMeta:Show()
					end
					local headH = 0
					if pl.label and pl.label ~= "" then
						if not f.plaqueHead then
							f.plaqueHead = S.Font(parent, S.FONT.caps, S.GOLD)
							f.plaqueHead:SetWordWrap(false)
						end
						f.plaqueHead:ClearAllPoints()
						f.plaqueHead:SetPoint("TOPLEFT", parent, "TOPLEFT", innerX, cy)
						f.plaqueHead:SetWidth(math.max(20, innerW - (metaW > 0 and (metaW + 10) or 0)))
						f.plaqueHead:SetText(pl.label)
						f.plaqueHead:SetTextColor(S.GOLD[1], S.GOLD[2], S.GOLD[3], 1)
						f.plaqueHead:Show()
						headH = math.ceil(f.plaqueHead:GetStringHeight())
					end
					if f.plaqueMeta and f.plaqueMeta:IsShown() then
						headH = math.max(headH, math.ceil(f.plaqueMeta:GetStringHeight()))
					end
					cy = cy - headH - 9
				end
				local paraColour = pl.tone == "dim" and S.CAPTION or S.PARCHMENT
				local paras = pl.paras or {}
				for idx, para in ipairs(paras) do
					local fs = f.plaqueParas[idx]
					if not fs then
						fs = S.Font(parent, S.FONT.body)
						f.plaqueParas[idx] = fs
					end
					fs:SetFontObject(S.FONT.body)
					if fs.SetSpacing then fs:SetSpacing(S.LINE_SPACING) end
					fs:ClearAllPoints()
					fs:SetPoint("TOPLEFT", parent, "TOPLEFT", innerX, cy)
					fs:SetWidth(innerW)
					fs:SetWordWrap(true)
					fs:SetMaxLines(0)
					fs:SetJustifyH("LEFT")
					fs:SetTextColor(paraColour[1], paraColour[2], paraColour[3], paraColour[4] or 1)
					fs:SetText(S.Rich(para))
					fs:Show()
					cy = cy - math.ceil(fs:GetStringHeight())
					if idx < #paras then cy = cy - S.PARA_GAP end
				end
				local cardH = (y - cy) + inset
				f.plaqueBox:Set(x0, y, block, cardH)
				local rc, ra = railTone(pl.tone)
				f.plaqueRail:ClearAllPoints()
				f.plaqueRail:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + 1, y - 1)
				f.plaqueRail:SetSize(S.Snap(parent, 2), math.max(1, cardH - 2))
				f.plaqueRail:SetVertexColor(rc[1], rc[2], rc[3], ra)
				f.plaqueRail:Show()
				h = cardH
			elseif l.timeline then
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
					f.timeline = f.timeline or { stops = {}, wires = {} }
					local colW = block / n
					local timeY = y
					local jointY = y - 26
					local labelY = y - 43
					local xs = {}
					for idx, stop in ipairs(stops) do
						local cx = x0 + (idx - 0.5) * colW
						xs[idx] = cx
						local slot = f.timeline.stops[idx]
						if not slot then
							local halo = parent:CreateTexture(nil, "ARTWORK", nil, 1)
							halo:SetAtlas("communities-icon-notification")
							halo:SetDesaturated(true)
							halo:SetBlendMode("ADD")
							slot = {
								time = S.Font(parent, S.FONT.caption, S.CAPTION),
								halo = halo,
								joint = S.Joint(parent),
								label = S.Font(parent, S.FONT.caption, S.CAPTION),
							}
							slot.time:SetJustifyH("CENTER")
							slot.time:SetWordWrap(false)
							slot.label:SetJustifyH("CENTER")
							slot.label:SetWordWrap(false)
							f.timeline.stops[idx] = slot
						end
						local st = stop.state or "queued"
						local isDone = st == "done"
						local isActive = st == "running" or st == "active" or st == "next"
						local jState = isDone and "done" or isActive and "next" or nil
						slot.time:ClearAllPoints()
						slot.time:SetPoint("TOP", parent, "TOPLEFT", cx, timeY)
						slot.time:SetWidth(math.max(20, colW - 4))
						slot.time:SetText(stop.time or "")
						local tc = isActive and S.BRONZE_LIT or S.CAPTION
						slot.time:SetTextColor(tc[1], tc[2], tc[3], isActive and 1 or 0.78)
						slot.time:Show()
						slot.joint:Set(parent, cx, jointY, stop.n or idx, jState)
						if isDone then
							slot.joint.tick:SetVertexColor(S.SAGE_TEXT[1], S.SAGE_TEXT[2], S.SAGE_TEXT[3], 1)
							slot.joint.ring:SetVertexColor(S.SAGE[1], S.SAGE[2], S.SAGE[3], 0.90)
							slot.halo:Hide()
						elseif isActive then
							slot.halo:ClearAllPoints()
							slot.halo:SetPoint("CENTER", parent, "TOPLEFT", cx, jointY)
							slot.halo:SetSize(34, 34)
							slot.halo:SetVertexColor(S.GOLD[1], S.GOLD[2], S.GOLD[3], 0.30)
							slot.halo:Show()
						else
							slot.halo:Hide()
						end
						slot.label:ClearAllPoints()
						slot.label:SetPoint("TOP", parent, "TOPLEFT", cx, labelY)
						slot.label:SetWidth(math.max(20, colW - 4))
						slot.label:SetText(stop.label or "")
						local lc = isActive and S.BRONZE_LIT or isDone and S.PARCHMENT or S.CAPTION
						slot.label:SetTextColor(lc[1], lc[2], lc[3], isActive and 1 or isDone and 0.92 or 0.78)
						slot.label:Show()
					end
					local halfR = S.JOINT * 0.5 + 3
					for idx = 1, n - 1 do
						local wire = f.timeline.wires[idx]
						if not wire then
							wire = S.Hairline(parent, "BACKGROUND", 2)
							f.timeline.wires[idx] = wire
						end
						local x1 = xs[idx] + halfR
						local span = (xs[idx + 1] - halfR) - x1
						if span > 2 then
							local done = stops[idx].state == "done"
							wire:ClearAllPoints()
							wire:SetPoint("LEFT", parent, "TOPLEFT", x1, jointY)
							wire:SetWidth(span)
							wire:Fit()
							local wc = done and S.SAGE or S.BRONZE
							wire:SetVertexColor(wc[1], wc[2], wc[3], done and 0.60 or 0.40)
							wire:Show()
						else
							wire:Hide()
						end
					end
					h = 62
				end
			elseif l.meter and type(l.progress) == "number" then
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				f.cardBox = f.cardBox or S.StatWell(parent)
				local padX, padY = PLAQUE_INSET, 12
				local contentX = x0 + padX
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("CENTER", parent, "TOPLEFT", contentX + METER_ICON / 2, y - padY - METER_ICON / 2)
					S.Icon(parent, f.icon, l.icon, l.atlas or false, METER_ICON)
					contentX = contentX + METER_ICON + 12
				end
				local contentW = math.max(40, x0 + block - padX - contentX)
				local cy = y - padY
				local frac = math.max(0, math.min(1, l.progress))
				local done = frac >= 1
				f.right:SetFontObject(S.FONT.row)
				f.right:SetWordWrap(false)
				f.right:SetMaxLines(1)
				f.right:ClearAllPoints()
				f.right:SetWidth(0)
				f.right:SetText(l.value or "")
				local rw = math.ceil(f.right:GetStringWidth())
				local rc = done and S.SAGE_TEXT or S.PARCHMENT
				f.right:SetTextColor(rc[1], rc[2], rc[3], 1)
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block - padX, cy)
				f.right:Show()
				f.left:SetFontObject(S.FONT.row)
				f.left:SetWordWrap(false)
				f.left:SetMaxLines(1)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", contentX, cy)
				f.left:SetWidth(math.max(20, contentW - rw - 12))
				f.left:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3], 1)
				f.left:SetText(l.text or "")
				f.left:Show()
				cy = cy - 22
				if not f.meter then
					local host = WC.ChildFrame("Frame", parent, true)
					host:SetHeight(BAR_H)
					host.bar = S.Bar(host, BAR_H, true)
					host.bar:SetAllPoints()
					f.meter = host
				end
				local fillC = done and S.SAGE or S.BAR_GOLD
				f.meter:ClearAllPoints()
				f.meter:SetPoint("TOPLEFT", parent, "TOPLEFT", contentX, cy)
				f.meter:SetWidth(contentW)
				f.meter.bar.fill:SetStatusBarColor(fillC[1], fillC[2], fillC[3], 1)
				f.meter.bar:Value(frac, 1)
				f.meter:Show()
				cy = cy - BAR_H
				local hasNote = l.note and l.note ~= ""
				local hasStatus = l.status and l.status ~= ""
				if hasNote or hasStatus then
					cy = cy - 8
					local sw, footH = 0, 0
					if hasStatus then
						if not f.cardStatus then
							f.cardStatus = S.Font(parent, S.FONT.caption)
							f.cardStatus:SetJustifyH("RIGHT")
							f.cardStatus:SetWordWrap(false)
						end
						f.cardStatus:ClearAllPoints()
						f.cardStatus:SetWidth(0)
						f.cardStatus:SetText(l.status)
						sw = math.ceil(f.cardStatus:GetStringWidth())
						local sc = textTone(l.tone or (done and "sage" or nil), S.CAPTION)
						f.cardStatus:SetTextColor(sc[1], sc[2], sc[3], sc[4] or 1)
						f.cardStatus:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block - padX, cy)
						f.cardStatus:Show()
						footH = math.max(footH, math.ceil(f.cardStatus:GetStringHeight()))
					end
					if hasNote then
						if not f.cardNote then
							f.cardNote = S.Font(parent, S.FONT.caption, S.CAPTION)
							f.cardNote:SetWordWrap(true)
						end
						f.cardNote:ClearAllPoints()
						f.cardNote:SetPoint("TOPLEFT", parent, "TOPLEFT", contentX, cy)
						f.cardNote:SetWidth(math.max(20, contentW - (sw > 0 and (sw + 12) or 0)))
						f.cardNote:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
						f.cardNote:SetText(S.Rich(l.note))
						f.cardNote:Show()
						footH = math.max(footH, math.ceil(f.cardNote:GetStringHeight()))
					end
					cy = cy - footH
				end
				local cardH = math.max(l.icon and (METER_ICON + 2 * padY) or 0, (y - cy) + padY)
				f.cardBox:Set(x0, y, block, cardH)
				h = cardH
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
				S.Type(f.left, "body")
				if l.tone == "dim" then
					f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
				end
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
				local font = (l.fact or kind == "dim") and S.FONT.caption or S.FONT.row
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
				if not stacked and not l.fact and not cols and not l.count and rw > 0 then
					f.right:ClearAllPoints()
					f.right:SetPoint("TOPLEFT", parent, "TOPLEFT", lead + labelW + 14, y)
				end
				local leftW = math.max(1, (l.cells and (l.text or "") ~= "") and (nameEnd - lead)
					or (stacked and room or room - rw))
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y - (l.fact and not stacked and S.FACT.topDrop or 0))
				f.left:SetWidth(leftW)
				local wraps = list.wrap or (not cols and l.wrap ~= false)
				f.left:SetWordWrap(wraps)
				if f.left.SetNonSpaceWrap then f.left:SetNonSpaceWrap(wraps) end
				f.left:SetMaxLines(wraps and 0 or 1)
				local leftMeasure = (l.fact or kind == "dim") and wideSmall or wide
				f.left:SetText(wraps and breakLongWords(l.text or "", leftW, leftMeasure) or (l.text or ""))
				if l.fact then
					f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					local vc = textTone(l.tone or kind, S.PARCHMENT)
					f.right:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					f.sum:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				else
					local c = S.TONE[kind]
						or kind == "title" and S.GOLD or nil
					local v = (kind == "bad" or kind == "good") and c or S.PARCHMENT
					f.right:SetTextColor(v[1], v[2], v[3])
					f.sum:SetTextColor(v[1], v[2], v[3])
					if c then f.left:SetTextColor(c[1], c[2], c[3])
					elseif kind == "dim" then f.left:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], S.CAPTION[4])
					else f.left:SetTextColor(S.PARCHMENT[1], S.PARCHMENT[2], S.PARCHMENT[3]) end
				end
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
					f.right:SetMaxLines(0)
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
			local gap = (l.plaque or l.timeline) and 0
				or l.meter and 6
				or kind == "prose" and S.PARA_GAP
				or kind == "title" and 12
				or (cols and kind ~= "head") and (2 * TABLE_AIR + 2)
				or (LINE_PITCH - 16)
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
