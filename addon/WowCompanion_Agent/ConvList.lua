-- The Chat tab's header: shared service indicators on the left, the active
-- conversation as the title, and the conversation rail right-aligned with each
-- tab sized to its measured name + reserved mark room so switching tabs or
-- ticking timers never moves tabs. When more tabs exist than fit, compact < >
-- arrows page cleanly at the rail's left edge. New conversations live in the
-- context menu (right-click / Triangle), never in the header.
local S = WC.Style
local PAD, END = S.HEAD_PAD, S.HEAD_END
local GAP, MARK_GAP, NAV = 20, 5, 18
local IDLE = 0.6
local CHORD = 16
local POOL = 12
local STATES = { "999s", "new", "|A:voicechat-icon-mic:16:16|a" }

local function chordText(slot)
	for key, target in pairs(WC.Conversations.pins or {}) do
		if slot == target then
			local glyphs = {}
			for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name, CHORD) end
			return table.concat(glyphs, " ")
		end
	end
	return ""
end

function WC.Companion.ConvList(frame, well, current)
	local pool, open, first, hovered = {}, current or "", 1, nil
	local states, labels = {}, {}
	local indicators
	frame.convButtons = {}

	local title = CreateFrame("Button", nil, well)
	title:SetPoint("LEFT", well, "LEFT", PAD, 0)
	title.name = S.Font(title, S.FONT.title)
	title.name:SetPoint("LEFT", 0, S.HeadLine())
	title.name:SetJustifyH("LEFT")
	title.name:SetWordWrap(false)
	title:RegisterForClicks("RightButtonUp")
	title:SetScript("OnClick", function() WC.Window.Menu() end)
	WC.MarkIgnored(title)
	frame.convTitle = title

	local function navArrow(label, delta)
		local b = CreateFrame("Button", nil, well)
		b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
		b.name:SetPoint("CENTER", 0, S.HeadLine(S.SIZE.row))
		b.name:SetText(label)
		b.name:SetTextColor(unpack(S.NAME))
		b:SetScript("OnEnter", function() if WC.Mouse() then b.name:SetTextColor(unpack(S.GOLD)) end end)
		b:SetScript("OnLeave", function() b.name:SetTextColor(unpack(S.NAME)) end)
		b:SetScript("OnClick", function() WC.Window.StepConversation(delta) end)
		WC.MarkIgnored(b)
		b:Hide()
		return b
	end
	local prev = navArrow("<", -1)
	local nextTab = navArrow(">", 1)

	local probeMark = well:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	probeMark:Hide()
	local function markWidth(said)
		if not said or said == "" then return 0 end
		probeMark:SetText(said)
		return probeMark:GetStringWidth()
	end

	local probeName = well:CreateFontString(nil, "OVERLAY", S.FONT.row)
	probeName:Hide()
	local function nameWidth(said)
		probeName:SetText(said or "")
		return probeName:GetStringWidth()
	end

	local probeTitle = well:CreateFontString(nil, "OVERLAY", S.FONT.title)
	probeTitle:Hide()
	local function titleWidth(said)
		probeTitle:SetText(said or "")
		return probeTitle:GetStringWidth()
	end

	local layout
	local function tint(b)
		b.name:SetTextColor(unpack(b.key == open and S.GOLD or WC.Mouse() and hovered == b.key and S.NAME_HL or S.NAME))
	end
	local function markOf(b, chords)
		local w = states[b.key] or ""
		if w ~= "" then return w, 1, true end
		if WC.Mouse() or not chords then return "", 1, false end
		return b.chord or "", b.key == open and 1 or IDLE, false
	end

	for i = 1, POOL do
		local b = CreateFrame("Button", nil, well)
		b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
		b.name:SetPoint("LEFT", 0, S.HeadLine(S.SIZE.row))
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		b.mark = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		b.mark:SetWordWrap(false)
		b:SetScript("OnEnter", function() hovered = b.key; tint(b) end)
		b:SetScript("OnLeave", function() if hovered == b.key then hovered = nil end; tint(b) end)
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", function(_, mouse)
			if b.key ~= nil then
				WowCompanion_SetConversation(b.key)
				if mouse == "RightButton" then WC.Window.Menu() end
			end
		end)
		function b.Paint(label, word)
			word = word or ""
			local key = b.key
			if key == nil then return end
			local oldLabel, oldWord = labels[key], states[key] or ""
			if b.painted and label == oldLabel and word == oldWord then return end
			local structureChanged = (label ~= oldLabel) or ((word == "") ~= (oldWord == ""))
			b.painted, labels[key], states[key] = true, label, word
			if structureChanged then
				layout()
			else
				local text, alpha, isWord = markOf(b, b.chords)
				b.mark:ClearAllPoints()
				b.mark:SetPoint("LEFT", b.name, "RIGHT", MARK_GAP, isWord and -S.Baseline(S.SIZE.row, S.SIZE.caption) or 0)
				b.mark:SetText(text)
				b.mark:SetAlpha(alpha)
			end
		end
		WC.MarkIgnored(b)
		b:Hide()
		pool[i] = b
	end

	layout = function()
		local W = well:GetWidth() or 0
		if W <= 0 then return end
		local list = WC.Conversations.list or {}
		local n = #list
		local indRoom = indicators and indicators:Draw() or 0
		local startX = PAD + indRoom
		local right = W - END

		-- Reserve a stable title budget based on the widest active label so
		-- switching between short and long conversation names never shifts tabs.
		local maxTitleW = 0
		for _, key in ipairs(list) do
			local lbl = labels[key] or WC.Conversations.Label(key)
			labels[key] = lbl
			local tw = titleWidth(lbl)
			if tw > maxTitleW then maxTitleW = tw end
		end
		local titleCap = math.max(40, math.floor((right - startX) * 0.28))
		local reservedTitle = math.min(maxTitleW, titleCap)

		title:ClearAllPoints()
		title:SetPoint("LEFT", well, "LEFT", startX, 0)
		title:SetShown(open ~= nil and n > 0)
		if open ~= nil and n > 0 then
			local curLabel = labels[open] or WC.Conversations.Label(open)
			title.name:SetWidth(0)
			title.name:SetText(curLabel)
			local tw = math.min(title.name:GetStringWidth(), titleCap)
			if tw < title.name:GetStringWidth() then title.name:SetWidth(tw) end
			title:SetSize(tw, well:GetHeight())
		end
		local taken = startX + reservedTitle + GAP
		local avail = math.max(1, right - taken)

		local stateRoom = 0
		for _, said in ipairs(STATES) do stateRoom = math.max(stateRoom, markWidth(said)) end

		-- Measure intrinsic width of every tab under a (chords, rooms) tier.
		local function measureAll(chords, rooms)
			local names, marks, chordsByKey, total = {}, {}, {}, -GAP
			for _, key in ipairs(list) do
				local nw = nameWidth(labels[key])
				local w = states[key] or (WC.Companion.tabMark and WC.Companion.tabMark(key)) or ""
				states[key] = w
				local ct = (chords and not WC.Mouse()) and chordText(key) or ""
				chordsByKey[key] = ct
				local room = math.max((rooms or w ~= "") and stateRoom or 0, markWidth(ct))
				local mw = room > 0 and (MARK_GAP + room) or 0
				names[key], marks[key] = nw, mw
				total = total + nw + mw + GAP
			end
			return names, marks, chordsByKey, total
		end

		local useChords, useRooms = true, true
		local names, marks, chordsByKey, total = measureAll(true, true)
		if total > avail then
			useChords, useRooms = false, true
			names, marks, chordsByKey, total = measureAll(false, true)
		end
		if total > avail then
			useChords, useRooms = false, false
			names, marks, chordsByKey, total = measureAll(false, false)
		end

		local index = 1
		for i, key in ipairs(list) do if key == open then index = i break end end

		-- Fit all tabs at exact intrinsic width whenever possible; only page when
		-- genuine overflow exceeds available room or the fixed button pool.
		local paging = (n > POOL) or (total > avail)
		local firstIdx, lastIdx = 1, n
		if paging then
			local pageAvail = math.max(40, avail - NAV * 2 - 8)
			local function spanWidth(a, b)
				local sum = -GAP
				for i = a, b do
					local k = list[i]
					sum = sum + names[k] + marks[k] + GAP
				end
				return sum
			end
			-- Keep current page start stable when open is still inside it.
			first = math.max(1, math.min(first, n))
			if index < first then first = index end
			local function fitFrom(start)
				local stop = start
				while stop < n and (stop - start + 1) < POOL and spanWidth(start, stop + 1) <= pageAvail do
					stop = stop + 1
				end
				return stop
			end
			local stop = fitFrom(first)
			while index > stop and first < index do
				first = first + 1
				stop = fitFrom(first)
			end
			-- Pull first back if room opened up on the left while keeping open visible.
			while first > 1 and (stop - (first - 1) + 1) <= POOL and spanWidth(first - 1, stop) <= pageAvail do
				first = first - 1
			end
			firstIdx, lastIdx = first, stop
		else
			first = 1
		end

		local shown = math.max(0, lastIdx - firstIdx + 1)
		local sliceTotal = -GAP
		for i = firstIdx, lastIdx do
			local k = list[i]
			sliceTotal = sliceTotal + names[k] + marks[k] + GAP
		end
		local maxRoom = paging and math.max(40, avail - NAV * 2 - 8) or avail
		local over = math.max(0, sliceTotal - maxRoom)
		local cut = (shown > 0 and over > 0) and (over / shown) or 0

		frame.convButtons = {}
		local x = right
		for i = shown, 1, -1 do
			local key = list[firstIdx + i - 1]
			local b = pool[i]
			b.key, b.chord, b.chords, b.painted = key, chordsByKey[key], useChords, true
			frame.convButtons[key] = b
			local nw = math.max(12, names[key] - cut)
			local w = nw + marks[key]
			x = x - w
			b:ClearAllPoints()
			b:SetPoint("LEFT", well, "LEFT", x, 0)
			b:SetSize(w, well:GetHeight())
			b.name:SetWidth(cut > 0 and nw or 0)
			b.name:SetText(labels[key])
			tint(b)
			local text, alpha, isWord = markOf(b, useChords)
			b.mark:ClearAllPoints()
			b.mark:SetPoint("LEFT", b.name, "RIGHT", MARK_GAP, isWord and -S.Baseline(S.SIZE.row, S.SIZE.caption) or 0)
			b.mark:SetText(text)
			b.mark:SetAlpha(alpha)
			b:Show()
			x = x - GAP
		end
		for i = shown + 1, POOL do
			pool[i].key = nil
			pool[i]:Hide()
		end

		prev:SetShown(paging)
		nextTab:SetShown(paging)
		if paging then
			local leftOfRail = math.max(taken, x + GAP - 8 - NAV * 2)
			prev:ClearAllPoints()
			prev:SetPoint("LEFT", well, "LEFT", leftOfRail, 0)
			prev:SetSize(NAV, well:GetHeight())
			nextTab:ClearAllPoints()
			nextTab:SetPoint("LEFT", well, "LEFT", leftOfRail + NAV, 0)
			nextTab:SetSize(NAV, well:GetHeight())
		end
	end

	function frame.showConversation(slot)
		open = slot
		layout()
	end

	indicators = S.HeadIndicators(well, layout)
	frame.headIndicators = indicators
	well:HookScript("OnSizeChanged", layout)
	well:EnableMouseWheel(true)
	well:SetScript("OnMouseWheel", function(_, delta) WC.Window.StepConversation(delta > 0 and -1 or 1) end)
	WC.Module("ConvList"):On("INPUT_MODE", layout)
	layout()
end
