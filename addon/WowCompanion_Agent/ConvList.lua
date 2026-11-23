-- The conversations' tabs across the top of the Chat page (ConvLooks.lua lays
-- them out). Each (its name, its chord in the game's own glyphs, its state) is
-- for the mouse; the pad's d-pad left and right change conversation
-- (WindowKeys.lua). The open one is the same cell lit (Agent.lua: b.Paint,
-- b.selected:SetShown).
local C = WC.ConvLooks

-- the names of the buttons that talk to `key` (Main is the talk button), as
-- the companion reported them; none until it has
local function chord(key)
	local settings = WC.Link and WC.Link.Settings and WC.Link.Settings()
	local value = settings and settings[key == "" and "talk" or key]
	local names = {}
	if type(value) == "string" then
		for name in value:gmatch("[^+]+") do names[#names + 1] = name end
	end
	return names
end
local function chordText(key)
	local glyphs = {}
	for i, name in ipairs(chord(key)) do glyphs[i] = WowCompanion_Glyph(name) end
	return table.concat(glyphs, " ")
end

function WC.Companion.ConvList(frame, well)
	local S = WC.Style
	local layer = CreateFrame("Frame", nil, well)
	layer:SetAllPoints()
	layer:SetFrameLevel(well:GetFrameLevel() + 1)
	local pool = {} -- the look's textures, reused
	local function draw(i, d)
		local t = pool[i] or layer:CreateTexture()
		pool[i] = t
		t:SetTexCoord(0, 1, 0, 1)
		if d.stone then
			S.Stone(t, d.stone, d.shade)
		else
			t:SetTexture(d.tex, "REPEAT", "CLAMP")
			t:SetHorizTile(false)
			t:SetVertTile(false)
			t:SetVertexColor(1, 1, 1)
			-- turned a quarter: the art's length runs down the cell's edge
			t:SetTexCoord(0, 0, d.tile, 0, 0, 1, d.tile, 1)
		end
		t:SetDrawLayer(d.layer, d.sub)
		t:SetBlendMode(d.add and "ADD" or "BLEND")
		t:SetAlpha(d.alpha or 1)
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", well, "TOPLEFT", d.x, -d.y)
		t:SetSize(d.w, d.h)
		t:Show()
	end
	frame.convButtons = {}
	local buttons, open = {}, nil
	local stepKeys = { WC.Window.KeyGlyph(layer, "PADDLEFT"), WC.Window.KeyGlyph(layer, "PADDRIGHT") }

	local function paintRow(b)
		local word = b.word ~= "" and b.word or nil
		b.name:SetTextColor(unpack(b.open and S.NAME_LIT or b.hover and S.NAME_HL or S.NAME))
		b.state:SetText(word or "")
		b.chord:SetText(chordText(b.key))
		b.chord:SetShown(not word)
		b.chord:SetAlpha(b.open and 1 or C.IDLE_GLYPH)
	end

	local function layout()
		local W, H = well:GetWidth() or 0, well:GetHeight() or 0
		if W <= 0 or H <= 0 then return end
		local lay = C.Lay(W, H, open or false)
		for i, d in ipairs(lay.pieces) do draw(i, d) end
		for i = #lay.pieces + 1, #pool do pool[i]:Hide() end
		for i, g in ipairs(stepKeys) do
			local c = lay.caps[i]
			g:ClearAllPoints()
			g:SetPoint("CENTER", well, "TOPLEFT", c[1] + c[3] / 2, -(c[2] + c[4] / 2))
		end
		for key, b in pairs(buttons) do
			local r = lay.rows[key]
			b.cell = r
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", well, "TOPLEFT", r.x, -r.y)
			b:SetSize(r.w, r.h)
			b.name:ClearAllPoints()
			b.name:SetPoint("LEFT", b, "LEFT", r.name, 0)
			b.chord:ClearAllPoints()
			b.chord:SetPoint("CENTER", b, "LEFT", r.chord, 0)
			b.state:ClearAllPoints()
			b.state:SetPoint("CENTER", b.chord)
			paintRow(b)
		end
	end

	for _, key in ipairs(WC.Conversations.list) do
		local b = CreateFrame("Button", nil, well)
		b.key, b.word = key, ""
		b:SetFrameLevel(layer:GetFrameLevel() + 2)
		b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.name:SetJustifyH("LEFT")
		b.chord = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.state = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		local function hover(on)
			b.hover = on
			if b.cell then paintRow(b) end
		end
		b:SetScript("OnEnter", function() hover(true) end)
		b:SetScript("OnLeave", function() hover(false) end)
		-- Agent.lua: the name, and the state ("12s", "new", the mic)
		function b.Paint(label, word)
			b.name:SetText(label)
			b.word = word or ""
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
		b:SetScript("OnClick", function() WowCompanion_SetConversation(key) end)
		WC.MarkIgnored(b)
		buttons[key] = b
		frame.convButtons[key] = b
	end
	well:HookScript("OnSizeChanged", layout)
	frame.convButtons[""].selected:Show()
	layout()
end
