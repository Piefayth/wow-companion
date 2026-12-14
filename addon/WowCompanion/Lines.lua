-- Detail lines and tables (WC.Lines): shared renderer for ToolPage's details pane
-- and the Agent side panel. In panel mode (view.panel = true), renders Astra's borderless
-- open typography on SlateLight (or inside Panel.lua's shared Style.Stage for weight="lead"):
-- open headings, aside trailing thin vines, borderless summary columns, ratio meters,
-- lead verdicts, ruled tables, and 18px-joint horizontal timelines — all unified on FRIZQT__.TTF.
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

local LINE_PARTS = { "left", "right", "sum", "bar", "wash", "stripe", "mark", "vine", "rule", "subRule" }

local function segment(x, w, i, n)
	local a = math.floor(w * (i - 1) / n)
	return x + a, math.floor(w * i / n) - a
end

local function panelTone(tone, fallback)
	if tone == "good" or tone == "sage" or tone == "done" then return S.PANEL_INK.good end
	if tone == "gold" or tone == "amber" or tone == "running" or tone == "blocked" then return S.BRONZE_LIT end
	if tone == "title" then return S.PANEL_INK.title end
	if tone == "bad" or tone == "failed" or tone == "crimson" then return S.TONE.bad end
	if tone == "dim" or tone == "queued" then return S.PANEL_INK.mute end
	return fallback or S.PANEL_INK.paper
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
	f.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.3)
	f.subRule = S.Hairline(parent, "BACKGROUND", 2)
	f.subRule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.34)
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
		for _, r in ipairs(f.summaryCols.vRules) do r:Hide() end
		for _, r in ipairs(f.summaryCols.hRules) do r:Hide() end
	end
	if f.loading then f.loading:Hide() end
	for _, b in ipairs(f.tipBlocks or {}) do b:Hide() end
	for _, w in ipairs(f.tipWords or {}) do w:Hide() end
	if f.pick then f.pick:Hide() end
	if f.meter then f.meter:Hide() end
	if f.verdictHead then f.verdictHead:Hide() end
	if f.verdictMeta then f.verdictMeta:Hide() end
	for _, p in ipairs(f.verdictParas or {}) do p:Hide() end
	if f.meterNote then f.meterNote:Hide() end
	if f.meterStatus then f.meterStatus:Hide() end
	if f.timeline then
		for _, s in ipairs(f.timeline.stops) do
			s.time:Hide(); s.joint:Hide(); s.label:Hide()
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
	local panelProbes = {}
	for _, size in ipairs({ 10, 11, 12, 13, 14, 16 }) do
		local p = S.Font(parent, S.PanelFont(size))
		p:Hide()
		panelProbes[size] = p
	end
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
	local function widePanel(size, text)
		local p = panelProbes[size] or probe
		p:SetWordWrap(false)
		p:SetWidth(0)
		p:SetText(text or "")
		return math.ceil(p:GetUnboundedStringWidth())
	end

	-- two items side by side as their own tooltips (Style.TipBlock), a caption over each column,
	-- then lines under both (a comparison's changes, already in the game's words and colours)
	local function layTips(f, l, x, y, block)
		f.tipBlocks = f.tipBlocks or { S.TipBlock(parent), S.TipBlock(parent) }
		f.tipWords = f.tipWords or {}
		local colW = l.tips[2] and math.floor((block - TIPS_GAP) / 2) or block
		local n = 0
		local headFont = view.panel and S.PanelFont(11) or S.FONT.caption
		local bodyFont = view.panel and S.PanelFont(13) or S.FONT.row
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
				headH = math.max(headH, say(head, headFont, x + (c - 1) * (colW + TIPS_GAP), y, colW) + 4)
				local hc = view.panel and S.PANEL_INK.mute or S.CAPTION
				f.tipWords[n]:SetTextColor(hc[1], hc[2], hc[3], hc[4] or 1)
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
		if l.deltaHead then h = h + TIPS_GAP + say(l.deltaHead, bodyFont, x, y - h - TIPS_GAP, block) end
		for _, d in ipairs(l.deltas or {}) do h = h + 2 + say(d, bodyFont, x, y - h - 2, block) end
		return h
	end

	-- Borderless summary strip (Astra spec): equal columns separated by bronze .32 vertical
	-- hairlines, 10pt bronze caps over 16pt (13pt aside) values, stacking cleanly if narrow.
	local function laySummary(f, l, x0, y, block)
		local items = l.summary or {}
		local n = #items
		if n == 0 then return 0 end
		f.summaryCols = f.summaryCols or { items = {}, vRules = {}, hRules = {} }
		local sc = f.summaryCols
		local aside = l.weight == "aside"
		local valSize = aside and 13 or 16
		local valFont = S.PanelFont(valSize)
		local capFont = S.PanelFont(10)
		local subFont = S.PanelFont(11)
		local hairW = S.Snap(parent, S.HAIR)

		local hasSub, fitsAcross = false, true
		for i, t in ipairs(items) do
			local lbl = tostring(t[1] or ""):upper()
			local val = tostring(t[2] or "")
			local sub = tostring(t.sub or "")
			if sub ~= "" then hasSub = true end
			local _, dw = segment(x0, block, i, n)
			local need = math.max(widePanel(10, lbl), widePanel(valSize, val), sub ~= "" and widePanel(11, sub) or 0)
			if need > dw - 12 then fitsAcross = false end
		end

		local function slot(i)
			local s = sc.items[i]
			if not s then
				s = {
					label = S.Font(parent, capFont, S.BRONZE),
					value = S.Font(parent, valFont, S.PANEL_INK.paper),
					sub = S.Font(parent, subFont, S.PANEL_INK.mute),
				}
				sc.items[i] = s
			end
			return s
		end

		if fitsAcross then
			local vH = hasSub and 46 or 32
			for i, t in ipairs(items) do
				local dx, dw = segment(x0, block, i, n)
				local s = slot(i)
				if i > 1 then
					local vr = sc.vRules[i - 1]
					if not vr then
						vr = S.Unsnapped(parent:CreateTexture(nil, "ARTWORK", nil, 6))
						vr:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.32)
						sc.vRules[i - 1] = vr
					end
					vr:ClearAllPoints()
					vr:SetPoint("TOPLEFT", parent, "TOPLEFT", dx - 10, y - 1)
					vr:SetSize(hairW, vH)
					vr:Show()
				end
				local lbl = tostring(t[1] or ""):upper()
				local val = tostring(t[2] or "")
				local sub = tostring(t.sub or "")
				local colW = math.max(1, dw - 12)

				s.label:SetFontObject(capFont)
				s.label:SetWordWrap(false)
				s.label:SetMaxLines(1)
				s.label:ClearAllPoints()
				s.label:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, y)
				s.label:SetWidth(colW)
				s.label:SetText(lbl)
				s.label:SetTextColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
				s.label:SetShown(lbl ~= "")

				local vc = panelTone(t.tone or (t.dim and "dim"), aside and S.PANEL_INK.mute or S.PANEL_INK.paper)
				s.value:SetFontObject(valFont)
				s.value:SetWordWrap(false)
				s.value:SetMaxLines(1)
				s.value:ClearAllPoints()
				s.value:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, y - 16)
				s.value:SetWidth(colW)
				s.value:SetText(val)
				s.value:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				s.value:SetShown(val ~= "")

				if sub ~= "" then
					s.sub:SetFontObject(subFont)
					s.sub:SetWordWrap(false)
					s.sub:SetMaxLines(1)
					s.sub:ClearAllPoints()
					s.sub:SetPoint("TOPLEFT", parent, "TOPLEFT", dx, y - (aside and 33 or 36))
					s.sub:SetWidth(colW)
					s.sub:SetText(sub)
					s.sub:SetTextColor(S.PANEL_INK.mute[1], S.PANEL_INK.mute[2], S.PANEL_INK.mute[3], 1)
					s.sub:Show()
				else
					s.sub:Hide()
				end
			end
			return hasSub and 50 or 34
		end

		-- Narrow fallback: stack metrics cleanly with subtle horizontal rules, preserving every value.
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
			local lbl = tostring(t[1] or ""):upper()
			local val = tostring(t[2] or "")
			local sub = tostring(t.sub or "")
			if lbl ~= "" then
				s.label:SetFontObject(capFont)
				s.label:SetWordWrap(true)
				s.label:SetMaxLines(0)
				s.label:ClearAllPoints()
				s.label:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
				s.label:SetWidth(block)
				s.label:SetText(lbl)
				s.label:SetTextColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
				s.label:Show()
				cy = cy - math.max(14, math.ceil(s.label:GetStringHeight()) + 4)
			else
				s.label:Hide()
			end
			if val ~= "" then
				local vc = panelTone(t.tone or (t.dim and "dim"), aside and S.PANEL_INK.mute or S.PANEL_INK.paper)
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
				cy = cy - 3
				s.sub:SetFontObject(subFont)
				s.sub:SetWordWrap(true)
				s.sub:SetMaxLines(0)
				s.sub:ClearAllPoints()
				s.sub:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
				s.sub:SetWidth(block)
				s.sub:SetText(sub)
				s.sub:SetTextColor(S.PANEL_INK.mute[1], S.PANEL_INK.mute[2], S.PANEL_INK.mute[3], 1)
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
			if f.meterNote then visit(f.meterNote) end
			if f.meterStatus then visit(f.meterStatus) end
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
		local isPanel = self.panel == true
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
		local pad = (tabled and not isPanel) and TABLE_PAD or 0

		local colEnd, nameEnd, wides, equalCols = {}, nil, {}, false
		if cols then
			local cellMeasure = isPanel and function(t) return widePanel(13, t) end or wide
			local headMeasure = isPanel and function(t) return widePanel(11, t) end or wideSmall
			local hasRowText = false
			for _, l in ipairs(list) do
				if l.cells and (l.text or "") ~= "" then hasRowText = true; break end
			end
			for j, c in ipairs(cols) do
				local w = headMeasure(c.title)
				for _, l in ipairs(list) do
					local said = l.cells and l.cells[j]
					if said then w = math.max(w, cellMeasure(type(said) == "table" and said[1] or said)) end
					if type(l.cols) == "table" and l.cols[j] then w = math.max(w, headMeasure(l.cols[j])) end
				end
				wides[j] = w
			end
			-- Panel tables with no row label column use Astra's equal segments when every cell fits.
			if isPanel and not hasRowText and #cols > 0 then
				equalCols = true
				for j = 1, #cols do
					local _, dw = segment(x0, block, j, #cols)
					if wides[j] > dw - 12 then equalCols = false; break end
				end
			end
			if equalCols then
				for j = 1, #cols do
					local dx, dw = segment(x0, block, j, #cols)
					wides[j] = math.max(1, dw - 12)
					colEnd[j] = dx + dw - 6
				end
			else
				-- Fit all columns, the name's too: each first gets its longest word, then the room
				-- left is shared equally toward each one's whole ink, the narrowest filled first.
				if list.wrap then
					local mins = {}
					for j, c in ipairs(cols) do
						local m = longestWord(c.title, headMeasure)
						for _, l in ipairs(list) do
							local said = l.cells and l.cells[j]
							if said then m = math.max(m, longestWord(type(said) == "table" and said[1] or said, cellMeasure)) end
							if type(l.cols) == "table" and l.cols[j] then m = math.max(m, longestWord(l.cols[j], headMeasure)) end
						end
						mins[j] = m
					end
					local nameW, nameMin, inset = 0, 0, 0
					for _, row in ipairs(list) do
						if row.cells and (row.text or "") ~= "" then
							inset = math.max(inset, row.icon and (ICON_SIZE + ICON_GAP) or 0)
							local measure = row.kind == "dim" and headMeasure or cellMeasure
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
				local x = x0 + pad + (isPanel and 6 or 0)
				for j, c in ipairs(cols) do
					if c.side == "left" then
						colEnd[j] = x + wides[j]
						x = colEnd[j] + COL_GAP
					end
				end
				x = x0 + block - pad - (isPanel and 6 or 0)
				for j = #cols, 1, -1 do
					if cols[j].side ~= "left" then
						colEnd[j] = x
						x = x - wides[j] - COL_GAP
					end
				end
				nameEnd = x
			end
		end

		local function cell(f, j, said, cy, c, small)
			local fs = f.cells[j]
			if not fs then
				fs = S.Font(parent, isPanel and S.PanelFont(13) or S.FONT.row)
				f.cells[j] = fs
			end
			local face = isPanel and (small and S.PanelFont(11) or S.PanelFont(13)) or (small and S.FONT.caption or S.FONT.row)
			local measureFn = isPanel
				and (small and function(t) return widePanel(11, t) end or function(t) return widePanel(13, t) end)
				or (small and wideSmall or wide)
			fs:SetFontObject(face)
			fs:ClearAllPoints()
			local left = cols[j].align == "left"
			fs:SetJustifyH(left and "LEFT" or "RIGHT")
			local px = left and (colEnd[j] - wides[j]) or colEnd[j]
			local drop = (not isPanel and small) and S.Baseline(S.SIZE.row, S.SIZE.caption) or 0
			fs:SetPoint(left and "TOPLEFT" or "TOPRIGHT", parent, "TOPLEFT", px, cy - drop)
			if list.wrap and not equalCols then
				local w = math.max(1, wides[j])
				fs:SetWidth(w)
				fs:SetWordWrap(true)
				if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
				fs:SetMaxLines(0)
				fs:SetText(breakLongWords(said or "", w, measureFn))
			else
				fs:SetWidth(equalCols and math.max(1, wides[j]) or 0)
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
			if isPanel or not boxTop then boxTop = nil; return end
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
				-- Lead text verdict (Astra spec): 16pt gold title + 10pt bronze caps meta, 14pt paper body.
				-- Sits directly inside Panel.lua's shared Style.Stage (no private outer box or rail).
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local v = l.verdict
				f.verdictParas = f.verdictParas or {}
				local cy = y
				local hasHead = (v.label and v.label ~= "") or (v.meta and v.meta ~= "")
				if hasHead then
					local metaW = 0
					if v.meta and v.meta ~= "" then
						if not f.verdictMeta then
							f.verdictMeta = S.Font(parent, S.PanelFont(10), S.BRONZE)
							f.verdictMeta:SetJustifyH("RIGHT")
							f.verdictMeta:SetWordWrap(false)
						end
						f.verdictMeta:SetFontObject(S.PanelFont(10))
						f.verdictMeta:ClearAllPoints()
						f.verdictMeta:SetWidth(0)
						f.verdictMeta:SetText(v.meta:upper())
						metaW = math.ceil(f.verdictMeta:GetUnboundedStringWidth())
						f.verdictMeta:SetTextColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
						f.verdictMeta:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, cy - 4)
						f.verdictMeta:Show()
					end
					local headH = 0
					if v.label and v.label ~= "" then
						if not f.verdictHead then
							f.verdictHead = S.Font(parent, S.PanelFont(16), S.PANEL_INK.title)
						end
						local titleW = math.max(20, block - (metaW > 0 and (metaW + 10) or 0))
						f.verdictHead:SetFontObject(S.PanelFont(16))
						f.verdictHead:ClearAllPoints()
						f.verdictHead:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
						f.verdictHead:SetWidth(titleW)
						f.verdictHead:SetWordWrap(true)
						f.verdictHead:SetMaxLines(0)
						f.verdictHead:SetText(v.label)
						f.verdictHead:SetTextColor(S.PANEL_INK.title[1], S.PANEL_INK.title[2], S.PANEL_INK.title[3], 1)
						f.verdictHead:Show()
						headH = math.ceil(f.verdictHead:GetStringHeight())
					end
					cy = cy - math.max(26, headH + 8)
				end
				local paraColour = v.tone == "dim" and S.PANEL_INK.mute or S.PANEL_INK.paper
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
					fs:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, cy)
					fs:SetWidth(block)
					fs:SetWordWrap(true)
					fs:SetMaxLines(0)
					fs:SetJustifyH("LEFT")
					fs:SetTextColor(paraColour[1], paraColour[2], paraColour[3], paraColour[4] or 1)
					fs:SetText(S.Rich(para))
					fs:Show()
					cy = cy - math.ceil(fs:GetStringHeight())
					if idx < #paras then cy = cy - S.PARA_GAP end
				end
				h = y - cy
			elseif l.timeline then
				-- Horizontal milestone timeline (Astra spec): 18px Style.Joint stops connected by
				-- bronze .50 hairlines, labels below joints (12pt aside / 13pt open), 11pt muted times.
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
					local aside = l.weight == "aside"
					local labelFont = S.PanelFont(aside and 12 or 13)
					local timeFont = S.PanelFont(11)
					local topY = y - 8
					local jointY = topY - 9
					local labelY = topY - 24
					local timeY = topY - 41
					local xs = {}
					for idx, stop in ipairs(stops) do
						local dx, dw = segment(x0, block, idx, n)
						local cx = dx + dw / 2
						xs[idx] = cx
						local slot = f.timeline.stops[idx]
						if not slot then
							slot = {
								joint = S.Joint(parent),
								label = S.Font(parent, labelFont, S.PANEL_INK.paper),
								time = S.Font(parent, timeFont, S.PANEL_INK.mute),
							}
							slot.label:SetJustifyH("CENTER")
							slot.label:SetWordWrap(false)
							slot.time:SetJustifyH("CENTER")
							slot.time:SetWordWrap(false)
							f.timeline.stops[idx] = slot
						end
						local st = stop.state or "queued"
						local isDone = st == "done"
						local isActive = st == "running" or st == "active" or st == "next"
						local jState = isDone and "done" or nil
						slot.joint:Set(parent, cx, jointY, stop.n or idx, jState, 18)
						if isActive then
							slot.joint.ring:SetVertexColor(S.PANEL_INK.title[1], S.PANEL_INK.title[2], S.PANEL_INK.title[3], 1)
						end

						slot.label:SetFontObject(labelFont)
						slot.label:ClearAllPoints()
						slot.label:SetPoint("TOP", parent, "TOPLEFT", cx, labelY)
						slot.label:SetWidth(math.max(12, dw))
						slot.label:SetText(stop.label or "")
						local lc = isActive and S.BRONZE_LIT or (aside and S.PANEL_INK.body or S.PANEL_INK.paper)
						slot.label:SetTextColor(lc[1], lc[2], lc[3], 1)
						slot.label:Show()

						slot.time:SetFontObject(timeFont)
						slot.time:ClearAllPoints()
						slot.time:SetPoint("TOP", parent, "TOPLEFT", cx, timeY)
						slot.time:SetWidth(math.max(12, dw))
						slot.time:SetText(stop.time or "")
						slot.time:SetTextColor(S.PANEL_INK.mute[1], S.PANEL_INK.mute[2], S.PANEL_INK.mute[3], 1)
						slot.time:Show()
					end
					for idx = 1, n - 1 do
						local wire = f.timeline.wires[idx]
						if not wire then
							wire = S.Hairline(parent, "ARTWORK", 6)
							f.timeline.wires[idx] = wire
						end
						local x1 = xs[idx] + 8
						local span = (xs[idx + 1] - 8) - x1
						if span > 2 then
							wire:ClearAllPoints()
							wire:SetPoint("LEFT", parent, "TOPLEFT", x1, jointY)
							wire:SetWidth(span)
							wire:Fit()
							wire:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.50)
							wire:Show()
						else
							wire:Hide()
						end
					end
					h = 61
				end
			elseif l.meter and type(l.progress) == "number" then
				-- Borderless ratio meter (Astra spec): 32px hero icon with bark rim when weight=="lead",
				-- 24px hairline otherwise; 14pt label + 12pt lit-bronze "n / total  (pct%)",
				-- 8px Style.Bar at +22, 12pt note at +37. No private outer box.
				nth = 0
				if boxTop then
					closeBox(y + 2)
					y = y - 6
				end
				local iconSize = l.weight == "lead" and 32 or 24
				local ix = x0
				if l.icon then
					f.icon:ClearAllPoints()
					f.icon:SetPoint("CENTER", parent, "TOPLEFT", x0 + iconSize / 2, y - 1 - iconSize / 2)
					S.Icon(parent, f.icon, l.icon, l.atlas or false, iconSize)
					ix = x0 + iconSize + 11
				end
				local iw = math.max(40, x0 + block - ix)
				local frac = math.max(0, math.min(1, l.progress))
				local done = frac >= 1
				local amount = l.value or ""
				if type(l.total) == "number" and l.total > 0 then
					amount = ("%s  (%d%%)"):format(amount, math.floor(frac * 100 + 0.5))
				end
				f.right:SetFontObject(S.PanelFont(12))
				f.right:SetWordWrap(false)
				f.right:SetMaxLines(1)
				f.right:ClearAllPoints()
				f.right:SetWidth(0)
				f.right:SetText(amount)
				local rw = math.ceil(f.right:GetUnboundedStringWidth())
				local rc = (done and (l.tone == "good" or l.tone == "sage")) and S.PANEL_INK.good or S.BRONZE_LIT
				f.right:SetTextColor(rc[1], rc[2], rc[3], 1)
				f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y - 1)
				f.right:Show()

				f.left:SetFontObject(S.PanelFont(14))
				f.left:SetWordWrap(true)
				f.left:SetMaxLines(0)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y)
				f.left:SetWidth(math.max(20, iw - rw - 10))
				f.left:SetTextColor(S.PANEL_INK.paper[1], S.PANEL_INK.paper[2], S.PANEL_INK.paper[3], 1)
				f.left:SetText(l.text or "")
				f.left:Show()
				local nameH = math.ceil(f.left:GetStringHeight())
				local barTop = math.max(22, nameH + 6)

				if not f.meter then
					local host = WC.ChildFrame("Frame", parent, true)
					host:SetHeight(BAR_H)
					host.bar = S.Bar(host, BAR_H, true)
					host.bar:SetAllPoints()
					f.meter = host
				end
				local fillC = done and S.SAGE or S.BAR_GOLD
				f.meter:ClearAllPoints()
				f.meter:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y - barTop)
				f.meter:SetWidth(iw)
				f.meter.bar.fill:SetStatusBarColor(fillC[1], fillC[2], fillC[3], 1)
				f.meter.bar:Value(frac, 1)
				f.meter:Show()

				local bottomOff = barTop + BAR_H
				local hasNote = l.note and l.note ~= ""
				local hasStatus = l.status and l.status ~= ""
				if hasNote or hasStatus then
					local noteTop = barTop + 15
					local sw, footH = 0, 0
					if hasStatus then
						if not f.meterStatus then
							f.meterStatus = S.Font(parent, S.PanelFont(11))
							f.meterStatus:SetJustifyH("RIGHT")
							f.meterStatus:SetWordWrap(false)
						end
						f.meterStatus:SetFontObject(S.PanelFont(11))
						f.meterStatus:ClearAllPoints()
						f.meterStatus:SetWidth(0)
						f.meterStatus:SetText(l.status)
						sw = math.ceil(f.meterStatus:GetUnboundedStringWidth())
						local sc = panelTone(l.tone or (done and "good" or nil), S.PANEL_INK.mute)
						f.meterStatus:SetTextColor(sc[1], sc[2], sc[3], sc[4] or 1)
						f.meterStatus:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y - noteTop)
						f.meterStatus:Show()
						footH = math.max(footH, math.ceil(f.meterStatus:GetStringHeight()))
					end
					if hasNote then
						if not f.meterNote then
							f.meterNote = S.Font(parent, S.PanelFont(12), S.PANEL_INK.body)
							f.meterNote:SetWordWrap(true)
						end
						f.meterNote:SetFontObject(S.PanelFont(12))
						if f.meterNote.SetSpacing then f.meterNote:SetSpacing(S.LINE_SPACING) end
						f.meterNote:ClearAllPoints()
						f.meterNote:SetPoint("TOPLEFT", parent, "TOPLEFT", ix, y - noteTop)
						f.meterNote:SetWidth(math.max(20, iw - (sw > 0 and (sw + 10) or 0)))
						f.meterNote:SetTextColor(S.PANEL_INK.body[1], S.PANEL_INK.body[2], S.PANEL_INK.body[3], 1)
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
				local aside = l.weight == "aside"
				local face = isPanel and S.PanelFont(aside and 12 or 13) or S.FONT.body
				local col = (aside or l.tone == "dim") and S.PANEL_INK.mute or S.PANEL_INK.body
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
				if isPanel then
					if i > 1 then y = y - 12 end
					local text = l.text or ""
					local said = l.value or ""
					local headH = 0
					if text ~= "" or said ~= "" then
						local room = block
						if said ~= "" then
							f.right:SetFontObject(S.PanelFont(11))
							f.right:SetWordWrap(false)
							f.right:ClearAllPoints()
							f.right:SetWidth(0)
							f.right:SetText(said)
							f.right:SetTextColor(S.PANEL_INK.mute[1], S.PANEL_INK.mute[2], S.PANEL_INK.mute[3], 1)
							f.right:SetPoint("TOPRIGHT", parent, "TOPLEFT", x0 + block, y)
							f.right:Show()
							room = block - math.ceil(f.right:GetUnboundedStringWidth()) - 10
						else
							f.right:Hide()
						end
						local tw = 0
						if text ~= "" then
							f.left:SetFontObject(S.PanelFont(11))
							f.left:SetWordWrap(false)
							f.left:ClearAllPoints()
							f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
							f.left:SetWidth(0)
							f.left:SetText(text:upper())
							f.left:SetTextColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 1)
							tw = math.ceil(f.left:GetUnboundedStringWidth())
							if tw > room then
								f.left:SetWidth(math.max(1, room))
								tw = room
							end
							f.left:Show()
						else
							f.left:Hide()
						end
						if l.weight == "aside" then
							f.rule:Hide()
							local avail = room - tw - 10
							if avail > 2 * S.VINE_CAP then
								f.vine:ClearAllPoints()
								f.vine:SetPoint("TOPLEFT", parent, "TOPLEFT", x0 + tw + 10, y + 2)
								f.vine:SetSize(avail, 16)
								f.vine:Show()
							else
								f.vine:Hide()
							end
							headH = 19
						else
							f.vine:Hide()
							f.rule:ClearAllPoints()
							f.rule:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y - 17)
							f.rule:SetWidth(block)
							f.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.48)
							f.rule:Fit()
							f.rule:Show()
							headH = 21
						end
					else
						f.left:Hide()
						f.right:Hide()
						f.vine:Hide()
						f.rule:Hide()
					end
					h = headH
					if cols and l.cols then
						local colY = y - h - 7
						local colH = 0
						for j, c in ipairs(cols) do
							colH = math.max(colH, cell(f, j, type(l.cols) == "table" and (l.cols[j] or "") or c.title, colY, S.PANEL_INK.mute, true))
						end
						local ruleOff = math.max(25, 7 + colH + 6)
						f.subRule:ClearAllPoints()
						f.subRule:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y - h - ruleOff)
						f.subRule:SetWidth(block)
						f.subRule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.34)
						f.subRule:Fit()
						f.subRule:Show()
						h = h + ruleOff
					end
				else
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
				end
			elseif isPanel and cols and l.cells then
				-- Open ruled table row (Astra spec): 34px min height, 6px side padding, 13pt cells,
				-- alternating Style.Band, bronze .22 bottom hairline across full width.
				nth = nth + 1
				local rowCol = panelTone(l.tone or kind, l.weight == "aside" and S.PANEL_INK.mute or S.PANEL_INK.paper)
				local cellH = 0
				for j, col in ipairs(cols) do
					local said = l.cells[j]
					if type(said) == "table" then
						cellH = math.max(cellH, cell(f, j, said[1], y - 10, said[2]))
					else
						local cc = (col.dim or said == nil) and S.PANEL_INK.mute or rowCol
						cellH = math.max(cellH, cell(f, j, said or S.UNKNOWN, y - 10, cc))
					end
				end
				if (l.text or "") ~= "" then
					local lead = x0 + 6
					if l.icon then
						f.icon:ClearAllPoints()
						f.icon:SetPoint("CENTER", parent, "TOPLEFT", lead + ICON_SIZE / 2, y - 10 - ICON_SIZE / 2)
						S.Icon(parent, f.icon, l.icon, l.atlas or false, ICON_SIZE)
						lead = lead + ICON_SIZE + ICON_GAP
					end
					local leftW = math.max(1, (nameEnd or (x0 + block)) - lead)
					f.left:SetFontObject(S.PanelFont(13))
					f.left:ClearAllPoints()
					f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y - 10)
					f.left:SetWidth(leftW)
					f.left:SetWordWrap(true)
					f.left:SetMaxLines(0)
					f.left:SetText(breakLongWords(l.text, leftW, function(t) return widePanel(13, t) end))
					f.left:SetTextColor(rowCol[1], rowCol[2], rowCol[3], rowCol[4] or 1)
					f.left:Show()
					cellH = math.max(cellH, math.ceil(f.left:GetStringHeight()))
				end
				h = math.max(34, cellH + 20)
				local banded = l.band
				if banded == nil then banded = list.striped == true and nth % 2 == 0 end
				if banded then
					f.stripe:ClearAllPoints()
					f.stripe:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y)
					f.stripe:SetSize(block, h)
					f.stripe:Show()
				end
				f.rule:ClearAllPoints()
				f.rule:SetPoint("TOPLEFT", parent, "TOPLEFT", x0, y - h)
				f.rule:SetWidth(block)
				f.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.22)
				f.rule:Fit()
				f.rule:Show()
			else
				local font = isPanel
					and ((l.fact or kind == "dim" or l.weight == "aside") and S.PanelFont(12) or S.PanelFont(13))
					or ((l.fact or kind == "dim") and S.FONT.caption or S.FONT.row)
				local rightFont = isPanel and S.PanelFont(13) or S.FONT.row
				f.left:SetFontObject(font)
				local lead = x0 + pad + (l.count and 10 or 0)
				local air = cols and TABLE_AIR or 3
				local ruled = l.rule or (cols and kind == "title")
				if ruled then y = y - TABLE_GAP end
				if tabled and not isPanel and not boxTop then boxTop = y + air + 3 end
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
				local topDrop = isPanel and (l.fact and not stacked and 1 or 0)
					or (l.fact and not stacked and S.FACT.topDrop or 0)
				f.left:ClearAllPoints()
				f.left:SetPoint("TOPLEFT", parent, "TOPLEFT", lead, y - topDrop)
				f.left:SetWidth(leftW)
				local wraps = list.wrap or (not cols and l.wrap ~= false)
				f.left:SetWordWrap(wraps)
				if f.left.SetNonSpaceWrap then f.left:SetNonSpaceWrap(wraps) end
				f.left:SetMaxLines(wraps and 0 or 1)
				local leftMeasure = isPanel
					and ((l.fact or kind == "dim" or l.weight == "aside") and function(t) return widePanel(12, t) end or function(t) return widePanel(13, t) end)
					or ((l.fact or kind == "dim") and wideSmall or wide)
				local rightMeasure = isPanel and function(t) return widePanel(13, t) end or wide
				f.left:SetText(wraps and breakLongWords(l.text or "", leftW, leftMeasure) or (l.text or ""))
				if l.fact then
					local lc = isPanel and S.PANEL_INK.mute or S.CAPTION
					f.left:SetTextColor(lc[1], lc[2], lc[3], lc[4] or 1)
					local vc = isPanel and panelTone(l.tone or kind, l.weight == "aside" and S.PANEL_INK.mute or S.PANEL_INK.paper)
						or textTone(l.tone or kind, S.PARCHMENT)
					f.right:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					f.sum:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
				elseif isPanel then
					local aside = l.weight == "aside"
					local vc = panelTone(l.tone or kind, aside and S.PANEL_INK.mute or S.PANEL_INK.paper)
					f.right:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					f.sum:SetTextColor(vc[1], vc[2], vc[3], vc[4] or 1)
					local lc = (kind == "bad" or kind == "good" or kind == "title") and vc
						or (kind == "dim" or aside) and S.PANEL_INK.mute or S.PANEL_INK.body
					f.left:SetTextColor(lc[1], lc[2], lc[3], lc[4] or 1)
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
			if l.verdict or l.timeline or l.summary or (isPanel and kind == "head") or (isPanel and cols and l.cells) then
				gap = 0
			elseif l.meter then
				gap = nxt and 10 or 0
			elseif kind == "prose" then
				gap = (nxt and nxt.kind == "prose") and S.PARA_GAP or 0
			elseif kind == "title" then
				gap = 12
			elseif cols and kind ~= "head" then
				gap = 2 * TABLE_AIR + 2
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
