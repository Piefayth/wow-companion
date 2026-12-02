-- The conversations' tabs across the top of the Chat page (ConvLooks.lua lays
-- them out). Each (its name, its chord in the game's own glyphs, its state) is
-- for the mouse; the pad's d-pad left and right change conversation
-- (WindowKeys.lua). With the keyboard and mouse the chords are not drawn, a
-- tab under the mouse is drawn hovered, and a right click opens its menu.
local C = WC.ConvLooks

-- A look's pieces drawn on layer's textures (pool, reused), placed from
-- anchor's top left
function C.Paint(layer, anchor, pool, pieces)
	for i, d in ipairs(pieces) do
		local t = pool[i] or WC.Style.Unsnapped(layer:CreateTexture())
		pool[i] = t
		t:SetTexCoord(0, 1, 0, 1)
		t:SetHorizTile(false)
		t:SetVertTile(false)
		t:SetVertexColor(1, 1, 1)
		if d.stone then
			WC.Style.Stone(t, d.stone, d.shade)
		elseif d.color then
			t:SetColorTexture(unpack(d.color))
		elseif d.fade then
			t:SetColorTexture(1, 1, 1, 1)
			local r, g, b, a = unpack(d.fade)
			local dark, clear = CreateColor(r, g, b, a), CreateColor(r, g, b, 0)
			-- fading to its right, or to its left
			if d.dir == "left" then t:SetGradient("HORIZONTAL", clear, dark) else t:SetGradient("HORIZONTAL", dark, clear) end
		else
			t:SetTexture(d.tex, d.wrapH and "REPEAT" or "CLAMP", d.wrapV and "REPEAT" or "CLAMP")
			if d.coord then t:SetTexCoord(unpack(d.coord)) end
			if d.tint then t:SetVertexColor(d.tint, d.tint, d.tint) end
		end
		t:SetDrawLayer(d.layer, d.sub)
		t:SetBlendMode(d.add and "ADD" or "BLEND")
		t:SetAlpha(d.alpha or 1)
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", anchor, "TOPLEFT", d.x, -d.y)
		t:SetSize(d.w, d.h)
		t:Show()
	end
	for i = #pieces + 1, #pool do pool[i]:Hide() end
end

-- A tab's words placed in its cell r and coloured for its state
function C.Words(name, chord, state, r, open, hover)
	name:ClearAllPoints()
	name:SetPoint("LEFT", r.anchor, "TOPLEFT", r.x + r.name, -(r.h / 2 + r.dy))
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

-- frame: the window; well: the strip; lip: the chat's top shadow (Window.lua's
-- chatInsides), which starts where the look says
function WC.Companion.ConvList(frame, well, lip)
	local layer = CreateFrame("Frame", nil, well)
	layer:SetAllPoints()
	layer:SetFrameLevel(well:GetFrameLevel() + C.OVER)
	local pool = {}
	frame.convButtons = {}
	local buttons, open, hovered = {}, nil, nil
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
		local widths = {}
		for key, b in pairs(buttons) do widths[key] = b.name:GetStringWidth() end
		local lay = C.Lay(W, H, open or false, WC.Mouse() and hovered or nil, widths)
		C.Paint(layer, well, pool, lay.pieces)
		lip:SetPoint("TOPLEFT", well, "TOPLEFT", lay.lip[1], -lay.lip[2])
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
		b.chord = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		b.state = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		local function hover(on)
			if on then hovered = key elseif hovered == key then hovered = nil end
			layout()
		end
		b:SetScript("OnEnter", function() hover(true) end)
		b:SetScript("OnLeave", function() hover(false) end)
		-- Agent.lua: the name, and the state ("12s", "new", the mic)
		function b.Paint(label, word)
			local renamed = label ~= b.name:GetText()
			b.name:SetText(label)
			b.word = word or ""
			-- a new name may change the tabs' widths
			if renamed and b.cell then layout() elseif b.cell then paintRow(b) end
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
