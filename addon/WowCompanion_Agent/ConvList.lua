-- A fixed pool of buttons pages through the roster. Reserve the same mark
-- space for every timer, unread flag and pin so live updates never move tabs.
local S = WC.Style
local CHORD = 16
local GAP, MARK, NAV = 10, 48, 24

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
	local pool, open, first, indicators = {}, current or "", 1
	local function button(face)
		local b = CreateFrame("Button", nil, well)
		b.name = b:CreateFontString(nil, "OVERLAY", face)
		b.name:SetPoint("LEFT", 0, S.HeadLine(S.SIZE.row))
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		WC.MarkIgnored(b)
		return b
	end
	local function place(b, x, width)
		b:ClearAllPoints()
		b:SetPoint("LEFT", well, "LEFT", x, 0)
		b:SetSize(width, well:GetHeight())
	end
	local title = button(S.FONT.title)
	title.name:ClearAllPoints()
	title.name:SetPoint("LEFT", 0, S.HeadLine())
	title:RegisterForClicks("RightButtonUp")
	title:SetScript("OnClick", function() WC.Window.Menu() end)
	frame.convTitle = title

	local function action(label, fn)
		local b = button(S.FONT.row)
		b.name:SetText(label)
		b.name:SetTextColor(unpack(S.GOLD))
		b:SetScript("OnClick", fn)
		return b
	end
	local new = action("+ New", function() WC.Conversations.New() end)
	local prev = action("<", function() WC.Window.StepConversation(-1) end)
	local nextTab = action(">", function() WC.Window.StepConversation(1) end)
	frame.newConversation = new

	local function tint(b)
		b.name:SetTextColor(unpack(b.key == open and S.GOLD or WC.Mouse() and b.hover and S.NAME_HL or S.NAME))
	end
	for i = 1, 6 do
		local b = button(S.FONT.row)
		pool[i] = b
		b.mark = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		b.mark:SetPoint("RIGHT")
		b.mark:SetWordWrap(false)
		b:SetScript("OnEnter", function() b.hover = true tint(b) end)
		b:SetScript("OnLeave", function() b.hover = nil tint(b) end)
		function b.Paint(label, word)
			b.name:SetText(label)
			b.mark:SetText(word or b.chord)
			b.mark:SetAlpha((word or b.key == open) and 1 or 0.6)
			b.word = word
		end
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", function(_, mouse)
			WowCompanion_SetConversation(b.key)
			if mouse == "RightButton" then WC.Window.Menu() end
		end)
	end

	local function layout()
		local list = WC.Conversations.list
		local x = S.HEAD_PAD + (indicators and indicators:Draw() or 0)
		local right = well:GetWidth() - S.HEAD_END
		local add = new.name:GetStringWidth() + GAP
		local room = math.max(1, right - x - add)
		title.name:SetWidth(0)
		title.name:SetText(WC.Conversations.Label(open))
		local tw = math.min(title.name:GetStringWidth(), room / 3)
		title.name:SetWidth(tw)
		place(title, x, tw)
		x = x + tw + GAP
		place(new, x, add)
		x = x + add
		local count = math.min(#pool, #list, math.max(1, math.floor((right - x) / 116)))
		local paging = count < #list
		if paging then
			place(prev, x, NAV)
			place(nextTab, x + NAV, NAV)
			x = x + NAV * 2
			count = math.min(count, math.max(1, math.floor((right - x) / 116)))
		end
		prev:SetShown(paging)
		nextTab:SetShown(paging)
		local index = 1
		for i, slot in ipairs(list) do if slot == open then index = i break end end
		first = math.max(1, math.min(first, #list - count + 1, index))
		first = math.max(first, index - count + 1)
		local width = math.min(172, math.max(1, (right - x + GAP) / count - GAP))
		frame.convButtons = {}
		for i, b in ipairs(pool) do
			b:SetShown(i <= count)
			if i <= count then
				local key = list[first + i - 1]
				local word = WC.Companion.tabMark and WC.Companion.tabMark(key)
				b.key, b.chord = key, WC.Mouse() and "" or chordText(key)
				frame.convButtons[key] = b
				place(b, right - width - (count - i) * (width + GAP), width)
				local mark = math.min(MARK, width / 2)
				b.name:SetWidth(width - mark)
				b.mark:SetWidth(mark)
				tint(b)
				b.Paint(WC.Conversations.Label(key), word)
			end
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
