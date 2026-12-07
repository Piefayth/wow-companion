-- The Chat tab's header, in the window's header band as every page's is: the shared service
-- indicators stand at the band's left, then the conversation in view as the band's title (a tool
-- page's place), and the others stand at the band's right (a tool page's state), each its name
-- and, after it, its chord in the game's own glyphs or its state ("12s", "new", the mic). The pad's
-- d-pad left and right change conversation
-- (WindowKeys.lua; the legend says so); each is a button for the mouse, a right click opening
-- its menu. With the keyboard and mouse the chords are not drawn and a name under the mouse lights.
-- Nothing moves when the view changes: every conversation keeps its own place at the right, the
-- one in view lit there, and the title's words change. Nor when a state comes, ticks or goes: a
-- conversation's place is as wide as its name and the widest thing that may stand after it (its
-- chord, a state's "999s" or "new", the mic), measured from the faces, never what it shows now
-- (a ticking "35s" moved every name after it each second: the player, 2026-12-05;
-- tools/test_window_frames.py holds it).
local S = WC.Style
local PAD, END = S.HEAD_PAD, S.HEAD_END
local GAP, MARK_GAP = 20, 5 -- between two conversations; a name and its chord or state
local IDLE = 0.6 -- a resting conversation's chord, sunk
local CHORD = 16 -- a chord's glyph's box, asked
-- what may stand after a name besides its chord: the widest of these keeps its room
local STATES = { "999s", "new", "|A:voicechat-icon-mic:16:16|a" }

-- Main's is the talk button alone, which every conversation's chord is held with: not drawn
local function chordText(key)
	if key == "" then return "" end
	local glyphs = {}
	-- asked small enough to stand clear inside the band (a glyph in text is drawn by its face's size)
	for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name, CHORD) end
	return table.concat(glyphs, " ")
end

-- frame: the window; well: the Chat tab's strip in the header band
function WC.Companion.ConvList(frame, well)
	frame.convButtons = {}
	local keys = WC.Conversations.list
	local buttons, open, hovered = {}, nil, nil
	-- the title: the conversation in view, where a tool page names its place (a right click
	-- its menu; Rename.lua's box stands on it)
	local title = CreateFrame("Button", nil, well)
	title:SetPoint("LEFT", well, "LEFT", PAD, 0)
	title.name = S.Font(title, S.FONT.title)
	title.name:SetPoint("LEFT", 0, S.HeadLine())
	title.name:SetWordWrap(false)
	title:RegisterForClicks("RightButtonUp")
	title:SetScript("OnClick", function() WC.Window.Menu() end)
	WC.MarkIgnored(title)
	frame.convTitle = title

	-- a conversation's mark: its state, else its chord (never with the mouse; nor in a band too
	-- narrow for them all, where the names come first)
	local function markOf(b, chords)
		if b.word ~= "" then return b.word, 1, true end
		if WC.Mouse() or not chords then return "", 1 end
		-- a glyph in text is drawn by its face's size: in the Small face a chord stands inside the
		-- band (in the Body face it stood over the band's edges; tools/test_tabs.py holds it)
		return chordText(b.key), b.key == open and 1 or IDLE
	end

	-- a mark's width in its face, whatever is shown now
	local probe = well:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	probe:Hide()
	local function width(said)
		probe:SetText(said)
		return probe:GetStringWidth()
	end

	local indicators
	local function layout()
		local W = well:GetWidth() or 0
		if W <= 0 then return end
		local indRoom = indicators and indicators:Draw() or 0
		local startX = PAD + indRoom
		-- the title after the shared service indicators: the one in view
		title:ClearAllPoints()
		title:SetPoint("LEFT", well, "LEFT", startX, 0)
		local taken = startX
		title:SetShown(open ~= nil)
		if open then
			title.name:SetText(buttons[open].label)
			title:SetSize(title.name:GetStringWidth(), well:GetHeight())
			taken = startX + title:GetWidth() + GAP
		end
		-- the words: their widths place everything; with the chords, or without them where the
		-- band has no room for all
		local rest, marks, total = {}, {}, 0
		local stateRoom = 0
		for _, said in ipairs(STATES) do stateRoom = math.max(stateRoom, width(said)) end
		local function words(chords, rooms)
			total = -GAP
			for _, key in ipairs(keys) do
				local b = buttons[key]
				b.name:SetTextColor(unpack(key == open and S.GOLD or WC.Mouse() and hovered == key and S.NAME_HL or S.NAME))
				b.name:SetWidth(0)
				b.name:SetText(b.label)
				local text, alpha, word = markOf(b, chords)
				-- a state's word on the name's baseline; a chord's glyph on the name's middle
				b.mark:ClearAllPoints()
				b.mark:SetPoint("LEFT", b.name, "RIGHT", MARK_GAP, word and -S.Baseline(S.SIZE.row, S.SIZE.caption) or 0)
				b.mark:SetText(text)
				b.mark:SetAlpha(alpha)
				-- its room after its name: for a chord or any state; in a band too narrow for
				-- that, for a state only where one stands (a place then moves as a state comes
				-- or goes, never as it ticks)
				local room = math.max((rooms or b.word ~= "") and stateRoom or 0, chords and not WC.Mouse() and width(chordText(key)) or 0)
				marks[key] = room > 0 and (MARK_GAP + room) or 0
				rest[key] = b.name:GetStringWidth()
				total = total + rest[key] + marks[key] + GAP
			end
		end
		words(true, true)
		if total > W - END - taken then words(false, true) end
		if total > W - END - taken then words(false, false) end
		-- every conversation's place at the right, in order; names still too long for the room
		-- between the title and the right end are cut alike
		local over = math.max(0, total - (W - END - taken))
		local cut = over / #keys
		local x = W - END
		for i = #keys, 1, -1 do
			local key = keys[i]
			local b = buttons[key]
			local nameW = math.max(12, rest[key] - cut)
			local w = nameW + marks[key]
			x = x - w
			if cut > 0 then b.name:SetWidth(nameW) end
			b:ClearAllPoints()
			b:SetPoint("LEFT", well, "LEFT", x, 0)
			b:SetSize(w, well:GetHeight())
			x = x - GAP
		end
	end
	indicators = S.HeadIndicators(well, layout)
	frame.headIndicators = indicators

	for _, key in ipairs(keys) do
		local b = CreateFrame("Button", nil, well)
		b.key, b.word, b.label = key, "", WC.Conversations.Label(key)
		b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
		-- on the title's baseline, its chord or state on its own
		b.name:SetPoint("LEFT", 0, S.HeadLine(S.SIZE.row))
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		b.mark = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		local function hover(on)
			if on then hovered = key elseif hovered == key then hovered = nil end
			layout()
		end
		b:SetScript("OnEnter", function() hover(true) end)
		b:SetScript("OnLeave", function() hover(false) end)
		-- Agent.lua: the name, and the state ("12s", "new", the mic)
		-- repainted only on a change: the board paints every conversation five times a second
		function b.Paint(label, word)
			word = word or ""
			if b.painted and label == b.label and word == b.word then return end
			b.painted, b.label, b.word = true, label, word
			layout()
		end
		-- the one in view is lit, and the title's (Agent.lua shows it with SetShown)
		local selected = {}
		function selected:SetShown(on)
			on = on and true or false
			if (open == key) == on then return end
			if on then open = key elseif open == key then open = nil end
			layout()
		end
		function selected:Show() self:SetShown(true) end
		b.selected = selected
		-- Main is the one in view after a reload, so its news is being read; the
		-- news is Agent.lua's to paint
		local kept = type(WowCompanionAgentDB) == "table" and WowCompanionAgentDB.unread
		if kept and key == "" then kept[""] = nil end
		-- a right click opens its menu (WC.Window.Menu), as triangle does on the one in view
		b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		b:SetScript("OnClick", function(_, button)
			WowCompanion_SetConversation(key)
			if button == "RightButton" then WC.Window.Menu() end
		end)
		WC.MarkIgnored(b)
		buttons[key] = b
		frame.convButtons[key] = b
	end
	well:HookScript("OnSizeChanged", layout)
	WC.Module("ConvList"):On("INPUT_MODE", layout)
	frame.convButtons[""].selected:Show()
end
