-- The conversations: the Chat page's views row, the first band inside its well (the one page every
-- tab shares, player/research/companion-unity-concepts.md, A), drawn as the player picked them
-- (ConvLooks.lua: the tapered slate tabs, the open one forward and lit) standing on a thick-vine
-- rail across the well (Window.lua), so no tab touches the scrolling transcript. Each tab: its name,
-- after it the chord that talks to it (Main's is the talk button alone: "talk") or its state ("12s",
-- "new", the mic). Never a stop: the d-pad's left and right change the conversation
-- (WindowKeys.lua), and the legend says so; the mouse clicks a tab, and a right click opens its
-- menu. The page's header (Window.lua) names the conversation in view and its state.
local C = WC.ConvLooks
local S = WC.Style
WC.Companion.VIEWS_H = C.HEIGHT

-- ConvLooks.lua's pieces drawn on layer's textures (pool, reused), placed from
-- anchor's top left
function C.Paint(layer, anchor, pool, pieces)
	for i, d in ipairs(pieces) do
		local t = pool[i] or S.Unsnapped(layer:CreateTexture())
		pool[i] = t
		t:SetTexture(d.tex, d.wrapH and "REPEAT" or "CLAMP", "CLAMP")
		t:SetTexCoord(unpack(d.coord or { 0, 0, 0, 1, 1, 0, 1, 1 }))
		t:SetVertexColor(unpack(d.rgb or { 1, 1, 1 }))
		t:SetDrawLayer(d.layer, d.sub)
		t:SetBlendMode(d.add and "ADD" or "BLEND")
		t:SetAlpha(d.alpha or 1)
		t:ClearAllPoints()
		-- a piece after another starts where that one ends, the engine's own
		-- edge: placed by sums of their own, a column of pixels fell between
		if d.after then
			t:SetPoint("TOPLEFT", pool[i - 1], "TOPRIGHT")
		else
			t:SetPoint("TOPLEFT", anchor, "TOPLEFT", d.x, -d.y)
		end
		t:SetSize(d.w, d.h)
		t:Show()
	end
	for i = #pieces + 1, #pool do pool[i]:Hide() end
end

-- A tab's words placed in its cell r and coloured for its state
function C.Words(name, chord, r, open, hover)
	name:ClearAllPoints()
	name:SetPoint("LEFT", r.anchor, "TOPLEFT", r.x + r.name, -(r.h / 2 + r.dy))
	-- a long name the player gave ends short of the chord's place
	name:SetWidth(math.max(1, r.chord - r.name - 16))
	chord:ClearAllPoints()
	chord:SetPoint("CENTER", r.anchor, "TOPLEFT", r.x + r.chord, -(r.h / 2 + r.dy))
	name:SetTextColor(unpack(open and S.NAME_LIT or hover and S.NAME_HL or S.NAME))
	chord:SetAlpha(open and 1 or C.IDLE_GLYPH)
end

-- the chord's glyphs, or "talk" for the talk button alone
local function chordText(key)
	local glyphs = {}
	for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
	return #glyphs > 0 and table.concat(glyphs, " ") or "talk"
end

-- frame: the window; well: the strip; head: the Chat page's own frame in the header band
-- ({ title, fact }: the conversation in view and what it is doing)
function WC.Companion.ConvList(frame, well, head)
	local layer = CreateFrame("Frame", nil, well)
	layer:SetAllPoints()
	layer:SetFrameLevel(well:GetFrameLevel() + C.OVER)
	local pool = {}
	frame.convButtons = {}
	local buttons, open, hovered, held = {}, nil, nil, false

	local function paintHead()
		local b = open and buttons[open]
		if not b then return end
		head.title:SetText(b.label or "")
		head.fact:SetText(b.said or "")
	end
	local function paintRow(b)
		local word = b.word ~= "" and b.word or nil
		b.chord:SetText(word or (WC.Mouse() and "" or chordText(b.key)))
		C.Words(b.name, b.chord, b.cell, b.open, WC.Mouse() and hovered == b.key)
	end

	local function layout()
		local W, H = well:GetWidth() or 0, well:GetHeight() or 0
		if W <= 0 or H <= 0 then return end
		local lay = C.Lay(W, H, open or false, WC.Mouse() and hovered or nil, held)
		C.Paint(layer, well, pool, lay.pieces)
		for key, b in pairs(buttons) do
			local r = lay.rows[key]
			r.anchor = well
			b.cell = r
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", well, "TOPLEFT", r.x, -r.y)
			b:SetSize(r.w, r.h)
			paintRow(b)
		end
	end

	for _, key in ipairs(WC.Conversations.list) do
		local b = CreateFrame("Button", nil, well)
		b.key, b.word, b.said = key, "", ""
		b:SetFrameLevel(layer:GetFrameLevel() + 2)
		b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		b.name:SetTextScale(WC.Companion.CHAT_TEXT)
		b.chord = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		local function hover(on)
			if on then hovered = key elseif hovered == key then hovered = nil end
			layout()
		end
		b:SetScript("OnEnter", function() hover(true) end)
		b:SetScript("OnLeave", function() hover(false) end)
		-- held down, it is drawn pressed until let go
		b:SetScript("OnMouseDown", function() held = true layout() end)
		b:SetScript("OnMouseUp", function() held = false layout() end)
		-- Agent.lua: the name, the state in the chord's place ("12s", "new", the mic) and the state in
		-- words for the header ("working 12s"); repainted only on a change (the board paints five times
		-- a second)
		function b.Paint(label, word, said)
			word, said = word or "", said or ""
			if b.painted and label == b.label and word == b.word and said == b.said then return end
			b.painted, b.label, b.word, b.said = true, label, word, said
			b.name:SetText(label)
			if b.cell then paintRow(b) end
			if key == open then paintHead() end
		end
		-- the one in view is the open tab (Agent.lua shows it with SetShown)
		local selected = {}
		function selected:SetShown(on)
			on = on and true or false
			if b.open == on then return end
			b.open = on
			if on then open = key elseif open == key then open = nil end
			layout()
			if on then paintHead() end
		end
		function selected:Show() self:SetShown(true) end
		b.selected = selected
		-- Main is the one in view after a reload, so its news is being read; the
		-- news is Agent.lua's to paint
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
	well:HookScript("OnSizeChanged", layout)
	WC.Module("ConvList"):On("INPUT_MODE", layout)
	frame.convButtons[""].selected:Show()
	layout()
end
