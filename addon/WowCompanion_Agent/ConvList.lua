-- The conversations: the Chat page's views row under the header band (the one page every tab
-- shares, player/research/companion-unity-concepts.md, A: the row the Compendium's kinds sit in),
-- one view each, its name and after it the chord that talks to it (Main's is the talk button alone:
-- "talk"), small and dim so it never reads as the window's own L1 and R1; while a conversation is
-- talked to, works or has news, its state stands in the chord's place. The one in view is lit as a
-- chosen row is (Style.Lit). It shows state and is never a stop: the d-pad's left and right change the
-- conversation (WindowKeys.lua), and the legend says so; the mouse clicks a view, and a right click
-- opens its menu. The page's header (Window.lua) names the conversation in view and its state.
local S = WC.Style
local H = 30 -- the row's height
local PAD = 12 -- a view's words in from its sides
WC.Companion.VIEWS_H = H

-- the chord's glyphs, or "talk" for the talk button alone
local function chordText(key)
	local glyphs = {}
	for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
	return #glyphs > 0 and table.concat(glyphs, " ") or "talk"
end

-- frame: the window; row: the strip; head: the Chat page's own frame in the header band
-- ({ title, fact }: the conversation in view and what it is doing)
function WC.Companion.ConvList(frame, row, head)
	local shade = row:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(0, 0, 0, 0.25)
	local rule = row:CreateTexture(nil, "BORDER")
	rule:SetHeight(1)
	rule:SetPoint("BOTTOMLEFT")
	rule:SetPoint("BOTTOMRIGHT")
	rule:SetColorTexture(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.35)
	frame.convButtons = {}
	local buttons, open, hovered = {}, nil, nil

	local function paint(b)
		local lit = b.key == open
		b.lit:Set(lit)
		local word = b.word ~= "" and b.word or nil
		b.chord:SetText(word or (WC.Mouse() and "" or chordText(b.key)))
		b.chord:SetAlpha(word and 1 or lit and 0.85 or 0.55)
		local c = lit and S.NAME_LIT or (hovered == b.key and S.NAME_HL) or S.NAME
		b.name:SetTextColor(c[1], c[2], c[3])
	end
	local function paintHead()
		local b = open and buttons[open]
		if not b then return end
		head.title:SetText(b.label or "")
		head.fact:SetText(b.said or "")
	end
	-- the views share the row's width alike, each its name then its chord
	local function layout()
		local W = row:GetWidth() or 0
		if W <= 0 then return end
		local list = WC.Conversations.list
		local w = math.floor((W - 2 * PAD) / #list)
		for i, key in ipairs(list) do
			local b = buttons[key]
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", row, "TOPLEFT", PAD + (i - 1) * w, 0)
			b:SetSize(w, H - 1)
			b.name:SetWidth(math.max(1, w - 2 * PAD - b.chord:GetStringWidth() - 6))
			paint(b)
		end
	end

	for _, key in ipairs(WC.Conversations.list) do
		local b = CreateFrame("Button", nil, row)
		b.key, b.word, b.said = key, "", ""
		b.lit = S.Lit(b)
		b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.name:SetPoint("LEFT", PAD, 0)
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		b.chord = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		b.chord:SetPoint("LEFT", b.name, "LEFT", 0, 0)
		b.name:SetTextScale(WC.Companion.CHAT_TEXT)
		-- the chord after the name's words, wherever they end
		local function follow() b.chord:ClearAllPoints() b.chord:SetPoint("LEFT", b.name, "LEFT", b.name:GetStringWidth() + 6, 0) end
		b:SetScript("OnEnter", function() hovered = key paint(b) end)
		b:SetScript("OnLeave", function() if hovered == key then hovered = nil end paint(b) end)
		-- Agent.lua: the name, the state in the chord's place ("12s", "new", the mic) and the state in
		-- words for the header ("working 12s"); repainted only on a change (the board paints five times
		-- a second)
		function b.Paint(label, word, said)
			word, said = word or "", said or ""
			if b.painted and label == b.label and word == b.word and said == b.said then return end
			b.painted, b.label, b.word, b.said = true, label, word, said
			b.name:SetText(label)
			follow()
			paint(b)
			if key == open then paintHead() end
		end
		-- the one in view (Agent.lua shows it with SetShown)
		local selected = {}
		function selected:SetShown(on)
			if on then
				if open == key then return end
				local was = open and buttons[open]
				open = key
				if was then paint(was) end
				paint(b)
				paintHead()
			elseif open == key then
				open = nil
				paint(b)
			end
		end
		function selected:Show() self:SetShown(true) end
		b.selected = selected
		-- Main is the one in view after a reload, so its news is being read; the news is Agent.lua's
		local kept = type(WowCompanionAgentDB) == "table" and WowCompanionAgentDB.unread
		if kept and key == "" then kept[""] = nil end
		b.Paint(WC.Conversations.Label(key))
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
	row:HookScript("OnSizeChanged", layout)
	WC.Module("ConvList"):On("INPUT_MODE", layout)
	frame.convButtons[""].selected:Show()
	layout()
end
