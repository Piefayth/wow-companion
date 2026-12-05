-- Blizzard's own look for our windows (WC.Style), and every page's parts. Only
-- virtual templates are inherited, into frames of ours: the dark dialog border
-- StaticPopups use (DialogTemplates.xml), with plain art if it is missing.
local Style = {}
WC.Style = Style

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
function WowCompanion_Glyph(key)
	-- a key or mouse button: its name as Key Bindings shows it ("Mouse Button 4")
	if not key:find("^PAD") and not key:find("^DIRPAD") then return GetBindingText(key) end
	local atlas, padded = setArt(key)
	if not atlas then return abbreviation(key) end
	local size = padded and math.floor(GLYPH_SIZE * PADDED.scale + 0.5) or GLYPH_SIZE
	return ("|A:%s:%d:%d|a"):format(atlas, size, size)
end

-- A legend band's prompts, every page's (the Compendium's, the tool pages', the Chat's, Settings'):
-- each key's glyph, what it does here in the row face beside it. Blizzard's own prompt
-- (InputPrompts.xml, InputPromptOneIconWithTextTemplate) is a glyph in a 24 box, its words to its
-- right, middles level; the padded art drawn 5 past the box each side. Ours is that: each glyph a
-- texture of its own (never inside the text: there it is neither the size asked nor level with its
-- words), every key from the one set at the one size, the box taking the art's full width so the
-- words never touch it: the size of a glyph in a line of words (GLYPH_SIZE; the art direction, the
-- glyphs at the words' height, the words in NAME_HL). The d-pad's axes are the set's own keys:
-- "DIRPADVERTICAL" (up and down) and "DIRPADHORIZONTAL" (left and right).
-- Style.Legend(foot, left, right) -> legend, its prompts from left in the band, right its room's
-- end; legend:Set({ { key, words }, ... }) -> how wide they are from left; legend.prompts what it shows.
local LEGEND = { box = GLYPH_SIZE, glyph = math.floor(GLYPH_SIZE * PADDED.scale + 0.5), gap = 4, between = 18 }
Style.LEGEND = LEGEND
function Style.Legend(foot, left, right)
	local legend = { prompts = {}, left = left, right = right }
	local arts, labels, said = {}, {}, nil
	-- prompt i's glyph from x: the set's art, else the game's letters; -> its width
	local function glyph(i, key, x)
		local a = arts[i]
		if not a then
			a = { tex = foot:CreateTexture(nil, "ARTWORK"), text = foot:CreateFontString(nil, "OVERLAY", Style.FONT.row) }
			arts[i] = a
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
		a.text:SetPoint("LEFT", foot, "LEFT", x, 0)
		return math.max(LEGEND.box, a.text:GetStringWidth())
	end
	function legend:Set(prompts)
		local parts = {}
		for i, pr in ipairs(prompts) do parts[i] = pr[1] .. " " .. pr[2] end
		local now = table.concat(parts, "|")
		self.prompts = prompts
		if now == said then return self.width end
		said = now
		local x = left
		for i, pr in ipairs(prompts) do
			local label = labels[i]
			if not label then
				label = foot:CreateFontString(nil, "OVERLAY", Style.FONT.row)
				label:SetWordWrap(false)
				labels[i] = label
			end
			x = x + glyph(i, pr[1], x) + LEGEND.gap
			label:SetText(pr[2])
			label:ClearAllPoints()
			label:SetPoint("LEFT", foot, "LEFT", x, 0)
			label:Show()
			x = x + label:GetStringWidth() + LEGEND.between
		end
		for i = #prompts + 1, #labels do
			labels[i]:Hide()
			arts[i].tex:Hide()
			arts[i].text:Hide()
		end
		self.width = #prompts > 0 and x - LEGEND.between - left or 0
		return self.width
	end
	return legend
end

-- A ButtonFrameTemplate window of ours without its portrait. Blizzard's
-- HidePortrait swaps the border, but the controller's focus glow (FrameGlow,
-- FocusEffects.lua) took its shape from the portrait layout when the frame was
-- made: a portrait's corner at the top left, set out past the frame. Its own
-- OnLoad, run again under the portrait-less layout, fits it to the frame.
function Style.NoPortrait(frame)
	if not (ButtonFrameTemplate_HidePortrait and frame.PortraitContainer) then return end
	ButtonFrameTemplate_HidePortrait(frame)
	frame.layoutType = "ButtonFrameTemplateNoPortrait"
	if frame.FrameGlow and frame.FrameGlow.OnLoad then frame.FrameGlow:OnLoad() end
end


-- Our own stone (Art/, made by tools/make_slate.py): a dark, fine-grained
-- slate in two values, the backing of our windows' text; the lighter one under
-- what is read, the darker under what the player does (their turns, the scroll
-- gutter). The game keeps a texture it has loaded for
-- the session under its path, so a changed file needs a new name to show
-- without a restart: each version gets its own names (make_slate.py reads
-- this number).
local STONE_VERSION = 6
local ART = [[Interface\AddOns\WowCompanion\Art\]]
Style.STONE = {
	you = ART .. "Slate-" .. STONE_VERSION,
	claude = ART .. "SlateLight-" .. STONE_VERSION,
}
-- The vine dividers, every window's (tools/make_scrollbar_art.py, rule_pieces):
-- three weights, "Thin", "" (medium, the chat's) and "Thick"; pieces Left,
-- Mid (repeated, WC.Style.Run), Right, 32 x 16 (Mid 64); Top, VMid (repeated), Bottom,
-- 16 x 32. The line runs down each piece's middle; a round end sits 1.2 + its
-- half-width in from a cap's outer edge. Where the thick vine is met at a
-- right angle, a junction (make_scrollbar_art.py, junction) forged as one
-- piece with both vines: ThickTRightBig (two thick vines, a heart of scrolls
-- on the run's far side), ThickTRightFromMedium (a medium vine growing out of
-- the thick, scrolls beside it) and ThickTRightFromMediumPlain (no scrolls),
-- each for a run going down and an arm leaving right.
local VINE_VERSION = 9 -- the generator's VINE_VERSION
function Style.Vine(piece)
	return ART .. "Vine-" .. piece .. "-" .. VINE_VERSION
end
-- A piece of a line drawn in several textures (a vine's ends, its run, a
-- joint), placed where its anchors say, never snapped to the pixel grid: the
-- game snaps each texture's edges on its own, so a 16-unit vine's end and its
-- run landed a pixel apart and every joint showed as a step (measured on the
-- Status spine, 2026-11-12). Blizzard does the same for its nine-slices
-- (NineSliceUtil.DisableSharpening).
function Style.Unsnapped(t)
	t:SetTexelSnappingBias(0)
	t:SetSnapToPixelGrid(false)
	return t
end
-- the same for a button's state textures (a line's arrow cap)
function Style.UnsnappedButton(b)
	for _, t in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b:GetHighlightTexture(), b:GetDisabledTexture() }) do
		Style.Unsnapped(t)
	end
	return b
end
-- A run: the middle of a vine, a groove or a slot between its two ends, a
-- texture of `owner`'s to anchor as any other. Never stretched: its art repeats
-- along its length at the ends' own density (`units`, the art's length in UI
-- units), so the game samples every piece of a line alike. A stretched middle
-- was sampled finer than its ends (the long axis barely minified), and each
-- joint showed as a step in the line's shading. An
-- empty frame on the texture follows its size (WC.ChildFrame: a vine is drawn
-- with the Companion window's lines, in fights too).
function Style.Run(owner, path, vertical, units, layer)
	local t = Style.Unsnapped(owner:CreateTexture(nil, layer or "ARTWORK"))
	if vertical then t:SetTexture(path, "CLAMP", "REPEAT") else t:SetTexture(path, "REPEAT", "CLAMP") end
	local size = WC.ChildFrame("Frame", owner, true)
	size:SetAllPoints(t)
	size:SetScript("OnSizeChanged", function(_, w, h)
		local n = (vertical and h or w) / units
		if vertical then t:SetTexCoord(0, 1, 0, n) else t:SetTexCoord(0, n, 0, 1) end
	end)
	return t
end
-- A vine run through `owner`: across its middle (vertical false, owner 16
-- tall) or down it (owner 16 wide), with a round end at its start and end when
-- asked (none where it runs into a junction). Returns its textures.
function Style.VineLine(owner, weight, vertical, capStart, capEnd)
	weight = weight or ""
	local made = {}
	local function piece(name, w, h)
		local t = Style.Unsnapped(owner:CreateTexture(nil, "ARTWORK"))
		-- clamped: a wrapped edge samples the far edge, and a cap's far edge is
		-- the vine, a grey nub past its round end
		t:SetTexture(Style.Vine(weight .. name), "CLAMP", "CLAMP")
		if w then t:SetWidth(w) end
		if h then t:SetHeight(h) end
		made[#made + 1] = t
		return t
	end
	local first, last, mid
	made.owner = owner
	if vertical then
		first = capStart and piece("Top", 16, 32)
		last = capEnd and piece("Bottom", 16, 32)
		mid = Style.Run(owner, Style.Vine(weight .. "VMid"), true, 64)
		mid:SetWidth(16)
		made[#made + 1] = mid
		if first then first:SetPoint("TOP") end
		if last then last:SetPoint("BOTTOM") end
		mid:SetPoint("TOP", first or owner, first and "BOTTOM" or "TOP")
		mid:SetPoint("BOTTOM", last or owner, last and "TOP" or "BOTTOM")
	else
		first = capStart and piece("Left", 32, 16)
		last = capEnd and piece("Right", 32, 16)
		mid = Style.Run(owner, Style.Vine(weight .. "Mid"), false, 64)
		mid:SetHeight(16)
		made[#made + 1] = mid
		if first then first:SetPoint("LEFT") end
		if last then last:SetPoint("RIGHT") end
		mid:SetPoint("LEFT", first or owner, first and "RIGHT" or "LEFT")
		mid:SetPoint("RIGHT", last or owner, last and "LEFT" or "RIGHT")
	end
	made.last, made.mid = last, mid
	return made
end
-- An across vine's end cap at its right taken off or put back: a label's vine running on into the
-- spine meets it with no cap (every line grows from something and ends in a cap or a joint, the art
-- direction). line: a VineLine made with its end cap.
function Style.VineCap(line, on)
	line.last:SetShown(on)
	line.mid:SetPoint("RIGHT", on and line.last or line.owner, on and "LEFT" or "RIGHT")
end
-- A junction centred on a point of `owner`, square at the size it was drawn
-- for (the art's units), its own stretch of both vines inside it; each kind
-- ornamental, and plain (…Plain) where there is no room for scrollwork
local JOIN_SIZE = { TRightBig = 112, TRightBigPlain = 112, TRightFromMedium = 80, TRightFromMediumPlain = 80 }
function Style.VineJoin(owner, weight, kind, point)
	local t = Style.Unsnapped(owner:CreateTexture(nil, "OVERLAY"))
	t:SetTexture(Style.Vine(weight .. kind), "CLAMP", "CLAMP")
	t:SetSize(JOIN_SIZE[kind], JOIN_SIZE[kind])
	t:SetPoint("CENTER", owner, point)
	return t
end

-- "hold a conversation's chord": both shoulder buttons with no letters, inline
-- in text (tools/make_chord_glyph.py draws it on a 64 x 64 canvas, the version
-- in its name), cut to the rows the bumpers fill so it stands as tall as the
-- other prompt icons and about as wide as the trimmed R3
local CHORD_ROWS = { 14, 52 }
Style.CHORD = ("|T%sChord-6:%d:%d:0:0:64:64:0:64:%d:%d|t"):format(ART, GLYPH_SIZE,
	math.floor(GLYPH_SIZE * 64 / (CHORD_ROWS[2] - CHORD_ROWS[1]) + 0.5), CHORD_ROWS[1], CHORD_ROWS[2])

-- The words of our windows, in washed bronze: a name in a list of choices
-- (NAME, NAME_HL under the cursor, NAME_LIT chosen), what names a setting or
-- a fact (LABEL), a control's value (BRONZE, BRONZE_LIT lit), what is not
-- there yet (DIM).
-- In text, a short word for good or bad, colour-blind safe, and grey detail.
Style.NAME = { 0.78, 0.69, 0.53 }
Style.NAME_HL = { 0.91, 0.84, 0.67 }
Style.NAME_LIT = { 0.98, 0.92, 0.78 }
Style.LABEL = { 0.86, 0.76, 0.56 }
Style.HEAD = { 0.93, 0.85, 0.68 } -- a heading: pale bronze, lighter than LABEL, short of white
Style.BRONZE = { 0.78, 0.66, 0.45 }
Style.BRONZE_LIT = { 0.95, 0.80, 0.53 } -- bronze brightened, never toward white (a button under the cursor)
Style.DIM = { 0.5, 0.5, 0.5 }
Style.WHITE, Style.GREY, Style.GOOD, Style.BAD =
	"|cffffffff", "|cff8c8c8c", "|cff7fd07f", "|cffe0786a"

-- A line of text from the top left, in a font object and an optional colour
function Style.Font(parent, object, colour)
	local fs = parent:CreateFontString(nil, "OVERLAY", object)
	fs:SetJustifyH("LEFT")
	fs:SetJustifyV("TOP")
	if colour then fs:SetTextColor(unpack(colour)) end
	return fs
end

-- A texture tiled with one of the stones; shade darkens it
function Style.Stone(tex, which, shade)
	tex:SetTexture(Style.STONE[which], "REPEAT", "REPEAT")
	tex:SetHorizTile(true)
	tex:SetVertTile(true)
	shade = shade or 1
	tex:SetVertexColor(shade, shade, shade)
end

-- A page of ours (the Companion window's tabs, the settings window) stands
-- PAGE_X, PAGE_Y inside its well, whose floor starts FLOOR in, under the
-- border's inner edge, which fades out over it: a page's wells reach BLEED_X,
-- BLEED_Y past the page, to that floor.
Style.FLOOR = 3
Style.PAGE_X, Style.PAGE_Y = 12, 10
Style.BLEED_X = Style.PAGE_X - Style.FLOOR
Style.BLEED_Y = Style.PAGE_Y - Style.FLOOR
-- A page is sunk wells of stone on the window's rock, the rock showing in a
-- SEAM between them, the thick vine down it (Spine). The darker side's stone
-- darker still (DEEPER), as Settings' section names are.
Style.SEAM, Style.DEEPER = 3, 0.6
local SHADE = 12
-- the rock under a page's wells, out to its well's floor
function Style.PageRock(page)
	local rock = page:CreateTexture(nil, "BACKGROUND", nil, -2)
	rock:SetTexture([[Interface\FrameGeneral\UI-Background-Rock]], "REPEAT", "REPEAT")
	rock:SetHorizTile(true)
	rock:SetVertTile(true)
	rock:SetPoint("TOPLEFT", -Style.BLEED_X, Style.BLEED_Y)
	rock:SetPoint("BOTTOMRIGHT", Style.BLEED_X, -Style.BLEED_Y)
	return rock
end
-- A well of stone on page, sunk by a soft shadow inside its top and left
-- edges (sunk: the sides that have one, by default both), light falling from
-- the top left, no rim. Returns its stone, for the caller to anchor, and its
-- shadows; what lies
-- on the stone under the shadow goes at sublevel 0.
--
-- Raised, it stands up out of the page instead. Nothing is painted on it: its
-- height is told by what is round it, as light from the top left would. The
-- page's lower well beside it takes its shadow over whatever lies
-- there (WC.Style.CastOn, drawn in a frame of the caller's over the lower
-- well's contents and under the vines); its own stone lighter, nearer
-- the light, a faint lit line along its top and left edges. RAISED: the stone's shade;
-- the shadow a 1-wide solid line fading over 12 at half dark.
local RAISED = { shade = 0.8, cast = 1, soft = 12, alpha = 0.5, rim = 0.08 }
-- the shadow along side of stone ("LEFT" or "TOP"): a solid band, then its edge fading
local function paintCast(c)
	local across = c.side == "TOP"
	local solid, fade = c.tex[1], c.tex[2]
	solid:SetPoint("TOPLEFT", c.stone)
	solid:SetPoint(across and "TOPRIGHT" or "BOTTOMLEFT", c.stone)
	solid:SetColorTexture(0, 0, 0, RAISED.alpha)
	fade:SetPoint("TOPLEFT", solid, across and "BOTTOMLEFT" or "TOPRIGHT")
	fade:SetPoint(across and "TOPRIGHT" or "BOTTOMLEFT", solid, across and "BOTTOMRIGHT" or "BOTTOMRIGHT")
	fade:SetColorTexture(1, 1, 1, 1)
	local dark, clear = CreateColor(0, 0, 0, RAISED.alpha), CreateColor(0, 0, 0, 0)
	if across then
		solid:SetHeight(RAISED.cast)
		fade:SetHeight(RAISED.soft)
		fade:SetGradient("VERTICAL", clear, dark)
	else
		solid:SetWidth(RAISED.cast)
		fade:SetWidth(RAISED.soft)
		fade:SetGradient("HORIZONTAL", dark, clear)
	end
end
-- a raised well's shadow along side of the lower well's stone, drawn in over
function Style.CastOn(over, stone, side)
	paintCast({ stone = stone, side = side, tex = { over:CreateTexture(nil, "BACKGROUND"), over:CreateTexture(nil, "BACKGROUND") } })
end
function Style.Well(page, which, shade, raised, sunk)
	local t = page:CreateTexture(nil, "BACKGROUND", nil, -1)
	Style.Stone(t, which, shade)
	if raised then
		t:SetVertexColor(RAISED.shade, RAISED.shade, RAISED.shade)
		for i, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" } }) do
			local line = page:CreateTexture(nil, "BACKGROUND", nil, 2)
			line:SetBlendMode("ADD")
			line:SetPoint(edge[1], t)
			line:SetPoint(edge[2], t)
			if i == 1 then line:SetHeight(1) else line:SetWidth(1) end
			line:SetColorTexture(1, 1, 1, RAISED.rim)
		end
		return t
	end
	local shades = {}
	for _, side in ipairs(sunk or { "Top", "Left" }) do
		local s = page:CreateTexture(nil, "BACKGROUND", nil, 2)
		s:SetTexture([[Interface\Common\ShadowOverlay-]] .. side)
		s:SetAlpha(0.7)
		s:SetPoint("TOPLEFT", t)
		s:SetPoint(side == "Top" and "TOPRIGHT" or "BOTTOMLEFT", t)
		if side == "Top" then s:SetHeight(SHADE) else s:SetWidth(SHADE) end
		shades[#shades + 1] = s
	end
	return t, shades
end
-- The thick vine down page's whole height, centred x from its left (from its
-- right when right), in a frame of owner's (which decides what it is drawn over)
function Style.Spine(owner, page, x, right)
	local side = right and "RIGHT" or "LEFT"
	local spine = CreateFrame("Frame", nil, owner)
	spine:SetWidth(16)
	spine:SetPoint("TOP", page, "TOP" .. side, x, Style.BLEED_Y)
	spine:SetPoint("BOTTOM", page, "BOTTOM" .. side, x, -Style.BLEED_Y)
	Style.VineLine(spine, "Thick", true, true, true)
	return spine
end
-- A page's rules, casts, spine and covers stand over the window's top shadow
-- (Window.lua's page lip, 20 levels over its page well), so the shadow falls
-- on the stone and the rows, never across the vines: frames, lowest first,
-- set from OVER_SHADE over the page each time it shows, as a page shown in
-- another frame has its levels reset.
Style.OVER_SHADE = 25
function Style.OverShade(page, frames)
	local function lift()
		local base = page:GetFrameLevel() + Style.OVER_SHADE
		for i, f in ipairs(frames) do f:SetFrameLevel(base + i - 1) end
	end
	page:HookScript("OnShow", lift)
	lift()
end
-- The covers over a spine's ends where it meets a raised well's top and
-- bottom (tools/make_cover_art.py), in a frame of owner's over the spine;
-- returns it, for the caller to set its level. What else draws a stretch of
-- the spine (a section's joint) stays COVER_CUT short of its ends.
Style.COVER_CUT = 17
function Style.SpineCovers(owner, spine)
	local f = CreateFrame("Frame", nil, owner)
	f:SetAllPoints(spine)
	for _, which in ipairs({ "Top", "Bottom" }) do
		local c = Style.Unsnapped(f:CreateTexture(nil, "OVERLAY"))
		c:SetSize(48, 16)
		c:SetPoint(which:upper(), f, which:upper())
		c:SetTexture(ART .. "Vine-CornerCover" .. which, "CLAMP", "CLAMP")
	end
	return f
end

-- A heading over what follows it, as the Settings page names its sections:
-- in HEAD on the raised dark stone, in the headings' face
function Style.Heading(parent)
	local h = parent:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
	h:SetTextColor(unpack(Style.HEAD))
	return h
end

-- The mouse's hover on a button of ours, as Blizzard's lists and tabs show it:
-- art added over region (default the button) in the HIGHLIGHT layer, which the
-- game draws while the pointer is over the button. Shown with the keyboard and
-- mouse only: the controller's cursor locks the highlight of the button it is on,
-- and it has its own look there (the focus glow, a chosen row). path: the art
-- (default Blizzard's list highlight); alpha its strength. Held down, it is
-- pressed in: a shade over the light, the button's pushed texture, which the
-- game shows while the mouse button is down on it.
local PRESSED = 0.35
local hovers, pressed = {}, {}
function Style.Hover(button, region, path, alpha)
	local t = button:CreateTexture(nil, "HIGHLIGHT")
	t:SetTexture(path or [[Interface\QuestFrame\UI-QuestTitleHighlight]])
	t:SetBlendMode("ADD")
	t:SetAlpha(alpha or 0.5)
	t:SetAllPoints(region or button)
	t:SetShown(WC.Mouse())
	hovers[#hovers + 1] = t
	button:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	local p = button:GetPushedTexture()
	p:SetVertexColor(0, 0, 0)
	p:ClearAllPoints()
	p:SetAllPoints(region or button)
	-- the game shows and hides it by the button's state; the mode sets its strength
	p:SetAlpha(WC.Mouse() and PRESSED or 0)
	pressed[#pressed + 1] = p
	return t
end
WC.Module("Style"):On("INPUT_MODE", function(mouse)
	for _, t in ipairs(hovers) do t:SetShown(mouse) end
	for _, p in ipairs(pressed) do p:SetAlpha(mouse and PRESSED or 0) end
end)

-- A choice in a page's strip of views (WC.Window.Views): its name in NAME on the well's
-- stone; the chosen one a plate of the replies' slate between two of the
-- chat's vines, its name lit. row:SetChosen(on); row.text its name.
function Style.ChoiceRow(parent)
	local b = CreateFrame("Button", nil, parent)
	Style.Hover(b)
	local plate = b:CreateTexture(nil, "BACKGROUND")
	Style.Stone(plate, "claude")
	plate:SetAllPoints()
	local parts = { plate }
	for _, edge in ipairs({ "TOP", "BOTTOM" }) do
		local f = CreateFrame("Frame", nil, b)
		f:SetHeight(16)
		f:SetPoint("LEFT", b, edge .. "LEFT")
		f:SetPoint("RIGHT", b, edge .. "RIGHT")
		Style.VineLine(f, "", false, true, true)
		parts[#parts + 1] = f
	end
	-- the words over the vines, which reach 8 into the row
	local face = CreateFrame("Frame", nil, b)
	face:SetAllPoints()
	face:SetFrameLevel(b:GetFrameLevel() + 2)
	b.face = face
	local text = face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
	text:SetPoint("LEFT", 12, 0)
	text:SetPoint("RIGHT", -8, 0)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	b:SetFontString(text)
	b.text = text
	function b:SetChosen(on)
		for _, t in ipairs(parts) do t:SetShown(on) end
		text:SetTextColor(unpack(on and Style.NAME_LIT or Style.NAME))
		self.chosen = on
	end
	b:SetChosen(false)
	return b
end

-- The bark rim's art (tools/make_listitem_art.py): a nine-slice, corners 8
local LIST_ITEM_VERSION = 1 -- make_listitem_art.py's VERSION
local function listArt(piece) return ART .. "ListItem-" .. piece .. "-" .. LIST_ITEM_VERSION end
-- a nine-slice of make_listitem_art's (corners 8), set out 4 round the box l, t, r, b in from frame
local function nine(frame, piece, l, t, r, b)
	local made = {}
	local cut = { 0, 0.25, 0.75, 1 }
	local xs = { { "LEFT", l - 4 }, { "LEFT", l + 4 }, { "RIGHT", -r - 4 }, { "RIGHT", -r + 4 } }
	local ys = { { "TOP", -t + 4 }, { "TOP", -t - 4 }, { "BOTTOM", b + 4 }, { "BOTTOM", b - 4 } }
	for i = 1, 3 do
		for j = 1, 3 do
			local tex = frame:CreateTexture(nil, "BORDER")
			tex:SetTexture(listArt(piece))
			tex:SetTexCoord(cut[j], cut[j + 1], cut[i], cut[i + 1])
			tex:SetPoint("TOPLEFT", frame, ys[i][1] .. xs[j][1], xs[j][2], ys[i][2])
			tex:SetPoint("BOTTOMRIGHT", frame, ys[i + 1][1] .. xs[j + 1][1], xs[j + 1][2], ys[i + 1][2])
			made[#made + 1] = tex
		end
	end
	return made
end
-- the bark rim round the box l, t, r, b in from frame's sides
function Style.BarkRim(frame, l, t, r, b) return nine(frame, "Slab-Rim", l, t, r, b) end

-- A row's slab (a list's row, the Compendium's): the dark stone, a faint lit line along its top and
-- left, a dark one at its right and foot, so each row is stone, never a hairline on a page (the
-- Errands list's look, 2026-11-13; the morning's Style.List). Style.Slab(row) -> its textures.
function Style.Slab(row)
	local slab = row:CreateTexture(nil, "BACKGROUND", nil, 1)
	Style.Stone(slab, "you")
	slab:SetAllPoints()
	local made = { slab }
	-- { from, to, across (a line along the top or foot), lit }
	for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", true, true }, { "TOPLEFT", "BOTTOMLEFT", false, true },
		{ "TOPRIGHT", "BOTTOMRIGHT", false, false }, { "BOTTOMLEFT", "BOTTOMRIGHT", true, false } }) do
		local line = row:CreateTexture(nil, "BORDER")
		if edge[4] then
			line:SetColorTexture(1, 1, 1, 0.07)
			line:SetBlendMode("ADD")
		else line:SetColorTexture(0, 0, 0, 0.6) end
		line:SetPoint(edge[1])
		line:SetPoint(edge[2])
		if edge[3] then line:SetHeight(1) else line:SetWidth(1) end
		made[#made + 1] = line
	end
	return made
end

-- A list's runs (the rows under one label, or all of them where there is none): each its own cut in
-- the raised panel, the bark rim round it, its rows flush inside (the art direction: the Errands
-- list's look for every list). RUN_IN: how far a run's rows stand in from the list's sides, room for
-- the rim inside the list's clip. Style.Runs(content) -> runs; runs:Lay({ { x, y, w, h }, ... }) the
-- runs' boxes in content's coordinates (y from its top, negative down), the rest hidden. The rims
-- stand over the rows' stone and under their words (a row's words at its level + 3).
Style.RUN_IN = 4
function Style.Runs(content)
	local runs = { pool = {} }
	function runs:Lay(boxes)
		for i, r in ipairs(boxes) do
			local f = self.pool[i]
			if not f then
				f = WC.ChildFrame("Frame", content, true)
				Style.BarkRim(f, 1, 1, 1, 1)
				self.pool[i] = f
			end
			f:SetFrameLevel(content:GetFrameLevel() + 3)
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", content, "TOPLEFT", r[1], r[2])
			f:SetSize(math.max(1, r[3]), math.max(1, r[4]))
			f:Show()
		end
		for i = #boxes + 1, #self.pool do self.pool[i]:Hide() end
	end
	return runs
end

-- The sunk floor of a page (a tool's, the Compendium's): the dark stone, darker than a raised
-- panel's, what the page reads lying on it.
Style.FLOOR_SHADE = 0.62
-- A split page's panel (the tool pages', the Compendium's): what is picked from, the lighter stone
-- raised on the floor (Style.Well raised), as far down as its rows reach, its shadow cast right and
-- down onto the floor; the thick vine down its right edge, its ends under the spine's covers
-- (SpineCovers: at the panel's top, and at its foot where it ends short of the page's). Style.Panel(owner)
-- -> panel; panel:Lay(left, top, width, height, split, short), in owner's coordinates from its top
-- left: split, the spine and the right cast shown (rows across the page have neither); short, the
-- panel ends above the page's foot and casts under it; panel:Show(on). panel.stone, panel.spine.
function Style.Panel(owner)
	local panel = { stone = Style.Well(owner, "claude", nil, true), cast = {} }
	for side, to in pairs({ right = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }, foot = { "TOPLEFT", "BOTTOMLEFT", "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local c = owner:CreateTexture(nil, "ARTWORK", nil, 7)
		c:SetColorTexture(1, 1, 1, 1)
		c:SetPoint(to[1], panel.stone, to[2])
		c:SetPoint(to[3], panel.stone, to[4])
		local dark, clear = CreateColor(0, 0, 0, RAISED.alpha), CreateColor(0, 0, 0, 0)
		if side == "right" then
			c:SetWidth(RAISED.soft)
			c:SetGradient("HORIZONTAL", dark, clear)
		else
			c:SetHeight(RAISED.soft)
			c:SetGradient("VERTICAL", clear, dark)
		end
		panel.cast[side] = c
	end
	local spine = CreateFrame("Frame", nil, owner)
	spine:SetWidth(16)
	spine:SetFrameLevel(owner:GetFrameLevel() + 8)
	Style.VineLine(spine, "Thick", true, true, true)
	Style.SpineCovers(spine, spine):SetFrameLevel(spine:GetFrameLevel() + 1)
	panel.spine = spine
	function panel:Lay(left, top, width, height, split, short)
		self.stone:ClearAllPoints()
		self.stone:SetPoint("TOPLEFT", owner, "TOPLEFT", left, -top)
		self.stone:SetSize(math.max(1, width), math.max(1, height))
		self.cast.right:SetShown(split and true or false)
		self.cast.foot:SetShown(short and true or false)
		spine:ClearAllPoints()
		spine:SetPoint("TOP", self.stone, "TOPRIGHT")
		spine:SetPoint("BOTTOM", self.stone, "BOTTOMRIGHT")
		spine:SetShown(split and true or false)
	end
	function panel:Show(on)
		self.stone:SetShown(on and true or false)
		if not on then
			self.cast.right:Hide()
			self.cast.foot:Hide()
			spine:Hide()
		end
	end
	return panel
end

-- A page's name struck into the header band (the morning's foot words, 2026-12-02; the art
-- direction): its shadow above it (the title face's), and a faint light under it, a copy of its words
-- a little down and right. Style.Struck(fs) on a font string of ours: the light follows its words,
-- face, place and showing, and is lit only in the title face (a crumb in the caption face is plain).
local STRUCK_LIGHT = { 1, 0.95, 0.8, 0.16 }
function Style.Struck(fs)
	local under = fs:GetParent():CreateFontString(nil, "OVERLAY")
	under:SetFontObject(Style.FONT.title)
	under:SetTextColor(unpack(STRUCK_LIGHT))
	under:SetShadowColor(0, 0, 0, 0)
	under:SetWordWrap(false)
	under:SetPoint("TOPLEFT", fs, "TOPLEFT", 0.7, -0.9)
	under:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 0.7, -0.9)
	fs:SetDrawLayer("OVERLAY", 1)
	under:SetDrawLayer("OVERLAY", 0)
	local function sync()
		local title = fs:GetFontObject() == _G[Style.FONT.title]
		under:SetText(title and fs:GetText() or "")
		under:SetJustifyH(fs:GetJustifyH())
		under:SetShown(title and fs:IsShown())
	end
	for _, m in ipairs({ "SetText", "SetFontObject", "Show", "Hide", "SetShown", "SetJustifyH" }) do hooksecurefunc(fs, m, sync) end
	sync()
	return fs
end
-- Every bar of ours (tools/make_bar_art.py, round 2's pick, Silk in Cut): Style.Bar(parent,
-- height, spark) -> bar, a frame `height` tall placed by its maker; bar.fill the StatusBar (tint it,
-- through bar:Value) on the frame's fill rectangle, the Bed under it, the Cut frame over it, its caps
-- height/2 wide; with spark, the additive glow on the fill's leading edge, lit while it is part way.
local BAR_ART = ART .. "Bar-"
local BAR_VERSION = 2
function Style.Bar(parent, height, spark)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(height)
	local inset, ends, cap = height * 5 / 32, height * 8 / 32, height / 2
	local fill = CreateFrame("StatusBar", nil, bar)
	fill:SetPoint("TOPLEFT", ends, -inset)
	fill:SetPoint("BOTTOMRIGHT", -ends, inset)
	fill:SetStatusBarTexture(BAR_ART .. "Fill-Silk-" .. BAR_VERSION)
	local bed = fill:CreateTexture(nil, "BACKGROUND")
	bed:SetAllPoints()
	bed:SetTexture(BAR_ART .. "Bed-" .. BAR_VERSION)
	local over = CreateFrame("Frame", nil, bar)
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
local PROGRESS = { 0.46, 0.36, 0.21 }
function Style.Progress(parent)
	local bar = Style.Bar(parent, 20, true)
	bar.fill:SetStatusBarColor(unpack(PROGRESS))
	local text = Style.Font(bar.over, Style.FONT.caption)
	text:SetPoint("CENTER")
	text:SetJustifyH("CENTER")
	function bar:Set(done, total, words)
		self:Value(math.min(done, total), math.max(1, total))
		text:SetText(words or "")
	end
	return bar
end

-- A distance in yards and a count, as every page of ours says them: whole yards, thousands
-- grouped as the game groups them (BreakUpLargeNumbers), never another unit
function Style.Count(n)
	n = math.floor(n + 0.5)
	return BreakUpLargeNumbers and BreakUpLargeNumbers(n) or tostring(n)
end
function Style.Yards(d) return Style.Count(d) .. " yd" end

-- The window's three sizes of words, and no more (the visual critique, round 1, 2026-12-04:
-- "five sizes, three of them too small"), in the morning's colours (81528d8; the player: "the vibe was
-- immaculate"): gold is light, never paint. TITLE a page's name, the old gold of the morning's title, once
-- a page; ROW every name and number in NAME_HL; CAPTION a second line or a quiet fact in NAME; capitals in
-- LABEL; the one chosen thing NAME_LIT. No white, no Blizzard yellow. Fonts of ours on the game's face.
Style.TITLE = { 0.90, 0.79, 0.55 }
-- how many: the chart's volume strip and a rung's depth bar (cool, never the selection's bronze)
Style.VOLUME = { 0.55, 0.68, 0.82 }
Style.FONT = { title = "WowCompanionFontTitle", row = "WowCompanionFontRow", caption = "WowCompanionFontCaption",
	caps = "WowCompanionFontCaps" }
do
	local face = GameFontNormal and GameFontNormal.GetFont and GameFontNormal:GetFont() or [[Fonts\FRIZQT__.TTF]]
	-- struck: lettering cut into its band, its shadow above it (the title band's, the morning's
	-- foot words, 2026-12-02), not cast below as raised words' are
	local function font(name, size, colour, struck)
		local f = CreateFont(name)
		if f.SetFont then f:SetFont(face, size, "") end
		if f.SetTextColor then f:SetTextColor(colour[1], colour[2], colour[3], colour[4] or 1) end
		if f.SetShadowOffset then f:SetShadowOffset(struck and -0.8 or 1, struck and 0.9 or -1) end
		if f.SetShadowColor then f:SetShadowColor(0, 0, 0, struck and 1 or 0.9) end
	end
	-- at the readable floor (the visual critique, round 2: captions at 12 read 6 px on the player's
	-- screen while carrying meaning: "away from it", "2 to post", "next: ...")
	font(Style.FONT.title, 20, Style.TITLE, true)
	font(Style.FONT.row, 16, Style.NAME_HL)
	font(Style.FONT.caption, 15, Style.NAME)
	font(Style.FONT.caps, 14, Style.LABEL)
end

-- A scrolling list's rows, each a name (row.text, up to two lines) over a line of detail (row.detail)
-- or, inline (a page's full-width rows), the detail in a column of its own on the name's line; an icon
-- at the left, a value at the right, a chevron when it opens a place. Each row a slab of the dark
-- stone, lit along its top and left; the chosen one lit as the profile asks, "the same structure, only
-- lit" (Style.Lit), its name NAME_LIT. A dim row is quieter, never unreadable: its name in NAME, its
-- icon at 70%. A run's label is no band and no stop: its words in small capitals on a thin vine across
-- the list, room above it, the rows under it set in. Each run (the rows under a label, or all of them
-- where none) flush in its own cut, the bark rim round it (Style.Runs).
-- WC.Style.List(content, onEnter, onPress, onMenu): list:Row(i) the i-th row, made once
-- (row:SetLines(name, detail), row:SetChosen(on), row:SetDim(on), row:SetIcon(icon, atlas, size, tint)
-- (tint: { r, g, b, a } the art greyed and coloured, the window's palette over a game's green),
-- row:SetRight(text), row:SetChevron(on), row:SetBar(share, colour) a bar behind the row as long as
-- its share of the run (a rung's quantity), row:SetMark(colour) a 2 wide bar down the row's left
-- (bought through, yours), row:SetField(on) a sunk field with the magnifier (a box to type in);
-- row.face for the caller's own marks; row.entry what onEnter and onPress are given). onEnter is the
-- row being chosen: as the cursor arrives, or with the mouse at a click (its hover only lights the
-- row). onMenu: a right click's, after choosing the row (the page's menu; Core reads no window of the
-- Agent's).
-- list:Label(i, text) puts a label over row i at the next Lay (never a stop, never opened or closed:
-- the player, 2026-12-04, a group is never a row). list:Lay(n, y, indent, inline) stacks rows 1..n
-- across content from y down (indent in from its left: room for a spine beside them; inline: the
-- detail on the name's line; a row whose row.inline is set has its own so), each label's room above
-- its row, hides the rest, and returns the y under them; list.tops[i] and list.labelTops[i] are then
-- each laid row's and label's { y, h }.
local PAD, GAP, INSET = 8, 2, 12 -- the words' inset top and bottom, between the lines, from the left
local ICON = 22 -- a row's icon
local CHEVRON = 16
local LABEL_ROOM, UNDER = 14, 10 -- a label's room above its words; the rows' set-in under a label
-- a texture of one flat colour, tinted by its vertex colour
local function fill(owner, layer, sub)
	local t = owner:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(1, 1, 1, 1)
	return t
end
-- The one selection's look, on any frame of ours (a list's chosen row, the Chat page's open
-- conversation, the settings row under the cursor): light, never paint (the art direction,
-- player/research/companion-art-direction.md): the light stone added over the row, a little blue as
-- the open conversation's, and over it Blizzard's own selection light (Options_List_Active) in our lit
-- bronze, two soft lines and a glow fading toward the row's ends. Style.Lit(owner) -> lit; lit:Set(on);
-- lit:Place(point, ...) and lit:Size(w, h) to lay it on part of the owner.
function Style.Lit(owner)
	local lit = { stone = owner:CreateTexture(nil, "BACKGROUND", nil, 3), glow = owner:CreateTexture(nil, "BACKGROUND", nil, 5) }
	Style.Stone(lit.stone, "claude")
	lit.stone:SetBlendMode("ADD")
	lit.stone:SetVertexColor(0.5, 0.62, 0.9)
	lit.glow:SetAtlas("Options_List_Active")
	lit.glow:SetDesaturated(true)
	lit.glow:SetVertexColor(Style.BRONZE_LIT[1], Style.BRONZE_LIT[2], Style.BRONZE_LIT[3])
	lit.glow:SetBlendMode("ADD")
	lit.glow:SetAlpha(0.9)
	for _, t in ipairs({ lit.stone, lit.glow }) do t:SetAllPoints() end
	function lit:Place(point, ...)
		for _, t in ipairs({ self.stone, self.glow }) do
			t:ClearAllPoints()
			t:SetPoint(point, ...)
		end
	end
	function lit:Size(w, h)
		for _, t in ipairs({ self.stone, self.glow }) do t:SetSize(w, h) end
	end
	function lit:Set(on)
		on = on and true or false
		self.stone:SetShown(on)
		self.glow:SetShown(on)
	end
	lit:Set(false)
	return lit
end
local function makeLabel(content)
	local l = WC.ChildFrame("Frame", content, true)
	l:SetHeight(16)
	l.text = l:CreateFontString(nil, "OVERLAY", Style.FONT.caps)
	l.text:SetPoint("LEFT", 0, 0)
	l.text:SetJustifyH("LEFT")
	l.right = l:CreateFontString(nil, "OVERLAY", Style.FONT.row)
	l.right:SetPoint("RIGHT", 0, 0)
	l.right:SetJustifyH("RIGHT")
	l.vine = CreateFrame("Frame", nil, l)
	l.vine:SetHeight(16)
	l.vine:SetPoint("LEFT", l.text, "RIGHT", 8, 0)
	l.line = Style.VineLine(l.vine, "Thin", false, true, true)
	return l
end

function Style.List(content, onEnter, onPress, onMenu)
	-- list.spine: how far past content's right edge the page's spine runs down (a split page's, set by
	-- its maker before Lay), a label's vine running on into it; nil, the vine ends in a cap short of
	-- the edge
	local list = { rows = {}, labels = {}, pool = {}, tops = {}, labelTops = {}, runs = Style.Runs(content) }
	-- a label is its words, or { text = ..., big = true (a stop's name: the title face), right = words
	-- at its right end (the stop's distance) }
	function list:Label(i, text) self.labels[i] = text end
	-- the labels are the draw's: kept through every Lay of it (a second Lay when the scroll bar came
	-- or went dropped them: Selling's TO POST, Buying's RECENT and THE HOUSE, 2026-12-04)
	function list:ClearLabels() wipe(self.labels) end
	-- One cursor (the Auction tab's critique, 2026-12-04: a cancel then a cross cancelled another
	-- auction): what is chosen survives by position. list:Pick(keys, key) -> the index of key among
	-- the rows' keys in their order, else (key gone) the row now at the chosen one's last position,
	-- the last row past the end, nil with no rows; list.moved is then true, for the page to send the
	-- controller's pointer to the row it chose (its pad.first). list:Reset() forgets the position:
	-- a new place starts at its first row, and the pointer is sent there too.
	function list:Pick(keys, key)
		local at
		for i, k in ipairs(keys) do
			if k == key then at = i break end
		end
		if not at and #keys > 0 then
			at = math.min(self.pickAt or 1, #keys)
			if key ~= nil then self.moved = true end
		end
		if at then self.pickAt = at end
		return at
	end
	function list:Reset()
		self.pickAt = nil
		self.moved = true
	end
	function list:Row(i)
		local row = self.rows[i]
		if row then return row end
		-- the cursor is told once, at Lay
		row = WC.ChildFrame("Button", content, true)
		row.face = WC.ChildFrame("Frame", row, true)
		self.added = true
		-- a slab of the dark stone; lit: the selection light over it
		Style.Slab(row)
		row.lit = Style.Lit(row)
		-- a bar behind the row (a rung's quantity) and a mark down its left (bought through, yours)
		row.bar = fill(row, "BACKGROUND", 3)
		row.bar:SetPoint("TOPRIGHT", 0, -4)
		row.bar:SetPoint("BOTTOMRIGHT", 0, 4)
		row.bar:Hide()
		row.mark = fill(row, "ARTWORK")
		row.mark:SetPoint("TOPLEFT")
		row.mark:SetPoint("BOTTOMLEFT")
		row.mark:SetWidth(2)
		row.mark:Hide()
		-- the words over the row's art
		row.face:SetAllPoints()
		row.face:SetFrameLevel(row:GetFrameLevel() + 3)
		row.text = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
		row.text:SetJustifyH("LEFT")
		row.text:SetMaxLines(2)
		-- its width set by Lay: a width from two anchors is resolved only at
		-- the next layout, so a height measured at once wrapped at the old one
		row.text:SetPoint("TOPLEFT", INSET, -PAD)
		row.detail = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.caption)
		row.detail:SetJustifyH("LEFT")
		row.detail:SetMaxLines(2)
		row.right = row.face:CreateFontString(nil, "OVERLAY", Style.FONT.row)
		row.right:SetJustifyH("RIGHT")
		row.chevron = row.face:CreateTexture(nil, "OVERLAY")
		row.chevron:SetSize(CHEVRON, CHEVRON)
		row.chevron:SetPoint("RIGHT", -6, 0)
		row.chevron:SetAtlas("uitools-icon-chevron-right")
		row.chevron:SetVertexColor(Style.BRONZE[1], Style.BRONZE[2], Style.BRONZE[3])
		row.chevron:Hide()
		function row:SetLines(name, detail)
			self.text:SetText(name)
			self.detail:SetText(detail or "")
		end
		-- an icon at the row's left (a texture path or file ID; an atlas name when atlas), the
		-- words moved right of it; nil takes it away
		function row:SetIcon(icon, atlas, size, tint)
			if icon and not self.icon then
				self.icon = self.face:CreateTexture(nil, "ARTWORK")
				self.icon:SetPoint("LEFT", INSET - 4, 0)
			end
			self.iconSize = size or ICON
			if self.icon then
				self.icon:SetSize(self.iconSize, self.iconSize)
				if icon and atlas then self.icon:SetAtlas(icon) elseif icon then self.icon:SetTexture(icon) end
				self.icon:SetDesaturated(tint ~= nil)
				local c = tint or { 1, 1, 1, 1 }
				self.icon:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
				self.icon:SetShown(icon ~= nil)
			end
			self.iconed = icon ~= nil
		end
		-- a value at the row's right (a count, a sum); nil or "" none
		function row:SetRight(text)
			self.right:SetText(text or "")
			self.right:SetShown(text ~= nil and text ~= "")
		end
		function row:SetChevron(on) self.chevron:SetShown(on and true or false) end
		function row:SetBar(share, colour)
			self.barShare = share
			if share then
				-- the chart's volume tone: a quantity is "how many", never the selection's bronze
				local c = colour or Style.VOLUME
				self.bar:SetVertexColor(c[1], c[2], c[3], 0.28)
			end
			self.bar:SetShown(share ~= nil)
		end
		function row:SetMark(colour)
			if colour then self.mark:SetVertexColor(colour[1], colour[2], colour[3], 1) end
			self.mark:SetShown(colour ~= nil)
		end
		function row:SetField(on)
			if on and not self.field then
				self.field = fill(self, "BACKGROUND", 4)
				self.field:SetPoint("TOPLEFT", 2, -3)
				self.field:SetPoint("BOTTOMRIGHT", -2, 3)
				self.field:SetVertexColor(0, 0, 0, 0.45)
				self.fieldRim = CreateFrame("Frame", nil, self)
				self.fieldRim:SetAllPoints(self.field)
				Style.BarkRim(self.fieldRim, -1, -1, -1, -1)
				self.lens = self.face:CreateTexture(nil, "OVERLAY")
				self.lens:SetSize(20, 20)
				self.lens:SetPoint("RIGHT", -12, 0)
				self.lens:SetAtlas("common-search-magnifyingglass")
			end
			if self.field then
				self.field:SetShown(on and true or false)
				self.fieldRim:SetShown(on and true or false)
				self.lens:SetShown(on and true or false)
			end
			self.isField = on and true or false
		end
		function row:SetDim(on)
			self.dim = on and true or false
			self:Paint()
		end
		function row:SetChosen(on)
			self.chosen = on and true or false
			self:Paint()
		end
		function row:Paint()
			local on = self.chosen
			self.lit:Set(on)
			local c = on and Style.NAME_LIT or self.dim and Style.NAME or Style.NAME_HL
			self.text:SetTextColor(c[1], c[2], c[3])
			if self.icon then self.icon:SetAlpha(self.dim and not on and 0.7 or 1) end
		end
		row:SetChosen(false)
		Style.Hover(row)
		-- with the mouse, a hover lights the row (Style.Hover) and a click chooses
		-- it; a right click chooses it and opens the page's menu (onMenu), as triangle does
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		row:SetScript("OnEnter", function(b) if b.entry and not WC.Mouse() then onEnter(b.entry, b) end end)
		row:SetScript("OnClick", function(b, button)
			if not b.entry then return end
			if button == "RightButton" then
				onEnter(b.entry, b)
				if onMenu then onMenu() end
				return
			end
			if WC.Mouse() and onPress then onEnter(b.entry, b) end
			local press = onPress or onEnter
			press(b.entry, b)
		end)
		WC.MarkFocusable(row)
		self.rows[i] = row
		return row
	end
	function list:Lay(n, y, indent, inline)
		indent = indent or 0
		local IN = Style.RUN_IN
		local width = math.max(1, content:GetWidth() - indent - 2 * IN)
		local used, under = 0, 0
		local boxes, run = {}, nil
		wipe(self.tops)
		wipe(self.labelTops)
		for i, row in ipairs(self.rows) do
			if i > n then
				row:Hide()
			else
				local text = self.labels[i]
				local big = type(text) == "table" and text.big
				local right = type(text) == "table" and text.right or ""
				if type(text) == "table" then text = text.text end
				if text then
					-- the label: small gold capitals on a thin vine, room above, the rows under it set in;
					-- with nothing at its right, the vine runs on into the spine (list.spine)
					used = used + 1
					local l = self.pool[used]
					if not l then
						l = makeLabel(content)
						self.pool[used] = l
					end
					l.text:SetFontObject(big and Style.FONT.title or Style.FONT.caps)
					l.text:SetText(text)
					l.right:SetText(right)
					l:SetHeight(big and 24 or 16)
					l:ClearAllPoints()
					l:SetPoint("TOPLEFT", content, "TOPLEFT", indent + 4, y - LABEL_ROOM)
					local into = self.spine ~= nil and right == ""
					l:SetPoint("RIGHT", content, "RIGHT", into and self.spine or -6, 0)
					l.vine:ClearAllPoints()
					l.vine:SetPoint("LEFT", l.text, "RIGHT", 8, 0)
					l.vine:SetPoint("RIGHT", into and l or l.right, into and "RIGHT" or "LEFT", into and 0 or -8, 0)
					Style.VineCap(l.line, not into)
					l:Show()
					self.labelTops[i] = { y = y, h = LABEL_ROOM + (big and 24 or 16) + 2 }
					y = y - self.labelTops[i].h
					under = UNDER
					run = nil
				end
				local x = indent + IN + under
				-- a run: the rows under one label, flush, the bark rim round them
				if not run then
					run = { x, y, width - under, 0 }
					boxes[#boxes + 1] = run
				end
				row:ClearAllPoints()
				row:SetPoint("TOPLEFT", content, "TOPLEFT", x, y)
				row:SetPoint("TOPRIGHT", content, "TOPRIGHT", -IN, y)
				local w = math.max(1, width - under)
				local lead = INSET + (row.iconed and row.iconSize + 8 or 0)
				row.text:ClearAllPoints()
				row.text:SetPoint("TOPLEFT", lead, -PAD)
				-- the value and the chevron at the right; the words stop short of them
				local tail = 10
				if row.chevron:IsShown() then tail = tail + CHEVRON + 4 end
				if row.isField then tail = tail + 28 end
				row.right:ClearAllPoints()
				row.right:SetPoint("RIGHT", -tail, 0)
				local rw = row.right:IsShown() and math.ceil(row.right:GetStringWidth()) + 12 or 0
				local room = math.max(1, w - lead - tail - rw)
				row.detail:ClearAllPoints()
				local one = inline or row.inline
				if one and (row.detail:GetText() or "") ~= "" then
					-- the detail right-aligned on the name's line, one line each, the name taking what
					-- it leaves (a few words beside a whole name, visual critique r3)
					row.text:SetMaxLines(1)
					row.detail:SetMaxLines(1)
					row.detail:SetWidth(0)
					local dw = math.min(math.ceil(row.detail:GetStringWidth()), math.floor((w - lead - tail - rw) / 2))
					local at = w - tail - rw - dw
					row.text:SetWidth(math.max(1, at - lead - 10))
					row.detail:SetPoint("LEFT", row, "TOPLEFT", at, -PAD - row.text:GetStringHeight() / 2)
					row.detail:SetWidth(math.max(1, dw))
				else
					row.text:SetMaxLines(2)
					row.detail:SetMaxLines(2)
					row.text:SetWidth(room)
					row.detail:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -GAP)
					row.detail:SetWidth(room)
				end
				local h = 2 * PAD + row.text:GetStringHeight()
				if not one and (row.detail:GetText() or "") ~= "" then h = h + GAP + row.detail:GetStringHeight() end
				if row.iconed then h = math.max(h, row.iconSize + 8) end
				row:SetHeight(math.floor(h + 0.5))
				-- from the row's right, at most 40% of it: never under the name or the price
				if row.barShare then row.bar:SetWidth(math.max(2, w * 0.4 * math.min(1, row.barShare))) end
				self.tops[i] = { y = y, h = row:GetHeight() }
				row:Show()
				y = y - row:GetHeight()
				run[4] = run[2] - y
			end
		end
		self.runs:Lay(boxes)
		for j = used + 1, #self.pool do self.pool[j]:Hide() end
		if self.added then
			self.added = nil
			WC.RereadCursor(content)
		end
		return y
	end
	return list
end

-- The controls' art (tools/make_control_art.py): the scroll bar's fleur
-- arrows, carved groove, bark borders and heartwood thumb, for the settings
-- page's controls. Each version its own names, as the stone's.
local CONTROL_VERSION = 2 -- make_control_art.py's VERSION
function Style.Control(piece)
	return ART .. "Control-" .. piece .. "-" .. CONTROL_VERSION
end
local function controlFont(name, colour)
	local f = CreateFont(name)
	f:CopyFontObject(_G[Style.FONT.row])
	f:SetTextColor(unpack(colour))
	return f
end
local BUTTON_FONT = controlFont("WowCompanionButtonFont", Style.BRONZE)
local BUTTON_FONT_OFF = controlFont("WowCompanionButtonFontOff", Style.DIM)
-- A button of ours (tools/make_button_art.py):
-- a slab of the dark stone with cut corners and a faceted bevel in a bark rim,
-- its word in bronze, as wide as its word (button:SetLabel(text)). Under the
-- cursor it stays dark and lights round it: the focus glow outside, the rim
-- and the word a brighter bronze (button:SetLit(on) for a row that holds the
-- cursor for it); pressed, its face and word sink; unavailable, greyed. The art
-- is 160 x 36 with the 128 x 28 body in its middle, cut in three so the ends
-- keep their cuts and the middle stretches. A name and template make it from
-- those (S.MacroButton, the Prices tab's Buy).
local BUTTON_VERSION = 1 -- make_button_art.py's VERSION
local BUTTON_SLICES = { { 0, 28 }, { 28, 132 }, { 132, 160 } }
function Style.Button(parent, name, template)
	local b = WC.ChildFrame("Button", parent, false, name, template)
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
			t:SetTexture(ART .. "Button-" .. state .. "-" .. BUTTON_VERSION)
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
	function b:SetLabel(text)
		self:SetText(text)
		self:SetWidth(word:GetStringWidth() + 2 * 16 + 16)
	end
	paint()
	return b
end
-- A Button that runs a macro when the player presses it, cross included while
-- the cursor is on it. Secure: make it out of combat.
function Style.MacroButton(parent, name, label, macro)
	local b = Style.Button(parent, name, "SecureActionButtonTemplate")
	b:SetLabel(label)
	b:SetAttribute("type", "macro")
	b:SetAttribute("macrotext", macro)
	b:RegisterForClicks("AnyDown")
	WC.CrossPress(b)
	return b
end
