-- The conversations' tabs across the top of the Chat page (ConvLooks.lua lays
-- them out). Each (its name, its chord in the game's own glyphs, its state) is
-- for the mouse; the pad's d-pad left and right change conversation
-- (WindowKeys.lua). With the keyboard and mouse the chords are not drawn, a
-- tab under the mouse is drawn hovered, and a right click opens its menu.
local C = WC.ConvLooks

-- ConvLooks.lua's pieces drawn on layer's textures (pool, reused), placed from
-- anchor's top left
function C.Paint(layer, anchor, pool, pieces)
	for i, d in ipairs(pieces) do
		local t = pool[i] or WC.Style.Unsnapped(layer:CreateTexture())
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
function C.Words(name, chord, state, r, open, hover)
	name:ClearAllPoints()
	name:SetPoint("LEFT", r.anchor, "TOPLEFT", r.x + r.name, -(r.h / 2 + r.dy))
	-- a long name the player gave ends in "..." short of the chord's place
	name:SetWidth(math.max(1, r.chord - r.name - 16))
	chord:ClearAllPoints()
	chord:SetPoint("CENTER", r.anchor, "TOPLEFT", r.x + r.chord, -(r.h / 2 + r.dy))
	state:ClearAllPoints()
	state:SetPoint("CENTER", chord)
	name:SetTextColor(unpack(open and WC.Style.NAME_LIT or hover and WC.Style.NAME_HL or WC.Style.NAME))
	-- a look may dim a resting tab's words
	local alpha = r.alpha or 1
	name:SetAlpha(alpha)
	state:SetAlpha(alpha)
	chord:SetAlpha((open and 1 or C.IDLE_GLYPH) * alpha)
end

function C.ChordText(key)
	local glyphs = {}
	for i, name in ipairs(WC.Pad.Chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
	return table.concat(glyphs, " ")
end

-- frame: the window; well: the strip
function WC.Companion.ConvList(frame, well)
	local layer = CreateFrame("Frame", nil, well)
	layer:SetAllPoints()
	layer:SetFrameLevel(well:GetFrameLevel() + C.OVER)
	local pool = {}
	frame.convButtons = {}
	local buttons, open, hovered, held = {}, nil, nil, false
	local stepKeys = { WC.Window.KeyGlyph(layer, "PADDLEFT"), WC.Window.KeyGlyph(layer, "PADDRIGHT") }

	local function paintRow(b)
		local word = b.word ~= "" and b.word or nil
		b.state:SetText(word or "")
		b.chord:SetText(C.ChordText(b.key))
		b.chord:SetShown(not word and not WC.Mouse())
		C.Words(b.name, b.chord, b.state, b.cell, b.open, WC.Mouse() and hovered == b.key)
	end

	local function layout()
		local W, H = well:GetWidth() or 0, well:GetHeight() or 0
		if W <= 0 or H <= 0 then return end
		local lay = C.Lay(W, H, open or false, WC.Mouse() and hovered or nil, held)
		C.Paint(layer, well, pool, lay.pieces)
		for i, g in ipairs(stepKeys) do
			local c = lay.caps[i]
			g:ClearAllPoints()
			g:SetPoint("CENTER", well, "TOPLEFT", c[1] + c[3] / 2, -(c[2] + c[4] / 2))
		end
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
		b.key, b.word = key, ""
		b:SetFrameLevel(layer:GetFrameLevel() + 2)
		b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.name:SetJustifyH("LEFT")
		b.name:SetWordWrap(false)
		b.chord = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.state = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		for _, fs in ipairs({ b.name, b.chord, b.state }) do fs:SetTextScale(WC.Companion.CHAT_TEXT) end
		local function hover(on)
			if on then hovered = key elseif hovered == key then hovered = nil end
			layout()
		end
		b:SetScript("OnEnter", function() hover(true) end)
		b:SetScript("OnLeave", function() hover(false) end)
		-- held down, it is drawn pressed until let go
		b:SetScript("OnMouseDown", function() held = true layout() end)
		b:SetScript("OnMouseUp", function() held = false layout() end)
		-- Agent.lua: the name, and the state ("12s", "new", the mic)
		-- repainted only on a change: the board paints every tab five times a second
		function b.Paint(label, word)
			word = word or ""
			if b.painted and label == b.label and word == b.word then return end
			b.painted, b.label = true, label
			b.name:SetText(label)
			b.word = word
			if b.cell then paintRow(b) end
		end
		-- the one in view is the open row (Agent.lua shows it with SetShown)
		local selected = {}
		function selected:SetShown(on)
			on = on and true or false
			if b.open == on then return end
			b.open = on
			if on then open = key elseif open == key then open = nil end
			layout()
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
