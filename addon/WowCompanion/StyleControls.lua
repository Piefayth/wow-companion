-- Interactive controls, hover/charge drivers, glyphs/legend, selectors, bars,
-- header indicators, breadcrumb trail, buttons, and input fields on WC.Style.
local Style = WC.Style

-- Hover and pressed textures kept across dev-load (WC.Kept).
local hoverKept = WC.Kept("StyleHover")
hoverKept.hovers, hoverKept.pressed = hoverKept.hovers or {}, hoverKept.pressed or {}
-- The mouse's hover on a button of ours, as Blizzard's lists and tabs show it:
-- art added over region (default the button) in the HIGHLIGHT layer, which the
-- game draws while the pointer is over the button. Shown with the keyboard and
-- mouse only: the controller's cursor locks the highlight of the button it is on,
-- and it has its own look there (the focus glow, a chosen row). path: the art
-- (default Blizzard's list highlight); alpha its strength. Held down, it is
-- pressed in: a shade over the light, the button's pushed texture, which the
-- game shows while the mouse button is down on it.
local PRESSED = 0.35
local hovers, pressed = hoverKept.hovers, hoverKept.pressed
function Style.RowPressed(button, region, path)
	button:SetPushedTexture(path or [[Interface\Buttons\WHITE8X8]])
	local p = button:GetPushedTexture()
	p:SetVertexColor(0, 0, 0)
	p:ClearAllPoints()
	p:SetAllPoints(region or button)
	-- the game shows and hides it by the button's state; the mode sets its strength
	p:SetAlpha(WC.Mouse() and PRESSED or 0)
	p.owner, button.hoverShade = button, p
	pressed[#pressed + 1] = p
end
function Style.Hover(button, region, path, alpha)
	local t = button:CreateTexture(nil, "HIGHLIGHT")
	t:SetTexture(path or [[Interface\QuestFrame\UI-QuestTitleHighlight]])
	t:SetBlendMode("ADD")
	t:SetAlpha(alpha or 0.5)
	t:SetAllPoints(region or button)
	t:SetShown(WC.Mouse())
	t.owner, button.hoverLight = button, t
	hovers[#hovers + 1] = t
	Style.RowPressed(button, region, path)
	return t
end
-- whether a button's hover light shows: with the mouse, on a button that responds and takes one
local function lightOn(owner) return WC.Mouse() and not owner.inert and not owner.noHover end
-- A list row's hover with the mouse: Blizzard's model (the player, 2026-12-08): a click selects a
-- thing and the selection keeps the strong lit art (the lamp) while the pointer is elsewhere; another
-- thing under the pointer is only lit faintly (a door or a command under it takes the lamp: its
-- caller sets noHover, ToolPage.lua). The lamp at its strength under the pointer read as a yellow
-- ("piss colour"); the auction house's own row highlight, the faint light until 2026-12-09, was
-- another art beside the lamp ("the thin-edged art, not the thick-edged art the other lists use", of
-- the Errands' rows, things all: the player, 2026-12-09). So it is the lamp itself, faint: the
-- window's washed bronze at a share of its strength, in the HIGHLIGHT layer the game draws while the
-- pointer is over the button. Never shown with the controller (its cursor locks the highlight of the
-- button it is on, and lights its row with the lamp). A row that is no target (a grid of slots, a
-- field with its own rim) sets button.noHover and calls Style.HoverRefresh.
-- Style.RowHover(button) -> the faint lamp (button.hoverLight).
Style.ROW_HOVER = { 0.78, 0.66, 0.45, 0.28 } -- the bronze (Style.BRONZE) and its share of the lamp's strength
function Style.RowHover(button)
	local lamp = Style.Lamp(button, nil, "HIGHLIGHT")
	local c = Style.ROW_HOVER
	lamp:SetVertexColor(c[1], c[2], c[3])
	lamp:SetAlpha(c[4])
	lamp:SetShown(lightOn(button))
	lamp.owner, button.hoverLight = button, lamp
	hovers[#hovers + 1] = lamp
	return lamp
end
-- the hover light shown again as the button now stands (after button.noHover changed)
function Style.HoverRefresh(button)
	if button.hoverLight then button.hoverLight:SetShown(lightOn(button)) end
end
-- Style.Inert(button, on): a button that does nothing now (a list's row with nothing to do) has no
-- hover light and no pressed shade, as Blizzard's lists light only what responds
function Style.Inert(button, on)
	on = on and true or false
	if button.inert == on then return end
	button.inert = on
	local light, shade = button.hoverLight, button.hoverShade
	if light then light:SetShown(lightOn(button)) end
	if shade then shade:SetAlpha(WC.Mouse() and not button.inert and PRESSED or 0) end
end
local styleMod = WC.Module("Style")
styleMod:On("INPUT_MODE", function(mouse)
	for _, t in ipairs(hovers) do t:SetShown(mouse and lightOn(t.owner)) end
	for _, p in ipairs(pressed) do p:SetAlpha(mouse and not p.owner.inert and PRESSED or 0) end
end)

-- A controller button drawn as the game draws it for the pad in use: one set for every key, the
-- textured prompt art Blizzard's own legends use for the active controller
-- (InputIconTextureSetUtility, InputIconTexture.lua: Generic, Letters (Xbox), Shapes (PlayStation),
-- Reverse (Nintendo)), the face buttons, sticks, shoulders, triggers and the d-pad's axes alike
-- (measured 2026-12-04: every Shapes key's art is the padded 76 x 75 kind). A key with no art in the
-- set (a paddle) gets the game's letters for it.
-- labelStyle reads "Shapes" on this client, not "Shp": both spellings map.
local GLYPH_SUFFIX = { Shp = "_SHP", Shapes = "_SHP", Ltr = "_LTR", Letters = "_LTR",
	Rev = "_REV", Reverse = "_REV", Reversed = "_REV" }
local GLYPH_SIZE = 20
-- the padded art sits on a 76 x 75 canvas with padding round it; Blizzard draws it 5 px past its
-- bounds each side (InputIconTextureMixin ApplyTextureLayout), so it is drawn that much larger
local PADDED = { width = 76, height = 75, scale = 76 / 66 }
-- key's art in the active set: its atlas and whether it is the padded kind
local function setArt(key)
	if not InputIconTextureSetUtility then return nil end
	local ok, atlas = pcall(InputIconTextureSetUtility.GetNormalActiveInputIconButtonTexture, key)
	local info = ok and type(atlas) == "string" and WC.HasAtlas(atlas)
	if not info then return nil end
	return atlas, info.width == PADDED.width and info.height == PADDED.height
end
-- key's letters where the set has no art for it, in the active pad's label style
local function abbreviation(key)
	local style
	pcall(function()
		local state = C_GamePad.GetDeviceMappedState(C_GamePad.GetActiveDeviceID())
		style = state and state.labelStyle
	end)
	local suffix = GLYPH_SUFFIX[style or ""] or ""
	return _G["KEY_ABBR_" .. key .. suffix] or _G["KEY_ABBR_" .. key] or key
end
-- A key inside text. A texture inside text is drawn larger with the text's face (26 asked beside
-- 16 point words measured 33 on screen, 2026-12-04): a glyph whose size must hold is a texture of
-- its own, Style.Legend's.
-- WowCompanion_Glyph(key, box): box the glyph's box asked for (GLYPH_SIZE unless given: a
-- container shorter than a line of chat asks for less, so the glyph stands clear inside it).
function WowCompanion_Glyph(key, box)
	-- a key or mouse button: its name as Key Bindings shows it ("Mouse Button 4")
	if not key:find("^PAD") and not key:find("^DIRPAD") then return GetBindingText(key) end
	local atlas, padded = setArt(key)
	if not atlas then return abbreviation(key) end
	box = box or GLYPH_SIZE
	local size = padded and math.floor(box * PADDED.scale + 0.5) or box
	return ("|A:%s:%d:%d|a"):format(atlas, size, size)
end

-- A legend band's prompts, every page's (the Compendium's, the tool pages', the Chat's, Settings'):
-- each key's glyph, what it does here in the row face beside it. Blizzard's own prompt
-- (InputPrompts.xml, InputPromptOneIconWithTextTemplate) is a glyph in a 24 box, its words to its
-- right, middles level; the padded art drawn 5 past the box each side. Ours is that: each glyph a
-- texture of its own (never inside the text: there it is neither the size asked nor level with its
-- words), every key from the one set at the one size, the box taking the art's full width so the
-- words never touch it. The d-pad's axes are the set's own keys: "DIRPADVERTICAL" (up and down) and
-- "DIRPADHORIZONTAL" (left and right).
-- Style.Legend(foot, left, right) -> legend, its prompts from left in the band, right its room's
-- end (a prompt's lit: its words gold; dim: quiet); legend:Set({ { key, words }, ... }, room) -> how wide they are from left; legend.prompts what
-- it shows. With a room, words too wide for it are cut: the longest first, down to one width that
-- lets all fit (a row's long name gives way before "Map" does), each cut ending in the game's "...",
-- and never under LEGEND.word (a cut shorter than that says nothing): prompts that still do not
-- fit are left out, the last in the order given first. Its words are the Body face, as the rest
-- of the window's are (in Small they looked odd beside everything TV-sized, the player,
-- 2026-12-05), its glyphs 18 (at 24 the strip under them was fat).
local LEGEND_BOX, LEGEND_PAST = 18, 4
local LEGEND = { box = LEGEND_BOX, past = LEGEND_PAST, glyph = LEGEND_BOX + 2 * LEGEND_PAST, gap = 4, between = 20, word = 60 }
Style.LEGEND = LEGEND
function Style.Legend(foot, left, right)
	local legend = { prompts = {}, left = left, right = right }
	local arts, labels, said = {}, {}, nil
	-- prompt i's glyph from x: the set's art, else the game's letters; -> its width
	-- A press that must be held (a prompt whose third value is true: Posts' cancel) has Blizzard's own
	-- press-and-hold icon for its glyph (InputIconTextureFrameTemplate, a frame of ours made from it:
	-- the key with the ring round it, the ring filling as legend:Hold(seconds) runs, emptying at
	-- legend:Hold(nil)); a build without the template draws the plain glyph.
	local holdIcon, holdTried
	local function holdGlyph(key, x)
		if not holdTried then
			holdTried = true
			local ok, f = pcall(WC.ChildFrame, "Frame", foot, true, nil, "InputIconTextureFrameTemplate")
			if ok and f and f.SetInputKey and f.SetIsHoldAction and f.BeginHold then
				f:SetSize(LEGEND.box, LEGEND.box)
				holdIcon = f
			end
		end
		if not holdIcon then return false end
		-- theirs to draw: one that will not take the key is not asked again
		if not pcall(function()
			holdIcon:SetInputKey(key)
			holdIcon:SetIsHoldAction(true)
		end) then
			holdIcon:Hide()
			holdIcon = nil
			return false
		end
		holdIcon:ClearAllPoints()
		holdIcon:SetPoint("CENTER", foot, "LEFT", x + LEGEND.glyph / 2, 0)
		holdIcon:Show()
		return true
	end
	function legend:Hold(seconds)
		if not (holdIcon and holdIcon:IsShown()) then return end
		if seconds then holdIcon:BeginHold(seconds) else holdIcon:EndHold() end
	end
	local function glyph(i, key, x, hold)
		local a = arts[i]
		if not a then
			a = { tex = foot:CreateTexture(nil, "ARTWORK"), text = foot:CreateFontString(nil, "OVERLAY", Style.FONT.row) }
			arts[i] = a
		end
		if hold and holdGlyph(key, x) then
			a.tex:Hide()
			a.text:Hide()
			return LEGEND.glyph
		end
		local atlas, padded = setArt(key)
		a.tex:SetShown(atlas ~= nil)
		a.text:SetShown(atlas == nil)
		if atlas then
			local size = padded and LEGEND.glyph or LEGEND.box
			a.tex:SetAtlas(atlas)
			a.tex:SetSize(size, size)
			a.tex:ClearAllPoints()
			a.tex:SetPoint("CENTER", foot, "LEFT", x + LEGEND.glyph / 2, 0)
			return LEGEND.glyph
		end
		a.text:SetText(abbreviation(key))
		a.text:ClearAllPoints()
		a.text:SetPoint("LEFT", foot, "LEFT", x, Style.Line(Style.SIZE.row))
		return math.max(LEGEND.box, a.text:GetStringWidth())
	end
	function legend:Set(prompts, room)
		local parts = {}
		for i, pr in ipairs(prompts) do parts[i] = pr[1] .. " " .. pr[2] .. (pr[3] and " held" or "") .. (pr.lit and " lit" or "") .. (pr.dim and " dim" or "") end
		local now = table.concat(parts, "|") .. "|" .. tostring(room and math.floor(room))
		self.prompts = prompts
		if now == said then return self.width end
		said = now
		-- the words' widths, and what the glyphs and gaps take
		local widths, glyphs = {}, {}
		for i, pr in ipairs(prompts) do
			local label = labels[i]
			if not label then
				label = foot:CreateFontString(nil, "OVERLAY", Style.FONT.row)
				label:SetWordWrap(false)
				label:SetJustifyH("LEFT")
				labels[i] = label
			end
			label:SetWidth(0)
			label:SetText(pr[2])
			widths[i] = label:GetStringWidth()
			glyphs[i] = LEGEND.glyph
			if not pr[3] then glyphs[i] = glyph(i, pr[1], 0) end
		end
		-- the one width the longest words are cut to, so that all fit the room; of as many
		-- prompts, from the first, as fit with no word cut under LEGEND.word
		local cap, shown = math.huge, #prompts
		while room and shown > 0 do
			cap = math.huge
			local sorted, taken = {}, 0
			for i = 1, shown do
				sorted[i] = widths[i]
				taken = taken + glyphs[i] + LEGEND.gap + (i > 1 and LEGEND.between or 0)
			end
			table.sort(sorted)
			local left_over = room - taken
			for i, w in ipairs(sorted) do
				local share = left_over / (#sorted - i + 1)
				if w > share then cap = share break end
				left_over = left_over - w
			end
			if cap >= LEGEND.word then break end
			shown = shown - 1
		end
		for i = shown + 1, math.max(#prompts, labels.used or 0) do
			labels[i]:Hide()
			local a = arts[i]
			if a then a.tex:Hide(); a.text:Hide() end
		end
		local x = left
		local holds = false
		for i = 1, shown do
			local pr = prompts[i]
			local label = labels[i]
			holds = holds or pr[3] == true
			x = x + glyph(i, pr[1], x, pr[3]) + LEGEND.gap
			local w = math.min(widths[i], cap)
			if w < widths[i] then label:SetWidth(w) end
			-- a prompt lit (a hold held its time: Release) is gold; one dim (its press sent) quiet
			local c = pr.lit and Style.GOLD or Style.PARCHMENT
			label:SetTextColor(c[1], c[2], c[3], pr.dim and 0.4 or 1)
			label:ClearAllPoints()
			label:SetPoint("LEFT", foot, "LEFT", x, Style.Line(Style.SIZE.row))
			label:Show()
			x = x + w + LEGEND.between
		end
		labels.used = shown
		if holdIcon and not holds then holdIcon:Hide() end
		self.width = shown > 0 and x - LEGEND.between - left or 0
		return self.width
	end
	return legend
end

-- A list's views (the Compendium's filter, the Counter tab's ways of reading a list): one strip of
-- chips across the page's top, small words on a dark band, the chosen one pale bronze, a dim one (it
-- holds nothing) darker; left and right step along it (the page's), a click picks one. Style.Chips(
-- parent) -> bar (anchored across by its owner); bar:Set(chips, chosen, pick, reversed) with chips
-- { { key, name, dim } }, chosen a key, pick(key) at a click -> the bar's height; bar:Turn(chips,
-- chosen, dx) -> the key dx along from chosen, round the ends.
-- Every chip is shown, within the bar's width whatever it holds (a view list is whole): a chip that
-- would pass the right edge starts the next line, Style.CHIP_H a line, the bar as tall as its lines
-- (its owner lays what is under it by the height Set returns); a word wider than the whole row is
-- cut to it. reversed marks the chosen chip with Blizzard's own sort arrow, pointing down (its
-- column headers'), its word unchanged.
Style.CHIP_H = 24
Style.CHIP_MARK = 9 -- the sort arrow's width, and 3 between it and the word
local function pickView(self)
	if self.pick then self.pick(self.key) end
end

local function selectorButtons(bar)
	bar:SetHeight(Style.CHIP_H)
	local made = {}
	function bar:Turn(views, chosen, dx)
		local at = 1
		for i, v in ipairs(views) do if v.key == chosen then at = i end end
		return views[(at - 1 + dx) % #views + 1].key
	end
	function bar:EachText(visit)
		if not self:IsShown() then return end
		for _, b in ipairs(made) do
			if b:IsShown() then visit(b.text) end
		end
	end
	return made
end

function Style.Chips(parent)
	local bar = CreateFrame("Frame", nil, parent)
	local made = selectorButtons(bar)
	local band = bar:CreateTexture(nil, "BACKGROUND")
	band:SetAllPoints()
	band:SetColorTexture(0, 0, 0, 0.25)
	function bar:Set(chips, chosen, pick, reversed)
		local x, line = 6, 0
		local room = bar:GetWidth() - 6
		for i = 1, math.max(#chips, #made) do
			local b, c = made[i], chips[i]
			if c then
				if not b then
					b = WC.ChildFrame("Button", bar, true)
					b.text = b:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
					b.text:SetPoint("CENTER", 0, Style.Line(Style.SIZE.caption))
					-- the chosen chip: gold on a lit line under its word (a chip's own state)
					b.under = b:CreateTexture(nil, "ARTWORK")
					b.under:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.9)
					b.under:SetPoint("TOPLEFT", b.text, "BOTTOMLEFT", 0, -3)
					b.under:SetPoint("TOPRIGHT", b.text, "BOTTOMRIGHT", 0, -3)
					b.mark = b:CreateTexture(nil, "OVERLAY")
					b.mark:SetTexture([[Interface\Buttons\UI-SortArrow]])
					b.mark:SetTexCoord(0, 0.5625, 1, 0)
					b.mark:SetSize(Style.CHIP_MARK, 8)
					b.mark:SetPoint("LEFT", b.text, "RIGHT", 3, 0)
					b.mark:SetVertexColor(Style.GOLD[1], Style.GOLD[2], Style.GOLD[3])
					b:SetScript("OnClick", pickView)
					Style.Hover(b)
					made[i] = b
				end
				b.key, b.pick = c.key, pick
				b.text:SetWidth(0)
				b.text:SetText(c.name)
				local on = c.key == chosen
				b.text:SetTextColor(unpack(on and Style.GOLD or c.dim and { 0.45, 0.43, 0.4 } or { 0.7, 0.68, 0.62 }))
				b.under:SetShown(on)
				b.under:SetHeight(Style.Snap(b, 1)) -- the 2 pixels approved
				local marked = on and reversed and true or false
				b.mark:SetShown(marked)
				local extra = 12 + (marked and Style.CHIP_MARK + 3 or 0)
				-- a word wider than the whole row: cut to it (the font string ends it with an ellipsis)
				local word = b.text:GetStringWidth()
				if c.sample then word = math.max(word, b.text:GetUnboundedStringWidthForText(c.sample)) end
				if word + extra > room - 6 then
					word = math.max(1, room - 6 - extra)
					b.text:SetWidth(word)
				end
				b:SetSize(word + extra, Style.CHIP_H)
				-- past the right edge: the next line
				if x > 6 and x + b:GetWidth() > room then x, line = 6, line + 1 end
				-- the word left of centre by half the mark, so the two stand centred together
				b.text:SetPoint("CENTER", marked and -(Style.CHIP_MARK + 3) / 2 or 0, Style.Line(Style.SIZE.caption))
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -line * Style.CHIP_H)
				b:Show()
				x = x + b:GetWidth() + 2
			elseif b then
				b:Hide()
			end
		end
		bar:SetHeight((line + 1) * Style.CHIP_H)
		return bar:GetHeight()
	end
	return bar
end

-- Panel views sit directly on the header stone and clamp each word to the full strip.
function Style.ViewWords(parent)
	local bar = WC.ChildFrame("Frame", parent, true)
	local made = selectorButtons(bar)
	bar.buttons = made
	local IDLE = { 0.7, 0.68, 0.62 }
	local PAD_X, GAP_X = 6, 4

	local function makeWord(i)
		local b = WC.ChildFrame("Button", bar, true)
		b.text = b:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		b.text:SetPoint("CENTER", 0, Style.Line(Style.SIZE.caption))
		b.text:SetWordWrap(false)
		b:SetScript("OnClick", pickView)
		Style.Hover(b)
		made[i] = b
		return b
	end

	function bar:Set(views, chosen, pick)
		local n = #views
		local room = math.max(40, self:GetWidth())
		local x, line = 0, 0
		for i = 1, math.max(n, #made) do
			local b, v = made[i], views[i]
			if v then
				b = b or makeWord(i)
				local on = v.key == chosen
				b.key, b.pick, b.active = v.key, pick, on
				b.text:SetWidth(0)
				b.text:SetText(v.name or "")
				local c = on and Style.GOLD or v.dim and { 0.45, 0.43, 0.4 } or IDLE
				b.text:SetTextColor(c[1], c[2], c[3], 1)
				local word = math.ceil(b.text:GetStringWidth())
				if word + 2 * PAD_X > room then
					word = math.max(1, room - 2 * PAD_X)
					b.text:SetWidth(word)
				end
				local bw = word + 2 * PAD_X
				if x > 0 and x + bw > room then x, line = 0, line + 1 end
				b:SetSize(bw, Style.CHIP_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", bar, "TOPLEFT", x - PAD_X, -line * Style.CHIP_H)
				b:Show()
				x = x + bw + GAP_X
			elseif b then
				b.active = false
				b:Hide()
			end
		end
		local h = (line + 1) * Style.CHIP_H
		self:SetHeight(h)
		return h
	end
	return bar
end

-- Every bar of ours (tools/art/make_bar_art.py, round 2's pick, Silk in Cut): Style.Bar(parent,
-- height, spark) -> bar, a frame `height` tall placed by its maker; bar.fill the StatusBar (tint it,
-- through bar:Value) on the frame's fill rectangle, the Bed under it, the Cut frame over it, its caps
-- height/2 wide; with spark, the additive glow on the fill's leading edge, lit while it is part way.
local BAR_ART = Style.ART .. "Bar-"
local BAR_VERSION = 2
function Style.Bar(parent, height, spark)
	local bar = WC.ChildFrame("Frame", parent, true)
	bar:SetHeight(height)
	local inset, ends, cap = height * 5 / 32, height * 8 / 32, height / 2
	local fill = WC.ChildFrame("StatusBar", bar, true)
	fill:SetPoint("TOPLEFT", ends, -inset)
	fill:SetPoint("BOTTOMRIGHT", -ends, inset)
	fill:SetStatusBarTexture(BAR_ART .. "Fill-Silk-" .. BAR_VERSION)
	fill:SetStatusBarColor(0.78, 0.62, 0.32, 1)
	local bed = fill:CreateTexture(nil, "BACKGROUND")
	bed:SetAllPoints()
	bed:SetTexture(BAR_ART .. "Bed-" .. BAR_VERSION)
	local over = WC.ChildFrame("Frame", bar, true)
	over:SetAllPoints()
	over:SetFrameLevel(fill:GetFrameLevel() + 2)
	local left = over:CreateTexture(nil, "ARTWORK")
	left:SetTexture(BAR_ART .. "Frame-Cut-Left-" .. BAR_VERSION)
	left:SetPoint("TOPLEFT") left:SetPoint("BOTTOMLEFT") left:SetWidth(cap)
	local right = over:CreateTexture(nil, "ARTWORK")
	right:SetTexture(BAR_ART .. "Frame-Cut-Right-" .. BAR_VERSION)
	right:SetPoint("TOPRIGHT") right:SetPoint("BOTTOMRIGHT") right:SetWidth(cap)
	local mid = over:CreateTexture(nil, "ARTWORK")
	mid:SetTexture(BAR_ART .. "Frame-Cut-Mid-" .. BAR_VERSION)
	mid:SetPoint("TOPLEFT", left, "TOPRIGHT") mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
	bar.fill, bar.over = fill, over
	local glow
	if spark then
		glow = fill:CreateTexture(nil, "OVERLAY")
		glow:SetTexture(BAR_ART .. "Spark-" .. BAR_VERSION)
		glow:SetBlendMode("ADD")
		local tall = height - 2 * inset
		glow:SetSize(tall, tall)
		glow:SetPoint("CENTER", fill:GetStatusBarTexture(), "RIGHT")
		glow:Hide()
	end
	-- bar:Value(v, most): the fill at v of most, the spark lit while it is part way
	function bar:Value(v, most)
		fill:SetMinMaxValues(0, most)
		fill:SetValue(v)
		if glow then glow:SetShown(v > 0 and v < most) end
	end
	return bar
end
-- A progress bar: a bronze-tinted Style.Bar with its spark, its words centred over it (the
-- Compendium's wait for the journal, a tool page's scan). Style.Progress(parent)
-- -> bar (a frame 20 high, placed by its maker); bar:Set(done, total, words). The fill is a deep
-- bronze, so its light words stay legible on the bright Silk fill (the player, 2026-12-04).
-- bar:End(gone): the wait it showed is over: the bar full ("100%") for END_HOLD seconds, faded over
-- END_FADE, then hidden and gone() called; a Set meanwhile is a new wait and keeps it. A wait whose
-- last stage began and ended inside one draw left the bar at its last value (2/3) and hid it: its end
-- was never seen (2026-12-09). bar.ending while it ends.
local PROGRESS = { 0.46, 0.36, 0.21 }
local END_HOLD, END_FADE = 0.3, 0.2
function Style.Progress(parent)
	local bar = Style.Bar(parent, 20, true)
	bar.fill:SetStatusBarColor(unpack(PROGRESS))
	local text = Style.Font(bar.over, Style.FONT.caption)
	text:SetPoint("CENTER")
	text:SetJustifyH("CENTER")
	bar.text = text
	local motion, fade, gone
	local function reset()
		if not bar.ending then return end
		bar.ending, gone, fade = nil, nil, nil
		motion:Release(bar)
		bar:SetAlpha(1)
	end
	local function commit()
		if fade then bar:SetAlpha(fade:Get()) end
	end
	local function ended()
		local notify = gone
		reset()
		bar:Hide()
		if notify then notify() end
	end
	function bar:Set(done, total, words)
		if self.ending then reset(); motion:Flush() end
		local clamped, denom = math.min(done, total), math.max(1, total)
		self:Value(clamped, denom)
		self.value, self.words = clamped / denom, words or ""
		text:SetText(self.words)
	end
	function bar:End(callback)
		reset()
		self:Value(1, 1)
		self.value, self.words = 1, "100%"
		text:SetText("100%")
		self.ending, gone = true, callback
		motion = motion or WC.Motion.Group(self, {onCommit=commit})
		fade = motion:Track({binding=motion:Bind(self, {}), value=1, curve="linear",
			delay=END_HOLD, duration=END_FADE, onSettle=ended})
		fade:To(0)
		motion:Flush()
	end
	return bar
end

-- Header service indicators at the left end of every tab's title bar (Chat, Compendium, Errands,
-- Counter, Settings), starting at HEAD_PAD before the back chevron, title and breadcrumbs: Core
-- owns the registry and the drawing part; service addons register their own with
-- Style.HeadIndicator({ key, icon (or fn() -> icon), atlas, state = fn() -> lit, marked, order }) and call
-- Style.RedrawHeadIndicators() when their state changes. Lit shows the icon in colour with a gold
-- hairframe; dim uses Style.IconDim (desaturated, grey); marked shows Style.NEW_MARK (Blizzard's
-- notification dot) at the icon's top right, lit or dim alike. Textures only: never a cursor stop,
-- no hover, no click, and zero frames created while drawing.
do
	local headKept = WC.Kept("StyleHeadIndicators")
	headKept.registered, headKept.bars = headKept.registered or {}, headKept.bars or {}
	local registered, bars = headKept.registered, headKept.bars
	function Style.RedrawHeadIndicators()
		for _, bar in ipairs(bars) do bar:Refresh() end
	end
	function Style.HeadIndicator(def)
		local replaced = false
		for i, existing in ipairs(registered) do
			if existing.key == def.key then
				def._seq = existing._seq
				registered[i] = def
				replaced = true
				break
			end
		end
		if not replaced then
			def._seq = #registered + 1
			registered[#registered + 1] = def
		end
		table.sort(registered, function(a, b)
			local oa, ob = a.order or 1000, b.order or 1000
			if oa ~= ob then return oa < ob end
			return (a._seq or 0) < (b._seq or 0)
		end)
		Style.RedrawHeadIndicators()
	end
	function Style.HeadIndicators(head, onChange)
		local bar = { head = head, items = {}, onChange = onChange, room = 0 }
		local slots = {}
		function bar:Room()
			local n = #registered
			if n == 0 then return 0 end
			return n * Style.HEAD_IND_SIZE + (n - 1) * Style.HEAD_IND_GAP + Style.HEAD_IND_PAD
		end
		function bar:Draw()
			local n = #registered
			local size, gap = Style.HEAD_IND_SIZE, Style.HEAD_IND_GAP
			for i = 1, n do
				local def = registered[i]
				local t = slots[i]
				if not t then
					t = head:CreateTexture(nil, "ARTWORK")
					t.mark = head:CreateTexture(nil, "OVERLAY", nil, 7)
					t.mark:SetAtlas(Style.NEW_MARK)
					t.mark:SetSize(9, 9)
					t.mark:Hide()
					slots[i] = t
				end
				local ok, on, marked = pcall(def.state)
				on = ok and on and true or false
				marked = ok and marked and true or false
				local icon = def.icon
				if type(icon) == "function" then
					local got, said = pcall(icon)
					icon = got and said or nil
				end
				local offset = Style.HEAD_PAD + (i - 1) * (size + gap) + size / 2
				t:ClearAllPoints()
				t:SetPoint("CENTER", head, "LEFT", offset, 0)
				Style.Icon(head, t, icon, def.atlas and true or false, size)
				Style.IconDim(t, not on)
				t.lit = t.lit or Style.Hairframe(head, t, Style.GOLD, true)
				t.lit:SetShown(on)
				if t.line then t.line:SetShown(not on) end
				t.mark:ClearAllPoints()
				t.mark:SetPoint("CENTER", t, "TOPRIGHT", -1, -1)
				t.mark:SetShown(marked)
				self.items[i] = { key = def.key, tex = t, lit = t.lit, mark = t.mark,
					on = on, marked = marked, offset = offset, size = size }
			end
			for i = n + 1, #self.items do
				Style.Icon(head, slots[i])
				if slots[i].lit then slots[i].lit:SetShown(false) end
				slots[i].mark:Hide()
				self.items[i] = nil
			end
			self.room = self:Room()
			return self.room
		end
		function bar:Refresh()
			local before = self.room
			local after = self:Draw()
			if self.onChange and after ~= before then self.onChange() end
		end
		bars[#bars + 1] = bar
		bar:Draw()
		return bar
	end
end

-- A place's trail in a header band, the one part the Compendium and every tool page lay: its crumbs
-- (WC.Nav.Fold's: { text, at | place | fold }) from x, the earlier ones Small on the title's baseline,
-- each that names a place a link back to it (the mouse's hover light, its words lit, a click is
-- pick(crumb)); the folded "N more" and the current one (the title face, cut to the room left) are
-- words alone; a ">" between. Never a stop for the controller's cursor (its circle and the back
-- arrow go back). Style.Trail(parent, pick) -> trail: trail:Fits(texts, room) whether those words
-- fit the room; trail:Lay(crumbs, x, room); trail.buttons, each its crumb's (b.text, b.crumb).
function Style.Trail(parent, pick, opts)
	opts = opts or {}
	local trail = { buttons = {} }
	local leafFont = opts.leafFont or Style.FONT.title
	local crumbFont = opts.crumbFont or Style.FONT.caption
	local leafSize = opts.leafSize or Style.SIZE.title
	local crumbSize = opts.crumbSize or Style.SIZE.caption
	local leafColor = opts.leafColor
	local crumbColor = opts.crumbColor
	local sepColor = opts.sepColor
	local rowH = opts.rowH or Style.HEAD_H
	-- Reserve a title-width glyph per crumb and the chevron spacing.
	local sep = opts.sep or 18
	function trail:MinWidth(n)
		return n * leafSize + math.max(0, n - 1) * sep
	end
	local measure = parent:CreateFontString(nil, "OVERLAY", leafFont)
	measure:Hide()
	function trail:Fits(texts, room)
		local w = 0
		for i, t in ipairs(texts) do
			measure:SetFontObject(i == #texts and leafFont or crumbFont)
			measure:SetText(t)
			w = w + measure:GetStringWidth() + (i > 1 and sep or 0)
		end
		return w <= room
	end
	local function crumbButton()
		local b = WC.ChildFrame("Button", parent, true)
		WC.MarkIgnored(b)
		b.text = b:CreateFontString(nil, "OVERLAY", crumbFont)
		b.text:SetWordWrap(false)
		b.sep = parent:CreateFontString(nil, "OVERLAY", crumbFont)
		b:SetScript("OnClick", function(self) if self.crumb then pick(self.crumb) end end)
		b:SetScript("OnEnter", function(self) if self.crumb and WC.Mouse() then self.text:SetTextColor(unpack(Style.BRONZE_LIT)) end end)
		b:SetScript("OnLeave", function(self) self.text:SetTextColor(unpack(self.colour)) end)
		Style.Hover(b)
		return b
	end
	local function link(b, c, last)
		b.crumb = not last and (c.at or c.place or c.back) and c or nil
		Style.Inert(b, b.crumb == nil)
	end
	function trail:Lay(crumbs, x, room)
		-- A list refresh may replace the links without changing a single glyph.
		local same = x == self.x and room == self.room and #crumbs == self.count
		for i, c in ipairs(crumbs) do
			if not same then break end
			local b = self.buttons[i]
			local path, size, flags = b.text:GetFont()
			same = b.label == c.text and b.path == path and b.size == size and b.flags == flags
			if same then link(b, c, i == #crumbs) end
		end
		if same then return end
		self.x, self.room, self.count = x, room, #crumbs
		local maxRight = x + room
		for i = 1, math.max(#crumbs, #self.buttons) do
			local b, c = self.buttons[i], crumbs[i]
			if c then
				if not b then
					b = crumbButton()
					self.buttons[i] = b
				end
				local last = i == #crumbs
				link(b, c, last)
				b.text:SetFontObject(last and leafFont or crumbFont)
				local col = last and leafColor or crumbColor
				if col then
					b.text:SetTextColor(col[1], col[2], col[3], col[4] or 1)
				end
				b.colour = { b.text:GetTextColor() }
				b.text:SetWidth(0)
				b.text:SetText(c.text)
				b.label = c.text
				b.path, b.size, b.flags = b.text:GetFont()
				local drop = opts.leafFont
					and (last and 0 or -math.floor((leafSize - crumbSize) * 0.35 + 0.5))
					or (last and Style.HeadLine() or Style.HeadLine(Style.SIZE.caption))
				b.text:ClearAllPoints()
				b.text:SetPoint("LEFT", 0, drop)
				local w = math.max(8, b.text:GetStringWidth())
				local remaining = #crumbs - i
				local limit = maxRight - x - remaining * (leafSize + sep)
				if w > limit then
					w = math.max(1, limit)
					b.text:SetWidth(w)
				end
				b:SetSize(w, rowH)
				b:ClearAllPoints()
				b:SetPoint("LEFT", parent, "LEFT", x, 0)
				b:Show()
				x = x + w
				if not last then
					b.sep:SetFontObject(crumbFont)
					if sepColor then b.sep:SetTextColor(sepColor[1], sepColor[2], sepColor[3], sepColor[4] or 1) end
					b.sep:SetText(">")
					b.sep:SetJustifyH("CENTER")
					b.sep:SetWidth(sep)
					b.sep:ClearAllPoints()
					b.sep:SetPoint("LEFT", parent, "LEFT", x, drop)
					b.sep:Show()
					x = x + sep
				else
					b.sep:Hide()
				end
			elseif b then
				b:Hide()
				b.sep:Hide()
			end
		end
	end
	return trail
end

local function controlFont(name, colour)
	local f = _G[name] or CreateFont(name)
	f:CopyFontObject(_G[Style.FONT.row])
	f:SetTextColor(unpack(colour))
	return f
end
local BUTTON_FONT = controlFont("WowCompanionButtonFont", Style.BRONZE)
local BUTTON_FONT_OFF = controlFont("WowCompanionButtonFontOff", Style.DIM)
-- A button of ours (tools/art/make_button_art.py):
-- a slab of the dark stone with cut corners and a faceted bevel in a bark rim,
-- its word in bronze, as wide as its word (button:SetLabel(text)). Under the
-- cursor it stays dark and lights round it: the focus glow outside, the rim
-- and the word a brighter bronze (button:SetLit(on) for a row that holds the
-- cursor for it); pressed, its face and word sink; unavailable, greyed. The art
-- is 160 x 36 with the 128 x 28 body in its middle, cut in three so the ends
-- keep their cuts and the middle stretches.
local BUTTON_VERSION = 1 -- make_button_art.py's VERSION
local BUTTON_SLICES = { { 0, 28 }, { 28, 132 }, { 132, 160 } }
function Style.Button(parent)
	return Style.ButtonLook(WC.ChildFrame("Button", parent, false))
end
-- Our button's look and manners on any button b (secure ones too, made before
-- their window): Style.Button's. b:SetLabel(text, also): as wide as its word, or as the wider of its
-- word and `also`, a word it changes to (Show heat, Hide heat: "a button can't change
-- size when the text changes", the player, 2026-12-06).
function Style.ButtonLook(b)
	b:SetSize(128, 28)
	local parts = {}
	for i, cut in ipairs(BUTTON_SLICES) do
		local t = b:CreateTexture(nil, "BACKGROUND")
		t:SetTexCoord(cut[1] / 160, cut[2] / 160, 0, 1)
		t:SetPoint("TOP", 0, 4)
		t:SetPoint("BOTTOM", 0, -4)
		parts[i] = t
	end
	parts[1]:SetWidth(28)
	parts[1]:SetPoint("LEFT", -16, 0)
	parts[3]:SetWidth(28)
	parts[3]:SetPoint("RIGHT", 16, 0)
	parts[2]:SetPoint("LEFT", parts[1], "RIGHT")
	parts[2]:SetPoint("RIGHT", parts[3], "LEFT")
	local word = b:CreateFontString(nil, "OVERLAY")
	b:SetFontString(word)
	b:SetNormalFontObject(BUTTON_FONT)
	b:SetDisabledFontObject(BUTTON_FONT_OFF)
	local over, held, lit = false, false, false
	local function paint()
		local on = b:IsEnabled()
		local state = on and (held and "Pushed" or (over or lit) and "Lit") or "Rest"
		for _, t in ipairs(parts) do
			t:SetTexture(Style.ART .. "Button-" .. state .. "-" .. BUTTON_VERSION)
			t:SetDesaturated(not on)
		end
		word:SetPoint("CENTER", 0, held and 0 or 1)
		if on then word:SetTextColor(unpack((over or lit) and Style.BRONZE_LIT or Style.BRONZE)) end
	end
	b:HookScript("OnEnter", function() over = true paint() end)
	b:HookScript("OnLeave", function() over, held = false, false paint() end)
	b:HookScript("OnMouseDown", function() held = true paint() end)
	b:HookScript("OnMouseUp", function() held = false paint() end)
	b:HookScript("OnEnable", paint)
	b:HookScript("OnDisable", paint)
	function b:SetLit(on)
		lit = on
		paint()
	end
	function b:SetLabel(text, also)
		local wide = 0
		if also then
			self:SetText(also)
			wide = word:GetStringWidth()
		end
		self:SetText(text)
		self:SetWidth(math.max(wide, word:GetStringWidth()) + 2 * 16 + 16)
	end
	paint()
	return b
end

-- A field to type in, set into the page (the box of the mock the player circled, "search box kinda
-- sexy", which was three of our own materials): the darker stone sunk FIELD_IN under its row's top
-- and over its foot, a soft shadow inside its top and left, the bark rim round it, a search's lens at
-- its right. Its word is its owner's: Style.FIELD_HINT while it only says what the field is for.
-- Under the cursor the field itself is lit, never a lamp laid in it: the same rim added over
-- itself, the inside lifted (measured in game: rim 60-96 to 115-183, inside 11 to 32).
-- Style.Field(owner) -> field; field:SetShown(on), field:Lit(on), field:SetLens(on) (shown unless said).
Style.FIELD_HINT = { 0.5, 0.5, 0.5 }
local FIELD_IN = 3
function Style.Field(owner)
	local field = { all = {}, lit = {} }
	local function keep(t, lit)
		local list = lit and field.lit or field.all
		list[#list + 1] = t
		return t
	end
	local stone = keep(owner:CreateTexture(nil, "BACKGROUND", nil, 2))
	Style.Stone(stone, "you", 0.6)
	stone:SetPoint("TOPLEFT", 0, -FIELD_IN)
	stone:SetPoint("BOTTOMRIGHT", 0, FIELD_IN)
	local top = keep(Style.Unsnapped(owner:CreateTexture(nil, "BACKGROUND", nil, 3)))
	top:SetTexture([[Interface\Common\ShadowOverlay-Top]], "CLAMP", "CLAMP")
	top:SetPoint("TOPLEFT", stone)
	top:SetPoint("TOPRIGHT", stone)
	top:SetHeight(12)
	top:SetAlpha(0.7)
	local left = keep(Style.Unsnapped(owner:CreateTexture(nil, "BACKGROUND", nil, 3)))
	left:SetTexture([[Interface\Common\ShadowOverlay-Left]], "CLAMP", "CLAMP")
	left:SetPoint("TOPLEFT", stone)
	left:SetPoint("BOTTOMLEFT", stone)
	left:SetWidth(12)
	left:SetAlpha(0.7)
	-- the rim's line on the stone's edge (its art is drawn 4 round the box it is given)
	for _, t in ipairs(Style.BarkRim(owner, 1, FIELD_IN + 1, 1, FIELD_IN + 1)) do keep(Style.Unsnapped(t)) end
	for _, t in ipairs(Style.BarkRim(owner, 1, FIELD_IN + 1, 1, FIELD_IN + 1)) do
		keep(Style.Unsnapped(t), true)
		t:SetBlendMode("ADD")
		t:SetDrawLayer("BORDER", 2)
		t:SetAlpha(0.9)
	end
	local lift = keep(owner:CreateTexture(nil, "BACKGROUND", nil, 4), true)
	lift:SetColorTexture(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3], 0.10)
	lift:SetBlendMode("ADD")
	lift:SetPoint("TOPLEFT", stone, 1, -1)
	lift:SetPoint("BOTTOMRIGHT", stone, -1, 1)
	local lens = keep(owner:CreateTexture(nil, "OVERLAY"))
	lens:SetSize(13, 13)
	lens:SetPoint("RIGHT", -9, 0)
	lens:SetAtlas("common-search-magnifyingglass")
	local shown, lit, hasLens, dimmed = true, false, true, false
	local function paint()
		for _, t in ipairs(field.all) do
			t:SetShown(shown)
			t:SetDesaturated(dimmed)
		end
		for _, t in ipairs(field.lit) do t:SetShown(shown and lit and not dimmed) end
		local a = dimmed and 0.45 or 1
		stone:SetAlpha(a)
		top:SetAlpha(0.7 * a)
		left:SetAlpha(0.7 * a)
		for i = 4, #field.all - 1 do field.all[i]:SetAlpha(a) end
		lens:SetAlpha(hasLens and a or 0)
		if dimmed then lens:SetVertexColor(0.5, 0.5, 0.5)
		elseif lit then lens:SetVertexColor(1, 0.9, 0.6)
		else lens:SetVertexColor(1, 1, 1) end
	end
	-- each painted only when it changes (its textures are its own: a list's every row lit or unlit at
	-- each paint set them all again, 700,000 calls in a window test's world)
	function field:SetShown(on)
		on = on and true or false
		if on == shown then return end
		shown = on
		paint()
	end
	-- the magnifier is a search's alone (a To or a Subject is typed, never searched)
	function field:SetLens(on)
		on = on and true or false
		if on == hasLens then return end
		hasLens = on
		paint()
	end
	function field:Lit(on)
		on = on and true or false
		if on == lit then return end
		lit = on
		paint()
	end
	function field:SetDim(on)
		on = on and true or false
		if on == dimmed then return end
		dimmed = on
		paint()
	end
	paint()
	return field
end

-- The box a search field's row becomes while it is typed in (the Compendium's, Buying's): an edit
-- box of ours with no art of its own (the row's sunk field is its box: Blizzard's input box drew a
-- second border inside it, over the row's word), its words in the Body face exactly where the
-- row's own word stands, which it hides while it is shown. UIParent's, never a child of the
-- protected window. Style.FieldBox(name) -> box; box:Over(row, word, right): over row, in place
-- of its font string word, ending right short of the row's right edge.
-- A sum of money as its three coins side by side, to set coin by coin (the player, 2026-12-05: the
-- coin is where the number stands, never a way of writing it, and never three rows for one value):
-- gold, silver, copper, each a sunk cell in the field's bark rim holding its number and its coin;
-- the chosen coin is the same cell, lit, its number gold. Style.MoneyField(parent) -> field, its
-- right edge the anchor; field:Set(copper, active) (active 1 gold, 2 silver, 3 copper, nil none);
-- field.cells[i] (a button: .n its number, .icon its coin); field.onCell(i) at a click on a cell,
-- field.onWheel(i, dir) at the mouse's wheel over one.
local MONEY_COINS = { { [[Interface\MoneyFrame\UI-GoldIcon]], 84 }, { [[Interface\MoneyFrame\UI-SilverIcon]], 62 },
	{ [[Interface\MoneyFrame\UI-CopperIcon]], 62 } }
-- one cell of a field: sunk, in the bark rim, its number at its right (before its coin when it has one)
local FIELD_ARROW = 12
Style.FIELD_ARROW = FIELD_ARROW -- a stepped cell's arrow left and right of it, 3 from its side
local function fieldCell(parent, width, icon)
	local c = WC.ChildFrame("Button", parent, false)
	c:SetSize(width, 26)
		Style.RowPressed(c)
	c.back = c:CreateTexture(nil, "BACKGROUND")
	c.back:SetAllPoints()
	c.back:SetColorTexture(0, 0, 0, 0.45)
	c.rim = WC.ChildFrame("Frame", c, true)
	c.rim:SetAllPoints()
	c.rimArt = Style.BarkRim(c.rim, -1, -1, -1, -1)
	-- the value under the cursor (a stepped value's own state: typography.md): its number gold
	-- between lit arrows, its rim lit; never a fill behind the number. across: the arrows left
	-- and right of the cell (the d-pad's left and right step it), else inside its left end, up and
	-- down (a coin of a money field: left and right pick the coin)
	c.arrows = {}
	for i = 1, 2 do
		local a = c:CreateTexture(nil, "OVERLAY")
		a:SetAtlas("uitools-icon-chevron-right")
		a:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3])
		a:Hide()
		c.arrows[i] = a
	end
	function c:SetStepped(on, across, pointed)
		-- Preserve the controller value; a pointer never moves the editor's active coin.
		if WC.Mouse() then
			if pointed == nil then pointed = GetMouseFoci()[1] == self end
			on = not self.inert and pointed
		end
		local colour = on and Style.GOLD or self.rest or Style.BRONZE
		self.n:SetTextColor(colour[1], colour[2], colour[3])
		for _, t in ipairs(self.rimArt) do
			if on then t:SetVertexColor(1.5, 1.25, 0.8) else t:SetVertexColor(1, 1, 1) end
		end
		local first, second = self.arrows[1], self.arrows[2]
		first:SetShown(on and true or false)
		second:SetShown(on and true or false)
		if not on then return end
		first:ClearAllPoints()
		second:ClearAllPoints()
		if across then
			first:SetSize(FIELD_ARROW, FIELD_ARROW)
			second:SetSize(FIELD_ARROW, FIELD_ARROW)
			first:SetRotation(math.pi)
			second:SetRotation(0)
			first:SetPoint("RIGHT", self, "LEFT", -3, 0)
			second:SetPoint("LEFT", self, "RIGHT", 3, 0)
		else
			first:SetSize(9, 9)
			second:SetSize(9, 9)
			first:SetRotation(math.pi / 2)
			second:SetRotation(-math.pi / 2)
			first:SetPoint("CENTER", self, "LEFT", 9, 5)
			second:SetPoint("CENTER", self, "LEFT", 9, -5)
		end
	end
	c.n = Style.Font(c, Style.FONT.row)
	c.n:SetJustifyH("RIGHT")
	c.n:SetPoint("LEFT", 6, 0)
	if icon then
		c.icon = c:CreateTexture(nil, "ARTWORK")
		c.icon:SetSize(14, 14)
		c.icon:SetPoint("RIGHT", -6, 0)
		c.icon:SetTexture(icon)
		c.n:SetPoint("RIGHT", c.icon, "LEFT", -4, 0)
	else
		c.n:SetPoint("RIGHT", -8, 0)
	end
	-- Enter/leave are immediate; a repaint also handles a stationary pointer after a scroll.
	c:SetScript("OnEnter", function() if WC.Mouse() and not c.inert then c:SetStepped(false, not icon, true) end end)
	c:SetScript("OnLeave", function() if WC.Mouse() and not c.inert then c:SetStepped(false, not icon, false) end end)
	c:EnableMouseWheel(true)
	return c
end
-- A number to set, in one such cell (a Buy page's and a Sell page's quantity): Style.NumberField(parent)
-- -> its cell (a button: .n its number); cell.onClick() at a click, cell.onWheel(dir) at the wheel.
function Style.NumberField(parent)
	local c = fieldCell(parent, 76)
	c.rest = Style.BRONZE_LIT
	c.n:SetTextColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3])
	c:SetScript("OnClick", function() if c.onClick then c.onClick() end end)
	c:SetScript("OnMouseWheel", function(_, dir) WC.Input() if c.onWheel then c.onWheel(dir) end end)
	return c
end
function Style.MoneyField(parent)
	local f = WC.ChildFrame("Frame", parent, true)
	f:SetHeight(26)
	f.cells = {}
	local x = 0
	for i = #MONEY_COINS, 1, -1 do
		local c = fieldCell(f, MONEY_COINS[i][2], MONEY_COINS[i][1])
		c:SetPoint("RIGHT", f, "RIGHT", -x, 0)
		x = x + MONEY_COINS[i][2] + 4
		c:SetScript("OnClick", function() if f.onCell then f.onCell(i) end end)
		c:SetScript("OnMouseWheel", function(_, dir) WC.Input() if f.onWheel then f.onWheel(i, dir) end end)
		f.cells[i] = c
	end
	f:SetWidth(x - 4)
	function f:Set(copper, active)
		local parts = { math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100 }
		for i, c in ipairs(self.cells) do
			c.n:SetText(tostring(parts[i]))
			c:SetStepped(i == active, false)
		end
	end
	return f
end

-- A grid of item slots, Blizzard's Send tab's attachments (MailFrame.xml's SendMailAttachment): each a
-- slot of their empty-slot art (Interface\Buttons\UI-Slot-Background) holding its item's icon and its
-- count in NumberFontNormal at its bottom right, Blizzard's item highlight while lit; as many to a line
-- as the width holds, at most Blizzard's seven. Each slot is one stop of the row's own (the row's grid:
-- the d-pad walks the slots, ToolPage's item.grid). Style.SlotGrid(parent) -> grid; grid:Set(items,
-- active) (items: { { icon, count } or false, ... }, active the slot lit or nil); grid.onCell(i) at a
-- click on slot i, a drag begun from it or a drop on it (Blizzard's slot takes all three as its click;
-- none while the row is dim, grid.inert, nor without the mouse); grid.token(i) the terms a click
-- began on, nil while the slot takes none (read again as it ends: a click whose terms changed does nothing);
-- grid.aLine how many it lays to a line; Style.SlotGridHeight(n, width) its height for
-- n slots in width.
local SLOT, SLOT_GAP, SLOTS_A_LINE = 36, 5, 7
Style.SLOT_PAD = 6
local function slotsALine(width) return math.max(1, math.min(SLOTS_A_LINE, math.floor((width + SLOT_GAP) / (SLOT + SLOT_GAP)))) end
function Style.SlotGridHeight(n, width)
	local lines = math.ceil(n / slotsALine(width))
	return lines * SLOT + (lines - 1) * SLOT_GAP
end
function Style.SlotGrid(parent)
	-- made as a row is filled: no frame of a built window is made with a parent (WC.ChildFrame)
	local grid = WC.ChildFrame("Frame", parent, true)
	grid.cells = {}
	local function light(c, i, pointed)
		local on = i == grid.active
		if WC.Mouse() then on = pointed and grid.onCell and (grid.items[i] or CursorHasItem()) end
		c.lit:SetShown(not grid.inert and not not on)
	end
	local function cell(i)
		local c = grid.cells[i]
		if c then return c end
		c = WC.ChildFrame("Button", grid, true)
		c:SetSize(SLOT, SLOT)
		c.back = c:CreateTexture(nil, "BACKGROUND")
		c.back:SetTexture([[Interface\Buttons\UI-Slot-Background]])
		c.back:SetTexCoord(0, 0.640625, 0, 0.640625)
		c.back:SetPoint("TOPLEFT", -1, 1)
		c.back:SetSize(SLOT + 2, SLOT + 2)
		c.icon = c:CreateTexture(nil, "ARTWORK")
		c.icon:SetPoint("TOPLEFT", 2, -2)
		c.icon:SetPoint("BOTTOMRIGHT", -2, 2)
		c.count = c:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
		c.count:SetJustifyH("RIGHT")
		c.count:SetPoint("BOTTOMRIGHT", -4, 3)
		c.lit = c:CreateTexture(nil, "OVERLAY")
		c.lit:SetTexture([[Interface\Buttons\ButtonHilight-Square]])
		c.lit:SetBlendMode("ADD")
		c.lit:SetAllPoints()
		local function token()
			return grid.token and not grid.inert and WC.Mouse() and c:IsVisible() and grid.token(i) or nil
		end
		local function disarm() c.down, c.drop = nil, nil end
		c:SetScript("OnEnter", function() c.drop = token(); light(c, i, true) end)
		c:SetScript("OnLeave", function() disarm(); light(c, i, false) end)
		c:SetScript("OnHide", disarm)
		c:SetScript("OnMouseDown", function(_, button) c.down = button == "LeftButton" and token() or nil end)
		local function press(terms)
			disarm()
			if terms and terms == token() then grid.onCell(i) end
			if c:IsMouseOver() then c.drop = token() end
		end
		c:SetScript("OnClick", function(_, button) if button == "LeftButton" then press(c.down) end end)
		c:RegisterForDrag("LeftButton")
		c:SetScript("OnDragStart", function() press(c.down) end)
		c:SetScript("OnReceiveDrag", function() if CursorHasItem() then press(c.drop) end end)
		grid.cells[i] = c
		return c
	end
	function grid:Paint(dim)
		self.inert = dim
		local over = WC.Mouse() and GetMouseFoci()[1]
		for i = 1, self.cells.used or 0 do
			local c = self.cells[i]
			c.icon:SetDesaturated(dim)
			light(c, i, over == c)
		end
	end
	function grid:Set(items, active)
		self.items, self.active = items, active
		self:Lay()
	end
	function grid:Lay()
		local items = self.items or {}
		local a = slotsALine(self:GetWidth())
		self.aLine = a
		local over = WC.Mouse() and GetMouseFoci()[1]
		for i, it in ipairs(items) do
			local c = cell(i)
			c:ClearAllPoints()
			c:SetPoint("TOPLEFT", ((i - 1) % a) * (SLOT + SLOT_GAP), -math.floor((i - 1) / a) * (SLOT + SLOT_GAP))
			c.icon:SetTexture(it and it.icon or nil)
			c.icon:SetDesaturated(self.inert == true)
			c.icon:SetShown(it and it.icon ~= nil or false)
			c.count:SetText(it and it.count and it.count > 1 and tostring(it.count) or "")
			light(c, i, over == c)
			c:Show()
		end
		Style.HideUnused(self.cells, #items)
		self:SetHeight(Style.SlotGridHeight(#items, self:GetWidth()))
	end
	grid:SetScript("OnSizeChanged", function(self) if self.items then self:Lay() end end)
	return grid
end

function Style.FieldBox(name)
	local box = CreateFrame("EditBox", name, UIParent)
	box:SetFontObject(_G[Style.FONT.row])
	box:SetAutoFocus(false)
	box:Hide()
	function box:Over(row, word, right)
		if self.covers then self.covers:SetAlpha(1) end
		self.covers = word
		word:SetAlpha(0)
		self:ClearAllPoints()
		self:SetPoint("LEFT", word, "LEFT", 0, 0)
		self:SetPoint("RIGHT", row, "RIGHT", -right, 0)
		self:SetHeight(24)
	end
	-- over one cell of a money field (Style.MoneyField), in place of its number
	function box:OverCell(cell)
		if self.covers then self.covers:SetAlpha(1) end
		self.covers = cell.n
		cell.n:SetAlpha(0)
		self:ClearAllPoints()
		self:SetPoint("LEFT", cell, "LEFT", 6, 0)
		if cell.icon then self:SetPoint("RIGHT", cell.icon, "LEFT", -4, 0) else self:SetPoint("RIGHT", cell, "RIGHT", -8, 0) end
		self:SetHeight(24)
	end
	box:HookScript("OnHide", function(self)
		if self.covers then self.covers:SetAlpha(1) end
		self.covers = nil
	end)
	return box
end

-- A text area to type in (the player, 2026-12-06: a mail's body, "textarea please"): the field box's
-- kind over a row several lines tall (a row's `area`, Style.AREA_LINES of the row face), its words
-- wrapping, Enter a new line, scrolling within its height to keep the cursor in view. UIParent's,
-- never a child of the protected window (Simple Controller: Keyboard names it safe).
-- Style.AreaBox(name) -> box (an EditBox, multi-line, in its own scroll frame box.scroll);
-- box:Over(row, word) over the row's words, as wide as they wrap, down to the row's foot less its pad.
-- Enter is a new line on a keyboard; the controller keyboard has no new line (its Done lets go).
Style.AREA_LINES = 4
function Style.AreaBox(name)
	local scroll = CreateFrame("ScrollFrame", nil, UIParent)
	local box = CreateFrame("EditBox", name, scroll)
	box:SetFontObject(_G[Style.FONT.row])
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	scroll:SetScrollChild(box)
	scroll:Hide()
	box:Hide()
	box.scroll = scroll
	-- the cursor kept in view: the frame scrolled to the line it is on (its view as Over measured it: a
	-- height from two anchors resolves only at the next layout)
	box:SetScript("OnCursorChanged", function(self, _, y, _, h)
		local top, view = -y, self.view or scroll:GetHeight()
		if top < scroll:GetVerticalScroll() then scroll:SetVerticalScroll(top)
		elseif top + h > scroll:GetVerticalScroll() + view then scroll:SetVerticalScroll(top + h - view) end
	end)
	function box:Over(row, word)
		if self.covers then self.covers:SetAlpha(1) end
		self.covers = word
		word:SetAlpha(0)
		local width = math.max(40, word:GetWidth())
		self.view = math.max(1, (word:GetTop() or 0) - (row:GetBottom() or 0) - Style.PANEL_PAD)
		scroll:ClearAllPoints()
		scroll:SetPoint("TOPLEFT", word, "TOPLEFT", 0, 0)
		scroll:SetSize(width, self.view)
		self:SetWidth(width)
		scroll:SetVerticalScroll(0)
	end
	-- shown and hidden as one with its scroll frame
	function box:Open() scroll:Show() self:Show() end
	function box:Shut() self:Hide() scroll:Hide() end
	box:HookScript("OnHide", function(self)
		if self.covers then self.covers:SetAlpha(1) end
		self.covers = nil
	end)
	return box
end

-- A press that must be held shows on the thing it acts on (the player, 2026-12-06: "I want a visual
-- that works"; before, only the legend's ring). One part, drawn from the one hold's record and the
-- clock alone, so a repaint or a pooled row changes nothing:
--   holding   warm light spreads from the left, a soft front, the owner's lines warming with it
--   full      "let go": the whole row swells to a soft peak and settles to one even tone from end to
--             end, its name near white (no word, no ornament, no line added)
--   unwind    let go early: the light runs back out
--   spent     let go at full: dark for a beat, the press sent
--   waiting   the page says its answer has not come: a glint runs along the lines
--   landed    the page says it came: one flash that fades
-- A refusal is the row at rest again, its words the page's. Low in strength: at twice this the wash
-- was a khaki slab under the name (measured on a test frame).
-- Style.Charge(owner, onState) -> charge. owner: a row (its lamp's lines carry it). onState(state): the
-- state as it changes (nil at rest), for the owner's own words. charge:Set(hold, wait, landedAt):
-- hold = { at, need, upAt, done, ready } (GetTime's; upAt once let go, done when it had lasted; ready,
-- optional, fn() -> whether what it acts on takes it now: held its time, a hold is "full" only once
-- it does, lit to its end and waiting meanwhile: Style.Held), wait a boolean, landedAt the instant an
-- answer was first seen.
local CHARGE = { wash = { 0.13, 0.092, 0.02 }, gold = { 1, 0.8, 0.32 }, glint = { 0.9, 0.7, 0.3 }, soft = 130,
	unwind = 0.15, spent = 0.35, flash = 0.7, glintW = 150, lap = 1.0,
	-- held its time: one even tone from end to end, come to by a swell (a third over it, 0.12 s up, 0.28 down)
	steady = { 0.19, 0.14, 0.035 }, swell = 0.3, rise = 0.12, fall = 0.28 }
Style.CHARGE_WHITE = { 1, 0.97, 0.9 } -- a name at full and landed: gold to near white
Style.RELEASE = "Release" -- what a hold held its time says where its key is said: the legend (never on its row: "It should not use words", the player, 2026-12-06)
-- a hold held its time and what it acts on ready for it: it may be let go
function Style.Held(hold, now)
	return now - hold.at >= hold.need and (hold.ready == nil or hold.ready() == true)
end
-- Capture the values the player agreed to. Keep revision, expectation and macro
-- separate so neither delimiters nor false/nil can make two offers equivalent.
function Style.Terms(it, press, ident)
	return { ident = ident or it.ident, label = press.words, token = it.mouseToken,
		expect = press.expect, macro = press.macro, hold = press.hold, confirm = press.confirm,
		secure = press.secure, noCombat = press.noCombat }
end
function Style.Same(a, b)
	return a and b and a.ident == b.ident and a.label == b.label and a.token == b.token
		and a.expect == b.expect and a.macro == b.macro and a.hold == b.hold
		and a.secure == b.secure and a.noCombat == b.noCombat and a.confirm == b.confirm
		and a.confirmed == b.confirmed and a.disabled == b.disabled
end
local chargeKept = WC.Kept("StyleCharge")
chargeKept.charging = chargeKept.charging or {}
local charging = chargeKept.charging
local chargeDriver = chargeKept.chargeDriver or CreateFrame("Frame")
chargeKept.chargeDriver = chargeDriver
chargeDriver:Hide()
chargeDriver:SetScript("OnUpdate", function(self)
	local now, any = GetTime(), false
	for c in pairs(charging) do
		if c:Draw(now) then any = true else charging[c] = nil end
	end
	if not any then self:Hide() end
end)
function Style.Charge(owner, onState)
	local charge, art = {}, nil
	local function build()
		art = { glints = {} }
		art.wash = owner:CreateTexture(nil, "BACKGROUND", nil, 4)
		art.front = owner:CreateTexture(nil, "BACKGROUND", nil, 4)
		art.even = owner:CreateTexture(nil, "BACKGROUND", nil, 4)
		for _, t in ipairs({ art.wash, art.front, art.even }) do
			t:SetColorTexture(1, 1, 1, 1)
			t:SetBlendMode("ADD")
		end
		-- the whole row, edge to edge and end to end: set in from its top and foot, the stone
		-- showed between the tone and the row's lines, and as a notch where the lines fade at
		-- the row's ends (the player, of the confirmed state on a capture, 2026-12-06)
		art.wash:SetPoint("TOPLEFT")
		art.wash:SetPoint("BOTTOMLEFT")
		-- (inside its container's side lines, as a row's band is: over them it lit them)
		art.even:SetPoint("TOPLEFT", 1, 0)
		art.even:SetPoint("BOTTOMRIGHT", -1, 0)
		art.gold, art.flash = Style.Lamp(owner, 6), Style.Lamp(owner, 7)
		for _, t in ipairs({ art.gold, art.flash }) do t:SetVertexColor(unpack(CHARGE.gold)) end
		for i = 1, 2 do
			local g = owner:CreateTexture(nil, "ARTWORK")
			g:SetColorTexture(1, 1, 1, 1)
			g:SetBlendMode("ADD")
			g:SetWidth(CHARGE.glintW)
			g:SetGradient("HORIZONTAL", CreateColor(CHARGE.glint[1], CHARGE.glint[2], CHARGE.glint[3], 0),
				CreateColor(CHARGE.glint[1], CHARGE.glint[2], CHARGE.glint[3], 0.9))
			art.glints[i] = g
		end
	end
	-- the light as far as p of the owner, at strength k
	local function light(p, k)
		local r, g, b = unpack(CHARGE.wash)
		local w = owner:GetWidth() * p
		art.front:ClearAllPoints()
		if w > CHARGE.soft then
			art.wash:SetWidth(w - CHARGE.soft)
			art.wash:SetVertexColor(r, g, b, k)
			art.wash:Show()
			art.front:SetPoint("TOPLEFT", art.wash, "TOPRIGHT")
			art.front:SetPoint("BOTTOMLEFT", art.wash, "BOTTOMRIGHT")
			art.front:SetWidth(CHARGE.soft)
			art.front:SetGradient("HORIZONTAL", CreateColor(r, g, b, k), CreateColor(r, g, b, 0))
		else
			art.wash:Hide()
			art.front:SetPoint("TOPLEFT")
			art.front:SetPoint("BOTTOMLEFT")
			art.front:SetWidth(math.max(0.01, w))
			art.front:SetGradient("HORIZONTAL", CreateColor(r, g, b, k * w / CHARGE.soft), CreateColor(r, g, b, 0))
		end
		art.front:SetShown(p > 0)
	end
	-- charge:State(now) -> the state, and how far through it
	function charge:State(now)
		local h = self.hold
		if h and not h.upAt then
			local p = math.min(1, (now - h.at) / h.need)
			if p < 1 or not Style.Held(h, now) then return "holding", p end
			-- full from the instant it first was (its time's end, or what it waited on come ready)
			h.fullAt = h.fullAt or (h.ready and now or h.at + h.need)
			return "full", now - h.fullAt
		elseif h and not h.done and now - h.upAt < CHARGE.unwind then
			return "unwind", math.min(1, (h.upAt - h.at) / h.need) * (1 - (now - h.upAt) / CHARGE.unwind)
		elseif h and h.done and now - h.upAt < CHARGE.spent then
			return "spent"
		elseif self.wait then
			return "waiting", (now % CHARGE.lap) / CHARGE.lap
		elseif self.landedAt then
			return "landed", (now - self.landedAt) / CHARGE.flash
		end
	end
	-- how bright the even tone is k seconds after the hold came full, of its steady 1: up to a soft
	-- peak and eased back down
	function charge:Swell(k)
		local function ease(x) x = math.max(0, math.min(1, x)) return x * x * (3 - 2 * x) end
		return 1 + CHARGE.swell * (k < CHARGE.rise and ease(k / CHARGE.rise) or 1 - ease((k - CHARGE.rise) / CHARGE.fall))
	end
	-- drawn as it stands now; true while it moves
	function charge:Draw(now)
		local state, k = self:State(now)
		if state and not art then build() end
		if not art then return false end
		local holding = state == "holding" or state == "unwind"
		local full = state == "full"
		if holding then light(k, 1) else light(0, 1) end
		if not holding then art.wash:Hide() end
		-- held its time: the spreading light is one even tone from end to end, come to by a swell
		-- (the player's pick of three arrivals, 2026-12-06: "C good"; a blink of the whole row, a
		-- crest rolling back and one running the lines were the others)
		if full then
			local lit = self:Swell(k)
			art.even:SetVertexColor(CHARGE.steady[1] * lit, CHARGE.steady[2] * lit, CHARGE.steady[3] * lit, 1)
		end
		art.even:SetShown(full)
		-- the row's own lines as the charge left them: no line added or brightened at full ("lose
		-- the thin bright extra borders in the confirmed state", the player)
		-- the lines' warmth while it is held goes as the tone arrives (left on, the lines stood
		-- brighter at the row's middle than at rest: lines added, on a capture)
		local warm = holding and 0.6 * k * k or full and 0.6 * (1 - math.min(1, k / CHARGE.rise)) or 0
		art.gold:SetShown(warm > 0)
		art.gold:SetAlpha(warm)
		art.flash:SetShown(state == "landed" and k < 1)
		if state == "landed" then art.flash:SetAlpha(math.max(0, 1 - k)) end
		local across = owner:GetWidth() + CHARGE.glintW
		for i, g in ipairs(art.glints) do
			g:SetShown(state == "waiting")
			if state == "waiting" then
				-- within the owner from end to end: it comes in at the left and goes out at the right
				-- on the lamp's lines' own pixels, inside the row's container's side lines
				local hair = Style.Snap(owner, Style.HAIR)
				local line = Style.LampLines(owner)
				local x = k * across - CHARGE.glintW
				local from, to = math.max(hair, x), math.min(owner:GetWidth() - hair, x + CHARGE.glintW)
				g:SetHeight(line)
				g:ClearAllPoints()
				g:SetPoint(i == 1 and "TOPLEFT" or "BOTTOMLEFT", owner, i == 1 and "TOPLEFT" or "BOTTOMLEFT", from, 0)
				g:SetWidth(math.max(0.01, to - from))
			end
		end
		if state ~= self.state then
			self.state = state
			if onState then onState(state) end
		end
		return state ~= nil and not (state == "landed" and k >= 1)
	end
	function charge:Set(hold, wait, landedAt)
		self.hold, self.wait, self.landedAt = hold, wait and true or nil, landedAt
		if self:Draw(GetTime()) then
			charging[self] = true
			chargeDriver:Show()
		end
	end
	return charge
end
