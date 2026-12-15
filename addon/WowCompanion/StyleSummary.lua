-- Composed, responsive details-pane summary readout on WC.Style.
local Style = WC.Style

-- Summary: a composed, hierarchical readout for a details pane (under a map or chart), built from
-- the window's own visual language: one quiet Style.Container (no spreadsheet gridlines, no
-- alternating stripes) spanning the full pane width, with an optional domain heading (gold
-- Style.FONT.caps + Style.VineLine "Thin") only when the caller declares one.
-- A live metric declares a sample on its value face and, for a delayed caption, hasSubSlot
-- and an optional subSample. Measure both tracks before deciding which bands fit. Unused
-- space follows the strip, keeping each label close to its value (docs/ui-style.md §2).
--   - Bar entries ({ label, value, share } with numeric share 0..1): full-width progress band
--     with Style.Progress (e.g. Home's Walked). When bar-led (no lead, as on Home), stacked rows
--     beneath align values to the bar's right edge, matching ui-refs/Compendium.png.
--   - Horizontal content-sized strip (wide panes with >=2 groups): each metric (role = "lead" at
--     20 pt title, role = "secondary" at 16 pt row) sizes to its own content with label over value
--     and optional subordinate sub directly underneath, sharing one label top, one exact value
--     baseline (leadDrop = 2.84), and one shared sub baseline. Quiet detail rows (role = "detail"
--     at 13 pt caption) form one compact content-sized block (shared label column + pairGap + value
--     column, top-aligned to the label sightline). A bronze hairline sits midway between groups.
--   - Responsive fallback: if all groups exceed innerW, metric groups stay side-by-side in the top
--     strip while details drop cleanly beneath a horizontal bronze hairline; on narrow panes, bands
--     stack cleanly top-to-bottom keeping every label tight beside its own value.
-- When constrained by maxH, sheds lowest-importance entries first (detail, secondary, heading,
-- lead/bars) and displays optional `facts.more` cue.
-- Combat-safe: uses FontStrings, Style.Container textures, unsnapped hairlines, and
-- WC.ChildFrame-backed heading vine and Style.Progress.
Style.SUMMARY = {
	headH = Style.SIZE.caption + Style.CLEAR * 2 + 1, -- 22: matches BookTab's HEAD_OPEN (13 caps + 4 bottom + 5 top)
	headX = Style.PANEL_PAD,                          -- 8: matches BookTab's section heading inset
	headGap = Style.CLEAR,                            -- 4: matches BookTab's heading-to-container gap
	vineGap = Style.PANEL_PAD,                        -- 8: matches Style.List / BookTab vine gap after label
	padX = Style.PANEL_PAD + Style.CLEAR,             -- 12: matches Style.List INSET (12) and HEAD_PAD row inset
	padY = Style.PANEL_PAD + Style.CLEAR,             -- 12: symmetric vertical container breathing room
	minGroupGap = 2 * (Style.PANEL_PAD + Style.CLEAR), -- 24: padX on each side of a centred vertical hairline
	labelGap = Style.CLEAR,                           -- 4: 1-unit step from label to stacked value
	subGap = Style.CLEAR,                             -- 4: 1-unit step from focal value to subordinate line
	tightGap = Style.CLEAR / 2,                       -- 2: tight step from KV value to its subordinate line (Style.FACT.wrapGap)
	bandGap = Style.PANEL_PAD,                        -- 8: breathing room between stacked bands / around horizontal divider
	rowGap = Style.CLEAR + 2,                         -- 6: secondary row pitch (16 + 6 = 22 = Style.FACT.rowH)
	lineGap = Style.CLEAR,                            -- 4: quiet detail row pitch (13 + 4 = 17)
	pairGap = Style.PANEL_PAD,                        -- 8: tight gap between a KV label column and its value column (Style.FACT.gap)
	barH = 12,                                        -- matches Home's Walked Style.Progress bar height
	barGap = Style.CLEAR,                             -- 4: gap between bar label line and progress bar
	ruleAlpha = Style.CONTAINER_LINE,                 -- 0.30: quiet bronze divider matching Style.Container
	leadDrop = (Style.SIZE.title - Style.SIZE.row) * 0.71, -- 2.84: 16 pt secondary value on 20 pt lead baseline (1 - 0.29)
	topDrop = (Style.SIZE.row - Style.SIZE.caption) * 0.71, -- 2.13: 13 pt caption label on 16 pt row baseline (1 - 0.29)
}
function Style.LayHeadingVine(vine, title, trailing, edge, room)
	vine:ClearAllPoints()
	if room < 2 * Style.VINE_CAP then return vine:Hide() end
	local gap = Style.SUMMARY.vineGap
	vine:SetPoint("LEFT", title, "RIGHT", gap, 0)
	if trailing then vine:SetPoint("RIGHT", trailing, "LEFT", -gap, 0)
	else vine:SetPoint("RIGHT", edge, "RIGHT", 0, 0) end
	vine:Show()
end

function Style.Summary(owner)
	local G = Style.SUMMARY
	local summary = { items = {}, bars = {}, rules = {}, vRules = {}, box = Style.StatWell(owner) }
	summary.box:Hide()
	local probes = {}
	for _, face in ipairs({ "title", "row", "caption", "caps" }) do
		local fs = owner:CreateFontString(nil, "OVERLAY", Style.FONT[face])
		fs:SetAlpha(0)
		fs:SetPoint("TOPLEFT")
		probes[face] = fs
	end
	local function measure(face, text, w)
		if (text or "") == "" then return 0 end
		local fs = probes[face]
		fs:SetWordWrap(w > 0)
		fs:SetMaxLines(w > 0 and 0 or 1)
		fs:SetWidth(w)
		fs:SetText(text)
		local out = math.ceil(w > 0 and fs:GetStringHeight() or fs:GetStringWidth())
		fs:SetText("")
		return out
	end
	local function ensureHead()
		if summary.head then return summary.head end
		local h = WC.ChildFrame("Frame", owner, true)
		h:SetHeight(G.headH)
		h.band = Style.HeaderBand(h)
		h.text = h:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
		h.text:SetTextColor(unpack(Style.HEAD))
		h.text:SetJustifyH("LEFT")
		h.text:SetWordWrap(false)
		h.right = h:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		h.right:SetJustifyH("RIGHT")
		h.right:SetWordWrap(false)
		h.vine = WC.ChildFrame("Frame", h, true)
		h.vine:SetHeight(16)
		Style.VineLine(h.vine, "Thin", false, true, true)
		h:Hide()
		summary.head = h
		return h
	end
	local function textH(face, text, sample, w)
		return math.max(Style.SIZE[face], measure(face, text, w), measure(face, sample, w))
	end
	local function sizeLeadBlock(it, colW)
		local lh = it.hasLabel and math.max(Style.SIZE.caption, measure(it.hasValue and "caption" or it.vFace, it.label, colW)) or 0
		local vh = it.hasValue and textH(it.vFace, it.value, it.sample, colW) or 0
		local sh = it.hasSub and textH("caption", it.sub, it.subSample, colW) or 0
		local h = (it.hasLabel and it.hasValue and (lh + G.labelGap + vh) or (it.hasValue and vh or lh))
			+ (it.hasSub and (G.subGap + sh) or 0)
		return { item = it, w = colW, lh = lh, vh = vh, sh = sh, h = h }
	end
	local function layKVGroup(list, availW)
		local labelW, valW, unpairedW = 0, 0, 0
		for _, it in ipairs(list) do
			if it.hasLabel and it.hasValue then
				labelW = math.max(labelW, it.lw)
				valW = math.max(valW, math.max(it.vw, it.sw))
			else
				unpairedW = math.max(unpairedW, it.lw, it.vw, it.sw)
			end
		end
		local sharedInline = labelW > 0 and (labelW + G.pairGap + valW <= availW)
		local rows = {}
		for _, it in ipairs(list) do
			local pair = it.hasLabel and it.hasValue
			local inline = pair and (sharedInline or it.lw + G.pairGap + it.vw <= availW)
			local colLabelW = sharedInline and labelW or it.lw
			local valColW = inline and math.max(1, availW - colLabelW - G.pairGap) or availW
			local lh, vh, sh = 0, 0, 0
			if inline then
				lh = Style.SIZE.caption
				vh = Style.SIZE[it.vFace]
			else
				if it.hasLabel then lh = math.max(Style.SIZE.caption, measure(pair and "caption" or it.vFace, it.label, availW)) end
				if it.hasValue then vh = textH(it.vFace, it.value, it.sample, availW) end
			end
			if it.hasSub then sh = textH("caption", it.sub, it.subSample, inline and valColW or availW) end
			local baseH = inline and math.max(lh, vh) or (pair and (lh + G.labelGap + vh) or (it.hasValue and vh or lh))
			local h = baseH + (it.hasSub and (G.tightGap + sh) or 0)
			rows[#rows + 1] = {
				item = it, inline = inline, colLabelW = colLabelW, valColW = valColW,
				lh = lh, vh = vh, sh = sh, baseH = baseH, h = h,
			}
		end
		local natW = math.max(labelW > 0 and (labelW + G.pairGap + valW) or 0, unpairedW)
		return {
			rows = rows, labelW = labelW, valW = valW,
			w = math.min(availW, natW), natW = natW,
		}
	end
	local function rowsHeight(rows, gap)
		local h = 0
		for i, r in ipairs(rows) do h = h + r.h + (i > 1 and gap or 0) end
		return h
	end
	local function buildStrip(metricItems, detItems, innerW)
		local groups = {}
		local hasLead, hasLabel, hasSub = false, false, false
		for _, it in ipairs(metricItems) do
			if it.role == "lead" then hasLead = true end
			if it.hasLabel then hasLabel = true end
			if it.hasSub then hasSub = true end
			groups[#groups + 1] = { kind = "metric", item = it, w = it.need }
		end
		local detGroup
		if detItems and #detItems > 0 then
			detGroup = layKVGroup(detItems, innerW)
			detGroup.h = rowsHeight(detGroup.rows, G.lineGap)
			groups[#groups + 1] = { kind = "detail", group = detGroup, w = detGroup.natW }
		end
		if #groups < 2 then return nil end
		local sumW = 0
		for _, g in ipairs(groups) do sumW = sumW + g.w end
		if sumW + (#groups - 1) * G.minGroupGap > innerW then return nil end
		local labelH = hasLabel and Style.SIZE.caption or 0
		local valH = hasLead and Style.SIZE.title or Style.SIZE.row
		local subH = hasSub and Style.SIZE.caption or 0
		local metricH = #metricItems > 0 and ((labelH > 0 and (labelH + G.labelGap) or 0) + valH + (subH > 0 and (G.subGap + subH) or 0)) or 0
		local detH = detGroup and detGroup.h or 0
		return {
			kind = "strip", groups = groups,
			hasLead = hasLead, labelH = labelH, valH = valH, subH = subH,
			h = math.max(metricH, detH),
		}
	end
	local function plan(facts, w, maxH)
		if not facts or #facts == 0 or w < 1 or (maxH and maxH <= 0) then return nil end
		local innerW = math.max(1, w - 2 * G.padX)
		local heading = type(facts.heading) == "string" and facts.heading ~= "" and facts.heading:upper() or nil
		local headingRight = heading and type(facts.headingRight) == "string" and facts.headingRight ~= "" and facts.headingRight or nil
		local bars, leads, secs, details = {}, {}, {}, {}
		for _, r in ipairs(facts) do
			local label, value, sub = r[1] or "", r[2] or "", r.sub or ""
			local share = type(r[3]) == "number" and r[3] or (type(r.share) == "number" and r.share or nil)
			local role = share and "bar" or r.role or "secondary"
			local hasLabel, hasValue, hasSub = label ~= "", value ~= "", sub ~= "" or r.hasSubSlot
			if hasLabel or hasValue or hasSub then
				local vFace = role == "lead" and "title" or (role == "detail" and "caption" or "row")
				local lw = hasLabel and measure((hasValue or role == "detail") and "caption" or vFace, label, 0) or 0
				local vw = math.max(measure(vFace, value, 0), measure(vFace, r.sample, 0))
				local sw = math.max(measure("caption", sub, 0), measure("caption", r.subSample, 0))
				local entry = {
					label = label, value = value, sub = sub, sample = r.sample, subSample = r.subSample,
					hasLabel = hasLabel, hasValue = hasValue, hasSub = hasSub,
					role = role, vFace = vFace, share = share, tone = r.tone, dim = r.dim,
					lw = lw, vw = vw, sw = sw, need = math.max(lw, vw, sw),
				}
				if role == "bar" then bars[#bars + 1] = entry
				elseif role == "lead" then leads[#leads + 1] = entry
				elseif role == "detail" then details[#details + 1] = entry
				else secs[#secs + 1] = entry end
			end
		end
		if #bars == 0 and #leads == 0 and #secs == 0 and #details == 0 then return nil end
		local barPlans = {}
		for _, b in ipairs(bars) do
			local below, lh, vh = 0, Style.SIZE.caption, Style.SIZE.row
			if b.hasLabel and b.hasValue and b.lw + G.pairGap + b.vw + 1 > innerW then
				lh = math.max(Style.SIZE.caption, measure("caption", b.label, innerW))
				vh = textH("row", b.value, b.sample, innerW)
				below = lh + G.labelGap
			end
			local headH = below > 0 and (below + vh) or math.max(Style.SIZE.row, b.hasLabel and measure("caption", b.label, innerW) or 0)
			barPlans[#barPlans + 1] = { item = b, below = below, headH = headH, h = headH + G.barGap + G.barH }
		end
		local showHeading = heading ~= nil
		local function buildBands()
			local bands, stripBand = {}, nil
			if #barPlans > 0 then bands[#bands + 1] = { kind = "bars", rows = barPlans, h = rowsHeight(barPlans, G.rowGap) } end
			-- Bar-led layouts with no lead (e.g. Home) stack right-aligned KV rows under the full-width bar.
			local barLed = #barPlans > 0 and #leads == 0
			local metrics = {}
			for _, l in ipairs(leads) do metrics[#metrics + 1] = l end
			for _, s in ipairs(secs) do metrics[#metrics + 1] = s end
			local detUsedInStrip = false
			if not barLed then
				-- Tier 1: all metric groups + detail group on one horizontal content-sized strip
				stripBand = buildStrip(metrics, details, innerW)
				if stripBand then
					detUsedInStrip = #details > 0
				elseif #metrics >= 2 and #details > 0 then
					-- Tier 2: metric groups side-by-side in the strip, details below a horizontal hairline
					stripBand = buildStrip(metrics, nil, innerW)
				end
			end
			if stripBand then
				bands[#bands + 1] = stripBand
				if #details > 0 and not detUsedInStrip then
					local dg = layKVGroup(details, innerW)
					dg.h = rowsHeight(dg.rows, G.lineGap)
					bands[#bands + 1] = { kind = "detail", group = dg, h = dg.h }
				end
			else
				if #leads > 0 then
					local leadBlocks = {}
					for _, l in ipairs(leads) do leadBlocks[#leadBlocks + 1] = sizeLeadBlock(l, innerW) end
					bands[#bands + 1] = { kind = "lead", rows = leadBlocks, h = rowsHeight(leadBlocks, G.rowGap) }
				end
				if #secs > 0 then
					local sg = layKVGroup(secs, innerW)
					sg.h = rowsHeight(sg.rows, G.rowGap)
					bands[#bands + 1] = { kind = "secondary", group = sg, h = sg.h }
				end
				if #details > 0 then
					local dg = layKVGroup(details, innerW)
					dg.h = rowsHeight(dg.rows, G.lineGap)
					bands[#bands + 1] = { kind = "detail", group = dg, h = dg.h }
				end
			end
			local boxH, headH = 0, 0
			if #bands > 0 then
				boxH = 2 * G.padY
				for i, b in ipairs(bands) do boxH = boxH + b.h + (i > 1 and 2 * G.bandGap or 0) end
				headH = showHeading and G.headH or 0
			end
			return bands, stripBand, headH, boxH, headH + boxH
		end
		local bands, stripBand, headH, boxH, totalH = buildBands()
		local cue, cueH = nil, 0
		local eps = 1e-3
		if maxH and totalH > maxH + eps then
			local needCue = facts.more ~= nil
			local cH = needCue and (2 * G.bandGap + Style.SIZE.caption) or 0
			local trimmed = false
			-- Shed lowest-importance entries first: detail rows, then secondary rows, then heading, then lead/bars
			local function budget() return maxH + eps - (trimmed and cH or 0) end
			local function trimList(list)
				while #list > 0 and totalH > budget() do
					table.remove(list)
					trimmed = true
					bands, stripBand, headH, boxH, totalH = buildBands()
				end
			end
			trimList(details)
			trimList(secs)
			if totalH > budget() and showHeading then
				showHeading = false
				bands, stripBand, headH, boxH, totalH = buildBands()
			end
			trimList(leads)
			trimList(barPlans)
			if trimmed and needCue and totalH > 0 and totalH + cH <= maxH + eps then
				cue, cueH = facts.more, cH
				boxH = boxH + cH
				totalH = totalH + cH
			elseif totalH > maxH + eps then
				return nil
			end
			if totalH <= 0 then return nil end
		end
		local groupWidths = {}
		if stripBand then
			for i, g in ipairs(stripBand.groups) do groupWidths[i] = g.w end
		end
		return {
			bands = bands, beside = stripBand ~= nil, innerW = innerW,
			groupGap = stripBand and G.minGroupGap or 0, groupWidths = groupWidths,
			heading = showHeading and heading or nil, headingRight = showHeading and headingRight or nil,
			headH = headH, boxH = boxH, cue = cue, cueH = cueH, totalH = totalH,
			nBars = #barPlans, nLeads = #leads, nSecs = #secs, nDetails = #details,
		}
	end
	function summary:EachText(visit)
		if self.head and self.head:IsShown() then
			visit(self.head.text)
			visit(self.head.right)
		end
		for _, f in ipairs(self.items) do
			visit(f.label)
			visit(f.value)
			visit(f.sub)
		end
	end
	function summary:Trim(text, bars, rules, vertical)
		for i = text + 1, self.items.used or 0 do
			local f = self.items[i]
			f.label:Hide(); f.value:Hide(); f.sub:Hide()
		end
		self.items.used = text
		Style.HideUnused(self.bars, bars)
		Style.HideUnused(self.rules, rules)
		Style.HideUnused(self.vRules, vertical)
	end
	function summary:Hide()
		self.box:Hide()
		if self.head then self.head:Hide() end
		self:Trim(0, 0, 0, 0)
		for _, fs in pairs(probes) do fs:SetText("") end
		self.layout = nil
	end
	function summary:Plan(facts, w, maxH) return plan(facts, w, maxH) end
	function summary:Set(facts, x, top, w, maxH)
		return self:Paint(plan(facts, w, maxH), x, top, w)
	end
	function summary:Paint(p, x, top, w)
		if not p then
			self:Hide()
			return top
		end
		if p.heading then
			local h = ensureHead()
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", owner, "TOPLEFT", x, top)
			h:SetSize(w, G.headH)
			local rightW = p.headingRight and measure("caption", p.headingRight, 0) or 0
			local maxTextW = math.max(1, w - 2 * G.headX - (rightW > 0 and (rightW + G.vineGap) or 0))
			local textW = math.min(maxTextW, measure("caps", p.heading, 0))
			h.text:ClearAllPoints()
			h.text:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", G.headX, G.headGap)
			h.text:SetWidth(textW)
			h.text:SetText(p.heading)
			h.right:ClearAllPoints()
			h.right:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", -G.headX, G.headGap)
			h.right:SetText(p.headingRight or "")
			h.right:SetShown(p.headingRight ~= nil)
			local vineRoom = w - G.headX - textW - G.vineGap - (rightW > 0 and (G.headX + rightW + G.vineGap) or 0)
			Style.LayHeadingVine(h.vine, h.text, p.headingRight and h.right, h, vineRoom)
			h:Show()
		elseif self.head then
			self.head:Hide()
		end
		local boxTop = top - p.headH
		self.box:Set(x, boxTop, w, p.boxH)
		local x0 = x + G.padX
		local usedT, usedB, usedR, usedV = 0, 0, 0, 0
		local function nextSlot()
			usedT = usedT + 1
			local f = self.items[usedT]
			if not f then
				f = {
					label = owner:CreateFontString(nil, "OVERLAY", Style.FONT.caption),
					value = owner:CreateFontString(nil, "OVERLAY", Style.FONT.row),
					sub = owner:CreateFontString(nil, "OVERLAY", Style.FONT.caption),
				}
				self.items[usedT] = f
			end
			return f
		end
		local function setFS(fs, face, text, colour, px, py, pw, just, wrap)
			fs:SetFontObject(Style.FONT[face])
			fs:SetJustifyH(just or "LEFT")
			fs:SetWordWrap(wrap and true or false)
			fs:SetMaxLines(wrap and 0 or 1)
			fs:SetWidth(pw)
			fs:SetText(text)
			fs:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1)
			fs:ClearAllPoints()
			fs:SetPoint(just == "RIGHT" and "TOPRIGHT" or "TOPLEFT", owner, "TOPLEFT", px, py)
			fs:Show()
		end
		local function valueColor(it, fallback)
			if it.tone and Style.TONE[it.tone] then return Style.TONE[it.tone] end
			if it.dim then return Style.CAPTION end
			return fallback
		end
		local function putRule(ry)
			usedR = usedR + 1
			local r = self.rules[usedR] or Style.Hairline(owner, "ARTWORK")
			self.rules[usedR] = r
			r:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], G.ruleAlpha)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", owner, "TOPLEFT", x0, ry)
			r:SetWidth(p.innerW)
			r:Fit()
			r:Show()
		end
		local function putVRule(vx, vy, vh)
			usedV = usedV + 1
			local r = self.vRules[usedV]
			if not r then
				r = Style.Unsnapped(owner:CreateTexture(nil, "ARTWORK"))
				r:SetColorTexture(1, 1, 1, 1)
				self.vRules[usedV] = r
			end
			r:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3], G.ruleAlpha)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", owner, "TOPLEFT", vx, vy)
			r:SetSize(Style.Snap(owner, Style.HAIR), vh)
			r:Show()
		end
		local function drawLead(cell, px, py)
			local it, f = cell.item, nextSlot()
			f.role = it.role
			local cy = py
			if it.hasLabel and it.hasValue then
				setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL, px, cy, cell.w, "LEFT", true)
				cy = cy - cell.lh - G.labelGap
				setFS(f.value, it.vFace, it.value, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				cy = cy - cell.vh
			elseif it.hasLabel then
				setFS(f.label, it.vFace, it.label, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				f.value:Hide()
				cy = cy - cell.lh
			else
				setFS(f.label, it.vFace, it.value, valueColor(it, Style.PARCHMENT), px, cy, cell.w, "LEFT", true)
				f.value:Hide()
				cy = cy - cell.vh
			end
			if it.sub ~= "" then
				setFS(f.sub, "caption", it.sub, Style.CAPTION, px, cy - G.subGap, cell.w, "LEFT", true)
			else
				f.sub:Hide()
			end
		end
		local function drawKVGroup(group, gap, rx, ry, rw)
			local cy = ry
			for rIdx, row in ipairs(group.rows) do
				if rIdx > 1 then cy = cy - gap end
				local it, f = row.item, nextSlot()
				f.role = it.role
				local fallback = it.role == "detail" and Style.CAPTION or Style.PARCHMENT
				local drop = it.vFace == "row" and G.topDrop or 0
				if row.inline then
					setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
						rx, cy - drop, math.min(rw, it.lw), "LEFT", false)
					local vx = rx + row.colLabelW + G.pairGap
					setFS(f.value, it.vFace, it.value, valueColor(it, fallback),
						vx, cy, math.min(row.valColW, it.vw), "LEFT", false)
					if it.sub ~= "" then
						local subFits = it.sw <= row.valColW
						setFS(f.sub, "caption", it.sub, Style.CAPTION,
							vx, cy - row.baseH - G.tightGap,
							subFits and it.sw or row.valColW, "LEFT", not subFits)
					else
						f.sub:Hide()
					end
				else
					local wy = cy
					if it.hasLabel and it.hasValue then
						setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL, rx, wy, rw, "LEFT", true)
						wy = wy - row.lh - G.labelGap
						setFS(f.value, it.vFace, it.value, valueColor(it, fallback), rx, wy, rw, "LEFT", true)
						wy = wy - row.vh
					else
						local text = it.hasLabel and it.label or it.value
						setFS(f.label, it.vFace, text, valueColor(it, fallback), rx, wy, rw, "LEFT", true)
						f.value:Hide()
						wy = wy - row.baseH
					end
					if it.sub ~= "" then
						setFS(f.sub, "caption", it.sub, Style.CAPTION, rx, wy - G.tightGap, rw, "LEFT", true)
					else
						f.sub:Hide()
					end
				end
				cy = cy - row.h
			end
			return cy
		end
		local y = boxTop - G.padY
		for bIdx, band in ipairs(p.bands) do
			if bIdx > 1 then
				putRule(y - G.bandGap)
				y = y - 2 * G.bandGap
			end
			if band.kind == "bars" then
				for rIdx, bp in ipairs(band.rows) do
					if rIdx > 1 then y = y - G.rowGap end
					local it, f = bp.item, nextSlot()
					f.role = it.role
					local inline = it.hasLabel and it.hasValue and bp.below == 0
					local drop = inline and G.topDrop or 0
					if it.hasLabel then
						setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
							x0, y - drop, inline and math.min(p.innerW, it.lw) or p.innerW, "LEFT", not inline)
					else
						f.label:Hide()
					end
					if it.hasValue then
						setFS(f.value, "row", it.value, valueColor(it, Style.PARCHMENT),
							inline and (x0 + p.innerW) or x0, inline and y or (y - bp.below),
							inline and math.min(p.innerW, it.vw) or p.innerW, inline and "RIGHT" or "LEFT", not inline)
					else
						f.value:Hide()
					end
					f.sub:Hide()
					usedB = usedB + 1
					local bar = self.bars[usedB] or Style.Progress(owner)
					self.bars[usedB] = bar
					bar:SetHeight(G.barH)
					bar:ClearAllPoints()
					bar:SetPoint("TOPLEFT", owner, "TOPLEFT", x0, y - bp.headH - G.barGap)
					bar:SetWidth(p.innerW)
					bar:Set(it.share * 100, 100, "")
					bar:Show()
					y = y - bp.h
				end
			elseif band.kind == "strip" then
				local gx = x0
				local valY = y - (band.labelH > 0 and (band.labelH + G.labelGap) or 0)
				local subY = valY - band.valH - G.subGap
				for gIdx, g in ipairs(band.groups) do
					if gIdx > 1 then
						putVRule(gx + G.padX, y, band.h)
						gx = gx + G.minGroupGap
					end
					if g.kind == "metric" then
						local it, f = g.item, nextSlot()
						f.role = it.role
						local vDrop = (band.hasLead and it.vFace == "row") and G.leadDrop or 0
						if it.hasLabel and it.hasValue then
							setFS(f.label, "caption", it.label, it.dim and Style.CAPTION or Style.LABEL,
								gx, y, it.lw, "LEFT", false)
							setFS(f.value, it.vFace, it.value, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.vw, "LEFT", false)
						elseif it.hasLabel then
							setFS(f.label, it.vFace, it.label, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.lw, "LEFT", false)
							f.value:Hide()
						else
							setFS(f.label, it.vFace, it.value, valueColor(it, Style.PARCHMENT),
								gx, valY - vDrop, it.vw, "LEFT", false)
							f.value:Hide()
						end
						if it.sub ~= "" then
							setFS(f.sub, "caption", it.sub, Style.CAPTION, gx, subY, it.sw, "LEFT", false)
						else
							f.sub:Hide()
						end
					else
						drawKVGroup(g.group, G.lineGap, gx, y, g.w)
					end
					gx = gx + g.w
				end
				y = y - band.h
			elseif band.kind == "lead" then
				for rIdx, cell in ipairs(band.rows) do
					if rIdx > 1 then y = y - G.rowGap end
					drawLead(cell, x0, y)
					y = y - cell.h
				end
			elseif band.kind == "secondary" then
				y = drawKVGroup(band.group, G.rowGap, x0, y, p.innerW)
			elseif band.kind == "detail" then
				y = drawKVGroup(band.group, G.lineGap, x0, y, p.innerW)
			end
		end
		if p.cue then
			putRule(y - G.bandGap)
			y = y - 2 * G.bandGap
			local f = nextSlot()
			f.role = "cue"
			setFS(f.label, "caption", p.cue, Style.CAPTION, x0, y, p.innerW, "LEFT", false)
			f.value:Hide()
			f.sub:Hide()
		end
		self:Trim(usedT, usedB, usedR, usedV)
		self.layout = {
			beside = p.beside,
			width = w,
			innerW = p.innerW,
			groupGap = p.groupGap,
			groupWidths = p.groupWidths,
			groups = #p.groupWidths,
			height = p.totalH,
			headH = p.headH,
			boxH = p.boxH,
			hasHeading = p.heading ~= nil,
			bars = p.nBars,
			leads = p.nLeads,
			secondary = p.nSecs,
			details = p.nDetails,
			bands = #p.bands,
			rules = usedR,
			vRules = usedV,
			hasVRule = usedV > 0,
		}
		return top - p.totalH
	end
	return summary
end
